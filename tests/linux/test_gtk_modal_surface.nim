## Modals must stay usable when the toplevel cannot be positioned: on Wayland
## the dialog lives inside the owner window (GTK overlay), keeps focus, blocks
## the page behind it, survives a resize and requests dismissal from Escape.
## X11 keeps its positioned child window. Both paths are asserted here; run it
## inside a real Wayland session and inside a private X11 session.
import leaf
import leaf/components
import leaf/ui as ui
import std/os
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
#include <gdk/wayland/gdkwayland.h>
static int stage,done,toplevels,wayland;
static GtkWidget *open_button,*dialog,*scrim;
static int named(GtkWidget *v,const char *s){
 char *m=gtk_test_accessible_check_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,s);
 gboolean ok=m==NULL;g_free(m);return ok;
}
static void scan(GtkWidget *v){
 if(GTK_IS_BUTTON(v) && named(v,"显示安全确认"))open_button=v;
 if(!dialog && gtk_widget_has_css_class(v,"leaf-modal-window")){
  GtkAccessibleRole r=gtk_accessible_get_accessible_role(GTK_ACCESSIBLE(v));
  if(r==GTK_ACCESSIBLE_ROLE_DIALOG || r==GTK_ACCESSIBLE_ROLE_ALERT_DIALOG)dialog=v;
 }
 if(gtk_widget_has_css_class(v,"leaf-scrim"))scrim=v;
 for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))scan(c);
}
static GtkEventController *find(GtkWidget *v,int key){
 GListModel *l=gtk_widget_observe_controllers(v);
 GtkEventController *found=NULL;
 for(guint i=0;i<g_list_model_get_n_items(l)&&!found;++i){
  GtkEventController *c=g_list_model_get_item(l,i);
  if(key ? GTK_IS_EVENT_CONTROLLER_KEY(c) : GTK_IS_GESTURE_CLICK(c))found=c;
  else g_object_unref(c);
 }
 g_object_unref(l);return found;
}
/* Delivered to the same controller the user's keyboard would reach. */
static gboolean key_with(GtkWindow *w,guint sym,GdkModifierType mods){
 GtkWidget *target=wayland ? GTK_WIDGET(w) : GTK_WIDGET(gtk_widget_get_root(dialog));
 GtkEventController *k=find(target,1);g_assert_nonnull(k);
 gboolean handled=FALSE;
 g_signal_emit(k,g_signal_lookup("key-pressed",G_OBJECT_TYPE(k)),0,sym,(guint)0,mods,&handled);
 g_object_unref(k);return handled;
}
static gboolean key(GtkWindow *w,guint sym){return key_with(w,sym,(GdkModifierType)0);}
static void outside_click(GtkWidget *s){
 GtkEventController *g=find(s,0);g_assert_nonnull(g);
 g_signal_emit_by_name(g,"pressed",(int)1,4.0,4.0);
 g_signal_emit_by_name(g,"released",(int)1,4.0,4.0);
 g_object_unref(g);
}
static void click(GtkWidget *v){g_signal_emit_by_name(v,"clicked");}
/* Every Tab stop must stay on a dialog button: the exact widget, never the
 * page behind it, and never stuck on the same button. */
