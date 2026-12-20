import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/annotation_service.dart';
import '../services/bookmark_service.dart';
import '../services/notes_export.dart';

/// Writes every note, highlight and bookmark to one Markdown file
/// ([notesMarkdown]) and hands it to the reader: Android's share sheet, so it
/// can go to Drive, Files, mail or another app; a Save dialog on Windows and
/// Linux, where "save a file" is what export means and where share_plus can't
/// send a file anyway (on Linux it only opens a mail link).
///
/// Shown from the Notes screen and from Settings. [origin] is the control that
/// asked, so a share sheet on a tablet can point at it.
Future<void> exportNotes(BuildContext context, {Rect? origin}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) =>
      messenger?.showSnackBar(SnackBar(content: Text(text)));

  final String markdown;
  final now = DateTime.now();
  try {
    final annotations = AnnotationService();
    // All of them: the screen's lists stop at 500 highlights and 1,000
    // notes, an export mustn't. SQLite reads a negative LIMIT as none.
    markdown = notesMarkdown(
      notes: await annotations.allNotes(limit: -1),
      highlights: await annotations.allHighlights(limit: -1),
      bookmarks: [
        ...await BookmarkService().getBookmarks(),
        ...await BookmarkService().unplacedBookmarks(),
      ],
      exportedAt: now,
    );
  } catch (_) {
    say('Your notes couldn’t be read, so nothing was exported.');
    return;
  }
  final filename = notesExportFilename(now);

  if (Platform.isAndroid || Platform.isIOS) {
    try {
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, filename));
      await file.writeAsString(markdown, flush: true);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'text/markdown', name: filename)],
        subject: 'Council notes',
        sharePositionOrigin: origin,
      ));
    } catch (_) {
      say('Could not open the share sheet.');
    }
    return;
  }

  final FileSaveLocation? location;
  try {
    location = await getSaveLocation(
      suggestedName: filename,
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Markdown',
          extensions: ['md'],
          mimeTypes: ['text/markdown'],
          uniformTypeIdentifiers: ['net.daringfireball.markdown'],
        ),
      ],
      confirmButtonText: 'Export',
    );
  } catch (_) {
    say('Could not open the Save dialog.');
    return;
  }
  if (location == null) return; // Cancelled.

  // Linux's dialog doesn't add the extension when the reader types a name
  // without one, and a file with none won't open in a Markdown editor.
  var path = location.path;
  if (p.extension(path).isEmpty) path = '$path.md';
  try {
    await File(path).writeAsString(markdown, flush: true);
    say('Exported to ${p.basename(path)}.');
  } catch (_) {
    say('Couldn’t save ${p.basename(path)}. Try another folder.');
  }
}

/// Where on screen [context]'s widget is, for a share sheet to point at.
Rect? originOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}
