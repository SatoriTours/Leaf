#ifndef LEAF_GTK4_MODAL_H
#define LEAF_GTK4_MODAL_H
#include "events.h"
#ifdef GDK_WINDOWING_X11
#include <gdk/x11/gdkx.h>
#include <X11/Xlib.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/wayland/gdkwayland.h>
#endif
enum { LEAF_DISMISS=52 };
typedef struct {
    GtkWindow *owner,*window;
    GtkWidget *root,*scrim,*card,*scroll,*prior;
    GdkSurface *surface;
    LeafGtkWire *wire;
    GtkEventController *keys;
    gboolean alert,sheet,presented,scrim_pressed,in_window;
    int w,h,x,y;
} LeafModal;
static int leaf_modal_supported(GtkWindow *owner){
    GdkDisplay *display=gtk_widget_get_display(GTK_WIDGET(owner));
#ifdef GDK_WINDOWING_X11
    if(GDK_IS_X11_DISPLAY(display))return TRUE;
#endif
#ifdef GDK_WINDOWING_WAYLAND
    if(GDK_IS_WAYLAND_DISPLAY(display))return TRUE;
#endif
    return FALSE;
}
/* Only X11 can position a separate dialog surface over its owner. */
static gboolean leaf_modal_needs_window(GtkWindow *owner){
    GdkDisplay *display=gtk_widget_get_display(GTK_WIDGET(owner));
#ifdef GDK_WINDOWING_X11
    return GDK_IS_X11_DISPLAY(display);
#else
    return FALSE;
#endif
}
static gboolean leaf_modal_close(GtkWindow *w,LeafModal *m){
    leaf_gtk_record(m->wire,LEAF_DISMISS,NULL);return TRUE;
}
static gboolean leaf_modal_key(GtkEventControllerKey *k,guint key,guint code,GdkModifierType mods,LeafModal *m){
    GtkWindow *window=m->window ? m->window : m->owner;
    if(leaf_focus_composing(window))return FALSE;
    if(key==GDK_KEY_Escape && leaf_popup_escape_target(window))return FALSE;
    if(leaf_popup_active_for(gtk_window_get_focus(window)))return FALSE;
    if(key==GDK_KEY_Escape){
        leaf_gtk_record(m->wire,LEAF_DISMISS,NULL);return TRUE;
    }
    if(key==GDK_KEY_Tab || key==GDK_KEY_ISO_Left_Tab) {
        GtkDirectionType dir=(key==GDK_KEY_ISO_Left_Tab || (mods&GDK_SHIFT_MASK)) ? GTK_DIR_TAB_BACKWARD : GTK_DIR_TAB_FORWARD;
        if(!gtk_widget_child_focus(m->root,dir)){
            /* GTK refuses to move past the last/first stop. Clearing the focus of
             * the window that owns the dialog makes the same move enter it again
             * at the first (forward) or last (backward) stop, so the ring wraps
             * inside the dialog instead of sticking on the edge widget or
             * reaching the page behind an in-window overlay. */
            GtkRoot *owner=gtk_widget_get_root(m->window ? GTK_WIDGET(m->window) : GTK_WIDGET(m->owner));
            if(GTK_IS_WINDOW(owner))gtk_window_set_focus(GTK_WINDOW(owner),NULL);
            gtk_widget_child_focus(m->root,dir);
        }
        return TRUE;
    }
    return FALSE;
}
/* The in-window dialog shares the owner's window, so its capture-phase key
 * controller must ignore keys whenever this modal is no longer the active one. */
