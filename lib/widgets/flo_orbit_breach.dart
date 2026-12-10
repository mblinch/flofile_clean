import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Dark photo loading: Earth's limb from orbit — black space, a thin
/// glowing band of atmosphere, a sunrise glint on the horizon — and a
/// little rocket climbing up out of the night side and breaking through
/// the glow as the photos load.
///
/// [progress] (0..1) drives the climb; null drifts slowly. When [depart]
/// turns true the ship accelerates away, the scene fades, and
/// [onDeparted] fires.
class FloOrbitBreach extends StatefulWidget {
  const FloOrbitBreach({
    super.key,
    this.progress,
    this.depart = false,
    this.onDeparted,
  });

  final double? progress;
  final bool depart;
  final VoidCallback? onDeparted;

  @override
  State<FloOrbitBreach> createState() => _FloOrbitBreachState();
}

class _FloOrbitBreachState extends State<FloOrbitBreach>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _t = 0;

  /// Shown climb, eased toward the target so jumps in progress glide.
  double _p = 0;

  /// Position along the flight curve (0 = off-frame corner, 1 = high
  /// above the horizon) and its velocity, run as a damped spring so the
  /// ship never jumps when progress does.
  double _s = 0;
  double _v = 0;
  double? _departT;
  bool _notified = false;

  /// Consecutive smooth frames, and how long take-off has been waiting.
  int _calm = 0;
  double _departWait = 0;

  /// Dawn: smoothed loading progress. Drives the sunrise, how far the lit
  /// atmosphere has spread along the horizon, and the camera's slow rise.
  double _dawn = 0;

  /// Seconds since the ship punched through the glow (null until it does),
  /// and where along the horizon it happened.
  double? _breachT;
  double _breachX = 0;

  static const double _departDur = 1.3;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration now) {
    final raw = (now - _last).inMicroseconds / 1e6;
    // Loading work freezes the odd frame. Cap the step so the ship pauses
    // through a freeze and carries on, instead of jumping ahead after it.
    final dt = raw.clamp(0.0, 1 / 30);
    _last = now;
    _calm = raw > 0.03 ? 0 : _calm + 1;
    _t += dt;
    final real = widget.progress;
    // Never stall: a slow floor keeps the ship moving while progress is
    // unknown or sits still; real progress pulls it ahead.
    // Keeps a steady climb going from the moment it enters, so it never
    // parks at the bottom edge while loading sits on one step.
    final floor = 0.9 * (1 - math.exp(-math.max(0.0, _t - 0.4) / 3.5));
    final target = math.max(floor, (real ?? 0).clamp(0.0, 1.0) * 0.96);
    _p = target;
    // One continuous goal: the fly-in carries it to ~22% of the curve,
    // loading progress takes it the rest of the way.
    final entry = 0.22 * Curves.easeOut.transform((_t / 2.2).clamp(0.0, 1.0));
    final goal = math.max(entry,
        0.22 + 0.78 * _p * Curves.easeIn.transform((_t / 2.2).clamp(0.0, 1.0)));
    // Critically damped spring, small steps for stability.
    const k = 5.0;
    final damp = 2 * math.sqrt(k);
    var rem = dt;
    while (rem > 0) {
      final h = math.min(rem, 1 / 240);
      final a = (goal - _s) * k - _v * damp;
      _v += a * h;
      _v = _v.clamp(-0.45, 0.45);
      _s += _v * h;
      rem -= h;
    }
    _dawn += (_p - _dawn) * (1 - math.exp(-dt * 1.1));
    if (_breachT != null) _breachT = _breachT! + dt;
    if (widget.depart) _departWait += raw.clamp(0.0, 0.1);
    // The workspace builds as loading ends, which freezes a few frames.
    // Hold the take-off until frames run smoothly again (or 1.5 s), so the
    // fast part of the flight is never interrupted.
    if (widget.depart &&
        (_departT != null || _calm >= 8 || _departWait > 1.5)) {
      _departT = (_departT ?? 0) + dt;
      if (_departT! >= _departDur && !_notified) {
        _notified = true;
        widget.onDeparted?.call();
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = _departT == null ? 0.0 : (_departT! / _departDur).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, c) {
        final size = c.biggest;
        // The camera rises a touch with the load: the horizon sinks.
        final limbY = size.height * (0.585 + 0.035 * _dawn);
        // Climb at 45° up-right: out of the night side, through the glow
        // just right of the sunrise, and on up into space.
        final h = size.height;
        final cross = Offset(size.width / 2, limbY);
        // Art frame (1024×1224); ship + rider.
        final shipH = (size.shortestSide * 0.10).clamp(48.0, 92.0);
        final shipW = shipH * 1024 / 1224;
        // Straight up the middle of the frame (the art's ship axis sits a
        // little right of the frame centre, so nudge it back).
        final x0 = size.width / 2 - 82.6 / 1224 * shipH;
        final start = Offset(x0, cross.dy + 0.10 * h);
        final end = Offset(x0, cross.dy - 0.30 * h);
        // Entrance: sweep in from beyond the bottom-left corner to just
        // under the horizon, then the climb follows loading progress.
        final offscreen = Offset(x0, h + shipH * 1.3);
        // Smooth arc: corner → (bending past just under the horizon) → up.
        // Linger at the sun: the curve crosses the horizon around 63% of
        // the way along, so stretch time there (about 2.5x slower).
        double warp(double u) {
          double tanh(double x) {
            final e = math.exp(2 * x);
            return (e - 1) / (e + 1);
          }

          double f(double v) => v - 0.6 * 0.13 * tanh((v - 0.63) / 0.13);
          return (f(u) - f(0)) / (f(1) - f(0));
        }

        final s01 = warp(_s.clamp(0.0, 1.0));
        Offset bez(double u) {
          final a = Offset.lerp(offscreen, start, u)!;
          final b = Offset.lerp(start, end, u)!;
          return Offset.lerp(a, b, u)!;
        }

        // Depart: accelerate along the same heading and out of frame.
        final away = d * d * math.max(size.width, h) * 0.9;
        final bob = math.sin(_t * 1.6) * 1.5;
        final pos = bez(s01) + Offset(bob * 0.4, -away);
        final x = pos.dx;
        final y = pos.dy;
        // Horizon height under the ship (the limb is a very wide arc).
        final er = size.width * 1.9;
        final ex = x - size.width / 2;
        final limbAtShip =
            limbY + er - math.sqrt(math.max(0.0, er * er - ex * ex));
        if (_breachT == null && _t > 0.5 && y < limbAtShip) {
          _breachT = 0;
          _breachX = x;
        }
        final intro = Curves.easeOut.transform((_t / 0.7).clamp(0.0, 1.0));
        final fade = intro *
            (1 -
                Curves.easeInOutSine
                    .transform(((d - 0.3) / 0.7).clamp(0.0, 1.0)));
        final lit = Curves.easeInOut.transform(
          ((limbAtShip + h * 0.05 - y) / (h * 0.13)).clamp(0.0, 1.0),
        );
        return Opacity(
          opacity: fade,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _OrbitPainter(
                  t: _t,
                  // The horizon clears as soon as loading ends, without
                  // waiting for the ship's take-off.
                  earth: 1 -
                      Curves.easeInOutSine
                          .transform((_departWait / 1.1).clamp(0.0, 1.0)),
                  // Stars are gone by the first half of the ship's exit, so
                  // the frame is clean black well before the app fades up.
                  stars: 1 -
                      Curves.easeInOutSine
                          .transform((d / 0.5).clamp(0.0, 1.0)),
                  limbY: limbY,
                  ship: Offset(x, y),
                  shipH: shipH,
                  thrust: 1 + d * 1.5,
                  dawn: (_dawn + d * 0.6).clamp(0.0, 1.0),
                  breachT: _breachT,
                  breachX: _breachX,
                  lit: lit,
                ),
              ),
              Positioned(
                left: x - shipW * 0.5,
                top: y - shipH * 0.5,
                width: shipW,
                height: shipH,
                child: _ShipWithRider(
                  // Dim on the night side, sunlit once it clears the limb.
                  lit: lit,
                  // Toward the sun, in the ship's local frame.
                  sunDir: () {
                    final v = Offset(size.width * 0.5, limbY) - pos;
                    // (sun sits on the horizon, left of centre)
                    final len = v.distance;
                    return len == 0 ? Offset.zero : v / len;
                  }(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The loading rocket with the photographer riding on top, in its own
/// 45° pose, lit by the low sun: dim and cool on the night side, then
/// warm with a bright rim on the sun-facing edge once in sunlight.
class _ShipWithRider extends StatelessWidget {
  const _ShipWithRider({required this.lit, required this.sunDir});

  /// 0 = in Earth's shadow, 1 = full sunlight.
  final double lit;

  /// Unit vector from the ship toward the sun.
  final Offset sunDir;

  @override
  Widget build(BuildContext context) {
    Widget layer(String name) => Image.asset(
          'assets/images/$name.png',
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
        );
    // Photographer plus his monopod, lengthened to reach the cone.
    final figure = Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        const CustomPaint(painter: _MonopodPainter()),
        const CustomPaint(painter: FloRiderCameraPainter()),
        layer('loading_hero'),
        const CustomPaint(painter: FloRiderShutterArmPainter()),
      ],
    );
    final art = Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        // The art is baked at ~45°: stand the ship on its tail and put the
        // photographer on the nose.
        Transform.rotate(angle: -0.813, child: layer('loading_rocket')),
        FractionalTranslation(
          // Striding pose: front foot on the very tip of the nose, back
          // foot down on the angled side, monopod on the other slope.
          translation: const Offset(-4 / 1024, -345 / 1224),
          // Leaning back a touch, pivoting on the front foot, which swings
          // the back foot in so its toes rest on the angled side.
          child: Transform.rotate(
            angle: -0.17,
            alignment: const Alignment(
              582 / 1024 * 2 - 1,
              405 / 1224 * 2 - 1,
            ),
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                // Dark outline so his legs read against the same-blue cone.
                for (final o in const [
                  Offset(-5, -5),
                  Offset(5, -5),
                  Offset(-5, 5),
                  Offset(5, 5),
                ])
                  FractionalTranslation(
                    translation: Offset(o.dx / 1024, o.dy / 1224),
                    child: ColorFiltered(
                      colorFilter: const ColorFilter.mode(
                        Color(0xFF093EAA),
                        BlendMode.srcIn,
                      ),
                      child: figure,
                    ),
                  ),
                layer('loading_cape'),
                figure,
              ],
            ),
          ),
        ),
      ],
    );
    // Shadow side: dark and slightly blue. Sunlit: full colour nudged warm.
    final k = 0.28 + 0.72 * lit;
    final warm = 0.10 * lit;
    final grade = ColorFilter.matrix(<double>[
      k * (1 + warm),
      0,
      0,
      0,
      0,
      0,
      k * (1 + warm * 0.4),
      0,
      0,
      0,
      0,
      0,
      k * (1 - warm * 0.6) + (1 - lit) * 0.06,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ]);
    final rimA = (lit * 0.95).clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        // Rim light: a warm silhouette nudged toward the sun, peeking out
        // past the sun-facing edge.
        if (rimA > 0.01)
          Transform.translate(
            offset: sunDir * 2.2,
            child: Opacity(
              opacity: rimA,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 0.8, sigmaY: 0.8),
                child: ColorFiltered(
                  colorFilter: const ColorFilter.mode(
                    Color(0xFFFFD8A0),
                    BlendMode.srcIn,
                  ),
                  child: art,
                ),
              ),
            ),
          ),
        ColorFiltered(colorFilter: grade, child: art),
      ],
    );
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter({
    required this.t,
    required this.earth,
    required this.stars,
    required this.limbY,
    required this.ship,
    required this.shipH,
    required this.thrust,
    required this.dawn,
    required this.breachT,
    required this.breachX,
    required this.lit,
  });

  final double t;

  /// 1 = Earth, sun and atmosphere fully shown; 0 = only stars and ship.
  final double earth;

  /// Star brightness, 1 → 0 as the ship leaves.
  final double stars;
  final double limbY;
  final Offset ship;
  final double shipH;
  final double thrust;

  /// 0 = first light, 1 = the whole horizon lit.
  final double dawn;
  final double? breachT;
  final double breachX;
  final double lit;

  static double _smooth(double x) {
    final k = x.clamp(0.0, 1.0);
    return k * k * (3 - 2 * k);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFF000002));

    // Earth: a huge circle whose top just reaches the limb line.
    final r = w * 1.9;
    final c = Offset(w / 2, limbY + r);
    double limbAt(double x) {
      final dx = x - c.dx;
      return c.dy - math.sqrt(math.max(0.0, r * r - dx * dx));
    }

    final sun = Offset(w * 0.5, limbY + h * (0.016 - 0.022 * dawn));
    final pulse = 1 + 0.03 * math.sin(t * 1.1);

    // Stars: three depths drifting slowly left, twinkling, washed out
    // near the sun as it brightens.
    final rnd = math.Random(11);
    final star = Paint();
    final wash = h * (0.16 + 0.22 * dawn);
    for (var i = 0; i < 130; i++) {
      final z = 0.3 + 0.7 * rnd.nextDouble();
      final bx = rnd.nextDouble() * w;
      final by = rnd.nextDouble() * limbY * 0.96;
      final x = (bx - t * z * 2.4) % w;
      final tw = 0.55 + 0.45 * math.sin(t * (0.5 + rnd.nextDouble()) + i * 1.7);
      final near = (Offset(x, by) - sun).distance / wash;
      final a = (0.10 + 0.42 * z * z) * tw * _smooth(near - 0.35) * stars;
      if (a < 0.01) continue;
      star.color = Color.fromRGBO(214, 226, 255, a);
      canvas.drawCircle(Offset(x, by), 0.45 + 0.75 * z, star);
    }

    // Everything of the Earth (sun, glow, surface) fades as one layer.
    final earthLayer = earth < 0.999;
    if (earthLayer) {
      canvas.saveLayer(Offset.zero & size,
          Paint()..color = Color.fromRGBO(255, 255, 255, earth));
    }

    // Sun bloom behind the Earth: grows as day breaks.
    final bloomR = h * (0.17 + 0.13 * dawn) * pulse;
    canvas.drawCircle(
      sun,
      bloomR,
      Paint()
        ..shader = ui.Gradient.radial(
          sun,
          bloomR,
          [
            Color.fromRGBO(255, 190, 112, 0.50 + 0.18 * dawn),
            const Color(0x33FF8F40),
            const Color(0x00FF8F40),
          ],
          const [0.0, 0.36, 1.0],
        ),
    );
    canvas.drawCircle(
      sun,
      h * 0.028,
      Paint()
        ..shader = ui.Gradient.radial(
          sun,
          h * 0.028,
          const [Color(0xFFFFFFFA), Color(0xFFFFF0D0), Color(0x00FFD9A0)],
          const [0.0, 0.6, 1.0],
        ),
    );

    // Atmosphere: one radial falloff from a white-hot edge through cyan
    // and blue into space. The lit stretch spreads outward from the sun
    // as loading progresses; the rest of the limb stays a dim blue line.
    final g = h * 0.095;
    final outer = r + g;
    final edgeY = limbAt(0);
    final band = Rect.fromLTRB(0, limbY - g - 4, w, edgeY + 6);
    canvas.saveLayer(band, Paint());
    canvas.drawCircle(
      c,
      outer,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          outer,
          const [
            Color(0xFFEAF7FF),
            Color(0xE68CCBFF),
            Color(0x8C3F8CF0),
            Color(0x2E1C56C8),
            Color(0x00102A80),
          ],
          [
            r / outer,
            (r + h * 0.005) / outer,
            (r + h * 0.018) / outer,
            (r + h * 0.046) / outer,
            1.0,
          ],
        ),
    );
    final reach = w * (0.14 + 1.05 * _smooth(dawn));
    final base = 0.24 + 0.30 * dawn;
    canvas.drawRect(
      band,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset(sun.dx - reach, 0),
          Offset(sun.dx + reach, 0),
          [
            Color.fromRGBO(255, 255, 255, base),
            Color.fromRGBO(255, 255, 255, 0.5 + base / 2),
            const Color(0xFFFFFFFF),
            Color.fromRGBO(255, 255, 255, 0.5 + base / 2),
            Color.fromRGBO(255, 255, 255, base),
          ],
          const [0.0, 0.28, 0.5, 0.72, 1.0],
        ),
    );
    canvas.restore();

    // Night side.
    canvas.drawCircle(
      c,
      r + 0.5,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, limbY),
          Offset(0, limbY + h * 0.4),
          const [Color(0xFF04060A), Color(0xFF000001)],
        ),
    );

    // City lights: a few warm clusters on the dark surface, flattened by
    // the grazing view, shimmering faintly.
    final lr = math.Random(5);
    final light = Paint();
    for (var k = 0; k < 11; k++) {
      final cx = w * (0.04 + 0.92 * lr.nextDouble());
      final depth = h * (0.035 + 0.13 * lr.nextDouble());
      final spread =
          w * (0.018 + 0.03 * lr.nextDouble()) * (depth / (h * 0.1) + 0.5);
      final n = 10 + lr.nextInt(14);
      for (var i = 0; i < n; i++) {
        final ax = (lr.nextDouble() + lr.nextDouble() - 1) * spread;
        final ay = (lr.nextDouble() + lr.nextDouble() - 1) * spread * 0.2;
        final x = cx + ax;
        final y = limbAt(x) + depth + ay;
        final tw =
            0.7 + 0.3 * math.sin(t * (1.2 + lr.nextDouble() * 2) + i * 2.3 + k);
        light.color =
            Color.fromRGBO(255, 214, 150, (0.10 + 0.26 * lr.nextDouble()) * tw);
        canvas.drawCircle(Offset(x, y), 0.5 + 0.6 * lr.nextDouble(), light);
      }
    }

    // The band warms to gold either side of the sun.
    final sweep = 0.22 + 0.16 * dawn;
    final sunAng = math.atan2(sun.dy - c.dy, sun.dx - c.dx);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r + h * 0.004),
      sunAng - sweep / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = h * 0.009
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.004)
        ..shader = ui.Gradient.linear(
          Offset(sun.dx - r * sweep / 2, 0),
          Offset(sun.dx + r * sweep / 2, 0),
          const [
            Color(0x00FFB060),
            Color(0xCCFFC27A),
            Color(0xFFFFE7C2),
            Color(0xCCFFC27A),
            Color(0x00FFB060),
          ],
          const [0.0, 0.38, 0.5, 0.62, 1.0],
        ),
    );

    // Sun's core peeking over the edge, with an anamorphic streak that
    // stretches as the light builds.
    final peek = Offset(sun.dx, limbAt(sun.dx) - h * 0.002);
    final coreR = h * (0.016 + 0.012 * dawn) * pulse;
    canvas.drawCircle(
      peek,
      coreR,
      Paint()
        ..shader = ui.Gradient.radial(
          peek,
          coreR,
          const [Color(0xFFFFFFFF), Color(0xAAFFE9C4), Color(0x00FFD08A)],
          const [0.0, 0.4, 1.0],
        ),
    );
    void streak(double width, double height, double alpha) {
      canvas.drawOval(
        Rect.fromCenter(center: peek, width: width, height: height),
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(
            Offset(peek.dx - width / 2, 0),
            Offset(peek.dx + width / 2, 0),
            [
              const Color(0x00FFE2B0),
              Color.fromRGBO(255, 241, 216, alpha),
              const Color(0x00FFE2B0),
            ],
            const [0.0, 0.5, 1.0],
          )
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, height * 0.45),
      );
    }

    streak(w * (0.26 + 0.42 * dawn), h * 0.008, 0.55 + 0.25 * dawn);
    streak(w * (0.10 + 0.12 * dawn), h * 0.020, 0.30);

    // Breach: a flash on the glow and a ripple running out along it.
    final bt = breachT;
    if (bt != null && bt < 1.8) {
      final k = bt / 1.8;
      final p0 = Offset(breachX, limbAt(breachX));
      final fa = math.pow(1 - k, 3).toDouble();
      final fr = shipH * (0.9 + 1.4 * k);
      canvas.drawCircle(
        p0,
        fr,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(
            p0,
            fr,
            [
              Color.fromRGBO(220, 242, 255, 0.85 * fa),
              Color.fromRGBO(120, 190, 255, 0.35 * fa),
              const Color(0x003F8CF0),
            ],
            const [0.0, 0.35, 1.0],
          ),
      );
      final e = 1 - math.pow(1 - k, 3).toDouble();
      for (var i = 0; i < 2; i++) {
        final ek = (e - i * 0.18).clamp(0.0, 1.0);
        if (ek <= 0) continue;
        canvas.drawOval(
          Rect.fromCenter(
            center: p0,
            width: shipH * (1.0 + 9.0 * ek),
            height: shipH * (0.16 + 0.5 * ek),
          ),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..blendMode = BlendMode.plus
            ..color = Color.fromRGBO(
                190, 228, 255, 0.6 * (1 - k) * (1 - k) * (i == 0 ? 1 : 0.5)),
        );
      }
    }

    if (earthLayer) canvas.restore();

    // Exhaust, down-left along the heading: long tapering contrail, hot
    // flame, drifting sparks, and the engine's own glow.
    final nozzle = ship + Offset(82.6, 430.5) * (shipH / 1224);
    final flick = 1 + 0.12 * math.sin(t * 31) + 0.06 * math.sin(t * 47);
    canvas.save();
    canvas.translate(nozzle.dx, nozzle.dy);
    canvas.rotate(math.pi / 2);
    final trailLen = shipH * 5.0 * thrust;
    final trail = Path()
      ..moveTo(0, -shipH * 0.03)
      ..lineTo(trailLen, -shipH * 0.11)
      ..lineTo(trailLen, shipH * 0.11)
      ..lineTo(0, shipH * 0.03)
      ..close();
    canvas.drawPath(
      trail,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(trailLen, 0),
          [
            Color.fromRGBO(210, 230, 255, 0.42),
            Color.fromRGBO(170, 205, 255, 0.10),
            const Color(0x00BFD9FF),
          ],
          const [0.0, 0.2, 0.75],
        )
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, shipH * 0.09),
    );
    final sp = math.Random(3);
    final spark = Paint()..blendMode = BlendMode.plus;
    for (var i = 0; i < 16; i++) {
      final speed = 0.55 + 0.6 * sp.nextDouble();
      final ph = (t * speed + sp.nextDouble()) % 1.0;
      final spreadY = (sp.nextDouble() - 0.5) * shipH * 0.34 * ph;
      final a = (1 - ph) * (1 - ph) * 0.9;
      spark.color = Color.fromRGBO(255, 214, 160, a);
      canvas.drawCircle(
        Offset(shipH * (0.2 + 2.6 * ph) * thrust, spreadY),
        (1.4 - 0.9 * ph) * (shipH / 70),
        spark,
      );
    }
    final flameLen = shipH * 0.36 * flick * thrust;
    final fw = shipH * 0.065;
    canvas.drawPath(
      Path()
        ..moveTo(-2, -fw)
        ..quadraticBezierTo(flameLen * 0.5, -fw, flameLen, 0)
        ..quadraticBezierTo(flameLen * 0.5, fw, -2, fw)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(flameLen, 0),
          const [Color(0xFFFFF6E6), Color(0xDDFFB066), Color(0x00FF7A30)],
          const [0.0, 0.45, 1.0],
        ),
    );
    canvas.restore();
    final glowR = shipH * 0.55 * flick;
    canvas.drawCircle(
      nozzle,
      glowR,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(
          nozzle,
          glowR,
          const [Color(0x66FFD9A8), Color(0x2278B8FF), Color(0x0078B8FF)],
          const [0.0, 0.4, 1.0],
        ),
    );

    // Vignette.
    final vr = math.sqrt(w * w + h * h) / 2;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(w / 2, h * 0.52),
          vr,
          const [Color(0x00000000), Color(0x00000000), Color(0x99000000)],
          const [0.0, 0.62, 1.0],
        ),
    );
  }

  @override
  bool shouldRepaint(_OrbitPainter old) => true;
}

