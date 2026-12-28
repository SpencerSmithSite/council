import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../device_memory.dart';
import '../device_storage.dart';
import '../preference_writes.dart';
import 'inference_backend.dart';
import 'local_model_catalogue.dart';
import 'reasoning_filter.dart';

/// A small open-weights model the reader downloads once and then runs locally.
///
/// This is the floor for everyone the platform model does not reach: Android,
/// iPhones before the 15 Pro, and desktop. It is not as good as Ollama on real
/// hardware or a frontier model behind an API key, and the picker says so
/// rather than letting the reader discover it — but it is grounded generation
/// with no account, no key and nothing leaving the device, which is otherwise
/// unavailable to them.
///
/// Runs through `flutter_gemma`, chosen on maintenance rather than features.
/// At the time of writing its last release was three days old, against seven
/// months for `llama_cpp_dart` and `cactus` and two years for `fllama` — and
/// PLAN.md already carries an entry about what an unmaintained dependency in
/// the inference path costs.
class LocalModelBackend implements InferenceBackend {
  final LocalModelChoice choice;

  const LocalModelBackend({required this.choice});

  static const String backendId = 'local';

  @override
  String get id => backendId;

  @override
  String get displayName => 'Downloaded model';

  @override
  String get description =>
      'A small open model kept on this device. One download, then it works '
      'offline with no account and no key.';

  @override
  bool get isPrivate => true;

  /// Tied to the model actually chosen rather than fixed: a 4 B model on a
  /// desktop can be given far more retrieved text than a 0.6 B one on a phone,
  /// and over-filling a small window degrades the answer instead of failing.
  @override
  int get contextBudgetChars => choice.contextBudgetChars;

  @override
  Future<BackendStatus> checkStatus() async {
    final blocked = LocalModelChoice.unsupportedReason;
    if (blocked != null) {
      return BackendStatus.unavailable(
        '$blocked Ollama or an API key will work here.',
      );
    }
    if (!await choice.isInstalled()) {
      return BackendStatus.unavailable(
        '${choice.name} is not downloaded yet. It is a '
        '${choice.approximateSize} one-time download.',
      );
    }
    return BackendStatus.available('${choice.name}, running on this device.');
  }

  /// Whether the raw token stream should be printed as it arrives.
  ///
  /// Off unless asked for, and debug-only regardless. What made the reasoning
  /// leak hard to diagnose is that the markers around it are invisible once
  /// rendered — `MarkdownBody` drops unknown HTML tags — so the transcript
  /// cannot be used as evidence of what the model actually emitted. This is
  /// the only way to see that:
  ///
  ///     flutter run -d macos --dart-define=LOG_RAW_MODEL_OUTPUT=true
  static const bool logRawOutput =
      bool.fromEnvironment('LOG_RAW_MODEL_OUTPUT');

  @override
  Stream<String> generate({required String prompt, String? system}) async* {
    // Refused here as well as in [checkStatus], because a backend the reader
    // chose before this was gated properly is still their stored setting, and
    // it would otherwise be the engine that objects — in its own words, about
    // ABIs and MediaPipe formats, in the middle of an answer.
    final blocked = LocalModelChoice.unsupportedReason;
    if (blocked != null) {
      throw InferenceException('$blocked Ollama or an API key will work here.');
    }

    // One answer at a time. The engine holds one model, and a background
    // upgrade tries the new one out by asking it a question: without this it
    // could close the model the reader is being answered by.
    final release = await _LocalModelRuntime.instance.acquire();
    try {
      yield* _generate(prompt, system);
    } finally {
      release();
    }
  }

  Stream<String> _generate(String prompt, String? system) async* {
    final InferenceModel model;
    final InferenceModelSession session;
    try {
      model = await _LocalModelRuntime.instance.model(choice);
      session = await model.openSession();
    } catch (e) {
      // Nothing crashed: the engine said no. Not evidence against the
      // graphics chip, so the guard is stood down rather than tripped.
      await LocalModelAccelerator.instance.finished(succeeded: false);
      if (e is InferenceException) rethrow;
      // Loading sat outside the try below, so anything the engine threw while
      // opening the weights reached the reader verbatim.
      throw InferenceException('The downloaded model could not be loaded: $e');
    }

    var completed = false;
    try {
      // The system prompt is prepended rather than sent separately: these
      // models are small and inconsistent about honouring a separate system
      // role, and Council's system prompt is the part that keeps the answer
      // tied to the retrieved passages.
      final text = system == null || system.isEmpty
          ? prompt
          : '$system\n\n$prompt';
      await session.addQueryChunk(
        Message.text(text: _withNoThinkSwitch(text), isUser: true),
      );

      var answered = false;
      yield* ReasoningFilter.strip(_traced(session.getResponseAsync()))
          .map((chunk) {
        if (chunk.trim().isNotEmpty) answered = true;
        return chunk;
      });

      // Everything the model produced was reasoning it never finished. Saying
      // so is the honest outcome: there is no answer being withheld, and an
      // empty bubble would read as the app having broken rather than the
      // model having run out of room.
      if (!answered) {
        yield 'The model spent its whole answer working through the sources '
            'and never reached a conclusion. Ask again, or try a narrower '
            'question.';
      }
      completed = true;
    } catch (e) {
      throw InferenceException('The downloaded model failed to answer: $e');
    } finally {
      await session.close();
      await LocalModelAccelerator.instance.finished(
        succeeded: completed,
        ranOn: model.activeBackend,
      );
    }
  }

