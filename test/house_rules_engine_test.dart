import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/engine/bot_ai.dart';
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

Player p(
  String id,
  String name,
  List<UnoCard> hand, {
  bool hasCalledUno = false,
  int? finishRank,
  bool isEliminated = false,
}) => Player(
  id: id,
  name: name,
  hand: hand,
  hasCalledUno: hasCalledUno,
  finishRank: finishRank,
  isEliminated: isEliminated,
);

/// Filler cards in draw order (first element drawn first).
List<UnoCard> fillers(int count, String prefix) => [
  for (var i = 0; i < count; i++) n('$prefix$i', CardColor.green, 1),
];

/// DeckManager.draw takes from the END of the draw pile, so tests specify
/// cards in draw order and this reverses them into pile order.
List<UnoCard> pile(List<UnoCard> inDrawOrder) => inDrawOrder.reversed.toList();

List<UnoCard> bigHand(int count, String prefix) => [
  for (var i = 0; i < count; i++) n('$prefix$i', CardColor.yellow, 2),
];

final topRed5 = n('top', CardColor.red, 5);

GameEngine makeEngine({
  required List<Player> players,
  GameRules rules = const GameRules(),
  List<UnoCard> drawPile = const [],
  UnoCard? top,
  CardColor activeColor = CardColor.red,
  int currentTurnIndex = 0,
  int playDirection = 1,
  int pendingDrawPenalty = 0,
  GameStatus status = GameStatus.playing,
  String? drawnCardId,
  bool drawnCardMustPlay = false,
  String? unoVulnerablePlayerId,
  int unoCatchableAfterActions = 0,
  String? pendingReactionType,
  String? pendingReactionPlayerId,
  String? pendingReactionSourceId,
  CardColor? colorLockColor,
  int colorLockTurnsRemaining = 0,
}) {
  final topCard = top ?? topRed5;
  return GameEngine(
    initialState: GameState(
      gameId: 'g1',
      status: status,
      rules: rules,
      players: players,
      currentTurnIndex: currentTurnIndex,
      playDirection: playDirection,
      activeColor: activeColor,
      topDiscardCard: topCard,
      drawPile: List.of(drawPile),
      discardPile: [topCard],
      pendingDrawPenalty: pendingDrawPenalty,
      drawnCardId: drawnCardId,
      drawnCardMustPlay: drawnCardMustPlay,
      unoVulnerablePlayerId: unoVulnerablePlayerId,
      unoCatchableAfterActions: unoCatchableAfterActions,
      pendingReactionType: pendingReactionType,
      pendingReactionPlayerId: pendingReactionPlayerId,
      pendingReactionSourceId: pendingReactionSourceId,
      colorLockColor: colorLockColor,
      colorLockTurnsRemaining: colorLockTurnsRemaining,
    ),
  );
}

