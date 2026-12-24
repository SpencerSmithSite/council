import 'package:shared_preferences/shared_preferences.dart';

/// Writes that something else depends on having happened.
extension PreferenceWrites on SharedPreferences {
  /// Runs [write] and throws unless it was stored.
  ///
  /// `SharedPreferences` takes each new value as stored before it has tried to
  /// store it. So after a failure what is really there is read again, or the
  /// next change would build on something that was never written.
  Future<void> store(
      Future<bool> Function(SharedPreferences prefs) write) async {
    Object? failure;
    try {
      if (await write(this)) return;
    } catch (error) {
      failure = error;
    }
    await reload();
    throw StateError('A setting could not be saved'
        '${failure == null ? '.' : ': $failure'}');
  }
}
