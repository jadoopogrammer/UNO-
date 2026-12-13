import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../models/connection_mode.dart';
import '../../models/game_rules.dart';
import '../../models/player_profile.dart';
import '../../network/client/game_client.dart';
import '../../network/discovery/lan_discovery.dart';
import '../../network/hardware_manager.dart';
import '../theme/game_colors.dart';
import 'client_waiting_room_screen.dart';
import 'game_screen.dart';
import 'host_waiting_room_screen.dart';
import '../../audio/audio_manager.dart';
import '../audio/audio_settings_dialog.dart';
import '../theme/royal_widgets.dart';
import '../widgets/card_fan_crest_logo.dart';

class LobbyScreen extends StatefulWidget {
  const LobbyScreen({super.key});

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> {
  final LanDiscovery _discovery = LanDiscovery();
  StreamSubscription<DiscoveredRoom>? _discoverySub;
  final List<DiscoveredRoom> _discoveredRooms = [];

  int _selectedPlayerCount = 4;
  ConnectionMode _selectedHostMode = ConnectionMode.hotspot;
  bool _showManualIpEntry = false;
  StateSetter? _dialogStateSetter;

  String _playerName = 'Player';
  GameRules _gameRules = const GameRules(
    allowStacking: false,
    drawUntilMatch: false,
    allow7_0: false,
    allowJumpIn: false,
    turnTimeoutSeconds: 30,
    targetScore: 0,
  );

  final TextEditingController _nameController = TextEditingController(
    text: 'Player',
  );
  final TextEditingController _ipController = TextEditingController(
    text: '192.168.43.1',
  );

  @override
  void initState() {
    super.initState();
    PlayerProfile.load().then((_) {
      if (mounted) {
        setState(() {
          _playerName = PlayerProfile.name;
          _nameController.text = PlayerProfile.name;
          _gameRules = PlayerProfile.savedRules;
        });
      }
    });
    AudioManager().init().then((_) {
      if (mounted) AudioManager().startBgm();
    });
  }

  @override
  void dispose() {
    _stopScanning();
    _nameController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  /// Cancels the discovery subscription and stops the discovery sockets /
  /// probe timers. Safe to call repeatedly; used on dialog close (button
  /// or barrier tap), on join, and on dispose so scanning never leaks
  /// past the join flow.
  void _stopScanning() {
    _discoverySub?.cancel();
    _discoverySub = null;
    _dialogStateSetter = null;
    _discovery.stop();
  }

  void _startScanning([StateSetter? setDialogState]) {
    if (setDialogState != null) {
      _dialogStateSetter = setDialogState;
    }
    _discoveredRooms.clear();
    if (mounted) setState(() {});
    _dialogStateSetter?.call(() {});

    // Stop any previous scan first: startListening() replaces the socket
    // and probe timer, so rescanning without stopping leaks the old ones.
    _discoverySub?.cancel();
    _discovery.stop();
    _discoverySub = _discovery.startListening().listen((room) {
      if (!mounted) return;
      setState(() {
        final existingIndex = _discoveredRooms.indexWhere(
          (r) => r.ipAddress == room.ipAddress && r.port == room.port,
        );
        if (existingIndex >= 0) {
          _discoveredRooms[existingIndex] = room;
        } else {
          _discoveredRooms.add(room);
        }
      });
      _dialogStateSetter?.call(() {});
    });
  }

  void _launchSoloGame() {
    _nameController.text = _playerName;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final isOfficial =
              !_gameRules.allowStacking &&
              !_gameRules.drawUntilMatch &&
              !_gameRules.allow7_0 &&
              !_gameRules.allowJumpIn &&
              _gameRules.turnTimeoutSeconds == 30;

          return Container(
            decoration: BoxDecoration(
              color: const Color(0xFF2E0E16),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              border: Border(
                top: BorderSide(
                  color: const Color(0xFFE8C96A).withValues(alpha: 0.45),
                  width: 1.6,
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.85),
                  blurRadius: 30,
                  spreadRadius: 5,
                ),
              ],
            ),
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 14,
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Row(
                  children: [
                    Icon(Icons.smart_toy, color: GameColors.gold, size: 24),
                    SizedBox(width: 10),
                    Text(
                      'SOLO MATCH SETUP',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Set your player name and customize house rules before jumping in.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                const SizedBox(height: 16),

                // Player Name Field
                const Text(
                  'Your Player Name:',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _nameController,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: const Color(0xFF1E0810),
                    hintText: 'Enter your name (e.g. Master)',
                    hintStyle: const TextStyle(color: Colors.white38),
                    prefixIcon: const Icon(
                      Icons.person,
                      color: GameColors.gold,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Colors.white12),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Colors.white12),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(
                        color: GameColors.gold,
                        width: 1.5,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Player Count Selector
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Total Players:',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '$_selectedPlayerCount Players (You + ${_selectedPlayerCount - 1} Bots)',
                      style: const TextStyle(
                        color: GameColors.gold,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [2, 3, 4, 6, 8, 10].map((count) {
                    final isSel = _selectedPlayerCount == count;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: GestureDetector(
                          onTap: () {
                            setSheetState(() => _selectedPlayerCount = count);
                            setState(() => _selectedPlayerCount = count);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            height: 44,
                            decoration: BoxDecoration(
                              gradient: isSel
                                  ? const LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Color(0xFFD9A92F),
                                        Color(0xFFD9A92F),
                                      ],
                                    )
                                  : null,
                              color: isSel ? null : const Color(0xFF1E0810),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSel
                                    ? const Color(0xFFF2D38A)
                                    : Colors.white12,
                                width: isSel ? 1.8 : 1.2,
                              ),
                              boxShadow: [
                                if (isSel)
                                  BoxShadow(
                                    color: const Color(0xFFD9A92F)
                                        .withValues(alpha: 0.55),
                                    blurRadius: 16,
                                    spreadRadius: 1,
                                    offset: const Offset(0, 2),
                                  )
                                else
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.4),
                                    blurRadius: 4,
                                    offset: const Offset(0, 2),
                                  ),
                              ],
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (isSel) ...[
                                  const Icon(
                                    Icons.check,
                                    size: 13,
                                    color: Colors.black,
                                  ),
                                  const SizedBox(width: 2),
                                ],
                                Text(
                                  '$count',
                                  style: TextStyle(
                                    color: isSel
                                        ? Colors.black
                                        : Colors.white70,
                                    fontWeight: isSel
                                        ? FontWeight.w900
                                        : FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),

                // Active Rules Card with Customize button
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2E0E16),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFFE8C96A).withValues(alpha: 0.35),
                      width: 1.4,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Color(0xFFD9A92F),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check,
                          color: Colors.black,
                          size: 14,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isOfficial
                                  ? 'Official UNO Rules (Default)'
                                  : 'Custom House Rules Active',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Stacking: ${_gameRules.allowStacking ? "ON" : "OFF"} • Turn Timer: ${_gameRules.turnTimeoutSeconds}s',
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          _showCustomRulesDialog(
                            onRulesChanged: () {
                              setSheetState(() {});
                            },
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFB300)
                                .withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFFFFB300),
                              width: 1.0,
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.settings,
                                color: Color(0xFFFFD54F),
                                size: 13,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'CUSTOMIZE',
                                style: TextStyle(
                                  color: Color(0xFFFFD54F),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // High-Contrast Primary CTA: Beveled Emerald START SOLO MATCH
                Container(
                  width: double.infinity,
                  height: 54,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFFD9A92F),
                        Color(0xFFD9A92F),
                        Color(0xFF007A3D),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0xFFF2D38A),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFD9A92F).withValues(alpha: 0.6),
                        blurRadius: 22,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () async {
                        AudioManager().playButtonTap();
                        final enteredName =
                            _nameController.text.trim().isNotEmpty
                            ? _nameController.text.trim()
                            : 'Player';

                        setState(() {
                          _playerName = enteredName;
                        });
                        await PlayerProfile.save(
                          enteredName,
                          rules: _gameRules,
                        );

                        if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();

                        if (!mounted) return;
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => GameScreen(
                              playerCount: _selectedPlayerCount,
                              rules: _gameRules,
                              localPlayerName: _playerName,
                            ),
                          ),
                        );
                        AudioManager().startBgm();
                      },
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.black,
                            size: 28,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'START SOLO MATCH',
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showProfileEditDialog() {
    _nameController.text = _playerName;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GameColors.surfaceDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.person, color: GameColors.gold),
            SizedBox(width: 10),
            Text(
              'PLAYER PROFILE',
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
              'Enter your permanent player name used across solo games, LAN host rooms, and multiplayer.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameController,
              autofocus: true,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: GameColors.surfaceElevated,
                hintText: 'Enter your name',
                hintStyle: const TextStyle(color: Colors.white38),
                prefixIcon: const Icon(Icons.badge, color: GameColors.gold),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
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
              final newName = _nameController.text.trim().isNotEmpty
                  ? _nameController.text.trim()
                  : 'Player';
              setState(() => _playerName = newName);
              PlayerProfile.save(newName, rules: _gameRules);
              Navigator.of(ctx).pop();
            },
            child: const Text(
              'SAVE NAME',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _showCustomRulesDialog({VoidCallback? onRulesChanged}) {
    GameRules tempRules = _gameRules;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isOfficialDefault = tempRules.isOfficialDefault;

          return Container(
            decoration: BoxDecoration(
              color: const Color(0xFF2E0E16),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              border: Border(
                top: BorderSide(
                  color: const Color(0xFFE8C96A).withValues(alpha: 0.45),
                  width: 1.6,
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.85),
                  blurRadius: 30,
                  spreadRadius: 5,
                ),
              ],
            ),
            child: DraggableScrollableSheet(
              initialChildSize: 0.88,
              minChildSize: 0.5,
              maxChildSize: 0.96,
              expand: false,
              builder: (ctx, scrollController) => Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                child: ListView(
                  controller: scrollController,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.tune,
                              color: Color(0xFFFFB300),
                              size: 24,
                            ),
                            SizedBox(width: 10),
                            Text(
                              'CUSTOM GAME RULES',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFB300)
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFFFFB300),
                              width: 1.2,
                            ),
                          ),
                          child: Text(
                            isOfficialDefault
                                ? 'OFFICIAL RULES'
                                : 'HOUSE RULES',
                            style: const TextStyle(
                              color: Color(0xFFFFD54F),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Customize gameplay rules. Official UNO rules remain active by default.',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    const SizedBox(height: 16),

                    // Rule 1: Stacking
                    _buildRuleToggleTile(
                      title: '🥞 Card Stacking (+2 on +2, +4 on +4)',
                      subtitle: 'Stack Draw Two or Wild Draw Four to pass accumulated penalty to the next player.',
                      value: tempRules.allowStacking,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(
                            allowStacking: val,
                          ),
                        );
                      },
                      accentColor: const Color(0xFFED1C24),
                    ),

                    // Rule 2: Draw Until Match
                    _buildRuleToggleTile(
                      title: '🔄 Draw Until Match',
                      subtitle: 'Keep drawing from the deck until a playable card is found (instead of official 1-draw limit).',
                      value: tempRules.drawUntilMatch,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(
                            drawUntilMatch: val,
                          ),
                        );
                      },
                      accentColor: GameColors.goldLight,
                    ),

                    // Rule 3: 7-0 Hand Swap
                    _buildRuleToggleTile(
                      title: '🔁 7-0 Hand Swap',
                      subtitle: 'Playing 7 swaps cards with lowest hand opponent; playing 0 rotates all hands in play direction.',
                      value: tempRules.allow7_0,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(allow7_0: val),
                        );
                      },
                      accentColor: GameColors.accentGold,
                    ),

                    // Rule 4: Jump-In
                    _buildRuleToggleTile(
                      title: '⚡ Jump-In Rule',
                      subtitle: 'Play an exactly identical card immediately, even if it is not your turn.',
                      value: tempRules.allowJumpIn,
                      onChanged: (val) {
                        setSheetState(
                          () =>
                              tempRules = tempRules.copyWith(allowJumpIn: val),
                        );
                      },
                      accentColor: GameColors.yellow,
                    ),

                    // Rule 5: Skip Bounce
                    _buildRuleToggleTile(
                      title: '⏭️ Skip Bounce',
                      subtitle: 'Play a Skip on an incoming Skip to pass the skip penalty forward to next player.',
                      value: tempRules.skipBounce,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(skipBounce: val),
                        );
                      },
                      accentColor: const Color(0xFFE8C96A),
                    ),

                    // Rule 6: Pure Wild +4
                    _buildRuleToggleTile(
                      title: '🃏 Pure Wild +4',
                      subtitle: 'Wild Draw 4 can be played anytime without bluff challenges or legality restrictions.',
                      value: tempRules.pureWildFour,
                      onChanged: (val) {
                        setSheetState(
                          () =>
                              tempRules = tempRules.copyWith(pureWildFour: val),
                        );
                      },
                      accentColor: const Color(0xFFD9A92F),
                    ),

                    // Rule 7: The Mercy Rule
                    _buildRuleToggleTile(
                      title: '🛡️ The Mercy Rule',
                      subtitle: 'Any player holding 15 or more cards is knocked out to prevent endless games.',
                      value: tempRules.mercyRule,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(mercyRule: val),
                        );
                      },
                      accentColor: const Color(0xFFFF6B5E),
                    ),

                    // Rule 8: Double Play
                    _buildRuleToggleTile(
                      title: '👯 Double Play',
                      subtitle: 'Play pairs of matching numbered cards together in a single turn.',
                      value: tempRules.doublePlay,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(doublePlay: val),
                        );
                      },
                      accentColor: const Color(0xFFF2D38A),
                    ),

                    // Rule 9: Super Stack (+2 on +4)
                    _buildRuleToggleTile(
                      title: '💥 Super Stack (+2 on +4)',
                      subtitle: 'Stack Draw Two on Wild Draw Four and vice versa for maximum penalty combos.',
                      value: tempRules.superStack,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(superStack: val),
                        );
                      },
                      accentColor: const Color(0xFFF4511E),
                    ),

                    // Rule 10: Quick Blitz
                    _buildRuleToggleTile(
                      title: '⏱️ Quick Blitz (15s Turn)',
                      subtitle: 'Fast-paced 15-second blitz timer per turn for high-energy family action.',
                      value: tempRules.quickBlitz,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(quickBlitz: val),
                        );
                      },
                      accentColor: const Color(0xFFFFC400),
                    ),

                    // Rule 11: Safe UNO Protection
                    _buildRuleToggleTile(
                      title: '🤝 Safe UNO Protection',
                      subtitle: 'Friendly family grace period before opponents can catch an uncalled UNO penalty.',
                      value: tempRules.safeUno,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(safeUno: val),
                        );
                      },
                      accentColor: const Color(0xFF64B5F6),
                    ),

                    // Rule 12: Reverse Deflection
                    _buildRuleToggleTile(
                      title: '🔄 Reverse Deflection',
                      subtitle: 'Playing a Reverse card against a Draw penalty bounces it back to the attacker.',
                      value: tempRules.reverseDeflection,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(
                            reverseDeflection: val,
                          ),
                        );
                      },
                      accentColor: const Color(0xFFF2D38A),
                    ),

                    // Rule 13: Blind Mystery Draw
                    _buildRuleToggleTile(
                      title: '🎲 Blind Mystery Draw',
                      subtitle: 'If a drawn card matches the discard pile, it must be played immediately.',
                      value: tempRules.forcePlayDrawn,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(
                            forcePlayDrawn: val,
                          ),
                        );
                      },
                      accentColor: const Color(0xFFD9A92F),
                    ),

                    // Rule 14: Monopoly Color Lock
                    _buildRuleToggleTile(
                      title: '🎨 Monopoly Color Lock',
                      subtitle: 'Chosen wild color is locked and cannot be changed for 2 subsequent turns.',
                      value: tempRules.monopolyColor,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(
                            monopolyColor: val,
                          ),
                        );
                      },
                      accentColor: const Color(0xFFF2D38A),
                    ),

                    // Official +4 Challenge (on by default)
                    _buildRuleToggleTile(
                      title: '⚖️ Official +4 Challenge',
                      subtitle: 'Next player may challenge a Wild Draw Four if the player had a card matching the previous color.',
                      value: tempRules.officialChallengeRule,
                      onChanged: (val) {
                        setSheetState(
                          () => tempRules = tempRules.copyWith(
                            officialChallengeRule: val,
                          ),
                        );
                      },
                      accentColor: GameColors.goldLight,
                    ),

                    const SizedBox(height: 10),

                    // Rule 5: Turn Timer
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3A1220),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12, width: 1.2),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.timer_outlined,
                                color: Colors.white70,
                                size: 16,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Turn Timer Limit',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Seconds allowed per turn before card is auto-drawn.',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [15, 30, 45, 60].map((sec) {
                              final isSel = tempRules.turnTimeoutSeconds == sec;
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: GestureDetector(
                                    onTap: () {
                                      AudioManager().playButtonTap();
                                      setSheetState(
                                        () => tempRules = tempRules.copyWith(
                                          turnTimeoutSeconds: sec,
                                        ),
                                      );
                                    },
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 160,
                                      ),
                                      height: 44,
                                      decoration: BoxDecoration(
                                        gradient: isSel
                                            ? const LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Color(0xFFD9A92F),
                                                  Color(0xFFD9A92F),
                                                ],
                                              )
                                            : null,
                                        color: isSel
                                            ? null
                                            : const Color(0xFF1E0810),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: isSel
                                              ? const Color(0xFFF2D38A)
                                              : Colors.white12,
                                          width: isSel ? 1.8 : 1.2,
                                        ),
                                        boxShadow: [
                                          if (isSel)
                                            BoxShadow(
                                              color: const Color(0xFFD9A92F)
                                                  .withValues(alpha: 0.5),
                                              blurRadius: 14,
                                              offset: const Offset(0, 2),
                                            ),
                                        ],
                                      ),
                                      child: Center(
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (isSel) ...[
                                              const Icon(
                                                Icons.check,
                                                size: 13,
                                                color: Colors.black,
                                              ),
                                              const SizedBox(width: 3),
                                            ],
                                            Text(
                                              '${sec}s',
                                              style: TextStyle(
                                                color: isSel
                                                    ? Colors.black
                                                    : Colors.white70,
                                                fontWeight: isSel
                                                    ? FontWeight.w900
                                                    : FontWeight.bold,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),

                    // Actions: Reset & Apply
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 48,
                            decoration: BoxDecoration(
                              color: const Color(0xFF2B0D14),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white24,
                                width: 1.2,
                              ),
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () {
                                  AudioManager().playButtonTap();
                                  setSheetState(() {
                                    tempRules = const GameRules(
                                      allowStacking: false,
                                      drawUntilMatch: false,
                                      allow7_0: false,
                                      allowJumpIn: false,
                                      skipBounce: false,
                                      pureWildFour: false,
                                      mercyRule: false,
                                      doublePlay: false,
                                      superStack: false,
                                      quickBlitz: false,
                                      safeUno: false,
                                      reverseDeflection: false,
                                      forcePlayDrawn: false,
                                      monopolyColor: false,
                                      officialChallengeRule: true,
                                      turnTimeoutSeconds: 30,
                                      targetScore: 0,
                                    );
                                  });
                                },
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.refresh,
                                      color: Colors.white70,
                                      size: 16,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'RESET OFFICIAL',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.8,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Container(
                            height: 48,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0xFFD9A92F), Color(0xFFD9A92F)],
                              ),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFFF2D38A),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFD9A92F)
                                      .withValues(alpha: 0.5),
                                  blurRadius: 16,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () {
                                  AudioManager().playButtonTap();
                                  setState(() {
                                    _gameRules = tempRules;
                                  });
                                  PlayerProfile.saveRules(tempRules);
                                  onRulesChanged?.call();
                                  Navigator.of(ctx).pop();
                                },
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.check,
                                      color: Colors.black,
                                      size: 18,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'SAVE & APPLY',
                                      style: TextStyle(
                                        color: Colors.black,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.8,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRuleToggleTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required Color accentColor,
  }) {
    final isStackingActive = value && accentColor == const Color(0xFFED1C24);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isStackingActive
            ? const Color(0xFF240A14)
            : const Color(0xFF3A1220),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isStackingActive
              ? const Color(0xFFED1C24)
              : (value ? accentColor.withValues(alpha: 0.6) : Colors.white12),
          width: isStackingActive ? 1.8 : 1.2,
        ),
        boxShadow: isStackingActive
            ? [
                BoxShadow(
                  color: const Color(0xFFED1C24).withValues(alpha: 0.35),
                  blurRadius: 18,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            AudioManager().playButtonTap();
            onChanged(!value);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: value ? Colors.white : Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                // Custom Tactile Switch Pill
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 54,
                  height: 30,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: value
                        ? (isStackingActive
                              ? const Color(0xFF88152E)
                              : accentColor.withValues(alpha: 0.35))
                        : const Color(0xFF451522),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: value
                          ? (isStackingActive
                                ? const Color(0xFFED1C24)
                                : accentColor.withValues(alpha: 0.7))
                          : Colors.white12,
                      width: 1.2,
                    ),
                  ),
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 200),
                    alignment: value
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: value
                            ? (isStackingActive
                                  ? const Color(0xFFED1C24)
                                  : accentColor)
                            : const Color(0xFF455A64),
                        shape: BoxShape.circle,
                        boxShadow: [
                          if (value)
                            BoxShadow(
                              color:
                                  (isStackingActive
                                          ? const Color(0xFFED1C24)
                                          : accentColor)
                                      .withValues(alpha: 0.7),
                              blurRadius: 8,
                              spreadRadius: 1,
                            )
                          else
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.4),
                              blurRadius: 4,
                            ),
                        ],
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

  void _showRulesDialog() {
    int activeTab = 0;

    showModalBottomSheet(
      context: context,
      backgroundColor: GameColors.surfaceDark,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setTabState) => DraggableScrollableSheet(
          initialChildSize: 0.85,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          expand: false,
          builder: (ctx, scrollController) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ListView(
              controller: scrollController,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Top Segmented Tab Switcher
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: GameColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setTabState(() => activeTab = 0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: activeTab == 0
                                  ? GameColors.yellow
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Center(
                              child: Text(
                                '📖 Official Rules Guide',
                                style: TextStyle(
                                  color: activeTab == 0
                                      ? Colors.black
                                      : Colors.white70,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setTabState(() => activeTab = 1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: activeTab == 1
                                  ? GameColors.accentGold
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Center(
                              child: Text(
                                '⚙️ Custom House Rules',
                                style: TextStyle(
                                  color: activeTab == 1
                                      ? Colors.black
                                      : Colors.white70,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                if (activeTab == 0) ...[
                  _buildRuleSection(
                    title: '🎯 Objective',
                    content: 'Be the first player to get rid of all your cards in each round. Score points from the cards left in your opponents\' hands!',
                    color: GameColors.gold,
                  ),
                  _buildRuleSection(
                    title: '🃏 Matching Cards',
                    content: 'On your turn, you must play a card from your hand that matches the Discard pile\'s Color, Number, or Symbol. If you don\'t have a match, draw one card from the Draw pile.',
                    color: GameColors.goldLight,
                  ),
                  _buildRuleSection(
                    title: '⚡ Special Action Cards',
                    content:
                        '• Skip (🚫): Next player is skipped.\n'
                        '• Reverse (🔄): Reverses direction of play (acts as Skip in 2-player games).\n'
                        '• Draw Two (+2 ➕): Next player draws 2 cards and misses their turn.\n'
                        '• Wild (🌈): Play on any turn and declare the next active color.\n'
                        '• Wild Draw Four (⚡4): Declare color AND next player draws 4 cards!',
                    color: GameColors.accentGold,
                  ),
                  _buildRuleSection(
                    title: '🥞 Card Stacking (+2 on +2, +4 on +4)',
                    content: 'When stacking is enabled in House Rules: If someone plays a Draw Two (+2), you can counter with another +2 to pass an accumulated +4 penalty to the next player! Penalty multiplies until someone draws.',
                    color: GameColors.red,
                  ),
                  _buildRuleSection(
                    title: '🔔 The "UNO!" Call & Penalty',
                    content: 'When you have only ONE card left, you MUST tap the glowing UNO button! If another player catches you before the next player takes their turn, you draw a 2-card penalty.',
                    color: GameColors.yellow,
                  ),
                  _buildRuleSection(
                    title: '🏆 Winning the Match',
                    content: 'Be the first player to get rid of all your cards! The first player to play their last card wins 1st Place (Champion), while others battle for the runner-up ranks.',
                    color: GameColors.blue,
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.tune, size: 16),
                      label: const Text(
                        'CUSTOMIZE RULES & TIMERS',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GameColors.accentGold,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () {
                        setTabState(() => activeTab = 1);
                      },
                    ),
                  ),
                  const SizedBox(height: 20),
                ] else ...[
                  _buildRuleToggleTile(
                    title: '🥞 Card Stacking (+2 on +2, +4 on +4)',
                    subtitle: 'Stack draw cards so penalty accumulates and passes to next player.',
                    value: _gameRules.allowStacking,
                    onChanged: (val) {
                      setTabState(() {
                        _gameRules = _gameRules.copyWith(allowStacking: val);
                      });
                      setState(() {});
                      PlayerProfile.saveRules(_gameRules);
                    },
                    accentColor: GameColors.red,
                  ),
                  _buildRuleToggleTile(
                    title: '🔄 Draw Until Match',
                    subtitle: 'Keep drawing from the deck until a playable card appears.',
                    value: _gameRules.drawUntilMatch,
                    onChanged: (val) {
                      setTabState(() {
                        _gameRules = _gameRules.copyWith(drawUntilMatch: val);
                      });
                      setState(() {});
                      PlayerProfile.saveRules(_gameRules);
                    },
                    accentColor: GameColors.goldLight,
                  ),
                  _buildRuleToggleTile(
                    title: '🔁 7-0 Hand Swap',
                    subtitle: '7 swaps hands with lowest opponent; 0 rotates hands in circle.',
                    value: _gameRules.allow7_0,
                    onChanged: (val) {
                      setTabState(() {
                        _gameRules = _gameRules.copyWith(allow7_0: val);
                      });
                      setState(() {});
                      PlayerProfile.saveRules(_gameRules);
                    },
                    accentColor: GameColors.accentGold,
                  ),
                  _buildRuleToggleTile(
                    title: '⚡ Jump-In Rule',
                    subtitle:
                        'Play identical card immediately even out of turn.',
                    value: _gameRules.allowJumpIn,
                    onChanged: (val) {
                      setTabState(() {
                        _gameRules = _gameRules.copyWith(allowJumpIn: val);
                      });
                      setState(() {});
                      PlayerProfile.saveRules(_gameRules);
                    },
                    accentColor: GameColors.yellow,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            setTabState(() {
                              _gameRules = const GameRules(
                                allowStacking: false,
                                drawUntilMatch: false,
                                allow7_0: false,
                                allowJumpIn: false,
                                turnTimeoutSeconds: 30,
                                targetScore: 0,
                              );
                            });
                            setState(() {});
                            PlayerProfile.saveRules(_gameRules);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white70,
                            side: const BorderSide(color: Colors.white24),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          child: const Text('RESET TO OFFICIAL'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GameColors.gold,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          child: const Text(
                            'DONE',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRuleSection({
    required String title,
    required String content,
    required Color color,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GameColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: color,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            content,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  // --- 1. HOST LOCAL GAME DIALOG (WITH 3 MODES & DIRECT TOGGLES) ---
  void _showHostDialog() {
    _nameController.text = _playerName;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: GameColors.surfaceDark,
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 20,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.hub, color: GameColors.accentGold),
              SizedBox(width: 10),
              Text(
                'HOST LOCAL GAME',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Step 1: Select Hosting Method',
                    style: TextStyle(
                      color: GameColors.goldLight,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Mode 1: Hotspot
                  _buildModeSelectorTile(
                    setDialogState: setDialogState,
                    mode: ConnectionMode.hotspot,
                    title: '1. Personal Hotspot',
                    subtitle: 'Host phone creates hotspot (no data used). Friends connect Wi-Fi.',
                    icon: Icons.wifi_tethering,
                    accentColor: GameColors.accentGold,
                    badge: 'RECOMMENDED',
                    onOpenSettings: HardwareManager.openHotspotSettings,
                    settingsLabel: 'Turn On Hotspot',
                  ),
                  const SizedBox(height: 8),

                  // Mode 2: Local Wi-Fi
                  _buildModeSelectorTile(
                    setDialogState: setDialogState,
                    mode: ConnectionMode.wifi,
                    title: '2. Local Wi-Fi Network',
                    subtitle: 'All players must be on the same home or office Wi-Fi router.',
                    icon: Icons.wifi,
                    accentColor: GameColors.goldLight,
                    badge: 'SAME ROUTER',
                    onOpenSettings: HardwareManager.openWifiSettings,
                    settingsLabel: 'Wi-Fi Settings',
                  ),
                  const SizedBox(height: 8),

                  // Mode 3: Bluetooth tethering assist. Bluetooth does
                  // not carry the game directly: tethering creates a
                  // local network and the game connects over that,
                  // exactly like a hotspot.
                  _buildModeSelectorTile(
                    setDialogState: setDialogState,
                    mode: ConnectionMode.bluetooth,
                    title: '3. Bluetooth Tethering Assist',
                    subtitle: 'Pair phones, then enable Bluetooth tethering: it creates a local network and the game connects over that network (not directly over Bluetooth).',
                    icon: Icons.bluetooth,
                    accentColor: GameColors.blue,
                    badge: 'TETHERING',
                    onOpenSettings: HardwareManager.openBluetoothSettings,
                    settingsLabel: 'Bluetooth Settings',
                  ),

                  const SizedBox(height: 16),
                  const Divider(color: Colors.white12),
                  const SizedBox(height: 8),

                  const Text(
                    'Step 2: Game Setup',
                    style: TextStyle(
                      color: GameColors.goldLight,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),

                  const Text(
                    'Host Name:',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: GameColors.surfaceElevated,
                      hintText: 'Enter your name',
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
                  const SizedBox(height: 14),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Max Players:',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '$_selectedPlayerCount Players',
                        style: const TextStyle(
                          color: GameColors.goldLight,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: GameColors.gold,
                      inactiveTrackColor: Colors.white12,
                      thumbColor: GameColors.gold,
                      overlayColor: GameColors.gold.withValues(alpha: 0.2),
                      valueIndicatorColor: GameColors.gold,
                      valueIndicatorTextStyle: const TextStyle(
                        color: Colors.black,
                      ),
                    ),
                    child: Slider(
                      value: _selectedPlayerCount.toDouble(),
                      min: 2,
                      max: 10,
                      divisions: 8,
                      label: '$_selectedPlayerCount Players',
                      onChanged: (val) {
                        setDialogState(
                          () => _selectedPlayerCount = val.toInt(),
                        );
                        setState(() => _selectedPlayerCount = val.toInt());
                      },
                    ),
                  ),
                  const SizedBox(height: 4),

                  // Rules Preview & Customize Button
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: GameColors.surfaceDark,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _gameRules.allowStacking
                              ? Icons.tune
                              : Icons.menu_book,
                          color: _gameRules.allowStacking
                              ? GameColors.accentGold
                              : GameColors.gold,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _gameRules.allowStacking
                                    ? 'Custom Rules Active'
                                    : 'Official Rules Active',
                                style: TextStyle(
                                  color: _gameRules.allowStacking
                                      ? GameColors.accentGold
                                      : GameColors.gold,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                'Stack: ${_gameRules.allowStacking ? "ON" : "OFF"} • Timer: ${_gameRules.turnTimeoutSeconds}s',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            _showCustomRulesDialog(
                              onRulesChanged: () {
                                setDialogState(() {});
                              },
                            );
                          },
                          child: const Text(
                            'CUSTOMIZE',
                            style: TextStyle(
                              color: GameColors.accentGold,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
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
                backgroundColor: GameColors.gold,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                final name = _nameController.text.trim().isNotEmpty
                    ? _nameController.text.trim()
                    : 'Host';
                setState(() => _playerName = name);
                PlayerProfile.save(name, rules: _gameRules);

                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => HostWaitingRoomScreen(
                      hostName: name,
                      maxPlayers: _selectedPlayerCount,
                      rules: _gameRules,
                      connectionMode: _selectedHostMode,
                    ),
                  ),
                );
              },
              child: const Text(
                'CREATE WAITING ROOM',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeSelectorTile({
    required StateSetter setDialogState,
    required ConnectionMode mode,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accentColor,
    required String badge,
    required VoidCallback onOpenSettings,
    required String settingsLabel,
  }) {
    final isSelected = _selectedHostMode == mode;

    return GestureDetector(
      onTap: () {
        setDialogState(() => _selectedHostMode = mode);
        setState(() => _selectedHostMode = mode);
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected
              ? accentColor.withValues(alpha: 0.15)
              : GameColors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? accentColor : Colors.white12,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isSelected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: isSelected ? accentColor : Colors.white38,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(icon, color: accentColor, size: 16),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              title,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : Colors.white70,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              badge,
                              style: TextStyle(
                                color: accentColor,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (isSelected) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onOpenSettings,
                  icon: const Icon(Icons.settings, size: 14),
                  label: Text(
                    settingsLabel,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: accentColor,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- 2. JOIN LOCAL GAME DIALOG (ZERO-RAW-IP AUTOMATED SCANNER) ---
  Future<void> _showJoinDialog() async {
    _nameController.text = _playerName;
    _showManualIpEntry = false;
    _startScanning();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          _dialogStateSetter = setDialogState;
          return AlertDialog(
            backgroundColor: GameColors.surfaceDark,
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 20,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.radar, color: GameColors.goldLight),
                SizedBox(width: 10),
                Text(
                  'JOIN LOCAL GAME',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Your Name:',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _nameController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: GameColors.surfaceElevated,
                        hintText: 'Enter your name',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Header for Discovered Rooms
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Nearby Games (Auto-Scan):',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.refresh,
                            color: GameColors.goldLight,
                            size: 18,
                          ),
                          tooltip: 'Rescan',
                          onPressed: () {
                            setDialogState(() => _startScanning());
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Discovered Rooms List
                    if (_discoveredRooms.isEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 20,
                          horizontal: 16,
                        ),
                        decoration: BoxDecoration(
                          color: GameColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: GameColors.goldLight,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Searching for nearby host rooms...',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Make sure you are connected to the Host\'s Hotspot, Wi-Fi, or Bluetooth tethering network. Bluetooth pairing alone does not carry the game — tethering creates the network the game connects over.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white38,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: GameColors.accentGold,
                                  foregroundColor: Colors.black,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                icon: const Icon(Icons.flash_on, size: 16),
                                label: const Text(
                                  'QUICK JOIN HOTSPOT (192.168.43.1)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                  ),
                                ),
                                onPressed: () {
                                  _promptRoomCodeAndConnect(
                                    '192.168.43.1',
                                    8080,
                                    ctx,
                                    ConnectionMode.hotspot,
                                    hostLabel: 'the hotspot host',
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                TextButton.icon(
                                  onPressed: HardwareManager.openWifiSettings,
                                  icon: const Icon(Icons.wifi, size: 14),
                                  label: const Text(
                                    'Wi-Fi Settings',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: GameColors.goldLight,
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed:
                                      HardwareManager.openBluetoothSettings,
                                  icon: const Icon(Icons.bluetooth, size: 14),
                                  label: const Text(
                                    'Bluetooth Settings',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: GameColors.blue,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      ..._discoveredRooms.map((room) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: GameColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: GameColors.gold.withValues(alpha: 0.4),
                              width: 1.5,
                            ),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: GameColors.gold.withValues(
                                  alpha: 0.2,
                                ),
                                child: const Icon(
                                  Icons.meeting_room,
                                  color: GameColors.gold,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            '${room.hostName}\'s Room',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${room.modeTag} • ${room.playersCount} Players • Tap to Join',
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: GameColors.gold,
                                  foregroundColor: Colors.black,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: () => _promptRoomCodeAndConnect(
                                  room.ipAddress,
                                  room.port,
                                  ctx,
                                  ConnectionMode.hotspot,
                                  hostLabel: "${room.hostName}'s room",
                                ),
                                child: const Text(
                                  'JOIN',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],

                    const SizedBox(height: 12),

                    // Collapsible Advanced Direct Connect (Hidden by default so users don't see IP numbers)
                    GestureDetector(
                      onTap: () {
                        setDialogState(() {
                          _showManualIpEntry = !_showManualIpEntry;
                        });
                      },
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _showManualIpEntry
                                ? 'Hide Manual IP Entry ▲'
                                : 'Advanced: Connect Manually by IP ▼',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (_showManualIpEntry) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ipController,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: GameColors.surfaceElevated,
                                hintText: 'e.g. 192.168.43.1',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide.none,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: GameColors.goldLight,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                            ),
                            onPressed: () {
                              final ip = _ipController.text.trim();
                              if (ip.isNotEmpty) {
                                _promptRoomCodeAndConnect(
                                  ip,
                                  8080,
                                  ctx,
                                  ConnectionMode.hotspot,
                                  hostLabel: ip,
                                );
                              }
                            },
                            child: const Text(
                              'CONNECT',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text(
                  'CLOSE',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            ],
          );
        },
      ),
    );
    // Any dismissal (CLOSE, barrier tap, or joining a room) ends the
    // scan: cancel the subscription and stop discovery sockets/timers.
    _stopScanning();
  }

  /// Asks for the host's 6-digit room code, then connects. Every join
  /// path (discovered room, quick-join hotspot, manual IP) goes through
  /// here so the code is always collected before connecting.
  Future<void> _promptRoomCodeAndConnect(
    String ip,
    int port,
    BuildContext dialogCtx,
    ConnectionMode mode, {
    required String hostLabel,
  }) async {
    final codeController = TextEditingController();
    String? errorText;

    final roomCode = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: GameColors.surfaceDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.pin, color: GameColors.gold),
              SizedBox(width: 10),
              Text(
                'ENTER ROOM CODE',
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
              Text(
                'Ask the host for the 6-digit room code shown on their '
                'waiting-room screen to join $hostLabel.',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: codeController,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textAlign: TextAlign.center,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(
                  color: GameColors.goldLight,
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 8,
                  fontFamily: GameColors.serif,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: GameColors.surfaceElevated,
                  hintText: '000000',
                  hintStyle: const TextStyle(
                    color: Colors.white24,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 8,
                    fontFamily: GameColors.serif,
                  ),
                  counterText: '',
                  errorText: errorText,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(
                      color: GameColors.gold,
                      width: 1.5,
                    ),
                  ),
                ),
                onChanged: (_) {
                  if (errorText != null) {
                    setDialogState(() => errorText = null);
                  }
                },
                onSubmitted: (_) {
                  final code = codeController.text.trim();
                  if (code.length == 6) {
                    Navigator.of(ctx).pop(code);
                  } else {
                    setDialogState(
                      () => errorText = 'Enter the 6-digit room code.',
                    );
                  }
                },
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
              onPressed: () {
                final code = codeController.text.trim();
                if (code.length == 6) {
                  Navigator.of(ctx).pop(code);
                } else {
                  setDialogState(
                    () => errorText = 'Enter the 6-digit room code.',
                  );
                }
              },
              child: const Text(
                'JOIN ROOM',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
    codeController.dispose();

    if (roomCode == null || !mounted || !dialogCtx.mounted) return;
    await _connectToHost(ip, port, dialogCtx, mode, roomCode: roomCode);
  }

  Future<void> _connectToHost(
    String ip,
    int port,
    BuildContext dialogCtx,
    ConnectionMode mode, {
    required String roomCode,
  }) async {
    Navigator.of(dialogCtx).pop();
    // Joining ends the scan (the join dialog's cleanup also runs, but
    // stop here too so discovery never runs during the match).
    _stopScanning();
    final name = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : 'Player';
    setState(() => _playerName = name);
    PlayerProfile.save(name);
    final myId = 'player_${DateTime.now().millisecondsSinceEpoch}';

    final client = GameClient(localPlayerId: myId, localPlayerName: name);

    // A wrong room code is rejected by the host during the handshake.
    // Depending on the client implementation that surfaces either as a
    // connect() throw or as an error-stream event right after connect;
    // listen from the start so both paths show the same clear message
    // instead of landing in a dead waiting room.
    String? handshakeError;
    final errorSub = client.errorStream.listen((error) {
      handshakeError ??= error;
    });

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: GameColors.gold),
      ),
    );

    try {
      await client.connect(hostIp: ip, port: port, roomCode: roomCode);
      // Give an asynchronous handshake rejection a brief chance to
      // arrive before entering the waiting room.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final error = handshakeError;
      if (error != null && error.toLowerCase().contains('room code')) {
        await client.disconnect();
        if (mounted) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Wrong room code. Check the 6-digit code on the '
                "host's screen and try again.",
              ),
              backgroundColor: GameColors.red,
            ),
          );
        }
        return;
      }
      if (mounted) {
        Navigator.of(context).pop();

        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ClientWaitingRoomScreen(
              client: client,
              hostAddress: '$ip:$port',
              playerName: name,
              connectionMode: mode,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop();
        final isWrongCode = e.toString().toLowerCase().contains('room code');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isWrongCode
                  ? 'Wrong room code. Check the 6-digit code on the '
                        "host's screen and try again."
                  : 'Failed to connect to Host: $e',
            ),
            backgroundColor: GameColors.red,
          ),
        );
      }
    } finally {
      await errorSub.cancel();
    }
  }

  Future<bool?> _showQuitConfirmationDialog() {
    AudioManager().playButtonTap();
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GameColors.surfaceDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.exit_to_app, color: GameColors.red, size: 24),
            SizedBox(width: 10),
            Text(
              'QUIT GAME',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
          ],
        ),
        content: const Text(
          'Are you sure you want to quit UNO Master?',
          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () {
              AudioManager().playButtonTap();
              Navigator.of(ctx).pop(false);
            },
            child: const Text(
              'CANCEL',
              style: TextStyle(
                color: Colors.white54,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GameColors.red,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              AudioManager().playButtonTap();
              Navigator.of(ctx).pop(true);
            },
            child: const Text(
              'QUIT',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Royal Casino Luxe home screen, matching Muhammad's approved
    // reference: burgundy velvet, gold frame, profile pill + music
    // button, huge gold serif UNO MASTER, card fan, gold START SOLO
    // MATCH plaque, HOST/JOIN plaques, HOW TO PLAY / HOUSE RULES.
    // Every existing lobby action stays wired to the same handlers.
    final displayName = _playerName == 'Player' ? 'Muhammad' : _playerName;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldQuit = await _showQuitConfirmationDialog();
        if (shouldQuit == true && mounted) {
          SystemNavigator.pop();
        }
      },
      child: RoyalBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = ((constraints.maxWidth - 68) / 3.05).clamp(
                  76.0,
                  102.0,
                );
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(34, 26, 34, 22),
                      child: Column(
                        children: [
                          // Profile pill (left) + music button (right)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              GestureDetector(
                                onTap: () {
                                  AudioManager().playButtonTap();
                                  _showProfileEditDialog();
                                },
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    5,
                                    5,
                                    18,
                                    5,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFF6E1B29),
                                        Color(0xFF3A0F19),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: GameColors.gold,
                                      width: 1.3,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.45,
                                        ),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: GameColors.goldGradient,
                                          border: Border.all(
                                            color: GameColors.goldPale,
                                            width: 1.4,
                                          ),
                                        ),
                                        child: Center(
                                          child: Text(
                                            displayName.isEmpty
                                                ? 'M'
                                                : displayName[0].toUpperCase(),
                                            style: const TextStyle(
                                              fontFamily: GameColors.serif,
                                              color: GameColors.ink,
                                              fontSize: 19,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        displayName,
                                        style: const TextStyle(
                                          color: GameColors.cream,
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              GestureDetector(
                                onTap: () {
                                  AudioManager().playButtonTap();
                                  showModalBottomSheet(
                                    context: context,
                                    backgroundColor: GameColors.surfaceDark,
                                    isScrollControlled: true,
                                    shape: const RoundedRectangleBorder(
                                      borderRadius: BorderRadius.vertical(
                                        top: Radius.circular(24),
                                      ),
                                      side: BorderSide(
                                        color: GameColors.gold,
                                        width: 1.2,
                                      ),
                                    ),
                                    builder: (_) => const AudioSettingsDialog(),
                                  );
                                },
                                child: Container(
                                  width: 50,
                                  height: 50,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: const RadialGradient(
                                      colors: [
                                        Color(0xFF6E1B29),
                                        Color(0xFF2E0E16),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: GameColors.gold,
                                      width: 1.4,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.5,
                                        ),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.music_note,
                                    color: GameColors.goldLight,
                                    size: 26,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),

                          // Gold foil serif title
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: RoyalUnoTitle(fontSize: 100),
                          ),
                          const SizedBox(height: 8),
                          const Padding(
                            padding: EdgeInsets.only(left: 13),
                            child: Text(
                              'MASTER',
                              style: TextStyle(
                                fontFamily: GameColors.serif,
                                color: GameColors.cream,
                                fontSize: 27,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 13,
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          const RoyalDivider(),
                          const SizedBox(height: 16),
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'OFFLINE & ONLINE MULTIPLAYER',
                              style: TextStyle(
                                fontFamily: GameColors.serif,
                                color: Color(0xFFE5CFA0),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 2.6,
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),

                          // Fan of four glossy UNO cards
                          RoyalCardFan(cardWidth: cardWidth),
                          const SizedBox(height: 22),

                          // Primary gold plaque
                          RoyalPlaqueButton(
                            label: 'START SOLO MATCH',
                            primary: true,
                            height: 70,
                            fontSize: 22,
                            onTap: () {
                              AudioManager().playButtonTap();
                              _launchSoloGame();
                            },
                          ),
                          const SizedBox(height: 16),

                          // Host / Join dark plaques
                          Row(
                            children: [
                              Expanded(
                                child: RoyalPlaqueButton(
                                  label: 'HOST LOCAL GAME',
                                  icon: Icons.people,
                                  height: 72,
                                  fontSize: 13.5,
                                  onTap: () {
                                    AudioManager().playButtonTap();
                                    _showHostDialog();
                                  },
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: RoyalPlaqueButton(
                                  label: 'JOIN LOCAL GAME',
                                  icon: Icons.download,
                                  height: 72,
                                  fontSize: 13.5,
                                  onTap: () {
                                    AudioManager().playButtonTap();
                                    _showJoinDialog();
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // How to play / house rules
                          Row(
                            children: [
                              Expanded(
                                child: RoyalPlaqueButton(
                                  label: 'HOW TO PLAY',
                                  height: 54,
                                  fontSize: 12.5,
                                  onTap: () {
                                    AudioManager().playButtonTap();
                                    _showRulesDialog();
                                  },
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: RoyalPlaqueButton(
                                  label: 'HOUSE RULES',
                                  height: 54,
                                  fontSize: 12.5,
                                  onTap: () {
                                    AudioManager().playButtonTap();
                                    _showCustomRulesDialog();
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Customize-rules entry + version footer,
                          // kept subtle so the reference composition
                          // stays clean.
                          GestureDetector(
                            onTap: () {
                              AudioManager().playButtonTap();
                              _showCustomRulesDialog();
                            },
                            child: Text(
                              _gameRules.allowStacking
                                  ? 'CUSTOMIZE RULES  •  HOUSE RULES ACTIVE'
                                  : 'CUSTOMIZE RULES  •  OFFICIAL RULES',
                              style: const TextStyle(
                                color: GameColors.goldLight,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.8,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          // Card Fan Crest logo mark + version footer.
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CardFanCrestLogo(size: 30),
                                SizedBox(width: 8),
                                Text(
                                  'v1.0.0 • Flutter • Royal Casino Luxe Theme',
                                  style: TextStyle(
                                    color: Color(0xFFB99A5F),
                                    fontSize: 10,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
