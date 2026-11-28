import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/billing_models.dart';

void main() {
  test('BillingStatus grantsAccess for active-like states', () {
    expect(BillingStatus.active.grantsAccess, isTrue);
    expect(BillingStatus.trialing.grantsAccess, isTrue);
    expect(BillingStatus.pastDue.grantsAccess, isTrue);
    expect(BillingStatus.canceled.grantsAccess, isFalse);
    expect(BillingStatus.none.grantsAccess, isFalse);
    expect(BillingStatus.paused.grantsAccess, isFalse);
  });

  test('BillingSnapshot.fromMap parses wire fields', () {
    final snap = BillingSnapshot.fromMap({
      'status': 'past_due',
      'priceId': 'pri_123',
      'subscriptionId': 'sub_9',
      'cancelAtPeriodEnd': true,
      'currentPeriodEnd': 1700000000000,
    });
    expect(snap.status, BillingStatus.pastDue);
    expect(snap.hasPaidAccess, isTrue);
    expect(snap.priceId, 'pri_123');
    expect(snap.subscriptionId, 'sub_9');
    expect(snap.cancelAtPeriodEnd, isTrue);
    expect(snap.currentPeriodEnd?.millisecondsSinceEpoch, 1700000000000);
  });

  test('DevicePlatformKind groups desktop platforms', () {
    expect(DevicePlatformKind.fromPlatform('macos'), DevicePlatformKind.desktop);
    expect(
      DevicePlatformKind.fromPlatform('windows'),
      DevicePlatformKind.desktop,
    );
    expect(DevicePlatformKind.fromPlatform('ios'), DevicePlatformKind.ios);
    expect(
      DevicePlatformKind.fromPlatform('android'),
      DevicePlatformKind.android,
    );
  });
}
