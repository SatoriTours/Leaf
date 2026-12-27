## Exercise GTK row placement, scroll requests and event bindings in both height modes.
import leaf
import leaf/components

{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
static int phase,activated;
static GtkWidget *first,*last;
static void find_rows(GtkWidget *v) {
    if(GTK_IS_BUTTON(v)){
        GtkWidget *label=gtk_widget_get_last_child(gtk_button_get_child(GTK_BUTTON(v)));
        const char *caption=gtk_label_get_text(GTK_LABEL(label));
        if(!strcmp(caption,"第0行"))first=v;
        if(!strcmp(caption,"第59行"))last=v;
    }
    for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))find_rows(c);
}
static gboolean drive_list(gpointer data){
    GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
    if(!w)return G_SOURCE_CONTINUE;
    first=last=NULL;find_rows(GTK_WIDGET(w));
    if(phase==0 && first && gtk_widget_get_width(first)>0){
        GtkScrolledWindow *view=GTK_SCROLLED_WINDOW(gtk_widget_get_ancestor(first,GTK_TYPE_SCROLLED_WINDOW));
        GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(view);
        if(gtk_adjustment_get_upper(a)>gtk_adjustment_get_page_size(a)+100){
            gtk_adjustment_set_value(a,gtk_adjustment_get_upper(a));phase++;
        }
    }else if(phase==1 && last && gtk_widget_get_mapped(last) && gtk_widget_get_width(last)>0){
        g_assert_null(first);
        gtk_widget_grab_focus(last);
        g_assert_true(gtk_window_get_focus(w)==last);
        g_signal_emit_by_name(last,"clicked");phase++;
    }else if(phase==2 && activated){
        phase++;gtk_window_close(w);
    }
    g_object_unref(w);return phase!=3;
}
static void start(void){phase=activated=0;g_timeout_add(25,drive_list,NULL);}
static void accept_row(void){activated++;}
static int finished(void){return phase==3 && activated==1;}
""".}
proc start() {.importc,nodecl.}
proc acceptRow() {.importc:"accept_row",nodecl.}
proc finished():cint {.importc,nodecl.}

var keys:seq[string]
for i in 0..<60:keys.add($i)
for fixedHeight in [0.0,28.0]:
  let list=componentList("rows",keys,proc(i:int):UiDescription =
    host(button("第" & $i & "行",key=keys[i],
      styles=style({"height":(if fixedHeight>0 or i mod 2==0:"28" else:"36")}),
      onClick=proc(e:Event)=
        doAssert i==59
        acceptRow())),
    rowHeight=fixedHeight,estimatedHeight=28,overscan=2,
    styles=style({"width":"full","height":"full"}))
  start()
  doAssert run(componentApplication(hostShell(column(@[]),@[list]),"GTK Virtual List",360,220),@[])==0
  doAssert finished()!=0
  echo "virtual list row height ",fixedHeight," scroll/focus/activation passed"
