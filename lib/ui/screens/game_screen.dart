import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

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
  Timer? _botReactionTimer;
  Timer? _botJumpInTimer;
  // Hand selection lifted from FannedHandWidget (Double Play pair).
  String? _selectedHandCardId;
  // Solo bot guards: react / jump-in at most once per pending prompt /
  // top card, so pacing timers can never loop or re-roll.
  String? _botReactionSignature;
  String? _botJumpInTopCardId;
  // Drawn wild whose color dialog was already auto-opened.
  String? _autoWildDialogCardId;
  String? _lastReactionPromptKey;
  Timer? _countdownTimer;
  Timer? _dealTimer;
  Timer? _matchRulesTimer;
  Timer? _unoAnnouncementTimer;
  double _turnProgress = 1.0;
  // Quick Blitz (15s) overrides the configured timeout via GameRules.
  int get _effectiveTurnSeconds => widget.rules.effectiveTurnTimeout;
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
  // Guards host turn-timeout UNO penalty: if stricter engine validation
  // makes the catch a no-op, the next timeout must advance the turn
  // (draw) instead of retrying the penalty forever.
  String? _hostUnoPenaltyTimeoutKey;
  String? _unoAnnouncement;
  String? _lastNotifiedAction;
  Map<String, dynamic>? _activeChatMessage;
  Timer? _chatMessageTimer;
  StreamSubscription<void>? _startDealingSub;
  StreamSubscription<Set<String>>? _serverReadySub;
  StreamSubscription<Map<String, dynamic>>? _chatSub;

  // Connection-error / reconnect banner (M-15, client mode only),
  // driven by GameClient.connectionStatus + playerEventStream.
  StreamSubscription<String>? _clientErrorSub;
  StreamSubscription<Map<String, dynamic>>? _playerEventSub;
  bool _isReconnecting = false;
  bool _showReconnected = false;
  Timer? _reconnectedTimer;
  ClientConnectionStatus _lastConnectionStatus =
      ClientConnectionStatus.disconnected;
  final Set<String> _disconnectedOpponentIds = {};
  String? _seatNotice;
  Timer? _seatNoticeTimer;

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
      } else if (action.toLowerCase().contains('disconnect') ||
          action.toLowerCase().contains('reconnect') ||
          action.toLowerCase().contains('left the')) {
        _showUnoAnnouncement(action);
      } else if (action.toLowerCase().contains('eliminat') ||
          action.contains('💀')) {
        // Mercy Rule elimination: lastActionDescription also shows in
        // the spotlight; banner makes sure it is not missed.
        AudioManager().playSfx(SoundEffect.skip);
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

  /// Authoritative rules (state carries them in every mode).
  GameRules get _rules => state.players.isEmpty ? widget.rules : state.rules;

  /// 'skipBounce' | 'reverseDeflection' | 'wildChallenge' | null.
  /// Normalized so it works whether the engine stores a String or an
  /// enum with those value names.
  String? get _pendingReactionType {
    final t = state.pendingReactionType;
    if (t == null) return null;
    return t.toString().split('.').last;
  }

  bool get _hasPendingReaction =>
      _pendingReactionType != null ||
      state.status == GameStatus.challengePending;

  String? get _pendingReactionPlayerId =>
      state.pendingReactionPlayerId ??
      (state.status == GameStatus.challengePending
          ? state.currentTurnPlayer?.id
          : null);

  Player? _playerById(String? id) {
    if (id == null) return null;
    for (final p in state.players) {
      if (p.id == id) return p;
    }
    return null;
  }

  bool get _introPhaseActive =>
      _isShowingMatchRules || _isCountingDown || _isDealingCards;

  bool get _isLocalReactionPending =>
      _hasPendingReaction &&
      _pendingReactionPlayerId == widget.localPlayerId &&
      (state.status == GameStatus.playing ||
          state.status == GameStatus.challengePending);

  /// Cards [player] may react with right now, best first (matching
  /// the top/active color preferred for the one-tap banner button).
  List<UnoCard> _eligibleReactionCards(Player player) {
    final type = switch (_pendingReactionType) {
      'skipBounce' => CardType.skip,
      'reverseDeflection' => CardType.reverse,
      _ => null,
    };
    if (type == null) return const [];
    final cards = player.hand.where((c) => c.type == type).toList();
    int rank(UnoCard c) =>
        (c.color == state.topDiscardCard?.color || c.color == state.activeColor)
        ? 0
        : 1;
    cards.sort((a, b) => rank(a).compareTo(rank(b)));
    return cards;
  }

  /// Exactly identical card (color + type + number) to [top], if held.
  /// Wild cards never qualify for Jump-In (even Wild on Wild).
  UnoCard? _identicalCardIn(List<UnoCard> hand, UnoCard? top) {
    if (top == null || top.type.isWildCard) return null;
    for (final c in hand) {
      if (!c.type.isWildCard &&
          c.color == top.color &&
          c.type == top.type &&
          c.numberValue == top.numberValue) {
        return c;
      }
    }
    return null;
  }

  bool _canLocalJumpIn(Player localPlayer) =>
      _rules.allowJumpIn &&
      !_introPhaseActive &&
      state.status == GameStatus.playing &&
      state.currentTurnPlayer?.id != widget.localPlayerId &&
      !_hasPendingReaction &&
      state.pendingDrawPenalty == 0 &&
      state.drawnCardId == null &&
      !localPlayer.isEliminated &&
      localPlayer.finishRank == null &&
      _identicalCardIn(localPlayer.hand, state.topDiscardCard) != null;

  CardColor? get _lockedColor =>
      (state.colorLockTurnsRemaining > 0 &&
          state.colorLockColor != null &&
          state.colorLockColor!.isPlayableColor)
      ? state.colorLockColor
      : null;

  /// Wild color choice honoring Monopoly lock: locked color is
  /// auto-selected with a note instead of opening the dialog.
  void _chooseWildColor(UnoCard card, ValueChanged<CardColor?> onChosen) {
    final lock = _lockedColor;
    if (lock != null) {
      _showUnoAnnouncement(
        '🎨 Color locked: ${lock.displayName.toUpperCase()}',
      );
      onChosen(lock);
      return;
    }
    showDialog<CardColor>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => WildColorDialog(
        onColorSelected: (selectedColor) {
          Navigator.of(ctx).pop();
          onChosen(selectedColor);
        },
      ),
    );
  }

  /// Common solo post-action refresh: announcements, timer, end
  /// check, drawn-wild dialog, bot reaction/jump-in/turn scheduling.
  void _afterSoloAction() {
    if (!mounted) return;
    setState(() {});
    _checkUnoAnnouncements(_engine.state);
    _resetTurnTimer();
    _checkFinishRankCelebration(_engine.state);
    _checkNextTurnSolo();
  }

  void _dispatchReaction({UnoCard? card, bool challenge = false}) {
    if (!_isLocalReactionPending) return;
    // Double-tap / stale card guard.
    if (card != null) {
      final localPlayer = _playerById(widget.localPlayerId);
      if (localPlayer == null ||
          !_eligibleReactionCards(localPlayer).any((c) => c.id == card.id)) {
        return;
      }
    }
    if (card != null) {
      _playCardSound(card);
    } else {
      AudioManager().playSfx(
        challenge ? SoundEffect.plusFour : SoundEffect.buttonTap,
      );
    }
    if (widget.isSolo) {
      try {
        _engine.reactToPending(
          playerId: widget.localPlayerId,
          cardId: card?.id,
          challenge: challenge,
        );
      } catch (_) {
        _showUnoAnnouncement('That reaction is not allowed!');
        setState(() {});
        return;
      }
      _afterSoloAction();
    } else if (widget.isHost) {
      widget.server!.handleReaction(
        playerId: widget.localPlayerId,
        cardId: card?.id,
        challenge: challenge,
      );
    } else if (widget.isClient) {
      widget.client!.sendReaction(cardId: card?.id, challenge: challenge);
    }
  }

  /// Decline/accept a pending reaction. [playerId] defaults to the
  /// local player; timer expiry passes the pending player (solo/host
  /// are authoritative for everyone, a client only for itself).
  void _dispatchDeclineReaction({String? playerId}) {
    final id = playerId ?? widget.localPlayerId;
    if (!_hasPendingReaction || _pendingReactionPlayerId != id) return;
    if (widget.isSolo) {
      try {
        _engine.declineReaction(playerId: id);
      } catch (_) {
        setState(() {});
        return;
      }
      _afterSoloAction();
    } else if (widget.isHost) {
      widget.server!.handleDeclineReaction(playerId: id);
    } else if (widget.isClient && id == widget.localPlayerId) {
      widget.client!.sendDeclineReaction();
    }
  }

  void _dispatchJumpIn(UnoCard card) {
    final localPlayer = _playerById(widget.localPlayerId);
    if (localPlayer == null || !_canLocalJumpIn(localPlayer)) return;
    if (_identicalCardIn([card], state.topDiscardCard) == null) return;
    if (card.color == CardColor.wild) {
      _chooseWildColor(card, (color) => _doJumpIn(card, color));
    } else {
      _doJumpIn(card, null);
    }
  }

  void _doJumpIn(UnoCard card, CardColor? chosenColor) {
    // Stale dialog answer: opportunity may have passed meanwhile.
    final localPlayer = _playerById(widget.localPlayerId);
    if (localPlayer == null || !_canLocalJumpIn(localPlayer)) return;
    _playCardSound(card);
    if (widget.isSolo) {
      try {
        _engine.jumpIn(
          playerId: widget.localPlayerId,
          cardId: card.id,
          chosenWildColor: chosenColor,
        );
      } catch (_) {
        _showUnoAnnouncement('Jump-In not allowed right now!');
        setState(() {});
        return;
      }
      _showUnoAnnouncement('⚡ You jumped in!');
      _afterSoloAction();
    } else if (widget.isHost) {
      widget.server!.handleJumpIn(
        playerId: widget.localPlayerId,
        cardId: card.id,
        chosenWildColor: chosenColor,
      );
    } else if (widget.isClient) {
      widget.client!.sendJumpIn(card.id, chosenWildColor: chosenColor);
    }
  }

  void _dispatchPlayDouble(UnoCard first, UnoCard second) {
    if (state.currentTurnPlayer?.id != widget.localPlayerId) return;
    if (_hasPendingReaction || state.drawnCardId != null) return;
    _playCardSound(first);
    _selectedHandCardId = null;
    if (widget.isSolo) {
      try {
        _engine.playDouble(
          playerId: widget.localPlayerId,
          cardId1: first.id,
          cardId2: second.id,
        );
      } catch (_) {
        _showUnoAnnouncement('That pair cannot be played together!');
        setState(() {});
        return;
      }
      _showUnoAnnouncement('👯 Double Play!');
      _afterSoloAction();
    } else if (widget.isHost) {
      widget.server!.handlePlayDouble(
        playerId: widget.localPlayerId,
        cardId1: first.id,
        cardId2: second.id,
      );
    } else if (widget.isClient) {
      widget.client!.sendPlayDouble(first.id, second.id);
    }
  }

  void _handleLocalCatchUno(Player target) {
    // Safe UNO grace: no catch until the grace actions run out.
    if (state.unoCatchableAfterActions > 0) {
      _showUnoAnnouncement('🤝 Safe UNO grace — too soon to catch!');
      return;
    }
    AudioManager().playSfx(SoundEffect.plusTwo);
    if (widget.isSolo) {
      _engine.catchUno(
        challengerId: widget.localPlayerId,
        targetPlayerId: target.id,
      );
      setState(() {});
      _checkUnoAnnouncements(_engine.state);
    } else if (widget.isHost) {
      widget.server!.handleCatchUno(
        challengerId: widget.localPlayerId,
        targetPlayerId: target.id,
      );
    } else if (widget.isClient) {
      widget.client!.catchUno(target.id);
    }
    _showUnoAnnouncement('⚠️ You caught ${target.name}! (+2 cards)');
  }

  /// Force-play-drawn wild: open the color dialog (or auto-apply the
  /// locked color) once, without waiting for a tap.
  void _maybeAutoOpenDrawnWild() {
    if (!mounted || _introPhaseActive) return;
    final drawnId = state.drawnCardId;
    if (drawnId == null) {
      _autoWildDialogCardId = null;
      return;
    }
    if (!state.drawnCardMustPlay ||
        state.currentTurnPlayer?.id != widget.localPlayerId ||
        state.status != GameStatus.playing ||
        _autoWildDialogCardId == drawnId) {
      return;
    }
    final localPlayer = _playerById(widget.localPlayerId);
    UnoCard? drawn;
    for (final c in localPlayer?.hand ?? const <UnoCard>[]) {
      if (c.id == drawnId) drawn = c;
    }
    if (drawn == null || drawn.color != CardColor.wild) return;
    _autoWildDialogCardId = drawnId;
    final card = drawn;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || state.drawnCardId != drawnId) return;
      _chooseWildColor(card, (color) => _dispatchPlayCard(card.id, color));
    });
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
        _maybeAutoOpenDrawnWild();
        _checkFinishRankCelebration(newState);
        _checkGameEnd(newState);
      });
      _resetTurnTimer();
    } else if (widget.isClient) {
      _clientState = widget.client!.currentState;
      _lastConnectionStatus = widget.client!.connectionStatus.value;
      _isReconnecting =
          _lastConnectionStatus == ClientConnectionStatus.reconnecting;
      widget.client!.connectionStatus.addListener(_onConnectionStatusChanged);
      _clientErrorSub = widget.client!.errorStream.listen((error) {
        if (!mounted) return;
        final lower = error.toLowerCase();
        final isConnectionError =
            lower.contains('disconnect') ||
            lower.contains('reconnect') ||
            lower.contains('connection') ||
            lower.contains('room code');
        // While reconnecting, the banner covers it; a give-up message
        // (status already disconnected) and other server errors are
        // shown so they are not silently lost.
        if (!isConnectionError ||
            widget.client!.connectionStatus.value ==
                ClientConnectionStatus.disconnected) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error), backgroundColor: GameColors.red),
          );
        }
      });
      _playerEventSub = widget.client!.playerEventStream.listen(_onPlayerEvent);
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
        _maybeAutoOpenDrawnWild();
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

  void _onConnectionStatusChanged() {
    if (!mounted) return;
    final status = widget.client!.connectionStatus.value;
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

  /// Opponent seat events (disconnected / rejoined / left) from the
  /// server. Disconnected opponents stay indicated until they rejoin
  /// or their seat is released.
  void _onPlayerEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    final playerId = event['playerId'] as String?;
    final kind = event['event'] as String?;
    if (playerId == null || kind == null) return;
    if (playerId == widget.localPlayerId) return;
    final name = _playerById(playerId)?.name ?? 'A player';
    setState(() {
      switch (kind) {
        case 'disconnected':
          _disconnectedOpponentIds.add(playerId);
          _seatNotice = null;
        case 'rejoined':
          _disconnectedOpponentIds.remove(playerId);
          _seatNotice = '$name reconnected';
        case 'left':
          _disconnectedOpponentIds.remove(playerId);
          _seatNotice = '$name left the game';
      }
    });
    if (_seatNotice != null) {
      _seatNoticeTimer?.cancel();
      _seatNoticeTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _seatNotice = null);
      });
    }
  }

  Widget? _buildConnectionBanner() {
    String? text;
    Color color = GameColors.gold;
    IconData icon = Icons.check_circle;
    var showSpinner = false;

    if (_isReconnecting) {
      text = 'Reconnecting…';
      color = Colors.amber;
      icon = Icons.sync;
      showSpinner = true;
    } else if (_showReconnected) {
      text = 'Reconnected';
    } else if (_disconnectedOpponentIds.isNotEmpty) {
      final names = _disconnectedOpponentIds
          .map((id) => _playerById(id)?.name ?? 'A player')
          .join(', ');
      text = '$names disconnected — waiting to reconnect…';
      color = Colors.amber;
      icon = Icons.wifi_off;
    } else if (_seatNotice != null) {
      text = _seatNotice;
      icon = Icons.info_outline;
    }
    if (text == null) return null;

    return Positioned(
      top: 64,
      left: 20,
      right: 20,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: GameColors.surfaceDark.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color, width: 1.6),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showSpinner)
                SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              else
                Icon(icon, color: color, size: 17),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  text,
                  style: TextStyle(
                    color: color,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (widget.isClient) {
      widget.client!.connectionStatus.removeListener(
        _onConnectionStatusChanged,
      );
    }
    _clientErrorSub?.cancel();
    _playerEventSub?.cancel();
    _reconnectedTimer?.cancel();
    _seatNoticeTimer?.cancel();
    _startDealingSub?.cancel();
    _serverReadySub?.cancel();
    _chatSub?.cancel();
    _chatMessageTimer?.cancel();
    _matchRulesTimer?.cancel();
    _countdownTimer?.cancel();
    _dealTimer?.cancel();
    _turnTimer?.cancel();
    _botTurnTimer?.cancel();
    _botReactionTimer?.cancel();
    _botJumpInTimer?.cancel();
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
    _resetHouseRuleGuards();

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
    _resetHouseRuleGuards();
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

  void _resetHouseRuleGuards() {
    _botReactionTimer?.cancel();
    _botJumpInTimer?.cancel();
    _botReactionSignature = null;
    // The flipped starting card is not a jump-in opportunity.
    _botJumpInTopCardId = _engine.state.topDiscardCard?.id;
    _selectedHandCardId = null;
    _autoWildDialogCardId = null;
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

    if (state.status == GameStatus.roundOver ||
        state.status == GameStatus.gameOver ||
        state.status == GameStatus.lobby) {
      return;
    }

    // Audio cue once when a reaction prompt lands on the local player.
    if (_isLocalReactionPending) {
      final key =
          '$_pendingReactionType:${state.topDiscardCard?.id}:'
          '${state.pendingDrawPenalty}';
      if (key != _lastReactionPromptKey) {
        _lastReactionPromptKey = key;
        AudioManager().playYourTurn();
      }
    } else {
      _lastReactionPromptKey = null;
    }

    _checkTurnAudioCue(state);

    final current = state.currentTurnPlayer;
    if (current == null && !_hasPendingReaction) return;

    // Requirement 6: If drawUntilMatch is enabled and player has no match, STOP timer!
    // A pending drawn card (play it or PASS) is always timed, never
    // paused; neither is a pending reaction / +4 challenge — the
    // reactor/challenger is on the clock and expiry auto-declines.
    final hasPlayable = current != null && _hasPlayableCards(current, state);
    if (!_hasPendingReaction &&
        widget.rules.drawUntilMatch &&
        !hasPlayable &&
        state.drawnCardId == null) {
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
    // Reaction / +4 challenge expiry = accept (decline the reaction).
    if (_hasPendingReaction) {
      final pendingId = _pendingReactionPlayerId;
      if (pendingId != null) {
        _dispatchDeclineReaction(playerId: pendingId);
      }
      return;
    }

    final current = state.currentTurnPlayer;
    if (current == null) return;

    // Force-play-drawn: timeout plays the drawn card (wild takes the
    // locked/active color) instead of passing, so play cannot stall.
    if (state.drawnCardId != null && state.drawnCardMustPlay) {
      final drawnId = state.drawnCardId!;
      UnoCard? drawn;
      for (final c in current.hand) {
        if (c.id == drawnId) drawn = c;
      }
      final wildColor = (drawn?.color == CardColor.wild)
          ? (_lockedColor ?? state.activeColor)
          : null;
      if (widget.isSolo && state.status == GameStatus.playing) {
        _engine.playCard(
          playerId: current.id,
          cardId: drawnId,
          chosenWildColor: wildColor,
        );
        _afterSoloAction();
      } else if (widget.isHost) {
        widget.server!.handlePlayCard(
          playerId: current.id,
          cardId: drawnId,
          chosenWildColor: wildColor,
        );
      } else if (widget.isClient && current.id == widget.localPlayerId) {
        widget.client!.playCard(drawnId, chosenWildColor: wildColor);
      }
      return;
    }

    // Drawn-card pending: timeout PASSes (never draws a second card).
    if (state.drawnCardId != null) {
      if (widget.isSolo && state.status == GameStatus.playing) {
        _engine.passTurn(playerId: current.id);
        setState(() {});
        _resetTurnTimer();
        _checkNextTurnSolo();
      } else if (widget.isHost) {
        widget.server!.handlePassTurn(playerId: current.id);
      } else if (widget.isClient && current.id == widget.localPlayerId) {
        // Host timer is authoritative too; engine validation makes a
        // duplicate/stale pass a no-op.
        widget.client!.sendPassTurn();
      }
      return;
    }

    if (current.cardCount == 1 && !current.hasCalledUno) {
      if (widget.isSolo) {
        _engine.applyUnoPenalty(targetPlayerId: current.id);
        final penalized = _engine.state.players.firstWhere(
          (p) => p.id == current.id,
          orElse: () => current,
        );
        if (penalized.cardCount != current.cardCount) {
          _showUnoAnnouncement(
            '⚠️ ${current.name} forgot to call UNO! (+2 cards)',
          );
          AudioManager().playSfx(SoundEffect.plusTwo);
          setState(() {});
          _resetTurnTimer();
          _checkNextTurnSolo();
          return;
        }
        // Penalty was a no-op under stricter validation: fall through
        // to the normal timeout draw so the turn still advances.
      } else if (widget.isHost &&
          state.unoVulnerablePlayerId == current.id &&
          state.unoCatchableAfterActions == 0) {
        // Stricter catch validation: only inside the vulnerability
        // window, and the challenger must be a real player (the old
        // 'HOST_SERVER' challenger is now always a no-op). Outside the
        // window, fall through to the timeout draw immediately rather
        // than wasting a second full timer on an invalid catch.
        String? challengerId;
        for (final p in state.players) {
          if (p.id != current.id && p.finishRank == null) {
            challengerId = p.id;
            if (p.id == widget.localPlayerId) break;
          }
        }
        final key =
            '${current.id}:${current.cardCount}:${state.topDiscardCard?.id}';
        if (challengerId != null && _hostUnoPenaltyTimeoutKey != key) {
          _hostUnoPenaltyTimeoutKey = key;
          widget.server!.handleCatchUno(
            challengerId: challengerId,
            targetPlayerId: current.id,
          );
          return;
        }
        // Catch already attempted for this situation: fall through to
        // the timeout draw instead of looping.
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
    // Client: host timer is authoritative for non-drawn timeouts.
  }

  void _checkNextTurnSolo() {
    if (_isShowingMatchRules || _isCountingDown || _isDealingCards) return;
    final current = _engine.state.currentTurnPlayer;
    if (current == null) return;

    if (_checkGameEnd(_engine.state)) return;

    _maybeAutoOpenDrawnWild();

    // Pending reaction/challenge: a bot reactor answers with pacing;
    // a human reactor uses the banner (turn timer auto-declines).
    // Normal bot turns wait until the reaction resolves.
    if (_hasPendingReaction) {
      _botTurnTimer?.cancel();
      _scheduleBotReactionIfNeeded();
      return;
    }

    // A bot holding an identical card may jump in after a play.
    _maybeScheduleBotJumpIn();

    if (current.isBot) {
      _botTurnTimer?.cancel();
      final isContinuousDrawing =
          widget.rules.drawUntilMatch && !_engine.hasPlayableCard(current);
      // Bot with a pending drawn card resolves it (play or pass) promptly.
      final hasDrawnPending = _engine.state.drawnCardId != null;
      final delay = hasDrawnPending
          ? 900
          : isContinuousDrawing
          ? 650
          : (2200 + Random().nextInt(600));
      _botTurnTimer = Timer(Duration(milliseconds: delay), () {
        if (!mounted) return;
        _executeBotMoveSolo(current);
      });
    }
  }

  void _botCallUnoIfNeeded(Player bot) {
    final updated = _playerById(bot.id) ?? bot;
    if (updated.cardCount == 1 && !updated.hasCalledUno) {
      _engine.callUno(playerId: bot.id);
      _showUnoCallNotification(bot.name);
    }
  }

  /// Solo bot reaction: bounce/deflect ~80% when able, challenge a
  /// +4 ~40%, otherwise accept. Scheduled once per pending prompt.
  void _scheduleBotReactionIfNeeded() {
    final pendingId = _pendingReactionPlayerId;
    final reactor = _playerById(pendingId);
    if (reactor == null || !reactor.isBot) return;
    final signature =
        '$_pendingReactionType:$pendingId:'
        '${state.topDiscardCard?.id}:${state.pendingDrawPenalty}';
    if (signature == _botReactionSignature) return;
    _botReactionSignature = signature;
    _botReactionTimer?.cancel();
    _botReactionTimer = Timer(
      Duration(milliseconds: 900 + Random().nextInt(600)),
      () {
        if (!mounted || _introPhaseActive) return;
        if (!_hasPendingReaction || _pendingReactionPlayerId != pendingId) {
          return;
        }
        final fresh = _playerById(pendingId);
        if (fresh == null) return;
        try {
          _executeBotReaction(fresh, pendingId!);
        } catch (_) {
          // Engine rejected it; turn-timer expiry will decline and
          // unstick the prompt.
          setState(() {});
          return;
        }
        _afterSoloAction();
      },
    );
  }

  void _executeBotReaction(Player fresh, String pendingId) {
    if (_pendingReactionType == 'wildChallenge') {
      if (Random().nextDouble() < 0.4) {
        AudioManager().playSfx(SoundEffect.plusFour);
        _engine.reactToPending(
          playerId: pendingId,
          cardId: null,
          challenge: true,
        );
        _showUnoAnnouncement('⚖️ ${fresh.name} challenges the +4!');
      } else {
        _engine.declineReaction(playerId: pendingId);
      }
    } else {
      final eligible = _eligibleReactionCards(fresh);
      if (eligible.isNotEmpty && Random().nextDouble() < 0.8) {
        _playCardSound(eligible.first);
        _engine.reactToPending(
          playerId: pendingId,
          cardId: eligible.first.id,
          challenge: false,
        );
        _botCallUnoIfNeeded(fresh);
      } else {
        _engine.declineReaction(playerId: pendingId);
      }
    }
  }

  /// Solo bot Jump-In: after a play changes the top card, one bot
  /// holding an exactly identical card jumps in ~50% of the time,
  /// after a short delay. Rolled once per top card (loop guard);
  /// revalidated on fire so a human play/draw cancels the window.
  void _maybeScheduleBotJumpIn() {
    if (!_rules.allowJumpIn ||
        _hasPendingReaction ||
        state.pendingDrawPenalty > 0 ||
        state.drawnCardId != null ||
        state.status != GameStatus.playing) {
      return;
    }
    final top = state.topDiscardCard;
    if (top == null || top.id == _botJumpInTopCardId) return;
    _botJumpInTopCardId = top.id;
    final currentId = state.currentTurnPlayer?.id;
    final candidates = state.players
        .where(
          (p) =>
              p.isBot &&
              p.id != currentId &&
              !p.isEliminated &&
              p.finishRank == null &&
              _identicalCardIn(p.hand, top) != null,
        )
        .toList();
    if (candidates.isEmpty || Random().nextDouble() >= 0.5) return;
    final bot = candidates[Random().nextInt(candidates.length)];
    _botJumpInTimer?.cancel();
    _botJumpInTimer = Timer(
      Duration(milliseconds: 1000 + Random().nextInt(700)),
      () {
        if (!mounted || _introPhaseActive) return;
        if (_hasPendingReaction ||
            state.topDiscardCard?.id != top.id ||
            state.currentTurnPlayer?.id != currentId ||
            state.pendingDrawPenalty > 0 ||
            state.drawnCardId != null ||
            state.status != GameStatus.playing) {
          return;
        }
        final freshBot = _playerById(bot.id);
        if (freshBot == null || freshBot.isEliminated) return;
        final card = _identicalCardIn(freshBot.hand, state.topDiscardCard);
        if (card == null) return;
        _playCardSound(card);
        try {
          _engine.jumpIn(
            playerId: bot.id,
            cardId: card.id,
            chosenWildColor: card.color == CardColor.wild
                ? (_lockedColor ?? state.activeColor)
                : null,
          );
        } catch (_) {
          return; // rejected jump-in: normal turn flow continues
        }
        _botCallUnoIfNeeded(freshBot);
        _showUnoAnnouncement('⚡ ${bot.name} jumped in!');
        _afterSoloAction();
      },
    );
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

  /// Plays [card] for a solo bot, then calls UNO if that leaves 1 card.
  void _botPlayCardSolo(Player bot, UnoCard card, CardColor? wildColor) {
    _playCardSound(card);
    _engine.playCard(
      playerId: bot.id,
      cardId: card.id,
      // Monopoly lock forces the locked color for wilds.
      chosenWildColor: card.color == CardColor.wild
          ? (_lockedColor ?? wildColor)
          : wildColor,
    );
    _botCallUnoIfNeeded(bot);
  }

  void _executeBotMoveSolo(Player bot) {
    // A reaction prompt pre-empts normal bot turns.
    if (_hasPendingReaction) {
      _scheduleBotReactionIfNeeded();
      return;
    }
    if (_engine.state.currentTurnPlayer?.id != bot.id) {
      _checkNextTurnSolo();
      return;
    }
    // Bot checks if opponent has 1 card and forgot to call UNO
    for (final opp in _engine.state.players) {
      // Catch window: only the player who just ended an action at 1
      // card without calling UNO is catchable, until the next action.
      if (opp.id != bot.id &&
          opp.id == _engine.state.unoVulnerablePlayerId &&
          _engine.state.unoCatchableAfterActions == 0 &&
          opp.cardCount == 1 &&
          !opp.hasCalledUno) {
        if (Random().nextDouble() < 0.85) {
          _engine.catchUno(challengerId: bot.id, targetPlayerId: opp.id);
          final caught = _engine.state.players.firstWhere(
            (p) => p.id == opp.id,
            orElse: () => opp,
          );
          if (caught.cardCount != opp.cardCount) {
            _showUnoAnnouncement(
              '⚠️ ${bot.name} caught ${opp.name}! (+2 Cards Penalty)',
            );
            AudioManager().playSfx(SoundEffect.plusTwo);
            setState(() {});
            _resetTurnTimer();
            _checkNextTurnSolo();
            return;
          }
          // Invalid catch = engine no-op: no announcement, and fall
          // through to the bot's own move so the turn cannot stick
          // retrying the same catch.
          break;
        }
      }
    }

    // Pending drawn card: bot may play ONLY that card, or pass.
    final drawnCardId = _engine.state.drawnCardId;
    if (drawnCardId != null) {
      final current = _engine.state.currentTurnPlayer;
      if (current == null || current.id != bot.id) {
        _checkNextTurnSolo();
        return;
      }
      final decision = _botAi.makeMove(
        botHand: current.hand,
        topDiscardCard: _engine.state.topDiscardCard,
        activeColor: _engine.state.activeColor,
        pendingDrawPenalty: _engine.state.pendingDrawPenalty,
        rules: _engine.state.rules,
        drawnCardId: drawnCardId,
      );
      if (!decision.shouldPass && decision.cardToPlay != null) {
        _botPlayCardSolo(
          current,
          decision.cardToPlay!,
          decision.chosenWildColor,
        );
      } else if (_engine.state.drawnCardMustPlay) {
        // Force-play-drawn: the bot must play the drawn card.
        UnoCard? drawn;
        for (final c in current.hand) {
          if (c.id == drawnCardId) drawn = c;
        }
        if (drawn != null) {
          _botPlayCardSolo(
            current,
            drawn,
            decision.chosenWildColor ?? _engine.state.activeColor,
          );
        } else {
          _engine.passTurn(playerId: bot.id);
        }
      } else {
        _engine.passTurn(playerId: bot.id);
      }
      setState(() {});
      _resetTurnTimer();
      _checkFinishRankCelebration(_engine.state);
      _checkNextTurnSolo();
      return;
    }

    final decision = _botAi.makeMove(
      botHand: bot.hand,
      topDiscardCard: _engine.state.topDiscardCard,
      activeColor: _engine.state.activeColor,
      pendingDrawPenalty: _engine.state.pendingDrawPenalty,
      rules: _engine.state.rules,
    );

    // Double Play: sometimes play a same-number pair together.
    final chosen = decision.cardToPlay;
    UnoCard? pairMate;
    if (!decision.shouldDraw &&
        chosen != null &&
        _rules.doublePlay &&
        chosen.type == CardType.number) {
      // Prefer an identical mate, else any same-number card.
      for (final c in bot.hand) {
        if (c.id != chosen.id &&
            c.type == CardType.number &&
            c.numberValue == chosen.numberValue &&
            (pairMate == null || c.color == chosen.color)) {
          pairMate = c;
          if (c.color == chosen.color) break;
        }
      }
    }
    var playedPair = false;
    if (chosen != null && pairMate != null && Random().nextDouble() < 0.6) {
      _playCardSound(chosen);
      try {
        _engine.playDouble(
          playerId: bot.id,
          cardId1: chosen.id,
          cardId2: pairMate.id,
        );
        playedPair = true;
        _botCallUnoIfNeeded(bot);
        _showUnoAnnouncement('👯 ${bot.name} played a pair!');
      } catch (_) {
        playedPair = false; // fall through to the single-card play
      }
    }
    if (playedPair) {
      // Pair played; refresh below.
    } else if (decision.shouldDraw || decision.cardToPlay == null) {
      AudioManager().playSfx(SoundEffect.cardDraw);
      _engine.drawCard(playerId: bot.id);
      // If the drawn card is playable, drawnCardId is now pending and
      // the turn stays with this bot; _checkNextTurnSolo reschedules it
      // into the drawn-card branch above (play drawn card or pass).
    } else {
      _botPlayCardSolo(bot, decision.cardToPlay!, decision.chosenWildColor);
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
    // Reaction prompt: tapping an eligible glowing card reacts.
    if (_isLocalReactionPending) {
      final localPlayer = _playerById(widget.localPlayerId);
      if (localPlayer != null &&
          _eligibleReactionCards(localPlayer).any((c) => c.id == card.id)) {
        _dispatchReaction(card: card);
      }
      return;
    }
    if (_hasPendingReaction) return; // waiting for someone to react

    // Jump-In: tapping the identical glowing card out of turn.
    final localPlayer = _playerById(widget.localPlayerId);
    if (localPlayer != null &&
        state.currentTurnPlayer?.id != widget.localPlayerId) {
      if (_canLocalJumpIn(localPlayer) &&
          _identicalCardIn([card], state.topDiscardCard) != null) {
        _dispatchJumpIn(card);
      }
      return;
    }

    final current = state.currentTurnPlayer;
    if (current == null || current.id != widget.localPlayerId) return;
    // Drawn-card pending: only the drawn card may be played.
    if (state.drawnCardId != null && card.id != state.drawnCardId) return;

    _playCardSound(card);

    if (card.color == CardColor.wild) {
      _chooseWildColor(
        card,
        (selectedColor) => _dispatchPlayCard(card.id, selectedColor),
      );
      return;
    }

    _dispatchPlayCard(card.id, null);
  }

  void _dispatchPlayCard(String cardId, CardColor? chosenColor) {
    // Stale dispatch (e.g. wild-color dialog answered after a timeout
    // PASS advanced the turn): drop it instead of throwing in solo.
    if (state.currentTurnPlayer?.id != widget.localPlayerId) return;
    if (_hasPendingReaction) return;
    if (state.drawnCardId != null && cardId != state.drawnCardId) return;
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
    if (_hasPendingReaction) return;
    final current = state.currentTurnPlayer;
    if (current == null || current.id != widget.localPlayerId) return;
    // Drawn-card pending: play it or PASS, never draw again.
    if (state.drawnCardId != null) return;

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

  /// PASS after drawing a playable card instead of playing it.
  void _handleLocalPassTurn() {
    final current = state.currentTurnPlayer;
    if (current == null || current.id != widget.localPlayerId) return;
    if (state.drawnCardId == null) return;
    if (state.drawnCardMustPlay) return; // force-play: no PASS
    if (state.status != GameStatus.playing) return;

    AudioManager().playButtonTap();

    if (widget.isSolo) {
      _engine.passTurn(playerId: widget.localPlayerId);
      setState(() {});
      _resetTurnTimer();
      _checkFinishRankCelebration(_engine.state);
      _checkNextTurnSolo();
    } else if (widget.isHost) {
      // Server applies engine.passTurn, broadcasts state (which resets
      // this screen's turn timer) and continues bot turns.
      widget.server!.handlePassTurn(playerId: widget.localPlayerId);
    } else if (widget.isClient) {
      widget.client!.sendPassTurn();
    }
  }

  void _handleLocalCallUno() {
    final localPlayer = state.players.firstWhere(
      (p) => p.id == widget.localPlayerId,
      orElse: () =>
          Player(id: widget.localPlayerId, name: widget.localPlayerName),
    );

    if (localPlayer.isEliminated) {
      _showUnoAnnouncement('💀 You are eliminated (Mercy Rule)');
      return;
    }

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
                                  p.isEliminated
                                      ? '💀 ELIMINATED (Mercy Rule)'
                                      : hasFinished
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

  /// Compact Royal status chip (color lock / eliminated / grace /
  /// catch). Small enough to wrap under the spotlight at 360 wide.
  Widget _statusChip({
    required String label,
    required Color color,
    VoidCallback? onTap,
    bool dimmed = false,
  }) {
    final chip = Container(
      constraints: const BoxConstraints(maxWidth: 330),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: GameColors.surfaceDark.withValues(alpha: dimmed ? 0.55 : 0.92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: color.withValues(alpha: dimmed ? 0.45 : 0.9),
          width: 1.2,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: dimmed ? Colors.white38 : Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
        ),
      ),
    );
    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, child: chip);
  }

  /// Royal reaction prompt banner (bottom overlay strip).
  Widget _buildReactionPrompt(List<UnoCard> eligibleCards) {
    final type = _pendingReactionType;
    final (title, subtitle, primaryLabel, declineLabel) = switch (type) {
      'skipBounce' => (
        'Bounce the Skip?',
        'Play a Skip to pass the skip forward',
        'PLAY SKIP',
        'ACCEPT SKIP',
      ),
      'reverseDeflection' => (
        'Deflect the penalty?',
        'Play a Reverse to bounce +${state.pendingDrawPenalty} back',
        'PLAY REVERSE',
        'ACCEPT',
      ),
      'wildChallenge' => (
        'Challenge the +4?',
        'If they had a matching color card, they draw instead',
        'CHALLENGE',
        'ACCEPT +4',
      ),
      _ => ('React?', 'Choose how to respond', 'REACT', 'ACCEPT'),
    };
    final isChallenge = type == 'wildChallenge';
    final canPlayCard = isChallenge || eligibleCards.isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF4A1622), Color(0xFF2E0E16)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: GameColors.accentGold, width: 1.6),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.65),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: GameColors.serif,
              color: GameColors.goldLight,
              fontSize: 17,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
            ),
          ),
          Text(
            eligibleCards.length > 1
                ? '$subtitle — or tap a glowing card'
                : subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: Opacity(
                  opacity: canPlayCard ? 1.0 : 0.45,
                  child: RoyalPlaqueButton(
                    label: primaryLabel,
                    icon: isChallenge
                        ? Icons.balance_rounded
                        : Icons.bolt_rounded,
                    primary: true,
                    height: 46,
                    fontSize: 13,
                    onTap: () {
                      if (isChallenge) {
                        _dispatchReaction(challenge: true);
                      } else if (eligibleCards.isNotEmpty) {
                        _dispatchReaction(card: eligibleCards.first);
                      } else {
                        _showUnoAnnouncement(
                          type == 'skipBounce'
                              ? 'No Skip card in your hand!'
                              : 'No Reverse card in your hand!',
                        );
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: RoyalPlaqueButton(
                  label: declineLabel,
                  icon: Icons.check_rounded,
                  height: 46,
                  fontSize: 13,
                  onTap: () => _dispatchDeclineReaction(),
                ),
              ),
            ],
          ),
        ],
      ),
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

    // Local human drew a playable card: play only it, or PASS.
    final isDrawnPending = isMyTurn && currentState.drawnCardId != null;
    final isDrawnMustPlay = isDrawnPending && currentState.drawnCardMustPlay;

    // House-rule affordances (all modes; state is authoritative).
    final reactionType = _pendingReactionType;
    final reactionPlayer = _playerById(_pendingReactionPlayerId);
    final isLocalReaction = _isLocalReactionPending && !_introPhaseActive;
    final eligibleReactionCards = isLocalReaction
        ? _eligibleReactionCards(localPlayer)
        : const <UnoCard>[];
    final jumpInCard = _canLocalJumpIn(localPlayer)
        ? _identicalCardIn(localPlayer.hand, currentState.topDiscardCard)
        : null;
    final highlightedCardIds = <String>{
      for (final c in eligibleReactionCards) c.id,
      if (jumpInCard != null) jumpInCard.id,
    };
    // Double Play: selected number card + same-number pair in hand.
    UnoCard? selectedCard;
    UnoCard? pairCard;
    if (isMyTurn &&
        _rules.doublePlay &&
        !_hasPendingReaction &&
        currentState.drawnCardId == null &&
        currentState.pendingDrawPenalty == 0 &&
        currentState.status == GameStatus.playing) {
      for (final c in localPlayer.hand) {
        if (c.id == _selectedHandCardId) selectedCard = c;
      }
      final sel = selectedCard;
      if (sel != null &&
          sel.type == CardType.number &&
          (sel.color == currentState.activeColor ||
              sel.numberValue == currentState.topDiscardCard?.numberValue)) {
        for (final c in localPlayer.hand) {
          if (c.id != sel.id &&
              c.type == CardType.number &&
              c.numberValue == sel.numberValue &&
              (pairCard == null || c.color == sel.color)) {
            pairCard = c;
            if (c.color == sel.color) break;
          }
        }
      }
    }
    final lockedColor = _lockedColor;
    final eliminatedPlayers = currentState.players
        .where((p) => p.isEliminated)
        .toList();
    final vulnerablePlayer = _playerById(currentState.unoVulnerablePlayerId);
    final catchTarget =
        (vulnerablePlayer != null &&
            vulnerablePlayer.id != widget.localPlayerId &&
            !vulnerablePlayer.isEliminated &&
            !localPlayer.isEliminated &&
            currentState.unoCatchableAfterActions == 0 &&
            currentState.status == GameStatus.playing &&
            !_introPhaseActive)
        ? vulnerablePlayer
        : null;
    final safeUnoGrace =
        _rules.safeUno &&
        vulnerablePlayer != null &&
        vulnerablePlayer.id != widget.localPlayerId &&
        currentState.unoCatchableAfterActions > 0;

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
                        // During a reaction/challenge the reactor is
                        // the one on the clock, so they take the
                        // spotlight (and its timer ring).
                        activePlayer: _hasPendingReaction
                            ? (reactionPlayer ?? currentState.currentTurnPlayer)
                            : currentState.currentTurnPlayer,
                        allPlayers: currentState.players,
                        localPlayerId: widget.localPlayerId,
                        turnProgress: _turnProgress,
                        statusText: isLocalReaction
                            ? switch (reactionType) {
                                'skipBounce' => '⏭️ Bounce the Skip?',
                                'reverseDeflection' =>
                                  '🔄 Deflect the penalty?',
                                'wildChallenge' => '⚖️ Challenge the +4?',
                                _ => 'React!',
                              }
                            : _hasPendingReaction
                            ? 'Waiting for ${reactionPlayer?.name ?? 'player'} to react…'
                            : isDrawnMustPlay
                            ? 'Must play the drawn card!'
                            : jumpInCard != null
                            ? '⚡ Jump-In available!'
                            : isDrawnPending
                            ? '🎴 Play the drawn card or PASS'
                            : (widget.rules.drawUntilMatch &&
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

                    // House-rule status chips (only when relevant, so
                    // the arena simply absorbs the ~30px).
                    if (lockedColor != null ||
                        eliminatedPlayers.isNotEmpty ||
                        catchTarget != null ||
                        safeUnoGrace)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (lockedColor != null)
                              _statusChip(
                                label:
                                    '🎨 Color locked: '
                                    '${lockedColor.displayName.toUpperCase()} '
                                    '(${currentState.colorLockTurnsRemaining} '
                                    '${currentState.colorLockTurnsRemaining == 1 ? 'turn' : 'turns'})',
                                color: GameColors.getColor(lockedColor),
                              ),
                            for (final p in eliminatedPlayers)
                              _statusChip(
                                label:
                                    '💀 ${p.id == widget.localPlayerId ? 'You' : p.name} ELIMINATED',
                                color: Colors.white54,
                                dimmed: true,
                              ),
                            if (safeUnoGrace)
                              _statusChip(
                                label:
                                    '🤝 Safe UNO grace '
                                    '(${currentState.unoCatchableAfterActions})',
                                color: GameColors.blueLight,
                              ),
                            if (catchTarget != null)
                              _statusChip(
                                label: '🚨 CATCH ${catchTarget.name} — UNO!',
                                color: GameColors.red,
                                onTap: () => _handleLocalCatchUno(catchTarget),
                              ),
                          ],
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
                            // While a reaction is pending only the
                            // glowing eligible cards are playable.
                            isMyTurn: isMyTurn && !_hasPendingReaction,
                            activeColor: currentState.activeColor,
                            topDiscardCard: currentState.topDiscardCard,
                            pendingPenalty: currentState.pendingDrawPenalty,
                            drawnCardId: isDrawnPending
                                ? currentState.drawnCardId
                                : null,
                            drawnCardMustPlay: isDrawnMustPlay,
                            highlightedCardIds: highlightedCardIds,
                            onHighlightedCardTap: (card) {
                              if (isLocalReaction) {
                                _dispatchReaction(card: card);
                              } else {
                                _dispatchJumpIn(card);
                              }
                            },
                            onSelectionChanged: (cardId) {
                              if (mounted && _selectedHandCardId != cardId) {
                                setState(() => _selectedHandCardId = cardId);
                              }
                            },
                            blockedTapMessage: isLocalReaction
                                ? 'Tap a glowing card, or use the banner below.'
                                : _hasPendingReaction
                                ? 'Waiting for ${reactionPlayer?.name ?? 'player'} to react…'
                                : null,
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

                // Connection / reconnect / disconnected-opponent banner
                // (client mode; null in solo/host unless a seat notice
                // applies).
                ?_buildConnectionBanner(),

                // PASS plaque: only while a drawn card is pending for the
                // local player. Overlay in the empty strip below the hand
                // (hand has 85px bottom padding), so it never shifts the
                // layout or overflows at small heights.
                if (isDrawnPending &&
                    !isDrawnMustPlay &&
                    !_isDealingCards &&
                    !_isCountingDown &&
                    !_isShowingMatchRules &&
                    currentState.status == GameStatus.playing)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 16,
                    child: Center(
                      child: SizedBox(
                        width: 190,
                        child: RoyalPlaqueButton(
                          label: 'PASS',
                          icon: Icons.skip_next_rounded,
                          primary: true,
                          height: 50,
                          fontSize: 15,
                          onTap: _handleLocalPassTurn,
                        ),
                      ),
                    ),
                  ),

                // Reaction prompt for the local player (overlay in
                // the strip below the hand; never shifts layout).
                if (isLocalReaction)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 14,
                    child: _buildReactionPrompt(eligibleReactionCards),
                  ),

                // Waiting-for-reaction banner for everyone else.
                if (_hasPendingReaction &&
                    !isLocalReaction &&
                    !_introPhaseActive &&
                    (currentState.status == GameStatus.playing ||
                        currentState.status == GameStatus.challengePending))
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Center(
                      child: _statusChip(
                        label:
                            '⏳ Waiting for '
                            '${reactionPlayer?.name ?? 'player'} to react…',
                        color: GameColors.accentGold,
                      ),
                    ),
                  ),

                // Jump-In hint (tap chip or the glowing card).
                if (jumpInCard != null && !isLocalReaction)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Center(
                      child: _statusChip(
                        label: '⚡ Jump-In available! Tap the glowing card',
                        color: GameColors.yellow,
                        onTap: () => _dispatchJumpIn(jumpInCard),
                      ),
                    ),
                  ),

                // Double Play PLAY PAIR plaque (same strip as PASS;
                // the two never coexist).
                if (pairCard != null &&
                    selectedCard != null &&
                    !_introPhaseActive)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 16,
                    child: Center(
                      child: SizedBox(
                        width: 220,
                        child: RoyalPlaqueButton(
                          label:
                              'PLAY PAIR ${selectedCard.numberValue}+'
                              '${pairCard.numberValue}',
                          icon: Icons.filter_2_rounded,
                          primary: true,
                          height: 50,
                          fontSize: 15,
                          onTap: () =>
                              _dispatchPlayDouble(selectedCard!, pairCard!),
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
    if (rules.officialChallengeRule && !rules.pureWildFour) {
      activeRules.add({
        'icon': Icons.balance,
        'title': '⚖️ Official +4 Challenge',
        'desc': 'Challenge a Wild +4 if the player had a matching color',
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
