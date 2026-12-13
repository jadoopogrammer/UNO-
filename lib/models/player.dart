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
  final int? finishRank; // 1 for 1st place, 2 for 2nd place, etc. null if still playing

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
  });

  int get cardCount => hand.length;
  bool get hasFinished => finishRank != null || (hand.isEmpty && cardCount == 0);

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
        hand: (json['hand'] as List<dynamic>?)
                ?.map((c) => UnoCard.fromJson(c as Map<String, dynamic>))
                .toList() ??
            const [],
      );
}
