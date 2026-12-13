import '../models/card_color.dart';
import '../models/card_type.dart';
import '../models/game_rules.dart';
import '../models/game_state.dart';
import '../models/player.dart';
import '../models/uno_card.dart';
import 'deck_manager.dart';
import 'rule_validator.dart';

class GameEngine {
  final DeckManager _deckManager;
  final RuleValidator _ruleValidator;

  GameState _state;

  GameEngine({
    DeckManager? deckManager,
    RuleValidator? ruleValidator,
    GameState? initialState,
  })  : _deckManager = deckManager ?? DeckManager(),
        _ruleValidator = ruleValidator ?? const RuleValidator(),
        _state = initialState ??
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

    // Deal 7 cards to each player
    final List<Player> dealtPlayers = [];
    for (final player in players) {
      final hand = deck.sublist(deck.length - 7);
      deck.removeRange(deck.length - 7, deck.length);
      dealtPlayers.add(player.copyWith(
        hand: hand,
        hasCalledUno: false,
        score: player.score,
      ));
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

    // Handle special initial top card actions
    if (startingCard.type == CardType.drawTwo) {
      if (rules.allowStacking) {
        pendingPenalty = 2;
      } else {
        // Player 1 draws 2 and turn is skipped
        final drawn = _deckManager.draw(
            count: 2, drawPile: deck, discardPile: discardPile);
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
      dealtPlayers.add(player.copyWith(
        hand: hand,
        hasCalledUno: false,
        clearFinishRank: true,
      ));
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

    int currentTurn = (startingPlayerIndex >= 0 && startingPlayerIndex < dealtPlayers.length)
        ? startingPlayerIndex
        : 0;
    int direction = 1;
    int pendingPenalty = 0;

    if (startingCard.type == CardType.drawTwo) {
      if (_state.rules.allowStacking) {
        pendingPenalty = 2;
      } else {
        final drawn = _deckManager.draw(
            count: 2, drawPile: deck, discardPile: discardPile);
        dealtPlayers[currentTurn] = dealtPlayers[currentTurn].copyWith(
          hand: [...dealtPlayers[currentTurn].hand, ...drawn],
        );
        currentTurn = _getNextActiveTurnIndex(currentTurn, direction, dealtPlayers);
      }
    } else if (startingCard.type == CardType.skip) {
      currentTurn = _getNextActiveTurnIndex(currentTurn, direction, dealtPlayers);
    } else if (startingCard.type == CardType.reverse) {
      if (dealtPlayers.length == 2) {
        currentTurn = _getNextActiveTurnIndex(currentTurn, direction, dealtPlayers);
      } else {
        direction = -1;
        currentTurn = _getNextActiveTurnIndex(currentTurn, direction, dealtPlayers);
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
      lastActionDescription: 'Rematch started! ${dealtPlayers[currentTurn].name} goes first.',
    );

    return _state;
  }

  /// Plays a card from the current player's hand.
  GameState playCard({
    required String playerId,
    required String cardId,
    CardColor? chosenWildColor,
  }) {
    if (_state.status != GameStatus.playing &&
        _state.status != GameStatus.colorSelectionPending) {
      throw StateError('Cannot play card when game is not in playing status');
    }

    final currentPlayer = _state.currentTurnPlayer;
    if (currentPlayer == null || currentPlayer.id != playerId) {
      throw StateError('It is not player $playerId\'s turn');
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

    // If card is Wild, a valid playable color must be selected
    if (card.type.isWildCard &&
        (chosenWildColor == null || !chosenWildColor.isPlayableColor)) {
      _state = _state.copyWith(
        status: GameStatus.colorSelectionPending,
        pendingWildCardId: card.id,
      );
      return _state;
    }

    // Remove card from hand and place on discard pile
    final updatedHand = List<UnoCard>.from(currentPlayer.hand)..removeAt(cardIndex);
    final updatedDiscardPile = List<UnoCard>.from(_state.discardPile)..add(card);

    // Update active color
    CardColor newActiveColor =
        card.type.isWildCard ? chosenWildColor! : card.color;

    // Check if player declared UNO when down to 1 card
    final hasCalledUno =
        updatedHand.length == 1 ? false : false;

    final updatedCurrentPlayer = currentPlayer.copyWith(
      hand: updatedHand,
      hasCalledUno: hasCalledUno,
    );

    final updatedPlayers = List<Player>.from(_state.players);
    updatedPlayers[_state.currentTurnIndex] = updatedCurrentPlayer;

    // Calculate next turn and direction among active players
    int nextTurn = _state.currentTurnIndex;
    int nextDirection = _state.playDirection;
    int nextPendingPenalty = _state.pendingDrawPenalty;

    // Check Win / Finish Condition (Hand is empty)
    if (updatedHand.isEmpty) {
      // If player had 1 card and never called UNO before playing it, apply UNO penalty!
      if (!currentPlayer.hasCalledUno && currentPlayer.hand.length == 1) {
        final penaltyCards = _deckManager.draw(
          count: 2,
          drawPile: _state.drawPile,
          discardPile: updatedDiscardPile,
        );
        final penalizedPlayer = currentPlayer.copyWith(
          hand: [...updatedHand, ...penaltyCards],
          hasCalledUno: false,
        );
        updatedPlayers[_state.currentTurnIndex] = penalizedPlayer;
        final nextTurnPenalty = _getNextActiveTurnIndex(
          _state.currentTurnIndex,
          nextDirection,
          updatedPlayers,
          steps: 1,
        );
        _state = _state.copyWith(
          status: GameStatus.playing,
          players: updatedPlayers,
          currentTurnIndex: nextTurnPenalty,
          playDirection: nextDirection,
          activeColor: newActiveColor,
          topDiscardCard: card,
          discardPile: updatedDiscardPile,
          pendingDrawPenalty: 0,
          pendingWildCardId: null,
          lastActionDescription:
              '⚠️ ${currentPlayer.name} forgot to call UNO! Penalty +2 cards!',
        );
        return _state;
      }

      final finishedCount =
          updatedPlayers.where((p) => p.finishRank != null).length;
      final currentRank = finishedCount + 1;
      final finishedPlayer =
          updatedCurrentPlayer.copyWith(finishRank: currentRank);
      updatedPlayers[_state.currentTurnIndex] = finishedPlayer;

      final remainingActive =
          updatedPlayers.where((p) => p.finishRank == null).toList();

      // If 1 or 0 players remain, match is fully over!
      if (remainingActive.length <= 1) {
        if (remainingActive.length == 1) {
          final lastIdx = updatedPlayers
              .indexWhere((p) => p.id == remainingActive.first.id);
          updatedPlayers[lastIdx] = updatedPlayers[lastIdx]
              .copyWith(finishRank: currentRank + 1);
        }

        final firstPlace = updatedPlayers.firstWhere(
          (p) => p.finishRank == 1,
          orElse: () => finishedPlayer,
        );

        return _handleRoundWin(
          winner: firstPlace,
          players: updatedPlayers,
        );
      }

      // If 2 or more players remain, MATCH CONTINUES!
      final calculatedNextTurn = _getNextActiveTurnIndex(
        _state.currentTurnIndex,
        nextDirection,
        updatedPlayers,
        steps: 1,
      );

      _state = _state.copyWith(
        status: GameStatus.playing,
        players: updatedPlayers,
        currentTurnIndex: calculatedNextTurn,
        playDirection: nextDirection,
        activeColor: newActiveColor,
        topDiscardCard: card,
        discardPile: updatedDiscardPile,
        pendingDrawPenalty: 0,
        pendingWildCardId: null,
        lastActionDescription:
            '🎉 ${finishedPlayer.name} finished in Rank #$currentRank! Match continues...',
      );
      return _state;
    }

    final activePlayersCount =
        updatedPlayers.where((p) => p.finishRank == null).length;

    if (card.type == CardType.drawTwo) {
      if (_state.rules.allowStacking) {
        nextPendingPenalty += 2;
        nextTurn = _getNextActiveTurnIndex(
            nextTurn, nextDirection, updatedPlayers,
            steps: 1);
      } else {
        // Draw 2 immediately for next active player and skip them
        final targetIndex = _getNextActiveTurnIndex(
            nextTurn, nextDirection, updatedPlayers,
            steps: 1);
        final drawn = _deckManager.draw(
          count: 2,
          drawPile: _state.drawPile,
          discardPile: updatedDiscardPile,
        );
        updatedPlayers[targetIndex] = updatedPlayers[targetIndex].copyWith(
          hand: [...updatedPlayers[targetIndex].hand, ...drawn],
        );
        nextTurn = _getNextActiveTurnIndex(
            targetIndex, nextDirection, updatedPlayers,
            steps: 1);
      }
    } else if (card.type == CardType.wildDrawFour) {
      if (_state.rules.allowStacking) {
        nextPendingPenalty += 4;
        nextTurn = _getNextActiveTurnIndex(
            nextTurn, nextDirection, updatedPlayers,
            steps: 1);
      } else {
        // Draw 4 for next active player and skip them
        final targetIndex = _getNextActiveTurnIndex(
            nextTurn, nextDirection, updatedPlayers,
            steps: 1);
        final drawn = _deckManager.draw(
          count: 4,
          drawPile: _state.drawPile,
          discardPile: updatedDiscardPile,
        );
        updatedPlayers[targetIndex] = updatedPlayers[targetIndex].copyWith(
          hand: [...updatedPlayers[targetIndex].hand, ...drawn],
        );
        nextTurn = _getNextActiveTurnIndex(
            targetIndex, nextDirection, updatedPlayers,
            steps: 1);
      }
    } else if (card.type == CardType.skip) {
      nextTurn = _getNextActiveTurnIndex(
          nextTurn, nextDirection, updatedPlayers,
          steps: 2);
    } else if (card.type == CardType.reverse) {
      if (activePlayersCount <= 2) {
        nextTurn = _getNextActiveTurnIndex(
            nextTurn, nextDirection, updatedPlayers,
            steps: 2);
      } else {
        nextDirection = -nextDirection;
        nextTurn = _getNextActiveTurnIndex(
            nextTurn, nextDirection, updatedPlayers,
            steps: 1);
      }
    } else {
      nextTurn = _getNextActiveTurnIndex(
          nextTurn, nextDirection, updatedPlayers,
          steps: 1);
    }

    // 7-0 House Rule effects:
    if (_state.rules.allow7_0 && card.type == CardType.number) {
      if (card.numberValue == 0) {
        final activePlayers = updatedPlayers.where((p) => p.finishRank == null).toList();
        if (activePlayers.length > 1) {
          final hands = activePlayers.map((p) => p.hand).toList();
          for (int i = 0; i < activePlayers.length; i++) {
            final fromIdx = (i - nextDirection + activePlayers.length) % activePlayers.length;
            final targetId = activePlayers[i].id;
            final realIdx = updatedPlayers.indexWhere((p) => p.id == targetId);
            if (realIdx != -1) {
              updatedPlayers[realIdx] = updatedPlayers[realIdx].copyWith(hand: hands[fromIdx]);
            }
          }
        }
      } else if (card.numberValue == 7) {
        Player? lowestOpponent;
        for (final opp in updatedPlayers) {
          if (opp.id != currentPlayer.id && opp.finishRank == null) {
            if (lowestOpponent == null || opp.cardCount < lowestOpponent.cardCount) {
              lowestOpponent = opp;
            }
          }
        }
        if (lowestOpponent != null) {
          final myIdx = updatedPlayers.indexWhere((p) => p.id == currentPlayer.id);
          final oppIdx = updatedPlayers.indexWhere((p) => p.id == lowestOpponent!.id);
          if (myIdx != -1 && oppIdx != -1) {
            final myHand = updatedPlayers[myIdx].hand;
            final oppHand = updatedPlayers[oppIdx].hand;
            updatedPlayers[myIdx] = updatedPlayers[myIdx].copyWith(hand: oppHand);
            updatedPlayers[oppIdx] = updatedPlayers[oppIdx].copyWith(hand: myHand);
          }
        }
      }
    }

    _state = _state.copyWith(
      status: GameStatus.playing,
      players: updatedPlayers,
      currentTurnIndex: nextTurn,
      playDirection: nextDirection,
      activeColor: newActiveColor,
      topDiscardCard: card,
      discardPile: updatedDiscardPile,
      pendingDrawPenalty: nextPendingPenalty,
      pendingWildCardId: null,
      lastActionDescription:
          '${currentPlayer.name} played ${card.color.displayName} ${card.label}',
    );

    return _state;
  }

  /// Draws card(s) for the current player.
  /// If [pendingDrawPenalty] is active, the player absorbs all stacked penalties and passes turn.
  GameState drawCard({required String playerId}) {
    final currentPlayer = _state.currentTurnPlayer;
    if (currentPlayer == null || currentPlayer.id != playerId) {
      throw StateError('It is not player $playerId\'s turn');
    }

    final updatedPlayers = List<Player>.from(_state.players);

    if (_state.pendingDrawPenalty > 0) {
      // Must absorb the stacked penalty
      final count = _state.pendingDrawPenalty;
      final drawnCards = _deckManager.draw(
        count: count,
        drawPile: _state.drawPile,
        discardPile: _state.discardPile,
      );

      updatedPlayers[_state.currentTurnIndex] = currentPlayer.copyWith(
        hand: [...currentPlayer.hand, ...drawnCards],
        hasCalledUno: false,
      );

      final nextTurn = _getNextActiveTurnIndex(
          _state.currentTurnIndex, _state.playDirection, updatedPlayers,
          steps: 1);

      _state = _state.copyWith(
        players: updatedPlayers,
        pendingDrawPenalty: 0,
        currentTurnIndex: nextTurn,
        lastActionDescription:
            '${currentPlayer.name} absorbed penalty of $count cards',
      );
      return _state;
    }

    // If drawUntilMatch is enabled: draw ONE card, turn stays with current player so they keep drawing or play
    if (_state.rules.drawUntilMatch) {
      final drawnCards = _deckManager.draw(
        count: 1,
        drawPile: _state.drawPile,
        discardPile: _state.discardPile,
      );

      final newHand = [...currentPlayer.hand, ...drawnCards];
      final updatedPlayer = currentPlayer.copyWith(
        hand: newHand,
        hasCalledUno: false,
      );
      updatedPlayers[_state.currentTurnIndex] = updatedPlayer;

      final playableCardFound = newHand.any((c) => _ruleValidator.canPlayCard(
            cardToPlay: c,
            topCard: _state.topDiscardCard,
            activeColor: _state.activeColor,
            pendingDrawPenalty: 0,
            rules: _state.rules,
          ));

      _state = _state.copyWith(
        players: updatedPlayers,
        lastActionDescription: playableCardFound
            ? '${currentPlayer.name} drew a matching card! Playable now.'
            : '${currentPlayer.name} drew a card. Keep drawing until match!',
      );

      return _state;
    }

    // Standard draw: 1 card
    final drawnCards = _deckManager.draw(
      count: 1,
      drawPile: _state.drawPile,
      discardPile: _state.discardPile,
    );

    updatedPlayers[_state.currentTurnIndex] = currentPlayer.copyWith(
      hand: [...currentPlayer.hand, ...drawnCards],
      hasCalledUno: false,
    );

    final nextTurn = _getNextActiveTurnIndex(
        _state.currentTurnIndex, _state.playDirection, updatedPlayers,
        steps: 1);

    _state = _state.copyWith(
      players: updatedPlayers,
      currentTurnIndex: nextTurn,
      lastActionDescription: '${currentPlayer.name} drew a card and passed',
    );

    return _state;
  }

  /// Checks if [player] has any legally playable card in hand given current game state.
  bool hasPlayableCard(Player player) {
    return player.hand.any((card) => _ruleValidator.canPlayCard(
      cardToPlay: card,
      topCard: _state.topDiscardCard,
      activeColor: _state.activeColor,
      pendingDrawPenalty: _state.pendingDrawPenalty,
      rules: _state.rules,
    ));
  }

  /// Allows a player down to exactly 1 card to declare "UNO!"
  GameState callUno({required String playerId}) {
    final playerIndex = _state.players.indexWhere((p) => p.id == playerId);
    if (playerIndex == -1) return _state;

    final player = _state.players[playerIndex];
    if (player.hand.length == 1) {
      final updatedPlayers = List<Player>.from(_state.players);
      updatedPlayers[playerIndex] = player.copyWith(hasCalledUno: true);

      _state = _state.copyWith(
        players: updatedPlayers,
        lastActionDescription: '🔔 ${player.name} CALLED UNO!',
      );
    }
    return _state;
  }

  /// Catches an opponent who has 1 card left and failed to call UNO!
  /// Penalty: Target player must draw 2 cards.
  GameState catchUno({
    required String challengerId,
    required String targetPlayerId,
  }) {
    return applyUnoPenalty(targetPlayerId: targetPlayerId);
  }

  /// Applies a 2-card penalty if [targetPlayerId] has 1 card and failed to call UNO.
  GameState applyUnoPenalty({required String targetPlayerId}) {
    final targetIndex =
        _state.players.indexWhere((p) => p.id == targetPlayerId);
    if (targetIndex == -1) return _state;

    final target = _state.players[targetIndex];
    if (target.hand.length == 1 && !target.hasCalledUno) {
      final drawnCards = _deckManager.draw(
        count: 2,
        drawPile: _state.drawPile,
        discardPile: _state.discardPile,
      );

      final updatedPlayers = List<Player>.from(_state.players);
      updatedPlayers[targetIndex] = target.copyWith(
        hand: [...target.hand, ...drawnCards],
        hasCalledUno: false,
      );

      _state = _state.copyWith(
        players: updatedPlayers,
        lastActionDescription:
            '⚠️ PENALTY: ${target.name} forgot to call UNO! (+2 cards)',
      );
    }
    return _state;
  }

  /// Computes next active player turn index handling wrapping, direction, and skipping finished players.
  int _getNextActiveTurnIndex(int current, int direction, List<Player> players,
      {int steps = 1}) {
    if (players.isEmpty) return 0;
    int next = current;
    int foundSteps = 0;
    for (int i = 0; i < players.length * 2; i++) {
      next = (next + direction) % players.length;
      if (next < 0) next += players.length;
      if (players[next].finishRank == null) {
        foundSteps++;
        if (foundSteps == steps) {
          return next;
        }
      }
    }
    return next;
  }

  /// Concludes a round when a player empties their hand and tallies points.
  GameState _handleRoundWin({
    required Player winner,
    required List<Player> players,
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
    final isGameOver = _state.rules.targetScore == 0 ||
        (_state.rules.targetScore > 0 &&
            newTotalScore >= _state.rules.targetScore);

    final updatedPlayers = players.map((p) {
      if (p.id == winner.id) {
        return p.copyWith(score: newTotalScore);
      }
      return p;
    }).toList();

    // Ensure all players have a finishRank for the leaderboard
    final rankedCount = updatedPlayers.where((p) => p.finishRank != null).length;
    int nextRank = rankedCount + 1;
    final remainingUnranked = updatedPlayers.where((p) => p.finishRank == null).toList()
      ..sort((a, b) {
        final cardCmp = a.hand.length.compareTo(b.hand.length);
        if (cardCmp != 0) return cardCmp;
        final aScore = a.hand.fold<int>(0, (sum, c) => sum + c.scoreValue);
        final bScore = b.hand.fold<int>(0, (sum, c) => sum + c.scoreValue);
        return aScore.compareTo(bScore);
      });

    for (final unranked in remainingUnranked) {
      final idx = updatedPlayers.indexWhere((p) => p.id == unranked.id);
      if (idx != -1) {
        updatedPlayers[idx] = updatedPlayers[idx].copyWith(finishRank: nextRank++);
      }
    }

    _state = _state.copyWith(
      status: isGameOver ? GameStatus.gameOver : GameStatus.roundOver,
      players: updatedPlayers,
      winnerId: winner.id,
      lastActionDescription:
          '${winner.name} won the round with $roundPoints points!',
    );

    return _state;
  }
}
