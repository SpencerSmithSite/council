import 'package:council/src/services/inference/local_model_backend.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which processor a downloaded model runs on.
///
/// On Windows, asking any model a question crashed the app: the engine tried
/// the graphics chip first, and LiteRT-LM 0.14's graphics path takes the
/// process down on Windows rather than throwing, so its own fall-back to the
/// processor never got the chance to run. These pin the two rules that replace
/// that: Windows uses the processor, and anywhere else a crash on the graphics
/// chip is remembered so it only happens once.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// A fresh guard reads what the last one left behind, the way the next
  /// launch of the app would.
  LocalModelAccelerator relaunch({bool isWindows = false}) =>
      LocalModelAccelerator(isWindows: isWindows);

  group('choose', () {
    test('Windows always gets the processor', () {
      expect(
        LocalModelAccelerator.choose(
            isWindows: true, graphicsCrashedHere: false),
        PreferredBackend.cpu,
      );
    });

    test("elsewhere the engine's default, graphics chip first", () {
      expect(
        LocalModelAccelerator.choose(
            isWindows: false, graphicsCrashedHere: false),
        isNull,
      );
    });

    test('the processor after a crash on the graphics chip', () {
      expect(
        LocalModelAccelerator.choose(
            isWindows: false, graphicsCrashedHere: true),
        PreferredBackend.cpu,
      );
    });
  });

  group('on Windows', () {
    test('never arms the guard, since it never tries the graphics chip',
        () async {
      final guard = relaunch(isWindows: true);
      expect(await guard.starting(), PreferredBackend.cpu);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LocalModelAccelerator.pendingKey), isNull);
    });
  });

  group('elsewhere', () {
    test('an answer that dies on the graphics chip moves the device to the '
        'processor', () async {
      expect(await relaunch().starting(), isNull);
      // The app dies here: finished() is never called.

      final next = relaunch();
      expect(await next.starting(), PreferredBackend.cpu);
      expect(await next.graphicsCrashedHere(), isTrue);

      // And stays there.
      await next.finished(succeeded: true, ranOn: PreferredBackend.cpu);
      expect(await relaunch().starting(), PreferredBackend.cpu);
    });

    test('an answer that ends, even in an error, is not a crash', () async {
      final guard = relaunch();
      await guard.starting();
      await guard.finished(succeeded: false);
      expect(await relaunch().starting(), isNull);
      expect(await relaunch().graphicsCrashedHere(), isFalse);
    });

    test('once the graphics chip has answered, a later unfinished answer '
        'does not count against it', () async {
      final guard = relaunch();
      await guard.starting();
      await guard.finished(succeeded: true, ranOn: PreferredBackend.gpu);

      // The reader quits mid-answer some other day.
      await relaunch().starting();
      expect(await relaunch().starting(), isNull);
      expect(await relaunch().graphicsCrashedHere(), isFalse);
    });

    test('an answer the engine quietly ran on the processor proves nothing '
        'about the graphics chip', () async {
      final guard = relaunch();
      await guard.starting();
      await guard.finished(succeeded: true, ranOn: PreferredBackend.cpu);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LocalModelAccelerator.provenKey), isNull);
    });
  });
}
