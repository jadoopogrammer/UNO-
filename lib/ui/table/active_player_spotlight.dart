import 'package:material_ui/material_ui.dart';

import '../../models/player.dart';
import '../theme/game_colors.dart';

class ActivePlayerSpotlightWidget extends StatelessWidget {
  final Player? activePlayer;
  final List<Player> allPlayers;
  final String localPlayerId;
  final double turnProgress; // 0.0 to 1.0
  final String statusText;
  final int pendingPenalty;

  const ActivePlayerSpotlightWidget({
    super.key,
    required this.activePlayer,
    required this.allPlayers,
    required this.localPlayerId,
    required this.turnProgress,
    this.statusText = '',
    this.pendingPenalty = 0,
  });

  bool get isLocalPlayerTurn => activePlayer?.id == localPlayerId;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            GameColors.surfaceElevated.withValues(alpha: 0.92),
            GameColors.surfaceDark.withValues(alpha: 0.92),
          ],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isLocalPlayerTurn
              ? GameColors.accentGold
              : GameColors.surfaceBorder.withValues(alpha: 0.7),
          width: isLocalPlayerTurn ? 2.0 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
          if (isLocalPlayerTurn)
            BoxShadow(
              color: GameColors.accentGold.withValues(alpha: 0.35),
              blurRadius: 20,
              spreadRadius: 2,
            ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Dynamic Instruction Alert Banner
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: isLocalPlayerTurn
                  ? (pendingPenalty > 0
                        ? GameColors.red.withValues(alpha: 0.25)
                        : GameColors.gold.withValues(alpha: 0.2))
                  : (pendingPenalty > 0
                        ? GameColors.accentGold.withValues(alpha: 0.2)
                        : Colors.white10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isLocalPlayerTurn
                    ? (pendingPenalty > 0 ? GameColors.red : GameColors.gold)
                    : (pendingPenalty > 0
                          ? GameColors.accentGold
                          : Colors.white12),
                width: isLocalPlayerTurn ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isLocalPlayerTurn
                      ? (pendingPenalty > 0
                            ? Icons.warning_amber_rounded
                            : Icons.star)
                      : (pendingPenalty > 0 ? Icons.bolt : Icons.info_outline),
                  color: isLocalPlayerTurn
                      ? (pendingPenalty > 0 ? GameColors.red : GameColors.gold)
                      : (pendingPenalty > 0
                            ? GameColors.accentGold
                            : Colors.white70),
                  size: 16,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    isLocalPlayerTurn
                        ? (pendingPenalty > 0
                              ? 'TAKE +$pendingPenalty CARDS! (Draw or Counter)'
                              : 'IT IS YOUR TURN!')
                        : (pendingPenalty > 0
                              ? 'Take +$pendingPenalty cards on ${activePlayer?.name}'
                              : (statusText.isNotEmpty
                                    ? statusText
                                    : "Turn: ${activePlayer?.name}")),
                    style: TextStyle(
                      color: isLocalPlayerTurn
                          ? (pendingPenalty > 0
                                ? Colors.white
                                : GameColors.gold)
                          : Colors.white70,
                      fontWeight: FontWeight.w900,
                      fontSize: 12,
                      letterSpacing: 0.8,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),

          // 1. Spotlight Row: Big Avatar + Turn Timer Ring + Name
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 52,
                    height: 52,
                    child: CircularProgressIndicator(
                      value: turnProgress,
                      strokeWidth: 3.5,
                      backgroundColor: Colors.white12,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isLocalPlayerTurn
                            ? GameColors.accentGold
                            : GameColors.goldLight,
                      ),
                    ),
                  ),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          GameColors.unoRainbow[(activePlayer == null
                                  ? 0
                                  : allPlayers.indexOf(activePlayer!)) %
                              GameColors.unoRainbow.length],
                          GameColors.surfaceDark,
                        ],
                      ),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: Center(
                      child: Text(
                        activePlayer?.name.isNotEmpty == true
                            ? activePlayer!.name[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          shadows: [
                            Shadow(
                              color: Colors.black54,
                              offset: Offset(1, 1),
                              blurRadius: 2,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isLocalPlayerTurn
                          ? GameColors.gold.withValues(alpha: 0.15)
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isLocalPlayerTurn ? '⭐ YOUR TURN' : 'CURRENT TURN',
                      style: TextStyle(
                        color: isLocalPlayerTurn
                            ? GameColors.gold
                            : Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    activePlayer?.name ?? 'Waiting...',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (statusText.isNotEmpty)
                    Text(
                      statusText,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 10),

          // 2. Compact Opponents Ticker (Shows other players & card counts)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: allPlayers.map((player) {
                final isMe = player.id == localPlayerId;
                final isCurrent = player.id == activePlayer?.id;
                final hasOneCard = player.cardCount == 1;
                final dotColor =
                    GameColors.unoRainbow[allPlayers.indexOf(player) %
                        GameColors.unoRainbow.length];
                final isFinished = player.finishRank != null;

                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isFinished
                        ? GameColors.accentGold.withValues(alpha: 0.15)
                        : isCurrent
                        ? Colors.white.withValues(alpha: 0.12)
                        : Colors.black26,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isFinished
                          ? GameColors.accentGold
                          : hasOneCard
                          ? GameColors.red
                          : isCurrent
                          ? GameColors.accentGold
                          : Colors.transparent,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white70, width: 1),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isMe ? 'You' : player.name,
                        style: TextStyle(
                          color: isMe ? GameColors.goldLight : Colors.white70,
                          fontSize: 12,
                          fontWeight: isMe
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: isFinished
                              ? GameColors.accentGold
                              : hasOneCard
                              ? GameColors.red
                              : Colors.white12,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isFinished
                              ? '#${player.finishRank} 🏆'
                              : hasOneCard
                              ? 'UNO! 1'
                              : '${player.cardCount}',
                          style: TextStyle(
                            color: isFinished ? Colors.black : Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
