import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';
import '../../models/card_type.dart';
import '../../models/uno_card.dart';
import '../theme/game_colors.dart';

class UnoCardWidget extends StatelessWidget {
  final UnoCard card;
  final bool isFaceDown;
  final bool isPlayable;
  final bool isSelected;
  final bool isDiscardCard;
  final double width;
  final double height;
  final VoidCallback? onTap;

  const UnoCardWidget({
    super.key,
    required this.card,
    this.isFaceDown = false,
    this.isPlayable = true,
    this.isSelected = false,
    this.isDiscardCard = false,
    this.width = 72,
    this.height = 108,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Lift playable cards upward when playable in hand and face up
    final double lift = isSelected
        ? -26.0
        : (isPlayable && !isFaceDown && !isDiscardCard ? -20.0 : 0.0);

    final cardContent = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: width,
      height: height,
      transform: Matrix4.translationValues(0, lift, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(width * 0.14),
        border: isSelected
            ? Border.all(color: GameColors.accentGold, width: 2.6)
            : (isPlayable && !isFaceDown && !isDiscardCard)
            ? Border.all(color: GameColors.cream, width: 2.4)
            : null,
        boxShadow: [
          if (isSelected)
            BoxShadow(
              color: GameColors.getGlow(card.color),
              blurRadius: 22,
              spreadRadius: 3,
              offset: const Offset(0, 6),
            )
          else if (isPlayable && !isFaceDown && !isDiscardCard)
            BoxShadow(
              color: GameColors.getGlow(card.color),
              blurRadius: 16,
              spreadRadius: 2,
              offset: const Offset(0, 6),
            )
          else
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 9,
              spreadRadius: 1,
              offset: const Offset(0, 5),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(width * 0.14),
        child: CustomPaint(
          size: Size(width, height),
          painter: _UnoCardPainter(card: card, isFaceDown: isFaceDown),
        ),
      ),
    );

    // Unplayable cards: desaturated + slightly darkened, still fully
    // opaque and readable so the player can plan ahead.
    final Widget finalWidget = (!isPlayable && !isFaceDown && !isDiscardCard)
        ? ColorFiltered(
            colorFilter: const ColorFilter.matrix([
              0.52, 0.27, 0.05, 0, 0,
              0.14, 0.66, 0.05, 0, 0,
              0.14, 0.27, 0.48, 0, 0,
              0, 0, 0, 1.0, 0, // 100% solid & opaque, never transparent
            ]),
            child: cardContent,
          )
        : cardContent;

    return GestureDetector(onTap: onTap, child: finalWidget);
  }
}

class _UnoCardPainter extends CustomPainter {
  final UnoCard card;
  final bool isFaceDown;

  _UnoCardPainter({required this.card, required this.isFaceDown});

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Radius.circular(size.width * 0.14),
    );

    // 1. Crisp white card border (classic UNO look)
    final borderPaint = Paint()..color = Colors.white;
    canvas.drawRRect(rrect, borderPaint);

    final innerRect = rrect.deflate(size.width * 0.045);

    if (isFaceDown) {
      _paintCardBack(canvas, innerRect, size);
      return;
    }

