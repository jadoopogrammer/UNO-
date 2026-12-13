import 'dart:math';

import '../models/card_color.dart';
import '../models/card_type.dart';
import '../models/game_rules.dart';
import '../models/uno_card.dart';
import 'rule_validator.dart';

class BotDecision {
  final UnoCard? cardToPlay;
  final CardColor? chosenWildColor;
  final bool shouldDraw;

  /// Pass instead of playing: only after drawing a playable card the bot
  /// chooses not to play (see GameEngine.passTurn).
  final bool shouldPass;

  /// Second card of a Double Play pair. When non-null the caller must
  /// call GameEngine.playDouble with [cardToPlay] as cardId1 and this
  /// card as cardId2; playing only [cardToPlay] is also legal but wastes
  /// the pair.
  final UnoCard? secondCardToPlay;

  bool get isDoublePlay => secondCardToPlay != null;

  const BotDecision.play(this.cardToPlay, {this.chosenWildColor})
    : shouldDraw = false,
      shouldPass = false,
      secondCardToPlay = null;

  const BotDecision.doublePlay(UnoCard firstCard, UnoCard secondCard)
    : cardToPlay = firstCard,
      secondCardToPlay = secondCard,
      chosenWildColor = null,
      shouldDraw = false,
      shouldPass = false;

  const BotDecision.draw()
    : cardToPlay = null,
      chosenWildColor = null,
      shouldDraw = true,
      shouldPass = false,
      secondCardToPlay = null;

  const BotDecision.pass()
    : cardToPlay = null,
      chosenWildColor = null,
      shouldDraw = false,
      shouldPass = true,
      secondCardToPlay = null;
}

class BotAi {
  final RuleValidator _ruleValidator;
  final Random _random;

  BotAi({RuleValidator? ruleValidator, int? seed})
    : _ruleValidator = ruleValidator ?? const RuleValidator(),
      _random = seed != null ? Random(seed) : Random();

  /// Analyzes the bot's hand and returns the best strategic move.
  ///
  /// When [drawnCardId] is non-null the bot just drew that playable card
  /// in a standard draw: it may play only that card or pass, so the
  /// decision is restricted to it (drawing again would be illegal).
  /// Callers must pass `state.drawnCardId` and handle
  /// [BotDecision.shouldPass] via GameEngine.passTurn. With Blind Mystery
  /// Draw, pass `state.drawnCardMustPlay` as [drawnCardMustPlay]: the
  /// drawn wild must be played, so the bot never passes. Pass
  /// `state.colorLockColor` as [colorLockColor] while a Monopoly lock is
  /// active so wild choices use the forced color. UNO must be called by
  /// the caller AFTER playing down to 1 card, not before.
  ///
  /// With Double Play enabled the bot plays a matching number pair when
  /// one is available (see [BotDecision.secondCardToPlay]). A Wild Draw
  /// Four that the engine would reject for legality (official challenge
  /// off, Pure Wild off, bot holds the active color) is never chosen.
  BotDecision makeMove({
    required List<UnoCard> botHand,
    required UnoCard? topDiscardCard,
    required CardColor activeColor,
    required int pendingDrawPenalty,
    required GameRules rules,
    String? drawnCardId,
    bool drawnCardMustPlay = false,
    CardColor? colorLockColor,
  }) {
    if (drawnCardId != null) {
      for (final card in botHand) {
        if (card.id == drawnCardId) {
          if (!drawnCardMustPlay) {
            final playable = _ruleValidator.canPlayCard(
              cardToPlay: card,
              topCard: topDiscardCard,
              activeColor: activeColor,
              pendingDrawPenalty: pendingDrawPenalty,
              rules: rules,
            );
            if (!playable ||
                _isIllegalWildFour(card, botHand, activeColor, rules)) {
              return const BotDecision.pass();
            }
          }
          return BotDecision.play(
            card,
            chosenWildColor: card.type.isWildCard
                ? (colorLockColor ?? _chooseBestWildColor(botHand))
                : null,
          );
        }
      }
      return drawnCardMustPlay
          ? const BotDecision.draw()
          : const BotDecision.pass();
    }

    // Double Play: dumping two cards at once beats a single play.
    if (rules.doublePlay && pendingDrawPenalty == 0) {
      final pair = findDoublePair(
        botHand: botHand,
        topDiscardCard: topDiscardCard,
        activeColor: activeColor,
        rules: rules,
      );
      if (pair != null) {
        return BotDecision.doublePlay(pair.first, pair.second);
      }
    }

    // 1. Filter playable cards
    final playableCards = botHand.where((card) {
      if (_isIllegalWildFour(card, botHand, activeColor, rules)) {
        return false;
      }
      return _ruleValidator.canPlayCard(
        cardToPlay: card,
        topCard: topDiscardCard,
        activeColor: activeColor,
        pendingDrawPenalty: pendingDrawPenalty,
        rules: rules,
      );
    }).toList();

    // 2. If no playable cards, must draw
    if (playableCards.isEmpty) {
      return const BotDecision.draw();
    }

    // 3. Strategic Card Selection Priority:
    // A. Action cards (+2, Skip, Reverse) to attack opponents
    // B. High-value number cards to dump points
    // C. Save Wild cards for emergencies unless only choice
    UnoCard selectedCard;

    final actionCards = playableCards
        .where((c) => c.type.isActionCard)
        .toList();
    final numberCards = playableCards
        .where((c) => c.type == CardType.number)
        .toList();
    final wildCards = playableCards.where((c) => c.type.isWildCard).toList();

    if (pendingDrawPenalty > 0 && actionCards.isNotEmpty) {
      // Must counter stack!
      selectedCard = actionCards.first;
    } else if (actionCards.isNotEmpty) {
      selectedCard = actionCards[_random.nextInt(actionCards.length)];
    } else if (numberCards.isNotEmpty) {
      // Pick highest number value
      numberCards.sort(
        (a, b) => (b.numberValue ?? 0).compareTo(a.numberValue ?? 0),
      );
      selectedCard = numberCards.first;
    } else {
      selectedCard = wildCards.first;
    }

    // 4. If playing Wild, intelligently choose the bot's most frequent
    // color (or the Monopoly-locked color, which the engine forces).
    CardColor? chosenWildColor;
    if (selectedCard.type.isWildCard) {
      chosenWildColor = colorLockColor ?? _chooseBestWildColor(botHand);
    }

    return BotDecision.play(selectedCard, chosenWildColor: chosenWildColor);
  }

