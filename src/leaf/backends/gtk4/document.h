#ifndef LEAF_GTK4_DOCUMENT_H
#define LEAF_GTK4_DOCUMENT_H
#include "events.h"
typedef struct {
    GtkTextTag *tag[12];double down_x,down_y;
    gboolean links;
} LeafDoc;
static void leaf_doc_press(GtkGestureClick *g,int n,double x,double y,LeafDoc *d){d->down_x=x;d->down_y=y;}
static void leaf_doc_release(GtkGestureClick *g,int n,double x,double y,GtkWidget *owner){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");
    LeafDoc *d=g_object_get_data(G_OBJECT(owner),"leaf-doc");
    if(!d || !d->links || n!=1 || fabs(x-d->down_x)>3 || fabs(y-d->down_y)>3)return;
    GtkTextView *view=GTK_TEXT_VIEW(wire->inner);GtkTextBuffer *b=gtk_text_view_get_buffer(view);
    if(gtk_text_buffer_get_has_selection(b))return;
    int bx,by;GtkTextIter it;
    gtk_text_view_window_to_buffer_coords(view,GTK_TEXT_WINDOW_WIDGET,(int)x,(int)y,&bx,&by);
    if(gtk_text_view_get_iter_at_location(view,&it,bx,by) && d->tag[5] && gtk_text_iter_has_tag(&it,d->tag[5]))
        leaf_gtk_record(wire,73,g_strdup_printf("%d",gtk_text_iter_get_offset(&it)));
}
static void leaf_doc_mark(GtkTextBuffer *b,GtkTextIter *it,GtkTextMark *mark,GtkWidget *owner){
    if(mark==gtk_text_buffer_get_insert(b) || mark==gtk_text_buffer_get_selection_bound(b))
        leaf_doc_input(b,g_object_get_data(G_OBJECT(owner),"leaf-wire"),79);
}
static void leaf_doc_select(GtkWidget *owner,int start,int end){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");
    GtkTextView *view=GTK_TEXT_VIEW(wire->inner);GtkTextBuffer *b=gtk_text_view_get_buffer(view);GtkTextIter a,z;
    gtk_text_buffer_get_selection_bounds(b,&a,&z);
    if(gtk_text_iter_get_offset(&a)==start && gtk_text_iter_get_offset(&z)==end)return;
    wire->setting=TRUE;
    gtk_text_buffer_get_iter_at_offset(b,&a,start);gtk_text_buffer_get_iter_at_offset(b,&z,end);
    gtk_text_buffer_select_range(b,&z,&a);
    gtk_text_view_scroll_mark_onscreen(view,gtk_text_buffer_get_insert(b));wire->setting=FALSE;
}
static LeafDoc *leaf_doc_setup(GtkWidget *owner,int readonly,int mode){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");GtkTextView *view=GTK_TEXT_VIEW(wire->inner);
    LeafDoc *d=g_object_get_data(G_OBJECT(owner),"leaf-doc");
    if(!d){
        d=g_new0(LeafDoc,1);g_object_set_data_full(G_OBJECT(owner),"leaf-doc",d,g_free);
        g_signal_connect_object(gtk_text_view_get_buffer(view),"mark-set",G_CALLBACK(leaf_doc_mark),owner,0);
        GtkGesture *click=gtk_gesture_click_new();
        g_signal_connect(click,"pressed",G_CALLBACK(leaf_doc_press),d);
        g_signal_connect_object(click,"released",G_CALLBACK(leaf_doc_release),owner,0);
        gtk_widget_add_controller(GTK_WIDGET(view),GTK_EVENT_CONTROLLER(click));
    }
    gtk_text_view_set_editable(view,!readonly);gtk_text_view_set_monospace(view,mode>0);
    gtk_text_view_set_left_margin(view,mode<0?0:4);gtk_text_view_set_right_margin(view,mode<0?0:4);
    wire->document_editor=mode==1 && !readonly;d->links=mode==0;return d;
}
static void leaf_doc_clear(GtkWidget *owner){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");
    GtkTextBuffer *buf=gtk_text_view_get_buffer(GTK_TEXT_VIEW(wire->inner));GtkTextIter a,z;
    gtk_text_buffer_get_bounds(buf,&a,&z);gtk_text_buffer_remove_all_tags(buf,&a,&z);
}
static void leaf_doc_span(GtkWidget *owner,int format,int start,int end,const char *accent,const char *muted,const char *danger){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");LeafDoc *d=g_object_get_data(G_OBJECT(owner),"leaf-doc");
    GtkTextBuffer *buf=gtk_text_view_get_buffer(GTK_TEXT_VIEW(wire->inner));
    GtkTextTag *tag=d->tag[format];if(!tag)tag=d->tag[format]=gtk_text_buffer_create_tag(buf,NULL,NULL);
    switch(format){
      case 0:g_object_set(tag,"weight",PANGO_WEIGHT_BOLD,NULL);break;
      case 1:g_object_set(tag,"style",PANGO_STYLE_ITALIC,NULL);break;
      case 2:g_object_set(tag,"family","monospace",NULL);break;
      case 3:g_object_set(tag,"weight",PANGO_WEIGHT_BOLD,"scale",1.18,NULL);break;
      case 4:g_object_set(tag,"foreground",muted,"style",PANGO_STYLE_ITALIC,NULL);break;
      case 5:g_object_set(tag,"foreground",accent,"underline",PANGO_UNDERLINE_SINGLE,NULL);break;
      case 6:case 7:case 8:case 9:g_object_set(tag,"foreground",accent,NULL);break;
      case 10:g_object_set(tag,"foreground",danger,NULL);break;
      case 11:g_object_set(tag,"invisible",TRUE,NULL);break;
    }
    GtkTextIter a,z;gtk_text_buffer_get_iter_at_offset(buf,&a,start);gtk_text_buffer_get_iter_at_offset(buf,&z,end);
    gtk_text_buffer_apply_tag(buf,tag,&a,&z);
}
static char *leaf_doc_text(GtkWidget *owner){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");
    return leaf_gtk_buffer_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(wire->inner)));
}
/* Gutter draws logical (not wrapped) line starts at actual textview
 * coordinates. GTK owns text layout and scrolling, including folded lines. */
