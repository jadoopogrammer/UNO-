import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/network/packets/game_packet.dart';

/// Audit M-17/M-15: room codes and the pure session-token store behind
/// handshake validation and reconnect-within-grace.
void main() {
  group('generateRoomCode', () {
    test('always 6 digits, leading zeros kept', () {
      final rng = Random(1234);
      for (var i = 0; i < 500; i++) {
        final code = generateRoomCode(rng);
        expect(code, matches(RegExp(r'^\d{6}$')), reason: code);
        expect(isValidRoomCodeFormat(code), isTrue);
      }
    });

    test('secure default also produces valid codes', () {
      for (var i = 0; i < 20; i++) {
        expect(isValidRoomCodeFormat(generateRoomCode()), isTrue);
      }
    });
  });

  group('roomCodeMatches', () {
    test('exact match only', () {
      expect(roomCodeMatches('004207', '004207'), isTrue);
      expect(roomCodeMatches('004208', '004207'), isFalse);
      expect(roomCodeMatches('4207', '004207'), isFalse);
      expect(roomCodeMatches(null, '004207'), isFalse);
      expect(roomCodeMatches('', '004207'), isFalse);
      expect(roomCodeMatches('abcdef', '004207'), isFalse);
      expect(roomCodeMatches(' 004207', '004207'), isFalse);
    });
  });

  group('generateSessionToken', () {
    test('32 lowercase hex chars', () {
      final rng = Random(99);
      for (var i = 0; i < 100; i++) {
        final token = generateSessionToken(rng);
        expect(token, matches(RegExp(r'^[0-9a-f]{32}$')), reason: token);
        expect(isValidSessionTokenFormat(token), isTrue);
      }
    });

    test('tokens are unique in practice', () {
      final tokens = {for (var i = 0; i < 200; i++) generateSessionToken()};
      expect(tokens.length, 200);
    });

    test('format check rejects junk', () {
      expect(isValidSessionTokenFormat(null), isFalse);
      expect(isValidSessionTokenFormat(''), isFalse);
      expect(isValidSessionTokenFormat('xyz'), isFalse);
      expect(isValidSessionTokenFormat('A' * 32), isFalse); // uppercase
      expect(isValidSessionTokenFormat('a' * 31), isFalse);
      expect(isValidSessionTokenFormat('a' * 33), isFalse);
    });
  });

  group('SessionTokenStore', () {
    final t0 = DateTime(2026, 12, 13, 12);

    test('issue then validate: correct token/player only', () {
      final store = SessionTokenStore(random: Random(7));
      final token = store.issue('player_1', now: t0);
      expect(isValidSessionTokenFormat(token), isTrue);
      expect(store.tokenFor('player_1'), token);
      expect(
        store.validate(playerId: 'player_1', token: token, now: t0),
        isTrue,
      );
      // Wrong token, wrong player, missing/malformed token.
      expect(
        store.validate(
          playerId: 'player_1',
          token: generateSessionToken(Random(8)),
          now: t0,
        ),
        isFalse,
      );
      expect(
        store.validate(playerId: 'player_2', token: token, now: t0),
        isFalse,
      );
      expect(
        store.validate(playerId: 'player_1', token: null, now: t0),
        isFalse,
      );
      expect(
        store.validate(playerId: 'player_1', token: 'junk', now: t0),
        isFalse,
      );
    });

    test('connected token does not expire', () {
      final store = SessionTokenStore(random: Random(7));
      final token = store.issue('player_1', now: t0);
      expect(store.expiryFor('player_1'), isNull);
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(const Duration(hours: 5)),
        ),
        isTrue,
      );
    });

    test('disconnect starts grace expiry; reconnect clears it', () {
      final store = SessionTokenStore(random: Random(7));
      final token = store.issue('player_1', now: t0);
      store.markDisconnected('player_1', now: t0);
      expect(store.expiryFor('player_1'), t0.add(kReconnectGracePeriod));
      // Within grace: valid (this is the reconnect handshake).
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(const Duration(seconds: 59)),
        ),
        isTrue,
      );
      // Successful reconnect clears the clock.
      store.markReconnected('player_1');
      expect(store.expiryFor('player_1'), isNull);
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(const Duration(minutes: 10)),
        ),
        isTrue,
      );
    });

    test('token rejected at/after grace expiry and pruned', () {
      final store = SessionTokenStore(random: Random(7));
      final token = store.issue('player_1', now: t0);
      store.markDisconnected('player_1', now: t0);
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(kReconnectGracePeriod),
        ),
        isFalse,
      );
      expect(store.hasTokenFor('player_1'), isFalse);
      // Still rejected afterwards (seat released).
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(const Duration(minutes: 2)),
        ),
        isFalse,
      );
    });

    test('custom grace duration is honoured', () {
      final store = SessionTokenStore(random: Random(7));
      final token = store.issue('player_1', now: t0);
      store.markDisconnected(
        'player_1',
        now: t0,
        grace: const Duration(seconds: 5),
      );
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(const Duration(seconds: 4)),
        ),
        isTrue,
      );
      expect(
        store.validate(
          playerId: 'player_1',
          token: token,
          now: t0.add(const Duration(seconds: 6)),
        ),
        isFalse,
      );
    });

    test('re-issue replaces and invalidates the old token', () {
      final store = SessionTokenStore(random: Random(7));
      final oldToken = store.issue('player_1', now: t0);
      final newToken = store.issue('player_1', now: t0);
      expect(newToken, isNot(oldToken));
      expect(
        store.validate(playerId: 'player_1', token: oldToken, now: t0),
        isFalse,
      );
      expect(
        store.validate(playerId: 'player_1', token: newToken, now: t0),
        isTrue,
      );
    });

    test('revoke and clear', () {
      final store = SessionTokenStore(random: Random(7));
      final token1 = store.issue('player_1', now: t0);
      final token2 = store.issue('player_2', now: t0);
      store.revoke('player_1');
      expect(
        store.validate(playerId: 'player_1', token: token1, now: t0),
        isFalse,
      );
      expect(
        store.validate(playerId: 'player_2', token: token2, now: t0),
        isTrue,
      );
      store.clear();
      expect(
        store.validate(playerId: 'player_2', token: token2, now: t0),
        isFalse,
      );
    });

    test('pruneExpired drops only expired records', () {
      final store = SessionTokenStore(random: Random(7));
      store.issue('player_1', now: t0);
      final token2 = store.issue('player_2', now: t0);
      store.markDisconnected('player_1', now: t0);
      expect(store.pruneExpired(t0.add(const Duration(seconds: 30))), 0);
      expect(store.pruneExpired(t0.add(const Duration(seconds: 61))), 1);
      expect(store.hasTokenFor('player_1'), isFalse);
      expect(
        store.validate(
          playerId: 'player_2',
          token: token2,
          now: t0.add(const Duration(seconds: 61)),
        ),
        isTrue,
      );
    });

    test('markDisconnected/Reconnected on unknown player is a no-op', () {
      final store = SessionTokenStore(random: Random(7));
      store.markDisconnected('nobody', now: t0);
      store.markReconnected('nobody');
      expect(store.hasTokenFor('nobody'), isFalse);
    });
  });
}
