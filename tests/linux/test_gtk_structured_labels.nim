## Compare widget identities instead of matching captions: both fields have
## exactly the same label, and one editor is replaced while mounted.
import leaf
import leaf/components
import leaf/ui as ui
import leaf/ui/structured_input
import std/os
{.passC:staticExec("pkg-config --cflags gtk4").}
{.passL:staticExec("pkg-config --libs gtk4").}
{.emit:"""
#include <gtk/gtk.h>
static int phase,done,count;
static GtkWidget *swap,*labels[2],*retired;
static void scan_fields(GtkWidget *w){
 if(GTK_IS_LABEL(w)){
   const char *s=gtk_label_get_text(GTK_LABEL(w));
   if(!strcmp(s,"相同名称")){g_assert_cmpint(count,<,2);labels[count++]=w;}
   if(!strcmp(s,"替换"))swap=gtk_widget_get_ancestor(w,GTK_TYPE_BUTTON);
 }
 for(GtkWidget *c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c))scan_fields(c);
}
static gboolean tick_fields(gpointer unused){
 GtkWindow *w=g_list_model_get_item(gtk_window_get_toplevels(),0);if(!w)return TRUE;
 count=0;swap=NULL;scan_fields(GTK_WIDGET(w));
 if(count==2 && swap && gtk_widget_get_mapped(swap)){
   gboolean first=FALSE,second=FALSE;
   for(int i=0;i<count;i++){
     GtkWidget *e=gtk_label_get_mnemonic_widget(GTK_LABEL(labels[i]));g_assert_true(GTK_IS_ENTRY(e));
     char *err=gtk_test_accessible_check_relation(GTK_ACCESSIBLE(e),GTK_ACCESSIBLE_RELATION_LABELLED_BY,labels[i],NULL);
     g_assert_null(err);
     const char *v=gtk_editable_get_text(GTK_EDITABLE(e));
     if(!strcmp(v,phase?"8":"7")){
       first=TRUE;
       if(!phase){retired=e;g_object_add_weak_pointer(G_OBJECT(e),(gpointer*)&retired);}
       else {g_assert_null(retired);g_assert_false(gtk_editable_get_editable(GTK_EDITABLE(e)));}
     }else{g_assert_cmpstr(v,==,"2");second=TRUE;g_assert_false(gtk_widget_is_sensitive(e));}
   }
   g_assert_true(first && second);
   if(!phase){phase++;g_signal_emit_by_name(swap,"clicked");}
   else{done=1;gtk_window_close(w);}
 }
 g_object_unref(w);return !done;
}
static void field_driver(void){g_timeout_add(80,tick_fields,NULL);}
static int field_done(void){return done;}
""".}
proc field_driver() {.importc,nodecl.}
proc field_done():cint {.importc,nodecl.}
let page=defineComponent[int,State[bool]]("Fields",proc(c:MountContext,p:int):State[bool]=c.state(false),
  proc(c:ComponentContext,p:int,m:State[bool]):UiDescription =
    let replaced=c.value(m)
    proc field(v:string,disabled,readOnly:bool):Node =
      ui.field(@[ui.label("相同名称"),row(@[structuredEdit(v,StructuredKeys.number,nil,nil,
        key=(if readOnly:"new" else:"old"),disabled=disabled,readOnly=readOnly)])])
    host(column(@[field(if replaced:"8" else:"7",false,replaced),field("2",true,false),
      ui.button("替换",proc(e:Event)=discard m.update(proc(old:bool):bool=true))])))
putEnv("GTK_A11Y","test")
field_driver()
doAssert run(componentApplication(component(page,0),"字段",480,320).withNativeTheme(galleryLight),@[])==0
doAssert field_done()==1
