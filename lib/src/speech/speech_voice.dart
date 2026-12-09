/// Read-aloud's voices, its engines and its two settings. The native Apple
/// app keeps the same keys (`ReadAloudSettings` in CouncilCore), so a reader's
/// speed carries across.
library;

import 'package:shared_preferences/shared_preferences.dart';

/// Where a voice comes from, which is how Settings groups them.
enum SpeechVoiceKind { onDevice, system, cloud }

/// A voice a reader can choose in Settings › Read aloud.
class SpeechVoice {
  /// Unique across engines: the engine's prefix, then its own id
  /// (`system:Microsoft Zira Desktop`).
  final String id;
  final String name;

  /// A short description under the name: quality and accent.
  final String detail;
  final SpeechVoiceKind kind;

  /// BCP 47, as `en-US`.
  final String language;

  const SpeechVoice({
    required this.id,
    required this.name,
    required this.detail,
    required this.kind,
    required this.language,
  });

  @override
  bool operator ==(Object other) => other is SpeechVoice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Something that can say a line of text in one of its voices.
abstract class SpeechEngine {
  /// The voices this engine offers now, best first.
  Future<List<SpeechVoice>> voices();

  /// Whether [voice] is one of this engine's.
  bool owns(SpeechVoice voice);

  /// Says [text] in [voice] at [rate] (1 is natural pace), completing once it
  /// has been said or [stop] has cut it short.
  Future<void> speak(String text, SpeechVoice voice, double rate);

  /// Stops whatever is being said at once.
  Future<void> stop();

  /// [text] will be asked for next: an engine that makes its own audio can
  /// start on it now, so there's no gap between sentences.
  void prepare(String text, SpeechVoice voice, double rate) {}
}

/// The reader's read-aloud choices, in shared preferences.
class ReadAloudSettings {
  static const voiceKey = 'read_aloud_voice';
  static const rateKey = 'read_aloud_rate';

  /// The speeds offered, as audiobook players offer them.
  static const rates = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
  static const defaultRate = 1.0;

  /// What a voice says when a reader tries it in Settings.
  static const sample =
      'Blessed is the man that walketh not in the counsel of the ungodly, '
      'but his delight is in the law of the Lord.';

  static Future<String?> voiceId() async =>
      (await SharedPreferences.getInstance()).getString(voiceKey);

  static Future<void> setVoiceId(String id) async =>
      (await SharedPreferences.getInstance()).setString(voiceKey, id);

  /// The saved speed, or 1 when there is none or it isn't one offered.
  static Future<double> rate() async {
    final saved = (await SharedPreferences.getInstance()).getDouble(rateKey);
    return saved != null && rates.contains(saved) ? saved : defaultRate;
  }

  static Future<void> setRate(double rate) async =>
      (await SharedPreferences.getInstance()).setDouble(rateKey, rate);

  /// "1×", "1.25×": how a speed is shown.
  static String label(double rate) {
    var text = rate.toStringAsFixed(2);
    text =
        text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return '$text×';
  }
}
