import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import '../../engine/bot_ai.dart';
import '../../engine/game_engine.dart';
import '../../models/card_color.dart';
import '../../models/card_type.dart';
import '../../models/game_rules.dart';
import '../../models/game_state.dart';
import '../../models/player.dart';
import '../../models/uno_card.dart';
import '../discovery/lan_discovery.dart';
import '../packets/game_packet.dart';

class GameServer {
  final int port;
  final GameEngine _engine;
  final LanDiscovery _discovery;
  final BotAi _botAi;

  HttpServer? _httpServer;
  final Map<String, WebSocket> _clientSockets = {};

  /// Identity binding (audit C-01): each client socket is bound at handshake
  /// to exactly one player id for the life of the connection. Every later
  /// packet must claim that same id in `senderId`, and the server always
  /// acts as the BOUND id, never as the client-supplied one.
  ///
  /// The host player has no socket: host UI calls this server's public
  /// methods directly (handlePlayCard, sendChatMessage, startRematch, ...)
  /// in-process, so host actions never arrive as packets. Bots likewise
  /// have no socket and are driven server-side in [_checkBotTurn].
  final Map<WebSocket, String> _socketPlayerIds = {};
  final Map<String, DateTime> _clientVisitors = {};
  final StreamController<GameState> _stateController =
      StreamController<GameState>.broadcast();
  final Set<String> _readyPlayerIds = {};
  final StreamController<Set<String>> _readyController =
      StreamController<Set<String>>.broadcast();
  final StreamController<Map<String, dynamic>> _chatController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<void> _startDealingController =
      StreamController<void>.broadcast();

  int maxPlayers = 8;
  List<Player> _players = [];
  GameRules _rules = const GameRules();
  String _hostId = '';
  String _hostName = '';
  String _gameId = '';
  Timer? _botTimer;

  /// Pending bot jump-in (allowJumpIn), kept separate from [_botTimer] so
  /// a bot can jump in while the current player (human or bot) is still
  /// thinking. At most one jump-in is considered per top-card change:
  /// [_jumpInConsideredTopKey] records the top card already considered,
  /// and [_lastBotJumpInAt] enforces a cooldown between bot jump-ins so
  /// identical-card chains cannot cascade.
  Timer? _botJumpInTimer;
  String? _jumpInConsideredTopKey;
  DateTime? _lastBotJumpInAt;

  /// Safety auto-decline for a pending reaction (skip bounce / reverse
  /// deflection / wild challenge). The reactor's UI runs its own timer
  /// and sends declineReaction, but if that client disconnects or never
  /// answers, the game would hang forever on the reaction, so the server
  /// auto-declines after [reactionTimeout] if the exact same reaction is
  /// still pending. [_reactionTimeoutKey] identifies that reaction;
  /// resolving or replacing it cancels/re-arms the timer (see
  /// [_syncReactionTimeout]).
  static const Duration reactionTimeout = Duration(seconds: 20);
  Timer? _reactionTimeoutTimer;
  String? _reactionTimeoutKey;

  final Random _random = Random();

  /// Room code guests must present in their handshake payload
  /// (`roomCode`). Generated once, at server creation, with
  /// [Random.secure] (see [generateRoomCode]); the host UI reads it via
  /// [roomCode] and shows it to guests. The host itself is in-process
  /// (no socket) and bots are server-side, so both are exempt. The code
  /// is deliberately NOT included in the HTTP discovery response.
  final String _roomCode = generateRoomCode();

  /// The 6-digit code guests must enter to join this room.
  String get roomCode => _roomCode;

  /// Per-player reconnect credentials (audit M-17). Issued at handshake,
  /// sent in the handshakeAck, required (with the room code) to rebind
  /// a disconnected in-game player's seat within [reconnectGrace].
  final SessionTokenStore _sessionTokens = SessionTokenStore();

  /// How long a disconnected in-game player's seat/hand is held.
  static const Duration reconnectGrace = kReconnectGracePeriod;

  /// Grace-expiry timers, one per disconnected in-game player.
  final Map<String, Timer> _graceTimers = {};

  /// Players removed after grace expiry. The engine has no remove-player
  /// API, so their seat remains in engine state as a zombie: excluded
  /// from [_players] (lobby/rematch roster) and reconnect, and force-
  /// moved (draw/pass) whenever their turn or reaction comes up (see
  /// [_forceTimeoutMove] / [_syncRemovedTurnTimer]).
  final Set<String> _removedPlayerIds = {};
  Timer? _removedTurnTimer;

  /// True between [stop] and the next [startLobby], so socket-close
  /// callbacks during shutdown do not start grace timers.
  bool _isStopping = false;

  static void _log(String message, [Object? error]) {
    developer.log(message, name: 'uno.server', error: error);
  }

  String get hostName => _hostName;
  Map<String, DateTime> get clientVisitors => Map.unmodifiable(_clientVisitors);
  Stream<Set<String>> get readyStream => _readyController.stream;
  Stream<Map<String, dynamic>> get chatStream => _chatController.stream;
  Stream<void> get startDealingStream => _startDealingController.stream;
  Set<String> get readyPlayerIds => Set.unmodifiable(_readyPlayerIds);

  void acknowledgeRules(String playerId) {
    _readyPlayerIds.add(playerId);
    _readyController.add(Set.unmodifiable(_readyPlayerIds));

    final humanIds = <String>{_hostId, ..._clientSockets.keys};
    if (humanIds.isNotEmpty &&
        humanIds.every((id) => _readyPlayerIds.contains(id))) {
      triggerStartDealing();
    }
  }

  void triggerStartDealing() {
    final packet = GamePacket(type: PacketType.startDealing, senderId: _hostId);
    _broadcastPacket(packet);
    _startDealingController.add(null);
  }

  /// Player lookup across the lobby list and the live engine state (ids are
  /// the same in both; the engine copy carries current names/hands).
  Player? _playerById(String playerId) {
    for (final p in _engine.state.players) {
      if (p.id == playerId) return p;
    }
    for (final p in _players) {
      if (p.id == playerId) return p;
    }
    return null;
  }

  List<String> get _roomPlayerIds =>
      _players.map((p) => p.id).toList(growable: false);

