/// Subscription / licence status mirrored from Paddle → Firestore.
enum BillingStatus {
  none,
  trialing,
  active,
  pastDue,
  paused,
  canceled,
  unknown;

  static BillingStatus fromWire(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case '':
      case 'none':
        return BillingStatus.none;
      case 'trialing':
        return BillingStatus.trialing;
      case 'active':
        return BillingStatus.active;
      case 'past_due':
      case 'pastdue':
        return BillingStatus.pastDue;
      case 'paused':
        return BillingStatus.paused;
      case 'canceled':
      case 'cancelled':
        return BillingStatus.canceled;
      default:
        return BillingStatus.unknown;
    }
  }

  String get wireValue {
    switch (this) {
      case BillingStatus.none:
        return 'none';
      case BillingStatus.trialing:
        return 'trialing';
      case BillingStatus.active:
        return 'active';
      case BillingStatus.pastDue:
        return 'past_due';
      case BillingStatus.paused:
        return 'paused';
      case BillingStatus.canceled:
        return 'canceled';
      case BillingStatus.unknown:
        return 'unknown';
    }
  }

  /// Access while paid period is still good (includes past_due grace).
  bool get grantsAccess {
    switch (this) {
      case BillingStatus.trialing:
      case BillingStatus.active:
      case BillingStatus.pastDue:
        return true;
      case BillingStatus.none:
      case BillingStatus.paused:
      case BillingStatus.canceled:
      case BillingStatus.unknown:
        return false;
    }
  }

  String get label {
    switch (this) {
      case BillingStatus.none:
        return 'No subscription';
      case BillingStatus.trialing:
        return 'Trial';
      case BillingStatus.active:
        return 'Active';
      case BillingStatus.pastDue:
        return 'Past due';
      case BillingStatus.paused:
        return 'Paused';
      case BillingStatus.canceled:
        return 'Canceled';
      case BillingStatus.unknown:
        return 'Unknown';
    }
  }
}

enum DevicePlatformKind {
  desktop,
  ios,
  android;

  static DevicePlatformKind fromPlatform(String platform) {
    switch (platform.trim().toLowerCase()) {
      case 'ios':
        return DevicePlatformKind.ios;
      case 'android':
        return DevicePlatformKind.android;
      case 'macos':
      case 'windows':
      case 'linux':
      case 'desktop':
      default:
        return DevicePlatformKind.desktop;
    }
  }
}

class BillingSnapshot {
  const BillingSnapshot({
    required this.status,
    this.planId,
    this.priceId,
    this.subscriptionId,
    this.customerId,
    this.currentPeriodEnd,
    this.cancelAtPeriodEnd = false,
    this.updatedAtMs,
  });

  final BillingStatus status;
  final String? planId;
  final String? priceId;
  final String? subscriptionId;
  final String? customerId;
  final DateTime? currentPeriodEnd;
  final bool cancelAtPeriodEnd;
  final int? updatedAtMs;

  static const empty = BillingSnapshot(status: BillingStatus.none);

  factory BillingSnapshot.fromMap(Map<String, dynamic>? data) {
    if (data == null) return empty;
    DateTime? periodEnd;
    final rawEnd = data['currentPeriodEnd'];
    if (rawEnd is int) {
      periodEnd = DateTime.fromMillisecondsSinceEpoch(rawEnd);
    } else if (rawEnd is num) {
      periodEnd = DateTime.fromMillisecondsSinceEpoch(rawEnd.toInt());
    }
    return BillingSnapshot(
      status: BillingStatus.fromWire(data['status']?.toString()),
      planId: data['planId']?.toString(),
      priceId: data['priceId']?.toString(),
      subscriptionId: data['subscriptionId']?.toString(),
      customerId: data['customerId']?.toString(),
      currentPeriodEnd: periodEnd,
      cancelAtPeriodEnd: data['cancelAtPeriodEnd'] == true,
      updatedAtMs: (data['updatedAtMs'] as num?)?.toInt(),
    );
  }

  bool get hasPaidAccess => status.grantsAccess;
}

class LicensedDevice {
  const LicensedDevice({
    required this.id,
    required this.platform,
    required this.name,
    required this.active,
    this.lastSeenAt,
    this.createdAt,
    this.isThisDevice = false,
  });

  final String id;
  final String platform;
  final String name;
  final bool active;
  final DateTime? lastSeenAt;
  final DateTime? createdAt;
  final bool isThisDevice;

  DevicePlatformKind get kind => DevicePlatformKind.fromPlatform(platform);

  factory LicensedDevice.fromMap(
    String id,
    Map<String, dynamic> data, {
    required String thisDeviceId,
  }) {
    DateTime? parseMs(Object? raw) {
      if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
      if (raw is num) return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
      return null;
    }

    return LicensedDevice(
      id: id,
      platform: data['platform']?.toString() ?? 'desktop',
      name: data['name']?.toString() ?? 'Device',
      active: data['active'] != false,
      lastSeenAt: parseMs(data['lastSeenAtMs']),
      createdAt: parseMs(data['createdAtMs']),
      isThisDevice: id == thisDeviceId,
    );
  }
}
