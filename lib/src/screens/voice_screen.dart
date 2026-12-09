import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../speech/read_aloud_player.dart';
import '../speech/speech_voice.dart';
import '../theme/glass_controls.dart';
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

    final groups = <Widget>[];
    for (final kind in SpeechVoiceKind.values) {
      final voices = player.voices.where((v) => v.kind == kind).toList();
      if (voices.isEmpty) continue;
      groups
        ..add(InsetGroup(
          header: _title(kind),
          footer: _footer(kind),
          children: [
            for (final voice in voices)
              ListTile(
                title: Text(voice.name),
                subtitle: Text(voice.detail),
                selected: voice == player.voice,
                onTap: () => player.select(voice),
                leading: Icon(
                  AppIcons.check,
                  color: voice == player.voice
                      ? scheme.primary
                      : Colors.transparent,
                ),
                trailing: IconButton(
                  tooltip: player.previewing == voice.id
                      ? 'Stop sample'
                      : 'Play sample',
                  color: scheme.primary,
                  icon: Icon(player.previewing == voice.id
                      ? Icons.stop_circle_outlined
                      : AppIcons.listen),
                  onPressed: () => player.preview(voice),
                ),
              ),
          ],
        ))
        ..add(const SizedBox(height: 22));
    }
    if (groups.isEmpty) {
      groups.add(Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          Platform.isLinux
              ? 'Linux has no system voices Council can use. On-device and '
                  'cloud voices are coming in the next update.'
              : 'No voices were found on this device.',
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
            left: AppleMetrics.edgeInset,
            child: GlassBubble(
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
