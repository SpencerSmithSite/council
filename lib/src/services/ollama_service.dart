import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../util/stream_lines.dart';
import 'inference/inference_backend.dart' show InferenceException;

class OllamaService {
  /// The installed spelling for an exact model or its implicit latest tag.
  static String? matchingModel(String name, List<String> installed) {
    if (name.isEmpty) return null;
    if (installed.contains(name)) return name;
    // A registry port can contain a colon before the final slash.
    if (name.split('/').last.contains(':')) return null;
    final latest = '$name:latest';
    return installed.contains(latest) ? latest : null;
  }

  final String baseUrl;
  final String defaultModel;

  /// How a request gets its HTTP client.
  ///
  /// A seam, so the streaming parse can be driven from a test against a
  /// hand-split response. The chunk boundaries are the whole point of that
  /// parse, and a test that cannot choose where they fall cannot check it.
  final http.Client Function() _clientFactory;

  /// How long to wait for an answer to begin, and then for each further piece
  /// of it. Generous, because a large model on a modest machine is slow to load
  /// and slow to read a long question ([preload] allows the same five
  /// minutes), but not endless: a host that goes to sleep mid-answer would
  /// otherwise leave Ask waiting until the reader gave up.
  final Duration firstByteTimeout;
  final Duration idleTimeout;

  OllamaService({
    this.baseUrl = 'http://localhost:11434',
    this.defaultModel = 'llama3.2',
    @visibleForTesting http.Client Function()? clientFactory,
    @visibleForTesting this.firstByteTimeout = const Duration(minutes: 5),
    @visibleForTesting this.idleTimeout = const Duration(minutes: 2),
  }) : _clientFactory = clientFactory ?? http.Client.new;

