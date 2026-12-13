import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import '../../models/card_color.dart';

enum PacketType {
  handshake, // Client joins room
  handshakeAck, // Server confirms join
  stateUpdate, // Server broadcasts sanitized game state
  playCard, // Client requests to play card
  drawCard, // Client requests to draw
  passTurn, // Client passes after drawing a playable card (drawnCardId pending)
  callUno, // Client calls UNO
  catchUno, // Client catches opponent
  selectWildColor, // Client selects active color after Wild
  rematch, // Host restarts match with 1st place winner starting
  playerLeft, // Disconnection notice
  error, // Server error notice
  acknowledgeRules, // Player clicked "YES, I HAVE READ"
  startDealing, // Host signals all devices to start dealing simultaneously
  chatMessage, // Player sends chat/reaction to all or specific player
  // Phase 2 house rules. Payload keys: cardId, cardId2, chosenColor,
  // challenge (see HouseRulePayload.parse for the exact shapes).
  jumpIn, // Client plays an identical card out of turn (allowJumpIn)
  playDouble, // Client plays a matching number pair (doublePlay)
  react, // Client answers a pending reaction (skip bounce / reverse
  // deflection with cardId, wild +4 challenge with challenge: true)
  declineReaction, // Client declines a pending reaction
}

/// Maximum accepted wire size of one packet, in UTF-8 bytes (64 KiB).
/// The server checks this before parsing and [GamePacket.deserialize]
/// re-checks it, so an oversized frame is never JSON-decoded.
const int kMaxPacketSizeBytes = 64 * 1024;

/// Maximum accepted `senderId` length (matches [isValidPlayerId]).
const int kMaxSenderIdLength = 64;

class GamePacket {
  final PacketType type;
  final String senderId;
  final Map<String, dynamic> payload;
  final int timestamp;

  GamePacket({
    required this.type,
    required this.senderId,
    this.payload = const {},
    int? timestamp,
  }) : timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  String serialize() {
    return jsonEncode({
      'type': type.name,
      'senderId': senderId,
      'payload': payload,
      'timestamp': timestamp,
    });
  }

  /// Strictly parses a packet (audit M-16). Throws [FormatException] on:
  /// oversized input (> [kMaxPacketSizeBytes] UTF-8 bytes), malformed
  /// JSON, a non-object document, a missing/non-string/unknown `type`
  /// (whitelist = [PacketType]), a missing/non-string/empty/over-long
  /// `senderId`, a present-but-non-map `payload`, or a present-but-non-int
  /// `timestamp`. Callers must catch, log, and drop such input.
  /// A missing `payload` degrades to an empty map and a missing
  /// `timestamp` to 0; per-handler payload field validation still applies.
  factory GamePacket.deserialize(String rawJson) {
    // Cheap length guard first so a huge frame is rejected without the
    // UTF-8 encode below; the encode then catches multi-byte input whose
    // code-unit length is under the cap but whose byte length is not.
    if (rawJson.length > kMaxPacketSizeBytes ||
        utf8.encode(rawJson).length > kMaxPacketSizeBytes) {
      throw const FormatException('Packet exceeds 64 KiB size cap');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      throw FormatException('Packet is not valid JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Packet is not a JSON object');
    }
    final typeName = decoded['type'];
    if (typeName is! String || typeName.isEmpty) {
      throw const FormatException('Packet has no string type');
    }
    final PacketType type;
    try {
      type = PacketType.values.byName(typeName);
    } on ArgumentError {
      throw FormatException('Unknown packet type "$typeName"');
    }
    final senderId = decoded['senderId'];
    if (senderId is! String ||
        senderId.isEmpty ||
        senderId.length > kMaxSenderIdLength) {
      throw const FormatException(
        'Packet senderId must be a non-empty string of at most '
        '$kMaxSenderIdLength chars',
      );
    }
    final rawPayload = decoded['payload'];
    if (decoded.containsKey('payload') && rawPayload is! Map<String, dynamic>) {
      throw const FormatException('Packet payload must be a JSON object');
    }
    final rawTimestamp = decoded['timestamp'];
    if (decoded.containsKey('timestamp') && rawTimestamp is! int) {
      throw const FormatException('Packet timestamp must be an int');
    }
    return GamePacket(
      type: type,
      senderId: senderId,
      payload: rawPayload is Map<String, dynamic>
          ? rawPayload
          : const <String, dynamic>{},
      timestamp: rawTimestamp is int ? rawTimestamp : 0,
    );
  }
}

