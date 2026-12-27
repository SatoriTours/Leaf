#ifndef LEAF_GTK4_EVENTS_H
#define LEAF_GTK4_EVENTS_H
#include <gtk/gtk.h>

/* Capture native order (including change/activate/click within one GLib
 * dispatch); never call application code from a GTK signal. */
enum { LEAF_EDIT=1, LEAF_SUBMIT, LEAF_CLICK, LEAF_FALSE, LEAF_TRUE, LEAF_OFF, LEAF_ON, LEAF_MIXED };
typedef struct { guint64 handle,binding; int kind; char *text; } LeafGtkEvent;
typedef struct { GQueue queue; gboolean overflow,writing_radio,radio_dirty; } LeafGtkInbox;
typedef struct {
    LeafGtkInbox *inbox;
    guint64 handle,binding,reset;
    GtkWidget *inner;
    gboolean setting,tri,disclosure;
    int state,keys;
    gboolean composing,document_editor;
    gulong buffer_handler;
    guint64 toast_generation,history_generation;
    gboolean history_button;
    guint alarm;
    gboolean toast_pending;
} LeafGtkWire;
static gboolean leaf_focus_composing(GtkWindow *window) {
    for(GtkWidget *v=gtk_window_get_focus(window);v;v=gtk_widget_get_parent(v)){
        LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
        if(wire && wire->composing)return TRUE;
    }
    return FALSE;
}
static void leaf_gtk_free_event(gpointer data) {
    LeafGtkEvent *e=data; g_free(e->text); g_free(e);
}
static void leaf_gtk_free_inbox(gpointer data) {
    LeafGtkInbox *in=data; g_queue_clear_full(&in->queue,leaf_gtk_free_event); g_free(in);
}
static char *leaf_gtk_buffer_text(GtkTextBuffer *buf) {
    GtkTextIter a,b; gtk_text_buffer_get_bounds(buf,&a,&b);
    return gtk_text_buffer_get_text(buf,&a,&b,TRUE);
}
static void leaf_gtk_record(LeafGtkWire *wire,int kind,char *text) {
    LeafGtkInbox *in=wire->inbox;
    LeafGtkEvent *last=g_queue_peek_tail(&in->queue);
    if(kind==LEAF_EDIT && last && last->kind==kind && last->binding==wire->binding) {
        g_free(last->text); last->text=text; return;
    }
    if(in->queue.length>=1024) { in->overflow=TRUE; g_free(text); return; }
    LeafGtkEvent *e=g_new0(LeafGtkEvent,1);
    e->handle=wire->handle; e->binding=wire->binding; e->kind=kind; e->text=text;
    g_queue_push_tail(&in->queue,e);
}
static void leaf_gtk_changed(GtkEditable *entry,LeafGtkWire *wire) {
    if(!wire->setting) leaf_gtk_record(wire,LEAF_EDIT,g_strdup(gtk_editable_get_text(entry)));
}
static void leaf_gtk_activated(GtkEntry *entry,LeafGtkWire *wire) {
    leaf_gtk_record(wire,LEAF_SUBMIT,g_strdup(gtk_editable_get_text(GTK_EDITABLE(entry))));
}
static void leaf_doc_input(GtkTextBuffer *b,LeafGtkWire *wire,int kind){
    if(wire->setting || !wire->document_editor)return;
    GtkTextIter a,z;gtk_text_buffer_get_selection_bounds(b,&a,&z);
    char *text=leaf_gtk_buffer_text(b),*event=g_strdup_printf("%d:%d:%s",
        gtk_text_iter_get_offset(&a),gtk_text_iter_get_offset(&z),text);g_free(text);
    LeafGtkEvent *last=g_queue_peek_tail(&wire->inbox->queue);
    if(last && last->binding==wire->binding && (last->kind==78 || last->kind==79)){
        if(kind==78)last->kind=78;g_free(last->text);last->text=event;
    }else leaf_gtk_record(wire,kind,event);
}
static void leaf_gtk_buffer_changed(GtkTextBuffer *buf,LeafGtkWire *wire) {
    if(wire->document_editor)leaf_doc_input(buf,wire,78);
    else if(!wire->setting) leaf_gtk_record(wire,LEAF_EDIT,leaf_gtk_buffer_text(buf));
}
static gboolean leaf_popup_click(GtkWidget *v);
static void leaf_gtk_clicked(GtkButton *button,LeafGtkWire *wire) {
    if(wire->toast_generation){
        if(wire->toast_pending)return;
        wire->toast_pending=TRUE;
        if(wire->alarm){g_source_remove(wire->alarm);wire->alarm=0;}
    }
    if(wire->history_button){
        leaf_gtk_record(wire,72,g_strdup_printf("%" G_GUINT64_FORMAT,wire->history_generation));return;
    }
    if(leaf_popup_click(GTK_WIDGET(button)))return;
    leaf_gtk_record(wire,wire->disclosure ? (wire->state ? LEAF_FALSE : LEAF_TRUE) : LEAF_CLICK,NULL);
}
/* The toolkit asks; the accepted model paints. No transient toggled state
 * survives rejection or the absence of a callback. */
static void leaf_gtk_checked(GtkCheckButton *v,LeafGtkWire *wire) {
    if(wire->setting) return;
    int next=wire->tri ? (wire->state+1)%3 : !wire->state;
    leaf_gtk_record(wire,(wire->tri ? LEAF_OFF : LEAF_FALSE)+next,NULL);
    wire->setting=TRUE;
    gtk_check_button_set_active(v,wire->state==1);
    gtk_check_button_set_inconsistent(v,wire->state==2);
    wire->setting=FALSE;
}
static gboolean leaf_gtk_switched(GtkSwitch *v,gboolean active,LeafGtkWire *wire) {
    if(wire->setting) return FALSE;
    leaf_gtk_record(wire,active ? LEAF_TRUE : LEAF_FALSE,NULL);
    wire->setting=TRUE;
    gtk_switch_set_active(v,wire->state!=0);
    wire->setting=FALSE;
    return TRUE;
}
static int leaf_gtk_take(GtkWindow *w,guint64 *handle,guint64 *binding,char **text) {
    LeafGtkInbox *in=g_object_get_data(G_OBJECT(w),"leaf-inbox");
    if(in->overflow) return -1;
    LeafGtkEvent *e=g_queue_pop_head(&in->queue);
    if(!e) return 0;
    int kind=e->kind; *handle=e->handle; *binding=e->binding; *text=e->text;
    g_free(e); return kind;
}
#endif
