/* Exercise the actual RangeValue provider returned by a trackbar subclass.
   The UIA return/disconnect boundary alone is mocked, not the provider or HWND. */
#define COBJMACROS
#include <windows.h>
#include <uiautomationcore.h>
#include "../../src/leaf/backends/win32/live_provider.h"

typedef struct ProbeRange ProbeRange;
typedef struct {
 HRESULT (STDMETHODCALLTYPE *query)(ProbeRange *,REFIID,void **);
 ULONG (STDMETHODCALLTYPE *addref)(ProbeRange *);
 ULONG (STDMETHODCALLTYPE *release)(ProbeRange *);
 HRESULT (STDMETHODCALLTYPE *set)(ProbeRange *,double);
 HRESULT (STDMETHODCALLTYPE *value)(ProbeRange *,double *);
 HRESULT (STDMETHODCALLTYPE *readonly)(ProbeRange *,BOOL *);
 HRESULT (STDMETHODCALLTYPE *maximum)(ProbeRange *,double *);
 HRESULT (STDMETHODCALLTYPE *minimum)(ProbeRange *,double *);
 HRESULT (STDMETHODCALLTYPE *large)(ProbeRange *,double *);
 HRESULT (STDMETHODCALLTYPE *small)(ProbeRange *,double *);
} ProbeVtbl;
struct ProbeRange { const ProbeVtbl *vt; };
static ProbeRange *element;
static BOOL WINAPI notListening(void){return FALSE;}
static HRESULT WINAPI disconnect(IRawElementProviderSimple *p){(void)p;return S_OK;}
static LRESULT WINAPI bindRange(HWND window,WPARAM wp,LPARAM lp,IRawElementProviderSimple *p){
 (void)window;(void)wp;(void)lp;
 IUnknown *pattern=NULL;
 HRESULT hr=IRawElementProviderSimple_GetPatternProvider(p,10003,&pattern);
 if(FAILED(hr)||!pattern)return 0;
 element=(ProbeRange*)pattern;
 return 1;
}
int32_t leaf_range_probe_attach(void *window){
 const LeafLiveProbeHooks hooks={.disconnect=disconnect,.listening=notListening,.returnRaw=bindRange};
 if(element)return 0;
 leaf_live_probe_hooks(&hooks);
 return SendMessageW((HWND)window,WM_GETOBJECT,0,-25)==1;
}
void leaf_range_probe_release(void){
 if(element){element->vt->release(element);element=NULL;}
 leaf_live_probe_hooks(NULL);
}
int32_t leaf_range_probe_read(int *readonly,double *value,double *minimum,double *maximum,double *step){
 if(!element)return E_POINTER;
 BOOL ro=FALSE;
 HRESULT hr=element->vt->readonly(element,&ro);
 if(SUCCEEDED(hr))hr=element->vt->value(element,value);
 if(SUCCEEDED(hr))hr=element->vt->minimum(element,minimum);
 if(SUCCEEDED(hr))hr=element->vt->maximum(element,maximum);
 if(SUCCEEDED(hr))hr=element->vt->small(element,step);
 *readonly=ro;
 return hr;
}
int32_t leaf_range_probe_write(double value){return element?element->vt->set(element,value):E_POINTER;}
