import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../preference_writes.dart';
import 'cloud_backend.dart';
import 'inference_backend.dart';
import 'local_model_backend.dart';
import 'local_model_upgrade.dart';
import 'ollama_backend.dart';
import 'platform_llm_backend.dart';

/// A saved key and, for a custom service, the server it was entered for
/// ([CloudProvider.customOrigin]).
typedef CustomKey = ({String? origin, String key});

/// A custom service's key as it is stored: the server on the first line, the
/// key on the next, in one secret, so that neither can be there without the
/// other. The Apple app's `CustomKey` is the same.
@visibleForTesting
String storedCustomKey(String origin, String key) => '$origin\n$key';

/// What [storedCustomKey] made, or null for a key saved alone, before the
/// server was kept with it.
@visibleForTesting
CustomKey? customKeyFrom(String stored) {
  final end = stored.indexOf('\n');
  return end < 0
      ? null
      : (origin: stored.substring(0, end), key: stored.substring(end + 1));
}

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

  /// Set when a custom key saved without its server ([CustomKey]) may be
  /// stored that no address is known for.
  static const _customKeyUnplacedKey = 'cloud_custom_key_unplaced';
  static const _localModelKey = 'local_model';

  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  /// [readKey] and [writeKey] stand in for the platform's key store in tests.
  /// Writing null deletes.
  InferenceProvider({
    Future<String?> Function(String name)? readKey,
    Future<void> Function(String name, String? value)? writeKey,
  })  : _secureRead = readKey ?? ((name) => _secure.read(key: name)),
        _secureWrite = writeKey ??
            ((name, value) => value == null
                ? _secure.delete(key: name)
                : _secure.write(key: name, value: value));

  final Future<String?> Function(String name) _secureRead;
  final Future<void> Function(String name, String? value) _secureWrite;

  static String _keyName(CloudProvider provider) => 'api_key_${provider.id}';

  String _backendId = 'none';
  String _ollamaHost = OllamaBackend.defaultHost;
  String _ollamaModel = OllamaBackend.defaultModel;
  CloudProvider _cloudProvider = CloudProvider.anthropic;
  String _cloudModel = CloudProvider.anthropic.defaultModel;
  String _cloudKey = '';

  /// The server [_cloudKey] was entered for, when it is a custom service's.
  String? _cloudKeyOrigin;
  String _customBaseUrl = '';
  String _customModel = '';
  String _localModelId = LocalModelChoice.recommended().id;

  BackendStatus? _status;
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
  bool get hasCloudKey => _usableKey.isNotEmpty;

  /// The key to send with a question. For a custom service it is compared with
  /// the address each time, so no order of changes can put one service's key
  /// beside another's address.
  String get _usableKey => _cloudProvider != CloudProvider.custom ||
          _cloudKeyOrigin == CloudProvider.customOrigin(_customBaseUrl)
      ? _cloudKey
      : '';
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
          apiKey: _usableKey,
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
    _useKey(await _readKey(_cloudProvider));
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
    final chosen = _localModelId;
    unawaited(LocalModelUpgrade.run(
      currentId: chosen,
      inUse: _backendId == LocalModelBackend.backendId,
      chosenId: () => _localModelId,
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

  /// The key saved for [provider], or an empty one: when there is none, or for
  /// a custom service when it was entered for another server than the one at
  /// the saved address. The address is an ordinary preference, which a restore
  /// or a failed write can leave behind the key.
  Future<CustomKey> _readKey(CloudProvider provider) async {
    try {
      final stored = await _secureRead(_keyName(provider)) ?? '';
      if (provider != CloudProvider.custom || stored.isEmpty) {
        return (origin: null, key: stored);
      }
      final origin = CloudProvider.customOrigin(_customBaseUrl);
      var saved = customKeyFrom(stored);
      if (saved == null) {
        // Saved alone, by an earlier version: for the address saved now, the
        // only one it can have been for. Not used until that is written down.
        final prefs = await SharedPreferences.getInstance();
        if (origin == null || (prefs.getBool(_customKeyUnplacedKey) ?? false)) {
          return _noKey;
        }
        saved = (origin: origin, key: stored);
        await _secureWrite(_keyName(provider), storedCustomKey(origin, stored));
      }
      return saved.origin == origin ? saved : _noKey;
    } catch (_) {
      // Keychain can be unavailable (locked device, unsupported platform);
      // treat that as "no key" rather than crashing the app.
      return _noKey;
    }
  }

  static const CustomKey _noKey = (origin: null, key: '');

  void _useKey(CustomKey key) {
    _cloudKey = key.key;
    _cloudKeyOrigin = key.origin;
  }

  Future<void> setBackend(String id) async {
    _backendId = id;
    _statusCheck++;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_backendKey, id);
    await refreshStatus();
  }

  Future<void> setOllama({String? host, String? model}) async {
    if (host != null) _ollamaHost = host.trim();
    if (model != null) _ollamaModel = model.trim();
    _statusCheck++;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ollamaHostKey, _ollamaHost);
    await prefs.setString(_ollamaModelKey, _ollamaModel);
    await refreshStatus();
  }

  /// Which switch of provider is the latest, so that a slower one finishing
  /// after it changes nothing.
  int _providerSwitch = 0;

  /// Moves on with every change to a saved key, so that one read before the
  /// change isn't used after it.
  int _keyChanges = 0;

  Future<CustomKey> _currentKey(CloudProvider provider) async {
    while (true) {
      final changes = _keyChanges;
      // In turn, since reading a key saved alone writes it again.
      final key = await _inTurn(() => _readKey(provider));
      if (changes == _keyChanges) return key;
    }
  }

  Future<void> setCloudProvider(CloudProvider provider) async {
    final switching = ++_providerSwitch;
    // Read before anything changes. The provider and its key move together:
    // one ahead of the other would send one service's key to another.
    final key = await _currentKey(provider);
    if (switching != _providerSwitch) return;
    _cloudProvider = provider;
    _cloudModel = provider.defaultModel;
    _useKey(key);
    _statusCheck++;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    if (switching != _providerSwitch) return;
    await prefs.setString(_cloudProviderKey, provider.id);
    await prefs.setString(_cloudModelKey, provider.defaultModel);
    await refreshStatus();
  }

  Future<void> setCloudModel(String model) async {
    final prefs = await SharedPreferences.getInstance();
    if (_cloudProvider == CloudProvider.custom) return setCustomModel(model);
    _cloudModel = model;
    notifyListeners();
    await prefs.setString(_cloudModelKey, model);
  }

  /// Saves the custom service's model, whichever provider is chosen now: what
  /// a connection test found belongs to that service even if the reader has
  /// moved on while it ran.
  Future<void> setCustomModel(String model) async {
    _customModel = model.trim();
    _statusCheck++;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customModelKey, _customModel);
    await refreshStatus();
  }

  /// Saves the custom service's address, trimmed. True when that removed the
  /// saved key.
  ///
  /// A key belongs to the service it was entered for, so moving to a different
  /// server ([CloudProvider.customOrigin]) removes it. A different path on the
  /// same server keeps it. A key saved alone, before its server was kept with
  /// it, goes too if there was no address to say which that was. The key goes
  /// first: if it can't be removed, or the address can't be saved, this throws
  /// and the address stays as it was.
  Future<bool> setCustomBaseUrl(String url) async {
    final removed = await _inTurn(() => _moveCustom(url.trim()));
    _statusCheck++;
    notifyListeners();
    await refreshStatus();
    return removed;
  }

  /// Saves the custom service's address and the [key] entered for it, with
  /// nothing able to come between the two. The key is stored with the server it
  /// is for, so a failure partway leaves an address with no key, never one with
  /// another's. Throws if either can't be stored.
  Future<void> setCustomService(String url, String key) async {
    final value = key.trim();
    const custom = CloudProvider.custom;
    try {
      await _inTurn(() async {
        final origin = CloudProvider.customOrigin(url);
        if (origin == null && value.isNotEmpty) throw _noServer;
        await _moveCustom(url.trim());
        await _secureWrite(_keyName(custom),
            origin == null || value.isEmpty ? null : storedCustomKey(origin, value));
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_customKeyUnplacedKey);
        _keyChanges++;
        if (_cloudProvider == custom) _useKey((origin: origin, key: value));
      });
    } finally {
      _statusCheck++;
      notifyListeners();
      await refreshStatus();
    }
  }

  /// Stores [address], first removing the saved key if it isn't known to be
  /// for the same server. True when that removed one. Run in turn.
  Future<bool> _moveCustom(String address) async {
    const custom = CloudProvider.custom;
    final before = CloudProvider.customOrigin(_customBaseUrl);
    final origin = CloudProvider.customOrigin(address);
    var removed = false;
    final prefs = await SharedPreferences.getInstance();
    if (before == null || before != origin) {
      try {
        final stored = await _secureRead(_keyName(custom)) ?? '';
        // Unless it is already for the server being moved to.
        removed = stored.isNotEmpty && customKeyFrom(stored)?.origin != origin;
        if (removed) await _secureWrite(_keyName(custom), null);
      } catch (_) {
        if (before != null) rethrow;
        // A device with no working key store can still use a service that
        // needs no key. Should there be a key after all, it isn't used.
        await prefs.store((prefs) => prefs.setBool(_customKeyUnplacedKey, true));
      }
      _keyChanges++;
      if (_cloudProvider == custom) _useKey(_noKey);
    }
    await prefs.store((prefs) => prefs.setString(_customBaseUrlKey, address));
    _customBaseUrl = address;
    if (!removed && _cloudProvider == custom && _cloudKey.isEmpty) {
      _useKey(await _readKey(custom));
    }
    return removed;
  }

  static final _noServer =
      StateError('A key needs the address of the service it is for.');

  /// The last change to a key or to the address one belongs to.
  Future<void> _keyChange = Future.value();

  /// Runs [change] once the ones before it are done, so removing the old
  /// address's key can't take a new one saved while it was looking.
  Future<T> _inTurn<T>(Future<T> Function() change) {
    final mine = _keyChange.then((_) => change());
    _keyChange = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  /// Saves [key] for [provider], the current one unless another is named;
  /// empty removes it. Throws, changing
  /// nothing, when the key store won't take it, so that the app never says a
  /// key is saved that will be gone at the next launch.
  Future<void> setCloudKey(String key, {CloudProvider? provider}) async {
    provider ??= _cloudProvider;
    final value = key.trim();
    final name = _keyName(provider);
    String? origin;
    await _inTurn(() async {
      final custom = provider == CloudProvider.custom;
      if (custom && value.isNotEmpty) {
        origin = CloudProvider.customOrigin(_customBaseUrl);
        if (origin == null) throw _noServer;
      }
      await _secureWrite(
          name,
          value.isEmpty
              ? null
              : custom
                  ? storedCustomKey(origin!, value)
                  : value);
      if (custom) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_customKeyUnplacedKey);
      }
    });
    _keyChanges++;
    // The reader may have gone on to another provider while it was stored.
    if (_cloudProvider == provider) {
      _useKey((origin: origin, key: value));
      _statusCheck++;
      notifyListeners();
      await refreshStatus();
    }
  }

  /// Re-ask the platform, for a reader returning from iOS Settings having just
  /// switched Apple Intelligence on.
  Future<void> refreshPlatformLlm() async {
    _platformLlm = await PlatformLlmBackend.availability(refresh: true);
    notifyListeners();
  }

  Future<void> setLocalModel(String id) async {
    _localModelId = id;
    _statusCheck++;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localModelKey, id);
    await refreshStatus();
  }

  /// Which status check is the latest. An unreachable host can take seconds
  /// to answer, and its result is no use once the reader has changed backend,
  /// so every change moves this on before it is stored.
  int _statusCheck = 0;

  Future<void> refreshStatus() async {
    final check = ++_statusCheck;
    // Construct the backend once so the status check and the warm-up act on the
    // same instance/config.
    final active = backend;
    final status = await active.checkStatus();
    if (check != _statusCheck) return;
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
