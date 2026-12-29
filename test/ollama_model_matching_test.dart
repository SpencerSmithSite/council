import 'package:council/src/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('matches exact names and implicit latest without guessing tags', () {
    const installed = [
      'qwen3:4b',
      'qwen3.5:latest',
      'gemma:latest',
      'registry:5000/team/gemma:latest',
    ];
    expect(OllamaService.matchingModel('qwen3:4b', installed), 'qwen3:4b');
    expect(OllamaService.matchingModel('qwen3', installed), isNull);
    expect(OllamaService.matchingModel('qwen', installed), isNull);
    expect(OllamaService.matchingModel('gemma:8b', installed), isNull);
    expect(OllamaService.matchingModel('gemma', installed), 'gemma:latest');
    expect(OllamaService.matchingModel('registry:5000/team/gemma', installed),
        'registry:5000/team/gemma:latest');
  });
}
