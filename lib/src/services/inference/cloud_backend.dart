import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../util/stream_lines.dart';
import 'inference_backend.dart';
import 'reasoning_filter.dart';

/// A cloud provider the user holds their own API key for.
///
/// There is no official Anthropic (or Google) SDK for Dart, so these speak the
/// REST APIs directly. The wire formats differ enough that each provider gets
/// its own request builder and stream decoder.
enum CloudProvider {
  anthropic(
    id: 'anthropic',
    label: 'Claude',
    endpoint: 'https://api.anthropic.com/v1/messages',
    defaultModel: 'claude-opus-4-8',
    models: ['claude-opus-4-8', 'claude-sonnet-5', 'claude-haiku-4-5'],
    keyUrl: 'https://console.anthropic.com/settings/keys',
  ),
  openai(
    id: 'openai',
    label: 'ChatGPT',
    endpoint: 'https://api.openai.com/v1/chat/completions',
    defaultModel: 'gpt-4o',
    models: ['gpt-4o', 'gpt-4o-mini'],
    keyUrl: 'https://platform.openai.com/api-keys',
  ),
  gemini(
    id: 'gemini',
    label: 'Gemini',
    endpoint: 'https://generativelanguage.googleapis.com/v1beta/models',
    defaultModel: 'gemini-2.0-flash',
    models: ['gemini-2.0-flash', 'gemini-1.5-pro'],
    keyUrl: 'https://aistudio.google.com/app/apikey',
  ),
  xai(
    id: 'xai',
    label: 'Grok',
    endpoint: 'https://api.x.ai/v1/chat/completions',
    defaultModel: 'grok-2-latest',
    models: ['grok-2-latest'],
    keyUrl: 'https://console.x.ai',
  ),

  /// Any other service that speaks OpenAI's chat completions API (Maple AI,
  /// OpenRouter, Together, LM Studio and the like), at an address the reader
  /// enters. Its address and model are stored separately
  /// ([InferenceProvider.customBaseUrl], [InferenceProvider.customModel]),
  /// since nothing about them can be known in advance.
  custom(
    id: 'custom',
    label: 'Custom',
    endpoint: '',
    defaultModel: '',
    models: [],
    keyUrl: '',
  );

  const CloudProvider({
    required this.id,
    required this.label,
    required this.endpoint,
    required this.defaultModel,
    required this.models,
    required this.keyUrl,
  });

  final String id;
  final String label;
  final String endpoint;
  final String defaultModel;
  final List<String> models;

  /// Where the user goes to create a key — shown in Settings. Empty for a
  /// custom service: only the reader knows where theirs is.
  final String keyUrl;

  /// Whether requests and replies take OpenAI's chat completions shape.
  bool get isOpenAiCompatible =>
      this == openai || this == xai || this == custom;

  static CloudProvider fromId(String id) =>
      CloudProvider.values.firstWhere((p) => p.id == id,
          orElse: () => CloudProvider.anthropic);

  /// The chat completions URL for the address a reader typed, or null if it
  /// isn't an http(s) address with a host.
  ///
  /// Services document their address in different ways, so all of these are
  /// taken as the same thing: `https://api.example.com/v1`, the same with a
  /// trailing slash, and the full `https://api.example.com/v1/chat/completions`.
  /// Plain http is allowed for a server on this machine or the local network
  /// (Maple's proxy, LM Studio).
  ///
  /// A query in the address (some services want `?api-version=…`) stays at the
  /// end, after the part added here. A fragment means nothing to a server and
  /// is dropped.
  static Uri? customEndpoint(String base) =>
      _customUrl(base, '/chat/completions');

  /// The model list URL for the address a reader typed (`GET …/models`).
  static Uri? customModelsUrl(String base) => _customUrl(base, '/models');

  /// The server the address names, as `scheme://host:port`, or null if it
  /// isn't an address. A saved key is only ever sent to the one it was
  /// entered for.
  static String? customOrigin(String base) {
    final uri = _customUrl(base, '');
    return uri == null ? null : '${uri.scheme}://${uri.host}:${uri.port}';
  }

