import 'dev/number_labeller.dart';
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart'
    show FirebaseFirestore, Settings;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'package:timezone/data/latest.dart' as tz_data;

import 'dev/detection_test/detection_test_entry.dart';
import 'firebase_options.dart';
import 'flo_layout_constants.dart';
import 'theme/app_tokens.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'theme/ff_icons.dart';
import 'theme/ff_tokens.dart';
import 'widgets/ff_menu.dart';
import 'screens/caption_builder_screen.dart';
import 'screens/caption_v2/caption_v2_flag.dart';
import 'screens/caption_v2/caption_v2_screen.dart';
import 'services/auth_service.dart';
import 'services/crash_reporting_service.dart';
import 'services/incoming_files_service.dart';
import 'services/mac_menu_bridge.dart';
import 'widgets/app_auth_shell.dart';
import 'widgets/click_hand_cursor.dart';
import 'widgets/top_toast.dart';
import 'widgets/flo_boot_splash.dart';
import 'widgets/flo_loading_rocket.dart';
import 'widgets/preferences_dialog.dart';
import 'widgets/update_available_dialog.dart';
import 'gestures/mac_control_click.dart';
import 'intents.dart';
import 'widgets/app_styled_dialogs.dart';

// Global navigator key so native menus / dialogs can reach the app context.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  FloWidgetsBinding.ensureInitialized();
  // Do not call ensureSemantics() here. The macOS engine turns semantics on
  // itself when VoiceOver (or another assistive app) asks, and then gets the
  // whole tree. Turned on earlier from Dart, that first tree is dropped, the
  // engine only sees changes to nodes it never had, and it can crash
  // (AccessibilityBridge::CreateRemoveReparentedNodesUpdate).
  tz_data.initializeTimeZones();

  // Developer detection test (debug builds only): when a test folder is given
  // at launch, run it, print the summary and quit — before Firebase, sign-in
  // or any network use.
  if (kDebugMode) await maybeRunHeadlessDetectionTest();

  // Phone / tablet: stay in portrait — mobile caption UI is vertical-only.
  if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
  }

  // Paint the branded splash before Firebase, auth, and crash reporting.
  // Those awaits used to leave the native window on its white launch frame.
  // FloLaunchRoot keeps one continuous rocket instance, then fades it after
  // MyApp's first frames (avoids remounting the hero mid-flight).
  // Hold through lift-off + a real starfield cruise before the hub can depart.
  // Read Light / Dark before the first frame so the splash matches.
  try {
    final prefs = await SharedPreferences.getInstance();
    ffThemeMode.value = FfThemeMode.fromName(prefs.getString('theme_mode'));
    ffLightLoader.value =
        FfLightLoader.fromName(prefs.getString('light_loader'));
    ffLightMode.value = switch (ffThemeMode.value) {
      FfThemeMode.dark => false,
      FfThemeMode.light => true,
      FfThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.light,
    };
  } catch (_) {}
  // Dark boot: keep the rocket off-frame from the very first frame. It used
  // to start its fly-in, get paused in the corner while the app built, then
  // carry on — which read as a stutter right as it entered.
  if (!ffLightMode.value) FloLoadingRocket.entryHeld = true;
  runApp(const FloLaunchRoot());
  final splashStarted = DateTime.now();

  FloLaunchRoot.setStatus('Loading services…');
  await _initFirebaseIfConfigured();
  FloLaunchRoot.setStatus('Checking account…');
  await AuthService.instance.initialize();
  // Developer number labelling (debug builds only): runs when the launch
  // environment names an input list, then quits.
  if (kDebugMode) await maybeRunNumberLabelling();
  _tuneMobileImageCache();
  // Sentry covers macOS + Windows (Crashlytics does not support Flutter Windows).
  FloLaunchRoot.setStatus('Starting crash reporting…');
  await CrashReportingService.init();
  FloLaunchRoot.setStatus('Opening FloFile…');

  const minSplash = Duration(milliseconds: 5000);
  // Hold the splash for its minimum time. Called just before presenting on
  // the paths that keep the old order.
  Future<void> holdMinSplash() async {
    final splashElapsed = DateTime.now().difference(splashStarted);
    if (splashElapsed < minSplash) {
      await Future<void>.delayed(minSplash - splashElapsed);
    }
  }

  // Signed-in dark launches: build the app now, under the splash, while the
  // rocket is still off-frame — its first build used to freeze the stars
  // mid-intro. The hub then keeps the rocket cruising until the same moment
  // it always left (min splash + 2 s).
  final mountEarly = AuthService.instance.isSignedIn && !ffLightMode.value;
  if (!mountEarly) FloLoadingRocket.entryHeld = false;
  if (mountEarly) {
    FloLaunchRoot.hubExitNotBefore =
        splashStarted.add(minSplash + const Duration(milliseconds: 2000));
  }

  // Suppress debug output in console
  debugPrint = (String? message, {int? wrapWidth}) {
    // Suppress all debug output
  };

  // Handle native app menu "Preferences…" (Cmd+,) — open Preferences dialog
  const prefsChannel = MethodChannel('caption_writer/preferences');
  prefsChannel.setMethodCallHandler((MethodCall call) async {
    if (call.method == 'openPreferences') {
      final ctx = appNavigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        await showDialog<void>(
          context: ctx,
          builder: (context) => const PreferencesDialog(),
        );
      }
    }
    return null;
  });

  // File / Edit / View / Window / Help menu actions from MainMenu.xib
  MacMenuBridge.install(appNavigatorKey);

  // AirDrop / Open-in file deliveries (Apple only; no-op elsewhere).
  IncomingFilesService.ensureListening();

  const lifecycleChannel = MethodChannel('caption_writer/lifecycle');
  lifecycleChannel.setMethodCallHandler((MethodCall call) async {
    if (call.method == 'confirmQuit') {
      final ctx = appNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return true;
      final confirmed = await showAppConfirmDialog(
        context: ctx,
        title: 'Quit FloFile?',
        message: 'Are you sure you want to exit the app?',
        cancelLabel: 'Cancel',
        confirmLabel: 'Quit',
        barrierDismissible: false,
      );
      return confirmed == true;
    }
    return null;
  });

  // VoiceOver turns semantics on by itself. Accessibility Inspector does not,
  // so a debug run can ask for it with FLOFILE_SEMANTICS=1.
  if (kDebugMode &&
      Platform.isMacOS &&
      Platform.environment['FLOFILE_SEMANTICS'] == '1') {
    try {
      await lifecycleChannel.invokeMethod<void>('enableSemantics');
    } catch (_) {
      // Older macOS runner builds without the handler — ignore.
    }
  }

  // Check if running from a mounted volume (DMG) and warn user
  final executablePath = Platform.resolvedExecutable;
  if (executablePath.contains('/Volumes/')) {
    print(
        'WARNING: App is running from a mounted volume. Please copy to Applications first.');
    FloLoadingRocket.entryHeld = false;
    FloLaunchRoot.hubExitNotBefore = null;
    await holdMinSplash();
    FloLaunchRoot.present(const DmgWarningApp());
    return;
  }

  if (mountEarly) {
    FloLaunchRoot.present(const MyApp());
    // Let the first build, layout and data load settle, then fly in.
    await SchedulerBinding.instance.endOfFrame;
    await SchedulerBinding.instance.endOfFrame;
    await _waitForCalmFrames();
    FloLoadingRocket.entryHeld = false;
    return;
  }
  await holdMinSplash();
  FloLaunchRoot.present(const MyApp());
}

