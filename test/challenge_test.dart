import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/engine/game_engine.dart';
import 'package:uno_game/models/card_color.dart';
import 'package:uno_game/models/card_type.dart';
import 'package:uno_game/models/game_rules.dart';
import 'package:uno_game/models/game_state.dart';
import 'package:uno_game/models/player.dart';
import 'package:uno_game/models/uno_card.dart';

UnoCard n(String id, CardColor color, int value) =>
    UnoCard(id: id, color: color, type: CardType.number, numberValue: value);
UnoCard act(String id, CardColor color, CardType type) =>
    UnoCard(id: id, color: color, type: type);
UnoCard plus4(String id) =>
    UnoCard(id: id, color: CardColor.wild, type: CardType.wildDrawFour);

Player p(
  String id,
  String name,
  List<UnoCard> hand, {
  bool hasCalledUno = false,
}) => Player(id: id, name: name, hand: hand, hasCalledUno: hasCalledUno);

List<UnoCard> fillers(int count, String prefix) => [
  for (var i = 0; i < count; i++) n('$prefix$i', CardColor.green, 1),
];

List<UnoCard> pile(List<UnoCard> inDrawOrder) => inDrawOrder.reversed.toList();

List<UnoCard> bigHand(int count, String prefix) => [
  for (var i = 0; i < count; i++) n('$prefix$i', CardColor.yellow, 2),
];

final topRed5 = n('top', CardColor.red, 5);

GameEngine makeEngine({
  required List<Player> players,
  GameRules rules = const GameRules(),
  List<UnoCard> drawPile = const [],
  int currentTurnIndex = 0,
  int pendingDrawPenalty = 0,
  UnoCard? top,
  CardColor activeColor = CardColor.red,
}) {
  final topCard = top ?? topRed5;
  return GameEngine(
    initialState: GameState(
      gameId: 'g1',
      status: GameStatus.playing,
      rules: rules,
      players: players,
      currentTurnIndex: currentTurnIndex,
      activeColor: activeColor,
      topDiscardCard: topCard,
      drawPile: List.of(drawPile),
      discardPile: [topCard],
      pendingDrawPenalty: pendingDrawPenalty,
    ),
  );
}

/// Alice plays a +4 on red. [bluff] true means she also holds a red card.
GameEngine alicePlaysPlus4({
  required bool bluff,
  GameRules rules = const GameRules(),
  List<UnoCard> drawPile = const [],
  List<UnoCard>? bobHand,
  List<UnoCard>? aliceExtra,
}) {
  final engine = makeEngine(
    players: [
      p('p1', 'Alice', [
        plus4('a4'),
        if (bluff) n('aRed', CardColor.red, 9),
        n('aBlue', CardColor.blue, 9),
        ...?aliceExtra,
      ]),
      p(
        'p2',
        'Bob',
        bobHand ?? [n('b1', CardColor.green, 1), n('b2', CardColor.green, 2)],
      ),
      p('p3', 'Charlie', [
        n('c1', CardColor.yellow, 1),
        n('c2', CardColor.yellow, 2),
      ]),
    ],
    rules: rules,
    drawPile: drawPile,
  );
  engine.playCard(
    playerId: 'p1',
    cardId: 'a4',
    chosenWildColor: CardColor.blue,
  );
  return engine;
}

