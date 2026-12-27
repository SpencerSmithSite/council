import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../updates/app_version.dart';
import 'local_model_backend.dart';

/// The list of downloadable models, as published on the site.
///
/// The models used to be fixed in the app, so offering a newer or smaller one
/// meant a release, and a file moved upstream broke downloads until the next
/// one (the 0.6B's HTTP 404 of 2026-12). The list now lives at [remoteUrl],
/// beside `updates.json`, and the app's own [LocalModelChoice.builtIn] is only
/// the fallback for a first launch, an offline device or a file that doesn't
/// make sense.
///
/// The file is checked at most once a day and only *kept* here; it takes
/// effect at the next launch ([loadCached]). Swapping the list under a screen
/// that is showing it, or under a download in progress, would buy a day's
/// freshness at the cost of states nobody has tested.
///
/// Both apps read the same file. Each model carries one build per runtime:
/// `litertlm` is read here (LiteRT-LM, Android, Windows and Linux), `mlx` by
/// the Apple app (`LocalModelCatalogue.swift`). A model without a build for
/// this runtime is simply not offered here.
class LocalModelCatalogue {
  LocalModelCatalogue._();

  static const String remoteUrl =
      'https://www.spencersmith.site/council/models.json';

  /// The newest `schema` this build understands. A file with a higher one was
  /// written for a later app and is ignored whole.
  static const int supportedSchema = 1;

  static const Duration checkInterval = Duration(hours: 24);
  static const Duration checkTimeout = Duration(seconds: 12);

  static const String _cacheFile = 'local_models.json';

  /// The published list as of the last launch, or null to use the built-in
  /// one.
  static List<LocalModelChoice>? _active;
  static List<LocalModelChoice>? _compatible;

  /// Models that were published once and have since been dropped. Kept so a
  /// reader who downloaded one can still have it recognised, used and
  /// deleted: hiding it would leave gigabytes they can't account for.
  static List<LocalModelChoice> _retired = const [];

  static List<LocalModelChoice>? get active => _active;
  static List<LocalModelChoice>? get compatible => _compatible;
  static List<LocalModelChoice> get retired => _retired;

