import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';
import '../../models/card_type.dart';
import '../../models/uno_card.dart';
import '../cards/uno_card_widget.dart';
import '../theme/game_colors.dart';

class CenterTableArenaWidget extends StatelessWidget {
  final UnoCard? topDiscardCard;
  final CardColor activeColor;
  final int drawPileCount;
  final int playDirection;
  final bool isMyTurn;
  final bool hasPendingPenalty;
  final int pendingPenaltyCount;
  final VoidCallback onDrawCard;
  final VoidCallback onCallUno;
  final bool isUnoButtonActive;

  const CenterTableArenaWidget({
    super.key,
    required this.topDiscardCard,
    required this.activeColor,
    required this.drawPileCount,
    required this.playDirection,
    required this.isMyTurn,
    this.hasPendingPenalty = false,
    this.pendingPenaltyCount = 0,
    required this.onDrawCard,
    required this.onCallUno,
    this.isUnoButtonActive = false,
  });

  @override
  Widget build(BuildContext context) {
    final activeColorActual = GameColors.getColor(activeColor);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Direction + active-color pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: GameColors.surfaceDark.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: activeColorActual, width: 1.6),
            boxShadow: [
              BoxShadow(
                color: activeColorActual.withValues(alpha: 0.35),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                playDirection == 1 ? Icons.rotate_right : Icons.rotate_left,
                color: activeColorActual,
                size: 18,
              ),
              const SizedBox(width: 6),
              Text(
                playDirection == 1 ? 'CLOCKWISE' : 'COUNTER-CLOCKWISE',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: activeColorActual,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.4),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                activeColor.displayName.toUpperCase(),
                style: TextStyle(
                  color: activeColorActual,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Arena: Draw Pile + Discard Pile + UNO Button
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 1. Draw Pile (Face Down with 3D Stack Thickness & Deep Drop Shadow)
            GestureDetector(
              onTap: isMyTurn ? onDrawCard : null,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Layer 3 (Deepest cast shadow layer)
                  Positioned(
                    top: 6,
                    left: 4.5,
                    child: Container(
                      width: 76,
                      height: 114,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E0E16),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white24, width: 0.8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.75),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Layer 2
                  Positioned(
                    top: 4,
                    left: 3.0,
                    child: Container(
                      width: 76,
                      height: 114,
                      decoration: BoxDecoration(
                        color: const Color(0xFF571522),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white38, width: 0.8),
                      ),
                    ),
                  ),
                  // Layer 1
                  Positioned(
                    top: 2,
                    left: 1.5,
                    child: Container(
                      width: 76,
                      height: 114,
                      decoration: BoxDecoration(
                        color: const Color(0xFF7B1E2B),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white54, width: 0.8),
                      ),
                    ),
                  ),

                  // Top Face-down Card
                  UnoCardWidget(
                    card: const UnoCard(
                      id: 'dummy_draw',
                      color: CardColor.wild,
                      type: CardType.number,
                    ),
                    isFaceDown: true,
                    isPlayable: false,
                    width: 76,
                    height: 114,
                  ),

                  // Draw Pile Count Badge (77)
                  Positioned(
                    bottom: -8,
                    left: 14,
                    right: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 2.5),
                      decoration: BoxDecoration(
                        color: hasPendingPenalty
                            ? GameColors.red
                            : const Color(0xFF2E0E16),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: hasPendingPenalty
                              ? Colors.white
                              : Colors.white38,
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.6),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                      child: Text(
                        hasPendingPenalty
                            ? '+$pendingPenaltyCount'
                            : '$drawPileCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(width: 24),

            // 2. Discard Pile (With Electric Blue Aura Glow)
            Stack(
              alignment: Alignment.center,
              children: [
                // Electric Cyan/Blue Neon Aura Glow
                Container(
                  width: 88,
                  height: 126,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: activeColorActual, width: 2.8),
                    boxShadow: [
                      BoxShadow(
                        color: activeColorActual.withValues(alpha: 0.75),
                        blurRadius: 26,
                        spreadRadius: 3,
                      ),
                      BoxShadow(
                        color: activeColorActual.withValues(alpha: 0.4),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                ),

                // Top Discard Card
                if (topDiscardCard != null)
                  UnoCardWidget(
                    card: topDiscardCard!,
                    isPlayable: false,
                    isDiscardCard: true,
                    width: 76,
                    height: 114,
                  )
                else
                  Container(
                    width: 76,
                    height: 114,
                    decoration: BoxDecoration(
                      color: Colors.white10,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Center(
                      child: Text(
                        'EMPTY',
                        style: TextStyle(color: Colors.white38),
                      ),
                    ),
                  ),
              ],
            ),

            const SizedBox(width: 20),

            // 3. Tactile 3D "UNO!" Bell Button
            GestureDetector(
              onTap: onCallUno,
              child: AnimatedScale(
                scale: isUnoButtonActive ? 1.12 : 1.0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.25, -0.3),
                      radius: 0.85,
                      colors: isUnoButtonActive
                          ? [const Color(0xFFFF6B5E), const Color(0xFFB71C1C)]
                          : [GameColors.surfaceElevated, GameColors.feltDark],
                    ),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isUnoButtonActive
                          ? GameColors.accentGold
                          : GameColors.surfaceBorder,
                      width: isUnoButtonActive ? 2.5 : 1.6,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: isUnoButtonActive
                            ? const Color(0xFFE8252C).withValues(alpha: 0.6)
                            : Colors.black.withValues(alpha: 0.6),
                        blurRadius: isUnoButtonActive ? 18 : 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.notifications,
                        color: Colors.white,
                        size: 20,
                      ),
                      Text(
                        'UNO!',
                        style: TextStyle(
                          color: isUnoButtonActive
                              ? GameColors.accentGold
                              : Colors.white70,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