  /// Finds a Double Play pair: a playable number card plus another card
  /// with the same number (any color). Prefers a pair that empties the
  /// hand, then the highest number. Avoids a pair of 0s when the 7-0 rule
  /// is on and the pair would not empty the hand, because shifting hands
  /// away is usually bad for a bot that just dumped two cards.
  ({UnoCard first, UnoCard second})? findDoublePair({
    required List<UnoCard> botHand,
    required UnoCard? topDiscardCard,
    required CardColor activeColor,
    required GameRules rules,
  }) {
    ({UnoCard first, UnoCard second})? best;
    for (final first in botHand) {
      if (first.type != CardType.number) continue;
      if (!_ruleValidator.canPlayCard(
        cardToPlay: first,
        topCard: topDiscardCard,
        activeColor: activeColor,
        pendingDrawPenalty: 0,
        rules: rules,
      )) {
        continue;
      }
      for (final second in botHand) {
        if (second.id == first.id) continue;
        if (second.type != CardType.number) continue;
        if (second.numberValue != first.numberValue) continue;
        if (first.numberValue == 0 && rules.allow7_0 && botHand.length > 2) {
          continue;
        }
        if (best == null ||
            (first.numberValue ?? 0) > (best.first.numberValue ?? 0)) {
          best = (first: first, second: second);
        }
      }
    }
    return best;
  }

  /// Jump-In candidate: an exactly identical non-wild card the bot could
  /// play out of turn, or null. The caller must still check the engine's
  /// other Jump-In conditions (no reaction/penalty/drawn grant pending,
  /// bot is not the current player); GameEngine.jumpIn re-validates.
  UnoCard? jumpInCandidate({
    required List<UnoCard> botHand,
    required UnoCard? topDiscardCard,
    required GameRules rules,
  }) {
    if (!rules.allowJumpIn) return null;
    for (final card in botHand) {
      if (_ruleValidator.isValidJumpIn(
        cardToPlay: card,
        topCard: topDiscardCard,
      )) {
        return card;
      }
    }
    return null;
  }

  /// Skip card the bot would use to bounce a Skip, or null to decline.
  /// Bots always bounce when they can: being skipped is strictly worse.
  UnoCard? skipBounceCard(List<UnoCard> botHand) {
    for (final card in botHand) {
      if (card.type == CardType.skip) return card;
    }
    return null;
  }

  /// Reverse card the bot would use to deflect a draw penalty, or null
  /// to decline. Bots always deflect when they can.
  UnoCard? reverseDeflectionCard(List<UnoCard> botHand) {
    for (final card in botHand) {
      if (card.type == CardType.reverse) return card;
    }
    return null;
  }

  /// Whether the bot challenges a Wild Draw Four. Heuristic: challenge a
  /// source who is down to their last card (desperate bluff to win) or
  /// holding many cards (likely to hold the active color), and gamble
  /// when accepting would trigger Mercy elimination. Otherwise accept.
  /// Callers may override with their own policy.
  bool shouldChallengeWildFour({
    required int botHandSize,
    required int sourceHandSize,
    bool mercyRule = false,
  }) {
    if (mercyRule && botHandSize + 4 >= 15) return true;
    if (sourceHandSize <= 1) return true;
    if (sourceHandSize >= 6) return true;
    return false;
  }

  /// True when the engine would reject this +4 for legality: official
  /// challenge off, Pure Wild off, and the bot holds the active color.
  bool _isIllegalWildFour(
    UnoCard card,
    List<UnoCard> hand,
    CardColor activeColor,
    GameRules rules,
  ) {
    return card.type == CardType.wildDrawFour &&
        !rules.pureWildFour &&
        !rules.officialChallengeRule &&
        !_ruleValidator.isWild4Legal(
          playerHand: hand,
          activeColor: activeColor,
        );
  }

  /// Calculates which color the bot holds the most of
  CardColor _chooseBestWildColor(List<UnoCard> hand) {
    final colorCounts = <CardColor, int>{
      CardColor.red: 0,
      CardColor.blue: 0,
      CardColor.green: 0,
      CardColor.yellow: 0,
    };

    for (final card in hand) {
      if (card.color.isPlayableColor) {
        colorCounts[card.color] = (colorCounts[card.color] ?? 0) + 1;
      }
    }

    // Return color with highest count
    CardColor best = CardColor.red;
    int maxCount = -1;
    colorCounts.forEach((color, count) {
      if (count > maxCount) {
        maxCount = count;
        best = color;
      }
    });

    return best;
  }
}