  /// Host-local chat (trusted in-process call from the host UI; the host has
  /// no socket). Still capped/validated like client chat, and display names
  /// are derived server-side rather than trusted from the caller.
  void sendChatMessage({
    required String text,
    String? recipientId,
    required String senderName,
    required String recipientName,
  }) {
    final cleanText = sanitizeChatText(text);
    if (cleanText == null) return;
    if (!isValidChatRecipient(recipientId, playerIds: _roomPlayerIds)) {
      _log(
        'GameServer: host chat to unknown recipient '
        '$recipientId dropped',
      );
      return;
    }
    final derivedSenderName = _hostName.isNotEmpty ? _hostName : senderName;
    final isBroadcast =
        recipientId == null || recipientId == kChatBroadcastRecipientId;
    final derivedRecipientName = isBroadcast
        ? 'All'
        : (_playerById(recipientId)?.name ?? recipientName);

    final packet = GamePacket(
      type: PacketType.chatMessage,
      senderId: _hostId,
      payload: {
        'text': cleanText,
        'senderName': derivedSenderName,
        'recipientId': recipientId,
        'recipientName': derivedRecipientName,
      },
    );

    final chatData = {
      'senderId': _hostId,
      'senderName': derivedSenderName,
      'recipientId': recipientId,
      'recipientName': derivedRecipientName,
      'text': cleanText,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    if (isBroadcast) {
      _broadcastPacket(packet);
      _chatController.add(chatData);
    } else {
      final targetSocket = _clientSockets[recipientId];
      try {
        targetSocket?.add(packet.serialize());
      } catch (e) {
        _log('GameServer: host private chat send failed', e);
      }
      _chatController.add(chatData);
    }
  }

  void _broadcastPacket(GamePacket packet) {
    final data = packet.serialize();
    for (final ws in _clientSockets.values) {
      try {
        ws.add(data);
      } catch (e) {
        // One dead socket must not block the broadcast to the rest; its
        // onDone handler performs the actual teardown.
        _log('GameServer: broadcast send to a client failed', e);
      }
    }
  }

  void recordClientVisitor(String ip) {
    if (ip != '127.0.0.1' && ip.isNotEmpty) {
      _clientVisitors[ip] = DateTime.now();
    }
  }

  GameServer({
    this.port = 8080,
    GameEngine? engine,
    LanDiscovery? discovery,
    BotAi? botAi,
  }) : _engine = engine ?? GameEngine(),
       _discovery = discovery ?? LanDiscovery(),
       _botAi = botAi ?? BotAi();

  Stream<GameState> get stateStream => _stateController.stream;
  GameState get currentState {
    // Any non-lobby status is live engine state. In particular a pending
    // wild challenge (challengePending) must not fall back to the lobby
    // snapshot, or the host UI would lose the reaction state.
    if (_engine.state.status != GameStatus.lobby) {
      return _engine.state;
    }
    return GameState(
      gameId: _gameId,
      status: GameStatus.lobby,
      rules: _rules,
      players: _players,
    );
  }

  List<Player> get players => List.unmodifiable(_players);
  bool get isGameStarted =>
      _engine.state.status == GameStatus.playing ||
      _engine.state.status == GameStatus.challengePending;

  /// Starts the embedded host server in LOBBY mode and broadcasts UDP beacon
  Future<void> startLobby({
    required String hostPlayerName,
    required String hostPlayerId,
    required GameRules rules,
    required int maxPlayersLimit,
  }) async {
    _isStopping = false;
    _sessionTokens.clear();
    for (final timer in _graceTimers.values) {
      timer.cancel();
    }
    _graceTimers.clear();
    _removedPlayerIds.clear();
    _removedTurnTimer?.cancel();
    _removedTurnTimer = null;
    _hostId = hostPlayerId;
    _hostName = hostPlayerName;
    _rules = rules;
    maxPlayers = maxPlayersLimit;
    _gameId = 'room_${DateTime.now().millisecondsSinceEpoch}';

    _httpServer = await HttpServer.bind(InternetAddress.anyIPv4, port);

    final hostPlayer = Player(
      id: hostPlayerId,
      name: hostPlayerName,
      isHost: true,
    );

    _players = [hostPlayer];

    // Set status to lobby
    final lobbyState = GameState(
      gameId: _gameId,
      status: GameStatus.lobby,
      rules: rules,
      players: _players,
    );
    _stateController.add(lobbyState);

    // Broadcast room discovery beacon on local Hotspot / Wi-Fi
    _discovery.startBroadcasting(
      gameId: _gameId,
      hostName: hostPlayerName,
      port: port,
    );

    _httpServer?.listen((HttpRequest request) {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        WebSocketTransformer.upgrade(request).then((ws) {
          _handleNewClient(ws);
        });
      } else {
        final clientIp = request.connectionInfo?.remoteAddress.address;
        if (clientIp != null) {
          recordClientVisitor(clientIp);
        }
        request.response
          ..headers.contentType = ContentType.json
          ..headers.add('Access-Control-Allow-Origin', '*')
          ..write(
            jsonEncode({
              'gameId': _gameId,
              'hostName': _hostName,
              'players': _players.length,
              'maxPlayers': maxPlayers,
              'port': port,
              'status': currentState.status.name,
            }),
          )
          ..close();
      }
    });

    _broadcastState(lobbyState);
  }

  void addBot({String? name}) {
    if (isGameStarted) return;
    if (_players.length >= maxPlayers) return;

    const botNames = [
      'Alex',
      'Sophia',
      'Zaid',
      'Emma',
      'Leo',
      'Maya',
      'Liam',
      'Sara',
      'Noah',
      'Zara',
    ];
    final botCount = _players.where((p) => p.isBot).length;
    final botName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : botNames[botCount % botNames.length];

    final bot = Player(
      id: 'bot_${DateTime.now().millisecondsSinceEpoch}_${botCount + 1}',
      name: botName,
      avatarIndex: (botCount + 1) % 6,
      isBot: true,
    );
    _players.add(bot);

    final lobbyState = GameState(
      gameId: _gameId,
      status: GameStatus.lobby,
      rules: _rules,
      players: _players,
    );
    _broadcastState(lobbyState);
  }

  void renamePlayer(String playerId, String newName) {
    if (newName.trim().isEmpty) return;
    final index = _players.indexWhere((p) => p.id == playerId);
    if (index >= 0) {
      final old = _players[index];
      _players[index] = old.copyWith(name: newName.trim());
      final lobbyState = GameState(
        gameId: _gameId,
        status: GameStatus.lobby,
        rules: _rules,
        players: _players,
      );
      _broadcastState(lobbyState);
    }
  }

  void removePlayer(String playerId) {
    if (isGameStarted) return;
    if (playerId == _hostId) return; // Cannot remove host

    _players.removeWhere((p) => p.id == playerId);
    _readyPlayerIds.remove(playerId);
    _sessionTokens.revoke(playerId);
    _graceTimers.remove(playerId)?.cancel();
    final ws = _clientSockets.remove(playerId);
    if (ws != null) {
      _socketPlayerIds.remove(ws);
      // Fire-and-forget close of a kicked lobby client; a close failure
      // is benign because the binding is already removed above.
      ws.close().catchError((Object e) {
        _log('GameServer: closing kicked client socket failed', e);
      });
    }

    final lobbyState = GameState(
      gameId: _gameId,
      status: GameStatus.lobby,
      rules: _rules,
      players: _players,
    );
    _broadcastState(lobbyState);
  }

  /// Officially starts the match with all joined human players and bots
  bool startMatch() {
    if (_players.length < 2) return false;

    _readyPlayerIds.clear();
    _readyController.add(Set.unmodifiable(_readyPlayerIds));
    _removedPlayerIds.clear();
    _removedTurnTimer?.cancel();
    _removedTurnTimer = null;

    _engine.startGame(gameId: _gameId, players: _players, rules: _rules);
    _resetHouseRuleTimers();

    _broadcastSanitizedState();
    _checkBotTurn();
    return true;
  }

  /// Starts a rematch with the previous round's 1st place winner taking the first turn
  bool startRematch() {
    if (_players.length < 2) return false;

    if (_removedPlayerIds.isNotEmpty) {
      // Engine.startRematch reuses the engine roster, which still holds
      // grace-expired (removed) players. Restart from the server roster
      // instead so removed players stay out; the winner-starts-first
      // nicety is lost in this case only.
      _log(
        'GameServer: rematch with ${_removedPlayerIds.length} removed '
        'player(s); restarting from server roster',
      );
      return startMatch();
    }

    _readyPlayerIds.clear();
    _readyController.add(Set.unmodifiable(_readyPlayerIds));

    // Find the 1st position winner
    int startingIndex = 0;
    final winnerIndex = _engine.state.players.indexWhere(
      (p) => p.finishRank == 1 || p.id == _engine.state.winnerId,
    );
    if (winnerIndex != -1) {
      startingIndex = winnerIndex;
    }

    _engine.startRematch(startingPlayerIndex: startingIndex);
    _resetHouseRuleTimers();
    _broadcastSanitizedState();
    _checkBotTurn();
    return true;
  }

  /// Non-fatal error notice to one client (e.g. a rejected house-rule
  /// action); the connection stays open.
  void _sendError(WebSocket ws, String message) {
    try {
      ws.add(
        GamePacket(
          type: PacketType.error,
          senderId: kHostServerSenderId,
          payload: {'message': message},
        ).serialize(),
      );
    } catch (e) {
      _log('GameServer: sending error packet failed', e);
    }
  }

  void _sendErrorAndClose(WebSocket ws, String message) {
    _sendError(ws, message);
    ws.close().catchError((Object e) {
      _log('GameServer: closing rejected client socket failed', e);
    });
  }

