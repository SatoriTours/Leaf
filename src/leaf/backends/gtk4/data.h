#ifndef LEAF_GTK4_DATA_H
#define LEAF_GTK4_DATA_H
#include "events.h"
/* GtkTreeView is part of GTK4. Its store keeps rows/columns native without
 * creating a permanent widget for every cell. GTK only proposes selection
 * and expansion; the accepted application snapshot paints both. */
enum {D_ID,D_ENABLED,D_CHECKED,D_CELL};
enum {D_SELECT=60,D_ACTIVATE,D_CHECK,D_SORT,D_EXPAND,D_COLLAPSE};
typedef struct {
    GtkWidget *host;GtkTreeView *tree;GtkTreeStore *store;GHashTable *ids;
    GPtrArray *usable;int kind;gboolean setting,selectable,moving;
} LeafData;
static void leaf_data_event(LeafData *d,GtkTreeIter *it,int event){
    if(d->setting || !it)return;
    char *id=NULL;gboolean enabled=FALSE;
    gtk_tree_model_get(GTK_TREE_MODEL(d->store),it,D_ID,&id,D_ENABLED,&enabled,-1);
    if(enabled && id)leaf_gtk_record(g_object_get_data(G_OBJECT(d->host),"leaf-wire"),event,id);
    else g_free(id);
}
static gboolean leaf_data_pick(GtkTreeSelection *s,GtkTreeModel *model,GtkTreePath *p,gboolean was,gpointer data){
    LeafData *d=data;if(d->moving)return FALSE;if(d->setting)return TRUE;
    GtkTreeIter it;
    if(!was && d->selectable && d->kind!=1 && gtk_tree_model_get_iter(model,&it,p))leaf_data_event(d,&it,D_SELECT);
    return FALSE;
}
static void leaf_data_activate(GtkTreeView *v,GtkTreePath *p,GtkTreeViewColumn *column,LeafData *d){
    GtkTreeIter it;if(d->kind!=2 && gtk_tree_model_get_iter(GTK_TREE_MODEL(d->store),&it,p))leaf_data_event(d,&it,D_ACTIVATE);
}
static gboolean leaf_data_expand(GtkTreeView *v,GtkTreeIter *it,GtkTreePath *p,LeafData *d){
    if(d->setting)return FALSE;leaf_data_event(d,it,D_EXPAND);return TRUE;
}
static gboolean leaf_data_collapse(GtkTreeView *v,GtkTreeIter *it,GtkTreePath *p,LeafData *d){
    if(d->setting)return FALSE;leaf_data_event(d,it,D_COLLAPSE);return TRUE;
}
static void leaf_data_check(GtkCellRendererToggle *r,const char *path,LeafData *d){
    GtkTreeIter it;if(gtk_tree_model_get_iter_from_string(GTK_TREE_MODEL(d->store),&it,path))leaf_data_event(d,&it,D_CHECK);
}
static void leaf_data_sort(GtkTreeViewColumn *c,LeafData *d){
    leaf_gtk_record(g_object_get_data(G_OBJECT(d->host),"leaf-wire"),D_SORT,g_strdup(g_object_get_data(G_OBJECT(c),"leaf-column")));
}
static gboolean leaf_data_key(GtkEventControllerKey *k,guint key,guint code,GdkModifierType mods,LeafData *d){
    if(mods&(GDK_CONTROL_MASK|GDK_ALT_MASK|GDK_SUPER_MASK))return FALSE;
    GtkTreePath *p=NULL;gtk_tree_view_get_cursor(d->tree,&p,NULL);
    gboolean backward=key==GDK_KEY_Up || (key==GDK_KEY_Left && d->kind!=2);
    if(backward || key==GDK_KEY_Down || (key==GDK_KEY_Right && d->kind!=2) || key==GDK_KEY_Home || key==GDK_KEY_End){
        GtkTreePath *target=NULL;
        gboolean reverse=backward||key==GDK_KEY_End;
        for(guint i=0;i<d->usable->len;i++){
            GtkTreePath *r=g_ptr_array_index(d->usable,reverse?d->usable->len-1-i:i);
            if(!p || key==GDK_KEY_Home || key==GDK_KEY_End ||
                (reverse?gtk_tree_path_compare(r,p)<0:gtk_tree_path_compare(r,p)>0)){target=r;break;}
        }
        if(target){
            d->moving=TRUE;gtk_tree_view_set_cursor(d->tree,target,NULL,FALSE);d->moving=FALSE;
            gtk_tree_view_scroll_to_cell(d->tree,target,NULL,FALSE,0,0);
            GtkTreeIter it;
            if(d->kind!=1 && d->selectable && gtk_tree_model_get_iter(GTK_TREE_MODEL(d->store),&it,target))leaf_data_event(d,&it,D_SELECT);
        }
        if(p)gtk_tree_path_free(p);return TRUE;
    }
    if(!p)return FALSE;
    GtkTreeIter it;gboolean used=FALSE;
    if(gtk_tree_model_get_iter(GTK_TREE_MODEL(d->store),&it,p)){
        if(d->kind==2 && (key==GDK_KEY_Left || key==GDK_KEY_Right)){
            gboolean open=gtk_tree_view_row_expanded(d->tree,p);
            if(key==GDK_KEY_Left && open)leaf_data_event(d,&it,D_COLLAPSE);
            else if(key==GDK_KEY_Right && !open)leaf_data_event(d,&it,D_EXPAND);
            else{
                GtkTreeIter next;
                if((key==GDK_KEY_Left?gtk_tree_model_iter_parent(GTK_TREE_MODEL(d->store),&next,&it):
                        gtk_tree_model_iter_children(GTK_TREE_MODEL(d->store),&next,&it)))leaf_data_event(d,&next,D_SELECT);
            }
            used=TRUE;
        }else if(key==GDK_KEY_space || key==GDK_KEY_Return || key==GDK_KEY_KP_Enter){
            leaf_data_event(d,&it,d->kind==2?D_SELECT:key==GDK_KEY_space && d->kind==1?D_CHECK:
                key==GDK_KEY_space && d->selectable?D_SELECT:D_ACTIVATE);used=TRUE;
        }
    }
    gtk_tree_path_free(p);return used;
}
static void leaf_data_free(gpointer user){
    LeafData *d=user;g_clear_object(&d->store);g_hash_table_unref(d->ids);g_ptr_array_unref(d->usable);g_free(d);
}
static LeafData *leaf_data_get(GtkWidget *v){
    LeafData *d=g_object_get_data(G_OBJECT(v),"leaf-data");if(d)return d;
    d=g_new0(LeafData,1);d->host=v;d->tree=GTK_TREE_VIEW(gtk_tree_view_new());
    d->usable=g_ptr_array_new_with_free_func((GDestroyNotify)gtk_tree_path_free);
    d->ids=g_hash_table_new_full(g_str_hash,g_str_equal,g_free,g_free);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(v),GTK_WIDGET(d->tree));
    gtk_tree_view_set_enable_search(d->tree,FALSE);
    gtk_tree_selection_set_select_function(gtk_tree_view_get_selection(d->tree),leaf_data_pick,d,NULL);
    g_signal_connect(d->tree,"row-activated",G_CALLBACK(leaf_data_activate),d);
    g_signal_connect(d->tree,"test-expand-row",G_CALLBACK(leaf_data_expand),d);
    g_signal_connect(d->tree,"test-collapse-row",G_CALLBACK(leaf_data_collapse),d);
    GtkEventController *keys=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
    g_signal_connect(keys,"key-pressed",G_CALLBACK(leaf_data_key),d);gtk_widget_add_controller(GTK_WIDGET(d->tree),keys);
    g_object_set_data_full(G_OBJECT(v),"leaf-data",d,leaf_data_free);return d;
}
static void leaf_data_name(LeafData *d,const char *name){
    gtk_accessible_update_property(GTK_ACCESSIBLE(d->tree),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
}
static void leaf_data_begin(LeafData *d,int kind,int columns,int selectable){
    d->setting=TRUE;d->kind=kind;d->selectable=selectable;
    gtk_tree_view_set_model(d->tree,NULL);
    g_ptr_array_set_size(d->usable,0);g_hash_table_remove_all(d->ids);g_clear_object(&d->store);
    GtkTreeViewColumn *c;
    while((c=gtk_tree_view_get_column(d->tree,0)))gtk_tree_view_remove_column(d->tree,c);
    GType types[D_CELL+16]={G_TYPE_STRING,G_TYPE_BOOLEAN,G_TYPE_BOOLEAN};
    for(int i=0;i<columns;i++)types[D_CELL+i]=G_TYPE_STRING;
    d->store=gtk_tree_store_newv(D_CELL+columns,types);
    gtk_tree_view_set_headers_visible(d->tree,kind==1);
    if(kind==1){
        GtkCellRenderer *r=gtk_cell_renderer_toggle_new();g_signal_connect(r,"toggled",G_CALLBACK(leaf_data_check),d);
        gtk_tree_view_insert_column_with_attributes(d->tree,-1,"选择",r,"active",D_CHECKED,"sensitive",D_ENABLED,NULL);
    }
}
static void leaf_data_column(LeafData *d,int index,const char *id,const char *name,int sortable,int sort,int numeric){
    GtkCellRenderer *r=gtk_cell_renderer_text_new();
    g_object_set(r,"ellipsize",PANGO_ELLIPSIZE_END,"xalign",numeric?1.f:0.f,NULL);
    GtkTreeViewColumn *c=gtk_tree_view_column_new_with_attributes(name,r,"text",D_CELL+index,"sensitive",D_ENABLED,NULL);
    gtk_tree_view_column_set_expand(c,TRUE);gtk_tree_view_column_set_resizable(c,TRUE);
    gtk_tree_view_column_set_clickable(c,sortable);
    if(sortable){g_object_set_data_full(G_OBJECT(c),"leaf-column",g_strdup(id),g_free);g_signal_connect(c,"clicked",G_CALLBACK(leaf_data_sort),d);}
    gtk_tree_view_column_set_sort_indicator(c,sort!=0);
    gtk_tree_view_column_set_sort_order(c,sort<0?GTK_SORT_DESCENDING:GTK_SORT_ASCENDING);
    gtk_tree_view_append_column(d->tree,c);
}
static GtkTreeIter *leaf_data_row(LeafData *d,const char *id,const char *parent,int enabled,int check,int visible){
    GtkTreeIter *it=g_new0(GtkTreeIter,1);gtk_tree_store_append(d->store,it,g_hash_table_lookup(d->ids,parent));
    gtk_tree_store_set(d->store,it,D_ID,id,D_ENABLED,enabled,D_CHECKED,check,-1);
    if(enabled && visible)g_ptr_array_add(d->usable,gtk_tree_model_get_path(GTK_TREE_MODEL(d->store),it));
    g_hash_table_insert(d->ids,g_strdup(id),it);return it;
}
static void leaf_data_cell(LeafData *d,GtkTreeIter *it,int col,const char *text){
    gtk_tree_store_set(d->store,it,D_CELL+col,text,-1);
}
static void leaf_data_placeholder(LeafData *d,GtkTreeIter *parent){
    GtkTreeIter it;gtk_tree_store_append(d->store,&it,parent);
}
static void leaf_data_mount(LeafData *d){gtk_tree_view_set_model(d->tree,GTK_TREE_MODEL(d->store));}
static void leaf_data_open(LeafData *d,const char *id){
    GtkTreePath *p=gtk_tree_model_get_path(GTK_TREE_MODEL(d->store),g_hash_table_lookup(d->ids,id));
    gtk_tree_view_expand_to_path(d->tree,p);gtk_tree_path_free(p);
}
static void leaf_data_mark(LeafData *d,const char *id,int on){
    GtkTreeIter *it=g_hash_table_lookup(d->ids,id);if(!it)return;
    if(d->kind==1)gtk_tree_store_set(d->store,it,D_CHECKED,on,-1);
    else if(on){
        GtkTreePath *p=gtk_tree_model_get_path(GTK_TREE_MODEL(d->store),it);
        gtk_tree_view_set_cursor(d->tree,p,NULL,FALSE);gtk_tree_path_free(p);
    }else gtk_tree_selection_unselect_iter(gtk_tree_view_get_selection(d->tree),it);
}
static void leaf_data_setting(LeafData *d,int writing){d->setting=writing;}
/* A replacement GtkFixed child initially has its origin at zero. Focusing
 * it before allocation makes GtkViewport animate toward a fictitious row.
 * A short, widget-owned callback waits for real visible coordinates. */
typedef struct { int frames;double old_y; } LeafRowFocus;
static gboolean leaf_row_focus_tick(GtkWidget *row,GdkFrameClock *clock,gpointer data){
    LeafRowFocus *f=data;GtkRoot *root=gtk_widget_get_root(row);
    GtkWidget *v=gtk_widget_get_ancestor(row,GTK_TYPE_SCROLLED_WINDOW);
    if(!root || !v || !gtk_widget_is_sensitive(row) || gtk_root_get_focus(root))return G_SOURCE_REMOVE;
    graphene_rect_t r;
    if(gtk_widget_get_width(row)>0 && gtk_widget_compute_bounds(row,v,&r) &&
        fabs(r.origin.y-f->old_y)<=1.5 && r.origin.y+r.size.height>0 && r.origin.y<gtk_widget_get_height(v)){
        gtk_widget_grab_focus(row);return G_SOURCE_REMOVE;
    }
    return ++f->frames<4?G_SOURCE_CONTINUE:G_SOURCE_REMOVE;
}
static void leaf_row_focus_later(GtkWidget *row,double old_y){
    LeafRowFocus *f=g_new0(LeafRowFocus,1);f->old_y=old_y;
    gtk_widget_add_tick_callback(row,leaf_row_focus_tick,f,g_free);
}
static int leaf_virtual_jump(GtkWidget *v,int last,double extent){
    GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(v));
    double page=gtk_adjustment_get_page_size(a),upper=gtk_adjustment_get_upper(a);
    if(page<=0 || upper+1<extent)return FALSE;
    gtk_adjustment_set_value(a,last?upper-page:0);return TRUE;
}
#endif
