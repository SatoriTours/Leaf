#ifndef LEAF_GTK4_NAVIGATION_H
#define LEAF_GTK4_NAVIGATION_H
#include "events.h"
typedef struct {int lo,hi,value;gboolean dragging;} LeafSplit;
static void leaf_split_request(GtkWidget *v,LeafSplit *s,int next){
    if(gtk_widget_is_sensitive(v))leaf_gtk_record(g_object_get_data(G_OBJECT(v),"leaf-wire"),
        LEAF_EDIT,g_strdup_printf("%d",CLAMP(next,s->lo,s->hi)));
}
static gboolean leaf_split_key(GtkEventControllerKey *k,guint key,guint code,GdkModifierType mods,LeafSplit *s){
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(k));int value=s->value;
    switch(key){
      case GDK_KEY_Escape:if(!s->dragging)return FALSE;s->dragging=FALSE;return TRUE;
      case GDK_KEY_Left:case GDK_KEY_Down:value-=25;break;
      case GDK_KEY_Right:case GDK_KEY_Up:value+=25;break;
      case GDK_KEY_Home:value=s->lo;break;case GDK_KEY_End:value=s->hi;break;
      default:return FALSE;
    }
    leaf_split_request(v,s,value);return TRUE;
}
static void leaf_split_begin(GtkGestureDrag *g,double x,double y,LeafSplit *s){
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g));gtk_widget_grab_focus(v);s->dragging=TRUE;
}
static void leaf_split_cancel(GtkGesture *g,GdkEventSequence *seq,LeafSplit *s){s->dragging=FALSE;}
static void leaf_split_end(GtkGestureDrag *g,double dx,double dy,LeafSplit *s){
    if(!s->dragging)return;
    s->dragging=FALSE;
    GtkWidget *v=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g)),*parent=gtk_widget_get_parent(v);
    int span=gtk_widget_get_width(parent)-gtk_widget_get_width(v);
    graphene_rect_t b;
    if(dx!=0 && span>0 && gtk_widget_compute_bounds(v,parent,&b))
        leaf_split_request(v,s,(int)llround((b.origin.x+dx)*1000.0/span));
}
static void leaf_split(GtkWidget *v,int lo,int hi,int value,int enabled,const char *name){
    LeafSplit *s=g_object_get_data(G_OBJECT(v),"leaf-split");
    if(!s){
        s=g_new0(LeafSplit,1);g_object_set_data_full(G_OBJECT(v),"leaf-split",s,g_free);
        gtk_widget_set_cursor_from_name(v,"col-resize");gtk_widget_set_focusable(v,TRUE);
        GtkEventController *keys=gtk_event_controller_key_new();g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_split_key),s);
        gtk_widget_add_controller(v,keys);
        GtkGesture *drag=gtk_gesture_drag_new();g_signal_connect(drag,"drag-begin",G_CALLBACK(leaf_split_begin),s);
        g_signal_connect(drag,"drag-end",G_CALLBACK(leaf_split_end),s);
        g_signal_connect(drag,"cancel",G_CALLBACK(leaf_split_cancel),s);gtk_widget_add_controller(v,GTK_EVENT_CONTROLLER(drag));
    }
    s->lo=lo;s->hi=hi;s->value=value;gtk_widget_set_sensitive(v,enabled);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name,
        GTK_ACCESSIBLE_PROPERTY_VALUE_MIN,(double)lo,GTK_ACCESSIBLE_PROPERTY_VALUE_MAX,(double)hi,
        GTK_ACCESSIBLE_PROPERTY_VALUE_NOW,(double)value,-1);
}
/* Managed GTK siblings are attached in handle-table order. Keyboard traversal
 * must instead follow the accepted model order, including across toolbar wraps. */
