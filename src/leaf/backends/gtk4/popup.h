#ifndef LEAF_GTK4_POPUP_H
#define LEAF_GTK4_POPUP_H
#include "events.h"
enum { LEAF_OPEN=48,LEAF_CLOSE,LEAF_CHOOSE };
typedef struct {
    GtkWidget *root,*pop,*scroll,*body,*anchor,*query;
    GtkWindow *window;
    LeafGtkWire *wire;
    gboolean select,open,shown,return_query;
    int candidate;
    GdkRectangle rect;
    char *name;
} LeafPopup;
static GPtrArray *leaf_popup_stack(GtkWindow *window) {
    GPtrArray *a=g_object_get_data(G_OBJECT(window),"leaf-popup-stack");
    if(!a){a=g_ptr_array_new();g_object_set_data_full(G_OBJECT(window),"leaf-popup-stack",a,(GDestroyNotify)g_ptr_array_unref);}
    return a;
}
static LeafPopup *leaf_popup_of(GtkWidget *v) {
    for(;v;v=gtk_widget_get_parent(v)){
        LeafPopup *p=g_object_get_data(G_OBJECT(v),"leaf-popup");
        if(p)return p;
    }
    return NULL;
}
static gboolean leaf_in(GtkWidget *child,GtkWidget *ancestor) {
    return child && ancestor && (child==ancestor || gtk_widget_is_ancestor(child,ancestor));
}
static gboolean leaf_popup_click(GtkWidget *button) {
    int action=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button),"leaf-popup-action"));
    if(!action)return FALSE;
    LeafPopup *p=leaf_popup_of(button);
    if(p)leaf_gtk_record(p->wire,action==2 || p->open ? LEAF_CLOSE : LEAF_OPEN,NULL);
    return TRUE;
}
static gboolean leaf_usable(GtkListBoxRow *row) {
    return row && gtk_widget_is_sensitive(GTK_WIDGET(row));
}
static void leaf_candidate(LeafPopup *p,int index) {
    GtkListBoxRow *r=gtk_list_box_get_row_at_index(GTK_LIST_BOX(p->body),index);
    if(!leaf_usable(r))return;
    p->candidate=index;gtk_list_box_select_row(GTK_LIST_BOX(p->body),r);
    if(!p->query && gtk_widget_get_mapped(GTK_WIDGET(r)))gtk_widget_grab_focus(GTK_WIDGET(r));
}
static void leaf_choose(LeafPopup *p,GtkListBoxRow *r) {
    if(!p->open || !leaf_usable(r))return;
    const char *key=g_object_get_data(G_OBJECT(r),"leaf-option");
    if(key){p->return_query=p->query!=NULL;leaf_gtk_record(p->wire,LEAF_CHOOSE,g_strdup(key));leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);}
}
static void leaf_row_activate(GtkListBox *list,GtkListBoxRow *r,LeafPopup *p){leaf_choose(p,r);}
static gboolean leaf_popup_key(GtkEventControllerKey *ctrl,guint key,guint code,GdkModifierType mods,gpointer data) {
    GtkWindow *window=GTK_WINDOW(gtk_widget_get_root(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(ctrl))));
    if(!window)return FALSE;
    GtkWidget *focus=gtk_window_get_focus(window);
    LeafPopup *p=leaf_popup_of(focus);
    if(!p || !p->anchor)return FALSE;
    if(leaf_in(focus,p->query)){
        LeafGtkWire *edit=g_object_get_data(G_OBJECT(p->query),"leaf-wire");
        if(edit && edit->composing)return FALSE;
    }
    if(!p->open){
        if(p->select && (leaf_in(focus,p->anchor)||leaf_in(focus,p->query)) &&
            (key==GDK_KEY_Up || key==GDK_KEY_Down || key==GDK_KEY_F4)) {
            leaf_gtk_record(p->wire,LEAF_OPEN,NULL);return TRUE;
        }
        return FALSE;
    }
    if(key==GDK_KEY_Escape) {p->return_query=p->query!=NULL;leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);return TRUE;}
    if(key==GDK_KEY_Tab || key==GDK_KEY_ISO_Left_Tab){
        if(!p->select && leaf_in(focus,p->pop)){
            GtkDirectionType dir=key==GDK_KEY_ISO_Left_Tab || (mods&GDK_SHIFT_MASK) ? GTK_DIR_TAB_BACKWARD : GTK_DIR_TAB_FORWARD;
            if(gtk_widget_child_focus(p->body,dir))return TRUE;
        }
        leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);return TRUE;
    }
    if(!p->select)return FALSE;
    GtkListBox *list=GTK_LIST_BOX(p->body);
    if(key==GDK_KEY_Return || key==GDK_KEY_KP_Enter || (key==GDK_KEY_space && !p->query)){
        leaf_choose(p,gtk_list_box_get_row_at_index(list,p->candidate));return TRUE;
    }
    gboolean back=key==GDK_KEY_Up || key==GDK_KEY_End;
    if(key!=GDK_KEY_Up && key!=GDK_KEY_Down && (p->query || (key!=GDK_KEY_Home && key!=GDK_KEY_End)))return FALSE;
    GtkWidget *last=gtk_widget_get_last_child(p->body);
    int n=last ? gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(last))+1 : 0;
    int i=key==GDK_KEY_Home ? -1 : key==GDK_KEY_End ? n : p->candidate;
    for(int k=0;k<n;k++){
        i=(i+(back ? -1:1)+n)%n;
        if(leaf_usable(gtk_list_box_get_row_at_index(list,i))) {leaf_candidate(p,i);break;}
    }
    return TRUE;
}
static void leaf_outside(GtkGestureClick *click,int n,double x,double y,GtkWindow *window) {
    GPtrArray *a=leaf_popup_stack(window); if(!a->len)return;
    LeafPopup *p=g_ptr_array_index(a,a->len-1);
    GtkWidget *target=gtk_widget_pick(GTK_WIDGET(window),x,y,GTK_PICK_DEFAULT);
    if(target && !leaf_in(target,p->root)){
        p->return_query=FALSE;
        leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);
    }
}
static void leaf_popup_window(GtkWindow *window) {
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_popup_key),NULL);
    gtk_widget_add_controller(GTK_WIDGET(window),keys);
    GtkGesture *click=gtk_gesture_click_new();gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click),0);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click),GTK_PHASE_CAPTURE);
    g_signal_connect(click,"pressed",G_CALLBACK(leaf_outside),window);
    gtk_widget_add_controller(GTK_WIDGET(window),GTK_EVENT_CONTROLLER(click));
}
static void leaf_popup_free(gpointer data) {
    LeafPopup *p=data;g_ptr_array_remove(leaf_popup_stack(p->window),p);
    g_clear_weak_pointer(&p->anchor);g_clear_weak_pointer(&p->query);
    g_signal_handlers_disconnect_by_data(p->pop,p);
    gtk_widget_unparent(p->pop);g_free(p->name);g_free(p);
}
/* GTK's own popup surface can close before the owner window sees Escape.
 * Turn it into a request too. If rejected, sync remaps the accepted panel. */
