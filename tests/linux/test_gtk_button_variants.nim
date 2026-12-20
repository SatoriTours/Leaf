## Inspect actual GTK-rendered button backgrounds and native descendant ink;
## a variant class without any visual effect must not pass this regression.
import leaf
import leaf/components
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit: """
#include <gtk/gtk.h>
static guint32 fills[5], inks[5];
static int count,focus_ok;
static GtkWidget *read_button,*disabled_button;
static guint32 fill(GtkWidget *w) {
  GtkSnapshot *s=gtk_snapshot_new();
  gtk_snapshot_render_background(s,gtk_widget_get_style_context(w),0,0,40,40);
  GskRenderNode *n=gtk_snapshot_free_to_node(s);
  if(!n) return 0;
  cairo_surface_t *out=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,40,40);
  cairo_t *cr=cairo_create(out); gsk_render_node_draw(n,cr);
  cairo_surface_flush(out);
  guint32 pixel=((guint32 *)(cairo_image_surface_get_data(out)+20*cairo_image_surface_get_stride(out)))[20];
  cairo_destroy(cr);cairo_surface_destroy(out);gsk_render_node_unref(n);
  return pixel;
}
static void scan_buttons(GtkWidget *w) {
  if(GTK_IS_BUTTON(w)) {
    /* order by caption, not by native child order */
    GtkWidget *label=gtk_widget_get_last_child(gtk_button_get_child(GTK_BUTTON(w)));
    const char *caption=gtk_label_get_text(GTK_LABEL(label));
    int slot=caption[0]-'0';
    if(slot>=0 && slot<5 && gtk_widget_get_mapped(w)) {
      if(slot==1) read_button=w;
      if(slot==3) disabled_button=w;
      GdkRGBA color;
      gtk_style_context_get_color(gtk_widget_get_style_context(label),&color);
      fills[slot]=fill(w); inks[slot]=((guint32)(color.red*255+0.5)<<16) |
        ((guint32)(color.green*255+0.5)<<8) | (guint32)(color.blue*255+0.5);
      count++;
    }
  }
  for(GtkWidget *c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c)) scan_buttons(c);
}
static gboolean inspect_buttons(gpointer unused) {
  GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
  if(!w) return G_SOURCE_CONTINUE;
  count=0; scan_buttons(GTK_WIDGET(w));
  if(count==5) {
    gboolean grabbed=gtk_widget_grab_focus(read_button);
    gboolean focused=gtk_window_get_focus(w)==read_button;
    gboolean visible=gtk_widget_has_visible_focus(read_button);
    gboolean insensitive=!gtk_widget_is_sensitive(disabled_button);
    /* grab_focus sets the logical target. An inactive Xvfb toplevel need
       not paint a ring; the visible indicator is checked with actual Tab
       navigation in a focused project window, not by forcing GTK flags. */
    g_print("secondary focus accepted=%d current=%d activeWindow=%d visible=%d; disabled insensitive=%d\n",
        grabbed,focused,gtk_window_is_active(w),visible,insensitive);
    focus_ok=grabbed && focused && insensitive;
    gtk_window_close(w);
  }
  g_object_unref(w);
  return count==5 ? G_SOURCE_REMOVE : G_SOURCE_CONTINUE;
}
static void inspect(void){g_timeout_add(20,inspect_buttons,NULL);}
static guint32 bg(int slot){return fills[slot];}
static guint32 fg(int slot){return inks[slot];}
static int logical_focus_ok(void){return focus_ok;}
""".}
proc inspect() {.importc,nodecl.}
proc logicalFocusOk():cint {.importc:"logical_focus_ok",nodecl.}
proc bg(slot:cint):uint32 {.importc,nodecl.}
proc fg(slot:cint):uint32 {.importc,nodecl.}
let controls=defineComponent[int,int]("Variants",proc(ctx:MountContext,p:int):int=0,
  proc(ctx:ComponentContext,p,m:int):UiDescription =
    host(column(@[button("0: Save"),button("1: Read",variant="secondary"),
      button("2: Archive",variant="ghost"),button("3: Disabled",disabled=true),
      button("4: Plain",variant="default")])))

for theme in [workbenchLight,workbenchDark,systemTheme]:
  inspect()
  doAssert run(componentApplication(component(controls,0),"Variants",360,260).withNativeTheme(theme),@[])==0
  doAssert logicalFocusOk()!=0
  echo theme, " primary/secondary/ghost/disabled/plain ARGB: ", [bg(0),bg(1),bg(2),bg(3),bg(4)]
  if theme==systemTheme:
    # Native primary/normal/flat remain toolkit-owned; tint secondary only.
    doAssert bg(0)!=bg(4) and bg(1)!=bg(4) and bg(1)!=bg(2)
    continue
  let p=theme.palette
  doAssert bg(0)==(0xff000000'u32 or p.accent) and fg(0)==p.onAccent
  doAssert bg(1)==(0xff000000'u32 or p.accentSoft) and fg(1)==p.ink
  doAssert bg(2)==0 and fg(2)==p.ink
  doAssert fg(3)==p.muted and bg(3)!=bg(0)
  doAssert bg(4)==(0xff000000'u32 or p.surface)
