import 'package:cloud_firestore/cloud_firestore.dart'
    show FirebaseFirestore, Settings;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:timezone/data/latest.dart' as tz_data;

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
import 'widgets/preferences_dialog.dart';
import 'widgets/update_available_dialog.dart';
import 'gestures/mac_control_click.dart';
import 'intents.dart';
import 'widgets/app_styled_dialogs.dart';

// Global navigator key so native menus / dialogs can reach the app context.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Kept alive for the process lifetime. Dropping the handle turns semantics off
/// again (GC finalizer), which is why Accessibility Inspector only saw chrome.
SemanticsHandle? _keptSemanticsHandle;

Future<void> main() async {
  FloWidgetsBinding.ensureInitialized();
  // Framework semantics tree (widget tests / VoiceOver once the embedder is
  // armed). Keep the handle for process life — disposing it turns the tree off.
  _keptSemanticsHandle = SemanticsBinding.instance.ensureSemantics();
  assert(_keptSemanticsHandle != null);
  tz_data.initializeTimeZones();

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
  runApp(const FloLaunchRoot());
  final splashStarted = DateTime.now();

  FloLaunchRoot.setStatus('Loading services…');
  await _initFirebaseIfConfigured();
  FloLaunchRoot.setStatus('Checking account…');
  await AuthService.instance.initialize();
  _tuneMobileImageCache();
  // Sentry covers macOS + Windows (Crashlytics does not support Flutter Windows).
  FloLaunchRoot.setStatus('Starting crash reporting…');
  await CrashReportingService.init();
  FloLaunchRoot.setStatus('Opening FloFile…');

  const minSplash = Duration(milliseconds: 5000);
  final splashElapsed = DateTime.now().difference(splashStarted);
  if (splashElapsed < minSplash) {
    await Future<void>.delayed(minSplash - splashElapsed);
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

  // macOS embedder keeps its own semanticsEnabled flag (VoiceOver /
  // AXEnhancedUserInterface). ensureSemantics alone leaves native AX empty —
  // arm the engine after it is running so Accessibility Inspector sees labels.
  if (Platform.isMacOS) {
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
    FloLaunchRoot.present(const DmgWarningApp());
    return;
  }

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
                const PhosphorIcon(PhosphorIconsRegular.warning,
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

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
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
  Widget build(BuildContext context) {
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
            popupMenuTheme: const PopupMenuThemeData(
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
            colorScheme: ColorScheme.dark(
              primary: FfTokens.dark.accent,
              onPrimary: FfTokens.dark.inkOnAccent,
              secondary: FfTokens.dark.accent,
              onSecondary: FfTokens.dark.inkOnAccent,
              surface: FfTokens.dark.surface,
              onSurface: FfTokens.dark.text,
              error: FfTokens.danger,
              onError: FfTokens.inkOnGold,
            ),
            scaffoldBackgroundColor: FfTokens.dark.bg,
            canvasColor: FfTokens.dark.bg,
            cardColor: FfTokens.dark.surface,
            dialogTheme: DialogThemeData(
              backgroundColor: FfTokens.dark.surface,
            ),
            snackBarTheme: SnackBarThemeData(
              backgroundColor: FfTokens.nocturneEl.withValues(alpha: 0.72),
              contentTextStyle: const TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: FfTokens.nocturneTx,
              ),
              behavior: SnackBarBehavior.floating,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: FfTokens.nocturneLn2),
              ),
              actionTextColor: FfTokens.nocturneAc,
              closeIconColor: FfTokens.nocturneT2,
            ),
            useMaterial3: true,
            fontFamily: FfTokens.fontFamily,
            iconTheme: IconThemeData(
              size: FfIcons.size,
              color: FfTokens.dark.text,
            ),
            textTheme: ThemeData(brightness: Brightness.dark).textTheme.apply(
                  fontFamily: FfTokens.fontFamily,
                  bodyColor: FfTokens.dark.text,
                  displayColor: FfTokens.dark.text,
                ).copyWith(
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
            extensions: const <ThemeExtension<dynamic>>[FfTokens.dark],
            focusColor: FfTokens.dark.accent.withValues(alpha: 0.0),
            splashFactory: NoSplash.splashFactory,
            popupMenuTheme: const PopupMenuThemeData(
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
