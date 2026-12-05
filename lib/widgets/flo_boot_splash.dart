import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ff_tokens.dart';
import 'flo_loading_rocket.dart';

/// Dark branded frame shown while the process, auth, or profile gate starts.
///
/// [showRocket] is true for the cold-start hero. Auth / profile gates that
/// remount after the hero should pass false so clouds/stars do not restart.
class FloBootSplash extends StatelessWidget {
  const FloBootSplash({
    super.key,
    this.message = 'Loading',
    this.showRocket = true,
  });

  final String message;

  /// When false, only the nocturne frame + bottom copy (no rocket ticker).
  final bool showRocket;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: FfTokens.nocturneBg,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: FfTokens.nocturneBg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (showRocket) const FloLoadingRocket(),
            _SplashBottomCopy(
              message: message,
              // Quiet holds (no rocket) must not sit on solid nocturne for 3s.
              immediate: !showRocket,
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom-centred title, status line, and sliding progress bar.
/// Cold-start hero fades in at t = 3.0 s (800 ms); quiet holds are immediate.
class _SplashBottomCopy extends StatefulWidget {
  const _SplashBottomCopy({
    required this.message,
    this.immediate = false,
  });

  final String message;
  final bool immediate;

  @override
  State<_SplashBottomCopy> createState() => _SplashBottomCopyState();
}

class _SplashBottomCopyState extends State<_SplashBottomCopy>
    with TickerProviderStateMixin {
  late final AnimationController _fade;
  late final AnimationController _bar;

  bool _fadeScheduled = false;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _bar = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_fadeScheduled) return;
    _fadeScheduled = true;
    if (widget.immediate || MediaQuery.disableAnimationsOf(context)) {
      _fade.value = 1;
    } else {
      Future<void>.delayed(const Duration(milliseconds: 3000), () {
        if (mounted) _fade.forward();
      });
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _bar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Cold-start uses [FloLaunchRoot.status]; quiet holds pass a fixed message.
    final liveBootStatus = widget.message == 'Loading';

    Widget statusLine(String status) {
      return Text(
        status,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.52,
          color: FfTokens.nocturneT2,
        ),
      );
    }

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.sizeOf(context).height * 0.07,
        ),
        child: FadeTransition(
          opacity: _fade,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'FloFile Captions',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: FfTokens.nocturneTx,
                ),
              ),
              const SizedBox(height: 8),
              if (liveBootStatus)
                ValueListenableBuilder<String>(
                  valueListenable: FloLaunchRoot.status,
                  builder: (context, status, _) => statusLine(status),
                )
              else
                statusLine(widget.message),
              const SizedBox(height: 14),
              SizedBox(
                width: 180,
                height: 4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: ColoredBox(
                    color: Colors.white.withValues(alpha: 0.12),
                    child: AnimatedBuilder(
                      animation: _bar,
                      builder: (context, child) {
                        // Match CSS: 0% → translateX(-110%), 100% → 280%.
                        final t = Curves.easeInOut.transform(_bar.value);
                        final dx = -110 + t * (280 - -110);
                        return Stack(
                          textDirection: TextDirection.ltr,
                          children: [
                            Transform.translate(
                              offset: Offset(180 * dx / 100, 0),
                              child: child,
                            ),
                          ],
                        );
                      },
                      child: Container(
                        width: 180 * 0.40,
                        height: 4,
                        decoration: const BoxDecoration(
                          borderRadius: BorderRadius.all(Radius.circular(2)),
                          gradient: LinearGradient(
                            colors: [
                              Color(0xFF5A8EAB),
                              Color(0xFF9FD3EE),
                            ],
                          ),
                        ),
                      ),
                    ),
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

/// First frame, painted before Firebase and the rest of startup finish.
class FloBootSplashApp extends StatelessWidget {
  const FloBootSplashApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'FloFile',
      color: FfTokens.nocturneBg,
      home: FloBootSplash(),
    );
  }
}

