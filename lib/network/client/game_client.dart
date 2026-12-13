import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../models/card_color.dart';
import '../../models/game_state.dart';
import '../packets/game_packet.dart';

/// Connection lifecycle exposed to the UI via [GameClient.connectionStatus].
enum ClientConnectionStatus {
  /// No socket and no reconnect pending (never connected, intentionally
  /// disconnected, rejected by the server, or reconnect gave up).
  disconnected,

  /// Initial [GameClient.connect] in flight.
  connecting,

  /// Socket open and handshake acknowledged by the server.
  connected,

  /// Socket dropped unexpectedly; auto-reconnect is retrying.
  reconnecting,
}

class GameClient {
  final String localPlayerId;
  final String localPlayerName;

  WebSocket? _socket;
  GameState? _lastState;
  final StreamController<GameState> _stateController =
      StreamController<GameState>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();
  final StreamController<Map<String, dynamic>> _chatController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<void> _startDealingController =
      StreamController<void>.broadcast();
  final StreamController<Map<String, dynamic>> _playerEventController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Reconnect status for the UI (audit M-15): listen with
  /// `ValueListenableBuilder` / `addListener`. Transitions:
  /// disconnected -> connecting -> connected; on an unexpected drop
  /// connected -> reconnecting -> connected (resynced) or, after
  /// [reconnectWindow] of retries, -> disconnected with a message on
  /// [errorStream]. Intentional [disconnect] goes straight to
  /// disconnected and never reconnects.
  final ValueNotifier<ClientConnectionStatus> connectionStatus = ValueNotifier(
    ClientConnectionStatus.disconnected,
  );

  /// How long auto-reconnect keeps retrying after an unexpected drop
  /// (matches the server's seat-holding grace period).
  static const Duration reconnectWindow = kReconnectGracePeriod;

  /// Delay between reconnect attempts.
  static const Duration reconnectRetryDelay = Duration(seconds: 3);

  String? _hostIp;
  int _port = 8080;
  String? _roomCode;
  String? _sessionToken;

  /// True after [disconnect] (leave/stop): suppresses auto-reconnect.
  bool _intentionalDisconnect = false;

  /// True when the server rejected this connection before acknowledging
  /// the handshake (wrong room code / invalid token / duplicate id):
  /// retrying with the same credentials cannot succeed, so the drop
  /// that follows must not trigger auto-reconnect.
  bool _handshakeRejected = false;
  bool _ackedThisConnection = false;

  Timer? _reconnectTimer;
  DateTime? _reconnectDeadline;

  /// Bumped on every connect/disconnect so a stale socket callback or
  /// reconnect attempt cannot resurrect a superseded connection.
  int _connectionGeneration = 0;

  /// Sockets we closed ourselves (unacknowledged reconnect attempt):
  /// their onDone must not restart the reconnect loop.
  final Set<WebSocket> _expectedCloses = {};

  GameClient({required this.localPlayerId, required this.localPlayerName});

  Stream<GameState> get stateStream => _stateController.stream;
  Stream<String> get errorStream => _errorController.stream;
  Stream<Map<String, dynamic>> get chatStream => _chatController.stream;
  Stream<void> get startDealingStream => _startDealingController.stream;

  /// Seat events from the server (`playerLeft` packets): maps with
  /// `playerId`, `event` (`disconnected`/`rejoined`/`left`) and, on
  /// disconnect, `graceSeconds`.
  Stream<Map<String, dynamic>> get playerEventStream =>
      _playerEventController.stream;

  GameState? get currentState => _lastState;
  bool get isConnected =>
      connectionStatus.value == ClientConnectionStatus.connected;
  bool get isReconnecting =>
      connectionStatus.value == ClientConnectionStatus.reconnecting;

  /// Session token from the server's handshakeAck, presented (with the
  /// room code) on reconnect. Null before the first ack and after an
  /// intentional [disconnect].
  String? get sessionToken => _sessionToken;

  /// Room code in use (as passed to [connect], confirmed by the ack).
  String? get roomCode => _roomCode;

  static void _log(String message, [Object? error]) {
    developer.log(message, name: 'uno.client', error: error);
  }