    // 2. Card body: light-to-deep gradient in the card's color
    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: GameColors.gradientFor(card.color),
      ).createShader(innerRect.outerRect);
    canvas.drawRRect(innerRect, bodyPaint);

    // Soft gloss sweeping across the top of the card
    canvas.save();
    canvas.clipRRect(innerRect);
    final glossPaint = Paint()..color = Colors.white.withValues(alpha: 0.16);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.28, -size.height * 0.08),
        width: size.width * 1.15,
        height: size.height * 0.55,
      ),
      glossPaint,
    );
    // Gentle shade along the bottom edge for depth
    final shadePaint = Paint()..color = Colors.black.withValues(alpha: 0.10);
    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.86, size.width, size.height * 0.14),
      shadePaint,
    );
    canvas.restore();

    // 3. Tilted center oval with a soft drop shadow
    final center = Offset(size.width / 2, size.height / 2);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-math.pi / 6.5); // -28 degree slant

    final ovalWidth = size.width * 0.96;
    final ovalHeight = size.height * 0.52;
    final ellipseRect = Rect.fromCenter(
      center: Offset.zero,
      width: ovalWidth,
      height: ovalHeight,
    );

    final ovalShadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawOval(ellipseRect.shift(const Offset(1.5, 3)), ovalShadow);

    if (card.type.isWildCard) {
      // 4-color wild oval
      final sweepPaint = Paint()
        ..shader = const SweepGradient(
          colors: [
            GameColors.red,
            GameColors.blue,
            GameColors.green,
            GameColors.yellow,
            GameColors.red,
          ],
        ).createShader(ellipseRect);
      canvas.drawOval(ellipseRect, sweepPaint);
      final rimPaint = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.035;
      canvas.drawOval(ellipseRect, rimPaint);
    } else {
      final ellipsePaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Color(0xFFFFF3D6)],
        ).createShader(ellipseRect);
      canvas.drawOval(ellipseRect, ellipsePaint);
    }
    canvas.restore();

    // 4. Center symbol / text
    _paintCenterSymbol(canvas, size);

    // 5. Corner indices
    _paintCornerSymbols(canvas, size);
  }

  void _paintCenterSymbol(Canvas canvas, Size size) {
    if (card.type == CardType.reverse) {
      // Drawn arrows: the ⇄ glyph is missing from many platform fonts.
      _paintReverseArrows(
        canvas,
        Offset(size.width / 2, size.height / 2),
        size.width * 0.30,
        GameColors.getDarkColor(card.color),
      );
      return;
    }
    final label = card.label;
    // Fit long labels (WILD) inside the oval instead of overflowing it.
    final double fontScale = label.length <= 1
        ? 0.48
        : label.length == 2
        ? 0.42
        : 0.30;

    final textStyle = TextStyle(
      color: card.type.isWildCard
          ? Colors.white
          : (card.color == CardColor.yellow
                ? GameColors.yellowDark
                : GameColors.getDarkColor(card.color)),
      fontSize: size.width * fontScale,
      fontWeight: FontWeight.w900,
      fontStyle: FontStyle.italic,
      fontFamily: 'Roboto',
      fontFamilyFallback: const ['LiberationSans', 'Arial', 'sans-serif'],
      shadows: [
        Shadow(
          color: Colors.black.withValues(alpha: 0.28),
          offset: const Offset(1.5, 1.5),
          blurRadius: 2,
        ),
      ],
    );

    final textPainter = TextPainter(
      text: TextSpan(text: label, style: textStyle),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();

    textPainter.paint(
      canvas,
      Offset(
        (size.width - textPainter.width) / 2,
        (size.height - textPainter.height) / 2,
      ),
    );
  }

  void _paintReverseArrows(
    Canvas canvas,
    Offset center,
    double halfWidth,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = halfWidth * 0.34
      ..strokeCap = StrokeCap.round;
    final gap = halfWidth * 0.42;
    // Top arrow pointing right, bottom arrow pointing left.
    for (final (dy, dir) in [(-gap, 1.0), (gap, -1.0)]) {
      final y = center.dy + dy;
      final tail = Offset(center.dx - halfWidth * dir, y);
      final head = Offset(center.dx + halfWidth * dir, y);
      canvas.drawLine(tail, head, paint);
      final headPath = Path()
        ..moveTo(head.dx + halfWidth * 0.42 * dir, y)
        ..lineTo(head.dx - halfWidth * 0.18 * dir, y - halfWidth * 0.42)
        ..lineTo(head.dx - halfWidth * 0.18 * dir, y + halfWidth * 0.42)
        ..close();
      canvas.drawPath(headPath, Paint()..color = color);
    }
  }

  void _paintCornerSymbols(Canvas canvas, Size size) {
    if (card.type == CardType.reverse) {
      final color = GameColors.onColor(card.color);
      _paintReverseArrows(
        canvas,
        Offset(size.width * 0.17, size.height * 0.09),
        size.width * 0.085,
        color,
      );
      _paintReverseArrows(
        canvas,
        Offset(size.width * 0.83, size.height * 0.91),
        size.width * 0.085,
        color,
      );
      return;
    }
    final label = card.label;
    final cornerStyle = TextStyle(
      color: GameColors.onColor(card.color),
      fontSize: size.width * (label.length > 2 ? 0.13 : 0.20),
      fontWeight: FontWeight.w900,
      fontStyle: FontStyle.italic,
      fontFamily: 'Roboto',
      fontFamilyFallback: const ['LiberationSans', 'Arial', 'sans-serif'],
      shadows: [
        Shadow(
          color: Colors.black.withValues(alpha: 0.30),
          offset: const Offset(1, 1),
          blurRadius: 1.5,
        ),
      ],
    );

    final textPainter = TextPainter(
      text: TextSpan(text: label, style: cornerStyle),
      textDirection: TextDirection.ltr,
    )..layout();

    // Top-left
    textPainter.paint(canvas, Offset(size.width * 0.09, size.height * 0.045));

    // Bottom-right (rotated 180 degrees)
    canvas.save();
    canvas.translate(size.width * 0.91, size.height * 0.955);
    canvas.rotate(math.pi);
    textPainter.paint(canvas, Offset.zero);
    canvas.restore();
  }

  void _paintCardBack(Canvas canvas, RRect innerRect, Size size) {
    // Deep felt-green back with a glossy red UNO oval
    final backPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF571522), Color(0xFF2B0D14), Color(0xFF18060A)],
      ).createShader(innerRect.outerRect);
    canvas.drawRRect(innerRect, backPaint);

    // Thin gold pinstripe just inside the white border
    final pinstripe = Paint()
      ..color = GameColors.accentGold.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.018;
    canvas.drawRRect(innerRect.deflate(size.width * 0.035), pinstripe);

    final center = Offset(size.width / 2, size.height / 2);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-math.pi / 6.5);

    final ovalRect = Rect.fromCenter(
      center: Offset.zero,
      width: size.width * 0.85,
      height: size.height * 0.52,
    );
    final ovalShadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawOval(ovalRect.shift(const Offset(1.5, 3)), ovalShadow);

    final redOvalPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [GameColors.redLight, GameColors.red, GameColors.redDark],
      ).createShader(ovalRect);
    canvas.drawOval(ovalRect, redOvalPaint);

    final rimPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.028;
    canvas.drawOval(ovalRect, rimPaint);

    final unoStyle = TextStyle(
      color: GameColors.yellowLight,
      fontSize: size.width * 0.36,
      fontWeight: FontWeight.w900,
      fontStyle: FontStyle.italic,
      fontFamily: 'Roboto',
      fontFamilyFallback: const ['LiberationSans', 'Arial', 'sans-serif'],
      shadows: const [
        Shadow(color: Colors.black54, offset: Offset(2, 2), blurRadius: 4),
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

    // Four tiny color dots along the bottom, echoing the wild card
    final dotRadius = size.width * 0.035;
    final dotY = size.height * 0.925;
    final startX = size.width / 2 - dotRadius * 4.5;
    for (var i = 0; i < GameColors.unoRainbow.length; i++) {
      final dotPaint = Paint()..color = GameColors.unoRainbow[i];
      canvas.drawCircle(
        Offset(startX + i * dotRadius * 3, dotY),
        dotRadius,
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _UnoCardPainter oldDelegate) {
    return oldDelegate.card != card || oldDelegate.isFaceDown != isFaceDown;
  }
}