  @visibleForTesting
  static void debugSet({
    List<LocalModelChoice>? active,
    List<LocalModelChoice> retired = const [],
  }) {
    _active = active;
    _compatible = active;
    _retired = retired;
  }

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, _cacheFile));
  }

  static Future<AppVersion> _appVersion() async {
    final info = await PackageInfo.fromPlatform();
    return AppVersion.tryParse(info.version) ?? const AppVersion([0]);
  }

  /// Reads the list kept by the last [refresh]. Never throws: anything wrong
  /// with the file means the built-in list, which always works.
  static Future<void> loadCached() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final stored = json.decode(await file.readAsString());
      if (stored is! Map<String, dynamic>) return;
      final version = await _appVersion();
      final catalogue = stored['catalogue'];
      if (catalogue is Map<String, dynamic>) {
        final parsed = _parse(catalogue, appVersion: version);
        _active = parsed?.active;
        _compatible = parsed?.compatible;
      }
      final retired = stored['retired'];
      if (retired is List) {
        final kept = <LocalModelChoice>[];
        for (final entry in retired) {
          if (entry is! Map<String, dynamic>) continue;
          final model = _model(entry, appVersion: null);
          if (model != null) kept.add(model);
        }
        _retired = kept;
      }
    } catch (e) {
      debugPrint('Local model list unreadable, using the built-in one: $e');
    }
  }

  /// Fetches the published list and keeps it for the next launch, if it is
  /// newer than [checkInterval] and makes sense. Never throws, and does
  /// nothing visible: this runs unprompted.
  static Future<void> refresh({http.Client? client, bool force = false}) async {
    final ownClient = client == null;
    final c = client ?? http.Client();
    try {
      final file = await _file();
      Map<String, dynamic>? stored;
      if (await file.exists()) {
        try {
          final decoded = json.decode(await file.readAsString());
          if (decoded is Map<String, dynamic>) stored = decoded;
        } on FormatException {
          // An interrupted write must not prevent refreshing the cache.
        }
      }
      final checkedValue = stored?['checked'];
      final checked =
          checkedValue is String ? DateTime.tryParse(checkedValue) : null;
      if (!force &&
          checked != null &&
          DateTime.now().difference(checked) < checkInterval) {
        return;
      }

      final response = await c.get(Uri.parse(remoteUrl)).timeout(checkTimeout);
      if (response.statusCode != 200) return;
      final decoded = json.decode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return;
      if (parse(decoded, appVersion: await _appVersion()) == null) return;

      await file.parent.create(recursive: true);
      await file.writeAsString(json.encode({
        'checked': DateTime.now().toUtc().toIso8601String(),
        'catalogue': decoded,
        'retired': retiredAfter(stored, decoded),
      }));
    } catch (e) {
      debugPrint('Local model list check failed: $e');
    } finally {
      if (ownClient) c.close();
    }
  }

  /// The raw entries no longer in [next]: those already retired, plus those
  /// the stored catalogue had and [next] drops. Raw JSON, so they read back
  /// exactly as they were published.
  @visibleForTesting
  static List<Map<String, dynamic>> retiredAfter(
    Map<String, dynamic>? stored,
    Map<String, dynamic> next,
  ) {
    final nextIds = {
      for (final m in (next['models'] as List? ?? const []))
        if (m is Map) m['id'],
    };
    final out = <String, Map<String, dynamic>>{};
    void keep(Object? list) {
      if (list is! List) return;
      for (final m in list) {
        if (m is Map<String, dynamic> &&
            m['id'] is String &&
            !nextIds.contains(m['id'])) {
          out[m['id'] as String] = m;
        }
      }
    }

    keep(stored?['retired']);
    final previous = stored?['catalogue'];
    if (previous is Map) keep(previous['models']);
    return out.values.toList();
  }

  /// The models in a published list that this build can offer, smallest
  /// first, or null when the list as a whole can't be used.
  ///
  /// One bad entry is skipped rather than sinking the list; but a list that
  /// leaves nothing to offer on a phone is refused, since the picker always
  /// needs a smallest model to fall back on.
  static List<LocalModelChoice>? parse(
    Map<String, dynamic> catalogue, {
    required AppVersion appVersion,
  }) =>
      _parse(catalogue, appVersion: appVersion)?.active;

  static ({List<LocalModelChoice> active, List<LocalModelChoice> compatible})?
      _parse(Map<String, dynamic> catalogue, {required AppVersion appVersion}) {
    final schema = catalogue['schema'];
    if (schema is! int || schema < 1 || schema > supportedSchema) return null;
    final models = catalogue['models'];
    if (models is! List) return null;

    final out = <LocalModelChoice>[];
    final ids = <String>{};
    for (final entry in models) {
      if (entry is! Map<String, dynamic>) continue;
      final model = _model(entry, appVersion: appVersion);
      if (model == null || !ids.add(model.id)) continue;
      out.add(model);
    }
    // A model replaced by one this runtime can use is no longer offered here,
    // though it stays listed for the other app if its successor has no build
    // there yet. (It stays resolvable through `known` while it is on disk.)
    final replaced = {for (final m in out) ...m.replaces};
    out.sort((a, b) => a.ramMb.compareTo(b.ramMb));
    final active = out.where((m) => !replaced.contains(m.id)).toList();
    if (!active.any((m) => m.minPhoneRamMb != null)) return null;
    return (active: active, compatible: out);
  }

  static final RegExp _hex40 = RegExp(r'^[0-9a-f]{40}$');
  static final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');
  static final RegExp _repo = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');
  static final RegExp _fileName = RegExp(r'^[A-Za-z0-9_.-]+\.litertlm$');

  /// One entry, or null if it has no usable LiteRT-LM build. [appVersion]
  /// null skips the `minAppVersion` check, for entries already downloaded.
  static LocalModelChoice? _model(
    Map<String, dynamic> m, {
    required AppVersion? appVersion,
  }) {
    final builds = m['builds'];
    final b = builds is Map ? builds['litertlm'] : null;
    if (b is! Map) return null;

    final id = m['id'];
    final name = m['name'];
    final note = m['note'];
    final maxTokens = m['maxTokens'];
    final budget = m['contextBudgetChars'];
    if (id is! String || id.isEmpty) return null;
    if (name is! String || name.isEmpty || note is! String) return null;
    if (maxTokens is! int || maxTokens <= 0) return null;
    if (budget is! int || budget <= 0) return null;

    final minApp = b['minAppVersion'];
    if (minApp != null && appVersion != null) {
      final needed = AppVersion.tryParse(minApp is String ? minApp : null);
      if (needed == null || needed > appVersion) return null;
    }

    final repository = b['repository'];
    final revision = b['revision'];
    final files = b['files'];
    if (repository is! String || !_repo.hasMatch(repository)) return null;
    if (revision is! String || !_hex40.hasMatch(revision)) return null;
    // LiteRT-LM models are one file. A build listing more is for a runtime
    // this one isn't.
    if (files is! List || files.length != 1 || files.first is! Map) {
      return null;
    }
    final file = files.first as Map;
    final path = file['path'];
    final bytes = file['bytes'];
    final sha = file['sha256'];
    if (path is! String || !_fileName.hasMatch(path)) return null;
    if (bytes is! int || bytes <= 0) return null;
    if (sha is! String || !_hex64.hasMatch(sha)) return null;

    final ram = b['ramMB'];
    final minDevice = b['minDeviceRAMMB'];
    final minPhone = b['minPhoneRAMMB'];
    if (ram is! int || ram <= 0) return null;
    if (minDevice is! int || minDevice <= 0) return null;
    if (minPhone != null && (minPhone is! int || minPhone <= 0)) return null;

    final modelType = _modelType(b['modelType']);
    if (modelType == null) return null;

    return LocalModelChoice(
      id: id,
      name: name,
      fileName: path,
      repository: repository,
      revision: revision,
      sha256: sha,
      approximateSize: approximateSize(bytes),
      // Decimal megabytes, as the built-in entries are measured.
      downloadMb: bytes ~/ 1000000,
      ramMb: ram,
      minDeviceRamMb: minDevice,
      minPhoneRamMb: minPhone as int?,
      maxTokens: maxTokens,
      contextBudgetChars: budget,
      note: note,
      modelType: modelType,
      fileType: ModelFileType.litertlm,
      replaces: [
        for (final r in (m['replaces'] as List? ?? const []))
          if (r is String) r,
      ],
    );
  }

  static ModelType? _modelType(Object? raw) {
    if (raw is! String) return null;
    for (final t in ModelType.values) {
      if (t.name == raw) return t;
    }
    return null;
  }

  /// "498 MB" below a gigabyte, "2.1 GB" above, in decimal units, as the
  /// Apple app writes them (`LocalModelFormat.size`).
  static String approximateSize(int bytes) {
    final mb = bytes / 1000000;
    if (mb < 1000) return '${mb.round()} MB';
    return '${(bytes / 1000000000).toStringAsFixed(1)} GB';
  }
}
