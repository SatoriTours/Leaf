#ifndef LEAF_GTK4_VIEWS_H
#define LEAF_GTK4_VIEWS_H
#include "gallery.h"
#include "structured.h"
#include "popup.h"
#include "actions.h"
#include "modal.h"
#include "navigation.h"
#include "data.h"
#include "document.h"
#include "carousel.h"
#include "workspace.h"

/* The overlay's fixed child follows allocation without imposing its old
 * children's minimum extent on the window during shrink. */
static GtkWidget *leaf_gtk_role_group(GtkAccessibleRole role) {
    GtkWidget *group = g_object_new(GTK_TYPE_OVERLAY,"accessible-role",role,NULL), *fixed = gtk_fixed_new();
    gtk_overlay_add_overlay(GTK_OVERLAY(group), fixed);
    gtk_overlay_set_clip_overlay(GTK_OVERLAY(group), fixed, TRUE);
    gtk_widget_set_overflow(group, GTK_OVERFLOW_HIDDEN);
    g_object_set_data(G_OBJECT(group), "leaf-content", fixed);
    return group;
}

static gboolean leaf_gtk_close(GtkWindow *w, gpointer unused) {
    LeafModal *m=g_object_get_data(G_OBJECT(w),"leaf-active-modal");
    if(m)return leaf_modal_close(w,m);
    g_object_set_data(G_OBJECT(w), "leaf-close", GINT_TO_POINTER(1));
    return TRUE; /* Destroy after the runtime/session leaves its safe turn. */
}
static void *leaf_gtk_open(const char *title, int width, int height) {
    if (!gtk_init_check()) return NULL;
    GtkWindow *w = GTK_WINDOW(gtk_window_new());
    g_object_set_data_full(G_OBJECT(w),"leaf-inbox",g_new0(LeafGtkInbox,1),leaf_gtk_free_inbox);
    leaf_popup_window(w);
    gtk_window_set_title(w, title);
    gtk_window_set_default_size(w, width, height);
    GtkWidget *scroll=gtk_scrolled_window_new(), *group=leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_GROUP);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll),group);
    gtk_window_set_child(w,leaf_popup_host(GTK_WIDGET(w),scroll));
    g_object_set_data(G_OBJECT(w),"leaf-root",group);
    g_signal_connect(w, "close-request", G_CALLBACK(leaf_gtk_close), NULL);
    return w;
}
/* Window-qualified selectors let differently themed windows share a display. */
static GtkWidget *leaf_gtk_root(GtkWindow *window) { return g_object_get_data(G_OBJECT(window),"leaf-root"); }
static void leaf_gtk_unstyle(gpointer data) {
    GtkCssProvider *provider = data;
    GdkDisplay *display = g_object_get_data(G_OBJECT(provider), "leaf-display");
    gtk_style_context_remove_provider_for_display(display, GTK_STYLE_PROVIDER(provider));
    g_object_unref(provider);
}
static void leaf_gtk_style(GtkWidget *w,const char *scope,const char *css) {
    GtkCssProvider *provider = gtk_css_provider_new();
    GdkDisplay *display = gtk_widget_get_display(w);
    gtk_css_provider_load_from_data(provider,css,-1);
    gtk_widget_add_css_class(w,scope);
    gtk_style_context_add_provider_for_display(display,GTK_STYLE_PROVIDER(provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_set_data(G_OBJECT(provider),"leaf-display",display);
    g_object_set_data_full(G_OBJECT(w),"leaf-css",provider,leaf_gtk_unstyle);
}
static void leaf_switch_press(GtkGestureClick *gesture,int n,double x,double y,gpointer data) {
    gtk_widget_grab_focus(GTK_WIDGET(data));
}
static void leaf_switch_label(GtkGestureClick *gesture,int n,double x,double y,gpointer data) {
    gtk_widget_activate(GTK_WIDGET(data));
}
static void leaf_input_group_click(GtkGestureClick *gesture,int n,double x,double y,GtkWidget *group) {
    GtkWidget *fixed=g_object_get_data(G_OBJECT(group),"leaf-content");
    GtkWidget *target=gtk_widget_pick(group,x,y,GTK_PICK_DEFAULT);
    for(GtkWidget *v=gtk_widget_get_first_child(fixed);v;v=gtk_widget_get_next_sibling(v)) {
        if(!GTK_IS_ENTRY(v))continue;
        if(gtk_widget_is_sensitive(v) && !leaf_in(target,v))gtk_widget_grab_focus(v);
        break;
    }
}
static void *leaf_gtk_view(GtkWindow *window,int kind,guint64 handle,guint64 binding) {
    GtkWidget *v;
    LeafGtkWire *wire=g_new0(LeafGtkWire,1);
    wire->inbox=g_object_get_data(G_OBJECT(window),"leaf-inbox");
    wire->handle=handle; wire->binding=binding;
    switch(kind) {
    case 1: v=gtk_label_new(NULL); gtk_label_set_xalign(GTK_LABEL(v),0); break;
    case 2: v=gtk_entry_new();
        g_signal_connect_object(gtk_widget_get_first_child(v),"preedit-changed",G_CALLBACK(leaf_preedit),v,0);
        g_signal_connect(v,"changed",G_CALLBACK(leaf_gtk_changed),wire);
        g_signal_connect(v,"activate",G_CALLBACK(leaf_gtk_activated),wire); break;
    case 3: {
        v = gtk_scrolled_window_new();
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(v), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
        GtkWidget *fixed = gtk_fixed_new();
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(v), fixed);
        g_object_set_data(G_OBJECT(v), "leaf-content", fixed); break;
    }
    case 20: wire->disclosure=TRUE; G_GNUC_FALLTHROUGH;
    case 4: {
        v=gtk_button_new();
        GtkWidget *box=gtk_box_new(GTK_ORIENTATION_HORIZONTAL,4);
        GtkWidget *icon=gtk_drawing_area_new();
        gtk_drawing_area_set_content_width(GTK_DRAWING_AREA(icon),16);
        gtk_drawing_area_set_content_height(GTK_DRAWING_AREA(icon),16);
        gtk_box_append(GTK_BOX(box),icon);
        gtk_box_append(GTK_BOX(box),gtk_label_new(NULL));
        gtk_button_set_child(GTK_BUTTON(v),box);
        g_signal_connect(v,"clicked",G_CALLBACK(leaf_gtk_clicked),wire); break;
    }
    case 5: v=gtk_separator_new(GTK_ORIENTATION_HORIZONTAL); break;
    case 30: v=g_object_new(GTK_TYPE_SEPARATOR,"accessible-role",GTK_ACCESSIBLE_ROLE_PRESENTATION,NULL);break;
    case 6: {
        v=gtk_scrolled_window_new();
        GtkWidget *edit=gtk_text_view_new();
        g_signal_connect_object(edit,"preedit-changed",G_CALLBACK(leaf_preedit),v,0);
        gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(edit),GTK_WRAP_WORD_CHAR);
        gtk_text_buffer_set_enable_undo(gtk_text_view_get_buffer(GTK_TEXT_VIEW(edit)),TRUE);
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(v),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(v),edit);
        wire->inner=edit;
        wire->buffer_handler=g_signal_connect(gtk_text_view_get_buffer(GTK_TEXT_VIEW(edit)),"changed",
            G_CALLBACK(leaf_gtk_buffer_changed),wire); break;
    }
    case 7: v=gtk_check_button_new();
        g_signal_connect(v,"toggled",G_CALLBACK(leaf_gtk_checked),wire); break;
    case 8: {
        v=gtk_box_new(GTK_ORIENTATION_HORIZONTAL,6);
        GtkWidget *sw=gtk_switch_new(), *label=gtk_label_new(NULL);
        gtk_widget_set_valign(sw,GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(v),sw); gtk_box_append(GTK_BOX(v),label);
        GtkGesture *focus=gtk_gesture_click_new(), *toggle=gtk_gesture_click_new();
        gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(focus),GTK_PHASE_CAPTURE);
        g_signal_connect(focus,"pressed",G_CALLBACK(leaf_switch_press),sw);
        gtk_widget_add_controller(v,GTK_EVENT_CONTROLLER(focus));
        g_signal_connect(toggle,"released",G_CALLBACK(leaf_switch_label),sw);
        gtk_widget_add_controller(label,GTK_EVENT_CONTROLLER(toggle));
        g_signal_connect(sw,"state-set",G_CALLBACK(leaf_gtk_switched),wire); break;
    }
    case 9: v=g_object_new(GTK_TYPE_DRAWING_AREA,"accessible-role",GTK_ACCESSIBLE_ROLE_IMG,NULL); break;
    case 10: v=g_object_new(GTK_TYPE_BOX,"accessible-role",GTK_ACCESSIBLE_ROLE_IMG,NULL);
        gtk_widget_set_overflow(v,GTK_OVERFLOW_HIDDEN);
        gtk_widget_add_css_class(v,"leaf-avatar"); break;
    case 11: v=leaf_radio_new(wire); break;
    case 12: v=gtk_toggle_button_new();
        g_signal_connect(v,"toggled",G_CALLBACK(leaf_toggle_changed),wire);break;
    case 13: v=gtk_progress_bar_new(); break;
    case 14: v=gtk_box_new(GTK_ORIENTATION_HORIZONTAL,0);break;
    case 15: v=g_object_new(GTK_TYPE_DRAWING_AREA,"accessible-role",GTK_ACCESSIBLE_ROLE_STATUS,NULL);break;
    case 16: v=g_object_new(GTK_TYPE_BOX,"accessible-role",GTK_ACCESSIBLE_ROLE_IMG,NULL);
        gtk_widget_set_overflow(v,GTK_OVERFLOW_HIDDEN); break;
    case 17: v=leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_RADIO_GROUP);break;
    case 18: v=leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_ALERT);break;
    case 27:v=gtk_scrolled_window_new();break;
    case 24:v=g_object_new(GTK_TYPE_BOX,"accessible-role",GTK_ACCESSIBLE_ROLE_TAB_LIST,"spacing",4,NULL);break;
    case 25:v=leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_TAB_PANEL);break;
    case 26:v=leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_TOOLBAR);break;
    case 23: v=gtk_separator_new(GTK_ORIENTATION_VERTICAL);break;
    case 28: v=g_object_new(GTK_TYPE_DRAWING_AREA,"accessible-role",GTK_ACCESSIBLE_ROLE_SEPARATOR,NULL);gtk_widget_set_focusable(v,TRUE);break;
    case 22: v=gtk_menu_button_new();break;
    case 21: v=gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL,0,100,1);
        gtk_scale_set_draw_value(GTK_SCALE(v),FALSE);
        g_signal_connect(v,"value-changed",G_CALLBACK(leaf_scale_value),wire);break;
    case 19: v=g_object_new(GTK_TYPE_DRAWING_AREA,"accessible-role",GTK_ACCESSIBLE_ROLE_PROGRESS_BAR,NULL);break;
    case 29: {
        v=leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_GROUP);
        GtkGesture *click=gtk_gesture_click_new();
        gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click),GTK_PHASE_CAPTURE);
        g_signal_connect(click,"released",G_CALLBACK(leaf_input_group_click),v);
        gtk_widget_add_controller(v,GTK_EVENT_CONTROLLER(click));break;
    }
    default: v = leaf_gtk_role_group(GTK_ACCESSIBLE_ROLE_GROUP);
    }
    g_object_set_data_full(G_OBJECT(v),"leaf-wire",wire,g_free);
    return g_object_ref_sink(v);
}
static void leaf_gtk_drop(GtkWidget *v) {
    g_object_set_data(G_OBJECT(v),"leaf-clock",NULL);
    g_object_set_data(G_OBJECT(v),"leaf-modal",NULL);
    /* Widget controllers may still receive focus-out during unparent. */
    LeafTip *tip=g_object_get_data(G_OBJECT(v),"leaf-tip");
    if(tip){
        GListModel *cs=gtk_widget_observe_controllers(v);
        for(guint i=0;i<g_list_model_get_n_items(cs);i++){GObject *c=g_list_model_get_item(cs,i);g_signal_handlers_disconnect_by_data(c,tip);g_object_unref(c);}
        g_object_unref(cs);g_object_set_data(G_OBJECT(v),"leaf-tip",NULL);
    }
    g_object_set_data(G_OBJECT(v),"leaf-popup",NULL);
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    if(wire->alarm)g_source_remove(wire->alarm);
    if(wire->inner) {
        GtkTextBuffer *buf=gtk_text_view_get_buffer(GTK_TEXT_VIEW(wire->inner));
        g_signal_handler_disconnect(buf,wire->buffer_handler);
    } else {
        if(GTK_IS_BOX(v) && GTK_IS_SWITCH(gtk_widget_get_first_child(v)))
            g_signal_handlers_disconnect_by_data(gtk_widget_get_first_child(v),wire);
        g_signal_handlers_disconnect_by_data(v,wire);
    }
    GtkWidget *parent = gtk_widget_get_parent(v);
    if (parent) gtk_fixed_remove(GTK_FIXED(parent),v);
    g_object_unref(v);
}
static void leaf_gtk_class(GtkWidget *v,const char *name,int active) {
    (active ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(v,name);
}
static void leaf_input_group_state(GtkWidget *v) {
    GtkWidget *fixed=gtk_widget_get_parent(v);
    GtkWidget *group=fixed ? gtk_widget_get_parent(fixed) : NULL;
    if(!group || !gtk_widget_has_css_class(group,"leaf-input-group"))return;
    leaf_gtk_class(group,"leaf-group-invalid",gtk_widget_has_css_class(v,"leaf-invalid"));
    leaf_gtk_class(group,"leaf-group-disabled",!gtk_widget_get_sensitive(v));
}
static void leaf_input_group_editor(GtkWidget *v,int grouped) {
    int chars=grouped ? 1 : -1;
    if(gtk_editable_get_width_chars(GTK_EDITABLE(v))!=chars)gtk_editable_set_width_chars(GTK_EDITABLE(v),chars);
    leaf_input_group_state(v);
}
static void leaf_input_group_describe(GtkWidget *edit,GtkWidget *prefix,GtkWidget *suffix) {
    if(prefix && suffix)gtk_accessible_update_relation(GTK_ACCESSIBLE(edit),
        GTK_ACCESSIBLE_RELATION_DESCRIBED_BY,prefix,suffix,NULL,-1);
    else if(prefix || suffix)gtk_accessible_update_relation(GTK_ACCESSIBLE(edit),
        GTK_ACCESSIBLE_RELATION_DESCRIBED_BY,prefix ? prefix : suffix,NULL,-1);
    else gtk_accessible_reset_relation(GTK_ACCESSIBLE(edit),GTK_ACCESSIBLE_RELATION_DESCRIBED_BY);
}
static void leaf_gtk_invalid(GtkWidget *v,int invalid) {
    leaf_gtk_class(v,"leaf-invalid",invalid);
    gtk_accessible_update_state(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_STATE_INVALID,
        invalid ? GTK_ACCESSIBLE_INVALID_TRUE : GTK_ACCESSIBLE_INVALID_FALSE,-1);
}
static void leaf_gtk_separator(GtkWidget *v,int standard,int vertical) {
    gtk_orientable_set_orientation(GTK_ORIENTABLE(v),vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL);
    leaf_gtk_class(v,"leaf-separator",standard);
}
static void leaf_gtk_label(GtkWidget *v,const char *s,int primary,int secondary,int wrap) {
    gtk_label_set_text(GTK_LABEL(v),s);
    gtk_label_set_wrap(GTK_LABEL(v),wrap);
    gtk_label_set_wrap_mode(GTK_LABEL(v),PANGO_WRAP_WORD_CHAR);
    gtk_label_set_ellipsize(GTK_LABEL(v),wrap ? PANGO_ELLIPSIZE_NONE : PANGO_ELLIPSIZE_END);
    leaf_gtk_class(v,"title-3",primary); leaf_gtk_class(v,"dim-label",secondary);
}
static void leaf_label_center(GtkLabel *v,int center) {
    gtk_label_set_xalign(v,center ? 0.5f : 0);
    gtk_label_set_justify(v,center ? GTK_JUSTIFY_CENTER : GTK_JUSTIFY_LEFT);
}
typedef void (*LeafDrawIcon)(void *,int);
static void leaf_gtk_draw(GtkDrawingArea *area,cairo_t *cr,int w,int h,gpointer data) {
    GtkWidget *v=GTK_WIDGET(area);
    int icon=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(v),"leaf-icon"));
    GdkRGBA color;
    gtk_style_context_get_color(gtk_widget_get_style_context(v),&color);
    gdk_cairo_set_source_rgba(cr,&color);
    cairo_translate(cr,(w-16)/2.,(h-16)/2.);
    cairo_set_line_width(cr,1.5); cairo_set_line_join(cr,CAIRO_LINE_JOIN_ROUND);
    cairo_set_line_cap(cr,CAIRO_LINE_CAP_ROUND);
    ((LeafDrawIcon)data)(cr,icon);
}
static void leaf_gtk_button(GtkWidget *v,const char *title,int icon,LeafDrawIcon draw,int leading,int enabled) {
    GtkWidget *box=gtk_button_get_child(GTK_BUTTON(v));
    GtkWidget *image=gtk_widget_get_first_child(box), *label=gtk_widget_get_last_child(box);
    gtk_widget_set_visible(image,icon!=0);
    if(icon!=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(image),"leaf-icon"))) {
        g_object_set_data(G_OBJECT(image),"leaf-icon",GINT_TO_POINTER(icon));
        gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(image),leaf_gtk_draw,draw,NULL);
        gtk_widget_queue_draw(image);
    }
    gtk_label_set_text(GTK_LABEL(label),title);
    gtk_label_set_ellipsize(GTK_LABEL(label),PANGO_ELLIPSIZE_END);
    gtk_widget_set_halign(box,leading ? GTK_ALIGN_START : GTK_ALIGN_CENTER);
    gtk_widget_set_sensitive(v,enabled);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,title,-1);
}
static void leaf_gtk_check(GtkWidget *v,const char *name,int state,int tri,int enabled) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    wire->setting=TRUE; wire->state=state; wire->tri=tri;
    if(GTK_IS_CHECK_BUTTON(v)) {
        wire->inbox->writing_radio=TRUE;
        gtk_check_button_set_label(GTK_CHECK_BUTTON(v),name);
        gtk_check_button_set_active(GTK_CHECK_BUTTON(v),state==1);
        gtk_check_button_set_inconsistent(GTK_CHECK_BUTTON(v),state==2);
        wire->inbox->writing_radio=FALSE;
    } else {
        GtkWidget *sw=gtk_widget_get_first_child(v);
        gtk_switch_set_active(GTK_SWITCH(sw),state==1);
        gtk_switch_set_state(GTK_SWITCH(sw),state==1);
        gtk_label_set_text(GTK_LABEL(gtk_widget_get_next_sibling(sw)),name);
        gtk_accessible_update_property(GTK_ACCESSIBLE(sw),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
    }
    gtk_widget_set_sensitive(v,enabled); wire->setting=FALSE;
}
static void leaf_gtk_glyph(GtkWidget *v,int icon,LeafDrawIcon draw,const char *name) {
    g_object_set_data(G_OBJECT(v),"leaf-icon",GINT_TO_POINTER(icon));
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(v),leaf_gtk_draw,draw,NULL);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
}
static void leaf_avatar_size(GdkPixbufLoader *loader,int w,int h,gpointer data) {
    /* Decode only bounded local stills. Preserve aspect for GtkPicture cover. */
    if(w<=0 || h<=0 || w>10000 || h>10000 || (gint64)w*h>32000000) {
        *(gboolean *)data=FALSE; gdk_pixbuf_loader_set_size(loader,1,1); return;
    }
    double scale=MIN(1.,1024./MAX(w,h));
    gdk_pixbuf_loader_set_size(loader,MAX(1,(int)(w*scale)),MAX(1,(int)(h*scale)));
}
static void leaf_gtk_media(GtkWidget *v,const char *name,const char *initials,int icon,
    LeafDrawIcon draw,const char *data,int len,const char *format,int cover,int bmpw,int bmph) {
    GtkWidget *child=gtk_widget_get_first_child(v);
    if(child) gtk_box_remove(GTK_BOX(v),child);
    child=NULL;
    if(bmpw && bmph) {
        /* The legacy protocol provides bounded, validated opaque BGRX. */
        GBytes *bytes=g_bytes_new(data,len);
        GdkTexture *texture=gdk_memory_texture_new(bmpw,bmph,GDK_MEMORY_B8G8R8X8,bytes,4*bmpw);
        child=gtk_picture_new_for_paintable(GDK_PAINTABLE(texture));
        g_object_unref(texture); g_bytes_unref(bytes);
    } else if(len) {
        GdkPixbufLoader *loader=gdk_pixbuf_loader_new_with_type(format,NULL);
        if(loader) {
            gboolean bounded=TRUE;
            g_signal_connect(loader,"size-prepared",G_CALLBACK(leaf_avatar_size),&bounded);
            gboolean ok=gdk_pixbuf_loader_write(loader,(const guchar *)data,len,NULL);
            ok=gdk_pixbuf_loader_close(loader,NULL) && ok && bounded;
            GdkPixbuf *pix=ok ? gdk_pixbuf_loader_get_pixbuf(loader) : NULL;
            if(pix) {
                GdkTexture *texture=gdk_texture_new_for_pixbuf(pix);
                child=gtk_picture_new_for_paintable(GDK_PAINTABLE(texture));
                g_object_unref(texture);

            }
            g_object_unref(loader);
        }
    }
    if(child)gtk_picture_set_content_fit(GTK_PICTURE(child),cover ? GTK_CONTENT_FIT_COVER : GTK_CONTENT_FIT_CONTAIN);
    if(!child && icon) { child=gtk_drawing_area_new(); leaf_gtk_glyph(child,icon,draw,name); }
    if(!child) child=gtk_label_new(initials);
    gtk_widget_set_hexpand(child,TRUE); gtk_box_append(GTK_BOX(v),child);
    gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name,-1);
}
static void leaf_label_click(GtkGestureClick *g,int n,double x,double y,gpointer unused) {
    GtkLabel *label=GTK_LABEL(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g)));
    GtkWidget *target=gtk_label_get_mnemonic_widget(label);
    if(target) gtk_widget_grab_focus(target);
}
static void leaf_gtk_link(GtkWidget *v,GtkWidget *edit) {
    if(edit && GTK_IS_SCROLLED_WINDOW(edit))
        edit=gtk_scrolled_window_get_child(GTK_SCROLLED_WINDOW(edit));
    if(gtk_label_get_mnemonic_widget(GTK_LABEL(v))==edit) return;
    gtk_label_set_mnemonic_widget(GTK_LABEL(v),edit);
    if(!g_object_get_data(G_OBJECT(v),"leaf-gesture")) {
        GtkGesture *gesture=gtk_gesture_click_new();
        g_signal_connect(gesture,"released",G_CALLBACK(leaf_label_click),NULL);
        gtk_widget_add_controller(v,GTK_EVENT_CONTROLLER(gesture));
        g_object_set_data(G_OBJECT(v),"leaf-gesture",gesture);
    }
}
static void leaf_gtk_button_detail(GtkWidget *v,int icon_only,int busy) {
    GtkWidget *box=gtk_button_get_child(GTK_BUTTON(v));
    GtkWidget *label=gtk_widget_get_last_child(box);
    gtk_widget_set_visible(label,!icon_only);
    GtkWidget *spinner=g_object_get_data(G_OBJECT(v),"leaf-busy");
    if(busy && !spinner) {
        spinner=gtk_spinner_new();
        gtk_box_insert_child_after(GTK_BOX(box),spinner,gtk_widget_get_first_child(box));
        g_object_set_data(G_OBJECT(v),"leaf-busy",spinner);
    }
    if(spinner) {
        gtk_widget_set_visible(spinner,busy);
        gtk_spinner_set_spinning(GTK_SPINNER(spinner),busy);
    }
}
static void leaf_day(GtkWidget *v,const char *date) {
    gtk_widget_add_css_class(v,"leaf-day");
    leaf_key_controller(v,g_object_get_data(G_OBJECT(v),"leaf-wire"));
    if(date && *date)gtk_accessible_update_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,date,-1);
}
static void leaf_gtk_expand(GtkWidget *v,int open) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    wire->state=open;
    gtk_accessible_update_state(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_STATE_EXPANDED,open,-1);
}
static void leaf_gtk_attach(GtkWidget *parent,GtkWidget *v) {
    GtkFixed *p=g_object_get_data(G_OBJECT(parent),"leaf-content");
    if(gtk_widget_get_parent(v)==GTK_WIDGET(p))return;
    if(gtk_widget_get_parent(v))gtk_fixed_remove(GTK_FIXED(gtk_widget_get_parent(v)),v);
    gtk_fixed_put(p,v,0,0);
}
static void leaf_gtk_order(GtkWidget *v,GtkWidget *previous) {
    GtkWidget *p=gtk_widget_get_parent(v);
    if(p && gtk_widget_get_prev_sibling(v)!=previous)gtk_widget_insert_after(v,p,previous);
}
static int leaf_gtk_min_height(GtkWidget *v) {
    /* A previous allocation is not a minimum. Measure the actual themed
     * widget, attached to its final parent, without our previous request. */
    gtk_widget_set_size_request(v,-1,-1);
    int h;gtk_widget_measure(v,GTK_ORIENTATION_VERTICAL,-1,&h,NULL,NULL,NULL);
    return h;
}
static void leaf_gtk_entry(GtkWidget *v,const char *value,const char *hint,int enabled,guint64 token) {
    LeafGtkWire *wire=g_object_get_data(G_OBJECT(v),"leaf-wire");
    wire->setting=TRUE;
    gboolean reset=token!=wire->reset; wire->reset=token;
    if(wire->inner) {
        GtkTextBuffer *buf=gtk_text_view_get_buffer(GTK_TEXT_VIEW(wire->inner));
        char *current=leaf_gtk_buffer_text(buf);
        if(strcmp(current,value)) gtk_text_buffer_set_text(buf,value,-1);
        g_free(current);
        if(reset) {
            GtkTextIter start; gtk_text_buffer_get_start_iter(buf,&start);
            gtk_text_buffer_place_cursor(buf,&start);
            gtk_text_view_scroll_to_iter(GTK_TEXT_VIEW(wire->inner),&start,0,TRUE,0,0);
        }
    } else {
        if(strcmp(gtk_editable_get_text(GTK_EDITABLE(v)),value))
            gtk_editable_set_text(GTK_EDITABLE(v),value);
        if(reset) gtk_editable_set_position(GTK_EDITABLE(v),0);
        if(g_strcmp0(gtk_entry_get_placeholder_text(GTK_ENTRY(v)),hint))
            gtk_entry_set_placeholder_text(GTK_ENTRY(v),hint);
    }
    gtk_widget_set_sensitive(v,enabled); wire->setting=FALSE;
}
static void leaf_gtk_measure(GtkWidget *v,int available,int *w,int *h) {
    gtk_widget_set_size_request(v,-1,-1);
    gtk_widget_measure(v,GTK_ORIENTATION_HORIZONTAL,-1,NULL,w,NULL,NULL);
    gtk_widget_measure(v,GTK_ORIENTATION_VERTICAL,available,NULL,h,NULL,NULL);
}
static void leaf_gtk_place(GtkWidget *parent,GtkWidget *v,double x,double y,int w,int h) {
    GtkFixed *p=g_object_get_data(G_OBJECT(parent),"leaf-content");
    if (gtk_widget_get_parent(v)!=GTK_WIDGET(p)) {
        if (gtk_widget_get_parent(v)) gtk_fixed_remove(GTK_FIXED(gtk_widget_get_parent(v)),v);
        gtk_fixed_put(p,v,x,y);
    } else gtk_fixed_move(p,v,x,y);
    gtk_widget_set_size_request(v,w,h);
}
static void leaf_gtk_extent(GtkWidget *v,int h) {
    gtk_widget_set_size_request(g_object_get_data(G_OBJECT(v),"leaf-content"),1,h);
}
static double leaf_gtk_offset(GtkScrolledWindow *v) {
    return gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment(v));
}
static int leaf_gtk_closing(GtkWindow *w) { return !!g_object_get_data(G_OBJECT(w),"leaf-close"); }
static int leaf_gtk_active(GtkWindow *w) { return gtk_window_is_active(w); }
static gboolean leaf_gtk_tick(gpointer data) { (void)data; return G_SOURCE_CONTINUE; }
static guint leaf_gtk_tick_start(void) { return g_timeout_add(50, leaf_gtk_tick, NULL); }
static void leaf_gtk_tick_stop(guint id) { if(id && g_main_context_find_source_by_id(NULL,id)) g_source_remove(id); }
static double leaf_scroll_range(GtkWidget *v){
    GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(v));
    return MAX(0.,gtk_adjustment_get_upper(a)-gtk_adjustment_get_page_size(a));
}
static int leaf_scroll_position(GtkWidget *v,double extent,double value){
    GtkAdjustment *a=gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(v));
    if(gtk_adjustment_get_page_size(a)<=0 || fabs(gtk_adjustment_get_upper(a)-extent)>1.01)return FALSE;
    gtk_adjustment_set_value(a,value);return TRUE;
}
static int leaf_focus_inside(GtkWidget *v){
    GtkRoot *root=gtk_widget_get_root(v);if(!root)return FALSE;
    GtkWidget *f=gtk_root_get_focus(root);return f && (f==v || gtk_widget_is_ancestor(f,v));
}
static void leaf_history_button(GtkWidget *v,int enabled,guint64 generation){
    LeafGtkWire *w=g_object_get_data(G_OBJECT(v),"leaf-wire");w->history_button=enabled;w->history_generation=generation;
}
#endif
