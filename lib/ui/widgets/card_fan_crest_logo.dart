import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/game_colors.dart';

/// Card Fan Crest — Muhammad's chosen UNO Master logo, drawn entirely
/// in code (no image asset): a gold shield with a fan of the four
/// colorful UNO cards, a crown above and laurel branches at the sides,
/// matching his approved Logo D reference.
///
/// [size] is the width; the crest is a little taller than wide.
/// [showText] adds the gold serif "UNO MASTER" wordmark below.
class CardFanCrestLogo extends StatelessWidget {
  final double size;
  final bool showText;

  const CardFanCrestLogo({super.key, this.size = 200, this.showText = false});

  @override
  Widget build(BuildContext context) {
    final crest = SizedBox(
      width: size,
      height: size * 1.16,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: CustomPaint(painter: _CrestPainter())),
          // Fan of four mini UNO cards inside the shield.
          Positioned(
            top: size * 0.34,
            child: _MiniCardFan(cardWidth: size * 0.30),
          ),
        ],
      ),
    );
    if (!showText) return crest;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        crest,
        SizedBox(height: size * 0.06),
        ShaderMask(
          shaderCallback: (bounds) =>
              GameColors.goldGradient.createShader(bounds),
          child: Text(
            'UNO MASTER',
            style: TextStyle(
              fontFamily: GameColors.serif,
              fontSize: size * 0.155,
              fontWeight: FontWeight.w700,
              letterSpacing: size * 0.02,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}

/// Four mini cards (red / yellow / green / blue) fanned like the
/// reference crest, each with the white oval ring and UNO wordmark.
class _MiniCardFan extends StatelessWidget {
  final double cardWidth;
  const _MiniCardFan({required this.cardWidth});

  @override
  Widget build(BuildContext context) {
    final h = cardWidth * 1.42;
    const colors = [
      GameColors.red,
      GameColors.yellow,
      GameColors.green,
      GameColors.blue,
    ];
    const angles = [-0.30, -0.10, 0.10, 0.30];
    return SizedBox(
      width: cardWidth * 2.15,
      height: h,
      child: Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < 4; i++)
            Transform.translate(
              offset: Offset((i - 1.5) * cardWidth * 0.52, 0),
              child: Transform.rotate(
                angle: angles[i],
                alignment: Alignment.bottomCenter,
                child: _MiniCard(color: colors[i], width: cardWidth),
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniCard extends StatelessWidget {
  final Color color;
  final double width;
  const _MiniCard({required this.color, required this.width});

  @override
  Widget build(BuildContext context) {
    final h = width * 1.42;
    return Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(color, Colors.white, 0.28)!,
            color,
            Color.lerp(color, Colors.black, 0.22)!,
          ],
        ),
        borderRadius: BorderRadius.circular(width * 0.14),
        border: Border.all(color: Colors.white, width: width * 0.055),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: width * 0.10,
            offset: Offset(0, width * 0.05),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: -0.5,
            child: Container(
              width: width * 0.86,
              height: h * 0.62,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.all(
                  Radius.elliptical(width * 0.43, h * 0.31),
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.92),
                  width: width * 0.045,
                ),
              ),
            ),
          ),
          Transform.rotate(
            angle: -0.28,
            child: Text(
              'UNO',
              style: TextStyle(
                fontSize: width * 0.30,
                fontWeight: FontWeight.w900,
                fontStyle: FontStyle.italic,
                letterSpacing: -width * 0.01,
                color: const Color(0xFFFFD54F),
                shadows: [
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.85),
                    offset: Offset(width * 0.025, width * 0.025),
                    blurRadius: 0,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shield, crown and laurel, painted with gold gradients.
class _CrestPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;

    _laurel(canvas, size, flip: false);
    _laurel(canvas, size, flip: true);

    // ---- Shield ----
    final shield = _shieldPath(size, inset: 0);
    // Soft shadow under the shield.
    canvas.save();
    canvas.translate(0, h * 0.012);
    canvas.drawPath(
      shield,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.restore();

    final goldShader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color(0xFFFFE9A8),
        Color(0xFFF2D38A),
        Color(0xFFD9A92F),
        Color(0xFFA87B24),
        Color(0xFFE8C96A),
      ],
      stops: [0.0, 0.3, 0.55, 0.85, 1.0],
    ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(shield, Paint()..shader = goldShader);
    canvas.drawPath(
      shield,
      Paint()
        ..color = const Color(0xFF7A5514)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.012,
    );

    // Inner shield panel: deep gold field the cards sit on.
    final inner = _shieldPath(size, inset: w * 0.055);
    final innerShader = const RadialGradient(
      center: Alignment(0, -0.25),
      radius: 1.0,
      colors: [Color(0xFFF6DC9A), Color(0xFFD9A92F), Color(0xFF9A742A)],
    ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(inner, Paint()..shader = innerShader);
    canvas.drawPath(
      inner,
      Paint()
        ..color = const Color(0xFF8A6420).withValues(alpha: 0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.008,
    );
    // Hairline echo inside the rim.
    canvas.drawPath(
      _shieldPath(size, inset: w * 0.028),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.005,
    );

    // Small diamond ornaments, top and bottom center of the rim.
    _diamond(canvas, Offset(cx, h * 0.235), w * 0.030);
    _diamond(canvas, Offset(cx, h * 0.905), w * 0.026);

    // ---- Crown above the shield ----
    _crown(canvas, size);
  }

  Path _shieldPath(Size size, {required double inset}) {
    final w = size.width;
    final h = size.height;
    final left = w * 0.14 + inset;
    final right = w * 0.86 - inset;
    final top = h * 0.20 + inset * 0.8;
    final bottom = h * 0.97 - inset * 0.8;
    final cx = w / 2;
    return Path()
      // Top edge, gently arched with a center peak.
      ..moveTo(left, top + h * 0.03)
      ..quadraticBezierTo(cx - w * 0.18, top - h * 0.015, cx, top)
      ..quadraticBezierTo(cx + w * 0.18, top - h * 0.015, right, top + h * 0.03)
      // Right side sweeping down to the bottom point.
      ..cubicTo(
        right,
        top + h * 0.34,
        right - w * 0.06,
        bottom - h * 0.20,
        cx,
        bottom,
      )
      ..cubicTo(
        left + w * 0.06,
        bottom - h * 0.20,
        left,
        top + h * 0.34,
        left,
        top + h * 0.03,
      )
      ..close();
  }

  void _crown(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cw = w * 0.40; // crown width
    final baseY = h * 0.205; // bottom of the crown band
    final bandH = h * 0.045;
    final peakY = h * 0.045;
    final left = cx - cw / 2;
    final right = cx + cw / 2;

    // Red velvet cap behind the gold arches.
    final cap = Path()
      ..moveTo(left + cw * 0.06, baseY - bandH)
      ..quadraticBezierTo(
        cx,
        peakY - h * 0.01,
        right - cw * 0.06,
        baseY - bandH,
      )
      ..close();
    canvas.drawPath(
      cap,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFB30E14), Color(0xFF6E0A10)],
        ).createShader(Rect.fromLTWH(left, peakY, cw, baseY - peakY)),
    );

    // Gold points of the crown.
    final gold = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFE9A8), Color(0xFFD9A92F), Color(0xFF9A742A)],
      ).createShader(Rect.fromLTWH(left, peakY, cw, baseY - peakY));
    final points = Path()
      ..moveTo(left, baseY - bandH * 0.4)
      ..lineTo(left + cw * 0.04, peakY + h * 0.055)
      ..lineTo(left + cw * 0.24, baseY - bandH - h * 0.035)
      ..lineTo(cx, peakY)
      ..lineTo(right - cw * 0.24, baseY - bandH - h * 0.035)
      ..lineTo(right - cw * 0.04, peakY + h * 0.055)
      ..lineTo(right, baseY - bandH * 0.4)
      ..close();
    canvas.drawPath(points, gold);
    canvas.drawPath(
      points,
      Paint()
        ..color = const Color(0xFF7A5514)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.006,
    );

    // Orbs on the three peaks.
    for (final p in [
      Offset(left + cw * 0.04, peakY + h * 0.045),
      Offset(cx, peakY - h * 0.008),
      Offset(right - cw * 0.04, peakY + h * 0.045),
    ]) {
      canvas.drawCircle(p, w * 0.020, Paint()..color = GameColors.goldPale);
      canvas.drawCircle(
        p,
        w * 0.020,
        Paint()
          ..color = const Color(0xFF7A5514)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.004,
      );
    }

    // Crown band with jewels.
    final band = RRect.fromRectAndRadius(
      Rect.fromLTWH(left - cw * 0.02, baseY - bandH, cw * 1.04, bandH),
      Radius.circular(bandH * 0.35),
    );
    canvas.drawRRect(band, gold);
    canvas.drawRRect(
      band,
      Paint()
        ..color = const Color(0xFF7A5514)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.006,
    );
    const jewelColors = [
      Color(0xFF00A651),
      Color(0xFFED1C24),
      Color(0xFF1E88E5),
      Color(0xFFED1C24),
      Color(0xFF00A651),
    ];
    for (var i = 0; i < jewelColors.length; i++) {
      final x = cx + (i - 2) * cw * 0.19;
      canvas.drawCircle(
        Offset(x, baseY - bandH / 2),
        bandH * 0.26,
        Paint()..color = jewelColors[i],
      );
      canvas.drawCircle(
        Offset(x - bandH * 0.08, baseY - bandH / 2 - bandH * 0.08),
        bandH * 0.08,
        Paint()..color = Colors.white.withValues(alpha: 0.8),
      );
    }
  }

  /// Laurel branch curving up one side of the shield.
  void _laurel(Canvas canvas, Size size, {required bool flip}) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final leafPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFF2D38A), Color(0xFFB9821E)],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    // Stem arc.
    final stem = Path();
    const leaves = 9;
    final points = <Offset>[];
    for (var i = 0; i <= leaves; i++) {
      final t = i / leaves; // 0 bottom -> 1 top
      final angle = math.pi * (0.52 + 0.62 * t); // sweep up the side
      final rx = w * 0.465;
      final ry = h * 0.40;
      final center = Offset(cx, h * 0.60);
      var p = Offset(
        center.dx + math.cos(angle) * rx,
        center.dy + math.sin(angle) * ry,
      );
      if (flip) p = Offset(w - p.dx, p.dy);
      points.add(p);
      if (i == 0) {
        stem.moveTo(p.dx, p.dy);
      } else {
        stem.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
      stem,
      Paint()
        ..color = const Color(0xFFB9821E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.010
        ..strokeCap = StrokeCap.round,
    );

    // Leaves angled outward along the stem, larger mid-branch.
    for (var i = 1; i < points.length; i++) {
      final p = points[i];
      final t = i / leaves;
      final len = w * (0.075 + 0.05 * math.sin(t * math.pi));
      final dir = flip ? 1.0 : -1.0;
      final angle = dir * (0.85 - 0.55 * t) + (flip ? 0 : math.pi);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(angle);
      final leaf = Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(len * 0.45, -len * 0.30, len, 0)
        ..quadraticBezierTo(len * 0.45, len * 0.30, 0, 0)
        ..close();
      canvas.drawPath(leaf, leafPaint);
      canvas.drawLine(
        Offset.zero,
        Offset(len * 0.92, 0),
        Paint()
          ..color = const Color(0xFF7A5514).withValues(alpha: 0.6)
          ..strokeWidth = w * 0.004,
      );
      canvas.restore();
    }
  }

  void _diamond(Canvas canvas, Offset c, double r) {
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..lineTo(c.dx + r * 0.72, c.dy)
      ..lineTo(c.dx, c.dy + r)
      ..lineTo(c.dx - r * 0.72, c.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFF8A6420));
    canvas.drawCircle(c, r * 0.32, Paint()..color = GameColors.goldPale);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
