## The app's declared fixed-width commands must be reachable even when
## the viewport is narrower than the columns' combined minimum.
import leaf
import leaf/components
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit: """
#include <gtk/gtk.h>
static int reachable;
static gint64 deadline;
static gboolean narrow_check(gpointer data) {
  GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
  if(!w) return G_SOURCE_CONTINUE;
  GtkWidget *child=gtk_window_get_child(w);
  if(GTK_IS_OVERLAY(child))child=gtk_overlay_get_child(GTK_OVERLAY(child));
  if(GTK_IS_SCROLLED_WINDOW(child)) {
    GtkAdjustment *a=gtk_scrolled_window_get_hadjustment(GTK_SCROLLED_WINDOW(child));
    gtk_adjustment_set_value(a,gtk_adjustment_get_upper(a));
    reachable=gtk_adjustment_get_value(a)>=130;
    if(!reachable && g_get_monotonic_time()<deadline){g_object_unref(w);return G_SOURCE_CONTINUE;}
    g_print("horizontal viewport %.0f, content %.0f, offset %.0f\n",
        gtk_adjustment_get_page_size(a),gtk_adjustment_get_upper(a),gtk_adjustment_get_value(a));
  }
  gtk_window_close(w);g_object_unref(w);return G_SOURCE_REMOVE;
}
static void start_narrow(void){deadline=g_get_monotonic_time()+5*G_TIME_SPAN_SECOND;g_timeout_add(25,narrow_check,NULL);}
static int can_scroll(void){return reachable;}
""".}
proc startNarrow() {.importc:"start_narrow",nodecl.}
proc canScroll(): cint {.importc:"can_scroll",nodecl.}
let view=defineComponent[int,int]("Narrow",proc(ctx:MountContext,p:int):int=0,
  proc(ctx:ComponentContext,p,m:int):UiDescription =
    host(row(@[
      column(@[text("A")], styles=style({"width":"240"})),
      column(@[button("完成")], styles=style({"width":"240"}))])))
startNarrow()
doAssert run(componentApplication(component(view,0),"Narrow",320,250),@[])==0
doAssert canScroll()!=0