  /// The prompt, with this model's "answer directly" switch appended.
  ///
  /// Qwen 3 reasons by default, and the settings that would turn that off are
  /// both out of reach here. `openSession` takes `enableThinking`, but leaving
  /// it false only means `flutter_gemma` sends *no* `enable_thinking` hint at
  /// all — the model bundle's own template then applies, and Qwen 3's defaults
  /// to thinking. The other lever, `/no_think`, is appended by `InferenceChat`,
  /// which this backend deliberately bypasses.
  ///
  /// So it is appended here, matching what `InferenceChat` does. It works, and
  /// is worth having for the tokens alone: measured on the 0.6B, the same
  /// question generated 652 chunks without it and 190 with, so roughly three
  /// quarters of what the model produced was scratch work nobody would read.
  ///
  /// [ReasoningFilter] still runs behind it rather than instead of it. This is
  /// a soft switch the template honours, not a decoding constraint, and a
  /// small model can ignore it — and whether a given `.litertlm` bundle
  /// implements the switch at all is a property of the bundle. The filter is
  /// what makes the reader's experience independent of both.
  String _withNoThinkSwitch(String text) =>
      choice.modelType == ModelType.qwen3 ? '$text /no_think' : text;

  /// [chunks], printed verbatim when [logRawOutput] is set. Identity otherwise.
  Stream<String> _traced(Stream<String> chunks) {
    if (!logRawOutput || !kDebugMode) return chunks;
    debugPrint('[local_model] raw stream begins (${choice.id})');
    return chunks.map((chunk) {
      debugPrint('[local_model] raw chunk: ${jsonEncode(chunk)}');
      return chunk;
    });
  }

  /// The processor the loaded model is running on, as the engine reports it.
  /// Null when nothing is loaded. For diagnostics and the smoke test.
  static PreferredBackend? get loadedOn =>
      _LocalModelRuntime.instance._model?.activeBackend;

  @override
  Future<List<String>> availableModels() async =>
      LocalModelChoice.all.map((m) => m.name).toList();

  @override
  void dispose() {}
}

/// A model's file as it was at one moment ([LocalModelChoice._look]).
typedef _ModelFileHere = ({
  Map<String, String>? paths,
  String? state,
  int? goes,
});

/// The model files as flutter_gemma keeps them, by the calls Council makes.
class LocalModelFiles {
  const LocalModelFiles();

  static InferenceInstallationBuilder _builder(LocalModelChoice choice) =>
      FlutterGemma.installModel(
              modelType: choice.modelType, fileType: choice.fileType)
          .fromNetwork(choice.url);

  /// As the package names it: the file, less its extension.
  static InferenceModelSpec _spec(LocalModelChoice choice) =>
      InferenceModelSpec.fromLegacyUrl(
        name: p.basenameWithoutExtension(choice.fileName),
        modelUrl: choice.url,
        modelType: choice.modelType,
        fileType: choice.fileType,
      );

  Future<bool> isOnDevice(LocalModelChoice choice) =>
      FlutterGemma.isModelInstalled(choice.fileName);

  Future<Map<String, String>?> paths(LocalModelChoice choice) =>
      FlutterGemmaPlugin.instance.modelManager.getModelFilePaths(_spec(choice));

  /// The SHA-256 of the file at [path], which takes seconds.
  Future<String> checksum(String path) => LocalModelChoice.sha256OfFile(path);

  /// Fetches the file, unless one of its name is already here.
  Future<void> download(LocalModelChoice choice, void Function(int) onProgress,
      CancelToken? cancelToken) async {
    var builder = _builder(choice).withProgress(onProgress);
    if (cancelToken != null) builder = builder.withCancelToken(cancelToken);
    await builder.install();
  }

  /// Makes a file that is already here the one the next model is made from.
  Future<void> activate(LocalModelChoice choice) => _builder(choice).install();

  /// The file the next model would be made from.
  String? get active => FlutterGemmaPlugin
      .instance.modelManager.activeInferenceModel?.files.firstOrNull?.filename;

  Future<void> remove(LocalModelChoice choice) =>
      FlutterGemma.uninstallModel(choice.fileName);
}

/// Loads the model once and keeps it.
///
/// Loading is expensive and the weights are large; doing it per question would
/// pay that cost on every message and risk two copies resident at once.
class _LocalModelRuntime {
  static final _LocalModelRuntime instance = _LocalModelRuntime._();
  _LocalModelRuntime._();

  InferenceModel? _model;
  String? _loadedId;

  Future<void> _turn = Future.value();

  /// Waits for whoever is using the model, then holds it until the returned
  /// function is called.
  Future<void Function()> acquire() async {
    final before = _turn;
    final mine = Completer<void>();
    _turn = mine.future;
    await before;
    return mine.complete;
  }

  Future<InferenceModel> model(LocalModelChoice choice) async {
    // Asked before every answer, not only before a load: the window the guard
    // watches is the whole answer, and the model stays loaded between them.
    final backend = await LocalModelAccelerator.instance.starting();
    if (_model != null && _loadedId == choice.id) return _model!;
    await _model?.close();
    _model = null;
    _loadedId = null;
    await choice.makeActive();
    _model = await FlutterGemmaPlugin.instance.createModel(
      modelType: choice.modelType,
      fileType: choice.fileType,
      maxTokens: choice.maxTokens,
      preferredBackend: backend,
      // Capped because a second KV cache beside a multi-gigabyte model is how
      // a phone runs out of memory mid-answer.
      maxConcurrentSessions: 1,
    );
    _loadedId = choice.id;
    if (kDebugMode) {
      debugPrint('[local_model] ${choice.id} loaded on '
          '${_model!.activeBackend?.name ?? 'an unreported backend'}');
    }
    return _model!;
  }

  /// Lets go of the model [id], if it is the one loaded.
  Future<void> unload(String id) async {
    final release = await acquire();
    try {
      if (_loadedId != id) return;
      await _model?.close();
      _model = null;
      _loadedId = null;
    } finally {
      release();
    }
  }
}

