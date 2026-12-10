#include "window_backdrop.h"

#include <cstring>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

// Linux has no system blur API. What a see-through window shows is up to the
// compositor: GNOME shows the desktop sharp, KDE Plasma blurs it when asked,
// and without a compositor at all an alpha channel is just black. So this does
// two things only: clears the window's own background, and on X11 asks KDE's
// KWin to blur behind it. Other compositors ignore the request.

namespace {

constexpr char kSeeThroughClass[] = "council-see-through";

struct Backdrop {
  GtkWindow* window;
  FlView* view;
  FlMethodChannel* channel;
};

bool is_composited(GtkWindow* window) {
  return gdk_screen_is_composited(gtk_window_get_screen(window));
}

// Black or clear. Built directly rather than parsed: GTK 3's gdk_rgba_parse
// does not read eight-digit hex, so "#00000000" fails and leaves the colour
// uninitialised.
void set_view_background(FlView* view, bool clear) {
  GdkRGBA rgba = {0.0, 0.0, 0.0, clear ? 0.0 : 1.0};
  fl_view_set_background_color(view, &rgba);
}

// KWin's X11 hint: a CARDINAL region to blur, where an empty one means the
// whole window. Removing the property turns the blur off.
void set_kde_blur(GtkWindow* window, bool on) {
#ifdef GDK_WINDOWING_X11
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk_window == nullptr || !GDK_IS_X11_WINDOW(gdk_window)) return;
  GdkAtom atom = gdk_atom_intern_static_string("_KDE_NET_WM_BLUR_BEHIND_REGION");
  if (on) {
    gdk_property_change(gdk_window, atom,
                        gdk_atom_intern_static_string("CARDINAL"), 32,
                        GDK_PROP_MODE_REPLACE, nullptr, 0);
  } else {
    gdk_property_delete(gdk_window, atom);
  }
#endif
}

void apply(Backdrop* backdrop, const char* kind) {
  const bool see_through =
      strcmp(kind, "none") != 0 && is_composited(backdrop->window);
  GtkStyleContext* style =
      gtk_widget_get_style_context(GTK_WIDGET(backdrop->window));
  if (see_through) {
    gtk_style_context_add_class(style, kSeeThroughClass);
    set_view_background(backdrop->view, true);
  } else {
    gtk_style_context_remove_class(style, kSeeThroughClass);
    set_view_background(backdrop->view, false);
  }
  set_kde_blur(backdrop->window, see_through && strcmp(kind, "clear") != 0);
  gtk_widget_queue_draw(GTK_WIDGET(backdrop->window));
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* call,
                    gpointer user_data) {
  auto* backdrop = static_cast<Backdrop*>(user_data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "isSupported") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(is_composited(backdrop->window));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (strcmp(method, "apply") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    const char* kind = "none";
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* k = fl_value_lookup_string(args, "kind");
      if (k != nullptr && fl_value_get_type(k) == FL_VALUE_TYPE_STRING) {
        kind = fl_value_get_string(k);
      }
    }
    apply(backdrop, kind);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

void backdrop_free(gpointer data) {
  auto* backdrop = static_cast<Backdrop*>(data);
  g_clear_object(&backdrop->channel);
  g_free(backdrop);
}

}  // namespace

void window_backdrop_prepare(GtkWindow* window) {
  GdkScreen* screen = gtk_window_get_screen(window);
  if (!gdk_screen_is_composited(screen)) return;
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), visual);

  // Clears the window's themed background while the class is on. The header
  // bar keeps its own, so the title bar stays solid.
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      css, "window.council-see-through { background-color: transparent; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      screen, GTK_STYLE_PROVIDER(css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
}

void window_backdrop_register(GtkWindow* window, FlView* view) {
  auto* backdrop = g_new0(Backdrop, 1);
  backdrop->window = window;
  backdrop->view = view;

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  backdrop->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "council/window_backdrop",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(backdrop->channel, method_call_cb,
                                            backdrop, nullptr);
  // Freed with the window, which outlives every call on the channel.
  g_object_set_data_full(G_OBJECT(window), "council-window-backdrop",
                         backdrop, backdrop_free);
}