  static Uri? _customUrl(String base, String added) {
    final uri = Uri.tryParse(base.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    String trimmed(String path) => path.replaceFirst(RegExp(r'/+$'), '');
    var path = trimmed(uri.path);
    const suffix = '/chat/completions';
    if (path.toLowerCase().endsWith(suffix)) {
      path = trimmed(path.substring(0, path.length - suffix.length));
    }
    return uri.replace(path: '$path$added').removeFragment();
  }
}

class CloudBackend implements InferenceBackend {
  final CloudProvider provider;
  final String model;
  final String apiKey;

  /// The address the reader entered for a custom service, as typed; empty for
  /// the four named providers.
  final String baseUrl;

  final http.Client Function() _client;

  CloudBackend({
    required this.provider,
    required this.model,
    required this.apiKey,
    this.baseUrl = '',
    http.Client Function()? client,
  }) : _client = client ?? http.Client.new;

  @override
  String get id => provider.id;

  @override
  String get displayName => name;

  bool get _isCustom => provider == CloudProvider.custom;

  /// The host questions are sent to, named in the privacy disclosure.
  String get host => _isCustom
      ? CloudProvider.customEndpoint(baseUrl)?.host ?? ''
      : Uri.parse(provider.endpoint).host;

  /// What messages call the service: the provider's product name, or for a
  /// custom service its host ("enclave.trymaple.ai"), which is the one thing
  /// the reader is sure to recognise. "Your provider" until an address is
  /// entered.
  String get name {
    if (!_isCustom) return provider.label;
    return host.isEmpty ? 'Your provider' : host;
  }

  @override
  String get description {
    if (!_isCustom) {
      return 'Uses your own ${provider.label} API key. Questions and the '
          'retrieved passages are sent to $host, where '
          "${provider.label}'s own privacy policy and data-retention terms "
          'apply — not this app\'s. Council cannot control how long they keep '
          'your questions or what they do with them.';
    }
    final destination = host.isEmpty ? 'the provider you set up' : host;
    return 'Uses an OpenAI-compatible service you set up. Questions and the '
        'retrieved passages are sent to $destination, where that provider\'s '
        'own privacy policy and data-retention terms apply — not this app\'s. '
        'Council cannot control how long they keep your questions or what they '
        'do with them.';
  }

  /// Explicitly not private: this is the one backend that leaves the device.
  @override
  bool get isPrivate => false;

  /// Cloud models have very large context windows, so retrieval can be far
  /// more generous here than with an on-device model. A custom service gets
  /// less: it may be a smaller open model, or a server on this machine with a
  /// short context, which would refuse or silently cut a 60,000-character
  /// prompt.
  @override
  int get contextBudgetChars => _isCustom ? 24000 : 60000;

  /// A custom service needs an address and a model instead of a key, and its
  /// key is optional: a server on this machine (LM Studio, say) may not ask
  /// for one.
  @override
  Future<BackendStatus> checkStatus() async {
    if (_isCustom) {
      if (CloudProvider.customEndpoint(baseUrl) == null) {
        return const BackendStatus.unavailable(
          'No address for your OpenAI-compatible provider. Add one in '
          'Settings.',
        );
      }
      if (model.trim().isEmpty) {
        return BackendStatus.unavailable(
          'No model chosen for $name. Choose one in Settings.',
        );
      }
      return BackendStatus.available(
        apiKey.trim().isEmpty ? 'Using $name' : 'Using your $name key',
      );
    }
    if (apiKey.trim().isEmpty) {
      return BackendStatus.unavailable(
        'No ${provider.label} API key saved. Add one in Settings.',
      );
    }
    return BackendStatus.available('Using your ${provider.label} key');
  }

  /// The fixed list for a named provider; for a custom service, what it lists
  /// (none if it can't be reached).
  @override
  Future<List<String>> availableModels() async {
    if (!_isCustom) return provider.models;
    try {
      return await listModels();
    } on InferenceException {
      return const [];
    }
  }

