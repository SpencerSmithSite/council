import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_model_backend.dart';
import 'local_model_catalogue.dart';
import 'local_model_downloads.dart';

/// Replaces the reader's downloaded model with its successor, in the
/// background, when the published list says one exists.
///
/// The order is what keeps the reader answered throughout: the old model
/// stays selected and on disk while the new one downloads, the new one is
/// loaded and asked one short question before anything changes, and only then
/// is it selected and the old one deleted. Anything that goes wrong on the
/// way leaves things exactly as they were, and that successor is not tried
/// again until the list names a different one.
///
/// Only ever a model in the same place in the line: a successor is whatever
/// names the reader's model in its `replaces`, so a reader who chose the
/// small model gets the next small model, not a jump to a bigger download.
class LocalModelUpgrade {
  LocalModelUpgrade._();

  /// Settings' "Keep the downloaded model up to date". On unless turned off.
  static const String enabledKey = 'local_model_auto_upgrade';

  /// The name of the model the last upgrade replaced, and what replaced it,
  /// for one line in Settings.
  static const String lastFromKey = 'local_model_upgraded_from';
  static const String lastToKey = 'local_model_upgraded_to';

  /// Successors that failed their download or their first answer, so a broken
  /// one is not fetched again at every launch.
  static const String failedKey = 'local_model_upgrade_failed';

  /// What the reader's model [id] should become, following `replaces` through
  /// any number of generations, or null when nothing in [catalogue] replaces
  /// it. Pure, so it can be tested.
  static LocalModelChoice? successor(
    String id,
    List<LocalModelChoice> catalogue,
  ) {
    LocalModelChoice? found;
    var current = id;
    final seen = <String>{id};
    while (true) {
      LocalModelChoice? next;
      for (final m in catalogue) {
        if (m.replaces.contains(current)) {
          next = m;
          break;
        }
      }
      if (next == null || !seen.add(next.id)) return found;
      found = next;
      current = next.id;
    }
  }

  static bool _running = false;

  /// Runs the upgrade if there is one to run. Never throws; meant to be
  /// started at launch and not awaited.
  ///
  /// [currentId] is the reader's chosen model; [select] makes another one
  /// the choice (the provider's `setLocalModel`); [onChange] is told when
  /// something the screens show has changed.
  ///
  /// [inUse] is whether the downloaded model is the backend answering
  /// questions. When it isn't, the choice still moves on but nothing is
  /// downloaded: a reader who has moved to another backend shouldn't find
  /// gigabytes fetched for a model they aren't using.
  static Future<void> run({
    required String currentId,
    required bool inUse,
    required Future<void> Function(String id) select,
    bool Function()? stillSelected,
    VoidCallback? onChange,
  }) async {
    if (_running || !LocalModelChoice.runsHere) return;
    _running = true;
    try {
      final catalogue = LocalModelCatalogue.compatible ?? LocalModelChoice.catalogue;
      final next = successor(currentId, catalogue);
      if (next == null ||
          !LocalModelChoice.catalogue.any((model) => model.id == next.id)) {
        return;
      }
      final current = LocalModelChoice.byId(currentId);

      // Nothing downloaded yet: nothing to lose, so the choice just moves on
      // and the reader downloads the newer model when they ask for one.
      if (current.id != currentId || !await current.isInstalled()) {
        if (stillSelected?.call() == false) return;
        await select(next.id);
        return;
      }

      if (!inUse) return;
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(enabledKey) ?? true)) return;
      if ((prefs.getStringList(failedKey) ?? const []).contains(next.id)) {
        return;
      }
      if (!await next.fitsThisDevice() || !await next.fitsOnDisk()) return;
      if (!await _unmetered()) return;

      if (!await next.isInstalled() &&
          !await LocalModelDownloads.instance.start(next)) {
        throw StateError('${next.name} did not download');
      }
      final answered = await _answers(next);
      if (stillSelected?.call() == false) return;
      if (!answered) {
        await next.uninstall();
        throw StateError('${next.name} did not answer its first question');
      }

      await select(next.id);
      await current.uninstall();
      await prefs.setString(lastFromKey, current.name);
      await prefs.setString(lastToKey, next.name);
      onChange?.call();
    } catch (e) {
      debugPrint('[local_model] upgrade abandoned: $e');
      try {
        final next = successor(currentId,
            LocalModelCatalogue.compatible ?? LocalModelChoice.catalogue);
        if (next != null) {
          final prefs = await SharedPreferences.getInstance();
          final failed = prefs.getStringList(failedKey) ?? <String>[];
          if (!failed.contains(next.id)) {
            await prefs.setStringList(failedKey, [...failed, next.id]);
          }
        }
      } catch (_) {}
    } finally {
      _running = false;
    }
  }

  /// Whether a large download is reasonable now: always on a computer, and on
  /// a phone only over Wi-Fi or a cable, never on mobile data.
  static Future<bool> _unmetered() async {
    if (!(Platform.isAndroid || Platform.isIOS)) return true;
    final links = await Connectivity().checkConnectivity();
    return links.contains(ConnectivityResult.wifi) ||
        links.contains(ConnectivityResult.ethernet);
  }

  /// Loads [model] and asks it something trivial. A model that downloads
  /// cleanly and then can't answer is the failure this exists for.
  static Future<bool> _answers(LocalModelChoice model) async {
    try {
      final backend = LocalModelBackend(choice: model);
      return await backend
          .answersReadinessProbe()
          .timeout(const Duration(minutes: 3));
    } catch (e) {
      debugPrint('[local_model] ${model.name} failed its first answer: $e');
      return false;
    }
  }
}
