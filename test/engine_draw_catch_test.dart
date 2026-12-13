import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/engine/bot_ai.dart';
import 'package:uno_game/engine/game_engine.dart';
import 'package:uno_game/models/card_color.dart';
import 'package:uno_game/models/card_type.dart';
import 'package:uno_game/models/game_rules.dart';
import 'package:uno_game/models/game_state.dart';
import 'package:uno_game/models/player.dart';
import 'package:uno_game/models/uno_card.dart';

UnoCard numCard(String id, CardColor color, int value) =>
    UnoCard(id: id, color: color, type: CardType.number, numberValue: value);

final topRed5 = numCard('top', CardColor.red, 5);

/// Deterministic engine: top card red 5, red active, p1 to move.
/// Note DeckManager.draw takes from the END of [drawPile], so the last
/// element is drawn first.
GameEngine makeEngine({
  required List<Player> players,
  List<UnoCard> drawPile = const [],
  GameRules rules = const GameRules(),
  int pendingDrawPenalty = 0,
  int currentTurnIndex = 0,
  int playDirection = 1,
}) {
  return GameEngine(
    initialState: GameState(
      gameId: 'g1',
      status: GameStatus.playing,
      rules: rules,
      players: players,
      currentTurnIndex: currentTurnIndex,
      playDirection: playDirection,
      activeColor: CardColor.red,
      topDiscardCard: topRed5,
      drawPile: List.of(drawPile),
      discardPile: [topRed5],
      pendingDrawPenalty: pendingDrawPenalty,
    ),
  );
}

Player player(String id, String name, List<UnoCard> hand) =>
    Player(id: id, name: name, hand: hand);

