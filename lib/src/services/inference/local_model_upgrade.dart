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
/// way leaves things exactly as they were. A successor that can't answer, or
/// whose download the reader stopped, is not tried again until the list names
/// a different one; a download the network cut short is tried at the next
/// launch.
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

  /// Successors that failed their first answer, or that the reader stopped
  /// downloading, so they are not fetched again at every launch.
  static const String failedKey = 'local_model_upgrade_failed';

  /// What the reader's model [id] should become, following `replaces` through
  /// any number of generations, or null when nothing in [catalogue] replaces
  /// it. A [retired] model, no longer published, is a step on the way to its
  /// own successor and never where the line ends. Pure, so it can be tested.
  static LocalModelChoice? successor(
    String id,
    List<LocalModelChoice> catalogue, {
    List<LocalModelChoice> retired = const [],
  }) {
    LocalModelChoice? found;
    var current = id;
    final seen = <String>{id};
    while (true) {
      LocalModelChoice? next;
      for (final m in [...catalogue, ...retired]) {
        if (m.replaces.contains(current)) {
          next = m;
          break;
        }
      }
      if (next == null || !seen.add(next.id)) return found;
      if (!retired.contains(next)) found = next;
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
  /// questions. When it isn't, a model already on disk is left as it is: a
  /// reader who has moved to another backend shouldn't find gigabytes fetched
  /// for a model they aren't using, and moving the choice alone would leave
  /// them without the one they have.
  ///
  /// [chosenId] is asked again after the download, which can take an hour: a
  /// reader who has picked another model by then keeps their pick.
  static Future<void> run({
    required String currentId,
    required bool inUse,
    required String Function() chosenId,
    required Future<void> Function(String id) select,
    VoidCallback? onChange,
  }) async {
    if (_running || !LocalModelChoice.runsHere) return;
    _running = true;
    try {
      final next = successor(currentId, [
        ...LocalModelChoice.catalogue,
        ...LocalModelCatalogue.superseded,
      ], retired: LocalModelCatalogue.retired);
      if (next == null) return;

      // Off means the model never changes by itself: neither one that is
      // downloaded nor one that has only been chosen.
      final prefs = await SharedPreferences.getInstance();
      bool enabled() => prefs.getBool(enabledKey) ?? true;
      bool stillChosen() => chosenId() == currentId;
      if (!enabled()) return;
      final current = LocalModelChoice.byId(currentId);

      // Nothing downloaded yet: nothing to lose, so the choice just moves on
      // and the reader downloads the newer model when they ask for one.
      if (current.id != currentId || !await current.isInstalled()) {
        // Looking takes a moment, and the reader may have chosen in it.
        if (stillChosen() && enabled()) await select(next.id);
        return;
      }

      if (!inUse) return;
      if ((prefs.getStringList(failedKey) ?? const []).contains(next.id)) {
        return;
      }
      if (!await next.fitsThisDevice() || !await next.fitsOnDisk()) return;
      if (!await _unmetered()) return;

      // Only what this upgrade fetched is its own to delete again. A reader
      // may have downloaded the newer model themselves, or be doing so now.
      final downloads = LocalModelDownloads.instance;
      var ours = false;
      if (!await next.isInstalled()) {
        // Asked in the same breath as the start, which joins one already
        // under way.
        ours = !downloads.isRunning(next.id);
        if (!await downloads.start(next)) {
          // No error recorded means it was stopped rather than cut off.
          if (downloads.errorOf(next.id) == null) await _remember(prefs, next);
          debugPrint('[local_model] ${next.name} did not download');
          return;
        }
      }
      // Unless they have chosen it for themselves in the meantime.
      Future<void> removeOurs() async {
        if (ours && chosenId() != next.id) await next.uninstall();
      }

      // Or has turned the setting off since.
      if (!stillChosen() || !enabled()) {
        await removeOurs();
        return;
      }
      if (!await _answers(next)) {
        await _remember(prefs, next);
        await removeOurs();
        debugPrint('[local_model] ${next.name} failed its first question');
        return;
      }
      if (!stillChosen() || !enabled()) return;

      await select(next.id);
      await current.uninstall();
      await prefs.setString(lastFromKey, current.name);
      await prefs.setString(lastToKey, next.name);
      onChange?.call();
    } catch (e) {
      debugPrint('[local_model] upgrade abandoned: $e');
    } finally {
      _running = false;
    }
  }

  static Future<void> _remember(
      SharedPreferences prefs, LocalModelChoice next) async {
    final failed = prefs.getStringList(failedKey) ?? <String>[];
    if (failed.contains(next.id)) return;
    await prefs.setStringList(failedKey, [...failed, next.id]);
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
    // Listened to rather than joined, so that giving up on an answer also
    // stops it. Left running, it would hold the model and keep the reader's
    // own questions waiting.
    final reply = StringBuffer();
    final finished = Completer<void>();
    final answer = LocalModelBackend(choice: model)
        .generate(prompt: 'Reply with the single word: ready.')
        .listen(reply.write, onError: (Object e) {
      if (!finished.isCompleted) finished.completeError(e);
    }, onDone: () {
      if (!finished.isCompleted) finished.complete();
    });
    try {
      await finished.future.timeout(const Duration(minutes: 3));
      return reply.toString().trim().isNotEmpty;
    } catch (e) {
      debugPrint('[local_model] ${model.name} failed its first answer: $e');
      return false;
    } finally {
      unawaited(answer.cancel());
    }
  }
}
