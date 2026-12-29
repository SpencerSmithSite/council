import 'package:flutter/foundation.dart';

import 'library_scope.dart';

/// A search asked for by a screen over the Library, such as an author's page:
/// what to look for, and what to keep it within.
typedef SearchRequest = ({LibraryScope scope, String text});

/// Where the screens pushed over the main one leave such a request. MainScreen
/// goes back to the Library and runs it there, so there is one search and one
/// page of results. The Apple app's `WindowRouter.pendingSearchScope`.
class SearchRequests {
  SearchRequests._();

  static final asked = ValueNotifier<SearchRequest?>(null);
}