static gboolean leaf_modal_key_window(GtkEventControllerKey *k,guint key,guint code,GdkModifierType mods,LeafModal *m){
    if(g_object_get_data(G_OBJECT(m->owner),"leaf-active-modal")!=m)return FALSE;
    return leaf_modal_key(k,key,code,mods,m);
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
/* Clicks land on the scrim only when they miss the dialog card, so an alert
 * consumes them without dismissing while a plain dialog requests dismissal. */
static void leaf_modal_scrim_pressed(GtkGestureClick *g,int n_press,double x,double y,LeafModal *m){
    m->scrim_pressed=TRUE;
}
static void leaf_modal_scrim_released(GtkGestureClick *g,int n_press,double x,double y,LeafModal *m){
    if(m->scrim_pressed && !m->alert)leaf_gtk_record(m->wire,LEAF_DISMISS,NULL);
    m->scrim_pressed=FALSE;
}
static void leaf_modal_free(gpointer data){
    LeafModal *m=data;
    GtkWidget *overlay=GTK_WIDGET(g_object_get_data(G_OBJECT(m->owner),"leaf-root"));
    if(m->surface)g_signal_handlers_disconnect_by_data(m->surface,m);
    if(m->in_window){
        if(m->keys)gtk_widget_remove_controller(GTK_WIDGET(m->owner),m->keys);
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(m->scroll),NULL);
        gtk_overlay_remove_overlay(GTK_OVERLAY(overlay),m->card);
        gtk_overlay_remove_overlay(GTK_OVERLAY(overlay),m->scrim);
    }else{
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(m->scroll),NULL);
        gtk_window_destroy(m->window);
        gtk_overlay_remove_overlay(GTK_OVERLAY(overlay),m->scrim);
    }
    g_object_set_data(G_OBJECT(m->owner),"leaf-active-modal",NULL);
    g_object_set_data(G_OBJECT(m->owner),"leaf-popup-modal-root",NULL);
    if(m->prior && gtk_widget_get_root(m->prior)==GTK_ROOT(m->owner) &&
        gtk_widget_is_sensitive(m->prior) && gtk_widget_get_mapped(m->prior))gtk_widget_grab_focus(m->prior);
    else gtk_widget_child_focus(GTK_WIDGET(m->owner),GTK_DIR_TAB_FORWARD);
    g_clear_weak_pointer(&m->prior);g_free(m);
}
/* Build the Wayland dialog inside the owner window: a scrim that blocks and
 * dismisses, and a dialogs-role card centred over it or docked to the right. */
