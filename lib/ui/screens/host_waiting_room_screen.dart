import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../models/connection_mode.dart';
import '../../models/game_rules.dart';
import '../../models/game_state.dart';
import '../../network/hardware_manager.dart';
import '../../network/server/game_server.dart';
import '../theme/game_colors.dart';
import '../theme/royal_widgets.dart';
import 'game_screen.dart';

class HostWaitingRoomScreen extends StatefulWidget {
  final String hostName;
  final GameRules rules;
  final int maxPlayers;
  final ConnectionMode connectionMode;

  const HostWaitingRoomScreen({
    super.key,
    required this.hostName,
    required this.rules,
    required this.maxPlayers,
    this.connectionMode = ConnectionMode.hotspot,
  });

  @override
  State<HostWaitingRoomScreen> createState() => _HostWaitingRoomScreenState();
}

class _HostWaitingRoomScreenState extends State<HostWaitingRoomScreen> {
  late final GameServer _server;
  StreamSubscription<GameState>? _serverSub;
  Timer? _hardwareCheckTimer;
  String _localIp = 'Fetching IP...';
  late final String _hostId;
  bool _isHardwareReady = false;

  List<HotspotDevice> _hotspotDevices = [];
  List<BluetoothPeer> _bluetoothPeers = [];
  bool _isScanningPeers = false;

  /// Typed Bluetooth state for the paired-device list (M-06/M-09):
  /// null until the first check completes. Each status gets its own
  /// explanation/action in the UI instead of one generic empty list.
  HardwareStatus? _bluetoothStatus;
  String? _bluetoothMessage;
  bool _bluetoothPermissionRequested = false;

  /// True once the match has started and this screen hands the running
  /// server to the GameScreen; dispose() must not stop it then.
  bool _handedOffToGame = false;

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
    HardwareManager.acquireMulticastLock();
    _hostId = 'host_${DateTime.now().millisecondsSinceEpoch}';
    _server = GameServer();
    _initServer();
    _fetchLocalIp();
    _checkHardwareState();
    _fetchDetectedDevices();

