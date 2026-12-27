## Shared standard components mounted in a real GTK window.
import std/[os, options, tempfiles]
import leaf
import leaf/backend
import leaf/components
import leaf/styles
import leaf/ui as ui
import leaf/ui_contract
import leaf/watch_ipc
when defined(leafProtocolProbes):
  import leaf/backends/gtk4

{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit: """
#include <gtk/gtk.h>
extern void composition_counts(int stage);
extern int composition_ready(void);

static GtkWidget *card,*group,*buttons,*edit,*first,*middle,*last,*apply,*mode;
static GtkWidget *caption,*title,*empty,*field,*horizontal,*vertical,*progress;
static GtkWidget *original;
static guint32 light,light_rule;
static int phase,title_height,edit_width;
static gboolean named(GtkWidget *v,const char *name) {
    char *error=gtk_test_accessible_check_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name);
    gboolean ok=error==NULL;g_free(error);return ok;
}
static void collect(GtkWidget *v) {
    if(gtk_widget_has_css_class(v,"leaf-card"))card=v;
    if(gtk_widget_has_css_class(v,"leaf-input-group"))group=v;
    if(GTK_IS_ENTRY(v))edit=v;
    if(GTK_IS_PROGRESS_BAR(v))progress=v;
    if(GTK_IS_LABEL(v)) {
        const char *s=gtk_label_get_text(GTK_LABEL(v));
        if(!strcmp(s,"账号"))field=v;
        if(!strcmp(s,"前缀"))caption=v;
        if(!strcmp(s,"空状态"))empty=v;
        if(gtk_widget_has_css_class(v,"leaf-card-title"))title=v;
    }
    if(GTK_IS_BUTTON(v)) {
        if(named(v,"第一项"))first=v;
        if(named(v,"不可用"))middle=v;
        if(named(v,"最后一项"))last=v;
        if(named(v,"改标题"))apply=v;
        if(named(v,"切换主题"))mode=v;
    }
    if(GTK_IS_SEPARATOR(v)){
        if(gtk_orientable_get_orientation(GTK_ORIENTABLE(v))==GTK_ORIENTATION_HORIZONTAL)horizontal=v;
        else vertical=v;
    }
    if(gtk_accessible_get_accessible_role(GTK_ACCESSIBLE(v))==GTK_ACCESSIBLE_ROLE_GROUP &&
            named(v,"连续操作"))buttons=v;
    for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))collect(c);
}
static guint32 pixel(GtkWidget *w,int x,int y) {
    GtkSnapshot *snapshot=gtk_snapshot_new();
    gtk_snapshot_render_background(snapshot,gtk_widget_get_style_context(w),0,0,48,40);
    GskRenderNode *node=gtk_snapshot_free_to_node(snapshot);
    if(!node)return 0;
    cairo_surface_t *out=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,48,40);
    cairo_t *cr=cairo_create(out);gsk_render_node_draw(node,cr);cairo_surface_flush(out);
    guint32 result=((guint32 *)(cairo_image_surface_get_data(out)+y*cairo_image_surface_get_stride(out)))[x];
    cairo_destroy(cr);cairo_surface_destroy(out);gsk_render_node_unref(node);return result;
}
static void xdotool(const char *args) {
    char *command=g_strdup_printf("xdotool %s",args);
    GError *error=NULL;int exit_status=0;
    g_assert_true(g_spawn_command_line_sync(command,NULL,NULL,&exit_status,&error));
    g_assert_no_error(error);
    g_assert_true(g_spawn_check_wait_status(exit_status,&error));
    g_assert_no_error(error);
    g_free(command);
}
static gboolean focus_in(GtkWindow *window,GtkWidget *widget) {
    GtkWidget *focus=gtk_window_get_focus(window);
    return focus && (focus==widget || gtk_widget_is_ancestor(focus,widget));
}
static gboolean inspect(gpointer unused) {
    GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
    if(!w)return G_SOURCE_CONTINUE;
    collect(GTK_WIDGET(w));
    if(!card || !edit || !gtk_widget_get_mapped(edit) || gtk_widget_get_width(edit)<1){
        g_object_unref(w);return G_SOURCE_CONTINUE;
    }
    gboolean x11=g_str_has_prefix(G_OBJECT_TYPE_NAME(gtk_widget_get_display(edit)),"GdkX11");
    switch(phase) {
    case 0: {
        g_assert_true(composition_ready());
        g_assert_nonnull(group);g_assert_nonnull(buttons);g_assert_nonnull(caption);
        g_assert_nonnull(first);g_assert_nonnull(middle);g_assert_nonnull(last);
        g_assert_nonnull(apply);g_assert_nonnull(mode);g_assert_nonnull(title);g_assert_nonnull(empty);
        g_assert_true(named(group,"账号组"));
        g_assert_true(gtk_label_get_mnemonic_widget(GTK_LABEL(field))==edit);
        g_assert_true(gtk_test_accessible_has_relation(GTK_ACCESSIBLE(edit),GTK_ACCESSIBLE_RELATION_DESCRIBED_BY));
        g_assert_cmpfloat(gtk_label_get_xalign(GTK_LABEL(empty)),==,0.5);
        g_assert_true(gtk_label_get_wrap(GTK_LABEL(empty)));
        g_assert_false(gtk_widget_get_focusable(horizontal));g_assert_false(gtk_widget_get_focusable(vertical));
        gtk_test_accessible_assert_role(horizontal,GTK_ACCESSIBLE_ROLE_PRESENTATION);
        gtk_test_accessible_assert_role(vertical,GTK_ACCESSIBLE_ROLE_PRESENTATION);
        g_assert_cmpint(gtk_widget_get_height(horizontal),==,1);
        g_assert_cmpint(gtk_widget_get_width(vertical),==,1);
        g_assert_cmpint(gtk_widget_get_height(vertical),==,24);
        light_rule=pixel(horizontal,20,0);
        g_assert_cmpuint(light_rule,!=,0);
        g_assert_false(gtk_widget_is_sensitive(middle));
        g_assert_true(gtk_widget_get_next_sibling(first)==middle);
        g_assert_true(gtk_widget_get_next_sibling(middle)==last);
        g_assert_true(gtk_widget_has_css_class(first,"leaf-joined-end"));
        g_assert_true(gtk_widget_has_css_class(last,"leaf-joined-start"));
        graphene_rect_t a,b;
        g_assert_true(gtk_widget_compute_bounds(first,buttons,&a));
        g_assert_true(gtk_widget_compute_bounds(middle,buttons,&b));
        g_assert_cmpfloat_with_epsilon(a.origin.x+a.size.width,b.origin.x,1);
        light=pixel(card,24,20);g_assert_cmpuint(light,==,0xffffffff);
        original=edit;
        title_height=gtk_widget_get_height(title);
        edit_width=gtk_widget_get_width(edit);
        composition_counts(0);
        gtk_widget_grab_focus(first);
        if(x11){xdotool("search --onlyvisible --name ^GTK-Composition$ windowfocus");xdotool("key space Tab");}
        else g_signal_emit_by_name(first,"clicked");
        phase++;break;
    }
    case 1: {
        if(x11) {
            g_assert_true(focus_in(w,last));
            g_assert_true(gtk_widget_has_visible_focus(last));
        }
        graphene_point_t local={4,gtk_widget_get_height(caption)/2}, point;
        g_assert_true(gtk_widget_compute_point(caption,group,&local,&point));
        GtkWidget *picked=gtk_widget_pick(group,point.x,point.y,GTK_PICK_DEFAULT);
        g_assert_true(picked && (picked==caption || gtk_widget_is_ancestor(picked,group)));
        GListModel *controllers=gtk_widget_observe_controllers(group);
        gboolean clicked=FALSE;
        for(guint i=0;i<g_list_model_get_n_items(controllers);i++){
            GObject *controller=g_list_model_get_item(controllers,i);
            if(GTK_IS_GESTURE_CLICK(controller)){
                g_signal_emit_by_name(controller,"released",1,(double)point.x,(double)point.y);
                clicked=TRUE;
            }
            g_object_unref(controller);
        }
        g_object_unref(controllers);
        g_assert_true(clicked);
        phase++;break;
    }
    case 2:
        g_assert_true(focus_in(w,edit));
        gtk_editable_set_text(GTK_EDITABLE(edit),"更新草稿");
        g_signal_emit_by_name(edit,"activate");
        phase++;break;
    case 3:
        g_assert_false(composition_ready()); /* the consumed ready signal is written once */
        g_assert_true(edit==original && focus_in(w,edit));
        g_assert_cmpint(gtk_widget_get_width(edit),==,edit_width);
        g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(edit)),==,"更新草稿");
        g_assert_true(gtk_widget_has_css_class(group,"leaf-group-invalid"));
        g_assert_true(named(group,"新账号组"));
        gtk_test_accessible_assert_state(edit,GTK_ACCESSIBLE_STATE_INVALID,GTK_ACCESSIBLE_INVALID_TRUE);
        g_assert_cmpfloat(gtk_progress_bar_get_fraction(GTK_PROGRESS_BAR(progress)),==,0.5);
        composition_counts(1);
        g_signal_emit_by_name(apply,"clicked");
        phase++;break;
    case 4:
        g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(title)),==,"更新标题\n第二行");
        g_assert_cmpint(gtk_widget_get_height(title),>,title_height);
        composition_counts(2);
        g_signal_emit_by_name(mode,"clicked");
        phase++;break;
    case 5:
        g_assert_true(edit==original && focus_in(w,edit));
        g_assert_cmpuint(pixel(card,24,20),!=,light);
        g_assert_cmpuint(pixel(horizontal,20,0),!=,light_rule);
        phase++;gtk_window_close(w);break;
    }
    g_object_unref(w);return phase!=6;
}
static void start(void){g_timeout_add(100,inspect,NULL);}
static int finish(void){return phase;}
""".}
proc start() {.importc,nodecl.}
proc finish():cint {.importc,nodecl.}