  /// Load the model into memory ahead of the first question.
  ///
  /// The first `/api/generate` after selecting Ollama can take tens of seconds
  /// while the server loads a multi-gigabyte model, and during that silent gap
  /// the connection is liable to be reset (notably by the Android emulator's
  /// NAT). Sending an empty-prompt request with a `keep_alive` makes *this*
  /// throwaway call pay the cold start, so the real question streams from a warm
  /// model. Best-effort: any failure here is swallowed because the real request
  /// will still run (and surface its own error if something is genuinely wrong).
  Future<void> preload({String? model}) async {
    try {
      await http
          .post(
            Uri.parse('$baseUrl/api/generate'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'model': model ?? defaultModel,
              'prompt': '',
              'stream': false,
              // Keep the model resident long enough to cover a session's first
              // few questions without reloading.
              'keep_alive': '30m',
            }),
          )
          .timeout(const Duration(minutes: 5));
    } catch (_) {
      // Warming is best-effort; the real request handles real failures.
    }
  }

  /// Whether an error looks like a connection dropped mid-handshake — the
  /// signature of a cold model load resetting the socket before any token is
  /// sent, rather than a genuine "server is down" failure.
  static bool _looksLikeColdStart(Object e) {
    if (e is SocketException) return true;
    final s = e.toString().toLowerCase();
    return s.contains('connection abort') ||
        s.contains('connection reset') ||
        s.contains('connection closed') ||
        s.contains('software caused') ||
        s.contains('connection terminated');
  }

  /// Check if Ollama is running
  Future<bool> isAvailable() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/api/tags'))
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }
  
  /// Get list of available models
  Future<List<String>> getModels() async {
    try {
      // The same five seconds isAvailable() uses. Without it a host that
      // accepts the connection and then stalls leaves the Test button in
      // Settings spinning with no ceiling.
      final response = await http
          .get(Uri.parse('$baseUrl/api/tags'))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final models = data['models'] as List;
        return models.map((m) => m['name'] as String).toList();
      }
      
      return [];
    } catch (e) {
      return [];
    }
  }
  
  /// Generate a response (non-streaming)
  Future<String> generate({
    required String prompt,
    String? system,
    String? model,
    double temperature = 0.7,
    int? numPredict,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/generate'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'model': model ?? defaultModel,
        'prompt': prompt,
        'system': system,
        'stream': false,
        'options': {
          'temperature': temperature,
          if (numPredict != null) 'num_predict': numPredict,
        },
      }),
    );
    
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data['response'] as String;
    } else {
      throw OllamaException('Failed to generate: ${response.statusCode}');
    }
  }
  
  static const _neverStarted = InferenceException(
      'Ollama did not start answering within five minutes. Check '
      'that it is still running, or choose a smaller model.');

  /// [body], given up on when it goes quiet: after [firstByteTimeout] before
  /// anything has arrived, since the headers can come long before the first
  /// word while a large model loads, and after [idleTimeout] from then on.
  ///
  /// A controller rather than an `async*`, which couldn't be cancelled while
  /// it waited: Stop has to end the request then too.
  Stream<List<int>> _paced(Stream<List<int>> body) {
    late final StreamController<List<int>> out;
    late final StreamSubscription<List<int>> chunks;
    Timer? quiet;
    var started = false;

    void wait() {
      quiet?.cancel();
      quiet = Timer(started ? idleTimeout : firstByteTimeout, () {
        out.addError(started
            ? const InferenceException(
                'The answer from Ollama stopped arriving partway through. '
                'Check that it is still running and ask again.')
            : _neverStarted);
        unawaited(chunks.cancel());
        unawaited(out.close());
      });
    }

    out = StreamController(
      onListen: () {
        wait();
        chunks = body.listen(
          (chunk) {
            started = true;
            wait();
            out.add(chunk);
          },
          onError: out.addError,
          onDone: () {
            quiet?.cancel();
            out.close();
          },
        );
      },
      onPause: () {
        quiet?.cancel();
        chunks.pause();
      },
      onResume: () {
        wait();
        chunks.resume();
      },
      onCancel: () {
        quiet?.cancel();
        // Not waited for: a connection that has stalled may never answer.
        unawaited(chunks.cancel());
      },
    );
    return out.stream;
  }

  /// Generate a response with streaming (for real-time display)
  Stream<String> generateStream({
    required String prompt,
    String? system,
    String? model,
    double temperature = 0.7,
  }) async* {
    final body = jsonEncode({
      'model': model ?? defaultModel,
      'prompt': prompt,
      'system': system,
      'stream': true,
      'keep_alive': '30m',
      'options': {
        'temperature': temperature,
      },
    });

    // A cold model load can reset the connection before the first token — the
    // failure a user hits when they ask before the model is resident. Retry a
    // few times, but only while nothing has been streamed yet, so a mid-answer
    // drop is never replayed as a duplicated response. Once the model is loaded
    // the next attempt streams immediately.
    const maxAttempts = 3;
    for (var attempt = 1;; attempt++) {
      final client = _clientFactory();
      var streamedAnything = false;
      try {
        final request = http.Request('POST', Uri.parse('$baseUrl/api/generate'))
          ..headers['Content-Type'] = 'application/json'
          ..body = body;
        final response = await client
            .send(request)
            .timeout(firstByteTimeout, onTimeout: () => throw _neverStarted);
        if (response.statusCode != 200) {
          throw OllamaException('Failed to generate: ${response.statusCode}');
        }

        // Whole lines, not whole chunks. A chunk boundary lands wherever the
        // socket put it; splitting each chunk on its own leaves two fragments
        // of one NDJSON object, both of which fail to parse and are skipped
        // below — silently dropping a word out of the middle of the answer.
        final lines =
            wholeLines(_paced(response.stream).transform(utf8.decoder));
        await for (final line in lines) {
          if (line.trim().isEmpty) continue;
          try {
            final data = jsonDecode(line);
            final piece = data['response'];
            if (piece is String && piece.isNotEmpty) {
              streamedAnything = true;
              yield piece;
            }
            if (data['done'] == true) return;
          } catch (_) {
            // A line that is genuinely not JSON. Now that lines arrive whole,
            // this no longer swallows half of a good one.
          }
        }
        return; // Stream ended without an explicit done flag.
      } catch (e) {
        final retriable = attempt < maxAttempts &&
            !streamedAnything &&
            _looksLikeColdStart(e);
        if (!retriable) rethrow;
        // Back off a little, then try again against a now-warmer model.
        await Future.delayed(Duration(seconds: 2 * attempt));
      } finally {
        client.close();
      }
    }
  }
  
  /// Generate with context (RAG-style)
  Future<GenerateResult> generateWithContext({
    required String query,
    required List<ContextPassage> passages,
    String? model,
    double temperature = 0.7,
  }) async {
    // Build system prompt
    final systemPrompt = buildSystemPrompt();
    
    // Build context from passages
    final contextBuilder = StringBuffer();
    contextBuilder.writeln('Relevant sources:');
    contextBuilder.writeln();
    
    for (int i = 0; i < passages.length; i++) {
      final passage = passages[i];
      contextBuilder.writeln('[${i + 1}] ${passage.source}');
      contextBuilder.writeln(passage.contextContent);
      contextBuilder.writeln();
    }
    
    // Build full prompt
    final fullPrompt = '''
$contextBuilder

User question: $query

Please answer the question using the provided sources. Include citations like [1], [2], etc. when referencing specific sources.
''';
    
    final response = await generate(
      prompt: fullPrompt,
      system: systemPrompt,
      model: model,
      temperature: temperature,
    );
    
    return GenerateResult(
      response: response,
      sources: passages.map((p) => p.source).toList(),
    );
  }
  
  /// The system prompt every backend is given, through [ChatPrompt].
  ///
  /// It holds the model to the sources it is handed. An earlier wording asked
  /// it to draw on "Church Fathers, councils, and confessions of faith" and to
  /// "be precise about dates and attributions", which reads to a model as an
  /// invitation to fill gaps from memory: answers then cited councils that none
  /// of their sources mention, under citation numbers that made the invention
  /// look checked. The app's claim is that every answer can be checked against
  /// the passages under it, so the model is told to say what those passages
  /// don't cover rather than supply it.
  ///
  /// The native Apple app has the same text (`ChatPrompt.systemPrompt`), held
  /// to it by shared/golden/prompts/prompts.json.
  String buildSystemPrompt() {
    return '''You are a research assistant for questions about the Bible and Christian theology. You answer only from the numbered sources given with each question, which are passages from the reader's own library.

Guidelines:
- Say only what the sources say. Don't add names, dates, quotations, councils, creeds or works from your own knowledge, even when you are sure of them.
- Cite the source behind each statement as [1], [2], etc. Use only the numbers you were given.
- Attribute a view to a source only if that source states it, and name its author and work as its heading gives them.
- If the sources answer only part of the question, answer that part and say what they leave out.
- If they don't address the question, say so plainly rather than answering from memory.
- Present the traditions in the sources fairly, and keep what a source says apart from your own summary of it.
- Keep the answer focused on the question.''';
  }
  
  /// Check model availability and pull if needed
  Future<bool> ensureModelAvailable(String modelName) async {
    final models = await getModels();
    
    if (models.any((m) => m.startsWith(modelName))) {
      return true;
    }
    
    // Try to pull the model
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/api/pull'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'name': modelName}),
      );
      
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }
}

class ContextPassage {
  /// Per-passage character budget for RAG context.
  ///
  /// Passage lengths are wildly uneven — most are a few hundred characters but
  /// the longest single unit is ~83 KB, which would blow a local model's
  /// context window on its own.
  static const int maxContextChars = 1500;

  final String source;
  final String content;
  final String? tradition;
  final String? date;

  ContextPassage({
    required this.source,
    required this.content,
    this.tradition,
    this.date,
  });

  /// [content] trimmed to [maxContextChars], cut at a word boundary so the
  /// model doesn't receive a truncated word.
  String get contextContent {
    if (content.length <= maxContextChars) return content;

    final clipped = content.substring(0, maxContextChars);
    final lastSpace = clipped.lastIndexOf(RegExp(r'\s'));
    final cut = lastSpace > maxContextChars ~/ 2 ? lastSpace : maxContextChars;

    return '${content.substring(0, cut).trimRight()}… [passage truncated]';
  }
}

class GenerateResult {
  final String response;
  final List<String> sources;
  
  GenerateResult({
    required this.response,
    required this.sources,
  });
}

class OllamaException implements Exception {
  final String message;
  
  OllamaException(this.message);
  
  @override
  String toString() => 'OllamaException: $message';
}