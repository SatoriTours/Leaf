#ifndef LEAF_GTK4_CHART_H
#define LEAF_GTK4_CHART_H
#include <gtk/gtk.h>
static void leaf_chart_draw(GtkDrawingArea *area,cairo_t *c,int w,int h,gpointer data){
    cairo_surface_t *surface=data;cairo_rectangle_t box;
    if(!cairo_recording_surface_get_extents(surface,&box))return;
    double scale=MIN(w/box.width,h/box.height);if(scale<=0)return;
    cairo_translate(c,(w-scale*box.width)/2,(h-scale*box.height)/2);cairo_scale(c,scale,scale);
    cairo_set_source_surface(c,surface,0,0);cairo_paint(c);
}
static void leaf_chart_free(gpointer data){cairo_surface_destroy(data);}
static cairo_t *leaf_chart_begin(double w,double h){
    cairo_rectangle_t box={0,0,w,h};
    cairo_surface_t *surface=cairo_recording_surface_create(CAIRO_CONTENT_COLOR_ALPHA,&box);
    cairo_t *c=cairo_create(surface);cairo_surface_destroy(surface);return c;
}
static void leaf_chart_end(GtkDrawingArea *area,cairo_t *c){
    gtk_drawing_area_set_draw_func(area,leaf_chart_draw,cairo_surface_reference(cairo_get_target(c)),leaf_chart_free);
    cairo_destroy(c);gtk_widget_queue_draw(GTK_WIDGET(area));
}
static void leaf_chart_text(cairo_t *c,const char *s,const char *family,double size){
    PangoLayout *p=pango_cairo_create_layout(c);PangoFontDescription *font=pango_font_description_new();
    pango_font_description_set_family(font,family);pango_font_description_set_absolute_size(font,size*PANGO_SCALE);
    pango_layout_set_font_description(p,font);pango_layout_set_text(p,s,-1);pango_cairo_show_layout(c,p);
    pango_font_description_free(font);g_object_unref(p);
}
#endif
