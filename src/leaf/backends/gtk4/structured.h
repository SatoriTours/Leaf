#ifndef LEAF_GTK4_STRUCTURED_H
#define LEAF_GTK4_STRUCTURED_H
#include "events.h"
/* LEAF_KEY_SUBMIT + StructuredKey, LEAF_KEY_CLICK + StructuredKey. */
enum { LEAF_KEY_SUBMIT=16,LEAF_KEY_CLICK=32 };
static void leaf_preedit(GtkText *edit,const char *s,GtkWidget *v) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    wire->composing=s && *s;
}
static gboolean leaf_structured_key(GtkEventControllerKey *controller,guint key,guint code,
        GdkModifierType mods,LeafGtkWire *wire) {
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(controller));
    if(wire->composing || !gtk_widget_is_sensitive(v))return FALSE;
    int dir=-1;
    if(GTK_IS_ENTRY(v)) {
        if(!gtk_editable_get_editable(GTK_EDITABLE(v)))return FALSE;
        /* Only the declared edit family captures these keys. Don't steal
         * cursor movement or IME preedit from an ordinary entry. */
        if(wire->keys==1 || wire->keys==2) {
            if(key==GDK_KEY_Up)dir=1;
            if(key==GDK_KEY_Down)dir=2;
            if((mods&GDK_CONTROL_MASK) && key==GDK_KEY_Home)dir=3;
            if((mods&GDK_CONTROL_MASK) && key==GDK_KEY_End)dir=4;
        }else if(wire->keys==3 && key==GDK_KEY_Escape)dir=5;
        if(dir<0)return FALSE;
        leaf_gtk_record(wire,LEAF_KEY_SUBMIT+dir,g_strdup(gtk_editable_get_text(GTK_EDITABLE(v))));
    }else {
        switch(key) {
            case GDK_KEY_Up: dir=1;break;case GDK_KEY_Down: dir=2;break;
            case GDK_KEY_Home: dir=3;break;case GDK_KEY_End: dir=4;break;
            case GDK_KEY_Left: dir=6;break;case GDK_KEY_Right: dir=7;break;
            case GDK_KEY_Page_Up: dir=8;break;case GDK_KEY_Page_Down: dir=9;break;
            default:return FALSE;
        }
        leaf_gtk_record(wire,LEAF_KEY_CLICK+dir,NULL);
    }
    return TRUE;
}
static void leaf_key_controller(GtkWidget *v,LeafGtkWire *wire) {
    if(g_object_get_data(G_OBJECT(v),"leaf-key-controller"))return;
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_structured_key),wire);
    gtk_widget_add_controller(v,keys);
    g_object_set_data(G_OBJECT(v),"leaf-key-controller",keys);
    if(GTK_IS_ENTRY(v)) {
        GtkWidget *edit=gtk_widget_get_first_child(v);
        if(GTK_IS_TEXT(edit))
            g_signal_connect_object(edit,"preedit-changed",G_CALLBACK(leaf_preedit),v,0);
    }
}
static void leaf_edit_mode(GtkWidget *v,int keys,int readonly) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    wire->keys=keys;gtk_editable_set_editable(GTK_EDITABLE(v),!readonly);
    if(keys)leaf_key_controller(v,wire);
}
static void leaf_scale_value(GtkRange *r,LeafGtkWire *wire) {
    if(!wire->setting)leaf_gtk_record(wire,LEAF_EDIT,
        g_strdup_printf("%.0f",gtk_range_get_value(r)));
}
static void leaf_scale_set(GtkWidget *v,const char *title,int lo,int hi,int step,int value,
                          int enabled,int readonly) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");wire->setting=TRUE;
    gtk_adjustment_configure(gtk_range_get_adjustment(GTK_RANGE(v)),value,lo,hi,step,
        MIN((double)hi-lo,(double)step*10),0);
    gtk_widget_set_sensitive(v,enabled);
    gtk_widget_set_can_target(v,!readonly);
    gtk_widget_set_focusable(v,!readonly);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,title,
        GTK_ACCESSIBLE_PROPERTY_READ_ONLY,readonly,-1);
    wire->setting=FALSE;
}
#endif
