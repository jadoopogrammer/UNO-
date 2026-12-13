import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import '../../engine/bot_ai.dart';
import '../../engine/game_engine.dart';
import '../../models/card_color.dart';
import '../../models/game_rules.dart';
import '../../models/game_state.dart';
import '../../models/player.dart';
import '../discovery/lan_discovery.dart';
import '../packets/game_packet.dart';

class GameServer {
  final int port;
  final GameEngine _engine;
  final LanDiscovery _discovery;
  final BotAi _botAi;

  HttpServer? _httpServer;
  final Map<String, WebSocket> _clientSockets = {};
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
    final packet = GamePacket(
      type: PacketType.startDealing,
      senderId: _hostId,
    );
    _broadcastPacket(packet);
    _startDealingController.add(null);
  }

  void sendChatMessage({
    required String text,
    String? recipientId,
    required String senderName,
    required String recipientName,
  }) {
    final packet = GamePacket(
      type: PacketType.chatMessage,
      senderId: _hostId,
      payload: {
        'text': text,
        'senderName': senderName,
        'recipientId': recipientId,
        'recipientName': recipientName,
      },
    );

    final chatData = {
      'senderId': _hostId,
      'senderName': senderName,
      'recipientId': recipientId,
      'recipientName': recipientName,
      'text': text,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    if (recipientId == null || recipientId == 'ALL') {
      _broadcastPacket(packet);
      _chatController.add(chatData);
    } else {
      final targetSocket = _clientSockets[recipientId];
      targetSocket?.add(packet.serialize());
      _chatController.add(chatData);
    }
  }

  void _broadcastPacket(GamePacket packet) {
    final data = packet.serialize();
    for (final ws in _clientSockets.values) {
      try {
        ws.add(data);
      } catch (_) {}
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
  })  : _engine = engine ?? GameEngine(),
        _discovery = discovery ?? LanDiscovery(),
        _botAi = botAi ?? BotAi();

  Stream<GameState> get stateStream => _stateController.stream;
  GameState get currentState {
    if (_engine.state.status == GameStatus.playing ||
        _engine.state.status == GameStatus.gameOver) {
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
  bool get isGameStarted => _engine.state.status == GameStatus.playing;

  /// Starts the embedded host server in LOBBY mode and broadcasts UDP beacon
  Future<void> startLobby({
    required String hostPlayerName,
    required String hostPlayerId,
    required GameRules rules,
    required int maxPlayersLimit,
  }) async {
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
          ..write(jsonEncode({
            'gameId': _gameId,
            'hostName': _hostName,
            'players': _players.length,
            'maxPlayers': maxPlayers,
            'port': port,
            'status': currentState.status.name,
          }))
          ..close();
      }
    });

    _broadcastState(lobbyState);
  }

  void addBot({String? name}) {
    if (isGameStarted) return;
    if (_players.length >= maxPlayers) return;

    const botNames = [
      'Alex', 'Sophia', 'Zaid', 'Emma', 'Leo', 'Maya', 'Liam', 'Sara', 'Noah', 'Zara'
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
    final ws = _clientSockets.remove(playerId);
    ws?.close();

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

    _engine.startGame(
      gameId: _gameId,
      players: _players,
      rules: _rules,
    );

    _broadcastSanitizedState();
    _checkBotTurn();
    return true;
  }

  /// Starts a rematch with the previous round's 1st place winner taking the first turn
  bool startRematch() {
    if (_players.length < 2) return false;

    _readyPlayerIds.clear();
    _readyController.add(Set.unmodifiable(_readyPlayerIds));

    // Find the 1st position winner
    int startingIndex = 0;
    final winnerIndex = _engine.state.players.indexWhere(
        (p) => p.finishRank == 1 || p.id == _engine.state.winnerId);
    if (winnerIndex != -1) {
      startingIndex = winnerIndex;
    }

    _engine.startRematch(startingPlayerIndex: startingIndex);
    _broadcastSanitizedState();
    _checkBotTurn();
    return true;
  }

  void _handleNewClient(WebSocket ws) {
    String? assignedPlayerId;

    ws.listen((data) {
      try {
        final packet = GamePacket.deserialize(data as String);
        switch (packet.type) {
          case PacketType.handshake:
            if (_players.length >= maxPlayers ||
                _engine.state.status != GameStatus.lobby) {
              // Room full or already playing
              ws.add(GamePacket(
                type: PacketType.error,
                senderId: 'HOST_SERVER',
                payload: {'message': 'Room is full or game already in progress'},
              ).serialize());
              ws.close();
              return;
            }

            final name = packet.payload['name'] as String? ?? 'Player';
            final id = packet.senderId;
            assignedPlayerId = id;
            _clientSockets[id] = ws;

            // Add player to lobby
            final newPlayer = Player(
              id: id,
              name: name,
              avatarIndex: _players.length % 6,
            );
            _players.add(newPlayer);

            final lobbyState = GameState(
              gameId: _gameId,
              status: GameStatus.lobby,
              rules: _rules,
              players: _players,
            );
            _broadcastState(lobbyState);
            break;

          case PacketType.playCard:
            final cardId = packet.payload['cardId'] as String;
            final chosenColorStr = packet.payload['chosenColor'] as String?;
            final chosenColor = chosenColorStr != null
                ? CardColor.values.byName(chosenColorStr)
                : null;

            handlePlayCard(
              playerId: packet.senderId,
              cardId: cardId,
              chosenWildColor: chosenColor,
            );
            break;

          case PacketType.drawCard:
            handleDrawCard(playerId: packet.senderId);
            break;

          case PacketType.callUno:
            handleCallUno(playerId: packet.senderId);
            break;

          case PacketType.catchUno:
            final targetId = packet.payload['targetId'] as String;
            handleCatchUno(
              challengerId: packet.senderId,
              targetPlayerId: targetId,
            );
            break;

          case PacketType.acknowledgeRules:
            acknowledgeRules(packet.senderId);
            break;

          case PacketType.chatMessage:
            final text = packet.payload['text'] as String? ?? '';
            final senderName =
                packet.payload['senderName'] as String? ?? 'Player';
            final recipientId = packet.payload['recipientId'] as String?;
            final recipientName =
                packet.payload['recipientName'] as String? ?? 'All';

            final chatData = {
              'senderId': packet.senderId,
              'senderName': senderName,
              'recipientId': recipientId,
              'recipientName': recipientName,
              'text': text,
              'timestamp': DateTime.now().millisecondsSinceEpoch,
            };

            if (recipientId == null || recipientId == 'ALL') {
              _broadcastPacket(packet);
              _chatController.add(chatData);
            } else {
              final targetSocket = _clientSockets[recipientId];
              targetSocket?.add(packet.serialize());
              if (recipientId == _hostId) {
                _chatController.add(chatData);
              }
            }
            break;

          default:
            break;
        }
      } catch (_) {}
    }, onDone: () {
      if (assignedPlayerId != null) {
        _clientSockets.remove(assignedPlayerId);
        if (_engine.state.status == GameStatus.lobby) {
          _players.removeWhere((p) => p.id == assignedPlayerId);
          final lobbyState = GameState(
            gameId: _gameId,
            status: GameStatus.lobby,
            rules: _rules,
            players: _players,
          );
          _broadcastState(lobbyState);
        }
      }
    });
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
    } catch (_) {}
  }

  void handleDrawCard({required String playerId}) {
    try {
      _engine.drawCard(playerId: playerId);
      _broadcastSanitizedState();
      _checkBotTurn();
    } catch (_) {}
  }

  void handleCallUno({required String playerId}) {
    try {
      _engine.callUno(playerId: playerId);
      _broadcastSanitizedState();
    } catch (_) {}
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
    } catch (_) {}
  }

  void _checkBotTurn() {
    _botTimer?.cancel();
    final current = _engine.state.currentTurnPlayer;
    if (current == null || !current.isBot) return;

    if (_engine.state.status != GameStatus.playing) return;

    final delay = 3200 + Random().nextInt(800);
    _botTimer = Timer(Duration(milliseconds: delay), () {
      if (_engine.state.status != GameStatus.playing) return;
      final bot = _engine.state.currentTurnPlayer;
      if (bot == null || !bot.isBot) return;

      final decision = _botAi.makeMove(
        botHand: bot.hand,
        topDiscardCard: _engine.state.topDiscardCard,
        activeColor: _engine.state.activeColor,
        pendingDrawPenalty: _engine.state.pendingDrawPenalty,
        rules: _engine.state.rules,
      );

      if (decision.shouldDraw || decision.cardToPlay == null) {
        _engine.drawCard(playerId: bot.id);
      } else {
        if (bot.hand.length == 2) {
          _engine.callUno(playerId: bot.id);
        }
        _engine.playCard(
          playerId: bot.id,
          cardId: decision.cardToPlay!.id,
          chosenWildColor: decision.chosenWildColor,
        );
      }

      _broadcastSanitizedState();
      _checkBotTurn();
    });
  }

  /// Sends state to UI stream and all client sockets
  void _broadcastState(GameState state) {
    _stateController.add(state);
    _clientSockets.forEach((playerId, socket) {
      try {
        final sanitizedData = state.toClientJson(playerId);
        final packet = GamePacket(
          type: PacketType.stateUpdate,
          senderId: 'HOST_SERVER',
          payload: sanitizedData,
        );
        socket.add(packet.serialize());
      } catch (_) {}
    });
  }

  /// Broadcasts authoritative sanitized game state
  void _broadcastSanitizedState() {
    _broadcastState(_engine.state);
  }

  Future<void> stop() async {
    _botTimer?.cancel();
    _discovery.stop();
    for (final ws in _clientSockets.values) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _clientSockets.clear();
    await _httpServer?.close(force: true);
    _httpServer = null;
  }
}