  /// Connects and handshakes. [roomCode] is the host's 6-digit code;
  /// guests must present it or the server rejects the handshake (error
  /// on [errorStream], status back to disconnected, no auto-reconnect).
  /// On an unexpected drop after a successful join, the client
  /// auto-reconnects every [reconnectRetryDelay] for up to
  /// [reconnectWindow], re-handshaking with playerId + sessionToken +
  /// roomCode; the server then resyncs state on [stateStream].
  Future<void> connect({
    required String hostIp,
    int port = 8080,
    String? roomCode,
  }) async {
    _hostIp = hostIp;
    _port = port;
    if (roomCode != null) _roomCode = roomCode;
    _intentionalDisconnect = false;
    _handshakeRejected = false;
    _cancelReconnect();
    connectionStatus.value = ClientConnectionStatus.connecting;
    final generation = ++_connectionGeneration;
    try {
      await _openSocket(generation);
    } catch (e) {
      _log('GameClient: initial connect to $hostIp:$port failed', e);
      if (generation == _connectionGeneration) {
        connectionStatus.value = ClientConnectionStatus.disconnected;
      }
      rethrow;
    }
  }

  /// Opens one socket and sends the handshake. Used for the initial
  /// connect and every reconnect attempt. Throws if the socket cannot
  /// be opened; a handshake rejection arrives asynchronously as an
  /// error packet + close (see [_onPacket] / [_onSocketClosed]).
  Future<void> _openSocket(int generation) async {
    final uri = 'ws://$_hostIp:$_port';
    final socket = await WebSocket.connect(uri).timeout(
      const Duration(seconds: 6),
      onTimeout: () => throw TimeoutException('Connection to Host timed out'),
    );
    if (generation != _connectionGeneration || _intentionalDisconnect) {
      // Superseded (disconnect/new connect) while connecting.
      await socket.close().catchError((Object e) {
        _log('GameClient: closing superseded socket failed', e);
      });
      return;
    }
    _socket = socket;
    _ackedThisConnection = false;
    socket.listen(
      (data) => _onData(generation, data),
      onDone: () => _onSocketClosed(generation, socket),
      onError: (Object e) {
        _log('GameClient: socket error', e);
        _errorController.add('Disconnected: $e');
        // onDone follows and drives reconnect handling.
      },
    );
    _sendHandshake(socket);
  }

  void _sendHandshake(WebSocket socket) {
    final handshake = GamePacket(
      type: PacketType.handshake,
      senderId: localPlayerId,
      payload: {
        'name': localPlayerName,
        'roomCode': _roomCode,
        if (_sessionToken != null) 'sessionToken': _sessionToken,
      },
    );
    try {
      socket.add(handshake.serialize());
    } catch (e) {
      _log('GameClient: sending handshake failed', e);
    }
  }

  void _onData(int generation, Object? data) {
    if (generation != _connectionGeneration) return;
    if (data is! String) {
      _log('GameClient: non-text frame from server dropped');
      return;
    }
    if (data.length > kMaxPacketSizeBytes) {
      _log('GameClient: oversized frame from server dropped');
      return;
    }
    final GamePacket packet;
    try {
      packet = GamePacket.deserialize(data);
    } catch (e) {
      _log('GameClient: malformed packet from server dropped', e);
      return;
    }
    try {
      _onPacket(packet);
    } catch (e) {
      _log('GameClient: handling ${packet.type.name} packet failed', e);
    }
  }

