/// Where a tap on a Home screen widget opens the app: the `council://open/...`
/// links the Android widgets carry (WidgetLink.kt), the same ones the Apple
/// widgets do (`WidgetLink` in apple/CouncilCore). `shared/golden/widgets`
/// holds the three to the same links.
sealed class WidgetLink {
  const WidgetLink();

  /// Null for anything that isn't one of them.
  static WidgetLink? parse(String? link) {
    final uri = link == null ? null : Uri.tryParse(link);
    if (uri == null || uri.scheme != 'council' || uri.host != 'open') {
      return null;
    }
    final Map<String, String> query;
    try {
      query = uri.queryParameters;
    } on FormatException {
      return null; // Not text once its escapes are undone.
    }
    final id = query['id'];
    switch (uri.path) {
      case '/home':
        return const HomeLink();
      case '/plan':
        return id == null ? null : PlanLink(id);
      case '/plan-days':
        return id == null ? null : PlanDaysLink(id);
      case '/reader':
        final source = int.tryParse(query['source'] ?? '');
        if (source == null) return null;
        return ReaderLink(source, unitId: int.tryParse(query['unit'] ?? ''));
      case '/catechism-answer':
        return const CatechismAnswerLink();
      case '/devotional':
        return const DevotionalLink();
    }
    return null;
  }
}

/// Home, as it is.
class HomeLink extends WidgetLink {
  const HomeLink();
}

/// Home, at a reading plan.
class PlanLink extends WidgetLink {
  final String planId;

  const PlanLink(this.planId);
}

/// Every day of a reading plan.
class PlanDaysLink extends WidgetLink {
  final String planId;

  const PlanDaysLink(this.planId);
}

/// A work in the reader: at [unitId]'s section, or where the reader last left
/// it when null. The link's title is left alone: a link is only an address,
/// and the reader keeps the title it opens with, so the library's is used.
class ReaderLink extends WidgetLink {
  final int sourceId;
  final int? unitId;

  const ReaderLink(this.sourceId, {this.unitId});
}

/// Home, with today's catechism answer showing.
class CatechismAnswerLink extends WidgetLink {
  const CatechismAnswerLink();
}

/// The devotional for the hour, in full where Spurgeon's collection is
/// installed; Home otherwise.
class DevotionalLink extends WidgetLink {
  const DevotionalLink();
}
