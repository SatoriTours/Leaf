## A dialog owns the first popup surface, and that popup owns the nested Select.
import std/os
import leaf
import leaf/components
import leaf/ui as ui

{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
static int stage,done,select_closes,panel_closes,dialog_closes;
static GtkWidget *outer,*inner,*trigger,*select_trigger,*dismiss;
static GtkWidget *outer_weak,*inner_weak;
static gboolean named(GtkWidget *v,const char *s){
 char *error=gtk_test_accessible_check_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,s);
 gboolean match=error==NULL;g_free(error);return match;
}
static void scan(GtkWidget *v){
 if(GTK_IS_POPOVER(v)){
   if(named(v,"面板"))outer=v;
   if(named(v,"选项: 甲"))inner=v;
 }else if(GTK_IS_BUTTON(v)){
   if(named(v,"打开面板"))trigger=v;
   if(named(v,"选项: 甲"))select_trigger=v;
   if(named(v,"关闭"))dismiss=v;
 }
 for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))scan(c);
}
static void click(GtkWidget *v){g_signal_emit_by_name(v,"clicked");}
static void escape(GtkWidget *popup){
 GListModel *list=gtk_widget_observe_controllers(popup);
 gboolean handled=FALSE;
 for(guint i=0;i<g_list_model_get_n_items(list) && !handled;i++){
   GObject *controller=g_list_model_get_item(list,i);
   if(GTK_IS_EVENT_CONTROLLER_KEY(controller))
     g_signal_emit_by_name(controller,"key-pressed",GDK_KEY_Escape,0,0,&handled);
   g_object_unref(controller);
 }
 g_object_unref(list);
 g_assert_true(handled);
}
static gboolean check(gpointer unused){
 GListModel *windows=gtk_window_get_toplevels();
 GtkWindow *w=g_list_model_get_item(windows,0);
 if(!w)return G_SOURCE_CONTINUE;
 outer=inner=trigger=select_trigger=dismiss=NULL;
 for(guint i=0;i<g_list_model_get_n_items(windows);i++){
   GtkWidget *v=g_list_model_get_item(windows,i);scan(v);g_object_unref(v);
 }
 switch(stage){
 case 0:if(outer && gtk_widget_get_mapped(outer) && select_trigger){
   g_assert_true(gtk_widget_get_native(gtk_widget_get_parent(outer))==gtk_widget_get_native(trigger));
   click(select_trigger);stage++;
 }break;
 case 1:if(inner && gtk_widget_get_mapped(inner)){
   g_assert_true(gtk_widget_get_native(gtk_widget_get_parent(inner))==GTK_NATIVE(outer));
   g_assert_true(gtk_widget_get_native(select_trigger)==GTK_NATIVE(outer));
   escape(inner);stage++;
 }break;
 case 2:if(select_closes==1){
   g_assert_cmpint(panel_closes,==,0);g_assert_cmpint(dialog_closes,==,0);
   g_assert_false(gtk_widget_get_mapped(inner));g_assert_true(gtk_widget_get_mapped(outer));
   g_assert_true(gtk_widget_grab_focus(select_trigger));
   escape(outer);stage++;
 }break;
 case 3:if(panel_closes==1){
   g_assert_cmpint(dialog_closes,==,0);g_assert_false(gtk_widget_get_mapped(outer));
   click(trigger);stage++;
 }break;
 case 4:if(gtk_widget_get_mapped(outer)){click(select_trigger);stage++;}break;
 case 5:if(inner && gtk_widget_get_mapped(inner)){
   outer_weak=outer;inner_weak=inner;
   g_object_add_weak_pointer(G_OBJECT(outer),(gpointer *)&outer_weak);
   g_object_add_weak_pointer(G_OBJECT(inner),(gpointer *)&inner_weak);
   click(dismiss);stage++;
 }break;
 case 6:if(dialog_closes==1){
   g_assert_cmpint(panel_closes,==,1);g_assert_cmpint(select_closes,==,1);
   g_assert_true(!outer || !gtk_widget_get_mapped(outer));
   g_assert_true(!inner || !gtk_widget_get_mapped(inner));
   done=1;gtk_window_close(w);
 }break;
 }
 g_object_unref(w);return !done;
}
static void drive(void){g_timeout_add(40,check,NULL);}
static void close_case(int kind){
 if(kind==0)select_closes++;
 if(kind==1)panel_closes++;
 if(kind==2)dialog_closes++;
}
static int completed(void){return done && !outer_weak && !inner_weak;}
""".}
proc drive() {.importc,nodecl.}
proc closeCase(kind:cint) {.importc:"close_case",nodecl.}
proc completed():cint {.importc,nodecl.}

type Model=tuple[dialog,panel,select:bool]
let page=defineComponent[int,State[Model]]("Popup domains",
  proc(ctx:MountContext,p:int):State[Model]=ctx.state((true,true,false)),
  proc(ctx:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=ctx.value(m)
    let select=ui.select(ui.selectTrigger(),ui.selectContent(@[ui.selectItem("a","甲")]),
      value="a",open=v.select,label="选项",onOpenChange=proc(e:Event)=
        if not e.open:closeCase(0)
        discard m.update(proc(a:Model):Model=(a.dialog,a.panel,e.open)))
    let popover=ui.popover(ui.popoverTrigger("打开面板"),ui.popoverContent(@[select]),
      open=v.panel,name="面板",onOpenChange=proc(e:Event)=
        if not e.open:closeCase(1)
        discard m.update(proc(a:Model):Model=(a.dialog,e.open,a.select)))
    host(column(@[ui.dialog("弹层页面",v.dialog,@[popover],onDismiss=proc(e:Event)=
      closeCase(2)
      discard m.update(proc(a:Model):Model=(false,a.panel,a.select)))])))
putEnv("GTK_A11Y","test")
drive()
doAssert run(componentApplication(component(page,0),"Popup domains",500,350).withNativeTheme(galleryLight),@[])==0
doAssert completed()==1
echo "modal and nested popup surfaces closed in order and released"
