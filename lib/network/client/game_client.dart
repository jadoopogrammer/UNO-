import 'dart:async';
import 'dart:io';
import '../../models/card_color.dart';
import '../../models/game_state.dart';
import '../packets/game_packet.dart';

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

  GameClient({
    required this.localPlayerId,
    required this.localPlayerName,
  });

  Stream<GameState> get stateStream => _stateController.stream;
  Stream<String> get errorStream => _errorController.stream;
  Stream<Map<String, dynamic>> get chatStream => _chatController.stream;
  Stream<void> get startDealingStream => _startDealingController.stream;
  GameState? get currentState => _lastState;

  Future<void> connect({required String hostIp, int port = 8080}) async {
    final uri = 'ws://$hostIp:$port';
    _socket = await WebSocket.connect(uri).timeout(
      const Duration(seconds: 6),
      onTimeout: () => throw TimeoutException('Connection to Host timed out'),
    );

    // Send handshake packet
    final handshake = GamePacket(
      type: PacketType.handshake,
      senderId: localPlayerId,
      payload: {'name': localPlayerName},
    );
    _socket?.add(handshake.serialize());

    _socket?.listen((data) {
      try {
        final packet = GamePacket.deserialize(data as String);
        if (packet.type == PacketType.stateUpdate) {
          final state =
              GameState.fromClientJson(packet.payload, localPlayerId);
          _lastState = state;
          _stateController.add(state);
        } else if (packet.type == PacketType.startDealing) {
          _startDealingController.add(null);
        } else if (packet.type == PacketType.chatMessage) {
          final text = packet.payload['text'] as String? ?? '';
          final senderName =
              packet.payload['senderName'] as String? ?? 'Player';
          final recipientId = packet.payload['recipientId'] as String?;
          final recipientName =
              packet.payload['recipientName'] as String? ?? 'All';

          _chatController.add({
            'senderId': packet.senderId,
            'senderName': senderName,
            'recipientId': recipientId,
            'recipientName': recipientName,
            'text': text,
            'timestamp': DateTime.now().millisecondsSinceEpoch,
          });
        } else if (packet.type == PacketType.error) {
          final msg = packet.payload['message'] as String? ?? 'Server error';
          _errorController.add(msg);
        }
      } catch (_) {}
    }, onDone: () {
      _socket = null;
    }, onError: (e) {
      _errorController.add('Disconnected: $e');
    });
  }

  void acknowledgeRules() {
    final packet = GamePacket(
      type: PacketType.acknowledgeRules,
      senderId: localPlayerId,
    );
    _socket?.add(packet.serialize());
  }

  void sendChatMessage({
    required String text,
    String? recipientId,
    required String recipientName,
  }) {
    final packet = GamePacket(
      type: PacketType.chatMessage,
      senderId: localPlayerId,
      payload: {
        'text': text,
        'senderName': localPlayerName,
        'recipientId': recipientId,
        'recipientName': recipientName,
      },
    );
    _socket?.add(packet.serialize());
  }

  void playCard(String cardId, {CardColor? chosenWildColor}) {
    final packet = GamePacket(
      type: PacketType.playCard,
      senderId: localPlayerId,
      payload: {
        'cardId': cardId,
        'chosenColor': chosenWildColor?.name,
      },
    );
    _socket?.add(packet.serialize());
  }

  void drawCard() {
    final packet = GamePacket(
      type: PacketType.drawCard,
      senderId: localPlayerId,
    );
    _socket?.add(packet.serialize());
  }

  void callUno() {
    final packet = GamePacket(
      type: PacketType.callUno,
      senderId: localPlayerId,
    );
    _socket?.add(packet.serialize());
  }

  void catchUno(String targetPlayerId) {
    final packet = GamePacket(
      type: PacketType.catchUno,
      senderId: localPlayerId,
      payload: {'targetId': targetPlayerId},
    );
    _socket?.add(packet.serialize());
  }

  Future<void> disconnect() async {
    await _socket?.close();
    _socket = null;
  }
}
