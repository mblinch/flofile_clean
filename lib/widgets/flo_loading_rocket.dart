import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Animated rocket loading hero — Earth on takeoff, then stars, exhaust, art.
///
/// Transparent; the parent splash paints [nocturneBg]. Matches
/// `design/loading/FloFile loading hero.html`.
///
/// One [Ticker] drives a [ChangeNotifier]. Effects repaint via
/// [CustomPaint.repaint]; rocket PNG layers stay cached and only move/rotate
/// through [Transform] / [ListenableBuilder] — no per-frame [setState].
///
/// Hub handoff: [beginDepart] parks a tiny ship in the top-right and slows
/// the stars. Go time calls [beginSessionCruise] (recenter) then
/// [beginSessionLand] (moon finale). Moon appears only on the session loading
/// finale (not cold-start boot): ship flies off, moon rises, little
/// photographer drops in from the top and lands proud with cape flowing.
/// One continuous instance — never remount.
class FloLoadingRocket extends StatefulWidget {
  const FloLoadingRocket({
    super.key,
    this.depart = false,
    this.onDeparted,
    this.claimActive = true,
    this.cruiseOnly = false,
    this.progress,
  });

  /// Hub: park tiny in the corner. Session overlay rockets: start land finale.
  final bool depart;

  /// Called once after the exit finishes (or immediately if reduce-motion).
  final VoidCallback? onDeparted;

  /// Boot hero only. Session / remote overlays pass false so they do not steal
  /// the launch-root rocket singleton or reset [departed].
  final bool claimActive;

  /// Skip pad lift-off and start already in space (session / folder loading).
  final bool cruiseOnly;

  /// Optional 0..1 session load progress (kept for callers; land drives moon).
  final double? progress;

  static const double _assetW = 1024;
  static const double _assetH = 1224;
  static const Offset _nozzleAsset = Offset(256, 968);
  static const Offset _capePivotAsset = Offset(530, 210);

  /// Soft cap so exhaust never floods the UI thread.
  static const int _maxPuffs = 36;

  /// Full-bleed field (matches loading-hero HTML density).
  static const int _starCount = 170;

  /// Hub: ease into the tiny top-right park.
  static const Duration parkDuration = Duration(milliseconds: 900);

  /// Go time: ease from park back to center cruise.
  static const Duration recenterDuration = Duration(milliseconds: 750);

  /// Legacy name — hub park uses [parkDuration].
  static const Duration departDuration = parkDuration;

  /// Tiny parked ship scale (of the normal cruise frame) — distant speck.
  static const double parkScale = 0.09;

  /// Cold-start hero size relative to the original full-size frame. The park
  /// speck divides this back out so the hub corner ship keeps its size.
  static const double _bootHeroScale = 0.72;

  /// Session finale: fly off → moon pops → hero lands → hand off.
  static const Duration landDuration = Duration(milliseconds: 3400);

  /// Land timeline beats (fractions of [landDuration]).
  static const double _landFlyEnd = 0.22;
  static const double _landMoonEnd = 0.34;
  static const double _landTouchEnd = 0.52;

  /// Cruise star speed after lift-off (before / during early exit).
  static const double _cruiseSpeed = 1.0;

  /// Idle hub star speed as a fraction of cruise (very slow drift).
  static const double _idleSpeedFrac = 0.06;

  /// How quickly speed lerps toward idle after depart starts (per second).
  static const double _speedEasePerSec = 3.2;

  /// Active rocket state (at most one during boot → hub).
  static _FloLoadingRocketState? _active;

  /// True after the continuous hero has left the frame (hub may show options).
  static final ValueNotifier<bool> departed = ValueNotifier<bool>(false);

  /// Whether a live rocket instance is mounted.
  static bool get hasActive => _active != null;

  /// Hub: shrink into the top-right corner; stars ease to idle.
  static void beginDepart() => _active?._beginPark();

  /// Go time / session load: fly the parked ship back to center cruise.
  static void beginSessionCruise() => _active?._beginSessionCruise();

  /// Session load finished: moon-land finale, then [onDone].
  static void beginSessionLand({VoidCallback? onDone}) =>
      _active?._beginSessionLand(onDone);

  /// True while the continuous hero is parked on the hub.
  static bool get isParked => _active?._parked ?? false;

  /// Dev/temp: reset timeline to pad lift-off on the same instance (no remount).
  static void replayFromStart() => _active?._replayFromStart();

  /// Stop exhaust / ticker entirely (non-hub dismiss path).
  static void pauseHeavyWork() => _active?._pauseHeavyWork();

  @override
  State<FloLoadingRocket> createState() => _FloLoadingRocketState();
}

