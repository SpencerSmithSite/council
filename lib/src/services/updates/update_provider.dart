import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_version.dart';
import 'release_manifest.dart';
import 'update_installer.dart';
import 'update_service.dart';

/// Where an update has got to.
enum UpdateStage {
  /// Nothing known yet, or the last check found nothing.
  idle,
  checking,

  /// A newer release exists and is waiting to be accepted.
  available,
  downloading,

  /// Downloaded and verified, waiting to be handed to the OS.
  ready,

  /// Handed over — the installer, the disk image or the store page is up.
  handedOff,
  failed,
}

/// The app's knowledge of whether it is out of date.
///
/// Reactive because two places need the same answer and must not each go and
/// ask: the sheet raised at launch, and the Settings row that says which
/// version is installed and lets someone check on demand.
class UpdateProvider extends ChangeNotifier {
  final UpdateService _service;

  /// [UpdateInstaller.install], unless a test says otherwise.
  final Future<InstallResult> Function(File file) _handOff;

  UpdateProvider({
    UpdateService? service,
    Future<InstallResult> Function(File file)? handOff,
  })  : _service = service ?? UpdateService(),
        _handOff = handOff ?? UpdateInstaller.install;

  UpdateStage _stage = UpdateStage.idle;
  PlatformRelease? _release;
  AppVersion? _current;
  File? _downloaded;
  String? _notes;
  String? _error;
  bool _checkFailed = false;
  bool _installing = false;
  int _received = 0;
  int _total = 0;

  /// True once the launch check has run, so it runs once per launch and not
  /// again on every rebuild of the screen that triggers it.
  bool _checkedThisLaunch = false;

  UpdateStage get stage => _stage;

  /// The newer release, when there is one.
  PlatformRelease? get release => _release;

  /// The installed version, for display. Null until first read.
  AppVersion? get currentVersion => _current;

  /// What changed in [release], when it was published with a word about it.
  String? get notes => _notes;

  String? get error => _error;

  /// True when the last check the reader asked for got no answer, which is not
  /// the same as finding nothing newer.
  bool get checkFailed => _checkFailed;

  /// Where a verified download is waiting.
  File? get downloadedFile => _downloaded;

  /// True while a check or a download is in flight.
  bool get busy =>
      _stage == UpdateStage.checking || _stage == UpdateStage.downloading;

  /// Download progress from 0 to 1, or null when the total size is not yet
  /// known — an indeterminate bar is the honest thing to show then, and this is
  /// exactly the mistake the model download made by drawing a full bar
  /// throughout.
  double? get progress {
    if (_stage != UpdateStage.downloading) return null;
    if (_total <= 0) return null;
    return (_received / _total).clamp(0.0, 1.0);
  }

  int get receivedBytes => _received;
  int get totalBytes => _total;

  /// True when this platform hands off to a store rather than installing.
  bool get goesToStore => _release?.delivery == ReleaseDelivery.store;

  Future<void> loadCurrentVersion() async {
    if (_current != null) return;
    _current = await _service.currentVersion();
    notifyListeners();
  }

  /// The once-per-launch check.
  ///
  /// Silent about everything except finding something: no spinner, no error,
  /// nothing on a device with no network. It was not asked for, so it must not
  /// interrupt.
  Future<void> checkOnLaunch({required bool enabled}) async {
    if (_checkedThisLaunch) return;
    _checkedThisLaunch = true;
    // The installer that brought this version, or one never used. Not on
    // Linux, where the file is what the reader was told to go and open.
    // One fetched in the last day is kept: Android can close Council while the
    // reader allows it to install, and they come back to finish.
    if (_downloaded == null && !Platform.isLinux) {
      await _service.clearStaging(olderThan: const Duration(days: 1));
    }
    if (enabled) await check(quiet: true);
  }

  /// Which check is the latest; [dismiss] retires one still running too.
  int _checks = 0;

