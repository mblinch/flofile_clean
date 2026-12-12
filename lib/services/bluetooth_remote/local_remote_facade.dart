import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../screens/caption_v2/data/caption_v2_controller.dart';
import 'bluetooth_remote_host.dart';
import 'remote_protocol.dart';
import 'wheel_categories.dart';

/// In-process remote that drives [CaptionV2Controller] without BLE.
///
/// Used by the desktop Big Picture overlay so the phone Remote UI can run
/// locally against the open session.
class LocalRemoteFacade extends ChangeNotifier {
  LocalRemoteFacade(this._controller) {
    _ensureHostAttached();
    session = _snapshot();
    _controller.addListener(_onController);
  }

  final CaptionV2Controller _controller;
  RemoteSessionState session = RemoteSessionState.empty;
  String? connectedName = 'This Mac';
  String? status = 'Local';
  String? lastError;
  DateTime? lastStateAt = DateTime.now();
  bool _saveInFlight = false;
  bool _disposed = false;

  bool get connected => true;
  bool get connecting => false;
  bool get scanning => false;
  bool get authed => true;
  bool get isPairedLive => true;
  List<dynamic> get hosts => const [];

  void _ensureHostAttached() {
    // Snapshot / applyLocalCommand read the host singleton's controller.
    // Always keep it pointed at this session so Big Picture pins work even
    // when BLE advertising is off.
    unawaited(BluetoothRemoteHost.instance.attachController(_controller));
  }

  RemoteSessionState _snapshot() {
    _ensureHostAttached();
    return BluetoothRemoteHost.instance.snapshotSession();
  }

  void _onController() {
    // During async save the controller briefly clears then restores pins.
    // Keep the optimistic post-save session until save settles.
    if (_saveInFlight || _disposed) return;
    session = _snapshot();
    lastStateAt = DateTime.now();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _controller.removeListener(_onController);
    super.dispose();
  }

