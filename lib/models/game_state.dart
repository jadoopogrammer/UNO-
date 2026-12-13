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

  /// Id of the card the current player just drew in a standard draw that
  /// turned out to be playable. Non-null means the turn stayed with the
  /// drawer: they may play ONLY this card, or pass (see
  /// GameEngine.passTurn). Cleared on any turn-advancing transition.
  final String? drawnCardId;

  /// Id of the player who ended their last completed action holding exactly
  /// 1 card without calling UNO, while the catch window is still open.
  /// The window closes when the next player completes an action
  /// (play/draw/pass), when the player calls UNO, or when they are caught.
  /// Only this player may be caught (see GameEngine.catchUno).
  final String? unoVulnerablePlayerId;

  /// House-rule reaction window currently open, if any:
  /// `'skipBounce'` (Skip Bounce), `'reverseDeflection'` (Reverse
  /// Deflection), or `'wildChallenge'` (official +4 challenge). While
  /// non-null, normal actions (play/draw/pass/jump-in/double) are blocked;
  /// only the reactor may react or decline, and any player may still call
  /// or catch UNO. A wild challenge also sets [GameStatus.challengePending];
  /// the other two keep [GameStatus.playing].
  final String? pendingReactionType;

  /// Who may react to [pendingReactionType]. [currentTurnIndex] also
  /// points at this player while the window is open.
  final String? pendingReactionPlayerId;

  /// Who caused the reaction window (the Skip/+2/+4 player, or the
  /// previous reactor when a bounce/deflection chains).
  final String? pendingReactionSourceId;

  /// INTERNAL ONLY: whether the +4 player in an open wild-challenge window
  /// was bluffing (held a card of the pre-play active color). This is
  /// host/engine knowledge and is NEVER serialized to clients — revealing
  /// it would tell the challenger whether to challenge.
  final bool challengeBluff;

  /// Monopoly Color Lock: color locked by the last wild color choice, or
  /// null when no lock is active. While [colorLockTurnsRemaining] > 0 the
  /// active color is forced back to this color after every play and new
  /// wild color choices are forced to it (without extending the lock).
  final CardColor? colorLockColor;

  /// Completed turn actions remaining under the Monopoly Color Lock.
  /// Set to 2 when a wild color is chosen with no lock active; decremented
  /// once per completed turn action after that; at 0 the lock clears.
  final int colorLockTurnsRemaining;

  /// Blind Mystery Draw: the drawn wild in [drawnCardId] MUST be played
  /// (with a chosen color); passing is illegal. False for the ordinary
  /// draw-and-play grant, where passing is allowed.
  final bool drawnCardMustPlay;

  /// Safe UNO grace counter. When a catch window opens with the Safe UNO
  /// rule on, this is 1: catching is invalid until one completed action by
  /// another player passes (decrementing it to 0), after which the window
  /// stays open until the following completed action. Always 0 when Safe
  /// UNO is off (catching is valid immediately, as before). Invariant:
  /// [unoVulnerablePlayerId] == null implies this is 0.
  final int unoCatchableAfterActions;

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
    this.drawnCardId,
    this.unoVulnerablePlayerId,
    this.pendingReactionType,
    this.pendingReactionPlayerId,
    this.pendingReactionSourceId,
    this.challengeBluff = false,
    this.colorLockColor,
    this.colorLockTurnsRemaining = 0,
    this.drawnCardMustPlay = false,
    this.unoCatchableAfterActions = 0,
  });

  Player? get currentTurnPlayer {
    if (players.isEmpty ||
        currentTurnIndex < 0 ||
        currentTurnIndex >= players.length) {
      return null;
    }
    return players[currentTurnIndex];
  }

  int get drawPileCount => explicitDrawPileCount ?? drawPile.length;
  int get discardPileCount => discardPile.length;

  /// Sentinel distinguishing "argument omitted" (keep current value) from
  /// "explicitly passed null" (clear the field) for nullable fields.
  static const Object _unset = Object();

  /// Copies this state. For every nullable field ([topDiscardCard],
  /// [pendingWildCardId], [winnerId], [lastActionDescription],
  /// [explicitDrawPileCount], [drawnCardId], [unoVulnerablePlayerId],
  /// [pendingReactionType], [pendingReactionPlayerId],
  /// [pendingReactionSourceId], [colorLockColor]), omitting the argument
  /// keeps the current value and passing `null` explicitly clears it.
  GameState copyWith({
    String? gameId,
    GameStatus? status,
    GameRules? rules,
    List<Player>? players,
    int? currentTurnIndex,
    int? playDirection,
    CardColor? activeColor,
    Object? topDiscardCard = _unset,
    List<UnoCard>? drawPile,
    List<UnoCard>? discardPile,
    int? pendingDrawPenalty,
    Object? pendingWildCardId = _unset,
    Object? winnerId = _unset,
    Object? lastActionDescription = _unset,
    Object? explicitDrawPileCount = _unset,
    Object? drawnCardId = _unset,
    Object? unoVulnerablePlayerId = _unset,
    Object? pendingReactionType = _unset,
    Object? pendingReactionPlayerId = _unset,
    Object? pendingReactionSourceId = _unset,
    bool? challengeBluff,
    Object? colorLockColor = _unset,
    int? colorLockTurnsRemaining,
    bool? drawnCardMustPlay,
    int? unoCatchableAfterActions,
  }) {
    return GameState(
      gameId: gameId ?? this.gameId,
      status: status ?? this.status,
      rules: rules ?? this.rules,
      players: players ?? this.players,
      currentTurnIndex: currentTurnIndex ?? this.currentTurnIndex,
      playDirection: playDirection ?? this.playDirection,
      activeColor: activeColor ?? this.activeColor,
      topDiscardCard: identical(topDiscardCard, _unset)
          ? this.topDiscardCard
          : topDiscardCard as UnoCard?,
      drawPile: drawPile ?? this.drawPile,
      discardPile: discardPile ?? this.discardPile,
      pendingDrawPenalty: pendingDrawPenalty ?? this.pendingDrawPenalty,
      pendingWildCardId: identical(pendingWildCardId, _unset)
          ? this.pendingWildCardId
          : pendingWildCardId as String?,
      winnerId: identical(winnerId, _unset)
          ? this.winnerId
          : winnerId as String?,
      lastActionDescription: identical(lastActionDescription, _unset)
          ? this.lastActionDescription
          : lastActionDescription as String?,
      explicitDrawPileCount: identical(explicitDrawPileCount, _unset)
          ? this.explicitDrawPileCount
          : explicitDrawPileCount as int?,
      drawnCardId: identical(drawnCardId, _unset)
          ? this.drawnCardId
          : drawnCardId as String?,
      unoVulnerablePlayerId: identical(unoVulnerablePlayerId, _unset)
          ? this.unoVulnerablePlayerId
          : unoVulnerablePlayerId as String?,
      pendingReactionType: identical(pendingReactionType, _unset)
          ? this.pendingReactionType
          : pendingReactionType as String?,
      pendingReactionPlayerId: identical(pendingReactionPlayerId, _unset)
          ? this.pendingReactionPlayerId
          : pendingReactionPlayerId as String?,
      pendingReactionSourceId: identical(pendingReactionSourceId, _unset)
          ? this.pendingReactionSourceId
          : pendingReactionSourceId as String?,
      challengeBluff: challengeBluff ?? this.challengeBluff,
      colorLockColor: identical(colorLockColor, _unset)
          ? this.colorLockColor
          : colorLockColor as CardColor?,
      colorLockTurnsRemaining:
          colorLockTurnsRemaining ?? this.colorLockTurnsRemaining,
      drawnCardMustPlay: drawnCardMustPlay ?? this.drawnCardMustPlay,
      unoCatchableAfterActions:
          unoCatchableAfterActions ?? this.unoCatchableAfterActions,
    );
  }

  /// Sanitized JSON generated for a specific recipient player.
  /// Zero-knowledge guarantee: Opponents only get public counts; recipient gets their own hand.
  /// [challengeBluff] is deliberately absent: it is engine-internal.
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
      'drawnCardId': drawnCardId,
      'unoVulnerablePlayerId': unoVulnerablePlayerId,
      'pendingReactionType': pendingReactionType,
      'pendingReactionPlayerId': pendingReactionPlayerId,
      'pendingReactionSourceId': pendingReactionSourceId,
      'colorLockColor': colorLockColor?.name,
      'colorLockTurnsRemaining': colorLockTurnsRemaining,
      'drawnCardMustPlay': drawnCardMustPlay,
      'unoCatchableAfterActions': unoCatchableAfterActions,
    };
  }

  factory GameState.fromClientJson(
    Map<String, dynamic> json,
    String localPlayerId,
  ) {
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
      // Tolerate payloads from older peers that lack these keys.
      drawnCardId: json['drawnCardId'] as String?,
      unoVulnerablePlayerId: json['unoVulnerablePlayerId'] as String?,
      pendingReactionType: json['pendingReactionType'] as String?,
      pendingReactionPlayerId: json['pendingReactionPlayerId'] as String?,
      pendingReactionSourceId: json['pendingReactionSourceId'] as String?,
      // challengeBluff is never serialized; clients always see false.
      challengeBluff: false,
      colorLockColor: json['colorLockColor'] != null
          ? CardColor.values.byName(json['colorLockColor'] as String)
          : null,
      colorLockTurnsRemaining: (json['colorLockTurnsRemaining'] as int?) ?? 0,
      drawnCardMustPlay: (json['drawnCardMustPlay'] as bool?) ?? false,
      unoCatchableAfterActions: (json['unoCatchableAfterActions'] as int?) ?? 0,
    );
  }
}
