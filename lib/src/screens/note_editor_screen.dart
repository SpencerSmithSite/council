import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/annotation_service.dart';
import 'content_detail_screen.dart';
import '../theme/quiet_widgets.dart';

/// Writing about a passage.
///
/// The quotation sits above the field and cannot be edited — it is the
/// corpus's words, and a note whose quotation has been rewritten is worse than
/// no note. Everything below it belongs to the reader.
///
/// There is no Save button. The note is written when the screen closes, which
/// is what every notes app on either platform does; a note the reader typed and
/// lost to a back gesture is the failure worth designing against.
class NoteEditorScreen extends StatefulWidget {
  final Note note;

  /// True when the note was just created from a selection, so the keyboard
  /// comes up ready rather than making the reader tap again.
  final bool autofocus;

  const NoteEditorScreen({
    super.key,
    required this.note,
    this.autofocus = false,
  });

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  final _annotations = AnnotationService();
  late final TextEditingController _body =
      TextEditingController(text: widget.note.body);

  bool _deleted = false;

  /// The note's row. Only ever changes if the row has gone from under the
  /// screen, when what the reader wrote is stored as a new note.
  late int _noteId = widget.note.id;

  /// What the database holds, which is not always what [NoteEditorScreen.note]
  /// said when the screen opened.
  late String _saved = widget.note.body;

  bool get _unsaved => _body.text.trim() != _saved;

  /// Whether the last build let the back gesture through; see [build].
  late bool _couldPop = !_unsaved;

  @override
  void initState() {
    super.initState();
    _body.addListener(_textChanged);
  }

  void _textChanged() {
    if (_couldPop == _unsaved) setState(() {});
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  /// Stores what is written so far, and says whether it is safe.
  ///
  /// [_saved] moves only once the write has succeeded, so a write that fails
  /// is still owed and the screen still knows it.
  Future<bool> _save() async {
    final body = _body.text.trim();
    if (_deleted || body == _saved) return true;
    try {
      if (!await _annotations.updateNoteBody(_noteId, body)) {
        final note = widget.note;
        final stored = await _annotations.createNote(
          contentUnitId: note.contentUnitId,
          charStart: note.charStart,
          charEnd: note.charEnd,
          quote: note.quote,
          body: body,
          sourceTitle: note.sourceTitle,
          unitTitle: note.unitTitle,
          reference: note.reference,
          unplaced: note.unplaced,
          needsPlacement: note.needsPlacement,
        );
        _noteId = stored.id;
      }
      _saved = body;
      if (mounted) setState(() {});
      return true;
    } catch (e) {
      debugPrint('[notes] could not save note $_noteId: $e');
      return false;
    }
  }

  /// Saves, and if that fails asks whether to go on without saving. True when
  /// the reader can leave what they wrote behind.
  Future<bool> _saveOrAsk() async {
    // Again for anything typed while the last write was going through.
    while (await _save()) {
      if (_deleted || !mounted || !_unsaved) return true;
    }
    if (!mounted) return false;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('This note could not be saved'),
        content: const Text('What you wrote is still here. Try again, or copy '
            'it somewhere safe before you leave.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Leave without saving'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep editing'),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  bool _leaving = false;

  /// The back gesture, held until the note is stored. A second one while it
  /// is waits for the first, rather than closing the screen underneath too.
  Future<void> _saveAndLeave() async {
    if (_leaving) return;
    _leaving = true;
    try {
      if (await _saveOrAsk() && mounted) Navigator.pop(context);
    } finally {
      _leaving = false;
    }
  }

  /// Removes a note that was created by the act of opening this screen and
  /// never written in.
  ///
  /// Without this, tapping "note" and changing your mind would leave a bare
  /// quotation in the Notes list forever. Only on the way out: going to look
  /// at the passage and coming back to write is not changing your mind.
  Future<void> _discardIfNeverWritten() async {
    if (_deleted || _saved.isNotEmpty || widget.note.body.isNotEmpty) return;
    if (_body.text.trim().isNotEmpty || widget.note.unplaced) return;
    try {
      await _annotations.deleteNote(_noteId);
    } catch (e) {
      debugPrint('[notes] could not discard empty note $_noteId: $e');
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this note?'),
        content: const Text('What you wrote will be removed. '
            'The passage itself is untouched.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _annotations.deleteNote(_noteId);
    _deleted = true;
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final note = widget.note;

    // Unsaved words hold the screen open until they are stored. With nothing
    // to save the gesture goes straight through, animation and all.
    _couldPop = _deleted || !_unsaved;

    return PopScope(
      canPop: _couldPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _discardIfNeverWritten();
        } else {
          _saveAndLeave();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            note.reference?.isNotEmpty == true ? note.reference! : 'Note',
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (note.quote != null && note.quote!.isNotEmpty)
              IconButton(
                tooltip: 'Copy the passage',
                icon: const Icon(Icons.copy_rounded),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: note.quote!));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied')),
                  );
                },
              ),
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (note.quote != null && note.quote!.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: QuietQuoted(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Capped, because a note about nine verses should still
                        // leave room to write. The whole passage is one tap away.
                        Text(
                          note.quote!,
                          maxLines: 8,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(height: 1.45),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                [
                                  if (note.reference?.isNotEmpty == true)
                                    note.reference!,
                                  if (note.sourceTitle?.isNotEmpty == true)
                                    note.sourceTitle!,
                                ].join(' · '),
                                style: theme.textTheme.labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                            if (!note.unplaced && note.contentUnitId != null)
                              TextButton(
                                onPressed: () async {
                                  if (!await _saveOrAsk()) return;
                                  if (!context.mounted) return;
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ContentDetailScreen(
                                        contentId: note.contentUnitId!,
                                      ),
                                    ),
                                  );
                                },
                                child: const Text('Open passage'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: TextField(
                    controller: _body,
                    autofocus: widget.autofocus,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Your thoughts on this passage…',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