class _FloLoadingRocketState extends State<FloLoadingRocket>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final _RocketAnim _anim;
  late final _EffectsPainter _effectsPainter;

  Duration? _lastTick;
  /// Ticker clock origin so [replayFromStart] can zero the timeline in place.
  Duration _timelineOrigin = Duration.zero;
  bool _reduceMotion = false;
  bool _heavyPaused = false;

  bool _departing = false;
  bool _departed = false;
  bool _departedNotified = false;
  double _exitT = 0;

  /// Hub: shrink into the top-right corner (0 → 1).
  bool _parking = false;
  bool _parked = false;
  double _parkT = 0;

  /// Go time: ease from park back to center cruise (0 → 1).
  bool _recentering = false;
  double _recenterT = 0;
  bool _sessionCruise = false;
  VoidCallback? _sessionLandDone;

  /// After hub handoff / hot reload, schedule the first floater pass soon.
  bool _hubFloaterPrimed = false;

  // Cached PNG layers — built once, never recreated per frame.
  Widget? _rocketBody;
  Widget? _rocketCape;
  Widget? _rocketHero;
  Widget? _moonLayer;
  double _cachedLayerW = -1;
  double _cachedLayerH = -1;
  double _cachedMoonSize = -1;

  @override
  void initState() {
    super.initState();
    if (widget.claimActive) {
      FloLoadingRocket._active = this;
      FloLoadingRocket.departed.value = false;
    }
    _anim = _RocketAnim();
    _effectsPainter = _EffectsPainter(_anim);
    _departing = widget.depart;
    if (widget.cruiseOnly) {
      // Jump past pad lift-off so the photog + rocket are already cruising.
      _timelineOrigin = const Duration(seconds: -4);
      _anim.earthGone = true;
      _anim.space = 1;
      _anim.speed = FloLoadingRocket._cruiseSpeed;
      // Moon stays off until the land finale; landMode arms the exit path.
      _anim.moonEnabled = true;
      _anim.moonRise = 0;
      _anim.landMode = true;
      // Boot splash uses ~42vmin; session pane is shorter (title chrome) so
      // keep the ship smaller or it reads as zoomed-in / cropped.
      _anim.compactHero = true;
    }
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant FloLoadingRocket oldWidget) {
    super.didUpdateWidget(oldWidget);
    _anim.compactHero =
        widget.cruiseOnly || _sessionCruise || (_departing && _anim.landMode);
    if (widget.depart && !oldWidget.depart) {
      if (widget.cruiseOnly) {
        _beginDepart();
      } else {
        _beginPark();
      }
    }
    if (widget.progress != oldWidget.progress) {
      _syncMoonFromProgress();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    for (final asset in const [
      'assets/images/loading_rocket.png',
      'assets/images/loading_cape.png',
      'assets/images/loading_hero.png',
    ]) {
      precacheImage(AssetImage(asset), context);
    }
    if (_reduceMotion && (widget.depart || _departing || _parking)) {
      if (widget.cruiseOnly || _anim.landMode) {
        _markDeparted();
      } else {
        _markParked();
      }
    }
  }

  @override
  void dispose() {
    if (widget.claimActive && FloLoadingRocket._active == this) {
      FloLoadingRocket._active = null;
    }
    _ticker.dispose();
    _anim.dispose();
    super.dispose();
  }

  /// Hub ready: shrink into the top-right; keep flying tiny while stars idle.
  void _beginPark() {
    if (_parked || _parking || _sessionCruise || _departing) return;
    _parking = true;
    _parkT = 0;
    _anim.earthGone = true;
    _anim.space = 1;
    _anim.rocketVisible = true;
    _anim.floaterActive = false;
    _anim.floaterOpacity = 0;
    if (_reduceMotion) {
      _markParked();
    }
  }

  /// Go time: fly the parked ship back to center and cruise while session loads.
  void _beginSessionCruise() {
    if (_sessionCruise || _departing) return;
    _parking = false;
    _parked = false;
    _recentering = true;
    _recenterT = 0;
    _sessionCruise = true;
    _departed = true; // hub options already revealed; keep ValueNotifier true
    _anim.earthGone = true;
    _anim.space = 1;
    _anim.compactHero = true;
    _anim.moonEnabled = false;
    _anim.moonRise = 0;
    _anim.landMode = false;
    _anim.landT = 0;
    _anim.showShipBody = true;
    _anim.soloHero = false;
    _anim.celebrate = false;
    _anim.rocketVisible = true;
    _anim.rocketScale = FloLoadingRocket.parkScale;
    _anim.floaterActive = false;
    _anim.floaterOpacity = 0;
    _exitT = 0;
    if (_reduceMotion) {
      _recentering = false;
      _recenterT = 1;
      _anim.rocketScale = 1;
      _anim.parkBlend = 0;
    }
  }

  /// Session ready: moon-land finale on the continuous rocket.
  void _beginSessionLand(VoidCallback? onDone) {
    _sessionLandDone = onDone;
    if (_recentering) {
      _recentering = false;
      _recenterT = 1;
      _anim.parkBlend = 0;
    }
    _parking = false;
    _parked = false;
    _sessionCruise = false;
    _departing = true;
    _departed = false;
    _departedNotified = false;
    _exitT = 0;
    // Moon land needs a live ticker — hub dismiss may have paused us.
    _heavyPaused = false;
    if (!_ticker.isActive) _ticker.start();
    _anim.earthGone = true;
    _anim.space = 1;
    _anim.compactHero = true;
    _anim.moonEnabled = true;
    _anim.landMode = true;
    _anim.moonRise = 0;
    _anim.landT = 0;
    _anim.showShipBody = true;
    _anim.soloHero = false;
    _anim.celebrate = false;
    _anim.rocketVisible = true;
    _anim.rocketScale = 1;
    _anim.parkBlend = 0;
    if (_reduceMotion) {
      _markDeparted();
    }
  }

  /// Overlay / cruiseOnly rockets: start the moon-land exit.
  void _beginDepart() {
    if (_departed || _departing) return;
    _departing = true;
    _anim.earthGone = true;
    _anim.space = 1;
    if (widget.cruiseOnly) {
      _anim.moonEnabled = true;
      _anim.landMode = true;
      _anim.compactHero = true;
      // Fresh beat: ship flies out, then moon pops, then little guy lands.
      _anim.moonRise = 0;
      _anim.showShipBody = true;
      _anim.soloHero = false;
      _anim.celebrate = false;
    }
    if (_reduceMotion) {
      _markDeparted();
    }
  }

  /// Same State / ticker / PNG cache — zero timeline and restore pad pose.
  void _replayFromStart() {
    final now = _lastTick ?? Duration.zero;
    _timelineOrigin = now;
    _lastTick = now;
    _departing = false;
    _departed = false;
    _departedNotified = false;
    _exitT = 0;
    _parking = false;
    _parked = false;
    _parkT = 0;
    _recentering = false;
    _recenterT = 0;
    _sessionCruise = false;
    _sessionLandDone = null;
    _heavyPaused = false;
    FloLoadingRocket.departed.value = false;

    _anim.earthGone = false;
    _anim.rocketVisible = true;
    _anim.space = 0;
    _anim.speed = 0.2;
    _anim.shakeX = 0;
    _anim.shakeY = 0;
    _anim.capeAngle = 0;
    _anim.capeBillow = 1;
    _anim.glowFlicker = 1;
    _anim.moonRise = 0;
    _anim.landT = 0;
    _anim.rocketScale = 1;
    _anim.parkBlend = 0;
    _anim.showShipBody = true;
    _anim.soloHero = false;
    _anim.celebrate = false;
    _anim.puffs.clear();
    _anim.shooting.clear();
    _anim.shootingCooldown = 5.0;
    _anim.floaterActive = false;
    _anim.floaterOpacity = 0;
    _anim.floaterCooldown = 8.0;
    _anim.elapsed = Duration.zero;
    _anim.moonEnabled = widget.cruiseOnly;
    _anim.landMode = widget.cruiseOnly;
    _anim.starDim = 1;
    _anim.moonFlash = 0;

    // Fresh full-bleed field without remounting the widget.
    final size = _anim.size;
    if (size != Size.zero) {
      _anim.seeded = false;
      _ensureSeeded(size);
    }

    if (!_ticker.isActive) _ticker.start();
    _anim.notify();
  }

  /// Hub park complete — tiny ship stays in the corner; reveal hub options.
  void _markParked() {
    if (_departedNotified && _parked) return;
    _parking = false;
    _parked = true;
    _parkT = 1;
    _departed = true;
    _departing = false;
    _departedNotified = true;
    _anim.parkBlend = 1;
    _anim.rocketScale = FloLoadingRocket.parkScale;
    _anim.rocketVisible = true;
    _anim.puffs.clear();
    _anim.shakeX = 0;
    _anim.shakeY = 0;
    _anim.glowFlicker = 0.55;
    _anim.floaterActive = false;
    _anim.floaterOpacity = 0;
    if (widget.claimActive) {
      FloLoadingRocket.departed.value = true;
    }
    _anim.notify();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onDeparted?.call();
    });
  }

  /// Fully done — hide the ship (after moon land or reduced-motion skip).
  void _markDeparted() {
    if (_departedNotified && !_anim.rocketVisible && !_parked) return;
    _departed = true;
    _departing = false;
    _parking = false;
    _parked = false;
    _recentering = false;
    _sessionCruise = false;
    _exitT = 1;
    _departedNotified = true;
    _anim.rocketVisible = false;
    _anim.parkBlend = 0;
    _anim.puffs.clear();
    _anim.shakeX = 0;
    _anim.shakeY = 0;
    _anim.capeAngle = 0;
    _anim.capeBillow = 1;
    _anim.glowFlicker = 0;
    // Park rocket rect off-screen so painters skip glow.
    _anim.rocketLeft = -9999;
    _anim.rocketTop = -9999;
    _anim.rocketWidth = 0;
    _anim.rocketHeight = 0;
    if (widget.claimActive) {
      FloLoadingRocket.departed.value = true;
      _anim.floaterCooldown = 1.2;
      _anim.floaterActive = false;
      _anim.floaterOpacity = 0;
      _hubFloaterPrimed = false;
    }
    final sessionDone = _sessionLandDone;
    _sessionLandDone = null;
    _anim.notify();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      sessionDone?.call();
      widget.onDeparted?.call();
    });
  }

  void _syncMoonFromProgress() {
    // Moon is a finale beat now — progress no longer eases it in during cruise.
  }

  /// Session land beats: fly off → moon pops → solo hero drops → celebrate.
  void _syncLandPhases(double exitT, double dt) {
    final flyEnd = FloLoadingRocket._landFlyEnd;
    final moonEnd = FloLoadingRocket._landMoonEnd;
    final touchEnd = FloLoadingRocket._landTouchEnd;

    if (exitT < flyEnd) {
      _anim.showShipBody = true;
      _anim.soloHero = false;
      _anim.celebrate = false;
      _anim.rocketVisible = true;
      _anim.moonRise = 0;
      return;
    }

    // Ship is gone — keep only the little guy for the moon beat.
    _anim.showShipBody = false;
    _anim.soloHero = true;
    _anim.rocketVisible = exitT >= moonEnd;

    // Moon pops in quickly after the fly-off.
    final moonT =
        _clamp01((exitT - flyEnd * 0.85) / (moonEnd - flyEnd * 0.85));
    _anim.moonRise = _easeOutCubic(moonT);

    if (exitT < moonEnd) {
      _anim.celebrate = false;
      return;
    }

    if (exitT < touchEnd) {
      _anim.celebrate = false;
      return;
    }

    _anim.celebrate = true;
  }

  void _pauseHeavyWork() {
    _heavyPaused = true;
    _anim.puffs.clear();
    _anim.shooting.clear();
    _anim.floaterActive = false;
    _anim.floaterOpacity = 0;
    if (_ticker.isActive) _ticker.stop();
  }

  /// Photog drifts through the hub sky with the lens — off the ship.
  void _tickHubFloater(double dt, Size size, double t) {
    if (size.width < 8 || size.height < 8) return;
    final rng = _anim.rng;
    final margin = _anim.floaterSize * 0.55;

    if (!_anim.floaterActive) {
      if (!_hubFloaterPrimed) {
        _anim.floaterCooldown = math.min(_anim.floaterCooldown, 0.6);
        _hubFloaterPrimed = true;
      }
      _anim.floaterCooldown -= dt;
      if (_anim.floaterCooldown > 0) return;
      // Enter from a side, slow drift across mid-sky.
      final fromRight = rng.nextBool();
      final speed = 36 + rng.nextDouble() * 48;
      _anim.floaterSize = 120 + rng.nextDouble() * 40;
      final m = _anim.floaterSize * 0.55;
      _anim.floaterX = fromRight ? size.width + m : -m;
      _anim.floaterY = size.height * (0.22 + rng.nextDouble() * 0.38);
      _anim.floaterVx = (fromRight ? -1.0 : 1.0) * speed;
      _anim.floaterVy = (rng.nextDouble() - 0.5) * 14;
      _anim.floaterTilt =
          (fromRight ? -1.0 : 1.0) * (0.05 + rng.nextDouble() * 0.09);
      _anim.floaterOpacity = 1;
      _anim.floaterActive = true;
      _anim.floaterCooldown = 12 + rng.nextDouble() * 16;
      return;
    }

    _anim.floaterX += _anim.floaterVx * dt;
    _anim.floaterY += _anim.floaterVy * dt;
    _anim.floaterBob = math.sin(t * 1.6) * 12;
    final drawY = _anim.floaterY + _anim.floaterBob;
    final edge = _anim.floaterSize * 0.75;
    final x = _anim.floaterX;
    double fade = 1;
    if (x < edge) {
      fade = _clamp01(x / edge);
    } else if (x > size.width - edge) {
      fade = _clamp01((size.width - x) / edge);
    }
    // Keep him readable most of the crossing.
    _anim.floaterOpacity = fade.clamp(0.35, 1.0);
    _anim.floaterCapeAngle =
        (math.sin(t * 6.5) * 14 + math.sin(t * 11.2 + 0.8) * 8) * math.pi / 180;
    _anim.floaterCapeBillow =
        1.05 + math.sin(t * 7.8) * 0.14 + math.sin(t * 13.1) * 0.07;

    final gone = x < -margin * 2.5 ||
        x > size.width + margin * 2.5 ||
        drawY < -margin * 2.5 ||
        drawY > size.height + margin * 2.5;
    if (gone) {
      _anim.floaterActive = false;
      _anim.floaterOpacity = 0;
    }
  }

  /// Hub-only meteors — random, sparse, quick streaks across the field.
  void _tickShootingStars(double dt, Size size) {
    if (size.width < 8 || size.height < 8) return;
    final rng = _anim.rng;
    final list = _anim.shooting;

    _anim.shootingCooldown -= dt;
    if (_anim.shootingCooldown <= 0 && list.length < 1) {
      // Spawn from a random edge, streak down-left-ish (or slight variants).
      final fromTop = rng.nextBool();
      final x = fromTop
          ? rng.nextDouble() * size.width * 0.85
          : size.width + 20 + rng.nextDouble() * 40;
      final y = fromTop
          ? -20 - rng.nextDouble() * 40
          : rng.nextDouble() * size.height * 0.55;
      // Mix of lazy dim trails and fast bright ones.
      final speed = 220 + rng.nextDouble() * 780; // ~220–1000
      final brightness = 0.35 + rng.nextDouble() * 0.65; // dim → bright
      final angle = (125 + rng.nextDouble() * 35) * math.pi / 180; // down-left
      list.add(
        _ShootingStar(
          x: x,
          y: y,
          vx: math.cos(angle) * speed,
          vy: math.sin(angle) * speed,
          life: 1,
          decay: 0.4 + rng.nextDouble() * 0.9,
          length: 28 + rng.nextDouble() * 110,
          width: 0.8 + rng.nextDouble() * 2.0,
          brightness: brightness,
        ),
      );
      // Sparse: one every ~6–14s so the hub stays calm.
      _anim.shootingCooldown = 6.0 + rng.nextDouble() * 8.0;
    }

    var i = 0;
    while (i < list.length) {
      final s = list[i];
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      s.life -= s.decay * dt;
      final off = s.x < -120 ||
          s.y > size.height + 120 ||
          s.x > size.width + 160 ||
          s.life <= 0;
      if (off) {
        list[i] = list.last;
        list.removeLast();
      } else {
        i++;
      }
    }
  }

  void _ensureSeeded(Size size) {
    if (size.width < 8 || size.height < 8) return;

    final prev = _anim.size;
    final badPrev = _anim.seeded && (prev.width < 8 || prev.height < 8);
    final bigChange = _anim.seeded &&
        prev.width >= 8 &&
        prev.height >= 8 &&
        (size.width / prev.width < 0.85 ||
            size.width / prev.width > 1.15 ||
            size.height / prev.height < 0.85 ||
            size.height / prev.height > 1.15);

    // Keep small layout blips from clearing the field (earth/star flash).
    if (_anim.seeded && !badPrev && !bigChange) {
      if (size != prev) _anim.size = size;
      return;
    }

    _anim.size = size;
    _anim.seeded = true;
    final rng = _anim.rng;
    // Uniform across the full viewport — toroidal wrap keeps coverage even.
    _anim.stars
      ..clear()
      ..addAll(List<_Star>.generate(FloLoadingRocket._starCount, (_) {
        return _Star(
          x: rng.nextDouble() * size.width,
          y: rng.nextDouble() * size.height,
          z: rng.nextDouble() * 0.9 + 0.1,
          tw: rng.nextDouble() * 6,
        );
      }));
    // Earth peeks from bottom-left; drifts away on lift-off into stars.
    final short = math.min(size.width, size.height);
    _anim.earthR = short * 0.72;
    _anim.earthX = size.width * 0.02;
    _anim.earthY = size.height * 1.02;
    _anim.earthS = 0.85;
    _anim.puffs.clear();
    _syncPoseFromT();
  }

  /// Toroidal wrap over the visible viewport so density stays even on every edge.
  void _wrapStar(_Star s, Size size) {
    final spanX = size.width;
    final spanY = size.height;
    if (spanX <= 0 || spanY <= 0) return;

    // Motion is down-left; wrap both axes whenever either edge is crossed so
    // stars don't pile in one corner from a one-shot diagonal jump.
    if (s.x < 0 || s.x > spanX || s.y < 0 || s.y > spanY) {
      s.x = s.x % spanX;
      if (s.x < 0) s.x += spanX;
      s.y = s.y % spanY;
      if (s.y < 0) s.y += spanY;
    }
  }

  void _syncPoseFromT() {
    final rect = _anim.computeRocketRect(shakeX: 0, shakeY: 0, exitT: _exitT);
    _anim.rocketLeft = rect.left;
    _anim.rocketTop = rect.top;
    _anim.rocketWidth = rect.width;
    _anim.rocketHeight = rect.height;
    _anim.nozzle = _nozzleOf(rect);
    if (!_anim.earthGone) {
      // Stars ramp earlier so cruise has a longer fully-in-space beat.
      _anim.space = _easeInOut(_clamp01((_anim.t - 0.9) / 2.2));
    }
    if (!_departing && !_departed) {
      _anim.speed = _lerp(0.2, FloLoadingRocket._cruiseSpeed,
          _clamp01((_anim.t - 0.9) / 2.2));
    }
  }

  void _ensureLayers(double width, double height) {
    if (_rocketBody != null &&
        _cachedLayerW == width &&
        _cachedLayerH == height) {
      return;
    }
    _cachedLayerW = width;
    _cachedLayerH = height;
    Widget layer(String asset) {
      return Image.asset(
        asset,
        width: width,
        height: height,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        isAntiAlias: false,
      );
    }

    _rocketBody = layer('assets/images/loading_rocket.png');
    _rocketCape = layer('assets/images/loading_cape.png');
    _rocketHero = layer('assets/images/loading_hero.png');
  }

  void _ensureMoon(double size) {
    if (_moonLayer != null && _cachedMoonSize == size) return;
    _cachedMoonSize = size;
    // Painted disc reads as a moon at loading sizes; the PNG alone looked
    // like a soft gray blob when scaled into the session pane.
    _moonLayer = SizedBox(
      width: size,
      height: size,
      child: const CustomPaint(painter: _MoonDiscPainter()),
    );
  }

  void _onTick(Duration elapsed) {
    final prev = _lastTick;
    _lastTick = elapsed;
    final timeline = elapsed - _timelineOrigin;
    _anim.elapsed = timeline.isNegative ? Duration.zero : timeline;
    if (!mounted) return;

    if (_reduceMotion || _heavyPaused) {
      _anim.notify();
      return;
    }

    final dtSec = prev == null
        ? 1 / 60.0
        : (elapsed - prev).inMicroseconds / 1e6;
    final dt = dtSec.clamp(0.0, 0.05);
    final frame = dt * 60.0;
    final t = _anim.t;
    final size = _anim.size;
    if (size == Size.zero) {
      _anim.notify();
      return;
    }

    // Start with lift-off (t=0.9); full space by ~3.1s so we can linger.
    var space = _easeInOut(_clamp01((t - 0.9) / 2.2));
    if (_anim.earthGone ||
        _departing ||
        _departed ||
        _parking ||
        _parked ||
        _sessionCruise) {
      space = 1;
    }
    _anim.space = space;
    if (space >= 0.98) _anim.earthGone = true;

    // Moon is session-land only — never during cold-start boot / hub park.
    // Rise is driven by [_syncLandPhases], not an ambient tick.
    if (!widget.cruiseOnly &&
        !_sessionCruise &&
        !(_departing && _anim.landMode)) {
      _anim.moonEnabled = false;
      _anim.moonRise = 0;
      _anim.moonFlash = 0;
    }

    // Dim the field when the big ship is on screen so the rocket reads first.
    final rocketProminent = _anim.rocketVisible &&
        _anim.showShipBody &&
        !_anim.soloHero &&
        (_sessionCruise ||
            widget.cruiseOnly ||
            (_departing && _anim.landMode) ||
            (!_departed &&
                !_parked &&
                !_parking &&
                !_recentering &&
                _anim.earthGone));
    final dimAmount =
        rocketProminent ? (1.0 - _anim.parkBlend).clamp(0.0, 1.0) : 0.0;
    _anim.starDim = _lerp(1.0, 0.36, dimAmount);

    // Speed: cruise while flying; idle when parked / after land fly-out.
    final cruise = _lerp(0.2, FloLoadingRocket._cruiseSpeed,
        _clamp01((t - 0.9) / 2.2));
    final idle = FloLoadingRocket._cruiseSpeed * FloLoadingRocket._idleSpeedFrac;
    final wantCruise = _sessionCruise ||
        (_departing && _anim.landMode && _exitT < FloLoadingRocket._landFlyEnd) ||
        (!_departing &&
            !_departed &&
            !_parking &&
            !_parked &&
            !_recentering);
    final targetSpeed = wantCruise ? cruise : idle;
    final k = 1 - math.exp(-FloLoadingRocket._speedEasePerSec * dt);
    if (wantCruise && !_parking && !_parked && !_recentering && !_departing) {
      _anim.speed = cruise;
    } else {
      _anim.speed =
          _lerp(_anim.speed <= 0 ? cruise : _anim.speed, targetSpeed, k);
    }
    final speed = _anim.speed;

    const dx = -0.7071;
    const dy = 0.7071;
    final rng = _anim.rng;

    for (final s in _anim.stars) {
      s.x += dx * speed * s.z * 9 * frame;
      s.y += dy * speed * s.z * 9 * frame;
      _wrapStar(s, size);
    }

    if (!_anim.earthGone && _anim.earthR > 0) {
      _anim.earthX += dx * speed * _anim.earthS * 10 * frame;
      _anim.earthY += dy * speed * _anim.earthS * 10 * frame;
    }

    // Hub / parked: sparse shooting stars. No floater — tiny corner rocket owns it.
    final hubStars = (_parked || _parking || (_departed && !_sessionCruise)) &&
        !widget.cruiseOnly &&
        !_departing &&
        !_recentering;
    if (hubStars && !_reduceMotion && !_heavyPaused) {
      _tickShootingStars(dt, size);
      _anim.floaterActive = false;
      _anim.floaterOpacity = 0;
    } else if (widget.cruiseOnly || _sessionCruise || _departing) {
      if (_anim.shooting.isNotEmpty) _anim.shooting.clear();
      _anim.floaterActive = false;
      _anim.floaterOpacity = 0;
    }

    // Hub park progress.
    if (_parking && !_parked) {
      final parkSec = FloLoadingRocket.parkDuration.inMicroseconds / 1e6;
      _parkT = (_parkT + (dt / parkSec)).clamp(0.0, 1.0);
      _anim.parkBlend = _easeOutCubic(_parkT);
      if (_parkT >= 1.0) {
        _markParked();
      }
    } else if (_parked) {
      _anim.parkBlend = 1;
    }

    // Go time: ease from corner back to center.
    if (_recentering) {
      final sec = FloLoadingRocket.recenterDuration.inMicroseconds / 1e6;
      _recenterT = (_recenterT + (dt / sec)).clamp(0.0, 1.0);
      _anim.parkBlend = 1 - _easeInOut(_recenterT);
      if (_recenterT >= 1.0) {
        _recentering = false;
        _anim.parkBlend = 0;
        _anim.rocketScale = 1;
      }
    }

    // Exit / land progress.
    if (_departing && !_departed) {
      final exitSec = (_anim.landMode
              ? FloLoadingRocket.landDuration
              : FloLoadingRocket.departDuration)
          .inMicroseconds /
          1e6;
      _exitT = (_exitT + (dt / exitSec)).clamp(0.0, 1.0);
      _anim.landT = _anim.landMode ? _exitT : 0;
      if (_anim.landMode) {
        _syncLandPhases(_exitT, dt);
      }
      if (_exitT >= 1.0) {
        _markDeparted();
      }
    }

    final showRocket = _anim.rocketVisible &&
        (_parked ||
            _parking ||
            _recentering ||
            _sessionCruise ||
            (!_departed && !_parking) ||
            (_anim.landMode && _departing));

    if (showRocket || (_anim.landMode && _departing && !_departed)) {
      final rocketRect =
          _anim.computeRocketRect(shakeX: 0, shakeY: 0, exitT: _exitT);
      final nozzle = _nozzleOf(rocketRect);
      _anim.nozzle = nozzle;
      _anim.rocketWidth = rocketRect.width;
      _anim.rocketLeft = rocketRect.left;
      _anim.rocketTop = rocketRect.top;
      _anim.rocketHeight = rocketRect.height;

      final landing = _anim.landMode && _departing;
      final flyingOut =
          landing && _exitT < FloLoadingRocket._landFlyEnd;
      final celebrating = landing && _anim.celebrate;
      final parkedPose = _parked || _parking || _recentering;
      // Exhaust scales with the ship — including a tiny distant burner when parked.
      final effectScale = _anim.rocketScale.clamp(0.05, 1.5);
      final allowPuffs =
          (!landing && !_departing) ||
          parkedPose ||
          (_sessionCruise && !_recentering) ||
          flyingOut;
      if (allowPuffs &&
          !_heavyPaused &&
          _anim.puffs.length < FloLoadingRocket._maxPuffs) {
        final room = FloLoadingRocket._maxPuffs - _anim.puffs.length;
        final baseSpawn = t < 0.9
            ? (2 * frame)
            : (_lerp(2.5, 1.5, space) * frame);
        // Fewer puffs when tiny so the distant burner stays a soft speck.
        final spawnMul = parkedPose ? 0.35 : 1.0;
        final spawnCount =
            (baseSpawn * spawnMul).round().clamp(1, parkedPose ? 1 : 3);
        final n = math.min(spawnCount, room);
        final spread =
            10 * (rocketRect.width / FloLoadingRocket._assetW) * 4;
        final puffR =
            (_lerp(6, 3, space) + rng.nextDouble() * _lerp(8, 4, space)) *
                effectScale;
        final puffSpeed = parkedPose ? 0.35 : 1.0;
        for (var i = 0; i < n; i++) {
          _anim.puffs.add(
            _Puff(
              x: nozzle.dx + (rng.nextDouble() - 0.5) * spread,
              y: nozzle.dy + (rng.nextDouble() - 0.5) * spread,
              vx: dx *
                      (2 + rng.nextDouble() * 3) *
                      (0.6 + speed) *
                      puffSpeed +
                  (rng.nextDouble() - 0.5) * 1.2 * effectScale,
              vy: dy *
                      (2 + rng.nextDouble() * 3) *
                      (0.6 + speed) *
                      puffSpeed +
                  (rng.nextDouble() - 0.5) * 1.2 * effectScale,
              r: puffR,
              life: 1,
            ),
          );
        }
      }

      if (parkedPose) {
        _anim.shakeX = 0;
        _anim.shakeY = 0;
      } else if (!_departing) {
        final shakeAmp =
            t < 1.6 ? (1 - _clamp01((t - 0.9) / 0.7)) * 2.0 : 0.0;
        _anim.shakeX = (rng.nextDouble() - 0.5) * 2 * shakeAmp;
        _anim.shakeY = (rng.nextDouble() - 0.5) * 2 * shakeAmp;
      } else if (flyingOut) {
        final amp = (1 - _exitT / FloLoadingRocket._landFlyEnd) * 1.6;
        _anim.shakeX = (rng.nextDouble() - 0.5) * 2 * amp;
        _anim.shakeY = (rng.nextDouble() - 0.5) * 2 * amp;
      } else {
        _anim.shakeX = 0;
        _anim.shakeY = 0;
      }
      final shaken = _anim.computeRocketRect(
        shakeX: _anim.shakeX,
        shakeY: _anim.shakeY,
        exitT: _exitT,
      );
      _anim.nozzle = _nozzleOf(shaken);
      _anim.rocketLeft = shaken.left;
      _anim.rocketTop = shaken.top;
      _anim.rocketWidth = shaken.width;
      _anim.rocketHeight = shaken.height;
      // Glow radius follows baked visual [rocketWidth] — no extra park dim.
      _anim.glowFlicker = (!flyingOut && landing)
          ? 0
          : (0.85 + rng.nextDouble() * 0.3) *
              (flyingOut
                  ? (1 - _clamp01(_exitT / FloLoadingRocket._landFlyEnd))
                  : (parkedPose ? 0.7 : 1.0));

      // Cape: cruise flutter, then big celebration flaps once landed.
      if (celebrating) {
        final wind = math.sin(t * 14) * 28 +
            math.sin(t * 22 + 0.7) * 16 +
            math.sin(t * 31 + 1.8) * 9;
        _anim.capeAngle = wind * math.pi / 180;
        _anim.capeBillow = 1.12 +
            math.sin(t * 16) * 0.22 +
            math.sin(t * 27 + 1.1) * 0.12;
      } else {
        final wind = math.sin(t * 7.2) * 18 +
            math.sin(t * 12.8 + 0.9) * 11 +
            math.sin(t * 18.5 + 2.4) * 5.5;
        final gust = math.sin(t * 3.1 + 0.4);
        final gustKick = gust > 0.72 ? (gust - 0.72) / 0.28 * 10 : 0.0;
        _anim.capeAngle = (wind + gustKick) * math.pi / 180;
        _anim.capeBillow = 1.0 +
            math.sin(t * 8.4) * 0.16 +
            math.sin(t * 15.1 + 1.2) * 0.09 +
            gustKick * 0.04;
      }
    }

    // Decay existing puffs (no new ones after depart).
    if (_anim.puffs.isNotEmpty) {
      final grow = _lerp(0.9, 0.25, space) * frame;
      final decay = _lerp(0.022, 0.06, space) * frame;
      final puffs = _anim.puffs;
      var i = 0;
      while (i < puffs.length) {
        final p = puffs[i];
        p.x += p.vx * frame;
        p.y += p.vy * frame;
        p.r += grow;
        p.life -= decay;
        if (p.life <= 0) {
          puffs[i] = puffs.last;
          puffs.removeLast();
        } else {
          i++;
        }
      }
    }

    _anim.notify();
  }

  Offset _nozzleOf(Rect rocket) {
    return Offset(
      rocket.left +
          FloLoadingRocket._nozzleAsset.dx /
              FloLoadingRocket._assetW *
              rocket.width,
      rocket.top +
          FloLoadingRocket._nozzleAsset.dy /
              FloLoadingRocket._assetH *
              rocket.height,
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return SizedBox.expand(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final h = constraints.maxHeight.isFinite && constraints.maxHeight > 0
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height;
          final size = Size(w, h);
          // Hot reload can preserve State before compactHero was set.
          _anim.compactHero = widget.cruiseOnly ||
              _sessionCruise ||
              (_departing && _anim.landMode);
          _anim.parkSafeTop = MediaQuery.viewPaddingOf(context).top;
          _ensureSeeded(size);

          final frameW = _anim.frameWidth();
          final frameH =
              frameW * FloLoadingRocket._assetH / FloLoadingRocket._assetW;
          _ensureLayers(frameW, frameH);
          if (_anim.moonEnabled) {
            _ensureMoon(_anim.moonDiameter());
          }

          if (reduceMotion && !_departed && !widget.depart) {
            return Center(
              child: SizedBox(
                width: frameW,
                height: frameH,
                child: _RocketStack(
                  width: frameW,
                  height: frameH,
                  capeAngle: 0,
                  capeBillow: 1,
                  body: _rocketBody!,
                  cape: _rocketCape!,
                  hero: _rocketHero!,
                ),
              ),
            );
          }

          // FloLaunchRoot hosts this above MaterialApp — set textDirection.
          return Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            textDirection: TextDirection.ltr,
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _effectsPainter,
                    isComplex: true,
                    willChange: true,
                  ),
                ),
              ),
              // Moon under the rocket (session load landing). Always in the
              // tree: the shared launch rocket turns the moon on mid-flight
              // without a rebuild, so gating on [moonEnabled] at build time
              // left only the halo glow on screen.
              ListenableBuilder(
                listenable: _anim,
                builder: (context, _) {
                  if (!_anim.moonEnabled || _anim.moonRise < 0.02) {
                    return const SizedBox.shrink();
                  }
                  final d = _anim.moonDiameter();
                  final c = _anim.moonCenter();
                  _ensureMoon(d);
                  return Positioned(
                    left: c.dx - d / 2,
                    top: c.dy - d / 2,
                    width: d,
                    height: d,
                    child: Opacity(
                      opacity: _clamp01(_anim.moonRise * 1.2),
                      child: _moonLayer,
                    ),
                  );
                },
              ),
              // Hide PNG layers once off-screen — no cape/transform work.
              ListenableBuilder(
                listenable: _anim,
                builder: (context, child) {
                  if (!_anim.rocketVisible) {
                    return const SizedBox.shrink();
                  }
                  final w = _anim.rocketWidth;
                  final h = _anim.rocketHeight;
                  if (w <= 0 || h <= 0) return const SizedBox.shrink();
                  // Rect already includes rocketScale — fit full-res art into it
                  // so nozzle / glow / puffs share the same visual size.
                  final artW = frameW;
                  final artH = frameH;
                  return Positioned(
                    left: _anim.rocketLeft,
                    top: _anim.rocketTop,
                    width: w,
                    height: h,
                    child: FittedBox(
                      fit: BoxFit.fill,
                      child: SizedBox(
                        width: artW,
                        height: artH,
                        child: child,
                      ),
                    ),
                  );
                },
                child: RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: _anim,
                    builder: (context, _) {
                      if (!_anim.rocketVisible) {
                        return const SizedBox.shrink();
                      }
                      final billow = _anim.capeBillow;
                      return Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        textDirection: TextDirection.ltr,
                        children: [
                          if (_anim.showShipBody) _rocketBody!,
                          Transform.rotate(
                            angle: _anim.capeAngle,
                            alignment: _RocketStack.capePivot,
                            filterQuality: FilterQuality.low,
                            child: Transform(
                              alignment: _RocketStack.capePivot,
                              transform: Matrix4.diagonal3Values(
                                billow,
                                1 /
                                    math.sqrt(
                                        billow.clamp(0.85, 1.28)),
                                1,
                              ),
                              filterQuality: FilterQuality.low,
                              child: _rocketCape!,
                            ),
                          ),
                          _rocketHero!,
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Mutable animation state shared by ticker + painters.
class _RocketAnim extends ChangeNotifier {
  _RocketAnim();

  final math.Random rng = math.Random();
  final List<_Star> stars = <_Star>[];
  final List<_Puff> puffs = <_Puff>[];
  final List<_ShootingStar> shooting = <_ShootingStar>[];
  /// Seconds until the next hub shooting star may spawn.
  double shootingCooldown = 5.0;

  /// Hub-only: photographer drifting through space with the lens (no ship).
  bool floaterActive = false;
  double floaterX = 0;
  double floaterY = 0;
  double floaterVx = 0;
  double floaterVy = 0;
  double floaterTilt = 0;
  double floaterSize = 96;
  double floaterOpacity = 0;
  double floaterCooldown = 8.0;
  double floaterCapeAngle = 0;
  double floaterCapeBillow = 1;
  double floaterBob = 0;

  Size size = Size.zero;
  bool seeded = false;

  /// Once true, Earth stays invisible even if [space] were recomputed wrong.
  bool earthGone = false;
  double earthX = 0;
  double earthY = 0;
  double earthR = 0;
  double earthS = 0.85;

  /// False after the ship has left — skip glow/PNG transforms.
  bool rocketVisible = true;

  /// Session load: moon under the rocket for a landing beat.
  bool moonEnabled = false;
  bool landMode = false;
  double moonRise = 0;
  /// Kept for callers; land opacity uses [moonRise] directly.
  double moonFlash = 0;
  /// Multiplier for star alpha — lower when the big rocket is on screen.
  double starDim = 1;
  double landT = 0;
  double rocketScale = 1;
  bool showShipBody = true;
  bool soloHero = false;
  bool celebrate = false;

  /// Session / remote overlays use a smaller ship so it fits under chrome.
  bool compactHero = false;

  /// 0 = center cruise, 1 = tiny top-right park.
  double parkBlend = 0;

  /// Safe-area top inset — mobile park sits under the gear in the hub header.
  double parkSafeTop = 0;

  Duration elapsed = Duration.zero;
  double space = 0;
  double speed = 0.2;
  double shakeX = 0;
  double shakeY = 0;
  double glowFlicker = 1;
  double capeAngle = 0;
  double capeBillow = 1;
  Offset nozzle = Offset.zero;
  double rocketLeft = 0;
  double rocketTop = 0;
  double rocketWidth = 0;
  double rocketHeight = 0;

  double get t => elapsed.inMicroseconds / 1e6;

  void notify() => notifyListeners();

  double moonDiameter() {
    final shortest = math.min(size.width, size.height);
    if (compactHero) {
      return math.min(shortest * 0.42, 220.0);
    }
    return math.min(shortest * 0.62, 340.0);
  }

  /// Rocket frame width for the current viewport.
  double frameWidth() {
    if (size.width <= 0 || size.height <= 0) return 120;
    if (!compactHero) {
      final shortest = math.min(size.width, size.height);
      return math.min(shortest * 0.42, 330.0) *
          FloLoadingRocket._bootHeroScale;
    }
    // Session pane is shorter than boot splash — fit the FULL ship (guy on
    // top) with margin for chrome + "Preparing session" copy.
    final maxW = size.width * 0.42;
    final maxH = size.height * 0.42;
    final byHeight = maxH * FloLoadingRocket._assetW / FloLoadingRocket._assetH;
    return math.min(maxW, byHeight).clamp(96.0, 150.0);
  }

  /// Park speck scale of the current frame — same on-screen size whether the
  /// frame is the (shrunk) boot hero or the compact session ship.
  double get _parkScale => compactHero
      ? FloLoadingRocket.parkScale
      : FloLoadingRocket.parkScale / FloLoadingRocket._bootHeroScale;

  /// Moon centre in screen space (rises from below).
  Offset moonCenter() {
    final d = moonDiameter();
    final rise = _easeOutCubic(moonRise.clamp(0.0, 1.0));
    // Compact session: park moon mid-low so the little guy reads on top.
    final restY = compactHero ? size.height * 0.62 : size.height * 0.78;
    final startY = size.height + d * 0.55;
    return Offset(size.width * 0.50, _lerp(startY, restY, rise));
  }

  /// Where the guy stands once landed (feet on the moon rim).
  Offset heroLandPad(double frameH) {
    final c = moonCenter();
    final r = moonDiameter() * 0.5;
    // Hero art lives in the upper third of the stacked PNG; park feet on rim.
    // Landed scale is larger — nudge up so feet stay on the disc.
    return Offset(c.dx + r * 0.02, c.dy - r - frameH * 0.02);
  }

  /// Tiny park target. On phone: centred under the hub gear (SafeArea +
  /// 16/6 pad + 38 gear). Desktop: true top-right corner, clear of the
  /// centred 720 hub column (percent parks land on the New-session card).
  Offset _hubParkCenter(double frameH, double sway, double bob) {
    final narrow = size.width < 600;
    if (!narrow) {
      final tinyHalfH = frameH * _parkScale * 0.5;
      final tinyHalfW = tinyHalfH *
          FloLoadingRocket._assetW /
          FloLoadingRocket._assetH;
      // Pin to the window corner — not a % that hugs the hub column.
      return Offset(
        size.width - 22 - tinyHalfW + sway,
        parkSafeTop + 18 + tinyHalfH + bob,
      );
    }
    // Match mobile_start_screen header: pad 16/6, gear 38×38 on the right.
    const sidePad = 16.0;
    const headerPadTop = 6.0;
    const gearSize = 38.0;
    // FloFile 26×1.1 + 2 + date 12.5 ≈ 43; gear centres in that row.
    const titleBlockH = 43.0;
    final rowH = math.max(gearSize, titleBlockH);
    final gearCenterX = size.width - sidePad - gearSize / 2;
    final gearTop =
        parkSafeTop + headerPadTop + (rowH - gearSize) / 2;
    final gearBottom = gearTop + gearSize;
    final tinyHalfH = frameH * _parkScale * 0.5;
    // Sit just under the gear chip so the ship tucks beneath settings.
    return Offset(
      gearCenterX + sway,
      gearBottom + 8 + tinyHalfH + bob,
    );
  }

  Rect computeRocketRect({
    required double shakeX,
    required double shakeY,
    double exitT = 0,
  }) {
    final frameW = frameWidth();
    final frameH = frameW * FloLoadingRocket._assetH / FloLoadingRocket._assetW;
    final t = this.t;

    final lift = _easeInOut(_clamp01((t - 0.9) / 1.7));
    final bx = _lerp(-size.width * 0.16, 0, lift);
    // Cruise at true viewport centre (status copy sits below in the pane).
    const cruiseY = 0.0;
    final by = _lerp(size.height * 0.30, cruiseY, lift);
    final bob = math.sin(t * 2.2) * (compactHero ? 3.0 : 6.0) * _clamp01(t - 2.6);
    final sway = math.sin(t * 1.3) * (compactHero ? 2.0 : 4.0) * _clamp01(t - 2.6);

    var cx = size.width / 2 + bx + sway + shakeX;
    var cy = size.height / 2 + by + bob + shakeY;
    // Keep the cruise ship fully inside the pane (no edge crop).
    if (compactHero && exitT <= 0 && parkBlend < 0.02) {
      final halfW = frameW * 0.5;
      final halfH = frameH * 0.5;
      cx = cx.clamp(halfW + 8, size.width - halfW - 8);
      cy = cy.clamp(halfH + 8, size.height - halfH - 8);
    }
    rocketScale = 1;

    // Hub park / Go-time recenter: lerp center cruise ↔ distant upper-right.
    if (parkBlend > 0.001 && !(exitT > 0 && landMode)) {
      final scale = _lerp(1.0, _parkScale, parkBlend);
      final parkBob = math.sin(t * 1.8) * 1.2 * parkBlend;
      final parkSway = math.sin(t * 1.1) * 0.8 * parkBlend;
      final park = _hubParkCenter(frameH, parkSway, parkBob);
      cx = _lerp(cx, park.dx, parkBlend);
      cy = _lerp(cy, park.dy, parkBlend);
      rocketScale = scale;
    }

    if (exitT > 0 && landMode) {
      final flyEnd = FloLoadingRocket._landFlyEnd;
      final moonEnd = FloLoadingRocket._landMoonEnd;
      final touchEnd = FloLoadingRocket._landTouchEnd;

      if (exitT <= flyEnd) {
        // 1) Whole ship flies up-right out of frame.
        final e = (exitT / flyEnd);
        final e2 = e * e;
        final travel = math.max(size.width, size.height) * 1.45;
        cx += 0.7071 * travel * e2;
        cy -= 0.7071 * travel * e2;
        rocketScale = 1;
      } else if (exitT < moonEnd) {
        // 2) Moon appearing — hero waits just above the top edge.
        final pad = heroLandPad(frameH);
        cx = pad.dx;
        cy = -frameH * 0.55;
        rocketScale = 0.92;
      } else if (exitT < touchEnd) {
        // 3) Guy drops onto the moon — bigger than the cruise ship.
        final drop =
            _easeInOut(_clamp01((exitT - moonEnd) / (touchEnd - moonEnd)));
        final pad = heroLandPad(frameH);
        final startY = -frameH * 0.55;
        cx = pad.dx + shakeX * (1 - drop);
        cy = _lerp(startY, pad.dy, drop) + shakeY * (1 - drop);
        // Grow into a clear on-moon size, soft squash on touchdown.
        var scale = _lerp(0.92, 1.12, drop);
        if (drop > 0.82) {
          final squash = math.sin(((drop - 0.82) / 0.18) * math.pi);
          scale *= 1 - 0.07 * squash;
          cy += 6 * squash;
        }
        rocketScale = scale;
      } else {
        // 4) Cheer on the moon while holding the lens — hold before handoff.
        final cele = _clamp01((exitT - touchEnd) / (1 - touchEnd));
        final pad = heroLandPad(frameH);
        final hop = math.sin(cele * math.pi * 5.0) *
            18 *
            math.exp(-cele * 1.15);
        final lean = math.sin(cele * math.pi * 2.6) * 4;
        cx = pad.dx + lean;
        cy = pad.dy - hop.abs();
        rocketScale = 1.12 + 0.06 * math.sin(cele * math.pi * 5.0).abs();
      }
    } else if (exitT > 0) {
      // Boot exit: ease-in up-right off frame.
      final e = exitT * exitT;
      final travel = math.max(size.width, size.height) * 1.35;
      cx += 0.7071 * travel * e;
      cy -= 0.7071 * travel * e;
    }

    // Bake [rocketScale] into the rect so nozzle / glow / puffs match the ship.
    final visW = frameW * rocketScale;
    final visH = frameH * rocketScale;
    return Rect.fromCenter(center: Offset(cx, cy), width: visW, height: visH);
  }
}

/// Readable near-side moon for the session-land beat.
class _MoonDiscPainter extends CustomPainter {
  const _MoonDiscPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) / 2;
    if (r <= 1) return;

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));

    // Lit sphere — pale lunar body with cool limb.
    final body = Paint()
      ..shader = ui.Gradient.radial(
        c.translate(-r * 0.28, -r * 0.34),
        r * 1.15,
        const [
          Color(0xFFF4F1E8),
          Color(0xFFD8D4CA),
          Color(0xFFA8A59C),
          Color(0xFF7A7872),
        ],
        const [0.0, 0.42, 0.78, 1.0],
      );
    canvas.drawCircle(c, r, body);

    // Classic near-side maria (man-in-the-moon).
    final mare = Paint()..color = const Color(0xFF6A6E78).withValues(alpha: 0.42);
    void blob(double nx, double ny, double rx, double ry) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(c.dx + nx * r, c.dy + ny * r),
          width: rx * r * 2,
          height: ry * r * 2,
        ),
        mare,
      );
    }

    blob(-0.28, -0.30, 0.34, 0.26); // Imbrium
    blob(0.18, -0.26, 0.28, 0.24); // Serenitatis
    blob(0.36, -0.02, 0.26, 0.22); // Tranquillitatis
    blob(-0.42, 0.06, 0.24, 0.36); // Procellarum
    blob(-0.06, 0.34, 0.22, 0.14); // Nubium
    blob(0.22, 0.34, 0.16, 0.12); // Nectaris
    blob(-0.08, -0.48, 0.36, 0.12); // Frigoris brow

    // Soften maria edges.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = const Color(0xFFD8D4CA).withValues(alpha: 0.08)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );

    // Craters — dark floor + bright rim.
    void crater(double nx, double ny, double nr) {
      final p = Offset(c.dx + nx * r, c.dy + ny * r);
      final cr = nr * r;
      canvas.drawCircle(
        p,
        cr,
        Paint()..color = const Color(0xFF4A4E56).withValues(alpha: 0.38),
      );
      canvas.drawArc(
        Rect.fromCircle(center: p, radius: cr * 0.92),
        0.15 * math.pi,
        0.85 * math.pi,
        false,
        Paint()
          ..color = const Color(0xFFFFFFF4).withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, cr * 0.18),
      );
    }

    crater(0.42, 0.08, 0.055);
    crater(-0.12, 0.10, 0.045);
    crater(0.08, -0.12, 0.04);
    crater(-0.38, -0.08, 0.05);
    crater(0.22, 0.48, 0.07); // Tycho-ish
    crater(-0.28, 0.42, 0.045);
    crater(0.48, -0.22, 0.035);
    crater(0.02, 0.22, 0.03);
    crater(-0.48, 0.28, 0.032);
    crater(0.32, -0.42, 0.028);

    // Tycho rays
    final tycho = Offset(c.dx + 0.22 * r, c.dy + 0.48 * r);
    final ray = Paint()
      ..color = const Color(0xFFFFFFF6).withValues(alpha: 0.18)
      ..strokeWidth = math.max(1.0, r * 0.012)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 10; i++) {
      final a = -0.9 + i * 0.22;
      canvas.drawLine(
        tycho,
        Offset(
          tycho.dx + math.cos(a) * r * 0.55,
          tycho.dy + math.sin(a) * r * 0.55,
        ),
        ray,
      );
    }
    canvas.drawCircle(
      tycho,
      r * 0.028,
      Paint()..color = const Color(0xFFFFFFF6).withValues(alpha: 0.85),
    );

    // Cool night cast + limb ring.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          r,
          [
            const Color(0x00081020),
            const Color(0x66081020),
          ],
          const [0.62, 1.0],
        ),
    );

    canvas.restore();

    // Soft outer halo sits outside the clip.
    canvas.drawCircle(
      c,
      r * 1.06,
      Paint()
        ..color = const Color(0x66C8D7F5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.04,
    );
  }

  @override
  bool shouldRepaint(covariant _MoonDiscPainter oldDelegate) => false;
}

