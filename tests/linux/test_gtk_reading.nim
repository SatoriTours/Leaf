import std/strutils
import leaf
import leaf/components
import leaf/reading
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit: """
#include <gtk/gtk.h>
static int stage;
static GtkScrolledWindow *list;
static GtkLabel *paragraph,*last;
static void inspect(GtkWidget *w) {
  if(GTK_IS_SCROLLED_WINDOW(w)) list=GTK_SCROLLED_WINDOW(w);
  if(GTK_IS_LABEL(w)){
    const char *s=gtk_label_get_text(GTK_LABEL(w));
    if(g_str_has_prefix(s,"开始")) paragraph=GTK_LABEL(w);
    if(!strcmp(s,"末行")) last=GTK_LABEL(w);
  }
  for(GtkWidget *c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c)) inspect(c);
}
static gboolean sample_reading(gpointer unused) {
  GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
  if(!w) return G_SOURCE_CONTINUE;
  list=NULL;paragraph=NULL;last=NULL;inspect(GTK_WIDGET(w));
  if(!stage && list && paragraph) {
    int width=gtk_widget_get_width(GTK_WIDGET(paragraph));
    int lines=pango_layout_get_line_count(gtk_label_get_layout(paragraph));
    if(width>0) {
      g_print("viewport=%d paragraph=%d wrapped lines=%d\n",gtk_widget_get_width(GTK_WIDGET(list)),width,lines);
      if(width>gtk_widget_get_width(GTK_WIDGET(list)) || lines<3) stage=-1;
      else stage=1;
    }
  }
  if(stage==1 && list) {
    GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(list);
    gtk_adjustment_set_value(a,gtk_adjustment_get_upper(a));
    if(last && gtk_widget_get_mapped(GTK_WIDGET(last))) {
      graphene_rect_t r;
      if(gtk_widget_compute_bounds(GTK_WIDGET(last),GTK_WIDGET(list),&r) &&
         r.origin.y>=-1 && r.origin.y+r.size.height<=gtk_widget_get_height(GTK_WIDGET(list))+1)
        stage=2;
    }
  }
  if(stage<0 || stage==2) gtk_window_close(w);
  g_object_unref(w);return (stage>=0 && stage<2);
}
static void start_reading(void){g_timeout_add(100,sample_reading,NULL);}
static int reading_result(void){return stage;}
""".}
proc startReading() {.importc:"start_reading",nodecl.}
proc readingResult():cint {.importc:"reading_result",nodecl.}
let document="开始" & "一段需要随视窗换行的正文".repeat(12) & "\n\n" &
  "一行\n\n".repeat(60) & "末行"
let viewer=defineComponent[int,int]("Reading",proc(ctx:MountContext,p:int):int=0,
  proc(ctx:ComponentContext,p,m:int):UiDescription=host(readingView("标题",document,"read")))
startReading()
doAssert run(componentApplication(component(viewer,0),"Reading",300,220),@[])==0
doAssert readingResult()==2
