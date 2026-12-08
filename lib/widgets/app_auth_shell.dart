import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/demo_mode_service.dart';
import 'photographer_profile_dialog.dart';
import 'sign_in_screen.dart';

/// Top-level auth gate: [StreamBuilder] on [FirebaseAuth.instance.authStateChanges].
///
/// Firebase Auth persists sessions between launches. When Firebase is not
/// initialized (e.g. unsupported platform), [child] is shown without sign-in.
class AppAuthShell extends StatefulWidget {
  const AppAuthShell({super.key, required this.child});

  final Widget child;

  @override
  State<AppAuthShell> createState() => _AppAuthShellState();
}

class _AppAuthShellState extends State<AppAuthShell> {
  @override
  Widget build(BuildContext context) {
    if (Firebase.apps.isEmpty) {
      return PhotographerProfileGate(child: widget.child);
    }

    final skipped = AuthService.instance.signInSkipped;

    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        // Prefer the stream, but fall back to the sync user so a brief
        // waiting/null frame cannot flash [SignInScreen] (which dismisses the
        // boot rocket and leaves a solid blank nocturne under the hub).
        final user = snapshot.data ?? AuthService.instance.currentUser;

        if (user == null &&
            !skipped &&
            snapshot.connectionState == ConnectionState.waiting) {
          // Transparent — FloLaunchRoot's rocket / nocturne stay visible.
          return const SizedBox.expand();
        }

        if (user == null && !skipped) {
          return SignInScreen(
            onSkipSignIn: () async {
              await AuthService.instance.skipSignIn();
              if (mounted) setState(() {});
            },
            onTryDemo: () async {
              await AuthService.instance.skipSignIn();
              await DemoModeService.instance.enable();
              if (mounted) setState(() {});
            },
          );
        }

        return PhotographerProfileGate(child: widget.child);
      },
    );
  }
}