  void _onPacket(GamePacket packet) {
    switch (packet.type) {
      case PacketType.handshakeAck:
        final token = packet.payload['sessionToken'];
        if (token is String && token.isNotEmpty) {
          _sessionToken = token;
        } else {
          _log('GameClient: handshakeAck without sessionToken');
        }
        final code = packet.payload['roomCode'];
        if (code is String && code.isNotEmpty) _roomCode = code;
        _ackedThisConnection = true;
        _handshakeRejected = false;
        _cancelReconnect();
        connectionStatus.value = ClientConnectionStatus.connected;
        break;
      case PacketType.stateUpdate:
        final state = GameState.fromClientJson(packet.payload, localPlayerId);
        _lastState = state;
        _stateController.add(state);
        break;
      case PacketType.startDealing:
        _startDealingController.add(null);
        break;
      case PacketType.playerLeft:
        _playerEventController.add({
          'playerId': packet.payload['playerId'],
          'event': packet.payload['event'],
          'graceSeconds': packet.payload['graceSeconds'],
        });
        break;
      case PacketType.chatMessage:
        final text = packet.payload['text'];
        final senderName = packet.payload['senderName'];
        final recipientId = packet.payload['recipientId'];
        final recipientName = packet.payload['recipientName'];
        _chatController.add({
          'senderId': packet.senderId,
          'senderName': senderName is String ? senderName : 'Player',
          'recipientId': recipientId is String ? recipientId : null,
          'recipientName': recipientName is String ? recipientName : 'All',
          'text': text is String ? text : '',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        });
        break;
      case PacketType.error:
        final msg = packet.payload['message'];
        final message = msg is String ? msg : 'Server error';
        _log('GameClient: server error: $message');
        if (!_ackedThisConnection) {
          // Rejected handshake (wrong room code/token, duplicate id,
          // room full): the server is about to close; do not retry.
          _handshakeRejected = true;
        }
        _errorController.add(message);
        break;
      default:
        _log('GameClient: unexpected ${packet.type.name} packet ignored');
        break;
    }
  }

  void _onSocketClosed(int generation, WebSocket socket) {
    if (_expectedCloses.remove(socket)) return;
    if (generation != _connectionGeneration) return;
    if (identical(_socket, socket)) _socket = null;
    if (_intentionalDisconnect || _handshakeRejected) {
      _cancelReconnect();
      connectionStatus.value = ClientConnectionStatus.disconnected;
      return;
    }
    if (_hostIp == null) {
      connectionStatus.value = ClientConnectionStatus.disconnected;
      return;
    }
    // Unexpected drop: retry until the grace window runs out. The
    // deadline is set on the first drop and kept across attempts.
    _reconnectDeadline ??= DateTime.now().add(reconnectWindow);
    connectionStatus.value = ClientConnectionStatus.reconnecting;
    _log(
      'GameClient: connection lost; auto-reconnecting for up to '
      '${reconnectWindow.inSeconds}s',
    );
    _scheduleReconnect(generation);
  }

  void _scheduleReconnect(int generation) {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(reconnectRetryDelay, () async {
      if (generation != _connectionGeneration ||
          _intentionalDisconnect ||
          _handshakeRejected) {
        return;
      }
      final deadline = _reconnectDeadline;
      if (deadline == null || !DateTime.now().isBefore(deadline)) {
        _giveUpReconnect();
        return;
      }
      try {
        await _openSocket(generation);
        // Socket open + handshake sent; the ack (or an error+close)
        // decides what happens next. If the server silently never
        // acks, the deadline check below still bounds the retry loop
        // via the socket-close path; also arm a watchdog retry in case
        // the socket stays open but unacknowledged past the deadline.
        _reconnectTimer?.cancel();
        _reconnectTimer = Timer(reconnectRetryDelay, () {
          if (generation != _connectionGeneration ||
              _intentionalDisconnect ||
              _ackedThisConnection) {
            return;
          }
          _log(
            'GameClient: reconnect attempt not acknowledged; '
            'closing and retrying',
          );
          final stale = _socket;
          _socket = null;
          if (stale != null) _expectedCloses.add(stale);
          stale?.close().catchError((Object e) {
            _log('GameClient: closing unacknowledged socket failed', e);
          });
          final dl = _reconnectDeadline;
          if (dl != null && DateTime.now().isBefore(dl)) {
            _scheduleReconnect(generation);
          } else {
            _giveUpReconnect();
          }
        });
      } catch (e) {
        _log('GameClient: reconnect attempt failed', e);
        if (generation != _connectionGeneration ||
            _intentionalDisconnect ||
            _handshakeRejected) {
          return;
        }
        final dl = _reconnectDeadline;
        if (dl != null && DateTime.now().isBefore(dl)) {
          _scheduleReconnect(generation);
        } else {
          _giveUpReconnect();
        }
      }
    });
  }

