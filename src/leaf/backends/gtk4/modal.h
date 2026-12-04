#ifndef LEAF_GTK4_MODAL_H
#define LEAF_GTK4_MODAL_H
#include "events.h"
#ifdef GDK_WINDOWING_X11
#include <gdk/x11/gdkx.h>
#include <X11/Xlib.h>
#endif
enum { LEAF_DISMISS=52 };
typedef struct {
    GtkWindow *owner,*window;
    GtkWidget *root,*scrim,*scroll,*prior;
    GdkSurface *surface;
    LeafGtkWire *wire;
    gboolean alert,sheet,presented,scrim_pressed;
    int w,h,x,y;
} LeafModal;
static int leaf_modal_supported(GtkWindow *owner){
#ifdef GDK_WINDOWING_X11
    return GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(owner)));
#else
    return FALSE;
#endif
}
static gboolean leaf_modal_close(GtkWindow *w,LeafModal *m){
    leaf_gtk_record(m->wire,LEAF_DISMISS,NULL);return TRUE;
}
static gboolean leaf_modal_key(GtkEventControllerKey *k,guint key,guint code,GdkModifierType mods,LeafModal *m){
    if(key==GDK_KEY_Escape){
        leaf_gtk_record(m->wire,LEAF_DISMISS,NULL);return TRUE;
    }
    if(key==GDK_KEY_Tab || key==GDK_KEY_ISO_Left_Tab) {
        GtkDirectionType dir=(key==GDK_KEY_ISO_Left_Tab || (mods&GDK_SHIFT_MASK)) ? GTK_DIR_TAB_BACKWARD : GTK_DIR_TAB_FORWARD;
        if(!gtk_widget_child_focus(m->root,dir)){
            gtk_window_set_focus(m->window,NULL);gtk_widget_child_focus(m->root,dir);
        }
        return TRUE;
    }
    return FALSE;
}
static gboolean leaf_modal_background(GdkSurface *s,GdkEvent *ev,LeafModal *m) {
    GdkEventType kind=gdk_event_get_event_type(ev);
    if(kind==GDK_BUTTON_PRESS || kind==GDK_TOUCH_BEGIN){
        m->scrim_pressed=TRUE;return TRUE;
    }
    if(kind==GDK_BUTTON_RELEASE || kind==GDK_TOUCH_END){
        if(m->scrim_pressed && !m->alert)leaf_gtk_record(m->wire,LEAF_DISMISS,NULL);
        m->scrim_pressed=FALSE;return TRUE;
    }
    if(kind==GDK_TOUCH_CANCEL)m->scrim_pressed=FALSE;
    return kind==GDK_KEY_PRESS ||
        kind==GDK_KEY_RELEASE || kind==GDK_SCROLL;
}
static void leaf_modal_free(gpointer data){
    LeafModal *m=data;
    g_signal_handlers_disconnect_by_data(m->surface,m);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(m->scroll),NULL);
    gtk_window_destroy(m->window);
    gtk_overlay_remove_overlay(GTK_OVERLAY(g_object_get_data(G_OBJECT(m->owner),"leaf-root")),m->scrim);
    g_object_set_data(G_OBJECT(m->owner),"leaf-active-modal",NULL);
    if(m->prior && gtk_widget_get_root(m->prior)==GTK_ROOT(m->owner) &&
        gtk_widget_is_sensitive(m->prior) && gtk_widget_get_mapped(m->prior))gtk_widget_grab_focus(m->prior);
    else gtk_widget_child_focus(GTK_WIDGET(m->owner),GTK_DIR_TAB_FORWARD);
    g_clear_weak_pointer(&m->prior);g_free(m);
}
static LeafModal *leaf_modal_config(GtkWindow *owner,GtkWidget *root,int open,int alert,int sheet,
        int w,int h,const char *title,const char *scope) {
    LeafModal *m=g_object_get_data(G_OBJECT(root),"leaf-modal");
    if(!open){
        if(m)g_object_set_data(G_OBJECT(root),"leaf-modal",NULL);
        return NULL;
    }
    if(!m){
        m=g_new0(LeafModal,1);m->root=root;m->owner=owner;m->alert=alert;m->sheet=sheet;
        m->wire=g_object_get_data(G_OBJECT(root),"leaf-wire");
        g_set_weak_pointer(&m->prior,gtk_window_get_focus(owner));
        m->window=g_object_new(GTK_TYPE_WINDOW,"accessible-role",alert ? GTK_ACCESSIBLE_ROLE_ALERT_DIALOG : GTK_ACCESSIBLE_ROLE_DIALOG,NULL);
        gtk_window_set_transient_for(m->window,owner);gtk_window_set_modal(m->window,TRUE);
        gtk_window_set_decorated(m->window,FALSE);gtk_window_set_resizable(m->window,FALSE);
        gtk_window_set_destroy_with_parent(m->window,TRUE);
        gtk_widget_add_css_class(GTK_WIDGET(m->window),scope);
        gtk_widget_add_css_class(GTK_WIDGET(m->window),"leaf-modal-window");
        m->scrim=gtk_box_new(GTK_ORIENTATION_VERTICAL,0);gtk_widget_add_css_class(m->scrim,"leaf-scrim");
        gtk_overlay_add_overlay(GTK_OVERLAY(g_object_get_data(G_OBJECT(owner),"leaf-root")),m->scrim);
        m->scroll=gtk_scrolled_window_new();
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(m->scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(m->scroll),root);
        gtk_window_set_child(m->window,m->scroll);
        g_signal_connect(m->window,"close-request",G_CALLBACK(leaf_modal_close),m);
        GtkEventController *keys=gtk_event_controller_key_new();
        gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
        g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_modal_key),m);
        gtk_widget_add_controller(GTK_WIDGET(m->window),keys);
        gtk_widget_realize(GTK_WIDGET(owner));
        m->surface=gtk_native_get_surface(GTK_NATIVE(owner));
        g_signal_connect(m->surface,"event",G_CALLBACK(leaf_modal_background),m);
        g_object_set_data(G_OBJECT(owner),"leaf-active-modal",m);
        g_object_set_data_full(G_OBJECT(root),"leaf-modal",m,leaf_modal_free);
        m->x=m->y=G_MININT;
    }
    gtk_window_set_title(m->window,title);
    gtk_accessible_update_property(GTK_ACCESSIBLE(m->window),GTK_ACCESSIBLE_PROPERTY_LABEL,title,-1);
    if(w!=m->w || h!=m->h){
        m->w=w;m->h=h;gtk_window_set_default_size(m->window,w,h);
        gtk_widget_set_size_request(m->scroll,w,h);
    }
    return m;
}
static void leaf_modal_sync(LeafModal *m,GtkWidget *initial) {
#ifdef GDK_WINDOWING_X11
    if(!m)return;
    gboolean first=!m->presented;
    if(first){gtk_window_present(m->window);m->presented=TRUE;}
    GdkSurface *child=gtk_native_get_surface(GTK_NATIVE(m->window));
    if(!child || !GDK_IS_X11_SURFACE(child))return;
    Display *d=gdk_x11_display_get_xdisplay(gdk_surface_get_display(child));
    int x=0,y=0;Window ignored;
    XTranslateCoordinates(d,gdk_x11_surface_get_xid(m->surface),DefaultRootWindow(d),0,0,&x,&y,&ignored);
    int scale=gtk_widget_get_scale_factor(GTK_WIDGET(m->owner));
    int ow=gtk_widget_get_width(GTK_WIDGET(m->owner)),oh=gtk_widget_get_height(GTK_WIDGET(m->owner));
    x+=scale*(m->sheet ? ow-m->w : (ow-m->w)/2);y+=scale*(m->sheet ? 0 : (oh-m->h)/2);
    if(x!=m->x || y!=m->y){
        XMoveWindow(d,gdk_x11_surface_get_xid(child),x,y);m->x=x;m->y=y;
    }
    if(first){
        if(initial)gtk_widget_grab_focus(initial);
        else gtk_widget_child_focus(m->root,GTK_DIR_TAB_FORWARD);
    }
#endif
}
#endif
