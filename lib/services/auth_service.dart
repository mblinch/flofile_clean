import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../config/google_sign_in_config.dart';
import 'app_defaults_firestore_service.dart';
import 'billing_service.dart';
import 'current_user_service.dart';
import 'device_license_service.dart';
import 'mac_auth_keychain.dart';
import 'preferences_service.dart';
import 'usage_analytics_service.dart';
import 'user_preferences_firestore_service.dart';

/// Firebase Authentication via Google Sign-In and Sign in with Apple.
///
/// Google supplies an ID token; [FirebaseAuth.signInWithCredential] stores the
/// user in Firebase. Apple goes through [FirebaseAuth.signInWithProvider]
/// (native sheet on iOS/macOS). Auth state persists across app restarts via
/// Firebase Auth.
class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  bool _initialized = false;
  bool _signInSkipped = false;

  /// True when the user chose "Skip sign in" — no Firebase session, no admin.
  bool get signInSkipped => _signInSkipped;

  /// True when Firebase has a signed-in user and sign-in was not skipped.
  bool get isSignedIn => !signInSkipped && currentUser != null;

  bool get isFirebaseReady => Firebase.apps.isNotEmpty;

  FirebaseAuth? get _auth =>
      isFirebaseReady ? FirebaseAuth.instance : null;

  User? get currentUser => _auth?.currentUser;

  bool get isGoogleSignInConfigured => googleOAuthClientId != null;

  Future<void> initialize() async {
    if (!isFirebaseReady || _initialized) return;
    _initialized = true;

    CurrentUserService.setProvider(() {
      final user = _auth?.currentUser;
      if (user == null) return null;
      final name = user.displayName?.trim();
      if (name != null && name.isNotEmpty) return name;
      return user.email;
    });

    final clientId = googleOAuthClientId;
    if (clientId != null) {
      await GoogleSignIn.instance.initialize(clientId: clientId);
      // On macOS, Firebase Auth persists the signed-in user. Google Sign-In's
      // keychain restore only triggers an extra macOS login-keychain prompt.
      if (defaultTargetPlatform != TargetPlatform.macOS) {
        try {
          await GoogleSignIn.instance.attemptLightweightAuthentication();
        } catch (e) {
          debugPrint('[Auth] lightweight Google restore: $e');
        }
      }
    } else {
      print(
        '[Auth] Google Sign-In: set GOOGLE_OAUTH_CLIENT_ID or '
        'lib/config/google_sign_in_config.dart — see docs/FIREBASE_AUTH_SETUP.md',
      );
    }

    _auth?.authStateChanges().listen(_onUserChanged);
    await _onUserChanged(_auth?.currentUser);
    // Always load published app defaults (verbs, caption styles, wire IPTC).
    // Signed-in users also get this via _onUserChanged; skip-sign-in / unsigned
    // sessions only hit this path (and skipSignIn below).
    if (_auth?.currentUser == null) {
      await ensureAppDefaultsLoaded();
    }
  }

  /// Fetches Firebase `appDefaults/current` and seeds local prefs when empty.
  /// Safe for skip-sign-in and signed-in users (seeds are no-ops if already set).
  Future<void> ensureAppDefaultsLoaded() async {
    try {
      final prefs = await PreferencesService.getInstance();
      await prefs.ensureAppDefaultsHydrated();
      final photographer = (await prefs.getPhotographerName()).trim();
      CurrentUserService.setPhotographerNameOverride(
        photographer.isEmpty ? null : photographer,
      );
    } catch (e, st) {
      print('[Auth] Failed to load app defaults: $e');
      print(st);
    }
  }

  /// Account whose sign-in sync already ran (or is running) this launch.
  /// The auth stream re-emits the current user right after we call
  /// [_onUserChanged] directly, which used to run the whole sync twice.
  String? _syncedUid;

  Future<void> _onUserChanged(User? user) async {
    if (user == null) {
      _syncedUid = null;
      return;
    }
    if (_signInSkipped) return;
    if (_syncedUid == user.uid) return;
    _syncedUid = user.uid;
    unawaited(UsageAnalyticsService.instance.start(user));
    try {
      final prefs = await PreferencesService.getInstance();
      await prefs.setSyncAccountId(user.uid);
      // Warm the appDefaults cache; first-sign-in baseline + empty-gap seeding
      // happen inside syncOnSignIn so personal cloud prefs always win over
      // later admin default changes.
      await AppDefaultsFirestoreService.fetchAndCacheAppDefaults();
      final syncResult = await UserPreferencesFirestoreService.syncOnSignIn(prefs);
      if (syncResult.action == UserPreferencesSyncAction.downloaded) {
        debugPrint('[Auth] ${syncResult.message}');
      } else if (syncResult.action == UserPreferencesSyncAction.uploaded) {
        debugPrint('[Auth] ${syncResult.message}');
      } else if (syncResult.action == UserPreferencesSyncAction.failed) {
        debugPrint('[Auth] Cloud settings sync failed: ${syncResult.error}');
      }
      final photographer = (await prefs.getPhotographerName()).trim();
      CurrentUserService.setPhotographerNameOverride(
        photographer.isEmpty ? null : photographer,
      );
      await BillingService.instance.startListening();
      final deviceResult =
          await DeviceLicenseService.instance.registerThisDevice();
      if (deviceResult.isRejected) {
        debugPrint('[Auth] Device seat limit: ${deviceResult.message}');
      }
    } catch (e, st) {
      print('[Auth] Failed to persist sync account id: $e');
      print(st);
    }
  }

  Future<void> skipSignIn() async {
    _signInSkipped = true;
    await _clearAuthSession();
    await ensureAppDefaultsLoaded();
  }

  Future<UserCredential> signInWithGoogle() async {
    try {
      return await _signInWithGoogleOnce();
    } catch (e) {
      if (!_looksLikeKeychainError(e)) rethrow;
      // Stale Keychain leftovers from older builds — clear and retry once so
      // users never have to open Keychain Access.
      debugPrint('[Auth] Keychain error on sign-in; clearing stale items: $e');
      await MacAuthKeychain.clearStaleAuthItems();
      try {
        if (isGoogleSignInConfigured) {
          await GoogleSignIn.instance.signOut();
        }
      } catch (_) {}
      try {
        await _auth?.signOut();
      } catch (_) {}
      return await _signInWithGoogleOnce();
    }
  }

  Future<UserCredential> _signInWithGoogleOnce() async {
    final auth = _auth;
    if (auth == null) {
      throw StateError('Firebase is not initialized');
    }
    if (!isGoogleSignInConfigured) {
      throw StateError(
        'Google Sign-In is not configured. Add your OAuth CLIENT_ID — '
        'see docs/FIREBASE_AUTH_SETUP.md',
      );
    }
    if (!GoogleSignIn.instance.supportsAuthenticate()) {
      throw StateError('Google Sign-In is not supported on this platform');
    }

    final account = await GoogleSignIn.instance.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw StateError('Google Sign-In did not return an ID token');
    }

    final credential = GoogleAuthProvider.credential(idToken: idToken);
    final result = await auth.signInWithCredential(credential);
    _signInSkipped = false;
    await _onUserChanged(result.user);
    return result;
  }

  /// Sign in with Apple uses the native system sheet, so it is only offered on
  /// Apple platforms. Android/Windows would need the web flow (Services ID).
  ///
  /// Off on macOS for now: the Developer ID build has no provisioning profile
  /// with the Sign in with Apple capability, so the entitlement can't ship.
  /// Add macOS back here (and the entitlement) once that profile exists.
  bool get isAppleSignInAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// True when the signed-in Firebase user has an Apple identity attached.
  bool get currentUserUsesApple =>
      currentUser?.providerData.any((p) => p.providerId == 'apple.com') ??
      false;

  static AppleAuthProvider _appleProvider() => AppleAuthProvider()
    ..addScope('email')
    ..addScope('name');

  Future<UserCredential> signInWithApple() async {
    final auth = _auth;
    if (auth == null) {
      throw StateError('Firebase is not initialized');
    }
    if (!isAppleSignInAvailable) {
      throw StateError('Sign in with Apple is not supported on this platform');
    }
    final result = await auth.signInWithProvider(_appleProvider());
    _signInSkipped = false;
    await _onUserChanged(result.user);
    return result;
  }

  /// Apple requires apps to revoke the user's Sign in with Apple token when
  /// the account is deleted. Revoking needs a fresh authorization code, so
  /// this shows the Apple sheet once more. No-op for non-Apple accounts.
  ///
  /// Throws if the user cancels or the re-auth fails — callers should abort
  /// the deletion in that case.
  Future<void> revokeAppleSignInForDeletion() async {
    final auth = _auth;
    final user = currentUser;
    if (auth == null || user == null || !currentUserUsesApple) return;
    if (!isAppleSignInAvailable) return;
    final result = await user.reauthenticateWithProvider(_appleProvider());
    final code = result.additionalUserInfo?.authorizationCode;
    if (code == null || code.isEmpty) {
      debugPrint('[Auth] Apple re-auth returned no authorization code');
      return;
    }
    await auth.revokeTokenWithAuthorizationCode(code);
  }

  /// True when [error] just means the user dismissed a sign-in sheet.
  static bool isUserCanceled(Object error) {
    if (error is GoogleSignInException) {
      return error.code == GoogleSignInExceptionCode.canceled;
    }
    final String code;
    if (error is FirebaseAuthException) {
      code = error.code;
    } else if (error is FirebaseException) {
      code = error.code;
    } else {
      return false;
    }
    return code == 'canceled' ||
        code == 'cancelled' ||
        code == 'web-context-canceled';
  }

  static bool _looksLikeKeychainError(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('keychain') ||
        text.contains('secitem') ||
        text.contains('errsec');
  }

  Future<void> signOut() async {
    try {
      await UsageAnalyticsService.instance.stop();
    } catch (_) {}
    _signInSkipped = false;
    await _clearAuthSession();
  }

  Future<void> _clearAuthSession() async {
    try {
      await BillingService.instance.stopListening();
    } catch (e) {
      debugPrint('[Auth] stop billing listen: $e');
    }
    try {
      if (isGoogleSignInConfigured) {
        await GoogleSignIn.instance.signOut();
      }
    } catch (e) {
      debugPrint('[Auth] Google signOut: $e');
    }
    await _auth?.signOut();
    try {
      final prefs = await PreferencesService.getInstance();
      await prefs.setSyncAccountId('');
    } catch (e) {
      debugPrint('[Auth] clear sync account id: $e');
    }
  }
}