let scratch=createTempDir("leaf-gtk-ready-","")
let readyFile=scratch / "ready.json"
putEnv("GTK_A11Y","test")
putEnv("LEAF_WATCH_READY",readyFile)
putEnv("LEAF_WATCH_TOKEN","composition")
proc ready():cint {.exportc:"composition_ready",cdecl.} =
  if not isReady(readyFile,"composition",getCurrentProcessId()):return 0
  removeFile(readyFile)
  1

proc counts(stage:cint) {.exportc:"composition_counts",cdecl.} =
  when defined(leafProtocolProbes):
    var basePrepares {.global.}:int
    var baseLayouts {.global.}:int
    if stage==0:
      basePrepares=gtkFullPrepares
      baseLayouts=gtkLayouts
    else:
      let prepares=gtkFullPrepares-basePrepares
      let layouts=gtkLayouts-baseLayouts
      echo "GTK stage ",stage,": full prepares=",prepares,", layouts=",layouts
      doAssert prepares==stage-1 and layouts==stage-1

type Model = tuple[value,title:string,mode:UiColorMode]
var events:seq[string]
let page=defineComponent[int,State[Model]]("Composition",
  proc(ctx:MountContext,p:int):State[Model]=ctx.state(("原草稿","卡片标题",UiColorMode.light)),
  proc(ctx:ComponentContext,p:int,m:State[Model]):UiDescription =
    let state=ctx.value(m)
    let control=ui.input(state.value,key="editor",invalid=state.value=="更新草稿",
      onChange=proc(e:Event)=discard m.update(proc(x:Model):Model=(e.value,x.title,x.mode)),
      onSubmit=proc(e:Event)=events.add(e.value))
    host(ui.theme(state.mode,ui.card(@[
      ui.cardHeader(@[ui.cardTitle(state.title,key="title"),ui.cardDescription("卡片说明")]),
      ui.cardContent(@[
        ui.separator("horizontal"),
        ui.progress(if state.value=="更新草稿":50 else:10),
      ui.field(@[ui.label("账号"),ui.inputGroup(control,"前缀","后缀",key="group",
        label=(if state.value=="更新草稿":"新账号组" else:"账号组"))]),
        ui.empty(@[ui.emptyHeader(@[ui.emptyTitle("空状态"),ui.emptyDescription("还没有项目")]),
          ui.emptyContent(@[ui.button("改标题",onClick=proc(e:Event)=
            discard m.update(proc(x:Model):Model=(x.value,"更新标题\n第二行",x.mode)))])])]),
      ui.cardFooter(@[ui.buttonGroup(@[
        ui.button("第一项",onClick=proc(e:Event)=events.add("first")),
        ui.button("不可用",disabled=true),
        ui.button("最后一项")],label="连续操作"),
        ui.separator("vertical",vertical=true),
        ui.button("切换主题",onClick=proc(e:Event)=
          discard m.update(proc(x:Model):Model=(x.value,x.title,UiColorMode.dark)))])]))))
try:
  var caps=fullCapabilities()
  caps.untitledContainersOnly=true
  caps.titledContainerRoles={UiRole.inputGroup,UiRole.buttonGroup}
  for role in caps.titledContainerRoles:
    let props=NormalizedProps(control:ControlProps(label:some("组")),
      accessibility:AccessibilityProps(label:some("组")),
      standardUi:some(StandardUiProps(role:role)))
    doAssert checkTypedCapabilities("group",NodeKind.row,props,caps,text="组").len==0
    var undeclared=caps
    undeclared.titledContainerRoles.excl(role)
    for (kind,allowed) in [(NodeKind.column,caps),(NodeKind.row,undeclared)]:
      var rejected=false
      try:discard checkTypedCapabilities("group",kind,props,allowed,text="组")
      except UiError:rejected=true
      doAssert rejected
  start()
  doAssert run(componentApplication(component(page,0),"GTK-Composition",640,620).withNativeTheme(shadcnLight),@[])==0
  doAssert finish()==6 and events == @["first","更新草稿"], $events
finally:
  delEnv("LEAF_WATCH_READY")
  delEnv("LEAF_WATCH_TOKEN")
  removeDir(scratch)