static GtkWidget *dialog_focus(GtkWindow *w);
static void expect_focus(GtkWindow *w,const char *label,int line){
 GtkWidget *f=dialog_focus(w);
 if(!f)g_print("no-focus at line %d\n",line);
 else if(!(gtk_widget_is_ancestor(f,dialog) || f==dialog))g_print("focus-left-dialog %s at line %d\n",G_OBJECT_TYPE_NAME(f),line);
 else if(f==open_button)g_print("focus-on-page-button at line %d\n",line);
 else if(label && !named(f,label))g_print("focus-label-mismatch at line %d, expected %s\n",line,label);
 g_assert_nonnull(f);
 g_assert_true(gtk_widget_is_ancestor(f,dialog) || f==dialog);
 g_assert_true(f!=open_button);
 if(label)g_assert_true(named(f,label));
}
/* In-window dialogs share the owner's focus; X11 dialogs own theirs. */
static GtkWidget *dialog_focus(GtkWindow *w){
 if(wayland)return gtk_window_get_focus(w);
 GtkWidget *root=GTK_WIDGET(gtk_widget_get_root(dialog));
 return root&&GTK_IS_WINDOW(root)?gtk_window_get_focus(GTK_WINDOW(root)):NULL;
}
static gboolean check(gpointer unused){
 GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
 if(!w)return G_SOURCE_CONTINUE;
 toplevels=(int)g_list_model_get_n_items(gtk_window_get_toplevels());
 wayland=GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(GTK_WIDGET(w)));
 open_button=dialog=scrim=NULL;
 for(int i=0;i<toplevels;++i){
  GtkWindow *t=g_list_model_get_item(gtk_window_get_toplevels(),i);
  if(t){scan(GTK_WIDGET(t));g_object_unref(t);}
 }
 switch(stage){
  case 0:
   g_assert_nonnull(open_button);
   g_assert_null(dialog);
   click(open_button);stage++;break;
  case 1:
   g_assert_nonnull(dialog);
   g_assert_true(gtk_widget_get_mapped(dialog));
   if(wayland){
    /* in-window: the dialog is the owner's descendant, never its own toplevel */
    g_assert_cmpint(toplevels,==,1);
    g_assert_true(gtk_widget_is_ancestor(dialog,GTK_WIDGET(w)));
    g_assert_nonnull(scrim);
    g_assert_true(gtk_widget_get_mapped(scrim));
    g_assert_cmpint(gtk_widget_get_width(scrim),==,gtk_widget_get_width(gtk_widget_get_parent(scrim)));
    g_assert_cmpint(gtk_widget_get_height(scrim),==,gtk_widget_get_height(gtk_widget_get_parent(scrim)));
    g_assert_true(gtk_widget_is_ancestor(gtk_window_get_focus(w),dialog));
    /* an alert consumes clicks outside itself and stays open */
    outside_click(scrim);
   }else{
    /* X11 keeps the positioned, modal child window over the owner */
    g_assert_cmpint(toplevels,==,2);
    g_assert_true(GTK_IS_WINDOW(dialog));
    g_assert_true(gtk_window_get_modal(GTK_WINDOW(dialog)));
    g_assert_true(gtk_widget_is_ancestor(dialog_focus(w),dialog));
   }
   stage++;break;
  case 2:
   g_assert_nonnull(dialog); /* the outside click was consumed, alert still open */
   g_assert_true(key(w,GDK_KEY_Escape));
   stage++;break;
  case 3:
   g_assert_null(dialog);
   g_assert_true(gtk_window_get_focus(w)==open_button); /* focus returned to the owner */
   click(open_button);stage++;break;
  case 4:
   g_assert_nonnull(dialog);
   expect_focus(w,"保留",__LINE__); /* the cancel button takes focus first */
   g_assert_true(key(w,GDK_KEY_Tab));
   expect_focus(w,"执行",__LINE__); /* forward to the action button */
   g_assert_true(key(w,GDK_KEY_Tab));
   expect_focus(w,"保留",__LINE__); /* forward wraps back to the first stop */
   g_assert_true(key(w,GDK_KEY_Tab));
   expect_focus(w,"执行",__LINE__);
   g_assert_true(key_with(w,GDK_KEY_Tab,GDK_SHIFT_MASK));
   expect_focus(w,"保留",__LINE__); /* backward to the first stop */
   g_assert_true(key_with(w,GDK_KEY_Tab,GDK_SHIFT_MASK));
   expect_focus(w,"执行",__LINE__); /* backward wraps to the last stop */
   g_assert_true(key_with(w,GDK_KEY_Tab,GDK_SHIFT_MASK));
   expect_focus(w,"保留",__LINE__);
   gtk_window_set_default_size(w,520,360); /* a tiling compositor resizing us */
   stage++;break;
  case 5:
   g_assert_nonnull(dialog);
   g_assert_true(gtk_widget_get_mapped(dialog));
   g_assert_true(gtk_widget_get_width(dialog)<=gtk_widget_get_width(GTK_WIDGET(w)));
   g_assert_true(gtk_widget_get_height(dialog)<=gtk_widget_get_height(GTK_WIDGET(w)));
   if(wayland)
    g_assert_cmpint(gtk_widget_get_width(scrim),==,gtk_widget_get_width(gtk_widget_get_parent(scrim)));
   g_assert_true(key(w,GDK_KEY_Escape));
   stage++;break;
  case 6:
   g_assert_null(dialog);
   done=1;gtk_window_close(w);break;
 }
 g_object_unref(w);
 return !done;
}
static void drive(void){g_timeout_add(40,check,NULL);}
static int completed(void){return done;}
static int saw_wayland(void){return wayland;}
""".}
proc drive() {.importc:"drive",nodecl.}
proc completed():cint {.importc:"completed",nodecl.}
proc sawWayland():cint {.importc:"saw_wayland",nodecl.}
type Model=tuple[opened:bool,dismissals,confirms,cancels:int]
let page=defineComponent[int,State[Model]]("Modal surface",proc(c:MountContext,p:int):State[Model]=c.state((false,0,0,0)),
  proc(c:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=c.value(m)
    let cancel:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(x.opened,x.dismissals,x.confirms,x.cancels+1))
    let confirm:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(false,x.dismissals,x.confirms+1,x.cancels))
    let dismiss:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(false,x.dismissals+1,x.confirms,x.cancels))
    let onOpen:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(true,x.dismissals,x.confirms,x.cancels))
    host(column(@[ui.button("显示安全确认",onOpen),text("dismissals=" & $v.dismissals & " confirms=" & $v.confirms & " cancels=" & $v.cancels),
      ui.alertDialog("安全确认",ui.alertDialogCancel("保留",cancel),v.opened,ui.alertDialogAction("执行",confirm),
        description="危险操作必须由用户明确确认",onDismiss=dismiss,width=280)])))
when isMainModule:
  putEnv("GTK_A11Y","test")
  drive()
  let code=run(componentApplication(component(page,0),"Modal surface",600,400).withNativeTheme(galleryLight))
  doAssert code==0
  doAssert completed()==1
  echo(if sawWayland()!=0: "wayland in-window modal verified" else: "x11 child-window modal verified")