void main() {
  group('Official +4 challenge window', () {
    test(
      'bluffing +4 opens challengePending window; bluff never serialized',
      () {
        final engine = alicePlaysPlus4(bluff: true);
        final state = engine.state;
        expect(state.status, GameStatus.challengePending);
        expect(state.pendingReactionType, 'wildChallenge');
        expect(state.pendingReactionPlayerId, 'p2');
        expect(state.pendingReactionSourceId, 'p1');
        expect(state.pendingDrawPenalty, 4);
        expect(state.currentTurnIndex, 1);
        expect(state.activeColor, CardColor.blue);
        expect(state.challengeBluff, isTrue, reason: 'engine-internal truth');

        final json = state.toClientJson('p2');
        expect(json.containsKey('challengeBluff'), isFalse);
        expect(json['pendingReactionType'], 'wildChallenge');
        final restored = GameState.fromClientJson(json, 'p2');
        expect(restored.challengeBluff, isFalse);
        expect(restored.pendingReactionPlayerId, 'p2');

        // Normal actions are blocked while the challenge is pending.
        expect(
          () => engine.playCard(playerId: 'p2', cardId: 'b1'),
          throwsStateError,
        );
        expect(() => engine.drawCard(playerId: 'p2'), throwsStateError);
        expect(() => engine.passTurn(playerId: 'p2'), throwsStateError);
        expect(
          () => engine.reactToPending(playerId: 'p3', challenge: true),
          throwsStateError,
          reason: 'only the challenger may react',
        );
        expect(
          () => engine.reactToPending(playerId: 'p2', cardId: 'b1'),
          throwsStateError,
        );
        expect(() => engine.reactToPending(playerId: 'p2'), throwsStateError);
        expect(() => engine.declineReaction(playerId: 'p3'), throwsStateError);
      },
    );

    test(
      'successful challenge: bluffing source draws 4, challenger to move',
      () {
        final engine = alicePlaysPlus4(
          bluff: true,
          drawPile: pile(fillers(4, 'pen')),
        );
        final state = engine.reactToPending(playerId: 'p2', challenge: true);
        expect(state.status, GameStatus.playing);
        expect(state.pendingReactionType, isNull);
        expect(state.pendingDrawPenalty, 0);
        expect(state.challengeBluff, isFalse);
        expect(state.players[0].hand.length, 6, reason: 'Alice 2 + 4 penalty');
        expect(state.players[1].hand.length, 2, reason: 'Bob drew nothing');
        expect(state.currentTurnIndex, 1, reason: 'challenger takes the turn');
        expect(state.lastActionDescription, contains('bluffing'));
      },
    );

    test('failed challenge: challenger draws 6 and loses their turn', () {
      final engine = alicePlaysPlus4(
        bluff: false,
        drawPile: pile(fillers(6, 'pen')),
      );
      expect(engine.state.challengeBluff, isFalse);
      final state = engine.reactToPending(playerId: 'p2', challenge: true);
      expect(state.status, GameStatus.playing);
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 8, reason: 'Bob 2 + 6');
      expect(state.players[0].hand.length, 1, reason: 'Alice untouched');
      expect(state.currentTurnIndex, 2, reason: 'Bob skipped');
      expect(state.lastActionDescription, contains('was wrong'));
    });

    test('decline accepts: challenger draws 4 and loses their turn', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        drawPile: pile(fillers(4, 'pen')),
      );
      final state = engine.declineReaction(playerId: 'p2');
      expect(state.status, GameStatus.playing);
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 6);
      expect(state.currentTurnIndex, 2);
      expect(state.lastActionDescription, contains('accepted'));
    });

    test('react with challenge: false also accepts', () {
      final engine = alicePlaysPlus4(
        bluff: false,
        drawPile: pile(fillers(4, 'pen')),
      );
      final state = engine.reactToPending(playerId: 'p2', challenge: false);
      expect(state.players[1].hand.length, 6);
      expect(state.currentTurnIndex, 2);
      expect(state.pendingReactionType, isNull);
    });

    test('bluff is judged against the pre-play active color', () {
      // Active color is blue (top card is a wild that declared blue).
      // Alice holds red but no blue: legal, not a bluff.
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('aRed', CardColor.red, 9),
            n('aGreen', CardColor.green, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        top: const UnoCard(
          id: 'topWild',
          color: CardColor.wild,
          type: CardType.wild,
        ),
        activeColor: CardColor.blue,
      );
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.green,
      );
      expect(state.pendingReactionType, 'wildChallenge');
      expect(state.challengeBluff, isFalse);
    });
  });

  group('Challenge precedence', () {
    test('Pure Wild +4 overrides the challenge rule', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        rules: const GameRules(pureWildFour: true, officialChallengeRule: true),
        drawPile: pile(fillers(4, 'pen')),
      );
      final state = engine.state;
      expect(state.pendingReactionType, isNull);
      expect(state.status, GameStatus.playing);
      expect(state.players[1].hand.length, 6, reason: 'Bob drew 4 immediately');
      expect(state.currentTurnIndex, 2);
    });

    test('stacking disables the challenge window; penalty stacks instead', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('aRed', CardColor.red, 9),
            n('aBlue', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            plus4('b4'),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(
          allowStacking: true,
          officialChallengeRule: true,
        ),
      );
      var state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.pendingReactionType, isNull);
      expect(state.status, GameStatus.playing);
      expect(state.pendingDrawPenalty, 4);
      expect(state.currentTurnIndex, 1);

      state = engine.playCard(
        playerId: 'p2',
        cardId: 'b4',
        chosenWildColor: CardColor.green,
      );
      expect(state.pendingDrawPenalty, 8);
      expect(state.currentTurnIndex, 2);
    });

    test('Super Stack disables the challenge window; cross-stack instead', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        rules: const GameRules(superStack: true, officialChallengeRule: true),
        bobHand: [
          act('bPlus2', CardColor.blue, CardType.drawTwo),
          n('b2', CardColor.green, 9),
          n('b3', CardColor.green, 8),
        ],
      );
      expect(engine.state.pendingReactionType, isNull);
      expect(engine.state.pendingDrawPenalty, 4);
      final state = engine.playCard(playerId: 'p2', cardId: 'bPlus2');
      expect(state.pendingDrawPenalty, 6);
      expect(state.currentTurnIndex, 2);
    });

    test('challenge window beats Reverse Deflection; no deflection after', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        rules: const GameRules(
          officialChallengeRule: true,
          reverseDeflection: true,
        ),
        bobHand: [
          act('bRev', CardColor.blue, CardType.reverse),
          n('b2', CardColor.green, 9),
          n('b3', CardColor.green, 8),
        ],
        drawPile: pile(fillers(4, 'pen')),
      );
      expect(engine.state.pendingReactionType, 'wildChallenge');

      final state = engine.declineReaction(playerId: 'p2');
      expect(state.pendingReactionType, isNull);
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 7, reason: 'Bob accepted +4');
      expect(state.currentTurnIndex, 2);
    });

    test('deflection is offered when stacking disables the challenge', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        rules: const GameRules(
          officialChallengeRule: true,
          allowStacking: true,
          reverseDeflection: true,
        ),
        bobHand: [
          act('bRev', CardColor.blue, CardType.reverse),
          n('b2', CardColor.green, 9),
          n('b3', CardColor.green, 8),
        ],
      );
      expect(engine.state.pendingReactionType, 'reverseDeflection');
      expect(engine.state.pendingDrawPenalty, 4);
      final state = engine.reactToPending(playerId: 'p2', cardId: 'bRev');
      expect(state.currentTurnIndex, 0, reason: 'penalty back on Alice');
      expect(state.pendingDrawPenalty, 4);
    });
  });

  group('Official challenge off: +4 legality enforced', () {
    const rules = GameRules(officialChallengeRule: false, pureWildFour: false);

    test('holding the active color makes the +4 play throw', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('aRed', CardColor.red, 9),
            n('aBlue', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
        rules: rules,
      );
      expect(
        () => engine.playCard(
          playerId: 'p1',
          cardId: 'a4',
          chosenWildColor: CardColor.blue,
        ),
        throwsStateError,
      );
      expect(engine.state.topDiscardCard?.id, 'top');
      expect(engine.state.players[0].hand.length, 3);
      expect(
        engine.hasPlayableCard(engine.state.players[0]),
        isTrue,
        reason: 'red 9 is still playable',
      );
    });

    test('legal +4 plays with no challenge window and immediate penalty', () {
      final engine = alicePlaysPlus4(
        bluff: false,
        rules: rules,
        drawPile: pile(fillers(4, 'pen')),
      );
      final state = engine.state;
      expect(state.pendingReactionType, isNull);
      expect(state.players[1].hand.length, 6);
      expect(state.currentTurnIndex, 2);
    });

    test('legality is also enforced when stacking a +4', () {
      final topPlus4 = plus4('top4');
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a1', CardColor.green, 1),
            n('a2', CardColor.green, 2),
          ]),
          p('p2', 'Bob', [
            plus4('b4'),
            n('bBlue', CardColor.blue, 9),
            n('b3', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(
          officialChallengeRule: false,
          allowStacking: true,
        ),
        top: topPlus4,
        activeColor: CardColor.blue,
        pendingDrawPenalty: 4,
        currentTurnIndex: 1,
      );
      expect(
        () => engine.playCard(
          playerId: 'p2',
          cardId: 'b4',
          chosenWildColor: CardColor.green,
        ),
        throwsStateError,
      );
    });

    test('Pure Wild overrides legality enforcement', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        rules: const GameRules(
          officialChallengeRule: false,
          pureWildFour: true,
        ),
        drawPile: pile(fillers(4, 'pen')),
      );
      expect(engine.state.pendingReactionType, isNull);
      expect(engine.state.players[1].hand.length, 6);
    });

    test('forced Blind Mystery +4 is exempt from legality enforcement', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('aRed', CardColor.red, 9),
            n('aBlue', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(
          officialChallengeRule: false,
          forcePlayDrawn: true,
        ),
        drawPile: pile([plus4('drawn4'), ...fillers(4, 'pen')]),
      );
      engine.drawCard(playerId: 'p1');
      expect(engine.state.drawnCardMustPlay, isTrue);
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'drawn4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.pendingReactionType, isNull);
      expect(state.players[1].hand.length, 6, reason: 'Bob drew 4');
      expect(state.currentTurnIndex, 2);
    });
  });

  group('Challenge + Mercy', () {
    const mercyRules = GameRules(mercyRule: true);

    test('accepting to 15 cards eliminates the challenger', () {
      final engine = alicePlaysPlus4(
        bluff: false,
        rules: mercyRules,
        bobHand: bigHand(11, 'b'),
        drawPile: pile(fillers(4, 'pen')),
      );
      final state = engine.declineReaction(playerId: 'p2');
      expect(state.players[1].isEliminated, isTrue);
      expect(state.players[1].hand, isEmpty);
      expect(state.status, GameStatus.playing, reason: 'Alice/Charlie remain');
      expect(state.currentTurnIndex, 2);
      expect(state.lastActionDescription, contains('eliminated'));
    });

    test('bluffing source drawing to 15 is eliminated; challenger to move', () {
      final engine = alicePlaysPlus4(
        bluff: true,
        rules: mercyRules,
        aliceExtra: bigHand(9, 'aX'),
        drawPile: pile(fillers(4, 'pen')),
      );
      // Alice: +4, red, blue, 9 extra = 12; plays +4 -> 11; bluff +4 -> 15.
      final state = engine.reactToPending(playerId: 'p2', challenge: true);
      expect(state.players[0].isEliminated, isTrue);
      expect(state.currentTurnIndex, 1);
      expect(state.status, GameStatus.playing);
    });

    test('failed challenge drawing 6 to 15 eliminates the challenger', () {
      final engine = alicePlaysPlus4(
        bluff: false,
        rules: mercyRules,
        bobHand: bigHand(9, 'b'),
        drawPile: pile(fillers(6, 'pen')),
      );
      final state = engine.reactToPending(playerId: 'p2', challenge: true);
      expect(state.players[1].isEliminated, isTrue);
      expect(state.currentTurnIndex, 2);
    });

    test('2-player accept elimination makes the +4 player win', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('aBlue', CardColor.blue, 9),
            n('aGreen', CardColor.green, 9),
          ]),
          p('p2', 'Bob', bigHand(11, 'b')),
        ],
        rules: mercyRules,
        drawPile: pile(fillers(4, 'pen')),
      );
      engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      final state = engine.declineReaction(playerId: 'p2');
      expect(state.players[1].isEliminated, isTrue);
      expect(state.winnerId, 'p1');
      expect(state.status, GameStatus.gameOver);
    });
  });

  group('Challenge edge cases', () {
    test('last-card +4 with UNO called wins; no challenge window', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [plus4('a4')], hasCalledUno: true),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
      );
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.winnerId, 'p1');
      expect(state.status, GameStatus.gameOver);
      expect(state.pendingReactionType, isNull);
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 2);
    });

    test('last-card +4 without UNO call draws penalty; no challenge', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [plus4('a4')]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.pendingReactionType, isNull);
      expect(state.players[0].hand.length, 2);
      expect(state.currentTurnIndex, 1);
      expect(state.lastActionDescription, contains('forgot to call UNO'));
    });

    test('UNO catch is allowed during the challenge window', () {
      // Alice plays +4 down to 1 card without calling UNO (no bluff).
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [plus4('a4'), n('aBlue', CardColor.blue, 9)]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        drawPile: pile([...fillers(2, 'catch'), ...fillers(4, 'pen')]),
      );
      engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      expect(engine.state.pendingReactionType, 'wildChallenge');

      var state = engine.catchUno(challengerId: 'p3', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 3, reason: 'catch penalty +2');
      expect(
        state.pendingReactionType,
        'wildChallenge',
        reason: 'challenge window survives the catch',
      );
      expect(state.unoVulnerablePlayerId, isNull);

      state = engine.declineReaction(playerId: 'p2');
      expect(state.players[1].hand.length, 6);
      expect(state.currentTurnIndex, 2);
    });

    test('Safe UNO grace blocks catch during and just after challenge', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [plus4('a4'), n('aBlue', CardColor.blue, 9)]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(safeUno: true),
        drawPile: pile([
          ...fillers(4, 'pen'),
          n('charlieDraw', CardColor.green, 7), // unplayable on blue
          ...fillers(2, 'catch'),
        ]),
      );
      engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      expect(engine.state.unoCatchableAfterActions, 1);
      expect(
        engine
            .catchUno(challengerId: 'p3', targetPlayerId: 'p1')
            .players[0]
            .hand
            .length,
        1,
      );

      engine.declineReaction(playerId: 'p2');
      expect(engine.state.currentTurnIndex, 2);
      expect(
        engine.state.unoCatchableAfterActions,
        1,
        reason: 'challenge resolution does not consume grace',
      );
      expect(
        engine
            .catchUno(challengerId: 'p3', targetPlayerId: 'p1')
            .players[0]
            .hand
            .length,
        1,
      );

      // Charlie completes an action: grace consumed, catch now valid.
      engine.drawCard(playerId: 'p3');
      expect(engine.state.unoCatchableAfterActions, 0);
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 3);
    });

    test(
      'challenge + Monopoly lock: lock survives resolution, then counts down',
      () {
        final engine = makeEngine(
          players: [
            p('p1', 'Alice', [
              plus4('a4'),
              n('aBlue', CardColor.blue, 9),
              n('aGreen', CardColor.green, 9),
            ]),
            p('p2', 'Bob', [
              n('b1', CardColor.green, 1),
              n('b2', CardColor.green, 2),
            ]),
            p('p3', 'Charlie', [
              n('c8', CardColor.blue, 8),
              n('c2', CardColor.yellow, 9),
              n('c3', CardColor.yellow, 7),
            ]),
          ],
          rules: const GameRules(monopolyColor: true),
          drawPile: pile(fillers(4, 'pen')),
        );
        var state = engine.playCard(
          playerId: 'p1',
          cardId: 'a4',
          chosenWildColor: CardColor.blue,
        );
        expect(state.pendingReactionType, 'wildChallenge');
        expect(state.colorLockColor, CardColor.blue);
        expect(state.colorLockTurnsRemaining, 2);

        state = engine.declineReaction(playerId: 'p2');
        expect(
          state.colorLockTurnsRemaining,
          2,
          reason: 'resolution does not decrement',
        );
        expect(state.currentTurnIndex, 2);

        state = engine.playCard(playerId: 'p3', cardId: 'c8');
        expect(state.activeColor, CardColor.blue);
        expect(state.colorLockTurnsRemaining, 1);
      },
    );
  });
}
