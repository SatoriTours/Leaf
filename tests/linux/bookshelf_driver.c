#include <gtk/gtk.h>
#include <string.h>

static int stage, titles, count;
static GtkEditable *entry;
static GtkScrolledWindow *list;
static const char *books[] = {"设计心理学","写给大家看的设计书","小王子","人月神话"};

static void inspect(GtkWidget *w) {
    if (GTK_IS_ENTRY(w)) entry = GTK_EDITABLE(w);
    if (GTK_IS_SCROLLED_WINDOW(w)) list = GTK_SCROLLED_WINDOW(w);
    if (GTK_IS_LABEL(w))
        for (unsigned i=0;i<G_N_ELEMENTS(books);++i)
            if (!strcmp(gtk_label_get_text(GTK_LABEL(w)), books[i])) { titles |= 1<<i; count++; }
    for (GtkWidget *c=gtk_widget_get_first_child(w); c; c=gtk_widget_get_next_sibling(c))
        inspect(c);
}

static gboolean turn(gpointer unused) {
    GtkWindow *w = g_list_model_get_item(gtk_window_get_toplevels(), 0);
    if (!w) return G_SOURCE_CONTINUE;
    titles=count=0; entry=NULL; list=NULL;
    inspect(GTK_WIDGET(w));
    if (stage==0 && titles==15 && count==4 && entry && list) {
        gtk_widget_grab_focus(GTK_WIDGET(entry));
        gint pos=0;
        gtk_editable_insert_text(entry, "设计", -1, &pos);
        stage++;
    } else if (stage==1 && titles==3 && count==2 && entry &&
               gtk_widget_is_ancestor(gtk_window_get_focus(w),GTK_WIDGET(entry)) && !strcmp(gtk_editable_get_text(entry),"设计")) {
        gtk_editable_delete_text(entry,0,-1);
        stage++;
    } else if (stage==2 && titles==15 && count==4 && entry && !*gtk_editable_get_text(entry)) {
        gtk_window_set_default_size(w, 360, 210);
        stage++;
    } else if (stage==3 && list) {
        GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(list);
        gtk_adjustment_set_value(a, gtk_adjustment_get_upper(a));
        if (gtk_adjustment_get_value(a)>0) { stage++; gtk_window_close(w); }
    }
    g_object_unref(w);
    return stage<4;
}

void bookshelf_start_driver(void) { g_timeout_add(75,turn,NULL); }
int bookshelf_driver_stage(void) { return stage==4 && !g_list_model_get_n_items(gtk_window_get_toplevels()) ? 4 : -1; }

/* A no-op business handler publishes no diff. The editor must still settle
 * to the accepted value after a native change signal. */
static int refused = -1;
static gboolean rejection(gpointer unused) {
    GtkWindow *w = g_list_model_get_item(gtk_window_get_toplevels(), 0);
    if (!w) return G_SOURCE_CONTINUE;
    entry=NULL;
    inspect(GTK_WIDGET(w));
    if (entry && refused == -1) {
        gtk_editable_set_text(entry, "unaccepted");
        refused = 0;
    } else if (entry) {
        refused = !strcmp(gtk_editable_get_text(entry),"accepted");
        gtk_window_close(w);
        g_object_unref(w);
        return G_SOURCE_REMOVE;
    }
    g_object_unref(w);
    return G_SOURCE_CONTINUE;
}
void bookshelf_start_rejection(void) { g_timeout_add(75,rejection,NULL); }
int bookshelf_edit_refused(void) { return refused; }
