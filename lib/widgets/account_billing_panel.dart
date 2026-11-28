import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../config/billing_config.dart';
import '../services/admin_service.dart';
import '../services/auth_service.dart';
import '../services/billing_models.dart';
import '../services/billing_service.dart';
import '../services/device_license_service.dart';
import '../theme/ff_tokens.dart';
import '../utils/open_external_url.dart';
import 'app_styled_dialogs.dart';

/// Subscription status, seats, manage/cancel links, and delete account.
class AccountBillingPanel extends StatefulWidget {
  const AccountBillingPanel({super.key, this.onSignedOut});

  final VoidCallback? onSignedOut;

  @override
  State<AccountBillingPanel> createState() => _AccountBillingPanelState();
}

class _AccountBillingPanelState extends State<AccountBillingPanel> {
  List<LicensedDevice> _devices = const [];
  bool _loadingDevices = true;
  bool _busy = false;
  String? _message;

  FfTokens get _t =>
      Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;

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
    final devices = await DeviceLicenseService.instance.listDevices();
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _loadingDevices = false;
    });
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
    final ok =
        await DeviceLicenseService.instance.deactivateDevice(device.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = ok
          ? 'Deactivated ${device.name}.'
          : 'Could not deactivate device.';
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
        content: const Text(
          'This permanently deletes your FloFile account, synced settings, '
          'and device list. Photos on this computer are not deleted.\n\n'
          'Cancel your Paddle subscription separately at paddle.net if you '
          'still have one, or you may be charged at renewal.',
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
      _message = null;
    });
    try {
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
        _message = e.message ?? 'Could not delete account (${e.code}).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'Could not delete account: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = BillingService.instance.snapshot;
    final isAdmin = AdminService.isCurrentUserAdminSync();
    final enforcement = kBillingEnforcement;
    final access = BillingService.instance.hasPaidAccessSync(isAdmin: isAdmin);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'SUBSCRIPTION',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 10),
        Text(
          snap.status.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: _t.text,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          enforcement
              ? (access
                  ? 'Paid features unlocked on this account.'
                  : 'Subscribe to unlock FloFile Captions on this account.')
              : 'Beta: billing checks are off until Paddle goes live.',
          style: TextStyle(fontSize: 11, color: _t.textSecondary),
        ),
        if (snap.cancelAtPeriodEnd) ...[
          const SizedBox(height: 4),
          Text(
            'Cancels at period end'
            '${snap.currentPeriodEnd != null ? ' (${_fmt(snap.currentPeriodEnd!)})' : ''}.',
            style: TextStyle(fontSize: 11, color: _t.textSecondary),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedGreyButton(
              label: 'Subscribe monthly',
              fontSize: 11,
              onPressed: _busy ? null : () => _subscribe(yearly: false),
            ),
            ElevatedGreyButton(
              label: 'Subscribe yearly',
              fontSize: 11,
              onPressed: _busy ? null : () => _subscribe(yearly: true),
            ),
            ElevatedGreyButton(
              label: 'Manage / cancel',
              fontSize: 11,
              onPressed: _busy ? null : _manage,
            ),
          ],
        ),
        const SizedBox(height: 22),
        Text(
          'DEVICES',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 6),
        Text(
          DeviceLicenseService.seatSummary(_devices),
          style: TextStyle(fontSize: 11, color: _t.textSecondary),
        ),
        const SizedBox(height: 8),
        if (_loadingDevices)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (_devices.isEmpty)
          Text(
            'No devices registered yet.',
            style: TextStyle(fontSize: 11, color: _t.textSecondary),
          )
        else
          ..._devices.map((d) {
            final label = [
              d.name,
              d.platform,
              if (d.isThisDevice) 'this device',
              if (!d.active) 'inactive',
            ].join(' · ');
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 11, color: _t.text),
                    ),
                  ),
                  if (d.active && !d.isThisDevice)
                    TextButton(
                      onPressed: _busy ? null : () => _deactivate(d),
                      child: const Text('Deactivate'),
                    ),
                ],
              ),
            );
          }),
        const SizedBox(height: 22),
        Text(
          'DELETE ACCOUNT',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 10),
        ElevatedGreyButton(
          label: 'Delete account…',
          fontSize: 11,
          isDanger: true,
          onPressed: _busy ? null : _deleteAccount,
        ),
        if (_message != null) ...[
          const SizedBox(height: 10),
          Text(
            _message!,
            style: TextStyle(fontSize: 11, color: _t.textSecondary),
          ),
        ],
      ],
    );
  }

  String _fmt(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }
}
