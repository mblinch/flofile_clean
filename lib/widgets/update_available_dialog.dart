import 'package:flutter/material.dart';

import '../services/appcast_update_service.dart';
import '../utils/open_external_url.dart';
import 'app_styled_dialogs.dart';

Future<void> showUpdateAvailableDialog(
  BuildContext context, {
  required AppcastRelease release,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => UpdateAvailableDialog(release: release),
  );
}

class UpdateAvailableDialog extends StatelessWidget {
  const UpdateAvailableDialog({super.key, required this.release});

  final AppcastRelease release;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Update available', style: theme.textTheme.titleLarge),
      content: SizedBox(
        width: 420,
        child: Text(
          'FloFile ${release.label} is ready.\n\n'
          'Download the new build, quit this app, then replace the old '
          'install with the new one.',
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
        ),
      ),
      actions: [
        ElevatedGreyButton(
          label: 'Later',
          fontSize: 11,
          onPressed: () => Navigator.of(context).pop(),
        ),
        ElevatedGreyButton(
          label: 'Download',
          fontSize: 11,
          onPressed: () async {
            await openExternalUrl(release.downloadUrl);
            if (context.mounted) Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}

/// Startup / manual check helper.
class AppUpdateCoordinator {
  AppUpdateCoordinator._();

  static bool _startupChecked = false;

  /// Windows: check appcast once after UI is up. macOS uses Sparkle.
  static Future<void> checkOnStartup(BuildContext context) async {
    if (_startupChecked) return;
    if (!AppcastUpdateService.shouldUseDartChecker) return;
    _startupChecked = true;
    await checkNow(context, silentIfCurrent: true);
  }

  static Future<void> checkNow(
    BuildContext context, {
    bool silentIfCurrent = false,
  }) async {
    final release = await AppcastUpdateService.instance.checkForUpdate();
    if (!context.mounted) return;
    if (release != null) {
      await showUpdateAvailableDialog(context, release: release);
      return;
    }
    if (!silentIfCurrent && context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('You’re up to date'),
          content: const Text('No newer FloFile build was found.'),
          actions: [
            ElevatedGreyButton(
              label: 'OK',
              fontSize: 11,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      );
    }
  }
}
