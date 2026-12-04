#ifndef LEAF_GTK4_WORKSPACE_H
#define LEAF_GTK4_WORKSPACE_H
#include "events.h"
typedef struct {
    GWeakRef owner;int mode;gboolean dragging;guint64 version;
    graphene_rect_t origin;int width,height;
} LeafWorkspaceGrip;
static void leaf_work_free(gpointer data){LeafWorkspaceGrip *g=data;g_weak_ref_clear(&g->owner);g_free(g);}
static void leaf_work_begin(GtkGestureDrag *drag,double x,double y,LeafWorkspaceGrip *g){
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(drag)),*root=g_weak_ref_get(&g->owner);
    g->dragging=FALSE;if(!root)return;
    if(g->mode && gtk_widget_is_sensitive(v) && gtk_widget_compute_bounds(v,root,&g->origin)){
        g->width=gtk_widget_get_width(root);g->height=gtk_widget_get_height(root);
        g->version=*(guint64*)g_object_get_data(G_OBJECT(root),"leaf-work-version");g->dragging=TRUE;
    }
    g_object_unref(root);
}
static void leaf_work_update(GtkGestureDrag *drag,double dx,double dy,LeafWorkspaceGrip *g){
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(drag));
    if(g->dragging && gtk_drag_check_threshold(v,0,0,(int)dx,(int)dy)){
        gtk_gesture_set_state(GTK_GESTURE(drag),GTK_EVENT_SEQUENCE_CLAIMED);gtk_widget_grab_focus(v);
    }
}
static void leaf_work_end(GtkGestureDrag *drag,double dx,double dy,LeafWorkspaceGrip *g){
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(drag));
    if(!g->dragging)return;g->dragging=FALSE;
    GtkWidget *root=g_weak_ref_get(&g->owner);if(!root)return;
    double sx,sy;graphene_rect_t rect;
    GtkRoot *top=gtk_widget_get_root(root);
    if(GTK_IS_WINDOW(top) && gtk_window_is_active(GTK_WINDOW(top)) && gtk_widget_get_mapped(v) &&
       gtk_widget_is_sensitive(v) && gtk_drag_check_threshold(v,0,0,(int)dx,(int)dy) &&
       g->width==gtk_widget_get_width(root) && g->height==gtk_widget_get_height(root) &&
       g->version==*(guint64*)g_object_get_data(G_OBJECT(root),"leaf-work-version") &&
       gtk_widget_compute_bounds(v,root,&rect) && graphene_rect_equal(&rect,&g->origin) &&
       gtk_gesture_drag_get_start_point(drag,&sx,&sy)){
        leaf_gtk_record(g_object_get_data(G_OBJECT(v),"leaf-wire"),86,g_strdup_printf("%d:%d",
            (int)round(rect.origin.x+sx+dx),(int)round(rect.origin.y+sy+dy)));
    }
    g_object_unref(root);
}
static void leaf_work_cancel(GtkGesture *drag,GdkEventSequence *sequence,LeafWorkspaceGrip *g){g->dragging=FALSE;}
static gboolean leaf_work_key(GtkEventControllerKey *ctl,guint key,guint code,GdkModifierType mods,LeafWorkspaceGrip *g){
    if(key==GDK_KEY_Escape && g->dragging){g->dragging=FALSE;return TRUE;}
    if(g->mode<2 || mods & (GDK_CONTROL_MASK|GDK_ALT_MASK|GDK_SHIFT_MASK))return FALSE;
    int k;switch(key){case GDK_KEY_Left:k=80;break;case GDK_KEY_Right:k=81;break;
      case GDK_KEY_Up:k=82;break;case GDK_KEY_Down:k=83;break;
      case GDK_KEY_Home:if(g->mode!=3)return FALSE;k=84;break;
      case GDK_KEY_End:if(g->mode!=3)return FALSE;k=85;break;default:return FALSE;}
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(ctl));
    leaf_gtk_record(g_object_get_data(G_OBJECT(v),"leaf-wire"),k,NULL);return TRUE;
}
static void leaf_work_version(GtkWidget *root){
    guint64 *n=g_object_get_data(G_OBJECT(root),"leaf-work-version");
    if(!n){n=g_new0(guint64,1);g_object_set_data_full(G_OBJECT(root),"leaf-work-version",n,g_free);}++*n;
}
static void leaf_work_grip(GtkWidget *v,GtkWidget *root,int mode){
    LeafWorkspaceGrip *g=g_object_get_data(G_OBJECT(v),"leaf-grip");
    if(!g){
        g=g_new0(LeafWorkspaceGrip,1);g_weak_ref_init(&g->owner,root);
        g_object_set_data_full(G_OBJECT(v),"leaf-grip",g,leaf_work_free);
        GtkGesture *drag=gtk_gesture_drag_new();gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(drag),GTK_PHASE_CAPTURE);
        g_signal_connect(drag,"drag-begin",G_CALLBACK(leaf_work_begin),g);
        g_signal_connect(drag,"drag-update",G_CALLBACK(leaf_work_update),g);
        g_signal_connect(drag,"drag-end",G_CALLBACK(leaf_work_end),g);
        g_signal_connect(drag,"cancel",G_CALLBACK(leaf_work_cancel),g);gtk_widget_add_controller(v,GTK_EVENT_CONTROLLER(drag));
        GtkEventController *k=gtk_event_controller_key_new();gtk_event_controller_set_propagation_phase(k,GTK_PHASE_CAPTURE);
        g_signal_connect(k,"key-pressed",G_CALLBACK(leaf_work_key),g);gtk_widget_add_controller(v,k);
    }else g_weak_ref_set(&g->owner,root);
    g->mode=mode;if(!mode)g->dragging=FALSE;
}
#endif