  /// Confirms a (re)join. Payload: `playerId`, `roomCode`, and the
  /// `sessionToken` the client must store and present (with the room
  /// code) to reconnect. Sent before the state resync so the client
  /// holds its token before it processes game state.
  void _sendHandshakeAck(WebSocket ws, String playerId, String token) {
    try {
      ws.add(
        GamePacket(
          type: PacketType.handshakeAck,
          senderId: kHostServerSenderId,
          payload: {
            'playerId': playerId,
            'roomCode': _roomCode,
            'sessionToken': token,
          },
        ).serialize(),
      );
    } catch (e) {
      _log('GameServer: sending handshakeAck to "$playerId" failed', e);
    }
  }

  /// playerLeft notice for a seat event. Payload: `playerId`, `event`
  /// (`disconnected` = grace started, `rejoined`, `left` = removed for
  /// good), and `graceSeconds` on disconnect.
  void _broadcastPlayerEvent(String playerId, String event) {
    _broadcastPacket(
      GamePacket(
        type: PacketType.playerLeft,
        senderId: kHostServerSenderId,
        payload: {
          'playerId': playerId,
          'event': event,
          if (event == 'disconnected') 'graceSeconds': reconnectGrace.inSeconds,
        },
      ),
    );
  }

  void _handleNewClient(WebSocket ws) {
    // Per-connection session state: the player id bound at handshake (also
    // mirrored in _socketPlayerIds) and this connection's chat rate limiter.
    final chatLimiter = ChatRateLimiter();

    ws.listen(
      (data) {
        try {
          if (data is! String) {
            _log('GameServer: non-text frame dropped');
            return;
          }
          // M-16: size cap before parse; deserialize re-checks it.
          if (data.length > kMaxPacketSizeBytes) {
            _log(
              'GameServer: oversized frame (${data.length} chars) '
              'rejected, closing connection',
            );
            _sendErrorAndClose(ws, 'Packet too large');
            return;
          }
          // Throws FormatException on malformed/unknown/invalid packets:
          // caught below, logged, dropped.
          final packet = GamePacket.deserialize(data);

          if (packet.type == PacketType.handshake) {
            _handleHandshake(ws, packet);
            return;
          }

          // C-01: everything after handshake must come from the bound id.
          final boundId = _socketPlayerIds[ws];
          if (boundId == null) {
            _log(
              'GameServer: ${packet.type.name} before handshake '
              'from "${packet.senderId}" dropped',
            );
            return;
          }
          if (!packetSenderMatchesBoundId(
            boundPlayerId: boundId,
            senderId: packet.senderId,
          )) {
            _log(
              'GameServer: identity mismatch, connection bound to '
              '"$boundId" sent ${packet.type.name} as '
              '"${packet.senderId}"; dropped',
            );
            return;
          }
          // From here on the actor is ALWAYS boundId, never packet.senderId.
          _handleBoundPacket(ws, boundId, packet, chatLimiter);
        } catch (e) {
          // Malformed packet / bad payload field: log and drop, never crash.
          _log('GameServer: malformed packet dropped', e);
        }
      },
      onDone: () => _handleSocketClosed(ws),
      onError: (Object e) {
        // onDone follows and performs teardown; just record the cause.
        _log('GameServer: client socket error', e);
      },
    );
  }

  /// Socket teardown. Lobby: the player is removed immediately (existing
  /// behavior) and their token revoked. In-game (any non-lobby status):
  /// seat/hand are held for [reconnectGrace]; a valid token + room code
  /// rebinds the seat (see [_handleHandshake]), otherwise
  /// [_expireGrace] removes the player. A pending reaction owed by the
  /// disconnected player is NOT auto-declined immediately anymore: they
  /// may reconnect and answer, and the 20s reaction timeout remains the
  /// backstop that keeps the game from hanging.
  void _handleSocketClosed(WebSocket ws) {
    final boundId = _socketPlayerIds.remove(ws);
    if (boundId == null || _isStopping) return;
    // H-06: only tear down the registration if it still points at THIS
    // socket, so a stale disconnect cannot evict a live (rebound)
    // connection.
    if (!identical(_clientSockets[boundId], ws)) return;
    _clientSockets.remove(boundId);
    _readyPlayerIds.remove(boundId);

    if (_engine.state.status == GameStatus.lobby) {
      _players.removeWhere((p) => p.id == boundId);
      _sessionTokens.revoke(boundId);
      _broadcastPlayerEvent(boundId, 'left');
      _broadcastState(
        GameState(
          gameId: _gameId,
          status: GameStatus.lobby,
          rules: _rules,
          players: _players,
        ),
      );
      return;
    }

    _log(
      'GameServer: "$boundId" disconnected mid-game; holding seat for '
      '${reconnectGrace.inSeconds}s',
    );
    _sessionTokens.markDisconnected(
      boundId,
      now: DateTime.now(),
      grace: reconnectGrace,
    );
    _graceTimers.remove(boundId)?.cancel();
    _graceTimers[boundId] = Timer(reconnectGrace, () => _expireGrace(boundId));
    _broadcastPlayerEvent(boundId, 'disconnected');
    // Resync everyone (host UI included) so the disconnect is visible;
    // also keeps the reaction timeout armed if they owe a reaction.
    _broadcastSanitizedState();
  }

  /// Grace ran out without a reconnect: remove the player for good.
  /// They leave the server roster ([_players], so lobby/rematch exclude
  /// them) and their token is revoked. The engine roster cannot shrink,
  /// so if their turn/reaction is (or later becomes) due, the server
  /// force-moves for them via [_forceTimeoutMove].
  void _expireGrace(String playerId) {
    _graceTimers.remove(playerId);
    if (_isStopping || _clientSockets.containsKey(playerId)) return;
    _log(
      'GameServer: reconnect grace expired for "$playerId"; '
      'removing player',
    );
    _sessionTokens.revoke(playerId);
    _players.removeWhere((p) => p.id == playerId);
    _readyPlayerIds.remove(playerId);
    _removedPlayerIds.add(playerId);
    _broadcastPlayerEvent(playerId, 'left');
    _forceTimeoutMove(playerId);
    _syncRemovedTurnTimer();
    _broadcastSanitizedState();
    _checkBotTurn();
  }

