import '../models/card_color.dart';
import '../models/card_type.dart';
import '../models/game_rules.dart';
import '../models/uno_card.dart';

class RuleValidator {
  const RuleValidator();

  /// Determines whether [cardToPlay] can be legally placed on top of [topCard].
  bool canPlayCard({
    required UnoCard cardToPlay,
    required UnoCard? topCard,
    required CardColor activeColor,
    required int pendingDrawPenalty,
    required GameRules rules,
  }) {
    if (topCard == null) {
      return true; // First card played on an empty discard pile
    }

    // Stacking penalty in effect (+2 or +4)
    if (pendingDrawPenalty > 0) {
      if (!rules.allowStacking) {
        return false; // Stacking disabled: must draw penalty cards
      }

      // Can stack +2 on +2
      if (topCard.type == CardType.drawTwo &&
          cardToPlay.type == CardType.drawTwo) {
        return true;
      }

      // Can stack +4 on +4
      if (topCard.type == CardType.wildDrawFour &&
          cardToPlay.type == CardType.wildDrawFour) {
        return true;
      }

      return false;
    }

    // Wild cards are playable anytime
    if (cardToPlay.type.isWildCard) {
      return true;
    }

    // Color match (matches active color declared or on table)
    if (cardToPlay.color == activeColor) {
      return true;
    }

    // Action symbol match (e.g. Skip on Skip, Reverse on Reverse)
    if (cardToPlay.type.isActionCard && cardToPlay.type == topCard.type) {
      return true;
    }

    // Number value match (e.g. 7 on 7)
    if (cardToPlay.type == CardType.number &&
        topCard.type == CardType.number &&
        cardToPlay.numberValue == topCard.numberValue) {
      return true;
    }

    return false;
  }

  /// Verifies if a card qualifies for the Jump-In house rule (identical card out of turn).
  bool isValidJumpIn({
    required UnoCard cardToPlay,
    required UnoCard? topCard,
  }) {
    if (topCard == null) return false;
    if (cardToPlay.color != topCard.color) return false;
    if (cardToPlay.type != topCard.type) return false;
    if (cardToPlay.type == CardType.number) {
      return cardToPlay.numberValue == topCard.numberValue;
    }
    return true;
  }

  /// Checks if playing a Wild Draw Four is strictly legal under official Mattel rules
  /// (i.e. the player does NOT possess any card matching the active color in hand).
  bool isWild4Legal({
    required List<UnoCard> playerHand,
    required CardColor activeColor,
  }) {
    // If the player holds any card matching the active color (excluding the +4 itself),
    // the +4 play is technically a bluff/illegal under official tournament rules.
    return !playerHand.any((card) =>
        card.type != CardType.wildDrawFour && card.color == activeColor);
  }
}