// ---------------------------------------------------------------------------
// Pure identity / chat helpers (unit-tested in test/server_identity_test.dart)
// ---------------------------------------------------------------------------

/// Sender id the server itself uses on server-originated packets. Clients
/// must never be able to claim it (or the broadcast chat target) as their
/// player id.
const String kHostServerSenderId = 'HOST_SERVER';

/// Chat recipient id meaning "everyone".
const String kChatBroadcastRecipientId = 'ALL';

/// Maximum accepted chat text length. Longer text is truncated to this.
const int kMaxChatMessageLength = 300;

final RegExp _validPlayerIdPattern = RegExp(r'^[A-Za-z0-9_.\-]+$');

/// Whether [id] is a reasonable player id to bind to a connection:
/// 1-64 chars of letters/digits/`_`/`.`/`-` (covers the app's generated
/// `player_<ms>`, `host_<ms>` and `bot_<ms>_<n>` ids), and not a reserved
/// sentinel. Anything else (empty, whitespace, control chars, huge) is
/// rejected at handshake.
bool isValidPlayerId(String? id) {
  if (id == null || id.isEmpty || id.length > 64) return false;
  if (id == kHostServerSenderId || id == kChatBroadcastRecipientId) {
    return false;
  }
  return _validPlayerIdPattern.hasMatch(id);
}

/// Whether a packet claiming [senderId] may act on a connection bound to
/// [boundPlayerId]. Unbound connections (no handshake yet) match nothing.
bool packetSenderMatchesBoundId({
  required String? boundPlayerId,
  required String senderId,
}) {
  return boundPlayerId != null && boundPlayerId == senderId;
}

/// Whether [id] is already taken and therefore cannot handshake: currently
/// connected on another socket, the (socket-less) host, or any existing
/// player in the room (which includes server-side bots).
bool isPlayerIdTaken(
  String id, {
  required Iterable<String> connectedPlayerIds,
  String? hostId,
  Iterable<String> existingPlayerIds = const [],
}) {
  if (hostId != null && hostId.isNotEmpty && id == hostId) return true;
  if (connectedPlayerIds.contains(id)) return true;
  if (existingPlayerIds.contains(id)) return true;
  return false;
}

/// Trims [raw] chat text and truncates it to [kMaxChatMessageLength] chars.
/// Returns null for null/blank text, meaning "drop the message".
String? sanitizeChatText(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length <= kMaxChatMessageLength) return trimmed;
  return trimmed.substring(0, kMaxChatMessageLength);
}

/// Whether a chat [recipientId] is deliverable in principle: null or
/// [kChatBroadcastRecipientId] means broadcast; otherwise the recipient must
/// be a player currently in the room.
bool isValidChatRecipient(
  String? recipientId, {
  required Iterable<String> playerIds,
}) {
  if (recipientId == null || recipientId == kChatBroadcastRecipientId) {
    return true;
  }
  return playerIds.contains(recipientId);
}

/// Sliding-window chat rate limiter for one connection: at most
/// [maxMessages] accepted messages per [window]. [now] is injected so the
/// limiter is pure and unit-testable.
class ChatRateLimiter {
  final int maxMessages;
  final Duration window;
  final List<DateTime> _acceptedAt = [];

  ChatRateLimiter({
    this.maxMessages = 5,
    this.window = const Duration(seconds: 3),
  });

  /// Records an attempted message at [now]; returns true if it is within
  /// the limit (and counts it), false if it must be dropped.
  bool tryAcquire(DateTime now) {
    final cutoff = now.subtract(window);
    _acceptedAt.removeWhere((t) => !t.isAfter(cutoff));
    if (_acceptedAt.length >= maxMessages) return false;
    _acceptedAt.add(now);
    return true;
  }
}

// ---------------------------------------------------------------------------
// Phase 2 house-rule payload parsing (pure, unit-tested in
// test/server_house_rules_test.dart)
// ---------------------------------------------------------------------------

