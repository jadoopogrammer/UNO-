import 'dart:convert';

enum PacketType {
  handshake, // Client joins room
  handshakeAck, // Server confirms join
  stateUpdate, // Server broadcasts sanitized game state
  playCard, // Client requests to play card
  drawCard, // Client requests to draw
  callUno, // Client calls UNO
  catchUno, // Client catches opponent
  selectWildColor, // Client selects active color after Wild
  rematch, // Host restarts match with 1st place winner starting
  playerLeft, // Disconnection notice
  error, // Server error notice
  acknowledgeRules, // Player clicked "YES, I HAVE READ"
  startDealing, // Host signals all devices to start dealing simultaneously
  chatMessage, // Player sends chat/reaction to all or specific player
}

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

  factory GamePacket.deserialize(String rawJson) {
    final map = jsonDecode(rawJson) as Map<String, dynamic>;
    return GamePacket(
      type: PacketType.values.byName(map['type'] as String),
      senderId: map['senderId'] as String,
      payload: (map['payload'] as Map<String, dynamic>?) ?? const {},
      timestamp: map['timestamp'] as int,
    );
  }
}
