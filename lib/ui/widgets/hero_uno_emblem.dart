import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/game_colors.dart';

class HeroUnoEmblemWidget extends StatelessWidget {
  const HeroUnoEmblemWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(scale: 0.85 + 0.15 * t, child: child),
      ),
      child: SizedBox(
        width: 240,
        height: 165,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // 1. Floating Confetti & Golden Sparkles
            ..._buildSparkles(),

            // 2. Fanned 4-Color Deck in Background
            // Card 1: Blue (Far Left, tilted -26 deg)
            Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..translateByDouble(-52.0, 12.0, 0, 1)
                ..rotateZ(-0.45),
              child: _buildFannedCard(
                cardColor: GameColors.blue,
                width: 58,
                height: 88,
              ),
            ),

            // Card 2: Yellow (Mid Left, tilted -13 deg)
            Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..translateByDouble(-26.0, 5.0, 0, 1)
                ..rotateZ(-0.22),
              child: _buildFannedCard(
                cardColor: GameColors.yellow,
                width: 58,
                height: 88,
              ),
            ),

            // Card 3: Green (Mid Right, tilted +13 deg)
            Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..translateByDouble(26.0, 5.0, 0, 1)
                ..rotateZ(0.22),
              child: _buildFannedCard(
                cardColor: GameColors.green,
                width: 58,
                height: 88,
              ),
            ),

            // Card 4: Red accent (Far Right, tilted +26 deg)
            Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..translateByDouble(52.0, 12.0, 0, 1)
                ..rotateZ(0.45),
              child: _buildFannedCard(
                cardColor: GameColors.red,
                width: 58,
                height: 88,
              ),
            ),

            // 3. Centerpiece: Tilted Crimson & Gold UNO Card
            Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..translateByDouble(0.0, -4.0, 0, 1)
                ..rotateZ(0.12),
              child: Container(
                width: 78,
                height: 118,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.8),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: GameColors.red.withValues(alpha: 0.45),
                      blurRadius: 24,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: CustomPaint(
                    size: const Size(78, 118),
                    painter: _CenterpieceCardPainter(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFannedCard({
    required Color cardColor,
    required double width,
    required double height,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.6),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [cardColor, cardColor.withValues(alpha: 0.8)],
            ),
          ),
          child: Center(
            child: Container(
              width: width * 0.72,
              height: height * 0.48,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.88),
                borderRadius: BorderRadius.all(
                  Radius.elliptical(width * 0.36, height * 0.24),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSparkles() {
    return [
      // Top left gold diamond
      const Positioned(
        top: 6,
        left: 28,
        child: Text(
          '✦',
          style: TextStyle(
            color: Color(0xFFFFD54F),
            fontSize: 16,
            shadows: [Shadow(color: Color(0xFFFFD54F), blurRadius: 8)],
          ),
        ),
      ),
      // Top right gold diamond
      const Positioned(
        top: 14,
        right: 32,
        child: Text(
          '✦',
          style: TextStyle(
            color: Color(0xFFFFE082),
            fontSize: 14,
            shadows: [Shadow(color: Color(0xFFFFD54F), blurRadius: 8)],
          ),
        ),
      ),
      // Confetti dot: red
      Positioned(
        top: 2,
        left: 110,
        child: Container(
          width: 5,
          height: 5,
          decoration: const BoxDecoration(
            color: Color(0xFFED1C24),
            shape: BoxShape.circle,
          ),
        ),
      ),
      // Confetti dot: gold
      Positioned(
        top: 24,
        left: 68,
        child: Container(
          width: 4,
          height: 4,
          decoration: const BoxDecoration(
            color: Color(0xFFFFD54F),
            shape: BoxShape.circle,
          ),
        ),
      ),
      // Confetti dot: cyan
      Positioned(
        top: 32,
        right: 64,
        child: Container(
          width: 5,
          height: 5,
          decoration: const BoxDecoration(
            color: Color(0xFFE8C96A),
            shape: BoxShape.circle,
          ),
        ),
      ),
      // Confetti diamond: red
      const Positioned(
        top: 28,
        right: 88,
        child: Text(
          '♦',
          style: TextStyle(color: Color(0xFFED1C24), fontSize: 9),
        ),
      ),
    ];
  }
}

class _CenterpieceCardPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Radius.circular(size.width * 0.14),
    );

    // 1. Crisp White Outer Border
    final whitePaint = Paint()..color = Colors.white;
    canvas.drawRRect(rrect, whitePaint);

    final innerRect = rrect.deflate(size.width * 0.045);

    // 2. Rich Crimson Gradient Body
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFED1C24), Color(0xFFB30E14), Color(0xFF8B0000)],
      ).createShader(innerRect.outerRect);
    canvas.drawRRect(innerRect, bodyPaint);

    // 3. Center Tilted Yellow Oval (-28 deg)
    final center = Offset(size.width / 2, size.height / 2);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-math.pi / 6.5);

    final ovalWidth = size.width * 0.88;
    final ovalHeight = size.height * 0.56;
    final ellipseRect = Rect.fromCenter(
      center: Offset.zero,
      width: ovalWidth,
      height: ovalHeight,
    );

    // Inner yellow oval with gradient
    final yellowOvalPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFFD600), Color(0xFFFF9100)],
      ).createShader(ellipseRect);
    canvas.drawOval(ellipseRect, yellowOvalPaint);

    // 4. "UNO" 3D Typography
    final unoStyle = TextStyle(
      color: const Color(0xFFFFD54F),
      fontSize: size.width * 0.36,
      fontWeight: FontWeight.w900,
      fontStyle: FontStyle.italic,
      fontFamily: 'Roboto',
      fontFamilyFallback: const ['LiberationSans', 'Arial', 'sans-serif'],
      shadows: const [
        Shadow(color: Colors.black, offset: Offset(2, 2), blurRadius: 3),
        Shadow(color: Color(0xFFB71C1C), offset: Offset(-1, -1), blurRadius: 1),
      ],
    );

    final textPainter = TextPainter(
      text: TextSpan(text: 'UNO', style: unoStyle),
      textDirection: TextDirection.ltr,
    )..layout();

    textPainter.paint(
      canvas,
      Offset(-textPainter.width / 2, -textPainter.height / 2),
    );

    canvas.restore();

    // 5. Glossy Sheen Highlight (top-left to mid-right)
    final sheenPath = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.75, 0)
      ..lineTo(0, size.height * 0.5)
      ..close();

    final sheenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.32),
          Colors.white.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.save();
    canvas.clipRRect(innerRect);
    canvas.drawPath(sheenPath, sheenPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