/// Layered rocket art. [body]/[cape]/[hero] should be cached [Image] widgets.
class _RocketStack extends StatelessWidget {
  const _RocketStack({
    required this.width,
    required this.height,
    required this.capeAngle,
    this.capeBillow = 1,
    required this.body,
    required this.cape,
    required this.hero,
  });

  final double width;
  final double height;
  final double capeAngle;
  final double capeBillow;
  final Widget body;
  final Widget cape;
  final Widget hero;

  static final Alignment capePivot = Alignment(
    FloLoadingRocket._capePivotAsset.dx / FloLoadingRocket._assetW * 2 - 1,
    FloLoadingRocket._capePivotAsset.dy / FloLoadingRocket._assetH * 2 - 1,
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        fit: StackFit.expand,
        textDirection: TextDirection.ltr,
        children: [
          body,
          Transform.rotate(
            angle: capeAngle,
            alignment: capePivot,
            filterQuality: FilterQuality.low,
            child: Transform(
              alignment: capePivot,
              transform: Matrix4.diagonal3Values(
                capeBillow,
                1 / math.sqrt(capeBillow.clamp(0.85, 1.28)),
                1,
              ),
              filterQuality: FilterQuality.low,
              child: cape,
            ),
          ),
          hero,
        ],
      ),
    );
  }
}

