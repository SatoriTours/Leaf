## Inspect actual native editor ink, not the requested Nim enum.
import leaf
import ../../examples/bookshelf/main
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit: """
#include <gtk/gtk.h>
static GdkRGBA observed;
static GtkWidget *entry_in(GtkWidget *w) {
  if (GTK_IS_ENTRY(w)) return w;
  for (GtkWidget *c=gtk_widget_get_first_child(w); c; c=gtk_widget_get_next_sibling(c)) {
    GtkWidget *entry=entry_in(c); if (entry) return entry;
  }
  return NULL;
}
static gboolean inspect_theme(gpointer data) {
  GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
  if (!w) return G_SOURCE_CONTINUE;
  GtkWidget *e=entry_in(GTK_WIDGET(w));
  if(e && gtk_widget_get_mapped(e)) {
    gtk_style_context_get_color(gtk_widget_get_style_context(e), &observed);
    gtk_window_close(w);
  } else e=NULL;
  g_object_unref(w);
  return e ? G_SOURCE_REMOVE : G_SOURCE_CONTINUE;
}
static void sample(void) { g_timeout_add(50,inspect_theme,NULL); }
static double brightness(void) { return (observed.red+observed.green+observed.blue)/3.; }
""".}
proc sample() {.importc, nodecl.}
proc brightness(): cdouble {.importc, nodecl.}
var light: float
for theme in [matsuLight,matsuDark]:
  sample()
  doAssert run(bookshelfApp(theme),@[]) == 0
  echo theme, " entry ink brightness: ", brightness()
  if theme == matsuLight: light = brightness()
  else: doAssert brightness() > light + 0.4