  /// [quiet] suppresses the checking state and any error, for the launch check.
  /// A reader who pressed "Check for updates" gets both.
  Future<void> check({bool quiet = false}) async {
    if (busy) return;
    final check = ++_checks;
    final before = _stage;
    if (!quiet) {
      _stage = UpdateStage.checking;
      _checkFailed = false;
      notifyListeners();
    }
    final asked = _stage;

    ({bool answered, PlatformRelease? release, String? notes}) found;
    try {
      _current ??= await _service.currentVersion();
      found = await _service.look();
    } catch (e) {
      debugPrint('Update check failed: $e');
      found = (answered: false, release: null, notes: null);
    }

    // The launch check runs unseen, and the reader may have checked for
    // themselves, put an offer away or started a download before it came back.
    if (_stage != asked || check != _checks) return;

    if (!found.answered) {
      // Whatever was on offer still is.
      _stage = before;
      _checkFailed = !quiet;
    } else if (found.release != null &&
        found.release!.version == _release?.version &&
        (before == UpdateStage.ready || before == UpdateStage.handedOff) &&
        (_downloaded?.existsSync() ?? false)) {
      // Already downloaded and verified, and perhaps handed over to an
      // installer the reader then closed. No reason to fetch it twice.
      _stage = UpdateStage.ready;
    } else {
      _release = found.release;
      _notes = found.notes;
      _error = null;
      _stage = found.release == null ? UpdateStage.idle : UpdateStage.available;
    }
    notifyListeners();
  }

  /// Fetches the update and verifies it. On a store platform this is not the
  /// route — see [openStore].
  Future<void> download() async {
    final release = _release;
    if (release == null || busy) return;

    _stage = UpdateStage.downloading;
    _error = null;
    _received = 0;
    _total = release.bytes ?? 0;
    notifyListeners();

    try {
      _downloaded = await _service.download(release, onProgress: (got, total) {
        _received = got;
        if (total > 0) _total = total;
        notifyListeners();
      });
      _stage = UpdateStage.ready;
    } on UpdateCancelled {
      // Their own doing: back to the offer, with nothing said about it.
      _stage = UpdateStage.available;
      _received = 0;
    } on UpdateException catch (e) {
      _error = e.message;
      _stage = UpdateStage.failed;
    } catch (e) {
      _error = '$e';
      _stage = UpdateStage.failed;
    }
    notifyListeners();
  }

  void cancelDownload() => _service.cancel();

  /// Hands the verified file to the operating system.
  ///
  /// Returns what happened so the screen can say the right thing — on Windows
  /// the app has to quit for the installer to be able to replace it, and on
  /// Linux there is nothing to hand off to at all.
  Future<InstallResult?> install() async {
    final file = _downloaded;
    // A second press while the first is being answered would open two
    // installers.
    if (file == null || _installing) return null;
    _installing = true;

    try {
      final result = await _handOff(file);
      switch (result.outcome) {
        case InstallOutcome.failed:
          _error = result.message;
          _stage = UpdateStage.failed;
        case InstallOutcome.needsPermission:
          // Nothing has been installed. The reader comes back from Android's
          // settings and presses Install again, so the button has to be there.
          _stage = UpdateStage.ready;
        case InstallOutcome.saved || InstallOutcome.handedOff:
          _stage = UpdateStage.handedOff;
      }
      notifyListeners();
      return result;
    } finally {
      _installing = false;
    }
  }

  /// iOS: TestFlight or the App Store.
  Future<bool> openStore() async {
    final release = _release;
    if (release == null) return false;
    final opened = await UpdateInstaller.openStore(release);
    if (opened) {
      _stage = UpdateStage.handedOff;
      notifyListeners();
    }
    return opened;
  }

  /// Puts the offer away for this launch. It comes back next time, since the
  /// app is still out of date — but nagging twice in one sitting is not how to
  /// make that point.
  void dismiss() {
    if (_stage == UpdateStage.available || _stage == UpdateStage.failed) {
      _checks++;
      _stage = UpdateStage.idle;
      _release = null;
      _notes = null;
      _error = null;
      notifyListeners();
    }
  }
}
