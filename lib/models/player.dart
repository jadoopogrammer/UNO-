import 'uno_card.dart';

class Player {
  final String id;
  final String name;
  final int avatarIndex;
  final bool isBot;
  final bool isHost;
  final List<UnoCard> hand;
  final bool hasCalledUno;
  final int score;
  final int?
  finishRank; // 1 for 1st place, 2 for 2nd place, etc. null if still playing

  /// Mercy Rule elimination: the player's hand reached 15+ cards, so they
  /// are out of the round and their hand was removed from play. Eliminated
  /// players are skipped in turn order and cannot act, react, jump in, or
  /// catch UNO. Serialized in both public and private JSON so every client
  /// can render the elimination.
  final bool isEliminated;

  const Player({
    required this.id,
    required this.name,
    this.avatarIndex = 0,
    this.isBot = false,
    this.isHost = false,
    this.hand = const [],
    this.hasCalledUno = false,
    this.score = 0,
    this.finishRank,
    this.isEliminated = false,
  });

  int get cardCount => hand.length;
  bool get hasFinished =>
      finishRank != null || isEliminated || (hand.isEmpty && cardCount == 0);

  Player copyWith({
    String? id,
    String? name,
    int? avatarIndex,
    bool? isBot,
    bool? isHost,
    List<UnoCard>? hand,
    bool? hasCalledUno,
    int? score,
    int? finishRank,
    bool clearFinishRank = false,
    bool? isEliminated,
  }) {
    return Player(
      id: id ?? this.id,
      name: name ?? this.name,
      avatarIndex: avatarIndex ?? this.avatarIndex,
      isBot: isBot ?? this.isBot,
      isHost: isHost ?? this.isHost,
      hand: hand ?? this.hand,
      hasCalledUno: hasCalledUno ?? this.hasCalledUno,
      score: score ?? this.score,
      finishRank: clearFinishRank ? null : (finishRank ?? this.finishRank),
      isEliminated: isEliminated ?? this.isEliminated,
    );
  }

  /// Sanitized JSON for public broadcast (NEVER leaks private cards to opponents!)
  Map<String, dynamic> toPublicJson() => {
    'id': id,
    'name': name,
    'avatarIndex': avatarIndex,
    'isBot': isBot,
    'isHost': isHost,
    'cardCount': cardCount,
    'hasCalledUno': hasCalledUno,
    'score': score,
    'finishRank': finishRank,
    'isEliminated': isEliminated,
  };

  /// Full JSON only sent to the private owner of this hand
  Map<String, dynamic> toPrivateJson() => {
    ...toPublicJson(),
    'hand': hand.map((c) => c.toJson()).toList(),
  };

  factory Player.fromPublicJson(Map<String, dynamic> json) => Player(
    id: json['id'] as String,
    name: json['name'] as String,
    avatarIndex: (json['avatarIndex'] as int?) ?? 0,
    isBot: (json['isBot'] as bool?) ?? false,
    isHost: (json['isHost'] as bool?) ?? false,
    hasCalledUno: (json['hasCalledUno'] as bool?) ?? false,
    score: (json['score'] as int?) ?? 0,
    finishRank: json['finishRank'] as int?,
    // Tolerate payloads from older peers that lack this key.
    isEliminated: (json['isEliminated'] as bool?) ?? false,
  );

  factory Player.fromPrivateJson(Map<String, dynamic> json) => Player(
    id: json['id'] as String,
    name: json['name'] as String,
    avatarIndex: (json['avatarIndex'] as int?) ?? 0,
    isBot: (json['isBot'] as bool?) ?? false,
    isHost: (json['isHost'] as bool?) ?? false,
    hasCalledUno: (json['hasCalledUno'] as bool?) ?? false,
    score: (json['score'] as int?) ?? 0,
    finishRank: json['finishRank'] as int?,
    isEliminated: (json['isEliminated'] as bool?) ?? false,
    hand:
        (json['hand'] as List<dynamic>?)
            ?.map((c) => UnoCard.fromJson(c as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}
