import '../models/card_color.dart';
import '../models/card_type.dart';
import '../models/game_rules.dart';
import '../models/uno_card.dart';

class RuleValidator {
  const RuleValidator();

  /// Determines whether [cardToPlay] can be legally placed on top of [topCard].
  ///
  /// Pending-penalty (stacking) precedence:
  /// - Same-type stacking (+2 on +2, +4 on +4) requires
  ///   [GameRules.allowStacking].
  /// - Cross stacking (+2 on +4, +4 on +2) requires
  ///   [GameRules.superStack], and is allowed even when
  ///   [GameRules.allowStacking] is off. Super Stack alone does NOT enable
  ///   same-type stacking.
  /// - After a Reverse Deflection the top card is a Reverse while a penalty
  ///   is still pending; the penalty's original type is no longer visible
  ///   from the top card, so either penalty card may be stacked when
  ///   stacking or Super Stack is enabled (deflection loosens the
  ///   same-type restriction for that one response).
  ///
  /// Note: +4 legality (holding the active color) cannot be decided here
  /// because the player's hand is not an input; the engine enforces it
  /// where the rules require (see GameEngine.playCard and [isWild4Legal]).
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
      final isPenaltyCard =
          cardToPlay.type == CardType.drawTwo ||
          cardToPlay.type == CardType.wildDrawFour;
      if (!isPenaltyCard) {
        return false;
      }

      // Reverse Deflection left a Reverse on top with the penalty still
      // pending (see class doc): either penalty card may answer it.
      if (topCard.type == CardType.reverse && rules.reverseDeflection) {
        return rules.allowStacking || rules.superStack;
      }

      if (!rules.allowStacking && !rules.superStack) {
        return false; // Stacking disabled: must draw penalty cards
      }

      // Same-type stacking requires allowStacking.
      if (topCard.type == cardToPlay.type) {
        return rules.allowStacking;
      }

      // Cross stacking (+2 on +4 or +4 on +2) requires superStack.
      final topIsPenalty =
          topCard.type == CardType.drawTwo ||
          topCard.type == CardType.wildDrawFour;
      if (topIsPenalty) {
        return rules.superStack;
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

  /// Verifies if a card qualifies for the Jump-In house rule (identical card
  /// out of turn): exactly the same color and type, and the same number for
  /// number cards. Wild cards never qualify, even Wild on Wild.
  bool isValidJumpIn({required UnoCard cardToPlay, required UnoCard? topCard}) {
    if (topCard == null) return false;
    if (cardToPlay.type.isWildCard || topCard.type.isWildCard) return false;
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
    return !playerHand.any(
      (card) => card.type != CardType.wildDrawFour && card.color == activeColor,
    );
  }
}
