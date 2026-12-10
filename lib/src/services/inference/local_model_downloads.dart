import 'dart:async';

import 'package:flutter/foundation.dart';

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

  /// Downloads [choice], or joins its download if one is already running.
  /// Completes with whether it ended installed. Never throws.
  Future<bool> start(LocalModelChoice choice) {
    final running = _running[choice.id];
    if (running != null) return running;
    _errors.remove(choice.id);
    _progress[choice.id] = 0;
    notifyListeners();

    final done = Completer<bool>();
    _running[choice.id] = done.future;
    choice.install().listen(
      (p) {
        _progress[choice.id] = p;
        notifyListeners();
      },
      onError: (Object e) {
        _errors[choice.id] = e.toString();
      },
      onDone: () {
        final ok = !_errors.containsKey(choice.id);
        _running.remove(choice.id);
        _progress.remove(choice.id);
        _generation++;
        notifyListeners();
        done.complete(ok);
      },
      cancelOnError: false,
    );
    return done.future;
  }
}
