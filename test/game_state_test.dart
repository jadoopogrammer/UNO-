import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/models/card_color.dart';
import 'package:uno_game/models/card_type.dart';
import 'package:uno_game/models/game_state.dart';
import 'package:uno_game/models/player.dart';
import 'package:uno_game/models/uno_card.dart';

void main() {
  group('GameState.copyWith nullable sentinel (H-08)', () {
    const top = UnoCard(
      id: 'top',
      color: CardColor.red,
      type: CardType.number,
      numberValue: 5,
    );
    const otherTop = UnoCard(
      id: 'top2',
      color: CardColor.blue,
      type: CardType.number,
      numberValue: 7,
    );

    GameState base() => const GameState(
      gameId: 'g1',
      status: GameStatus.playing,
      players: [
        Player(id: 'p1', name: 'Alice'),
        Player(id: 'p2', name: 'Bob'),
      ],
      topDiscardCard: top,
      pendingWildCardId: 'wild1',
      winnerId: 'p2',
      lastActionDescription: 'something happened',
      explicitDrawPileCount: 42,
      drawnCardId: 'drawn1',
      unoVulnerablePlayerId: 'p1',
    );

    test('omitting nullable arguments keeps every value', () {
      final copy = base().copyWith(currentTurnIndex: 1);
      expect(copy.topDiscardCard?.id, 'top');
      expect(copy.pendingWildCardId, 'wild1');
      expect(copy.winnerId, 'p2');
      expect(copy.lastActionDescription, 'something happened');
      expect(copy.explicitDrawPileCount, 42);
      expect(copy.drawnCardId, 'drawn1');
      expect(copy.unoVulnerablePlayerId, 'p1');
    });

    test('passing null explicitly clears each nullable field', () {
      expect(base().copyWith(topDiscardCard: null).topDiscardCard, isNull);
      expect(
        base().copyWith(pendingWildCardId: null).pendingWildCardId,
        isNull,
      );
      expect(base().copyWith(winnerId: null).winnerId, isNull);
      expect(
        base().copyWith(lastActionDescription: null).lastActionDescription,
        isNull,
      );
      expect(
        base().copyWith(explicitDrawPileCount: null).explicitDrawPileCount,
        isNull,
      );
      expect(base().copyWith(drawnCardId: null).drawnCardId, isNull);
      expect(
        base().copyWith(unoVulnerablePlayerId: null).unoVulnerablePlayerId,
        isNull,
      );
    });

    test('clearing one field leaves the others untouched', () {
      final copy = base().copyWith(drawnCardId: null, winnerId: null);
      expect(copy.drawnCardId, isNull);
      expect(copy.winnerId, isNull);
      expect(copy.topDiscardCard?.id, 'top');
      expect(copy.pendingWildCardId, 'wild1');
      expect(copy.unoVulnerablePlayerId, 'p1');
    });

    test('passing a new value sets each nullable field', () {
      final copy = base().copyWith(
        topDiscardCard: otherTop,
        pendingWildCardId: 'wild2',
        winnerId: 'p1',
        lastActionDescription: 'new action',
        explicitDrawPileCount: 7,
        drawnCardId: 'drawn2',
        unoVulnerablePlayerId: 'p2',
      );
      expect(copy.topDiscardCard?.id, 'top2');
      expect(copy.pendingWildCardId, 'wild2');
      expect(copy.winnerId, 'p1');
      expect(copy.lastActionDescription, 'new action');
      expect(copy.explicitDrawPileCount, 7);
      expect(copy.drawnCardId, 'drawn2');
      expect(copy.unoVulnerablePlayerId, 'p2');
    });

    test('setting a field from null works', () {
      const empty = GameState(gameId: 'g1');
      final copy = empty.copyWith(drawnCardId: 'd1', winnerId: 'p1');
      expect(copy.drawnCardId, 'd1');
      expect(copy.winnerId, 'p1');
      expect(copy.topDiscardCard, isNull);
    });
  });

  group('GameState client JSON for drawn/vulnerable ids', () {
    test('round-trips drawnCardId and unoVulnerablePlayerId', () {
      const state = GameState(
        gameId: 'g1',
        status: GameStatus.playing,
        players: [
          Player(id: 'p1', name: 'Alice'),
          Player(id: 'p2', name: 'Bob'),
        ],
        drawnCardId: 'drawn1',
        unoVulnerablePlayerId: 'p2',
      );
      final json = state.toClientJson('p1');
      expect(json['drawnCardId'], 'drawn1');
      expect(json['unoVulnerablePlayerId'], 'p2');

      final restored = GameState.fromClientJson(json, 'p1');
      expect(restored.drawnCardId, 'drawn1');
      expect(restored.unoVulnerablePlayerId, 'p2');
    });

    test('tolerates payloads missing the new keys', () {
      const state = GameState(
        gameId: 'g1',
        status: GameStatus.playing,
        players: [Player(id: 'p1', name: 'Alice')],
      );
      final json = state.toClientJson('p1')
        ..remove('drawnCardId')
        ..remove('unoVulnerablePlayerId');
      final restored = GameState.fromClientJson(json, 'p1');
      expect(restored.drawnCardId, isNull);
      expect(restored.unoVulnerablePlayerId, isNull);
    });
  });
}
