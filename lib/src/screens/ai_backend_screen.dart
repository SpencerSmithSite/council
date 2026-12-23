import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/inference/cloud_backend.dart';
import '../services/inference/cloud_consent.dart';
import '../services/inference/inference_backend.dart';
import '../services/inference/inference_provider.dart';
import '../services/device_storage.dart';
import '../services/inference/local_model_backend.dart';
import '../services/inference/local_model_downloads.dart';
import '../services/inference/local_model_upgrade.dart';
import '../services/inference/platform_llm_backend.dart';
import '../services/ollama_service.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';

/// Choose and configure how answers are generated.
///
/// The app is offline-first, so the default is no AI at all and every option
/// states plainly whether it sends anything off the device.
class AiBackendScreen extends StatelessWidget {
  const AiBackendScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final inference = context.watch<InferenceProvider>();
    final top = MediaQuery.of(context).padding.top;

    // Full-bleed like the Settings screen it is pushed from: a scrolling large
    // title with a floating round back button rather than a solid app bar.
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.only(
                  // Held to the Quiet measure on a wide window.
                  left: quietExtraInset(MediaQuery.sizeOf(context).width),
                  right: quietExtraInset(MediaQuery.sizeOf(context).width),
                  
                  bottom: 16 + MediaQuery.of(context).padding.bottom),
              children: [
                const LargeTitle('AI Backend'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _StatusBanner(inference: inference),
                      const SizedBox(height: 16),

                      // First when the device has one. It needs no host, no
                      // key and no download, so for a reader who qualifies it
                      // is the shortest route from "no AI" to a grounded
                      // answer — and it is the only generating backend that
                      // keeps the app's own privacy claim intact.
                      if (inference.offersPlatformLlm) ...[
                        _Option(
                          id: PlatformLlmBackend.backendId,
                          title: const PlatformLlmBackend().displayName,
                          subtitle: const PlatformLlmBackend().description,
                          icon: Icons.auto_awesome_outlined,
                          selected: inference.backendId ==
                              PlatformLlmBackend.backendId,
                        ),
                        if (!inference.platformLlmReady)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: _PlatformLlmNotice(inference: inference),
                          ),
                        const SizedBox(height: 12),
                      ],

                      _Option(
                        id: 'none',
                        title: 'No AI — search only',
                        subtitle:
                            'Browse and search the library. Nothing is '
                            'generated and nothing leaves your device.',
                        icon: Icons.menu_book_outlined,
                        selected: inference.backendId == 'none',
                      ),
                      const SizedBox(height: 12),

                      // Offered wherever the engine runs, built-in model or
                      // not: Apple Intelligence is a reason to default to it,
                      // not a reason to withhold a model the reader may prefer.
                      if (inference.offersLocalModel) ...[
                        _Option(
                          id: LocalModelBackend.backendId,
                          title: 'Download a local model',
                          subtitle:
                              'A one-time download that then runs entirely on '
                              'this device, with no account and no key. You '
                              'choose the size — from '
                              '${LocalModelChoice.all.first.approximateSize} '
                              'upward.',
                          icon: Icons.download_outlined,
                          selected: inference.backendId ==
                              LocalModelBackend.backendId,
                        ),
                        if (inference.backendId == LocalModelBackend.backendId)
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: LocalModelSettings(),
                          ),
                        const SizedBox(height: 12),
                      ] else ...[
                        // Said rather than hidden. A device that cannot run one
                        // is exactly where a missing option looks like a bug,
                        // and a reader who downloaded a model before this was
                        // gated properly still has the file — hiding the
                        // section would leave them half a gigabyte they can
                        // neither use nor reclaim.
                        const _LocalModelUnavailable(),
                        const SizedBox(height: 12),
                      ],

                      _Option(
                        id: 'ollama',
                        title: 'Ollama',
                        subtitle:
                            'A model running on this machine, or on another '
                            'one you can reach over your network or VPN.',
                        icon: Icons.dns_outlined,
                        selected: inference.backendId == 'ollama',
                      ),
                      if (inference.backendId == 'ollama')
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: _OllamaSettings(),
                        ),
                      const SizedBox(height: 12),

                      _Option(
                        id: 'cloud',
                        title: 'Your own API key',
                        subtitle: 'Claude, ChatGPT, Gemini, Grok or any '
                            'OpenAI-compatible service, billed to your own '
                            'account.',
                        icon: Icons.vpn_key_outlined,
                        selected: inference.backendId == 'cloud',
                      ),
                      if (inference.backendId == 'cloud')
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: _CloudSettings(),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: top + 8,
            left: ChromeMetrics.edgeInset,
            child: FloatingBubble(
              icon: AppIcons.back,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final InferenceProvider inference;

  const _StatusBanner({required this.inference});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LocalModelDownloads.instance,
        builder: _build,
      );

  Widget _build(BuildContext context, Widget? _) {
    final status = inference.status;
    if (status == null) return const SizedBox.shrink();
    // "Not downloaded yet" in red, above a card showing it downloading, reads
    // as a failure. The card below says how far it has got.
    if (!status.available &&
        inference.backendId == LocalModelBackend.backendId &&
        LocalModelDownloads.instance.isRunning(inference.localModel.id)) {
      return const SizedBox.shrink();
    }

    final ok = status.available;
    final scheme = Theme.of(context).colorScheme;

    // The tint carries the state and the theme; the icon and the hairline carry
    // the attention. Filling the card with saturated red read as an alert
    // pasted over the chosen theme rather than part of it — and every one of
    // these is a condition the reader can fix, not a failure.
    final accent = ok ? scheme.primary : scheme.error;
    return Card(
      color: ok ? scheme.secondaryContainer : scheme.errorContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: accent.withValues(alpha: 0.45)),
      ),
      child: ListTile(
        leading: Icon(ok ? Icons.check_circle : Icons.error_outline,
            color: accent),
        title: Text(
          status.detail ?? (ok ? 'Ready' : 'Not available'),
          style: TextStyle(
            color: ok ? scheme.onSecondaryContainer : scheme.onErrorContainer,
          ),
        ),
        trailing: IconButton(
          icon: const Icon(Icons.refresh),
          color: accent,
          tooltip: 'Re-check',
          onPressed: inference.refreshStatus,
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;

  const _Option({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: () => context.read<InferenceProvider>().setBackend(id),
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        isThreeLine: true,
        trailing: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          color: selected ? Theme.of(context).colorScheme.primary : null,
        ),
      ),
    );
  }
}

