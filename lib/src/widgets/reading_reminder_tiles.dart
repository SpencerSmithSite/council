import 'dart:async';

import 'package:flutter/material.dart';

import '../services/reading_reminders.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';

/// The daily reading-plan reminder: a switch, and the time once it is on.
/// In Settings ▸ Home and in the sheet a plan's menu on Home opens
/// ([showReadingReminderSheet]), over the same preferences
/// ([ReadingReminderSettings], shared with the Apple app).
///
/// Turning it on asks to show notifications (Android 13 and later). Where
/// Council's notifications are off in the system's settings the switch
/// stays off and says where to turn them on: an instruction, which Settings
/// keeps, rather than an explanatory footer, which it doesn't.
class ReadingReminderTiles extends StatefulWidget {
  const ReadingReminderTiles({super.key});

  @override
  State<ReadingReminderTiles> createState() => _ReadingReminderTilesState();
}

class _ReadingReminderTilesState extends State<ReadingReminderTiles>
    with WidgetsBindingObserver {
  ReadingReminderSettings? _settings;

  /// Council's notifications are off in the system's settings.
  bool _denied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the system's settings, where the reader may just have
  /// allowed (or stopped) notifications.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final settings = await ReadingReminderSettings.load();
    final denied =
        settings.enabled && !await ReadingReminders.instance.allowed();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _denied = denied;
    });
  }

  Future<void> _turn(bool on) async {
    var allowed = true;
    if (on) allowed = await ReadingReminders.instance.requestPermission();
    await ReadingReminderSettings.setEnabled(on && allowed);
    unawaited(ReadingReminders.instance.reschedule());
    if (!mounted) return;
    setState(() {
      _settings = ReadingReminderSettings(
          enabled: on && allowed,
          minutes:
              _settings?.minutes ?? ReadingReminderSettings.defaultMinutes);
      _denied = on && !allowed;
    });
  }

  Future<void> _pickTime() async {
    final minutes =
        _settings?.minutes ?? ReadingReminderSettings.defaultMinutes;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      helpText: 'Remind me at',
    );
    if (picked == null) return;
    final chosen = picked.hour * 60 + picked.minute;
    await ReadingReminderSettings.setMinutes(chosen);
    unawaited(ReadingReminders.instance.reschedule());
    if (!mounted) return;
    setState(() => _settings = ReadingReminderSettings(
        enabled: _settings?.enabled ?? false, minutes: chosen));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = _settings;
    final on = (settings?.enabled ?? false) && !_denied;
    final minutes = settings?.minutes ?? ReadingReminderSettings.defaultMinutes;
    final time = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile.adaptive(
          secondary: Icon(AppIcons.reminder),
          title: const Text('Reading Plan Reminder'),
          value: on,
          onChanged: settings == null ? null : _turn,
        ),
        if (_denied)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              'Notifications for Council are off. Turn them on in '
              'Settings › Apps › Council › Notifications.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cautionColor(theme.brightness)),
            ),
          )
        else ...[
          if (on)
            ListTile(
              leading: Icon(AppIcons.time),
              title: const Text('Time'),
              trailing: Text(time.format(context),
                  style: theme.textTheme.bodyLarge
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              onTap: _pickTime,
            ),
          const ReadingReminderOutlookLine(),
        ],
      ],
    );
  }
}

/// Says while the reminder is off that it is for a reading plan, and that one
/// has to be begun first; and while it is on, when none comes today
/// ([ReadingReminderOutlook]). The switch was taken for a reminder of
/// everything on Home, and with no plan begun it sat there on and no
/// reminder ever came (issue 330). Empty when one comes today.
class ReadingReminderOutlookLine extends StatelessWidget {
  const ReadingReminderOutlookLine({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder(
      valueListenable: ReadingReminders.instance.outlook,
      builder: (context, outlook, _) {
        final line = outlook?.line(DateTime.now());
        if (line == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(line,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        );
      },
    );
  }
}

/// The reminder from a plan's menu on Home: the same tiles as Settings, in a
/// sheet of their own.
Future<void> showReadingReminderSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Reading Plan Reminder',
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            const ReadingReminderTiles(),
          ],
        ),
      ),
    ),
  );
}