  /// A custom service's models, from `GET …/models` (OpenAI's
  /// `{"data":[{"id":…}]}`), sorted. Throws an [InferenceException] that says
  /// what went wrong, for Settings' connection test. Ten seconds.
  Future<List<String>> listModels() async {
    final url = CloudProvider.customModelsUrl(baseUrl);
    if (url == null) {
      throw const InferenceException(
          'Enter an address starting with http:// or https://, such as '
          'https://api.example.com/v1.');
    }
    final client = _client();
    final http.Response response;
    try {
      response = await client.get(url, headers: {
        if (apiKey.trim().isNotEmpty) 'Authorization': 'Bearer $apiKey',
      }).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw InferenceException('$name did not respond within ten seconds.');
    } catch (_) {
      throw InferenceException(
          'Could not reach $name. Check the address and your connection.');
    } finally {
      client.close();
    }
    if (response.statusCode == 404) {
      throw const InferenceException(
          "Nothing was found at that address. Check it ends where the "
          "service's API begins (often /v1).");
    }
    if (response.statusCode != 200) {
      throw InferenceException(
          _describeError(response.statusCode, response.body));
    }
    List<String>? ids;
    try {
      final decoded = jsonDecode(response.body);
      final data = decoded is Map ? decoded['data'] : null;
      if (data is List) {
        ids = [
          for (final entry in data)
            if (entry is Map && entry['id'] is String && entry['id'] != '')
              entry['id'] as String,
        ];
      }
    } on FormatException {
      // Not JSON: reported below.
    }
    if (ids == null) {
      throw InferenceException(
          '$name answered, but not with an OpenAI-style model list. Check the '
          "address ends where the service's API begins (often /v1).");
    }
    return ids..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Uri _uri() {
    if (_isCustom) return CloudProvider.customEndpoint(baseUrl)!;
    if (provider == CloudProvider.gemini) {
      // Gemini puts the model in the path.
      return Uri.parse(
        '${provider.endpoint}/$model:streamGenerateContent?alt=sse',
      );
    }
    return Uri.parse(provider.endpoint);
  }

  Map<String, String> _headers() {
    final headers = {'Content-Type': 'application/json'};
    switch (provider) {
      case CloudProvider.anthropic:
        headers['x-api-key'] = apiKey;
        headers['anthropic-version'] = '2023-06-01';
      case CloudProvider.openai:
      case CloudProvider.xai:
        headers['Authorization'] = 'Bearer $apiKey';
      case CloudProvider.custom:
        // Optional: a server on this machine may not ask for one.
        if (apiKey.trim().isNotEmpty) {
          headers['Authorization'] = 'Bearer $apiKey';
        }
      case CloudProvider.gemini:
        // Never in the address, where Google's examples put it: addresses end
        // up in error messages and logs, and a key has no business in either.
        headers['x-goog-api-key'] = apiKey;
    }
    return headers;
  }

  String _body(String prompt, String? system) {
    switch (provider) {
      case CloudProvider.anthropic:
        return jsonEncode({
          'model': model,
          // Required by the Messages API, unlike the OpenAI-shaped providers.
          'max_tokens': 4096,
          if (system != null) 'system': system,
          'messages': [
            {'role': 'user', 'content': prompt},
          ],
          'stream': true,
          // Deliberately no temperature/top_p/top_k: current Claude models
          // reject sampling parameters with a 400.
        });

      case CloudProvider.openai:
      case CloudProvider.xai:
      case CloudProvider.custom:
        return jsonEncode({
          'model': model,
          'messages': [
            if (system != null) {'role': 'system', 'content': system},
            {'role': 'user', 'content': prompt},
          ],
          'stream': true,
        });

      case CloudProvider.gemini:
        return jsonEncode({
          if (system != null)
            'systemInstruction': {
              'parts': [
                {'text': system}
              ]
            },
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': prompt}
              ]
            }
          ],
        });
    }
  }

  /// Pull the incremental text out of one decoded SSE payload.
  ///
  /// Null for anything of another shape, whatever it is. A custom service can
  /// send what it likes, and an unexpected event is one to skip rather than a
  /// type error in the middle of an answer.
  String? _extractDelta(Object? data) {
    if (data is! Map) return null;
    String? text(Object? value) => value is String ? value : null;
    switch (provider) {
      case CloudProvider.anthropic:
        if (data['type'] != 'content_block_delta') return null;
        final delta = data['delta'];
        if (delta is Map && delta['type'] == 'text_delta') {
          return text(delta['text']);
        }
        return null;

      case CloudProvider.openai:
      case CloudProvider.xai:
      case CloudProvider.custom:
        final choices = data['choices'];
        if (choices is! List || choices.isEmpty) return null;
        final choice = choices.first;
        final delta = choice is Map ? choice['delta'] : null;
        return delta is Map ? text(delta['content']) : null;

      case CloudProvider.gemini:
        final candidates = data['candidates'];
        if (candidates is! List || candidates.isEmpty) return null;
        final candidate = candidates.first;
        final content = candidate is Map ? candidate['content'] : null;
        final parts = content is Map ? content['parts'] : null;
        if (parts is! List || parts.isEmpty) return null;
        final part = parts.first;
        return part is Map ? text(part['text']) : null;
    }
  }

  /// How long to wait for the provider to start answering, and then for each
  /// further piece of the answer.
  ///
  /// Neither had a bound, and the shape of the failure is worse than a slow
  /// request: a network that completes the TCP handshake and then swallows the
  /// request — a captive portal, a proxy that has decided to hold the
  /// connection — left the await waiting forever. Nothing downstream could
  /// recover, because the code that clears the loading flag only runs when this
  /// stream ends, so the spinner spun and the composer stayed disabled until the
  /// app was killed.
  ///
  /// The second bound is on inactivity, not on total length: an answer is
  /// allowed to take as long as it likes so long as it is still arriving. All
  /// four providers send keep-alive events during a pause, so a minute of
  /// complete silence is a stalled connection rather than a model thinking.
  static const _firstByteTimeout = Duration(seconds: 60);
  static const _idleTimeout = Duration(seconds: 60);

  /// A custom service's answer has reasoning removed, as Ollama's has: the
  /// open models such services host (DeepSeek R1, Qwen 3) may think out loud
  /// in `<think>` markers. The named providers never do.
  @override
  Stream<String> generate({required String prompt, String? system}) {
    if (!_isCustom) return _stream(prompt, system);
    if (CloudProvider.customEndpoint(baseUrl) == null) {
      return Stream.error(const InferenceException(
          'No address for your OpenAI-compatible provider. Add one in '
          'Settings.'));
    }
    return ReasoningFilter.strip(_stream(prompt, system));
  }

  Stream<String> _stream(String prompt, String? system) async* {
    final request = http.Request('POST', _uri())
      ..headers.addAll(_headers())
      ..body = _body(prompt, system);

    final client = _client();
    try {
      final response = await client.send(request).timeout(
            _firstByteTimeout,
            onTimeout: () => throw InferenceException(
                '$name did not respond within a minute. Check your '
                'connection and try again.'),
          );

      if (response.statusCode != 200) {
        final body = await response.stream
            .bytesToString()
            .timeout(_firstByteTimeout, onTimeout: () => '');
        throw InferenceException(_describeError(response.statusCode, body));
      }

      // All four providers stream Server-Sent Events; chunk boundaries do not
      // respect line boundaries, so lines are reassembled before parsing. The
      // buffering this file used to do inline now lives in [wholeLines], which
      // the Ollama path needs too — and was missing.
      final bytes = response.stream.timeout(
        _idleTimeout,
        onTimeout: (sink) => sink.addError(InferenceException(
            'The answer from $name stopped arriving partway '
            'through. Check your connection and ask again.')),
      );
      await for (final raw in wholeLines(bytes.transform(utf8.decoder))) {
        final line = raw.trim();
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;

        try {
          final text = _extractDelta(jsonDecode(payload));
          if (text != null && text.isNotEmpty) yield text;
        } on FormatException {
          // Keep-alives and comments are not JSON; ignore them.
        }
      }
    } finally {
      client.close();
    }
  }

  String _describeError(int status, String body) {
    // Surface the provider's own message when it sends one — it is almost
    // always more useful than a status code.
    try {
      final decoded = jsonDecode(body);
      final error = decoded is Map ? decoded['error'] : null;
      final message = decoded is Map
          ? (error is Map ? error['message'] : null) ?? decoded['message']
          : null;
      if (message is String && message.isNotEmpty) {
        return '$name: $message';
      }
    } on FormatException {
      // fall through
    }

    return switch (status) {
      401 || 403 => '$name rejected the API key. Check it in Settings.',
      404 => '$name does not recognise the model "$model".',
      429 => '$name rate limit reached. Try again shortly.',
      _ => '$name request failed (HTTP $status).',
    };
  }

  @override
  void dispose() {}
}
