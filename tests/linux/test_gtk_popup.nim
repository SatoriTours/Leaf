## The real popup, trigger and app are separate authorities. Rejecting a
## request cannot mutate accepted visibility/value or rename a stale binding.
import leaf
import leaf/components
import leaf/ui as ui
import std/os
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
static int stage,handled,popup_count,done;
static GtkWidget *combo,*other,*list,*generic,*close_button;
static int named(GtkWidget *v,const char *s){
 char *m=gtk_test_accessible_check_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,s);
 gboolean ok=m==NULL;g_free(m);return ok;
}
static void scan(GtkWidget *v){
 if(GTK_IS_POPOVER(v)){
   popup_count+=gtk_widget_get_mapped(v);
   if(named(v,"选项: 首选") || named(v,"选项: 次选"))list=v;
   if(named(v,"日期面板"))generic=v;
 }
 if(GTK_IS_BUTTON(v)){
   if(named(v,"选项: 首选") || named(v,"选项: 次选"))combo=v;
   if(named(v,"打开面板"))other=v;
   if(named(v,"关闭面板"))close_button=v;
 }
 for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))scan(c);
}
static GtkWidget *row(GtkWidget *v){
 if(GTK_IS_LIST_BOX(v))return GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(v),1));
 for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c)){
   GtkWidget *r=row(c);if(r)return r;
 }return NULL;
}
static void clicked(GtkWidget *v){g_signal_emit_by_name(v,"clicked");}
static gboolean check(gpointer unused){
 GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);if(!w)return G_SOURCE_CONTINUE;
 popup_count=0;combo=other=list=generic=close_button=NULL;scan(GTK_WIDGET(w));
 if(combo && other && list && generic && close_button && gtk_widget_get_width(combo)>0){
   switch(stage){
    case 0:clicked(combo);stage++;break; /* rejected open */
    case 1:if(handled==1){g_assert_cmpint(popup_count,==,0);clicked(combo);stage++;}break;
    case 2:if(handled==2 && popup_count==1){
      g_assert_true(gtk_widget_get_mapped(list));GtkWidget *r=row(list);g_assert_nonnull(r);
      g_signal_emit_by_name(gtk_widget_get_parent(r),"row-activated",r);stage++;
    }break;
    case 3:if(handled==4){
      g_assert_true(gtk_widget_get_mapped(list)); /* rejected change AND close */
      g_assert_true(named(combo,"选项: 首选"));GtkWidget *r=row(list);
      g_signal_emit_by_name(gtk_widget_get_parent(r),"row-activated",r);stage++;
    }break;
    case 4:if(handled==6 && !popup_count){
      g_assert_true(named(combo,"选项: 次选") && named(list,"选项: 次选"));
      clicked(other);stage++;
    }break;
    case 5:if(handled==7 && popup_count==1){g_assert_true(gtk_widget_get_mapped(generic));clicked(close_button);stage++;}break;
    case 6:if(handled==8){
      g_assert_true(gtk_widget_get_mapped(generic));clicked(close_button);stage++;
    }break;
    case 7:if(handled==9 && !popup_count){done=1;gtk_window_close(w);}break;
   }
 }
 g_object_unref(w);return !done;
}
static void ack(void){handled++;}
static void drive(void){g_timeout_add(25,check,NULL);}
static int completed(void){return done;}
""".}
proc ack() {.importc,nodecl.}
proc drive() {.importc,nodecl.}
proc completed():cint {.importc,nodecl.}
type Model=tuple[value:string,choice,panel:bool]
var opens,closes,changes,panelCloses=0
let page=defineComponent[int,State[Model]]("Popup",proc(ctx:MountContext,p:int):State[Model]=ctx.state(("first",false,false)),
  proc(ctx:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=ctx.value(m)
    let setOpen:Callback=proc(e:Event)=
      if e.open:inc opens else:inc closes
      if (e.open and opens>1) or (not e.open and closes>1):
        discard m.update(proc(a:Model):Model=(a.value,e.open,a.panel))
      ack()
    let setValue:Callback=proc(e:Event)=
      inc changes
      if changes>1:discard m.update(proc(a:Model):Model=(e.value,a.choice,a.panel))
      ack()
    let setPanel:Callback=proc(e:Event)=
      if not e.open:inc panelCloses
      if e.open or panelCloses>1:discard m.update(proc(a:Model):Model=(a.value,a.choice,e.open))
      ack()
    host(column(@[
      ui.select(ui.selectTrigger(),ui.selectContent(@[ui.selectItem("first","首选"),ui.selectItem("second","次选")]),
        value=v.value,open=v.choice,onChange=setValue,onOpenChange=setOpen,label="选项"),
      ui.popover(ui.popoverTrigger("打开面板"),ui.popoverContent(@[ui.popoverClose("关闭面板")]),
        open=v.panel,onOpenChange=setPanel,name="日期面板")])) )
putEnv("GTK_A11Y","test")
drive()
doAssert run(componentApplication(component(page,0),"Popup",400,300).withNativeTheme(galleryLight),@[])==0
doAssert completed()==1