static void leaf_modal_build_in_window(LeafModal *m,GtkWidget *overlay,const char *scope){
    m->in_window=TRUE;
    m->scrim=gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
    gtk_widget_add_css_class(m->scrim,"leaf-scrim");
    gtk_widget_set_hexpand(m->scrim,TRUE);gtk_widget_set_vexpand(m->scrim,TRUE);
    m->card=g_object_new(GTK_TYPE_BOX,"orientation",GTK_ORIENTATION_VERTICAL,
        "accessible-role",m->alert ? GTK_ACCESSIBLE_ROLE_ALERT_DIALOG : GTK_ACCESSIBLE_ROLE_DIALOG,NULL);
    gtk_widget_add_css_class(m->card,scope);
    gtk_widget_add_css_class(m->card,"leaf-modal-window");
    gtk_widget_set_halign(m->card,m->sheet ? GTK_ALIGN_END : GTK_ALIGN_CENTER);
    gtk_widget_set_valign(m->card,m->sheet ? GTK_ALIGN_FILL : GTK_ALIGN_CENTER);
    m->scroll=gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(m->scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
    gtk_box_append(GTK_BOX(m->card),m->scroll);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(m->scroll),m->root);
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay),m->scrim);
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay),m->card);
    GtkGesture *click=gtk_gesture_click_new();
    g_signal_connect(click,"pressed",G_CALLBACK(leaf_modal_scrim_pressed),m);
    g_signal_connect(click,"released",G_CALLBACK(leaf_modal_scrim_released),m);
    gtk_widget_add_controller(m->scrim,GTK_EVENT_CONTROLLER(click));
    m->keys=GTK_EVENT_CONTROLLER(gtk_event_controller_key_new());
    gtk_event_controller_set_propagation_phase(m->keys,GTK_PHASE_CAPTURE);
    g_signal_connect(m->keys,"key-pressed",G_CALLBACK(leaf_modal_key_window),m);
    gtk_widget_add_controller(GTK_WIDGET(m->owner),m->keys);
}
static void leaf_modal_build_window(LeafModal *m,GtkWidget *overlay,const char *scope){
    m->window=g_object_new(GTK_TYPE_WINDOW,"accessible-role",m->alert ? GTK_ACCESSIBLE_ROLE_ALERT_DIALOG : GTK_ACCESSIBLE_ROLE_DIALOG,NULL);
    gtk_window_set_transient_for(m->window,m->owner);gtk_window_set_modal(m->window,TRUE);
    gtk_window_set_decorated(m->window,FALSE);gtk_window_set_resizable(m->window,FALSE);
    gtk_window_set_destroy_with_parent(m->window,TRUE);
    gtk_widget_add_css_class(GTK_WIDGET(m->window),scope);
    gtk_widget_add_css_class(GTK_WIDGET(m->window),"leaf-modal-window");
    m->scrim=gtk_box_new(GTK_ORIENTATION_VERTICAL,0);gtk_widget_add_css_class(m->scrim,"leaf-scrim");
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay),m->scrim);
    m->scroll=gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(m->scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(m->scroll),m->root);
    gtk_window_set_child(m->window,leaf_popup_host(GTK_WIDGET(m->window),m->scroll));
    leaf_popup_window(m->window);
    g_signal_connect(m->window,"close-request",G_CALLBACK(leaf_modal_close),m);
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_modal_key),m);
    gtk_widget_add_controller(GTK_WIDGET(m->window),keys);
    m->keys=keys;
    gtk_widget_realize(GTK_WIDGET(m->owner));
    m->surface=gtk_native_get_surface(GTK_NATIVE(m->owner));
    g_signal_connect(m->surface,"event",G_CALLBACK(leaf_modal_background),m);
}
static LeafModal *leaf_modal_config(GtkWindow *owner,GtkWidget *root,int open,int alert,int sheet,
        int w,int h,const char *title,const char *scope) {
    LeafModal *m=g_object_get_data(G_OBJECT(root),"leaf-modal");
    if(!open){
        if(m)g_object_set_data(G_OBJECT(root),"leaf-modal",NULL);
        return NULL;
    }
    GtkWidget *overlay=GTK_WIDGET(g_object_get_data(G_OBJECT(owner),"leaf-root"));
    if(!m){
        m=g_new0(LeafModal,1);m->root=root;m->owner=owner;m->alert=alert;m->sheet=sheet;
        m->wire=g_object_get_data(G_OBJECT(root),"leaf-wire");
        g_set_weak_pointer(&m->prior,gtk_window_get_focus(owner));
        if(leaf_modal_needs_window(owner))leaf_modal_build_window(m,overlay,scope);
        else leaf_modal_build_in_window(m,overlay,scope);
        g_object_set_data(G_OBJECT(owner),"leaf-active-modal",m);
        g_object_set_data(G_OBJECT(owner),"leaf-popup-modal-root",root);
        g_object_set_data_full(G_OBJECT(root),"leaf-modal",m,leaf_modal_free);
        m->x=m->y=G_MININT;
    }
    if(m->in_window){
        gtk_accessible_update_property(GTK_ACCESSIBLE(m->card),GTK_ACCESSIBLE_PROPERTY_LABEL,title,-1);
    }else{
        gtk_window_set_title(m->window,title);
        gtk_accessible_update_property(GTK_ACCESSIBLE(m->window),GTK_ACCESSIBLE_PROPERTY_LABEL,title,-1);
    }
    if(w!=m->w || h!=m->h){
        m->w=w;m->h=h;
        if(!m->in_window)gtk_window_set_default_size(m->window,w,h);
        gtk_widget_set_size_request(m->scroll,w,h);
    }
    return m;
}
static void leaf_modal_sync(LeafModal *m,GtkWidget *initial) {
    if(!m)return;
    if(m->in_window){
        /* Centring and clipping are GTK's job here; only the first frame has to
         * hand the keyboard to the dialog so Tab and Escape stay inside it. */
        if(!m->presented){
            /* Grab only once GTK mapped the card: an unmapped overlay child
             * cannot take the keyboard away from the page behind it. */
            if(!gtk_widget_get_mapped(m->card))return;
            m->presented=TRUE;
            if(initial)gtk_widget_grab_focus(initial);
            else gtk_widget_child_focus(m->root,GTK_DIR_TAB_FORWARD);
        }
        return;
    }
#ifdef GDK_WINDOWING_X11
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
