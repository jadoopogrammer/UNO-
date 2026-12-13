import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';
import '../../models/card_type.dart';
import '../../models/uno_card.dart';
import '../cards/uno_card_widget.dart';
import '../theme/game_colors.dart';
import '../theme/royal_widgets.dart';
import '../widgets/card_fan_crest_logo.dart';
import 'lobby_screen.dart';

/// Portrait Grand Plaque loading screen (Muhammad's chosen design):
/// the Card Fan Crest logo as hero, the bulb-lit Grand Plaque title
/// plate below it with cards peeking out at the sides, dotted gold
/// progress, "ENTERING THE ROYAL TABLE..." and rotating tips.
///
/// Shows for ~2.8s (tap to skip after a short moment), then fades
/// into the lobby. Startup/audio init stays in main() exactly as
/// before — this screen only presents, then hands over.
class LoadingScreen extends StatefulWidget {
  /// How long the loading presentation runs before entering the lobby.
  final Duration duration;

  /// Destination after loading; defaults to the lobby/home screen.
  final Widget? destination;

  const LoadingScreen({
    super.key,
    this.duration = const Duration(milliseconds: 2800),
    this.destination,
  });

  @override
  State<LoadingScreen> createState() => _LoadingScreenState();
}

class _LoadingScreenState extends State<LoadingScreen>
    with TickerProviderStateMixin {
  static const _tips = [
    'Tip: Call UNO when you have one card left!',
    'Tip: Save your Wild card for the perfect moment.',
    'Tip: Host a local game and play with friends on the same Wi-Fi.',
    'Tip: A Reverse card can turn the whole table around.',
  ];

  late final AnimationController _progress;
  late final AnimationController _bulbs;
  late final AnimationController _entrance;
  Timer? _tipTimer;
  int _tipIndex = 0;
  bool _navigated = false;
  final Stopwatch _elapsed = Stopwatch();

  @override
  void initState() {
    super.initState();
    _elapsed.start();
    _progress = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _enterLobby();
      })
      ..forward();
    _bulbs = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
    _tipTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      if (!mounted) return;
      setState(() => _tipIndex = (_tipIndex + 1) % _tips.length);
    });
  }

  @override
  void dispose() {
    _tipTimer?.cancel();
    _progress.dispose();
    _bulbs.dispose();
    _entrance.dispose();
    super.dispose();
  }

  void _enterLobby() {
    if (_navigated || !mounted) return;
    _navigated = true;
    _tipTimer?.cancel();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 650),
        pageBuilder: (_, _, _) => widget.destination ?? const LobbyScreen(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  void _onTap() {
    // Tap to skip, but not in the first moment (avoids accidental
    // skips from the tap that launched the app).
    if (_elapsed.elapsedMilliseconds > 800) _enterLobby();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final crestSize = (size.height * 0.27).clamp(150.0, 218.0);
    final plaqueWidth = math.min(size.width - 104, 330.0);
    final plaqueHeight = plaqueWidth * 0.44;

    final entrance = CurvedAnimation(
      parent: _entrance,
      curve: Curves.easeOutCubic,
    );

    return Scaffold(
      body: GestureDetector(
        onTap: _onTap,
        behavior: HitTestBehavior.opaque,
        child: RoyalBackground(
          child: Stack(
            children: [
              // Spotlight wash from above, like the reference.
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -1.05),
                        radius: 1.15,
                        colors: [
                          GameColors.goldPale.withValues(alpha: 0.20),
                          GameColors.gold.withValues(alpha: 0.05),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.45, 0.75],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    children: [
                      const Spacer(flex: 3),
                      FadeTransition(
                        opacity: entrance,
                        child: ScaleTransition(
                          scale: Tween<double>(
                            begin: 0.92,
                            end: 1.0,
                          ).animate(entrance),
                          child: CardFanCrestLogo(size: crestSize),
                        ),
                      ),
                      const SizedBox(height: 20),
                      FadeTransition(
                        opacity: entrance,
                        child: _GrandPlaque(
                          width: plaqueWidth,
                          height: plaqueHeight,
                          bulbs: _bulbs,
                        ),
                      ),
                      const SizedBox(height: 38),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: AnimatedBuilder(
                          animation: _progress,
                          builder: (context, _) =>
                              _DottedProgress(progress: _progress.value),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'ENTERING THE ROYAL TABLE...',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: GameColors.serif,
                          color: GameColors.cream,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 38,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 450),
                          child: Text(
                            _tips[_tipIndex],
                            key: ValueKey(_tipIndex),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFFE5CFA0),
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(flex: 4),
                      const Text(
                        'v1.0.0  •  Royal Casino Luxe',
                        style: TextStyle(
                          color: Color(0xFFB99A5F),
                          fontSize: 10.5,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 22),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Grand Plaque: ornate notched title plate with chasing marquee
/// bulbs, gold serif UNO / MASTER, and UNO cards peeking out behind
/// both sides — rebuilt in portrait from the reference.
class _GrandPlaque extends StatelessWidget {
  final double width;
  final double height;
  final Animation<double> bulbs;

  const _GrandPlaque({
    required this.width,
    required this.height,
    required this.bulbs,
  });

  @override
  Widget build(BuildContext context) {
    Widget peekCard(double angle, double dx, CardColor color) {
      return Transform.translate(
        offset: Offset(dx, height * 0.04),
        child: Transform.rotate(
          angle: angle,
          child: UnoCardWidget(
            card: UnoCard(
              id: 'plaque-peek-$color',
              color: color,
              type: CardType.number,
              numberValue: 7,
            ),
            isFaceDown: true,
            isDiscardCard: true,
            width: 72,
            height: 108,
          ),
        ),
      );
    }

    return SizedBox(
      width: width + 40,
      height: height + 18,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Positioned(left: -4, child: peekCard(-0.48, -8, CardColor.red)),
          Positioned(right: -4, child: peekCard(0.48, 8, CardColor.blue)),
          // Plaque plate with animated bulbs.
          AnimatedBuilder(
            animation: bulbs,
            builder: (context, _) => CustomPaint(
              size: Size(width, height),
              painter: _PlaquePainter(phase: bulbs.value),
            ),
          ),
          // Title inside the plaque.
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RoyalUnoTitle(fontSize: height * 0.46),
              SizedBox(height: height * 0.015),
              Padding(
                padding: const EdgeInsets.only(left: 9),
                child: Text(
                  'MASTER',
                  style: TextStyle(
                    fontFamily: GameColors.serif,
                    color: GameColors.cream,
                    fontSize: height * 0.135,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 9,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Ornate notched plaque outline, like the reference sign.
Path _grandPlaquePath(Size size, double notch) {
  final w = size.width;
  final h = size.height;
  final n = notch;
  return Path()
    ..moveTo(n, 0)
    ..lineTo(w - n, 0)
    ..lineTo(w - n * 0.35, n * 0.45)
    ..lineTo(w, n)
    ..lineTo(w, h - n)
    ..lineTo(w - n * 0.35, h - n * 0.45)
    ..lineTo(w - n, h)
    ..lineTo(n, h)
    ..lineTo(n * 0.35, h - n * 0.45)
    ..lineTo(0, h - n)
    ..lineTo(0, n)
    ..lineTo(n * 0.35, n * 0.45)
    ..close();
}

class _PlaquePainter extends CustomPainter {
  final double phase; // 0..1 bulb chase phase
  const _PlaquePainter({required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    const notch = 26.0;
    final path = _grandPlaquePath(size, notch);

    // Shadow + warm glow.
    canvas.save();
    canvas.translate(0, 8);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.6)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    canvas.restore();
    canvas.drawPath(
      path,
      Paint()
        ..color = GameColors.gold.withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22),
    );

    // Dark burgundy plate.
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF4A1622), Color(0xFF2E0E16), Color(0xFF1D070D)],
        ).createShader(Offset.zero & size),
    );
    // Gold rim.
    canvas.drawPath(
      path,
      Paint()
        ..color = GameColors.gold
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
    // Inner hairline.
    canvas.save();
    canvas.translate(7, 7);
    canvas.drawPath(
      _grandPlaquePath(Size(size.width - 14, size.height - 14), notch * 0.85),
      Paint()
        ..color = GameColors.gold.withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    canvas.restore();

    // Marquee bulbs chasing around the rim.
    final bulbPath = _grandPlaquePath(
      Size(size.width - 22, size.height - 22),
      notch * 0.8,
    ).shift(const Offset(11, 11));
    final metric = bulbPath.computeMetrics().first;
    const spacing = 27.0;
    final count = (metric.length / spacing).floor();
    final step = metric.length / count;
    for (var i = 0; i < count; i++) {
      final tangent = metric.getTangentForOffset(i * step);
      if (tangent == null) continue;
      // Alternating chase: brightness waves around the plaque.
      final wave = 0.5 + 0.5 * math.sin((i / count * 6 - phase) * math.pi * 2);
      final lit = wave > 0.45;
      final center = tangent.position;
      if (lit) {
        canvas.drawCircle(
          center,
          8.5,
          Paint()
            ..color = GameColors.goldPale.withValues(alpha: 0.35 * wave)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
      }
      canvas.drawCircle(
        center,
        4.1,
        Paint()
          ..color = lit
              ? Color.lerp(GameColors.gold, const Color(0xFFFFF6D8), wave)!
              : const Color(0xFF8A6420),
      );
      canvas.drawCircle(
        center + const Offset(-1.2, -1.2),
        1.4,
        Paint()..color = Colors.white.withValues(alpha: lit ? 0.9 : 0.35),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PlaquePainter old) => old.phase != phase;
}

/// Dotted gold progress from the reference: dots light up left to
/// right as loading advances.
class _DottedProgress extends StatelessWidget {
  final double progress; // 0..1
  const _DottedProgress({required this.progress});

  @override
  Widget build(BuildContext context) {
    const dots = 24;
    final lit = (progress.clamp(0.0, 1.0) * dots).ceil();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < dots; i++) ...[
          if (i > 0) const SizedBox(width: 7),
          Container(
            width: 6.5,
            height: 6.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < lit
                  ? GameColors.goldPale
                  : GameColors.gold.withValues(alpha: 0.22),
              boxShadow: i < lit
                  ? [
                      BoxShadow(
                        color: GameColors.gold.withValues(alpha: 0.85),
                        blurRadius: 7,
                      ),
                    ]
                  : null,
            ),
          ),
        ],
      ],
    );
  }
}
