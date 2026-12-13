import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';
import '../theme/game_colors.dart';

class WildColorDialog extends StatelessWidget {
  final ValueChanged<CardColor> onColorSelected;

  const WildColorDialog({super.key, required this.onColorSelected});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.85, end: 1.0),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: Container(
          width: 280,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [GameColors.surfaceElevated, GameColors.surfaceDark],
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: GameColors.accentGold, width: 1.6),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.8),
                blurRadius: 24,
                spreadRadius: 6,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'CHOOSE COLOR',
                style: TextStyle(
                  fontFamily: GameColors.serif,
                  color: GameColors.goldLight,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Select active color for the next player',
                style: TextStyle(color: Color(0xFFE5CFA0), fontSize: 12),
              ),
              const SizedBox(height: 14),
              // Four-color UNO strip
              Row(
                children: [
                  for (final c in GameColors.unoRainbow)
                    Expanded(
                      child: Container(
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: c,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _buildColorButton(
                    color: CardColor.red,
                    label: 'RED',
                    displayColor: GameColors.red,
                  ),
                  _buildColorButton(
                    color: CardColor.blue,
                    label: 'BLUE',
                    displayColor: GameColors.blue,
                  ),
                  _buildColorButton(
                    color: CardColor.yellow,
                    label: 'YELLOW',
                    displayColor: GameColors.yellow,
                  ),
                  _buildColorButton(
                    color: CardColor.green,
                    label: 'GREEN',
                    displayColor: GameColors.green,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildColorButton({
    required CardColor color,
    required String label,
    required Color displayColor,
  }) {
    return GestureDetector(
      onTap: () => onColorSelected(color),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: GameColors.gradientFor(color),
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: [
            BoxShadow(
              color: displayColor.withValues(alpha: 0.55),
              blurRadius: 12,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: GameColors.onColor(color),
              fontSize: 16,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              shadows: color == CardColor.yellow
                  ? null
                  : const [
                      Shadow(
                        color: Colors.black38,
                        offset: Offset(1, 1),
                        blurRadius: 2,
                      ),
                    ],
            ),
          ),
        ),
      ),
    );
  }
}
