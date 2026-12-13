import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/network/packets/game_packet.dart';

/// Audit M-16: strict GamePacket.deserialize. Every malformed input must
/// throw FormatException (callers catch, log, drop); well-formed packets
/// from the current client/server must keep parsing.
void main() {
  String wire(Map<String, Object?> fields) => jsonEncode(fields);

  Map<String, Object?> valid() => {
    'type': 'playCard',
    'senderId': 'player_1',
    'payload': {'cardId': 'c1'},
    'timestamp': 1734000000000,
  };

  group('valid packets still parse', () {
    test('round-trip serialize/deserialize', () {
      final packet = GamePacket(
        type: PacketType.handshake,
        senderId: 'player_1',
        payload: {'name': 'A', 'roomCode': '123456'},
        timestamp: 42,
      );
      final parsed = GamePacket.deserialize(packet.serialize());
      expect(parsed.type, PacketType.handshake);
      expect(parsed.senderId, 'player_1');
      expect(parsed.payload['roomCode'], '123456');
      expect(parsed.timestamp, 42);
    });

    test('every PacketType name is whitelisted', () {
      for (final type in PacketType.values) {
        final parsed = GamePacket.deserialize(
          wire({...valid(), 'type': type.name}),
        );
        expect(parsed.type, type);
      }
    });

    test('missing payload degrades to empty map, missing timestamp to 0', () {
      final parsed = GamePacket.deserialize(
        wire({'type': 'drawCard', 'senderId': 'player_1'}),
      );
      expect(parsed.payload, isEmpty);
      expect(parsed.timestamp, 0);
    });

    test('senderId of exactly 64 chars is accepted', () {
      final parsed = GamePacket.deserialize(
        wire({...valid(), 'senderId': 'x' * 64}),
      );
      expect(parsed.senderId.length, 64);
    });

    test('payload with null values is fine (only the map is checked)', () {
      final parsed = GamePacket.deserialize(
        wire({
          ...valid(),
          'payload': {'cardId': 'c1', 'chosenColor': null},
        }),
      );
      expect(parsed.payload['chosenColor'], isNull);
    });

    test('packet just under the size cap parses', () {
      final fields = valid();
      // Pad the payload so the encoded packet is close to but under cap.
      fields['payload'] = {'pad': 'a' * (kMaxPacketSizeBytes - 200)};
      final raw = wire(fields);
      expect(raw.length, lessThan(kMaxPacketSizeBytes));
      expect(GamePacket.deserialize(raw).type, PacketType.playCard);
    });
  });

  group('malformed JSON / non-object documents', () {
    for (final raw in [
      '',
      'not json',
      '{"type":',
      '[1,2,3]',
      '"playCard"',
      '42',
      'true',
      'null',
    ]) {
      test('rejects ${jsonEncode(raw)}', () {
        expect(
          () => GamePacket.deserialize(raw),
          throwsA(isA<FormatException>()),
        );
      });
    }
  });

  group('type whitelist', () {
    for (final badType in [
      null,
      '',
      42,
      true,
      ['playCard'],
      'nuke',
      'PLAYCARD',
    ]) {
      test('rejects type=$badType', () {
        final fields = valid();
        if (badType == null) {
          fields.remove('type');
        } else {
          fields['type'] = badType;
        }
        expect(
          () => GamePacket.deserialize(wire(fields)),
          throwsA(isA<FormatException>()),
        );
      });
    }
  });

  group('senderId validation', () {
    for (final badId in [null, '', 42, true, 'x' * 65]) {
      test(
        'rejects senderId=${badId is String ? '${badId.length} chars' : badId}',
        () {
          final fields = valid();
          if (badId == null) {
            fields.remove('senderId');
          } else {
            fields['senderId'] = badId;
          }
          expect(
            () => GamePacket.deserialize(wire(fields)),
            throwsA(isA<FormatException>()),
          );
        },
      );
    }
  });

  group('payload must be a map if present', () {
    for (final badPayload in [
      null,
      'x',
      42,
      true,
      [1, 2],
    ]) {
      test('rejects payload=$badPayload', () {
        expect(
          () =>
              GamePacket.deserialize(wire({...valid(), 'payload': badPayload})),
          throwsA(isA<FormatException>()),
        );
      });
    }
  });

  group('timestamp must be an int if present', () {
    for (final badTs in [
      null,
      'now',
      1.5,
      true,
      [1],
    ]) {
      test('rejects timestamp=$badTs', () {
        expect(
          () => GamePacket.deserialize(wire({...valid(), 'timestamp': badTs})),
          throwsA(isA<FormatException>()),
        );
      });
    }

    test('accepts int timestamp incl. 0 and negative', () {
      expect(
        GamePacket.deserialize(wire({...valid(), 'timestamp': 0})).timestamp,
        0,
      );
      expect(
        GamePacket.deserialize(wire({...valid(), 'timestamp': -5})).timestamp,
        -5,
      );
    });
  });

  group('size cap (64 KiB)', () {
    test('rejects oversized ASCII packet', () {
      final raw = wire({
        ...valid(),
        'payload': {'pad': 'a' * kMaxPacketSizeBytes},
      });
      expect(raw.length, greaterThan(kMaxPacketSizeBytes));
      expect(
        () => GamePacket.deserialize(raw),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects multi-byte packet over the byte cap', () {
      // 'é' is 1 code unit but 2 UTF-8 bytes: code-unit length stays
      // under the cap while byte length exceeds it.
      final raw = wire({
        ...valid(),
        'payload': {'pad': 'é' * (kMaxPacketSizeBytes ~/ 2)},
      });
      expect(raw.length, lessThan(kMaxPacketSizeBytes));
      expect(utf8.encode(raw).length, greaterThan(kMaxPacketSizeBytes));
      expect(
        () => GamePacket.deserialize(raw),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
