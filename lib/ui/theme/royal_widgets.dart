import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';
import '../../models/card_type.dart';
import '../../models/uno_card.dart';
import '../cards/uno_card_widget.dart';
import 'game_colors.dart';

/// Royal Casino Luxe building blocks, drawn entirely in code (no image
/// or font assets): burgundy velvet with a damask motif, a double gold
/// frame with corner flourishes, and notched gold/dark plaque buttons —
/// matching Muhammad's approved reference home screen.

/// Full-screen burgundy velvet backdrop: radial vignette, subtle
/// damask pattern, soft velvet folds and (optionally) the double gold
/// frame with ornate corners from the reference.
class RoyalBackground extends StatelessWidget {
  final Widget child;
  final bool showFrame;

  const RoyalBackground({
    super.key,
    required this.child,
    this.showFrame = true,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: GameColors.lobbyGradient),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _VelvetPainter())),
          ),
          child,
          if (showFrame)
            const Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _GoldFramePainter()),
              ),
            ),
        ],
      ),
    );
  }
}

class _VelvetPainter extends CustomPainter {
  const _VelvetPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // Soft diagonal velvet folds: alternating light / shadow bands.
    final foldPaint = Paint();
    for (var i = -2; i < 7; i++) {
      final x = size.width * i / 4;
      foldPaint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.045),
          Colors.black.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(x, 0, size.width / 4, size.height));
      canvas.drawRect(
        Rect.fromLTWH(x, 0, size.width / 4, size.height),
        foldPaint,
      );
    }

    // Damask motif: a small diamond-and-petal medallion, tiled in
    // offset rows at very low opacity, like the reference wallpaper.
    final motif = Paint()
      ..color = const Color(0xFFE8C96A).withValues(alpha: 0.042)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    final motifFill = Paint()..color = Colors.black.withValues(alpha: 0.10);
    const spacing = 76.0;
    var row = 0;
    for (double y = spacing / 2; y < size.height + spacing; y += spacing) {
      final offset = row.isOdd ? spacing / 2 : 0.0;
      for (double x = offset; x < size.width + spacing; x += spacing) {
        _medallion(canvas, Offset(x, y), 21, motif, motifFill);
      }
      row++;
    }
  }

  void _medallion(Canvas canvas, Offset c, double r, Paint stroke, Paint fill) {
    // Outer diamond
    final diamond = Path()
      ..moveTo(c.dx, c.dy - r)
      ..lineTo(c.dx + r * 0.72, c.dy)
      ..lineTo(c.dx, c.dy + r)
      ..lineTo(c.dx - r * 0.72, c.dy)
      ..close();
    canvas.drawPath(diamond, fill);
    canvas.drawPath(diamond, stroke);
    // Four petals
    for (var i = 0; i < 4; i++) {
      final a = i * math.pi / 2;
      final petalCenter = c + Offset(math.cos(a), math.sin(a)) * r * 0.42;
      canvas.save();
      canvas.translate(petalCenter.dx, petalCenter.dy);
      canvas.rotate(a);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: r * 0.72, height: r * 0.34),
        stroke,
      );
      canvas.restore();
    }
    canvas.drawCircle(c, r * 0.10, stroke);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GoldFramePainter extends CustomPainter {
  const _GoldFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Paint()
      ..color = GameColors.gold.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final inner = Paint()
      ..color = GameColors.gold.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(
      Rect.fromLTWH(12, 12, size.width - 24, size.height - 24),
      outer,
    );
    canvas.drawRect(
      Rect.fromLTWH(18, 18, size.width - 36, size.height - 36),
      inner,
    );

    // Ornate corner flourishes: scroll arcs, a diamond and dots.
    for (final corner in [
      (const Offset(12, 12), 1.0, 1.0),
      (Offset(size.width - 12, 12), -1.0, 1.0),
      (Offset(12, size.height - 12), 1.0, -1.0),
      (Offset(size.width - 12, size.height - 12), -1.0, -1.0),
    ]) {
      _corner(canvas, corner.$1, corner.$2, corner.$3);
    }
  }

  void _corner(Canvas canvas, Offset o, double sx, double sy) {
    final paint = Paint()
      ..color = GameColors.goldLight.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    Offset p(double x, double y) => o + Offset(x * sx, y * sy);

    // Main scroll curling into the corner
    final scroll = Path()
      ..moveTo(p(44, 2).dx, p(44, 2).dy)
      ..quadraticBezierTo(p(14, 4).dx, p(14, 4).dy, p(10, 18).dx, p(10, 18).dy)
      ..quadraticBezierTo(p(7, 30).dx, p(7, 30).dy, p(18, 30).dx, p(18, 30).dy)
      ..quadraticBezierTo(
        p(26, 30).dx,
        p(26, 30).dy,
        p(24, 22).dx,
        p(24, 22).dy,
      );
    canvas.drawPath(scroll, paint);
    final scroll2 = Path()
      ..moveTo(p(2, 44).dx, p(2, 44).dy)
      ..quadraticBezierTo(p(4, 14).dx, p(4, 14).dy, p(18, 10).dx, p(18, 10).dy);
    canvas.drawPath(scroll2, paint);
    // Leaf ticks along both edges
    for (final d in [30.0, 40.0]) {
      canvas.drawLine(p(d, 0), p(d - 6, 8), paint);
      canvas.drawLine(p(0, d), p(8, d - 6), paint);
    }
    // Diamond + dot at the very corner
    final c = p(9, 9);
    final diamond = Path()
      ..moveTo(c.dx, c.dy - 6 * sy)
      ..lineTo(c.dx + 6 * sx, c.dy)
      ..lineTo(c.dx, c.dy + 6 * sy)
      ..lineTo(c.dx - 6 * sx, c.dy)
      ..close();
    canvas.drawPath(
      diamond,
      Paint()..color = GameColors.goldLight.withValues(alpha: 0.9),
    );
    canvas.drawCircle(p(34, 12), 2.2, Paint()..color = GameColors.goldLight);
    canvas.drawCircle(p(12, 34), 2.2, Paint()..color = GameColors.goldLight);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Notched plaque outline from the reference buttons: chamfered
/// corners with a small step, like an engraved casino plaque.
Path plaquePath(Size size, double notch) {
  final w = size.width;
  final h = size.height;
  final n = notch;
  return Path()
    ..moveTo(n, 0)
    ..lineTo(w - n, 0)
    ..lineTo(w, n * 0.7)
    ..lineTo(w, h - n * 0.7)
    ..lineTo(w - n, h)
    ..lineTo(n, h)
    ..lineTo(0, h - n * 0.7)
    ..lineTo(0, n * 0.7)
    ..close();
}

class _PlaqueClipper extends CustomClipper<Path> {
  final double notch;
  const _PlaqueClipper(this.notch);
  @override
  Path getClip(Size size) => plaquePath(size, notch);
  @override
  bool shouldReclip(covariant _PlaqueClipper old) => old.notch != notch;
}

class _PlaqueBorderPainter extends CustomPainter {
  final Color color;
  final double notch;
  const _PlaqueBorderPainter(this.color, this.notch);

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7;
    canvas.drawPath(plaquePath(size, notch), outer);
    // Inner hairline, echoing the double gold border in the reference.
    canvas.save();
    canvas.translate(4, 4);
    final innerPaint = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    canvas.drawPath(
      plaquePath(Size(size.width - 8, size.height - 8), notch * 0.8),
      innerPaint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PlaqueBorderPainter old) =>
      old.color != color || old.notch != notch;
}

/// A Royal Casino Luxe plaque button. [primary] is the wide gold
/// plaque; otherwise a dark burgundy plaque with gold border, cream
/// text and an optional gold icon — exactly the reference buttons.
class RoyalPlaqueButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback onTap;
  final bool primary;
  final double height;
  final double fontSize;

  const RoyalPlaqueButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
    this.height = 64,
    this.fontSize = 15,
  });

  @override
  Widget build(BuildContext context) {
    const notch = 16.0;
    final fg = primary ? GameColors.ink : GameColors.cream;
    return Container(
      height: height,
      decoration: BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 16,
            offset: const Offset(0, 7),
          ),
          if (primary)
            BoxShadow(
              color: GameColors.gold.withValues(alpha: 0.35),
              blurRadius: 22,
              spreadRadius: 1,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: ClipPath(
        clipper: const _PlaqueClipper(notch),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: primary
                ? GameColors.goldGradient
                : const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF4A1622),
                      Color(0xFF2E0E16),
                      Color(0xFF20080F),
                    ],
                  ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              splashColor: (primary ? Colors.white : GameColors.gold)
                  .withValues(alpha: 0.22),
              child: CustomPaint(
                foregroundPainter: _PlaqueBorderPainter(
                  primary ? const Color(0xFF8A6420) : GameColors.gold,
                  notch,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(
                            icon,
                            color: primary
                                ? GameColors.ink
                                : GameColors.goldLight,
                            size: fontSize + 7,
                          ),
                          const SizedBox(width: 9),
                        ],
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              maxLines: 1,
                              style: TextStyle(
                                color: fg,
                                fontFamily: primary ? GameColors.serif : null,
                                fontSize: fontSize,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gold divider line with a center diamond, from the reference.
class RoyalDivider extends StatelessWidget {
  final double width;
  const RoyalDivider({super.key, this.width = 190});

  @override
  Widget build(BuildContext context) {
    Widget line(bool flip) => Expanded(
      child: Container(
        height: 1.2,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: flip
                ? [GameColors.gold, Colors.transparent]
                : [Colors.transparent, GameColors.gold],
          ),
        ),
      ),
    );
    return SizedBox(
      width: width,
      child: Row(
        children: [
          line(false),
          const SizedBox(width: 10),
          Transform.rotate(
            angle: math.pi / 4,
            child: Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                gradient: GameColors.goldGradient,
                border: Border.all(color: GameColors.goldPale, width: 0.8),
                boxShadow: [
                  BoxShadow(
                    color: GameColors.gold.withValues(alpha: 0.7),
                    blurRadius: 10,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          line(true),
        ],
      ),
    );
  }
}

/// The reference card fan: red 7, yellow +2, green 9, blue reverse,
/// overlapping and tilted, glossy with soft shadows.
class RoyalCardFan extends StatelessWidget {
  final double cardWidth;
  const RoyalCardFan({super.key, this.cardWidth = 98});

  @override
  Widget build(BuildContext context) {
    final h = cardWidth * 1.5;
    Widget card(UnoCard c, double angle, double dx, double dy) {
      return Transform.translate(
        offset: Offset(dx, dy),
        child: Transform.rotate(
          angle: angle,
          child: UnoCardWidget(
            card: c,
            isDiscardCard: true,
            width: cardWidth,
            height: h,
          ),
        ),
      );
    }

    return SizedBox(
      height: h + 26,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          card(
            const UnoCard(
              id: 'royal-red-7',
              color: CardColor.red,
              type: CardType.number,
              numberValue: 7,
            ),
            -0.34,
            -cardWidth * 1.02,
            16,
          ),
          card(
            const UnoCard(
              id: 'royal-yellow-plus2',
              color: CardColor.yellow,
              type: CardType.drawTwo,
            ),
            -0.12,
            -cardWidth * 0.36,
            2,
          ),
          card(
            const UnoCard(
              id: 'royal-green-9',
              color: CardColor.green,
              type: CardType.number,
              numberValue: 9,
            ),
            0.11,
            cardWidth * 0.34,
            2,
          ),
          card(
            const UnoCard(
              id: 'royal-blue-reverse',
              color: CardColor.blue,
              type: CardType.reverse,
            ),
            0.32,
            cardWidth * 1.0,
            16,
          ),
        ],
      ),
    );
  }
}

/// Huge gold-foil serif "UNO" title with a soft shadow, as in the
/// reference.
class RoyalUnoTitle extends StatelessWidget {
  final double fontSize;
  const RoyalUnoTitle({super.key, this.fontSize = 104});

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // Shadow copy so the foil text still casts a shadow.
        Transform.translate(
          offset: const Offset(0, 5),
          child: Text(
            'UNO',
            style: TextStyle(
              fontFamily: GameColors.serif,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
              height: 1.0,
              color: Colors.black.withValues(alpha: 0.55),
            ),
          ),
        ),
        ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFFFF6D8),
              GameColors.goldPale,
              GameColors.goldLight,
              GameColors.gold,
              Color(0xFFB9821E),
              GameColors.goldLight,
            ],
            stops: [0.0, 0.28, 0.48, 0.72, 0.9, 1.0],
          ).createShader(bounds),
          child: Text(
            'UNO',
            style: TextStyle(
              fontFamily: GameColors.serif,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
              height: 1.0,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}
