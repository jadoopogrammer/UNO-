import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/engine/bot_ai.dart';
import 'package:uno_game/engine/deck_manager.dart';
import 'package:uno_game/engine/game_engine.dart';
import 'package:uno_game/models/card_color.dart';
import 'package:uno_game/models/card_type.dart';
import 'package:uno_game/models/game_rules.dart';
import 'package:uno_game/models/game_state.dart';
import 'package:uno_game/models/player.dart';
import 'package:uno_game/models/uno_card.dart';

// Edge cases (Phase 3). Hand-built states, same style as the other engine
// tests. DeckManager.draw takes from the END of the draw pile, so the last
// element is drawn first.
//
// NOTE: "player disconnects during their turn" is intentionally NOT covered
// here — that is server-side behavior (GameServer auto-decline / turn
// handling on socket close), not engine behavior, and belongs in the server
// tests.

UnoCard num(String id, CardColor color, int value) =>
    UnoCard(id: id, color: color, type: CardType.number, numberValue: value);

UnoCard act(String id, CardColor color, CardType type) =>
    UnoCard(id: id, color: color, type: type);

UnoCard plus4(String id) =>
    UnoCard(id: id, color: CardColor.wild, type: CardType.wildDrawFour);

final topRed5 = num('top', CardColor.red, 5);

Player p(
  String id,
  String name,
  List<UnoCard> hand, {
  bool hasCalledUno = false,
  int? finishRank,
  bool isEliminated = false,
  int score = 0,
}) => Player(
  id: id,
  name: name,
  hand: hand,
  hasCalledUno: hasCalledUno,
  finishRank: finishRank,
  isEliminated: isEliminated,
  score: score,
);

/// Deterministic engine: red 5 on top, red active, p1 to move unless
/// [currentTurnIndex] says otherwise.
GameEngine makeEngine({
  required List<Player> players,
  List<UnoCard> drawPile = const [],
  List<UnoCard>? discardPile,
  UnoCard? topDiscardCard,
  GameRules rules = const GameRules(),
  int pendingDrawPenalty = 0,
  int currentTurnIndex = 0,
  GameStatus status = GameStatus.playing,
  String? pendingReactionType,
  String? pendingReactionPlayerId,
  String? pendingReactionSourceId,
  bool challengeBluff = false,
  CardColor? colorLockColor,
  int colorLockTurnsRemaining = 0,
  String? drawnCardId,
  String? unoVulnerablePlayerId,
  String? winnerId,
}) {
  final top = topDiscardCard ?? topRed5;
  return GameEngine(
    deckManager: DeckManager(seed: 42),
    initialState: GameState(
      gameId: 'edge',
      status: status,
      rules: rules,
      players: players,
      currentTurnIndex: currentTurnIndex,
      activeColor: CardColor.red,
      topDiscardCard: top,
      drawPile: List.of(drawPile),
      discardPile: discardPile ?? [top],
      pendingDrawPenalty: pendingDrawPenalty,
      pendingReactionType: pendingReactionType,
      pendingReactionPlayerId: pendingReactionPlayerId,
      pendingReactionSourceId: pendingReactionSourceId,
      challengeBluff: challengeBluff,
      colorLockColor: colorLockColor,
      colorLockTurnsRemaining: colorLockTurnsRemaining,
      drawnCardId: drawnCardId,
      unoVulnerablePlayerId: unoVulnerablePlayerId,
      winnerId: winnerId,
    ),
  );
}