/// Which processor runs a downloaded model: the graphics chip, or the main
/// processor (CPU).
///
/// The engine's own default is to try the graphics chip first and fall back
/// to the processor if that *throws*. That fallback cannot help when the
/// graphics driver takes the whole process down instead, and that is what
/// happens on Windows: LiteRT-LM 0.14's graphics path (WebGPU on Dawn over
/// Direct3D 12) crashes the app at the first question, on the Intel UHD 620
/// laptop it was reported from and, per the engine package's own notes, on
/// discrete Windows GPUs too (LiteRT-LM issue #2957). Even the recommended
/// model crashed, so local AI was broken for most Windows readers.
///
/// So there are two rules here:
///
/// * **Windows always uses the processor.** Known broken in this engine
///   version, and a crash cannot be recovered from in-process.
/// * **Everywhere else, a crash on the graphics chip is remembered.** Before
///   an answer that will use the graphics chip, a marker is written; it is
///   cleared when the answer ends, however it ends, short of the app dying.
///   Finding the marker still set at the next answer means the last one took
///   the app down, so from then on this device uses the processor. Once the
///   graphics chip has finished an answer here, it is trusted and the marker
///   is no longer written, so a reader who quits mid-answer later on is not
///   moved to the slower path for it.
///
/// Slower, but an answer. The processor path reads the same `.litertlm`
/// files and is the engine's tested route on Windows.
class LocalModelAccelerator {
  LocalModelAccelerator({bool? isWindows})
      : _isWindows = isWindows ?? Platform.isWindows;

  static LocalModelAccelerator instance = LocalModelAccelerator();

  final bool _isWindows;

  /// An answer on the graphics chip is underway, or the app died during one.
  static const pendingKey = 'local_model_gpu_pending';

  /// The graphics chip has finished an answer on this device.
  static const provenKey = 'local_model_gpu_proven';

  /// The graphics chip took the app down here, so the processor is used.
  static const unsafeKey = 'local_model_gpu_unsafe';

  /// What to ask the engine for. Null is the engine's default: graphics chip
  /// first, processor if that throws. Pure, so each case can be asserted.
  static PreferredBackend? choose({
    required bool isWindows,
    required bool graphicsCrashedHere,
  }) =>
      isWindows || graphicsCrashedHere ? PreferredBackend.cpu : null;

  /// Call before an answer. Returns the backend to load the model on, and
  /// arms the guard if that may be the graphics chip.
  Future<PreferredBackend?> starting() async {
    final prefs = await SharedPreferences.getInstance();
    final proven = prefs.getBool(provenKey) ?? false;
    var crashed = prefs.getBool(unsafeKey) ?? false;

    if (!crashed && !proven && (prefs.getBool(pendingKey) ?? false)) {
      // The previous answer on the graphics chip never reached its end.
      crashed = true;
      await prefs.setBool(unsafeKey, true);
      await prefs.remove(pendingKey);
      if (kDebugMode) {
        debugPrint('[local_model] the last answer on the graphics chip did '
            'not finish; using the processor from now on');
      }
    }

    final backend = choose(isWindows: _isWindows, graphicsCrashedHere: crashed);
    if (backend != PreferredBackend.cpu && !proven) {
      await prefs.setBool(pendingKey, true);
    }
    return backend;
  }

  /// Call when an answer ends without the app dying, whether or not it
  /// produced anything. [ranOn] is the backend the engine reports it actually
  /// used, which is the processor when the graphics chip threw at load.
  Future<void> finished({required bool succeeded, PreferredBackend? ranOn}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(pendingKey);
    if (succeeded && ranOn == PreferredBackend.gpu) {
      await prefs.setBool(provenKey, true);
    }
  }

  /// Whether this device has been moved to the processor after a crash.
  Future<bool> graphicsCrashedHere() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(unsafeKey) ?? false;
  }
}

/// How a model is being offered on this particular device.
///
/// A label about *fit*, not about the model: the same weights are the "large"
/// option on a mid-range phone and the "small" one on a workstation, which is
/// the whole point of choosing per device.
enum LocalModelTier {
  /// Faster and lighter, at the cost of answer quality.
  small,

  /// The sensible default here.
  recommended,

  /// The best answers this device can produce, and the slowest.
  large;

  String get label => switch (this) {
        LocalModelTier.small => 'Smaller and faster',
        LocalModelTier.recommended => 'Recommended',
        LocalModelTier.large => 'Best answers',
      };

  /// Why a reader might pick this one. Phrased as the trade being made, since
  /// every one of these is a trade rather than a ranking.
  String get rationale => switch (this) {
        LocalModelTier.small =>
          'Quickest to download and to answer. Best when you mostly want the '
              'passages found and summarised.',
        LocalModelTier.recommended =>
          'The best balance for this device — capable enough to follow a '
              'question, quick enough to stay usable.',
        LocalModelTier.large =>
          'The most capable model this device can hold. Noticeably slower to '
              'answer, and a much larger download.',
      };
}

/// One downloadable model, with the numbers needed to decide whether to offer
/// it on a given device.
///
/// Sized in RAM rather than disk, because RAM is the binding constraint: the
/// vector index already holds every corpus embedding resident (~170 MB at
/// 445,445 chunks), and a model has to fit *beside* that, not merely onto the
/// filesystem.
class LocalModelChoice {
  final String id;
  final String name;
  final String fileName;

  /// The Hugging Face repository, e.g. `litert-community/Qwen3-0.6B`.
  final String repository;

  /// The commit the file is fetched from. Never `main`.
  ///
  /// `main` is whatever the publisher last pushed, and `litert-community`
  /// pushes often: on 2026-11-06 it deleted `qwen3_0_6b_mixed_int4.litertlm`
  /// from `main` (every Android download of the 0.6B then ended in HTTP 404),
  /// and on 2026-10-31 it replaced `Qwen3_1.7B.litertlm` under the same name
  /// with an export whose GPU path needs LiteRT-LM 0.19, while the app ships
  /// 0.14. A pinned commit is immutable, so neither can happen to a reader
  /// again; moving to a newer file is a deliberate change here instead. The
  /// Apple app pins the same way (`LocalModel.revision`).
  final String revision;

  /// The file's SHA-256 as Hugging Face publishes it (its LFS object id), in
  /// lowercase hex. Every download is checked against it ([install]).
  final String sha256;

  final String approximateSize;

  /// The download, in megabytes, for checking it will fit on disk.
  ///
  /// Separate from [approximateSize], which is prose for the reader and cannot
  /// be compared against anything. Measured from the actual file rather than
  /// rounded from the label.
  final int downloadMb;

