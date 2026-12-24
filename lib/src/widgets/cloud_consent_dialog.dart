import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/inference/cloud_consent.dart';
import '../speech/read_aloud_player.dart';

/// Asks whether [request]'s service may be sent what it needs. Closing the
/// question any other way is a no.
Future<bool> askCloudConsent(
    BuildContext context, CloudConsentRequest request) async {
  final allowed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(request.title),
      content: Text(request.message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text("Don't Allow"),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
  return allowed ?? false;
}

/// Asks on the player's behalf when a cloud voice is about to be sent text
/// for the first time ([ReadAloudPlayer.consentNeeded]), whichever screen the
/// reader is on by then.
class VoiceConsentAsker extends StatefulWidget {
  const VoiceConsentAsker({super.key, required this.child});

  final Widget child;

  @override
  State<VoiceConsentAsker> createState() => _VoiceConsentAskerState();
}

class _VoiceConsentAskerState extends State<VoiceConsentAsker> {
  late final ReadAloudPlayer _player;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _player = context.read<ReadAloudPlayer>()..addListener(_ask);
  }

  @override
  void dispose() {
    _player.removeListener(_ask);
    super.dispose();
  }

  Future<void> _ask() async {
    final request = _player.consentNeeded;
    if (request == null || _asking || !mounted) return;
    _asking = true;
    try {
      final allowed = await askCloudConsent(context, request);
      // Until the answer is stored the player still names this question.
      await _player.answerConsent(request, allowed);
    } finally {
      _asking = false;
    }
    if (_player.consentNeeded case final next? when next != request) _ask();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
