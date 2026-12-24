import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../speech/read_aloud_player.dart';
import '../speech/cloud_speech_engine.dart';
import '../speech/speech_voice.dart';
import '../speech/supertonic_engine.dart';
import '../speech/supertonic_model.dart';
import '../theme/floating_controls.dart';
import '../theme/inset_group.dart';
import '../theme/quiet_widgets.dart';

/// Every voice read-aloud can use, grouped by where it comes from, each with a
/// button to hear it. Tapping a row chooses it.
class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key});

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  late final ReadAloudPlayer _player;

  @override
  void initState() {
    super.initState();
    _player = context.read<ReadAloudPlayer>();
    _player.cloud?.keysChanged();
    _player.loadVoices();
  }

  @override
  void dispose() {
    _player.stopPreview();
    super.dispose();
  }

  static String _title(SpeechVoiceKind kind) => switch (kind) {
        SpeechVoiceKind.onDevice => 'On this device',
        SpeechVoiceKind.system => 'System voices',
        SpeechVoiceKind.cloud => 'Cloud voices',
      };

  static String? _footer(SpeechVoiceKind kind) {
    if (kind != SpeechVoiceKind.system) return null;
    if (Platform.isWindows) {
      return 'More natural voices can be added in Windows Settings › Time & '
          'language › Speech.';
    }
    if (Platform.isAndroid) {
      return 'Voices come from your text-to-speech engine. Higher-quality '
          'ones can be downloaded in its settings.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<ReadAloudPlayer>();
    final top = MediaQuery.of(context).padding.top;
    final width = MediaQuery.sizeOf(context).width;
    final scheme = Theme.of(context).colorScheme;

    Widget row(SpeechVoice voice) => ListTile(
          title: Text(voice.name),
          subtitle: Text(voice.detail),
          selected: voice == player.voice,
          onTap: () => player.select(voice),
          leading: Icon(
            AppIcons.check,
            color: voice == player.voice ? scheme.primary : Colors.transparent,
          ),
          trailing: IconButton(
            tooltip:
                player.previewing == voice.id ? 'Stop sample' : 'Play sample',
            color: scheme.primary,
            icon: Icon(player.previewing == voice.id
                ? Icons.stop_circle_outlined
                : AppIcons.listen),
            onPressed: () => player.preview(voice),
          ),
        );

    final groups = <Widget>[];
    final onDevice = player.onDevice;
    if (onDevice != null) {
      groups
        ..add(_NaturalVoicesGroup(
          engine: onDevice,
          voices: player.voices
              .where((v) => v.kind == SpeechVoiceKind.onDevice)
              .map(row)
              .toList(),
        ))
        ..add(const SizedBox(height: 22));
    }
    final cloud = player.cloud;
    if (cloud != null) {
      groups.add(_CloudVoiceGroups(engine: cloud, player: player, row: row));
    }
    for (final kind in SpeechVoiceKind.values) {
      if (kind != SpeechVoiceKind.system) continue;
      final voices = player.voices.where((v) => v.kind == kind).toList();
      if (voices.isEmpty) continue;
      groups
        ..add(InsetGroup(
          header: _title(kind),
          footer: _footer(kind),
          children: [for (final voice in voices) row(voice)],
        ))
        ..add(const SizedBox(height: 22));
    }
    if (groups.isEmpty) {
      groups.add(Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'No voices were found on this device.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      ));
    }

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.only(
                left: quietExtraInset(width),
                right: quietExtraInset(width),
                bottom: 16 + MediaQuery.of(context).padding.bottom,
              ),
              children: [
                const LargeTitle('Voice'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(children: groups),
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

/// Supertonic's voices: offered for download until they are on the device,
/// then listed like any other voice, with a way to delete them and the
/// licence the model comes under.
class _NaturalVoicesGroup extends StatelessWidget {
  const _NaturalVoicesGroup({required this.engine, required this.voices});

  final SupertonicEngine engine;
  final List<Widget> voices;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final size = SupertonicModel.size(SupertonicModel.downloadBytes);
        final progress = engine.progress;
        final List<Widget> children;
        if (engine.isInstalled) {
          children = [
            ...voices,
            ListTile(
              title: const Text('Licence'),
              trailing:
                  Icon(AppIcons.chevronRight, color: scheme.onSurfaceVariant),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => _LicenceScreen(engine: engine))),
            ),
            ListTile(
              title: Text('Delete natural voices',
                  style: TextStyle(color: scheme.error)),
              onTap: () => _confirmDelete(context),
            ),
          ];
        } else if (progress != null) {
          children = [
            ListTile(
              title: const Text('Downloading…'),
              trailing: Text('${progress.percent}%'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(value: progress.fraction),
              ),
            ),
            ListTile(
              title: const Text('Stop download'),
              onTap: engine.cancelDownload,
            ),
          ];
        } else {
          children = [
            const ListTile(
              title: Text('Natural voices'),
            ),
            ListTile(
              leading: Icon(Icons.download_rounded, color: scheme.primary),
              title: Text(
                engine.bytesOnDisk > 0
                    ? 'Resume download ($size)'
                    : 'Download ($size)',
                style: TextStyle(color: scheme.primary),
              ),
              subtitle: engine.failure == null
                  ? null
                  : Text(engine.failure!,
                      style: TextStyle(color: scheme.error)),
              onTap: engine.download,
            ),
          ];
        }
        return InsetGroup(
          header: 'On this device',
          children: children,
        );
      },
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final freed = SupertonicModel.size(engine.bytesOnDisk);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete the natural voices?'),
        content:
            Text('This frees $freed. You can download them again at any time.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await engine.delete();
  }
}

/// The OpenRAIL-M licence Supertonic's weights come under, as downloaded with
/// them: its use restrictions apply to whoever runs the model.
class _LicenceScreen extends StatelessWidget {
  const _LicenceScreen({required this.engine});

  final SupertonicEngine engine;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Licence')),
      body: FutureBuilder<String?>(
        future: engine.licenseText(),
        builder: (context, snapshot) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(
            snapshot.data ?? '',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      ),
    );
  }
}

/// Cloud voices, one group per provider. Gemini and Grok use the keys saved
/// in Settings › AI; ElevenLabs has a key of its own, entered here.
class _CloudVoiceGroups extends StatefulWidget {
  const _CloudVoiceGroups(
      {required this.engine, required this.player, required this.row});

  final CloudSpeechEngine engine;
  final ReadAloudPlayer player;
  final Widget Function(SpeechVoice) row;

  @override
  State<_CloudVoiceGroups> createState() => _CloudVoiceGroupsState();
}

class _CloudVoiceGroupsState extends State<_CloudVoiceGroups> {
  final _key = TextEditingController();
  String? _failure;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save(String value) async {
    try {
      await widget.engine.setElevenLabsKey(value);
      // The reader may have gone back while the key was being saved.
      if (!mounted) return;
      _key.clear();
      _failure = null;
      await widget.player.loadVoices();
    } catch (e) {
      if (!mounted) return;
      setState(() => _failure = e.toString());
    }
  }

  static String _footer(CloudVoiceProvider provider) {
    final billing = 'Billed by ${provider.label} to your account for each '
        'line read. Lines you have heard are kept on this device, so hearing '
        'them again is free.';
    return provider == CloudVoiceProvider.elevenlabs
        ? 'Uses your own ElevenLabs key, kept in secure storage. $billing'
        : billing;
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final groups = <Widget>[];
        for (final provider in CloudVoiceProvider.values) {
          final has = engine.hasKey(provider);
          if (!has && provider != CloudVoiceProvider.elevenlabs) continue;
          final voices = widget.player.voices
              .where((v) => v.id.startsWith('cloud:${provider.name}:'))
              .map(widget.row)
              .toList();
          groups
            ..add(InsetGroup(
              header: '${provider.label} voices',
              footer: _footer(provider),
              children: [
                ...voices,
                if (provider == CloudVoiceProvider.elevenlabs)
                  if (has)
                    ListTile(
                      title: Text('Remove ElevenLabs key',
                          style: TextStyle(color: scheme.error)),
                      subtitle: _failure == null
                          ? null
                          : Text(_failure!,
                              style: TextStyle(color: scheme.error)),
                      onTap: () => _save(''),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: TextField(
                        controller: _key,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: 'ElevenLabs API key',
                          errorText: _failure,
                          suffixIcon: IconButton(
                            tooltip: 'Save key',
                            icon: Icon(AppIcons.check, color: scheme.primary),
                            onPressed: () => _save(_key.text),
                          ),
                        ),
                        onSubmitted: _save,
                      ),
                    ),
              ],
            ))
            ..add(const SizedBox(height: 22));
        }
        if (!engine.hasKey(CloudVoiceProvider.gemini) ||
            !engine.hasKey(CloudVoiceProvider.xai)) {
          groups
            ..add(Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Gemini and Grok voices appear here once you add a key for '
                'them in Settings › AI.',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ))
            ..add(const SizedBox(height: 22));
        }
        return Column(children: groups);
      },
    );
  }
}