  /// Rough resident cost of the weights, in megabytes.
  final int ramMb;

  /// Least device memory this is sensible on, in megabytes. Deliberately above
  /// [ramMb] — the OS, Flutter, the corpus database and the vector index are
  /// all resident too, and a model that just barely fits is one that gets the
  /// app killed under memory pressure.
  ///
  /// Compared against what the OS *reports*, which is materially less than what
  /// the device is sold as: a 4 GB Android reports about 3,967 MB, because the
  /// kernel reserves the rest. These were first written against the marketing
  /// figures and immediately mis-fired — a 4 GB emulator that had already run
  /// the 0.6B was told it did not have the memory for it. Each is set roughly a
  /// tier below the nominal size it is meant to admit.
  final int minDeviceRamMb;

  final int maxTokens;
  final int contextBudgetChars;
  final String note;

  /// Which family the runtime should treat this as. Carried per model rather
  /// than fixed, because the two here are from different families and a single
  /// hardcoded `gemmaIt` — left over from when both were Gemma — would be
  /// wrong for each of them.
  final ModelType modelType;

  /// What a *phone* needs, or null if this model is desktop-only.
  ///
  /// Separate from [minDeviceRamMb] because the same number cannot serve both.
  /// A desktop may page and is limited by physical memory; iOS and Android cap
  /// what a single app may hold at well under the physical amount, and going
  /// over means the OS kills the app rather than swapping. So a 16 GB phone
  /// reports 16 GB and still cannot hold a 6 GB model, while a 16 GB laptop
  /// can.
  ///
  /// A ceiling, not a floor: the small models stay available everywhere, so a
  /// 4 GB Linux machine is offered the one that runs on it instead of being
  /// told nothing fits.
  ///
  /// The phone figures are deliberately cautious and are the least-evidenced
  /// numbers here — only the 0.6B has been run on real hardware. Being too
  /// conservative costs a flagship reader a better model; being too generous
  /// costs an ordinary reader a multi-gigabyte download that ends in a crash.
  final int? minPhoneRamMb;

  /// The container format, which decides which engine will accept the model.
  ///
  /// Explicit because both `installModel` and `createModel` default it to
  /// `ModelFileType.task`, and the engine registry matches on it exactly: with
  /// LiteRT-LM the only registered engine, a `.litertlm` file left declared as
  /// `task` downloads and installs perfectly and then fails at the first
  /// question with "No inference engine can handle this model". The package
  /// README's advice to use `task` for `.litertlm` predates this enum value.
  final ModelFileType fileType;

  /// Ids of the models this one supersedes, as published in the remote list
  /// (`replaces`). Empty for the built-in models.
  final List<String> replaces;

  const LocalModelChoice({
    required this.id,
    required this.name,
    required this.fileName,
    required this.repository,
    required this.revision,
    required this.sha256,
    required this.approximateSize,
    required this.downloadMb,
    required this.ramMb,
    required this.minDeviceRamMb,
    required this.maxTokens,
    required this.contextBudgetChars,
    required this.note,
    required this.modelType,
    required this.fileType,
    this.minPhoneRamMb,
    this.replaces = const [],
  });

  /// Where the file is fetched from: the pinned [revision], never a branch.
  String get url =>
      'https://huggingface.co/$repository/resolve/$revision/$fileName';

  /// What keeps the files: flutter_gemma, or a stand-in for it in tests.
  @visibleForTesting
  static LocalModelFiles files = const LocalModelFiles();

  /// Whether the model is here and is known to be the one published.
  ///
  /// Known because its file was checked and passed, never because nothing was
  /// said against it. One that no check is on record for (downloaded by a
  /// version that didn't make them, or Council was closed in the middle of
  /// one) is checked now, which takes some seconds for each gigabyte, once.
  /// So is one that has been written again since it passed: a download that
  /// was cancelled can still be finished by the system, over a file of the
  /// same name.
  Future<bool> isInstalled() async {
    if (!await isOnDevice()) return false;
    final here = await _look();
    return here.state != null &&
            (await _checked()).contains(_checkedAs(here.state)) ||
        await _problem(here) == null;
  }

  /// Whether the model's file is here, checked or not.
  Future<bool> isOnDevice() async {
    try {
      return await files.isOnDevice(this);
    } catch (_) {
      return false;
    }
  }

  /// The files that have passed their check, each with the checksum it was
  /// checked against (a name can be published again with other contents) and
  /// its size and times as it passed. One name has one file, so it
  /// has at most one record.
  static const checkedKey = 'local_models_checked';
  String _checkedAs(String? state) => '$fileName:$sha256:$state';

  /// The file here as it is now, before anything is read: where it is, its
  /// size and times, and how often it had been let go of by then.
  Future<_ModelFileHere> _look() async {
    final goes = _lettingsGo[fileName];
    Map<String, String>? paths;
    try {
      paths = await files.paths(this);
    } catch (e) {
      debugPrint('[local_model] no paths for $fileName: $e');
    }
    return (paths: paths, state: await _stateOf(_pathIn(paths)), goes: goes);
  }

  String? _pathIn(Map<String, String>? paths) =>
      paths?.values.where((path) => p.basename(path) == fileName).firstOrNull;

  /// Size and time of writing, which change when a file is written again, and
  /// the time that changes when another of the same size and time of writing
  /// is put in its place: of the file's last change of any kind on Android and
  /// Linux, of its creation on Windows, where times are in whole seconds. Null
  /// for one that isn't there.
  static Future<String?> _stateOf(String? path) async {
    if (path == null) return null;
    try {
      final stat = await File(path).stat();
      return stat.type == FileSystemEntityType.file
          ? '${stat.size}:${stat.modified.microsecondsSinceEpoch}'
              ':${stat.changed.microsecondsSinceEpoch}'
          : null;
    } catch (_) {
      return null;
    }
  }

