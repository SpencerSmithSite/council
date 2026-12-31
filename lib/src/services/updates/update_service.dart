import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../device_storage.dart';
import 'app_version.dart';
import 'release_manifest.dart';

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

/// Thrown when the reader stops a download. Separate from [UpdateException] so
/// the UI can go quiet instead of showing an error for something they asked
/// for.
class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

/// Finds out whether a newer Council exists, fetches it, and proves it is
/// genuine before anything is run.
///
/// Council is a direct download on four of its five platforms, so nothing —
/// no Play Store, no Mac App Store, no apt — ever tells a reader that a new
/// build is out. They found out by revisiting the download page, which mostly
/// means they did not find out.
class UpdateService {
  /// Served from the site rather than the GitHub releases API: app releases are
  /// marked pre-release, so `releases/latest` in that repository resolves to
  /// the corpus content releases instead, and there is no stable "latest" URL
  /// for the app to follow. A static file is also one request with no rate
  /// limit, which matters when every launch makes it.
  static const String manifestUrl =
      'https://www.spencersmith.site/council/updates.json';

  /// Short, and deliberately so. This runs at launch: a check that cannot be
  /// answered quickly should be abandoned quietly rather than kept alive on the
  /// chance the network comes back.
  static const Duration checkTimeout = Duration(seconds: 12);

  /// Generous by comparison — the Android package is nearly 200 MB, which is a
  /// long time on a slow connection but not a stalled one. The timeout is per
  /// chunk, so it fires on a connection that stops moving, not on one that is
  /// merely slow.
  static const Duration chunkTimeout = Duration(minutes: 2);

  final http.Client _client;

  UpdateService({http.Client? client}) : _client = client ?? http.Client();

  AppVersion? _currentOverride;

  /// Completed when the reader stops the download under way. Null when none
  /// is.
  Completer<void>? _cancel;

  /// The version this build is, read from the platform rather than from
  /// `pubspec.yaml`, since the pubspec is not shipped.
  Future<AppVersion> currentVersion() async {
    if (_currentOverride != null) return _currentOverride!;
    final info = await PackageInfo.fromPlatform();
    return AppVersion.tryParse(
          info.version,
          build: int.tryParse(info.buildNumber),
        ) ??
        // A version the platform reports in some shape this cannot read would
        // otherwise make every release look newer, and offer an update
        // forever. Treating it as impossibly new means the app says nothing.
        const AppVersion([99999]);
  }

  /// Test seam: what the running build claims to be.
  @visibleForTesting
  void debugSetCurrentVersion(AppVersion? version) =>
      _currentOverride = version;

  /// The published manifest, or null when it could not be fetched or made
  /// sense of.
  ///
  /// Never throws. This runs unprompted at launch, and a reader with no network
  /// — or a site being redeployed — should see nothing at all rather than an
  /// error about a thing they did not ask for.
  Future<ReleaseManifest?> fetchManifest() async {
    // Giving up ends the request too, rather than leaving it open behind
    // whatever comes next.
    final abort = Completer<void>();
    try {
      final response = await _client
          .send(http.AbortableRequest('GET', Uri.parse(manifestUrl),
              abortTrigger: abort.future))
          .then(http.Response.fromStream)
          .timeout(checkTimeout);
      if (response.statusCode != 200) return null;
      final decoded = json.decode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      return ReleaseManifest.fromJson(decoded);
    } catch (e) {
      abort.complete();
      debugPrint('Update check failed: $e');
      return null;
    }
  }

  /// The release to offer, or null when this build is current, the platform
  /// publishes no releases, or the check failed.
  Future<PlatformRelease?> check() async => (await look()).release;

  /// [check], and whether the question was answered at all: with no release
  /// to offer, "you have the latest" and "nobody could be asked" are different
  /// things to tell someone who pressed a button to find out.
  Future<({bool answered, PlatformRelease? release, String? notes})>
      look() async {
    const nothing = (answered: true, release: null, notes: null);
    final manifest = await fetchManifest();
    if (manifest == null) return (answered: false, release: null, notes: null);
    final release = manifest.forCurrentPlatform();
    if (release == null) return nothing;
    if (!release.runsOn(runningOsVersion())) return nothing;
    return release.version > await currentVersion()
        ? (answered: true, release: release, notes: manifest.notes)
        : nothing;
  }

