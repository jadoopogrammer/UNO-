import '../models/card_color.dart';
import '../models/card_type.dart';
import '../models/game_rules.dart';
import '../models/game_state.dart';
import '../models/player.dart';
import '../models/uno_card.dart';
import 'deck_manager.dart';
import 'rule_validator.dart';

/// UNO catch-window state after an action: who is catchable and the Safe
/// UNO grace counter (see [GameState.unoCatchableAfterActions]).
typedef _UnoWindow = ({String? vulnerableId, int counter});

/// Monopoly Color Lock state after an action.
typedef _LockState = ({CardColor? color, int remaining});

/// Result of resolving the active color for a played card.
typedef _ActiveResolution = ({CardColor activeColor, bool lockSetThisAction});

/// House-rule engine. All Phase 2 house rules are implemented here behind
/// their [GameRules] flags; with every flag off (the defaults, except the
/// official +4 challenge) behavior matches the Phase 1 engine.
///
/// Precedence decisions (also documented at each site):
/// - Pure Wild +4 overrides the official challenge and +4 legality checks.
/// - Stacking or Super Stack disables the +4 challenge window; the penalty
///   flows through the stacking pending-penalty path instead.
/// - The challenge window beats Reverse Deflection; after a challenge
///   resolves there is no deflection. Otherwise a deflection window is
///   offered before the target chooses to stack or draw.
/// - Reaction windows (Skip Bounce / Reverse Deflection / wild challenge)
///   block normal actions; only react/decline and call/catch UNO are legal.
/// - A "completed turn action" (play, jump-in, double, pass, or a draw that
///   ends the turn) is what decrements the Monopoly lock and consumes Safe
///   UNO grace. Opening a reaction window counts as the opener's completed
///   action; reacting/declining does not count again (except a reaction
///   card that finishes the reactor, which ends their turn for real).
class GameEngine {
  final DeckManager _deckManager;
  final RuleValidator _ruleValidator;

  GameState _state;

  GameEngine({
    DeckManager? deckManager,
    RuleValidator? ruleValidator,
    GameState? initialState,
  }) : _deckManager = deckManager ?? DeckManager(),
       _ruleValidator = ruleValidator ?? const RuleValidator(),
       _state =
           initialState ??
           const GameState(
             gameId: 'uno_game_default',
             status: GameStatus.lobby,
           );

  GameState get state => _state;

  /// Initializes and starts a new game with the given players and rules.
  GameState startGame({
    required String gameId,
    required List<Player> players,
    GameRules rules = const GameRules(),
    int? seed,
  }) {
    if (players.length < 2 || players.length > 10) {
      throw ArgumentError('Players must be between 2 and 10');
    }

    final deck = _deckManager.createStandardDeck();
    _deckManager.shuffle(deck);

    // Deal 7 cards to each player. A fresh game also clears any finish
    // rank / Mercy elimination carried over from a previous round.
    final List<Player> dealtPlayers = [];
    for (final player in players) {
      final hand = deck.sublist(deck.length - 7);
      deck.removeRange(deck.length - 7, deck.length);
      dealtPlayers.add(
        player.copyWith(
          hand: hand,
          hasCalledUno: false,
          score: player.score,
          clearFinishRank: true,
          isEliminated: false,
        ),
      );
    }

    // Flip top card for discard pile.
    // Official Rule: If starting card is Wild Draw Four, reshuffle into deck and flip another.
    UnoCard startingCard = deck.removeLast();
    while (startingCard.type == CardType.wildDrawFour) {
      deck.insert(0, startingCard);
      _deckManager.shuffle(deck);
      startingCard = deck.removeLast();
    }

    final discardPile = [startingCard];
    CardColor activeColor = startingCard.color.isPlayableColor
        ? startingCard.color
        : CardColor.red;

    int currentTurn = 0;
    int direction = 1;
    int pendingPenalty = 0;

    // Handle special initial top card actions. Reaction windows (Skip
    // Bounce / Reverse Deflection) and the Monopoly lock do not apply to
    // the starting card: there is no player who played it.
    if (startingCard.type == CardType.drawTwo) {
      if (rules.allowStacking || rules.superStack) {
        // Stacking flow: first player may stack (+2 same-type with
        // allowStacking, +4 cross with superStack) or absorb.
        pendingPenalty = 2;
      } else {
        // Player 1 draws 2 and turn is skipped
        final drawn = _deckManager.draw(
          count: 2,
          drawPile: deck,
          discardPile: discardPile,
        );
        dealtPlayers[0] = dealtPlayers[0].copyWith(
          hand: [...dealtPlayers[0].hand, ...drawn],
        );
        currentTurn = _getNextActiveTurnIndex(0, direction, dealtPlayers);
      }
    } else if (startingCard.type == CardType.skip) {
      // First player is skipped
      currentTurn = _getNextActiveTurnIndex(0, direction, dealtPlayers);
    } else if (startingCard.type == CardType.reverse) {
      if (dealtPlayers.length == 2) {
        // In 2-player game, Reverse acts like a Skip
        currentTurn = _getNextActiveTurnIndex(0, direction, dealtPlayers);
      } else {
        // Reverse direction: dealer plays first, play proceeds counterclockwise
        direction = -1;
        currentTurn = dealtPlayers.length - 1;
      }
    }

    _state = GameState(
      gameId: gameId,
      status: GameStatus.playing,
      rules: rules,
      players: dealtPlayers,
      currentTurnIndex: currentTurn,
      playDirection: direction,
      activeColor: activeColor,
      topDiscardCard: startingCard,
      drawPile: deck,
      discardPile: discardPile,
      pendingDrawPenalty: pendingPenalty,
      drawnCardId: null,
      unoVulnerablePlayerId: null,
      lastActionDescription: 'Game started with ${startingCard.label}',
    );

    return _state;
  }

  /// Starts a rematch using the same players and rules, with [startingPlayerIndex] taking the first turn.
  GameState startRematch({int startingPlayerIndex = 0}) {
    final deck = _deckManager.createStandardDeck();
    _deckManager.shuffle(deck);

    final List<Player> dealtPlayers = [];
    for (final player in _state.players) {
      final hand = deck.sublist(deck.length - 7);
      deck.removeRange(deck.length - 7, deck.length);
      dealtPlayers.add(
        player.copyWith(
          hand: hand,
          hasCalledUno: false,
          clearFinishRank: true,
          isEliminated: false,
        ),
      );
    }

    UnoCard startingCard = deck.removeLast();
    while (startingCard.type == CardType.wildDrawFour) {
      deck.insert(0, startingCard);
      _deckManager.shuffle(deck);
      startingCard = deck.removeLast();
    }

    final discardPile = [startingCard];
    CardColor activeColor = startingCard.color.isPlayableColor
        ? startingCard.color
        : CardColor.red;

    int currentTurn =
        (startingPlayerIndex >= 0 && startingPlayerIndex < dealtPlayers.length)
        ? startingPlayerIndex
        : 0;
    int direction = 1;
    int pendingPenalty = 0;

    if (startingCard.type == CardType.drawTwo) {
      if (_state.rules.allowStacking || _state.rules.superStack) {
        pendingPenalty = 2;
      } else {
        final drawn = _deckManager.draw(
          count: 2,
          drawPile: deck,
          discardPile: discardPile,
        );
        dealtPlayers[currentTurn] = dealtPlayers[currentTurn].copyWith(
          hand: [...dealtPlayers[currentTurn].hand, ...drawn],
        );
        currentTurn = _getNextActiveTurnIndex(
          currentTurn,
          direction,
          dealtPlayers,
        );
      }
    } else if (startingCard.type == CardType.skip) {
      currentTurn = _getNextActiveTurnIndex(
        currentTurn,
        direction,
        dealtPlayers,
      );
    } else if (startingCard.type == CardType.reverse) {
      if (dealtPlayers.length == 2) {
        currentTurn = _getNextActiveTurnIndex(
          currentTurn,
          direction,
          dealtPlayers,
        );
      } else {
        direction = -1;
        currentTurn = _getNextActiveTurnIndex(
          currentTurn,
          direction,
          dealtPlayers,
        );
      }
    }

    _state = GameState(
      gameId: _state.gameId,
      status: GameStatus.playing,
      rules: _state.rules,
      players: dealtPlayers,
      currentTurnIndex: currentTurn,
      playDirection: direction,
      activeColor: activeColor,
      topDiscardCard: startingCard,
      drawPile: deck,
      discardPile: discardPile,
      pendingDrawPenalty: pendingPenalty,
      drawnCardId: null,
      unoVulnerablePlayerId: null,
      lastActionDescription:
          'Rematch started! ${dealtPlayers[currentTurn].name} goes first.',
    );

    return _state;
  }