    _hardwareCheckTimer = Timer.periodic(const Duration(milliseconds: 1500), (
      _,
    ) {
      _fetchLocalIp();
      _checkHardwareState();
      _fetchDetectedDevices();
    });
  }

  Future<void> _checkHardwareState() async {
    bool ready = false;
    if (widget.connectionMode == ConnectionMode.hotspot) {
      final isEnabled = await HardwareManager.isHotspotEnabled();
      ready = isEnabled || _localIp.startsWith('192.168.43.');
    } else if (widget.connectionMode == ConnectionMode.bluetooth) {
      ready = await HardwareManager.isBluetoothEnabled();
    } else {
      ready = _localIp != '127.0.0.1' && _localIp != 'Fetching IP...';
    }

    if (mounted && _isHardwareReady != ready) {
      setState(() => _isHardwareReady = ready);
    }
  }

  Future<void> _fetchLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );

      if (widget.connectionMode == ConnectionMode.hotspot) {
        for (final interface in interfaces) {
          for (final addr in interface.addresses) {
            if (addr.address.startsWith('192.168.43.') ||
                addr.address.startsWith('192.168.44.') ||
                addr.address.startsWith('192.168.49.') ||
                addr.address.startsWith('192.168.50.')) {
              if (mounted) setState(() => _localIp = addr.address);
              return;
            }
          }
        }
      } else if (widget.connectionMode == ConnectionMode.bluetooth) {
        for (final interface in interfaces) {
          for (final addr in interface.addresses) {
            if (addr.address.startsWith('192.168.44.')) {
              if (mounted) setState(() => _localIp = addr.address);
              return;
            }
          }
        }
      }

      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          if (!addr.isLoopback) {
            if (mounted) {
              setState(() => _localIp = addr.address);
            }
            return;
          }
        }
      }
    } catch (e) {
      developer.log(
        'local IP lookup failed, using fallback: $e',
        name: 'uno.hostWaitingRoom',
      );
    }

    if (mounted) {
      if (widget.connectionMode == ConnectionMode.hotspot) {
        setState(() => _localIp = '192.168.43.1');
      } else if (widget.connectionMode == ConnectionMode.bluetooth) {
        setState(() => _localIp = '192.168.44.1');
      } else {
        setState(() => _localIp = '127.0.0.1');
      }
    }
  }

  Future<void> _fetchDetectedDevices() async {
    if (_isScanningPeers) return;

    if (widget.connectionMode == ConnectionMode.bluetooth) {
      // Ask for the Bluetooth permission once, before the first
      // paired-device list; the periodic refresh afterwards must not
      // re-prompt (the SCAN / Retry buttons request again explicitly).
      await _refreshBluetoothPeers(
        requestPermission: !_bluetoothPermissionRequested,
      );
      return;
    }

    _isScanningPeers = true;
    try {
      if (widget.connectionMode == ConnectionMode.hotspot) {
        final devices = await HardwareManager.getHotspotDevices();
        if (mounted) {
          setState(() => _hotspotDevices = devices);
        }
      }
    } catch (_) {
    } finally {
      _isScanningPeers = false;
      if (mounted) setState(() {});
    }
  }

  /// Loads the paired Bluetooth devices with typed status handling.
  /// With [requestPermission], the runtime permission is requested
  /// first (before showing the list); a denial is shown as its own
  /// state with an Open Settings action rather than an empty list.
  Future<void> _refreshBluetoothPeers({bool requestPermission = false}) async {
    if (_isScanningPeers) return;
    _isScanningPeers = true;
    if (mounted) setState(() {});

    try {
      HardwareStatus status;
      if (requestPermission) {
        _bluetoothPermissionRequested = true;
        status = await HardwareManager.requestBluetoothPermissions();
        if (status == HardwareStatus.ok) {
          // Permission granted is not the same as Bluetooth on.
          status = await HardwareManager.bluetoothStatus();
        }
      } else {
        // Periodic refresh never prompts, but re-checking the status
        // lets the UI recover by itself when the user turns Bluetooth
        // on or grants the permission in Settings.
        status = await HardwareManager.bluetoothStatus();
      }

      if (status == HardwareStatus.ok) {
        final result = await HardwareManager.pairedBluetoothDevices();
        if (mounted) {
          setState(() {
            _bluetoothStatus = result.status;
            _bluetoothMessage = result.message;
            _bluetoothPeers = result.value ?? const [];
          });
        }
      } else if (mounted) {
        setState(() {
          _bluetoothStatus = status;
          _bluetoothMessage = null;
          _bluetoothPeers = const [];
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _bluetoothStatus = HardwareStatus.error;
          _bluetoothMessage = e.toString();
          _bluetoothPeers = const [];
        });
      }
    } finally {
      _isScanningPeers = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _initServer() async {
    await _server.startLobby(
      hostPlayerName: widget.hostName,
      hostPlayerId: _hostId,
      rules: widget.rules,
      maxPlayersLimit: widget.maxPlayers,
    );

    _serverSub = _server.stateStream.listen((state) {
      if (!mounted) return;
      setState(() {});
    });
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    HardwareManager.releaseMulticastLock();
    _hardwareCheckTimer?.cancel();
    _serverSub?.cancel();
    // Starting the match replaces this screen with the GameScreen,
    // which keeps using this server — only stop it when the host
    // actually leaves the waiting room.
    if (!_handedOffToGame) {
      _server.stop();
    }
    super.dispose();
  }

  void _showAddBotDialog() {
    final botCount = _server.players.where((p) => p.isBot).length + 1;
    final botNameController = TextEditingController(text: 'Bot $botCount');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GameColors.surfaceDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.smart_toy, color: GameColors.goldLight),
            SizedBox(width: 8),
            Text(
              'ADD SMART BOT',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Customize Bot Name:',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: botNameController,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                filled: true,
                fillColor: GameColors.surfaceElevated,
                hintText: 'e.g. Alex, Champion',
                hintStyle: const TextStyle(color: Colors.white38),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'CANCEL',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GameColors.gold,
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              final name = botNameController.text.trim();
              Navigator.of(ctx).pop();
              _server.addBot(name: name.isNotEmpty ? name : null);
              setState(() {});
            },
            child: const Text(
              'ADD TO LOBBY',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _showRenameDialog(String playerId, String currentName) {
    final controller = TextEditingController(text: currentName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GameColors.surfaceDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'RENAME BOT',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            filled: true,
            fillColor: GameColors.surfaceElevated,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'CANCEL',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GameColors.goldLight,
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              _server.renamePlayer(playerId, controller.text);
              setState(() {});
            },
            child: const Text('SAVE'),
          ),
        ],
      ),
    );
  }

  void _startGame() {
    if (_server.players.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('At least 2 players are needed to start the game!'),
          backgroundColor: GameColors.red,
        ),
      );
      return;
    }

    final success = _server.startMatch();
    if (success) {
      _handedOffToGame = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => GameScreen(
            server: _server,
            localPlayerId: _hostId,
            localPlayerName: widget.hostName,
            rules: widget.rules,
            playerCount: _server.players.length,
          ),
        ),
      );
    }
  }

  Widget _buildDetectedDevicesCard(Color modeColor) {
    final clientVisitors = _server.clientVisitors;
    final players = _server.players;

    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GameColors.surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.radar, color: modeColor, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    widget.connectionMode == ConnectionMode.hotspot
                        ? 'HOTSPOT CONNECTED DEVICES'
                        : (widget.connectionMode == ConnectionMode.bluetooth
                              ? 'PAIRED BLUETOOTH DEVICES'
                              : 'DETECTED WI-FI DEVICES'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
              GestureDetector(
                onTap: () {
                  if (widget.connectionMode == ConnectionMode.bluetooth) {
                    _refreshBluetoothPeers(requestPermission: true);
                  } else {
                    _fetchDetectedDevices();
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      if (_isScanningPeers)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white70,
                          ),
                        )
                      else
                        const Icon(
                          Icons.refresh,
                          color: Colors.white70,
                          size: 14,
                        ),
                      const SizedBox(width: 4),
                      const Text(
                        'SCAN',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (widget.connectionMode == ConnectionMode.hotspot) ...[
            if (_hotspotDevices.isEmpty && clientVisitors.isEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: GameColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline, color: Colors.white38, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'No devices connected to hotspot yet.\nTell friends to connect Wi-Fi to your hotspot, then open UNO Master and tap "JOIN LOCAL GAME".',
                        style: TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              ..._hotspotDevices.map((dev) {
                final isJoined = players.any((p) => !p.isHost && !p.isBot);
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: GameColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: GameColors.gold.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.phone_android,
                        color: GameColors.gold,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Device: ${dev.ip}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'MAC: ${dev.mac}',
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isJoined
                              ? GameColors.gold.withValues(alpha: 0.2)
                              : GameColors.accentGold.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isJoined ? 'IN LOBBY ✅' : 'HOTSPOT READY',
                          style: TextStyle(
                            color: isJoined
                                ? GameColors.gold
                                : GameColors.accentGold,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              ...clientVisitors.entries
                  .where((e) => !_hotspotDevices.any((d) => d.ip == e.key))
                  .map((e) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: GameColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: GameColors.goldLight.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.wifi,
                            color: GameColors.goldLight,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Phone IP: ${e.key}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: GameColors.goldLight.withValues(
                                alpha: 0.2,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'UNO ACTIVE 🎮',
                              style: TextStyle(
                                color: GameColors.goldLight,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
            ],
          ] else if (widget.connectionMode == ConnectionMode.bluetooth) ...[
            if (_bluetoothStatus == HardwareStatus.noPermission) ...[
              _buildBluetoothStateBox(
                icon: Icons.bluetooth_disabled,
                message:
                    'Bluetooth permission is not granted, so paired '
                    'devices cannot be listed. Allow the Bluetooth '
                    'permission for UNO Master, then try again. '
                    '(Bluetooth is only used for tethering assist — '
                    'the game connects over the tethering network.)',
                actions: [
                  _bluetoothActionButton(
                    label: 'OPEN SETTINGS',
                    icon: Icons.settings,
                    onPressed: HardwareManager.openBluetoothSettings,
                  ),
                  _bluetoothActionButton(
                    label: 'RETRY',
                    icon: Icons.refresh,
                    onPressed: () =>
                        _refreshBluetoothPeers(requestPermission: true),
                  ),
                ],
              ),
            ] else if (_bluetoothStatus == HardwareStatus.unsupported) ...[
              _buildBluetoothStateBox(
                icon: Icons.bluetooth_disabled,
                message:
                    'Bluetooth is not supported on this device, so '
                    'Bluetooth tethering assist is unavailable. Host '
                    'with Personal Hotspot or Local Wi-Fi instead.',
                actions: const [],
              ),
            ] else if (_bluetoothStatus == HardwareStatus.error) ...[
              _buildBluetoothStateBox(
                icon: Icons.error_outline,
                message:
                    'Could not read paired Bluetooth devices'
                    '${_bluetoothMessage != null ? ': $_bluetoothMessage' : ''}. '
                    'You can still host: enable Bluetooth tethering '
                    'in settings and share the room code.',
                actions: [
                  _bluetoothActionButton(
                    label: 'RETRY',
                    icon: Icons.refresh,
                    onPressed: () =>
                        _refreshBluetoothPeers(requestPermission: true),
                  ),
                ],
              ),
            ] else if (_bluetoothStatus == HardwareStatus.unknown) ...[
              _buildBluetoothStateBox(
                icon: Icons.bluetooth_disabled,
                message:
                    'Bluetooth appears to be off. Turn Bluetooth on, '
                    'pair the phones, then enable "Bluetooth '
                    'Tethering" in Hotspot & tethering settings — '
                    'the game connects over that tethering network, '
                    'not directly over Bluetooth.',
                actions: [
                  _bluetoothActionButton(
                    label: 'OPEN SETTINGS',
                    icon: Icons.settings,
                    onPressed: HardwareManager.openBluetoothSettings,
                  ),
                  _bluetoothActionButton(
                    label: 'RETRY',
                    icon: Icons.refresh,
                    onPressed: () =>
                        _refreshBluetoothPeers(requestPermission: true),
                  ),
                ],
              ),
            ] else if (_bluetoothPeers.isEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: GameColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.bluetooth_searching,
                      color: Colors.white38,
                      size: 18,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'No paired Bluetooth devices found.\nPair phones in Android Bluetooth Settings, then turn on "Bluetooth Tethering" in Hotspot settings so they can join over the tethering network!',
                        style: TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              ..._bluetoothPeers.map((peer) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: GameColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: GameColors.blue.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.bluetooth,
                        color: GameColors.blue,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              peer.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              peer.address,
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: GameColors.blue.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'PAIRED',
                          style: TextStyle(
                            color: GameColors.blue,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Text(
                  'Paired is not the same as joined: friends connect '
                  'over the Bluetooth tethering network and enter the '
                  'room code to join this room.',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
            ],
          ] else ...[
            // Wi-Fi Mode
            if (clientVisitors.isEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: GameColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.wifi, color: Colors.white38, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Waiting for phones on this Wi-Fi router...\nTell friends on this same Wi-Fi to open UNO Master and tap "JOIN LOCAL GAME".',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              ...clientVisitors.entries.map((e) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: GameColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: GameColors.goldLight.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.wifi,
                        color: GameColors.goldLight,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Phone IP: ${e.key}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: GameColors.goldLight.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'CONNECTED 🎮',
                          style: TextStyle(
                            color: GameColors.goldLight,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBluetoothStateBox({
    required IconData icon,
    required String message,
    required List<Widget> actions,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GameColors.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: GameColors.blue.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: GameColors.blueLight, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }

  Widget _bluetoothActionButton({
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: GameColors.blue,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 14),
      label: Text(
        label,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
      ),
      onPressed: onPressed,
    );
  }

  /// Prominent room code (M-17): big gold digits the host reads out /
  /// shares; guests must enter it to join. Tap to copy.
  Widget _buildRoomCodeCard() {
    final roomCode = _server.roomCode;
    return GestureDetector(
      onTap: () {
        Clipboard.setData(ClipboardData(text: roomCode));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Room code copied!'),
            duration: Duration(seconds: 1),
          ),
        );
      },
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [GameColors.surfaceElevated, GameColors.surfaceDark],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: GameColors.gold.withValues(alpha: 0.65),
            width: 1.6,
          ),
          boxShadow: [
            BoxShadow(
              color: GameColors.gold.withValues(alpha: 0.25),
              blurRadius: 18,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.pin, color: GameColors.gold, size: 16),
                SizedBox(width: 6),
                Text(
                  'ROOM CODE',
                  style: TextStyle(
                    color: GameColors.goldLight,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.4,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              roomCode,
              style: const TextStyle(
                color: GameColors.gold,
                fontSize: 44,
                fontWeight: FontWeight.w900,
                letterSpacing: 10,
                fontFamily: GameColors.serif,
              ),
            ),
            const SizedBox(height: 2),
            const Text(
              'Share this code — friends enter it when joining. Tap to copy.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final players = _server.players;
    final canStart = players.length >= 2;

    Color modeColor;
    IconData modeIcon;
    String modeTitle;
    String modeGuidance;
    String settingsBtnLabel;
    VoidCallback settingsAction;

    switch (widget.connectionMode) {
      case ConnectionMode.hotspot:
        modeColor = GameColors.accentGold;
        modeIcon = Icons.wifi_tethering;
        modeTitle = 'MOBILE HOTSPOT HOST';
        modeGuidance = _isHardwareReady
            ? 'Mobile Hotspot is active! Tell friends to connect Wi-Fi to your hotspot and tap Join.'
            : 'Hotspot is NOT turned on yet! Tap below to open settings and turn on your phone hotspot.';
        settingsBtnLabel = _isHardwareReady
            ? 'HOTSPOT SETTINGS'
            : 'TURN ON MOBILE HOTSPOT NOW';
        settingsAction = HardwareManager.openHotspotSettings;
        break;
      case ConnectionMode.wifi:
        modeColor = GameColors.goldLight;
        modeIcon = Icons.wifi;
        modeTitle = 'LOCAL WI-FI HOST';
        modeGuidance = 'All phones on the same Wi-Fi router will automatically discover this room. Connected devices appear below!';
        settingsBtnLabel = 'WI-FI SETTINGS';
        settingsAction = HardwareManager.openWifiSettings;
        break;
      case ConnectionMode.bluetooth:
        modeColor = GameColors.blue;
        modeIcon = Icons.bluetooth;
        modeTitle = 'BLUETOOTH TETHERING HOST';
        modeGuidance = _isHardwareReady
            ? 'Bluetooth is ON. Enable "Bluetooth Tethering" so paired '
                  'phones join over the tethering network — the game '
                  'connects over that network, not directly over '
                  'Bluetooth. Share the room code below.'
            : 'Bluetooth is currently OFF! Tap below to turn on '
                  'Bluetooth, pair the phones, then enable Bluetooth '
                  'tethering.';
        settingsBtnLabel = _isHardwareReady
            ? 'TETHERING SETTINGS'
            : 'TURN ON BLUETOOTH NOW';
        settingsAction = _isHardwareReady
            ? HardwareManager.openHotspotSettings
            : HardwareManager.openBluetoothSettings;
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
            _server.stop();
            Navigator.of(context).pop();
          },
        ),
        title: Text(
          'HOST WAITING ROOM ($_modeTag)',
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
                // 1. Host Mode Info Card with Live Hardware State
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
                    border: Border.all(
                      color: _isHardwareReady
                          ? GameColors.gold.withValues(alpha: 0.5)
                          : GameColors.accentGold.withValues(alpha: 0.6),
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(
                                modeIcon,
                                color: _isHardwareReady
                                    ? GameColors.gold
                                    : GameColors.accentGold,
                                size: 22,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                modeTitle,
                                style: TextStyle(
                                  color: _isHardwareReady
                                      ? Colors.white
                                      : GameColors.accentGold,
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ),
                          // Live Hardware Status Badge
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: _isHardwareReady
                                  ? GameColors.gold.withValues(alpha: 0.2)
                                  : Colors.amber.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _isHardwareReady
                                    ? GameColors.gold
                                    : Colors.amber,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _isHardwareReady
                                      ? Icons.check_circle
                                      : Icons.warning_amber,
                                  color: _isHardwareReady
                                      ? GameColors.gold
                                      : Colors.amber,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _isHardwareReady ? 'READY' : 'NOT READY',
                                  style: TextStyle(
                                    color: _isHardwareReady
                                        ? GameColors.gold
                                        : Colors.amber,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Host: $_localIp:${_server.port}',
                                style: const TextStyle(
                                  color: GameColors.cream,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () {
                                  Clipboard.setData(
                                    ClipboardData(
                                      text: '$_localIp:${_server.port}',
                                    ),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Host address copied!'),
                                      duration: Duration(seconds: 1),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white12,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.copy,
                                        size: 10,
                                        color: Colors.white70,
                                      ),
                                      SizedBox(width: 3),
                                      Text(
                                        'COPY',
                                        style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Icon(
                            _isHardwareReady
                                ? Icons.wifi_protected_setup
                                : Icons.portable_wifi_off,
                            color: _isHardwareReady
                                ? GameColors.gold
                                : Colors.amber,
                            size: 14,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        modeGuidance,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Quick Action Button to Open Hardware Settings
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isHardwareReady
                                ? GameColors.surfaceElevated
                                : modeColor,
                            foregroundColor: _isHardwareReady
                                ? modeColor
                                : Colors.black,
                            side: BorderSide(
                              color: modeColor.withValues(alpha: 0.5),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          icon: Icon(
                            _isHardwareReady ? Icons.settings : Icons.flash_on,
                            size: 16,
                          ),
                          label: Text(
                            settingsBtnLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: settingsAction,
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. Room code guests must enter to join (M-17)
                _buildRoomCodeCard(),

                // 3. Live Detected Network Devices Card
                _buildDetectedDevicesCard(modeColor),

                const SizedBox(height: 16),

                // 3. Players Header & Add Bot button
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'LOBBY PLAYERS (${players.length}/${widget.maxPlayers})',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                    if (players.length < widget.maxPlayers)
                      ElevatedButton.icon(
                        onPressed: _showAddBotDialog,
                        icon: const Icon(Icons.smart_toy, size: 16),
                        label: const Text('ADD BOT'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GameColors.surfaceElevated,
                          foregroundColor: GameColors.goldLight,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),

                const SizedBox(height: 10),

                // 4. Players List (With Rename and Kick controls)
                Expanded(
                  child: ListView.separated(
                    itemCount: players.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final player = players[index];
                      final isHost = player.id == _hostId;

                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: GameColors.surfaceDark.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isHost
                                ? GameColors.accentGold
                                : GameColors.surfaceBorder,
                            width: isHost ? 1.6 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: isHost
                                  ? GameColors.accentGold
                                  : GameColors.unoRainbow[index %
                                        GameColors.unoRainbow.length],
                              child: Icon(
                                isHost
                                    ? Icons.military_tech
                                    : player.isBot
                                    ? Icons.smart_toy
                                    : Icons.person,
                                color: isHost ? Colors.black : Colors.white,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          player.name,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      if (player.isBot) ...[
                                        const SizedBox(width: 4),
                                        GestureDetector(
                                          onTap: () => _showRenameDialog(
                                            player.id,
                                            player.name,
                                          ),
                                          child: const Icon(
                                            Icons.edit,
                                            color: GameColors.goldLight,
                                            size: 14,
                                          ),
                                        ),
                                      ],
                                      if (isHost) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: GameColors.accentGold,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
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
                                    ],
                                  ),
                                  Text(
                                    isHost
                                        ? 'Room Leader'
                                        : player.isBot
                                        ? 'AI Player (Tap pencil to rename)'
                                        : 'Connected Friend',
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!isHost)
                              IconButton(
                                icon: const Icon(
                                  Icons.close,
                                  color: Colors.white24,
                                  size: 18,
                                ),
                                onPressed: () {
                                  _server.removePlayer(player.id);
                                  setState(() {});
                                },
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),

                const SizedBox(height: 12),

                // 5. Start Match Button
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton(
                    onPressed: canStart ? _startGame : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GameColors.red,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: Colors.white12,
                      disabledForegroundColor: Colors.white38,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: canStart ? 8 : 0,
                    ),
                    child: Text(
                      canStart
                          ? 'START MATCH (${players.length} PLAYERS)'
                          : 'WAITING FOR PLAYERS (${players.length}/${widget.maxPlayers})...',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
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
