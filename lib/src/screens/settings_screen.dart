import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/daily_catechism.dart';
import '../services/daily_devotional.dart';
import '../services/database_service.dart';
import '../services/reading_reminders.dart';
import '../services/settings_provider.dart';
import '../services/inference/inference_provider.dart';
import '../services/updates/update_provider.dart';
import '../widgets/export_notes.dart';
import '../widgets/reading_reminder_tiles.dart';
import '../widgets/update_sheet.dart';
import '../theme/floating_controls.dart';
import '../theme/inset_group.dart';
import '../theme/themes.dart';
import '../theme/quiet_widgets.dart';
import 'ai_backend_screen.dart';
import 'onboarding_screen.dart';
import 'theme_screen.dart';
import 'browse_screen.dart';
import 'voice_screen.dart';
import '../speech/read_aloud_player.dart';
import '../speech/speech_voice.dart';
import '../services/packs/pack_provider.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<void> _resetAll(BuildContext context) async {
    final settings = context.read<SettingsProvider>();

    final confirmed = await showAdaptiveDialog<bool>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: const Text('Reset All Settings?'),
        content: const Text('This will reset all preferences to defaults.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (!context.mounted) return;
      final player = context.read<ReadAloudPlayer>();
      await settings.resetAll();
      player.rate = ReadAloudSettings.defaultRate;
      await ReadAloudSettings.setRate(ReadAloudSettings.defaultRate);
      await player.loadVoices();
    }
  }

  /// The name shown on the Theme row.
  static String _themeLabel(String id) => namedThemeById(id)?.label ?? 'Quiet';

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final top = MediaQuery.of(context).padding.top;

    // Full-bleed like the primary screens: a scrolling large title with a
    // floating round back button, rather than a solid bar bolted to the top —
    // the same Apple chrome the Read and Browse tabs use. The scaffold keeps
    // its themed background (this is a pushed route), so the content is never
    // stranded on black.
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
                const LargeTitle('Settings'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(children: _sections(context, settings)),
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

  List<Widget> _sections(BuildContext context, SettingsProvider settings) {
    final scheme = Theme.of(context).colorScheme;
    return [
          InsetGroup(
            header: 'Appearance',
            children: [
              ListTile(
                leading: Icon(AppIcons.theme),
                title: const Text('Theme'),
                trailing: _Value(_themeLabel(settings.themeId)),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ThemeScreen()),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          InsetGroup(
            header: 'Reading',
            children: [
              ListTile(
                leading: Icon(AppIcons.fontSize),
                title: const Text('Font Size'),
                trailing: _Value('${settings.fontScale.toStringAsFixed(1)}x',
                    chevron: false),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Slider.adaptive(
                  value: settings.fontScale,
                  min: 0.8,
                  max: 1.5,
                  divisions: 7,
                  label: '${settings.fontScale.toStringAsFixed(1)}x',
                  onChanged: settings.setFontScale,
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          const _HomeGroup(),

          const SizedBox(height: 22),

          const _ReadAloudGroup(),

          const SizedBox(height: 22),

          InsetGroup(
            header: 'Library',
            children: [
              ListTile(
                leading: Icon(AppIcons.manageContent),
                title: const Text('Manage content'),
                subtitle: Text(
                  context.watch<PackProvider>().installed.isEmpty
                      ? 'Add the church fathers and other collections'
                      : '${context.watch<PackProvider>().installed.length} '
                          'collection(s) installed',
                ),
                trailing: Icon(AppIcons.chevronRight),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const BrowseScreen()),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          InsetGroup(
            header: 'Your Notes',
            children: [
              Builder(
                builder: (context) => ListTile(
                  leading: Icon(AppIcons.export),
                  title: const Text('Export Notes, Highlights & Bookmarks'),
                  onTap: () =>
                      exportNotes(context, origin: originOf(context)),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          InsetGroup(
            header: 'AI Chat',
            children: [
              ListTile(
                leading: Icon(AppIcons.aiBackend),
                title: const Text('AI Backend'),
                subtitle: Text(
                    context.watch<InferenceProvider>().backend.displayName),
                trailing: Icon(AppIcons.chevronRight),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AiBackendScreen()),
                ),
              ),
              SwitchListTile.adaptive(
                secondary: Icon(AppIcons.citations),
                title: const Text('Show Citations'),
                value: settings.showCitations,
                onChanged: settings.setShowCitations,
                // Pinned to the theme accent so it matches the chosen theme.
                activeTrackColor: scheme.primary,
              ),
            ],
          ),

          const SizedBox(height: 22),

          const _UpdatesGroup(),

          const SizedBox(height: 28),

          // Two whole-app actions, iOS-style: centred text on their own cells.
          // "Show Onboarding" re-runs the welcome walkthrough; "Reset All
          // Settings" is destructive and drawn in the error colour.
          InsetGroup(
            children: [
              ListTile(
                title: Text(
                  'Show Onboarding',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.primary),
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                ),
              ),
              ListTile(
                title: Text(
                  'Reset All Settings',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
                onTap: () => _resetAll(context),
              ),
            ],
          ),

          const SizedBox(height: 32),

          const Center(child: _AboutFooter()),
    ];
  }
}

/// Whether to look for a newer Council, and the version this one is.
///
/// The version was not shown anywhere before, which made every bug report begin
/// with working out which build the reader had.
class _UpdatesGroup extends StatefulWidget {
  const _UpdatesGroup();

  @override
  State<_UpdatesGroup> createState() => _UpdatesGroupState();
}

class _UpdatesGroupState extends State<_UpdatesGroup> {
  @override
  void initState() {
    super.initState();
    // Only reads the installed version; it does not check the network.
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => context.read<UpdateProvider>().loadCurrentVersion());
  }

  Future<void> _checkNow() async {
    final updates = context.read<UpdateProvider>();
    await updates.check();
    if (!mounted) return;
    if (updates.release != null) {
      await UpdateSheet.show(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(updates.checkFailed
              ? 'Could not check for updates. Check your connection and try '
                  'again.'
              : 'Council is up to date.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final updates = context.watch<UpdateProvider>();
    final scheme = Theme.of(context).colorScheme;
    final version = updates.currentVersion;

    return InsetGroup(
      header: 'Updates',
      children: [
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.system_update_outlined),
          title: const Text('Check for updates automatically'),
          value: settings.autoCheckUpdates,
          onChanged: settings.setAutoCheckUpdates,
          // Pinned to the theme accent so it matches the chosen theme.
          activeTrackColor: scheme.primary,
        ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('Version'),
          subtitle: Text(version == null
              ? 'Reading…'
              : version.build == 0
                  ? version.name
                  : '${version.name} (build ${version.build})'),
          trailing: updates.busy
              ? const SizedBox(
                  width: 20, height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : TextButton(
                  onPressed: _checkNow,
                  child: const Text('Check now'),
                ),
        ),
      ],
    );
  }
}

/// The website's page listing every source in the catalogue, which the
/// library count links to.
final Uri _sourcesPage =
    Uri.parse('https://www.spencersmith.site/council/sources.html');

/// The app's name and tagline, and the library counts, read from the database
/// rather than hardcoded — the previous hardcoded figures had drifted well out
/// of date. The counts link to the website's Sources page: they count what is
/// installed here and the page lists the whole catalogue, so the two needn't
/// match, and nothing here says they do.
class _AboutFooter extends StatelessWidget {
  const _AboutFooter();

  @override
  Widget build(BuildContext context) {
    final linkStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        );

    return Column(
      children: [
        Text(
          'Council',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        Text(
          'Bible & Christian Theology Research',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        FutureBuilder<Map<String, dynamic>>(
          future: context.read<DatabaseService>().getStats(),
          builder: (context, snapshot) {
            if (!snapshot.hasData) return const SizedBox(height: 16);
            final stats = snapshot.data!;
            final sources = stats['sources'];
            return Semantics(
              link: true,
              hint: 'Opens the list of every source on the Council website',
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => launchUrl(_sourcesPage,
                    mode: LaunchMode.externalApplication),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$sources ${sources == 1 ? 'source' : 'sources'} · '
                        '${stats['content_units']} passages',
                        style: linkStyle,
                      ),
                      const SizedBox(width: 3),
                      Icon(Icons.north_east,
                          size: (linkStyle?.fontSize ?? 12) + 1,
                          color: linkStyle?.color),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// The trailing value on a settings row — a muted label, followed by a
/// disclosure chevron when the row opens something. This is how iOS shows the
/// current selection inline ("Theme … Dark ›") without a subtitle.
class _Value extends StatelessWidget {
  final String text;

  /// A disclosure chevron follows the value only when the row opens something.
  final bool chevron;

  const _Value(this.text, {this.chevron = true});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            text,
            style: TextStyle(color: scheme.onSurfaceVariant),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (chevron)
          Icon(AppIcons.chevronRight, size: 20, color: scheme.onSurfaceVariant),
      ],
    );
  }
}

/// Home: which catechism Home asks a question from each day, and which of
/// Spurgeon's books it reads from, or none, the same choices as the menus
/// beside them on Home; and, on Android, the daily reading-plan reminder, as
/// in each plan's menu on Home.
class _HomeGroup extends StatelessWidget {
  const _HomeGroup();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    return FutureBuilder<DailyCatechisms>(
      future: DailyCatechisms.load(),
      builder: (context, snapshot) {
        final catechisms = snapshot.data;
        if (catechisms == null && !ReadingReminders.supported) {
          return const SizedBox.shrink();
        }
        final current = catechisms?.catechismFor(settings.dailyCatechism);
        final devotional = DailyDevotionals.bookFor(settings.dailyDevotional);
        return InsetGroup(
          header: 'Home',
          children: [
            if (catechisms != null)
              ListTile(
                leading: Icon(AppIcons.read),
                title: const Text('Daily Catechism'),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Daily Catechism',
                  initialValue: current?.id ?? DailyCatechisms.off,
                  onSelected: settings.setDailyCatechism,
                  itemBuilder: (context) => [
                    for (final c in catechisms.catechisms)
                      PopupMenuItem(value: c.id, child: Text(c.shortTitle)),
                    const PopupMenuItem(
                      value: DailyCatechisms.off,
                      child: Text('None'),
                    ),
                  ],
                  child: _Value(current?.shortTitle ?? 'None'),
                ),
              ),
            ListTile(
              leading: Icon(AppIcons.read),
              title: const Text('Daily Devotional'),
              trailing: PopupMenuButton<String>(
                tooltip: 'Daily Devotional',
                initialValue: devotional?.id ?? DailyDevotionals.off,
                onSelected: settings.setDailyDevotional,
                itemBuilder: (context) => [
                  for (final b in DevotionalBook.values)
                    PopupMenuItem(value: b.id, child: Text(b.shortTitle)),
                  const PopupMenuItem(
                    value: DailyDevotionals.off,
                    child: Text('None'),
                  ),
                ],
                child: _Value(devotional?.shortTitle ?? 'None'),
              ),
            ),
            if (ReadingReminders.supported) const ReadingReminderTiles(),
          ],
        );
      },
    );
  }
}

/// Read aloud: the voice (pushing [VoiceScreen]) and the speed.
class _ReadAloudGroup extends StatefulWidget {
  const _ReadAloudGroup();

  @override
  State<_ReadAloudGroup> createState() => _ReadAloudGroupState();
}

class _ReadAloudGroupState extends State<_ReadAloudGroup> {
  @override
  void initState() {
    super.initState();
    final player = context.read<ReadAloudPlayer>();
    if (player.voices.isEmpty) player.loadVoices();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<ReadAloudPlayer>();
    return InsetGroup(
      header: 'Read Aloud',
      children: [
        ListTile(
          leading: Icon(AppIcons.voice),
          title: const Text('Voice'),
          trailing: _Value(player.voice?.name ?? 'None'),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const VoiceScreen()),
          ),
        ),
        ListTile(
          leading: Icon(AppIcons.speed),
          title: const Text('Speed'),
          trailing: PopupMenuButton<double>(
            tooltip: 'Speed',
            initialValue: player.rate,
            onSelected: (rate) => player.rate = rate,
            itemBuilder: (context) => [
              for (final rate in ReadAloudSettings.rates)
                PopupMenuItem(
                  value: rate,
                  child: Text(ReadAloudSettings.label(rate)),
                ),
            ],
            child: _Value(ReadAloudSettings.label(player.rate)),
          ),
        ),
      ],
    );
  }
}