  /// Plays a card from the current player's hand.
  ///
  /// Wild Draw Four handling depends on the rules:
  /// - Pure Wild +4: playable anytime, no legality check, no challenge.
  /// - Official challenge on and no stacking/Super Stack: opens a
  ///   `'wildChallenge'` reaction window for the next player.
  /// - Stacking or Super Stack on: no challenge; the +4 enters the
  ///   stacking pending-penalty flow (a Reverse Deflection window may
  ///   still be offered first).
  /// - Official challenge off and Pure Wild off: the play is illegal
  ///   (throws [StateError]) while the player holds any card of the active
  ///   color. A Blind Mystery Draw forced +4 is exempt, since the player
  ///   had no choice.
  GameState playCard({
    required String playerId,
    required String cardId,
    CardColor? chosenWildColor,
  }) {
    if (_state.status != GameStatus.playing &&
        _state.status != GameStatus.colorSelectionPending) {
      throw StateError('Cannot play card when game is not in playing status');
    }
    _throwIfReactionPending('play a card');

    final currentPlayer = _state.currentTurnPlayer;
    if (currentPlayer == null || currentPlayer.id != playerId) {
      throw StateError('It is not player $playerId\'s turn');
    }
    if (!_isActive(currentPlayer)) {
      throw StateError('Player $playerId has finished or been eliminated');
    }

    // After a standard draw of a playable card, only that drawn card may
    // be played; the alternative is passTurn (unless Blind Mystery Draw
    // forces the drawn wild, in which case passing throws).
    if (_state.drawnCardId != null && cardId != _state.drawnCardId) {
      throw StateError(
        'Invalid move: After drawing, only the drawn card may be played (or pass)',
      );
    }

    final cardIndex = currentPlayer.hand.indexWhere((c) => c.id == cardId);
    if (cardIndex == -1) {
      throw ArgumentError('Card $cardId not found in player\'s hand');
    }

    final card = currentPlayer.hand[cardIndex];

    // Validate legality of move
    final isValid = _ruleValidator.canPlayCard(
      cardToPlay: card,
      topCard: _state.topDiscardCard,
      activeColor: _state.activeColor,
      pendingDrawPenalty: _state.pendingDrawPenalty,
      rules: _state.rules,
    );

    if (!isValid) {
      throw StateError('Invalid move: Card cannot be played');
    }

    // +4 legality enforcement when neither the challenge rule nor Pure
    // Wild applies (see method doc). The forced Blind Mystery +4 is
    // exempt so the drawer is never deadlocked.
    final isForcedDrawnCard =
        _state.drawnCardMustPlay && cardId == _state.drawnCardId;
    if (card.type == CardType.wildDrawFour &&
        _wild4LegalityEnforced &&
        !isForcedDrawnCard &&
        !_ruleValidator.isWild4Legal(
          playerHand: currentPlayer.hand,
          activeColor: _state.activeColor,
        )) {
      throw StateError(
        'Invalid move: Wild Draw Four cannot be played while holding a '
        '${_state.activeColor.displayName} card (official challenge rule '
        'is off; enable Pure Wild +4 to play it anytime)',
      );
    }

    // If card is Wild, a valid playable color must be selected — unless a
    // Monopoly Color Lock is active, which forces the locked color and
    // completes the play immediately (no color-selection dialog needed).
    CardColor? effectiveChosenColor = chosenWildColor;
    if (card.type.isWildCard) {
      if (_lockActive) {
        effectiveChosenColor = _state.colorLockColor;
      } else if (chosenWildColor == null || !chosenWildColor.isPlayableColor) {
        // Incomplete action: drawnCardId/drawnCardMustPlay (so only the
        // drawn wild can be completed) and any open UNO-catch window are
        // intentionally kept.
        _state = _state.copyWith(
          status: GameStatus.colorSelectionPending,
          pendingWildCardId: card.id,
        );
        return _state;
      }
    }

    return _completePlay(
      playerIndex: _state.currentTurnIndex,
      card: card,
      chosenWildColor: effectiveChosenColor,
      description:
          '${currentPlayer.name} played ${card.color.displayName} ${card.label}',
    );
  }

  /// Jump-In house rule: a NON-current player plays an exactly identical
  /// card (same color + type, same number for number cards; wilds never
  /// qualify) out of turn. The card's effects apply as a normal play by
  /// the jumper and the turn continues from the jumper; the player whose
  /// turn it was loses that turn. [chosenWildColor] is ignored because
  /// wilds cannot jump in.
  ///
  /// Blocked (throws [StateError]) when the rule is off, the game is not
  /// in [GameStatus.playing], a reaction window is open, a draw penalty
  /// is pending, a drawn-card grant is pending, the jumper is the current
  /// player / finished / eliminated, or the card is not identical.
  GameState jumpIn({
    required String playerId,
    required String cardId,
    CardColor? chosenWildColor,
  }) {
    if (!_state.rules.allowJumpIn) {
      throw StateError('Jump-In house rule is not enabled');
    }
    if (_state.status != GameStatus.playing) {
      throw StateError('Cannot jump in when game is not in playing status');
    }
    _throwIfReactionPending('jump in');
    if (_state.pendingDrawPenalty > 0) {
      throw StateError('Cannot jump in while a draw penalty is pending');
    }
    if (_state.drawnCardId != null) {
      throw StateError('Cannot jump in while a drawn card is pending');
    }

    final playerIndex = _state.players.indexWhere((p) => p.id == playerId);
    if (playerIndex == -1) {
      throw StateError('Unknown player $playerId');
    }
    if (playerIndex == _state.currentTurnIndex) {
      throw StateError(
        'Jump-In is only for a non-current player; use playCard on your turn',
      );
    }
    final player = _state.players[playerIndex];
    if (!_isActive(player)) {
      throw StateError('Player $playerId has finished or been eliminated');
    }

    final cardIndex = player.hand.indexWhere((c) => c.id == cardId);
    if (cardIndex == -1) {
      throw StateError('Card $cardId not found in player\'s hand');
    }
    final card = player.hand[cardIndex];
    if (!_ruleValidator.isValidJumpIn(
      cardToPlay: card,
      topCard: _state.topDiscardCard,
    )) {
      throw StateError('Jump-In requires an exactly identical non-wild card');
    }

    return _completePlay(
      playerIndex: playerIndex,
      card: card,
      chosenWildColor: null,
      description:
          '${player.name} jumped in with ${card.color.displayName} ${card.label}!',
    );
  }

  /// Double Play house rule: the current player plays two number cards of
  /// the same number together. [cardId1] must be playable on the top card;
  /// [cardId2] may be any color with the same number and lands on top, so
  /// its color becomes the active color (subject to a Monopoly lock). The
  /// 7-0 effect applies once for a pair of 7s or 0s when that rule is on,
  /// and the turn advances once. Any invalid pair throws [StateError].
  GameState playDouble({
    required String playerId,
    required String cardId1,
    required String cardId2,
  }) {
    if (!_state.rules.doublePlay) {
      throw StateError('Double Play house rule is not enabled');
    }
    if (_state.status != GameStatus.playing) {
      throw StateError(
        'Cannot play a double when game is not in playing status',
      );
    }
    _throwIfReactionPending('play a double');

    final currentPlayer = _state.currentTurnPlayer;
    if (currentPlayer == null || currentPlayer.id != playerId) {
      throw StateError('It is not player $playerId\'s turn');
    }
    if (!_isActive(currentPlayer)) {
      throw StateError('Player $playerId has finished or been eliminated');
    }
    if (_state.drawnCardId != null) {
      throw StateError(
        'Invalid move: After drawing, only the drawn card may be played (or pass)',
      );
    }
    if (_state.pendingDrawPenalty > 0) {
      throw StateError(
        'Invalid move: A double cannot answer a pending draw penalty',
      );
    }
    if (cardId1 == cardId2) {
      throw StateError('Invalid double: the two cards must be different');
    }

    UnoCard? card1;
    UnoCard? card2;
    for (final card in currentPlayer.hand) {
      if (card.id == cardId1) card1 = card;
      if (card.id == cardId2) card2 = card;
    }
    if (card1 == null || card2 == null) {
      throw StateError('Invalid double: both cards must be in your hand');
    }
    if (card1.type != CardType.number || card2.type != CardType.number) {
      throw StateError('Invalid double: only number cards can be doubled');
    }
    if (card1.numberValue != card2.numberValue) {
      throw StateError('Invalid double: both cards must have the same number');
    }
    if (!_ruleValidator.canPlayCard(
      cardToPlay: card1,
      topCard: _state.topDiscardCard,
      activeColor: _state.activeColor,
      pendingDrawPenalty: 0,
      rules: _state.rules,
    )) {
      throw StateError(
        'Invalid double: the first card must be playable on the top card',
      );
    }

    final playerIndex = _state.currentTurnIndex;
    final handBefore = currentPlayer.hand;
    final players = List<Player>.from(_state.players);
    final drawPile = List<UnoCard>.from(_state.drawPile);
    final discardPile = List<UnoCard>.from(_state.discardPile)
      ..add(card1)
      ..add(card2);
    final updatedHand = handBefore
        .where((c) => c.id != cardId1 && c.id != cardId2)
        .toList();
    players[playerIndex] = currentPlayer.copyWith(
      hand: updatedHand,
      hasCalledUno: false,
    );

    final resolution = _resolveActiveColor(
      card: card2,
      nonWildColor: card2.color,
    );
    final description =
        '${currentPlayer.name} played a double ${card1.numberValue}: '
        '${card1.color.displayName} + ${card2.color.displayName}!';

    if (updatedHand.isEmpty) {
      return _handleEmptyHand(
        players: players,
        actorIndex: playerIndex,
        handBeforeLength: handBefore.length,
        actorHadCalledUno: currentPlayer.hasCalledUno,
        topCard: card2,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: resolution.activeColor,
        playDirection: _state.playDirection,
        lockSetThisAction: false,
      );
    }

    var nextTurn = _getNextActiveTurnIndex(
      playerIndex,
      _state.playDirection,
      players,
    );
    var eliminated = const <String>[];
    if (_state.rules.allow7_0 &&
        (card1.numberValue == 0 || card1.numberValue == 7)) {
      _apply7_0(
        players,
        actorId: currentPlayer.id,
        numberValue: card1.numberValue!,
        direction: _state.playDirection,
      );
      eliminated = _applyMercy(players);
      nextTurn = _ensureActiveIndex(nextTurn, _state.playDirection, players);
    }

    final mercyWin = _mercyWinIfNeeded(
      players: players,
      eliminated: eliminated,
      description: description,
      topDiscardCard: card2,
      discardPile: discardPile,
      drawPile: drawPile,
      activeColor: resolution.activeColor,
      playDirection: _state.playDirection,
    );
    if (mercyWin != null) return mercyWin;

    final window = _unoWindowAfterAction(
      players: players,
      actorId: currentPlayer.id,
      turnCompleted: true,
    );
    final lock = _lockAfterAction(
      turnCompleted: true,
      lockSetThisAction: false,
    );

    _state = _state.copyWith(
      status: GameStatus.playing,
      players: players,
      currentTurnIndex: nextTurn,
      activeColor: resolution.activeColor,
      topDiscardCard: card2,
      drawPile: drawPile,
      discardPile: discardPile,
      pendingDrawPenalty: 0,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: null,
      pendingReactionPlayerId: null,
      pendingReactionSourceId: null,
      challengeBluff: false,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription: _withEliminations(description, eliminated),
    );
    return _state;
  }

