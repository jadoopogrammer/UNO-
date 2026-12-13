import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/engine/game_engine.dart';
import 'package:uno_game/engine/rule_validator.dart';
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
UnoCard wild(String id) =>
    UnoCard(id: id, color: CardColor.wild, type: CardType.wild);
UnoCard plus4(String id) =>
    UnoCard(id: id, color: CardColor.wild, type: CardType.wildDrawFour);

Player p(String id, String name, List<UnoCard> hand) =>
    Player(id: id, name: name, hand: hand);

List<UnoCard> fillers(int count, String prefix) => [
  for (var i = 0; i < count; i++) n('$prefix$i', CardColor.green, 1),
];

List<UnoCard> pile(List<UnoCard> inDrawOrder) => inDrawOrder.reversed.toList();

final topRed5 = n('top', CardColor.red, 5);

GameEngine makeEngine({
  required List<Player> players,
  GameRules rules = const GameRules(),
  List<UnoCard> drawPile = const [],
  int currentTurnIndex = 0,
  int playDirection = 1,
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
      playDirection: playDirection,
      activeColor: activeColor,
      topDiscardCard: topCard,
      drawPile: List.of(drawPile),
      discardPile: [topCard],
      pendingDrawPenalty: pendingDrawPenalty,
    ),
  );
}

List<Player> threePlayers() => [
  p('p1', 'Alice', [
    n('a1', CardColor.blue, 1),
    n('a2', CardColor.blue, 2),
    n('a3', CardColor.blue, 3),
  ]),
  p('p2', 'Bob', [
    n('b1', CardColor.green, 1),
    n('b2', CardColor.green, 2),
    n('b3', CardColor.green, 3),
  ]),
  p('p3', 'Charlie', [
    n('c1', CardColor.yellow, 1),
    n('c2', CardColor.yellow, 2),
    n('c3', CardColor.yellow, 3),
  ]),
];

