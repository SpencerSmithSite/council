import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/source_reader_screen.dart';
import '../services/database_service.dart';
import '../services/proof_passages.dart';
import '../services/proof_texts.dart';
import '../theme/app_theme.dart';
import '../theme/quiet_widgets.dart';

/// Opens the verses [proof] cites over the page, which stays where it was.
/// *Read in context* closes the sheet and opens the chapter there; the
/// system's back returns to the page.
Future<void> showProofTextSheet(
  BuildContext context, {
  required ProofText proof,
  required ProofTextStyle style,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheet) => ConstrainedBox(
      // Room above for the line it was opened from.
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.75),
      child: ProofTextSheet(
        proof: proof,
        style: style,
        onOpen: (passage) {
          Navigator.pop(sheet);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => SourceReaderScreen(
                sourceId: passage.bibleId!,
                title: passage.bible ?? 'The Holy Bible',
                initialUnitId: passage.chapters.first.unitId,
                initialVerses: passage.hasWords
                    ? proof.references.first.versesInFirstChapter
                    : null,
                keepsPlace: false,
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// The verses a proof text cites, and the Bible they are from.
class ProofTextSheet extends StatefulWidget {
  final ProofText proof;
  final ProofTextStyle style;
  final void Function(ProofPassage passage) onOpen;

  const ProofTextSheet({
    super.key,
    required this.proof,
    required this.style,
    required this.onOpen,
  });

  @override
  State<ProofTextSheet> createState() => _ProofTextSheetState();
}

class _ProofTextSheetState extends State<ProofTextSheet> {
  ProofPassage? _passage;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final passage = await context
          .read<DatabaseService>()
          .proofPassage(widget.proof, widget.style);
      if (mounted) setState(() => _passage = passage);
    } catch (e) {
      debugPrint('${widget.proof.label} could not be looked up: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final proof = widget.proof;
    final passage = _passage;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      children: [
        Semantics(
          header: true,
          child: Text(proof.label, style: theme.textTheme.headlineMedium),
        ),
        if (proof.display != proof.label)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${proof.display} in the King James Version',
                style: muted),
          ),
        const SizedBox(height: 12),
        if (_failed)
          _message(theme, 'Council couldn\u2019t look this verse up.')
        else if (passage == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          )
        else if (passage.bible == null)
          _message(theme, _noBible(proof))
        else ...[
          if (!passage.hasWords)
            _message(
                theme,
                '${passage.bible} has no ${proof.display}. The number may be '
                'a misprint in this work.')
          else
            for (final chapter in passage.chapters) ...[
              if (passage.chapters.length > 1) QuietLabel(chapter.title),
              for (final run in chapter.runs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _verses(theme, passage, run),
                ),
            ],
          if (passage.hasWords) Text(passage.bible!, style: muted),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonalIcon(
              onPressed: () => widget.onOpen(passage),
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              label: const Text('Read in context'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _message(ThemeData theme, String text) => Text(
        text,
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      );

  /// A run of verses, numbered where there is more than one to tell apart.
  Widget _verses(
      ThemeData theme, ProofPassage passage, List<ProofVerse> run) {
    final style = theme.textTheme.bodyLarge
        ?.copyWith(fontFamily: kReadingFontFamily, height: 1.5);
    final alone =
        passage.chapters.expand((c) => c.runs).expand((r) => r).length == 1;
    return Text.rich(TextSpan(style: style, children: [
      for (final (i, verse) in run.indexed) ...[
        if (i > 0) const TextSpan(text: ' '),
        if (!alone)
          TextSpan(
            text: '${verse.number}\u202F',
            semanticsLabel: 'verse ${verse.number}. ',
            style: TextStyle(
              fontSize: (style?.fontSize ?? 16) * 0.72,
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.primary,
            ),
          ),
        TextSpan(text: verse.text),
      ],
    ]));
  }

  static String _noBible(ProofText proof) {
    final names = apocryphaBibles.values.toList();
    final book = proof.references.first.book.name;
    if (!apocryphalBooks.any((b) => b.name == book)) {
      return 'Council couldn\u2019t look this verse up.';
    }
    return '$book isn\u2019t in the King James '
        'Version here, and no Bible you have downloaded has it. '
        'T${names[0].substring(1)}, ${names[1]} and ${names[2]} do: they are in Library.';
  }
}