class _MonopodPainter extends CustomPainter {
  const _MonopodPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1224);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(635, 356, 647, 480),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF0878E9),
    );
  }

  @override
  bool shouldRepaint(_MonopodPainter old) => false;
}

/// His arm coming up across the camera body, hand on top where the shutter
/// button sits. Drawn over the figure with a dark edge so it reads against
/// the same-blue camera (art-frame space, 1024×1224).
class FloRiderShutterArmPainter extends CustomPainter {
  const FloRiderShutterArmPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1224);
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(604, 214)
        ..lineTo(626, 186)
        ..lineTo(617, 152),
      stroke(const Color(0xFF093EAA), 26),
    );
    canvas.drawPath(
      Path()
        ..moveTo(574, 232)
        ..lineTo(604, 214)
        ..lineTo(626, 186)
        ..lineTo(617, 152),
      stroke(const Color(0xFF0878E9), 16),
    );
  }

  @override
  bool shouldRepaint(FloRiderShutterArmPainter old) => false;
}

/// The camera body behind the photographer's lens (art-frame space,
/// 1024×1224; drawn behind the figure). Shared with the launch rocket.
class FloRiderCameraPainter extends CustomPainter {
  const FloRiderCameraPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1224);
    // Camera body behind the lens, pressed to his eye: a block with a
    // viewfinder hump, tilted to match the lens.
    final blue = Paint()..color = const Color(0xFF0878E9);
    canvas.save();
    canvas.translate(613, 188);
    canvas.rotate(-0.30);
    canvas.translate(-613, -188);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(594, 150, 626, 200),
        const Radius.circular(6),
      ),
      blue,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(602, 140, 620, 154),
        const Radius.circular(5),
      ),
      blue,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(FloRiderCameraPainter old) => false;
}