class _EffectsPainter extends CustomPainter {
  _EffectsPainter(this.anim) : super(repaint: anim);

  final _RocketAnim anim;

  final Paint _starPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _starDotPaint = Paint()..style = PaintingStyle.fill;
  final Paint _earthOcean = Paint()..style = PaintingStyle.fill;
  final Paint _earthLand = Paint()..style = PaintingStyle.fill;
  final Paint _earthAtm = Paint()..style = PaintingStyle.stroke;
  final Paint _puffPaint = Paint()..style = PaintingStyle.fill;
  final Paint _glowPaint = Paint();

  static const double _dx = -0.7071;
  static const double _dy = 0.7071;

  Offset _lastGlowCenter = Offset.zero;
  double _lastGlowR = -1;
  ui.Gradient? _glowShader;

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.t;
    final space = anim.space;
    final speed = anim.speed;

    // Earth bottom-left on takeoff, then stars take over.
    final earthA =
        anim.earthGone ? 0.0 : math.pow(1 - space, 1.25).toDouble();
    if (earthA >= 0.02 && anim.earthR > 0) {
      _drawEarth(canvas, anim.earthX, anim.earthY, anim.earthR, earthA);
    }

    // Stars come in quickly after lift-off — right into space.
    // Streaks only while flying; ease to round pinpoints for the hub menu.
    final starVis = _clamp01((space - 0.2) / 0.55);
    final idleSpeed =
        FloLoadingRocket._cruiseSpeed * FloLoadingRocket._idleSpeedFrac;
    final streakK = _clamp01(
      (speed - idleSpeed) /
          (FloLoadingRocket._cruiseSpeed - idleSpeed).clamp(0.01, 2.0),
    );
    // Square the factor so elongation drops fast as soon as we slow down.
    final streakAmt = streakK * streakK;
    if (starVis > 0.01) {
      final dim = anim.starDim.clamp(0.15, 1.0);
      for (final s in anim.stars) {
        final a = starVis *
            dim *
            (0.35 + 0.65 * s.z) *
            (0.75 + 0.25 * math.sin(t * 3 + s.tw));
        if (a <= 0.01) continue;
        final color = Color.fromRGBO(140, 175, 215, a);
        final len = streakAmt * (2 + speed * s.z * s.z * 20);
        if (len < 2.4) {
          _starDotPaint.color = color;
          canvas.drawCircle(
            Offset(s.x, s.y),
            math.max(0.85, s.z * 1.15),
            _starDotPaint,
          );
        } else {
          _starPaint
            ..color = color
            ..strokeWidth = s.z * 2;
          canvas.drawLine(
            Offset(s.x, s.y),
            Offset(s.x - _dx * len, s.y - _dy * len),
            _starPaint,
          );
        }
      }
    }

