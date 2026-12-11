import 'package:council/src/screens/ai_backend_screen.dart';
import 'package:council/src/services/inference/cloud_backend.dart';
import 'package:council/src/services/inference/inference_provider.dart';
import 'package:council/src/services/inference/platform_llm_backend.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The API key settings, with five providers across one segmented control, at
/// the narrowest phone Council supports. An overflow is the failure: Flutter
/// throws during paint, which fails the test that pumped it.
void main() {
  setUp(() {
    PlatformLlmBackend.debugSetAvailability(const PlatformLlmAvailability(
        PlatformLlmState.notEligible, 'No.'));
  });
  tearDown(() => PlatformLlmBackend.debugSetAvailability(null));

  Future<InferenceProvider> show(WidgetTester tester, CloudProvider provider,
      {double width = 320, double textScale = 1.0}) async {
    SharedPreferences.setMockInitialValues({
      'inference_backend': 'cloud',
      'cloud_provider': provider.id,
      'cloud_custom_url': 'https://enclave.example.ai/v1',
    });
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final inference = InferenceProvider();
    await tester.runAsync(inference.load);
    await tester.pumpWidget(ChangeNotifierProvider<InferenceProvider>.value(
      value: inference,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const AiBackendScreen(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return inference;
  }

  for (final provider in CloudProvider.values) {
    testWidgets('${provider.label} settings fit a 320 px phone',
        (tester) async {
      await show(tester, provider);
      expect(find.text('Custom'), findsOneWidget);
      expect(find.text('Address'),
          provider == CloudProvider.custom ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('custom settings fit at large text', (tester) async {
    await show(tester, CloudProvider.custom, textScale: 1.6);
  });

  testWidgets('the custom service asks for an address, a key and a model',
      (tester) async {
    await show(tester, CloudProvider.custom, width: 400);
    expect(find.text('Address'), findsOneWidget);
    expect(find.text('API key (optional)'), findsOneWidget);
    expect(find.text('Model'), findsOneWidget);
    expect(find.textContaining('Create a key at'), findsNothing);
  });
}
