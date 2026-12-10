import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../config/billing_config.dart';
import '../services/admin_service.dart';
import '../services/auth_service.dart';
import '../services/billing_models.dart';
import '../services/billing_service.dart';
import '../services/device_license_service.dart';
import '../theme/ff_tokens.dart';
import '../utils/account_initials.dart';
import '../utils/open_external_url.dart';
import 'preferences_shared.dart';

/// Subscription status, seats, manage/cancel links, and delete account.
class AccountBillingPanel extends StatefulWidget {
  const AccountBillingPanel({super.key, this.onSignedOut});

  final VoidCallback? onSignedOut;

  @override
  State<AccountBillingPanel> createState() => _AccountBillingPanelState();
}

class _AccountBillingPanelState extends State<AccountBillingPanel> {
  /// App Store Guideline 3.1.1: the iOS app must not show, link to or mention
  /// purchasing outside the App Store (Paddle checkout / paddle.net).
  static bool get _hideExternalBilling =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  List<LicensedDevice> _devices = const [];
  bool _loadingDevices = true;
  bool _busy = false;
  String? _deviceMessage;
  String? _dangerMessage;

  FfTokens get _t => Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;

  @override
  void initState() {
    super.initState();
    BillingService.instance.addListener(_onBilling);
    _refreshDevices();
  }

  @override
  void dispose() {
    BillingService.instance.removeListener(_onBilling);
    super.dispose();
  }