    // Hub menu shooting stars — varied speed + brightness.
    if (anim.shooting.isNotEmpty) {
      for (final s in anim.shooting) {
        final a = _clamp01(s.life) * s.brightness;
        if (a <= 0.02) continue;
        final dirLen = math.sqrt(s.vx * s.vx + s.vy * s.vy);
        if (dirLen < 1) continue;
        final ux = s.vx / dirLen;
        final uy = s.vy / dirLen;
        final head = Offset(s.x, s.y);
        final mid =
            Offset(s.x - ux * s.length * 0.45, s.y - uy * s.length * 0.45);
        final tail = Offset(s.x - ux * s.length, s.y - uy * s.length);
        final headA = (0.55 + 0.45 * s.brightness) * _clamp01(s.life);
        final midA = (0.2 + 0.35 * s.brightness) * _clamp01(s.life);
        _starPaint
          ..shader = ui.Gradient.linear(
            head,
            tail,
            [
              Color.fromRGBO(230, 242, 255, headA),
              Color.fromRGBO(160, 200, 240, midA),
              const Color.fromRGBO(140, 175, 215, 0),
            ],
            const [0.0, 0.35, 1.0],
          )
          ..strokeWidth = s.width
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(head, tail, _starPaint);
        _starPaint.shader = null;
        _starDotPaint.color = Color.fromRGBO(255, 255, 255, 0.55 * a + 0.35 * headA);
        canvas.drawCircle(head, s.width * 1.15, _starDotPaint);
        _starDotPaint.color = Color.fromRGBO(180, 215, 255, 0.18 * a);
        canvas.drawCircle(mid, s.width * 2.2, _starDotPaint);
      }
    }