class _OllamaSettings extends StatefulWidget {
  const _OllamaSettings();

  @override
  State<_OllamaSettings> createState() => _OllamaSettingsState();
}

class _OllamaSettingsState extends State<_OllamaSettings> {
  late final TextEditingController _host;
  late final TextEditingController _model;

  /// Models the host reported on the last successful test, or null before a
  /// test has run. Once populated, the free-text model field is replaced by a
  /// dropdown of exactly what the server actually has pulled — no more guessing
  /// the name and getting a silent "model not found".
  List<String>? _models;
  bool _testing = false;

  /// Which test is the latest.
  int _tests = 0;
  String? _testMessage;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    final inference = context.read<InferenceProvider>();
    _host = TextEditingController(text: inference.ollamaHost);
    _model = TextEditingController(text: inference.ollamaModel);
  }

  @override
  void dispose() {
    _host.dispose();
    _model.dispose();
    super.dispose();
  }

  /// Verify the host and pull its list of models, then hand the choice to a
  /// dropdown. Persists the host so a warm-up and status check run against it.
  Future<void> _test() async {
    final inference = context.read<InferenceProvider>();
    final host = _host.text.trim();
    final test = ++_tests;

    setState(() {
      _testing = true;
      _testMessage = null;
    });

    // Persist the typed host before probing, so the rest of the app (status
    // banner, warm-up) is testing the same address the user just entered.
    await inference.setOllama(host: host);
    if (!mounted) return;

    final service = OllamaService(baseUrl: host);
    final reachable = await service.isAvailable();
    final models = reachable ? await service.getModels() : <String>[];

    // An answer about one address says nothing about the next: a later test,
    // or an address saved elsewhere meanwhile, has made this one out of date.
    if (!mounted || test != _tests) return;
    if (inference.ollamaHost != host) {
      setState(() => _testing = false);
      return;
    }

    if (!reachable) {
      setState(() {
        _testing = false;
        _testOk = false;
        _models = null;
        _testMessage =
            'Could not reach Ollama at $host. Check it is running and the '
            'address is correct.';
      });
      return;
    }

    if (models.isEmpty) {
      setState(() {
        _testing = false;
        _testOk = false;
        _models = const [];
        _testMessage = 'Connected, but no models are installed. Pull one, e.g. '
            '"ollama pull llama3.2".';
      });
      return;
    }

    // Keep the current model if the server actually has it (matching the exact
    // tag, or a bare name like "llama3.2" against "llama3.2:latest").
    //
    // Otherwise leave it unset rather than selecting the first one for them.
    // Picking a model on someone's behalf is how the old default caused
    // trouble: the app looks configured, and the choice that decides the
    // quality of every answer was made by a sort order.
    final current = _model.text.trim();
    final chosen = current.isEmpty
        ? null
        : models.contains(current)
            ? current
            : models.firstWhere((m) => m.startsWith(current),
                orElse: () => '');

    if (chosen != null && chosen.isNotEmpty) {
      _model.text = chosen;
      await inference.setOllama(model: chosen);
    } else {
      _model.clear();
      await inference.setOllama(model: '');
    }
    if (!mounted || test != _tests) return;

    setState(() {
      _testing = false;
      _testOk = true;
      _models = models;
      _testMessage = chosen != null && chosen.isNotEmpty
          ? 'Connected — ${models.length} '
              'model${models.length == 1 ? '' : 's'} available.'
          : 'Connected — ${models.length} '
              'model${models.length == 1 ? '' : 's'} found. Now choose one '
              'below.';
    });
  }

  /// Guidance for the host field, which differs by platform for a reason the
  /// user cannot be expected to infer.
  ///
  String get _hostHelp =>
      'e.g. http://localhost:11434, or a machine on your network or VPN.';

  @override
  Widget build(BuildContext context) {
    final inference = context.watch<InferenceProvider>();
    final scheme = Theme.of(context).colorScheme;
    final models = _models;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _host,
            decoration: InputDecoration(
              labelText: 'Host',
              helperText: _hostHelp,
              helperMaxLines: 4,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _test(),
          ),
          const SizedBox(height: 12),

          // Before a successful test the model is free text — you may know the
          // name before the host is reachable. After a test it becomes a
          // dropdown of exactly what the server reported.
          if (models != null && models.isNotEmpty)
            DropdownButtonFormField<String>(
              // Unset until the reader picks, unless a previous choice is
              // still installed. An empty dropdown is the honest state after a
              // first connection, and it is what makes the next step obvious.
              initialValue: models.contains(inference.ollamaModel)
                  ? inference.ollamaModel
                  : null,
              hint: const Text('Choose a model'),
              decoration: const InputDecoration(
                labelText: 'Model',
                border: OutlineInputBorder(),
              ),
              items: models
                  .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                  .toList(),
              onChanged: (value) {
                if (value != null) inference.setOllama(model: value);
              },
            )
          else
            TextField(
              controller: _model,
              decoration: const InputDecoration(
                labelText: 'Model',
                helperText: 'Leave this blank — connect first, then pick from '
                    'the models the host reports.',
                helperMaxLines: 2,
                border: OutlineInputBorder(),
              ),
              onSubmitted: (value) => inference.setOllama(model: value),
            ),
          const SizedBox(height: 12),

          FilledButton.tonal(
            onPressed: _testing ? null : _test,
            child: _testing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                // Named for both halves of what it does: the button is the
                // step between typing a host and having a model to choose, and
                // calling it only "test" hid that the list comes from here.
                : const Text('Test Connection + Pull models'),
          ),

          if (_testMessage != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _testOk ? Icons.check_circle : Icons.error_outline,
                  size: 18,
                  color: _testOk ? scheme.primary : scheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _testMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _testOk ? scheme.onSurface : scheme.error,
                        ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _CloudSettings extends StatefulWidget {
  const _CloudSettings();

  @override
  State<_CloudSettings> createState() => _CloudSettingsState();
}

/// For a custom (OpenAI-compatible) service the fields come in the order
/// they are needed: its address, then the key (optional), then the model,
/// which can be typed or, once a connection test has listed the service's
/// models, chosen from them, as Ollama's is.
class _CloudSettingsState extends State<_CloudSettings> {
  final _key = TextEditingController();
  bool _obscured = true;

  /// What the key being typed is for: the provider on screen as it was typed
  /// and, for a custom service, the server its address named, or null when
  /// the key was typed before the address.
  ({CloudProvider provider, String? origin})? _typedFor;

  late final TextEditingController _address;
  late final TextEditingController _model;
  String? _addressError;

  /// Models the custom service listed on the last successful test, or null
  /// before one has succeeded.
  List<String>? _models;
  bool _testing = false;
  String? _testMessage;
  bool _testOk = false;

  /// Bumped by each test, so a slow one that finishes after a newer one
  /// started doesn't overwrite it.
  int _testGeneration = 0;

  /// The [privacyNoticesDismissedKey] entry for the card below: one for every
  /// provider, as its words are about all of them.
  static const _warningKey = 'cloud:terms';

  /// Whether the reader has dismissed the card; null until read, when it is
  /// left out rather than flashed in and then taken away.
  bool? _warningDismissed;

  @override
  void initState() {
    super.initState();
    final inference = context.read<InferenceProvider>();
    _address = TextEditingController(text: inference.customBaseUrl);
    _model = TextEditingController(text: inference.customModel);
    // Open on the service's models when an address is already saved.
    if (inference.cloudProvider == CloudProvider.custom &&
        CloudProvider.customEndpoint(inference.customBaseUrl) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _test(byItself: true);
      });
    }
    SharedPreferences.getInstance().then((prefs) {
      final dismissed =
          prefs.getStringList(privacyNoticesDismissedKey) ?? const [];
      if (mounted) {
        setState(() => _warningDismissed = dismissed.contains(_warningKey));
      }
    });
  }

  Future<void> _dismissWarning() async {
    setState(() => _warningDismissed = true);
    final prefs = await SharedPreferences.getInstance();
    final dismissed =
        prefs.getStringList(privacyNoticesDismissedKey) ?? const <String>[];
    if (!dismissed.contains(_warningKey)) {
      await prefs.setStringList(
          privacyNoticesDismissedKey, [...dismissed, _warningKey]);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _address.dispose();
    _model.dispose();
    super.dispose();
  }

  /// The key being typed goes, and so does any test under way, when the reader
  /// chooses another provider: a key typed for one is never offered to the
  /// next.
  Future<void> _choose(CloudProvider provider) async {
    _key.clear();
    _typedFor = null;
    setState(() {
      _testGeneration++;
      _testing = false;
    });
    final inference = context.read<InferenceProvider>();
    await inference.setCloudProvider(provider);
    if (mounted &&
        provider == CloudProvider.custom &&
        inference.cloudProvider == provider &&
        _address.text.trim() == inference.customBaseUrl) {
      unawaited(_test(byItself: true));
    }
  }

  /// Whether the key being typed, if there is one, was typed for [provider],
  /// and for a custom service for the server at [address]. If not it is
  /// cleared, and the reader told to enter one again.
  bool _typedKeyIsFor(CloudProvider provider, String address) {
    final typedFor = _typedFor;
    if (_key.text.trim().isEmpty ||
        typedFor == null ||
        typedFor.provider == provider &&
            (provider != CloudProvider.custom ||
                typedFor.origin == null ||
                typedFor.origin == CloudProvider.customOrigin(address))) {
      return true;
    }
    _key.clear();
    _typedFor = null;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(typedFor.provider == provider
          ? 'The key you typed was for the address before this one, so it was '
              'not used. Enter one for this address if it needs it.'
          : 'The key you typed was for ${typedFor.provider.label}, so it was '
              'not used. Enter it again for ${provider.label}.'),
    ));
    return false;
  }

  /// Validates and saves the typed address (and a typed model), then lists
  /// the service's models with the key being typed, or the saved one.
  ///
  /// [byItself] when the screen runs it rather than the reader: then only the
  /// saved address and the key saved for it are used, since nobody has said
  /// that what is being typed should be sent anywhere.
  Future<void> _test({bool byItself = false}) async {
    final inference = context.read<InferenceProvider>();
    final address = byItself ? inference.customBaseUrl : _address.text.trim();
    if (byItself && CloudProvider.customEndpoint(address) == null) return;
    if (CloudProvider.customEndpoint(address) == null) {
      setState(() => _addressError = _badAddress);
      return;
    }
    if (!byItself && !_typedKeyIsFor(CloudProvider.custom, address)) return;
    final typedKey = byItself ? '' : _key.text.trim();
    final generation = ++_testGeneration;
    // Whether another test, another provider or leaving has overtaken this one.
    bool overtaken() => !mounted || generation != _testGeneration;
    setState(() {
      _addressError = null;
      _testing = true;
      _testMessage = null;
    });
    if (!byItself) _address.text = address;
    final moved = address != inference.customBaseUrl;
    if (moved) {
      final saved = await _saveAddress(address);
      if (overtaken()) return;
      if (!saved) {
        setState(() => _testing = false);
        return;
      }
    }
    final typedModel = _model.text.trim();
    if ((_models == null || _models!.isEmpty) &&
        typedModel != inference.customModel) {
      await inference.setCustomModel(typedModel);
    }
    if (overtaken()) return;

    final active = inference.backend;
    // Only the custom service's own key, and only for the address it was
    // saved with.
    final savedKey = active is CloudBackend &&
            active.provider == CloudProvider.custom &&
            active.baseUrl == address
        ? active.apiKey
        : '';
    final probe = CloudBackend(
      provider: CloudProvider.custom,
      model: '',
      apiKey: typedKey.isNotEmpty ? typedKey : savedKey,
      baseUrl: address,
    );
    List<String>? found;
    String? failure;
    try {
      found = await probe.listModels();
    } on InferenceException catch (e) {
      failure = e.message;
    }
    if (overtaken()) return;

    if (found == null) {
      setState(() {
        _testing = false;
        _testOk = false;
        _models = null;
        _testMessage = failure;
      });
      return;
    }
    if (found.isEmpty) {
      setState(() {
        _testing = false;
        _testOk = true;
        _models = const [];
        _testMessage = "Connected, but the service listed no models. Type the "
            "model's name below.";
      });
      return;
    }

    // Keep the stored model if the service has it; otherwise leave it unset
    // for the reader to choose rather than picking by sort order.
    final current = _model.text.trim();
    final chosen = found.contains(current) ? current : null;
    final count = '${found.length} model${found.length == 1 ? '' : 's'}';
    if (chosen == null && !moved && current.isNotEmpty) {
      // The same service as before, so the model they chose there stands.
      // Some services answer to names they don't list, and this test also
      // runs by itself when the screen opens.
      setState(() {
        _testing = false;
        _testOk = true;
        _models = found;
        _testMessage = 'Connected — $count available. "$current" is not one '
            'of them: choose another below if it has stopped answering.';
      });
      return;
    }
    _model.text = chosen ?? '';
    if ((chosen ?? '') != inference.customModel) {
      await inference.setCustomModel(chosen ?? '');
    }
    if (overtaken()) return;
    setState(() {
      _testing = false;
      _testOk = true;
      _models = found;
      _testMessage = chosen != null
          ? 'Connected — $count available.'
          : 'Connected — $count found. Now choose one below.';
    });
  }

  static const _badAddress =
      'Enter an address starting with https:// (or http:// for this '
      'computer or your network), such as https://api.example.com/v1.';

  /// Saves the custom service's address, telling the reader if that removed
  /// the key saved for the old one. False, with the reason shown, if it
  /// couldn't be saved.
  Future<bool> _saveAddress(String address) async {
    try {
      final keyRemoved =
          await context.read<InferenceProvider>().setCustomBaseUrl(address);
      if (keyRemoved && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Your saved key was not for this address, so it was '
              'removed. Enter one for this address if it needs it.'),
        ));
      }
      return true;
    } catch (e) {
      debugPrint('[ai] could not save the address: $e');
      if (mounted) {
        setState(() => _addressError = 'The key saved for the old address '
            'could not be removed, so the address was not changed. Try again.');
      }
      return false;
    }
  }

  /// Saves the key being typed. For a custom service the address on screen is
  /// saved with it, because that is the service the key is for, and a key is
  /// never saved without one.
  Future<void> _saveKey() async {
    final inference = context.read<InferenceProvider>();
    final key = _key.text.trim();
    // An empty field is not a request to delete: Remove is for that.
    if (key.isEmpty) return;
    FocusScope.of(context).unfocus();
    // The one on screen now, whatever is chosen while this is stored.
    final provider = inference.cloudProvider;
    final address = _address.text.trim();
    final isCustom = provider == CloudProvider.custom;
    if (isCustom && CloudProvider.customEndpoint(address) == null) {
      setState(() => _addressError = _badAddress);
      return;
    }
    if (!_typedKeyIsFor(provider, address)) return;
    if (isCustom && address != inference.customBaseUrl) {
      // What the last test found was at the old address.
      setState(() {
        _testGeneration++;
        _testing = false;
        _testMessage = null;
        _models = null;
      });
    }
    final stored =
        await _storeKey(key, provider, address: isCustom ? address : null);
    // Not one typed since, for whatever is chosen now.
    if (stored && _key.text.trim() == key) {
      _key.clear();
      _typedFor = null;
    }
  }

  /// Stores [key] for [provider], the current one unless named (empty removes
  /// the saved one), with the custom service's [address] where it is for that,
  /// saying so if it fails.
  Future<bool> _storeKey(String key, CloudProvider provider,
      {String? address}) async {
    final inference = context.read<InferenceProvider>();
    try {
      if (address != null) {
        await inference.setCustomService(address, key);
      } else {
        await inference.setCloudKey(key, provider: provider);
      }
      return mounted;
    } catch (e) {
      debugPrint('[ai] could not change the saved key: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(key.isEmpty
              ? 'The key could not be removed. Try again.'
              : inference.hasCloudKey
                  ? 'The key could not be saved on this device. Try again.'
                  : 'The key could not be saved on this device, and there is '
                      'no saved key now. Try again.'),
        ));
      }
      return false;
    }
  }

  Widget _customAddress(BuildContext context) {
    return TextField(
      controller: _address,
      keyboardType: TextInputType.url,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: 'Address',
        hintText: 'https://api.example.com/v1',
        helperText: 'Any service with an OpenAI-compatible API, such as Maple '
            'AI, OpenRouter or LM Studio. Use the API address from its '
            'documentation, which often ends in /v1.',
        helperMaxLines: 3,
        errorText: _addressError,
        errorMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
      onChanged: (_) {
        if (_addressError != null) setState(() => _addressError = null);
      },
      onSubmitted: (_) => _test(),
    );
  }

  Widget _customModel(BuildContext context, InferenceProvider inference) {
    final scheme = Theme.of(context).colorScheme;
    final models = _models;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (models != null && models.isNotEmpty)
          DropdownButtonFormField<String>(
            // Unset until the reader picks, unless the stored model is listed.
            initialValue: models.contains(inference.customModel)
                ? inference.customModel
                : null,
            isExpanded: true,
            hint: const Text('Choose a model'),
            decoration: const InputDecoration(
              labelText: 'Model',
              helperText: 'Models this service offers.',
              border: OutlineInputBorder(),
            ),
            items: models
                .map((m) => DropdownMenuItem(
                    value: m,
                    child: Text(m, overflow: TextOverflow.ellipsis)))
                .toList(),
            onChanged: (value) {
              if (value != null) {
                _model.text = value;
                inference.setCustomModel(value);
                // Drop the "Now choose one below" prompt once chosen.
                if (_testOk) {
                  setState(() => _testMessage =
                      'Connected — ${models.length} '
                      'model${models.length == 1 ? '' : 's'} available.');
                }
              }
            },
          )
        else
          TextField(
            controller: _model,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Model',
              helperText: "Test the connection to choose from the service's "
                  'models, or type the name it gives.',
              helperMaxLines: 2,
              border: OutlineInputBorder(),
            ),
            onSubmitted: (value) => inference.setCustomModel(value),
          ),
        const SizedBox(height: 12),
        FilledButton.tonal(
          onPressed: _testing ? null : _test,
          child: _testing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(models == null
                  ? 'Test connection + Load models'
                  : 'Refresh models'),
        ),
        if (_testMessage != null) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _testOk ? Icons.check_circle : Icons.error_outline,
                size: 18,
                color: _testOk ? scheme.primary : scheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _testMessage!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: _testOk ? scheme.onSurface : scheme.error,
                      ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final inference = context.watch<InferenceProvider>();
    final provider = inference.cloudProvider;
    final isCustom = provider == CloudProvider.custom;
    final caution = cautionColor(Theme.of(context).brightness);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<CloudProvider>(
              // The selected-segment checkmark ate enough width to wrap the
              // longest label ("ChatGPT") onto a second line; drop it, keep the
              // labels to one line, and give them a size that fits five across.
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                textStyle: const TextStyle(fontSize: 13),
                padding: const EdgeInsets.symmetric(horizontal: 4),
              ),
              segments: CloudProvider.values
                  .map((p) => ButtonSegment(
                        value: p,
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(p.label, maxLines: 1, softWrap: false),
                        ),
                      ))
                  .toList(),
              selected: {provider},
              onSelectionChanged: (selection) => _choose(selection.first),
            ),
          ),
          const SizedBox(height: 16),

          if (isCustom) ...[
            _customAddress(context),
            const SizedBox(height: 16),
          ] else ...[
            DropdownButtonFormField<String>(
              initialValue: provider.models.contains(inference.cloudModel)
                  ? inference.cloudModel
                  : provider.defaultModel,
              // Long model names shorten rather than overflow on a phone.
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Model',
                border: OutlineInputBorder(),
              ),
              items: provider.models
                  .map((m) => DropdownMenuItem(
                      value: m,
                      child: Text(m, overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  context.read<InferenceProvider>().setCloudModel(value);
                }
              },
            ),
            const SizedBox(height: 16),
          ],

          TextField(
            controller: _key,
            obscureText: _obscured,
            onChanged: (_) => _typedFor = (
              provider: provider,
              origin:
                  isCustom ? CloudProvider.customOrigin(_address.text) : null,
            ),
            decoration: InputDecoration(
              labelText: isCustom
                  ? (inference.hasCloudKey
                      ? 'Key saved — enter a new one to replace'
                      : 'API key (optional)')
                  : inference.hasCloudKey
                      ? '${provider.label} key saved — enter a new one to replace'
                      : '${provider.label} API key',
              helperText: isCustom
                  ? "Leave it empty if your service doesn't need one."
                  : null,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscured ? Icons.visibility : Icons.visibility_off,
                ),
                onPressed: () => setState(() => _obscured = !_obscured),
              ),
            ),
          ),
          if (provider.keyUrl.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Create a key at ${provider.keyUrl}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 12),

          Row(
            children: [
              FilledButton.tonal(
                onPressed: _saveKey,
                child: const Text('Save key'),
              ),
              if (inference.hasCloudKey) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _storeKey('', provider),
                  child: const Text('Remove'),
                ),
              ],
            ],
          ),

          if (isCustom) ...[
            const SizedBox(height: 16),
            _customModel(context, inference),
          ],

          // The one option that sends a reader's questions off the device,
          // the app's central promise reversed. A caution in amber, not the
          // error red (nothing is broken), to be read once and dismissed.
          if (_warningDismissed == false &&
              !(isCustom && isOwnNetworkAddress(inference.customBaseUrl))) ...[
            const SizedBox(height: 16),
            Card(
              color: caution.withValues(alpha: 0.10),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: caution.withValues(alpha: 0.45)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.cloud_upload_outlined,
                          size: 20, color: caution),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'With a cloud key, your questions and the passages '
                        'retrieved for them are sent to that provider. Every '
                        'other option keeps them on your device.\n\n'
                        'What happens to them after that is governed by that '
                        "provider's privacy policy and data-retention terms, "
                        'not by this app. Depending on your account and their '
                        'current terms, they may retain your questions, have '
                        'staff review them, or use them to train models. '
                        'Council cannot see, control, or undo any of that — '
                        'check the terms of whichever provider you use.',
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: 'Dismiss',
                      visualDensity: VisualDensity.compact,
                      onPressed: _dismissWarning,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Shown when the device supports the built-in model but cannot use it yet —
/// Apple Intelligence switched off, or its model still downloading.
///
/// Both are the reader's to fix and neither is permanent, which is why the row
/// stays selectable and this explains rather than disables. Hardware that can
/// never run it does not reach here: the option is not offered at all.
class _PlatformLlmNotice extends StatelessWidget {
  final InferenceProvider inference;

  const _PlatformLlmNotice({required this.inference});

  @override
  Widget build(BuildContext context) {
    final report = inference.platformLlm;
    if (report == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(report.detail,
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                // The reader fixes this in iOS Settings and comes back; without
                // a way to re-ask, the app would still be showing the stale
                // answer it cached at launch.
                TextButton(
                  onPressed: () => inference.refreshPlatformLlm(),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Check again'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Choose which small model to download, and download it.
///
/// Shows RAM rather than only disk, because RAM is what decides whether it
/// runs: the corpus vector index is already resident and the model has to fit
/// beside it.
///
/// Also shown in onboarding, under "Download a local model", as the Apple
/// app's onboarding shows its model sizes and Download under the choice.
class LocalModelSettings extends StatefulWidget {
  /// In onboarding the download was asked for by picking the option, so
  /// picking another size moves the download to it rather than being refused
  /// until it finishes, and the update switch is left for Settings.
  final bool inOnboarding;

  const LocalModelSettings({super.key, this.inOnboarding = false});

  @override
  State<LocalModelSettings> createState() => _LocalModelSettingsState();
}

class _LocalModelSettingsState extends State<LocalModelSettings> {
  final LocalModelDownloads _downloads = LocalModelDownloads.instance;
  String? _error;

  /// The selected model's download, which may have been started here, in
  /// onboarding or by a background upgrade.
  int? get _progress => _downloads
      .progressOf(context.read<InferenceProvider>().localModel.id);

  /// Bumped whenever the weights appear or disappear, to re-run the
  /// installed-check that decides which buttons this card shows.
  int _installChanged = 0;

  /// Held in a field rather than created in `build`, so the memory check runs
  /// once instead of on every rebuild — and, more importantly, so a rebuild
  /// mid-download does not restart it and flash the list back to a spinner.
  late final Future<List<({LocalModelTier tier, LocalModelChoice model})>>
      _tiers = LocalModelChoice.tiersHere();

  @override
  void initState() {
    super.initState();
    _downloads.addListener(_downloadsChanged);
  }

  /// Not cancelled when the card closes: the download belongs to the app,
  /// and carries on.
  @override
  void dispose() {
    _downloads.removeListener(_downloadsChanged);
    super.dispose();
  }

  int _seenGeneration = LocalModelDownloads.instance.generation;

  void _downloadsChanged() {
    if (!mounted) return;
    setState(() {
      if (_downloads.generation != _seenGeneration) {
        _seenGeneration = _downloads.generation;
        _installChanged++;
      }
    });
  }

  /// Free space, and whether this model fits in it.
  ///
  /// Not cached across rebuilds the way the memory probe is: free space is the
  /// one device fact that changes while the app is open — often because the
  /// reader has just gone to make room — so a stale answer would tell them
  /// their effort had not worked.
  Future<({bool room, int? freeMb})> _diskFor(LocalModelChoice choice) async {
    final free = await DeviceStorage.freeMb(models: true);
    return (room: await choice.fitsOnDisk(), freeMb: free);
  }

  static String _gb(int mb) => mb >= 1024
      ? '${(mb / 1024).toStringAsFixed(1)} GB'
      : '$mb MB';

  /// Downloads [choice], if [onlyIf] allows it and there is room.
  ///
  /// [stillWanted] is asked last, with nothing left to wait for before the
  /// download begins.
  Future<void> _download(LocalModelChoice choice,
      {Future<bool> Function()? onlyIf,
      bool Function()? stillWanted}) async {
    // Checked here as well as shown above, so the refusal holds however the
    // button was reached — and checked at the moment of pressing, because the
    // reader may have freed space since the screen was drawn. Through
    // startIf, so the card shows the download starting while they run.
    setState(() => _error = null);
    var roomy = true;
    final inference = context.read<InferenceProvider>();
    final started = await _downloads.startIf(choice, () async {
      if (onlyIf != null && !await onlyIf()) return false;
      roomy = await choice.fitsOnDisk();
      return roomy && (stillWanted?.call() ?? true);
    });
    if (started != null) {
      await started;
      await inference.refreshStatus();
      return;
    }
    if (!roomy) {
      final free = await DeviceStorage.freeMb(models: true);
      if (!mounted) return;
      setState(() => _error =
          'Not enough free space for ${choice.name}. It needs '
          '${choice.approximateSize} plus ${_gb(DeviceStorage.headroomMb)} '
          'to spare'
          '${free == null ? '' : ', and this device has ${_gb(free)} free'}.');
    }
  }

  /// Onboarding: make [id] the model and download it, stopping any other
  /// model's download. Picking a size under "Download a local model" is
  /// asking for that download, as picking the option is, so the size stays
  /// the reader's to change while one runs.
  ///
  /// Not conditional on a download already running: on the emulator, one
  /// switch in four found nothing running at that instant and so started
  /// nothing, leaving the new size selected with no download.
  Future<void> _switchDownload(Iterable<LocalModelChoice> offered, String id) async {
    final inference = context.read<InferenceProvider>();
    for (final running in _downloads.runningIds.toList()) {
      if (running != id) _downloads.cancel(running);
    }
    final next = offered.firstWhere((m) => m.id == id);
    // Selected before anything is awaited, so the card shows this size
    // starting at once instead of its Download button for the seconds the
    // checks take.
    final selecting = inference.setLocalModel(id);
    // The checks take a moment, and a reader trying the sizes out may have
    // moved to another by the end of them. That one has its own download.
    await _download(next,
        onlyIf: () async =>
            !await next.isInstalled() && await next.fitsThisDevice(),
        stillWanted: () => inference.localModel.id == id);
    await selecting;
  }

  /// Delete the weights, after asking.
  ///
  /// Confirmed rather than immediate because it is not undoable in any cheap
  /// sense: getting the model back means downloading it again, which is the
  /// half-gigabyte the reader was trying to reclaim.
  Future<void> _remove(LocalModelChoice choice) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${choice.name}?'),
        content: Text(
          'This frees about ${choice.approximateSize} on this device. '
          'Council will fall back to search-only answers until you choose '
          'another option, and getting the model back means downloading it '
          'again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await choice.uninstall();
      if (!mounted) return;
      setState(() {
        _installChanged++;
        _error = null;
      });
      context.read<InferenceProvider>().refreshStatus();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not remove ${choice.name}: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final inference = context.watch<InferenceProvider>();
    final selected = inference.localModel;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Two or three models, labelled by how they fit *this* device
            // rather than listed by size. Everything that fits is not a useful
            // list — on a workstation that is four entries an order of
            // magnitude apart with nothing saying which to pick.
            FutureBuilder<List<({LocalModelTier tier, LocalModelChoice model})>>(
              future: _tiers,
              builder: (context, snap) {
                final tiers = snap.data;
                if (tiers == null) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(),
                  );
                }
                // A radio group of one is a control that cannot be operated,
                // so a single choice is described rather than offered.
                if (tiers.length == 1) {
                  final only = tiers.first.model;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${only.name} · ${only.approximateSize}',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(only.note,
                          style: Theme.of(context).textTheme.bodyMedium),
                    ],
                  );
                }
                return RadioGroup<String>(
                  groupValue: selected.id,
                  // Not disabled by passing null — RadioGroup requires a
                  // handler — so the guard is inside: swapping models
                  // mid-download would leave the finished file attached to the
                  // wrong choice.
                  onChanged: (v) {
                    if (v == null || v == selected.id) return;
                    if (widget.inOnboarding) {
                      _switchDownload(tiers.map((t) => t.model), v);
                      return;
                    }
                    if (_downloads.anyRunning) return;
                    context.read<InferenceProvider>().setLocalModel(v);
                  },
                  child: Column(
                    children: [
                      for (final entry in tiers)
                        RadioListTile<String>(
                          value: entry.model.id,
                          contentPadding: EdgeInsets.zero,
                          title: TierTitle(
                              tier: entry.tier, model: entry.model),
                          subtitle: Text(entry.tier.rationale),
                          isThreeLine: true,
                        ),
                    ],
                  ),
                );
              },
            ),
            // Said plainly rather than by hiding the card: a reader whose
            // phone is under the floor should know that is why, not be left
            // with a download that fails later.
            FutureBuilder<bool>(
              future: selected.fitsThisDevice(),
              builder: (context, snap) {
                if (snap.data != false) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${selected.name} asks for more memory than this device '
                    'has. It would download and then fail to load — Ollama or '
                    'an API key will work here instead.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error),
                  ),
                );
              },
            ),
            // Disk is checked separately from memory and treated differently:
            // a reader can free space and try again, so the model stays
            // offered with its download blocked and the numbers shown, rather
            // than disappearing the way one that cannot fit in memory does.
            FutureBuilder<({bool room, int? freeMb})>(
              key: ValueKey('disk-${selected.id}-$_installChanged'),
              future: _diskFor(selected),
              builder: (context, snap) {
                final disk = snap.data;
                if (disk == null || disk.room) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Not enough free space for ${selected.name}: it needs '
                    '${selected.approximateSize} plus '
                    '${_gb(DeviceStorage.headroomMb)} to spare, and this '
                    'device has '
                    '${disk.freeMb == null ? "less" : _gb(disk.freeMb!)} '
                    'free. Free some up, or choose a smaller model.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            if (_progress != null) ...[
              LinearProgressIndicator(value: _progress! / 100),
              const SizedBox(height: 8),
              Text('Downloading ${selected.name}… $_progress%',
                  style: Theme.of(context).textTheme.bodySmall),
              if (widget.inOnboarding) ...[
                const SizedBox(height: 2),
                Text(
                  'It keeps going after you finish here, and Settings shows '
                  'how far it has got.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ] else
              FutureBuilder<bool>(
                // Keyed on the removal counter so deleting the weights
                // re-runs the check; without it the button would keep
                // reporting the model as installed until the screen is left.
                key: ValueKey('${selected.id}-$_installChanged'),
                future: selected.isInstalled(),
                builder: (context, snap) {
                  final installed = snap.data ?? false;
                  // Wrap, not Row: "Qwen 3 0.6B installed" beside "Remove"
                  // is wider than a narrow phone gives this card.
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed:
                            installed ? null : () => _download(selected),
                        icon: Icon(installed
                            ? Icons.check
                            : Icons.download_outlined),
                        label: Text(installed
                            ? '${selected.name} installed'
                            : 'Download ${selected.approximateSize}'),
                      ),
                      // Only once there is something to remove. Half a
                      // gigabyte the reader cannot account for or reclaim is
                      // not a reasonable thing to leave on their device.
                      if (installed)
                        TextButton.icon(
                          onPressed: () => _remove(selected),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Remove'),
                        ),
                    ],
                  );
                },
              ),
            if ((_error ?? _downloads.errorOf(selected.id)) != null) ...[
              const SizedBox(height: 8),
              Text((_error ?? _downloads.errorOf(selected.id))!,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12)),
            ],
            if (!widget.inOnboarding) const _KeepModelUpToDate(),
          ],
        ),
      ),
    );
  }
}

