import 'dart:math';

import '../models/card_color.dart';
import '../models/card_type.dart';
import '../models/uno_card.dart';

class DeckManager {
  final Random _random;

  DeckManager({int? seed}) : _random = seed != null ? Random(seed) : Random();

  /// Generates the standard 108-card UNO deck.
  List<UnoCard> createStandardDeck() {
    final List<UnoCard> deck = [];
    int idCounter = 1;

    final standardColors = [
      CardColor.red,
      CardColor.blue,
      CardColor.green,
      CardColor.yellow,
    ];

    for (final color in standardColors) {
      // One '0' card per color
      deck.add(
        UnoCard(
          id: 'c_${idCounter++}',
          color: color,
          type: CardType.number,
          numberValue: 0,
        ),
      );

      // Two '1' through '9' cards per color
      for (int i = 1; i <= 9; i++) {
        deck.add(
          UnoCard(
            id: 'c_${idCounter++}',
            color: color,
            type: CardType.number,
            numberValue: i,
          ),
        );
        deck.add(
          UnoCard(
            id: 'c_${idCounter++}',
            color: color,
            type: CardType.number,
            numberValue: i,
          ),
        );
      }

      // Two of each action card per color (Skip, Reverse, Draw Two)
      for (int i = 0; i < 2; i++) {
        deck.add(
          UnoCard(id: 'c_${idCounter++}', color: color, type: CardType.skip),
        );
        deck.add(
          UnoCard(id: 'c_${idCounter++}', color: color, type: CardType.reverse),
        );
        deck.add(
          UnoCard(id: 'c_${idCounter++}', color: color, type: CardType.drawTwo),
        );
      }
    }

    // Four Wild cards
    for (int i = 0; i < 4; i++) {
      deck.add(
        UnoCard(
          id: 'c_${idCounter++}',
          color: CardColor.wild,
          type: CardType.wild,
        ),
      );
    }

    // Four Wild Draw Four cards
    for (int i = 0; i < 4; i++) {
      deck.add(
        UnoCard(
          id: 'c_${idCounter++}',
          color: CardColor.wild,
          type: CardType.wildDrawFour,
        ),
      );
    }

    assert(
      deck.length == 108,
      'Standard UNO deck must contain exactly 108 cards',
    );
    return deck;
  }

  /// Shuffles a deck in-place using Fisher-Yates algorithm.
  void shuffle(List<UnoCard> cards) {
    for (int i = cards.length - 1; i > 0; i--) {
      int j = _random.nextInt(i + 1);
      final temp = cards[i];
      cards[i] = cards[j];
      cards[j] = temp;
    }
  }

  /// Draws [count] cards from the draw pile. If draw pile runs out,
  /// reshuffles the discard pile (excluding the top card).
  List<UnoCard> draw({
    required int count,
    required List<UnoCard> drawPile,
    required List<UnoCard> discardPile,
  }) {
    final List<UnoCard> drawnCards = [];

    for (int i = 0; i < count; i++) {
      if (drawPile.isEmpty) {
        // Reshuffle discard pile into draw pile if available
        if (discardPile.length > 1) {
          final topCard = discardPile.last;
          final reusableCards = discardPile.sublist(0, discardPile.length - 1);
          discardPile.clear();
          discardPile.add(topCard);

          shuffle(reusableCards);
          drawPile.addAll(reusableCards);
        } else {
          // No cards left to draw in the entire game
          break;
        }
      }

      if (drawPile.isNotEmpty) {
        drawnCards.add(drawPile.removeLast());
      }
    }

    return drawnCards;
  }
}
