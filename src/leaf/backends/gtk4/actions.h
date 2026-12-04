#ifndef LEAF_GTK4_ACTIONS_H
#define LEAF_GTK4_ACTIONS_H
#include "events.h"
enum { LEAF_MENU=51 };
static void leaf_menu_activate(GSimpleAction *action,GVariant *ignored,GtkWidget *v) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    const char *id=g_object_get_data(G_OBJECT(action),"leaf-id");
    GActionMap *current=g_object_get_data(G_OBJECT(v),"leaf-menu-model");
    if(current && g_action_map_lookup_action(current,g_action_get_name(G_ACTION(action)))==G_ACTION(action) &&
        gtk_widget_is_sensitive(v))leaf_gtk_record(wire,LEAF_MENU,g_strdup(id));
}
typedef struct {GMenu *menu;GSimpleActionGroup *actions;} LeafMenu;
static LeafMenu *leaf_menu_begin(void) {
    LeafMenu *m=g_new0(LeafMenu,1);m->menu=g_menu_new();m->actions=g_simple_action_group_new();return m;
}
static void leaf_menu_add(LeafMenu *m,GtkWidget *owner,const char *id,const char *label,int disabled) {
    /* Do not interpret user IDs as detailed GAction names. The menu has
     * stable opaque IDs; only enabled actions from the current model commit. */
    char key[24];g_snprintf(key,sizeof key,"item%d",g_menu_model_get_n_items(G_MENU_MODEL(m->menu)));
    GSimpleAction *a=g_simple_action_new(key,NULL);g_simple_action_set_enabled(a,!disabled);
    g_object_set_data_full(G_OBJECT(a),"leaf-id",g_strdup(id),g_free);
    g_signal_connect_object(a,"activate",G_CALLBACK(leaf_menu_activate),owner,0);
    g_action_map_add_action(G_ACTION_MAP(m->actions),G_ACTION(a));g_object_unref(a);
    char *path=g_strconcat("leafmenu.",key,NULL);g_menu_append(m->menu,label,path);g_free(path);
}
static void leaf_menu_end(LeafMenu *m,GtkWidget *v,const char *label,int icon_only,int enabled) {
    g_object_set_data(G_OBJECT(v),"leaf-menu-model",m->actions);
    gtk_widget_insert_action_group(v,"leafmenu",G_ACTION_GROUP(m->actions));
    gtk_menu_button_set_menu_model(GTK_MENU_BUTTON(v),G_MENU_MODEL(m->menu));
    if(icon_only)gtk_menu_button_set_icon_name(GTK_MENU_BUTTON(v),"pan-down-symbolic");
    else gtk_menu_button_set_label(GTK_MENU_BUTTON(v),label);
    gtk_widget_set_sensitive(v,enabled);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,label,-1);
    g_object_unref(m->actions);g_object_unref(m->menu);g_free(m);
}
typedef struct { GtkWidget *v,*pop,*label,*owner; gboolean inside,focus,suppressed; } LeafTip;
static void leaf_tip_forget(LeafTip *t){
    if(t->owner && g_object_get_data(G_OBJECT(t->owner),"leaf-active-tip")==t)
        g_object_set_data(G_OBJECT(t->owner),"leaf-active-tip",NULL);
    g_clear_weak_pointer(&t->owner);
}
static gboolean leaf_tip_escape(GtkEventControllerKey *ctrl,guint key,guint code,GdkModifierType mods,GtkWidget *owner){
    LeafTip *t=g_object_get_data(G_OBJECT(owner),"leaf-active-tip");
    if(key!=GDK_KEY_Escape || !t || !gtk_widget_get_mapped(t->pop) ||
        g_object_get_data(G_OBJECT(owner),"leaf-active-modal"))return FALSE;
    t->suppressed=TRUE;leaf_tip_forget(t);gtk_popover_popdown(GTK_POPOVER(t->pop));return TRUE;
}
static void leaf_tip_update(LeafTip *t) {
    if((t->inside || t->focus) && !t->suppressed && gtk_widget_get_mapped(t->v)){
        GtkWidget *owner=GTK_WIDGET(gtk_widget_get_root(t->v));if(!GTK_IS_WINDOW(owner))return;
        if(!g_object_get_data(G_OBJECT(owner),"leaf-tip-keys")){
            GtkEventController *keys=gtk_event_controller_key_new();
            gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
            g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_tip_escape),owner);
            gtk_widget_add_controller(owner,keys);g_object_set_data(G_OBJECT(owner),"leaf-tip-keys",keys);
        }
        LeafTip *prev=g_object_get_data(G_OBJECT(owner),"leaf-active-tip");
        if(prev && prev!=t){prev->suppressed=TRUE;leaf_tip_forget(prev);gtk_popover_popdown(GTK_POPOVER(prev->pop));}
        g_set_weak_pointer(&t->owner,owner);g_object_set_data(G_OBJECT(owner),"leaf-active-tip",t);
        if(!gtk_widget_get_visible(t->pop))gtk_popover_popup(GTK_POPOVER(t->pop));
    }else{leaf_tip_forget(t);gtk_popover_popdown(GTK_POPOVER(t->pop));}
}
static void leaf_tip_enter(GtkEventControllerMotion *ctrl,double x,double y,LeafTip *t){
    t->inside=TRUE;t->suppressed=FALSE;leaf_tip_update(t);
}
static void leaf_tip_leave(GtkEventControllerMotion *ctrl,LeafTip *t){t->inside=FALSE;leaf_tip_update(t);}
static void leaf_tip_focus(GtkEventControllerFocus *ctrl,LeafTip *t){t->focus=TRUE;t->suppressed=FALSE;leaf_tip_update(t);}
static void leaf_tip_blur(GtkEventControllerFocus *ctrl,LeafTip *t){t->focus=FALSE;leaf_tip_update(t);}
static void leaf_tip_free(gpointer data){
    LeafTip *t=data;leaf_tip_forget(t);gtk_widget_unparent(t->pop);g_free(t);
}
static void leaf_tip(GtkWidget *v,const char *help){
    LeafTip *t=g_object_get_data(G_OBJECT(v),"leaf-tip");
    if(!t){
        t=g_new0(LeafTip,1);t->v=v;
        t->pop=g_object_new(GTK_TYPE_POPOVER,"accessible-role",GTK_ACCESSIBLE_ROLE_TOOLTIP,NULL);
        gtk_popover_set_autohide(GTK_POPOVER(t->pop),FALSE);gtk_widget_set_can_target(t->pop,FALSE);
        t->label=gtk_label_new(NULL);gtk_popover_set_child(GTK_POPOVER(t->pop),t->label);
        gtk_widget_set_parent(t->pop,v);
        GtkEventController *motion=gtk_event_controller_motion_new(),*focus=gtk_event_controller_focus_new();
        g_signal_connect(motion,"enter",G_CALLBACK(leaf_tip_enter),t);g_signal_connect(motion,"leave",G_CALLBACK(leaf_tip_leave),t);
        g_signal_connect(focus,"enter",G_CALLBACK(leaf_tip_focus),t);g_signal_connect(focus,"leave",G_CALLBACK(leaf_tip_blur),t);
        gtk_widget_add_controller(v,motion);gtk_widget_add_controller(v,focus);
        g_object_set_data_full(G_OBJECT(v),"leaf-tip",t,leaf_tip_free);
    }
    gtk_label_set_text(GTK_LABEL(t->label),help);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_DESCRIPTION,help,-1);
}
static gboolean leaf_toast_expire(gpointer data) {
    LeafGtkWire *wire=data;wire->alarm=0;wire->toast_pending=TRUE;
    leaf_gtk_record(wire,LEAF_CLICK,g_strdup("timeout"));return G_SOURCE_REMOVE;
}
static void leaf_toast(GtkWidget *v,guint64 generation,guint ms){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    if(wire->toast_generation==generation)return;
    if(wire->alarm)g_source_remove(wire->alarm);
    wire->toast_pending=FALSE;wire->toast_generation=generation;wire->alarm=ms ? g_timeout_add(ms,leaf_toast_expire,wire) : 0;
}
static void leaf_toast_settled(GtkWidget *v){
    LeafGtkWire *w=g_object_get_data(G_OBJECT(v),"leaf-wire");w->toast_pending=FALSE;
}
static void leaf_command_collect(GtkWidget *w,GPtrArray *out){
    if(g_object_get_data(G_OBJECT(w),"leaf-command-member") && gtk_widget_is_sensitive(w) && gtk_widget_get_mapped(w))
        g_ptr_array_add(out,w);
    for(GtkWidget *c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c))leaf_command_collect(c,out);
}
static gint leaf_command_order(gconstpointer a,gconstpointer b){
    return GPOINTER_TO_INT(g_object_get_data(*(GObject*const*)a,"leaf-command-order"))-
        GPOINTER_TO_INT(g_object_get_data(*(GObject*const*)b,"leaf-command-order"));
}
static gboolean leaf_command_key(GtkEventControllerKey *keys,guint key,guint code,GdkModifierType mods,GtkWidget *v){
    if(key!=GDK_KEY_Up && key!=GDK_KEY_Down && key!=GDK_KEY_End && key!=GDK_KEY_Home && key!=GDK_KEY_Escape)return FALSE;
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    if(wire->composing || (mods&(GDK_CONTROL_MASK|GDK_ALT_MASK|GDK_SUPER_MASK)))return FALSE;
    GtkWidget *p=v;
    while(p && !g_object_get_data(G_OBJECT(p),"leaf-command-root"))p=gtk_widget_get_parent(p);
    if(!p)return FALSE;
    GPtrArray *a=g_ptr_array_new();leaf_command_collect(p,a);
    g_ptr_array_sort(a,leaf_command_order);
    guint index=0;gboolean found=g_ptr_array_find(a,v,&index);
    if(found && a->len>1){
        guint next=key==GDK_KEY_Escape?0:key==GDK_KEY_Home?1:key==GDK_KEY_End?a->len-1:
            key==GDK_KEY_Up?(index+a->len-1)%a->len:(index+1)%a->len;
        gtk_widget_grab_focus(a->pdata[next]);
    }
    g_ptr_array_free(a,TRUE);return found;
}
static void leaf_command_part(GtkWidget *v,int root,int order){
    if(root){g_object_set_data(G_OBJECT(v),"leaf-command-root",GINT_TO_POINTER(1));return;}
    g_object_set_data(G_OBJECT(v),"leaf-command-order",GINT_TO_POINTER(order));
    if(g_object_get_data(G_OBJECT(v),"leaf-command-member"))return;
    g_object_set_data(G_OBJECT(v),"leaf-command-member",GINT_TO_POINTER(1));
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_command_key),v);gtk_widget_add_controller(v,keys);
}
#endif