/// A type-checked house-rule action payload.
///
/// Wire shapes (all keys optional on the wire, validated per packet type):
/// - jumpIn: `{cardId, chosenColor?}` — chosenColor names a playable
///   [CardColor] when the jumped-in card is wild.
/// - playDouble: `{cardId, cardId2}` — two distinct card ids.
/// - react: `{cardId}` for skip-bounce / reverse-deflection, or
///   `{challenge: true}` for a wild +4 challenge. Exactly one of the two
///   forms; both/neither is malformed.
/// - declineReaction: `{}` (no keys required).
///
/// Parsing never throws: malformed input yields [isValid] == false with a
/// human-readable [invalidReason], and the server drops the packet.
class HouseRulePayload {
  final String? cardId;
  final String? cardId2;
  final CardColor? chosenColor;
  final bool? challenge;
  final String? invalidReason;

  const HouseRulePayload._({
    this.cardId,
    this.cardId2,
    this.chosenColor,
    this.challenge,
    this.invalidReason,
  });

  bool get isValid => invalidReason == null;

  factory HouseRulePayload.parse(
    PacketType type,
    Map<String, dynamic> payload,
  ) {
    String? cardIdOf(String key) {
      final raw = payload[key];
      return (raw is String && raw.isNotEmpty) ? raw : null;
    }

    bool presentButMalformed(String key) =>
        payload.containsKey(key) &&
        payload[key] != null &&
        cardIdOf(key) == null;

    HouseRulePayload invalid(String reason) =>
        HouseRulePayload._(invalidReason: reason);

    switch (type) {
      case PacketType.jumpIn:
        if (presentButMalformed('cardId')) {
          return invalid('cardId must be a non-empty string');
        }
        final cardId = cardIdOf('cardId');
        if (cardId == null) return invalid('jumpIn requires cardId');
        CardColor? chosenColor;
        final rawColor = payload['chosenColor'];
        if (rawColor != null) {
          if (rawColor is! String) {
            return invalid('chosenColor must be a string');
          }
          try {
            chosenColor = CardColor.values.byName(rawColor);
          } catch (e) {
            developer.log(
              'unknown chosenColor "$rawColor" in jumpIn payload',
              name: 'uno.packet',
              error: e,
            );
            return invalid('unknown chosenColor "$rawColor"');
          }
          if (!chosenColor.isPlayableColor) {
            return invalid('chosenColor must be a playable color');
          }
        }
        return HouseRulePayload._(cardId: cardId, chosenColor: chosenColor);

      case PacketType.playDouble:
        if (presentButMalformed('cardId') || presentButMalformed('cardId2')) {
          return invalid('cardId/cardId2 must be non-empty strings');
        }
        final cardId = cardIdOf('cardId');
        final cardId2 = cardIdOf('cardId2');
        if (cardId == null || cardId2 == null) {
          return invalid('playDouble requires cardId and cardId2');
        }
        if (cardId == cardId2) {
          return invalid('playDouble card ids must be distinct');
        }
        return HouseRulePayload._(cardId: cardId, cardId2: cardId2);

      case PacketType.react:
        if (presentButMalformed('cardId')) {
          return invalid('cardId must be a non-empty string');
        }
        final rawChallenge = payload['challenge'];
        if (rawChallenge != null && rawChallenge is! bool) {
          return invalid('challenge must be a bool');
        }
        final cardId = cardIdOf('cardId');
        final challenge = rawChallenge as bool?;
        if (cardId != null && challenge == true) {
          return invalid('react takes cardId or challenge, not both');
        }
        if (cardId == null && challenge != true) {
          // Declining has its own packet type; a react with neither a
          // reaction card nor challenge:true carries no action.
          return invalid('react requires cardId or challenge: true');
        }
        return HouseRulePayload._(cardId: cardId, challenge: challenge);

      case PacketType.declineReaction:
        return const HouseRulePayload._();

      default:
        return invalid('${type.name} is not a house-rule packet');
    }
  }
}

// ---------------------------------------------------------------------------
// Room code + reconnect session tokens (audit M-17, pure and unit-tested in
// test/reconnect_token_test.dart)
// ---------------------------------------------------------------------------

/// How long a disconnected in-game player's seat/hand (and session token)
/// is held for reconnect before the player is removed.
const Duration kReconnectGracePeriod = Duration(seconds: 60);

/// Digits in a room code guests must present at handshake.
const int kRoomCodeLength = 6;

/// Hex chars in a session token (16 random bytes).
const int kSessionTokenHexLength = 32;

final RegExp _roomCodePattern = RegExp(r'^\d{6}$');
final RegExp _sessionTokenPattern = RegExp(r'^[0-9a-f]{32}$');

