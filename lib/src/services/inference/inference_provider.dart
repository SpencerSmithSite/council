import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backend.dart';
import 'inference_backend.dart';
import 'local_model_backend.dart';
import 'local_model_upgrade.dart';
import 'ollama_backend.dart';
import 'platform_llm_backend.dart';

/// Owns the user's choice of inference backend and its configuration.
///
/// API keys go to the platform keychain rather than shared_preferences — they
/// are the user's own credentials and must not sit in plaintext on disk.
/// Everything else (which backend, which model, Ollama host) is ordinary
/// preference data.
class InferenceProvider extends ChangeNotifier {
  static const _backendKey = 'inference_backend';
  static const _ollamaHostKey = 'ollama_host';
  static const _ollamaModelKey = 'ollama_model';
  static const _cloudProviderKey = 'cloud_provider';
  static const _cloudModelKey = 'cloud_model';
  static const _customBaseUrlKey = 'cloud_custom_url';
  static const _customModelKey = 'cloud_custom_model';
  static const _localModelKey = 'local_model';

  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  String _backendId = 'none';
  String _ollamaHost = OllamaBackend.defaultHost;
  String _ollamaModel = OllamaBackend.defaultModel;
  CloudProvider _cloudProvider = CloudProvider.anthropic;
  String _cloudModel = CloudProvider.anthropic.defaultModel;
  String _cloudKey = '';
  String _customBaseUrl = '';
  String _customModel = '';
  String _localModelId = LocalModelChoice.recommended().id;

  BackendStatus? _status;
  int _cloudSelection = 0;
  int _statusRequest = 0;
  bool _isLoaded = false;
  PlatformLlmAvailability? _platformLlm;

  String get backendId => _backendId;
  String get ollamaHost => _ollamaHost;
  String get ollamaModel => _ollamaModel;
  CloudProvider get cloudProvider => _cloudProvider;
  /// The model for the current provider: for a custom service, its own
  /// ([customModel]), kept apart so switching providers doesn't lose it.
  String get cloudModel =>
      _cloudProvider == CloudProvider.custom ? _customModel : _cloudModel;

  /// The address of the reader's OpenAI-compatible service, as typed.
  String get customBaseUrl => _customBaseUrl;
  String get customModel => _customModel;
  bool get hasCloudKey => _cloudKey.isNotEmpty;
  LocalModelChoice get localModel => LocalModelChoice.byId(_localModelId);
  BackendStatus? get status => _status;
  bool get isLoaded => _isLoaded;

  /// What the device's own model reported, or null before the first check.
  PlatformLlmAvailability? get platformLlm => _platformLlm;

  /// Whether to show the built-in model in the picker. False on hardware that
  /// can never run it, so those readers are not given a row they cannot use.
  bool get offersPlatformLlm => _platformLlm?.state.worthOffering ?? false;

  /// True when the device can generate answers right now with nothing
  /// installed and no key — the case onboarding should lead with.
  bool get platformLlmReady => _platformLlm?.isAvailable ?? false;

  /// Whether to offer a downloadable model.
  ///
  /// Everywhere the engine runs, including devices that already have a built-in
  /// model. Having Apple Intelligence is a reason to *default* to it, not a
  /// reason to withhold the alternative: the built-in model is a fixed, modest
  /// one, and a reader on a Mac with plenty of memory may well prefer a 4B or
  /// 8B they choose themselves. Hiding the option meant they could not.
  bool get offersLocalModel => LocalModelChoice.runsHere;

  /// A backend to hand out instead of the configured one. Tests only.
  InferenceBackend? _overrideBackend;

  /// Answer every question with [backend] rather than whatever is configured.
  ///
  /// The streaming path is the hardest part of this app to get right — what
  /// happens when a stream errors before its first token, or goes quiet, or is
  /// stopped, or is abandoned because the reader started a new thread — and none
  /// of it was reachable from a test without a backend a test can drive.
  @visibleForTesting
  void useBackendForTesting(InferenceBackend backend) {
    _overrideBackend = backend;
  }

