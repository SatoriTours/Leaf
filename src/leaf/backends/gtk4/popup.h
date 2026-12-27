#ifndef LEAF_GTK4_POPUP_H
#define LEAF_GTK4_POPUP_H
#include <math.h>
#include "events.h"
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/wayland/gdkwayland.h>
#endif
enum { LEAF_OPEN=48,LEAF_CLOSE,LEAF_CHOOSE };
typedef struct {
    GtkWidget *root,*pop,*scroll,*body,*anchor,*query;
    GtkWindow *window;
    LeafGtkWire *wire;
    gboolean select,open,shown,return_query,focus_on_show;
    int candidate,host_width,host_height;
    double surface_scale;
    GdkRectangle rect,output_rect;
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
static LeafPopup *leaf_popup_active_for(GtkWidget *focus) {
    LeafPopup *p=leaf_popup_of(focus);
    while(p && !p->shown)p=leaf_popup_of(gtk_widget_get_parent(p->root));
    return p;
}
static LeafPopup *leaf_popup_escape_target(GtkWindow *window) {
    GPtrArray *stack=g_object_get_data(G_OBJECT(window),"leaf-popup-stack");
    if(!stack)return NULL;
    GtkWidget *modal=g_object_get_data(G_OBJECT(window),"leaf-popup-modal-root");
    for(guint i=stack->len;i>0;i--){
        LeafPopup *p=stack->pdata[i-1];
        if(p->window!=window || !p->shown || !gtk_widget_get_mapped(p->pop))continue;
        if(!modal)return p;
        for(LeafPopup *owner=p;owner;owner=leaf_popup_of(gtk_widget_get_parent(owner->root)))
            if(leaf_in(owner->root,modal))return p;
    }
    return NULL;
}
static GtkWidget *leaf_popup_host(GtkWidget *native,GtkWidget *content) {
    /* Keep GDK's popup parent outside the moving viewport on each surface. */
    GtkWidget *host=gtk_overlay_new();
    gtk_overlay_set_child(GTK_OVERLAY(host),content);
    g_object_set_data(G_OBJECT(native),"leaf-popup-host",host);
    return host;
}
static void leaf_popup_hide(LeafPopup *p) {
    if(!p->shown)return;
    p->shown=FALSE;
    if(p->window){
        GPtrArray *a=leaf_popup_stack(p->window);
        g_ptr_array_remove(a,p);
        for(guint i=a->len;i>0;i=MIN(i-1,a->len)){
            LeafPopup *child=a->pdata[i-1];
            if(leaf_in(child->anchor,p->pop))leaf_popup_hide(child);
        }
        if(leaf_in(gtk_window_get_focus(p->window),p->pop))gtk_window_set_focus(p->window,NULL);
    }
    gtk_widget_set_visible(p->pop,FALSE);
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
static void leaf_candidate(LeafPopup *p,int index,gboolean take_focus) {
    GtkListBoxRow *r=gtk_list_box_get_row_at_index(GTK_LIST_BOX(p->body),index);
    if(!leaf_usable(r))return;
    p->candidate=index;gtk_list_box_select_row(GTK_LIST_BOX(p->body),r);
    if(take_focus && !p->query && gtk_widget_get_mapped(GTK_WIDGET(r)))gtk_widget_grab_focus(GTK_WIDGET(r));
}
static void leaf_choose(LeafPopup *p,GtkListBoxRow *r) {
    if(!p->open || !p->shown || !leaf_usable(r))return;
    const char *key=g_object_get_data(G_OBJECT(r),"leaf-option");
    if(key){p->return_query=p->query!=NULL;leaf_gtk_record(p->wire,LEAF_CHOOSE,g_strdup(key));leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);}
}
static void leaf_row_activate(GtkListBox *list,GtkListBoxRow *r,LeafPopup *p){leaf_choose(p,r);}
static gboolean leaf_popup_key(GtkEventControllerKey *ctrl,guint key,guint code,GdkModifierType mods,gpointer data) {
    GtkWindow *window=GTK_WINDOW(gtk_widget_get_root(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(ctrl))));
    if(!window)return FALSE;
    GtkWidget *focus=gtk_window_get_focus(window);
    if(key==GDK_KEY_Escape){
        LeafPopup *top=leaf_popup_escape_target(window);
        if(!top)return FALSE;
        if(leaf_focus_composing(window)){
            if(!leaf_popup_active_for(focus))return FALSE;
            gtk_event_controller_key_forward(ctrl,focus);
            return TRUE;
        }
        top->return_query=top->query && (leaf_in(focus,top->root) || leaf_in(focus,top->pop));
        leaf_gtk_record(top->wire,LEAF_CLOSE,NULL);
        return TRUE;
    }
    LeafPopup *p=leaf_popup_of(focus);
    if(!p || leaf_focus_composing(window))return FALSE;
    if(!p->open && p->anchor && p->select && (leaf_in(focus,p->anchor)||leaf_in(focus,p->query)) &&
            (key==GDK_KEY_Up || key==GDK_KEY_Down || key==GDK_KEY_F4)){
        leaf_gtk_record(p->wire,LEAF_OPEN,NULL);return TRUE;
    }
    p=leaf_popup_active_for(focus);
    if(!p || !p->anchor)return FALSE;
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
        if(leaf_usable(gtk_list_box_get_row_at_index(list,i))) {leaf_candidate(p,i,TRUE);break;}
    }
    return TRUE;
}
static void leaf_outside(GtkGestureClick *click,int n,double x,double y,GtkWindow *window) {
    GPtrArray *a=leaf_popup_stack(window); if(!a->len)return;
    LeafPopup *p=g_ptr_array_index(a,a->len-1);
    GtkWidget *target=gtk_widget_pick(GTK_WIDGET(window),x,y,GTK_PICK_DEFAULT);
    if(target && !leaf_in(target,p->root) && !leaf_in(target,p->pop)){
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
    LeafPopup *p=data;
    leaf_popup_hide(p);
    if(p->anchor)gtk_accessible_reset_relation(GTK_ACCESSIBLE(p->anchor),GTK_ACCESSIBLE_RELATION_CONTROLS);
    g_clear_weak_pointer(&p->anchor);g_clear_weak_pointer(&p->query);g_clear_weak_pointer(&p->window);
    g_signal_handlers_disconnect_by_data(p->pop,p);
    g_object_set_data(G_OBJECT(p->pop),"leaf-popup",NULL);
    GtkWidget *host=gtk_widget_get_parent(p->pop);
    if(host)gtk_overlay_remove_overlay(GTK_OVERLAY(host),p->pop);
    g_object_unref(p->pop);g_free(p->name);g_free(p);
}
/* GTK's own popup surface can close before the owner window sees Escape.
 * Turn it into a request too. If rejected, sync remaps the accepted panel. */
static void leaf_popup_closed(GtkPopover *popover,LeafPopup *p) {
    if(!p->open || !p->shown)return;
    leaf_popup_hide(p);
    if(p->anchor && gtk_widget_get_mapped(p->anchor))leaf_gtk_record(p->wire,LEAF_CLOSE,NULL);
}
static LeafPopup *leaf_popup_get(GtkWidget *root,int select) {
    LeafPopup *p=g_object_get_data(G_OBJECT(root),"leaf-popup");
    if(p)return p;
    p=g_new0(LeafPopup,1);p->root=root;p->select=select;
    p->wire=g_object_get_data(G_OBJECT(root),"leaf-wire");p->pop=g_object_ref_sink(gtk_popover_new());
    g_object_set_data(G_OBJECT(p->pop),"leaf-popup",p);
    g_signal_connect(p->pop,"closed",G_CALLBACK(leaf_popup_closed),p);
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_popup_key),NULL);
    gtk_widget_add_controller(p->pop,keys);
    gtk_popover_set_autohide(GTK_POPOVER(p->pop),FALSE); /* non-modal; business state owns close */
    gtk_popover_set_has_arrow(GTK_POPOVER(p->pop),FALSE);
    p->scroll=gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(p->scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
    p->body=select ? gtk_list_box_new() : gtk_fixed_new();
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(p->scroll),p->body);
    gtk_popover_set_child(GTK_POPOVER(p->pop),leaf_popup_host(p->pop,p->scroll));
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
    if(p->anchor!=anchor){
        if(p->anchor)gtk_accessible_reset_relation(GTK_ACCESSIBLE(p->anchor),GTK_ACCESSIBLE_RELATION_CONTROLS);
        gtk_accessible_update_relation(GTK_ACCESSIBLE(anchor),GTK_ACCESSIBLE_RELATION_CONTROLS,p->pop,NULL,-1);
    }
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
        if(open && p->shown && candidate>=0)leaf_candidate(p,candidate,TRUE);
    }
    if(open && !p->open)p->focus_on_show=TRUE;
    p->open=open;gtk_widget_set_size_request(p->scroll,width,height);
    GtkPositionType position=(GtkPositionType[]){GTK_POS_BOTTOM,GTK_POS_TOP,GTK_POS_LEFT,GTK_POS_RIGHT}[side];
    GtkAlign a=(GtkAlign[]){GTK_ALIGN_START,GTK_ALIGN_CENTER,GTK_ALIGN_END}[align];
    GtkAlign halign=side<2?a:GTK_ALIGN_CENTER,valign=side<2?GTK_ALIGN_CENTER:a;
    if(gtk_popover_get_position(GTK_POPOVER(p->pop))!=position ||
        gtk_widget_get_halign(p->pop)!=halign || gtk_widget_get_valign(p->pop)!=valign)p->rect.width=0;
    gtk_popover_set_position(GTK_POPOVER(p->pop),position);
    gtk_widget_set_halign(p->pop,halign);
    gtk_widget_set_valign(p->pop,valign);
    gtk_popover_set_offset(GTK_POPOVER(p->pop),side==2 ? -gap : side==3 ? gap : 0,
        side==0 ? gap : side==1 ? -gap : 0);
    if(!open && p->return_query && !p->shown && query && gtk_widget_get_mapped(query))gtk_widget_grab_focus(query);
    if(!open && p->shown) {
        gboolean restore=(query && p->return_query) || (p->window && leaf_in(gtk_window_get_focus(p->window),p->pop));
        leaf_popup_hide(p);
        if(restore)gtk_widget_grab_focus(query ? query : anchor);
    }
    if(!open)p->return_query=FALSE;
}
static gboolean leaf_popup_bounds(GtkWidget *anchor,GtkWidget *host,GdkRectangle *rect) {
    graphene_rect_t bounds,visible,clip=GRAPHENE_RECT_INIT(0,0,gtk_widget_get_width(host),gtk_widget_get_height(host));
    if(!gtk_widget_compute_bounds(anchor,host,&bounds) || !graphene_rect_intersection(&bounds,&clip,&visible))return FALSE;
    for(GtkWidget *v=gtk_widget_get_parent(anchor);v && v!=host;v=gtk_widget_get_parent(v)){
        if(!GTK_IS_VIEWPORT(v) && gtk_widget_get_overflow(v)!=GTK_OVERFLOW_HIDDEN)continue;
        bounds=visible;
        if(!gtk_widget_compute_bounds(v,host,&clip) || !graphene_rect_intersection(&bounds,&clip,&visible))return FALSE;
    }
    int x=(int)floorf(visible.origin.x),y=(int)floorf(visible.origin.y);
    *rect=(GdkRectangle){x,y,(int)ceilf(visible.origin.x+visible.size.width)-x,
        (int)ceilf(visible.origin.y+visible.size.height)-y};
    return visible.size.width>0 && visible.size.height>0;
}
#ifdef GDK_WINDOWING_WAYLAND
static void leaf_popup_refresh_anchor(GtkWidget *pop,GdkRectangle *rect,int width,int height) {
    /* GDK Wayland skips identical popup layouts. Change the span across the
       preferred side without moving its alignment point or either flip edge. */
    GtkPositionType side=gtk_popover_get_position(GTK_POPOVER(pop));
    gboolean vertical=side==GTK_POS_TOP || side==GTK_POS_BOTTOM;
    GtkAlign align=vertical ? gtk_widget_get_halign(pop) : gtk_widget_get_valign(pop);
    gboolean start=align==GTK_ALIGN_START,end=align==GTK_ALIGN_END;
    if(vertical && gtk_widget_get_direction(pop)==GTK_TEXT_DIR_RTL){
        start=align==GTK_ALIGN_END;end=align==GTK_ALIGN_START;
    }
    int *origin=vertical ? &rect->x : &rect->y;
    int *span=vertical ? &rect->width : &rect->height;
    int limit=vertical ? width : height;
    int delta=start || end ? 1 : 2;
    if(*span<=delta)delta=-MIN(delta,limit-*span);
    *span-=delta;
    *origin=CLAMP(*origin+(start ? 0 : end ? delta : delta/2),0,limit-*span);
}
#endif
static void leaf_popup_sync(LeafPopup *p) {
    if(!p)return;
    GtkNative *native=p->anchor ? gtk_widget_get_native(p->anchor) : NULL;
    GtkWidget *host=native ? g_object_get_data(G_OBJECT(native),"leaf-popup-host") : NULL;
    GtkRoot *root=host ? gtk_widget_get_root(host) : NULL;
    GtkWindow *window=GTK_IS_WINDOW(root) ? GTK_WINDOW(root) : NULL;
    GtkWidget *old_host=gtk_widget_get_parent(p->pop);
    if(old_host!=host || p->window!=window)leaf_popup_hide(p);
    if(old_host!=host){
        if(old_host)gtk_overlay_remove_overlay(GTK_OVERLAY(old_host),p->pop);
        if(host)gtk_overlay_add_overlay(GTK_OVERLAY(host),p->pop);
    }
    g_set_weak_pointer(&p->window,window);
    if(!p->open)return;
    if(!window || !gtk_widget_get_mapped(p->anchor)){
        p->return_query=FALSE;
        leaf_popup_hide(p);
        return;
    }
    GdkRectangle rect;
    if(!leaf_popup_bounds(p->anchor,host,&rect)){
        p->focus_on_show=FALSE;p->return_query=FALSE;
        leaf_popup_hide(p);
        return;
    }
    gboolean moved=!gdk_rectangle_equal(&rect,&p->rect);
    /* An unchanged anchor can need a different flip/slide after output scale or resize. */
    GdkSurface *surface=gtk_native_get_surface(native);
    GdkDisplay *display=surface ? gdk_surface_get_display(surface) : NULL;
    GdkMonitor *output=display ? gdk_display_get_monitor_at_surface(display,surface) : NULL;
    GdkRectangle output_rect=p->output_rect;
    if(output)gdk_monitor_get_geometry(output,&output_rect);
    double scale=surface ? gdk_surface_get_scale(surface) : p->surface_scale;
    int width=gtk_widget_get_width(host),height=gtk_widget_get_height(host);
    gboolean resized=p->host_width!=width || p->host_height!=height || p->surface_scale!=scale ||
        !gdk_rectangle_equal(&p->output_rect,&output_rect);
    p->host_width=width;p->host_height=height;p->surface_scale=scale;p->output_rect=output_rect;
    gboolean repoint=!p->shown || moved;
    GdkRectangle pointing=rect;
#ifdef GDK_WINDOWING_WAYLAND
    if(p->shown && resized && display && GDK_IS_WAYLAND_DISPLAY(display)){
        GdkRectangle current;
        if(gtk_popover_get_pointing_to(GTK_POPOVER(p->pop),&current) &&
            gdk_rectangle_equal(&current,&rect))leaf_popup_refresh_anchor(p->pop,&pointing,width,height);
        repoint=TRUE;
    }
#endif
    if(repoint){
        gtk_popover_set_pointing_to(GTK_POPOVER(p->pop),&pointing);p->rect=rect;
    }
    if(!p->shown){
        gtk_popover_popup(GTK_POPOVER(p->pop));p->shown=TRUE;
        g_ptr_array_add(leaf_popup_stack(p->window),p);
        if(p->select)leaf_candidate(p,p->candidate,p->focus_on_show);
        if(p->focus_on_show){
            if(p->query)gtk_widget_grab_focus(p->query);
            else if(!p->select)gtk_widget_child_focus(p->body,GTK_DIR_TAB_FORWARD);
        }
        p->focus_on_show=FALSE;
    }else if(resized && !repoint)gtk_popover_present(GTK_POPOVER(p->pop));
}
#endif