  /// Reacts to the open reaction window. Only
  /// [GameState.pendingReactionPlayerId] may call this.
  ///
  /// - Skip Bounce: pass [cardId] of a Skip card in the reactor's hand.
  ///   The skip moves to the following player, chaining if they also hold
  ///   a Skip, otherwise they are skipped.
  /// - Reverse Deflection: pass [cardId] of a Reverse card. Direction
  ///   flips and the pending penalty retargets the attacker, chaining if
  ///   they also hold a Reverse, otherwise they must stack or draw.
  /// - Wild challenge: pass `challenge: true` to challenge the +4
  ///   (`challenge: false` is treated as accepting, like
  ///   [declineReaction]). Bluffing source draws 4 and the challenger
  ///   takes the turn; legal +4 means the challenger draws 6 and loses
  ///   their turn.
  ///
  /// A reaction card that empties the reactor's hand still applies its
  /// effect: with UNO called the reactor finishes (ranked, or round win);
  /// without, they draw the 2-card UNO penalty and the effect proceeds.
  GameState reactToPending({
    required String playerId,
    String? cardId,
    bool? challenge,
  }) {
    final type = _state.pendingReactionType;
    if (type == null) {
      throw StateError('No reaction is pending');
    }
    if (playerId != _state.pendingReactionPlayerId) {
      throw StateError(
        'Only player ${_state.pendingReactionPlayerId} may react',
      );
    }

    switch (type) {
      case 'wildChallenge':
        if (cardId != null && cardId.isNotEmpty) {
          throw StateError(
            'A wild challenge is answered with challenge: true, not a card',
          );
        }
        if (challenge == null) {
          throw StateError(
            'Challenge reaction requires challenge: true '
            '(or declineReaction to accept the +4)',
          );
        }
        if (!challenge) {
          return declineReaction(playerId: playerId);
        }
        return _resolveChallenge(challenged: true);
      case 'skipBounce':
        // challenge: false is tolerated alongside cardId (callers that
        // always send both fields); only challenge: true is invalid here.
        if (challenge == true) {
          throw StateError('Skip Bounce is answered with a Skip cardId');
        }
        return _reactSkipBounce(cardId);
      case 'reverseDeflection':
        if (challenge == true) {
          throw StateError(
            'Reverse Deflection is answered with a Reverse cardId',
          );
        }
        return _reactReverseDeflection(cardId);
      default:
        throw StateError('Unknown pending reaction type: $type');
    }
  }

  /// Declines the open reaction window. Only
  /// [GameState.pendingReactionPlayerId] may call this.
  ///
  /// - Skip Bounce: the reactor is skipped; turn passes after them.
  /// - Reverse Deflection: the normal penalty flow resumes for the
  ///   reactor (stack if the rules allow, otherwise draw the penalty).
  /// - Wild challenge: the challenger accepts the +4, draws 4, and loses
  ///   their turn.
  GameState declineReaction({required String playerId}) {
    final type = _state.pendingReactionType;
    if (type == null) {
      throw StateError('No reaction is pending');
    }
    if (playerId != _state.pendingReactionPlayerId) {
      throw StateError(
        'Only player ${_state.pendingReactionPlayerId} may react',
      );
    }

    switch (type) {
      case 'wildChallenge':
        return _resolveChallenge(challenged: false);
      case 'skipBounce':
        final reactorIndex = _indexOfPlayer(playerId);
        final reactor = _state.players[reactorIndex];
        final nextTurn = _getNextActiveTurnIndex(
          reactorIndex,
          _state.playDirection,
          _state.players,
        );
        final window = _unoWindowAfterAction(
          players: _state.players,
          actorId: playerId,
          turnCompleted: false,
          actorMayOpenWindow: false,
        );
        _state = _state.copyWith(
          status: GameStatus.playing,
          currentTurnIndex: nextTurn,
          drawnCardId: null,
          drawnCardMustPlay: false,
          unoVulnerablePlayerId: window.vulnerableId,
          unoCatchableAfterActions: window.counter,
          pendingReactionType: null,
          pendingReactionPlayerId: null,
          pendingReactionSourceId: null,
          challengeBluff: false,
          lastActionDescription: '${reactor.name} is skipped.',
        );
        return _state;
      case 'reverseDeflection':
        final reactorIndex = _indexOfPlayer(playerId);
        final reactor = _state.players[reactorIndex];
        final window = _unoWindowAfterAction(
          players: _state.players,
          actorId: playerId,
          turnCompleted: false,
          actorMayOpenWindow: false,
        );
        _state = _state.copyWith(
          status: GameStatus.playing,
          currentTurnIndex: reactorIndex,
          drawnCardId: null,
          drawnCardMustPlay: false,
          unoVulnerablePlayerId: window.vulnerableId,
          unoCatchableAfterActions: window.counter,
          pendingReactionType: null,
          pendingReactionPlayerId: null,
          pendingReactionSourceId: null,
          challengeBluff: false,
          lastActionDescription:
              '${reactor.name} did not deflect; the '
              '${_state.pendingDrawPenalty}-card penalty stands.',
        );
        return _state;
      default:
        throw StateError('Unknown pending reaction type: $type');
    }
  }

  GameState _reactSkipBounce(String? cardId) {
    if (cardId == null) {
      throw StateError('Skip Bounce reaction requires a Skip cardId');
    }
    final reactorIndex = _indexOfPlayer(_state.pendingReactionPlayerId!);
    final reactor = _state.players[reactorIndex];
    final cardIndex = reactor.hand.indexWhere((c) => c.id == cardId);
    if (cardIndex == -1 || reactor.hand[cardIndex].type != CardType.skip) {
      throw StateError('Skip Bounce requires a Skip card from your hand');
    }
    final card = reactor.hand[cardIndex];

    final players = List<Player>.from(_state.players);
    final drawPile = List<UnoCard>.from(_state.drawPile);
    final discardPile = List<UnoCard>.from(_state.discardPile)..add(card);
    final updatedHand = List<UnoCard>.from(reactor.hand)..removeAt(cardIndex);
    players[reactorIndex] = reactor.copyWith(
      hand: updatedHand,
      hasCalledUno: false,
    );
    final activeColor = _lockActive ? _state.colorLockColor! : card.color;

    final outcome = _reactionCardOutcome(
      players: players,
      playerIndex: reactorIndex,
      handBeforeLength: reactor.hand.length,
      hadCalledUno: reactor.hasCalledUno,
      drawPile: drawPile,
      discardPile: discardPile,
    );
    if (outcome.finished && _activeCount(players) <= 1) {
      return _handleRoundWin(
        winner: _rankOneOr(players, players[reactorIndex]),
        players: players,
        topDiscardCard: card,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: activeColor,
        playDirection: _state.playDirection,
      );
    }

    final followingIndex = _getNextActiveTurnIndex(
      reactorIndex,
      _state.playDirection,
      players,
    );
    final following = players[followingIndex];

    String? reactionType;
    String? reactionPlayerId;
    String? reactionSourceId;
    final int nextTurn;
    var description = '${reactor.name} bounced the Skip!';
    if (_activeCount(players) >= 3 &&
        following.hand.any((c) => c.type == CardType.skip)) {
      reactionType = 'skipBounce';
      reactionPlayerId = following.id;
      reactionSourceId = reactor.id;
      nextTurn = followingIndex;
      description += ' ${following.name} may bounce it back!';
    } else {
      nextTurn = _getNextActiveTurnIndex(
        followingIndex,
        _state.playDirection,
        players,
      );
      description += ' ${following.name} is skipped.';
    }
    if (outcome.penalized) {
      description +=
          ' ⚠️ ${reactor.name} forgot to call UNO! Penalty +2 cards!';
    }

    final window = _unoWindowAfterAction(
      players: players,
      actorId: reactor.id,
      turnCompleted: outcome.finished,
    );
    final lock = _lockAfterAction(
      turnCompleted: outcome.finished,
      lockSetThisAction: false,
    );

    _state = _state.copyWith(
      status: GameStatus.playing,
      players: players,
      currentTurnIndex: nextTurn,
      activeColor: activeColor,
      topDiscardCard: card,
      drawPile: drawPile,
      discardPile: discardPile,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: reactionType,
      pendingReactionPlayerId: reactionPlayerId,
      pendingReactionSourceId: reactionSourceId,
      challengeBluff: false,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription: _withEliminations(description, outcome.eliminated),
    );
    return _state;
  }

  GameState _reactReverseDeflection(String? cardId) {
    if (cardId == null) {
      throw StateError('Reverse Deflection reaction requires a Reverse cardId');
    }
    final reactorIndex = _indexOfPlayer(_state.pendingReactionPlayerId!);
    final reactor = _state.players[reactorIndex];
    final cardIndex = reactor.hand.indexWhere((c) => c.id == cardId);
    if (cardIndex == -1 || reactor.hand[cardIndex].type != CardType.reverse) {
      throw StateError(
        'Reverse Deflection requires a Reverse card from your hand',
      );
    }
    final card = reactor.hand[cardIndex];
    final attackerId = _state.pendingReactionSourceId;
    final pendingPenalty = _state.pendingDrawPenalty;
    final newDirection = -_state.playDirection;

    final players = List<Player>.from(_state.players);
    final drawPile = List<UnoCard>.from(_state.drawPile);
    final discardPile = List<UnoCard>.from(_state.discardPile)..add(card);
    final updatedHand = List<UnoCard>.from(reactor.hand)..removeAt(cardIndex);
    players[reactorIndex] = reactor.copyWith(
      hand: updatedHand,
      hasCalledUno: false,
    );
    final activeColor = _lockActive ? _state.colorLockColor! : card.color;

    final outcome = _reactionCardOutcome(
      players: players,
      playerIndex: reactorIndex,
      handBeforeLength: reactor.hand.length,
      hadCalledUno: reactor.hasCalledUno,
      drawPile: drawPile,
      discardPile: discardPile,
    );
    if (outcome.finished && _activeCount(players) <= 1) {
      return _handleRoundWin(
        winner: _rankOneOr(players, players[reactorIndex]),
        players: players,
        topDiscardCard: card,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: activeColor,
        playDirection: newDirection,
      );
    }

    var description = '${reactor.name} deflected the penalty back!';
    String? reactionType;
    String? reactionPlayerId;
    String? reactionSourceId;
    var nextPendingPenalty = pendingPenalty;
    final int nextTurn;

    final attackerIndex = attackerId == null ? -1 : _indexOfPlayer(attackerId);
    if (attackerIndex == -1 || !_isActive(players[attackerIndex])) {
      // The attacker finished or was eliminated in the meantime (possible
      // in a deflection chain): the penalty has nowhere to land.
      nextPendingPenalty = 0;
      nextTurn = _ensureActiveIndex(
        attackerIndex == -1 ? reactorIndex : attackerIndex,
        newDirection,
        players,
      );
      description += ' The penalty fizzles out.';
    } else {
      final attacker = players[attackerIndex];
      nextTurn = attackerIndex;
      if (attacker.hand.any((c) => c.type == CardType.reverse)) {
        reactionType = 'reverseDeflection';
        reactionPlayerId = attacker.id;
        reactionSourceId = reactor.id;
        description += ' ${attacker.name} may deflect it back!';
      } else if (_stackingFlow) {
        description +=
            ' ${attacker.name} must stack or draw $pendingPenalty cards.';
      } else {
        description += ' ${attacker.name} must draw $pendingPenalty cards.';
      }
    }
    if (outcome.penalized) {
      description +=
          ' ⚠️ ${reactor.name} forgot to call UNO! Penalty +2 cards!';
    }

    final window = _unoWindowAfterAction(
      players: players,
      actorId: reactor.id,
      turnCompleted: outcome.finished,
    );
    final lock = _lockAfterAction(
      turnCompleted: outcome.finished,
      lockSetThisAction: false,
    );

    _state = _state.copyWith(
      status: GameStatus.playing,
      players: players,
      currentTurnIndex: nextTurn,
      playDirection: newDirection,
      activeColor: activeColor,
      topDiscardCard: card,
      drawPile: drawPile,
      discardPile: discardPile,
      pendingDrawPenalty: nextPendingPenalty,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: reactionType,
      pendingReactionPlayerId: reactionPlayerId,
      pendingReactionSourceId: reactionSourceId,
      challengeBluff: false,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription: _withEliminations(description, outcome.eliminated),
    );
    return _state;
  }