  /// The backend the user selected, constructed fresh so configuration edits
  /// always take effect.
  InferenceBackend get backend {
    final override = _overrideBackend;
    if (override != null) return override;
    switch (_backendId) {
      case PlatformLlmBackend.backendId:
        return const PlatformLlmBackend();
      case LocalModelBackend.backendId:
        return LocalModelBackend(choice: localModel);
      case 'ollama':
        return OllamaBackend(host: _ollamaHost, model: _ollamaModel);
      case 'cloud':
        return CloudBackend(
          provider: _cloudProvider,
          model: cloudModel,
          apiKey: _cloudKey,
          baseUrl:
              _cloudProvider == CloudProvider.custom ? _customBaseUrl : '',
        );
      default:
        return RetrievalOnlyBackend();
    }
  }

  /// True when the user has opted into a backend that sends data off-device.
  bool get sendsDataOffDevice => !backend.isPrivate;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    // Asked before the backend is resolved, because with nothing stored it is
    // what the device offers that decides where the reader starts.
    _platformLlm = await PlatformLlmBackend.availability();
    _backendId =
        prefs.getString(_backendKey) ?? await _openingBackend(prefs);
    _ollamaHost = prefs.getString(_ollamaHostKey) ?? OllamaBackend.defaultHost;
    _ollamaModel =
        prefs.getString(_ollamaModelKey) ?? OllamaBackend.defaultModel;
    _cloudProvider =
        CloudProvider.fromId(prefs.getString(_cloudProviderKey) ?? 'anthropic');
    _cloudModel =
        prefs.getString(_cloudModelKey) ?? _cloudProvider.defaultModel;
    _customBaseUrl = prefs.getString(_customBaseUrlKey) ?? '';
    _customModel = prefs.getString(_customModelKey) ?? '';
    _cloudKey = await _readKey(_cloudProvider);
    // Only when the reader has not chosen: an explicit pick is theirs to keep,
    // including a smaller model than the device could manage. Otherwise the
    // recommendation is made from what this machine can actually hold, so a
    // powerful desktop is pointed at a capable model without anyone having to
    // discover the picker.
    _localModelId = prefs.getString(_localModelKey) ??
        (await LocalModelChoice.recommendedHere()).id;