/// Process root: one continuous [FloLoadingRocket] from cold start through hub.
///
/// - [present] inserts [MyApp] underneath; rocket stays on top (no remount).
/// - [playHubExit] (mobile / desktop hub): parks a tiny rocket top-right,
///   stars slow, chrome fades, starfield sits behind the hub options.
/// - Go time: [FloLoadingRocket.beginSessionCruise] / [beginSessionLand].
/// - [dismissHero] (sign-in / profile): fade the whole hero away.
class FloLaunchRoot extends StatefulWidget {
  const FloLaunchRoot({super.key});

  static VoidCallback? _presentApp;
  static Widget? _pendingApp;
  static VoidCallback? _playHubExit;
  static VoidCallback? _dismissHero;
  static VoidCallback? _replayIntro;

  /// Whether the hub should paint over the continuing starfield (post-depart).
  static final ValueNotifier<bool> hubStarfield = ValueNotifier<bool>(false);

  /// True while a [replayIntro] cycle is mid-flight (options should hide).
  static final ValueNotifier<bool> replaying = ValueNotifier<bool>(false);

  /// Cold-start status line under the brand (what is loading right now).
  static final ValueNotifier<String> status =
      ValueNotifier<String>('Starting…');

  /// Update the splash status copy from [main] as each boot step runs.
  static void setStatus(String message) {
    final next = message.trim();
    if (next.isEmpty || status.value == next) return;
    status.value = next;
  }

  /// Swap in the real app under the living splash.
  static void present(Widget app) {
    _pendingApp = app;
    _presentApp?.call();
  }

  /// Hub ready: park tiny rocket, keep slow full-bleed stars, reveal options.
  static void playHubExit() => _playHubExit?.call();

  /// Non-hub surfaces (sign-in / profile): fade the hero away completely.
  static void dismissHero() => _dismissHero?.call();

  /// Dev/temp: replay pad → lift-off → fly-off → slow stars on the same rocket.
  static void replayIntro() => _replayIntro?.call();

  @override
  State<FloLaunchRoot> createState() => _FloLaunchRootState();
}