enum { LEAF_TABSTRIP=1,LEAF_TOOLBAR,LEAF_STEPS };
static gboolean leaf_nav_key(GtkEventControllerKey *k,guint key,guint code,GdkModifierType mods,GtkWidget *v){
    int family=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(v),"leaf-nav-family"));
    if(!family || (mods&(GDK_CONTROL_MASK|GDK_ALT_MASK|GDK_SUPER_MASK)))return FALSE;
    int dir=0,extreme=0;
    if(key==GDK_KEY_Home || key==GDK_KEY_End){dir=key==GDK_KEY_Home?1:-1;extreme=1;}
    if(family!=LEAF_STEPS && (key==GDK_KEY_Left||key==GDK_KEY_Right))dir=key==GDK_KEY_Left?-1:1;
    if(family!=LEAF_TOOLBAR && (key==GDK_KEY_Up||key==GDK_KEY_Down))dir=key==GDK_KEY_Up?-1:1;
    gboolean tab=key==GDK_KEY_Tab || key==GDK_KEY_ISO_Left_Tab;
    if(tab && family==LEAF_TOOLBAR)dir=(mods&GDK_SHIFT_MASK)||key==GDK_KEY_ISO_Left_Tab?-1:1;
    if(!dir)return FALSE;
    int current=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(v),"leaf-nav-index")),score=G_MAXINT;
    GtkWidget *best=NULL;
    for(GtkWidget *c=gtk_widget_get_first_child(gtk_widget_get_parent(v));c;c=gtk_widget_get_next_sibling(c)){
        if(GPOINTER_TO_INT(g_object_get_data(G_OBJECT(c),"leaf-nav-family"))!=family ||
            !gtk_widget_is_sensitive(c)||!gtk_widget_get_mapped(c))continue;
        int index=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(c),"leaf-nav-index"));
        int distance=extreme?(dir>0?index:64-index):dir*(index-current);
        if(!extreme && distance<=0){if(tab)continue;distance+=64;}
        if(distance<score){best=c;score=distance;}
    }
    return best && gtk_widget_grab_focus(best);
}
static void leaf_nav_member(GtkWidget *v,int family,int index){
    if(!g_object_get_data(G_OBJECT(v),"leaf-nav-controller")){
        GtkEventController *keys=gtk_event_controller_key_new();
        gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
        g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_nav_key),v);
        gtk_widget_add_controller(v,keys);g_object_set_data(G_OBJECT(v),"leaf-nav-controller",keys);
    }
    g_object_set_data(G_OBJECT(v),"leaf-nav-family",GINT_TO_POINTER(family));
    g_object_set_data(G_OBJECT(v),"leaf-nav-index",GINT_TO_POINTER(index));
}
static void leaf_tab_activate(GtkButton *button,GtkWidget *strip){
    if(gtk_widget_is_sensitive(GTK_WIDGET(button)))leaf_gtk_record(g_object_get_data(G_OBJECT(strip),"leaf-wire"),
        LEAF_EDIT,g_strdup(g_object_get_data(G_OBJECT(button),"leaf-nav-id")));
}
static GtkWidget *leaf_tab_at(GtkWidget *v,int i){
    GtkWidget *child=gtk_widget_get_first_child(v);
    while(i-- && child)child=gtk_widget_get_next_sibling(child);
    return child;
}
static void leaf_tab(GtkWidget *v,int i,const char *id,const char *title,int selected,int enabled){
    GtkWidget *child=leaf_tab_at(v,i);
    if(!child){
        child=g_object_new(GTK_TYPE_BUTTON,"accessible-role",GTK_ACCESSIBLE_ROLE_TAB,NULL);
        gtk_box_append(GTK_BOX(v),child);
        g_signal_connect_object(child,"clicked",G_CALLBACK(leaf_tab_activate),v,0);
        leaf_nav_member(child,LEAF_TABSTRIP,i);
    }
    g_object_set_data_full(G_OBJECT(child),"leaf-nav-id",g_strdup(id),g_free);
    gtk_button_set_label(GTK_BUTTON(child),title);gtk_widget_set_sensitive(child,enabled);
    gtk_accessible_update_state(GTK_ACCESSIBLE(child),GTK_ACCESSIBLE_STATE_SELECTED,selected,-1);
    if(selected)gtk_widget_add_css_class(child,"suggested-action");
    else gtk_widget_remove_css_class(child,"suggested-action");
}
static void leaf_tabs_end(GtkWidget *v,int count,const char *name){
    GtkWidget *extra;
    while((extra=leaf_tab_at(v,count)))gtk_box_remove(GTK_BOX(v),extra);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
}
static gboolean leaf_scroll_key(GtkEventControllerKey *keys,guint key,guint code,GdkModifierType mods,GtkWidget *v){
    if(!gtk_widget_has_focus(v) || (mods&(GDK_CONTROL_MASK|GDK_ALT_MASK|GDK_SUPER_MASK)))return FALSE;
    GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(v));
    double dest=gtk_adjustment_get_value(a),page=gtk_adjustment_get_page_size(a);
    switch(key){
      case GDK_KEY_Up:dest-=gtk_adjustment_get_step_increment(a);break;
      case GDK_KEY_Down:dest+=gtk_adjustment_get_step_increment(a);break;
      case GDK_KEY_Page_Up:dest-=page;break;case GDK_KEY_Page_Down:dest+=page;break;
      case GDK_KEY_Home:dest=gtk_adjustment_get_lower(a);break;
      case GDK_KEY_End:dest=gtk_adjustment_get_upper(a)-page;break;
      default:return FALSE;
    }
    gtk_adjustment_set_value(a,dest);return TRUE;
}
static void leaf_scroll_focus(GtkGestureClick *g,int n,double x,double y,GtkWidget *v){
    for(GtkWidget *p=gtk_widget_pick(v,x,y,GTK_PICK_DEFAULT);p && p!=v;p=gtk_widget_get_parent(p))
        if(gtk_widget_get_focusable(p))return;
    gtk_widget_grab_focus(v);
}
static void leaf_scroll_keys(GtkWidget *v){
    if(g_object_get_data(G_OBJECT(v),"leaf-scroll-keys"))return;
    GtkGesture *click=gtk_gesture_click_new();
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click),GTK_PHASE_CAPTURE);
    g_signal_connect(click,"pressed",G_CALLBACK(leaf_scroll_focus),v);gtk_widget_add_controller(v,GTK_EVENT_CONTROLLER(click));
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_scroll_key),v);
    gtk_widget_add_controller(v,keys);g_object_set_data(G_OBJECT(v),"leaf-scroll-keys",keys);
}
#endif
