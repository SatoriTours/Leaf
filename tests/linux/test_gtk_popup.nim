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
static int stage,handled,popup_count,done,clip_phase,resize_height;
static gint64 preedit_until;
static GtkWidget *combo,*other,*list,*generic,*close_button,*editor,*background,*remove_button;
static GtkWidget *original_editor,*destroyed_list,*destroyed_popup;
static GdkRectangle initial_anchor;
static double initial_offset;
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
   if(named(v,"背景"))background=v;
   if(named(v,"移除弹层"))remove_button=v;
 }
 if(GTK_IS_ENTRY(v))editor=v;
 for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))scan(c);
}
static GtkWidget *row(GtkWidget *v){
 if(GTK_IS_LIST_BOX(v))return GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(v),1));
 for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c)){
   GtkWidget *r=row(c);if(r)return r;
 }return NULL;
}
static void clicked(GtkWidget *v){g_signal_emit_by_name(v,"clicked");}
static GtkScrolledWindow *viewport(GtkWidget *v){
 return GTK_SCROLLED_WINDOW(gtk_widget_get_ancestor(v,GTK_TYPE_SCROLLED_WINDOW));
}
static void outside_click(GtkWindow *window){
 graphene_point_t point={4,4};
 g_assert_true(gtk_widget_compute_point(background,GTK_WIDGET(window),&point,&point));
 GListModel *controllers=gtk_widget_observe_controllers(GTK_WIDGET(window));
 gboolean delivered=FALSE;
 for(guint i=0;i<g_list_model_get_n_items(controllers) && !delivered;i++){
   GtkEventController *controller=g_list_model_get_item(controllers,i);
   if(GTK_IS_GESTURE_CLICK(controller) && gtk_event_controller_get_propagation_phase(controller)==GTK_PHASE_CAPTURE &&
       gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(controller))==0){
     g_signal_emit_by_name(controller,"pressed",1,(double)point.x,(double)point.y);
     delivered=TRUE;
   }
   g_object_unref(controller);
 }
 g_object_unref(controllers);g_assert_true(delivered);
}
static void owner_escape(GtkWindow *w){
 if(g_str_has_prefix(G_OBJECT_TYPE_NAME(gtk_widget_get_display(GTK_WIDGET(w))),"GdkX11")){
   int status=0;
   g_assert_true(g_spawn_command_line_sync("xdotool key Escape",NULL,NULL,&status,NULL));
   g_assert_true(g_spawn_check_wait_status(status,NULL));
 }else{
   GListModel *controllers=gtk_widget_observe_controllers(GTK_WIDGET(w));
   gboolean handled=FALSE;
   for(guint i=0;i<g_list_model_get_n_items(controllers) && !handled;i++){
     GObject *controller=g_list_model_get_item(controllers,i);
     if(GTK_IS_EVENT_CONTROLLER_KEY(controller))
       g_signal_emit_by_name(controller,"key-pressed",GDK_KEY_Escape,0,0,&handled);
     g_object_unref(controller);
   }
   g_object_unref(controllers);g_assert_true(handled);
 }
}
static gboolean clip_cycle(GtkWindow *w,GtkWidget *anchor,GtkWidget *popup){
 GtkAdjustment *scroll=gtk_scrolled_window_get_vadjustment(viewport(anchor));
 GdkRectangle rect;
 if(clip_phase==0){
   if(!gtk_widget_get_mapped(popup) || gtk_adjustment_get_page_size(scroll)<=0)return FALSE;
   GtkWidget *host=gtk_widget_get_parent(popup);
   g_assert_true(gtk_widget_get_native(host)==gtk_widget_get_native(anchor));
   g_assert_false(gtk_widget_is_ancestor(host,GTK_WIDGET(viewport(anchor))));
   g_assert_true(gtk_test_accessible_has_relation(GTK_ACCESSIBLE(anchor),GTK_ACCESSIBLE_RELATION_CONTROLS));
   g_assert_true(gtk_popover_get_pointing_to(GTK_POPOVER(popup),&initial_anchor));
   graphene_rect_t bounds;
   g_assert_true(gtk_widget_compute_bounds(anchor,GTK_WIDGET(viewport(anchor)),&bounds));
   initial_offset=gtk_adjustment_get_value(scroll);
   gtk_adjustment_set_value(scroll,initial_offset+bounds.origin.y+bounds.size.height/2);
   clip_phase++;return FALSE;
 }
 if(clip_phase==1){
   g_assert_true(gtk_widget_get_mapped(popup));
   g_assert_true(gtk_popover_get_pointing_to(GTK_POPOVER(popup),&rect));
   if(rect.height>=initial_anchor.height)return FALSE;
   g_assert_cmpint(rect.height,>,0);
   gtk_adjustment_set_value(scroll,gtk_adjustment_get_upper(scroll));
   clip_phase++;return FALSE;
 }
 GPtrArray *active=g_object_get_data(G_OBJECT(w),"leaf-popup-stack");
 if(clip_phase==2){
   if(gtk_widget_get_mapped(popup))return FALSE;
   gtk_test_accessible_assert_state(anchor,GTK_ACCESSIBLE_STATE_EXPANDED,TRUE);
   g_assert_nonnull(active);g_assert_cmpuint(active->len,==,0);
   g_assert_true(gtk_widget_grab_focus(background));
   gtk_adjustment_set_value(scroll,initial_offset);
   clip_phase++;return FALSE;
 }
 if(!gtk_widget_get_mapped(popup))return FALSE;
 g_assert_true(gtk_popover_get_pointing_to(GTK_POPOVER(popup),&rect));
 g_assert_true(gdk_rectangle_equal(&rect,&initial_anchor));
 g_assert_true(gtk_window_get_focus(w)==background);
 g_assert_cmpuint(active->len,==,1);
 clip_phase=0;
 return TRUE;
}
static gboolean check(gpointer unused){
 GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);if(!w)return G_SOURCE_CONTINUE;
 popup_count=0;combo=other=list=generic=close_button=editor=background=remove_button=NULL;scan(GTK_WIDGET(w));
 if(stage==14){
   g_assert_cmpint(handled,==,12);
   g_assert_null(destroyed_popup);g_assert_null(destroyed_list);
   g_assert_cmpint(popup_count,==,0);
   GPtrArray *active=g_object_get_data(G_OBJECT(w),"leaf-popup-stack");
   g_assert_cmpuint(active->len,==,0);
   done=1;gtk_window_close(w);
 }else if(combo && other && list && generic && close_button && background && remove_button && gtk_widget_get_width(combo)>0){
   switch(stage){
    case 0:clicked(combo);stage++;break; /* rejected open */
    case 1:if(handled==1){g_assert_cmpint(popup_count,==,0);clicked(combo);stage++;}break;
    case 2:
      if(handled<2)break;
      g_assert_cmpint(handled,==,2);
      if(!clip_cycle(w,combo,list))break;
      g_assert_true(gtk_widget_get_mapped(list));GtkWidget *r=row(list);g_assert_nonnull(r);
      g_signal_emit_by_name(gtk_widget_get_parent(r),"row-activated",r);stage++;
      break;
    case 3:if(handled==4){
      g_assert_true(gtk_widget_get_mapped(list)); /* rejected change AND close */
      g_assert_true(named(combo,"选项: 首选"));GtkWidget *r=row(list);
      g_signal_emit_by_name(gtk_widget_get_parent(r),"row-activated",r);stage++;
    }break;
    case 4:if(handled==6 && !popup_count){
      g_assert_true(named(combo,"选项: 次选") && named(list,"选项: 次选"));
      clicked(other);stage++;
    }break;
    case 5:if(handled==7 && popup_count==1){
      g_assert_true(gtk_widget_get_mapped(generic));
      GtkAdjustment *inside=gtk_scrolled_window_get_vadjustment(viewport(close_button));
      if(gtk_adjustment_get_page_size(inside)==0)break;
      g_assert_cmpfloat(gtk_adjustment_get_upper(inside),>,gtk_adjustment_get_page_size(inside)+100);
      if(!resize_height){
        original_editor=editor;
        gtk_editable_set_text(GTK_EDITABLE(editor),"保留草稿");
        g_assert_true(gtk_widget_grab_focus(editor));
        gtk_editable_select_region(GTK_EDITABLE(editor),1,3);
        resize_height=gtk_widget_get_height(GTK_WIDGET(w))+40;
        gtk_window_set_default_size(w,gtk_widget_get_width(GTK_WIDGET(w)),resize_height);
        break;
      }
      if(gtk_widget_get_height(GTK_WIDGET(w))<resize_height)break;
      int start,end;
      g_assert_true(editor==original_editor);
      g_assert_true(gtk_widget_is_ancestor(gtk_window_get_focus(w),editor));
      g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(editor)),==,"保留草稿");
      g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(editor),&start,&end));
      g_assert_cmpint(start,==,1);g_assert_cmpint(end,==,3);
      gtk_editable_set_position(GTK_EDITABLE(editor),2);
      stage++;
    }break;
    case 6:
      g_assert_cmpint(handled,==,7);
      if(!clip_cycle(w,other,generic))break;
      g_assert_true(editor==original_editor);
      g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(editor)),==,"保留草稿");
      g_assert_cmpint(gtk_editable_get_position(GTK_EDITABLE(editor)),==,2);
      stage++;break;
    case 7:if(gtk_widget_get_mapped(generic)){
      g_print("popup mapped, checking preedit Escape\n");
      g_assert_cmpint(handled,==,7);
      if(g_str_has_prefix(G_OBJECT_TYPE_NAME(gtk_widget_get_display(editor)),"GdkX11")){
        int status=0;
        g_assert_true(g_spawn_command_line_sync("xdotool search --onlyvisible --name ^Popup$ windowfocus",
            NULL,NULL,&status,NULL));
        g_assert_true(g_spawn_check_wait_status(status,NULL));
        gtk_widget_grab_focus(editor);
        g_signal_emit_by_name(gtk_widget_get_first_child(editor),"preedit-changed","漢");
        g_assert_true(g_spawn_command_line_sync("xdotool key Escape",
            NULL,NULL,&status,NULL));
        g_assert_true(g_spawn_check_wait_status(status,NULL));
      }
      preedit_until=g_get_monotonic_time()+250*G_TIME_SPAN_MILLISECOND;
      stage++;
    }break;
    case 8:
      g_assert_cmpint(handled,==,7);g_assert_true(gtk_widget_get_mapped(generic));
      if(g_get_monotonic_time()<preedit_until)break;
      g_signal_emit_by_name(gtk_widget_get_first_child(editor),"preedit-changed","");
      g_assert_true(gtk_widget_grab_focus(background));
      outside_click(w);stage++;break;
    case 9:if(handled==8){
      g_assert_true(gtk_widget_get_mapped(generic));
      g_assert_true(gtk_window_get_focus(w)==background);
      owner_escape(w);
      preedit_until=g_get_monotonic_time()+2*G_TIME_SPAN_SECOND;
      stage++;
    }break;
    case 10:
      if(handled==9 && !popup_count){
        g_assert_true(gtk_window_get_focus(w)==background);
        clicked(other);stage++;
      }else if(g_get_monotonic_time()>=preedit_until){
        g_assert_cmpint(handled,==,9);g_assert_cmpint(popup_count,==,0);
      }
      break;
    case 11:if(handled==10 && gtk_widget_get_mapped(generic)){
      clicked(close_button);stage++;
    }break;
    case 12:if(handled==11 && !popup_count){clicked(other);stage++;}break;
    case 13:if(handled==12 && gtk_widget_get_mapped(generic)){
      destroyed_popup=generic;destroyed_list=list;
      g_object_add_weak_pointer(G_OBJECT(generic),(gpointer *)&destroyed_popup);
      g_object_add_weak_pointer(G_OBJECT(list),(gpointer *)&destroyed_list);
      clicked(remove_button);stage++;
    }break;
   }
 }
 g_object_unref(w);return !done;
}
static void ack(void){handled++;g_print("popup requests handled=%d at stage=%d\n",handled,stage);}
static void drive(void){g_timeout_add(25,check,NULL);}
static int completed(void){return done;}
""".}
proc ack() {.importc,nodecl.}
proc drive() {.importc,nodecl.}
proc completed():cint {.importc,nodecl.}
type Model=tuple[value,draft:string,choice,panel,present:bool]
var opens,closes,changes,panelCloses=0
let page=defineComponent[int,State[Model]]("Popup",proc(ctx:MountContext,p:int):State[Model]=ctx.state(("first","",false,false,true)),
  proc(ctx:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=ctx.value(m)
    let setOpen:Callback=proc(e:Event)=
      if e.open:inc opens else:inc closes
      if (e.open and opens>1) or (not e.open and closes>1):
        discard m.update(proc(a:Model):Model=(a.value,a.draft,e.open,a.panel,a.present))
      ack()
    let setValue:Callback=proc(e:Event)=
      inc changes
      if changes>1:discard m.update(proc(a:Model):Model=(e.value,a.draft,a.choice,a.panel,a.present))
      ack()
    let setPanel:Callback=proc(e:Event)=
      if not e.open:inc panelCloses
      if e.open or panelCloses>1:discard m.update(proc(a:Model):Model=(a.value,a.draft,a.choice,e.open,a.present))
      ack()
    var children = @[ui.button("背景",key="background"),ui.button("移除弹层",key="remove",onClick=proc(e:Event)=
      discard m.update(proc(a:Model):Model=(a.value,a.draft,a.choice,a.panel,false)))]
    if v.present:
      children.add(ui.scrollArea(ui.scrollAreaContent(@[
        ui.select(ui.selectTrigger(),ui.selectContent(@[ui.selectItem("first","首选"),ui.selectItem("second","次选")]),
          value=v.value,open=v.choice,onChange=setValue,onOpenChange=setOpen,label="选项"),
        ui.popover(ui.popoverTrigger("打开面板"),ui.popoverContent(@[
          ui.scrollArea(ui.scrollAreaContent(@[ui.input(v.draft,onChange=proc(e:Event)=
            discard m.update(proc(a:Model):Model=(a.value,e.value,a.choice,a.panel,a.present))),ui.popoverClose("关闭面板"),
            column(@[],styles=style({"height":"320"}))]),120)]),
          open=v.panel,onOpenChange=setPanel,name="日期面板"),
        column(@[],styles=style({"height":"350"}))]),120))
    host(column(children)))
putEnv("GTK_A11Y","test")
drive()
doAssert run(componentApplication(component(page,0),"Popup",400,300).withNativeTheme(galleryLight),@[])==0
doAssert completed()==1
