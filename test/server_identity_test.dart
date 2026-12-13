import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/network/packets/game_packet.dart';

void main() {
  group('isValidPlayerId (handshake id validation)', () {
    test('accepts ids the app generates', () {
      expect(isValidPlayerId('player_1734000000000'), isTrue);
      expect(isValidPlayerId('host_1734000000000'), isTrue);
      expect(isValidPlayerId('bot_1734000000000_1'), isTrue);
      expect(isValidPlayerId('p1'), isTrue);
    });

    test('rejects empty, blank, oversized and unsafe ids', () {
      expect(isValidPlayerId(null), isFalse);
      expect(isValidPlayerId(''), isFalse);
      expect(isValidPlayerId('   '), isFalse);
      expect(isValidPlayerId('a b'), isFalse);
      expect(isValidPlayerId('a/b'), isFalse);
      expect(isValidPlayerId('a\nb'), isFalse);
      expect(isValidPlayerId('x' * 65), isFalse);
      expect(isValidPlayerId('x' * 64), isTrue);
    });

    test('rejects reserved sentinel ids', () {
      expect(isValidPlayerId(kHostServerSenderId), isFalse);
      expect(isValidPlayerId(kChatBroadcastRecipientId), isFalse);
    });
  });

  group('packetSenderMatchesBoundId (C-01 identity binding)', () {
    test('matches only the bound id', () {
      expect(
        packetSenderMatchesBoundId(
          boundPlayerId: 'player_1',
          senderId: 'player_1',
        ),
        isTrue,
      );
      expect(
        packetSenderMatchesBoundId(
          boundPlayerId: 'player_1',
          senderId: 'player_2',
        ),
        isFalse,
      );
      // A guest claiming to be the host must not match.
      expect(
        packetSenderMatchesBoundId(
          boundPlayerId: 'player_1',
          senderId: 'host_1',
        ),
        isFalse,
      );
    });

    test('unbound connection matches nothing', () {
      expect(
        packetSenderMatchesBoundId(boundPlayerId: null, senderId: 'player_1'),
        isFalse,
      );
      expect(
        packetSenderMatchesBoundId(boundPlayerId: null, senderId: ''),
        isFalse,
      );
    });
  });

  group('isPlayerIdTaken (H-06 duplicate handshake)', () {
    test('connected id is taken', () {
      expect(
        isPlayerIdTaken(
          'player_1',
          connectedPlayerIds: ['player_1', 'player_2'],
        ),
        isTrue,
      );
    });

    test('host id is taken even though the host has no socket', () {
      expect(
        isPlayerIdTaken(
          'host_1',
          connectedPlayerIds: const [],
          hostId: 'host_1',
        ),
        isTrue,
      );
    });

    test('existing room player id (e.g. a bot) is taken', () {
      expect(
        isPlayerIdTaken(
          'bot_1_1',
          connectedPlayerIds: const [],
          hostId: 'host_1',
          existingPlayerIds: ['host_1', 'bot_1_1'],
        ),
        isTrue,
      );
    });

    test('fresh id is free', () {
      expect(
        isPlayerIdTaken(
          'player_9',
          connectedPlayerIds: ['player_1'],
          hostId: 'host_1',
          existingPlayerIds: ['host_1', 'player_1'],
        ),
        isFalse,
      );
    });
  });

  group('sanitizeChatText (H-07 length cap)', () {
    test('trims and keeps normal text', () {
      expect(sanitizeChatText('  hello  '), 'hello');
    });

    test('blank text is dropped', () {
      expect(sanitizeChatText(null), isNull);
      expect(sanitizeChatText(''), isNull);
      expect(sanitizeChatText('   '), isNull);
    });

    test('text over the cap is truncated to 300 chars', () {
      final long = 'a' * 301;
      final result = sanitizeChatText(long);
      expect(result, isNotNull);
      expect(result!.length, kMaxChatMessageLength);
      expect(sanitizeChatText('a' * 300)!.length, 300);
    });
  });

  group('isValidChatRecipient (H-07 recipient must exist)', () {
    const players = ['host_1', 'player_1', 'bot_1_1'];

    test('broadcast targets are valid', () {
      expect(isValidChatRecipient(null, playerIds: players), isTrue);
      expect(
        isValidChatRecipient(kChatBroadcastRecipientId, playerIds: players),
        isTrue,
      );
    });

    test('room players are valid private recipients', () {
      expect(isValidChatRecipient('host_1', playerIds: players), isTrue);
      expect(isValidChatRecipient('player_1', playerIds: players), isTrue);
    });

    test('unknown recipient is invalid', () {
      expect(isValidChatRecipient('nobody', playerIds: players), isFalse);
      expect(isValidChatRecipient('', playerIds: players), isFalse);
    });
  });

  group('ChatRateLimiter (H-07 rate limit)', () {
    test('allows 5 messages per 3s window, drops the 6th', () {
      final limiter = ChatRateLimiter();
      final t0 = DateTime(2026, 1, 1, 12);
      for (var i = 0; i < 5; i++) {
        expect(
          limiter.tryAcquire(t0.add(Duration(milliseconds: i * 100))),
          isTrue,
          reason: 'message ${i + 1} should be allowed',
        );
      }
      expect(
        limiter.tryAcquire(t0.add(const Duration(milliseconds: 500))),
        isFalse,
      );
    });

    test('window slides: messages allowed again after it passes', () {
      final limiter = ChatRateLimiter();
      final t0 = DateTime(2026, 1, 1, 12);
      for (var i = 0; i < 5; i++) {
        expect(limiter.tryAcquire(t0), isTrue);
      }
      expect(limiter.tryAcquire(t0), isFalse);
      expect(
        limiter.tryAcquire(t0.add(const Duration(seconds: 3, milliseconds: 1))),
        isTrue,
      );
    });

    test('honours custom limits', () {
      final limiter = ChatRateLimiter(
        maxMessages: 2,
        window: const Duration(seconds: 10),
      );
      final t0 = DateTime(2026, 1, 1, 12);
      expect(limiter.tryAcquire(t0), isTrue);
      expect(limiter.tryAcquire(t0), isTrue);
      expect(limiter.tryAcquire(t0), isFalse);
      expect(limiter.tryAcquire(t0.add(const Duration(seconds: 11))), isTrue);
    });
  });

  group('GamePacket passTurn + defensive deserialize', () {
    test('passTurn packet round-trips', () {
      final packet = GamePacket(
        type: PacketType.passTurn,
        senderId: 'player_1',
        timestamp: 123,
      );
      final decoded = GamePacket.deserialize(packet.serialize());
      expect(decoded.type, PacketType.passTurn);
      expect(decoded.senderId, 'player_1');
      expect(decoded.timestamp, 123);
    });

    test('malformed JSON throws instead of producing a packet', () {
      expect(() => GamePacket.deserialize('not json'), throwsA(anything));
      expect(() => GamePacket.deserialize('[1,2,3]'), throwsA(anything));
      expect(
        () => GamePacket.deserialize('{"senderId":"p1"}'),
        throwsA(anything),
      );
    });

    test('unknown packet type throws', () {
      expect(
        () => GamePacket.deserialize(
          '{"type":"teleport","senderId":"p1","payload":{},"timestamp":1}',
        ),
        throwsA(anything),
      );
    });

    test('missing payload/timestamp degrade safely', () {
      final decoded = GamePacket.deserialize(
        '{"type":"drawCard","senderId":"p1"}',
      );
      expect(decoded.type, PacketType.drawCard);
      expect(decoded.payload, isEmpty);
      expect(decoded.timestamp, 0);
    });
  });
}
