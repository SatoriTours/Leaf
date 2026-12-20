## Use GTK's test AT context to inspect actual native names (including updates).
import leaf
import leaf/components
import leaf/ui as ui
import leaf/ui/[gallery,gallery_image]
import std/[os,base64,options]
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
static int phase, animated_gone, pictures, bad_image;
static GtkWidget *alert,*radio,*box,*last,*pulse,*command;
static double initial_opacity;
static void gone(gpointer unused,GObject *old){animated_gone++;}
static gboolean named(GtkWidget *v,const char *name){
    char *m=gtk_test_accessible_check_property(GTK_ACCESSIBLE(v),GTK_ACCESSIBLE_PROPERTY_LABEL,name);
    gboolean ok=m==NULL;g_free(m);return ok;
}
static void scan(GtkWidget *v){
    if(!gtk_widget_get_mapped(v))return;
    GtkAccessibleRole r=gtk_accessible_get_accessible_role(GTK_ACCESSIBLE(v));
    if(GTK_IS_PICTURE(v))pictures++;
    if(GTK_IS_LABEL(v) && !strcmp(gtk_label_get_text(GTK_LABEL(v)),"损坏 · 图片不可用"))bad_image++;
    if(r==GTK_ACCESSIBLE_ROLE_ALERT)alert=v;
    if(r==GTK_ACCESSIBLE_ROLE_RADIO_GROUP)radio=v;
    if(r==GTK_ACCESSIBLE_ROLE_GROUP && named(v,phase==2 ? "新组" : "原组"))box=v;
    if(GTK_IS_CHECK_BUTTON(v) && !gtk_widget_is_sensitive(v))last=v;
    if(gtk_widget_has_css_class(v,"leaf-skeleton"))pulse=v;
    if(GTK_IS_BUTTON(v) && named(v,"更新"))command=v;
    for(GtkWidget *c=gtk_widget_get_first_child(v);c;c=gtk_widget_get_next_sibling(c))scan(c);
}
static gboolean inspect(gpointer unused){
    GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);
    if(!w)return G_SOURCE_CONTINUE;
    pictures=bad_image=0;alert=radio=box=last=pulse=command=NULL;scan(GTK_WIDGET(w));
    if(alert && radio && box && last && command && gtk_widget_get_height(last)>0 && gtk_widget_get_height(gtk_widget_get_parent(last))>0){
        g_assert_cmpint(pictures,==,1);g_assert_cmpint(bad_image,==,1);
        g_assert_true(named(alert,phase==2 ? "新提示" : "原提示"));
        g_assert_true(named(radio,phase==2 ? "新选择" : "原选择"));
        for(GtkWidget *p=gtk_widget_get_parent(last);p;p=gtk_widget_get_parent(p)){
            if(gtk_widget_get_overflow(p)!=GTK_OVERFLOW_HIDDEN)continue;
            graphene_rect_t r;g_assert_true(gtk_widget_compute_bounds(last,p,&r));
            if(r.origin.y < -1 || r.origin.y+r.size.height>gtk_widget_get_height(p)+1)
                g_printerr("clipping: %s last %.0f..%.0f allocation %d mapped %d phase %d\n",
                    G_OBJECT_TYPE_NAME(p),r.origin.y,r.origin.y+r.size.height,gtk_widget_get_height(p),gtk_widget_get_mapped(p),phase);
            g_assert_cmpfloat(r.origin.y,>=,-1);
            g_assert_cmpfloat(r.origin.y+r.size.height,<=,gtk_widget_get_height(p)+1);
        }
        if(phase==0 && pulse){
            initial_opacity=gtk_widget_get_opacity(pulse);
            g_object_weak_ref(G_OBJECT(pulse),gone,NULL);phase=1;
        }else if(phase==1 && pulse && gtk_widget_get_opacity(pulse)!=initial_opacity){
            g_signal_emit_by_name(command,"clicked");phase=2;
        }else if(phase==2 && !pulse && animated_gone==1){phase=3;gtk_window_close(w);}
    }
    g_object_unref(w);return phase!=3;
}
static void start(void){g_timeout_add(25,inspect,NULL);}
static int finish(void){return phase;}
""".}
proc start() {.importc,nodecl.}
proc finish():cint {.importc,nodecl.}
let png=decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMwKFjwHwAEVAJA4zks+QAAAABJRU5ErkJggg==")
var broken=png
broken[41]=char(ord(broken[41]) xor 0xff)
doAssert galleryImageSource(broken).isSome # structural preflight passes; actual decoder must refuse
let page=defineComponent[int,State[bool]]("Galleries",proc(ctx:MountContext,p:int):State[bool]=ctx.state(false),
  proc(ctx:ComponentContext,p:int,m:State[bool]):UiDescription =
    let next=ctx.value(m)
    let prefix=if next:"新" else:"原"
    let content= @[host(ui.alert(@[ui.alertTitle(prefix & "提示")],key="alert")),
      host(ui.radioGroup(@[ui.radioGroupItem("one","第一项")],"one",label=prefix & "选择",key="radio")),
      host(gallery.groupBox(prefix & "组",@[ui.checkbox("最后一项",false,disabled=true)],key="box")),
      host(gallery_image.image(png,"本地",width=20,height=20)),
      host(gallery_image.image(broken,"损坏",width=100,height=24)),
      host(button("更新",onClick=proc(e:Event)=discard m.set(true)))]
    var children=content
    if not next:children.add(ui.skeleton(100,18,"pulse"))
    hostShell(column(@[]),children))
putEnv("GTK_A11Y","test")
start()
doAssert run(componentApplication(component(page,0),"P2",480,480).withNativeTheme(galleryLight),@[])==0
doAssert finish()==3
