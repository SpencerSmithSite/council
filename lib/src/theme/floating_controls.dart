import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'floating_insets.dart';
import 'quiet_widgets.dart';

/// The app's icons, named by intent so every screen picks the same glyph for
/// the same job.
class AppIcons {
  AppIcons._();

  static IconData get menu => Icons.menu;
  static IconData get settings => Icons.settings;
  static IconData get send => Icons.send;
  static IconData get search => Icons.search;
  static IconData get close => Icons.close;
  static IconData get chevronRight => Icons.chevron_right;
  static IconData get check => Icons.check;
  static IconData get back => Icons.arrow_back;

  // Navigation destinations, in outline as in the Quiet design.
  static IconData get home => Icons.home_outlined;
  static IconData get ask => Icons.forum_outlined;
  static IconData get read => Icons.menu_book_outlined;
  static IconData get browse => Icons.library_books_outlined;

  // Content and actions.
  static IconData get bookmark => Icons.bookmark_outline;
  static IconData get bookmarkFill => Icons.bookmark;
  static IconData get star => Icons.star_border;
  static IconData get starFill => Icons.star;
  static IconData get pin => Icons.push_pin;
  static IconData get info => Icons.info_outline;
  static IconData get theme => Icons.palette_outlined;
  static IconData get fontSize => Icons.format_size;
  static IconData get manageContent => Icons.library_books_outlined;
  static IconData get aiBackend => Icons.psychology_outlined;
  static IconData get citations => Icons.format_quote;
  static IconData get emptyChat => Icons.chat_bubble_outline;
  static IconData get notes => Icons.sticky_note_2_outlined;
  // Android shares the file; Windows and Linux save it.
  static IconData get export => defaultTargetPlatform == TargetPlatform.android
      ? Icons.share_outlined
      : Icons.file_download_outlined;
  static IconData get history => Icons.history;
  static IconData get newChat => Icons.add_comment_outlined;
  static IconData get listen => Icons.play_circle_outline;
  static IconData get pauseReading => Icons.pause_circle_outline;
  static IconData get play => Icons.play_arrow_rounded;
  static IconData get pause => Icons.pause_rounded;
  static IconData get skipBack => Icons.fast_rewind_rounded;
  static IconData get skipForward => Icons.fast_forward_rounded;
  static IconData get voice => Icons.record_voice_over_outlined;
  static IconData get speed => Icons.speed;
  static IconData get keyboardDismiss => Icons.keyboard_hide_outlined;
  // The daily reading-plan reminder and its time.
  static IconData get reminder => Icons.notifications_none_outlined;
  static IconData get time => Icons.schedule;

  // What Search and Ask are kept inside: everything, one author, one work.
  static IconData get scopeLibrary => Icons.filter_list;
  static IconData get scopeAuthor => Icons.person_outline;
  static IconData get scopeWork => Icons.menu_book_outlined;
}

/// Shared geometry for the floating chrome.
class ChromeMetrics {
  /// The inset a floating control keeps from the screen edge, shared by every
  /// floating bubble so they line up.
  static const double edgeInset = 18;

  /// The minimum tap target.
  static const double tapTarget = 44;

  /// The continuous-corner radius for a card-sized surface.
  static const double cardRadius = 20;
}

/// A continuous-corner (squircle) border rather than a circular arc. Used for
/// cards, fields and sheets so their corners match one another.
RoundedSuperellipseBorder squircle(double radius, {BorderSide? side}) {
  return RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(radius),
    side: side ?? BorderSide.none,
  );
}

/// The fill of a floating control, clipped to [shape].
///
/// [shape] carries the hairline border. A drop shadow lifts the control off the
/// content scrolling beneath it.
Widget floatingSurface({
  required BuildContext context,
  required ShapeBorder shape,
  required Widget child,
}) {
  return DecoratedBox(
    decoration: ShapeDecoration(
      color: Theme.of(context).colorScheme.surface,
      shape: shape,
      shadows: _lift,
    ),
    child: child,
  );
}

const List<BoxShadow> _lift = [
  BoxShadow(color: Color(0x1F000000), blurRadius: 12, offset: Offset(0, 3)),
];

/// A floating, edge-detached control: a menu, settings or action button that
/// hovers over the content as a bubble rather than sitting in a solid bar
/// bolted to the screen edge.
class FloatingBubble extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  /// Diameter of a circular bubble, or the height of a capsule.
  final double size;

  const FloatingBubble({
    super.key,
    required this.icon,
    this.onTap,
    this.tooltip,
    this.size = ChromeMetrics.tapTarget,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final bubble = floatingSurface(
      context: context,
      shape: CircleBorder(
        side: BorderSide(
          color: (Theme.of(context).dividerTheme.color ?? scheme.outlineVariant)
              .withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      child: SizedBox(
        width: size,
        height: size,
        child: Center(child: Icon(icon, size: 22, color: scheme.onSurface)),
      ),
    );

    final tappable = Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: bubble,
      ),
    );

    return tooltip == null
        ? tappable
        : Tooltip(message: tooltip!, child: tappable);
  }
}