void main() {
  group('New state fields: copyWith sentinel and serialization', () {
    const state = GameState(
      gameId: 'g1',
      status: GameStatus.challengePending,
      players: [
        Player(id: 'p1', name: 'Alice', isEliminated: true),
        Player(id: 'p2', name: 'Bob'),
      ],
      pendingReactionType: 'wildChallenge',
      pendingReactionPlayerId: 'p2',
      pendingReactionSourceId: 'p1',
      challengeBluff: true,
      colorLockColor: CardColor.blue,
      colorLockTurnsRemaining: 2,
      drawnCardId: 'd1',
      drawnCardMustPlay: true,
      unoVulnerablePlayerId: 'p1',
      unoCatchableAfterActions: 1,
    );

    test('omitting nullable arguments keeps reaction/lock values', () {
      final copy = state.copyWith(currentTurnIndex: 1);
      expect(copy.pendingReactionType, 'wildChallenge');
      expect(copy.pendingReactionPlayerId, 'p2');
      expect(copy.pendingReactionSourceId, 'p1');
      expect(copy.colorLockColor, CardColor.blue);
      expect(copy.challengeBluff, isTrue);
      expect(copy.colorLockTurnsRemaining, 2);
      expect(copy.drawnCardMustPlay, isTrue);
      expect(copy.unoCatchableAfterActions, 1);
    });

    test('passing null explicitly clears reaction/lock fields', () {
      final copy = state.copyWith(
        pendingReactionType: null,
        pendingReactionPlayerId: null,
        pendingReactionSourceId: null,
        colorLockColor: null,
        challengeBluff: false,
        colorLockTurnsRemaining: 0,
        drawnCardMustPlay: false,
        unoCatchableAfterActions: 0,
      );
      expect(copy.pendingReactionType, isNull);
      expect(copy.pendingReactionPlayerId, isNull);
      expect(copy.pendingReactionSourceId, isNull);
      expect(copy.colorLockColor, isNull);
      expect(copy.challengeBluff, isFalse);
      expect(copy.colorLockTurnsRemaining, 0);
      expect(copy.drawnCardMustPlay, isFalse);
      expect(copy.unoCatchableAfterActions, 0);
    });

    test('client JSON round-trips new fields but never challengeBluff', () {
      final json = state.toClientJson('p2');
      expect(json.containsKey('challengeBluff'), isFalse);
      expect(json['pendingReactionType'], 'wildChallenge');
      expect(json['pendingReactionPlayerId'], 'p2');
      expect(json['pendingReactionSourceId'], 'p1');
      expect(json['colorLockColor'], 'blue');
      expect(json['colorLockTurnsRemaining'], 2);
      expect(json['drawnCardMustPlay'], isTrue);
      expect(json['unoCatchableAfterActions'], 1);
      // isEliminated is public: opponents see it too.
      final playersJson = json['players'] as List<dynamic>;
      expect((playersJson[0] as Map)['isEliminated'], isTrue);
      expect((playersJson[1] as Map)['isEliminated'], isFalse);

      final restored = GameState.fromClientJson(json, 'p2');
      expect(restored.pendingReactionType, 'wildChallenge');
      expect(restored.pendingReactionPlayerId, 'p2');
      expect(restored.pendingReactionSourceId, 'p1');
      expect(restored.colorLockColor, CardColor.blue);
      expect(restored.colorLockTurnsRemaining, 2);
      expect(restored.drawnCardMustPlay, isTrue);
      expect(restored.unoCatchableAfterActions, 1);
      expect(restored.challengeBluff, isFalse);
      expect(restored.players[0].isEliminated, isTrue);
      expect(restored.players[1].isEliminated, isFalse);
    });

    test('fromClientJson tolerates payloads missing the new keys', () {
      final json = state.toClientJson('p2')
        ..remove('pendingReactionType')
        ..remove('pendingReactionPlayerId')
        ..remove('pendingReactionSourceId')
        ..remove('colorLockColor')
        ..remove('colorLockTurnsRemaining')
        ..remove('drawnCardMustPlay')
        ..remove('unoCatchableAfterActions');
      for (final playerJson in json['players'] as List<dynamic>) {
        (playerJson as Map).remove('isEliminated');
      }
      final restored = GameState.fromClientJson(json, 'p2');
      expect(restored.pendingReactionType, isNull);
      expect(restored.colorLockColor, isNull);
      expect(restored.colorLockTurnsRemaining, 0);
      expect(restored.drawnCardMustPlay, isFalse);
      expect(restored.unoCatchableAfterActions, 0);
      expect(restored.players[0].isEliminated, isFalse);
    });

    test('defaults preserve Phase 1 behavior fields', () {
      const fresh = GameState(gameId: 'g1');
      expect(fresh.pendingReactionType, isNull);
      expect(fresh.challengeBluff, isFalse);
      expect(fresh.colorLockColor, isNull);
      expect(fresh.colorLockTurnsRemaining, 0);
      expect(fresh.drawnCardMustPlay, isFalse);
      expect(fresh.unoCatchableAfterActions, 0);
      expect(const Player(id: 'p1', name: 'Alice').isEliminated, isFalse);
    });
  });

  group('Jump-In', () {
    List<Player> threePlayers() => [
      p('p1', 'Alice', [
        n('a1', CardColor.blue, 1),
        n('a2', CardColor.blue, 2),
      ]),
      p('p2', 'Bob', [
        n('b1', CardColor.green, 1),
        n('b2', CardColor.green, 2),
      ]),
      p('p3', 'Charlie', [
        n('jump', CardColor.red, 5),
        n('c2', CardColor.blue, 9),
      ]),
    ];

    test('identical card out of turn; turn continues from jumper', () {
      final engine = makeEngine(
        players: threePlayers(),
        rules: const GameRules(allowJumpIn: true),
      );
      final state = engine.jumpIn(playerId: 'p3', cardId: 'jump');
      expect(state.topDiscardCard?.id, 'jump');
      expect(state.players[2].hand.length, 1);
      expect(state.currentTurnIndex, 0, reason: 'next after Charlie is Alice');
      expect(state.unoVulnerablePlayerId, 'p3');
      expect(state.lastActionDescription, contains('jumped in'));
    });

    test('jump-in Skip skips the following player', () {
      final topSkip = act('top', CardColor.red, CardType.skip);
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a1', CardColor.blue, 1),
            n('a2', CardColor.blue, 2),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            act('jump', CardColor.red, CardType.skip),
            n('c2', CardColor.blue, 9),
            n('c3', CardColor.blue, 8),
          ]),
        ],
        rules: const GameRules(allowJumpIn: true),
        top: topSkip,
      );
      // Charlie jumps; Alice (following) is skipped, Bob to move.
      expect(engine.jumpIn(playerId: 'p3', cardId: 'jump').currentTurnIndex, 1);
    });

    test('jump-in +2 penalizes and skips the following player', () {
      final topPlus2 = act('top', CardColor.red, CardType.drawTwo);
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a1', CardColor.blue, 1),
            n('a2', CardColor.blue, 2),
          ]),
          p('p2', 'Bob', [
            act('jump', CardColor.red, CardType.drawTwo),
            n('b2', CardColor.blue, 9),
            n('b3', CardColor.blue, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.green, 1),
            n('c2', CardColor.green, 2),
          ]),
        ],
        rules: const GameRules(allowJumpIn: true),
        top: topPlus2,
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.jumpIn(playerId: 'p2', cardId: 'jump');
      expect(state.players[2].hand.length, 4, reason: 'Charlie drew 2');
      expect(
        state.currentTurnIndex,
        0,
        reason: 'Charlie skipped, Alice to move',
      );
      expect(state.pendingDrawPenalty, 0);
    });

    test('jump-in Reverse flips direction from the jumper', () {
      final topReverse = act('top', CardColor.red, CardType.reverse);
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a1', CardColor.blue, 1),
            n('a2', CardColor.blue, 2),
          ]),
          p('p2', 'Bob', [
            act('jump', CardColor.red, CardType.reverse),
            n('b2', CardColor.blue, 9),
            n('b3', CardColor.blue, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.green, 1),
            n('c2', CardColor.green, 2),
          ]),
        ],
        rules: const GameRules(allowJumpIn: true),
        top: topReverse,
      );
      final state = engine.jumpIn(playerId: 'p2', cardId: 'jump');
      expect(state.playDirection, -1);
      expect(state.currentTurnIndex, 0);
    });

    test('blocked cases all throw StateError', () {
      // Rule off.
      expect(
        () =>
            makeEngine(players: threePlayers())
                .jumpIn(playerId: 'p3', cardId: 'jump'),
        throwsStateError,
      );
      const rules = GameRules(allowJumpIn: true);
      // Current player cannot jump in.
      expect(
        () => makeEngine(
          players: threePlayers(),
          rules: rules,
        ).jumpIn(playerId: 'p1', cardId: 'a1'),
        throwsStateError,
      );
      // Non-identical card (blue 9 on red 5).
      expect(
        () => makeEngine(
          players: threePlayers(),
          rules: rules,
        ).jumpIn(playerId: 'p3', cardId: 'c2'),
        throwsStateError,
      );
      // Pending draw penalty.
      expect(
        () => makeEngine(
          players: threePlayers(),
          rules: rules,
          pendingDrawPenalty: 2,
        ).jumpIn(playerId: 'p3', cardId: 'jump'),
        throwsStateError,
      );
      // Drawn-card grant pending.
      expect(
        () => makeEngine(
          players: threePlayers(),
          rules: rules,
          drawnCardId: 'a1',
        ).jumpIn(playerId: 'p3', cardId: 'jump'),
        throwsStateError,
      );
      // Reaction window open.
      expect(
        () => makeEngine(
          players: threePlayers(),
          rules: rules,
          pendingReactionType: 'skipBounce',
          pendingReactionPlayerId: 'p2',
          pendingReactionSourceId: 'p1',
          currentTurnIndex: 1,
        ).jumpIn(playerId: 'p3', cardId: 'jump'),
        throwsStateError,
      );
      // Eliminated jumper.
      final eliminatedPlayers = threePlayers();
      eliminatedPlayers[2] = p('p3', 'Charlie', [
        n('jump', CardColor.red, 5),
        n('c2', CardColor.blue, 9),
      ], isEliminated: true);
      expect(
        () => makeEngine(
          players: eliminatedPlayers,
          rules: rules,
        ).jumpIn(playerId: 'p3', cardId: 'jump'),
        throwsStateError,
      );
    });

    test('wilds never jump in, even Wild on Wild', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a1', CardColor.blue, 1),
            n('a2', CardColor.blue, 2),
          ]),
          p('p2', 'Bob', [wild('w1'), n('b2', CardColor.blue, 9)]),
        ],
        rules: const GameRules(allowJumpIn: true),
        top: wild('top'),
        activeColor: CardColor.blue,
      );
      expect(
        () => engine.jumpIn(playerId: 'p2', cardId: 'w1'),
        throwsStateError,
      );
    });
  });

  group('Skip Bounce', () {
    GameEngine bounceEngine({
      bool ruleOn = true,
      bool bobHasSkip = true,
      bool charlieHasSkip = false,
    }) {
      return makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aSkip', CardColor.red, CardType.skip),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', [
            if (bobHasSkip) act('bSkip', CardColor.blue, CardType.skip),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            if (charlieHasSkip) act('cSkip', CardColor.green, CardType.skip),
            n('c2', CardColor.yellow, 9),
            n('c3', CardColor.yellow, 8),
          ]),
        ],
        rules: GameRules(skipBounce: ruleOn),
      );
    }

    test(
      'window opens for next player holding a Skip; normal actions blocked',
      () {
        final engine = bounceEngine();
        final state = engine.playCard(playerId: 'p1', cardId: 'aSkip');
        expect(state.pendingReactionType, 'skipBounce');
        expect(state.pendingReactionPlayerId, 'p2');
        expect(state.pendingReactionSourceId, 'p1');
        expect(state.currentTurnIndex, 1);
        expect(state.status, GameStatus.playing);

        expect(
          () => engine.playCard(playerId: 'p2', cardId: 'b2'),
          throwsStateError,
        );
        expect(() => engine.drawCard(playerId: 'p2'), throwsStateError);
        expect(() => engine.passTurn(playerId: 'p2'), throwsStateError);
        expect(
          () => engine.reactToPending(playerId: 'p3', cardId: 'c2'),
          throwsStateError,
          reason: 'only the reactor may react',
        );
        expect(
          () => engine.reactToPending(playerId: 'p2', cardId: 'b2'),
          throwsStateError,
          reason: 'reaction card must be a Skip',
        );
      },
    );

    test('bounce moves the skip to the following player', () {
      final engine = bounceEngine();
      engine.playCard(playerId: 'p1', cardId: 'aSkip');
      final state = engine.reactToPending(playerId: 'p2', cardId: 'bSkip');
      expect(state.topDiscardCard?.id, 'bSkip');
      expect(state.activeColor, CardColor.blue);
      expect(state.pendingReactionType, isNull);
      expect(
        state.currentTurnIndex,
        0,
        reason: 'Charlie skipped, Alice to move',
      );
      expect(state.players[1].hand.length, 2);
    });

    test('bounce chains when the following player also holds a Skip', () {
      final engine = bounceEngine(charlieHasSkip: true);
      engine.playCard(playerId: 'p1', cardId: 'aSkip');
      var state = engine.reactToPending(playerId: 'p2', cardId: 'bSkip');
      expect(state.pendingReactionType, 'skipBounce');
      expect(state.pendingReactionPlayerId, 'p3');
      expect(state.pendingReactionSourceId, 'p2');
      expect(state.currentTurnIndex, 2);

      state = engine.reactToPending(playerId: 'p3', cardId: 'cSkip');
      expect(state.pendingReactionType, isNull);
      expect(state.currentTurnIndex, 1, reason: 'Alice skipped, Bob to move');
    });

    test('react tolerates challenge: false sent alongside cardId', () {
      final engine = bounceEngine();
      engine.playCard(playerId: 'p1', cardId: 'aSkip');
      final state = engine.reactToPending(
        playerId: 'p2',
        cardId: 'bSkip',
        challenge: false,
      );
      expect(state.pendingReactionType, isNull);
      expect(state.currentTurnIndex, 0);
    });

    test('decline skips the reactor', () {
      final engine = bounceEngine();
      engine.playCard(playerId: 'p1', cardId: 'aSkip');
      final state = engine.declineReaction(playerId: 'p2');
      expect(state.pendingReactionType, isNull);
      expect(state.currentTurnIndex, 2);
      expect(state.players[1].hand.length, 3, reason: 'Bob kept his Skip');
    });

    test('no window when next player holds no Skip', () {
      final engine = bounceEngine(bobHasSkip: false);
      final state = engine.playCard(playerId: 'p1', cardId: 'aSkip');
      expect(state.pendingReactionType, isNull);
      expect(state.currentTurnIndex, 2);
    });

    test('rule off: Skip applies immediately even if next holds a Skip', () {
      final engine = bounceEngine(ruleOn: false);
      final state = engine.playCard(playerId: 'p1', cardId: 'aSkip');
      expect(state.pendingReactionType, isNull);
      expect(state.currentTurnIndex, 2);
    });

    test('2-player game keeps play-again behavior, no window', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aSkip', CardColor.red, CardType.skip),
            n('a2', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            act('bSkip', CardColor.blue, CardType.skip),
            n('b2', CardColor.green, 9),
          ]),
        ],
        rules: const GameRules(skipBounce: true),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'aSkip');
      expect(state.pendingReactionType, isNull);
      expect(state.currentTurnIndex, 0);
    });

    test('bouncing down to 1 card opens the UNO catch window', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aSkip', CardColor.red, CardType.skip),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', [
            act('bSkip', CardColor.blue, CardType.skip),
            n('b2', CardColor.green, 9),
          ]),
          p('p3', 'Charlie', [
            n('c2', CardColor.yellow, 9),
            n('c3', CardColor.yellow, 8),
          ]),
        ],
        rules: const GameRules(skipBounce: true),
      );
      engine.playCard(playerId: 'p1', cardId: 'aSkip');
      final state = engine.reactToPending(playerId: 'p2', cardId: 'bSkip');
      expect(state.players[1].hand.length, 1);
      expect(state.unoVulnerablePlayerId, 'p2');
    });
  });

  group('Pure Wild +4', () {
    test('playable anytime with no challenge, even holding active color', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('aRed', CardColor.red, 9),
            n('a2', CardColor.blue, 9),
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
        // Official challenge is also on: Pure Wild overrides it.
        rules: const GameRules(pureWildFour: true, officialChallengeRule: true),
        drawPile: pile(fillers(4, 'pen')),
      );
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.pendingReactionType, isNull);
      expect(state.status, GameStatus.playing);
      expect(state.players[1].hand.length, 6, reason: 'Bob drew 4');
      expect(state.currentTurnIndex, 2, reason: 'Bob skipped');
      expect(state.activeColor, CardColor.blue);
    });

    test('pure wild with stacking enters the pending-penalty flow', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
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
        rules: const GameRules(pureWildFour: true, allowStacking: true),
      );
      var state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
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
  });

  group('Mercy Rule', () {
    test('absorbing a penalty to 15 cards eliminates; hand leaves play', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', bigHand(13, 'a')),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(mercyRule: true, allowStacking: true),
        pendingDrawPenalty: 2,
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].isEliminated, isTrue);
      expect(state.players[0].hand, isEmpty);
      expect(state.players[0].hasCalledUno, isFalse);
      expect(state.discardPile.length, 1, reason: 'hand not added to discard');
      expect(state.status, GameStatus.playing, reason: '2 active remain');
      expect(state.currentTurnIndex, 1);
      expect(state.lastActionDescription, contains('eliminated'));
      expect(state.lastActionDescription, contains('Alice'));
    });

    test('2-player elimination makes the other player win the round', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', bigHand(13, 'a')),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
        rules: const GameRules(mercyRule: true, allowStacking: true),
        pendingDrawPenalty: 2,
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].isEliminated, isTrue);
      expect(state.winnerId, 'p2');
      expect(state.status, GameStatus.gameOver);
      expect(state.players[1].finishRank, 1);
      expect(state.players[0].finishRank, 2, reason: 'eliminated ranks last');
      expect(state.currentTurnIndex, 1);
      expect(state.lastActionDescription, contains('Bob wins'));
    });

    test('immediate +2 target reaching 15 is eliminated and skipped', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aPlus2', CardColor.red, CardType.drawTwo),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', bigHand(13, 'b')),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(mercyRule: true),
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      expect(state.players[1].isEliminated, isTrue);
      expect(state.currentTurnIndex, 2);
      expect(state.status, GameStatus.playing);
    });

    test('7-swap giving an opponent 15 cards eliminates them; turn advances past them', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [n('a7', CardColor.red, 7), ...bigHand(15, 'a')]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', bigHand(5, 'c')),
        ],
        rules: const GameRules(mercyRule: true, allow7_0: true),
      );
      // Alice plays 7 (hand 15), swaps with lowest opponent Bob (2 cards):
      // Bob receives 15 and is eliminated; Alice receives 2.
      final state = engine.playCard(playerId: 'p1', cardId: 'a7');
      expect(state.players[1].isEliminated, isTrue);
      expect(state.players[0].hand.length, 2);
      expect(state.currentTurnIndex, 2, reason: 'eliminated Bob is skipped');
      expect(state.status, GameStatus.playing);
    });

    test('0-shift giving a player 15 cards eliminates them', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a0', CardColor.red, 0),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', bigHand(15, 'b')),
          p('p3', 'Charlie', bigHand(3, 'c')),
        ],
        rules: const GameRules(mercyRule: true, allow7_0: true),
      );
      // Shift: Alice gets Charlie's 3, Bob gets Alice's 2, Charlie gets
      // Bob's 15 and is eliminated.
      final state = engine.playCard(playerId: 'p1', cardId: 'a0');
      expect(state.players[2].isEliminated, isTrue);
      expect(state.players[0].hand.length, 3);
      expect(state.players[1].hand.length, 2);
      expect(state.currentTurnIndex, 1);
    });

    test('mercy off: 15 cards is fine', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', bigHand(13, 'a')),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
        rules: const GameRules(allowStacking: true),
        pendingDrawPenalty: 2,
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 15);
      expect(state.players[0].isEliminated, isFalse);
      expect(state.status, GameStatus.playing);
    });

    test('turn order skips eliminated players', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a8', CardColor.red, 8),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', const [], isEliminated: true),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(mercyRule: true),
      );
      expect(engine.playCard(playerId: 'p1', cardId: 'a8').currentTurnIndex, 2);
    });

    test('standard draw to 15 eliminates before any drawn-card grant', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', bigHand(14, 'a')),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(mercyRule: true),
        // Drawn red 3 would be playable, but Mercy applies first.
        drawPile: pile([n('drawn', CardColor.red, 3)]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].isEliminated, isTrue);
      expect(state.drawnCardId, isNull);
      expect(state.currentTurnIndex, 1);
    });
  });

  group('Double Play', () {
    List<Player> doublePlayers() => [
      p('p1', 'Alice', [
        n('red9', CardColor.red, 9),
        n('blue9', CardColor.blue, 9),
        n('green1', CardColor.green, 1),
      ]),
      p('p2', 'Bob', [
        n('b1', CardColor.green, 1),
        n('b2', CardColor.green, 2),
      ]),
      p('p3', 'Charlie', [
        n('c1', CardColor.yellow, 1),
        n('c2', CardColor.yellow, 2),
      ]),
    ];

    test(
      'valid pair: second card on top sets active color, turn advances once',
      () {
        final engine = makeEngine(
          players: doublePlayers(),
          rules: const GameRules(doublePlay: true),
        );
        final state = engine.playDouble(
          playerId: 'p1',
          cardId1: 'red9',
          cardId2: 'blue9',
        );
        expect(state.topDiscardCard?.id, 'blue9');
        expect(state.activeColor, CardColor.blue);
        expect(state.discardPile.map((c) => c.id).toList(), [
          'top',
          'red9',
          'blue9',
        ]);
        expect(state.currentTurnIndex, 1);
        expect(state.players[0].hand.length, 1);
        expect(state.unoVulnerablePlayerId, 'p1');
      },
    );

    test('first card may match by number, second any color', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('blue5', CardColor.blue, 5),
            n('green5', CardColor.green, 5),
            n('green1', CardColor.green, 1),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
        rules: const GameRules(doublePlay: true),
      );
      final state = engine.playDouble(
        playerId: 'p1',
        cardId1: 'blue5',
        cardId2: 'green5',
      );
      expect(state.activeColor, CardColor.green);
      expect(state.topDiscardCard?.id, 'green5');
    });

    test('double emptying the hand wins', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('red9', CardColor.red, 9),
            n('blue9', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
        rules: const GameRules(doublePlay: true),
      );
      final state = engine.playDouble(
        playerId: 'p1',
        cardId1: 'red9',
        cardId2: 'blue9',
      );
      expect(state.winnerId, 'p1');
      expect(state.status, GameStatus.gameOver);
      expect(state.topDiscardCard?.id, 'blue9');
    });

    test('invalid pairs throw StateError', () {
      const rules = GameRules(doublePlay: true);
      // Rule off.
      expect(
        () =>
            makeEngine(players: doublePlayers())
                .playDouble(playerId: 'p1', cardId1: 'red9', cardId2: 'blue9'),
        throwsStateError,
      );
      // Different numbers.
      expect(
        () => makeEngine(
          players: doublePlayers(),
          rules: rules,
        ).playDouble(playerId: 'p1', cardId1: 'red9', cardId2: 'green1'),
        throwsStateError,
      );
      // Same card twice.
      expect(
        () => makeEngine(
          players: doublePlayers(),
          rules: rules,
        ).playDouble(playerId: 'p1', cardId1: 'red9', cardId2: 'red9'),
        throwsStateError,
      );
      // Missing card.
      expect(
        () => makeEngine(
          players: doublePlayers(),
          rules: rules,
        ).playDouble(playerId: 'p1', cardId1: 'red9', cardId2: 'ghost'),
        throwsStateError,
      );
      // First card not playable (blue 9 on red 5).
      final unplayableFirst = doublePlayers();
      unplayableFirst[0] = p('p1', 'Alice', [
        n('blue9', CardColor.blue, 9),
        n('green9', CardColor.green, 9),
        n('green1', CardColor.green, 1),
      ]);
      expect(
        () => makeEngine(
          players: unplayableFirst,
          rules: rules,
        ).playDouble(playerId: 'p1', cardId1: 'blue9', cardId2: 'green9'),
        throwsStateError,
      );
      // Non-number pair.
      final actionPair = doublePlayers();
      actionPair[0] = p('p1', 'Alice', [
        act('redSkip', CardColor.red, CardType.skip),
        act('blueSkip', CardColor.blue, CardType.skip),
        n('green1', CardColor.green, 1),
      ]);
      expect(
        () => makeEngine(
          players: actionPair,
          rules: rules,
        ).playDouble(playerId: 'p1', cardId1: 'redSkip', cardId2: 'blueSkip'),
        throwsStateError,
      );
      // Pending penalty cannot be answered with a double.
      expect(
        () => makeEngine(
          players: doublePlayers(),
          rules: rules,
          pendingDrawPenalty: 2,
        ).playDouble(playerId: 'p1', cardId1: 'red9', cardId2: 'blue9'),
        throwsStateError,
      );
    });

    test('pair of 7s applies the 7-swap once when 7-0 is on', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('red7', CardColor.red, 7),
            n('blue7', CardColor.blue, 7),
            n('g1', CardColor.green, 1),
            n('g2', CardColor.green, 2),
          ]),
          p('p2', 'Bob', [n('b1', CardColor.green, 3)]),
          p('p3', 'Charlie', bigHand(3, 'c')),
        ],
        rules: const GameRules(doublePlay: true, allow7_0: true),
      );
      final state = engine.playDouble(
        playerId: 'p1',
        cardId1: 'red7',
        cardId2: 'blue7',
      );
      // Alice had 2 left, swaps with lowest opponent Bob (1 card).
      expect(state.players[0].hand.map((c) => c.id), ['b1']);
      expect(state.players[1].hand.length, 2);
      expect(state.currentTurnIndex, 1);
    });

    test('pair of 7s does not swap when 7-0 is off', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('red7', CardColor.red, 7),
            n('blue7', CardColor.blue, 7),
            n('g1', CardColor.green, 1),
            n('g2', CardColor.green, 2),
          ]),
          p('p2', 'Bob', [n('b1', CardColor.green, 3)]),
          p('p3', 'Charlie', bigHand(3, 'c')),
        ],
        rules: const GameRules(doublePlay: true),
      );
      final state = engine.playDouble(
        playerId: 'p1',
        cardId1: 'red7',
        cardId2: 'blue7',
      );
      expect(state.players[0].hand.length, 2);
      expect(state.players[1].hand.length, 1);
    });
  });

  group('Super Stack', () {
    const validator = RuleValidator();
    final topPlus2 = act('top2', CardColor.red, CardType.drawTwo);
    final topPlus4 = plus4('top4');
    final aPlus2 = act('a2', CardColor.blue, CardType.drawTwo);
    final aPlus4 = plus4('a4');

    bool can(UnoCard card, UnoCard top, GameRules rules) =>
        validator.canPlayCard(
          cardToPlay: card,
          topCard: top,
          activeColor: CardColor.red,
          pendingDrawPenalty: 2,
          rules: rules,
        );

    test(
      'validator cross-stack requires superStack, same-type requires stacking',
      () {
        const superOnly = GameRules(superStack: true);
        const stackingOnly = GameRules(allowStacking: true);
        const neither = GameRules();
        const both = GameRules(allowStacking: true, superStack: true);

        // Cross: +4 on +2 and +2 on +4.
        expect(can(aPlus4, topPlus2, superOnly), isTrue);
        expect(can(aPlus2, topPlus4, superOnly), isTrue);
        expect(can(aPlus4, topPlus2, stackingOnly), isFalse);
        expect(can(aPlus2, topPlus4, stackingOnly), isFalse);
        expect(can(aPlus4, topPlus2, neither), isFalse);
        expect(can(aPlus4, topPlus2, both), isTrue);

        // Same-type: superStack alone does not enable it.
        expect(can(aPlus2, topPlus2, superOnly), isFalse);
        expect(can(aPlus4, topPlus4, superOnly), isFalse);
        expect(can(aPlus2, topPlus2, stackingOnly), isTrue);
        expect(can(aPlus4, topPlus4, stackingOnly), isTrue);
        expect(can(aPlus2, topPlus2, neither), isFalse);
      },
    );

    test(
      'engine: +2 then cross-stacked +4 accumulates with superStack only',
      () {
        final engine = makeEngine(
          players: [
            p('p1', 'Alice', [
              act('aPlus2', CardColor.red, CardType.drawTwo),
              n('a2', CardColor.blue, 9),
              n('a3', CardColor.blue, 8),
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
          rules: const GameRules(superStack: true),
        );
        var state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
        expect(state.pendingDrawPenalty, 2);
        expect(state.currentTurnIndex, 1);
        state = engine.playCard(
          playerId: 'p2',
          cardId: 'b4',
          chosenWildColor: CardColor.green,
        );
        expect(state.pendingDrawPenalty, 6);
        expect(state.currentTurnIndex, 2);
        expect(state.pendingReactionType, isNull);
      },
    );

    test(
      'engine: same-type stack blocked with superStack only; absorb works',
      () {
        final engine = makeEngine(
          players: [
            p('p1', 'Alice', [
              act('aPlus2', CardColor.red, CardType.drawTwo),
              n('a2', CardColor.blue, 9),
              n('a3', CardColor.blue, 8),
            ]),
            p('p2', 'Bob', [
              act('bPlus2', CardColor.blue, CardType.drawTwo),
              n('b2', CardColor.green, 9),
              n('b3', CardColor.green, 8),
            ]),
            p('p3', 'Charlie', [
              n('c1', CardColor.yellow, 1),
              n('c2', CardColor.yellow, 2),
            ]),
          ],
          rules: const GameRules(superStack: true),
          drawPile: pile(fillers(2, 'pen')),
        );
        engine.playCard(playerId: 'p1', cardId: 'aPlus2');
        expect(
          () => engine.playCard(playerId: 'p2', cardId: 'bPlus2'),
          throwsStateError,
        );
        final state = engine.drawCard(playerId: 'p2');
        expect(state.players[1].hand.length, 5);
        expect(state.pendingDrawPenalty, 0);
        expect(state.currentTurnIndex, 2);
      },
    );

    test(
      'engine: +4 then cross-stacked +2 with superStack only, no challenge',
      () {
        final engine = makeEngine(
          players: [
            p('p1', 'Alice', [
              plus4('a4'),
              n('aRed', CardColor.red, 9),
              n('a3', CardColor.blue, 8),
            ]),
            p('p2', 'Bob', [
              act('bPlus2', CardColor.blue, CardType.drawTwo),
              n('b2', CardColor.green, 9),
              n('b3', CardColor.green, 8),
            ]),
            p('p3', 'Charlie', [
              n('c1', CardColor.yellow, 1),
              n('c2', CardColor.yellow, 2),
            ]),
          ],
          // Official challenge on, but Super Stack takes precedence.
          rules: const GameRules(superStack: true, officialChallengeRule: true),
        );
        var state = engine.playCard(
          playerId: 'p1',
          cardId: 'a4',
          chosenWildColor: CardColor.blue,
        );
        expect(state.pendingReactionType, isNull);
        expect(state.pendingDrawPenalty, 4);
        state = engine.playCard(playerId: 'p2', cardId: 'bPlus2');
        expect(state.pendingDrawPenalty, 6);
        expect(state.currentTurnIndex, 2);
      },
    );
  });

  group('Safe UNO', () {
    GameEngine aliceAtOne({
      required bool safe,
      List<UnoCard> drawPile = const [],
    }) {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('red8', CardColor.red, 8),
            n('blue9', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.blue, 2),
            n('b2', CardColor.green, 3),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.green, 4),
            n('c2', CardColor.yellow, 6),
          ]),
        ],
        rules: GameRules(safeUno: safe),
        drawPile: drawPile,
      );
      engine.playCard(playerId: 'p1', cardId: 'red8');
      return engine;
    }

    test('grace counter blocks catch until one completed action passes', () {
      final engine = aliceAtOne(
        safe: true,
        drawPile: pile([
          n('bobDraw', CardColor.blue, 7), // unplayable on red 8
          ...fillers(2, 'pen'),
        ]),
      );
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      expect(engine.state.unoCatchableAfterActions, 1);

      final before = engine.state;
      final blocked = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(identical(blocked, before), isTrue);
      expect(blocked.players[0].hand.length, 1);

      // Bob completes an action (draws unplayable): grace consumed,
      // window stays open and catching is now valid.
      engine.drawCard(playerId: 'p2');
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      expect(engine.state.unoCatchableAfterActions, 0);
      expect(engine.state.currentTurnIndex, 2);

      final caught = engine.catchUno(challengerId: 'p3', targetPlayerId: 'p1');
      expect(caught.players[0].hand.length, 3);
      expect(caught.unoVulnerablePlayerId, isNull);
      expect(caught.unoCatchableAfterActions, 0);
    });

    test('window closes after the following completed action', () {
      final engine = aliceAtOne(
        safe: true,
        drawPile: pile([
          n('bobDraw', CardColor.blue, 7),
          n('charlieDraw', CardColor.blue, 6),
          ...fillers(2, 'pen'),
        ]),
      );
      engine.drawCard(playerId: 'p2'); // grace consumed
      expect(engine.state.unoCatchableAfterActions, 0);
      engine.drawCard(playerId: 'p3'); // following action closes window
      expect(engine.state.unoVulnerablePlayerId, isNull);
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 1);
    });

    test('safe off: counter 0 and catch is immediate (Phase 1)', () {
      final engine = aliceAtOne(safe: false, drawPile: pile(fillers(2, 'pen')));
      expect(engine.state.unoCatchableAfterActions, 0);
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 3);
    });

    test('calling UNO during grace closes the window', () {
      final engine = aliceAtOne(safe: true, drawPile: pile(fillers(2, 'pen')));
      engine.callUno(playerId: 'p1');
      expect(engine.state.unoVulnerablePlayerId, isNull);
      expect(engine.state.unoCatchableAfterActions, 0);
      expect(
        engine
            .catchUno(challengerId: 'p2', targetPlayerId: 'p1')
            .players[0]
            .hand
            .length,
        1,
      );
    });

    test('grace is preserved during a drawn-card grant, consumed by pass', () {
      final engine = aliceAtOne(
        safe: true,
        drawPile: pile([n('bobDraw', CardColor.red, 3), ...fillers(2, 'pen')]),
      );
      engine.drawCard(playerId: 'p2'); // playable grant, turn stays
      expect(engine.state.drawnCardId, 'bobDraw');
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      expect(engine.state.unoCatchableAfterActions, 1);
      expect(
        engine
            .catchUno(challengerId: 'p3', targetPlayerId: 'p1')
            .players[0]
            .hand
            .length,
        1,
        reason: 'still in grace during the grant',
      );

      engine.passTurn(playerId: 'p2');
      expect(engine.state.unoCatchableAfterActions, 0);
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      final caught = engine.catchUno(challengerId: 'p3', targetPlayerId: 'p1');
      expect(caught.players[0].hand.length, 3);
    });
  });

  group('Reverse Deflection', () {
    GameEngine deflectEngine({
      bool ruleOn = true,
      bool aliceHasReverse = false,
      bool stacking = false,
      List<UnoCard> drawPile = const [],
    }) {
      return makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aPlus2', CardColor.red, CardType.drawTwo),
            if (aliceHasReverse) act('aRev', CardColor.green, CardType.reverse),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', [
            act('bRev', CardColor.blue, CardType.reverse),
            act('bPlus2', CardColor.blue, CardType.drawTwo),
            n('b3', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: GameRules(reverseDeflection: ruleOn, allowStacking: stacking),
        drawPile: drawPile,
      );
    }

    test(
      'window opens instead of immediate penalty; normal actions blocked',
      () {
        final engine = deflectEngine();
        final state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
        expect(state.pendingReactionType, 'reverseDeflection');
        expect(state.pendingReactionPlayerId, 'p2');
        expect(state.pendingReactionSourceId, 'p1');
        expect(state.pendingDrawPenalty, 2);
        expect(state.currentTurnIndex, 1);
        expect(state.players[1].hand.length, 3, reason: 'no cards drawn yet');

        expect(() => engine.drawCard(playerId: 'p2'), throwsStateError);
        expect(
          () => engine.playCard(playerId: 'p2', cardId: 'bPlus2'),
          throwsStateError,
        );
        expect(
          () => engine.reactToPending(playerId: 'p2', cardId: 'bPlus2'),
          throwsStateError,
          reason: 'reaction card must be a Reverse',
        );
      },
    );

    test('decline resumes normal penalty flow for the reactor', () {
      final engine = deflectEngine(drawPile: pile(fillers(2, 'pen')));
      engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      var state = engine.declineReaction(playerId: 'p2');
      expect(state.pendingReactionType, isNull);
      expect(state.pendingDrawPenalty, 2);
      expect(state.currentTurnIndex, 1);

      state = engine.drawCard(playerId: 'p2');
      expect(state.players[1].hand.length, 5);
      expect(state.pendingDrawPenalty, 0);
      expect(state.currentTurnIndex, 2);
    });

    test('decline with stacking lets the reactor stack instead', () {
      final engine = deflectEngine(stacking: true);
      engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      engine.declineReaction(playerId: 'p2');
      final state = engine.playCard(playerId: 'p2', cardId: 'bPlus2');
      expect(state.pendingDrawPenalty, 4);
      expect(state.currentTurnIndex, 2);
    });

    test('react flips direction and retargets the attacker', () {
      final engine = deflectEngine(drawPile: pile(fillers(2, 'pen')));
      engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      var state = engine.reactToPending(playerId: 'p2', cardId: 'bRev');
      expect(state.playDirection, -1);
      expect(state.topDiscardCard?.id, 'bRev');
      expect(state.activeColor, CardColor.blue);
      expect(state.pendingReactionType, isNull);
      expect(state.pendingDrawPenalty, 2);
      expect(state.currentTurnIndex, 0, reason: 'attacker faces the penalty');

      state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 4);
      expect(state.pendingDrawPenalty, 0);
      expect(state.currentTurnIndex, 2, reason: 'next in flipped direction');
    });

    test('deflection chains back when the attacker holds a Reverse', () {
      final engine = deflectEngine(
        aliceHasReverse: true,
        drawPile: pile(fillers(2, 'pen')),
      );
      engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      var state = engine.reactToPending(playerId: 'p2', cardId: 'bRev');
      expect(state.pendingReactionType, 'reverseDeflection');
      expect(state.pendingReactionPlayerId, 'p1');
      expect(state.pendingReactionSourceId, 'p2');
      expect(state.currentTurnIndex, 0);
      expect(state.playDirection, -1);

      state = engine.reactToPending(playerId: 'p1', cardId: 'aRev');
      expect(state.pendingReactionType, isNull);
      expect(state.playDirection, 1);
      expect(state.currentTurnIndex, 1, reason: 'penalty back on Bob');
      expect(state.pendingDrawPenalty, 2);

      state = engine.drawCard(playerId: 'p2');
      expect(state.players[1].hand.length, 4);
      expect(state.currentTurnIndex, 2);
    });

    test('attacker may stack after a deflection when stacking is on', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aPlus2', CardColor.red, CardType.drawTwo),
            act('aPlus2b', CardColor.green, CardType.drawTwo),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', [
            act('bRev', CardColor.blue, CardType.reverse),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(reverseDeflection: true, allowStacking: true),
      );
      engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      engine.reactToPending(playerId: 'p2', cardId: 'bRev');
      // Top card is now a Reverse; stacking a +2 on the pending penalty
      // is still allowed.
      final state = engine.playCard(playerId: 'p1', cardId: 'aPlus2b');
      expect(state.pendingDrawPenalty, 4);
      expect(state.currentTurnIndex, 2, reason: 'next in flipped direction');
    });

    test('pure wild +4 can be deflected (no challenge window)', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            plus4('a4'),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
          ]),
          p('p2', 'Bob', [
            act('bRev', CardColor.blue, CardType.reverse),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(pureWildFour: true, reverseDeflection: true),
        drawPile: pile(fillers(4, 'pen')),
      );
      var state = engine.playCard(
        playerId: 'p1',
        cardId: 'a4',
        chosenWildColor: CardColor.blue,
      );
      expect(state.pendingReactionType, 'reverseDeflection');
      expect(state.pendingDrawPenalty, 4);

      state = engine.reactToPending(playerId: 'p2', cardId: 'bRev');
      expect(state.currentTurnIndex, 0);
      expect(state.pendingDrawPenalty, 4);

      state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 6);
      expect(state.currentTurnIndex, 2);
    });

    test('no Reverse in target hand: penalty applies immediately', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            act('aPlus2', CardColor.red, CardType.drawTwo),
            n('a2', CardColor.blue, 9),
            n('a3', CardColor.blue, 8),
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
        rules: const GameRules(reverseDeflection: true),
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      expect(state.pendingReactionType, isNull);
      expect(state.players[1].hand.length, 4);
      expect(state.currentTurnIndex, 2);
    });

    test('rule off: penalty applies immediately even with a Reverse held', () {
      final engine = deflectEngine(
        ruleOn: false,
        drawPile: pile(fillers(2, 'pen')),
      );
      final state = engine.playCard(playerId: 'p1', cardId: 'aPlus2');
      expect(state.pendingReactionType, isNull);
      expect(state.players[1].hand.length, 5);
      expect(state.currentTurnIndex, 2);
    });
  });

  group('Blind Mystery Draw (forcePlayDrawn)', () {
    List<Player> forcePlayers() => [
      p('p1', 'Alice', [
        n('a1', CardColor.blue, 9),
        n('a2', CardColor.green, 9),
      ]),
      p('p2', 'Bob', [
        n('b1', CardColor.green, 1),
        n('b2', CardColor.green, 2),
      ]),
      p('p3', 'Charlie', [
        n('c1', CardColor.yellow, 1),
        n('c2', CardColor.yellow, 2),
      ]),
    ];

    test('playable drawn number card auto-plays immediately', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(forcePlayDrawn: true),
        drawPile: pile([n('drawn', CardColor.red, 3)]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.topDiscardCard?.id, 'drawn');
      expect(state.players[0].hand.length, 2);
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
      expect(state.drawnCardMustPlay, isFalse);
      expect(state.lastActionDescription, contains('auto-played'));
    });

    test('auto-played Skip applies its effect', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(forcePlayDrawn: true),
        drawPile: pile([act('drawn', CardColor.red, CardType.skip)]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.topDiscardCard?.id, 'drawn');
      expect(state.currentTurnIndex, 2, reason: 'Bob skipped');
    });

    test('auto-played +2 applies its penalty', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(forcePlayDrawn: true),
        drawPile: pile([
          act('drawn', CardColor.red, CardType.drawTwo),
          ...fillers(2, 'pen'),
        ]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[1].hand.length, 4, reason: 'Bob drew 2');
      expect(state.currentTurnIndex, 2, reason: 'Bob skipped');
    });

    test('drawn wild must be played; passing and other cards throw', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(forcePlayDrawn: true),
        drawPile: pile([wild('drawnWild')]),
      );
      var state = engine.drawCard(playerId: 'p1');
      expect(state.drawnCardId, 'drawnWild');
      expect(state.drawnCardMustPlay, isTrue);
      expect(state.currentTurnIndex, 0);

      expect(() => engine.passTurn(playerId: 'p1'), throwsStateError);
      expect(
        () => engine.playCard(playerId: 'p1', cardId: 'a1'),
        throwsStateError,
      );

      state = engine.playCard(playerId: 'p1', cardId: 'drawnWild');
      expect(state.status, GameStatus.colorSelectionPending);
      expect(state.drawnCardMustPlay, isTrue);

      state = engine.playCard(
        playerId: 'p1',
        cardId: 'drawnWild',
        chosenWildColor: CardColor.green,
      );
      expect(state.activeColor, CardColor.green);
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
      expect(state.drawnCardMustPlay, isFalse);
    });

    test('unplayable drawn card advances the turn as before', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(forcePlayDrawn: true),
        drawPile: pile([n('drawn', CardColor.blue, 7)]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 3);
      expect(state.currentTurnIndex, 1);
      expect(state.topDiscardCard?.id, 'top');
    });

    test('force off: playable drawn card is a grant that may pass', () {
      final engine = makeEngine(
        players: forcePlayers(),
        drawPile: pile([n('drawn', CardColor.red, 3)]),
      );
      var state = engine.drawCard(playerId: 'p1');
      expect(state.drawnCardId, 'drawn');
      expect(state.drawnCardMustPlay, isFalse);
      expect(state.currentTurnIndex, 0);
      state = engine.passTurn(playerId: 'p1');
      expect(state.currentTurnIndex, 1);
    });

    test('drawUntilMatch + force: keep drawing, then auto-play the match', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(drawUntilMatch: true, forcePlayDrawn: true),
        drawPile: pile([
          n('firstDraw', CardColor.blue, 7), // unplayable on red 5
          n('secondDraw', CardColor.red, 3), // playable: auto-plays
        ]),
      );
      var state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 0, reason: 'keep drawing');
      expect(state.players[0].hand.length, 3);
      expect(state.topDiscardCard?.id, 'top');

      state = engine.drawCard(playerId: 'p1');
      expect(state.topDiscardCard?.id, 'secondDraw');
      expect(state.currentTurnIndex, 1);
      expect(state.players[0].hand.length, 3);
    });

    test('drawUntilMatch + force: drawn wild must be played', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(drawUntilMatch: true, forcePlayDrawn: true),
        drawPile: pile([wild('drawnWild')]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.drawnCardId, 'drawnWild');
      expect(state.drawnCardMustPlay, isTrue);
      expect(() => engine.passTurn(playerId: 'p1'), throwsStateError);
    });

    test('penalty draws never auto-play', () {
      final engine = makeEngine(
        players: forcePlayers(),
        rules: const GameRules(forcePlayDrawn: true, allowStacking: true),
        pendingDrawPenalty: 2,
        drawPile: pile([
          n('penRed', CardColor.red, 3),
          n('pen2', CardColor.green, 1),
        ]),
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 4);
      expect(state.topDiscardCard?.id, 'top');
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
    });
  });

  group('Monopoly Color Lock', () {
    test(
      'wild choice locks color for 2 completed actions, forcing active color',
      () {
        final engine = makeEngine(
          players: [
            p('p1', 'Alice', [
              wild('aWild'),
              n('a2', CardColor.red, 9),
              n('a3', CardColor.blue, 9),
            ]),
            p('p2', 'Bob', [
              n('b8', CardColor.blue, 8),
              n('b2', CardColor.green, 9),
              n('b3', CardColor.green, 7),
            ]),
            p('p3', 'Charlie', [
              n('c8', CardColor.green, 8),
              n('c2', CardColor.yellow, 9),
              n('c3', CardColor.yellow, 7),
            ]),
          ],
          rules: const GameRules(monopolyColor: true),
        );
        var state = engine.playCard(
          playerId: 'p1',
          cardId: 'aWild',
          chosenWildColor: CardColor.blue,
        );
        expect(state.activeColor, CardColor.blue);
        expect(state.colorLockColor, CardColor.blue);
        expect(state.colorLockTurnsRemaining, 2);
        expect(state.currentTurnIndex, 1);

        state = engine.playCard(playerId: 'p2', cardId: 'b8');
        expect(state.activeColor, CardColor.blue);
        expect(state.colorLockTurnsRemaining, 1);
        expect(state.currentTurnIndex, 2);

        // Green 8 matches by number, but the lock forces active back to blue
        // and then expires.
        state = engine.playCard(playerId: 'p3', cardId: 'c8');
        expect(state.topDiscardCard?.id, 'c8');
        expect(state.activeColor, CardColor.blue);
        expect(state.colorLockTurnsRemaining, 0);
        expect(state.colorLockColor, isNull);
        expect(state.currentTurnIndex, 0);
      },
    );

    test('wild during lock is forced to lock color and does not refresh', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            wild('aWild'),
            n('a2', CardColor.red, 9),
            n('a3', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            wild('bWild'),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 7),
          ]),
          p('p3', 'Charlie', [
            n('c8', CardColor.blue, 8),
            n('c2', CardColor.yellow, 9),
            n('c3', CardColor.yellow, 7),
          ]),
        ],
        rules: const GameRules(monopolyColor: true),
      );
      engine.playCard(
        playerId: 'p1',
        cardId: 'aWild',
        chosenWildColor: CardColor.blue,
      );
      // Bob tries to choose green; the lock forces blue and decrements.
      var state = engine.playCard(
        playerId: 'p2',
        cardId: 'bWild',
        chosenWildColor: CardColor.green,
      );
      expect(state.activeColor, CardColor.blue);
      expect(state.colorLockColor, CardColor.blue);
      expect(state.colorLockTurnsRemaining, 1);
      expect(state.status, GameStatus.playing);

      // Charlie's blue 8 is the second locked action; the lock expires.
      state = engine.playCard(playerId: 'p3', cardId: 'c8');
      expect(state.colorLockTurnsRemaining, 0);
    });

    test('wild with no chosen color under lock completes immediately', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            wild('aWild'),
            n('a2', CardColor.red, 9),
            n('a3', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            wild('bWild'),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 7),
          ]),
        ],
        rules: const GameRules(monopolyColor: true),
      );
      engine.playCard(
        playerId: 'p1',
        cardId: 'aWild',
        chosenWildColor: CardColor.blue,
      );
      final state = engine.playCard(playerId: 'p2', cardId: 'bWild');
      expect(state.status, GameStatus.playing);
      expect(state.activeColor, CardColor.blue);
      expect(state.colorLockTurnsRemaining, 1);
      expect(state.currentTurnIndex, 0);
    });

    test('after expiry the next wild sets a new lock', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            wild('aWild'),
            wild('aWild2'),
            n('a3', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b8', CardColor.blue, 8),
            n('b2', CardColor.green, 9),
            n('b3', CardColor.green, 7),
          ]),
          p('p3', 'Charlie', [
            n('c8', CardColor.green, 8),
            n('c2', CardColor.yellow, 9),
            n('c3', CardColor.yellow, 7),
          ]),
        ],
        rules: const GameRules(monopolyColor: true),
      );
      engine.playCard(
        playerId: 'p1',
        cardId: 'aWild',
        chosenWildColor: CardColor.blue,
      );
      engine.playCard(playerId: 'p2', cardId: 'b8');
      engine.playCard(playerId: 'p3', cardId: 'c8'); // lock expires
      expect(engine.state.colorLockTurnsRemaining, 0);
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'aWild2',
        chosenWildColor: CardColor.green,
      );
      expect(state.activeColor, CardColor.green);
      expect(state.colorLockColor, CardColor.green);
      expect(state.colorLockTurnsRemaining, 2);
    });

    test('monopoly off: wild choice sets no lock', () {
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            wild('aWild'),
            n('a2', CardColor.red, 9),
            n('a3', CardColor.blue, 9),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 1),
            n('b2', CardColor.green, 2),
          ]),
        ],
      );
      final state = engine.playCard(
        playerId: 'p1',
        cardId: 'aWild',
        chosenWildColor: CardColor.blue,
      );
      expect(state.activeColor, CardColor.blue);
      expect(state.colorLockColor, isNull);
      expect(state.colorLockTurnsRemaining, 0);
    });

    test('draw and pass decrement the lock once per completed action', () {
      final topBlue5 = n('top', CardColor.blue, 5);
      final engine = makeEngine(
        players: [
          p('p1', 'Alice', [
            n('a1', CardColor.green, 9),
            n('a2', CardColor.green, 8),
          ]),
          p('p2', 'Bob', [
            n('b1', CardColor.green, 9),
            n('b2', CardColor.green, 8),
          ]),
          p('p3', 'Charlie', [
            n('c1', CardColor.yellow, 1),
            n('c2', CardColor.yellow, 2),
          ]),
        ],
        rules: const GameRules(monopolyColor: true),
        top: topBlue5,
        activeColor: CardColor.blue,
        colorLockColor: CardColor.blue,
        colorLockTurnsRemaining: 2,
        drawPile: pile([
          n('aliceDraw', CardColor.green, 7), // unplayable on blue 5
          n('bobDraw', CardColor.blue, 3), // playable grant
        ]),
      );
      var state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 1);
      expect(state.colorLockTurnsRemaining, 1);
      expect(state.activeColor, CardColor.blue);

      state = engine.drawCard(playerId: 'p2');
      expect(state.drawnCardId, 'bobDraw');
      expect(
        state.colorLockTurnsRemaining,
        1,
        reason: 'grant is not completed',
      );

      state = engine.passTurn(playerId: 'p2');
      expect(state.colorLockTurnsRemaining, 0);
      expect(state.colorLockColor, isNull);
      expect(state.activeColor, CardColor.blue);
    });
  });

  group('BotAi house-rule helpers', () {
    test('bot plays a double pair when Double Play is on', () {
      final decision = BotAi(seed: 1).makeMove(
        botHand: [
          n('red9', CardColor.red, 9),
          n('blue9', CardColor.blue, 9),
          n('green1', CardColor.green, 1),
        ],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(doublePlay: true),
      );
      expect(decision.isDoublePlay, isTrue);
      expect(decision.cardToPlay?.id, 'red9');
      expect(decision.secondCardToPlay?.id, 'blue9');
      expect(decision.shouldDraw, isFalse);
    });

    test('bot does not double when the rule is off', () {
      final decision = BotAi(seed: 1).makeMove(
        botHand: [
          n('red9', CardColor.red, 9),
          n('blue9', CardColor.blue, 9),
          n('green1', CardColor.green, 1),
        ],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(),
      );
      expect(decision.isDoublePlay, isFalse);
      expect(decision.cardToPlay?.id, 'red9');
    });

    test('jump-in candidate only when rule on and card identical', () {
      final bot = BotAi(seed: 1);
      final hand = [n('jump', CardColor.red, 5), n('other', CardColor.blue, 9)];
      expect(
        bot
            .jumpInCandidate(
              botHand: hand,
              topDiscardCard: topRed5,
              rules: const GameRules(allowJumpIn: true),
            )
            ?.id,
        'jump',
      );
      expect(
        bot.jumpInCandidate(
          botHand: hand,
          topDiscardCard: topRed5,
          rules: const GameRules(),
        ),
        isNull,
      );
      expect(
        bot.jumpInCandidate(
          botHand: [wild('w1')],
          topDiscardCard: wild('topWild'),
          rules: const GameRules(allowJumpIn: true),
        ),
        isNull,
      );
    });

    test('reaction card helpers find Skip/Reverse or null', () {
      final bot = BotAi(seed: 1);
      final hand = [
        n('n1', CardColor.red, 5),
        act('skip1', CardColor.blue, CardType.skip),
        act('rev1', CardColor.green, CardType.reverse),
      ];
      expect(bot.skipBounceCard(hand)?.id, 'skip1');
      expect(bot.reverseDeflectionCard(hand)?.id, 'rev1');
      expect(bot.skipBounceCard([n('n1', CardColor.red, 5)]), isNull);
      expect(bot.reverseDeflectionCard([n('n1', CardColor.red, 5)]), isNull);
    });

    test('challenge heuristic', () {
      final bot = BotAi(seed: 1);
      expect(
        bot.shouldChallengeWildFour(botHandSize: 5, sourceHandSize: 1),
        isTrue,
      );
      expect(
        bot.shouldChallengeWildFour(botHandSize: 5, sourceHandSize: 7),
        isTrue,
      );
      expect(
        bot.shouldChallengeWildFour(botHandSize: 5, sourceHandSize: 3),
        isFalse,
      );
      expect(
        bot.shouldChallengeWildFour(
          botHandSize: 11,
          sourceHandSize: 3,
          mercyRule: true,
        ),
        isTrue,
      );
    });

    test('bot never chooses an illegal +4 when legality is enforced', () {
      final decision = BotAi(seed: 1).makeMove(
        botHand: [plus4('b4'), n('red9', CardColor.red, 9)],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(officialChallengeRule: false),
      );
      // Red 9 is playable and legal; the +4 is not chosen.
      expect(decision.cardToPlay?.id, 'red9');

      final drawDecision = BotAi(seed: 1).makeMove(
        botHand: [plus4('b4'), n('red9', CardColor.red, 9)],
        topDiscardCard: n('topBlue5', CardColor.blue, 5),
        activeColor: CardColor.blue,
        pendingDrawPenalty: 0,
        rules: const GameRules(officialChallengeRule: false),
      );
      // Holding no blue... red 9 does not match blue 5, +4 is legal here
      // because the bot holds no blue card.
      expect(drawDecision.cardToPlay?.id, 'b4');
    });

    test('bot must-play drawn wild uses the locked color and never passes', () {
      final decision = BotAi(seed: 1).makeMove(
        botHand: [wild('drawnWild'), n('red9', CardColor.red, 9)],
        topDiscardCard: topRed5,
        activeColor: CardColor.blue,
        pendingDrawPenalty: 0,
        rules: const GameRules(forcePlayDrawn: true, monopolyColor: true),
        drawnCardId: 'drawnWild',
        drawnCardMustPlay: true,
        colorLockColor: CardColor.blue,
      );
      expect(decision.cardToPlay?.id, 'drawnWild');
      expect(decision.chosenWildColor, CardColor.blue);
      expect(decision.shouldPass, isFalse);
    });
  });
}