static void leaf_doc_numbers(GtkDrawingArea *area,cairo_t *cr,int width,int height,gpointer data){
    GtkTextView *v=g_weak_ref_get(data);if(!v)return;
    GdkRectangle visible;GtkTextIter it;int y;
    gtk_text_view_get_visible_rect(v,&visible);
    gtk_text_view_get_line_at_y(v,&it,visible.y,&y);
    PangoLayout *p=gtk_widget_create_pango_layout(GTK_WIDGET(area),NULL);
    GdkRGBA ink;gtk_style_context_get_color(gtk_widget_get_style_context(GTK_WIDGET(area)),&ink);
    gdk_cairo_set_source_rgba(cr,&ink);
    do{
        GdkRectangle pos;gtk_text_view_get_iter_location(v,&it,&pos);y=pos.y-visible.y;
        if(y>=height)break;
        GtkTextIter next=it;gtk_text_iter_forward_char(&next);
        char *shown=gtk_text_iter_get_visible_slice(&it,&next);
        if(*shown || gtk_text_iter_is_end(&it)){
            char number[16];g_snprintf(number,sizeof number,"%d",1+gtk_text_iter_get_line(&it));
            pango_layout_set_text(p,number,-1);int w;pango_layout_get_pixel_size(p,&w,NULL);
            cairo_move_to(cr,MAX(0,width-w-4),y);pango_cairo_show_layout(cr,p);
        }
        g_free(shown);
    }while(gtk_text_iter_forward_line(&it));
    g_object_unref(p);g_object_unref(v);
}
static void leaf_doc_unweak(gpointer p){g_weak_ref_clear(p);g_free(p);}
static void leaf_doc_gutter(GtkWidget *gutter,GtkWidget *owner){
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(owner),"leaf-wire");GtkWidget *v=wire->inner;
    GWeakRef *ref=g_object_get_data(G_OBJECT(gutter),"leaf-number-view");
    if(ref){
        GObject *old=g_weak_ref_get(ref);gboolean same=(gpointer)old==v;
        if(old)g_object_unref(old);
        if(same){gtk_widget_queue_draw(gutter);return;}
    }
    ref=g_new(GWeakRef,1);g_weak_ref_init(ref,v);
    g_object_set_data(G_OBJECT(gutter),"leaf-number-view",ref);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(gutter),leaf_doc_numbers,ref,leaf_doc_unweak);
    g_signal_connect_object(gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(owner)),"value-changed",
        G_CALLBACK(gtk_widget_queue_draw),gutter,G_CONNECT_SWAPPED);
}
#endif