  void _giveUpReconnect() {
    _cancelReconnect();
    connectionStatus.value = ClientConnectionStatus.disconnected;
    _log('GameClient: reconnect window expired; giving up');
    _errorController.add(
      'Could not reconnect to the host. Your seat was released.',
    );
  }

  void _cancelReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectDeadline = null;
  }

  /// Sends one packet, or logs and drops it when there is no live
  /// socket (e.g. mid-reconnect). Actions are not queued: after a
  /// reconnect the resynced state is the source of truth.
  void _send(GamePacket packet) {
    final socket = _socket;
    if (socket == null) {
      _log(
        'GameClient: ${packet.type.name} dropped, not connected '
        '(status: ${connectionStatus.value.name})',
      );
      return;
    }
    try {
      socket.add(packet.serialize());
    } catch (e) {
      _log('GameClient: sending ${packet.type.name} failed', e);
    }
  }

  void acknowledgeRules() {
    _send(
      GamePacket(type: PacketType.acknowledgeRules, senderId: localPlayerId),
    );
  }

  void sendChatMessage({
    required String text,
    String? recipientId,
    required String recipientName,
  }) {
    _send(
      GamePacket(
        type: PacketType.chatMessage,
        senderId: localPlayerId,
        payload: {
          'text': text,
          'senderName': localPlayerName,
          'recipientId': recipientId,
          'recipientName': recipientName,
        },
      ),
    );
  }

  void playCard(String cardId, {CardColor? chosenWildColor}) {
    _send(
      GamePacket(
        type: PacketType.playCard,
        senderId: localPlayerId,
        payload: {'cardId': cardId, 'chosenColor': chosenWildColor?.name},
      ),
    );
  }

  void drawCard() {
    _send(GamePacket(type: PacketType.drawCard, senderId: localPlayerId));
  }

  /// Passes instead of playing the just-drawn card (state.drawnCardId).
  void sendPassTurn() {
    _send(GamePacket(type: PacketType.passTurn, senderId: localPlayerId));
  }

  void callUno() {
    _send(GamePacket(type: PacketType.callUno, senderId: localPlayerId));
  }

  void catchUno(String targetPlayerId) {
    _send(
      GamePacket(
        type: PacketType.catchUno,
        senderId: localPlayerId,
        payload: {'targetId': targetPlayerId},
      ),
    );
  }

  // --- Phase 2 house rules (server validates; actor is the bound id) ---

  /// Jump in out of turn with a card identical to the top discard
  /// (allowJumpIn). Pass [chosenWildColor] when jumping in with a wild.
  void sendJumpIn(String cardId, {CardColor? chosenWildColor}) {
    _send(
      GamePacket(
        type: PacketType.jumpIn,
        senderId: localPlayerId,
        payload: {'cardId': cardId, 'chosenColor': chosenWildColor?.name},
      ),
    );
  }

  /// Play a matching number pair together (doublePlay).
  void sendPlayDouble(String cardId1, String cardId2) {
    _send(
      GamePacket(
        type: PacketType.playDouble,
        senderId: localPlayerId,
        payload: {'cardId': cardId1, 'cardId2': cardId2},
      ),
    );
  }

  /// Answer a pending reaction: [cardId] for a skip bounce / reverse
  /// deflection, or `challenge: true` to challenge a wild +4. Send
  /// exactly one of the two; use [sendDeclineReaction] to decline.
  void sendReaction({String? cardId, bool? challenge}) {
    _send(
      GamePacket(
        type: PacketType.react,
        senderId: localPlayerId,
        payload: {'cardId': cardId, 'challenge': challenge},
      ),
    );
  }

  /// Decline a pending reaction (accept the skip / penalty / +4).
  void sendDeclineReaction() {
    _send(
      GamePacket(type: PacketType.declineReaction, senderId: localPlayerId),
    );
  }

  /// Intentional leave/stop: cancels any reconnect, clears the session
  /// token, and closes the socket. Never auto-reconnects afterwards.
  Future<void> disconnect() async {
    _intentionalDisconnect = true;
    _connectionGeneration++;
    _cancelReconnect();
    _sessionToken = null;
    connectionStatus.value = ClientConnectionStatus.disconnected;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close();
      } catch (e) {
        _log('GameClient: closing socket on disconnect failed', e);
      }
    }
  }
}
