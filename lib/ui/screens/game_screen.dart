import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../audio/audio_manager.dart';
import '../../engine/bot_ai.dart';
import '../../engine/game_engine.dart';
import '../../models/card_color.dart';
import '../../models/card_type.dart';
import '../../models/game_rules.dart';
import '../../models/game_state.dart';
import '../../models/player.dart';
import '../../models/uno_card.dart';
import '../../network/client/game_client.dart';
import '../../network/server/game_server.dart';
import '../audio/audio_settings_dialog.dart';
import '../hand/fanned_hand_widget.dart';
import '../table/active_player_spotlight.dart';
import '../table/center_table_arena.dart';
import '../table/wild_color_dialog.dart';
import '../theme/game_colors.dart';
import '../theme/royal_widgets.dart';

class GameScreen extends StatefulWidget {
  final int playerCount;
  final GameRules rules;
  final GameServer? server;
  final GameClient? client;
  final String localPlayerId;
  final String localPlayerName;

  const GameScreen({
    super.key,
    this.playerCount = 4,
    this.rules = const GameRules(allowStacking: true),
    this.server,
    this.client,
    this.localPlayerId = 'p_local',
    this.localPlayerName = 'You',
  });

  bool get isHost => server != null;
  bool get isClient => client != null;
  bool get isSolo => server == null && client == null;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with TickerProviderStateMixin {
  late final GameEngine _engine;
  late final BotAi _botAi;
  StreamSubscription<GameState>? _netSub;
  GameState? _clientState;

  Timer? _turnTimer;
  Timer? _botTurnTimer;
  Timer? _countdownTimer;
  Timer? _dealTimer;
  Timer? _matchRulesTimer;
  Timer? _unoAnnouncementTimer;
  double _turnProgress = 1.0;
  int get _effectiveTurnSeconds => widget.rules.turnTimeoutSeconds > 0
      ? widget.rules.turnTimeoutSeconds
      : 30;
  bool _hasShownLocalCelebration = false;
  bool _isShowingMatchRules = false;
  bool _hasAcknowledgedRules = false;
  bool _isDealingCards = false;
  bool _isHandFaceDown = true;
  int _dealtCardCount = 0;
  bool _isCountingDown = false;
  int _countdownValue = 3;
  bool _isLeaderboardOpen = false;
  BuildContext? _leaderboardDialogContext;
  String? _lastTurnPlayerId;
  String? _unoAnnouncement;
  String? _lastNotifiedAction;
  Map<String, dynamic>? _activeChatMessage;
  Timer? _chatMessageTimer;
  StreamSubscription<void>? _startDealingSub;
  StreamSubscription<Set<String>>? _serverReadySub;
  StreamSubscription<Map<String, dynamic>>? _chatSub;

  void _checkTurnAudioCue(GameState currentState) {
    final currentId = currentState.currentTurnPlayer?.id;
    if (!_isShowingMatchRules &&
        !_isCountingDown &&
        !_isDealingCards &&
        currentId == widget.localPlayerId &&
        _lastTurnPlayerId != widget.localPlayerId) {
      AudioManager().playYourTurn();
    }
    _lastTurnPlayerId = currentId;
  }

  void _checkUnoAnnouncements(GameState s) {
    final action = s.lastActionDescription;
    if (action != null && action != _lastNotifiedAction) {
      _lastNotifiedAction = action;
      if (action.contains('CALLED UNO!')) {
        _showUnoCallNotification(
          action.replaceAll('🔔', '').replaceAll('CALLED UNO!', '').trim(),
        );
      } else if (action.contains('forgot to call UNO') ||
          action.contains('did not call UNO')) {
        AudioManager().playSfx(SoundEffect.plusTwo);
        _showUnoAnnouncement(action);
      }
    }
  }

  void _showUnoCallNotification(String playerName) {
    AudioManager().playSfx(SoundEffect.unoCall);
    _unoAnnouncementTimer?.cancel();
    setState(() {
      _unoAnnouncement = '🔔 $playerName CALLED UNO!';
    });
    _unoAnnouncementTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _unoAnnouncement = null);
    });
  }

  void _showUnoAnnouncement(String text) {
    _unoAnnouncementTimer?.cancel();
    setState(() {
      _unoAnnouncement = text;
    });
    _unoAnnouncementTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted) setState(() => _unoAnnouncement = null);
    });
  }

  Future<bool?> _showLeaveGameConfirmationDialog() {
    AudioManager().playButtonTap();
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GameColors.surfaceDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: GameColors.accentGold,
              size: 24,
            ),
            SizedBox(width: 10),
            Text(
              'LEAVE MATCH?',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
          ],
        ),
        content: const Text(
          'Are you sure you want to leave the match? Any ongoing game progress will be lost.',
          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () {
              AudioManager().playButtonTap();
              Navigator.of(ctx).pop(false);
            },
            child: const Text(
              'STAY',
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
              'LEAVE',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _handleLeaveMatch() async {
    final shouldLeave = await _showLeaveGameConfirmationDialog();
    if (shouldLeave == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  GameState get state {
    if (widget.isHost) return widget.server!.currentState;
    if (widget.isClient) {
      return _clientState ??
          widget.client!.currentState ??
          const GameState(gameId: '');
    }
    return _engine.state;
  }

  @override
  void initState() {
    super.initState();
    _botAi = BotAi();

    AudioManager().init();
    AudioManager().startBgm();

    if (widget.isSolo) {
      _isShowingMatchRules = false;
      _hasAcknowledgedRules = true;
      _engine = GameEngine();
      _startSoloGame();
    } else if (widget.isHost) {
      _beginMatchSequence();
      _startDealingSub = widget.server!.startDealingStream.listen((_) {
        _onStartDealingSignal();
      });
      _serverReadySub = widget.server!.readyStream.listen((_) {
        if (mounted) setState(() {});
      });
      _chatSub = widget.server!.chatStream.listen((chatData) {
        _handleIncomingChatMessage(chatData);
      });
      _netSub = widget.server!.stateStream.listen((newState) {
        if (!mounted) return;
        setState(() {});
        _checkUnoAnnouncements(newState);
        _resetTurnTimer();
        _checkFinishRankCelebration(newState);
        _checkGameEnd(newState);
      });
      _resetTurnTimer();
    } else if (widget.isClient) {
      _clientState = widget.client!.currentState;
      _beginMatchSequence();
      _startDealingSub = widget.client!.startDealingStream.listen((_) {
        _onStartDealingSignal();
      });
      _chatSub = widget.client!.chatStream.listen((chatData) {
        _handleIncomingChatMessage(chatData);
      });
      _netSub = widget.client!.stateStream.listen((newState) {
        if (!mounted) return;
        final wasLeaderboardOpen = _isLeaderboardOpen;
        setState(() => _clientState = newState);
        _checkUnoAnnouncements(newState);

        if (wasLeaderboardOpen && newState.status == GameStatus.playing) {
          // Rematch triggered by Host! Dismiss leaderboard and show rules to acknowledge
          if (_leaderboardDialogContext != null &&
              Navigator.of(_leaderboardDialogContext!).canPop()) {
            Navigator.of(_leaderboardDialogContext!).pop();
          }
          _isLeaderboardOpen = false;
          _hasShownLocalCelebration = false;
          _beginMatchSequence();
          return;
        }

        _resetTurnTimer();
        _checkFinishRankCelebration(newState);
        _checkGameEnd(newState);
      });
      _resetTurnTimer();
    }
  }

  void _beginMatchSequence({VoidCallback? onComplete}) {
    _countdownTimer?.cancel();
    _dealTimer?.cancel();
    _turnTimer?.cancel();
    _matchRulesTimer?.cancel();

    if (widget.isSolo) {
      _isShowingMatchRules = false;
      _hasAcknowledgedRules = true;
      _startDealingPhase(onComplete: onComplete);
      return;
    }

    setState(() {
      _hasAcknowledgedRules = false;
      _isShowingMatchRules = true;
      _isDealingCards = false;
      _isHandFaceDown = true;
      _dealtCardCount = 0;
      _isCountingDown = false;
      _turnProgress = 1.0;
    });
  }

  void _onStartDealingSignal() {
    if (!mounted) return;
    setState(() {
      _isShowingMatchRules = false;
    });
    _startDealingPhase(
      onComplete: () {
        _resetTurnTimer();
        _checkTurnAudioCue(state);
      },
    );
  }

  void _startDealingPhase({VoidCallback? onComplete}) {
    _matchRulesTimer?.cancel();
    _dealTimer?.cancel();

    setState(() {
      _isShowingMatchRules = false;
      _isDealingCards = true;
      _isHandFaceDown = true;
      _dealtCardCount = 0;
    });

    // 1. Play realistic card shuffle riffle sound effect
    AudioManager().playCardShuffle();

    final localCards = state.players
        .firstWhere(
          (p) => p.id == widget.localPlayerId,
          orElse: () => Player(id: '', name: ''),
        )
        .hand;
    final targetCount = localCards.isNotEmpty ? localCards.length : 7;

    Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      _dealTimer = Timer.periodic(const Duration(milliseconds: 170), (dTimer) {
        if (!mounted) {
          dTimer.cancel();
          return;
        }
        if (_dealtCardCount < targetCount) {
          setState(() {
            _dealtCardCount++;
          });
          AudioManager().playCardDeal();
        } else {
          dTimer.cancel();
          _startCountdownPhase(onComplete: onComplete);
        }
      });
    });
  }

  void _startCountdownPhase({VoidCallback? onComplete}) {
    _countdownTimer?.cancel();

    setState(() {
      _isDealingCards = false;
      _isCountingDown = true;
      _countdownValue = 3;
      _isHandFaceDown = true; // Still face down!
    });
    AudioManager().playCountdownTick();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdownValue > 1) {
        setState(() => _countdownValue--);
        AudioManager().playCountdownTick();
      } else if (_countdownValue == 1) {
        setState(() => _countdownValue = 0); // 0 means "GO! 🚀"
        AudioManager().playCountdownGo();
      } else {
        timer.cancel();
        setState(() {
          _isCountingDown = false;
          _isHandFaceDown = false; // All cards flip face up!
        });
        AudioManager().playSfx(SoundEffect.cardPlay);
        _resetTurnTimer();
        _checkTurnAudioCue(state);
        onComplete?.call();
      }
    });
  }

  @override
  void dispose() {
    _startDealingSub?.cancel();
    _serverReadySub?.cancel();
    _chatSub?.cancel();
    _chatMessageTimer?.cancel();
    _matchRulesTimer?.cancel();
    _countdownTimer?.cancel();
    _dealTimer?.cancel();
    _turnTimer?.cancel();
    _botTurnTimer?.cancel();
    _unoAnnouncementTimer?.cancel();
    _netSub?.cancel();
    super.dispose();
  }

  void _checkFinishRankCelebration(GameState s) {
    final me = s.players.firstWhere(
      (p) => p.id == widget.localPlayerId,
      orElse: () => Player(id: '', name: ''),
    );
    if (me.finishRank != null && !_hasShownLocalCelebration) {
      _hasShownLocalCelebration = true;
      AudioManager().playSfx(SoundEffect.winCelebration);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '🎉 YOU FINISHED #${me.finishRank}! Match continues for remaining players...',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: GameColors.accentGold,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  static const List<String> _presetBotNames = [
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

  void _startSoloGame() {
    _hasShownLocalCelebration = false;
    final List<Player> players = [
      Player(
        id: widget.localPlayerId,
        name: widget.localPlayerName,
        avatarIndex: 0,
        isHost: true,
      ),
      for (int i = 1; i < widget.playerCount; i++)
        Player(
          id: 'p_bot$i',
          name: _presetBotNames[(i - 1) % _presetBotNames.length],
          avatarIndex: i % 6,
          isBot: true,
        ),
    ];

    _engine.startGame(
      gameId: 'room_solo_${DateTime.now().millisecondsSinceEpoch}',
      players: players,
      rules: widget.rules,
    );

    setState(() {
      _turnProgress = 1.0;
    });

    _beginMatchSequence(
      onComplete: () {
        _resetTurnTimer();
        _checkTurnAudioCue(_engine.state);
        _checkNextTurnSolo();
      },
    );
  }

  void _startSoloRematch() {
    int startingIndex = 0;
    final winnerIndex = _engine.state.players.indexWhere(
      (p) => p.finishRank == 1 || p.id == _engine.state.winnerId,
    );
    if (winnerIndex != -1) {
      startingIndex = winnerIndex;
    }
    _engine.startRematch(startingPlayerIndex: startingIndex);
    setState(() {
      _turnProgress = 1.0;
    });
    _beginMatchSequence(
      onComplete: () {
        _resetTurnTimer();
        _checkTurnAudioCue(_engine.state);
        _checkNextTurnSolo();
      },
    );
  }

  bool _hasPlayableCards(Player player, GameState s) {
    if (widget.isSolo) return _engine.hasPlayableCard(player);
    return player.hand.any((c) {
      if (c.color == CardColor.wild) return true;
      if (c.color == s.activeColor) return true;
      if (s.topDiscardCard != null) {
        if (c.type == s.topDiscardCard!.type &&
            c.numberValue == s.topDiscardCard!.numberValue) {
          return true;
        }
        if (c.numberValue != null &&
            c.numberValue == s.topDiscardCard!.numberValue) {
          return true;
        }
      }
      return false;
    });
  }

  void _resetTurnTimer() {
    _turnTimer?.cancel();
    _turnProgress = 1.0;

    if (_isShowingMatchRules || _isCountingDown || _isDealingCards) {
      // Do not tick down while rules, countdown or dealing cards!
      return;
    }

    _checkTurnAudioCue(state);

    final current = state.currentTurnPlayer;
    if (current == null) return;

    // Requirement 6: If drawUntilMatch is enabled and player has no match, STOP timer!
    final hasPlayable = _hasPlayableCards(current, state);
    if (widget.rules.drawUntilMatch && !hasPlayable) {
      setState(() {
        _turnProgress = 1.0;
      });
      return;
    }

    const tickMs = 100;
    final totalTicks = (_effectiveTurnSeconds * 1000) ~/ tickMs;
    int currentTick = totalTicks;

    _turnTimer = Timer.periodic(const Duration(milliseconds: tickMs), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      currentTick--;
      setState(() {
        _turnProgress = (currentTick / totalTicks).clamp(0.0, 1.0);
      });

      if (currentTick <= 0) {
        timer.cancel();
        _handleTurnTimeout();
      }
    });
  }

  void _handleTurnTimeout() {
    final current = state.currentTurnPlayer;
    if (current == null) return;

    if (current.cardCount == 1 && !current.hasCalledUno) {
      if (widget.isSolo) {
        _engine.applyUnoPenalty(targetPlayerId: current.id);
        _showUnoAnnouncement(
          '⚠️ ${current.name} forgot to call UNO! (+2 cards)',
        );
        AudioManager().playSfx(SoundEffect.plusTwo);
        setState(() {});
        _resetTurnTimer();
        _checkNextTurnSolo();
        return;
      } else if (widget.isHost) {
        widget.server!.handleCatchUno(
          challengerId: 'HOST_SERVER',
          targetPlayerId: current.id,
        );
        return;
      }
    }

    if (widget.isSolo) {
      _engine.drawCard(playerId: current.id);
      setState(() {});
      _resetTurnTimer();
      _checkNextTurnSolo();
    } else if (widget.isHost) {
      widget.server!.handleDrawCard(playerId: current.id);
    }
  }

  void _checkNextTurnSolo() {
    if (_isShowingMatchRules || _isCountingDown || _isDealingCards) return;
    final current = _engine.state.currentTurnPlayer;
    if (current == null) return;

    if (_checkGameEnd(_engine.state)) return;

    if (current.isBot) {
      _botTurnTimer?.cancel();
      final isContinuousDrawing =
          widget.rules.drawUntilMatch && !_engine.hasPlayableCard(current);
      final delay = isContinuousDrawing ? 650 : (2200 + Random().nextInt(600));
      _botTurnTimer = Timer(Duration(milliseconds: delay), () {
        if (!mounted) return;
        _executeBotMoveSolo(current);
      });
    }
  }

  void _playCardSound(UnoCard card) {
    if (card.type == CardType.wildDrawFour) {
      AudioManager().playSfx(SoundEffect.plusFour);
    } else if (card.type == CardType.drawTwo) {
      AudioManager().playSfx(SoundEffect.plusTwo);
    } else if (card.type == CardType.skip) {
      AudioManager().playSfx(SoundEffect.skip);
    } else if (card.type == CardType.reverse) {
      AudioManager().playSfx(SoundEffect.reverse);
    } else if (card.type == CardType.wild) {
      AudioManager().playSfx(SoundEffect.wildColor);
    } else {
      AudioManager().playSfx(SoundEffect.cardPlay);
    }
  }

  void _executeBotMoveSolo(Player bot) {
    // Bot checks if opponent has 1 card and forgot to call UNO
    for (final opp in _engine.state.players) {
      if (opp.id != bot.id && opp.cardCount == 1 && !opp.hasCalledUno) {
        if (Random().nextDouble() < 0.85) {
          _engine.catchUno(challengerId: bot.id, targetPlayerId: opp.id);
          _showUnoAnnouncement(
            '⚠️ ${bot.name} caught ${opp.name}! (+2 Cards Penalty)',
          );
          AudioManager().playSfx(SoundEffect.plusTwo);
          setState(() {});
          _resetTurnTimer();
          _checkNextTurnSolo();
          return;
        }
      }
    }

    final decision = _botAi.makeMove(
      botHand: bot.hand,
      topDiscardCard: _engine.state.topDiscardCard,
      activeColor: _engine.state.activeColor,
      pendingDrawPenalty: _engine.state.pendingDrawPenalty,
      rules: _engine.state.rules,
    );

    if (decision.shouldDraw || decision.cardToPlay == null) {
      AudioManager().playSfx(SoundEffect.cardDraw);
      _engine.drawCard(playerId: bot.id);
    } else {
      _playCardSound(decision.cardToPlay!);
      _engine.playCard(
        playerId: bot.id,
        cardId: decision.cardToPlay!.id,
        chosenWildColor: decision.chosenWildColor,
      );

      final updatedBot = _engine.state.players.firstWhere(
        (p) => p.id == bot.id,
        orElse: () => bot,
      );
      if (updatedBot.cardCount == 1 && !updatedBot.hasCalledUno) {
        _engine.callUno(playerId: bot.id);
        _showUnoCallNotification(bot.name);
      }
    }

    setState(() {});
    _resetTurnTimer();
    _checkFinishRankCelebration(_engine.state);
    _checkNextTurnSolo();
  }

  bool _checkGameEnd(GameState s) {
    if (s.status == GameStatus.roundOver || s.status == GameStatus.gameOver) {
      _showRoundOverDialog();
      return true;
    }
    return false;
  }

  void _handleLocalPlayCard(UnoCard card) {
    final current = state.currentTurnPlayer;
    if (current == null || current.id != widget.localPlayerId) return;

    _playCardSound(card);

    if (card.color == CardColor.wild) {
      showDialog<CardColor>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => WildColorDialog(
          onColorSelected: (selectedColor) {
            Navigator.of(ctx).pop();
            _dispatchPlayCard(card.id, selectedColor);
          },
        ),
      );
      return;
    }

    _dispatchPlayCard(card.id, null);
  }

  void _dispatchPlayCard(String cardId, CardColor? chosenColor) {
    if (widget.isSolo) {
      _engine.playCard(
        playerId: widget.localPlayerId,
        cardId: cardId,
        chosenWildColor: chosenColor,
      );
      setState(() {});
      _resetTurnTimer();
      _checkFinishRankCelebration(_engine.state);
      _checkNextTurnSolo();
    } else if (widget.isHost) {
      widget.server!.handlePlayCard(
        playerId: widget.localPlayerId,
        cardId: cardId,
        chosenWildColor: chosenColor,
      );
    } else if (widget.isClient) {
      widget.client!.playCard(cardId, chosenWildColor: chosenColor);
    }
  }

  void _handleLocalDrawCard() {
    final current = state.currentTurnPlayer;
    if (current == null || current.id != widget.localPlayerId) return;

    AudioManager().playSfx(SoundEffect.cardDraw);

    if (widget.isSolo) {
      _engine.drawCard(playerId: widget.localPlayerId);
      setState(() {});
      _resetTurnTimer();
      _checkNextTurnSolo();
    } else if (widget.isHost) {
      widget.server!.handleDrawCard(playerId: widget.localPlayerId);
    } else if (widget.isClient) {
      widget.client!.drawCard();
    }
  }

  void _handleLocalCallUno() {
    final localPlayer = state.players.firstWhere(
      (p) => p.id == widget.localPlayerId,
      orElse: () =>
          Player(id: widget.localPlayerId, name: widget.localPlayerName),
    );

    // Requirement 2: Can ONLY be pressed when remaining 1 card
    if (localPlayer.cardCount != 1) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '⚠️ UNO! can only be pressed when you have exactly 1 card remaining!',
          ),
          duration: Duration(milliseconds: 1400),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (localPlayer.hasCalledUno) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🔔 You already called UNO!'),
          duration: Duration(milliseconds: 1000),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (widget.isSolo) {
      _engine.callUno(playerId: widget.localPlayerId);
    } else if (widget.isHost) {
      widget.server!.handleCallUno(playerId: widget.localPlayerId);
    } else if (widget.isClient) {
      widget.client!.callUno();
    }

    _showUnoCallNotification(localPlayer.name);
    setState(() {});
  }

  void _showRoundOverDialog() {
    if (_isLeaderboardOpen) return;
    _isLeaderboardOpen = true;

    AudioManager().playSfx(SoundEffect.winCelebration);
    final sorted = List<Player>.from(state.players)
      ..sort((a, b) {
        final rA = a.finishRank ?? 999;
        final rB = b.finishRank ?? 999;
        if (rA != rB) return rA.compareTo(rB);
        return a.cardCount.compareTo(b.cardCount);
      });

    final firstPlace = sorted.isNotEmpty ? sorted.first : null;
    final secondPlace = sorted.length > 1 ? sorted[1] : null;
    final thirdPlace = sorted.length > 2 ? sorted[2] : null;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        _leaderboardDialogContext = ctx;
        return AlertDialog(
          backgroundColor: GameColors.surfaceDark,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          title: Center(
            child: Column(
              children: [
                const Icon(
                  Icons.emoji_events,
                  color: GameColors.accentGold,
                  size: 36,
                ),
                const SizedBox(height: 6),
                const Text(
                  'TOURNAMENT LEADERBOARD',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                    letterSpacing: 1.1,
                  ),
                ),
                const Text(
                  'Final Standings & Match Statistics',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final c in GameColors.unoRainbow)
                      Expanded(
                        child: Container(
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: c,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Top 3 Podium Visual
                  if (sorted.length >= 2) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // 2nd Place Pillar
                        if (secondPlace != null)
                          _buildPodiumPillar(
                            player: secondPlace,
                            medal: '🥈',
                            rank: 2,
                            pillarHeight: 65,
                            color: Colors.grey.shade400,
                          ),
                        const SizedBox(width: 8),
                        // 1st Place Pillar
                        if (firstPlace != null)
                          _buildPodiumPillar(
                            player: firstPlace,
                            medal: '🥇',
                            rank: 1,
                            pillarHeight: 90,
                            color: GameColors.accentGold,
                            isWinner: true,
                          ),
                        const SizedBox(width: 8),
                        // 3rd Place Pillar
                        if (thirdPlace != null)
                          _buildPodiumPillar(
                            player: thirdPlace,
                            medal: '🥉',
                            rank: 3,
                            pillarHeight: 50,
                            color: const Color(0xFFCD7F32),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],

                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'DETAILED SCOREBOARD',
                      style: TextStyle(
                        color: GameColors.accentGold,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Comprehensive List
                  ...sorted.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final p = entry.value;
                    final rank = p.finishRank ?? (idx + 1);
                    final isMe = p.id == widget.localPlayerId;
                    final hasFinished = p.finishRank != null;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isMe
                            ? GameColors.gold.withValues(alpha: 0.15)
                            : GameColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isMe ? GameColors.gold : Colors.white10,
                          width: isMe ? 1.5 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: rank == 1
                                  ? GameColors.accentGold
                                  : rank == 2
                                  ? Colors.grey.shade400
                                  : rank == 3
                                  ? const Color(0xFFCD7F32)
                                  : Colors.white12,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Text(
                                '$rank',
                                style: TextStyle(
                                  color: rank <= 3
                                      ? Colors.black
                                      : Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      isMe ? 'You (${p.name})' : p.name,
                                      style: TextStyle(
                                        color: isMe
                                            ? GameColors.gold
                                            : Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                    if (p.isBot) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.white10,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: const Text(
                                          'BOT',
                                          style: TextStyle(
                                            color: Colors.white54,
                                            fontSize: 9,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  hasFinished
                                      ? 'Finished ${rank == 1
                                            ? "1st (Champion)"
                                            : rank == 2
                                            ? "2nd"
                                            : "$rank"}'
                                      : '${p.cardCount} cards remaining',
                                  style: TextStyle(
                                    color: hasFinished
                                        ? GameColors.accentGold
                                        : Colors.white54,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                rank == 1 ? 'WINNER 🏆' : 'Rank #$rank',
                                style: TextStyle(
                                  color: rank == 1
                                      ? GameColors.accentGold
                                      : Colors.white70,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                hasFinished
                                    ? 'Cleared Hand'
                                    : '${p.cardCount} cards left',
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          actions: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: Colors.white24),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      AudioManager().playButtonTap();
                      Navigator.of(ctx).pop();
                      _isLeaderboardOpen = false;
                      _leaderboardDialogContext = null;
                      Navigator.of(context).pop();
                    },
                    child: const Text(
                      'MAIN MENU',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (widget.isHost)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GameColors.gold,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () {
                        AudioManager().playButtonTap();
                        Navigator.of(ctx).pop();
                        _isLeaderboardOpen = false;
                        _leaderboardDialogContext = null;
                        _hasShownLocalCelebration = false;
                        widget.server!.startRematch();
                        _beginMatchSequence();
                      },
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.replay, size: 16),
                          SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'REMATCH',
                              style: TextStyle(fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (widget.isSolo)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GameColors.gold,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () {
                        AudioManager().playButtonTap();
                        Navigator.of(ctx).pop();
                        _isLeaderboardOpen = false;
                        _leaderboardDialogContext = null;
                        _hasShownLocalCelebration = false;
                        _startSoloRematch();
                      },
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.replay, size: 16),
                          SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'PLAY AGAIN',
                              style: TextStyle(fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white10,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: GameColors.accentGold,
                            ),
                          ),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Host controls Rematch',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    ).then((_) {
      _isLeaderboardOpen = false;
      _leaderboardDialogContext = null;
    });
  }

  Widget _buildPodiumPillar({
    required Player player,
    required String medal,
    required int rank,
    required double pillarHeight,
    required Color color,
    bool isWinner = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isWinner) const Text('👑', style: TextStyle(fontSize: 18)),
        Text(medal, style: const TextStyle(fontSize: 22)),
        const SizedBox(height: 2),
        SizedBox(
          width: 75,
          child: Text(
            player.id == widget.localPlayerId ? 'You' : player.name,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: player.id == widget.localPlayerId
                  ? GameColors.gold
                  : Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Container(
          width: 75,
          height: pillarHeight,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.25),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
            border: Border.all(color: color, width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '#$rank',
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
              Text(
                '${player.score} pts',
                style: const TextStyle(color: Colors.white70, fontSize: 10),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentState = state;
    final isMyTurn = currentState.currentTurnPlayer?.id == widget.localPlayerId;
    final localPlayer = currentState.players.firstWhere(
      (p) => p.id == widget.localPlayerId,
      orElse: () =>
          Player(id: widget.localPlayerId, name: widget.localPlayerName),
    );

    final isUnoActive =
        (localPlayer.cardCount == 1 && !localPlayer.hasCalledUno);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleLeaveMatch();
      },
      child: Scaffold(
        backgroundColor: GameColors.feltEdge,
        body: RoyalBackground(
          showFrame: false,
          child: SafeArea(
            child: Stack(
              children: [
                // Decorative felt-table rings behind the play area
                const IgnorePointer(child: _TableRings()),
                Column(
                  children: [
                    // 1. Top Bar
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.arrow_back,
                                  color: Colors.white,
                                  size: 23,
                                ),
                                tooltip: 'Leave Match',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: _handleLeaveMatch,
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: GameColors.surfaceDark.withValues(
                                    alpha: 0.88,
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: GameColors.accentGold.withValues(
                                      alpha: 0.55,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      widget.isSolo
                                          ? Icons.smart_toy
                                          : Icons.wifi_tethering,
                                      color: GameColors.gold,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      widget.isSolo
                                          ? 'SOLO (VS BOTS)'
                                          : widget.isHost
                                          ? 'HOST (LOCAL WI-FI)'
                                          : 'CONNECTED TO HOST',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              if (!widget.isSolo) ...[
                                GestureDetector(
                                  onTap: _showInGameChatDialog,
                                  child: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          Color(0xFFE8C96A),
                                          Color(0xFF42A5F5),
                                          Color(0xFF1E88E5),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(11),
                                      border: Border.all(
                                        color: const Color(0xFFE8C96A),
                                        width: 1.2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFFE8C96A)
                                              .withValues(alpha: 0.45),
                                          blurRadius: 10,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.chat_bubble_rounded,
                                      color: Color(0xFF2E0E16),
                                      size: 19,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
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
                                    ),
                                    builder: (_) => const AudioSettingsDialog(),
                                  );
                                },
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color(0xFFFFE082),
                                        Color(0xFFFFB300),
                                        Color(0xFFFF8F00),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(
                                      color: const Color(0xFFFFF176),
                                      width: 1.2,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFFFFB300)
                                            .withValues(alpha: 0.45),
                                        blurRadius: 10,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.music_note,
                                    color: Color(0xFF422800),
                                    size: 20,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // 2. Active Player Spotlight (Top Tier with Dynamic Instructions)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: ActivePlayerSpotlightWidget(
                        activePlayer: currentState.currentTurnPlayer,
                        allPlayers: currentState.players,
                        localPlayerId: widget.localPlayerId,
                        turnProgress: _turnProgress,
                        statusText:
                            (widget.rules.drawUntilMatch &&
                                isMyTurn &&
                                localPlayer.hand.isNotEmpty &&
                                !_isDealingCards &&
                                !_isCountingDown &&
                                !_isShowingMatchRules &&
                                !_hasPlayableCards(localPlayer, currentState))
                            ? '⏳ Must draw cards until match! (Timer Paused)'
                            : (currentState.lastActionDescription ?? ''),
                        pendingPenalty: currentState.pendingDrawPenalty,
                      ),
                    ),

                    // 3. Center Table Arena (Middle Tier - Balanced ergonomic reach)
                    Expanded(
                      child: Align(
                        alignment: const Alignment(0, -0.18),
                        child: CenterTableArenaWidget(
                          topDiscardCard: currentState.topDiscardCard,
                          activeColor: currentState.activeColor,
                          drawPileCount: currentState.drawPileCount,
                          playDirection: currentState.playDirection,
                          isMyTurn: isMyTurn,
                          hasPendingPenalty:
                              currentState.pendingDrawPenalty > 0,
                          pendingPenaltyCount: currentState.pendingDrawPenalty,
                          onDrawCard: _handleLocalDrawCard,
                          onCallUno: _handleLocalCallUno,
                          isUnoButtonActive: isUnoActive,
                        ),
                      ),
                    ),

                    // 4. Local Player Hand (Bottom Tier - Elevated 85px higher for clear visibility and gesture clearance)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 85),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isDealingCards)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: GameColors.accentGold.withValues(
                                      alpha: 0.8,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.style,
                                      color: GameColors.accentGold,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'DISTRIBUTING CARDS ($_dealtCardCount / ${localPlayer.hand.length})',
                                      style: const TextStyle(
                                        color: GameColors.accentGold,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          FannedHandWidget(
                            cards: localPlayer.hand,
                            visibleCount: _isDealingCards
                                ? _dealtCardCount
                                : localPlayer.hand.length,
                            isFaceDown: _isHandFaceDown,
                            isMyTurn: isMyTurn,
                            activeColor: currentState.activeColor,
                            topDiscardCard: currentState.topDiscardCard,
                            pendingPenalty: currentState.pendingDrawPenalty,
                            onPlayCard: _handleLocalPlayCard,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),
                  ],
                ),

                // Floating In-Game Chat Message (Requirement 4)
                if (_activeChatMessage != null)
                  Positioned(
                    top: 56,
                    left: 16,
                    right: 16,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF063A2C)
                              .withValues(alpha: 0.95),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: const Color(0xFFE8C96A),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFE8C96A)
                                  .withValues(alpha: 0.45),
                              blurRadius: 16,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _activeChatMessage!['recipientId'] == null ||
                                      _activeChatMessage!['recipientId'] ==
                                          'ALL'
                                  ? Icons.chat_bubble_outline
                                  : Icons.lock_outline,
                              color: const Color(0xFFE8C96A),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: RichText(
                                overflow: TextOverflow.ellipsis,
                                text: TextSpan(
                                  children: [
                                    TextSpan(
                                      text:
                                          _activeChatMessage!['recipientId'] ==
                                                  null ||
                                              _activeChatMessage!['recipientId'] ==
                                                  'ALL'
                                          ? '${_activeChatMessage!['senderName']}: '
                                          : '${_activeChatMessage!['senderName']} ➜ ${_activeChatMessage!['recipientName']}: ',
                                      style: const TextStyle(
                                        color: Color(0xFFE8C96A),
                                        fontWeight: FontWeight.w900,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                    TextSpan(
                                      text:
                                          _activeChatMessage!['text']
                                              as String? ??
                                          '',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // 5. Floating UNO Announcement Banner (Requirement 2)
                if (_unoAnnouncement != null)
                  Positioned(
                    top: 135,
                    left: 20,
                    right: 20,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFE8252C), Color(0xFFC62828)],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: GameColors.accentGold,
                            width: 2.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFE8252C)
                                  .withValues(alpha: 0.65),
                              blurRadius: 20,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.notifications_active,
                              color: Colors.white,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _unoAnnouncement!,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.1,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // 6. Animated 3-2-1 Countdown Overlay (Requirement 9)
                if (_isCountingDown)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.78),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white12,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: GameColors.accentGold.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.bolt,
                                    color: GameColors.accentGold,
                                    size: 18,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'MATCH STARTING',
                                    style: TextStyle(
                                      color: GameColors.accentGold,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 2.0,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 28),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              transitionBuilder: (child, animation) =>
                                  ScaleTransition(
                                    scale: animation,
                                    child: child,
                                  ),
                              child: Text(
                                _countdownValue > 0
                                    ? '$_countdownValue'
                                    : 'GO! 🚀',
                                key: ValueKey(_countdownValue),
                                style: TextStyle(
                                  fontSize: _countdownValue > 0 ? 104 : 64,
                                  fontWeight: FontWeight.w900,
                                  color: _countdownValue > 0
                                      ? Colors.white
                                      : GameColors.gold,
                                  shadows: [
                                    BoxShadow(
                                      color:
                                          (_countdownValue > 0
                                                  ? GameColors.accentGold
                                                  : GameColors.gold)
                                              .withValues(alpha: 0.8),
                                      blurRadius: 36,
                                      spreadRadius: 8,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // 7. Active Rules Announcement Overlay Before Match Begins (Requirement 8)
                if (_isShowingMatchRules)
                  Positioned.fill(child: _buildMatchRulesOverlay()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showInGameChatDialog() {
    AudioManager().playButtonTap();
    final otherPlayers = state.players
        .where((p) => p.id != widget.localPlayerId)
        .toList();
    String selectedRecipientId = 'ALL';
    String selectedRecipientName = 'All Players';
    final chatMsgController = TextEditingController();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setModalState) {
          return Container(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 16,
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF2B0D14),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border(
                top: BorderSide(
                  color: const Color(0xFFE8C96A).withValues(alpha: 0.5),
                  width: 1.8,
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.8),
                  blurRadius: 25,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Row(
                  children: [
                    Icon(
                      Icons.forum_rounded,
                      color: Color(0xFFE8C96A),
                      size: 22,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'IN-GAME CHAT & REACTIONS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'SEND TO:',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          AudioManager().playButtonTap();
                          setModalState(() {
                            selectedRecipientId = 'ALL';
                            selectedRecipientName = 'All Players';
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: selectedRecipientId == 'ALL'
                                ? const Color(0xFFE8C96A)
                                      .withValues(alpha: 0.25)
                                : const Color(0xFF3A1220),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selectedRecipientId == 'ALL'
                                  ? const Color(0xFFE8C96A)
                                  : Colors.white12,
                              width: 1.2,
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.campaign,
                                color: Color(0xFFE8C96A),
                                size: 14,
                              ),
                              SizedBox(width: 4),
                              Text(
                                '📢 All Players',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      ...otherPlayers.map((p) {
                        final isSel = selectedRecipientId == p.id;
                        return GestureDetector(
                          onTap: () {
                            AudioManager().playButtonTap();
                            setModalState(() {
                              selectedRecipientId = p.id;
                              selectedRecipientName = p.name;
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: isSel
                                  ? const Color(0xFFE8C96A)
                                        .withValues(alpha: 0.25)
                                  : const Color(0xFF3A1220),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSel
                                    ? const Color(0xFFE8C96A)
                                    : Colors.white12,
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.person,
                                  color: Colors.white70,
                                  size: 13,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  p.name,
                                  style: TextStyle(
                                    color: isSel
                                        ? Colors.white
                                        : Colors.white70,
                                    fontSize: 11.5,
                                    fontWeight: isSel
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'QUICK PHRASES:',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children:
                      [
                        'UNO is mine! 😎',
                        'Nice move! 👍',
                        'Hurry up! ⏳',
                        'Watch out! 🔥',
                        'Good game! 🎉',
                        'Oops! 😅',
                        'No way! 😱',
                        'Draw 4 for you! 😈',
                      ].map((phrase) {
                        return GestureDetector(
                          onTap: () {
                            _sendChatMessage(
                              text: phrase,
                              recipientId: selectedRecipientId == 'ALL'
                                  ? null
                                  : selectedRecipientId,
                              recipientName: selectedRecipientName,
                            );
                            Navigator.of(sheetCtx).pop();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2E0E16),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFE8C96A)
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              phrase,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: chatMsgController,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                        decoration: InputDecoration(
                          hintText:
                              'Message ${selectedRecipientId == "ALL" ? "everyone" : selectedRecipientName}...',
                          hintStyle: const TextStyle(
                            color: Colors.white38,
                            fontSize: 12,
                          ),
                          filled: true,
                          fillColor: const Color(0xFF1E0810),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Colors.white12),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: Color(0xFFE8C96A),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        final text = chatMsgController.text.trim();
                        if (text.isNotEmpty) {
                          _sendChatMessage(
                            text: text,
                            recipientId: selectedRecipientId == 'ALL'
                                ? null
                                : selectedRecipientId,
                            recipientName: selectedRecipientName,
                          );
                          Navigator.of(sheetCtx).pop();
                        }
                      },
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFD9A92F), Color(0xFFD9A92F)],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFD9A92F)
                                  .withValues(alpha: 0.4),
                              blurRadius: 10,
                            ),
                          ],
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.send_rounded,
                            color: Colors.black,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _sendChatMessage({
    required String text,
    String? recipientId,
    required String recipientName,
  }) {
    AudioManager().playButtonTap();
    if (widget.isHost) {
      widget.server!.sendChatMessage(
        text: text,
        recipientId: recipientId,
        senderName: widget.localPlayerName,
        recipientName: recipientName,
      );
    } else if (widget.isClient) {
      widget.client!.sendChatMessage(
        text: text,
        recipientId: recipientId,
        recipientName: recipientName,
      );
    }
  }

  void _handleIncomingChatMessage(Map<String, dynamic> chatData) {
    AudioManager().playButtonTap();
    _chatMessageTimer?.cancel();
    setState(() {
      _activeChatMessage = chatData;
    });
    _chatMessageTimer = Timer(const Duration(milliseconds: 3800), () {
      if (mounted) setState(() => _activeChatMessage = null);
    });
  }

  Widget _buildMatchRulesOverlay() {
    final rules = widget.rules;
    final totalPlayers = state.players.length;
    final readyCount = widget.isHost ? widget.server!.readyPlayerIds.length : 1;

    final activeRules = <Map<String, dynamic>>[];
    if (rules.allowStacking) {
      activeRules.add({
        'icon': Icons.layers,
        'title': '🥞 Card Stacking (+2 on +2, +4 on +4)',
        'desc': 'Stack draw cards to pass penalties forward',
      });
    }
    if (rules.drawUntilMatch) {
      activeRules.add({
        'icon': Icons.all_inclusive,
        'title': '🔄 Draw Until Match',
        'desc': 'Keep drawing cards until a playable card is found',
      });
    }
    if (rules.allow7_0) {
      activeRules.add({
        'icon': Icons.swap_horiz,
        'title': '🔁 7-0 Hand Swap',
        'desc': 'Playing 7 swaps hands; playing 0 rotates all hands',
      });
    }
    if (rules.allowJumpIn) {
      activeRules.add({
        'icon': Icons.flash_on,
        'title': '⚡ Jump-In Rule',
        'desc': 'Play an identical card immediately out of turn',
      });
    }
    if (rules.skipBounce) {
      activeRules.add({
        'icon': Icons.skip_next,
        'title': '⏭️ Skip Bounce',
        'desc': 'Playing Skip passes skip penalty forward',
      });
    }
    if (rules.pureWildFour) {
      activeRules.add({
        'icon': Icons.style,
        'title': '🃏 Pure Wild +4',
        'desc': 'Wild +4 can be played anytime without bluff challenges',
      });
    }
    if (rules.mercyRule) {
      activeRules.add({
        'icon': Icons.shield,
        'title': '🛡️ The Mercy Rule',
        'desc': 'Holding 15 or more cards eliminates the player',
      });
    }
    if (rules.doublePlay) {
      activeRules.add({
        'icon': Icons.filter_2,
        'title': '👯 Double Play',
        'desc': 'Play pairs of matching number cards together',
      });
    }
    if (rules.superStack) {
      activeRules.add({
        'icon': Icons.bolt,
        'title': '💥 Super Stack (+2 on +4)',
        'desc': 'Stack +2 on +4 cards and vice versa',
      });
    }
    if (rules.quickBlitz) {
      activeRules.add({
        'icon': Icons.speed,
        'title': '⏱️ Quick Blitz',
        'desc': 'Fast 15-second blitz turn timer',
      });
    }
    if (rules.safeUno) {
      activeRules.add({
        'icon': Icons.verified_user,
        'title': '🤝 Safe UNO Protection',
        'desc': 'Friendly family grace period before UNO penalty',
      });
    }
    if (rules.reverseDeflection) {
      activeRules.add({
        'icon': Icons.replay,
        'title': '🔄 Reverse Deflection',
        'desc': 'Playing Reverse reflects draw penalty to attacker',
      });
    }
    if (rules.forcePlayDrawn) {
      activeRules.add({
        'icon': Icons.casino,
        'title': '🎲 Blind Mystery Draw',
        'desc': 'Matching card drawn from deck must be played instantly',
      });
    }
    if (rules.monopolyColor) {
      activeRules.add({
        'icon': Icons.palette,
        'title': '🎨 Monopoly Color Lock',
        'desc': 'Wild color is locked for 2 subsequent turns',
      });
    }

    return Container(
      color: Colors.black.withValues(alpha: 0.88),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 380, maxHeight: 600),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF2E0E16),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: const Color(0xFFE8C96A).withValues(alpha: 0.8),
              width: 1.8,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFE8C96A).withValues(alpha: 0.35),
                blurRadius: 28,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.gavel,
                    color: GameColors.accentGold,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.isHost ? 'HOST MATCH RULES' : 'ACTIVE MATCH RULES',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Review match rules. Click below to confirm before the match begins.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
              const SizedBox(height: 14),

              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (activeRules.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.check_circle,
                              color: Color(0xFFD9A92F),
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Official UNO Rules (No Stacking, 1-Draw Limit, Official UNO Penalties)',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ...activeRules.map(
                        (r) => Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2E0E16),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFFE8C96A)
                                  .withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                r['icon'] as IconData,
                                color: const Color(0xFFE8C96A),
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      r['title'] as String,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      r['desc'] as String,
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFD9A92F)
                                      .withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'ACTIVE',
                                  style: TextStyle(
                                    color: Color(0xFFD9A92F),
                                    fontSize: 9,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.timer_outlined,
                            color: Colors.white70,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Turn Timer: ${rules.effectiveTurnTimeout}s Limit',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              if (!_hasAcknowledgedRules)
                Container(
                  width: double.infinity,
                  height: 50,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFD9A92F), Color(0xFFD9A92F)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFD9A92F).withValues(alpha: 0.5),
                        blurRadius: 18,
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
                        setState(() => _hasAcknowledgedRules = true);
                        if (widget.isHost) {
                          widget.server!.acknowledgeRules(widget.localPlayerId);
                        } else if (widget.isClient) {
                          widget.client!.acknowledgeRules();
                        }
                      },
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            color: Colors.black,
                            size: 22,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'YES, I HAVE READ',
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else ...[
                if (widget.isClient)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B0D14),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFE8C96A).withValues(alpha: 0.5),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFFE8C96A),
                          ),
                        ),
                        SizedBox(width: 10),
                        Text(
                          '✓ READY! WAITING FOR OTHERS...',
                          style: TextStyle(
                            color: Color(0xFFE8C96A),
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (widget.isHost) ...[
                  Container(
                    width: double.infinity,
                    height: 50,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFD9A92F), Color(0xFFD9A92F)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFD9A92F).withValues(alpha: 0.5),
                          blurRadius: 18,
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
                          widget.server!.triggerStartDealing();
                        },
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.black,
                              size: 24,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'START MATCH ($readyCount / $totalPlayers Ready)',
                              style: const TextStyle(
                                color: Colors.black,
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Concentric cream rings printed on the felt, like a real card table.
/// Purely decorative; wrapped in [IgnorePointer] by the caller.
class _TableRings extends StatelessWidget {
  const _TableRings();

  @override
  Widget build(BuildContext context) {
    Widget ring(double size, double alpha) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: GameColors.cream.withValues(alpha: alpha),
          width: 1.6,
        ),
      ),
    );

    return Center(
      child: Stack(
        alignment: Alignment.center,
        children: [ring(340, 0.10), ring(262, 0.13), ring(196, 0.16)],
      ),
    );
  }
}
