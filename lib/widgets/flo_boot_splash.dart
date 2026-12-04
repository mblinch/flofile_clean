import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ff_tokens.dart';

/// Dark branded frame shown while the process, auth, or profile gate starts.
class FloBootSplash extends StatelessWidget {
  const FloBootSplash({super.key, this.message = 'Loading'});

  final String message;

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
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/images/flofile_logo.png',
                width: 96,
                height: 96,
                filterQuality: FilterQuality.high,
              ),
              const SizedBox(height: 18),
              Text(
                'FloFile',
                style: FfTokens.captionTitle.copyWith(
                  color: FfTokens.nocturneTx,
                  fontSize: 28,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 28),
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: FfTokens.nocturneAc,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                message,
                style: const TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: FfTokens.nocturneT2,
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
