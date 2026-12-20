## Check model rejection as well as acceptance on mapped native controls.
import leaf
import leaf/components
import leaf/ui as standard
import leaf/ui/[avatar,icons]
import std/options
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
static GtkCheckButton *check;
static GtkSwitch *sw;
static GtkLabel *caption;
static GtkEntry *entry;
static int images;
static void find_controls(GtkWidget *w){
  if(!gtk_widget_get_mapped(w))return;
  if(GTK_IS_CHECK_BUTTON(w))check=GTK_CHECK_BUTTON(w);
  if(GTK_IS_SWITCH(w))sw=GTK_SWITCH(w);
  if(GTK_IS_ENTRY(w))entry=GTK_ENTRY(w);
  if(GTK_IS_LABEL(w) && !strcmp(gtk_label_get_text(GTK_LABEL(w)),"Name"))caption=GTK_LABEL(w);
  if(gtk_accessible_get_accessible_role(GTK_ACCESSIBLE(w))==GTK_ACCESSIBLE_ROLE_IMG)images++;
  for(GtkWidget *c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c))find_controls(c);
}
static int sent,finished,handled;
static void ack(void){handled++;}
static gboolean tick(gpointer data){
  GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
  if(!w)return G_SOURCE_CONTINUE;
  images=0;find_controls(GTK_WIDGET(w));
  if(check && sw && entry && caption && handled==sent*2){
    g_assert_true(gtk_label_get_mnemonic_widget(caption)==GTK_WIDGET(entry));
    g_assert_cmpint(images,==,2);
    g_assert_cmpint(gtk_check_button_get_inconsistent(check),==,sent<2);
    g_assert_cmpint(gtk_switch_get_active(sw),==,sent==2);
    if(sent==2){finished=1;gtk_window_close(w);}
    else {sent++;gtk_widget_activate(GTK_WIDGET(check));gtk_widget_activate(GTK_WIDGET(sw));}
  }
  g_object_unref(w);
  return !finished;
}
static void drive(void){g_timeout_add(20,tick,NULL);}
static int complete(void){return finished;}
""".}
proc ack() {.importc,nodecl.}
proc drive() {.importc,nodecl.}
proc complete():cint {.importc,nodecl.}
type Model=tuple[tri:CheckState,toggle:bool]
var checks,switches=0
let example=defineComponent[int,State[Model]]("Checks",
  proc(ctx:MountContext,p:int):State[Model]=ctx.state((CheckState.mixed,false)),
  proc(ctx:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=ctx.value(m)
    let tri=standard.checkbox("Tri",v.tri,onChange=proc(e:Event)=
      doAssert e.checkState==some(CheckState.off)
      inc checks
      if checks==2:discard m.update(proc(old:Model):Model=(CheckState.off,old.toggle))
      ack())
    let sw=standard.switch("Notify",v.toggle,onChange=proc(e:Event)=
      doAssert e.checked and e.checkState.isNone
      inc switches
      if switches==2:discard m.update(proc(old:Model):Model=(old.tri,true))
      ack())
    host(standard.theme(UiColorMode.light,column(@[tri,sw,
      standard.field(@[standard.label("Name"),standard.input("")]),
      avatar.avatar("王"),icons.icon(ButtonIcon.star,"收藏")]))))
drive()
doAssert run(componentApplication(component(example,0),"Gallery controls",300,240).withNativeTheme(galleryLight),@[])==0
doAssert complete()==1 and checks==2 and switches==2