  /// Keeps a slow poll running while removed (zombie) players remain in
  /// the engine roster, so play never stalls waiting on their turn.
  void _syncRemovedTurnTimer() {
    if (_removedPlayerIds.isEmpty) {
      _removedTurnTimer?.cancel();
      _removedTurnTimer = null;
      return;
    }
    _removedTurnTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      if (_isStopping || _removedPlayerIds.isEmpty) {
        _syncRemovedTurnTimer();
        return;
      }
      final state = _engine.state;
      if (state.status != GameStatus.playing &&
          state.status != GameStatus.challengePending) {
        return; // Round over: rematch/startMatch clears removed ids.
      }
      for (final id in _removedPlayerIds.toList()) {
        if (state.pendingReactionPlayerId == id ||
            state.currentTurnPlayer?.id == id) {
          _forceTimeoutMove(id);
          _broadcastSanitizedState();
          _checkBotTurn();
          break;
        }
      }
    });
  }

  /// Timeout-equivalent move for a removed player whose turn/reaction is
  /// due: decline a pending reaction, pass a pending drawn card, else
  /// draw (absorbing any penalty; drawing until the turn moves under
  /// drawUntilMatch, capped). If passing is illegal because the drawn
  /// card must be played, play it (wilds name the active color). Every
  /// engine rejection is logged and stops the loop rather than spinning.
  void _forceTimeoutMove(String playerId) {
    for (var attempt = 0; attempt < 40; attempt++) {
      final state = _engine.state;
      if (state.status != GameStatus.playing &&
          state.status != GameStatus.challengePending) {
        return;
      }
      if (state.pendingReactionPlayerId == playerId) {
        try {
          _engine.declineReaction(playerId: playerId);
        } catch (e) {
          _log('GameServer: force-decline for removed "$playerId" failed', e);
          return;
        }
        continue;
      }
      if (state.pendingReactionType != null) return; // Someone else owes.
      if (state.currentTurnPlayer?.id != playerId) return;
      final player = _playerById(playerId);
      if (player == null || player.isEliminated || player.finishRank != null) {
        return;
      }
      try {
        if (state.drawnCardId != null) {
          try {
            _engine.passTurn(playerId: playerId);
          } catch (e) {
            // forcePlayDrawn: passing is illegal, so play the drawn card.
            final drawn = player.hand
                .where((c) => c.id == state.drawnCardId)
                .firstOrNull;
            if (drawn == null) {
              _log(
                'GameServer: force-pass for removed "$playerId" failed '
                'and drawn card not in hand',
                e,
              );
              return;
            }
            _engine.playCard(
              playerId: playerId,
              cardId: drawn.id,
              chosenWildColor: drawn.type.isWildCard
                  ? (state.activeColor.isPlayableColor
                        ? state.activeColor
                        : CardColor.red)
                  : null,
            );
          }
        } else {
          _engine.drawCard(playerId: playerId);
          final after = _engine.state;
          if (after.drawnCardId != null &&
              after.currentTurnPlayer?.id == playerId) {
            _engine.passTurn(playerId: playerId);
          }
        }
      } catch (e) {
        _log('GameServer: force-move for removed "$playerId" failed', e);
        return;
      }
    }
    _log(
      'GameServer: force-move for removed "$playerId" hit attempt cap; '
      'turn may still be theirs',
    );
  }

  /// Handshake (audit M-17). Payload: `name`, `roomCode` (required,
  /// must match [roomCode] for every guest), and on reconnect
  /// `sessionToken`. A known in-room player id is only rebound when the
  /// token validates within the grace period; without a valid token the
  /// Phase 1 duplicate-id rejection applies. Wrong code/token: error
  /// packet + close, logged.
  void _handleHandshake(WebSocket ws, GamePacket packet) {
    if (_socketPlayerIds.containsKey(ws)) {
      _log(
        'GameServer: second handshake on bound connection '
        '("${_socketPlayerIds[ws]}") ignored',
      );
      return;
    }

    final id = packet.senderId;
    if (!isValidPlayerId(id)) {
      _log('GameServer: handshake with invalid player id "$id" rejected');
      _sendErrorAndClose(ws, 'Invalid player id');
      return;
    }

    final rawRoomCode = packet.payload['roomCode'];
    if (!roomCodeMatches(
      rawRoomCode is String ? rawRoomCode : null,
      _roomCode,
    )) {
      _log(
        'GameServer: handshake from "$id" with wrong/missing room code '
        'rejected',
      );
      _sendErrorAndClose(ws, 'Invalid room code');
      return;
    }

    final rawToken = packet.payload['sessionToken'];
    final presentedToken = rawToken is String && rawToken.isNotEmpty
        ? rawToken
        : null;
    final inRoom = _roomPlayerIds.contains(id);
    final isHostOrBot = id == _hostId || (_playerById(id)?.isBot ?? false);

    // Reconnect path: known seat + valid token. Also covers a client
    // reconnecting before the server noticed the old socket drop: the
    // old socket is unbound and closed, the new one takes the seat.
    if (inRoom && !isHostOrBot && presentedToken != null) {
      if (!_sessionTokens.validate(
        playerId: id,
        token: presentedToken,
        now: DateTime.now(),
      )) {
        _log(
          'GameServer: reconnect for "$id" with invalid/expired '
          'session token rejected',
        );
        _sendErrorAndClose(ws, 'Invalid session token');
        return;
      }
      final oldSocket = _clientSockets[id];
      if (oldSocket != null && !identical(oldSocket, ws)) {
        _socketPlayerIds.remove(oldSocket);
        oldSocket.close().catchError((Object e) {
          _log('GameServer: closing replaced socket for "$id" failed', e);
        });
      }
      _graceTimers.remove(id)?.cancel();
      _sessionTokens.markReconnected(id);
      _clientSockets[id] = ws;
      _socketPlayerIds[ws] = id;
      _log('GameServer: "$id" reconnected; seat rebound, resyncing');
      // Same token echoed back (not rotated): a lost ack can be retried
      // with the token the client already holds.
      _sendHandshakeAck(ws, id, presentedToken);
      _broadcastPlayerEvent(id, 'rejoined');
      if (_engine.state.status == GameStatus.lobby) {
        _broadcastState(
          GameState(
            gameId: _gameId,
            status: GameStatus.lobby,
            rules: _rules,
            players: _players,
          ),
        );
      } else {
        _broadcastSanitizedState();
      }
      return;
    }

    // H-06: never overwrite a live registration. This also stops a client
    // claiming the host's id or a bot's id, since both are in _players,
    // and a disconnected in-game seat claimed without its token.
    if (isPlayerIdTaken(
      id,
      connectedPlayerIds: _clientSockets.keys,
      hostId: _hostId,
      existingPlayerIds: _roomPlayerIds,
    )) {
      _log(
        'GameServer: duplicate handshake for id "$id" rejected '
        '(no valid session token)',
      );
      _sendErrorAndClose(ws, 'Player id already connected');
      return;
    }

    if (_players.length >= maxPlayers ||
        _engine.state.status != GameStatus.lobby) {
      // Room full or already playing. (A lobby player who disconnected
      // was removed immediately, so their auto-reconnect lands here as
      // a fresh join with a fresh token while still in the lobby.)
      _log(
        'GameServer: handshake from "$id" rejected: room full or '
        'game in progress',
      );
      _sendErrorAndClose(ws, 'Room is full or game already in progress');
      return;
    }

    final rawName = packet.payload['name'];
    var name = rawName is String ? rawName.trim() : '';
    if (name.isEmpty) name = 'Player';
    if (name.length > 32) name = name.substring(0, 32);

    // Bind this socket to the id for the life of the connection.
    _clientSockets[id] = ws;
    _socketPlayerIds[ws] = id;
    _players.add(Player(id: id, name: name, avatarIndex: _players.length % 6));
    final token = _sessionTokens.issue(id, now: DateTime.now());
    _sendHandshakeAck(ws, id, token);

    _broadcastState(
      GameState(
        gameId: _gameId,
        status: GameStatus.lobby,
        rules: _rules,
        players: _players,
      ),
    );
  }

  /// Dispatches a packet from an authenticated (bound) connection.
  /// [boundId] is the only actor identity ever used.
  void _handleBoundPacket(
    WebSocket ws,
    String boundId,
    GamePacket packet,
    ChatRateLimiter chatLimiter,
  ) {
    switch (packet.type) {
      case PacketType.playCard:
        final cardId = packet.payload['cardId'];
        if (cardId is! String || cardId.isEmpty) {
          _log(
            'GameServer: playCard without cardId from '
            '"$boundId" dropped',
          );
          return;
        }
        CardColor? chosenColor;
        final chosenColorRaw = packet.payload['chosenColor'];
        if (chosenColorRaw != null) {
          if (chosenColorRaw is! String) {
            _log(
              'GameServer: playCard with non-string chosenColor '
              'from "$boundId" dropped',
            );
            return;
          }
          try {
            chosenColor = CardColor.values.byName(chosenColorRaw);
          } catch (e) {
            _log(
              'GameServer: playCard with unknown chosenColor '
              '"$chosenColorRaw" from "$boundId" dropped',
              e,
            );
            return;
          }
        }
        handlePlayCard(
          playerId: boundId,
          cardId: cardId,
          chosenWildColor: chosenColor,
        );
        break;

      case PacketType.drawCard:
        handleDrawCard(playerId: boundId);
        break;

      case PacketType.passTurn:
        handlePassTurn(playerId: boundId);
        break;

      case PacketType.callUno:
        handleCallUno(playerId: boundId);
        break;

      case PacketType.catchUno:
        final targetId = packet.payload['targetId'];
        if (targetId is! String || targetId.isEmpty) {
          _log(
            'GameServer: catchUno without targetId from '
            '"$boundId" dropped',
          );
          return;
        }
        handleCatchUno(challengerId: boundId, targetPlayerId: targetId);
        break;

      // Phase 2 house rules. Actor is always boundId; payload is
      // type-checked by HouseRulePayload.parse and the engine revalidates
      // legality (StateError -> error packet to the sender, no broadcast).
      case PacketType.jumpIn:
      case PacketType.playDouble:
      case PacketType.react:
      case PacketType.declineReaction:
        final parsed = HouseRulePayload.parse(packet.type, packet.payload);
        if (!parsed.isValid) {
          _log(
            'GameServer: ${packet.type.name} from "$boundId" dropped '
            '(${parsed.invalidReason})',
          );
          _sendError(ws, 'Invalid ${packet.type.name} payload');
          return;
        }
        final accepted = switch (packet.type) {
          PacketType.jumpIn => handleJumpIn(
            playerId: boundId,
            cardId: parsed.cardId!,
            chosenWildColor: parsed.chosenColor,
          ),
          PacketType.playDouble => handlePlayDouble(
            playerId: boundId,
            cardId1: parsed.cardId!,
            cardId2: parsed.cardId2!,
          ),
          PacketType.react => handleReaction(
            playerId: boundId,
            cardId: parsed.cardId,
            challenge: parsed.challenge,
          ),
          _ => handleDeclineReaction(playerId: boundId),
        };
        if (!accepted) {
          _sendError(ws, '${packet.type.name} rejected');
        }
        break;

      case PacketType.acknowledgeRules:
        acknowledgeRules(boundId);
        break;

      case PacketType.chatMessage:
        _handleClientChat(boundId, packet, chatLimiter);
        break;

      // Host-only actions. The real host has no socket and calls the server
      // directly, so in practice no client can pass this check; it exists so
      // a future host-as-client flow stays host-gated and no guest can
      // restart the match or force dealing.
      case PacketType.rematch:
        if (boundId != _hostId) {
          _log('GameServer: rematch from non-host "$boundId" ignored');
          return;
        }
        startRematch();
        break;

      case PacketType.startDealing:
        if (boundId != _hostId) {
          _log('GameServer: startDealing from non-host "$boundId" ignored');
          return;
        }
        triggerStartDealing();
        break;

      // Server-originated or unsupported-from-client types. Wild color is
      // carried on playCard (chosenColor), so selectWildColor needs no
      // separate handling.
      case PacketType.handshake:
      case PacketType.handshakeAck:
      case PacketType.stateUpdate:
      case PacketType.selectWildColor:
      case PacketType.playerLeft:
      case PacketType.error:
        _log(
          'GameServer: ${packet.type.name} from client '
          '"$boundId" ignored',
        );
        break;
    }
  }

  /// H-07: client chat. Sender id/name and recipient name are derived from
  /// the bound session and the room's player list; client-supplied names
  /// are ignored. Text is trimmed and truncated to
  /// [kMaxChatMessageLength] chars, blank text is dropped, the private
  /// recipient must be a player in the room, and each connection is rate
  /// limited (see [ChatRateLimiter]: 5 messages / 3s).
  void _handleClientChat(
    String boundId,
    GamePacket packet,
    ChatRateLimiter chatLimiter,
  ) {
    final rawText = packet.payload['text'];
    final text = sanitizeChatText(rawText is String ? rawText : null);
    if (text == null) return;

    final rawRecipient = packet.payload['recipientId'];
    if (rawRecipient != null && rawRecipient is! String) {
      _log(
        'GameServer: chat with non-string recipientId from '
        '"$boundId" dropped',
      );
      return;
    }
    final recipientId = rawRecipient as String?;
    if (!isValidChatRecipient(recipientId, playerIds: _roomPlayerIds)) {
      _log(
        'GameServer: chat from "$boundId" to unknown recipient '
        '"$recipientId" dropped',
      );
      return;
    }

    if (!chatLimiter.tryAcquire(DateTime.now())) {
      _log('GameServer: chat rate limit hit for "$boundId", dropped');
      return;
    }

    final senderName = _playerById(boundId)?.name ?? 'Player';
    final isBroadcast =
        recipientId == null || recipientId == kChatBroadcastRecipientId;
    final recipientName = isBroadcast
        ? 'All'
        : (_playerById(recipientId)?.name ?? 'Player');

    final outPacket = GamePacket(
      type: PacketType.chatMessage,
      senderId: boundId,
      payload: {
        'text': text,
        'senderName': senderName,
        'recipientId': recipientId,
        'recipientName': recipientName,
      },
    );
    final chatData = {
      'senderId': boundId,
      'senderName': senderName,
      'recipientId': recipientId,
      'recipientName': recipientName,
      'text': text,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    if (isBroadcast) {
      _broadcastPacket(outPacket);
      _chatController.add(chatData);
    } else if (recipientId == _hostId) {
      _chatController.add(chatData);
    } else {
      final targetSocket = _clientSockets[recipientId];
      if (targetSocket == null) {
        // Recipient is in the room but has no socket (a bot): undeliverable.
        _log(
          'GameServer: private chat from "$boundId" to '
          'socket-less recipient "$recipientId" dropped',
        );
        return;
      }
      try {
        targetSocket.add(outPacket.serialize());
      } catch (e) {
        _log('GameServer: private chat send to "$recipientId" failed', e);
      }
    }
  }

  // --- Authoritative Game Actions (Called by Host local UI or by Client packets) ---

  void handlePlayCard({
    required String playerId,
    required String cardId,
    CardColor? chosenWildColor,
  }) {
    try {
      _engine.playCard(
        playerId: playerId,
        cardId: cardId,
        chosenWildColor: chosenWildColor,
      );
      _broadcastSanitizedState();
      _checkBotTurn();
    } catch (e) {
      _log('GameServer: playCard for "$playerId" rejected', e);
    }
  }

  void handleDrawCard({required String playerId}) {
    try {
      _engine.drawCard(playerId: playerId);
      _broadcastSanitizedState();
      _checkBotTurn();
    } catch (e) {
      _log('GameServer: drawCard for "$playerId" rejected ($e)');
    }
  }

  /// Passes after a standard draw left a playable card pending
  /// (state.drawnCardId). Broadcasts and continues bot turns like any
  /// other turn-ending action.
  void handlePassTurn({required String playerId}) {
    try {
      _engine.passTurn(playerId: playerId);
      _broadcastSanitizedState();
      _checkBotTurn();
    } catch (e) {
      _log('GameServer: passTurn for "$playerId" rejected ($e)');
    }
  }

  void handleCallUno({required String playerId}) {
    try {
      _engine.callUno(playerId: playerId);
      _broadcastSanitizedState();
    } catch (e) {
      _log('GameServer: callUno for "$playerId" rejected', e);
    }
  }

  void handleCatchUno({
    required String challengerId,
    required String targetPlayerId,
  }) {
    try {
      _engine.catchUno(
        challengerId: challengerId,
        targetPlayerId: targetPlayerId,
      );
      _broadcastSanitizedState();
    } catch (e) {
      _log(
        'GameServer: catchUno by "$challengerId" on '
        '"$targetPlayerId" rejected',
        e,
      );
    }
  }

  /// Broadcast + continue bot play after any turn-affecting action.
  /// [_checkBotTurn] covers the next bot's turn, a bot owing a pending
  /// reaction, and a possible bot jump-in.
  void _afterAuthoritativeAction() {
    _broadcastSanitizedState();
    _checkBotTurn();
  }

  // --- Phase 2 house-rule actions ---
  // Called by the host UI in-process (playerId = host) or by the packet
  // dispatcher with the connection's BOUND id. Each returns true when the
  // engine accepted the action (state broadcast, bots continued); on a
  // StateError from the engine it logs, returns false, and broadcasts
  // nothing, so the dispatcher can send the guest an error packet.

  /// Jump in out of turn with a card identical to the top discard.
  bool handleJumpIn({
    required String playerId,
    required String cardId,
    CardColor? chosenWildColor,
  }) {
    if (cardId.isEmpty) return false;
    try {
      _engine.jumpIn(
        playerId: playerId,
        cardId: cardId,
        chosenWildColor: chosenWildColor,
      );
    } catch (e) {
      _log('GameServer: jumpIn for "$playerId" rejected ($e)');
      return false;
    }
    _afterAuthoritativeAction();
    return true;
  }

  /// Play a matching number pair together (doublePlay).
  bool handlePlayDouble({
    required String playerId,
    required String cardId1,
    required String cardId2,
  }) {
    if (cardId1.isEmpty || cardId2.isEmpty || cardId1 == cardId2) {
      return false;
    }
    try {
      _engine.playDouble(
        playerId: playerId,
        cardId1: cardId1,
        cardId2: cardId2,
      );
    } catch (e) {
      _log('GameServer: playDouble for "$playerId" rejected ($e)');
      return false;
    }
    _afterAuthoritativeAction();
    return true;
  }

  /// Answer a pending reaction: [cardId] for a skip bounce / reverse
  /// deflection, or `challenge: true` to challenge a wild +4.
  bool handleReaction({
    required String playerId,
    String? cardId,
    bool? challenge,
  }) {
    if ((cardId == null || cardId.isEmpty) && challenge != true) {
      return false;
    }
    try {
      _engine.reactToPending(
        playerId: playerId,
        cardId: cardId,
        challenge: challenge ?? false,
      );
    } catch (e) {
      _log('GameServer: react for "$playerId" rejected ($e)');
      return false;
    }
    _afterAuthoritativeAction();
    return true;
  }

  /// Decline a pending reaction (accept the skip / penalty / +4).
  bool handleDeclineReaction({required String playerId}) {
    try {
      _engine.declineReaction(playerId: playerId);
    } catch (e) {
      _log('GameServer: declineReaction for "$playerId" rejected ($e)');
      return false;
    }
    _afterAuthoritativeAction();
    return true;
  }

  /// Central bot scheduler, called after every authoritative action.
  /// Handles, in priority order:
  /// 1. a pending reaction owed by a bot (skip bounce / reverse
  ///    deflection / wild challenge) — the turn cannot move until it
  ///    resolves, whatever the game status;
  /// 2. a possible bot jump-in on the new top card (separate timer, so
  ///    it can race the current player's thinking time);
  /// 3. the current player's turn, if that player is a bot.
  /// Eliminated (mercy rule) bots are never scheduled; the engine's turn
  /// order already skips them.
  void _checkBotTurn() {
    _botTimer?.cancel();
    final state = _engine.state;

    // 1. Pending reaction.
    if (state.pendingReactionType != null) {
      _botJumpInTimer?.cancel();
      // The reaction closes the jump-in window on this top card; a
      // bounce/deflection play creates a new top card with its own.
      _jumpInConsideredTopKey = _topCardKey(state);
      final reactor = state.pendingReactionPlayerId == null
          ? null
          : _playerById(state.pendingReactionPlayerId!);
      if (reactor == null || !reactor.isBot || reactor.isEliminated) {
        // Human reactor: their UI timer declines, and the server-side
        // reaction timeout (see _syncReactionTimeout) is the backstop.
        return;
      }
      if (state.status != GameStatus.playing &&
          state.status != GameStatus.challengePending) {
        return;
      }
      _scheduleBotReaction(reactor, state.pendingReactionType!);
      return;
    }

    if (state.status != GameStatus.playing) {
      _botJumpInTimer?.cancel();
      return;
    }

    // 2. Bot jump-in opportunity on the current top card.
    _maybeScheduleBotJumpIn(state);

    // 3. Current bot's turn.
    final current = state.currentTurnPlayer;
    if (current == null || !current.isBot || current.isEliminated) return;
    _scheduleBotTurn(current.id);
  }

  void _scheduleBotTurn(String botId) {
    final delay = 3200 + _random.nextInt(800);
    _botTimer = Timer(Duration(milliseconds: delay), () {
      final state = _engine.state;
      if (state.status != GameStatus.playing) return;
      if (state.pendingReactionType != null) {
        // A reaction appeared while this bot was thinking (e.g. a human
        // jumped in with a Skip): hand over to the reaction scheduler.
        _checkBotTurn();
        return;
      }
      final bot = state.currentTurnPlayer;
      if (bot == null || !bot.isBot || bot.isEliminated || bot.id != botId) {
        return;
      }

      var failed = false;
      try {
        _executeBotMove(bot);
      } catch (e) {
        failed = true;
        _log('GameServer: bot move for "${bot.id}" failed ($e)');
        // Last-resort unstick: if a drawn card is still pending for this
        // bot, pass so the turn can move on instead of looping on it.
        // (With drawnCardMustPlay the pass itself is illegal and throws;
        // _resolveBotDrawnCard plays the card instead, so reaching here
        // with must-play means something else is wrong — do not spin.)
        try {
          if (_engine.state.drawnCardId != null &&
              !_engine.state.drawnCardMustPlay &&
              _engine.state.currentTurnPlayer?.id == bot.id) {
            _engine.passTurn(playerId: bot.id);
            failed = false;
          }
        } catch (e2) {
          _log(
            'GameServer: bot passTurn for "${bot.id}" '
            'also failed ($e2)',
          );
        }
      }

      _broadcastSanitizedState();
      // Continue the bot loop (next bot, bot reaction, or same bot still
      // drawing under drawUntilMatch). If the move failed and it is
      // still this bot's turn, do NOT reschedule: retrying the same
      // failing move forever would spin the loop.
      if (failed &&
          _engine.state.pendingReactionType == null &&
          _engine.state.currentTurnPlayer?.id == bot.id) {
        _log(
          'GameServer: bot "${bot.id}" stuck after failed move; '
          'not rescheduling bot turn',
        );
        return;
      }
      _checkBotTurn();
    });
  }

  /// Schedules a bot's answer to a pending reaction after a short
  /// "thinking" delay, revalidating that the same reaction is still
  /// pending when the timer fires.
  void _scheduleBotReaction(Player reactor, String reactionType) {
    final reactorId = reactor.id;
    final sourceId = _engine.state.pendingReactionSourceId;
    final delay = 900 + _random.nextInt(700);
    _botTimer = Timer(Duration(milliseconds: delay), () {
      final state = _engine.state;
      if (state.pendingReactionType != reactionType ||
          state.pendingReactionPlayerId != reactorId ||
          state.pendingReactionSourceId != sourceId) {
        return; // Resolved/replaced meanwhile; its own path reschedules.
      }
      final bot = _playerById(reactorId);
      if (bot == null || !bot.isBot || bot.isEliminated) return;

      try {
        _executeBotReaction(bot, reactionType, sourceId);
      } catch (e) {
        _log(
          'GameServer: bot reaction ($reactionType) for '
          '"${bot.id}" failed ($e); declining to unstick',
        );
        try {
          _engine.declineReaction(playerId: bot.id);
        } catch (e2) {
          _log(
            'GameServer: bot declineReaction for "${bot.id}" '
            'also failed ($e2); reaction timeout will resolve it',
          );
          _broadcastSanitizedState();
          return;
        }
      }
      _broadcastSanitizedState();
      _checkBotTurn();
    });
  }

  /// One bot reaction decision:
  /// - skipBounce: bounce with a Skip ~80% of the time, else decline.
  /// - reverseDeflection: deflect with a Reverse ~80%, else decline.
  /// - wildChallenge: challenge with probability rising with the source
  ///   player's hand size (~40% against a 5-card hand: a big hand makes
  ///   an illegal +4 more likely), else decline/accept the +4.
  void _executeBotReaction(Player bot, String reactionType, String? sourceId) {
    switch (reactionType) {
      case 'skipBounce':
        final skip = _reactionCard(bot, CardType.skip);
        if (skip != null && _random.nextDouble() < 0.8) {
          _engine.reactToPending(playerId: bot.id, cardId: skip.id);
          _callUnoIfDownToOne(bot.id);
        } else {
          _engine.declineReaction(playerId: bot.id);
        }
        break;
      case 'reverseDeflection':
        final reverse = _reactionCard(bot, CardType.reverse);
        if (reverse != null && _random.nextDouble() < 0.8) {
          _engine.reactToPending(playerId: bot.id, cardId: reverse.id);
          _callUnoIfDownToOne(bot.id);
        } else {
          _engine.declineReaction(playerId: bot.id);
        }
        break;
      case 'wildChallenge':
        final sourceHand =
            (sourceId == null ? null : _playerById(sourceId))?.hand.length ?? 0;
        // 0.20 + 0.04/card, capped: 1 card -> 24%, 5 -> 40%, 12+ -> 68%.
        final challengeProbability = (0.20 + 0.04 * sourceHand).clamp(
          0.0,
          0.68,
        );
        if (_random.nextDouble() < challengeProbability) {
          _engine.reactToPending(playerId: bot.id, challenge: true);
        } else {
          _engine.declineReaction(playerId: bot.id);
        }
        break;
      default:
        // Unknown reaction type: decline rather than stall the game.
        _log(
          'GameServer: unknown pending reaction "$reactionType"; '
          'bot "${bot.id}" declines',
        );
        _engine.declineReaction(playerId: bot.id);
        break;
    }
  }

  /// The bot's preferred reaction card of [type]: one matching the active
  /// color if held, otherwise any.
  UnoCard? _reactionCard(Player bot, CardType type) {
    UnoCard? fallback;
    for (final card in bot.hand) {
      if (card.type != type) continue;
      if (card.color == _engine.state.activeColor) return card;
      fallback ??= card;
    }
    return fallback;
  }

  void _callUnoIfDownToOne(String playerId) {
    final player = _playerById(playerId);
    if (player != null && player.hand.length == 1) {
      try {
        _engine.callUno(playerId: playerId);
      } catch (e) {
        _log('GameServer: bot callUno for "$playerId" rejected', e);
      }
    }
  }

  /// Identity of the current top card for jump-in purposes. The discard
  /// count distinguishes successive plays of otherwise identical cards.
  String? _topCardKey(GameState state) {
    final top = state.topDiscardCard;
    if (top == null) return null;
    return '${top.id}:${state.discardPile.length}';
  }

  /// Considers (once per top-card change) whether a non-current bot
  /// jumps in with a card identical to the top discard. ~50% of
  /// opportunities are taken, after a 1.2-2.2s delay so a human current
  /// player (or a human jump-in) can beat the bot to it. Guarded against
  /// loops by the once-per-top-card rule plus a 5s cooldown between bot
  /// jump-ins.
  void _maybeScheduleBotJumpIn(GameState state) {
    final topKey = _topCardKey(state);
    if (topKey == null || topKey == _jumpInConsideredTopKey) {
      // Same top card as last check: an intervening action (draw/pass/
      // reaction resolution) closes the jump-in window.
      _botJumpInTimer?.cancel();
      return;
    }
    // New top card: any jump-in timer for the old one is stale.
    _botJumpInTimer?.cancel();
    _jumpInConsideredTopKey = topKey;

    if (!state.rules.allowJumpIn) return;
    if (state.pendingDrawPenalty > 0) return;
    if (state.drawnCardId != null) return;
    final lastJumpIn = _lastBotJumpInAt;
    if (lastJumpIn != null &&
        DateTime.now().difference(lastJumpIn) < const Duration(seconds: 5)) {
      return;
    }

    final top = state.topDiscardCard!;
    final currentId = state.currentTurnPlayer?.id;
    final candidates = <(Player, UnoCard)>[];
    for (final player in state.players) {
      if (!player.isBot || player.isEliminated || player.id == currentId) {
        continue;
      }
      for (final card in player.hand) {
        if (_isIdenticalCard(card, top) &&
            _jumpInAllowedByColorLock(state, card)) {
          candidates.add((player, card));
          break;
        }
      }
    }
    if (candidates.isEmpty) return;
    if (_random.nextDouble() >= 0.5) return; // Bot lets it pass.

    final (bot, card) = candidates[_random.nextInt(candidates.length)];
    final delay = 1200 + _random.nextInt(1000);
    _botJumpInTimer = Timer(Duration(milliseconds: delay), () {
      final now = _engine.state;
      // Revalidate everything: the window may have closed meanwhile.
      if (now.status != GameStatus.playing ||
          now.pendingReactionType != null ||
          now.pendingDrawPenalty > 0 ||
          now.drawnCardId != null ||
          _topCardKey(now) != topKey ||
          now.currentTurnPlayer?.id == bot.id) {
        return;
      }
      final liveBot = _playerById(bot.id);
      if (liveBot == null ||
          !liveBot.isBot ||
          liveBot.isEliminated ||
          !liveBot.hand.any((c) => c.id == card.id)) {
        return;
      }
      try {
        _engine.jumpIn(
          playerId: bot.id,
          cardId: card.id,
          chosenWildColor: card.type.isWildCard
              ? (now.colorLockColor ?? _botBestWildColor(liveBot))
              : null,
        );
      } catch (e) {
        _log('GameServer: bot jumpIn for "${bot.id}" failed ($e)');
        // Keep the game moving if the current bot's timer was consumed.
        if (_botTimer?.isActive != true) _checkBotTurn();
        return;
      }
      _lastBotJumpInAt = DateTime.now();
      _callUnoIfDownToOne(bot.id);
      _broadcastSanitizedState();
      _checkBotTurn();
    });
  }

  /// Jump-in identity: same color, type and number. (Two wilds of the
  /// same type are identical; the chosen color is supplied separately.)
  bool _isIdenticalCard(UnoCard a, UnoCard b) =>
      a.color == b.color && a.type == b.type && a.numberValue == b.numberValue;

  bool _jumpInAllowedByColorLock(GameState state, UnoCard card) {
    final lock = state.colorLockColor;
    if (lock == null || state.colorLockTurnsRemaining <= 0) return true;
    // A wild can name the locked color; anything else must match it.
    return card.type.isWildCard || card.color == lock;
  }

  /// The bot's most frequent playable color (for a wild jump-in).
  CardColor _botBestWildColor(Player bot) {
    final counts = <CardColor, int>{};
    for (final card in bot.hand) {
      if (card.color.isPlayableColor) {
        counts[card.color] = (counts[card.color] ?? 0) + 1;
      }
    }
    var best = CardColor.red;
    var bestCount = -1;
    counts.forEach((color, count) {
      if (count > bestCount) {
        best = color;
        bestCount = count;
      }
    });
    return best;
  }

  /// Clears house-rule timers at match start/rematch and marks the
  /// initial discard as already considered, so no bot jumps in on the
  /// opening card before anyone has played.
  void _resetHouseRuleTimers() {
    _botJumpInTimer?.cancel();
    _reactionTimeoutTimer?.cancel();
    _reactionTimeoutKey = null;
    _lastBotJumpInAt = null;
    _jumpInConsideredTopKey = _topCardKey(_engine.state);
  }

  /// Arms/cancels the 20s reaction auto-decline to match the current
  /// pending reaction. Called on every sanitized broadcast, so any path
  /// that creates, resolves or replaces a reaction keeps the timer in
  /// sync. The key pins the timer to one exact reaction (type + reactor
  /// + source + discard count): if that reaction is still pending when
  /// the timer fires, it is auto-declined and play continues.
  void _syncReactionTimeout() {
    final state = _engine.state;
    final type = state.pendingReactionType;
    final reactorId = state.pendingReactionPlayerId;
    if (type == null || reactorId == null) {
      _reactionTimeoutTimer?.cancel();
      _reactionTimeoutTimer = null;
      _reactionTimeoutKey = null;
      return;
    }
    final key =
        '$type|$reactorId|${state.pendingReactionSourceId}|'
        '${state.discardPile.length}';
    if (key == _reactionTimeoutKey &&
        (_reactionTimeoutTimer?.isActive ?? false)) {
      return; // Already armed for this exact reaction.
    }
    _reactionTimeoutTimer?.cancel();
    _reactionTimeoutKey = key;
    _reactionTimeoutTimer = Timer(reactionTimeout, () {
      final now = _engine.state;
      if (now.pendingReactionType != type ||
          now.pendingReactionPlayerId != reactorId ||
          _reactionTimeoutKey != key) {
        return; // Resolved or replaced meanwhile.
      }
      _log(
        'GameServer: reaction $type for "$reactorId" timed out '
        'after ${reactionTimeout.inSeconds}s; auto-declining',
      );
      handleDeclineReaction(playerId: reactorId);
    });
  }

  /// One bot decision step. May draw and then immediately resolve the
  /// drawn-card state in the same step, so a bot never sits on a pending
  /// [GameState.drawnCardId].
  void _executeBotMove(Player bot) {
    // A drawn card is already pending for this bot (e.g. set before this
    // timer was scheduled): resolve it instead of making a fresh move.
    if (_engine.state.drawnCardId != null) {
      _resolveBotDrawnCard(bot);
      return;
    }

    // Double play: sometimes shed a matching number pair together
    // (always when the pair empties the hand and wins the round).
    if (_maybeBotPlayDouble(bot)) return;

    final decision = _botAi.makeMove(
      botHand: bot.hand,
      topDiscardCard: _engine.state.topDiscardCard,
      activeColor: _engine.state.activeColor,
      pendingDrawPenalty: _engine.state.pendingDrawPenalty,
      rules: _engine.state.rules,
    );

    if (decision.shouldDraw || decision.cardToPlay == null) {
      _engine.drawCard(playerId: bot.id);
      // Standard draw of a playable card leaves drawnCardId pending with
      // the turn still on the bot: play it or pass now. Penalty draws and
      // unplayable standard draws advance the turn inside the engine, and
      // drawUntilMatch keeps the turn with no drawnCardId so the next bot
      // tick draws again / plays, exactly as before.
      final after = _engine.state;
      if (after.drawnCardId != null && after.currentTurnPlayer?.id == bot.id) {
        _resolveBotDrawnCard(after.currentTurnPlayer!);
      }
      return;
    }

    _playBotCard(bot.id, decision.cardToPlay!.id, decision.chosenWildColor);
  }

  /// If doublePlay is on and the bot holds a playable matching number
  /// pair, plays both cards together ~60% of the time (always if the
  /// pair empties the hand). Returns true if the pair was played.
  /// cardId1 is the card that legally plays on the current top/active
  /// color; cardId2 is its same-number partner.
  bool _maybeBotPlayDouble(Player bot) {
    final state = _engine.state;
    if (!state.rules.doublePlay || state.pendingDrawPenalty > 0) {
      return false;
    }
    final pair = _findBotDoublePair(bot, state);
    if (pair == null) return false;
    final winsRound = bot.hand.length == 2;
    if (!winsRound && _random.nextDouble() >= 0.6) return false;
    try {
      _engine.playDouble(
        playerId: bot.id,
        cardId1: pair.$1.id,
        cardId2: pair.$2.id,
      );
    } catch (e) {
      // Engine rejected the pair (e.g. stricter pair semantics than the
      // finder assumed): fall through to a normal single-card move
      // instead of failing the whole bot turn.
      _log('GameServer: bot playDouble for "${bot.id}" failed ($e)');
      return false;
    }
    _callUnoIfDownToOne(bot.id);
    return true;
  }

  (UnoCard, UnoCard)? _findBotDoublePair(Player bot, GameState state) {
    final top = state.topDiscardCard;
    final lock = state.colorLockTurnsRemaining > 0
        ? state.colorLockColor
        : null;
    final numbers = bot.hand
        .where((c) => c.type == CardType.number && c.numberValue != null)
        .toList();
    for (final first in numbers) {
      // First card must play on the active color or match the top
      // number, and respect an active color lock.
      final playable =
          first.color == state.activeColor ||
          (top != null &&
              top.type == CardType.number &&
              first.numberValue == top.numberValue);
      if (!playable) continue;
      if (lock != null && first.color != lock) continue;
      for (final second in numbers) {
        if (second.id == first.id || second.numberValue != first.numberValue) {
          continue;
        }
        // During a color lock only pair within the locked color, so the
        // second card cannot break the lock.
        if (lock != null && second.color != lock) continue;
        return (first, second);
      }
    }
    return null;
  }

  /// Plays [cardId] for the bot, then calls UNO if that left it with
  /// exactly one card. Order matters (audit H-02): calling UNO before the
  /// play, while the bot still holds 2 cards, is a no-op in the engine and
  /// left the bot catchable.
  void _playBotCard(String botId, String cardId, CardColor? chosenWildColor) {
    _engine.playCard(
      playerId: botId,
      cardId: cardId,
      chosenWildColor: chosenWildColor,
    );
    final after = _playerById(botId);
    if (after != null && after.hand.length == 1) {
      _engine.callUno(playerId: botId);
    }
  }

  /// Resolves a pending drawn card for [bot]: plays it if the bot AI finds
  /// it playable, otherwise passes. Exactly one of play/pass happens, so
  /// the drawn state cannot loop.
  void _resolveBotDrawnCard(Player bot) {
    final drawnCardId = _engine.state.drawnCardId;
    final drawnCard = bot.hand.where((c) => c.id == drawnCardId).firstOrNull;
    if (drawnCard == null) {
      // Pending id not in the bot's hand: pass to clear the state.
      _log(
        'GameServer: bot "${bot.id}" drawnCardId '
        '"$drawnCardId" not in hand; passing',
      );
      _engine.passTurn(playerId: bot.id);
      return;
    }

    // Ask the bot AI about the drawn card alone: shouldDraw means the
    // drawn card itself is not playable right now.
    final probe = _botAi.makeMove(
      botHand: [drawnCard],
      topDiscardCard: _engine.state.topDiscardCard,
      activeColor: _engine.state.activeColor,
      pendingDrawPenalty: _engine.state.pendingDrawPenalty,
      rules: _engine.state.rules,
    );
    // forcePlayDrawn (drawnCardMustPlay): passing is illegal, so play the
    // drawn card even if the probe would rather pass. A drawn wild gets
    // a chosen color below (locked color if a color lock is active).
    final mustPlay = _engine.state.drawnCardMustPlay;
    if (!mustPlay && (probe.shouldDraw || probe.cardToPlay == null)) {
      _engine.passTurn(playerId: bot.id);
      return;
    }

    var chosenWildColor = probe.chosenWildColor;
    if (drawnCard.type.isWildCard) {
      // The single-card probe cannot judge colors; borrow the full-hand
      // decision's wild color (bot AI picks its most frequent color).
      final fullHandDecision = _botAi.makeMove(
        botHand: bot.hand,
        topDiscardCard: _engine.state.topDiscardCard,
        activeColor: _engine.state.activeColor,
        pendingDrawPenalty: _engine.state.pendingDrawPenalty,
        rules: _engine.state.rules,
      );
      chosenWildColor =
          fullHandDecision.chosenWildColor ?? chosenWildColor ?? CardColor.red;
      final state = _engine.state;
      if (state.colorLockColor != null && state.colorLockTurnsRemaining > 0) {
        chosenWildColor = state.colorLockColor;
      }
    }

    _playBotCard(bot.id, drawnCard.id, chosenWildColor);
  }

  /// Sends state to UI stream and all client sockets
  void _broadcastState(GameState state) {
    _stateController.add(state);
    _clientSockets.forEach((playerId, socket) {
      try {
        final sanitizedData = state.toClientJson(playerId);
        final packet = GamePacket(
          type: PacketType.stateUpdate,
          senderId: kHostServerSenderId,
          payload: sanitizedData,
        );
        socket.add(packet.serialize());
      } catch (e) {
        _log('GameServer: state send to "$playerId" failed', e);
      }
    });
  }

  /// Broadcasts authoritative sanitized game state. Also keeps the
  /// reaction auto-decline timer in sync with whatever pending reaction
  /// the new state carries.
  void _broadcastSanitizedState() {
    _broadcastState(_engine.state);
    _syncReactionTimeout();
  }

  Future<void> stop() async {
    _isStopping = true;
    _botTimer?.cancel();
    _botJumpInTimer?.cancel();
    _reactionTimeoutTimer?.cancel();
    for (final timer in _graceTimers.values) {
      timer.cancel();
    }
    _graceTimers.clear();
    _removedTurnTimer?.cancel();
    _removedTurnTimer = null;
    _sessionTokens.clear();
    _discovery.stop();
    for (final ws in _clientSockets.values) {
      try {
        await ws.close();
      } catch (e) {
        _log('GameServer: closing client socket on stop failed', e);
      }
    }
    _clientSockets.clear();
    _socketPlayerIds.clear();
    await _httpServer?.close(force: true);
    _httpServer = null;
  }
}
