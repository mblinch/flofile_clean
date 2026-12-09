import 'flo_orbit_breach.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/ff_tokens.dart'
    show FfLightLoader, ffLightLoader, ffLightMode;

/// Animated rocket loading hero — rocket takes off into stars, exhaust, art.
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
  static const double _bootHeroScale = 0.56;

  /// Session finale: fly off → moon pops → hero lands → hand off.
  static const int _landMs = 8252;
  static const Duration landDuration = Duration(milliseconds: _landMs);

  /// Land timeline beats (fractions of [landDuration]), kept at fixed
  /// absolute times; extra land time goes to the light-speed jump so it can
  /// decelerate out at the end.
  static const double _landFlyEnd = 750 / _landMs;
  static const double _landMoonEnd = 1587 / _landMs;
  static const double _landTouchEnd = 2548 / _landMs;

  /// After a beat on the moon, the camera whips up until the moon and hero
  /// have left the bottom of the frame.
  static const double _landTiltStart = 2950 / _landMs;
  static const double _landTiltEnd = 3250 / _landMs;

  /// Then a camera viewfinder comes up and the shutter speed climbs to a
  /// crazy number as the jump to light speed starts through it.
  static const double _landViewfinderIn = 3550 / _landMs;

  /// Light-speed jump runs from here to the end of the land (~3.6s).
  static const int _landZoomStartMs = 4650;
  static const double _landZoomStart = _landZoomStartMs / _landMs;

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

  /// True while the dark boot fly-in should wait off-frame.
  static bool entryHeld = false;

  /// How many start screens are on screen. The ship beside the menu drifts
  /// off to the right when a game opens and glides back when it returns.
  static int hubMounted = 0;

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

  /// Camera tilt applied last frame, so stars can pan by the change.
  double _lastTiltY = 0;

  /// Seconds the dark post-land zoom has been held after departure.
  double _landZoomHold = 0;

  /// After hub handoff / hot reload, schedule the first floater pass soon.
  bool _hubFloaterPrimed = false;

  // Cached PNG layers — built once, never recreated per frame.
  Widget? _rocketBody;
  Widget? _rocketCape;
  Widget? _rocketHero;

  /// Moon-landing pose: same hero with both boots flat on the ground.
  Widget? _rocketHeroStanding;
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
      _anim.landZoom = 0;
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
      'assets/images/loading_hero_standing.png',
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
    _anim.landZoom = 0;
    _anim.landMode = false;
    _anim.landT = 0;
    _anim.tiltY = 0;
    _anim.viewfinder = 0;
    _anim.shutterT = 0;
    _lastTiltY = 0;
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
    _anim.landZoom = 0;
    _anim.landT = 0;
    _anim.tiltY = 0;
    _anim.viewfinder = 0;
    _anim.shutterT = 0;
    _lastTiltY = 0;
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
      _anim.landZoom = 0;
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

    _anim.earthGone = true;
    _anim.rocketVisible = true;
    _anim.space = 0;
    _anim.speed = 0.2;
    _anim.shakeX = 0;
    _anim.shakeY = 0;
    _anim.capeAngle = 0;
    _anim.capeBillow = 1;
    _anim.glowFlicker = 1;
    _anim.moonRise = 0;
    _anim.landZoom = 0;
    _anim.landT = 0;
    _anim.tiltY = 0;
    _anim.viewfinder = 0;
    _anim.shutterT = 0;
    _lastTiltY = 0;
    _anim.rocketScale = 1;
    _anim.parkBlend = 0;
    _anim.showShipBody = true;
    _anim.soloHero = false;
    _anim.celebrate = false;
    _anim.puffs.clear();
    _anim.smoke.clear();
    _anim.shooting.clear();
    _anim.shootingCooldown = 5.0;
    _anim.floaterActive = false;
    _anim.floaterOpacity = 0;
    _anim.floaterCooldown = 8.0;
    _anim.elapsed = Duration.zero;
    _anim.entryT = 0;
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
    _anim.smoke.clear();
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
    _anim.smoke.clear();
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

  /// Light-speed vanishing point: just outside the moon's top-left limb
  /// (screen centre if there's no moon).
  Offset _hyperFocus() {
    final sz = _anim.size;
    if (_anim.viewfinder > 0) return _anim.viewfinderWindow().center;
    if (!_anim.moonEnabled || _anim.moonRise < 0.02 || _anim.tiltY > 0) {
      return Offset(sz.width / 2, sz.height / 2);
    }
    final c = _anim.moonCenter();
    final r = _anim.moonDiameter() * 0.5;
    final f = c + Offset(-r * 0.92, -r * 0.92);
    return Offset(
      f.dx.clamp(sz.width * 0.12, sz.width * 0.88),
      f.dy.clamp(sz.height * 0.12, sz.height * 0.88),
    );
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
      _anim.landZoom = 0;
      return;
    }

    // Ship is gone — keep only the little guy for the moon beat.
    _anim.showShipBody = false;
    _anim.soloHero = true;
    _anim.rocketVisible = exitT >= moonEnd;

    // Moon pops in quickly after the fly-off.
    final moonT = _clamp01((exitT - flyEnd * 0.85) / (moonEnd - flyEnd * 0.85));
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

    // Camera tilts up off the moon: moon + hero slide out the bottom.
    final tiltStart = FloLoadingRocket._landTiltStart;
    final tiltEnd = FloLoadingRocket._landTiltEnd;
    final tiltT = _clamp01((exitT - tiltStart) / (tiltEnd - tiltStart));
    final frameH = _anim.frameWidth() *
        FloLoadingRocket._assetH /
        FloLoadingRocket._assetW;
    final clearance = _anim.size.height * 0.5 +
        _anim.moonDiameter() * 0.32 +
        frameH * 1.25 +
        24;
    _anim.tiltY = clearance * _easeInOut(tiltT);

    // Viewfinder comes up, then the shutter speed climbs until the jump.
    final vfIn = FloLoadingRocket._landViewfinderIn;
    final zoomAt = FloLoadingRocket._landZoomStart;
    _anim.viewfinder = _clamp01((exitT - tiltEnd) / (vfIn - tiltEnd));
    _anim.shutterT = _clamp01((exitT - vfIn) / (zoomAt - vfIn));

    // Final beat: jump to light speed, then hand off to the app.
    final zoomStart = FloLoadingRocket._landZoomStart;
    final z = _clamp01((exitT - zoomStart) / (1 - zoomStart));
    _anim.landZoom = z;
  }

  void _pauseHeavyWork() {
    _heavyPaused = true;
    _anim.puffs.clear();
    _anim.smoke.clear();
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
    // Fast enough that Earth clears the frame ~2.5 s after lift-off.
    _anim.earthS = 1.5;
    _anim.puffs.clear();
    _anim.smoke.clear();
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
      _anim.speed = _lerp(
          0.0, FloLoadingRocket._cruiseSpeed, _clamp01((_anim.t - 0.9) / 2.2));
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
    // Cape a deeper navy than the photographer wearing it.
    _rocketCape = ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.50, 0, 0, 0, 0,
        0, 0.52, 0, 0, 0,
        0, 0, 0.74, 0, 0,
        0, 0, 0, 1, 0,
      ]),
      child: layer('assets/images/loading_cape.png'),
    );
    _rocketHero = layer('assets/images/loading_hero.png');
    _rocketHeroStanding = layer('assets/images/loading_hero_standing.png');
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

  /// Boot take-off only: ignition flame + pad smoke rolling along the
  /// ground. Smoke rides with Earth as it slides out of frame.
  void _tickLaunch(double t, double frame, double earthDx, double earthDy) {
    final boot = !widget.cruiseOnly &&
        !_sessionCruise &&
        !_departing &&
        !_departed &&
        !_parking &&
        !_parked &&
        !_reduceMotion;

    _anim.launchFlame = boot
        ? _clamp01((t - 0.25) / 0.45) * (1 - 0.75 * _clamp01((t - 2.2) / 1.4))
        : 0;

    final smoke = _anim.smoke;
    final r = _anim.earthR;
    final canSpawn = boot && !_heavyPaused && !_anim.earthGone && r > 0;
    if (canSpawn && t > 0.3 && t < 2.4 && smoke.length < 80) {
      final rng = _anim.rng;
      // Heaviest at ignition / first metres of climb, then tapering.
      final rate = (t < 1.4 ? 3.0 : _lerp(3.0, 0.0, (t - 1.4) / 1.0)) * frame;
      final n = rate.floor() + (rng.nextDouble() < rate % 1 ? 1 : 0);
      final scale = _anim.rocketWidth > 0 ? _anim.rocketWidth / 240 : 1.0;
      // Pad deck on Earth's rim (same geometry as the drawn pad).
      final bx = _anim.earthX + 0.7071 * r * 1.03;
      final by = _anim.earthY - 0.7071 * r * 1.03;
      for (var i = 0; i < n; i++) {
        // Roll out along the surface (tangent ±), lifting slightly.
        final side = rng.nextBool() ? 1.0 : -1.0;
        final along = (1.6 + rng.nextDouble() * 2.6) * scale;
        final up = (0.2 + rng.nextDouble() * 0.7) * scale;
        smoke.add(
          _Puff(
            x: bx + (rng.nextDouble() - 0.5) * 14 * scale,
            y: by + (rng.nextDouble() - 0.5) * 14 * scale,
            vx: side * 0.7071 * along + 0.7071 * up,
            vy: side * 0.7071 * along - 0.7071 * up,
            r: (10 + rng.nextDouble() * 10) * scale,
            life: 1,
          ),
        );
      }
    }

    if (smoke.isNotEmpty) {
      final drag = math.pow(0.965, frame).toDouble();
      var i = 0;
      while (i < smoke.length) {
        final p = smoke[i];
        p.vx *= drag;
        p.vy *= drag;
        p.x += p.vx * frame + earthDx;
        p.y += p.vy * frame + earthDy;
        p.r += 0.55 * frame;
        p.life -= 0.0075 * frame;
        if (p.life <= 0) {
          smoke[i] = smoke.last;
          smoke.removeLast();
        } else {
          i++;
        }
      }
    }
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

    final dtSec =
        prev == null ? 1 / 60.0 : (elapsed - prev).inMicroseconds / 1e6;
    final dt = dtSec.clamp(0.0, 0.05);
    final frame = dt * 60.0;
    // Hitch-proof clock for the boot fly-in: advances at most ~1.5 frames
    // per tick, so a busy startup frame pauses the ship instead of
    // making it jump.
    // Held while the app builds underneath (see main): the ship waits
    // off-frame so that work never interrupts its flight. Self-releases.
    if (FloLoadingRocket.entryHeld && _anim.t > 3.0) {
      FloLoadingRocket.entryHeld = false;
    }
    final awayGoal = FloLoadingRocket.hubMounted > 0 ? 0.0 : 1.0;
    // Leaves off the right edge; comes back in from the left, so it always
    // flies nose-first (never backs in).
    if (awayGoal == 1) {
      _anim.hubAwayLeft = false;
    } else if (_anim.hubAway > 0.9) {
      _anim.hubAwayLeft = true;
    }
    _anim.hubAway += (awayGoal - _anim.hubAway) *
        (1 - math.exp(-dtSec.clamp(0.0, 0.05) * (_anim.hubAwayLeft ? 1.8 : 3.2)));
    if (!FloLoadingRocket.entryHeld) {
      _anim.entryT += dtSec.clamp(0.0, 1 / 40);
    }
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
    // Earth leaves by sliding out of frame (no fade): retire it only once
    // its halo is fully past the bottom-left edge.
    if (!_anim.earthGone && _anim.earthR > 0) {
      final halo = _anim.earthR * 1.2;
      if (_anim.earthY - halo > size.height ||
          _anim.earthX + halo < 0 ||
          t > 9) {
        _anim.earthGone = true;
      }
    }

    // Moon is session-land only — never during cold-start boot / hub park.
    // Rise is driven by [_syncLandPhases], not an ambient tick.
    if (!widget.cruiseOnly &&
        !_sessionCruise &&
        !(_departing && _anim.landMode)) {
      _anim.moonEnabled = false;
      _anim.moonRise = 0;
      _anim.moonFlash = 0;
      // Hold the post-land black until the app has fully faded up over it,
      // then restore the field for whatever shows next (hub, next load).
      if (_anim.landZoom > 0) {
        _landZoomHold += dt;
        if (_landZoomHold > 2.6) {
          _landZoomHold = 0;
          _anim.landZoom = 0;
        }
      }
    }

    // Dim the field when the big ship is on screen so the rocket reads first.
    // The land finale stays dim throughout (fly-off, moon, hero drop) so the
    // field doesn't brighten when the ship leaves the frame.
    final rocketProminent = (_departing && _anim.landMode) ||
        (_anim.rocketVisible &&
            _anim.showShipBody &&
            !_anim.soloHero &&
            (_sessionCruise ||
                widget.cruiseOnly ||
                (!_departed &&
                    !_parked &&
                    !_parking &&
                    !_recentering &&
                    _anim.earthGone)));
    final dimAmount =
        rocketProminent ? (1.0 - _anim.parkBlend).clamp(0.0, 1.0) : 0.0;
    // Ease toward the target instead of snapping, so state flips never
    // pop the whole field brighter in one frame.
    final dimTarget = _lerp(1.0, 0.36, dimAmount);
    _anim.starDim += (dimTarget - _anim.starDim) * (1 - math.exp(-2.5 * dt));

    // Speed: cruise while flying; idle when parked / after land fly-out.
    // Zero before lift-off so Earth (and the pad on it) holds still.
    final cruise =
        _lerp(0.0, FloLoadingRocket._cruiseSpeed, _clamp01((t - 0.9) / 2.2));
    final idle =
        FloLoadingRocket._cruiseSpeed * FloLoadingRocket._idleSpeedFrac;
    final wantCruise = _sessionCruise ||
        (_departing &&
            _anim.landMode &&
            _exitT < FloLoadingRocket._landFlyEnd) ||
        (!_departing && !_departed && !_parking && !_parked && !_recentering);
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

    var earthDx = 0.0;
    var earthDy = 0.0;
    if (!_anim.earthGone && _anim.earthR > 0) {
      earthDx = dx * speed * _anim.earthS * 10 * frame;
      earthDy = dy * speed * _anim.earthS * 10 * frame;
      _anim.earthX += earthDx;
      _anim.earthY += earthDy;
    }

    _tickLaunch(t, frame, earthDx, earthDy);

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

    // Go time: the camera pans and dollies in on the corner ship (the
    // ship holds its place in the world; stars and exhaust pan with it).
    if (_recentering) {
      final sec = FloLoadingRocket.recenterDuration.inMicroseconds / 1e6;
      _recenterT = (_recenterT + (dt / sec)).clamp(0.0, 1.0);
      final oldBlend = _anim.parkBlend;
      _anim.parkBlend = 1 - _easeInOut(_recenterT);
      _panCameraToShip(oldBlend, _anim.parkBlend, size);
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
      _panCameraTilt();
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
      final flyingOut = landing && _exitT < FloLoadingRocket._landFlyEnd;
      final celebrating = landing && _anim.celebrate;
      final parkedPose = _parked || _parking || _recentering;
      // Exhaust scales with the ship — including a tiny distant burner when parked.
      final effectScale = _anim.rocketScale.clamp(0.05, 1.5);
      final allowPuffs = (!landing && !_departing) ||
          parkedPose ||
          (_sessionCruise && !_recentering) ||
          flyingOut;
      if (allowPuffs &&
          !_heavyPaused &&
          _anim.puffs.length < FloLoadingRocket._maxPuffs) {
        final room = FloLoadingRocket._maxPuffs - _anim.puffs.length;
        final baseSpawn =
            t < 0.9 ? (2 * frame) : (_lerp(2.5, 1.5, space) * frame);
        // Fewer puffs when tiny so the distant burner stays a soft speck.
        final spawnMul = parkedPose ? 0.35 : 1.0;
        final spawnCount =
            (baseSpawn * spawnMul).round().clamp(1, parkedPose ? 1 : 3);
        final n = math.min(spawnCount, room);
        final spread = 10 * (rocketRect.width / FloLoadingRocket._assetW) * 4;
        final puffR =
            (_lerp(6, 3, space) + rng.nextDouble() * _lerp(8, 4, space)) *
                effectScale;
        final puffSpeed = parkedPose ? 0.35 : 1.0;
        for (var i = 0; i < n; i++) {
          _anim.puffs.add(
            _Puff(
              x: nozzle.dx + (rng.nextDouble() - 0.5) * spread,
              y: nozzle.dy + (rng.nextDouble() - 0.5) * spread,
              vx: dx * (2 + rng.nextDouble() * 3) * (0.6 + speed) * puffSpeed +
                  (rng.nextDouble() - 0.5) * 1.2 * effectScale,
              vy: dy * (2 + rng.nextDouble() * 3) * (0.6 + speed) * puffSpeed +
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
        // Ignition rumble on the pad: smooth (sine) so it never jitters.
        final shakeAmp = t < 1.6
            ? _clamp01(t / 0.3) * (1 - _clamp01((t - 0.9) / 0.7)) * 1.6
            : 0.0;
        _anim.shakeX = math.sin(t * 41) * shakeAmp;
        _anim.shakeY = math.sin(t * 53 + 1.3) * shakeAmp * 0.7;
      } else if (flyingOut) {
        final amp = (1 - _exitT / FloLoadingRocket._landFlyEnd) * 1.2;
        _anim.shakeX = math.sin(t * 41) * amp;
        _anim.shakeY = math.sin(t * 53 + 1.3) * amp * 0.7;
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
          : (1.0 + 0.09 * math.sin(t * 19) + 0.05 * math.sin(t * 31 + 0.8)) *
              (flyingOut
                  ? (1 - _clamp01(_exitT / FloLoadingRocket._landFlyEnd))
                  : (parkedPose ? 0.7 : 1.0));

      // Cape: cruise flutter, then big celebration flaps once landed.
      if (celebrating) {
        // Proud stance: long, rolling waves rather than frantic flaps.
        final wind = math.sin(t * 4.6) * 20 +
            math.sin(t * 7.9 + 0.7) * 9 +
            math.sin(t * 12.3 + 1.8) * 3.5;
        _anim.capeAngle = wind * math.pi / 180;
        _anim.capeBillow =
            1.16 + math.sin(t * 5.3) * 0.14 + math.sin(t * 9.1 + 1.1) * 0.06;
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

  /// Go-time camera move: as [_RocketAnim.parkBlend] eases toward 0 the ship
  /// is framed at centre and full size. Move the world with it (stars by
  /// depth, exhaust fully) and push stars outward from the ship as the camera
  /// closes in, so it reads as the camera travelling, not the ship.
  void _panCameraToShip(double oldBlend, double newBlend, Size size) {
    if (oldBlend == newBlend) return;
    final frameH = _anim.frameWidth() *
        FloLoadingRocket._assetH /
        FloLoadingRocket._assetW;
    final park = _anim._hubParkCenter(frameH, 0, 0);
    final centre = Offset(size.width / 2, size.height / 2);
    final shipOld = Offset.lerp(centre, park, oldBlend)!;
    final shipNew = Offset.lerp(centre, park, newBlend)!;
    final pan = shipNew - shipOld;
    final scaleOld = _lerp(1.0, _anim._parkScale, oldBlend);
    final scaleNew = _lerp(1.0, _anim._parkScale, newBlend);
    final zoom = scaleNew / scaleOld;
    for (final s in _anim.stars) {
      final dolly = math.pow(zoom, 0.12 * s.z).toDouble();
      final x = shipNew.dx + (s.x + pan.dx * s.z - shipNew.dx) * dolly;
      final y = shipNew.dy + (s.y + pan.dy * s.z - shipNew.dy) * dolly;
      s.x = x;
      s.y = y;
      _wrapStar(s, size);
    }
    for (final p in _anim.puffs) {
      p.x = shipNew.dx + (p.x + pan.dx - shipNew.dx) * zoom;
      p.y = shipNew.dy + (p.y + pan.dy - shipNew.dy) * zoom;
      p.r *= zoom;
    }
  }

  /// Land-finale tilt: the camera tilts up, so the world (moon, hero, stars
  /// by depth) slides down by the change in [_RocketAnim.tiltY].
  void _panCameraTilt() {
    final d = _anim.tiltY - _lastTiltY;
    _lastTiltY = _anim.tiltY;
    if (d == 0) return;
    final size = _anim.size;
    for (final s in _anim.stars) {
      s.y += d * s.z * 0.6;
      _wrapStar(s, size);
    }
    for (final p in _anim.puffs) {
      p.y += d;
    }
  }

  Offset _nozzleOf(Rect rocket) {
    final a = _anim.bodyAngle;
    if (a != 0) {
      final c = rocket.center;
      final dx = (FloLoadingRocket._nozzleAsset.dx / FloLoadingRocket._assetW -
              0.5) *
          rocket.width;
      final dy = (FloLoadingRocket._nozzleAsset.dy / FloLoadingRocket._assetH -
              0.5) *
          rocket.height;
      final ca = math.cos(a), sa = math.sin(a);
      return Offset(c.dx + dx * ca - dy * sa, c.dy + dx * sa + dy * ca);
    }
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
          final scene = Stack(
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
                  if (ffLightMode.value ||
                      !_anim.moonEnabled ||
                      _anim.moonRise < 0.02) {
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
              // While the ship waits off-frame, keep its art on screen as an
              // invisible speck so the images are decoded and uploaded before
              // it flies in (their first draw used to drop frames on entry).
              if (FloLoadingRocket.entryHeld && _rocketBody != null)
                Positioned(
                  left: 0,
                  top: 0,
                  width: 3,
                  height: 3,
                  child: Opacity(
                    opacity: 0.01,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [_rocketBody!, _rocketCape!, _rocketHero!],
                    ),
                  ),
                ),
              // Hide PNG layers once off-screen — no cape/transform work.
              ListenableBuilder(
                listenable: _anim,
                builder: (context, child) {
                  // Light mode shows the aperture instead of the ship.
                  if (!_anim.rocketVisible ||
                      (ffLightMode.value &&
                          ffLightLoader.value == FfLightLoader.floodlight)) {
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
                      final art = Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        textDirection: TextDirection.ltr,
                        children: [
                          if (_anim.showShipBody)
                            _anim.bodyAngle == 0
                                ? _rocketBody!
                                : Transform.rotate(
                                    angle: _anim.bodyAngle,
                                    filterQuality: FilterQuality.medium,
                                    child: _rocketBody!,
                                  ),
                          FractionalTranslation(
                            // Beside the menu he steps to mid-hull and
                            // stands tall as the ship levels out.
                            translation: _RocketAnim.riderOnNose *
                                    _anim.upright +
                                _RocketAnim.riderOnHull * _anim.loungeEase,
                            child: Stack(
                              fit: StackFit.expand,
                              clipBehavior: Clip.none,
                              children: [
                          Transform.rotate(
                            angle: _anim.capeAngle,
                            alignment: _RocketStack.capePivot,
                            filterQuality: FilterQuality.low,
                            child: Transform(
                              alignment: _RocketStack.capePivot,
                              transform: Matrix4.diagonal3Values(
                                billow,
                                1 / math.sqrt(billow.clamp(0.85, 1.28)),
                                1,
                              ),
                              filterQuality: FilterQuality.low,
                              child: _rocketCape!,
                            ),
                          ),
                          // Off the ship (moon finale) he stands flat-footed.
                          // Level hull: lengthen the monopod so it plants
                          // on the ship instead of hanging in the air.
                          // The photographer: a blue just a step brighter
                          // than the deep-blue ship.
                          ColorFiltered(
                            colorFilter: const ColorFilter.matrix(<double>[
                              0.80, 0, 0, 0, 0,
                              0, 0.84, 0, 0, 0,
                              0, 0, 0.93, 0, 0,
                              0, 0, 0, 1, 0,
                            ]),
                            child: Stack(
                              fit: StackFit.expand,
                              clipBehavior: Clip.none,
                              children: [
                          if (_anim.showShipBody && _anim.lounge >= 0.5)
                            const CustomPaint(painter: _MonopodFootPainter()),
                          // Camera body behind the lens, and his arm up
                          // across it to the shutter.
                          const CustomPaint(painter: FloRiderCameraPainter()),
                          if (_anim.showShipBody && _anim.lounge < 0.5)
                            _rocketHero!
                          else
                            _rocketHeroStanding!,
                          const CustomPaint(
                            painter: FloRiderShutterArmPainter(),
                          ),
                              ],
                            ),
                          ),
                              ],
                            ),
                          ),
                        ],
                      );
                      final posed = _anim.heroSpin == 0
                          ? art
                          : Transform.rotate(
                              angle: _anim.heroSpin,
                              alignment: _RocketStack.heroPivot,
                              filterQuality: FilterQuality.low,
                              child: art,
                            );
                      // Light: ship and rider in silhouette against the sun.
                      if (!ffLightMode.value) return posed;
                      return ColorFiltered(
                        colorFilter: const ColorFilter.mode(
                          Color(0xFF1C2127),
                          BlendMode.srcIn,
                        ),
                        child: posed,
                      );
                    },
                  ),
                ),
              ),
            ],
          );
          // Land finale: jump to light speed — stars stretch into streaks
          // racing out from the centre, a white-blue flash, then black; the
          // app fades up on top of the black.
          final finale = ListenableBuilder(
            listenable: _anim,
            builder: (context, child) {
              final z = _anim.landZoom;
              if (z <= 0) return child!;
              if (z >= 1) return const SizedBox.shrink();
              // Aim the jump just off the moon's top-left limb so the camera
              // skims past it instead of flying into it.
              final focus = _hyperFocus();
              // Camera push toward that point while the scene fades under
              // the streaks: the moon slides away down-right.
              final jt = _hyperTime(z);
              final pushT = _clamp01(jt / _hyperPeak);
              final push = 1 + 0.9 * pushT * pushT;
              final hide = _easeInOut(_clamp01(jt / (_hyperPeak * 0.85)));
              return Stack(
                fit: StackFit.expand,
                textDirection: TextDirection.ltr,
                children: [
                  if (hide < 1)
                    Transform.scale(
                      scale: push,
                      alignment: Alignment.topLeft,
                      origin: focus,
                      child: child,
                    ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _HyperspacePainter(
                        t: jt,
                        fieldFade: hide,
                        focus: focus,
                      ),
                    ),
                  ),
                ],
              );
            },
            child: scene,
          );
          return Stack(
            fit: StackFit.expand,
            textDirection: TextDirection.ltr,
            children: [
              finale,
              IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(painter: _ViewfinderPainter(_anim)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Light-speed timeline (fractions of the jump): accelerate into the flash
/// at [_hyperPeak], then drop out of hyperspace and decelerate until the
/// streaks settle back into still stars, then fade to black.
const double _hyperPeak = 0.4;
const double _hyperSettle = 0.86;

/// Jump length the beats above were tuned for (ms). Any longer jump spends
/// the extra time on the slow-down out of light speed.
const double _hyperTunedMs = 2802;

/// Flash has cleared here; the coast-and-brake slow-down follows.
const double _hyperFlashEnd = _hyperPeak + 0.14;

/// Maps real jump progress [z] onto the tuned timeline: the run-up, flash
/// and final fade keep their timing; the slow-down between flash and still
/// stars is stretched to fill the rest of the jump.
double _hyperTime(double z) {
  const total =
      (FloLoadingRocket._landMs - FloLoadingRocket._landZoomStartMs) * 1.0;
  const stretch = total - _hyperTunedMs;
  const a = _hyperFlashEnd * _hyperTunedMs;
  const decel = (_hyperSettle - _hyperFlashEnd) * _hyperTunedMs;
  final ms = z * total;
  if (ms <= a) return ms / _hyperTunedMs;
  if (ms <= a + decel + stretch) {
    final u = (ms - a) / (decel + stretch);
    return _hyperFlashEnd + u * (_hyperSettle - _hyperFlashEnd);
  }
  final tail = ms - a - decel - stretch;
  return math.min(1.0, _hyperSettle + tail / _hyperTunedMs);
}

/// Hyperspace speed 0..1 at jump time [t]: ease in to the flash, ease off
/// to about half, then brake hard to a stop just before [_hyperSettle].
double _hyperSpeed(double t) {
  if (t <= _hyperPeak) {
    final a = t / _hyperPeak;
    return a * a * a;
  }
  final d = _clamp01((t - _hyperPeak) / (_hyperSettle - _hyperPeak));
  const coast = 0.8;
  const brake = 0.92;
  const floor = 0.5;
  if (d < coast) {
    final u = d / coast;
    return 1 - (1 - floor) * (1 - (1 - u) * (1 - u));
  }
  if (d < brake) {
    final u = (d - coast) / (brake - coast);
    return floor * (1 - u) * (1 - u);
  }
  return 0;
}

/// Running integral of [_hyperSpeed] from 0 to [t] (trapezoid, cheap).
double _hyperTravel(double t) {
  const steps = 48;
  if (t <= 0) return 0;
  final h = t / steps;
  var sum = 0.5 * (_hyperSpeed(0) + _hyperSpeed(t));
  for (var i = 1; i < steps; i++) {
    sum += _hyperSpeed(i * h);
  }
  return sum * h;
}

/// Light-speed jump: stars stretch into streaks racing out from [focus],
/// a white-blue flash, then the streaks shrink back to points as we slow
/// down, and the frame fades to black. [t] is 0..1 across the jump.
class _HyperspacePainter extends CustomPainter {
  _HyperspacePainter({
    required this.t,
    required this.fieldFade,
    required this.focus,
  });

  final double t;

  /// 0..1 how much of the black backdrop is laid over the scene.
  final double fieldFade;

  /// Vanishing point the streaks radiate from.
  final Offset focus;

  static final List<_HyperRay> _rays = _buildRays();

  static List<_HyperRay> _buildRays() {
    final rng = math.Random(7);
    return List<_HyperRay>.generate(900, (_) {
      // Bias toward the centre so the tunnel reads, but fill the edges too.
      final r = math.pow(rng.nextDouble(), 0.7).toDouble() * 0.95 + 0.03;
      return _HyperRay(
        angle: rng.nextDouble() * math.pi * 2,
        r0: r,
        speed: 0.75 + rng.nextDouble() * 0.6,
        width: 0.6 + rng.nextDouble() * 1.3,
        bright: 0.55 + rng.nextDouble() * 0.45,
        blue: rng.nextDouble(),
      );
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final light = ffLightMode.value;
    // Light: sky ground, blue-grey rays, settling to the app's light grey.
    final ground = light ? const Color(0xFFF1F2F3) : const Color(0xFF0B0E10);
    final settle = light ? const Color(0xFFF4F5F7) : const Color(0xFF0B0E10);
    canvas.drawRect(
      rect,
      Paint()..color = ground.withValues(alpha: fieldFade),
    );

    final c = focus;
    // Reach the farthest corner from the (off-centre) vanishing point.
    var far = 0.0;
    for (final corner in [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ]) {
      far = math.max(far, (corner - c).distance);
    }
    final maxR = far * 0.62;

    // speed: 0→1 (ease-in) up to the flash, then a gentle slow-down and a
    // sudden final brake. travel is its running integral (normalised), so
    // stars only ever move outward — never back toward the centre.
    final speed = _hyperSpeed(t);
    final travel = 2.2 * _hyperTravel(t) / _hyperTravel(1);
    final fadeOut =
        _easeInOut(_clamp01((t - _hyperSettle) / (1 - _hyperSettle)));
    final rayAlpha = _clamp01(t / 0.08) * (1 - fadeOut);

    if (rayAlpha > 0) {
      final paint = Paint()..strokeCap = StrokeCap.round;
      for (final ray in _rays) {
        final dir = Offset(math.cos(ray.angle), math.sin(ray.angle));
        // The star (head) only drifts outward; its trail stretches back
        // toward the vanishing point with speed and shrinks into the star as
        // we slow, so the slow-down never reads as reversing.
        final headR = ray.r0 * maxR * (1 + 0.5 * travel * ray.speed);
        final trail = maxR * (0.006 + 2.6 * speed * ray.speed);
        final tailR = math.max(maxR * 0.02, headR - trail);
        final tail = c + dir * tailR;
        final head = c + dir * headR;
        final a = rayAlpha * ray.bright;
        final core = light
            ? Color.lerp(
                const Color(0xFF8A939C),
                const Color(0xFFB9C0C7),
                ray.blue,
              )!
            : Color.lerp(
                const Color(0xFFFFFFFF),
                const Color(0xFFA8C8FF),
                ray.blue,
              )!;
        paint
          ..strokeWidth = ray.width * (1 + 0.8 * speed)
          ..shader = ui.Gradient.linear(tail, head, [
            core.withValues(alpha: speed > 0.05 ? 0 : a * 0.6),
            core.withValues(alpha: a),
          ]);
        canvas.drawLine(tail, head, paint);
      }
    }

    // Glow at the vanishing point builds into the jump.
    final glow =
        _clamp01((t - 0.15) / 0.22) * (1 - _clamp01((t - _hyperPeak) / 0.12));
    if (glow > 0 && !light) {
      canvas.drawCircle(
        c,
        maxR * 0.5,
        Paint()
          ..shader = ui.Gradient.radial(c, maxR * 0.5, [
            const Color(0xFFDDE9FF).withValues(alpha: 0.35 * glow),
            const Color(0x00DDE9FF),
          ]),
      );
    }

    // Flash at the jump, clearing as we drop out and slow down.
    final flashIn = _clamp01((t - (_hyperPeak - 0.08)) / 0.08);
    final flashOut = _clamp01((t - _hyperPeak) / 0.14);
    final flash = _easeInOut(flashIn) * (1 - _easeInOut(flashOut));
    if (flash > 0) {
      canvas.drawRect(
        rect,
        Paint()
          ..color = Color.lerp(
            const Color(0xFFFFFFFF),
            const Color(0xFFBFD6FF),
            flashOut,
          )!
              .withValues(alpha: 0.85 * flash),
      );
    }
    if (fadeOut > 0) {
      canvas.drawRect(
        rect,
        Paint()..color = settle.withValues(alpha: fadeOut),
      );
    }
  }

  @override
  bool shouldRepaint(_HyperspacePainter old) =>
      old.t != t || old.fieldFade != fieldFade || old.focus != focus;
}

/// Looking through the camera: a dark surround with a rounded image window,
/// one AF point, frame brackets and a green LCD info strip whose shutter
/// speed climbs faster and faster, and keeps climbing through the jump to
/// light speed in the window.
class _ViewfinderPainter extends CustomPainter {
  _ViewfinderPainter(this.anim) : super(repaint: anim);

  final _RocketAnim anim;

  static const Color _lcd = Color(0xFF8DFFA0);
  static const Color _hot = Color(0xFFFFC24D);

  @override
  void paint(Canvas canvas, Size size) {
    final v = anim.viewfinder;
    final z = anim.landZoom;
    if (v <= 0.001 || z >= 1) return;
    final jt = _hyperTime(z);
    final fadeOut =
        _easeInOut(_clamp01((jt - _hyperSettle) / (1 - _hyperSettle)));
    final a = _easeOutCubic(v) * (1 - fadeOut);
    if (a <= 0.01) return;

    // Full screen. The frame lines ease in from slightly oversized.
    final win = anim.viewfinderWindow();
    final fs = (win.width * 0.022).clamp(12.0, 22.0);
    final stripH = fs * 1.15 + 28;
    final grow = _lerp(1.06, 1.0, _easeOutCubic(v));
    final frameRect = Rect.fromLTRB(
      win.left + 28,
      win.top + math.max(28.0, anim.parkSafeTop + 20),
      win.right - 28,
      win.bottom - stripH - 10,
    );
    final inner = Rect.fromCenter(
      center: frameRect.center,
      width: frameRect.width * grow,
      height: frameRect.height * grow,
    );

    // Slight dim over the scene, darker toward the edges like an EVF.
    canvas.drawRect(win, Paint()..color = Color.fromRGBO(4, 6, 8, 0.18 * a));
    canvas.drawRect(
      win,
      Paint()
        ..shader = ui.Gradient.radial(
          win.center,
          win.longestSide * 0.62,
          [
            const Color(0x00000000),
            Color.fromRGBO(0, 0, 0, 0.55 * a),
          ],
          const [0.55, 1.0],
        ),
    );
    // Readout band along the bottom edge.
    final band =
        Rect.fromLTRB(win.left, win.bottom - stripH, win.right, win.bottom);
    canvas.drawRect(
      band,
      Paint()
        ..shader = ui.Gradient.linear(
          band.topCenter,
          band.bottomCenter,
          [Color.fromRGBO(0, 0, 0, 0), Color.fromRGBO(0, 0, 0, 0.7 * a)],
        ),
    );

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.square
      ..color = Color.fromRGBO(255, 255, 255, 0.7 * a);

    // Frame brackets.
    final len = math.min(inner.width, inner.height) * 0.07 + 10;
    for (final corner in [
      (inner.topLeft, 1.0, 1.0),
      (inner.topRight, -1.0, 1.0),
      (inner.bottomLeft, 1.0, -1.0),
      (inner.bottomRight, -1.0, -1.0),
    ]) {
      final p = corner.$1;
      canvas.drawLine(p, p.translate(len * corner.$2, 0), line);
      canvas.drawLine(p, p.translate(0, len * corner.$3), line);
    }

    // Each new frame blinks the finder dark for an instant, like a burst.
    if (anim.shutterT > 0 && z <= 0) {
      final f = _burstFrames(anim.shutterT);
      final since = f - f.floor();
      if (since < 0.35) {
        canvas.drawRect(
          win,
          Paint()
            ..color = Color.fromRGBO(0, 0, 0, 0.2 * a * (1 - since / 0.35)),
        );
      }
    }

    // Single centre AF point; locks red once the shutter starts climbing.
    final c = inner.center;
    final af = math.min(inner.width, inner.height) * 0.05 + 10;
    final locked = anim.shutterT > 0;
    final blink = locked && (anim.t * 16).floor().isEven;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: c, width: af * 1.3, height: af),
        const Radius.circular(3),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = (locked
                ? Color.lerp(
                    const Color(0xFFFF4D4D), Colors.white, blink ? 0.0 : 0.35)!
                : Colors.white)
            .withValues(alpha: 0.85 * a),
    );

    // Overheat warning, top right: the burst is cooking the sensor.
    if (locked) {
      _paintHeat(canvas, inner, a, fs, z > 0 ? 1.0 : anim.shutterT);
    }

    // Info strip under the window. Shutter speed climbs exponentially
    // (1/250 → 1/25,000,000 before the jump) and keeps accelerating through
    // light speed.
    final jumping = z > 0;
    final decades = jumping
        ? 5 + 11 * math.pow(_clamp01(jt / _hyperSettle), 1.4).toDouble()
        : 5 * math.pow(anim.shutterT, 1.6).toDouble();
    final denom = (250 * math.pow(10, decades)).round();
    final shutter = '1/${_withCommas(denom)}';
    final pop = jumping ? 1.0 + 0.06 * math.sin(anim.t * 40) : 1.0;

    // Shooting: once focus locks, the aperture stops down through real
    // f-stops and the frame counter fires like a burst that keeps speeding
    // up into the jump.
    final drive = jumping
        ? 1.0 + 3.0 * math.pow(_clamp01(jt / _hyperSettle), 1.3).toDouble()
        : anim.shutterT;
    final stop = (_clamp01(drive) * (_fStops.length - 1)).floor();
    final aperture = 'F${_fStops[stop]}';
    final frames = 24 + _burstFrames(drive).floor();
    final frameText = '[ ${frames.toString().padLeft(4, '0')} ]';
    final stripY = win.bottom - stripH / 2;
    final items = <(String, Color, double)>[
      ('M', _lcd, 1),
      (shutter, jumping ? _hot : _lcd, pop),
      (aperture, _lcd, 1),
      ('ISO 100', _lcd, 1),
      (frameText, locked ? Colors.white : _lcd, 1),
    ];
    final weights = [0.07, 0.43, 0.15, 0.19, 0.16];
    final span = math.min(frameRect.width, 900.0);
    var x = win.center.dx - span / 2;
    for (var i = 0; i < items.length; i++) {
      final (text, color, scale) = items[i];
      final cellW = span * weights[i];
      var fontPx = fs * (i == 1 ? 1.15 : 1) * scale;
      TextPainter layoutAt(double fontSize) => TextPainter(
            text: TextSpan(
              text: text,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: i == 1 ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: 0.6,
                color: color.withValues(alpha: a),
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout();
      var tp = layoutAt(fontPx);
      // Long shutter numbers shrink to stay in their cell.
      if (tp.width > cellW - 4) {
        fontPx *= (cellW - 4) / tp.width;
        tp = layoutAt(fontPx);
      }
      tp.paint(
        canvas,
        Offset(x + (cellW - tp.width) / 2, stripY - tp.height / 2),
      );
      x += cellW;
    }
  }

  /// Camera-style HEAT WARNING with fire emojis: amber → red (faster blink)
  /// and more flames as the burst runs.
  void _paintHeat(Canvas canvas, Rect frame, double a, double fs, double heat) {
    final hot = heat > 0.55;
    final color = hot ? const Color(0xFFFF4D4D) : _hot;
    final rate = hot ? 10.0 : 4.0;
    if ((anim.t * rate).floor().isOdd) return;
    final fade = _clamp01(heat * 4) * a;

    final flames = '\u{1F525}' * (1 + (_clamp01(heat) * 2.99).floor());
    // Photogs call a good frame "heat" — so it's only ever a HEAT WARNING.
    const label = 'HEAT WARNING';
    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$flames ',
            style: TextStyle(
              fontSize: fs * 1.1,
              color: Colors.white.withValues(alpha: fade),
            ),
          ),
          TextSpan(
            text: label,
            style: TextStyle(
              fontSize: fs,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: color.withValues(alpha: fade),
            ),
          ),
          TextSpan(
            text: ' $flames',
            style: TextStyle(
              fontSize: fs * 1.1,
              color: Colors.white.withValues(alpha: fade),
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    tp.paint(
      canvas,
      Offset(frame.right - 14 - tp.width, frame.top + 14),
    );
    tp.dispose();
  }

  /// Frames shot so far. [drive] 0–1 is the ~1s before the jump (a real
  /// ~30 fps burst); 1–4 is the jump, where the count runs away.
  static double _burstFrames(double drive) {
    if (drive <= 1) return 32 * drive;
    final j = drive - 1;
    return 32 + 900 * j * j;
  }

  /// Third-stop aperture scale, wide open to stopped down.
  static const List<String> _fStops = [
    '2.8', '3.2', '3.5', '4', '4.5', '5', '5.6', '6.3', '7.1', '8', //
    '9', '10', '11', '13', '14', '16', '18', '20', '22',
  ];

  static String _withCommas(int n) {
    final digits = n.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }

  @override
  bool shouldRepaint(_ViewfinderPainter old) => old.anim != anim;
}

class _HyperRay {
  const _HyperRay({
    required this.angle,
    required this.r0,
    required this.speed,
    required this.width,
    required this.bright,
    required this.blue,
  });

  final double angle;
  final double r0;
  final double speed;
  final double width;
  final double bright;
  final double blue;
}

/// Mutable animation state shared by ticker + painters.
class _RocketAnim extends ChangeNotifier {
  _RocketAnim();

  final math.Random rng = math.Random();
  final List<_Star> stars = <_Star>[];
  final List<_Puff> puffs = <_Puff>[];

  /// Pad smoke billowing along the ground at ignition / lift-off.
  final List<_Puff> smoke = <_Puff>[];

  /// 0..1 launch flame strength (boot take-off only).
  double launchFlame = 0;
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
  /// Starts true: boot is rocket-only (no Earth, pad or pad smoke).
  bool earthGone = true;

  /// Smooth (hitch-clamped) time since boot, for the dark fly-in.
  double entryT = 0;

  /// Light boot lift-off progress: 0 on the pad, 1 once cruising.
  double dayLaunch = 1;

  /// 1 = ship stood upright for the pad launch, 0 = its baked 45° pose.
  double upright = 0;

  static const double launchStart = 1.4;
  static const double launchDur = 2.6;

  /// Turns the baked art (nose up-right) to point straight up.
  static const double uprightAngle = -0.813;

  /// Moves the photographer from the hull onto the upright nose
  /// (fractions of the art frame).
  static const Offset riderOnNose = Offset(88 / 1024, -414 / 1224);

  /// Horizon line for the light lift-off; slides off the bottom as the
  /// ship climbs (the camera follows it up).
  double groundY(double launch) {
    final k = launch * launch;
    return size.height * 0.80 + k * size.height * 0.45;
  }
  double earthX = 0;
  double earthY = 0;
  double earthR = 0;
  double earthS = 0.85;

  /// False after the ship has left — skip glow/PNG transforms.
  bool rocketVisible = true;

  /// Session load: moon under the rocket for a landing beat.
  bool moonEnabled = false;

  /// 0..1 light-speed jump at the end of the land.
  double landZoom = 0;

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

  /// Hero tumble during the moon drop (radians, 0 = upright).
  double heroSpin = 0;

  /// Land-finale camera tilt: how far the world has slid down (px).
  double tiltY = 0;

  /// Viewfinder overlay 0..1 (comes up after the tilt).
  double viewfinder = 0;

  /// Shutter-speed climb 0..1; at 1 it reads the crazy light-speed number.
  double shutterT = 0;

  /// Image window of the viewfinder (the info strip sits just below it).
  /// The viewfinder fills the whole screen; its frame lines and readout sit
  /// inside the edges.
  Rect viewfinderWindow() => Offset.zero & size;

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
      return math.min(shortest * 0.42, 330.0) * FloLoadingRocket._bootHeroScale;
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
  double get _parkScale {
    if (loungeEnabled) {
      final frameH =
          frameWidth() * FloLoadingRocket._assetH / FloLoadingRocket._assetW;
      return _loungeShipH / frameH;
    }
    return compactHero
        ? FloLoadingRocket.parkScale
        : FloLoadingRocket.parkScale / FloLoadingRocket._bootHeroScale;
  }

  /// Desktop hub column width (desktop_start_screen caps it at 720).
  static const double _hubColumnW = 720;

  /// Free space to the right of the hub column.
  double get _hubGutter => (size.width - _hubColumnW) / 2;

  /// Wide desktop hub: instead of a corner speck, the ship levels out and
  /// hovers beside the menu with the photographer standing tall on the hull.
  bool get loungeEnabled => size.width >= 600 && _hubGutter >= 190;

  /// On-screen height of the art frame while lounging.
  double get _loungeShipH => (_hubGutter * 0.62).clamp(130.0, 210.0);

  /// 0 = flying pose, 1 = levelled out with the rider seated.
  double get lounge => loungeEnabled ? parkBlend : 0;

  /// Turns the baked 45° art nearly level (nose right, a touch nose-up).
  static const double loungeAngle = 0.62;

  /// Rider's shift (fraction of the art frame) to stand mid-hull once
  /// the ship is level.
  static const Offset riderOnHull = Offset(96 / 1024, 14 / 1224);

  double get loungeEase {
    final l = lounge;
    return l * l * (3 - 2 * l);
  }

  /// Total rotation applied to the ship body art.
  double get bodyAngle => uprightAngle * upright + loungeAngle * loungeEase;

  /// 0 = beside the menu, 1 = drifted off the right edge (no menu showing).
  double hubAway = 0;

  /// True while it is returning: off-frame on the left, flying right.
  bool hubAwayLeft = false;

  /// Moon centre in screen space (rises from below).
  Offset moonCenter() {
    final d = moonDiameter();
    final rise = _easeOutCubic(moonRise.clamp(0.0, 1.0));
    // Rise to mid-frame; nudge down a touch so moon + standing hero read as
    // one centred group.
    final restY = size.height * 0.5 + d * 0.18;
    final startY = size.height + d * 0.55;
    return Offset(size.width * 0.50, _lerp(startY, restY, rise) + tiltY);
  }

  /// Hero's feet in the standing art (asset px): both boots bottom ~y468,
  /// centred ~x540.
  static const Offset _heroFeetAsset = Offset(540, 468);

  /// Frame centre that puts the hero's feet on the moon's top rim at
  /// [scale] (the landed rocketScale).
  Offset heroLandPad(double frameH, [double scale = 1.12]) {
    final c = moonCenter();
    final r = moonDiameter() * 0.5;
    final visH = frameH * scale;
    final visW = visH * FloLoadingRocket._assetW / FloLoadingRocket._assetH;
    final fx = (_heroFeetAsset.dx / FloLoadingRocket._assetW - 0.5) * visW;
    final fy = (_heroFeetAsset.dy / FloLoadingRocket._assetH - 0.5) * visH;
    // Feet are centred over the moon's top; sink 2px so the boots read as
    // planted rather than hovering.
    final rimY = c.dy - r + 2;
    return Offset(c.dx - fx, rimY - fy);
  }

  /// Tiny park target. On phone: centred under the hub gear (SafeArea +
  /// 16/6 pad + 38 gear). Desktop: true top-right corner, clear of the
  /// centred 720 hub column (percent parks land on the New-session card).
  Offset _hubParkCenter(double frameH, double sway, double bob) {
    final narrow = size.width < 600;
    if (loungeEnabled) {
      // Middle of the gutter to the right of the menu, upper third.
      final gx = size.width / 2 + _hubColumnW / 2 + _hubGutter * 0.5;
      final a = hubAway * hubAway * (3 - 2 * hubAway);
      return Offset(
        gx +
            sway * 2 +
            (hubAwayLeft
                ? -a * (gx + _loungeShipH * 1.3)
                : a * (_hubGutter * 0.5 + _loungeShipH * 1.3)),
        math.max(parkSafeTop + _loungeShipH * 0.75, size.height * 0.33) +
            bob * 3,
      );
    }
    if (!narrow) {
      final tinyHalfH = frameH * _parkScale * 0.5;
      final tinyHalfW =
          tinyHalfH * FloLoadingRocket._assetW / FloLoadingRocket._assetH;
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
    final gearTop = parkSafeTop + headerPadTop + (rowH - gearSize) / 2;
    final gearBottom = gearTop + gearSize;
    final tinyHalfH = frameH * _parkScale * 0.5;
    // Sit just under the gear chip so the ship tucks beneath settings.
    return Offset(
      gearCenterX + sway,
      gearBottom + 8 + tinyHalfH + bob,
    );
  }

  /// Ship centre while it stands on the launch pad: nozzle resting on the
  /// pad deck drawn by [_EffectsPainter._drawLaunchPad] on Earth's
  /// upper-right rim (Earth's seeded pose — it holds still until lift-off).
  Offset _padCenter(double frameW, double frameH) {
    final short = math.min(size.width, size.height);
    final r = short * 0.72;
    final ex = size.width * 0.02;
    final ey = size.height * 1.02;
    // 45° up-right matches the ship's baked tilt; deck top ≈ 1.028r.
    final rim = Offset(ex + r * 0.7071 * 1.03, ey - r * 0.7071 * 1.03);
    final nozzleDx =
        (FloLoadingRocket._nozzleAsset.dx / FloLoadingRocket._assetW - 0.5) *
            frameW;
    final nozzleDy =
        (FloLoadingRocket._nozzleAsset.dy / FloLoadingRocket._assetH - 0.5) *
            frameH;
    return Offset(rim.dx - nozzleDx, rim.dy - nozzleDy);
  }

  static final double landDurationSec =
      FloLoadingRocket.landDuration.inMicroseconds / 1e6;

  Rect computeRocketRect({
    required double shakeX,
    required double shakeY,
    double exitT = 0,
  }) {
    final frameW = frameWidth();
    final frameH = frameW * FloLoadingRocket._assetH / FloLoadingRocket._assetW;
    final t = this.t;

    final lift = _easeInOut(_clamp01((t - 0.9) / 1.7));
    // Session / cruise rockets skip the pad and start at centre.
    final pad = compactHero || earthGone
        ? Offset(size.width / 2, size.height / 2)
        : _padCenter(frameW, frameH);
    final bob =
        math.sin(t * 2.2) * (compactHero ? 3.0 : 6.0) * _clamp01(t - 2.6);
    final sway =
        math.sin(t * 1.3) * (compactHero ? 2.0 : 4.0) * _clamp01(t - 2.6);

    // Cruise at true viewport centre (status copy sits below in the pane).
    var cx = _lerp(pad.dx, size.width / 2, lift) + sway + shakeX;
    var cy = _lerp(pad.dy, size.height / 2, lift) + bob + shakeY;
    // Light boot: a pad launch. The ship stands upright on the pad by the
    // tower, rumbles, climbs straight up out of its exhaust clouds while
    // the ground drops away, then pitches over into its usual 45° cruise.
    dayLaunch = 1;
    upright = 0;
    if (ffLightMode.value && !compactHero && exitT <= 0 && parkBlend < 0.02) {
      final k = _clamp01((t - launchStart) / launchDur);
      dayLaunch = k;
      upright = 1 - _easeInOut(_clamp01((t - launchStart - launchDur) / 1.3));
      // Ease-in like a real ascent: slow off the pad, then away.
      final e = k * k * (3 - 2 * k);
      final g = groundY(0);
      final axisX = (578 / FloLoadingRocket._assetW - 0.5) * frameW;
      final padCx = size.width / 2 - axisX;
      final padCy = g - (1160 / FloLoadingRocket._assetH - 0.5) * frameH;
      final rumble = t > launchStart - 0.8 && k < 0.15
          ? math.sin(t * 70) * 1.3 * (1 - k / 0.15)
          : 0.0;
      cx = _lerp(padCx, cx, upright < 1 ? 1 - upright : 0) +
          (upright == 1 ? 0 : 0) +
          rumble;
      if (upright >= 1) cx = padCx + rumble;
      cy = _lerp(padCy, cy, e);
    }
    // Dark boot: fly in from beyond the bottom-left corner along the
    // ship's 45° heading, easing to a stop at the cruise spot.
    if (!ffLightMode.value &&
        !compactHero &&
        exitT <= 0 &&
        parkBlend < 0.02 &&
        earthGone) {
      // Glide in: brisk off the corner, long soft settle into cruise.
      final k = _clamp01(entryT / 3.0);
      final e = 1 - math.pow(1 - k, 4).toDouble();
      final dist = math.max(size.width, size.height) * 0.5 + frameW * 0.9;
      cx = size.width / 2 + sway + shakeX - dist * (1 - e);
      cy = size.height / 2 + bob + shakeY + dist * (1 - e);
    }
    // Keep the cruise ship fully inside the pane (no edge crop).
    if (compactHero &&
        exitT <= 0 &&
        parkBlend < 0.02) {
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

    heroSpin = 0;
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
        // 3) Guy falls from the top, tumbling through two flips, and
        //    straightens up just before his feet hit the moon.
        final raw = _clamp01((exitT - moonEnd) / (touchEnd - moonEnd));
        final pad = heroLandPad(frameH);
        final startY = -frameH * 0.55;
        // Gravity: accelerate into the moon.
        final fall = raw * raw;
        cx = pad.dx;
        cy = _lerp(startY, pad.dy, fall);
        // Two full forward flips, decelerating to upright at touchdown.
        heroSpin = math.pi * 4 * math.pow(1 - _clamp01(raw / 0.9), 1.6);
        rocketScale = _lerp(0.92, 1.12, raw);
      } else {
        // 4) Landed: squash on impact, then stand tall and proud, camera
        //    ready, cape flowing (cape motion lives in the tick).
        final after = (exitT - touchEnd) * landDurationSec;
        final squash = after < 0.22 ? math.sin(after / 0.22 * math.pi) : 0.0;
        final breathe = after > 0.3 ? math.sin((after - 0.3) * 2.4) : 0.0;
        heroSpin = 0;
        rocketScale = 1.12 * (1 - 0.08 * squash) * (1 + 0.012 * breathe);
        // Re-solve the pad at the live scale so the feet stay planted while
        // he squashes and breathes.
        final pad = heroLandPad(frameH, rocketScale);
        cx = pad.dx;
        cy = pad.dy;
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

/// Clean flat moon for the session-land beat — matches the flat hero art:
/// soft lit sphere, a crisp shadow crescent, a handful of tidy craters.
class _MoonDiscPainter extends CustomPainter {
  const _MoonDiscPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) / 2;
    if (r <= 1) return;

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));

    // Body: cool pale grey with a gentle top-left light.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          c.translate(-r * 0.35, -r * 0.4),
          r * 1.6,
          const [Color(0xFFE6ECEE), Color(0xFFC9D3D7), Color(0xFFAEBBC1)],
          const [0.0, 0.55, 1.0],
        ),
    );

    // Shadow crescent on the lower-right limb (offset circle difference).
    final shade = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: c, radius: r)),
      Path()
        ..addOval(Rect.fromCircle(
          center: c.translate(-r * 0.16, -r * 0.14),
          radius: r * 0.98,
        )),
    );
    canvas.drawPath(shade, Paint()..color = const Color(0x3D2C4A58));

    // Craters: flat floor + a darker lower-right lip for depth.
    void crater(double nx, double ny, double nr) {
      final p = Offset(c.dx + nx * r, c.dy + ny * r);
      final cr = nr * r;
      canvas.drawCircle(p, cr, Paint()..color = const Color(0xFFB4C1C7));
      canvas.drawArc(
        Rect.fromCircle(center: p, radius: cr),
        -0.25 * math.pi,
        math.pi,
        false,
        Paint()
          ..color = const Color(0xFF94A5AD)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, cr * 0.22),
      );
    }

    crater(-0.38, -0.30, 0.16);
    crater(0.30, -0.08, 0.11);
    crater(-0.10, 0.36, 0.13);
    crater(0.44, 0.42, 0.07);
    crater(-0.55, 0.22, 0.06);
    crater(0.08, -0.52, 0.06);
    crater(0.12, 0.08, 0.045);

    canvas.restore();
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

  /// Roughly the little guy's centre in the stacked art (tumble pivot).
  static final Alignment heroPivot = Alignment(
    FloLoadingRocket._capePivotAsset.dx / FloLoadingRocket._assetW * 2 - 1,
    (FloLoadingRocket._capePivotAsset.dy + 60) / FloLoadingRocket._assetH * 2 -
        1,
  );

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
  final Paint _smokePaint = Paint()..style = PaintingStyle.fill;
  final Paint _flamePaint = Paint()..style = PaintingStyle.fill;

  /// Teardrop flame out of the nozzle, pointing down-left (opposite the
  /// ship's 45° heading); smooth sine flicker, no per-frame randomness.
  void _drawLaunchFlame(
      Canvas canvas, Offset nozzle, double shipW, double k, double t) {
    final flick = 1 + 0.12 * math.sin(t * 27) + 0.07 * math.sin(t * 43 + 1.1);
    final len = shipW * 0.55 * k * flick;
    final wid = shipW * 0.11 * (0.7 + 0.3 * k);
    canvas.save();
    canvas.translate(nozzle.dx, nozzle.dy);
    // Local +x points along the exhaust (down-left).
    canvas.rotate(math.atan2(0.7071, -0.7071) + anim.bodyAngle);
    Path tear(double l, double w) => Path()
      ..moveTo(-w * 0.2, -w * 0.5)
      ..quadraticBezierTo(l * 0.45, -w * 0.62, l, 0)
      ..quadraticBezierTo(l * 0.45, w * 0.62, -w * 0.2, w * 0.5)
      ..close();
    _flamePaint.shader = ui.Gradient.linear(
      Offset.zero,
      Offset(len, 0),
      [
        Color.fromRGBO(255, 150, 60, 0.85 * k),
        Color.fromRGBO(232, 90, 40, 0.55 * k),
        const Color.fromRGBO(200, 60, 30, 0),
      ],
      const [0.0, 0.55, 1.0],
    );
    canvas.drawPath(tear(len, wid * 1.5), _flamePaint);
    _flamePaint.shader = ui.Gradient.linear(
      Offset.zero,
      Offset(len * 0.6, 0),
      [
        Color.fromRGBO(255, 252, 230, 0.95 * k),
        Color.fromRGBO(255, 210, 110, 0.7 * k),
        const Color.fromRGBO(255, 170, 70, 0),
      ],
      const [0.0, 0.5, 1.0],
    );
    canvas.drawPath(tear(len * 0.6, wid * 0.8), _flamePaint);
    _flamePaint.shader = null;
    canvas.restore();
  }

  final Paint _starGlowPaint = Paint()..style = PaintingStyle.fill;

  /// Real-sky star colours — mostly cool white/blue, a few warm giants.
  static const List<Color> _starTints = [
    Color(0xFFC8DAFF),
    Color(0xFFBFD4FF),
    Color(0xFFD6E4FF),
    Color(0xFFE8EEFF),
    Color(0xFFF4F6FF),
    Color(0xFFB4CCFF),
    Color(0xFFDCE8FF),
    Color(0xFFFFF4E6),
    Color(0xFFFFE2C2),
    Color(0xFFFFD0A8),
  ];

  static const double _dx = -0.7071;
  static const double _dy = 0.7071;

  Offset _lastGlowCenter = Offset.zero;
  double _lastGlowR = -1;
  ui.Gradient? _glowShader;

  /// Light mode: daytime sky behind everything.
  static const _skyTop = Color(0xFFF7F7F8);
  static const _skyMid = Color(0xFFF1F2F3);
  static const _skyLow = Color(0xFFE9EAEC);
  final Paint _skyPaint = Paint();
  final Paint _daySkyPaint = Paint();
  Size _daySkySize = Size.zero;
  final Paint _groundPaint = Paint();

  /// Light pad launch: ground, a lattice service tower, the pad, and
  /// exhaust clouds billowing out from the base once the engines light.
  void _paintLaunchGround(Canvas canvas, Size size) {
    final gy = anim.groundY(anim.dayLaunch);
    final t = anim.t;
    final ignite = _clamp01((t - (_RocketAnim.launchStart - 0.7)) / 0.9);
    final padX = size.width / 2;
    final rh = anim.rocketHeight;

    // Exhaust: the steam column under the climbing ship, then a big bank
    // of billowing clouds rolling out both ways off the pad.
    if (ignite > 0) {
      final spread = _clamp01((t - _RocketAnim.launchStart + 0.7) / 2.2);
      if (anim.upright > 0.2 && anim.nozzle.dy < gy) {
        final top = anim.nozzle.dy + rh * 0.08;
        final w0 = anim.rocketWidth * 0.10;
        final w1 = anim.rocketWidth * (0.22 + 0.25 * spread);
        final col = Path()
          ..moveTo(padX - w0, top)
          ..lineTo(padX + w0, top)
          ..lineTo(padX + w1, gy)
          ..lineTo(padX - w1, gy)
          ..close();
        _groundPaint
          ..style = PaintingStyle.fill
          ..shader = ui.Gradient.linear(
            Offset(0, top),
            Offset(0, gy),
            [
              const Color(0xFFFFFFFF).withValues(alpha: 0.0),
              const Color(0xFFEDE3D3).withValues(alpha: 0.85 * anim.upright),
            ],
          );
        canvas.drawPath(col, _groundPaint);
      }
      final rnd = math.Random(7);
      // Back row first (smaller, greyer), front row last (bigger, whiter).
      for (var i = 0; i < 46; i++) {
        final front = i >= 20;
        final side = i.isEven ? -1.0 : 1.0;
        final reach = math.pow(rnd.nextDouble(), 0.8).toDouble();
        final x = padX +
            side * reach * size.width * 0.48 * (0.15 + 0.85 * spread);
        final r = rh *
            (front ? 0.13 + 0.14 * rnd.nextDouble() : 0.10 + 0.10 * rnd.nextDouble()) *
            (0.45 + 0.75 * spread) *
            (1.15 - reach * 0.5);
        final y = gy - r * (front ? 0.30 + 0.25 * rnd.nextDouble() : 0.75 + 0.5 * rnd.nextDouble());
        // Backlit: bright warm rims, darker cores toward the viewer.
        final lit = front ? const Color(0xFFF3E7D3) : const Color(0xFFE9DCC6);
        final shade = front ? const Color(0xFF8E8D8C) : const Color(0xFFA9A49C);
        _groundPaint
          ..style = PaintingStyle.fill
          ..shader = ui.Gradient.radial(
            Offset(x - r * 0.3, y - r * 0.45),
            r * 1.45,
            [
              lit.withValues(alpha: ignite),
              shade.withValues(alpha: ignite),
            ],
            const [0.35, 1.0],
          );
        canvas.drawCircle(Offset(x, y), r, _groundPaint);
      }
      _groundPaint.shader = null;
    }
    if (gy >= size.height + rh) return;

    // Ground.
    _groundPaint
      ..style = PaintingStyle.fill
      ..shader = ui.Gradient.linear(
        Offset(0, gy),
        Offset(0, size.height),
        const [Color(0xFF2B3036), Color(0xFF1F2328)],
      );
    canvas.drawRect(
        Rect.fromLTRB(0, gy, size.width, math.max(gy, size.height)),
        _groundPaint);
    _groundPaint
      ..shader = null
      ..color = const Color(0xFF1C2127);
    canvas.drawRect(Rect.fromLTRB(0, gy - 0.6, size.width, gy + 0.6), _groundPaint);

    // Service tower: a thin lattice to the left of the ship.
    final tw = rh * 0.09;
    final th = rh * 0.92;
    final tx = padX - anim.rocketWidth * 0.30 - tw;
    final top = gy - th;
    final steel = Paint()
      ..color = const Color(0xFF1C2127)
      ..strokeWidth = math.max(1.4, rh * 0.008)
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(tx, gy), Offset(tx, top), steel);
    canvas.drawLine(Offset(tx + tw, gy), Offset(tx + tw, top), steel);
    final bays = 12;
    for (var i = 0; i < bays; i++) {
      final y0 = gy - th * i / bays;
      final y1 = gy - th * (i + 1) / bays;
      canvas.drawLine(Offset(tx, y1), Offset(tx + tw, y1), steel);
      canvas.drawLine(Offset(tx, y0), Offset(tx + tw, y1), steel);
    }
    // Swing arms, retracting at ignition.
    final arm = (anim.rocketWidth * 0.22) * (1 - ignite);
    if (arm > 1) {
      for (final f in [0.55, 0.78]) {
        final y = gy - th * f;
        canvas.drawLine(Offset(tx + tw, y), Offset(tx + tw + arm, y), steel);
      }
    }
    // Lightning mast on top.
    canvas.drawLine(Offset(tx + tw / 2, top), Offset(tx + tw / 2, top - th * 0.12), steel);

    // Pad deck.
    _groundPaint.color = const Color(0xFF1C2127);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(padX, gy + 3), width: anim.rocketWidth * 0.7, height: 6),
        const Radius.circular(2),
      ),
      _groundPaint,
    );
  }

  /// Light launch: a hazy sky warming to gold at the horizon.
  void _paintDaySky(Canvas canvas, Size size) {
    if (size != _daySkySize) {
      _daySkySize = size;
      _daySkyPaint.shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        const [
          Color(0xFF6F7C89),
          Color(0xFFA9AEB0),
          Color(0xFFD9CDB9),
          Color(0xFFEBD8B8),
        ],
        const [0.0, 0.45, 0.78, 1.0],
      );
    }
    canvas.drawRect(Offset.zero & size, _daySkyPaint);

  }

  /// Light launch: the planet becomes a quiet curve of land with a fine
  /// horizon line, lit from above.
  void _drawDayGround(Canvas canvas, double cx, double cy, double r) {
    final c = Offset(cx, cy);
    _groundPaint
      ..style = PaintingStyle.fill
      ..shader = ui.Gradient.linear(
        c - Offset(0, r),
        c + Offset(0, r * 0.2),
        const [Color(0xFFE4E8EC), Color(0xFFC9D0D7)],
      );
    canvas.drawCircle(c, r, _groundPaint);
    _groundPaint
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x5918212B);
    canvas.drawCircle(c, r, _groundPaint);
  }
  Size _skySize = Size.zero;

  void _paintSky(Canvas canvas, Size size) {
    if (size != _skySize) {
      _skySize = size;
      _skyPaint.shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        const [_skyTop, _skyMid, _skyLow],
        const [0.0, 0.5, 1.0],
      );
    }
    canvas.drawRect(Offset.zero & size, _skyPaint);
  }

  static const _ink = Color(0xFF1B2631);
  final Paint _fill = Paint()..style = PaintingStyle.fill;
  final Paint _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  /// Light-mode loaders fade away while the ship is parked for the hub.
  double get _lightFade => 1 - anim.parkBlend.clamp(0.0, 1.0);

  void _paintLightLoader(Canvas canvas, Size size, double t) {
    final fade = _lightFade;
    if (fade <= 0.01) return;
    switch (ffLightLoader.value) {
      case FfLightLoader.caption:
        // Typing lives on the photo-loading screen (FloCaptionTypingLoader);
        // everywhere else Caption mode is just the plain ground.
        break;
      case FfLightLoader.floodlight:
        _paintFloodlights(canvas, size, t, fade);
    }
  }

  // ── Floodlights ──────────────────────────────────────────────────────

  /// Two wide, soft beams from above sweeping slowly across a quiet ground.
  void _paintFloodlights(Canvas canvas, Size size, double t, double fade) {
    final rect = Offset.zero & size;
    // Slightly deeper ground so white light reads.
    _fill.shader = ui.Gradient.linear(
      rect.topCenter,
      rect.bottomCenter,
      [
        Color.lerp(const Color(0xFFF2F3F4), const Color(0xFFDDE0E4), fade)!,
        Color.lerp(const Color(0xFFE9EAEC), const Color(0xFFE6E8EB), fade)!,
      ],
    );
    canvas.drawRect(rect, _fill);
    _fill.shader = null;

    void beam(double sourceX, double phase) {
      final src = Offset(sourceX, -size.height * 0.25);
      final ang = 0.42 * math.sin(t * 0.35 + phase);
      final dir = Offset(math.sin(ang), math.cos(ang));
      final len = size.height * 1.6;
      final spread = 0.2;
      final l = Offset(math.sin(ang - spread), math.cos(ang - spread)) * len;
      final r = Offset(math.sin(ang + spread), math.cos(ang + spread)) * len;
      final cone = Path()
        ..moveTo(src.dx, src.dy)
        ..lineTo(src.dx + l.dx, src.dy + l.dy)
        ..lineTo(src.dx + r.dx, src.dy + r.dy)
        ..close();
      _fill
        ..shader = ui.Gradient.linear(
          src,
          src + dir * len,
          [
            Color.fromRGBO(255, 255, 255, 0.9 * fade),
            Color.fromRGBO(255, 255, 255, 0.35 * fade),
            const Color.fromRGBO(255, 255, 255, 0),
          ],
          const [0.0, 0.55, 1.0],
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40);
      canvas.drawPath(cone, _fill);
      _fill
        ..shader = null
        ..maskFilter = null;
      // Where the beam meets the ground: a soft pool of light.
      final hitY = size.height * 0.82;
      final tHit = (hitY - src.dy) / dir.dy;
      final pool = Offset(src.dx + dir.dx * tHit, hitY);
      canvas.save();
      canvas.translate(pool.dx, pool.dy);
      canvas.scale(1, 0.22);
      _fill.shader = ui.Gradient.radial(
        Offset.zero,
        size.width * 0.18,
        [
          Color.fromRGBO(255, 255, 255, 0.7 * fade),
          const Color.fromRGBO(255, 255, 255, 0),
        ],
      );
      canvas.drawCircle(Offset.zero, size.width * 0.18, _fill);
      canvas.restore();
      _fill.shader = null;
    }

    beam(size.width * 0.22, 0);
    beam(size.width * 0.78, math.pi * 0.8);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.t;
    final space = anim.space;
    final speed = anim.speed;
    final light = ffLightMode.value;
    if (light && ffLightLoader.value == FfLightLoader.floodlight) {
      // Light + Floodlights: plain ground and the beams, no ship.
      _paintSky(canvas, size);
      _paintLightLoader(canvas, size, t);
      return;
    }
    // Light + Rocket launch: the same launch, by day.
    if (light) {
      _paintDaySky(canvas, size);
      if (anim.dayLaunch < 1) _paintLaunchGround(canvas, size);
    }

    // Earth bottom-left on takeoff, then stars take over.
    // Fully opaque until it slides out of frame (see earthGone in _onTick).
    final earthA = anim.earthGone ? 0.0 : 1.0;
    if (earthA >= 0.02 && anim.earthR > 0 && light) {
      _drawDayGround(canvas, anim.earthX, anim.earthY, anim.earthR);
    } else if (earthA >= 0.02 && anim.earthR > 0) {
      _drawEarth(canvas, anim.earthX, anim.earthY, anim.earthR, earthA);
    }

    // Launch pad smoke — soft grey billows, warm-lit while fresh.
    for (final p in anim.smoke) {
      final a = math.pow(p.life, 1.4).toDouble();
      if (a <= 0.02) continue;
      final warm = _clamp01((p.life - 0.8) / 0.2);
      final rC = _lerp(205, 255, warm).round();
      final gC = _lerp(208, 170, warm).round();
      final bC = _lerp(214, 110, warm).round();
      _smokePaint.shader = ui.Gradient.radial(
        Offset(p.x, p.y),
        p.r,
        [
          Color.fromRGBO(rC, gC, bC, a * 0.55),
          Color.fromRGBO(rC, gC, bC, a * 0.22),
          Color.fromRGBO(rC, gC, bC, 0),
        ],
        const [0.0, 0.55, 1.0],
      );
      canvas.drawCircle(Offset(p.x, p.y), p.r, _smokePaint);
    }
    _smokePaint.shader = null;

    if (anim.launchFlame > 0.01 && anim.rocketVisible && anim.rocketWidth > 0) {
      _drawLaunchFlame(
          canvas, anim.nozzle, anim.rocketWidth, anim.launchFlame, t);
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
    if (light) {
      // Daytime: just the sun and the ship — no stars, no clouds.
    } else if (starVis > 0.01) {
      final dim = anim.starDim.clamp(0.15, 1.0);
      for (final s in anim.stars) {
        // Small/far stars twinkle harder; near ones hold steadier.
        // Kept subtle: a gentle, slow shimmer rather than a blink.
        final twAmp = 0.06 + 0.08 * (1 - s.z);
        final a = starVis *
            dim *
            (0.42 + 0.58 * s.z) *
            ((1 - twAmp) + twAmp * math.sin(t * (0.8 + s.tw * 0.15) + s.tw));
        if (a <= 0.01) continue;
        final tint = _starTints[((s.tw * 997).floor()) % _starTints.length];
        final color = tint.withValues(alpha: a);
        final len = streakAmt * (2 + speed * s.z * s.z * 20);
        if (len < 2.4) {
          final c = Offset(s.x, s.y);
          if (s.z > 0.8) {
            _starGlowPaint.color = tint.withValues(alpha: a * 0.14);
            canvas.drawCircle(c, s.z * 4.5, _starGlowPaint);
          }
          _starDotPaint.color = color;
          canvas.drawCircle(
            c,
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

    // Hub menu shooting stars — varied speed + brightness (night only).
    if (anim.shooting.isNotEmpty && !light) {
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
        _starDotPaint.color =
            Color.fromRGBO(255, 255, 255, 0.55 * a + 0.35 * headA);
        canvas.drawCircle(head, s.width * 1.15, _starDotPaint);
        _starDotPaint.color = Color.fromRGBO(180, 215, 255, 0.18 * a);
        canvas.drawCircle(mid, s.width * 2.2, _starDotPaint);
      }
    }

    // Soft moon halo (texture itself is a separate Image layer).
    if (anim.moonEnabled && anim.moonRise > 0.02 && !light) {
      final mc = anim.moonCenter();
      final mr = anim.moonDiameter() * 0.5;
      // Faint rim light only — just enough to lift it off the dark sky.
      final ha = 0.07 * anim.moonRise;
      _glowPaint.shader = ui.Gradient.radial(
        mc,
        mr * 1.35,
        [
          Color.fromRGBO(200, 225, 235, ha),
          Color.fromRGBO(200, 225, 235, ha),
          const Color.fromRGBO(200, 225, 235, 0),
        ],
        const [0.0, 0.74, 1.0],
      );
      canvas.drawCircle(mc, mr * 1.35, _glowPaint);
      _glowPaint.shader = null;
    }

    // Exhaust: soft-edged smoke, additive fire near the nozzle.
    for (final p in anim.puffs) {
      final c = Offset(p.x, p.y);
      if (light) {
        // Vapour trail: white, a touch of cool grey at the edge.
        final rr = p.r * 1.35;
        final sa = math.min(1.0, p.life * 0.85);
        _puffPaint
          ..blendMode = BlendMode.srcOver
          ..shader = ui.Gradient.radial(
            c,
            rr,
            [
              Color.fromRGBO(255, 255, 255, sa),
              Color.fromRGBO(236, 242, 248, sa * 0.6),
              const Color.fromRGBO(236, 242, 248, 0),
            ],
            const [0.0, 0.5, 1.0],
          );
        canvas.drawCircle(c, rr, _puffPaint);
        continue;
      }
      if (p.life > 0.8) {
        final heat = _clamp01((p.life - 0.8) / 0.2);
        final g = _lerp(150, 240, p.life).round();
        final rr = p.r * 1.4;
        _puffPaint
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(
            c,
            rr,
            [
              Color.fromRGBO(255, 248, 225, 0.15 + 0.5 * heat),
              Color.fromRGBO(255, g, 110, p.life * 0.42),
              const Color.fromRGBO(255, 120, 60, 0),
            ],
            const [0.0, 0.4, 1.0],
          );
        canvas.drawCircle(c, rr, _puffPaint);
      } else {
        final rr = p.r * 1.3;
        final sa = p.life * 0.4;
        _puffPaint
          ..blendMode = BlendMode.srcOver
          ..shader = ui.Gradient.radial(
            c,
            rr,
            [
              Color.fromRGBO(190, 204, 222, sa),
              Color.fromRGBO(150, 170, 196, sa * 0.5),
              const Color.fromRGBO(150, 170, 196, 0),
            ],
            const [0.0, 0.5, 1.0],
          );
        canvas.drawCircle(c, rr, _puffPaint);
      }
    }
    _puffPaint
      ..shader = null
      ..blendMode = BlendMode.srcOver;

    if (anim.rocketVisible && anim.rocketWidth > 0 && !light) {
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

      // White-hot core so the engine reads as fire, not a blur.
      final coreR = glowR * 0.24;
      if (coreR > 1) {
        _glowPaint
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(
            nozzle,
            coreR,
            const [
              Color.fromRGBO(255, 255, 245, 0.85),
              Color.fromRGBO(255, 205, 140, 0.4),
              Color.fromRGBO(255, 150, 80, 0),
            ],
            const [0.0, 0.4, 1.0],
          );
        canvas.drawCircle(nozzle, coreR, _glowPaint);
        _glowPaint.blendMode = BlendMode.srcOver;
      }
      _glowPaint.shader = null;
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

    // Launch-site coast under the pad (upper-right rim, where the ship
    // stands) so lift-off reads as leaving solid ground.
    const padDir = Offset(_padDirX, _padDirY);
    land(center + padDir * (r * 0.86), r * 0.5, r * 0.42, green);
    land(center + padDir * (r * 0.93), r * 0.3, r * 0.24, forest);

    // Polar ice — muted so it doesn't flash as a white blob.
    final ice = Color.fromRGBO(200, 220, 235, a * 0.55);
    land(center.translate(0, -r * 0.82), r * 0.55, r * 0.22, ice);
    land(center.translate(r * 0.06, r * 0.85), r * 0.42, r * 0.18, ice);

    // Cloud wisps — soft white bands break up the oval continents.
    _earthLand
      ..shader = null
      ..color = Color.fromRGBO(245, 250, 255, a * 0.34)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.018);
    const clouds = <List<double>>[
      [-0.38, -0.46, 0.70, 0.07],
      [0.08, -0.30, 0.55, 0.06],
      [0.32, 0.18, 0.62, 0.07],
      [-0.22, 0.20, 0.46, 0.05],
      [0.02, 0.56, 0.66, 0.06],
      [-0.50, 0.02, 0.34, 0.05],
    ];
    for (final cl in clouds) {
      canvas.drawOval(
        Rect.fromCenter(
          center: center.translate(r * cl[0], r * cl[1]),
          width: r * cl[2],
          height: r * cl[3],
        ),
        _earthLand,
      );
    }
    _earthLand.maskFilter = null;

    // Sun glint on the lit ocean.
    final glintC = center.translate(-r * 0.4, -r * 0.42);
    _earthOcean.shader = ui.Gradient.radial(
      glintC,
      r * 0.55,
      [
        Color.fromRGBO(255, 255, 255, a * 0.22),
        Color.fromRGBO(200, 230, 255, a * 0.06),
        const Color.fromRGBO(200, 230, 255, 0),
      ],
      const [0.0, 0.4, 1.0],
    );
    canvas.drawCircle(glintC, r * 0.55, _earthOcean);
    _earthOcean.shader = null;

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

    _drawLaunchPad(canvas, center, r, a);
  }

  /// Unit direction from Earth's centre to the launch pad (45° up-right).
  static const double _padDirX = 0.7071;
  static const double _padDirY = -0.7071;

  /// Small concrete pad + gantry on Earth's rim; the ship's nozzle rests on
  /// its deck ([_RocketAnim._padCenter] uses the same geometry).
  void _drawLaunchPad(Canvas canvas, Offset center, double r, double a) {
    const dir = Offset(_padDirX, _padDirY);
    final base = center + dir * r;
    canvas.save();
    canvas.translate(base.dx, base.dy);
    // Rotate so +x runs along the surface and -y points out to space.
    canvas.rotate(math.atan2(_padDirY, _padDirX) + math.pi / 2);
    final deckW = r * 0.2;
    final deckH = r * 0.028;
    // Grassy mound the deck sits in.
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(0, deckH * 0.2),
        width: deckW * 1.25,
        height: deckH * 2.2,
      ),
      Paint()..color = Color.fromRGBO(48, 110, 55, a * 0.95),
    );
    // Concrete deck with a lit top edge.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(-deckW / 2, -deckH, deckW, deckH),
        Radius.circular(deckH * 0.35),
      ),
      Paint()..color = Color.fromRGBO(150, 158, 168, a),
    );
    canvas.drawRect(
      Rect.fromLTWH(-deckW / 2, -deckH, deckW, deckH * 0.28),
      Paint()..color = Color.fromRGBO(190, 198, 208, a),
    );
    // Lattice gantry tower beside the ship.
    final towerX = -deckW * 0.36;
    final towerH = r * 0.17;
    final tw = r * 0.022;
    final steel = Paint()
      ..color = Color.fromRGBO(120, 128, 140, a)
      ..strokeWidth = math.max(1.0, r * 0.007)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(towerX - tw, -deckH),
        Offset(towerX - tw, -deckH - towerH), steel);
    canvas.drawLine(Offset(towerX + tw, -deckH),
        Offset(towerX + tw, -deckH - towerH), steel);
    for (var i = 0; i < 5; i++) {
      final y0 = -deckH - towerH * i / 5;
      final y1 = -deckH - towerH * (i + 1) / 5;
      canvas.drawLine(Offset(towerX - tw, y0), Offset(towerX + tw, y1), steel);
    }
    // Warning beacon on top (app orange).
    canvas.drawCircle(
      Offset(towerX, -deckH - towerH - r * 0.006),
      r * 0.007,
      Paint()..color = Color.fromRGBO(232, 118, 58, a),
    );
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
  double vx;
  double vy;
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


/// Extends the standing photographer's monopod down to the levelled hull
/// (art-frame space, 1024×1224).
class _MonopodFootPainter extends CustomPainter {
  const _MonopodFootPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1224);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(635, 356, 647, 467),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF0878E9),
    );
  }

  @override
  bool shouldRepaint(_MonopodFootPainter old) => false;
}