/// Cap Flutter's decoded [ImageCache] on phones so UI bitmaps don't stack on
/// top of [OrientedImageBytes] JPEG caches until Jetsam kills the process.
void _tuneMobileImageCache() {
  if (kIsWeb) return;
  if (!(Platform.isIOS || Platform.isAndroid)) return;
  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSize = 80;
  cache.maximumSizeBytes = 96 * 1024 * 1024;
}

/// Initializes Firebase when [DefaultFirebaseOptions] is populated by FlutterFire.
/// Until you run [tool/complete_firebase_setup.sh], the stub throws [UnsupportedError] and this is a no-op.
Future<void> _initFirebaseIfConfigured() async {
  FirebaseOptions options;
  try {
    options = DefaultFirebaseOptions.currentPlatform;
  } on UnsupportedError catch (e) {
    // Always log: [main] replaces [debugPrint] with a no-op right after this returns.
    print('[Firebase] Not configured for this device/platform: $e');
    return;
  }
  try {
    await Firebase.initializeApp(options: options);
    if (kDebugMode && Platform.isMacOS) {
      // Debug and the installed app share ~/Library/Application Support/firestore.
      // Firestore aborts the process if a second copy opens that database.
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: false,
      );
    }
    if (Firebase.apps.isNotEmpty) {
      print('[Firebase] Initialized for project: ${options.projectId}');
    }
  } catch (e, st) {
    print('[Firebase] initializeApp failed: $e');
    print(st);
  }
}