void main() {
  group('Stacking on/off', () {
    test('stacking off: +2 draws immediately and skips the target', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        act('aPlus2', CardColor.red, CardType.drawTwo),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      players[1] = p('p2', 'Bob', [
        act('bPlus2', CardColor.blue, CardType.drawTwo),
        n('b2', CardColor.green, 9),
        n('b3', CardColor.green, 8),
      ]);
      final engine = makeEngine(
        players: players,
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      expect(state.pendingDrawPenalty, 0);
      expect(state.players[1].hand.length, 5, reason: 'Bob drew 2 at once');
      expect(state.currentTurnIndex, 2, reason: 'Bob skipped');
    });

    test('stacking on: +2 on +2 accumulates, then absorb skips', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        act('aPlus2', CardColor.red, CardType.drawTwo),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      players[1] = p('p2', 'Bob', [
        act('bPlus2', CardColor.blue, CardType.drawTwo),
        n('b2', CardColor.green, 9),
        n('b3', CardColor.green, 8),
      ]);
      final engine = makeEngine(
        players: players,
        rules: const GameRules(allowStacking: true),
        drawPile: pile(fillers(4, 'pen')),
      );
      var state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      expect(state.pendingDrawPenalty, 2);
      expect(state.currentTurnIndex, 1);
      expect(state.players[1].hand.length, 3, reason: 'nothing drawn yet');

      state = engine.playCard(playerId: 'p2', cardId: 'bPlus2');
      expect(state.pendingDrawPenalty, 4);
      expect(state.currentTurnIndex, 2);

      state = engine.drawCard(playerId: 'p3');
      expect(state.players[2].hand.length, 7, reason: 'Charlie absorbed 4');
      expect(state.pendingDrawPenalty, 0);
      expect(state.currentTurnIndex, 0, reason: 'Charlie skipped');
    });

    test('stacking on: +4 on +4 accumulates', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        plus4('a4'),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      players[1] = p('p2', 'Bob', [
        plus4('b4'),
        n('b2', CardColor.green, 9),
        n('b3', CardColor.green, 8),
      ]);
      final engine = makeEngine(
        players: players,
        rules: const GameRules(allowStacking: true),
      );
      var state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.pendingDrawPenalty, 4);
      state = engine.playCard(
        playerId: 'p2',
        cardId: 'b4',
        chosenWildColor: CardColor.green,
      );
      expect(state.pendingDrawPenalty, 8);
      expect(state.currentTurnIndex, 2);
    });

    test('stacking on: non-penalty card cannot answer a pending penalty', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        act('aPlus2', CardColor.red, CardType.drawTwo),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      players[1] = p('p2', 'Bob', [
        n('bRed9', CardColor.red, 9),
        n('b2', CardColor.green, 9),
        n('b3', CardColor.green, 8),
      ]);
      final engine = makeEngine(
        players: players,
        rules: const GameRules(allowStacking: true),
        drawPile: pile(fillers(2, 'pen')),
      );
      engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      expect(
        () => engine.playCard(playerId: 'p2', cardId: 'bRed9'),
        throwsStateError,
      );
      expect(engine.hasPlayableCard(engine.state.players[1]), isFalse);
      final state = engine.drawCard(playerId: 'p2');
      expect(state.players[1].hand.length, 5);
      expect(state.currentTurnIndex, 2);
    });

    test('validator: pending penalty blocks everything without stacking', () {
      const validator = RuleValidator();
      final topPlus2 = act('top2', CardColor.red, CardType.drawTwo);
      expect(
        validator.canPlayCard(
          cardToPlay: act('b2', CardColor.blue, CardType.drawTwo),
          topCard: topPlus2,
          activeColor: CardColor.red,
          pendingDrawPenalty: 2,
          rules: const GameRules(),
        ),
        isFalse,
      );
      expect(
        validator.canPlayCard(
          cardToPlay: wild('w1'),
          topCard: topPlus2,
          activeColor: CardColor.red,
          pendingDrawPenalty: 2,
          rules: const GameRules(allowStacking: true),
        ),
        isFalse,
        reason: 'plain wild cannot stack',
      );
    });
  });

  group('Draw Until Match on/off', () {
    test('off: standard draw of unplayable card advances the turn', () {
      final engine = makeEngine(
        players: threePlayers(),
        drawPile: pile([n('drawn', CardColor.blue, 7)]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 4);
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
    });

    test('off: standard draw of playable card grants play-or-pass', () {
      final engine = makeEngine(
        players: threePlayers(),
        drawPile: pile([n('drawn', CardColor.red, 3)]),
      );
      var state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 0);
      expect(state.drawnCardId, 'drawn');
      state = engine.playCard(playerId: 'p1', cardId: 'drawn');
      expect(state.currentTurnIndex, 1);
      expect(state.topDiscardCard?.id, 'drawn');
    });

    test('on: unplayable draws keep the turn until a match is drawn', () {
      final engine = makeEngine(
        players: threePlayers(),
        rules: const GameRules(drawUntilMatch: true),
        drawPile: pile([
          n('draw1', CardColor.blue, 7), // unplayable on red 5
          n('draw2', CardColor.green, 6), // unplayable
          n('draw3', CardColor.red, 3), // playable
        ]),
      );
      var state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 0);
      expect(state.players[0].hand.length, 4);
      expect(state.drawnCardId, isNull);
      expect(state.lastActionDescription, contains('Keep drawing'));

      state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 0);
      expect(state.players[0].hand.length, 5);

      state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 0, reason: 'turn stays to play the match');
      expect(state.players[0].hand.length, 6);
      expect(
        state.drawnCardId,
        isNull,
        reason: 'no drawn-card grant in this mode',
      );
      expect(state.lastActionDescription, contains('Playable now'));

      // Any playable card in hand may be played, not only the drawn one.
      state = engine.playCard(playerId: 'p1', cardId: 'draw3');
      expect(state.currentTurnIndex, 1);
      expect(state.topDiscardCard?.id, 'draw3');
    });

    test('on: passing is not allowed without a drawn-card grant', () {
      final engine = makeEngine(
        players: threePlayers(),
        rules: const GameRules(drawUntilMatch: true),
        drawPile: pile([n('draw1', CardColor.blue, 7)]),
      );
      engine.drawCard(playerId: 'p1');
      expect(() => engine.passTurn(playerId: 'p1'), throwsStateError);
    });
  });

  group('7-0 on/off', () {
    test('on: 7 swaps hands with the lowest-card opponent', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        n('a7', CardColor.red, 7),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
        n('a4', CardColor.blue, 6),
      ]);
      players[1] = p('p2', 'Bob', [n('b1', CardColor.green, 1)]);
      final engine = makeEngine(
        players: players,
        rules: const GameRules(allow7_0: true),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'a7');
      expect(state.players[0].hand.map((c) => c.id), ['b1']);
      expect(state.players[1].hand.length, 3);
      expect(state.players[2].hand.length, 3, reason: 'Charlie untouched');
      expect(state.currentTurnIndex, 1);
      expect(
        state.unoVulnerablePlayerId,
        'p1',
        reason: 'Alice received a 1-card hand without calling UNO',
      );
    });

    test('off: 7 is an ordinary number card', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        n('a7', CardColor.red, 7),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
        n('a4', CardColor.blue, 6),
      ]);
      players[1] = p('p2', 'Bob', [n('b1', CardColor.green, 1)]);
      final engine = makeEngine(players: players);
      final state = engine.playCard(playerId: 'p1', cardId: 'a7');
      expect(state.players[0].hand.length, 3);
      expect(state.players[1].hand.length, 1);
      expect(state.currentTurnIndex, 1);
    });

    test('on: 0 shifts all hands in the play direction', () {
      final players = [
        p('p1', 'Alice', [
          n('a0', CardColor.red, 0),
          n('a2', CardColor.blue, 9),
        ]),
        p('p2', 'Bob', [
          n('b1', CardColor.green, 1),
          n('b2', CardColor.green, 2),
          n('b3', CardColor.green, 3),
        ]),
        p('p3', 'Charlie', [n('c1', CardColor.yellow, 1)]),
      ];
      final engine = makeEngine(
        players: players,
        rules: const GameRules(allow7_0: true),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'a0');
      // Alice played down to [a2]; hands shift forward: Alice receives
      // Charlie's [c1], Bob receives Alice's [a2], Charlie receives Bob's 3.
      expect(state.players[0].hand.map((c) => c.id), ['c1']);
      expect(state.players[1].hand.map((c) => c.id), ['a2']);
      expect(state.players[2].hand.length, 3);
      expect(state.currentTurnIndex, 1);
    });

    test('on: 0 shifts against the direction when play is reversed', () {
      final players = [
        p('p1', 'Alice', [
          n('a0', CardColor.red, 0),
          n('a2', CardColor.blue, 9),
        ]),
        p('p2', 'Bob', [
          n('b1', CardColor.green, 1),
          n('b2', CardColor.green, 2),
          n('b3', CardColor.green, 3),
        ]),
        p('p3', 'Charlie', [n('c1', CardColor.yellow, 1)]),
      ];
      final engine = makeEngine(
        players: players,
        rules: const GameRules(allow7_0: true),
        playDirection: -1,
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'a0');
      expect(
        state.players[0].hand.length,
        3,
        reason: 'Alice receives Bob\'s hand',
      );
      expect(state.players[1].hand.map((c) => c.id), ['c1']);
      expect(state.players[2].hand.map((c) => c.id), ['a2']);
      expect(state.currentTurnIndex, 2, reason: 'next counterclockwise');
    });

    test('off: 0 is an ordinary number card', () {
      final players = [
        p('p1', 'Alice', [
          n('a0', CardColor.red, 0),
          n('a2', CardColor.blue, 9),
        ]),
        p('p2', 'Bob', [
          n('b1', CardColor.green, 1),
          n('b2', CardColor.green, 2),
          n('b3', CardColor.green, 3),
        ]),
        p('p3', 'Charlie', [n('c1', CardColor.yellow, 1)]),
      ];
      final engine = makeEngine(players: players);
      final state = engine.playCard(playerId: 'p1', cardId: 'a0');
      expect(state.players[0].hand.map((c) => c.id), ['a2']);
      expect(state.players[1].hand.length, 3);
      expect(state.players[2].hand.length, 1);
      expect(state.currentTurnIndex, 1);
    });
  });

  group('Core actions with default rules', () {
    test('skip advances by two, reverse flips in 3-player game', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        act('aSkip', CardColor.red, CardType.skip),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      var engine = makeEngine(players: players);
      expect(
        engine.playCard(playerId: 'p1', cardId: 'aSkip').currentTurnIndex,
        2,
      );

      final reversePlayers = threePlayers();
      reversePlayers[0] = p('p1', 'Alice', [
        act('aRev', CardColor.red, CardType.reverse),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      engine = makeEngine(players: reversePlayers);
      final state = engine.playCard(playerId: 'p1', cardId: 'aRev');
      expect(state.playDirection, -1);
      expect(state.currentTurnIndex, 2);
    });

    test('reverse in 2-player game acts like a skip', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aRev', CardColor.red, CardType.reverse),
            n('a2', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'aRev');
      expect(state.currentTurnIndex, 0);
      expect(state.playDirection, 1);
    });

    test('wild without a chosen color waits, then completes', () {
      final players = threePlayers();
      players[0] = p('p1', 'Alice', [
        wild('aWild'),
        n('a2', CardColor.blue, 9),
        n('a3', CardColor.blue, 8),
      ]);
      final engine = makeEngine(players: players);
      var state = engine.playCard(playerId: 'p1', cardId: 'aWild');
      expect(state.status, GameStatus.colorSelectionPending);
      expect(state.pendingWildCardId, 'aWild');
      expect(state.currentTurnIndex, 0);
      expect(state.players[0].hand.length, 3, reason: 'card not yet played');

      state = engine.playCard(
        playerId: 'p1',
        cardId: 'aWild',
        chosenWildColor: CardColor.green,
      );
      expect(state.status, GameStatus.playing);
      expect(state.activeColor, CardColor.green);
      expect(state.currentTurnIndex, 1);
      expect(state.players[0].hand.length, 2);
      expect(state.colorLockTurnsRemaining, 0);
    });

    test('default state has no reaction, lock, grace, or forced draw', () {
      final engine = makeEngine(players: threePlayers());
      final state = engine.state;
      expect(state.pendingReactionType, isNull);
      expect(state.colorLockColor, isNull);
      expect(state.colorLockTurnsRemaining, 0);
      expect(state.drawnCardMustPlay, isFalse);
      expect(state.unoCatchableAfterActions, 0);
      expect(state.challengeBluff, isFalse);
    });
  });
}
