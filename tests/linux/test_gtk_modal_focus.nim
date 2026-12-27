## Compare actual painted focus marks while GTK's input-mode heuristic is off.
## The modal capture controller still owns Tab, as it does in the Gallery.
import std/os
import leaf
import leaf/components
import leaf/ui as ui

{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
#include <math.h>

enum { BAND_WIDTH=12, BAND_HEIGHT=9 };
typedef guint32 FocusBand[BAND_WIDTH*BAND_HEIGHT];
static FocusBand cancel_focused, action_unfocused, cancel_unfocused, action_focused;
static GtkWidget *opener,*dialog,*cancel,*action;
static int stage,done;

static gboolean named(GtkWidget *v,const char *s){
    char *error=gtk_test_accessible_check_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,s);
    gboolean match=error==NULL;g_free(error);return match;
}
static void scan(GtkWidget *v){
    if(gtk_widget_has_css_class(v,"leaf-modal-window"))dialog=v;
    if(GTK_IS_BUTTON(v)){
        if(named(v,"打开确认对话框"))opener=v;
        if(named(v,"取消"))cancel=v;
        if(named(v,"确认归档"))action=v;
    }
    for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))scan(c);
}
static void painted_band(GtkWidget *button,FocusBand output){
    GtkWidget *parent=gtk_widget_get_parent(button);
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(button,parent,&bounds));
    int w=(int)ceilf(bounds.size.width), h=(int)ceilf(bounds.size.height);
    g_assert_cmpint(w,>,BAND_WIDTH);g_assert_cmpint(h,>,2+BAND_HEIGHT);
    GtkSnapshot *snapshot=gtk_snapshot_new();
    graphene_point_t origin={-bounds.origin.x,-bounds.origin.y};
    gtk_snapshot_translate(snapshot,&origin);
    gtk_widget_snapshot_child(parent,button,snapshot);
    GskRenderNode *node=gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    cairo_surface_t *surface=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,w,h);
    cairo_t *cr=cairo_create(surface);
    gsk_render_node_draw(node,cr);
    cairo_surface_flush(surface);
    unsigned char *pixels=cairo_image_surface_get_data(surface);
    int stride=cairo_image_surface_get_stride(surface);
    for(int y=0;y<BAND_HEIGHT;y++)
        memcpy(output+y*BAND_WIDTH,pixels+(y+2)*stride+(w-BAND_WIDTH)/2*4,BAND_WIDTH*4);
    cairo_destroy(cr);cairo_surface_destroy(surface);gsk_render_node_unref(node);
}
static double linear_channel(guint8 byte){
    double s=byte/255.;
    return s<=0.04045 ? s/12.92 : pow((s+0.055)/1.055,2.4);
}
static double luminance(guint32 color){
    return 0.2126*linear_channel(color>>16)+0.7152*linear_channel(color>>8)+0.0722*linear_channel(color);
}
static void expect_ring(const char *label,FocusBand focused,FocusBand unfocused){
    double row_contrast=1;
    for(int y=0;y<BAND_HEIGHT;y++){
        double least=100;
        for(int x=0;x<BAND_WIDTH;x++){
            int i=y*BAND_WIDTH+x;
            double a=luminance(focused[i]), b=luminance(unfocused[i]);
            least=MIN(least,(MAX(a,b)+0.05)/(MIN(a,b)+0.05));
        }
        row_contrast=MAX(row_contrast,least);
    }
    g_print("%s focus ring to button fill contrast %.2f:1\n",label,row_contrast);
    g_assert_cmpfloat(row_contrast,>=,3.0);
}
static void key(GtkWindow *window,guint key,GdkModifierType mods){
    GListModel *list=gtk_widget_observe_controllers(GTK_WIDGET(window));
    gboolean handled=FALSE;
    for(guint i=0;i<g_list_model_get_n_items(list) && !handled;i++){
        GObject *controller=g_list_model_get_item(list,i);
        if(GTK_IS_EVENT_CONTROLLER_KEY(controller))
            g_signal_emit_by_name(controller,"key-pressed",key,(guint)0,mods,&handled);
        g_object_unref(controller);
    }
    g_object_unref(list);g_assert_true(handled);
}
static gboolean inspect(gpointer unused){
    GListModel *windows=gtk_window_get_toplevels();
    GtkWindow *owner=g_list_model_get_item(windows,0);
    if(!owner)return G_SOURCE_CONTINUE;
    opener=dialog=cancel=action=NULL;
    for(guint i=0;i<g_list_model_get_n_items(windows);i++){
        GtkWidget *window=g_list_model_get_item(windows,i);
        scan(window);g_object_unref(window);
    }
    GtkWindow *modal=dialog ? GTK_WINDOW(gtk_widget_get_root(dialog)) : NULL;
    switch(stage){
    case 0:
        if(!opener || !gtk_widget_get_mapped(opener))break;
        gtk_window_set_focus_visible(owner,FALSE);
        g_assert_true(gtk_widget_grab_focus(opener));
        g_signal_emit_by_name(opener,"clicked");stage++;break;
    case 1:
        if(!cancel || !action || !gtk_widget_get_mapped(cancel) || gtk_widget_get_width(action)<=0)break;
        if(GTK_IS_WINDOW(dialog)){
            int status=0;
            g_assert_true(g_spawn_command_line_sync("xdotool search --onlyvisible --name ^Focus-contrast$ windowfocus",
                NULL,NULL,&status,NULL));
            g_assert_true(g_spawn_check_wait_status(status,NULL));
        }
        gtk_window_set_focus_visible(modal,FALSE);
        stage++;break;
    case 2:
        g_assert_false(gtk_window_get_focus_visible(modal));
        g_assert_true(gtk_window_get_focus(modal)==cancel);
        g_assert_true(gtk_widget_has_focus(cancel));
        g_assert_false(gtk_widget_has_visible_focus(cancel));
        painted_band(cancel,cancel_focused);painted_band(action,action_unfocused);
        key(modal,GDK_KEY_Tab,0);stage++;break;
    case 3:
        g_assert_true(gtk_window_get_focus(modal)==action);
        g_assert_true(gtk_widget_has_focus(action));
        g_assert_false(gtk_widget_has_visible_focus(action));
        painted_band(cancel,cancel_unfocused);painted_band(action,action_focused);
        expect_ring("secondary initial",cancel_focused,cancel_unfocused);
        expect_ring("primary Tab",action_focused,action_unfocused);
        key(modal,GDK_KEY_ISO_Left_Tab,GDK_SHIFT_MASK);stage++;break;
    case 4:
        g_assert_true(gtk_window_get_focus(modal)==cancel);
        painted_band(cancel,cancel_focused);
        expect_ring("secondary Shift+Tab",cancel_focused,cancel_unfocused);
        key(modal,GDK_KEY_Escape,0);stage++;break;
    case 5:
        g_assert_null(dialog);
        g_assert_true(gtk_window_get_focus(owner)==opener);
        g_assert_false(gtk_window_get_focus_visible(owner));
        done=1;gtk_window_close(owner);break;
    }
    g_object_unref(owner);return !done;
}
static void start(void){stage=done=0;g_timeout_add(65,inspect,NULL);}
static int finished(void){return done;}
""".}
proc start() {.importc,nodecl.}
proc finished():cint {.importc,nodecl.}

let page=defineComponent[int,State[bool]]("Dialog focus",
  proc(ctx:MountContext,p:int):State[bool]=ctx.state(false),
  proc(ctx:ComponentContext,p:int,opened:State[bool]):UiDescription =
    let close:Callback=proc(e:Event)=discard opened.set(false)
    host(column(@[
      ui.button("打开确认对话框",onClick=proc(e:Event)=discard opened.set(true)),
      ui.dialog("Focus-contrast",ctx.value(opened),footer= @[
        ui.button("取消",onClick=close,variant=UiVariant.secondary),
        ui.button("确认归档",onClick=close)],onDismiss=close,closable=false,width=340)])))

putEnv("GTK_A11Y","test")
for theme in [galleryLight,galleryDark]:
  echo theme
  start()
  doAssert run(componentApplication(component(page,0),"Dialog focus owner",560,360).withNativeTheme(theme),@[])==0
  doAssert finished()!=0
