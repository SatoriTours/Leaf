#include "../../src/leaf/backends/uikit/bridge.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { char text[256]; uint64_t handle,binding; double x,y,font; int primary, placements; } View;
static View *views[12];
static int mode, retained, created, dropped, liveOnRelease;
int stub_connect(uint64_t token, char *bundle) {
    return leaf_ui_connect(token, &retained, bundle, 341, 579, 2);
}
int stub_created(void) { return created; }
int stub_dropped(void) { return dropped; }
int stub_live_on_release(void) { return liveOnRelease; }
void stub_failure(int n) { mode=n; }
int stub_refs(void) { return retained; }
int leaf_ui_main_thread(void) { return 1; }
void leaf_ui_log(const char *s) { fprintf(stderr,"UIKit: %s\n",s); }
void leaf_ui_retain(void *p) { ++retained; }
void leaf_ui_release(void *p) {
    for (int i=0;i<12;++i) if (views[i]) ++liveOnRelease;
    --retained;
}
void *stub_view(const char *s) {
    for(int i=0;i<12;++i) if(views[i]&&!strcmp(views[i]->text,s)) return views[i];
    return NULL;
}
int stub_count(void) {
    int count=0; for(int i=0;i<12;++i) if(views[i]) ++count; return count;
}
double stub_y(View *v) { return v->y; }
int stub_primary(View *v) { return v->primary; }
int stub_placements(View *v) { return v->placements; }
double stub_x(View *v) { return v->x; }
double stub_font(View *v) { return v->font; }
int stub_tap(uint64_t id,uint64_t epoch,View *v) {
    return leaf_ui_action(id,epoch,v->handle,v->binding);
}
void *leaf_ui_create(void *owner,int button,uint64_t handle,uint64_t binding) {
    for(int i=0;i<12;++i) if(!views[i]) {
        View *v=calloc(1,sizeof(View)); v->handle=handle; v->binding=binding;
        ++created; return views[i]=v;
    }
    abort();
}
int leaf_ui_write(void *raw,const char *s,size_t len,double font,int enabled,int primary,int single) {
    View *v=raw; if(len>=sizeof(v->text)) abort();
    memcpy(v->text,s,len); v->text[len]=0; v->font=font; v->primary=primary;
    if((mode==1&&!strcmp(v->text,"Add")) || (mode==2&&!strcmp(v->text,"Count: 1"))) {
        mode=0; return 0;
    }
    if(mode==5 && !strcmp(v->text,"Count: 1")) { mode=6; return 0; }
    if(mode==6 && !strcmp(v->text,"Count: 0")) { mode=0; return 0; }
    if(mode==3&&!strcmp(v->text,"Count: 2")) { mode=0; leaf_ui_disconnect(4); }
    if(mode==4 && !strcmp(v->text,"Count: 1")) {
        mode=0;
        if(!stub_tap(5,1,stub_view("Add")) || leaf_ui_turn(5,1,350,600)) abort();
    }
    return 1;
}
void leaf_ui_measure(void *raw,double available,double *w,double *h) { *w=84; *h=24; }
void leaf_ui_place(void *owner,void *raw,size_t index,double x,double y,double w,double h,
                   double cx,double cy,double cw,double ch) { View *v=raw; v->x=x; v->y=y; ++v->placements; }
void leaf_ui_drop(void *p) {
    for(int i=0;i<12;++i) if(views[i]==p) { views[i]=NULL; ++dropped; free(p); return; }
    abort();
}
