import std/os
import leaf
import leaf/components
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit: """
#include <gtk/gtk.h>
static GtkEntry *field;
static GtkTextView *body;
static GtkButton *save;
static void find_widgets(GtkWidget *w) {
  if(GTK_IS_ENTRY(w)) field=GTK_ENTRY(w);
  if(GTK_IS_TEXT_VIEW(w)) body=GTK_TEXT_VIEW(w);
  if(GTK_IS_BUTTON(w)) save=GTK_BUTTON(w);
  for(GtkWidget *c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c)) find_widgets(c);
}
static gboolean sent,acknowledged,expired;
static gint64 deadline;
static gboolean pump_signals(gpointer unused) {
  GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
  expired=g_get_monotonic_time()>=deadline;
  if(!w) {
    if(expired) { g_printerr("timed out waiting for GTK window\n"); exit(1); }
    return G_SOURCE_CONTINUE;
  }
  if(acknowledged || expired) {
    if(expired) g_printerr("timed out waiting for %s\n",sent ? "application callbacks" : "mapped controls");
    gtk_window_close(w);
    g_object_unref(w);
    return G_SOURCE_REMOVE;
  }
  if(!sent) {
    field=NULL;body=NULL;save=NULL;
    find_widgets(GTK_WIDGET(w));
    if(field && body && save && gtk_widget_get_mapped(GTK_WIDGET(field)) &&
        gtk_widget_get_mapped(GTK_WIDGET(body)) && gtk_widget_get_mapped(GTK_WIDGET(save))) {
      sent=TRUE;
      gtk_editable_set_text(GTK_EDITABLE(field),"标题");
      g_signal_emit_by_name(field,"activate");
      gtk_text_buffer_set_text(gtk_text_view_get_buffer(body),"正文\n第二行",-1);
      g_signal_emit_by_name(save,"clicked");
    }
  }
  g_object_unref(w);
  return G_SOURCE_CONTINUE;
}
static void start_signals(void) {
  deadline=g_get_monotonic_time()+5*G_TIME_SPAN_SECOND;
  g_timeout_add(10,pump_signals,NULL);
}
static void acknowledge(void){acknowledged=TRUE;}
static int timed_out(void){return expired;}
""".}
proc startSignals() {.importc: "start_signals", nodecl.}
proc acknowledge() {.importc,nodecl.}
proc timedOut(): cint {.importc:"timed_out",nodecl.}
const expected = @["change 标题","submit 标题","multi 正文\n第二行","save"]
var events: seq[string]
proc record(value: string) =
  events.add(value)
  if events == expected: acknowledge()
let form=defineComponent[int,int]("Form",
  proc(ctx: MountContext,p:int):int = 0,
  proc(ctx: ComponentContext,p,m:int):UiDescription =
    host(column(@[
      input("",onChange=proc(e:Event)=record("change " & e.value),
        onSubmit=proc(e:Event)=record("submit " & e.value)),
      input("",multiline=true,onChange=proc(e:Event)=record("multi " & e.value)),
      button("保存",onClick=proc(e:Event)=record("save"))])))
startSignals()
# Negative-control mode: the old independent 75/350ms timers would both be
# due before the first GLib dispatch. Normal runs need no startup delay.
if commandLineParams() == @["--slow-start"]: sleep(500)
doAssert run(componentApplication(component(form,0),"Form",400,250),@[]) == 0
doAssert timedOut()==0 and events==expected, $events
echo events