  void _onBilling() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshDevices() async {
    setState(() => _loadingDevices = true);
    try {
      final devices = await DeviceLicenseService.instance.listDevices();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _loadingDevices = false;
      });
    } catch (e) {
      // Firestore can reject the read (e.g. permission-denied while the auth
      // token is refreshing). Keep the panel usable instead of spinning forever.
      debugPrint('[AccountBilling] listDevices failed: $e');
      if (!mounted) return;
      setState(() {
        _loadingDevices = false;
        _deviceMessage = 'Could not load your devices. Try again shortly.';
      });
    }
  }

  Future<void> _subscribe({required bool yearly}) async {
    final url = BillingService.instance.checkoutUrl(yearly: yearly);
    await openExternalUrl(url);
  }

  Future<void> _manage() async {
    await openExternalUrl(BillingService.instance.manageSubscriptionUrl);
  }

  Future<void> _deactivate(LicensedDevice device) async {
    setState(() => _busy = true);
    final ok = await DeviceLicenseService.instance.deactivateDevice(device.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _deviceMessage =
          ok ? 'Deactivated ${device.name}.' : 'Could not deactivate device.';
      _dangerMessage = null;
    });
    await _refreshDevices();
    if (ok && !device.isThisDevice) {
      await DeviceLicenseService.instance.registerThisDevice();
      await _refreshDevices();
    }
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete account?'),
        content: Text(
          _hideExternalBilling
              ? 'This permanently deletes your FloFile account, synced '
                  'settings and device list. Photos on this device are not '
                  'deleted.'
              : 'This permanently deletes your FloFile account, synced '
                  'settings, and device list. Photos on this computer are not '
                  'deleted.\n\n'
                  'Cancel your Paddle subscription separately at paddle.net '
                  'if you still have one, or you may be charged at renewal.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep account'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _dangerMessage = null;
    });
    try {
      // Apple accounts: revoke the Sign in with Apple token first (App Store
      // requirement). Shows the Apple sheet once; cancelling aborts deletion.
      try {
        await AuthService.instance.revokeAppleSignInForDeletion();
      } catch (e) {
        debugPrint('[AccountBilling] Apple revoke: $e');
        if (!mounted) return;
        setState(() {
          _busy = false;
          _dangerMessage = AuthService.isUserCanceled(e)
              ? null
              : 'Could not confirm your Apple ID, so the account was not '
                  'deleted. Please try again.';
        });
        return;
      }
      final callable =
          FirebaseFunctions.instance.httpsCallable('deleteMyAccount');
      await callable.call();
      await BillingService.instance.stopListening();
      await AuthService.instance.signOut();
      if (!mounted) return;
      widget.onSignedOut?.call();
      Navigator.maybePop(context);
    } on FirebaseFunctionsException catch (e) {
      debugPrint('[AccountBilling] delete: ${e.code} ${e.message}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _dangerMessage = e.message ?? 'Could not delete account (${e.code}).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _dangerMessage = 'Could not delete account: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = BillingService.instance.snapshot;
    final isAdmin = AdminService.isCurrentUserAdminSync();
    const enforcement = kBillingEnforcement;
    final access = BillingService.instance.hasPaidAccessSync(isAdmin: isAdmin);
    final signedIn = AuthService.instance.isSignedIn;
    final email = AuthService.instance.currentUser?.email?.trim() ?? '';

    final signedInSection = PreferencesSection(
      label: 'Signed in',
      child: PreferencesCard(
        child: !AuthService.instance.isFirebaseReady
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Sign-in is not available on this build.',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    color: _t.textSecondary,
                  ),
                ),
              )
            : signedIn
                ? _buildSignedInCard(email: email, isAdmin: isAdmin)
                : _buildSignedOutCard(),
      ),
    );
    final subscriptionSection = _hideExternalBilling
        ? null
        : PreferencesSection(
            label: 'Subscription',
            child: PreferencesCard(
              child: Column(
                children: [
                  PreferencesRow(
                    icon: PhosphorIconsRegular.sealCheck,
                    title: snap.status.label,
                    description: _subscriptionDescription(
                      snap: snap,
                      enforcement: enforcement,
                      access: access,
                    ),
                    trailing: PreferencesTextLink(
                      label: 'Manage / cancel',
                      icon: PhosphorIconsRegular.arrowSquareOut,
                      enabled: snap.status != BillingStatus.none,
                      onPressed: snap.status != BillingStatus.none && !_busy
                          ? _manage
                          : null,
                    ),
                    isActive: access,
                  ),
                  if (!access) _buildPlanChooser(),
                  if (!enforcement) _buildBillingBetaNote(),
                ],
              ),
            ),
          );
    final management = <Widget>[
      PreferencesSection(
        label: 'Devices',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PreferencesCard(
              child: Column(
                children: [
                  _buildSeatMeters(),
                  const Divider(height: 1, color: Color(0x12E8EEF4)),
                  ..._buildDeviceRows(),
                ],
              ),
            ),
            if (_deviceMessage != null) ...[
              const SizedBox(height: 8),
              _buildInlineMessage(_deviceMessage!),
            ],
          ],
        ),
      ),
      const SizedBox(height: 26),
      PreferencesSection(
        label: 'Danger zone',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PreferencesRowsCard(
              borderColor: const Color(0x2EF07167),
              rows: [
                PreferencesRow(
                  icon: PhosphorIconsRegular.trash,
                  title: 'Delete account',
                  description: _hideExternalBilling
                      ? 'Permanently deletes your account, synced settings and devices.'
                      : 'Permanently deletes your account, synced settings and devices. Cancel any Paddle subscription separately.',
                  trailing: PreferencesButton(
                    label: 'Delete account…',
                    danger: true,
                    onPressed: _busy ? null : _deleteAccount,
                  ),
                  iconColor: FfTokens.danger,
                  iconBackgroundColor: FfTokens.dangerBg,
                ),
              ],
            ),
            if (_dangerMessage != null) ...[
              const SizedBox(height: 8),
              _buildInlineMessage(_dangerMessage!),
            ],
          ],
        ),
      ),
    ];

    // Sign-in and subscription share a row when there is room, so the page
    // fits without scrolling.
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (wide && subscriptionSection != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: signedInSection),
                  const SizedBox(width: 24),
                  Expanded(child: subscriptionSection),
                ],
              )
            else ...[
              signedInSection,
              if (subscriptionSection != null) ...[
                const SizedBox(height: 26),
                subscriptionSection,
              ],
            ],
            const SizedBox(height: 26),
            ...management,
          ],
        );
      },
    );
  }

  Widget _buildSignedInCard({required String email, required bool isAdmin}) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: FfTokens.nocturneAccentSoft,
              shape: BoxShape.circle,
              border: Border.all(color: _t.accent),
            ),
            alignment: Alignment.center,
            child: Text(
              _initialsFor(email),
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: _t.text,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        email.isEmpty ? 'Signed in' : email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _t.text,
                        ),
                      ),
                    ),
                    if (isAdmin) ...[
                      const SizedBox(width: 6),
                      PreferencesBadge.gold('Admin'),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'Settings, verbs and rosters sync to this account.',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    color: _t.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PreferencesButton(
            label: 'Sign out',
            icon: PhosphorIconsRegular.signOut,
            outline: true,
            onPressed: () async {
              await AuthService.instance.signOut();
              if (!context.mounted) return;
              widget.onSignedOut?.call();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSignedOutCard() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: FfTokens.nocturneEl,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x14E8EEF4)),
            ),
            child: Center(
              child: PhosphorIcon(
                PhosphorIconsRegular.userCircle,
                size: 20,
                color: _t.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Not signed in',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _t.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Sign in to sync settings, manage your subscription, and register this device.',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    color: _t.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (AuthService.instance.isAppleSignInAvailable) ...[
            PreferencesButton(
              label: 'Sign in with Apple',
              onPressed: () async {
                try {
                  await AuthService.instance.signInWithApple();
                } catch (_) {}
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(width: 8),
          ],
          PreferencesButton(
            label: 'Sign in with Google',
            onPressed: () async {
              try {
                await AuthService.instance.signInWithGoogle();
              } catch (_) {}
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPlanChooser() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: _buildPlanCard(
              title: 'Monthly',
              description: 'Billed every month. Cancel any time.',
              buttonLabel: 'Subscribe monthly',
              onPressed: _busy ? null : () => _subscribe(yearly: false),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildPlanCard(
              title: 'Yearly',
              description: 'Billed once a year.',
              buttonLabel: 'Subscribe yearly',
              onPressed: _busy ? null : () => _subscribe(yearly: true),
              highlighted: true,
              badge: PreferencesBadge.accent('Best value'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard({
    required String title,
    required String description,
    required String buttonLabel,
    required VoidCallback? onPressed,
    bool highlighted = false,
    Widget? badge,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: FfTokens.nocturneEl,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color:
              highlighted ? const Color(0xB34A7A96) : const Color(0x14E8EEF4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _t.text,
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 8),
                badge,
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              color: _t.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          // TODO(mark): Pull live plan pricing from Paddle once products are finalized.
          SizedBox(
            width: double.infinity,
            child: PreferencesButton(
              label: buttonLabel,
              primary: highlighted,
              height: 34,
              expand: true,
              onPressed: onPressed,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBillingBetaNote() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x12E8EEF4))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              color: FfTokens.gold,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: FfTokens.gold.withValues(alpha: 0.15),
                  blurRadius: 0,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  color: _t.textSecondary,
                ),
                children: [
                  TextSpan(
                    text: 'Beta.',
                    style: TextStyle(
                      color: FfTokens.nocturneTx,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    text:
                        ' Billing checks are off until Paddle goes live, so everything is unlocked for now.',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeatMeters() {
    final active = _devices.where((d) => d.active);
    final desktopUsed =
        active.where((d) => d.kind == DevicePlatformKind.desktop).length;
    final iosUsed =
        active.where((d) => d.kind == DevicePlatformKind.ios).length;
    final androidUsed =
        active.where((d) => d.kind == DevicePlatformKind.android).length;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: _buildSeatTile(
              icon: PhosphorIconsRegular.desktop,
              label: 'Computers',
              used: desktopUsed,
              max: kMaxDesktopDevices,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildSeatTile(
              icon: PhosphorIconsRegular.deviceMobile,
              label: 'iOS',
              used: iosUsed,
              max: kMaxIosDevices,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildSeatTile(
              icon: PhosphorIconsRegular.androidLogo,
              label: 'Android',
              used: androidUsed,
              max: kMaxAndroidDevices,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeatTile({
    required IconData icon,
    required String label,
    required int used,
    required int max,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: FfTokens.nocturneEl,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PhosphorIcon(icon, size: 15, color: _t.textSecondary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _t.text,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _t.textSecondary,
                  ),
                  children: [
                    TextSpan(
                      text: '$used',
                      style: TextStyle(color: _t.text),
                    ),
                    TextSpan(text: ' / $max'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < max; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: i < used ? _t.accent : FfTokens.nocturneHv,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildDeviceRows() {
    if (_loadingDevices) {
      return const [_DevicePlaceholderRow(), _DevicePlaceholderRow()];
    }
    if (_devices.isEmpty) {
      return const [
        PreferencesRow(
          icon: PhosphorIconsRegular.devices,
          title: 'No devices registered yet.',
          description: '',
          minHeight: 56,
        ),
      ];
    }
    return _devices
        .map(
          (d) => PreferencesRow(
            icon: _platformIcon(d.kind),
            title: d.name,
            titleSuffix: d.isThisDevice
                ? PreferencesBadge.accent(_thisDeviceTag())
                : null,
            description: _deviceDescription(d),
            trailing: d.active && !d.isThisDevice
                ? PreferencesButton(
                    label: 'Deactivate',
                    outline: true,
                    onPressed: _busy ? null : () => _deactivate(d),
                  )
                : null,
            iconColor: d.isThisDevice ? FfTokens.accentHover : _t.textSecondary,
            opacity: d.active ? 1 : 0.5,
            minHeight: 56,
          ),
        )
        .toList();
  }

  Widget _buildInlineMessage(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11.5,
          color: _t.textSecondary,
        ),
      ),
    );
  }

  String _subscriptionDescription({
    required BillingSnapshot snap,
    required bool enforcement,
    required bool access,
  }) {
    final parts = <String>[
      enforcement
          ? (access
              ? 'Paid features unlocked on this account.'
              : 'Subscribe to unlock FloFile Captions on this account.')
          : 'Paid features unlocked on this account.',
    ];
    if (snap.cancelAtPeriodEnd) {
      parts.add(
        'Cancels at period end'
        '${snap.currentPeriodEnd != null ? ' (${_fmt(snap.currentPeriodEnd!)})' : ''}.',
      );
    }
    return parts.join(' ');
  }

  String _initialsFor(String email) => accountInitials(
        displayName: AuthService.instance.currentUser?.displayName,
        email: email,
        fallback: 'FF',
      );

  IconData _platformIcon(DevicePlatformKind kind) {
    switch (kind) {
      case DevicePlatformKind.ios:
        return PhosphorIconsRegular.deviceMobile;
      case DevicePlatformKind.android:
        return PhosphorIconsRegular.androidLogo;
      case DevicePlatformKind.desktop:
        return PhosphorIconsRegular.desktop;
    }
  }

  String _thisDeviceTag() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
        return 'This Mac';
      default:
        return 'This device';
    }
  }

  String _deviceDescription(LicensedDevice device) {
    final platform = _platformLabel(device.platform);
    if (!device.active) return '$platform · deactivated';
    if (device.isThisDevice) return '$platform · active now';
    final seen = device.lastSeenAt;
    if (seen == null) return platform;
    return '$platform · last active ${_relativeTime(seen)}';
  }

  String _platformLabel(String platform) {
    switch (platform.trim().toLowerCase()) {
      case 'macos':
        return 'macOS';
      case 'windows':
        return 'Windows';
      case 'linux':
        return 'Linux';
      case 'ios':
        return 'iOS';
      case 'android':
        return 'Android';
      default:
        return 'Desktop';
    }
  }

  String _relativeTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) {
      final m = diff.inMinutes;
      return '$m minute${m == 1 ? '' : 's'} ago';
    }
    if (diff.inDays < 1) {
      final h = diff.inHours;
      return '$h hour${h == 1 ? '' : 's'} ago';
    }
    if (diff.inDays < 30) {
      final d = diff.inDays;
      return '$d day${d == 1 ? '' : 's'} ago';
    }
    final months = (diff.inDays / 30).floor();
    if (months < 12) return '$months month${months == 1 ? '' : 's'} ago';
    final years = (diff.inDays / 365).floor();
    return '$years year${years == 1 ? '' : 's'} ago';
  }

  String _fmt(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }
}

class _DevicePlaceholderRow extends StatelessWidget {
  const _DevicePlaceholderRow();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: FfTokens.nocturneEl,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 120,
                  height: 10,
                  decoration: BoxDecoration(
                    color: FfTokens.nocturneHv,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 180,
                  height: 9,
                  decoration: BoxDecoration(
                    color: t.sunken,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
