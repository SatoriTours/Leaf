#ifndef LEAF_GTK4_GALLERY_H
#define LEAF_GTK4_GALLERY_H
#include "events.h"

/* Real grouped GtkCheckButtons. Pointer activation can change active
 * without emitting activate. Collect native toggles and replay the accepted
 * group before delivering requests; peer unchecks aren't requests. */
static void leaf_radio_changed(GtkCheckButton *v,LeafGtkWire *wire) {
    if(wire->inbox->writing_radio)return;
    wire->inbox->radio_dirty=TRUE;
    if(gtk_check_button_get_active(v))leaf_gtk_record(wire,LEAF_TRUE,NULL);
}
static int leaf_radio_dirty(GtkWindow *window) {
    LeafGtkInbox *in=g_object_get_data(G_OBJECT(window),"leaf-inbox");
    gboolean dirty=in->radio_dirty;in->radio_dirty=FALSE;return dirty;
}
static gboolean leaf_radio_key(GtkEventControllerKey *keys,guint key,guint code,
        GdkModifierType mods,gpointer ignored) {
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(keys));
    GtkWidget *parent=gtk_widget_get_parent(v), *target=NULL;
    int index=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(v),"leaf-index"));
    gboolean horizontal=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(v),"leaf-horizontal"));
    gboolean back=key==GDK_KEY_Up || (horizontal && key==GDK_KEY_Left);
    gboolean forward=key==GDK_KEY_Down || (horizontal && key==GDK_KEY_Right);
    if(!back && !forward && key!=GDK_KEY_Home && key!=GDK_KEY_End)return FALSE;
    int best=G_MAXINT;
    for(GtkWidget *c=gtk_widget_get_first_child(parent);c;c=gtk_widget_get_next_sibling(c)) {
        if(!GTK_IS_CHECK_BUTTON(c) || !gtk_widget_is_sensitive(c))continue;
        int i=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(c),"leaf-index"));
        int distance=key==GDK_KEY_Home ? i : key==GDK_KEY_End ? G_MAXINT-1-i :
            back ? index-i : i-index;
        if((back || forward) && distance<=0) distance+=G_MAXINT;
        if(distance<best){best=distance;target=c;}
    }
    if(target && target!=v) {
        gtk_widget_grab_focus(target);
        if(horizontal)gtk_widget_activate(target);
    }
    return TRUE;
}
static GtkWidget *leaf_radio_new(LeafGtkWire *wire) {
    GtkWidget *v=g_object_new(GTK_TYPE_CHECK_BUTTON,"accessible-role",GTK_ACCESSIBLE_ROLE_RADIO,NULL);
    g_signal_connect(v,"toggled",G_CALLBACK(leaf_radio_changed),wire);
    GtkEventController *key=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(key,GTK_PHASE_CAPTURE);
    g_signal_connect(key,"key-pressed",G_CALLBACK(leaf_radio_key),NULL);
    gtk_widget_add_controller(v,key); return v;
}
static void leaf_radio_group(GtkWidget *v,GtkWidget *first,int index,int horizontal) {
    if(g_object_get_data(G_OBJECT(v),"leaf-first")!=first) {
        /* Don't unlink a first option already joined by a later sibling. */
        if(v!=first || g_object_get_data(G_OBJECT(v),"leaf-first"))
            gtk_check_button_set_group(GTK_CHECK_BUTTON(v),v==first ? NULL : GTK_CHECK_BUTTON(first));
        g_object_set_data(G_OBJECT(v),"leaf-first",first);
    }
    g_object_set_data(G_OBJECT(v),"leaf-index",GINT_TO_POINTER(index));
    g_object_set_data(G_OBJECT(v),"leaf-horizontal",GINT_TO_POINTER(horizontal));
}
static void leaf_toggle_changed(GtkToggleButton *v,LeafGtkWire *wire) {
    if(wire->setting)return;
    leaf_gtk_record(wire,wire->state ? LEAF_FALSE : LEAF_TRUE,NULL);
    wire->setting=TRUE;
    gtk_toggle_button_set_active(v,wire->state);
    wire->setting=FALSE;
}
static void leaf_toggle_set(GtkWidget *v,const char *name,int active,int enabled) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    wire->setting=TRUE;wire->state=active;
    gtk_button_set_label(GTK_BUTTON(v),name);
    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(v),active);
    gtk_widget_set_sensitive(v,enabled);
    wire->setting=FALSE;
}
static void leaf_name(GtkWidget *v,const char *name) {
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
}
static void leaf_phase_draw(GtkDrawingArea *area,cairo_t *cr,int w,int h,gpointer data) {
    GdkRGBA color;
    gtk_style_context_get_color(gtk_widget_get_style_context(GTK_WIDGET(area)),&color);
    gdk_cairo_set_source_rgba(cr,&color);
    int angle=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(area),"leaf-angle"));
    if(data) {
        double x=(w+w/3.)*angle/360.-w/3.;
        cairo_rectangle(cr,x,0,w/3.,h); cairo_fill(cr);
    } else {
        double a=angle*G_PI/180.; cairo_set_line_width(cr,2);
        cairo_set_line_cap(cr,CAIRO_LINE_CAP_ROUND);
        cairo_arc(cr,w*.5,h*.5,MAX(1,MIN(w,h)*.5-2),a,a+1.55*G_PI);cairo_stroke(cr);
    }
}
static void leaf_phase(GtkWidget *v,int rail,int angle,const char *name) {
    g_object_set_data(G_OBJECT(v),"leaf-angle",GINT_TO_POINTER(angle));
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(v),leaf_phase_draw,GINT_TO_POINTER(rail),NULL);
    leaf_name(v,name);gtk_widget_queue_draw(v);
}
/* GDK schedules a frame only while a mapped owner has managed animation
 * work. No business callback, layout or runtime update inside frame dispatch. */
typedef struct { guint tick; gboolean due; } LeafFrames;
static gboolean leaf_tick(GtkWidget *w,GdkFrameClock *clock,gpointer data) {
    ((LeafFrames *)data)->due=TRUE;return G_SOURCE_CONTINUE;
}
static int leaf_frame(GtkWidget *w,int pending) {
    LeafFrames *f=g_object_get_data(G_OBJECT(w),"leaf-frames");
    if(!f) {
        if(!pending)return 0;
        f=g_new0(LeafFrames,1);g_object_set_data_full(G_OBJECT(w),"leaf-frames",f,g_free);
    }
    gboolean animate=TRUE;
    g_object_get(gtk_widget_get_settings(w),"gtk-enable-animations",&animate,NULL);
    GdkSurface *surface=gtk_native_get_surface(GTK_NATIVE(w));
    gboolean visible=gtk_widget_get_mapped(w) && animate && surface &&
        !(gdk_toplevel_get_state(GDK_TOPLEVEL(surface)) & GDK_TOPLEVEL_STATE_MINIMIZED);
    if(pending && visible && !f->tick)f->tick=gtk_widget_add_tick_callback(w,leaf_tick,f,NULL);
    if((!pending || !visible) && f->tick) {
        gtk_widget_remove_tick_callback(w,f->tick);f->tick=0;f->due=FALSE;return -1;
    }
    if(f->due){f->due=FALSE;return 1;}
    return 0;
}
#endif