/// The switch for [LocalModelUpgrade], and a line saying what the last
/// upgrade did, so a model that changed under the reader is never a mystery.
class _KeepModelUpToDate extends StatefulWidget {
  const _KeepModelUpToDate();

  @override
  State<_KeepModelUpToDate> createState() => _KeepModelUpToDateState();
}

class _KeepModelUpToDateState extends State<_KeepModelUpToDate> {
  bool _enabled = true;
  String? _from;
  String? _to;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _enabled = prefs.getBool(LocalModelUpgrade.enabledKey) ?? true;
        _from = prefs.getString(LocalModelUpgrade.lastFromKey);
        _to = prefs.getString(LocalModelUpgrade.lastToKey);
      });
    });
  }

  Future<void> _set(bool value) async {
    setState(() => _enabled = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(LocalModelUpgrade.enabledKey, value);
  }

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _enabled,
          onChanged: _set,
          title: const Text('Keep the model up to date'),
          subtitle: const Text(
            'When a better model of the same size comes out, download it in '
            'the background on Wi-Fi and switch to it once it works. The '
            'current one keeps answering until then.',
          ),
        ),
        if (_from != null && _to != null)
          Text('Upgraded from $_from to $_to.', style: small),
      ],
    );
  }
}

/// The title line of a tier row: what it is for, then which model and how big.
///
/// The tier leads because it is the thing the reader is choosing between — a
/// parameter count is not a decision anyone can make unaided, and the same
/// weights are the "best answers" option on a phone and the "smaller and
/// faster" one on a workstation.
class TierTitle extends StatelessWidget {
  final LocalModelTier tier;
  final LocalModelChoice model;