  static Future<Set<String>> _checked() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(checkedKey) ?? const []).toSet();
  }

  bool _isOfThisFile(String checkedAs) => checkedAs.startsWith('$fileName:');

  /// Writes down that the file here passed as this model's, or that nothing is
  /// known of it. Either way, whatever was on record for another file of its
  /// name goes. Throws when that could not be written down.
  ///
  /// One at a time, so that a check ending as its file is let go of can't
  /// write after it. One that has been let go of since ([goes]) writes nothing.
  Future<void> _record({required _ModelFileHere? checked}) {
    final turn = _recording.then((_) async {
      if (checked != null && checked.goes != _lettingsGo[fileName]) return;
      await _write(checked: checked);
    });
    _recording = turn.catchError((_) {});
    return turn;
  }

  static Future<void> _recording = Future.value();

  Future<void> _write({required _ModelFileHere? checked}) async {
    final before = await _checked();
    final after = {
      ...before.where((entry) => !_isOfThisFile(entry)),
      if (checked != null) _checkedAs(checked.state),
    };
    if (setEquals(before, after)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs
        .store((prefs) => prefs.setStringList(checkedKey, after.toList()));
  }

  /// The checks made or under way since Council was opened, so that everyone
  /// who asks waits for the same one.
  static final Map<String, Future<String?>> _checks = {};

  /// How many times each file has been let go of. A check that was reading the
  /// file before that has nothing to say about the one there now.
  static final Map<String, int> _lettingsGo = {};

  /// What is wrong with the file [here], as [problemWith] says it, or null
  /// once it has passed.
  Future<String?> _problem(_ModelFileHere here) =>
      _checks[_checkedAs(here.state)] ??= () async {
        var problem = await problemWith(here.paths);
        // Written while it was being read: what was read is no one file.
        if (here.state != await _stateOf(_pathIn(here.paths))) {
          problem = _notChecked;
        }
        if (problem == null) {
          try {
            await _record(checked: here);
          } catch (e) {
            // Not essential: the file is only checked once more.
            debugPrint('[local_model] no record of checking $fileName: $e');
          }
        }
        if (here.goes != _lettingsGo[fileName]) return _notChecked;
        // Looked for again the next time anyone asks. A damaged file isn't:
        // it takes seconds to read, and won't mend itself.
        if (problem == _notChecked) {
          unawaited(_checks.remove(_checkedAs(here.state)));
        }
        return problem;
      }();

  /// Forgets that a file of this name ever passed, as this model's or
  /// another's, before another takes its place, and lets no check still
  /// reading it say so afterwards.
  ///
  /// Throws if it can't, and then the file must stay: whatever took its place
  /// would be trusted on its record if Council closed before checking it.
  Future<void> _forget() async {
    _lettingsGo[fileName] = (_lettingsGo[fileName] ?? 0) + 1;
    _checks.removeWhere((checkedAs, _) => _isOfThisFile(checkedAs));
    await _record(checked: null);
  }

  /// Forgets checks made, for a test that starts afresh.
  @visibleForTesting
  static void forgetChecks() => _checks.clear();

  /// Points the engine at this model's weights.
  ///
  /// `createModel` loads whichever model flutter_gemma last installed, not
  /// the one Council has chosen. Those differ whenever more than one is on
  /// disk: a reader who switches back to a size downloaded earlier, an
  /// upgrade that downloaded its successor, or (seen on the emulator) a
  /// cancelled download that the system finished anyway. Installing an
  /// installed model downloads nothing and only makes it the active one.
  /// Throws when the weights aren't here or aren't the ones published, so it
  /// can never start a download, and never leaves whichever model was active
  /// before to answer in this one's name.
  Future<void> makeActive() async {
    if (!await isInstalled()) {
      throw InferenceException('$name is not on this device, or its file is '
          'damaged. Download it again in the AI settings.');
    }
    await files.activate(this);
    if (files.active != fileName) {
      throw InferenceException('$name could not be loaded. Try again.');
    }
  }

  /// Delete the downloaded weights.
  ///
  /// Half a gigabyte the reader can no longer account for is not something to
  /// leave on a phone with no way to remove it, and "reinstall the app" is not
  /// an answer when doing so also discards their library, notes and highlights.
  Future<void> uninstall() async {
    // Unloaded first: the runtime holds the file open, and on Windows deleting
    // it underneath a live handle fails outright rather than quietly.
    await _LocalModelRuntime.instance.unload(id);
    await _forget();
    await files.remove(this);
    // Again, for a check begun while it was going.
    await _forget();
  }

  /// Download and install, reporting progress 0-100.
  ///
  /// [cancelToken] stops it part-way, for a reader who picks another size
  /// in onboarding while the first is still downloading. A cancelled download
  /// ends with a [DownloadCancelledException] rather than a message for the
  /// reader, since nothing went wrong.
  Stream<int> install({CancelToken? cancelToken}) {
    final progress = StreamController<int>();
    () async {
      try {
        // A file that is here and isn't the one published would be taken for
        // the download, and nothing fetched.
        final had = await isInstalled();
        if (!had) await isOnDevice() ? await uninstall() : await _forget();
        await files.download(this, progress.add, cancelToken);
        if (!had) await _forget();
        // Whatever was fetched is checked, whatever is on record.
        final problem = had ? null : await _problem(await _look());
        if (problem != null) {
          await uninstall();
          throw InferenceException(problem);
        }
        if (!progress.isClosed) progress.add(100);
      } catch (e) {
        if (kDebugMode) debugPrint('[local_model] install failed: $e');
        if (CancelToken.isCancel(e) || e is InferenceException) {
          if (!progress.isClosed) progress.addError(e);
        } else if (!progress.isClosed) {
          progress.addError(
            InferenceException(installFailureMessage(name, e)),
          );
        }
      } finally {
        await progress.close();
      }
    }();
    return progress.stream;
  }

  /// What to tell the reader is wrong with the file just installed at one of
  /// [paths], or null when it is the one that was published.
  ///
  /// A file that can't be found or read is not taken as good: it would be run
  /// without anyone knowing what it was, and most likely fail at the first
  /// question instead of here.
  @visibleForTesting
  Future<String?> problemWith(Map<String, String>? paths) async {
    final path = _pathIn(paths);
    try {
      if (path != null) {
        return await files.checksum(path) == sha256
            ? null
            : 'The download of $name arrived damaged, so it was removed. '
                'Try again.';
      }
      debugPrint('[local_model] no path for $fileName in $paths');
    } catch (e) {
      debugPrint('[local_model] $fileName could not be read: $e');
    }
    return _notChecked;
  }

  String get _notChecked =>
      'The download of $name could not be checked, so it was removed. '
      'Try again.';

  /// The SHA-256 of the file at [path] in lowercase hex, read off the main
  /// isolate: the larger models are gigabytes.
  @visibleForTesting
  static Future<String> sha256OfFile(String path) => Isolate.run(() async =>
      (await crypto.sha256.bind(File(path).openRead()).first).toString());

  /// What to tell the reader when a download fails, in place of the raw
  /// exception.
  ///
  /// The download package's own text ends in advice about `/resolve/main/`
  /// URLs, which is about how the app is written and was shown to a reader as
  /// if it were something they could act on. Pure, so it can be tested.
  static String installFailureMessage(String name, Object error) {
    final text = error.toString();
    if (RegExp(r'\b(404|410)\b').hasMatch(text)) {
      return 'Could not download $name: the file is no longer where Council '
          'expects it. Updating Council should fix this.';
    }
    if (RegExp(r'\b(401|403)\b').hasMatch(text)) {
      return 'Could not download $name: the server refused the download. '
          'Try again later, or update Council.';
    }
    return 'Could not download $name. Check your connection and try again.';
  }

  /// Smallest first, so the default recommendation is the one most devices can
  /// actually run.
  ///
  /// Both are Apache-2.0 and ungated, and that is a requirement rather than a
  /// preference. The obvious picks were Gemma 3 270M and 1B, and both failed on
  /// a real device with `HTTP 401`: the `litert-community` Gemma repositories
  /// are gated, so fetching them needs a HuggingFace account and a token. A
  /// backend whose entire claim is "no account, no key" cannot be built on
  /// weights that require an account, and embedding a shared token in the app
  /// would be a credential in a client binary, one revocation away from
  /// breaking for everyone.
  ///
  /// Every model on offer, across all platforms.
  ///
  /// Qwen throughout, and deliberately so: it publishes at every size from
  /// 0.6B to 8B under Apache-2.0 with no gate, which means one family can
  /// cover a phone and a desktop workstation without the picker turning into
  /// a tour of unrelated projects. Gemma was the original choice and is not
  /// usable here at all — its repositories are gated behind a HuggingFace
  /// account, which is exactly what this backend promises readers they will
  /// not need.
  ///
  /// All `.litertlm`, the format LiteRT-LM reads, because LiteRT-LM is the
  /// only engine covering desktop as well as phones. MediaPipe reads `.task`
  /// and is Android and iOS only.
  ///
  /// Qwen 3 rather than 3.5. As of 2026-12-10 `litert-community` does
  /// publish Qwen 3.5 at 0.8B, 2B, 4B and 9B, but those builds need
  /// LiteRT-LM 0.18 or newer and the app ships 0.14, so the engine has to be
  /// updated before they can be offered.
  ///
  /// SmolLM 135M was offered here as a 170 MB option for older phones and was
  /// removed after being tried on a device: asked what baptism is, with the
  /// Westminster catechisms and Aquinas retrieved and in front of it, it
  /// answered with advice about learning a foreign language. It did not attend
  /// to the passages at all, which is the one thing this backend exists to do.
  static const LocalModelChoice qwen3_06b = LocalModelChoice(
    id: 'qwen3-0.6b',
    name: 'Qwen 3 0.6B',
    fileName: 'qwen3_0_6b_mixed_int4.litertlm',
    repository: 'litert-community/Qwen3-0.6B',
    // 2026-08-05, the file this was verified with on 2026-08-11. Later
    // commits rewrote its metadata for LiteRT-LM 0.18 and then removed it.
    revision: '8414150f2e9dcc82449bcc9c5abc404b399a4d06',
    sha256:
        'b1baab462f6be49d70eada79d715c2c52cd9ece0cad00bddf6a2c097d23498e9',
    approximateSize: '500 MB',
    downloadMb: 497,
    ramMb: 700,
    // Admits a nominal 3 GB phone, excludes a 2 GB one. Verified: it runs on
    // a device reporting 3,967 MB.
    minDeviceRamMb: 2600,
    minPhoneRamMb: 2600,
    maxTokens: 2048,
    contextBudgetChars: 3000,
    modelType: ModelType.qwen3,
    fileType: ModelFileType.litertlm,
    note: 'Small enough for any recent phone. Good at summarising and '
        'comparing the passages Council retrieves; a hosted model is still '
        'better for open-ended questions.',
  );

  static const LocalModelChoice qwen3_17b = LocalModelChoice(
    id: 'qwen3-1.7b',
    name: 'Qwen 3 1.7B',
    fileName: 'Qwen3_1.7B.litertlm',
    repository: 'litert-community/Qwen3-1.7B',
    // 2026-08-31, the last commit before the file's metadata was rewritten
    // for LiteRT-LM 0.18 (2026-10-11) and the file itself replaced
    // (2026-10-31).
    revision: '73fbc3fe8271c162a603ee66f6e7ed25b6211195',
    sha256:
        '66064a4e9269cb693e124c4e3040bcb8a446b10bca42663896329495add3861c',
    approximateSize: '2.1 GB',
    downloadMb: 2056,
    ramMb: 2400,
    // Admits a nominal 6 GB desktop; on a phone it wants a nominal 12 GB,
    // because 2.4 GB resident has to fit inside a per-app cap rather than
    // inside physical memory.
    minDeviceRamMb: 5000,
    minPhoneRamMb: 11000,
    maxTokens: 2048,
    contextBudgetChars: 4000,
    modelType: ModelType.qwen3,
    fileType: ModelFileType.litertlm,
    note: 'Noticeably better reasoning than the 0.6B. Only worth it on a '
        'phone with plenty of memory to spare.',
  );

  static const LocalModelChoice qwen3_4b = LocalModelChoice(
    id: 'qwen3-4b-2507',
    name: 'Qwen 3 4B Instruct',
    fileName: 'qwen3_4b_instruct_2507_mixed_int4.litertlm',
    repository: 'litert-community/Qwen3-4B-Instruct-2507',
    // The file is unchanged since 2026-06-05; this is main on 2026-12-10.
    revision: '5862a95566351c2b2350bdc5503e03ee91e9999a',
    sha256:
        '9e48b165836256f5344d9d044930607b9c47f6ef34e27f82e96881664f3ba2fd',
    approximateSize: '2.7 GB',
    downloadMb: 2659,
    ramMb: 3200,
    // Desktop only: 3.2 GB resident is beyond what a phone will let one app
    // hold, whatever its physical memory says.
    minDeviceRamMb: 7000,
    maxTokens: 4096,
    contextBudgetChars: 6000,
    modelType: ModelType.qwen3,
    fileType: ModelFileType.litertlm,
    note: 'The best balance on a desktop. Handles a longer question and more '
        'retrieved text than the smaller two.',
  );

  static const LocalModelChoice qwen3_8b = LocalModelChoice(
    id: 'qwen3-8b',
    name: 'Qwen 3 8B',
    fileName: 'qwen3_8b_mixed_int4.litertlm',
    repository: 'litert-community/Qwen3-8B',
    // The file is unchanged since 2026-06-05; this is main on 2026-12-10.
    revision: '0c83ba17db1e6dab41d400da0f3bd8e86a690e81',
    sha256:
        'cb4e6d0de4bbf6656d177812cf0c6a983967dedd17e7f88e84b901c3a9862a42',
    approximateSize: '4.9 GB',
    downloadMb: 4887,
    ramMb: 6000,
    // Admits a nominal 16 GB machine. Desktop only, as above.
    minDeviceRamMb: 14000,
    maxTokens: 4096,
    contextBudgetChars: 8000,
    modelType: ModelType.qwen3,
    fileType: ModelFileType.litertlm,
    note: 'The most capable option, and the heaviest. For a machine with '
        'memory to spare, where it approaches what a hosted model gives you.',
  );

  /// The models this build ships with: what is offered until the published
  /// list has been fetched once, and whenever it can't be used.
  static const List<LocalModelChoice> builtIn = [
    qwen3_06b,
    qwen3_17b,
    qwen3_4b,
    qwen3_8b,
  ];

  /// Every model on offer, across all platforms: the published list kept at
  /// the last launch ([LocalModelCatalogue]), or [builtIn].
  static List<LocalModelChoice> get catalogue =>
      LocalModelCatalogue.active ?? builtIn;

  /// Every model this device could have downloaded: [catalogue] and what it
  /// replaced, then [builtIn], then anything published once and since dropped.
  /// For
  /// resolving a stored id and for finding weights on disk, never for
  /// offering: a reader who picked the 4B on a laptop and opens settings on a
  /// phone, or who downloaded a model the list has since replaced, must not
  /// hit a lookup failure.
  static List<LocalModelChoice> get known {
    final seen = <String>{};
    return [
      for (final m in [
        ...catalogue,
        ...LocalModelCatalogue.superseded,
        ...builtIn,
        ...LocalModelCatalogue.retired,
      ])
        if (seen.add(m.id)) m,
    ];
  }

  /// What to offer on this device, smallest first.
  ///
  /// Split because the sizes that make sense differ by an order of magnitude:
  /// a 4.9 GB model is reasonable on a desktop and absurd on a phone, and a
  /// picker showing all four everywhere would mostly be offering downloads
  /// that cannot run.
  static List<LocalModelChoice> get all =>
      catalogue.where((m) => _isDesktop || m.minPhoneRamMb != null).toList();

  static bool get _isDesktop =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  /// [all], minus anything this device does not have the memory for.
  ///
  /// [all] is what the platform *could* run; this is what this machine can.
  /// Without it `minDeviceRamMb` was decoration: a 2 GB phone was offered the
  /// 2.1 GB model, which would have downloaded in full and then been killed by
  /// the OS — and old phones are precisely who this feature is for, since the
  /// built-in model covers the new ones.
  ///
  /// Never returns empty. If nothing fits, the smallest is offered anyway with
  /// [fitsThisDevice] false, so the screen can say plainly that it is more than
  /// the device has rather than hiding the feature and explaining nothing.
  static Future<List<LocalModelChoice>> availableHere() async {
    final total = await DeviceMemory.totalMb();
    if (total == null) return all;
    final fits = all.where((m) => total >= m.requiredMb).toList();
    return fits.isEmpty ? [all.first] : fits;
  }

  /// What this model asks for on the platform it is running on.
  int get requiredMb =>
      LocalModelChoice._isDesktop ? minDeviceRamMb : (minPhoneRamMb ?? 1 << 30);

  /// Whether this device has the memory this model asks for. Permissive when
  /// the amount cannot be read — see [DeviceMemory.totalMb].
  Future<bool> fitsThisDevice() => DeviceMemory.meets(requiredMb);

  /// Resolved against the whole catalogue, not the platform's shortlist, so a
  /// choice made on another device is recognised rather than silently reset.
  /// Falls back to what this device would recommend when the id is unknown —
  /// a model removed in a later version, most likely.
  static LocalModelChoice byId(String id) => known.firstWhere(
        (m) => m.id == id,
        orElse: recommended,
      );

  /// The architectures LiteRT-LM actually ships a runtime for.
  ///
  /// Android arm64 only — a `.litertlm` model cannot load in a 32-bit process,
  /// and the app's own `armeabi-v7a` slice carries no LiteRT at all. macOS on
  /// Apple silicon, not Intel. Windows on x64, not arm64. Linux on both.
  static const Set<Abi> _runnableAbis = {
    Abi.androidArm64,
    Abi.iosArm64,
    Abi.macosArm64,
    Abi.windowsX64,
    Abi.linuxX64,
    Abi.linuxArm64,
  };

  /// Whether a downloaded model can run on this device at all.
  ///
  /// The architecture, not the platform. This used to ask only whether the OS
  /// was one Council targets, which is a different question and answers it
  /// wrongly on any device running a 32-bit build: `Platform.isAndroid` is true
  /// there, so the feature was offered, half a gigabyte was downloaded, and the
  /// failure arrived at the first question as a plugin exception about ABIs.
  /// A Galaxy A13 5G found this. The caveats in the doc comment were real and
  /// simply were not enforced — an Intel Mac had the same hole.
  static bool get runsHere => runsOn(Abi.current());

  /// Taken as an argument rather than read from the process, so that every
  /// device class this has to get right can be asserted on one machine. The
  /// bug it exists to prevent was invisible on the only architecture the
  /// developer's machines have.
  static bool runsOn(Abi abi) => _runnableAbis.contains(abi);

  /// Why a downloaded model cannot run here, in a sentence for the reader.
  /// Null when it can.
  ///
  /// Specific about *this* device rather than generically apologetic, because
  /// the reader's next move differs: on a 32-bit phone nothing will ever make
  /// it work, and Ollama or an API key is the whole answer.
  static String? get unsupportedReason => reasonFor(Abi.current());

  /// The reason for an arbitrary architecture. Pure, for the same reason
  /// [runsOn] is.
  ///
  /// The OS is read off the [Abi] rather than from [Platform], so this says
  /// "this Mac has an Intel processor" on a machine that is neither.
  static String? reasonFor(Abi abi) {
    if (runsOn(abi)) return null;

    if (abi == Abi.androidArm || abi == Abi.androidIA32) {
      // Deliberately blames the software, because on the phones this actually
      // happens to the software is what is at fault. The Galaxy A13 5G has a
      // 64-bit MediaTek Dimensity 700 and shipped with a 32-bit kernel; a
      // reader told their processor was too old would be told something untrue
      // about hardware they cannot change either way.
      return 'This device runs a 32-bit version of Android, and a downloaded '
          'model needs a 64-bit one. On some phones that is a limit of the '
          'system software rather than the processor.';
    }
    if (abi == Abi.androidX64) {
      return 'A downloaded model needs a 64-bit Arm device, and this one is '
          'x86.';
    }
    if (abi == Abi.macosX64) {
      return 'A downloaded model needs Apple silicon, and this Mac has an '
          'Intel processor.';
    }
    if (abi == Abi.windowsArm64 || abi == Abi.windowsIA32) {
      return 'A downloaded model needs a 64-bit Intel or AMD processor, and '
          'this PC is not one.';
    }
    return 'A downloaded model cannot run on this device.';
  }

  /// Everything in the catalogue whose weights are on this device.
  ///
  /// Needed where the feature is *not* offered: a reader who downloaded a model
  /// before this was gated properly still has the file, and hiding the section
  /// would leave half a gigabyte they can neither use nor reclaim.
  static Future<List<LocalModelChoice>> installedHere() async {
    final found = <LocalModelChoice>[];
    for (final model in known) {
      if (await model.isOnDevice()) found.add(model);
    }
    return found;
  }

  /// Whether this model's download will fit in the space left on the device.
  Future<bool> fitsOnDisk() => DeviceStorage.hasRoomFor(downloadMb, models: true);

  /// The two or three models worth putting in front of this reader.
  ///
  /// Everything that fits is not a useful list — on a workstation that is four
  /// entries differing by an order of magnitude in both download size and
  /// speed, with nothing to say which is which. These are the three questions a
  /// reader actually has: what is the sensible choice, what if I want it
  /// smaller and faster, and what if I want the best answers this machine can
  /// give.
  ///
  /// [LocalModelTier.recommended] is deliberately *not* the largest that fits
  /// once there are three or more. The largest is the slowest, and picking it
  /// by default would make the feature feel broken on the very machines that
  /// can run the most; it is offered as [LocalModelTier.large] instead, plainly
  /// described as slower.
  static Future<List<({LocalModelTier tier, LocalModelChoice model})>>
      tiersHere() async {
    final fits = await availableHere();
    if (fits.length == 1) {
      return [(tier: LocalModelTier.recommended, model: fits.first)];
    }
    if (fits.length == 2) {
      return [
        (tier: LocalModelTier.small, model: fits.first),
        (tier: LocalModelTier.recommended, model: fits.last),
      ];
    }
    return [
      (tier: LocalModelTier.small, model: fits.first),
      (tier: LocalModelTier.recommended, model: fits[fits.length - 2]),
      (tier: LocalModelTier.large, model: fits.last),
    ];
  }

  /// The most capable model this device can actually hold.
  ///
  /// The point of the catalogue: a Mac with 64 GB should be pointed at the 8B
  /// and a 3 GB Android at the 0.6B, without either reader having to know that
  /// a picker exists. This previously returned the *smallest* option for the
  /// platform and never consulted memory at all, so a Mac Studio was offered
  /// the 1.7B by default — the weakest thing it could possibly run.
  ///
  /// Defined as whatever the picker labels [LocalModelTier.recommended], so
  /// the model selected by default and the row marked "Recommended" can never
  /// disagree — which they did briefly, this returning the largest that fits
  /// while the picker recommended one step below it.
  static Future<LocalModelChoice> recommendedHere() async {
    final tiers = await tiersHere();
    return tiers
        .firstWhere((t) => t.tier == LocalModelTier.recommended)
        .model;
  }

  /// The conservative default, for the moment before memory has been read.
  ///
  /// [InferenceProvider] needs a value at construction and the memory probe is
  /// asynchronous, so this is the smallest — being briefly under-ambitious
  /// costs a reader nothing, while briefly claiming a model the device cannot
  /// hold would show them a download they should not start. Replaced by
  /// [recommendedHere] as soon as `load()` completes.
  static LocalModelChoice recommended() => all.first;
}