  /// This system's version as numbers, on macOS and iOS, where a release's
  /// `minimum_os` applies. Null elsewhere, and when the text can't be read,
  /// so the check carries on as it did before the field existed.
  ///
  /// macOS reports "Version 15.1 (Build 24B83)"; iOS reports "18.1" or
  /// "Version 18.1 (Build …)". The first dotted number is the version.
  static List<int>? runningOsVersion() {
    if (!Platform.isMacOS && !Platform.isIOS) return null;
    final match = RegExp(r'[0-9]+(\.[0-9]+){0,2}')
        .firstMatch(Platform.operatingSystemVersion);
    return match == null ? null : PlatformRelease.parseOsVersion(match[0]!);
  }

  /// Where a downloaded installer is staged.
  ///
  /// Inside the app's own support directory on every platform, rather than the
  /// reader's Downloads folder, because the app deletes what it finds there
  /// between attempts — a 200 MB file left behind by an abandoned update is its
  /// own bug — and it must never be in a position to delete something a reader
  /// put there themselves. On Android it is also the one location the app can
  /// write and then grant the installer access to without asking for storage
  /// permission.
  Future<Directory> stagingDirectory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'updates'));
    await dir.create(recursive: true);
    return dir;
  }

  /// Removes anything staged by an earlier attempt, or only what is
  /// [olderThan] a given age, and never the one named [except].
  ///
  /// Except the AppImage Council is running from, for a reader on Linux who
  /// opened an update where it was saved and never moved it: deleting that
  /// would leave them with no Council at all if the next download failed.
  Future<void> clearStaging({Duration? olderThan, String? except}) async {
    try {
      final dir = await stagingDirectory();
      final running = Platform.environment['APPIMAGE'];
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        if (running != null && p.equals(entry.path, running)) continue;
        if (p.basename(entry.path) == except) continue;
        if (olderThan != null) {
          final age = DateTime.now().difference(await entry.lastModified());
          if (age < olderThan) continue;
        }
        await entry.delete();
      }
    } catch (_) {
      // Housekeeping. Never worth failing an update over.
    }
  }

  void cancel() {
    final download = _cancel;
    if (download != null && !download.isCompleted) download.complete();
  }

  /// Fetches [release] and returns the verified file.
  ///
  /// Throws [UpdateException] if anything is wrong with the download, and
  /// [UpdateCancelled] if the reader stopped it. The file it returns has been
  /// checked against the manifest's sha256 — no caller should ever run one that
  /// has not.
  Future<File> download(
    PlatformRelease release, {
    void Function(int received, int total)? onProgress,
  }) async {
    if (release.delivery != ReleaseDelivery.download) {
      throw const UpdateException('This platform installs updates elsewhere.');
    }

    // From the first moment, since Cancel is on screen from the first moment.
    final cancelled = _cancel = Completer<void>();
    // Ends the request itself, however the download is given up. Not reading
    // the rest isn't enough: the server would go on sending it.
    final abort = Completer<void>();
    File? destination;
    IOSink? sink;
    try {
      final file = await _destination(release);
      await clearStaging(except: p.basename(file.path));
      if (cancelled.isCompleted) throw const UpdateCancelled();
      final alreadyHere = await _alreadyHere(release, file);
      if (cancelled.isCompleted) throw const UpdateCancelled();
      if (alreadyHere) return file;

      // Asked before the bytes rather than after: the model download taught
      // this exact lesson, where a full fetch failed at the install step on a
      // device that never had room for it, having spent the reader's data
      // getting there.
      if (!await _orCancelled(
          DeviceStorage.hasRoomFor(release.megabytes), cancelled)) {
        throw UpdateException(
          'There is not enough free space for the ${release.megabytes} MB '
          'download. Free some up and try again.',
        );
      }

      destination = file;
      final response = await _start(release, cancelled, abort.future);
      if (response.statusCode != 200) {
        throw UpdateException('Download failed (HTTP ${response.statusCode}).');
      }

      // Streamed to disk rather than buffered. Holding 200 MB in memory on a
      // phone to write it out again afterwards is avoidable.
      final published = release.bytes;
      final total = response.contentLength ?? published ?? 0;
      final out = sink = file.openWrite();
      final chunks = StreamIterator(response.stream);
      var received = 0;
      try {
        while (await _orCancelled(
            chunks.moveNext().timeout(chunkTimeout), cancelled)) {
          out.add(chunks.current);
          received += chunks.current.length;
          // Stopped as soon as it is known to be wrong, not once a server
          // that never stops sending has filled the disk.
          if (published != null && received > published) throw _wrongSize;
          onProgress?.call(received, total);
        }
      } finally {
        // Not waited for: a connection that has stalled may never answer.
        unawaited(chunks.cancel());
      }
      await out.flush();
      await out.close();
      if (published != null && received != published) throw _wrongSize;

      if (cancelled.isCompleted) throw const UpdateCancelled();
      await _verify(release, file);
      if (cancelled.isCompleted) throw const UpdateCancelled();
      return file;
    } catch (e) {
      abort.complete();
      try {
        await sink?.close();
      } catch (_) {
        // The failure being reported is very likely this same one.
      }
      if (destination != null) await _discard(destination);
      throw switch (e) {
        UpdateException() || UpdateCancelled() => e,
        TimeoutException() =>
          const UpdateException('The download stalled and was stopped.'),
        FileSystemException() => const UpdateException(
            'The update could not be saved to this device. Check that there '
            'is free space and try again.'),
        _ => UpdateException('The download failed: $e'),
      };
    } finally {
      if (identical(_cancel, cancelled)) _cancel = null;
    }
  }

  /// The published name, if every system this runs on can store a file under
  /// it. Windows keeps some names for devices, whatever their extension, and
  /// no system takes one of any length, so those become a plain name with the
  /// same extension: that is what the system goes by to open the file.
  @visibleForTesting
  static String storableName(String published) {
    final device =
        RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)', caseSensitive: false);
    if (published.length <= 120 &&
        !device.hasMatch(published) &&
        !published.endsWith('.')) {
      return published;
    }
    final extension = p.extension(published);
    return 'Council-update${extension.length > 1 && extension.length <= 10 ? extension : ''}';
  }

  /// Where [release] is staged: under its own name, unless Council is running
  /// from the file that has it, which must not be written over.
  Future<File> _destination(PlatformRelease release) async {
    final file = File(p.join(
        (await stagingDirectory()).path, storableName(release.fileName)));
    final running = Platform.environment['APPIMAGE'];
    if (running == null || !p.equals(file.path, running)) return file;
    return File(p.join(file.parent.path, 'new-${p.basename(file.path)}'));
  }

  /// Whether [file] is [release] already, fetched before Council was closed.
  /// Checked as strictly as a download is; anything else there is removed.
  Future<bool> _alreadyHere(PlatformRelease release, File file) async {
    if (!await file.exists()) return false;
    try {
      if (release.bytes == null || await file.length() == release.bytes) {
        await _verify(release, file);
        return true;
      }
    } on UpdateException {
      // Not it.
    }
    await _discard(file);
    return false;
  }

  static const _wrongSize = UpdateException(
      'The download was not the size it should be and was discarded. Check '
      'your connection and try again.');

  Future<http.StreamedResponse> _start(PlatformRelease release,
      Completer<void> cancelled, Future<void> abort) async {
    final sending = _client.send(
        http.AbortableRequest('GET', release.url, abortTrigger: abort));
    try {
      return await _orCancelled(sending.timeout(checkTimeout), cancelled);
    } catch (e) {
      // It may still answer, with nobody left to read it.
      unawaited(sending.then<void>(
          (answer) => answer.stream.listen(null, onError: (_) {}).cancel(),
          onError: (_) {}));
      if (e is UpdateCancelled) rethrow;
      throw UpdateException(e is TimeoutException
          ? 'Could not start the download: the connection timed out.'
          : 'Could not start the download: $e');
    }
  }

  /// [work], or [UpdateCancelled] the moment the reader stops the download.
  /// Waiting for the next piece to arrive before noticing would leave Cancel
  /// doing nothing on a connection that has stopped, which is when it is
  /// wanted most.
  Future<T> _orCancelled<T>(Future<T> work, Completer<void> cancelled) =>
      Future.any([
        work,
        cancelled.future.then<T>((_) => throw const UpdateCancelled()),
      ]);

  /// Rejects anything whose bytes are not the ones the manifest published.
  ///
  /// The strictest step here, and the reason the manifest carries a checksum at
  /// all: what this returns is handed to the operating system and executed with
  /// the reader's own privileges. A truncated download, a proxy serving
  /// something else, an interrupted connection resumed against a different
  /// file — none of them should reach the point of being run, and the app has
  /// no way to tell them apart from a genuine installer except this.
  Future<void> _verify(PlatformRelease release, File file) async {
    final expected = release.sha256;
    if (expected == null) {
      await _discard(file);
      throw const UpdateException(
          'That release was published without a checksum, so it was not '
          'installed.');
    }

    final digest = (await sha256.bind(file.openRead()).first).toString();
    if (digest != expected) {
      await _discard(file);
      throw const UpdateException(
        'The download did not match its checksum and was discarded. Check '
        'your connection and try again.',
      );
    }
  }

  Future<void> _discard(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Already gone, or unwritable. Either way there is nothing to do.
    }
  }
}
