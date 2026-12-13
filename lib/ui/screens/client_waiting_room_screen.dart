import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/connection_mode.dart';
import '../../models/game_state.dart';
import '../../network/client/game_client.dart';
import '../theme/game_colors.dart';
import '../theme/royal_widgets.dart';
import 'game_screen.dart';

class ClientWaitingRoomScreen extends StatefulWidget {
  final GameClient client;
  final String hostAddress;
  final String playerName;
  final ConnectionMode connectionMode;

  const ClientWaitingRoomScreen({
    super.key,
    required this.client,
    required this.hostAddress,
    required this.playerName,
    this.connectionMode = ConnectionMode.hotspot,
  });

  @override
  State<ClientWaitingRoomScreen> createState() =>
      _ClientWaitingRoomScreenState();
}

class _ClientWaitingRoomScreenState extends State<ClientWaitingRoomScreen> {
  StreamSubscription<GameState>? _clientSub;
  StreamSubscription<String>? _errorSub;
  GameState? _latestState;

  @override
  void initState() {
    super.initState();
    _latestState = widget.client.currentState;

    _clientSub = widget.client.stateStream.listen((state) {
      if (!mounted) return;
      setState(() => _latestState = state);

      // When the host starts the match, automatically transition to the GameScreen!
      if (state.status == GameStatus.playing) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => GameScreen(
              client: widget.client,
              localPlayerId: widget.client.localPlayerId,
              localPlayerName: widget.playerName,
              rules: state.rules,
              playerCount: state.players.length,
            ),
          ),
        );
      }
    });

    _errorSub = widget.client.errorStream.listen((error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: GameColors.red),
      );
    });
  }

  @override
  void dispose() {
    _clientSub?.cancel();
    _errorSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final players = _latestState?.players ?? [];

    Color modeColor;
    IconData modeIcon;

    switch (widget.connectionMode) {
      case ConnectionMode.hotspot:
        modeColor = GameColors.accentGold;
        modeIcon = Icons.wifi_tethering;
        break;
      case ConnectionMode.wifi:
        modeColor = GameColors.goldLight;
        modeIcon = Icons.wifi;
        break;
      case ConnectionMode.bluetooth:
        modeColor = GameColors.blue;
        modeIcon = Icons.bluetooth;
        break;
    }

    return Scaffold(
      backgroundColor: GameColors.background,
      appBar: AppBar(
        backgroundColor: GameColors.surfaceDark,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () {
            widget.client.disconnect();
            Navigator.of(context).pop();
          },
        ),
        title: Text(
          'WAITING FOR HOST (${widget.connectionMode.shortTag})',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.1,
          ),
        ),
      ),
      body: RoyalBackground(
        showFrame: false,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Connection Header Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        GameColors.surfaceElevated,
                        GameColors.surfaceDark,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: modeColor, width: 1.6),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: modeColor.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(modeIcon, color: modeColor, size: 24),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CONNECTED TO HOST (${widget.connectionMode.shortTag})',
                              style: TextStyle(
                                color: modeColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.hostAddress,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // 2. Waiting status banner with animated spinner
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: GameColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: GameColors.goldLight,
                        ),
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Host is preparing the game. The match will start automatically...',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 3. Players List
                Text(
                  'PLAYERS IN LOBBY (${players.length})',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),

                const SizedBox(height: 12),

                Expanded(
                  child: players.isEmpty
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: GameColors.goldLight,
                          ),
                        )
                      : ListView.separated(
                          itemCount: players.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final player = players[index];
                            final isMe =
                                player.id == widget.client.localPlayerId;

                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: GameColors.surfaceDark.withValues(
                                  alpha: 0.92,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isMe
                                      ? GameColors.accentGold
                                      : GameColors.surfaceBorder,
                                  width: isMe ? 1.6 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: player.isHost
                                        ? GameColors.accentGold
                                        : GameColors.unoRainbow[index %
                                              GameColors.unoRainbow.length],
                                    child: Icon(
                                      player.isHost
                                          ? Icons.military_tech
                                          : player.isBot
                                          ? Icons.smart_toy
                                          : Icons.person,
                                      color: player.isHost
                                          ? Colors.black
                                          : Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Text(
                                      isMe
                                          ? '${player.name} (You)'
                                          : player.name,
                                      style: TextStyle(
                                        color: isMe
                                            ? GameColors.goldLight
                                            : Colors.white,
                                        fontSize: 15,
                                        fontWeight: isMe
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                  if (player.isHost)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: GameColors.accentGold,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'HOST',
                                        style: TextStyle(
                                          color: Colors.black,
                                          fontSize: 9,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 4. Leave Button
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton(
                    onPressed: () {
                      widget.client.disconnect();
                      Navigator.of(context).pop();
                    },
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(
                        color: GameColors.redLight,
                        width: 1.4,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'LEAVE ROOM',
                      style: TextStyle(
                        color: GameColors.redLight,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