  const TierTitle({super.key, required this.tier, required this.model});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highlight = tier == LocalModelTier.recommended;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                tier.label,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: highlight ? theme.colorScheme.primary : null,
                  fontWeight: highlight ? FontWeight.w600 : null,
                ),
              ),
            ),
          ],
        ),
        Text('${model.name} · ${model.approximateSize}',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Shown in place of the downloaded-model option on a device that cannot run
/// one.
///
/// Two jobs. It says why — specifically, because "a downloaded model needs a
/// 64-bit processor and this phone is 32-bit" is actionable where a missing
/// row is just confusing. And it offers to remove weights that are already
/// here, which is not hypothetical: the gate used to test the platform rather
/// than the architecture, so a reader could download half a gigabyte onto a
/// device that was never going to run it.
class _LocalModelUnavailable extends StatefulWidget {
  const _LocalModelUnavailable();

  @override
  State<_LocalModelUnavailable> createState() => _LocalModelUnavailableState();
}

class _LocalModelUnavailableState extends State<_LocalModelUnavailable> {
  int _removed = 0;
  String? _error;

  Future<void> _remove(LocalModelChoice choice) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${choice.name}?'),
        content: Text(
          'This frees about ${choice.approximateSize} on this device. It '
          'cannot run here, so nothing is lost by removing it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await choice.uninstall();
      if (!mounted) return;
      setState(() {
        _removed++;
        _error = null;
      });
      context.read<InferenceProvider>().refreshStatus();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not remove ${choice.name}: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final reason = LocalModelChoice.unsupportedReason;
    if (reason == null) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.download_outlined,
                  size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Downloaded models are not available on this device',
                  style: text.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('$reason Ollama or an API key will work here.',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),

          // Only if there is something to reclaim.
          FutureBuilder<List<LocalModelChoice>>(
            key: ValueKey(_removed),
            future: LocalModelChoice.installedHere(),
            builder: (context, snap) {
              final installed = snap.data ?? const <LocalModelChoice>[];
              if (installed.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 8),
                  for (final choice in installed)
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('${choice.name} is downloaded and unused',
                            style: text.bodySmall),
                        TextButton.icon(
                          onPressed: () => _remove(choice),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: Text(
                              'Remove and free ${choice.approximateSize}'),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),

          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: text.bodySmall?.copyWith(color: scheme.error)),
          ],
        ],
      ),
    );
  }
}