  Future<void> _apply(RemoteCommand cmd) async {
    _ensureHostAttached();
    final ack = await BluetoothRemoteHost.instance.applyLocalCommand(cmd);
    if (_disposed) return;
    lastError = ack.ok ? null : ack.error;
    // Save / FTP advance runs async on the host. Don't clobber the optimistic
    // post-save session (which keeps pins) with a mid-write snapshot — the
    // controller listener will publish the real state when save finishes.
    final isAsyncAdvance = cmd.op == RemoteCommandOp.save ||
        cmd.op == RemoteCommandOp.savePrev ||
        cmd.op == RemoteCommandOp.ftp;
    if (isAsyncAdvance) {
      _saveInFlight = true;
      // saveAndNext notifies many times mid-write; release after a beat so
      // the restored pin state can publish.
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (_disposed) return;
        _saveInFlight = false;
        session = _snapshot();
        lastStateAt = DateTime.now();
        notifyListeners();
      });
    } else {
      session = _snapshot();
    }
    lastStateAt = DateTime.now();
    notifyListeners();
  }

  Future<({String? pin, String? hostName})> loadRememberedPairing() async =>
      (pin: null, hostName: null);

  Future<void> forgetRememberedPairing() async {}
  Future<void> startScan() async {}
  Future<void> startPresenceWatch() async {}
  Future<void> connect(dynamic host, {required String pin}) async {}
  Future<void> disconnect() async {}
  Future<void> notifyRemoteOpen() async {}
  Future<void> notifyRemoteClosed() async {}

  /// Local Big Picture remote is the mirror — it never drives the view.
  Future<void> sendView(RemoteViewState view) async {}
  Future<void> shutdown() async {}

  String? get pinnedPlayerCodeOrNull {
    final pinned = session.pinnedPlayerCode;
    if (pinned == null || pinned.isEmpty) return null;
    return pinned;
  }

  Future<void> selectPlayer(String code) {
    final codes = List<String>.from(session.selectedCodes);
    if (codes.contains(code)) {
      codes.remove(code);
    } else {
      codes.add(code);
    }
    session = session.copyWith(selectedCodes: codes);
    notifyListeners();
    return _apply(RemoteCommand.player(code));
  }

  Future<void> togglePlayerPin(String code) {
    final next = session.pinnedPlayerCode == code ? null : code;
    session = session.copyWith(
      pinnedPlayerCode: next,
      clearPinnedPlayerCode: next == null,
      selectedCodes: next == null
          ? session.selectedCodes
          : {
              ...session.selectedCodes,
              code,
            }.toList(growable: false),
    );
    notifyListeners();
    return _apply(RemoteCommand.playerPin(code));
  }

  Future<void> toggleStaff(String code) {
    final codes = List<String>.from(session.selectedStaffCodes);
    if (codes.contains(code)) {
      codes.remove(code);
    } else {
      codes.add(code);
    }
    session = session.copyWith(selectedStaffCodes: codes);
    notifyListeners();
    return _apply(RemoteCommand.staff(code));
  }

  Future<void> toggleAlso(String code) {
    final isHome = code.startsWith('h:');
    final kind = code.contains(':') ? code.split(':').last : '';
    final current =
        List<String>.from(isHome ? session.alsoHome : session.alsoAway);
    if (current.contains(kind)) {
      current.remove(kind);
    } else {
      current.add(kind);
    }
    session = isHome
        ? session.copyWith(alsoHome: current)
        : session.copyWith(alsoAway: current);
    notifyListeners();
    return _apply(RemoteCommand.also(code));
  }

  Future<void> selectVerb(String key) {
    // Wrong game timing: let the host refuse (and say why) without an
    // optimistic pick that would flash in and back out.
    if (session.verbs.any((v) => v.key == key && v.blocked) &&
        session.selectedVerb != key) {
      return _apply(RemoteCommand.verb(key));
    }
    if (session.selectedVerb == key) {
      session = session.copyWith(clearSelectedVerb: true);
      notifyListeners();
      return _apply(RemoteCommand.verb(key));
    }
    final custom = session.customVerb.trim();
    session = session.copyWith(
      selectedVerb: key,
      customVerb: '',
      lastCustomVerb: custom.isNotEmpty ? custom : session.lastCustomVerb,
    );
    notifyListeners();
    return _apply(RemoteCommand.verb(key));
  }

  Future<void> toggleVerbPin(String key) {
    final next = session.pinnedVerb == key ? null : key;
    session = session.copyWith(
      pinnedVerb: next,
      clearPinnedVerb: next == null,
      selectedVerb: next,
      clearSelectedVerb: next == null,
      customVerbPinned: false,
    );
    notifyListeners();
    return _apply(RemoteCommand.verbPin(key));
  }

  Future<void> toggleVerbFavorite(String key) =>
      _apply(RemoteCommand.verbFavorite(key));

  Future<void> toggleQuickVerb(String key) {
    final keys = List<String>.from(session.quickVerbs);
    if (!keys.remove(key)) {
      keys.insert(0, key);
      if (keys.length > 10) keys.removeRange(10, keys.length);
    }
    session = session.copyWith(quickVerbs: keys);
    notifyListeners();
    return _apply(RemoteCommand.verbQuick(key));
  }

  Future<void> setWheelCategories(List<WheelCategory> categories) {
    final cats = categories.take(6).toList(growable: false);
    session = session.copyWith(wheelCategories: cats);
    notifyListeners();
    return _apply(
      RemoteCommand.setWheelCategories(
        jsonEncode(encodeWheelCategories(cats)),
      ),
    );
  }

  Future<void> clearCaption() => _apply(RemoteCommand.clear);

  Future<void> setCaption(String text) {
    session = session.copyWith(captionPreview: text);
    notifyListeners();
    return _apply(RemoteCommand.setCaption(text));
  }

  Future<void> setCustomVerb(String text) {
    final trimmed = text.trim();
    session = session.copyWith(
      customVerb: text,
      clearSelectedVerb: trimmed.isNotEmpty,
      lastCustomVerb: trimmed.isNotEmpty ? trimmed : session.lastCustomVerb,
      customVerbPinned: trimmed.isEmpty ? false : session.customVerbPinned,
    );
    notifyListeners();
    return _apply(RemoteCommand.setCustomVerb(text));
  }

  Future<void> toggleCustomVerbPin() {
    final custom = session.customVerb.trim();
    final last = session.lastCustomVerb.trim();
    if (custom.isEmpty && last.isEmpty) {
      return _apply(RemoteCommand.toggleCustomVerbPin);
    }
    final phrase = custom.isNotEmpty ? custom : last;
    final nextPinned = !session.customVerbPinned;
    session = session.copyWith(
      customVerb: phrase,
      customVerbPinned: nextPinned,
      lastCustomVerb: phrase,
      clearSelectedVerb: nextPinned,
    );
    notifyListeners();
    return _apply(RemoteCommand.toggleCustomVerbPin);
  }

  Future<void> useLastCustomVerb() {
    final last = session.lastCustomVerb.trim();
    if (last.isNotEmpty) {
      session = session.copyWith(
        customVerb: last,
        clearSelectedVerb: true,
        customVerbPinned: false,
      );
      notifyListeners();
    }
    return _apply(RemoteCommand.useLastCustomVerb);
  }

  Future<void> copyCaption() => _apply(RemoteCommand.copy);
  Future<void> pasteCaption() => _apply(RemoteCommand.paste);
  Future<void> pasteLastCaption() => _apply(RemoteCommand.pasteLast);

  Future<void> refreshCaption() => _apply(RemoteCommand.refresh);

  Future<void> setFreeform(bool on) {
    session = session.copyWith(freeformMode: on);
    notifyListeners();
    return _apply(RemoteCommand.setFreeform(on));
  }

  Future<void> selectCaptionHistory(int index) =>
      _apply(RemoteCommand.historySelect(index));
  Future<void> nextFrame() => _apply(RemoteCommand.next);
  Future<void> prevFrame() => _apply(RemoteCommand.prev);
  Future<void> save() => _apply(RemoteCommand.save);

  Future<void> saveAndFtp() {
    _optimisticSaveStep(next: true);
    return _apply(RemoteCommand.ftp);
  }

  /// Embedded caption for [index] when we already classified the folder.
  ///
  /// Used so Big Picture / Remote don't flash an empty box on Save › while
  /// the next frame's IPTC is still loading.
  String _cachedCaptionForIndex(int index) {
    if (index < 0 || index >= _controller.imagePaths.length) return '';
    final path = _controller.imagePaths[index];
    return (_controller.fileCaptionByPath[path] ?? '').trim();
  }

  void _optimisticSaveStep({required bool next}) {
    final pinnedCode = pinnedPlayerCodeOrNull;
    final pinnedVerbKey = session.pinnedVerb;
    final keepCustom =
        session.customVerbPinned && session.customVerb.trim().isNotEmpty;
    final nextIndex = session.frameCount <= 0
        ? session.frameIndex
        : next
            ? (session.frameIndex + 1).clamp(0, session.frameCount - 1)
            : (session.frameIndex - 1).clamp(0, session.frameCount - 1);
    // Keep pinnedVerb / pinnedPlayerCode / customVerbPinned as-is (copyWith
    // leaves them alone when omitted) so pins survive Save ›.
    session = session.copyWith(
      selectedCodes: [
        if (pinnedCode != null) pinnedCode,
      ],
      selectedVerb: keepCustom ? null : pinnedVerbKey,
      clearSelectedVerb:
          keepCustom || pinnedVerbKey == null || pinnedVerbKey.isEmpty,
      customVerb: keepCustom ? session.customVerb : '',
      captionPreview: _cachedCaptionForIndex(nextIndex),
      frameIndex: nextIndex,
    );
    notifyListeners();
  }

  Future<void> saveAndAdvance() async {
    _optimisticSaveStep(next: true);
    await _apply(RemoteCommand.save);
    // Host now awaits save — roll back the optimistic step if it refused.
    if (lastError != null) {
      session = _snapshot();
      notifyListeners();
    }
  }

  Future<void> saveAndRetreat() async {
    _optimisticSaveStep(next: false);
    await _apply(RemoteCommand.savePrev);
    if (lastError != null) {
      session = _snapshot();
      notifyListeners();
    }
  }

  Future<void> setInning(int value) =>
      _apply(RemoteCommand.setInning(value));

  Future<void> setHalf(String half) => _apply(RemoteCommand.setHalf(half));

  Future<void> setQuarterMode(bool quarters) =>
      _apply(RemoteCommand.setQuarterMode(quarters));

  Future<void> setPre(bool on) => _apply(RemoteCommand.setPre(on));

  Future<void> setPost(bool on) => _apply(RemoteCommand.setPost(on));
}
