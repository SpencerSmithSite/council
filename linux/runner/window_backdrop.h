#ifndef RUNNER_WINDOW_BACKDROP_H_
#define RUNNER_WINDOW_BACKDROP_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Lets the app make its window see-through. Answers the
// `council/window_backdrop` channel; the Dart side is
// lib/src/theme/window_translucency.dart.
//
// Call window_backdrop_prepare() before the window is realized: the window
// needs a visual with an alpha channel, and GTK only takes one before then.
// Call window_backdrop_register() once the view's engine exists.
void window_backdrop_prepare(GtkWindow* window);
void window_backdrop_register(GtkWindow* window, FlView* view);

#endif  // RUNNER_WINDOW_BACKDROP_H_
