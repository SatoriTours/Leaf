#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "leaf_android_version.h"

typedef struct { const char *name; jint value; } FakeField;
static FakeField fake_fields[8];
static int fake_count;
static int pending_kind; /* 1 = NoSuchFieldError, 2 = other */
static jobject pending_exc;
static jclass no_such_field_class=(jclass)(uintptr_t)0xCAFE;
static jobject missing_exc=(jobject)(uintptr_t)0x1234;
static jobject other_exc=(jobject)(uintptr_t)0x5678;
static jobject thrown_exc;
static int thrown_count;
static const char *other_failure_name;

static jclass get_object_class(JNIEnv *e,jobject o){(void)e;(void)o;return (jclass)(uintptr_t)0xBEEF;}
static jclass find_class(JNIEnv *e,const char *name){
    (void)e;
    return name && strcmp(name,"java/lang/NoSuchFieldError")==0 ? no_such_field_class : NULL;
}
static jfieldID get_static_field_id(JNIEnv *e,jclass c,const char *name,const char *sig){
    (void)e;(void)c;(void)sig;
    if(other_failure_name && strcmp(name,other_failure_name)==0) {
        pending_kind=2;pending_exc=other_exc;return NULL;
    }
    for(int i=0;i<fake_count;i++) if(strcmp(fake_fields[i].name,name)==0) return &fake_fields[i];
    pending_kind=1;pending_exc=missing_exc;return NULL;
}
static jint get_static_int_field(JNIEnv *e,jclass c,jfieldID f){
    (void)e;(void)c;assert(f!=NULL);
    return ((FakeField*)f)->value;
}
static jthrowable exception_occurred(JNIEnv *e){(void)e;return pending_kind ? pending_exc : NULL;}
static void exception_clear(JNIEnv *e){(void)e;pending_kind=0;pending_exc=NULL;}
static jboolean is_instance_of(JNIEnv *e,jobject o,jclass c){
    (void)e;
    return o && o==missing_exc && c==no_such_field_class ? JNI_TRUE : JNI_FALSE;
}
static jint throw_exc(JNIEnv *e,jthrowable t){(void)e;thrown_exc=t;thrown_count++;return 0;}

static const JNINativeInterface table={
    get_object_class,find_class,get_static_field_id,get_static_int_field,
    exception_occurred,exception_clear,is_instance_of,throw_exc
};
static JNIEnv table_ptr=&table;
static JNIEnv *env=&table_ptr;
static char bridge_sentinel;

static void reset_fields(void){
    fake_count=0;pending_kind=0;pending_exc=NULL;thrown_exc=NULL;thrown_count=0;other_failure_name=NULL;
}
static void field(const char *name,jint value){
    assert(fake_count<8);
    fake_fields[fake_count].name=name;fake_fields[fake_count].value=value;fake_count++;
}
/* Baseline old JNI only knew MAX_ACTION_ABI and capped at 16. */
static jint old_c_view_version(void){
    jclass cls=get_object_class(env,&bridge_sentinel);
    if(!cls)return 0;
    jfieldID actions=get_static_field_id(env,cls,"MAX_ACTION_ABI","I");
    if(actions) {
        jint max=get_static_int_field(env,cls,actions);
        return max<16 ? max : 16;
    }
    pending_kind=0;pending_exc=NULL;
    return 0;
}

int main(void){
    /* New Kotlin API27: old MAX_ACTION_ABI=15, new MAX_VISUAL_ABI=17. */
    reset_fields();
    field("MAX_ACTION_ABI",15);field("MAX_VISUAL_ABI",17);field("MAX_VIEWS_ABI",7);
    assert(leaf_android_view_version(env,&bridge_sentinel)==17);
    assert(pending_kind==0 && thrown_count==0);
    assert(old_c_view_version()==15);
    /* New Kotlin API28+: old field 16, new field 18. */
    reset_fields();
    field("MAX_ACTION_ABI",16);field("MAX_VISUAL_ABI",18);field("MAX_VIEWS_ABI",8);
    assert(leaf_android_view_version(env,&bridge_sentinel)==18);
    assert(old_c_view_version()==16);
    /* Old Kotlin API27 (no MAX_VISUAL_ABI): fallback clears NoSuchFieldError. */
    reset_fields();
    field("MAX_ACTION_ABI",15);field("MAX_P2_ABI",11);field("MAX_VIEWS_ABI",7);
    assert(leaf_android_view_version(env,&bridge_sentinel)==15);
    assert(pending_kind==0 && thrown_count==0);
    /* Old Kotlin API28+. */
    reset_fields();
    field("MAX_ACTION_ABI",16);field("MAX_P2_ABI",12);field("MAX_VIEWS_ABI",8);
    assert(leaf_android_view_version(env,&bridge_sentinel)==16);
    assert(pending_kind==0 && thrown_count==0);
    /* Older hosts before MAX_ACTION_ABI. */
    reset_fields();
    field("MAX_P2_ABI",11);field("MAX_GALLERY_ABI",9);
    assert(leaf_android_view_version(env,&bridge_sentinel)==11);
    assert(pending_kind==0 && thrown_count==0);
    reset_fields();
    field("MAX_GALLERY_ABI",9);field("MAX_VIEWS_ABI",7);
    assert(leaf_android_view_version(env,&bridge_sentinel)==9);
    reset_fields();
    field("MAX_VIEWS_ABI",7);
    assert(leaf_android_view_version(env,&bridge_sentinel)==7);
    /* Legacy no field at all still returns baseline 6. */
    reset_fields();
    assert(leaf_android_view_version(env,&bridge_sentinel)==6);
    /* New field capped at 18; old field cannot raise cap above 16. */
    reset_fields();
    field("MAX_ACTION_ABI",99);field("MAX_VISUAL_ABI",99);
    assert(leaf_android_view_version(env,&bridge_sentinel)==18);
    assert(old_c_view_version()==16);
    /* Non-NoSuchFieldError from probing MAX_VISUAL_ABI is restored, not swallowed. */
    reset_fields();
    field("MAX_ACTION_ABI",15);other_failure_name="MAX_VISUAL_ABI";
    assert(leaf_android_view_version(env,&bridge_sentinel)==0);
    assert(thrown_count==1 && thrown_exc==other_exc);
    puts("leaf_android_view_version cross-negotiation matrix passed");
    return 0;
}
