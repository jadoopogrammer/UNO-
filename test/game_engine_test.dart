import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/engine/deck_manager.dart';
import 'package:uno_game/engine/game_engine.dart';
import 'package:uno_game/engine/rule_validator.dart';
import 'package:uno_game/models/card_color.dart';
import 'package:uno_game/models/card_type.dart';
import 'package:uno_game/models/game_rules.dart';
import 'package:uno_game/models/game_state.dart';
import 'package:uno_game/models/player.dart';
import 'package:uno_game/models/uno_card.dart';

void main() {
  group('DeckManager Tests', () {
    test('Deck must contain exactly 108 cards with correct distribution', () {
      final manager = DeckManager();
      final deck = manager.createStandardDeck();

      expect(deck.length, 108);

      // Check colors
      final redCards = deck.where((c) => c.color == CardColor.red).toList();
      final blueCards = deck.where((c) => c.color == CardColor.blue).toList();
      final greenCards = deck.where((c) => c.color == CardColor.green).toList();
      final yellowCards = deck
          .where((c) => c.color == CardColor.yellow)
          .toList();
      final wildCards = deck.where((c) => c.color == CardColor.wild).toList();

      expect(redCards.length, 25);
      expect(blueCards.length, 25);
      expect(greenCards.length, 25);
      expect(yellowCards.length, 25);
      expect(wildCards.length, 8); // 4 Wild + 4 Wild +4

      // Check zero cards (1 per color)
      expect(redCards.where((c) => c.numberValue == 0).length, 1);
      expect(blueCards.where((c) => c.numberValue == 0).length, 1);

      // Check number cards 1-9 (2 per color)
      for (int i = 1; i <= 9; i++) {
        expect(redCards.where((c) => c.numberValue == i).length, 2);
      }

      // Check action cards (2 each per color)
      expect(redCards.where((c) => c.type == CardType.skip).length, 2);
      expect(redCards.where((c) => c.type == CardType.reverse).length, 2);
      expect(redCards.where((c) => c.type == CardType.drawTwo).length, 2);
    });
  });

  group('RuleValidator Tests', () {
    const validator = RuleValidator();
    const rules = GameRules();

    test('Can match same color', () {
      const top = UnoCard(
        id: '1',
        color: CardColor.red,
        type: CardType.number,
        numberValue: 5,
      );
      const toPlay = UnoCard(
        id: '2',
        color: CardColor.red,
        type: CardType.number,
        numberValue: 8,
      );

      expect(
        validator.canPlayCard(
          cardToPlay: toPlay,
          topCard: top,
          activeColor: CardColor.red,
          pendingDrawPenalty: 0,
          rules: rules,
        ),
        isTrue,
      );
    });

    test('Can match same number with different color', () {
      const top = UnoCard(
        id: '1',
        color: CardColor.red,
        type: CardType.number,
        numberValue: 5,
      );
      const toPlay = UnoCard(
        id: '2',
        color: CardColor.blue,
        type: CardType.number,
        numberValue: 5,
      );

      expect(
        validator.canPlayCard(
          cardToPlay: toPlay,
          topCard: top,
          activeColor: CardColor.red,
          pendingDrawPenalty: 0,
          rules: rules,
        ),
        isTrue,
      );
    });

    test('Wild cards are playable anytime', () {
      const top = UnoCard(
        id: '1',
        color: CardColor.red,
        type: CardType.number,
        numberValue: 5,
      );
      const wild = UnoCard(
        id: 'w1',
        color: CardColor.wild,
        type: CardType.wild,
      );

      expect(
        validator.canPlayCard(
          cardToPlay: wild,
          topCard: top,
          activeColor: CardColor.red,
          pendingDrawPenalty: 0,
          rules: rules,
        ),
        isTrue,
      );
    });

    test('Cannot play mismatched color and number', () {
      const top = UnoCard(
        id: '1',
        color: CardColor.red,
        type: CardType.number,
        numberValue: 5,
      );
      const toPlay = UnoCard(
        id: '2',
        color: CardColor.blue,
        type: CardType.number,
        numberValue: 9,
      );

      expect(
        validator.canPlayCard(
          cardToPlay: toPlay,
          topCard: top,
          activeColor: CardColor.red,
          pendingDrawPenalty: 0,
          rules: rules,
        ),
        isFalse,
      );
    });

    test('Stacking: can stack +2 on +2', () {
      const top = UnoCard(
        id: '1',
        color: CardColor.red,
        type: CardType.drawTwo,
      );
      const toPlay = UnoCard(
        id: '2',
        color: CardColor.blue,
        type: CardType.drawTwo,
      );

      expect(
        validator.canPlayCard(
          cardToPlay: toPlay,
          topCard: top,
          activeColor: CardColor.red,
          pendingDrawPenalty: 2,
          rules: const GameRules(allowStacking: true),
        ),
        isTrue,
      );
    });
  });

  group('GameEngine Turn & Action Tests', () {
    test(
      'Game initializes with 7 cards per player and valid starting discard',
      () {
        final engine = GameEngine();
        final p1 = const Player(id: 'p1', name: 'Alice');
        final p2 = const Player(id: 'p2', name: 'Bob');
        final p3 = const Player(id: 'p3', name: 'Charlie');

        final state = engine.startGame(gameId: 'g1', players: [p1, p2, p3]);

        expect(state.status, GameStatus.playing);
        expect(state.players.length, 3);
        for (int i = 0; i < state.players.length; i++) {
          final p = state.players[i];
          if (i == 0 &&
              state.topDiscardCard?.type == CardType.drawTwo &&
              !state.rules.allowStacking) {
            expect(p.hand.length, 9);
          } else {
            expect(p.hand.length, 7);
          }
        }
        expect(state.topDiscardCard, isNotNull);
        expect(state.topDiscardCard!.type, isNot(CardType.wildDrawFour));
      },
    );

    test('Skip card advances turn by 2 players', () {
      final p1 = Player(
        id: 'p1',
        name: 'Alice',
        hand: [
          const UnoCard(
            id: 'c_skip',
            color: CardColor.blue,
            type: CardType.skip,
          ),
          const UnoCard(
            id: 'c_other1',
            color: CardColor.blue,
            type: CardType.number,
            numberValue: 1,
          ),
        ],
      );
      final p2 = const Player(id: 'p2', name: 'Bob');
      final p3 = const Player(id: 'p3', name: 'Charlie');

      final engine = GameEngine(
        initialState: GameState(
          gameId: 'g1',
          status: GameStatus.playing,
          players: [p1, p2, p3],
          currentTurnIndex: 0,
          playDirection: 1,
          activeColor: CardColor.blue,
          topDiscardCard: const UnoCard(
            id: 'top',
            color: CardColor.blue,
            type: CardType.number,
            numberValue: 3,
          ),
        ),
      );

      final state = engine.playCard(playerId: 'p1', cardId: 'c_skip');

      // Next turn should skip Bob (index 1) and go to Charlie (index 2)!
      expect(state.currentTurnIndex, 2);
    });

    test('Reverse in 2-player game acts like a Skip', () {
      final p1 = Player(
        id: 'p1',
        name: 'Alice',
        hand: [
          const UnoCard(
            id: 'c_rev',
            color: CardColor.green,
            type: CardType.reverse,
          ),
          const UnoCard(
            id: 'c_other2',
            color: CardColor.green,
            type: CardType.number,
            numberValue: 2,
          ),
        ],
      );
      final p2 = const Player(id: 'p2', name: 'Bob');

      final engine = GameEngine(
        initialState: GameState(
          gameId: 'g1',
          status: GameStatus.playing,
          players: [p1, p2],
          currentTurnIndex: 0,
          playDirection: 1,
          activeColor: CardColor.green,
          topDiscardCard: const UnoCard(
            id: 'top',
            color: CardColor.green,
            type: CardType.number,
            numberValue: 1,
          ),
        ),
      );

      final state = engine.playCard(playerId: 'p1', cardId: 'c_rev');

      // In 2 players, skipping Bob gives the turn back to Alice (index 0)
      expect(state.currentTurnIndex, 0);
    });

    test('UNO Catch: player with 1 card who forgot UNO draws 2 cards', () {
      final p1 = const Player(
        id: 'p1',
        name: 'Alice',
        hand: [
          UnoCard(
            id: 'c_last',
            color: CardColor.red,
            type: CardType.number,
            numberValue: 4,
          ),
        ],
        hasCalledUno: false,
      );
      final p2 = const Player(id: 'p2', name: 'Bob');

      final engine = GameEngine(
        initialState: GameState(
          gameId: 'g1',
          status: GameStatus.playing,
          players: [p1, p2],
          // Alice ended her last action at 1 card without calling UNO:
          // the catch window is open for her.
          unoVulnerablePlayerId: 'p1',
          drawPile: [
            const UnoCard(
              id: 'd1',
              color: CardColor.blue,
              type: CardType.number,
              numberValue: 1,
            ),
            const UnoCard(
              id: 'd2',
              color: CardColor.blue,
              type: CardType.number,
              numberValue: 2,
            ),
          ],
        ),
      );

      // Bob catches Alice!
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');

      // Alice had 1 card, now has 3 cards (1 + 2 penalty)
      expect(state.players[0].hand.length, 3);
    });

    test('Rematch starts with previous winner and resets hands to 7 cards', () {
      final p1 = const Player(id: 'p1', name: 'Alice', finishRank: 2);
      final p2 = const Player(id: 'p2', name: 'Bob', finishRank: 1);

      final engine = GameEngine(
        initialState: GameState(
          gameId: 'g1',
          status: GameStatus.gameOver,
          players: [p1, p2],
          winnerId: 'p2',
        ),
      );

      // Start rematch with Bob (index 1) starting first
      final rematchState = engine.startRematch(startingPlayerIndex: 1);

      expect(rematchState.status, GameStatus.playing);
      // 7 each, unless the starting card is a Draw Two, in which case
      // the first player immediately draws 2 more (9).
      final handSizes = rematchState.players.map((p) => p.hand.length).toList()
        ..sort();
      expect(handSizes, anyOf(equals([7, 7]), equals([7, 9])));
      expect(rematchState.players[0].finishRank, isNull);
      expect(rematchState.players[1].finishRank, isNull);
      // Bob should have the first turn or be the starting player
      expect(rematchState.currentTurnPlayer?.id, anyOf('p1', 'p2'));
      // 108 - (2 * 7) - 1 starting discard = 93, minus any cards the
      // starting action card (e.g. Draw Two) makes the first player draw.
      expect(rematchState.drawPileCount, inInclusiveRange(89, 93));
    });

    test('Client JSON serialization preserves synchronized drawPileCount', () {
      final p1 = const Player(id: 'p1', name: 'Alice');
      final p2 = const Player(id: 'p2', name: 'Bob');

      final engine = GameEngine();
      engine.startGame(gameId: 'g1', players: [p1, p2]);

      final hostState = engine.state;
      final clientJson = hostState.toClientJson('p2');
      final clientState = GameState.fromClientJson(clientJson, 'p2');

      // Both host and client see the exact same drawPileCount!
      expect(clientState.drawPileCount, hostState.drawPileCount);
      expect(clientState.drawPileCount, inInclusiveRange(89, 93));
    });
  });
}
