import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/caption_v2/widgets/shortcuts_menu.dart';
import '../widgets/bug_report_dialog.dart';

/// Routes macOS Main Menu actions into Flutter.
///
/// [CaptionV2Screen] registers session handlers while mounted. Global actions
/// (shortcuts dialog, bug report, window size) work without a session.
class MacMenuBridge {
  MacMenuBridge._();

  static const _channel = MethodChannel('caption_writer/menu');

  static GlobalKey<NavigatorState>? navigatorKey;

  static VoidCallback? onNewSession;
  static VoidCallback? onOpenFolder;
  static VoidCallback? onCloseSession;
  static VoidCallback? onSaveNext;
  static VoidCallback? onSavePrevious;
  static VoidCallback? onSaveBurst;
  static VoidCallback? onTransmit;
  static VoidCallback? onRevealInFinder;
  static VoidCallback? onPastePreviousCaption;
  static VoidCallback? onFocusFirebar;
  static VoidCallback? onEditIptc;
  static VoidCallback? onSelectAll;
  static bool Function()? ftpModeEnabled;

  static bool _installed = false;

  static void install(GlobalKey<NavigatorState> key) {
    navigatorKey = key;
    if (_installed || kIsWeb || !Platform.isMacOS) return;
    _installed = true;
    _channel.setMethodCallHandler(_handle);
  }

  static void clearSessionHandlers() {
    onNewSession = null;
    onOpenFolder = null;
    onCloseSession = null;
    onSaveNext = null;
    onSavePrevious = null;
    onSaveBurst = null;
    onTransmit = null;
    onRevealInFinder = null;
    onPastePreviousCaption = null;
    onFocusFirebar = null;
    onEditIptc = null;
    onSelectAll = null;
    ftpModeEnabled = null;
  }

  static Future<void> _handle(MethodCall call) async {
    switch (call.method) {
      case 'newSession':
        onNewSession?.call();
      case 'openFolder':
        onOpenFolder?.call();
      case 'closeSession':
        onCloseSession?.call();
      case 'saveNext':
        onSaveNext?.call();
      case 'savePrevious':
        onSavePrevious?.call();
      case 'saveBurst':
        onSaveBurst?.call();
      case 'transmit':
        onTransmit?.call();
      case 'revealInFinder':
        onRevealInFinder?.call();
      case 'pastePreviousCaption':
        onPastePreviousCaption?.call();
      case 'focusFirebar':
        onFocusFirebar?.call();
      case 'editIptc':
        onEditIptc?.call();
      case 'selectAll':
        onSelectAll?.call();
      case 'keyboardShortcuts':
        await _showShortcuts();
      case 'reportProblem':
        await _showBugReport();
      case 'setWindowSize':
        await _setWindowSize(call.arguments);
      default:
        break;
    }
  }

  static Future<void> _showShortcuts() async {
    final ctx = navigatorKey?.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final ftp = ftpModeEnabled?.call() ?? false;
    await showCaptionV2ShortcutsDialog(ctx, ftpMode: ftp);
  }

  static Future<void> _showBugReport() async {
    final ctx = navigatorKey?.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showBugReportDialog(ctx, screen: 'mac_menu');
  }

  static Future<void> _setWindowSize(Object? arguments) async {
    if (arguments is! Map) return;
    final width = int.tryParse(arguments['width']?.toString() ?? '');
    final height = int.tryParse(arguments['height']?.toString() ?? '');
    if (width == null || height == null) return;
    try {
      await const MethodChannel('window_control').invokeMethod<void>(
        'setContentSize',
        {'width': width, 'height': height},
      );
    } catch (_) {}
  }
}
