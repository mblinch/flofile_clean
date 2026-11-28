import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../config/billing_config.dart';
import 'admin_service.dart';
import 'auth_service.dart';
import 'billing_models.dart';

/// Reads `users/{uid}/billing/current` written by the Paddle webhook.
class BillingService extends ChangeNotifier {
  BillingService._();
  static final BillingService instance = BillingService._();

  static const billingDocPath = 'users/{uid}/billing/current';

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  String? _listeningUid;
  BillingSnapshot _snapshot = BillingSnapshot.empty;
  bool _loaded = false;

  BillingSnapshot get snapshot => _snapshot;
  bool get loaded => _loaded;

  static bool get isAvailable => Firebase.apps.isNotEmpty;

  /// Paid access for feature gates. Admins and beta (enforcement off) always pass.
  Future<bool> hasPaidAccess() async {
    if (!kBillingEnforcement) return true;
    if (await AdminService.isCurrentUserAdmin()) return true;
    if (!AuthService.instance.isSignedIn) return false;
    return _snapshot.hasPaidAccess;
  }

  bool hasPaidAccessSync({required bool isAdmin}) {
    if (!kBillingEnforcement) return true;
    if (isAdmin) return true;
    if (!AuthService.instance.isSignedIn) return false;
    return _snapshot.hasPaidAccess;
  }

  Future<void> startListening() async {
    if (!isAvailable) {
      _snapshot = BillingSnapshot.empty;
      _loaded = true;
      notifyListeners();
      return;
    }

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty || AuthService.instance.signInSkipped) {
      await stopListening();
      _snapshot = BillingSnapshot.empty;
      _loaded = true;
      notifyListeners();
      return;
    }

    if (_listeningUid == uid && _sub != null) return;

    await stopListening();
    _listeningUid = uid;
    final ref = FirebaseFirestore.instance.doc(
      billingDocPath.replaceFirst('{uid}', uid),
    );

    _sub = ref.snapshots().listen(
      (snap) {
        _snapshot = BillingSnapshot.fromMap(snap.data());
        _loaded = true;
        notifyListeners();
      },
      onError: (e) {
        debugPrint('[Billing] listen failed: $e');
        _loaded = true;
        notifyListeners();
      },
    );
  }

  Future<void> stopListening() async {
    await _sub?.cancel();
    _sub = null;
    _listeningUid = null;
  }

  /// Checkout URL with Firebase uid in query (website Paddle.js reads it).
  String checkoutUrl({bool yearly = false}) {
    final uri = Uri.parse(kBillingCheckoutBaseUrl);
    final params = Map<String, String>.from(uri.queryParameters);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null && uid.isNotEmpty) {
      params['uid'] = uid;
    }
    final email = FirebaseAuth.instance.currentUser?.email;
    if (email != null && email.isNotEmpty) {
      params['email'] = email;
    }
    params['interval'] = yearly ? 'year' : 'month';
    if (kPaddleSandbox) params['sandbox'] = '1';
    return uri.replace(queryParameters: params).toString();
  }

  String get manageSubscriptionUrl => kBillingManageUrl;
}
