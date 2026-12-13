import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/models/card_color.dart';
import 'package:uno_game/network/packets/game_packet.dart';

void main() {
  group('house-rule packet round-trips', () {
    test('jumpIn with chosenColor', () {
      final packet = GamePacket(
        type: PacketType.jumpIn,
        senderId: 'player_1',
        payload: {'cardId': 'c42', 'chosenColor': 'green'},
        timestamp: 123,
      );
      final decoded = GamePacket.deserialize(packet.serialize());
      expect(decoded.type, PacketType.jumpIn);
      expect(decoded.senderId, 'player_1');
      expect(decoded.payload['cardId'], 'c42');
      expect(decoded.payload['chosenColor'], 'green');
      expect(decoded.timestamp, 123);
    });

    test('playDouble with cardId + cardId2', () {
      final packet = GamePacket(
        type: PacketType.playDouble,
        senderId: 'player_1',
        payload: {'cardId': 'c1', 'cardId2': 'c2'},
      );
      final decoded = GamePacket.deserialize(packet.serialize());
      expect(decoded.type, PacketType.playDouble);
      expect(decoded.payload['cardId'], 'c1');
      expect(decoded.payload['cardId2'], 'c2');
    });

    test('react with cardId (skip bounce / reverse deflection)', () {
      final packet = GamePacket(
        type: PacketType.react,
        senderId: 'player_1',
        payload: {'cardId': 'c7', 'challenge': null},
      );
      final decoded = GamePacket.deserialize(packet.serialize());
      expect(decoded.type, PacketType.react);
      expect(decoded.payload['cardId'], 'c7');
      expect(decoded.payload['challenge'], isNull);
    });

    test('react with challenge true (wild +4 challenge)', () {
      final packet = GamePacket(
        type: PacketType.react,
        senderId: 'player_1',
        payload: {'cardId': null, 'challenge': true},
      );
      final decoded = GamePacket.deserialize(packet.serialize());
      expect(decoded.type, PacketType.react);
      expect(decoded.payload['challenge'], isTrue);
    });

    test('declineReaction with empty payload', () {
      final packet = GamePacket(
        type: PacketType.declineReaction,
        senderId: 'player_1',
      );
      final decoded = GamePacket.deserialize(packet.serialize());
      expect(decoded.type, PacketType.declineReaction);
      expect(decoded.payload, isEmpty);
    });
  });

  group('HouseRulePayload.parse jumpIn', () {
    test('accepts cardId alone and with a playable chosenColor', () {
      final plain = HouseRulePayload.parse(PacketType.jumpIn, {
        'cardId': 'c1',
        'chosenColor': null,
      });
      expect(plain.isValid, isTrue);
      expect(plain.cardId, 'c1');
      expect(plain.chosenColor, isNull);

      final wild = HouseRulePayload.parse(PacketType.jumpIn, {
        'cardId': 'c2',
        'chosenColor': 'blue',
      });
      expect(wild.isValid, isTrue);
      expect(wild.chosenColor, CardColor.blue);
    });

    test('rejects missing/empty/non-string cardId', () {
      for (final payload in <Map<String, dynamic>>[
        {},
        {'cardId': ''},
        {'cardId': 42},
        {'cardId': null},
      ]) {
        final parsed = HouseRulePayload.parse(PacketType.jumpIn, payload);
        expect(parsed.isValid, isFalse, reason: '$payload');
        expect(parsed.invalidReason, isNotNull);
      }
    });

    test('rejects unknown, non-string and wild chosenColor', () {
      for (final color in <Object?>['purple', 3, 'wild']) {
        final parsed = HouseRulePayload.parse(PacketType.jumpIn, {
          'cardId': 'c1',
          'chosenColor': color,
        });
        expect(parsed.isValid, isFalse, reason: 'chosenColor=$color');
      }
    });
  });

  group('HouseRulePayload.parse playDouble', () {
    test('accepts two distinct card ids', () {
      final parsed = HouseRulePayload.parse(PacketType.playDouble, {
        'cardId': 'c1',
        'cardId2': 'c2',
      });
      expect(parsed.isValid, isTrue);
      expect(parsed.cardId, 'c1');
      expect(parsed.cardId2, 'c2');
    });

    test('rejects missing, malformed or identical card ids', () {
      for (final payload in <Map<String, dynamic>>[
        {'cardId': 'c1'},
        {'cardId2': 'c2'},
        {'cardId': 'c1', 'cardId2': ''},
        {'cardId': 'c1', 'cardId2': 2},
        {'cardId': 'c1', 'cardId2': 'c1'},
      ]) {
        expect(
          HouseRulePayload.parse(PacketType.playDouble, payload).isValid,
          isFalse,
          reason: '$payload',
        );
      }
    });
  });

  group('HouseRulePayload.parse react', () {
    test('accepts cardId form and challenge form', () {
      final bounce = HouseRulePayload.parse(PacketType.react, {
        'cardId': 'c7',
        'challenge': null,
      });
      expect(bounce.isValid, isTrue);
      expect(bounce.cardId, 'c7');
      expect(bounce.challenge, isNull);

      final challenge = HouseRulePayload.parse(PacketType.react, {
        'cardId': null,
        'challenge': true,
      });
      expect(challenge.isValid, isTrue);
      expect(challenge.cardId, isNull);
      expect(challenge.challenge, isTrue);
    });

    test('rejects both, neither, and malformed fields', () {
      for (final payload in <Map<String, dynamic>>[
        {'cardId': 'c7', 'challenge': true}, // ambiguous
        {}, // no action; decline has its own packet
        {'challenge': false}, // ditto
        {'cardId': ''},
        {'cardId': 7},
        {'challenge': 'yes'},
      ]) {
        expect(
          HouseRulePayload.parse(PacketType.react, payload).isValid,
          isFalse,
          reason: '$payload',
        );
      }
    });
  });

  group('HouseRulePayload.parse declineReaction / other types', () {
    test('declineReaction needs no payload keys', () {
      expect(
        HouseRulePayload.parse(PacketType.declineReaction, const {}).isValid,
        isTrue,
      );
    });

    test('non-house-rule packet types are invalid', () {
      expect(
        HouseRulePayload.parse(PacketType.playCard, {'cardId': 'c1'}).isValid,
        isFalse,
      );
    });
  });
}