/// A fresh 6-digit room code (leading zeros kept, e.g. `004207`).
/// Uses [Random.secure] unless a [random] is injected for tests.
String generateRoomCode([Random? random]) {
  final rng = random ?? Random.secure();
  return rng.nextInt(1000000).toString().padLeft(kRoomCodeLength, '0');
}

/// A fresh session token: 16 [Random.secure] bytes as 32 lowercase hex
/// chars, unless a [random] is injected for tests.
String generateSessionToken([Random? random]) {
  final rng = random ?? Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < kSessionTokenHexLength ~/ 2; i++) {
    buffer.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

bool isValidRoomCodeFormat(String? code) =>
    code != null && _roomCodePattern.hasMatch(code);

bool isValidSessionTokenFormat(String? token) =>
    token != null && _sessionTokenPattern.hasMatch(token);

/// Whether a handshake's [provided] room code matches the room's
/// [expected] code. Missing/malformed codes never match.
bool roomCodeMatches(String? provided, String expected) =>
    isValidRoomCodeFormat(provided) && provided == expected;

/// Length-checked constant-time-ish string comparison for tokens, so a
/// guesser cannot learn a prefix from response timing on the LAN.
bool _tokenEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// Server-side record of one player's reconnect credential.
class SessionTokenRecord {
  final String playerId;
  final String token;
  final DateTime issuedAt;

  /// Null while the player is connected (the token does not expire
  /// mid-game); set to disconnect-time + grace on disconnect, cleared
  /// again on a successful reconnect.
  DateTime? expiresAt;

  SessionTokenRecord({
    required this.playerId,
    required this.token,
    required this.issuedAt,
    this.expiresAt,
  });

  bool isExpiredAt(DateTime now) =>
      expiresAt != null && !now.isBefore(expiresAt!);
}

/// Pure per-room session-token store: issue at handshake, validate on
/// reconnect, expire after the disconnect grace period, revoke on
/// removal/leave. All times are injected for testability.
class SessionTokenStore {
  final Random? _random;
  final Map<String, SessionTokenRecord> _byPlayerId = {};

  SessionTokenStore({this._random});

  /// Issues a fresh token for [playerId], replacing (invalidating) any
  /// previous one. Returns the token to send in the handshake ack.
  String issue(String playerId, {required DateTime now}) {
    final token = generateSessionToken(_random);
    _byPlayerId[playerId] = SessionTokenRecord(
      playerId: playerId,
      token: token,
      issuedAt: now,
    );
    return token;
  }

  /// The token currently on record for [playerId], if any. Used to echo
  /// the same token in a reconnect ack (not rotated, so a lost ack can
  /// be retried with the token the client already holds).
  String? tokenFor(String playerId) => _byPlayerId[playerId]?.token;

  DateTime? expiryFor(String playerId) => _byPlayerId[playerId]?.expiresAt;

  bool hasTokenFor(String playerId) => _byPlayerId.containsKey(playerId);

  /// Whether [token] is the live credential for [playerId] at [now]:
  /// well-formed, matching, and not past its disconnect-grace expiry.
  /// An expired record is pruned as a side effect.
  bool validate({
    required String playerId,
    required String? token,
    required DateTime now,
  }) {
    if (!isValidSessionTokenFormat(token)) return false;
    final record = _byPlayerId[playerId];
    if (record == null) return false;
    if (record.isExpiredAt(now)) {
      _byPlayerId.remove(playerId);
      return false;
    }
    return _tokenEquals(record.token, token!);
  }

  /// Starts the expiry clock: the token stays valid for [grace] after
  /// [now] (the disconnect moment), then [validate] rejects it.
  void markDisconnected(
    String playerId, {
    required DateTime now,
    Duration grace = kReconnectGracePeriod,
  }) {
    _byPlayerId[playerId]?.expiresAt = now.add(grace);
  }

  /// Clears the expiry clock after a successful reconnect.
  void markReconnected(String playerId) {
    _byPlayerId[playerId]?.expiresAt = null;
  }

  void revoke(String playerId) => _byPlayerId.remove(playerId);

  void clear() => _byPlayerId.clear();

  /// Drops every record expired at [now]; returns how many were pruned.
  int pruneExpired(DateTime now) {
    final before = _byPlayerId.length;
    _byPlayerId.removeWhere((_, record) => record.isExpiredAt(now));
    return before - _byPlayerId.length;
  }
}