void main() {
  group('Standard draw-and-play (H-03)', () {
    test('playable drawn card keeps turn and only it may be played', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [
            numCard('red9', CardColor.red, 9),
            numCard('blue9', CardColor.blue, 9),
          ]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        drawPile: [
          numCard('filler', CardColor.green, 1),
          numCard('drawn', CardColor.red, 3),
        ],
      );

      final drawn = engine.drawCard(playerId: 'p1');
      expect(drawn.currentTurnIndex, 0, reason: 'turn stays with drawer');
      expect(drawn.drawnCardId, 'drawn');
      expect(drawn.players[0].hand.length, 3);
      expect(drawn.lastActionDescription, contains('playable'));
      expect(drawn.lastActionDescription, contains('pass'));

      // Even another playable card (red9) may not be played now.
      expect(
        () => engine.playCard(playerId: 'p1', cardId: 'red9'),
        throwsStateError,
      );
      // Drawing again is also illegal while the drawn card is pending.
      expect(() => engine.drawCard(playerId: 'p1'), throwsStateError);
      expect(engine.state.drawnCardId, 'drawn');

      final played = engine.playCard(playerId: 'p1', cardId: 'drawn');
      expect(played.currentTurnIndex, 1);
      expect(played.drawnCardId, isNull);
      expect(played.topDiscardCard?.id, 'drawn');
      expect(played.players[0].hand.length, 2);
    });

    test('pass after drawing a playable card advances the turn', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
          player('p3', 'Charlie', [numCard('c1', CardColor.green, 1)]),
        ],
        drawPile: [numCard('drawn', CardColor.red, 3)],
      );
      engine.drawCard(playerId: 'p1');
      expect(engine.state.drawnCardId, 'drawn');

      // Only the current player may pass.
      expect(() => engine.passTurn(playerId: 'p2'), throwsStateError);

      final passed = engine.passTurn(playerId: 'p1');
      expect(passed.currentTurnIndex, 1);
      expect(passed.drawnCardId, isNull);
      expect(passed.lastActionDescription, 'Alice passed');
      expect(
        passed.players[0].hand.map((c) => c.id),
        containsAll(['blue9', 'drawn']),
      );
    });

    test('pass respects play direction', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
          player('p3', 'Charlie', [numCard('c1', CardColor.green, 1)]),
        ],
        drawPile: [numCard('drawn', CardColor.red, 3)],
        playDirection: -1,
      );
      engine.drawCard(playerId: 'p1');
      expect(engine.passTurn(playerId: 'p1').currentTurnIndex, 2);
    });

    test('pass with no drawn card pending throws', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
      );
      expect(() => engine.passTurn(playerId: 'p1'), throwsStateError);
    });

    test('unplayable drawn card advances turn with no grant', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        // Blue 7 does not match red 5.
        drawPile: [numCard('drawn', CardColor.blue, 7)],
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
      expect(state.players[0].hand.length, 2);
    });

    test('empty deck: no card drawn, turn passes as before', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        drawPile: const [],
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
      expect(state.players[0].hand.length, 1);
    });

    test('penalty draw grants no play even if a drawn card is playable', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        pendingDrawPenalty: 2,
        // Drawn last-first: red3 (playable) then green1.
        drawPile: [
          numCard('green1', CardColor.green, 1),
          numCard('red3', CardColor.red, 3),
        ],
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.players[0].hand.length, 3);
      expect(state.pendingDrawPenalty, 0);
      expect(state.currentTurnIndex, 1);
      expect(state.drawnCardId, isNull);
    });

    test('drawUntilMatch keeps old behavior and grants no drawnCardId', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        rules: const GameRules(drawUntilMatch: true),
        drawPile: [numCard('drawn', CardColor.red, 3)],
      );
      final state = engine.drawCard(playerId: 'p1');
      expect(state.currentTurnIndex, 0, reason: 'turn stays (existing rule)');
      expect(state.drawnCardId, isNull);
    });

    test('drawn wild: color selection keeps grant, completing clears it', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('red9', CardColor.red, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        drawPile: [
          const UnoCard(
            id: 'drawnWild',
            color: CardColor.wild,
            type: CardType.wild,
          ),
        ],
      );
      engine.drawCard(playerId: 'p1');
      expect(engine.state.drawnCardId, 'drawnWild');

      final pending = engine.playCard(playerId: 'p1', cardId: 'drawnWild');
      expect(pending.status, GameStatus.colorSelectionPending);
      expect(
        pending.drawnCardId,
        'drawnWild',
        reason: 'grant survives until the play completes',
      );
      expect(
        () => engine.playCard(playerId: 'p1', cardId: 'red9'),
        throwsStateError,
      );

      final played = engine.playCard(
        playerId: 'p1',
        cardId: 'drawnWild',
        chosenWildColor: CardColor.green,
      );
      expect(played.status, GameStatus.playing);
      expect(played.activeColor, CardColor.green);
      expect(played.drawnCardId, isNull);
      expect(played.currentTurnIndex, 1);
    });
  });

  group('UNO catch window (H-05)', () {
    /// Alice plays down to 1 card without calling UNO; Bob to move.
    GameEngine aliceAtOne({List<UnoCard> drawPile = const []}) {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [
            numCard('red8', CardColor.red, 8),
            numCard('blue9', CardColor.blue, 9),
          ]),
          player('p2', 'Bob', [
            numCard('blue2', CardColor.blue, 2),
            numCard('green3', CardColor.green, 3),
          ]),
          player('p3', 'Charlie', [
            numCard('green4', CardColor.green, 4),
            numCard('yellow6', CardColor.yellow, 6),
          ]),
        ],
        drawPile: drawPile,
      );
      engine.playCard(playerId: 'p1', cardId: 'red8');
      return engine;
    }

    test('playing down to 1 without calling opens the window', () {
      final engine = aliceAtOne();
      expect(engine.state.players[0].hand.length, 1);
      expect(engine.state.unoVulnerablePlayerId, 'p1');
      expect(engine.state.currentTurnIndex, 1);
    });

    test('valid catch inside the window applies +2 and closes it', () {
      final engine = aliceAtOne(
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
        ],
      );
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 3);
      expect(state.unoVulnerablePlayerId, isNull);
    });

    test('unknown challenger cannot catch', () {
      final engine = aliceAtOne(
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
        ],
      );
      final before = engine.state;
      final state = engine.catchUno(
        challengerId: 'ghost',
        targetPlayerId: 'p1',
      );
      expect(identical(state, before), isTrue);
      expect(state.players[0].hand.length, 1);
    });

    test('self-catch is invalid', () {
      final engine = aliceAtOne(
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
        ],
      );
      final state = engine.catchUno(challengerId: 'p1', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 1);
      expect(state.unoVulnerablePlayerId, 'p1');
    });

    test('calling UNO closes the window; later catch is invalid', () {
      final engine = aliceAtOne(
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
        ],
      );
      engine.callUno(playerId: 'p1');
      expect(engine.state.players[0].hasCalledUno, isTrue);
      expect(engine.state.unoVulnerablePlayerId, isNull);

      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 1);
    });

    test('window closes once the next player completes an action', () {
      // Bob draws an unplayable card (blue 7 vs red 8): his completed
      // action closes Alice's window even though she still holds 1 card.
      final engine = aliceAtOne(
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
          numCard('bobDraw', CardColor.blue, 7),
        ],
      );
      engine.drawCard(playerId: 'p2');
      expect(engine.state.unoVulnerablePlayerId, isNull);
      expect(engine.state.players[0].hand.length, 1);

      final state = engine.catchUno(challengerId: 'p3', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 1);
    });

    test('player at 1 card with no open window cannot be caught', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
          player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
        ],
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
        ],
      );
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 1);
    });

    test('catch is still allowed while wild color selection is pending', () {
      final engine = makeEngine(
        players: [
          player('p1', 'Alice', [
            numCard('red8', CardColor.red, 8),
            numCard('blue9', CardColor.blue, 9),
          ]),
          player('p2', 'Bob', [
            const UnoCard(
              id: 'wild',
              color: CardColor.wild,
              type: CardType.wild,
            ),
            numCard('blue2', CardColor.blue, 2),
          ]),
          player('p3', 'Charlie', [numCard('green4', CardColor.green, 4)]),
        ],
        drawPile: [
          numCard('pen1', CardColor.blue, 1),
          numCard('pen2', CardColor.blue, 2),
        ],
      );
      engine.playCard(playerId: 'p1', cardId: 'red8');
      final pending = engine.playCard(playerId: 'p2', cardId: 'wild');
      expect(pending.status, GameStatus.colorSelectionPending);
      expect(
        pending.unoVulnerablePlayerId,
        'p1',
        reason: 'incomplete action does not close the window',
      );

      final state = engine.catchUno(challengerId: 'p3', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 3);
      expect(state.unoVulnerablePlayerId, isNull);
    });

    test('catch outside playing status is invalid', () {
      final engine = GameEngine(
        initialState: GameState(
          gameId: 'g1',
          status: GameStatus.roundOver,
          players: [
            player('p1', 'Alice', [numCard('blue9', CardColor.blue, 9)]),
            player('p2', 'Bob', [numCard('b1', CardColor.blue, 1)]),
          ],
          unoVulnerablePlayerId: 'p1',
          drawPile: [
            numCard('pen1', CardColor.blue, 1),
            numCard('pen2', CardColor.blue, 2),
          ],
        ),
      );
      final state = engine.catchUno(challengerId: 'p2', targetPlayerId: 'p1');
      expect(state.players[0].hand.length, 1);
    });
  });

  group('BotAi drawn-card restriction', () {
    test('bot plays only the drawn card, not another playable card', () {
      final decision = BotAi(seed: 1).makeMove(
        botHand: [
          numCard('red9', CardColor.red, 9),
          numCard('drawn', CardColor.red, 3),
        ],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(),
        drawnCardId: 'drawn',
      );
      expect(decision.cardToPlay?.id, 'drawn');
      expect(decision.shouldDraw, isFalse);
      expect(decision.shouldPass, isFalse);
    });

    test('bot passes rather than drawing when drawn card is unplayable', () {
      final decision = BotAi(seed: 1).makeMove(
        botHand: [numCard('drawn', CardColor.blue, 7)],
        topDiscardCard: topRed5,
        activeColor: CardColor.red,
        pendingDrawPenalty: 0,
        rules: const GameRules(),
        drawnCardId: 'drawn',
      );
      expect(decision.shouldPass, isTrue);
      expect(decision.shouldDraw, isFalse);
      expect(decision.cardToPlay, isNull);
    });
  });
}
