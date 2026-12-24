import 'package:flutter/material.dart';

import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';
import '../services/bookmark_service.dart';
import 'content_detail_screen.dart';

class BookmarksScreen extends StatefulWidget {
  const BookmarksScreen({super.key});

  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends State<BookmarksScreen> {
  List<Bookmark>? _bookmarks;
  bool _isLoading = true;

  final BookmarkService _bookmarkService = BookmarkService();

  @override
  void initState() {
    super.initState();
    _loadBookmarks();
  }

  Future<void> _loadBookmarks() async {
    final bookmarks = await _bookmarkService.getBookmarks();
    if (mounted) {
      setState(() {
        _bookmarks = bookmarks;
        _isLoading = false;
      });
    }
  }

  Future<void> _removeBookmark(int contentId) async {
    try {
      await _bookmarkService.removeBookmark(contentId);
    } catch (error) {
      debugPrint('Could not remove the bookmark: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('The bookmark could not be removed. Try again.')));
      }
      return;
    }
    _loadBookmarks();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Removed from bookmarks'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bookmarks'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _buildContent(),
    );
  }

  Widget _buildContent() {
    if (_bookmarks == null || _bookmarks!.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: QuietEmptyState(
            title: 'No bookmarks yet',
            message: 'Tap the bookmark on any passage to keep it here.',
          ),
        ),
      );
    }

    final extra = quietExtraInset(MediaQuery.sizeOf(context).width);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16 + extra, 16, 16 + extra, 16),
      itemCount: _bookmarks!.length,
      itemBuilder: (context, index) {
        final bookmark = _bookmarks![index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: QuietCell(
            child: ListTile(
              leading: Icon(AppIcons.bookmarkFill,
                  color: Theme.of(context).colorScheme.primary),
              title: Text(
                bookmark.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: quietWorkTitle(context),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bookmark.source,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (bookmark.preview != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      bookmark.preview!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _removeBookmark(bookmark.contentId),
              ),
              onTap: () => _navigateToContent(bookmark.contentId),
            ),
          ),
        );
      },
    );
  }

  void _navigateToContent(int contentId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ContentDetailScreen(contentId: contentId),
      ),
    );
  }
}