  /// Resolves an open wild-challenge window. [challenged] true means the
  /// reactor challenged; false means they accepted the +4.
  GameState _resolveChallenge({required bool challenged}) {
    final challengerId = _state.pendingReactionPlayerId!;
    final challengerIndex = _indexOfPlayer(challengerId);
    final challenger = _state.players[challengerIndex];
    final sourceId = _state.pendingReactionSourceId;
    final sourceIndex = sourceId == null ? -1 : _indexOfPlayer(sourceId);
    final sourceName = sourceIndex == -1
        ? 'The +4 player'
        : _state.players[sourceIndex].name;
    final wasBluff = _state.challengeBluff;

    final players = List<Player>.from(_state.players);
    final drawPile = List<UnoCard>.from(_state.drawPile);
    final discardPile = List<UnoCard>.from(_state.discardPile);

    final String description;
    final int nextTurn;
    var eliminated = const <String>[];

    if (challenged && wasBluff) {
      if (sourceIndex != -1) {
        final drawn = _deckManager.draw(
          count: 4,
          drawPile: drawPile,
          discardPile: discardPile,
        );
        _addDrawnCards(players, sourceIndex, drawn);
        eliminated = _applyMercy(players);
      }
      nextTurn = _ensureActiveIndex(
        challengerIndex,
        _state.playDirection,
        players,
      );
      description =
          '🔍 ${challenger.name} challenged and was right! '
          '$sourceName was bluffing and draws 4 cards.';
    } else if (challenged) {
      final drawn = _deckManager.draw(
        count: 6,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      _addDrawnCards(players, challengerIndex, drawn);
      eliminated = _applyMercy(players);
      nextTurn = _ensureActiveIndex(
        _getNextActiveTurnIndex(challengerIndex, _state.playDirection, players),
        _state.playDirection,
        players,
      );
      description =
          '🔍 ${challenger.name} challenged and was wrong! '
          'The +4 was legal, so ${challenger.name} draws 6 cards '
          'and loses their turn.';
    } else {
      final drawn = _deckManager.draw(
        count: 4,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      _addDrawnCards(players, challengerIndex, drawn);
      eliminated = _applyMercy(players);
      nextTurn = _ensureActiveIndex(
        _getNextActiveTurnIndex(challengerIndex, _state.playDirection, players),
        _state.playDirection,
        players,
      );
      description = '${challenger.name} accepted the +4 and draws 4 cards.';
    }

    final mercyWin = _mercyWinIfNeeded(
      players: players,
      eliminated: eliminated,
      description: description,
      topDiscardCard: _state.topDiscardCard,
      discardPile: discardPile,
      drawPile: drawPile,
      activeColor: _state.activeColor,
      playDirection: _state.playDirection,
    );
    if (mercyWin != null) return mercyWin;

    // The +4 play already counted as the source's completed action, so
    // resolving the challenge does not decrement the lock or consume Safe
    // UNO grace again. A bluffing source who drew 4 is no longer at 1
    // card, which closes their catch window via eligibility.
    final window = _unoWindowAfterAction(
      players: players,
      actorId: challengerId,
      turnCompleted: false,
      actorMayOpenWindow: false,
    );

    _state = _state.copyWith(
      status: GameStatus.playing,
      players: players,
      currentTurnIndex: nextTurn,
      drawPile: drawPile,
      discardPile: discardPile,
      pendingDrawPenalty: 0,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: null,
      pendingReactionPlayerId: null,
      pendingReactionSourceId: null,
      challengeBluff: false,
      lastActionDescription: _withEliminations(description, eliminated),
    );
    return _state;
  }

  /// Draws card(s) for the current player.
  /// If [GameState.pendingDrawPenalty] is active, the player absorbs all
  /// stacked penalties and passes turn; penalty draws never auto-play.
  /// Standard draw: if the drawn card is playable the turn stays and only
  /// that card may be played (or the player passes via [passTurn]);
  /// otherwise the turn advances as before. With Blind Mystery Draw
  /// ([GameRules.forcePlayDrawn]) a playable drawn non-wild card is
  /// auto-played immediately inside this call, and a drawn wild must be
  /// played (passing throws). The same applies to the matching card in
  /// Draw Until Match; unplayable draws there keep the turn as before.
  /// Mercy elimination is checked immediately after any hand increase,
  /// before any auto-play or grant.
  GameState drawCard({required String playerId}) {
    if (_state.status != GameStatus.playing) {
      throw StateError('Cannot draw when game is not in playing status');
    }
    _throwIfReactionPending('draw');

    final currentPlayer = _state.currentTurnPlayer;
    if (currentPlayer == null || currentPlayer.id != playerId) {
      throw StateError('It is not player $playerId\'s turn');
    }
    if (!_isActive(currentPlayer)) {
      throw StateError('Player $playerId has finished or been eliminated');
    }

    if (_state.drawnCardId != null) {
      throw StateError(
        'Invalid move: A drawn playable card is pending; play it or pass',
      );
    }

    final playerIndex = _state.currentTurnIndex;
    final players = List<Player>.from(_state.players);
    final drawPile = List<UnoCard>.from(_state.drawPile);
    final discardPile = List<UnoCard>.from(_state.discardPile);

    if (_state.pendingDrawPenalty > 0) {
      // Must absorb the stacked penalty
      final count = _state.pendingDrawPenalty;
      final drawnCards = _deckManager.draw(
        count: count,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      _addDrawnCards(players, playerIndex, drawnCards);
      final eliminated = _applyMercy(players);
      final description =
          '${currentPlayer.name} absorbed penalty of $count cards';

      final mercyWin = _mercyWinIfNeeded(
        players: players,
        eliminated: eliminated,
        description: description,
        topDiscardCard: _state.topDiscardCard,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: _state.activeColor,
        playDirection: _state.playDirection,
      );
      if (mercyWin != null) return mercyWin;

      final window = _unoWindowAfterAction(
        players: players,
        actorId: playerId,
        turnCompleted: true,
      );
      final lock = _lockAfterAction(
        turnCompleted: true,
        lockSetThisAction: false,
      );
      _state = _state.copyWith(
        players: players,
        drawPile: drawPile,
        discardPile: discardPile,
        pendingDrawPenalty: 0,
        currentTurnIndex: _ensureActiveIndex(
          _getNextActiveTurnIndex(playerIndex, _state.playDirection, players),
          _state.playDirection,
          players,
        ),
        drawnCardId: null,
        drawnCardMustPlay: false,
        unoVulnerablePlayerId: window.vulnerableId,
        unoCatchableAfterActions: window.counter,
        pendingReactionType: null,
        pendingReactionPlayerId: null,
        pendingReactionSourceId: null,
        challengeBluff: false,
        colorLockColor: lock.color,
        colorLockTurnsRemaining: lock.remaining,
        lastActionDescription: _withEliminations(description, eliminated),
      );
      return _state;
    }

    // Draw one card (standard draw and Draw Until Match both draw one per
    // call; Draw Until Match keeps the turn until a match is played).
    final drawnCards = _deckManager.draw(
      count: 1,
      drawPile: drawPile,
      discardPile: discardPile,
    );
    if (drawnCards.isNotEmpty) {
      _addDrawnCards(players, playerIndex, drawnCards);
    }

    // Mercy: elimination is checked as soon as the hand grows, before any
    // auto-play or drawn-card grant.
    final eliminated = _applyMercy(players);
    if (eliminated.isNotEmpty) {
      final description = '${currentPlayer.name} drew a card';
      final mercyWin = _mercyWinIfNeeded(
        players: players,
        eliminated: eliminated,
        description: description,
        topDiscardCard: _state.topDiscardCard,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: _state.activeColor,
        playDirection: _state.playDirection,
      );
      if (mercyWin != null) return mercyWin;

      final window = _unoWindowAfterAction(
        players: players,
        actorId: playerId,
        turnCompleted: true,
      );
      final lock = _lockAfterAction(
        turnCompleted: true,
        lockSetThisAction: false,
      );
      _state = _state.copyWith(
        players: players,
        drawPile: drawPile,
        discardPile: discardPile,
        currentTurnIndex: _ensureActiveIndex(
          _getNextActiveTurnIndex(playerIndex, _state.playDirection, players),
          _state.playDirection,
          players,
        ),
        drawnCardId: null,
        drawnCardMustPlay: false,
        unoVulnerablePlayerId: window.vulnerableId,
        unoCatchableAfterActions: window.counter,
        pendingReactionType: null,
        pendingReactionPlayerId: null,
        pendingReactionSourceId: null,
        challengeBluff: false,
        colorLockColor: lock.color,
        colorLockTurnsRemaining: lock.remaining,
        lastActionDescription: _withEliminations(description, eliminated),
      );
      return _state;
    }

    final drawnCard = drawnCards.isEmpty ? null : drawnCards.first;
    final drawnPlayable =
        drawnCard != null &&
        _ruleValidator.canPlayCard(
          cardToPlay: drawnCard,
          topCard: _state.topDiscardCard,
          activeColor: _state.activeColor,
          pendingDrawPenalty: 0,
          rules: _state.rules,
        );

    // Blind Mystery Draw: a playable drawn card is played immediately,
    // except a wild, which must be played with a chosen color.
    if (_state.rules.forcePlayDrawn && drawnCard != null && drawnPlayable) {
      if (drawnCard.type.isWildCard) {
        final window = _unoWindowAfterAction(
          players: players,
          actorId: playerId,
          turnCompleted: false,
          actorMayOpenWindow: false,
        );
        _state = _state.copyWith(
          players: players,
          drawPile: drawPile,
          discardPile: discardPile,
          drawnCardId: drawnCard.id,
          drawnCardMustPlay: true,
          unoVulnerablePlayerId: window.vulnerableId,
          unoCatchableAfterActions: window.counter,
          lastActionDescription:
              '${currentPlayer.name} drew a Wild card and must play it! '
              '(Blind Mystery Draw)',
        );
        return _state;
      }
      // Put the drawn card in hand, then run the normal play pipeline so
      // Skip Bounce / Reverse Deflection / 7-0 / Mercy all apply.
      _state = _state.copyWith(
        players: players,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      return _completePlay(
        playerIndex: playerIndex,
        card: drawnCard,
        chosenWildColor: null,
        description:
            '${currentPlayer.name} drew and auto-played '
            '${drawnCard.color.displayName} ${drawnCard.label} '
            '(Blind Mystery Draw)!',
      );
    }

    if (_state.rules.drawUntilMatch) {
      final updatedPlayer = players[playerIndex];
      final playableCardFound = updatedPlayer.hand.any(
        (c) => _ruleValidator.canPlayCard(
          cardToPlay: c,
          topCard: _state.topDiscardCard,
          activeColor: _state.activeColor,
          pendingDrawPenalty: 0,
          rules: _state.rules,
        ),
      );

      // Intermediate draws are not completed actions: with Safe UNO or
      // Blind Mystery Draw the catch window/grace is preserved until the
      // turn actually completes; otherwise Phase 1 behavior closes it.
      final preserveWindow =
          _state.rules.safeUno || _state.rules.forcePlayDrawn;
      final window = preserveWindow
          ? _unoWindowAfterAction(
              players: players,
              actorId: playerId,
              turnCompleted: false,
              actorMayOpenWindow: false,
            )
          : (vulnerableId: null, counter: 0);

      _state = _state.copyWith(
        players: players,
        drawPile: drawPile,
        discardPile: discardPile,
        drawnCardId: null,
        drawnCardMustPlay: false,
        unoVulnerablePlayerId: window.vulnerableId,
        unoCatchableAfterActions: window.counter,
        lastActionDescription: playableCardFound
            ? '${currentPlayer.name} drew a matching card! Playable now.'
            : '${currentPlayer.name} drew a card. Keep drawing until match!',
      );
      return _state;
    }

    // Standard draw-and-play grant: a playable drawn card keeps the turn;
    // the player may play only that card or pass.
    if (drawnCard != null && drawnPlayable) {
      // With Safe UNO the grace counter is preserved during the grant;
      // the following play/pass consumes it. Otherwise the completed draw
      // closes any previous catch window (Phase 1 behavior).
      final window = _state.rules.safeUno
          ? _unoWindowAfterAction(
              players: players,
              actorId: playerId,
              turnCompleted: false,
              actorMayOpenWindow: false,
            )
          : (vulnerableId: null, counter: 0);
      _state = _state.copyWith(
        players: players,
        drawPile: drawPile,
        discardPile: discardPile,
        drawnCardId: drawnCard.id,
        drawnCardMustPlay: false,
        unoVulnerablePlayerId: window.vulnerableId,
        unoCatchableAfterActions: window.counter,
        lastActionDescription:
            '${currentPlayer.name} drew a playable card and may play it or pass',
      );
      return _state;
    }

    // Unplayable (or no card drawn): turn advances as before.
    final window = _unoWindowAfterAction(
      players: players,
      actorId: playerId,
      turnCompleted: true,
    );
    final lock = _lockAfterAction(
      turnCompleted: true,
      lockSetThisAction: false,
    );
    _state = _state.copyWith(
      players: players,
      drawPile: drawPile,
      discardPile: discardPile,
      currentTurnIndex: _getNextActiveTurnIndex(
        playerIndex,
        _state.playDirection,
        players,
      ),
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: null,
      pendingReactionPlayerId: null,
      pendingReactionSourceId: null,
      challengeBluff: false,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription: '${currentPlayer.name} drew a card and passed',
    );
    return _state;
  }

  /// Passes the turn after drawing a playable card in a standard draw
  /// (see [GameState.drawnCardId]). Only the current player with a drawn
  /// card pending may pass; a Blind Mystery Draw forced wild
  /// ([GameState.drawnCardMustPlay]) may not be passed. Anything else
  /// throws [StateError], matching the invalid-action style of
  /// [playCard]/[drawCard].
  GameState passTurn({required String playerId}) {
    if (_state.status != GameStatus.playing) {
      throw StateError('Cannot pass when game is not in playing status');
    }
    _throwIfReactionPending('pass');
    final currentPlayer = _state.currentTurnPlayer;
    if (currentPlayer == null || currentPlayer.id != playerId) {
      throw StateError('It is not player $playerId\'s turn');
    }
    if (_state.drawnCardId == null) {
      throw StateError('Invalid move: No drawn card is pending; cannot pass');
    }
    if (_state.drawnCardMustPlay) {
      throw StateError(
        'Blind Mystery Draw: the drawn Wild card must be played; '
        'passing is not allowed',
      );
    }

    final nextTurn = _getNextActiveTurnIndex(
      _state.currentTurnIndex,
      _state.playDirection,
      _state.players,
      steps: 1,
    );
    final window = _unoWindowAfterAction(
      players: _state.players,
      actorId: playerId,
      turnCompleted: true,
    );
    final lock = _lockAfterAction(
      turnCompleted: true,
      lockSetThisAction: false,
    );

    _state = _state.copyWith(
      currentTurnIndex: nextTurn,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: null,
      pendingReactionPlayerId: null,
      pendingReactionSourceId: null,
      challengeBluff: false,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription: '${currentPlayer.name} passed',
    );
    return _state;
  }

  /// Checks if [player] has any legally playable card in hand given
  /// current game state. Returns false while a reaction window is open
  /// (normal plays are blocked; use react/decline), for finished or
  /// eliminated players, and accounts for the drawn-card restriction and
  /// +4 legality enforcement so UI/bots do not offer a play that
  /// [playCard] would reject.
  bool hasPlayableCard(Player player) {
    if (_state.pendingReactionType != null) return false;
    if (!_isActive(player)) return false;
    return player.hand.any((card) {
      if (_state.drawnCardId != null && card.id != _state.drawnCardId) {
        return false;
      }
      if (card.type == CardType.wildDrawFour &&
          _wild4LegalityEnforced &&
          !(_state.drawnCardMustPlay && card.id == _state.drawnCardId) &&
          !_ruleValidator.isWild4Legal(
            playerHand: player.hand,
            activeColor: _state.activeColor,
          )) {
        return false;
      }
      return _ruleValidator.canPlayCard(
        cardToPlay: card,
        topCard: _state.topDiscardCard,
        activeColor: _state.activeColor,
        pendingDrawPenalty: _state.pendingDrawPenalty,
        rules: _state.rules,
      );
    });
  }

  /// Allows a player down to exactly 1 card to declare "UNO!"
  /// Legal at any time, including while a reaction window is open.
  GameState callUno({required String playerId}) {
    final playerIndex = _state.players.indexWhere((p) => p.id == playerId);
    if (playerIndex == -1) return _state;

    final player = _state.players[playerIndex];
    if (player.hand.length == 1 && _isActive(player)) {
      final updatedPlayers = List<Player>.from(_state.players);
      updatedPlayers[playerIndex] = player.copyWith(hasCalledUno: true);

      final closesOwnWindow = _state.unoVulnerablePlayerId == playerId;
      _state = _state.copyWith(
        players: updatedPlayers,
        // Calling UNO closes the caller's own catch window, if open.
        unoVulnerablePlayerId: closesOwnWindow
            ? null
            : _state.unoVulnerablePlayerId,
        unoCatchableAfterActions: closesOwnWindow
            ? 0
            : _state.unoCatchableAfterActions,
        lastActionDescription: '🔔 ${player.name} CALLED UNO!',
      );
    }
    return _state;
  }

  /// Catches an opponent who has 1 card left and failed to call UNO!
  /// Penalty: Target player must draw 2 cards.
  ///
  /// Timing window: a player is catchable only from when they end a
  /// completed action (play/draw/pass, jump-in, double) at exactly 1 card
  /// without calling UNO — tracked in [GameState.unoVulnerablePlayerId] —
  /// until the next completed action, or they call UNO, or they are
  /// caught. With Safe UNO the window opens with
  /// [GameState.unoCatchableAfterActions] = 1 and catching is invalid
  /// while that grace counter is above 0; one completed action by another
  /// player consumes the grace and the window then stays open until the
  /// following completed action.
  ///
  /// Catching is allowed while a reaction window is open (including
  /// [GameStatus.challengePending] and
  /// [GameStatus.colorSelectionPending]) because the pending play is not
  /// a completed action yet. Any invalid catch (unknown/self challenger,
  /// wrong status, grace counter above 0, target not at 1 uncalled card,
  /// or window closed) returns the state unchanged with no penalty.
  GameState catchUno({
    required String challengerId,
    required String targetPlayerId,
  }) {
    if (_state.status != GameStatus.playing &&
        _state.status != GameStatus.colorSelectionPending &&
        _state.status != GameStatus.challengePending) {
      return _state;
    }
    if (_state.unoCatchableAfterActions > 0) return _state;
    if (challengerId == targetPlayerId) return _state;
    if (_state.unoVulnerablePlayerId != targetPlayerId) return _state;

    Player? challenger;
    Player? target;
    for (final player in _state.players) {
      if (player.id == challengerId) challenger = player;
      if (player.id == targetPlayerId) target = player;
    }
    if (challenger == null || !_isActive(challenger)) return _state;
    if (target == null || !_isActive(target)) return _state;
    if (target.hand.length != 1 || target.hasCalledUno) return _state;

    return applyUnoPenalty(targetPlayerId: targetPlayerId);
  }

  /// Applies a 2-card penalty if [targetPlayerId] has 1 card and failed to call UNO.
  GameState applyUnoPenalty({required String targetPlayerId}) {
    final targetIndex = _state.players.indexWhere(
      (p) => p.id == targetPlayerId,
    );
    if (targetIndex == -1) return _state;

    final target = _state.players[targetIndex];
    if (target.hand.length == 1 && !target.hasCalledUno) {
      final players = List<Player>.from(_state.players);
      final drawPile = List<UnoCard>.from(_state.drawPile);
      final discardPile = List<UnoCard>.from(_state.discardPile);
      final drawnCards = _deckManager.draw(
        count: 2,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      _addDrawnCards(players, targetIndex, drawnCards);
      final eliminated = _applyMercy(players);
      final description =
          '⚠️ PENALTY: ${target.name} forgot to call UNO! (+2 cards)';

      final mercyWin = _mercyWinIfNeeded(
        players: players,
        eliminated: eliminated,
        description: description,
        topDiscardCard: _state.topDiscardCard,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: _state.activeColor,
        playDirection: _state.playDirection,
      );
      if (mercyWin != null) return mercyWin;

      final closesWindow = _state.unoVulnerablePlayerId == targetPlayerId;
      // Reaction/challenge state is preserved: catching during a window
      // does not resolve it. Only advance past an eliminated current
      // player when no reaction is pointing at them.
      final nextTurn = _state.pendingReactionType == null
          ? _ensureActiveIndex(
              _state.currentTurnIndex,
              _state.playDirection,
              players,
            )
          : _state.currentTurnIndex;
      _state = _state.copyWith(
        players: players,
        drawPile: drawPile,
        discardPile: discardPile,
        currentTurnIndex: nextTurn,
        // Being penalized closes the target's catch window.
        unoVulnerablePlayerId: closesWindow
            ? null
            : _state.unoVulnerablePlayerId,
        unoCatchableAfterActions: closesWindow
            ? 0
            : _state.unoCatchableAfterActions,
        lastActionDescription: _withEliminations(description, eliminated),
      );
    }
    return _state;
  }

  // ---------------------------------------------------------------------
  // Shared play pipeline
  // ---------------------------------------------------------------------

  /// Applies a validated card play by the player at [playerIndex] (the
  /// current player for [playCard], the jumper for [jumpIn], the drawer
  /// for a Blind Mystery auto-play). Handles win/finish, draw penalties,
  /// challenge/deflection/bounce reaction windows, Skip/Reverse, 7-0,
  /// Mercy elimination, Monopoly lock, and UNO-catch bookkeeping. Wild
  /// cards must already have a valid [chosenWildColor] (or an active
  /// Monopoly lock, which forces the color).
  GameState _completePlay({
    required int playerIndex,
    required UnoCard card,
    required CardColor? chosenWildColor,
    required String description,
  }) {
    final actor = _state.players[playerIndex];
    final handBefore = actor.hand;
    final prePlayActiveColor = _state.activeColor;

    final players = List<Player>.from(_state.players);
    final drawPile = List<UnoCard>.from(_state.drawPile);
    final discardPile = List<UnoCard>.from(_state.discardPile)..add(card);
    final cardIndex = handBefore.indexWhere((c) => c.id == card.id);
    final updatedHand = List<UnoCard>.from(handBefore)..removeAt(cardIndex);
    players[playerIndex] = actor.copyWith(
      hand: updatedHand,
      hasCalledUno: false,
    );

    final resolution = _resolveActiveColor(
      card: card,
      chosenWildColor: chosenWildColor,
    );
    final activeColor = resolution.activeColor;

    // Win / finish: emptying the hand ends the player's round before card
    // effects apply (Phase 1 behavior), including for a last-card +4 —
    // no challenge window opens.
    if (updatedHand.isEmpty) {
      return _handleEmptyHand(
        players: players,
        actorIndex: playerIndex,
        handBeforeLength: handBefore.length,
        actorHadCalledUno: actor.hasCalledUno,
        topCard: card,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: activeColor,
        playDirection: _state.playDirection,
        lockSetThisAction: resolution.lockSetThisAction,
      );
    }

    var nextTurn = playerIndex;
    var nextDirection = _state.playDirection;
    var nextPendingPenalty = _state.pendingDrawPenalty;
    var status = GameStatus.playing;
    String? reactionType;
    String? reactionPlayerId;
    String? reactionSourceId;
    var bluff = false;
    var fullDescription = description;
    var eliminated = const <String>[];
    final activeCount = _activeCount(players);

    switch (card.type) {
      case CardType.drawTwo:
        final targetIndex = _getNextActiveTurnIndex(
          playerIndex,
          nextDirection,
          players,
        );
        final target = players[targetIndex];
        if (_state.rules.reverseDeflection &&
            target.hand.any((c) => c.type == CardType.reverse)) {
          // Deflection window is offered before the stack/draw choice.
          nextPendingPenalty += 2;
          reactionType = 'reverseDeflection';
          reactionPlayerId = target.id;
          reactionSourceId = actor.id;
          nextTurn = targetIndex;
          fullDescription += ' ${target.name} may deflect with a Reverse!';
        } else if (_stackingFlow) {
          nextPendingPenalty += 2;
          nextTurn = targetIndex;
        } else {
          final drawn = _deckManager.draw(
            count: 2,
            drawPile: drawPile,
            discardPile: discardPile,
          );
          _addDrawnCards(players, targetIndex, drawn);
          eliminated = _applyMercy(players);
          nextPendingPenalty = 0;
          nextTurn = _ensureActiveIndex(
            _getNextActiveTurnIndex(targetIndex, nextDirection, players),
            nextDirection,
            players,
          );
        }
      case CardType.wildDrawFour:
        final targetIndex = _getNextActiveTurnIndex(
          playerIndex,
          nextDirection,
          players,
        );
        final target = players[targetIndex];
        if (_challengeApplies) {
          // Challenge beats deflection. Bluff is judged against the
          // pre-play active color and the hand before the +4 left it.
          status = GameStatus.challengePending;
          reactionType = 'wildChallenge';
          reactionPlayerId = target.id;
          reactionSourceId = actor.id;
          nextTurn = targetIndex;
          nextPendingPenalty = 4;
          bluff = !_ruleValidator.isWild4Legal(
            playerHand: handBefore,
            activeColor: prePlayActiveColor,
          );
          fullDescription += ' ${target.name} may challenge the +4!';
        } else if (_state.rules.reverseDeflection &&
            target.hand.any((c) => c.type == CardType.reverse)) {
          nextPendingPenalty += 4;
          reactionType = 'reverseDeflection';
          reactionPlayerId = target.id;
          reactionSourceId = actor.id;
          nextTurn = targetIndex;
          fullDescription += ' ${target.name} may deflect with a Reverse!';
        } else if (_stackingFlow) {
          nextPendingPenalty += 4;
          nextTurn = targetIndex;
        } else {
          final drawn = _deckManager.draw(
            count: 4,
            drawPile: drawPile,
            discardPile: discardPile,
          );
          _addDrawnCards(players, targetIndex, drawn);
          eliminated = _applyMercy(players);
          nextPendingPenalty = 0;
          nextTurn = _ensureActiveIndex(
            _getNextActiveTurnIndex(targetIndex, nextDirection, players),
            nextDirection,
            players,
          );
        }
      case CardType.skip:
        final nextIndex = _getNextActiveTurnIndex(
          playerIndex,
          nextDirection,
          players,
        );
        final next = players[nextIndex];
        if (_state.rules.skipBounce &&
            activeCount >= 3 &&
            next.hand.any((c) => c.type == CardType.skip)) {
          reactionType = 'skipBounce';
          reactionPlayerId = next.id;
          reactionSourceId = actor.id;
          nextTurn = nextIndex;
          fullDescription += ' ${next.name} may bounce the Skip!';
        } else {
          // Includes the 2-active-player case: play again, no window.
          nextTurn = _getNextActiveTurnIndex(
            playerIndex,
            nextDirection,
            players,
            steps: 2,
          );
        }
      case CardType.reverse:
        if (activeCount <= 2) {
          nextTurn = _getNextActiveTurnIndex(
            playerIndex,
            nextDirection,
            players,
            steps: 2,
          );
        } else {
          nextDirection = -nextDirection;
          nextTurn = _getNextActiveTurnIndex(
            playerIndex,
            nextDirection,
            players,
          );
        }
      case CardType.number:
      case CardType.wild:
        nextTurn = _getNextActiveTurnIndex(playerIndex, nextDirection, players);
    }

    // 7-0 House Rule effects, then Mercy on the new hand sizes.
    if (_state.rules.allow7_0 && card.type == CardType.number) {
      if (card.numberValue == 0 || card.numberValue == 7) {
        _apply7_0(
          players,
          actorId: actor.id,
          numberValue: card.numberValue!,
          direction: nextDirection,
        );
        eliminated = [...eliminated, ..._applyMercy(players)];
        if (reactionType == null) {
          nextTurn = _ensureActiveIndex(nextTurn, nextDirection, players);
        }
      }
    }

    final mercyWin = _mercyWinIfNeeded(
      players: players,
      eliminated: eliminated,
      description: fullDescription,
      topDiscardCard: card,
      discardPile: discardPile,
      drawPile: drawPile,
      activeColor: activeColor,
      playDirection: nextDirection,
    );
    if (mercyWin != null) return mercyWin;

    final window = _unoWindowAfterAction(
      players: players,
      actorId: actor.id,
      turnCompleted: true,
    );
    final lock = _lockAfterAction(
      turnCompleted: true,
      lockSetThisAction: resolution.lockSetThisAction,
      lockSetColor: activeColor,
    );

    _state = _state.copyWith(
      status: status,
      players: players,
      currentTurnIndex: nextTurn,
      playDirection: nextDirection,
      activeColor: activeColor,
      topDiscardCard: card,
      drawPile: drawPile,
      discardPile: discardPile,
      pendingDrawPenalty: nextPendingPenalty,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: reactionType,
      pendingReactionPlayerId: reactionPlayerId,
      pendingReactionSourceId: reactionSourceId,
      challengeBluff: bluff,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription: _withEliminations(fullDescription, eliminated),
    );
    return _state;
  }

  /// Empty-hand outcome for a normal play / jump-in / double / auto-play:
  /// forgotten-UNO penalty, finish rank with the match continuing, or
  /// round win. Card effects do not apply (Phase 1 behavior).
  GameState _handleEmptyHand({
    required List<Player> players,
    required int actorIndex,
    required int handBeforeLength,
    required bool actorHadCalledUno,
    required UnoCard topCard,
    required List<UnoCard> discardPile,
    required List<UnoCard> drawPile,
    required CardColor activeColor,
    required int playDirection,
    required bool lockSetThisAction,
  }) {
    final actor = players[actorIndex];

    // If player had 1 card and never called UNO before playing it, apply UNO penalty!
    if (!actorHadCalledUno && handBeforeLength == 1) {
      final penaltyCards = _deckManager.draw(
        count: 2,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      _addDrawnCards(players, actorIndex, penaltyCards);
      final eliminated = _applyMercy(players);
      final description =
          '⚠️ ${actor.name} forgot to call UNO! Penalty +2 cards!';

      final mercyWin = _mercyWinIfNeeded(
        players: players,
        eliminated: eliminated,
        description: description,
        topDiscardCard: topCard,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: activeColor,
        playDirection: playDirection,
      );
      if (mercyWin != null) return mercyWin;

      final window = _unoWindowAfterAction(
        players: players,
        actorId: actor.id,
        turnCompleted: true,
      );
      final lock = _lockAfterAction(
        turnCompleted: true,
        lockSetThisAction: lockSetThisAction,
        lockSetColor: activeColor,
      );
      _state = _state.copyWith(
        status: GameStatus.playing,
        players: players,
        currentTurnIndex: _ensureActiveIndex(
          _getNextActiveTurnIndex(actorIndex, playDirection, players),
          playDirection,
          players,
        ),
        playDirection: playDirection,
        activeColor: activeColor,
        topDiscardCard: topCard,
        drawPile: drawPile,
        discardPile: discardPile,
        pendingDrawPenalty: 0,
        pendingWildCardId: null,
        drawnCardId: null,
        drawnCardMustPlay: false,
        unoVulnerablePlayerId: window.vulnerableId,
        unoCatchableAfterActions: window.counter,
        pendingReactionType: null,
        pendingReactionPlayerId: null,
        pendingReactionSourceId: null,
        challengeBluff: false,
        colorLockColor: lock.color,
        colorLockTurnsRemaining: lock.remaining,
        lastActionDescription: _withEliminations(description, eliminated),
      );
      return _state;
    }

    final finishedCount = players.where((p) => p.finishRank != null).length;
    final currentRank = finishedCount + 1;
    players[actorIndex] = actor.copyWith(finishRank: currentRank);

    // If 1 or 0 active players remain, match is fully over!
    if (_activeCount(players) <= 1) {
      return _handleRoundWin(
        winner: _rankOneOr(players, players[actorIndex]),
        players: players,
        topDiscardCard: topCard,
        discardPile: discardPile,
        drawPile: drawPile,
        activeColor: activeColor,
        playDirection: playDirection,
      );
    }

    // If 2 or more active players remain, MATCH CONTINUES!
    final window = _unoWindowAfterAction(
      players: players,
      actorId: actor.id,
      turnCompleted: true,
    );
    final lock = _lockAfterAction(
      turnCompleted: true,
      lockSetThisAction: lockSetThisAction,
      lockSetColor: activeColor,
    );
    _state = _state.copyWith(
      status: GameStatus.playing,
      players: players,
      currentTurnIndex: _getNextActiveTurnIndex(
        actorIndex,
        playDirection,
        players,
      ),
      playDirection: playDirection,
      activeColor: activeColor,
      topDiscardCard: topCard,
      drawPile: drawPile,
      discardPile: discardPile,
      pendingDrawPenalty: 0,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: window.vulnerableId,
      unoCatchableAfterActions: window.counter,
      pendingReactionType: null,
      pendingReactionPlayerId: null,
      pendingReactionSourceId: null,
      challengeBluff: false,
      colorLockColor: lock.color,
      colorLockTurnsRemaining: lock.remaining,
      lastActionDescription:
          '🎉 ${actor.name} finished in Rank #$currentRank! Match continues...',
    );
    return _state;
  }

  /// Empty-hand outcome for a reaction card (Skip Bounce / Reverse
  /// Deflection). Unlike a normal play, the reaction effect still applies
  /// afterwards: a forgotten UNO draws the 2-card penalty and play
  /// proceeds; a called UNO finishes the reactor with the next rank.
  ({bool finished, bool penalized, List<String> eliminated})
  _reactionCardOutcome({
    required List<Player> players,
    required int playerIndex,
    required int handBeforeLength,
    required bool hadCalledUno,
    required List<UnoCard> drawPile,
    required List<UnoCard> discardPile,
  }) {
    if (players[playerIndex].hand.isNotEmpty) {
      return (finished: false, penalized: false, eliminated: const []);
    }
    if (!hadCalledUno && handBeforeLength == 1) {
      final penaltyCards = _deckManager.draw(
        count: 2,
        drawPile: drawPile,
        discardPile: discardPile,
      );
      _addDrawnCards(players, playerIndex, penaltyCards);
      return (
        finished: false,
        penalized: true,
        eliminated: _applyMercy(players),
      );
    }
    final finishedCount = players.where((p) => p.finishRank != null).length;
    players[playerIndex] = players[playerIndex].copyWith(
      finishRank: finishedCount + 1,
    );
    return (finished: true, penalized: false, eliminated: const []);
  }

  /// 7 swaps the actor's hand with the lowest-card active opponent;
  /// 0 shifts every active player's hand in the play direction. Hands
  /// changing owners reset hasCalledUno: nobody has called UNO for a hand
  /// they just received.
  void _apply7_0(
    List<Player> players, {
    required String actorId,
    required int numberValue,
    required int direction,
  }) {
    if (numberValue == 0) {
      final activePlayers = players.where(_isActive).toList();
      if (activePlayers.length > 1) {
        final hands = activePlayers.map((p) => p.hand).toList();
        for (int i = 0; i < activePlayers.length; i++) {
          final fromIdx =
              (i - direction + activePlayers.length) % activePlayers.length;
          final targetId = activePlayers[i].id;
          final realIdx = players.indexWhere((p) => p.id == targetId);
          if (realIdx != -1) {
            players[realIdx] = players[realIdx].copyWith(
              hand: hands[fromIdx],
              hasCalledUno: false,
            );
          }
        }
      }
    } else if (numberValue == 7) {
      Player? lowestOpponent;
      for (final opp in players) {
        if (opp.id != actorId && _isActive(opp)) {
          if (lowestOpponent == null ||
              opp.cardCount < lowestOpponent.cardCount) {
            lowestOpponent = opp;
          }
        }
      }
      if (lowestOpponent != null) {
        final myIdx = players.indexWhere((p) => p.id == actorId);
        final oppIdx = players.indexWhere((p) => p.id == lowestOpponent!.id);
        if (myIdx != -1 && oppIdx != -1) {
          final myHand = players[myIdx].hand;
          final oppHand = players[oppIdx].hand;
          players[myIdx] = players[myIdx].copyWith(
            hand: oppHand,
            hasCalledUno: false,
          );
          players[oppIdx] = players[oppIdx].copyWith(
            hand: myHand,
            hasCalledUno: false,
          );
        }
      }
    }
  }

  // ---------------------------------------------------------------------
  // Rule helpers
  // ---------------------------------------------------------------------

  bool _isActive(Player player) =>
      player.finishRank == null && !player.isEliminated;

  int _activeCount(List<Player> players) => players.where(_isActive).length;

  int _indexOfPlayer(String playerId) =>
      _state.players.indexWhere((p) => p.id == playerId);

  /// Penalty cards enter the stacking pending-penalty flow when stacking
  /// or Super Stack is on (Super Stack alone still needs the flow so the
  /// cross-type answer can be played).
  bool get _stackingFlow =>
      _state.rules.allowStacking || _state.rules.superStack;

  /// Official +4 challenge window applies only without Pure Wild and
  /// without any stacking flow (stacking/Super Stack take precedence).
  bool get _challengeApplies =>
      !_state.rules.pureWildFour &&
      _state.rules.officialChallengeRule &&
      !_state.rules.allowStacking &&
      !_state.rules.superStack;

  /// With neither challenge nor Pure Wild, +4 legality is enforced at play
  /// time instead.
  bool get _wild4LegalityEnforced =>
      !_state.rules.pureWildFour && !_state.rules.officialChallengeRule;

  bool get _lockActive =>
      _state.rules.monopolyColor &&
      _state.colorLockTurnsRemaining > 0 &&
      _state.colorLockColor != null;

  void _throwIfReactionPending(String action) {
    if (_state.pendingReactionType != null) {
      throw StateError(
        'Cannot $action while a ${_state.pendingReactionType} '
        'reaction is pending',
      );
    }
  }

  /// UNO catch-window bookkeeping. A player who ends an action at exactly
  /// 1 card without calling UNO becomes catchable (Safe UNO opens with a
  /// grace counter of 1, otherwise 0), superseding any previous window.
  /// Otherwise the previous window survives only while its player is
  /// still eligible: a completed action by another player first consumes
  /// the grace counter (window stays open at 0), and the following
  /// completed action closes it. Non-completing actions (reactions,
  /// challenge resolution, intermediate draws) preserve the window.
  /// [actorMayOpenWindow] is false when the actor's hand did not shrink
  /// to 1 through this action (declines, challenge resolution), so a
  /// bystander already sitting at 1 card cannot steal the window.
  _UnoWindow _unoWindowAfterAction({
    required List<Player> players,
    required String actorId,
    required bool turnCompleted,
    bool actorMayOpenWindow = true,
  }) {
    bool eligible(Player? player) =>
        player != null &&
        player.hand.length == 1 &&
        !player.hasCalledUno &&
        _isActive(player);

    Player? actor;
    Player? previous;
    for (final player in players) {
      if (player.id == actorId) actor = player;
      if (player.id == _state.unoVulnerablePlayerId) previous = player;
    }

    if (actorMayOpenWindow &&
        actorId != _state.unoVulnerablePlayerId &&
        eligible(actor)) {
      return (vulnerableId: actorId, counter: _state.rules.safeUno ? 1 : 0);
    }
    if (previous == null || !eligible(previous)) {
      return (vulnerableId: null, counter: 0);
    }
    if (!turnCompleted || actorId == previous.id) {
      return (
        vulnerableId: previous.id,
        counter: _state.unoCatchableAfterActions,
      );
    }
    if (_state.unoCatchableAfterActions > 0) {
      return (
        vulnerableId: previous.id,
        counter: _state.unoCatchableAfterActions - 1,
      );
    }
    return (vulnerableId: null, counter: 0);
  }

  /// Monopoly Color Lock bookkeeping: setting the lock keeps 2 turns (the
  /// setting play does not decrement); each later completed turn action
  /// decrements once, clearing the lock color at 0. Playing a wild during
  /// an active lock does not refresh it — that play decrements as usual.
  _LockState _lockAfterAction({
    required bool turnCompleted,
    required bool lockSetThisAction,
    CardColor? lockSetColor,
  }) {
    if (!_state.rules.monopolyColor) {
      return (color: null, remaining: 0);
    }
    if (lockSetThisAction) {
      return (color: lockSetColor, remaining: 2);
    }
    final remaining = _state.colorLockTurnsRemaining;
    final color = _state.colorLockColor;
    if (remaining <= 0 || color == null) {
      return (color: null, remaining: 0);
    }
    if (!turnCompleted) {
      return (color: color, remaining: remaining);
    }
    final next = remaining - 1;
    return next <= 0
        ? (color: null, remaining: 0)
        : (color: color, remaining: next);
  }

  /// Active color after playing [card]: a Monopoly lock forces its color
  /// (symbol-match plays and wild choices alike); otherwise a wild uses
  /// [chosenWildColor] and may set a new lock, and a colored card uses
  /// its own color ([nonWildColor] overrides for Double Play's top card).
  _ActiveResolution _resolveActiveColor({
    required UnoCard card,
    CardColor? chosenWildColor,
    CardColor? nonWildColor,
  }) {
    if (_lockActive) {
      return (activeColor: _state.colorLockColor!, lockSetThisAction: false);
    }
    if (card.type.isWildCard) {
      return (
        activeColor: chosenWildColor!,
        lockSetThisAction: _state.rules.monopolyColor,
      );
    }
    return (activeColor: nonWildColor ?? card.color, lockSetThisAction: false);
  }

  void _addDrawnCards(List<Player> players, int index, List<UnoCard> cards) {
    if (cards.isEmpty) return;
    players[index] = players[index].copyWith(
      hand: [...players[index].hand, ...cards],
      hasCalledUno: false,
    );
  }

  /// Mercy Rule: every active player holding 15+ cards is eliminated —
  /// hand removed from play (not added to the discard pile), hasCalledUno
  /// cleared. Returns the eliminated players' names. Call after any hand
  /// increase and after 7-0 swaps/shifts.
  List<String> _applyMercy(List<Player> players) {
    if (!_state.rules.mercyRule) return const [];
    final eliminated = <String>[];
    for (var i = 0; i < players.length; i++) {
      final player = players[i];
      if (_isActive(player) && player.hand.length >= 15) {
        players[i] = player.copyWith(
          hand: const [],
          hasCalledUno: false,
          isEliminated: true,
        );
        eliminated.add(player.name);
      }
    }
    return eliminated;
  }

  String _withEliminations(String description, List<String> eliminated) {
    if (eliminated.isEmpty) return description;
    return '$description 💀 ${eliminated.join(', ')} eliminated by the '
        'Mercy Rule (15+ cards)!';
  }

  Player _rankOneOr(List<Player> players, Player fallback) {
    for (final player in players) {
      if (player.finishRank == 1) return player;
    }
    return fallback;
  }

  /// If a Mercy elimination left at most one active player, ends the round
  /// and returns the final state; otherwise returns null. The sole active
  /// player wins, unless someone already finished in rank 1 earlier (the
  /// existing multi-finish win logic), in which case they remain winner.
  /// If everyone was eliminated simultaneously (e.g. a 0-shift), the
  /// first eliminated player wins by default.
  GameState? _mercyWinIfNeeded({
    required List<Player> players,
    required List<String> eliminated,
    required String description,
    required UnoCard? topDiscardCard,
    required List<UnoCard> discardPile,
    required List<UnoCard> drawPile,
    required CardColor activeColor,
    required int playDirection,
  }) {
    if (eliminated.isEmpty) return null;
    final active = players.where(_isActive).toList();
    if (active.length > 1) return null;

    Player winner;
    final rankOne = players.where((p) => p.finishRank == 1).toList();
    if (rankOne.isNotEmpty) {
      winner = rankOne.first;
    } else if (active.length == 1) {
      winner = active.first;
    } else {
      winner = players.firstWhere(
        (p) => p.isEliminated,
        orElse: () => players.first,
      );
    }

    return _handleRoundWin(
      winner: winner,
      players: players,
      description:
          '${_withEliminations(description, eliminated)} '
          '${winner.name} wins the round!',
      topDiscardCard: topDiscardCard,
      discardPile: discardPile,
      drawPile: drawPile,
      activeColor: activeColor,
      playDirection: playDirection,
      currentTurnIndex: players.indexWhere((p) => p.id == winner.id),
    );
  }

  /// Advances [index] forward until it points at an active player.
  int _ensureActiveIndex(int index, int direction, List<Player> players) {
    if (players.isEmpty) return 0;
    var normalized = index % players.length;
    if (normalized < 0) normalized += players.length;
    if (_isActive(players[normalized])) return normalized;
    return _getNextActiveTurnIndex(normalized, direction, players);
  }

  /// Computes next active player turn index handling wrapping, direction,
  /// and skipping finished or Mercy-eliminated players.
  int _getNextActiveTurnIndex(
    int current,
    int direction,
    List<Player> players, {
    int steps = 1,
  }) {
    if (players.isEmpty) return 0;
    int next = current;
    int foundSteps = 0;
    for (int i = 0; i < players.length * 3 + 3; i++) {
      next = (next + direction) % players.length;
      if (next < 0) next += players.length;
      if (_isActive(players[next])) {
        foundSteps++;
        if (foundSteps == steps) {
          return next;
        }
      }
    }
    return next;
  }

  /// Concludes a round and tallies points. Eliminated players (empty
  /// hands) rank last; an unranked winner (Mercy survivor) takes the next
  /// rank after any earlier finishers.
  GameState _handleRoundWin({
    required Player winner,
    required List<Player> players,
    String? description,
    UnoCard? topDiscardCard,
    List<UnoCard>? discardPile,
    List<UnoCard>? drawPile,
    CardColor? activeColor,
    int? playDirection,
    int? currentTurnIndex,
  }) {
    int roundPoints = 0;
    for (final p in players) {
      if (p.id != winner.id) {
        for (final card in p.hand) {
          roundPoints += card.scoreValue;
        }
      }
    }

    final newTotalScore = winner.score + roundPoints;
    final isGameOver =
        _state.rules.targetScore == 0 ||
        (_state.rules.targetScore > 0 &&
            newTotalScore >= _state.rules.targetScore);

    final updatedPlayers = players.map((p) {
      if (p.id == winner.id) {
        return p.copyWith(score: newTotalScore);
      }
      return p;
    }).toList();

    // Ensure all players have a finishRank for the leaderboard. The
    // winner ranks first among the unranked; other unranked active
    // players follow by hand size; eliminated players rank last.
    var nextRank = updatedPlayers.where((p) => p.finishRank != null).length + 1;
    final winnerIndex = updatedPlayers.indexWhere((p) => p.id == winner.id);
    if (winnerIndex != -1 && updatedPlayers[winnerIndex].finishRank == null) {
      updatedPlayers[winnerIndex] = updatedPlayers[winnerIndex].copyWith(
        finishRank: nextRank++,
      );
    }

    final unrankedActiveIndices =
        <int>[
          for (var i = 0; i < updatedPlayers.length; i++)
            if (updatedPlayers[i].finishRank == null &&
                !updatedPlayers[i].isEliminated)
              i,
        ]..sort((a, b) {
          final playerA = updatedPlayers[a];
          final playerB = updatedPlayers[b];
          final cardCmp = playerA.hand.length.compareTo(playerB.hand.length);
          if (cardCmp != 0) return cardCmp;
          final aScore = playerA.hand.fold<int>(
            0,
            (sum, c) => sum + c.scoreValue,
          );
          final bScore = playerB.hand.fold<int>(
            0,
            (sum, c) => sum + c.scoreValue,
          );
          final scoreCmp = aScore.compareTo(bScore);
          if (scoreCmp != 0) return scoreCmp;
          return a.compareTo(b);
        });
    final unrankedEliminatedIndices = <int>[
      for (var i = 0; i < updatedPlayers.length; i++)
        if (updatedPlayers[i].finishRank == null &&
            updatedPlayers[i].isEliminated)
          i,
    ];

    for (final idx in [
      ...unrankedActiveIndices,
      ...unrankedEliminatedIndices,
    ]) {
      updatedPlayers[idx] = updatedPlayers[idx].copyWith(
        finishRank: nextRank++,
      );
    }

    _state = _state.copyWith(
      status: isGameOver ? GameStatus.gameOver : GameStatus.roundOver,
      players: updatedPlayers,
      currentTurnIndex: currentTurnIndex ?? _state.currentTurnIndex,
      playDirection: playDirection ?? _state.playDirection,
      activeColor: activeColor ?? _state.activeColor,
      topDiscardCard: topDiscardCard ?? _state.topDiscardCard,
      drawPile: drawPile ?? _state.drawPile,
      discardPile: discardPile ?? _state.discardPile,
      pendingDrawPenalty: 0,
      winnerId: winner.id,
      pendingWildCardId: null,
      drawnCardId: null,
      drawnCardMustPlay: false,
      unoVulnerablePlayerId: null,
      unoCatchableAfterActions: 0,
      pendingReactionType: null,
      pendingReactionPlayerId: null,
      pendingReactionSourceId: null,
      challengeBluff: false,
      colorLockColor: null,
      colorLockTurnsRemaining: 0,
      lastActionDescription:
          description ??
          '${winner.name} won the round with $roundPoints points!',
    );

    return _state;
  }
}