    // Soft moon halo (texture itself is a separate Image layer).
    if (anim.moonEnabled && anim.moonRise > 0.02) {
      final mc = anim.moonCenter();
      final mr = anim.moonDiameter() * 0.5;
      final ha = 0.18 * anim.moonRise;
      _glowPaint.shader = ui.Gradient.radial(
        mc,
        mr * 2.2,
        [
          Color.fromRGBO(220, 235, 255, ha),
          Color.fromRGBO(180, 205, 245, ha * 0.45),
          const Color.fromRGBO(200, 215, 245, 0),
        ],
        const [0.35, 0.7, 1.0],
      );
      canvas.drawCircle(mc, mr * 2.2, _glowPaint);
      _glowPaint.shader = null;
    }

    for (final p in anim.puffs) {
      final hot = p.life > 0.8;
      if (hot) {
        final g = _lerp(150, 240, p.life).round();
        _puffPaint.color = Color.fromRGBO(255, g, 120, p.life * 0.55);
      } else {
        _puffPaint.color = Color.fromRGBO(160, 182, 204, p.life * 0.45);
      }
      canvas.drawCircle(Offset(p.x, p.y), p.r, _puffPaint);
    }

    if (anim.rocketVisible && anim.rocketWidth > 0) {
      final glowR = 70 * (anim.rocketWidth / 512) * 4 * anim.glowFlicker;
      final nozzle = anim.nozzle;
      if (_glowShader == null ||
          (nozzle - _lastGlowCenter).distanceSquared > 4 ||
          (glowR - _lastGlowR).abs() > 2) {
        _lastGlowCenter = nozzle;
        _lastGlowR = glowR;
        _glowShader = ui.Gradient.radial(
          nozzle,
          glowR,
          const [
            Color.fromRGBO(255, 240, 200, 0.75),
            Color.fromRGBO(120, 190, 255, 0.35),
            Color.fromRGBO(120, 190, 255, 0),
          ],
          const [0.0, 0.35, 1.0],
        );
      }
      _glowPaint.shader = _glowShader;
      canvas.drawCircle(nozzle, glowR, _glowPaint);
    }
  }

  void _drawEarth(Canvas canvas, double cx, double cy, double r, double a) {
    final center = Offset(cx, cy);
    final globe = Path()..addOval(Rect.fromCircle(center: center, radius: r));

    // Outer atmosphere glow (soft bloom).
    final atmGlow = ui.Gradient.radial(
      center,
      r * 1.18,
      [
        Color.fromRGBO(140, 200, 255, a * 0.45),
        Color.fromRGBO(80, 150, 230, a * 0.18),
        Color.fromRGBO(40, 90, 160, 0),
      ],
      const [0.72, 0.88, 1.0],
    );
    _earthOcean.shader = atmGlow;
    canvas.drawCircle(center, r * 1.18, _earthOcean);
    _earthOcean.shader = null;

    // Thin bright limb.
    _earthAtm
      ..shader = null
      ..color = Color.fromRGBO(170, 220, 255, a * 0.55)
      ..strokeWidth = r * 0.035
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, r * 1.01, _earthAtm);

    // Deep ocean body with sunlit side.
    final ocean = ui.Gradient.radial(
      center.translate(-r * 0.32, -r * 0.38),
      r * 1.2,
      [
        Color.fromRGBO(70, 175, 220, a), // shallow / lit
        Color.fromRGBO(25, 95, 170, a), // mid ocean
        Color.fromRGBO(8, 40, 95, a), // deep / night
      ],
      const [0.0, 0.45, 1.0],
    );
    _earthOcean.shader = ocean;
    canvas.drawCircle(center, r, _earthOcean);
    _earthOcean.shader = null;

    canvas.save();
    canvas.clipPath(globe);

    // Continents — warmer greens + earthy browns (Americas-ish mass).
    void land(Offset c, double w, double h, Color color) {
      _earthLand
        ..shader = null
        ..color = color;
      canvas.drawOval(
        Rect.fromCenter(center: c, width: w, height: h),
        _earthLand,
      );
    }

    final green = Color.fromRGBO(55, 125, 60, a * 0.95);
    final forest = Color.fromRGBO(35, 95, 45, a * 0.9);
    final desert = Color.fromRGBO(170, 140, 75, a * 0.75);
    final brown = Color.fromRGBO(110, 85, 50, a * 0.7);

    // Large Americas-like band.
    land(center.translate(-r * 0.12, -r * 0.08), r * 0.95, r * 0.62, green);
    land(center.translate(-r * 0.05, r * 0.12), r * 0.55, r * 0.72, forest);
    land(center.translate(-r * 0.28, r * 0.42), r * 0.38, r * 0.32, green);
    // Smaller far land.
    land(center.translate(r * 0.42, -r * 0.05), r * 0.42, r * 0.5, forest);
    land(center.translate(r * 0.38, r * 0.28), r * 0.35, r * 0.28, green);
    // Arid patches.
    land(center.translate(-r * 0.2, -r * 0.22), r * 0.32, r * 0.18, desert);
    land(center.translate(r * 0.3, r * 0.05), r * 0.22, r * 0.14, brown);

    // Polar ice — muted so it doesn't flash as a white blob.
    final ice = Color.fromRGBO(200, 220, 235, a * 0.55);
    land(center.translate(0, -r * 0.82), r * 0.55, r * 0.22, ice);
    land(center.translate(r * 0.06, r * 0.85), r * 0.42, r * 0.18, ice);

    // Night-side softener.
    final night = ui.Gradient.linear(
      center.translate(-r, 0),
      center.translate(r * 0.9, r * 0.4),
      [
        Color.fromRGBO(0, 10, 30, 0),
        Color.fromRGBO(0, 8, 25, a * 0.35),
      ],
      const [0.45, 1.0],
    );
    _earthOcean.shader = night;
    canvas.drawCircle(center, r, _earthOcean);
    _earthOcean.shader = null;

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _EffectsPainter oldDelegate) => false;
}

class _Star {
  _Star({
    required this.x,
    required this.y,
    required this.z,
    required this.tw,
  });

  double x;
  double y;
  final double z;
  final double tw;
}

class _ShootingStar {
  _ShootingStar({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.life,
    required this.decay,
    required this.length,
    required this.width,
    required this.brightness,
  });

  double x;
  double y;
  final double vx;
  final double vy;
  double life;
  final double decay;
  final double length;
  final double width;
  final double brightness;
}

class _Puff {
  _Puff({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.r,
    required this.life,
  });

  double x;
  double y;
  final double vx;
  final double vy;
  double r;
  double life;
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

double _clamp01(double v) => v.clamp(0.0, 1.0);

double _easeOutCubic(double t) {
  final x = _clamp01(t);
  final inv = 1 - x;
  return 1 - inv * inv * inv;
}

double _easeInOut(double t) {
  if (t < 0.5) return 2 * t * t;
  return (1 - math.pow(-2 * t + 2, 2) / 2).toDouble();
}