static void leaf_popup_closed(GtkPopover *popover,LeafPopup *p) {
    if(!p->open || !p->shown)return;
    p->shown=FALSE;g_ptr_array_remove(leaf_popup_stack(p->window),p);
    leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);
}
static LeafPopup *leaf_popup_get(GtkWindow *window,GtkWidget *root,int select) {
    LeafPopup *p=g_object_get_data(G_OBJECT(root),"leaf-popup");
    if(p)return p;
    p=g_new0(LeafPopup,1);p->window=window;p->root=root;p->select=select;
    p->wire=g_object_get_data(G_OBJECT(root),"leaf-wire");p->pop=gtk_popover_new();
    g_signal_connect(p->pop,"closed",G_CALLBACK(leaf_popup_closed),p);
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_popup_key),NULL);
    gtk_widget_add_controller(p->pop,keys);
    gtk_popover_set_autohide(GTK_POPOVER(p->pop),FALSE); /* non-modal; business state owns close */
    gtk_popover_set_has_arrow(GTK_POPOVER(p->pop),FALSE);
    gtk_widget_set_parent(p->pop,root);
    p->scroll=gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(p->scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
    p->body=select ? gtk_list_box_new() : gtk_fixed_new();
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(p->scroll),p->body);
    gtk_popover_set_child(GTK_POPOVER(p->pop),p->scroll);
    if(select){
        gtk_list_box_set_selection_mode(GTK_LIST_BOX(p->body),GTK_SELECTION_SINGLE);
        g_signal_connect(p->body,"row-activated",G_CALLBACK(leaf_row_activate),p);
    }
    g_object_set_data_full(G_OBJECT(root),"leaf-popup",p,leaf_popup_free);
    return p;
}
static void leaf_popup_part(GtkWidget *v,int action) {
    g_object_set_data(G_OBJECT(v),"leaf-popup-action",GINT_TO_POINTER(action));
}
static void leaf_popup_reset(LeafPopup *p) {
    GtkWidget *r;while((r=gtk_widget_get_first_child(p->body)))gtk_list_box_remove(GTK_LIST_BOX(p->body),r);
}
static void leaf_popup_item(LeafPopup *p,const char *key,const char *label,int disabled) {
    GtkWidget *r=gtk_list_box_row_new(),*l=gtk_label_new(label);
    gtk_label_set_xalign(GTK_LABEL(l),0);gtk_widget_set_margin_start(l,8);
    gtk_widget_set_size_request(r,-1,32);gtk_list_box_row_set_child(GTK_LIST_BOX_ROW(r),l);
    gtk_widget_set_sensitive(r,!disabled);g_object_set_data_full(G_OBJECT(r),"leaf-option",g_strdup(key),g_free);
    gtk_list_box_append(GTK_LIST_BOX(p->body),r);
}
static void leaf_popup_panel(LeafPopup *p,GtkWidget *v) {
    if(gtk_widget_get_parent(v)!=p->body)gtk_fixed_put(GTK_FIXED(p->body),v,0,0);
}
static void leaf_popup_config(LeafPopup *p,GtkWidget *anchor,GtkWidget *query,const char *name,
        int open,int width,int height,int candidate,int side,int align,int gap) {
    g_set_weak_pointer(&p->anchor,anchor);g_set_weak_pointer(&p->query,query);
    if(g_strcmp0(name,p->name)) {
        g_free(p->name);p->name=g_strdup(name);
        gtk_accessible_update_property(GTK_ACCESSIBLE(p->pop),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
    }
    if(p->select)gtk_accessible_update_property(GTK_ACCESSIBLE(anchor),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
    gtk_accessible_update_state(GTK_ACCESSIBLE(anchor),GTK_ACCESSIBLE_STATE_EXPANDED,open,-1);
    if(query)gtk_accessible_update_property(GTK_ACCESSIBLE(query),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
    if(candidate>=-1 && p->select){
        p->candidate=candidate;
        if(open && p->shown && candidate>=0)leaf_candidate(p,candidate);
    }
    p->open=open;gtk_widget_set_size_request(p->scroll,width,height);
    gtk_popover_set_position(GTK_POPOVER(p->pop),(GtkPositionType[]){GTK_POS_BOTTOM,GTK_POS_TOP,GTK_POS_LEFT,GTK_POS_RIGHT}[side]);
    GtkAlign a=(GtkAlign[]){GTK_ALIGN_START,GTK_ALIGN_CENTER,GTK_ALIGN_END}[align];
    gtk_widget_set_halign(p->pop,side<2?a:GTK_ALIGN_CENTER);
    gtk_widget_set_valign(p->pop,side<2?GTK_ALIGN_CENTER:a);
    gtk_popover_set_offset(GTK_POPOVER(p->pop),side==2 ? -gap : side==3 ? gap : 0,
        side==0 ? gap : side==1 ? -gap : 0);
    if(!open && p->return_query && !p->shown && query)gtk_widget_grab_focus(query);
    if(!open && p->shown) {
        gboolean restore=(query && p->return_query) || leaf_in(gtk_window_get_focus(p->window),p->pop);
        gtk_popover_popdown(GTK_POPOVER(p->pop));p->shown=FALSE;
        g_ptr_array_remove(leaf_popup_stack(p->window),p);
        if(restore)gtk_widget_grab_focus(query ? query : anchor);
    }
    if(!open)p->return_query=FALSE;
}
static void leaf_popup_sync(LeafPopup *p) {
    if(!p || !p->open || !p->anchor || !gtk_widget_get_mapped(p->anchor) || gtk_widget_get_width(p->anchor)<=0)return;
    graphene_rect_t b;if(!gtk_widget_compute_bounds(p->anchor,p->root,&b))return;
    GdkRectangle rect={(int)b.origin.x,(int)b.origin.y,(int)b.size.width,(int)b.size.height};
    gboolean moved=!gdk_rectangle_equal(&rect,&p->rect);
    if(!p->shown || moved){
        gtk_popover_set_pointing_to(GTK_POPOVER(p->pop),&rect);p->rect=rect;
    }
    if(!p->shown){
        gtk_popover_popup(GTK_POPOVER(p->pop));p->shown=TRUE;
        g_ptr_array_add(leaf_popup_stack(p->window),p);
        if(p->select){
            leaf_candidate(p,p->candidate);
            if(p->query)gtk_widget_grab_focus(p->query);
        }else gtk_widget_child_focus(p->body,GTK_DIR_TAB_FORWARD);
    }else if(moved)gtk_popover_present(GTK_POPOVER(p->pop));
}
#endif