void main() {
  group('Empty draw pile reshuffles the discard pile', () {
    test('standard draw reshuffles all but the top discard', () {
      final d1 = num('d1', CardColor.green, 1);
      final d2 = num('d2', CardColor.yellow, 2);
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [num('a1', CardColor.blue, 9)]),
          p('p2', 'Bob', [num('b1', CardColor.blue, 1)]),
        ],
        drawPile: const [],
        discardPile: [d1, d2, topRed5],
      );

      final state = engine.drawCard(playerId: 'p1');

      // Exactly one of the two reusable discards was drawn; the other is
      // the new draw pile and the top card stayed on the discard pile.
      expect(state.players[0].hand.length, 2);
      final drawnId = state.players[0].hand.last.id;
      expect(drawnId, anyOf('d1', 'd2'));
      expect(state.discardPile.map((c) => c.id), ['top']);
      expect(state.topDiscardCard?.id, 'top');
      expect(state.drawPile.length, 1);
      expect(state.drawPile.single.id, drawnId == 'd1' ? 'd2' : 'd1');
      // Neither reshuffled card is playable on red 5, so the turn passed.
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
    });

    test('penalty draw reshuffles mid-penalty when the pile runs out', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [num('a1', CardColor.blue, 9)]),
          p('p2', 'Bob', [num('b1', CardColor.blue, 1)]),
        ],
        // One card in the draw pile, four reusable discards: a 4-card
        // penalty needs the reshuffle to complete.
        drawPile: [num('x1', CardColor.green, 3)],
        discardPile: [
          num('d1', CardColor.green, 1),
          num('d2', CardColor.yellow, 2),
          num('d3', CardColor.blue, 3),
          num('d4', CardColor.green, 4),
          topRed5,
        ],
        pendingDrawPenalty: 4,
      );

      final state = engine.drawCard(playerId: 'p1');

      expect(state.players[0].hand.length, 1 + 4);
      expect(state.pendingDrawPenalty, 0);
      expect(state.discardPile.map((c) => c.id), ['top']);
      // 1 + 4 available, 4 drawn, 1 left over.
      expect(state.drawPile.length, 1);
      expect(state.currentTurnIndex, 1);
      // No card was duplicated or lost.
      final allIds = [
        ...state.players.expand((pl) => pl.hand.map((c) => c.id)),
        ...state.drawPile.map((c) => c.id),
        ...state.discardPile.map((c) => c.id),
      ];
      expect(allIds.toSet().length, allIds.length);
    });
  });

  group('One-card discard pile: nothing to reshuffle, no crash', () {
    test('DeckManager.draw returns empty and leaves both piles alone', () {
      final manager = DeckManager(seed: 1);
      final drawPile = <UnoCard>[];
      final discardPile = [topRed5];

      final drawn = manager.draw(
        count: 3,
        drawPile: drawPile,
        discardPile: discardPile,
      );

      expect(drawn, isEmpty);
      expect(drawPile, isEmpty);
      expect(discardPile.map((c) => c.id), ['top']);
    });

    test('standard draw with no cards anywhere just passes the turn', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [num('a1', CardColor.blue, 9)]),
          p('p2', 'Bob', [num('b1', CardColor.blue, 1)]),
        ],
        drawPile: const [],
        discardPile: [topRed5],
      );

      final state = engine.drawCard(playerId: 'p1');

      expect(state.players[0].hand.length, 1, reason: 'nothing to draw');
      expect(state.discardPile.map((c) => c.id), ['top']);
      expect(state.drawPile, isEmpty);
      expect(state.currentTurnIndex, 1);
      expect(state.status, GameStatus.playing);
    });

    test('penalty draw with no cards anywhere clears and passes', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [num('a1', CardColor.blue, 9)]),
          p('p2', 'Bob', [num('b1', CardColor.blue, 1)]),
        ],
        drawPile: const [],
        discardPile: [topRed5],
        pendingDrawPenalty: 2,
      );

      final state = engine.drawCard(playerId: 'p1');

      expect(state.players[0].hand.length, 1);
      expect(state.pendingDrawPenalty, 0);
      expect(state.currentTurnIndex, 1);
      expect(state.status, GameStatus.playing);
    });
  });

  group('Playing the same card twice is rejected', () {
    test('second playCard of an already-played card throws, state intact', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            num('red9', CardColor.red, 9),
            num('red8', CardColor.red, 8),
          ]),
          p('p2', 'Bob', [num('b1', CardColor.blue, 1)]),
        ],
        drawPile: [num('x1', CardColor.green, 3)],
      );

      final played = engine.playCard(playerId: 'p1', cardId: 'red9');
      expect(played.topDiscardCard?.id, 'red9');
      expect(played.currentTurnIndex, 1);

      // Same player again: no longer their turn.
      expect(
        () => engine.playCard(playerId: 'p1', cardId: 'red9'),
        throwsStateError,
      );
      // Current player naming Alice's played card: not in Bob's hand.
      expect(
        () => engine.playCard(playerId: 'p2', cardId: 'red9'),
        throwsArgumentError,
      );

      final state = engine.state;
      expect(state.topDiscardCard?.id, 'red9');
      expect(state.discardPile.map((c) => c.id), ['top', 'red9']);
      expect(state.players[0].hand.map((c) => c.id), ['red8']);
      expect(state.players[1].hand.map((c) => c.id), ['b1']);
      expect(state.currentTurnIndex, 1);
    });

    test('Double Play with the same card twice throws', () {
      final engine = makeEngine(
        rules: const GameRules(doublePlay: true),
        players: [
          p('p1', 'Alice', [
            num('red9', CardColor.red, 9),
            num('blue9', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [num('b1', CardColor.blue, 1)]),
        ],
      );

      expect(
        () =>
            engine.playDouble(playerId: 'p1', cardId1: 'red9', cardId2: 'red9'),
        throwsStateError,
      );
      expect(engine.state.players[0].hand.length, 2);
      expect(engine.state.topDiscardCard?.id, 'top');
    });
  });

  group('Wild Draw Four as the last card', () {
    test('with UNO called: finishes rank 1, match continues, no challenge', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [plus4('a4')], hasCalledUno: true),
          p('p2', 'Bob', [
            num('b1', CardColor.green, 1),
            num('b2', CardColor.green, 2),
          ]),
          p('p3', 'Carol', [num('c1', CardColor.yellow, 7)]),
        ],
        drawPile: [num('x1', CardColor.green, 3)],
      );

      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );

      expect(state.players[0].finishRank, 1);
      expect(state.status, GameStatus.playing, reason: '2 players remain');
      expect(state.pendingReactionType, isNull);
      expect(state.pendingDrawPenalty, 0);
      expect(state.activeColor, CardColor.blue);
      expect(state.topDiscardCard?.id, 'a4');
      // Documented engine semantics: emptying the hand ends the player's
      // round before card effects apply, so Bob does not draw 4.
      expect(state.players[1].hand.length, 2);
      expect(state.currentTurnPlayer?.id, 'p2');
    });

    test('without UNO called: +2 penalty instead of winning', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [plus4('a4')]), // never called UNO
          p('p2', 'Bob', [num('b1', CardColor.green, 1)]),
        ],
        drawPile: [
          num('x1', CardColor.green, 3),
          num('x2', CardColor.yellow, 4),
        ],
      );

      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );

      expect(state.status, GameStatus.playing);
      expect(state.winnerId, isNull);
      expect(state.players[0].finishRank, isNull);
      expect(state.players[0].hand.length, 2, reason: 'UNO penalty +2');
      expect(state.pendingReactionType, isNull);
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 1);
      expect(state.currentTurnPlayer?.id, 'p2');
    });
  });

  group('Winning while a draw penalty is pending', () {
    test('stacking the last card (+2 on +2) wins and clears the penalty', () {
      final topDrawTwo = act('top', CardColor.red, CardType.drawTwo);
      final engine = makeEngine(
        rules: const GameRules(allowStacking: true),
        topDiscardCard: topDrawTwo,
        pendingDrawPenalty: 2,
        players: [
          p('p1', 'Alice', [
            act('a2', CardColor.red, CardType.drawTwo),
          ], hasCalledUno: true),
          p('p2', 'Bob', [
            num('b1', CardColor.green, 1),
            num('b2', CardColor.green, 2),
          ]),
        ],
        drawPile: [num('x1', CardColor.green, 3)],
      );

      final state = engine.playCard(playerId: 'p1', cardId: 'a2');

      expect(state.status, GameStatus.gameOver);
      expect(state.winnerId, 'p1');
      expect(state.players[0].finishRank, 1);
      // The pending penalty does not carry past the win and Bob does not
      // draw (empty-hand outcome precedes card effects, as with +4).
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 2);
    });

    test('a non-stacking last card cannot dodge a pending penalty', () {
      final topDrawTwo = act('top', CardColor.red, CardType.drawTwo);
      final engine = makeEngine(
        rules: const GameRules(allowStacking: true),
        topDiscardCard: topDrawTwo,
        pendingDrawPenalty: 2,
        players: [
          p('p1', 'Alice', [num('red9', CardColor.red, 9)], hasCalledUno: true),
          p('p2', 'Bob', [num('b1', CardColor.green, 1)]),
        ],
        drawPile: [
          num('x1', CardColor.green, 3),
          num('x2', CardColor.yellow, 4),
        ],
      );

      expect(
        () => engine.playCard(playerId: 'p1', cardId: 'red9'),
        throwsStateError,
      );
      expect(engine.state.pendingDrawPenalty, 2);
      expect(engine.state.players[0].hand.length, 1);

      // The only legal move is absorbing the penalty.
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 3);
      expect(state.pendingDrawPenalty, 0);
      expect(state.currentTurnPlayer?.id, 'p2');
    });
  });

  group('Rematch resets round state', () {
    test('ranks, elimination, reactions and color lock all clear', () {
      final engine = makeEngine(
        status: GameStatus.gameOver,
        rules: const GameRules(
          mercyRule: true,
          skipBounce: true,
          monopolyColor: true,
        ),
        players: [
          p(
            'p1',
            'Alice',
            const [],
            hasCalledUno: true,
            finishRank: 1,
            score: 120,
          ),
          p(
            'p2',
            'Bob',
            [num('b1', CardColor.green, 1)],
            finishRank: 2,
            score: 30,
          ),
          p('p3', 'Carol', const [], isEliminated: true, finishRank: 3),
        ],
        pendingDrawPenalty: 4,
        pendingReactionType: 'wildChallenge',
        pendingReactionPlayerId: 'p2',
        pendingReactionSourceId: 'p1',
        challengeBluff: true,
        colorLockColor: CardColor.green,
        colorLockTurnsRemaining: 2,
        drawnCardId: 'b1',
        unoVulnerablePlayerId: 'p2',
        winnerId: 'p1',
      );

      final state = engine.startRematch(startingPlayerIndex: 1);

      expect(state.status, GameStatus.playing);
      expect(state.winnerId, isNull);
      expect(state.pendingReactionType, isNull);
      expect(state.pendingReactionPlayerId, isNull);
      expect(state.pendingReactionSourceId, isNull);
      expect(state.challengeBluff, isFalse);
      expect(state.colorLockColor, isNull);
      expect(state.colorLockTurnsRemaining, 0);
      expect(state.drawnCardId, isNull);
      expect(state.unoVulnerablePlayerId, isNull);
      // Official-style start: a starting +2 is drawn immediately rather
      // than left pending, so no penalty carries into the rematch.
      expect(state.pendingDrawPenalty, 0);
      for (final player in state.players) {
        expect(player.finishRank, isNull, reason: player.name);
        expect(player.isEliminated, isFalse, reason: player.name);
        expect(player.hasCalledUno, isFalse, reason: player.name);
        // 7 dealt; a starting Draw Two may add 2 to whoever starts.
        expect(
          player.hand.length,
          greaterThanOrEqualTo(7),
          reason: player.name,
        );
      }
      // Scores survive a rematch; only round state resets.
      expect(state.players[0].score, 120);
      expect(state.players[1].score, 30);
      // Whoever's turn it is must be an active player.
      final current = state.currentTurnPlayer;
      expect(current, isNotNull);
      expect(current!.finishRank, isNull);
      expect(current.isEliminated, isFalse);
    });
  });

  group('Bot with exactly one card', () {
    final bot = BotAi(seed: 7);

    test('plays its only card when it is playable', () {
      final decision = bot.makeMove(
        botHand: [num('red9', CardColor.red, 9)],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(),
      );
      expect(decision.shouldDraw, isFalse);
      expect(decision.shouldPass, isFalse);
      expect(decision.cardToPlay?.id, 'red9');
    });

    test('draws when its only card is unplayable', () {
      final decision = bot.makeMove(
        botHand: [num('blue9', CardColor.blue, 9)],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(),
      );
      expect(decision.shouldDraw, isTrue);
      expect(decision.cardToPlay, isNull);
    });

    test('plays a lone Wild and picks a playable color', () {
      final decision = bot.makeMove(
        botHand: [
          const UnoCard(id: 'w1', color: CardColor.wild, type: CardType.wild),
        ],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(),
      );
      expect(decision.shouldDraw, isFalse);
      expect(decision.cardToPlay?.id, 'w1');
      expect(decision.chosenWildColor, isNotNull);
      expect(decision.chosenWildColor!.isPlayableColor, isTrue);
    });

    test('stacks a lone +4 onto a pending +4 penalty', () {
      final decision = bot.makeMove(
        botHand: [plus4('a4')],
        topDiscardCard: plus4('top4'),
        activeColor: CardColor.red,
        pendingDrawPenalty: 4,
        rules: const GameRules(allowStacking: true),
      );
      expect(decision.shouldDraw, isFalse);
      expect(decision.cardToPlay?.id, 'a4');
    });
  });
}
