#ifndef LEAF_GTK4_CAROUSEL_H
#define LEAF_GTK4_CAROUSEL_H
#include "events.h"

/* Timeout only wakes the managed turn. The host arbitrates user input
 * first, then samples the live subtree before issuing an automatic intent. */
typedef struct { guint id,interval; gboolean due; } LeafCarouselClock;
static void leaf_carousel_stop(gpointer data){
    LeafCarouselClock *c=data;if(c->id)g_source_remove(c->id);g_free(c);
}
static gboolean leaf_carousel_due(gpointer data){
    LeafCarouselClock *c=data;c->due=TRUE;c->id=0;return G_SOURCE_REMOVE;
}
static int leaf_carousel_clock(GtkWidget *root,int interval){
    LeafCarouselClock *c=g_object_get_data(G_OBJECT(root),"leaf-clock");
    if(c && interval!=(int)c->interval){g_object_set_data(G_OBJECT(root),"leaf-clock",NULL);c=NULL;}
    if(!interval)return FALSE;
    if(!c){
        c=g_new0(LeafCarouselClock,1);c->interval=(guint)interval;
        g_object_set_data_full(G_OBJECT(root),"leaf-clock",c,leaf_carousel_stop);
        c->id=g_timeout_add(c->interval,leaf_carousel_due,c);
    }else if(c->due){g_object_set_data(G_OBJECT(root),"leaf-clock",NULL);return TRUE;}
    return FALSE;
}
static int leaf_carousel_available(GtkWidget *v){
    GtkRoot *root=gtk_widget_get_root(v);
    if(!GTK_IS_WINDOW(root) || !gtk_window_is_active(GTK_WINDOW(root)) ||
       !gtk_widget_get_mapped(v) || !gtk_widget_is_sensitive(v))return FALSE;
    GtkWidget *f=gtk_root_get_focus(root);if(f && (f==v || gtk_widget_is_ancestor(f,v)))return FALSE;
    GdkSurface *surf=gtk_native_get_surface(GTK_NATIVE(root));double x,y;
    GdkSeat *seat=gdk_display_get_default_seat(gtk_widget_get_display(v));
    GdkDevice *pointer=seat?gdk_seat_get_pointer(seat):NULL;
    if(pointer && gdk_surface_get_device_position(surf,pointer,&x,&y,NULL)){
        GtkWidget *hit=gtk_widget_pick(GTK_WIDGET(root),x,y,GTK_PICK_DEFAULT);
        if(hit && (hit==v || gtk_widget_is_ancestor(hit,v)))return FALSE;
    }
    return TRUE;
}
static gboolean leaf_carousel_key(GtkEventControllerKey *ctl,guint key,guint code,GdkModifierType mods,LeafGtkWire *wire){
    int k;switch(key){
      case GDK_KEY_Left:k=74;break;case GDK_KEY_Right:k=75;break;
      case GDK_KEY_Home:k=76;break;case GDK_KEY_End:k=77;break;default:return FALSE;
    }
    if(mods & (GDK_CONTROL_MASK|GDK_ALT_MASK|GDK_SHIFT_MASK))return FALSE;
    leaf_gtk_record(wire,k,NULL);return TRUE;
}
static void leaf_carousel_button(GtkWidget *v,int enabled){
    GtkEventController *old=g_object_get_data(G_OBJECT(v),"leaf-carousel-keys");
    if(old && !enabled){g_object_set_data(G_OBJECT(v),"leaf-carousel-keys",NULL);gtk_widget_remove_controller(v,old);}
    if(!old && enabled){
        GtkEventController *k=gtk_event_controller_key_new();
        g_signal_connect(k,"key-pressed",G_CALLBACK(leaf_carousel_key),g_object_get_data(G_OBJECT(v),"leaf-wire"));
        gtk_widget_add_controller(v,k);g_object_set_data(G_OBJECT(v),"leaf-carousel-keys",k);
    }
}
#endif
