import 'dart:async';

import 'package:material_ui/material_ui.dart';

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

  /// Reconnect UX (M-15), driven by [GameClient.connectionStatus]:
  /// reconnecting shows "Reconnecting…", and the transition back to
  /// connected shows "Reconnected" briefly. A wrong-room-code
  /// rejection (error stream) is shown as a persistent banner instead
  /// of a snackbar that can be missed.
  bool _isReconnecting = false;
  bool _showReconnected = false;
  String? _fatalError;
  Timer? _reconnectedTimer;
  ClientConnectionStatus _lastConnectionStatus =
      ClientConnectionStatus.disconnected;

  String get _modeTag => switch (widget.connectionMode) {
    ConnectionMode.hotspot => 'HOTSPOT MODE',
    ConnectionMode.wifi => 'WI-FI MODE',
    // Honest label: Bluetooth tethering creates the network; the game
    // does not travel directly over Bluetooth.
    ConnectionMode.bluetooth => 'BLUETOOTH TETHERING',
  };

  @override
  void initState() {
    super.initState();
    _latestState = widget.client.currentState;
    _lastConnectionStatus = widget.client.connectionStatus.value;
    _isReconnecting =
        _lastConnectionStatus == ClientConnectionStatus.reconnecting;
    widget.client.connectionStatus.addListener(_onConnectionStatusChanged);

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
      final lower = error.toLowerCase();
      if (lower.contains('room code')) {
        setState(() {
          _fatalError =
              'Wrong room code. Leave this room and rejoin with the '
              "6-digit code shown on the host's screen.";
          _isReconnecting = false;
        });
      } else if (lower.contains('disconnect') ||
          lower.contains('reconnect') ||
          lower.contains('connection')) {
        // Covered by the connection-status banner; if reconnecting
        // ultimately fails the client reports it here once the status
        // is disconnected, which falls through to the snackbar below
        // on the next error. Show give-up messages immediately:
        if (widget.client.connectionStatus.value ==
            ClientConnectionStatus.disconnected) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error), backgroundColor: GameColors.red),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error), backgroundColor: GameColors.red),
        );
      }
    });
  }

  void _onConnectionStatusChanged() {
    if (!mounted) return;
    final status = widget.client.connectionStatus.value;
    final wasReconnecting =
        _lastConnectionStatus == ClientConnectionStatus.reconnecting;
    _lastConnectionStatus = status;
    setState(() {
      _isReconnecting = status == ClientConnectionStatus.reconnecting;
      if (wasReconnecting && status == ClientConnectionStatus.connected) {
        _showReconnected = true;
        _reconnectedTimer?.cancel();
        _reconnectedTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _showReconnected = false);
        });
      } else if (_isReconnecting) {
        _showReconnected = false;
      }
    });
  }

  @override
  void dispose() {
    widget.client.connectionStatus.removeListener(_onConnectionStatusChanged);
    _clientSub?.cancel();
    _errorSub?.cancel();
    _reconnectedTimer?.cancel();
    super.dispose();
  }

  Widget _buildConnectionBanner() {
    if (_fatalError != null) {
      return _banner(
        icon: Icons.error_outline,
        color: GameColors.redLight,
        text: _fatalError!,
      );
    }
    if (_isReconnecting) {
      return _banner(
        icon: Icons.sync,
        color: Colors.amber,
        text:
            'Reconnecting… keep the host hotspot / Wi-Fi / Bluetooth '
            'tethering network on.',
        showSpinner: true,
      );
    }
    if (_showReconnected) {
      return _banner(
        icon: Icons.check_circle,
        color: GameColors.gold,
        text: 'Reconnected',
      );
    }
    return const SizedBox.shrink();
  }

  Widget _banner({
    required IconData icon,
    required Color color,
    required String text,
    bool showSpinner = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: GameColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.7), width: 1.4),
      ),
      child: Row(
        children: [
          if (showSpinner)
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            )
          else
            Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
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
          'WAITING FOR HOST ($_modeTag)',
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
                              widget.connectionMode == ConnectionMode.bluetooth
                                  ? 'CONNECTED VIA BLUETOOTH TETHERING'
                                  : 'CONNECTED TO HOST ($_modeTag)',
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

                _buildConnectionBanner(),

                if (widget.connectionMode == ConnectionMode.bluetooth) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'You are connected over the Bluetooth tethering '
                    'network. Bluetooth pairing alone does not carry '
                    'the game — keep tethering on until the match ends.',
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ],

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
