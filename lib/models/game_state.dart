import 'card_color.dart';
import 'game_rules.dart';
import 'player.dart';
import 'uno_card.dart';

enum GameStatus {
  lobby,
  playing,
  colorSelectionPending, // Waiting for active player to choose Wild color
  challengePending, // Waiting for challenged player / challenge outcome
  roundOver,
  gameOver,
}

class GameState {
  final String gameId;
  final GameStatus status;
  final GameRules rules;
  final List<Player> players;
  final int currentTurnIndex;
  final int playDirection; // +1 = clockwise, -1 = counterclockwise
  final CardColor activeColor;
  final UnoCard? topDiscardCard;
  final List<UnoCard> drawPile;
  final List<UnoCard> discardPile;
  final int pendingDrawPenalty; // For stacking +2 / +4
  final String? pendingWildCardId; // Card that triggered color selection
  final String? winnerId;
  final String? lastActionDescription;
  final int? explicitDrawPileCount;

  const GameState({
    required this.gameId,
    this.status = GameStatus.lobby,
    this.rules = const GameRules(),
    this.players = const [],
    this.currentTurnIndex = 0,
    this.playDirection = 1,
    this.activeColor = CardColor.red,
    this.topDiscardCard,
    this.drawPile = const [],
    this.discardPile = const [],
    this.pendingDrawPenalty = 0,
    this.pendingWildCardId,
    this.winnerId,
    this.lastActionDescription,
    this.explicitDrawPileCount,
  });

  Player? get currentTurnPlayer {
    if (players.isEmpty || currentTurnIndex < 0 || currentTurnIndex >= players.length) {
      return null;
    }
    return players[currentTurnIndex];
  }

  int get drawPileCount => explicitDrawPileCount ?? drawPile.length;
  int get discardPileCount => discardPile.length;

  GameState copyWith({
    String? gameId,
    GameStatus? status,
    GameRules? rules,
    List<Player>? players,
    int? currentTurnIndex,
    int? playDirection,
    CardColor? activeColor,
    UnoCard? topDiscardCard,
    List<UnoCard>? drawPile,
    List<UnoCard>? discardPile,
    int? pendingDrawPenalty,
    String? pendingWildCardId,
    String? winnerId,
    String? lastActionDescription,
    int? explicitDrawPileCount,
  }) {
    return GameState(
      gameId: gameId ?? this.gameId,
      status: status ?? this.status,
      rules: rules ?? this.rules,
      players: players ?? this.players,
      currentTurnIndex: currentTurnIndex ?? this.currentTurnIndex,
      playDirection: playDirection ?? this.playDirection,
      activeColor: activeColor ?? this.activeColor,
      topDiscardCard: topDiscardCard ?? this.topDiscardCard,
      drawPile: drawPile ?? this.drawPile,
      discardPile: discardPile ?? this.discardPile,
      pendingDrawPenalty: pendingDrawPenalty ?? this.pendingDrawPenalty,
      pendingWildCardId: pendingWildCardId ?? this.pendingWildCardId,
      winnerId: winnerId ?? this.winnerId,
      lastActionDescription:
          lastActionDescription ?? this.lastActionDescription,
      explicitDrawPileCount:
          explicitDrawPileCount ?? this.explicitDrawPileCount,
    );
  }

  /// Sanitized JSON generated for a specific recipient player.
  /// Zero-knowledge guarantee: Opponents only get public counts; recipient gets their own hand.
  Map<String, dynamic> toClientJson(String recipientPlayerId) {
    return {
      'gameId': gameId,
      'status': status.name,
      'rules': rules.toJson(),
      'players': players.map((p) {
        if (p.id == recipientPlayerId) {
          return p.toPrivateJson();
        } else {
          return p.toPublicJson();
        }
      }).toList(),
      'currentTurnIndex': currentTurnIndex,
      'playDirection': playDirection,
      'activeColor': activeColor.name,
      'topDiscardCard': topDiscardCard?.toJson(),
      'drawPileCount': drawPileCount,
      'discardPileCount': discardPile.length,
      'pendingDrawPenalty': pendingDrawPenalty,
      'pendingWildCardId': pendingWildCardId,
      'winnerId': winnerId,
      'lastActionDescription': lastActionDescription,
    };
  }

  factory GameState.fromClientJson(
      Map<String, dynamic> json, String localPlayerId) {
    return GameState(
      gameId: json['gameId'] as String,
      status: GameStatus.values.byName(json['status'] as String),
      rules: GameRules.fromJson(json['rules'] as Map<String, dynamic>),
      players: (json['players'] as List<dynamic>).map((pJson) {
        final map = pJson as Map<String, dynamic>;
        if (map['id'] == localPlayerId && map.containsKey('hand')) {
          return Player.fromPrivateJson(map);
        } else {
          return Player.fromPublicJson(map);
        }
      }).toList(),
      currentTurnIndex: json['currentTurnIndex'] as int,
      playDirection: json['playDirection'] as int,
      activeColor: CardColor.values.byName(json['activeColor'] as String),
      topDiscardCard: json['topDiscardCard'] != null
          ? UnoCard.fromJson(json['topDiscardCard'] as Map<String, dynamic>)
          : null,
      drawPile: const [], // Client does not receive hidden draw pile!
      discardPile: const [], // Client only receives topDiscardCard
      pendingDrawPenalty: (json['pendingDrawPenalty'] as int?) ?? 0,
      pendingWildCardId: json['pendingWildCardId'] as String?,
      winnerId: json['winnerId'] as String?,
      lastActionDescription: json['lastActionDescription'] as String?,
      explicitDrawPileCount: (json['drawPileCount'] as int?) ?? 0,
    );
  }
}