/// The large title at the top of a scrolling screen.
///
/// Rendered as the first item in a list so it scrolls away with the content. It carries the top inset that clears
/// the floating menu and settings bubbles, and an optional trailing action.
class LargeTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;

  const LargeTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, floatingTopInset(context), 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// The floating text-entry bubble that lives at the bottom of a screen — asking
/// the model a question, or searching the library.
///
/// A capsule inset from the edges rather than a solid bar bolted across the
/// screen, with the content scrolling underneath it. One widget serves both the Ask composer and the Read search
/// field, differing only by leading/trailing glyphs and whether it submits or
/// filters as you type.
class FloatingComposer extends StatefulWidget {
  final TextEditingController controller;
  final String hintText;
  final bool enabled;

  /// A glyph inside the capsule at the start — a magnifier for search, nothing
  /// for the composer.
  final IconData? leadingIcon;

  /// The action glyph at the end; tapping it submits. Null hides it, leaving
  /// submission to the keyboard's return key.
  final IconData? trailingIcon;

  /// Fired by the return key and by tapping [trailingIcon].
  final VoidCallback? onSubmit;

  /// Fired on every keystroke, for a field that filters live.
  final ValueChanged<String>? onChanged;

  /// A button shown at the end when [onClear] is set and the field is non-empty.
  final VoidCallback? onClear;

  const FloatingComposer({
    super.key,
    required this.controller,
    required this.hintText,
    this.enabled = true,
    this.leadingIcon,
    this.trailingIcon,
    this.onSubmit,
    this.onChanged,
    this.onClear,
  });

  @override
  State<FloatingComposer> createState() => _FloatingComposerState();
}

class _FloatingComposerState extends State<FloatingComposer> {
  /// Owned here so the composer can both show a dismiss control while the
  /// keyboard is up and be the thing that puts it away.
  ///
  /// This is not decoration. The composer grows to five lines, so on a phone the
  /// return key inserts a newline rather than closing the keyboard, and the
  /// content behind is a list that may be too short to drag — which left the
  /// keyboard occupying half the screen with nothing on screen to dismiss it.
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final safeBottom = MediaQuery.of(context).padding.bottom;

    final field = Row(
      children: [
        if (widget.leadingIcon != null) ...[
          Icon(widget.leadingIcon, size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: TextField(
            controller: widget.controller,
            focusNode: _focus,
            enabled: widget.enabled,
            minLines: 1,
            maxLines: 5,
            textInputAction: widget.onChanged != null
                ? TextInputAction.search
                : TextInputAction.send,
            style: TextStyle(color: scheme.onSurface, fontSize: 17),
            cursorColor: scheme.primary,
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
              hintText: widget.hintText,
              hintStyle:
                  TextStyle(color: scheme.onSurfaceVariant, fontSize: 17),
            ),
            onChanged: widget.onChanged,
            onSubmitted: (_) => widget.onSubmit?.call(),
          ),
        ),
        if (widget.onClear != null)
          ValueListenableBuilder(
            valueListenable: widget.controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : GestureDetector(
                    onTap: widget.onClear,
                    child: Icon(AppIcons.close,
                        size: 20, color: scheme.onSurfaceVariant),
                  ),
          ),
        if (_focus.hasFocus) ...[
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'Hide the keyboard',
            child: GestureDetector(
              onTap: _focus.unfocus,
              child: Icon(AppIcons.keyboardDismiss,
                  size: 22, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
        if (widget.trailingIcon != null) ...[
          const SizedBox(width: 6),
          GestureDetector(
            onTap: widget.enabled ? widget.onSubmit : null,
            child: Icon(
              widget.trailingIcon,
              size: 30,
              color: widget.enabled ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    // The capsule: a floating squircle, held off the screen edges and
    // lifted above the home indicator, growing with the keyboard so it rides
    // just above it.
    const radius = 26.0;
    final capsule = floatingSurface(
      context: context,
      shape: squircle(
        radius,
        side: BorderSide(
          color: (Theme.of(context).dividerTheme.color ?? scheme.outlineVariant)
              .withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: field,
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        ChromeMetrics.edgeInset,
        6,
        ChromeMetrics.edgeInset,
        // Above the home indicator when idle; above the keyboard when it is up.
        (bottom > 0 ? bottom + 8 : safeBottom + 8),
      ),
      // On a wide window the capsule keeps to the page's measure rather than
      // stretching under the whole window, so it sits under what it serves.
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kQuietMeasure - 2 * 16),
          child: capsule,
        ),
      ),
    );
  }
}