class DmgWarningApp extends StatelessWidget {
  const DmgWarningApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Container(
            width: 500,
            padding: const EdgeInsets.all(40),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const PhosphorIcon(
                  PhosphorIconsRegular.warning,
                  size: 64,
                  color: Colors.orange,
                ),
                const SizedBox(height: 24),
                const Text(
                  'Please Install First',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'This app is running from a disk image. Please drag it to your Applications folder before using it.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.grey,
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedGreyButton(
                  label: 'Quit',
                  fontSize: 13,
                  isDanger: true,
                  onPressed: () => exit(0),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ffThemeMode.addListener(_syncLightMode);
    ffLightMode.addListener(_onLightModeChanged);
    _syncLightMode();
    _pushWindowAppearance();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = appNavigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        AppUpdateCoordinator.checkOnStartup(
          ctx,
          navigatorKey: appNavigatorKey,
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ffThemeMode.removeListener(_syncLightMode);
    ffLightMode.removeListener(_onLightModeChanged);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() => _syncLightMode();

  static const _appearanceChannel = MethodChannel('caption_writer/appearance');

  /// Tells the macOS window which mode we're in so its traffic lights and
  /// title-bar strip match. Older native builds don't have the channel.
  void _pushWindowAppearance() {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    _appearanceChannel
        .invokeMethod<void>('setLight', ffLightMode.value)
        .catchError((Object _) {});
  }

  void _syncLightMode() {
    ffLightMode.value = switch (ffThemeMode.value) {
      FfThemeMode.dark => false,
      FfThemeMode.light => true,
      FfThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.light,
    };
  }

  /// Palette colours are static getters, so a theme switch has to rebuild
  /// every widget, not just the ones that depend on Theme.
  void _onLightModeChanged() {
    _pushWindowAppearance();
    if (!mounted) return;
    setState(() {});
    void markAll(Element e) {
      e.markNeedsBuild();
      e.visitChildren(markAll);
    }

    (context as Element).visitChildren(markAll);
  }

  @override
  Widget build(BuildContext context) {
    final light = ffLightMode.value;
    final ff = FfTokens.current;
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.comma, meta: true):
            OpenPreferencesIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          OpenPreferencesIntent: CallbackAction<OpenPreferencesIntent>(
            onInvoke: (_) {
              final ctx = appNavigatorKey.currentContext;
              if (ctx != null && ctx.mounted) {
                showDialog<void>(
                  context: ctx,
                  builder: (context) => const PreferencesDialog(),
                );
              }
              return null;
            },
          ),
        },
        child: MaterialApp(
          title: 'Flo File',
          navigatorKey: appNavigatorKey,
          debugShowCheckedModeBanner: false,
          // Transparent so FloLaunchRoot's continuous starfield can show
          // through the mobile hub after the rocket departs.
          color: Colors.transparent,
          builder: (context, child) => ClickHandCursor(
            child: UpdateNagBanner(
              child: TopToastHost(child: child ?? const SizedBox.shrink()),
            ),
          ),
          scrollBehavior: const FloScrollBehavior(),
          themeMode: kUseCaptionV2 ? ThemeMode.dark : ThemeMode.light,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: AppTokens.accent,
              brightness: Brightness.light,
            ),
            scaffoldBackgroundColor: AppTokens.canvas,
            useMaterial3: true,
            fontFamily: 'Inter',
            iconTheme: const IconThemeData(size: FfIcons.size),
            extensions: const <ThemeExtension<dynamic>>[FfTokens.light],
            switchTheme: const SwitchThemeData(
              thumbColor: WidgetStatePropertyAll(Colors.white),
            ),
            scrollbarTheme: ScrollbarThemeData(
              thickness: const WidgetStatePropertyAll(kFloScrollbarThickness),
              radius: const Radius.circular(4),
              thumbVisibility: const WidgetStatePropertyAll(true),
              trackVisibility: const WidgetStatePropertyAll(false),
              crossAxisMargin: 2,
              mainAxisMargin: 2,
              // Keep thumb in the reserved gutter; content uses kFloScrollbarGutter.
              minThumbLength: 28,
            ),
            popupMenuTheme: PopupMenuThemeData(
              color: FfTokens.sessionEl,
              surfaceTintColor: Colors.transparent,
              elevation: 16,
              menuPadding: EdgeInsets.all(6),
              shadowColor: FfTokens.sessionMenuShadow,
              shape: FfMenuSurface.shape,
              textStyle: ffMenuTextStyle,
            ),
          ),
          darkTheme: ThemeData(
            colorScheme: (light ? ColorScheme.light : ColorScheme.dark)(
              primary: ff.accent,
              onPrimary: ff.inkOnAccent,
              secondary: ff.accent,
              onSecondary: ff.inkOnAccent,
              surface: ff.surface,
              onSurface: ff.text,
              error: FfTokens.danger,
              onError: FfTokens.inkOnGold,
            ),
            scaffoldBackgroundColor: ff.bg,
            canvasColor: ff.bg,
            cardColor: ff.surface,
            dialogTheme: DialogThemeData(
              backgroundColor: ff.surface,
            ),
            snackBarTheme: SnackBarThemeData(
              backgroundColor: FfTokens.nocturneEl.withValues(alpha: 0.72),
              contentTextStyle: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: FfTokens.nocturneTx,
              ),
              behavior: SnackBarBehavior.floating,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: FfTokens.nocturneLn2),
              ),
              actionTextColor: FfTokens.nocturneAc,
              closeIconColor: FfTokens.nocturneT2,
            ),
            useMaterial3: true,
            fontFamily: FfTokens.fontFamily,
            iconTheme: IconThemeData(
              size: FfIcons.size,
              color: ff.text,
            ),
            textTheme: ThemeData(
                    brightness: light ? Brightness.light : Brightness.dark)
                .textTheme
                .apply(
                  fontFamily: FfTokens.fontFamily,
                  bodyColor: ff.text,
                  displayColor: ff.text,
                )
                .copyWith(
                  bodyLarge: const TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    letterSpacing: 0,
                  ),
                  bodyMedium: const TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    letterSpacing: 0,
                  ),
                  bodySmall: const TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    letterSpacing: 0,
                  ),
                ),
            extensions: <ThemeExtension<dynamic>>[ff],
            focusColor: ff.accent.withValues(alpha: 0.0),
            splashFactory: NoSplash.splashFactory,
            popupMenuTheme: PopupMenuThemeData(
              color: FfTokens.sessionEl,
              surfaceTintColor: Colors.transparent,
              elevation: 16,
              menuPadding: EdgeInsets.all(6),
              shadowColor: FfTokens.sessionMenuShadow,
              shape: FfMenuSurface.shape,
              textStyle: ffMenuTextStyle,
            ),
            switchTheme: const SwitchThemeData(
              thumbColor: WidgetStatePropertyAll(Colors.white),
            ),
          ),
          home: AppAuthShell(
            child: kUseCaptionV2
                ? const CaptionV2Screen()
                : const CaptionBuilderScreen(),
          ),
        ),
      ),
    );
  }
}

/// Completes once the UI has drawn a run of smooth frames in a row (or after
/// a cap), so the rocket never flies in on top of leftover startup work.
Future<void> _waitForCalmFrames() {
  const need = 18; // ~0.3 s of smooth frames
  const cap = Duration(milliseconds: 2500);
  final done = Completer<void>();
  final sw = Stopwatch()..start();
  var calm = 0;
  Duration? last;
  void tick(Duration now) {
    if (done.isCompleted) return;
    final gap = last == null ? Duration.zero : now - last!;
    last = now;
    calm = gap.inMicroseconds > 24000 ? 0 : calm + 1;
    if (calm >= need || sw.elapsed >= cap) {
      done.complete();
      return;
    }
    SchedulerBinding.instance.scheduleFrameCallback(tick);
  }

  SchedulerBinding.instance.scheduleFrameCallback(tick);
  return done.future;
}
