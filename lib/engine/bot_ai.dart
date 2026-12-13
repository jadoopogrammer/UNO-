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

  const BotDecision.play(this.cardToPlay, {this.chosenWildColor})
      : shouldDraw = false;

  const BotDecision.draw()
      : cardToPlay = null,
        chosenWildColor = null,
        shouldDraw = true;
}

class BotAi {
  final RuleValidator _ruleValidator;
  final Random _random;

  BotAi({RuleValidator? ruleValidator, int? seed})
      : _ruleValidator = ruleValidator ?? const RuleValidator(),
        _random = seed != null ? Random(seed) : Random();

  /// Analyzes the bot's hand and returns the best strategic move.
  BotDecision makeMove({
    required List<UnoCard> botHand,
    required UnoCard? topDiscardCard,
    required CardColor activeColor,
    required int pendingDrawPenalty,
    required GameRules rules,
  }) {
    // 1. Filter playable cards
    final playableCards = botHand.where((card) {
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

    final actionCards =
        playableCards.where((c) => c.type.isActionCard).toList();
    final numberCards =
        playableCards.where((c) => c.type == CardType.number).toList();
    final wildCards =
        playableCards.where((c) => c.type.isWildCard).toList();

    if (pendingDrawPenalty > 0 && actionCards.isNotEmpty) {
      // Must counter stack!
      selectedCard = actionCards.first;
    } else if (actionCards.isNotEmpty) {
      selectedCard = actionCards[_random.nextInt(actionCards.length)];
    } else if (numberCards.isNotEmpty) {
      // Pick highest number value
      numberCards.sort((a, b) =>
          (b.numberValue ?? 0).compareTo(a.numberValue ?? 0));
      selectedCard = numberCards.first;
    } else {
      selectedCard = wildCards.first;
    }

    // 4. If playing Wild, intelligently choose the bot's most frequent color
    CardColor? chosenWildColor;
    if (selectedCard.type.isWildCard) {
      chosenWildColor = _chooseBestWildColor(botHand);
    }

    return BotDecision.play(selectedCard, chosenWildColor: chosenWildColor);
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