    _isLoaded = true;
    notifyListeners();
    unawaited(refreshStatus());
    final currentModelId = _localModelId;
    unawaited(LocalModelUpgrade.run(
      currentId: currentModelId,
      stillSelected: () => _localModelId == currentModelId,
      inUse: _backendId == LocalModelBackend.backendId,
      select: setLocalModel,
      onChange: notifyListeners,
    ));
  }

  /// Where a reader who has never chosen a backend begins.
  ///
  /// Search-only used to be it, which meant onboarding opened on the app's
  /// least capable setting and every reader who wanted an answer had to go and
  /// find the option that gives one. The two private backends are better
  /// openings and cost nothing to preselect: the device's own model when it can
  /// answer right now — already installed, no account, no key, nothing leaving
  /// the phone — and otherwise the local download, the same bargain one step
  /// further away. Neither downloads anything by being selected. Failing both,
  /// there is nothing to lead with and search-only stands.
  ///
  /// [platformLlmReady] rather than [offersPlatformLlm]: the picker shows a row
  /// for Apple Intelligence that is merely switched off, since the row says
  /// where the switch is, but starting a reader on a backend that cannot answer
  /// yet is worse than starting them on the download.
  ///
  /// Written back, because a default the reader was shown and left alone is a
  /// choice and has to survive the launch after onboarding — and because a
  /// default that re-derived itself each launch would move under them as
  /// availability changed.
  ///
  /// Only for a reader who has not been through onboarding. An install with no
  /// stored backend but onboarding behind it has already been offered this
  /// choice and left it at search-only; switching a model on for them now would
  /// not be a default, it would be changing their mind for them.
  Future<String> _openingBackend(SharedPreferences prefs) async {
    // SettingsService owns this key; read directly rather than ordering this
    // load after that one.
    if (prefs.getBool('has_onboarded') ?? false) return 'none';

    final id = platformLlmReady
        ? PlatformLlmBackend.backendId
        : offersLocalModel
            ? LocalModelBackend.backendId
            : 'none';
    await prefs.setString(_backendKey, id);
    return id;
  }

  Future<String> _readKey(CloudProvider provider) async {
    try {
      return await _secure.read(key: 'api_key_${provider.id}') ?? '';
    } catch (_) {
      // Keychain can be unavailable (locked device, unsupported platform);
      // treat that as "no key" rather than crashing the app.
      return '';
    }
  }

  Future<void> setBackend(String id) async {
    _backendId = id;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_backendKey, id);
    await refreshStatus();
  }

  Future<void> setOllama({String? host, String? model}) async {
    if (host != null) _ollamaHost = host.trim();
    if (model != null) _ollamaModel = model.trim();
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ollamaHostKey, _ollamaHost);
    await prefs.setString(_ollamaModelKey, _ollamaModel);
    await refreshStatus();
  }

  Future<void> setCloudProvider(CloudProvider provider) async {
    final selection = ++_cloudSelection;
    final key = await _readKey(provider);
    final prefs = await SharedPreferences.getInstance();
    if (selection != _cloudSelection) return;

    _cloudProvider = provider;
    _cloudModel = provider.defaultModel;
    _cloudKey = key;
    _statusRequest++;
    notifyListeners();

    await Future.wait([
      prefs.setString(_cloudProviderKey, provider.id),
      prefs.setString(_cloudModelKey, provider.defaultModel),
    ]);
    if (selection == _cloudSelection) await refreshStatus();
  }

  Future<void> setCloudModel(String model) async {
    final prefs = await SharedPreferences.getInstance();
    if (_cloudProvider == CloudProvider.custom) {
      _customModel = model.trim();
      notifyListeners();
      await prefs.setString(_customModelKey, _customModel);
      await refreshStatus();
      return;
    }
    _cloudModel = model;
    notifyListeners();
    await prefs.setString(_cloudModelKey, model);
  }

  /// Saves the custom service's address, trimmed.
  Future<void> setCustomBaseUrl(String url) async {
    _customBaseUrl = url.trim();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customBaseUrlKey, _customBaseUrl);
    await refreshStatus();
  }

  Future<void> setCloudKey(String key) async {
    _cloudKey = key.trim();
    notifyListeners();

    final name = 'api_key_${_cloudProvider.id}';
    if (_cloudKey.isEmpty) {
      await _secure.delete(key: name);
    } else {
      await _secure.write(key: name, value: _cloudKey);
    }
    await refreshStatus();
  }

  /// Re-ask the platform, for a reader returning from iOS Settings having just
  /// switched Apple Intelligence on.
  Future<void> refreshPlatformLlm() async {
    _platformLlm = await PlatformLlmBackend.availability(refresh: true);
    notifyListeners();
  }

  Future<void> setLocalModel(String id) async {
    _localModelId = id;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localModelKey, id);
    await refreshStatus();
  }

  Future<void> refreshStatus() async {
    // Construct the backend once so the status check and the warm-up act on the
    // same instance/config.
    final request = ++_statusRequest;
    final active = backend;
    final status = await active.checkStatus();
    if (request != _statusRequest) return;
    _status = status;
    notifyListeners();

    // When Ollama is the reachable backend, warm its model now — on app start,
    // on selecting Ollama, and after editing host/model — so the user's first
    // question streams from a loaded model instead of triggering the cold-start
    // connection drop. Fire-and-forget; it must never block the UI.
    if (active is OllamaBackend && (_status?.available ?? false)) {
      unawaited(active.warmUp());
    }
  }
}