class _FloLaunchRootState extends State<FloLaunchRoot>
    with TickerProviderStateMixin {
  Widget? _app;
  bool _depart = false;
  bool _rocketBehind = false;
  bool _showChrome = true;
  bool _showHero = true;
  bool _hubSignaled = false;
  bool _dismissing = false;
  int _replayGen = 0;

  late final AnimationController _chromeFade;
  late final AnimationController _heroFade;

  /// Keeps one rocket State when it moves behind the hub after depart.
  final GlobalKey _rocketKey = GlobalKey(debugLabel: 'flo-boot-rocket');

  @override
  void initState() {
    super.initState();
    _chromeFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _heroFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    FloLaunchRoot._presentApp = _onPresent;
    FloLaunchRoot._playHubExit = _onPlayHubExit;
    FloLaunchRoot._dismissHero = _onDismissHero;
    FloLaunchRoot._replayIntro = _onReplayIntro;
    FloLaunchRoot.hubStarfield.value = false;
    FloLaunchRoot.replaying.value = false;
    if (FloLaunchRoot._pendingApp != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onPresent());
    }
  }

  @override
  void dispose() {
    if (FloLaunchRoot._presentApp == _onPresent) {
      FloLaunchRoot._presentApp = null;
    }
    if (FloLaunchRoot._playHubExit == _onPlayHubExit) {
      FloLaunchRoot._playHubExit = null;
    }
    if (FloLaunchRoot._dismissHero == _onDismissHero) {
      FloLaunchRoot._dismissHero = null;
    }
    if (FloLaunchRoot._replayIntro == _onReplayIntro) {
      FloLaunchRoot._replayIntro = null;
    }
    _chromeFade.dispose();
    _heroFade.dispose();
    super.dispose();
  }

  void _onPresent() {
    final app = FloLaunchRoot._pendingApp;
    if (!mounted || app == null || _app != null) return;
    setState(() => _app = app);

    // Hubs (phone + desktop past-games) call playHubExit after a short cruise.
    // Sign-in / profile call dismissHero. Do not auto-dismiss here — a short
    // timer used to race the hub delay, pause the rocket, and leave options at
    // opacity 0 forever.
  }

  void _onPlayHubExit() {
    if (!mounted || _hubSignaled) return;
    _hubSignaled = true;
    FloLaunchRoot.replaying.value = false;
    // Fallback dismiss may have already torn the hero down (auth/profile held
    // longer than the short desktop timer, or race). Still acknowledge the hub
    // so options can paint on a solid panel instead of a permanent blank.
    if (_dismissing || !_showHero) {
      FloLaunchRoot.hubStarfield.value = false;
      FloLoadingRocket.departed.value = true;
      return;
    }
    FloLaunchRoot.hubStarfield.value = true;
    // Park flight goes under hub chrome (gear) — not over it.
    setState(() {
      _depart = true;
      _rocketBehind = true;
    });
    FloLoadingRocket.beginDepart();
    _chromeFade.forward();
  }

  void _onRocketDeparted() {
    if (!mounted) return;
    FloLaunchRoot.replaying.value = false;
    setState(() {
      _rocketBehind = true;
      _showChrome = false;
    });
  }

  /// Temporary: full intro again on the continuous rocket (no remount).
  void _onReplayIntro() {
    if (!mounted || _dismissing || !FloLoadingRocket.hasActive) return;
    final gen = ++_replayGen;
    FloLaunchRoot.replaying.value = true;
    FloLaunchRoot.hubStarfield.value = true;
    _hubSignaled = false;
    _chromeFade.value = 0;
    _heroFade.value = 0;
    setState(() {
      _depart = false;
      _rocketBehind = false;
      _showChrome = true;
      _showHero = true;
    });
    FloLoadingRocket.replayFromStart();

    // Match cold-start: lift-off + starfield cruise (~minSplash + hub delay).
    Future<void>.delayed(const Duration(milliseconds: 7000), () {
      if (!mounted || gen != _replayGen) return;
      _onPlayHubExit();
    });
  }

  void _onDismissHero() {
    if (!mounted || _dismissing || _hubSignaled) return;
    _dismissing = true;
    FloLaunchRoot.hubStarfield.value = false;
    FloLaunchRoot.replaying.value = false;
    unawaited(_fadeHeroAway());
  }

  Future<void> _fadeHeroAway() async {
    await _chromeFade.forward();
    if (!mounted) return;
    await _heroFade.forward();
    if (!mounted) return;
    FloLoadingRocket.pauseHeavyWork();
    setState(() {
      _showHero = false;
      _showChrome = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final chromeOpacity = CurvedAnimation(
      parent: _chromeFade,
      curve: Curves.easeOutCubic,
    );
    final heroOpacity = _dismissing
        ? Tween<double>(begin: 1, end: 0).animate(
            CurvedAnimation(parent: _heroFade, curve: Curves.easeOutCubic),
          )
        : const AlwaysStoppedAnimation<double>(1);

    final rocket = FloLoadingRocket(
      key: _rocketKey,
      depart: _depart,
      onDeparted: _onRocketDeparted,
    );

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: FfTokens.nocturneBg),
          // After depart: same GlobalKey rocket sits under the transparent hub.
          if (_showHero && _rocketBehind)
            FadeTransition(opacity: heroOpacity, child: rocket),
          if (_app != null) _app!,
          // Boot / exit: rocket on top so auth quiet holds never remount it.
          if (_showHero && !_rocketBehind)
            FadeTransition(
              opacity: heroOpacity,
              child: IgnorePointer(child: rocket),
            ),
          if (_showHero && _showChrome)
            FadeTransition(
              opacity: Tween<double>(begin: 1, end: 0).animate(chromeOpacity),
              child: const IgnorePointer(
                child: _SplashBottomCopy(message: 'Loading'),
              ),
            ),
        ],
      ),
    );
  }
}
