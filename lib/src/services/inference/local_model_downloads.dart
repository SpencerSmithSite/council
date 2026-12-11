import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart' show CancelToken;

import 'local_model_backend.dart';

/// The running downloads of local models, owned by the app rather than by a
/// screen.
///
/// The settings card used to hold its download's subscription and cancel it
/// when it closed, so a download started anywhere else (onboarding, or a
/// background upgrade) had nowhere to show its progress, and backing out of
/// Settings threw a half-finished download away. Now the download lives as
/// long as the app, and screens only watch it. The Apple app does the same
/// in `LocalModelDownloads.swift`.
class LocalModelDownloads extends ChangeNotifier {
  LocalModelDownloads._();

  static final LocalModelDownloads instance = LocalModelDownloads._();

  final Map<String, int> _progress = {};
  final Map<String, String> _errors = {};
  final Map<String, Future<bool>> _running = {};
  final Map<String, CancelToken> _tokens = {};
  final Set<String> _cancelled = {};

  /// How a download is fetched. [LocalModelChoice.install] in the app; a
  /// stand-in in tests, which cannot reach Hugging Face.
  @visibleForTesting
  Stream<int> Function(LocalModelChoice choice, CancelToken token) installer =
      (choice, token) => choice.install(cancelToken: token);

  /// Forget every download, for the next test.
  @visibleForTesting
  void resetForTesting() {
    for (final token in _tokens.values) {
      if (!token.isCancelled) token.cancel('reset');
    }
    _progress.clear();
    _errors.clear();
    _running.clear();
    _tokens.clear();
    _cancelled.clear();
    installer = (choice, token) => choice.install(cancelToken: token);
  }

  /// Bumped when a download ends, however it ends, so screens re-check what
  /// is on disk.
  int get generation => _generation;
  int _generation = 0;

  /// Percent done of [id]'s download, or null when none is running.
  int? progressOf(String id) => _progress[id];

  /// Why [id]'s last download failed, worded for the reader.
  String? errorOf(String id) => _errors[id];

  bool isRunning(String id) => _running.containsKey(id);
  bool get anyRunning => _running.isNotEmpty;

  /// The ids of the downloads running now.
  Iterable<String> get runningIds => _running.keys;

  /// Downloads [choice], or joins its download if one is already running.
  /// Completes with whether it ended installed. Never throws.
  Future<bool> start(LocalModelChoice choice) {
    final running = _running[choice.id];
    // Asked for again while a cancelled one is still winding down: start
    // afresh once it has, rather than join a download that will not finish.
    if (running != null && _cancelled.contains(choice.id)) {
      return running.then((_) => start(choice));
    }
    if (running != null) return running;
    _errors.remove(choice.id);
    _cancelled.remove(choice.id);
    _progress[choice.id] = 0;
    notifyListeners();

    final done = Completer<bool>();
    final token = CancelToken();
    _running[choice.id] = done.future;
    _tokens[choice.id] = token;
    installer(choice, token).listen(
      (p) {
        if (!_running.containsKey(choice.id)) return;
        _progress[choice.id] = p;
        notifyListeners();
      },
      onError: (Object e) {
        // Stopped on purpose, so there is nothing to tell the reader.
        if (_cancelled.contains(choice.id)) return;
        // Stopped by something else (the system, the download service):
        // said plainly, so the card offers the download again with a reason
        // rather than going quiet.
        _errors[choice.id] = CancelToken.isCancel(e)
            ? 'The download of ${choice.name} stopped before it finished. '
                'Try again.'
            : e.toString();
      },
      onDone: () {
        final ok = !_errors.containsKey(choice.id) &&
            !_cancelled.remove(choice.id);
        _running.remove(choice.id);
        _tokens.remove(choice.id);
        _progress.remove(choice.id);
        _generation++;
        notifyListeners();
        done.complete(ok);
      },
      cancelOnError: false,
    );
    return done.future;
  }

  /// Like [start], but runs [allowed] first (the installed, memory and
  /// disk checks, which take a few seconds on a phone or a laptop) while
  /// the download already shows as starting, so a screen that asked for it
  /// shows progress at once rather than its Download button. Null, with
  /// nothing started, when [allowed] says no; otherwise [start]'s future.
  Future<Future<bool>?> startIf(
      LocalModelChoice choice, Future<bool> Function() allowed) async {
    final running = _running[choice.id];
    if (running != null && !_cancelled.contains(choice.id)) return running;
    final shown = !_progress.containsKey(choice.id);
    if (shown) {
      _progress[choice.id] = 0;
      notifyListeners();
    }
    var ok = false;
    try {
      ok = await allowed();
    } finally {
      if (shown && !_running.containsKey(choice.id)) {
        _progress.remove(choice.id);
        if (!ok) notifyListeners();
      }
    }
    return ok ? start(choice) : null;
  }

  /// Stops [id]'s download, if one is running. Its future completes false,
  /// with no error recorded, once the download has wound down.
  void cancel(String id) {
    final token = _tokens[id];
    if (token == null || token.isCancelled) return;
    _cancelled.add(id);
    token.cancel('Another model was chosen');
  }
}
