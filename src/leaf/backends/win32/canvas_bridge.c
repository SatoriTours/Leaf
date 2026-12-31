// Small C ABI over the existing Windows SDK COM interfaces. No application
// callbacks, C++ compiler/runtime, containers or renderer fallback live here.
// Hardware surfaces cache unchanged static draw content in bounded compatible
// bitmaps; applicable translate/scale/opacity changes composite those bitmaps
// on the GPU instead of rebuilding unchanged commands. Software rendering keeps
// the original direct replay path.
#include "canvas_bridge.h"
#define COBJMACROS
#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>
#include <stdlib.h>
#include <stdbool.h>
#include <float.h>
#include <math.h>
#include <string.h>

// Each scene owns its pool. Matching immutable keys may share a factory
// geometry with the accepted scene, without pinning any scene or target.
typedef struct PathKey {
  ID2D1PathGeometry *geometry;
  uint64_t hash;
  int32_t count;
  uint16_t refs;
  bool evenOdd;
  LeafCanvasPathSegment segments[];
} PathKey;
typedef struct ScenePath {
  PathKey *key;
  struct ScenePath *next;
} ScenePath;
static uint32_t pathBuckets(int32_t count) {
  uint32_t capacity=16;
  while(capacity<(uint32_t)count*2) capacity*=2;
  return capacity;
}
typedef LeafCanvasRoundedGeometryResource RoundedGeometry;
typedef struct NativeCommand {
  LeafCanvasCommandData data;
  ID2D1PathGeometry *path;
  RoundedGeometry *rounded;
  IDWriteTextLayout *text;
  ID2D1RectangleGeometry *clip;
  ID2D1Layer *layer;
  uint64_t resourceHash;
  bool initialized;
} NativeCommand;
typedef struct SceneItemDesc {
  int32_t start, end;
  uint64_t exactHash, bodyHash, noAlphaHash;
  float matrix[6];
  float alpha;
  uint8_t isGroup, uniformAlpha, transformSimple, cacheSafe;
} SceneItemDesc;
typedef struct SceneOverride {
  int32_t index;
  NativeCommand command;
} SceneOverride;
typedef struct SceneItemOverride {
  int32_t index;
  SceneItemDesc item;
} SceneItemOverride;
struct LeafCanvasScene {
  LeafCanvasSurface *owner;
  LeafCanvasScene *next, *previous;
  LeafCanvasScene *base;
  NativeCommand *commands;
  SceneOverride *overrides;
  int32_t overrideCount, overrideCapacity;
  SceneItemOverride *itemOverrides;
  int32_t itemOverrideCount;
  ScenePath *paths, **pathTable;
  uint32_t pathCapacity;
  int32_t count;
  SceneItemDesc *items;
  int32_t itemCount;
  uint64_t fullHash;
  uint64_t pathBytes;
  uint64_t roundedBytes;
  uint32_t refs;
  bool hasText;
  bool ready;
};
typedef enum CacheKind { cacheFull, cacheRun, cacheItem } CacheKind;
typedef struct CachedBitmap {
  CacheKind kind;
  uint64_t key;
  bool normalizedAlpha;
  ID2D1BitmapRenderTarget *target;
  ID2D1Bitmap *bitmap;
  uint32_t width, height;
  uint32_t bytes;
  uint64_t used;
  float bounds[4];
  struct CachedBitmap *next;
} CachedBitmap;
typedef struct CacheParams {
  int32_t width, height;
  float dpi;
  float matrix[6];
  float background[4];
  float designWidth, designHeight;
} CacheParams;
#define LEAF_CANVAS_CACHE_MAX_ENTRIES 24u
#define LEAF_CANVAS_CACHE_MAX_ENTRY_BYTES (16u*1024u*1024u)
#define LEAF_CANVAS_CACHE_MAX_BYTES (32u*1024u*1024u)
#define LEAF_CANVAS_COMPOSITE_MAX_ITEMS 8
#define LEAF_CANVAS_STATIC_MAX_RUNS 8
#define LEAF_CANVAS_PREV_MAX_ITEMS 32768
struct LeafCanvasSurface {
  HWND window;
  D2D1_RENDER_TARGET_TYPE mode;
  bool cacheEnabled;
  ID2D1Factory *factory;
  IDWriteFactory *write;
  ID2D1HwndRenderTarget *target;
  ID2D1SolidColorBrush *brush;
  LeafCanvasScene *scenes;
  int32_t width, height;
  CachedBitmap *caches;
  CachedBitmap *fullCache;
  uint32_t cacheCount, cacheBytes;
  uint64_t cacheClock;
  CacheParams cacheParams;
  bool cacheParamsValid;
  SceneItemDesc *prevItems;
  int32_t prevCapacity, prevCount;
  uint64_t prevFullHash;
  bool prevValid;
  uint64_t cacheHits, cacheMisses, compositeDraws, directDraws;
  uint32_t lastItemCacheWidth, lastItemCacheHeight;
#ifdef LEAF_CANVAS_CYCLE_PROBE
  uint64_t recordCycles,endDrawCycles;
#endif
};
static volatile LONG surfaces, scenes, geometries, textLayouts, layers, brushes, targets, factories;
static volatile LONG cacheTargets, cacheBitmaps;
// C SDK inheritance is nested in some MinGW vtables. Cast to the actual base
// interface before calling inherited methods instead of guessing slot numbers
// or depending on the SDK's occasionally incorrect convenience macro arities.
#define CALL(p, method, ...) ((p)->lpVtbl->method((p), ##__VA_ARGS__))
#define RT(p) ((ID2D1RenderTarget*)(p))
#define SINK(p) ((ID2D1SimplifiedGeometrySink*)(p))
#define BRUSH(p) ((ID2D1Brush*)(p))
#define GEO(p) ((ID2D1Geometry*)(p))
#define RELEASE(p) CALL(((IUnknown*)(p)),Release)
#define DROP(p, counter) do { if(p) { RELEASE(p); (p)=0; InterlockedDecrement(&(counter)); } } while(0)
static void dropRoundedGeometry(RoundedGeometry *rounded) {
  if(!rounded || --rounded->refs>0) return;
  if(rounded->geometry) { RELEASE((ID2D1RoundedRectangleGeometry*)rounded->geometry);InterlockedDecrement(&geometries); }
  free(rounded);
}
static LeafCanvasScene *sceneRoot(LeafCanvasScene *scene) {
  return scene && scene->base ? scene->base : scene;
}
static const NativeCommand *sceneCommand(const LeafCanvasScene *scene,int32_t index) {
  if(!scene->base) return &scene->commands[index];
  const SceneOverride *overrides=scene->overrides;
  int32_t low=0,high=scene->overrideCount-1;
  while(low<=high) {
    const int32_t middle=low+((high-low)>>1);
    if(overrides[middle].index==index) return &overrides[middle].command;
    if(overrides[middle].index<index) low=middle+1; else high=middle-1;
  }
  return &scene->base->commands[index];
}
static const SceneItemDesc *sceneItem(const LeafCanvasScene *scene,int32_t index) {
  if(!scene->base) return &scene->items[index];
  const SceneItemOverride *overrides=scene->itemOverrides;
  int32_t low=0,high=scene->itemOverrideCount-1;
  while(low<=high) {
    const int32_t middle=low+((high-low)>>1);
    if(overrides[middle].index==index) return &overrides[middle].item;
    if(overrides[middle].index<index) low=middle+1; else high=middle-1;
  }
  return &scene->base->items[index];
}
static bool sceneHasItems(const LeafCanvasScene *scene) {
  const LeafCanvasScene *root=scene->base?scene->base:scene;
  return root->items!=NULL;
}
static const GUID factoryIid={0x06152247,0x6f50,0x465a,{0x92,0x45,0x11,0x8b,0xfd,0x3b,0x60,0x07}};
static const GUID writeIid={0xb859ee5a,0xd838,0x4b5b,{0xa2,0xe8,0x1a,0xdc,0x7d,0x93,0xdb,0x48}};
static D2D1_POINT_2F point(float x,float y) { return (D2D1_POINT_2F){x,y}; }
static D2D1_RECT_F rectangle(float l,float t,float r,float b) { return (D2D1_RECT_F){l,t,r,b}; }
static D2D1_MATRIX_3X2_F identity(void) { return (D2D1_MATRIX_3X2_F){1,0,0,1,0,0}; }
static D2D1_COLOR_F colorOf(const float *v) { return (D2D1_COLOR_F){v[0],v[1],v[2],v[3]}; }
static D2D1_MATRIX_3X2_F matrixOf(const float *v) { return (D2D1_MATRIX_3X2_F){v[0],v[1],v[2],v[3],v[4],v[5]}; }
static D2D1_MATRIX_3X2_F multiply(const D2D1_MATRIX_3X2_F *a,const D2D1_MATRIX_3X2_F *b) {
  return (D2D1_MATRIX_3X2_F){a->_11*b->_11+a->_12*b->_21,a->_11*b->_12+a->_12*b->_22,
    a->_21*b->_11+a->_22*b->_21,a->_21*b->_12+a->_22*b->_22,
    a->_31*b->_11+a->_32*b->_21+b->_31,a->_31*b->_12+a->_32*b->_22+b->_32};
}
static uint64_t hashBytes(uint64_t h,const void *data,size_t count) {
  const unsigned char *bytes=(const unsigned char*)data;
  for(size_t i=0;i<count;++i) { h^=bytes[i];h*=1099511628211ULL; }
  return h;
}
static uint64_t hashU64(uint64_t h,uint64_t value) { return hashBytes(h,&value,sizeof(value)); }
static uint64_t hashFloat(uint64_t h,float value) { uint32_t bits;memcpy(&bits,&value,sizeof(bits));return hashU64(h,bits); }
static uint64_t commandHash(const NativeCommand *command,bool skipMatrix,bool normalizeAlpha) {
  LeafCanvasCommandData data=command->data;
  if(skipMatrix) {
    data.matrix[0]=1.0f;data.matrix[1]=0.0f;data.matrix[2]=0.0f;
    data.matrix[3]=1.0f;data.matrix[4]=0.0f;data.matrix[5]=0.0f;
  }
  if(normalizeAlpha) {
    if(data.flags&1) data.fill[3]=1.0f;
    if(data.flags&2) data.stroke[3]=1.0f;
  }
  uint64_t h=14695981039346656037ULL;
  h=hashBytes(h,&data.kind,8);
  h=hashBytes(h,data.values,sizeof(data.values));
  h=hashBytes(h,data.fill,sizeof(data.fill));
  h=hashBytes(h,data.stroke,sizeof(data.stroke));
  h=hashBytes(h,&data.strokeWidth,sizeof(data.strokeWidth));
  h=hashBytes(h,data.matrix,sizeof(data.matrix));
  h=hashU64(h,command->resourceHash);
  return h;
}
static bool sameCommandData(const LeafCanvasCommandData *a,const LeafCanvasCommandData *b) {
  return a->kind==b->kind && a->flags==b->flags &&
    memcmp(a->values,b->values,sizeof(a->values))==0 &&
    memcmp(a->fill,b->fill,sizeof(a->fill))==0 &&
    memcmp(a->stroke,b->stroke,sizeof(a->stroke))==0 &&
    a->strokeWidth==b->strokeWidth &&
    memcmp(a->matrix,b->matrix,sizeof(a->matrix))==0;
}

static HRESULT createTarget(LeafCanvasSurface *surface) {
  D2D1_RENDER_TARGET_PROPERTIES props={0}; props.type=surface->mode;
  D2D1_HWND_RENDER_TARGET_PROPERTIES window={0};
  window.hwnd=surface->window; window.pixelSize.width=surface->width; window.pixelSize.height=surface->height;
  HRESULT status=CALL(surface->factory,CreateHwndRenderTarget,&props,&window,&surface->target);
  if(surface->target) InterlockedIncrement(&targets);
  if(FAILED(status)) return status;
  D2D1_COLOR_F black={0,0,0,1};
  status=CALL(RT(surface->target),CreateSolidColorBrush,&black,NULL,&surface->brush);
  if(surface->brush) InterlockedIncrement(&brushes);
  return status;
}
static void dropCacheEntry(LeafCanvasSurface *surface,CachedBitmap *entry) {
  if(!surface || !entry) return;
  CachedBitmap **cell=&surface->caches;
  while(*cell && *cell!=entry) cell=&(*cell)->next;
  if(*cell==entry) *cell=entry->next;
  if(surface->fullCache==entry) surface->fullCache=NULL;
  if(surface->cacheCount>0) surface->cacheCount--;
  if(surface->cacheBytes>=entry->bytes) surface->cacheBytes-=entry->bytes;
  if(entry->bitmap) { RELEASE(entry->bitmap);entry->bitmap=NULL;InterlockedDecrement(&cacheBitmaps); }
  if(entry->target) { RELEASE(RT(entry->target));entry->target=NULL;InterlockedDecrement(&cacheTargets); }
  free(entry);
}
static void clearCaches(LeafCanvasSurface *surface) {
  if(!surface) return;
  while(surface->caches) dropCacheEntry(surface,surface->caches);
  surface->fullCache=NULL;
  surface->cacheCount=0;surface->cacheBytes=0;
}
static bool ensureCacheCapacity(LeafCanvasSurface *surface,uint32_t bytes) {
  // Never evict a live working set to make room for a new frame: when the
  // bounded cache is full, keep existing entries and fall back to direct draw.
  if(bytes>LEAF_CANVAS_CACHE_MAX_ENTRY_BYTES || bytes>LEAF_CANVAS_CACHE_MAX_BYTES) return false;
  if(surface->cacheCount>=LEAF_CANVAS_CACHE_MAX_ENTRIES) return false;
  if(surface->cacheBytes+bytes>LEAF_CANVAS_CACHE_MAX_BYTES) return false;
  return true;
}
static CachedBitmap *findCache(LeafCanvasSurface *surface,CacheKind kind,uint64_t key,
    bool normalized,uint32_t width,uint32_t height) {
  for(CachedBitmap *entry=surface->caches;entry;entry=entry->next) {
    if(entry->kind==kind && entry->key==key && entry->normalizedAlpha==normalized &&
        (kind==cacheItem || (entry->width==width && entry->height==height))) {
      entry->used=++surface->cacheClock;
      return entry;
    }
  }
  return NULL;
}
static HRESULT renderCommands(ID2D1RenderTarget *target,LeafCanvasSurface *surface,
    LeafCanvasScene *scene,int32_t start,int32_t end,const D2D1_MATRIX_3X2_F *baseTransform,
    bool skipTopMatrix,bool normalizeAlpha,bool usePreparedLayers,bool designClip,
    float designWidth,float designHeight,ID2D1SolidColorBrush *brush) {
  D2D1_MATRIX_3X2_F saved[64];
  ID2D1Layer *temporary[64];
  bool clipped[64];
  D2D1_MATRIX_3X2_F current=*baseTransform;
  int depth=0;
  CALL(target,SetTransform,&current);
  if(designClip) {
    D2D1_RECT_F box=rectangle(0,0,designWidth,designHeight);
    CALL(target,PushAxisAlignedClip,&box,D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
  }
  for(int i=start;i<end;++i) {
    const NativeCommand *command=sceneCommand(scene,i);
    LeafCanvasCommandData local=command->data;
    if(normalizeAlpha) {
      if(local.flags&1) local.fill[3]=1.0f;
      if(local.flags&2) local.stroke[3]=1.0f;
    }
    const LeafCanvasCommandData *data=&local;
    if(data->kind==5) {
      if(depth>=64) return E_FAIL;
      saved[depth]=current; temporary[depth]=NULL; clipped[depth]=false;
      D2D1_MATRIX_3X2_F localMatrix=matrixOf(data->matrix);
      if(i==start && skipTopMatrix) localMatrix=identity();
      current=multiply(&localMatrix,&current);
      CALL(target,SetTransform,&current);
      if(data->flags&4) {
        ID2D1Layer *layer=NULL;
        if(usePreparedLayers) layer=command->layer;
        if(!layer) {
          HRESULT created=CALL(target,CreateLayer,NULL,&layer);
          if(FAILED(created)) {
            for(int k=0;k<depth;++k) {
              if(clipped[k]) CALL(target,PopLayer);
              if(temporary[k]) { RELEASE(temporary[k]);InterlockedDecrement(&layers); }
            }
            if(designClip) CALL(target,PopAxisAlignedClip);
            return created;
          }
          if(layer) { InterlockedIncrement(&layers);temporary[depth]=layer; }
        }
        if(layer) {
          D2D1_LAYER_PARAMETERS layerParameters={rectangle(-FLT_MAX,-FLT_MAX,FLT_MAX,FLT_MAX),
            command->clip?GEO(command->clip):NULL,D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
            identity(),1.0f,NULL,D2D1_LAYER_OPTIONS_NONE};
          CALL(target,PushLayer,&layerParameters,layer);
          clipped[depth]=true;
        }
      }
      depth++;
      continue;
    }
    if(data->kind==6) {
      if(depth<=0) return E_FAIL;
      depth--;
      if(clipped[depth]) CALL(target,PopLayer);
      if(temporary[depth]) { RELEASE(temporary[depth]);InterlockedDecrement(&layers); }
      current=saved[depth];CALL(target,SetTransform,&current);
      continue;
    }
    for(int stroke=0;stroke<2;++stroke) {
      if(!(data->flags&(stroke?2:1)) || (stroke && data->strokeWidth==0)) continue;
      D2D1_COLOR_F color=colorOf(stroke?data->stroke:data->fill);
      CALL(brush,SetColor,&color);
      ID2D1Brush *activeBrush=BRUSH(brush);
      switch(data->kind) {
        case 0: {
          D2D1_ROUNDED_RECT box={rectangle(data->values[0],data->values[1],
            data->values[0]+data->values[2],data->values[1]+data->values[3]),
            data->values[4],data->values[4]};
          if(stroke) CALL(target,DrawRoundedRectangle,&box,activeBrush,data->strokeWidth,NULL);
          else CALL(target,FillRoundedRectangle,&box,activeBrush);
          break;
        }
        case 1: {
          D2D1_ELLIPSE circle={point(data->values[0],data->values[1]),
            data->values[2],data->values[2]};
          if(stroke) CALL(target,DrawEllipse,&circle,activeBrush,data->strokeWidth,NULL);
          else CALL(target,FillEllipse,&circle,activeBrush);
          break;
        }
        case 2:
          CALL(target,DrawLine,point(data->values[0],data->values[1]),
            point(data->values[2],data->values[3]),activeBrush,data->strokeWidth,NULL);
          break;
        case 3:
          if(stroke) CALL(target,DrawGeometry,GEO(command->path),activeBrush,data->strokeWidth,NULL);
          else CALL(target,FillGeometry,GEO(command->path),activeBrush,NULL);
          break;
        case 4:
          if(!stroke) CALL(target,DrawTextLayout,point(data->values[0],data->values[1]),
            command->text,activeBrush,D2D1_DRAW_TEXT_OPTIONS_NONE);
          break;
      }
    }
  }
  if(depth!=0) return E_FAIL;
  if(designClip) CALL(target,PopAxisAlignedClip);
  return S_OK;
}
static HRESULT createCompatibleTarget(LeafCanvasSurface *surface,uint32_t width,uint32_t height,
    ID2D1BitmapRenderTarget **output) {
  if(width==0 || height==0 || width>16384 || height>16384 || (uint64_t)width*height>32000000)
    return E_INVALIDARG;
  if((uint64_t)width*height*4u>LEAF_CANVAS_CACHE_MAX_ENTRY_BYTES) return E_OUTOFMEMORY;
  D2D1_SIZE_F size={(float)width,(float)height};
  D2D1_SIZE_U pixel={width,height};
  HRESULT status=CALL(RT(surface->target),CreateCompatibleRenderTarget,&size,&pixel,NULL,
    D2D1_COMPATIBLE_RENDER_TARGET_OPTIONS_NONE,output);
  if(FAILED(status)) return status;
  if(*output) InterlockedIncrement(&cacheTargets);
  CALL(RT(*output),SetDpi,96.0f,96.0f);
  return S_OK;
}
static HRESULT renderToEntry(LeafCanvasSurface *surface,LeafCanvasScene *scene,CacheKind kind,
    uint64_t key,bool normalizedAlpha,uint32_t width,uint32_t height,
    int32_t start,int32_t end,const D2D1_MATRIX_3X2_F *transform,bool skipTopMatrix,
    bool designClip,float designWidth,float designHeight,bool clearBackground,
    const D2D1_COLOR_F *background,const float *bounds,CachedBitmap **output) {
  *output=NULL;
  uint64_t bytes=(uint64_t)width*height*4u;
  if(bytes>UINT32_MAX || !ensureCacheCapacity(surface,(uint32_t)bytes)) return E_OUTOFMEMORY;
  ID2D1BitmapRenderTarget *renderTarget=NULL;
  HRESULT status=createCompatibleTarget(surface,width,height,&renderTarget);
  if(FAILED(status)) return status;
  ID2D1SolidColorBrush *cacheBrush=NULL;
  D2D1_COLOR_F black={0,0,0,1};
  status=CALL(RT(renderTarget),CreateSolidColorBrush,&black,NULL,&cacheBrush);
  if(cacheBrush) InterlockedIncrement(&brushes);
  if(SUCCEEDED(status)) {
    CALL(RT(renderTarget),BeginDraw);
    D2D1_COLOR_F clear=clearBackground?*background:(D2D1_COLOR_F){0,0,0,0};
    CALL(RT(renderTarget),Clear,&clear);
    status=renderCommands(RT(renderTarget),surface,scene,start,end,transform,skipTopMatrix,
      normalizedAlpha,false,designClip,designWidth,designHeight,cacheBrush);
    const HRESULT ended=CALL(RT(renderTarget),EndDraw,NULL,NULL);
    if(SUCCEEDED(status)) status=ended;
  }
  if(cacheBrush) { RELEASE(BRUSH(cacheBrush));InterlockedDecrement(&brushes); }
  if(FAILED(status)) {
    if(renderTarget) { RELEASE(RT(renderTarget));InterlockedDecrement(&cacheTargets); }
    return status;
  }
  ID2D1Bitmap *bitmap=NULL;
  status=CALL(renderTarget,GetBitmap,&bitmap);
  if(bitmap) InterlockedIncrement(&cacheBitmaps);
  if(FAILED(status) || !bitmap) {
    if(bitmap) { RELEASE(bitmap);InterlockedDecrement(&cacheBitmaps); }
    RELEASE(RT(renderTarget));InterlockedDecrement(&cacheTargets);
    return FAILED(status)?status:E_FAIL;
  }
  CachedBitmap *entry=(CachedBitmap*)calloc(1,sizeof(CachedBitmap));
  if(!entry) {
    RELEASE(bitmap);InterlockedDecrement(&cacheBitmaps);
    RELEASE(RT(renderTarget));InterlockedDecrement(&cacheTargets);
    return E_OUTOFMEMORY;
  }
  entry->kind=kind;entry->key=key;entry->normalizedAlpha=normalizedAlpha;
  entry->target=renderTarget;entry->bitmap=bitmap;
  entry->width=width;entry->height=height;entry->bytes=(uint32_t)bytes;
  entry->used=++surface->cacheClock;
  if(bounds) memcpy(entry->bounds,bounds,sizeof(entry->bounds));
  entry->next=surface->caches;surface->caches=entry;
  surface->cacheCount++;surface->cacheBytes+=entry->bytes;
  if(kind==cacheFull) surface->fullCache=entry;
  if(kind==cacheItem) { surface->lastItemCacheWidth=width;surface->lastItemCacheHeight=height; }
  surface->cacheMisses++;
  *output=entry;
  return S_OK;
}
static bool includeTransformPoint(float *minimum,float *maximum,const D2D1_MATRIX_3X2_F *matrix,
    float x,float y) {
  float tx=x*matrix->_11+y*matrix->_21+matrix->_31;
  float ty=x*matrix->_12+y*matrix->_22+matrix->_32;
  if(!isfinite(tx) || !isfinite(ty)) return false;
  if(tx<minimum[0]) minimum[0]=tx;
  if(ty<minimum[1]) minimum[1]=ty;
  if(tx>maximum[0]) maximum[0]=tx;
  if(ty>maximum[1]) maximum[1]=ty;
  return true;
}
static bool itemBounds(LeafCanvasScene *scene,const SceneItemDesc *item,float *bounds,float padDesign) {
  float minimum[2]={FLT_MAX,FLT_MAX};
  float maximum[2]={-FLT_MAX,-FLT_MAX};
  D2D1_MATRIX_3X2_F stack[64];
  D2D1_MATRIX_3X2_F current=identity();
  int depth=0;
  bool any=false;
  for(int i=item->start;i<item->end;++i) {
    const NativeCommand *command=sceneCommand(scene,i);
    const LeafCanvasCommandData *data=&command->data;
    if(data->kind==5) {
      if(depth>=64) return false;
      stack[depth++]=current;
      D2D1_MATRIX_3X2_F local=matrixOf(data->matrix);
      if(i==item->start && item->isGroup) local=identity();
      current=multiply(&local,&current);
      continue;
    }
    if(data->kind==6) {
      if(depth<=0) return false;
      current=stack[--depth];
      continue;
    }
    if(!(data->flags&1) && !((data->flags&2) && data->strokeWidth>0)) continue;
    float left=0,top=0,right=0,bottom=0;
    bool hasRect=false;
    switch(data->kind) {
      case 0: {
        float x=data->values[0],y=data->values[1],w=data->values[2],h=data->values[3];
        left=fminf(x,x+w);top=fminf(y,y+h);right=fmaxf(x,x+w);bottom=fmaxf(y,y+h);
        hasRect=true;break;
      }
      case 1: {
        float cx=data->values[0],cy=data->values[1],r=data->values[2];
        left=cx-r;top=cy-r;right=cx+r;bottom=cy+r;hasRect=true;break;
      }
      case 2: {
        left=fminf(data->values[0],data->values[2]);
        top=fminf(data->values[1],data->values[3]);
        right=fmaxf(data->values[0],data->values[2]);
        bottom=fmaxf(data->values[1],data->values[3]);
        hasRect=true;break;
      }
      case 3: {
        if(!command->path) return false;
        D2D1_RECT_F geometryBounds;
        if(FAILED(CALL(GEO(command->path),GetBounds,NULL,&geometryBounds))) return false;
        left=geometryBounds.left;top=geometryBounds.top;
        right=geometryBounds.right;bottom=geometryBounds.bottom;
        hasRect=isfinite(left)&&isfinite(top)&&isfinite(right)&&isfinite(bottom);
        break;
      }
      case 4: {
        if(!command->text) return false;
        DWRITE_TEXT_METRICS metrics;
        if(FAILED(CALL(command->text,GetMetrics,&metrics))) return false;
        if(!isfinite(metrics.width)||!isfinite(metrics.height)) return false;
        left=data->values[0]+metrics.left;
        top=data->values[1]+metrics.top;
        right=left+metrics.width;bottom=top+metrics.height;
        hasRect=isfinite(left)&&isfinite(top)&&isfinite(right)&&isfinite(bottom);
        break;
      }
      default: break;
    }
    if(!hasRect) continue;
    float pad=padDesign;
    if((data->flags&2) && data->strokeWidth>0) pad+=data->strokeWidth*0.5f;
    left-=pad;top-=pad;right+=pad;bottom+=pad;
    if(!includeTransformPoint(minimum,maximum,&current,left,top) ||
       !includeTransformPoint(minimum,maximum,&current,right,top) ||
       !includeTransformPoint(minimum,maximum,&current,left,bottom) ||
       !includeTransformPoint(minimum,maximum,&current,right,bottom)) return false;
    any=true;
  }
  if(!any) return false;
  float width=maximum[0]-minimum[0],height=maximum[1]-minimum[1];
  if(!(width>0.0f) || !(height>0.0f) || !isfinite(width) || !isfinite(height)) return false;
  bounds[0]=minimum[0];bounds[1]=minimum[1];
  bounds[2]=maximum[0];bounds[3]=maximum[1];
  return true;
}
static bool savePreviousItems(LeafCanvasSurface *surface,LeafCanvasScene *scene) {
  if(scene->itemCount<0 || scene->itemCount>LEAF_CANVAS_PREV_MAX_ITEMS || !sceneHasItems(scene)) {
    surface->prevValid=false;
    return false;
  }
  if(surface->prevCapacity<scene->itemCount) {
    SceneItemDesc *grown=(SceneItemDesc*)realloc(surface->prevItems,
      (size_t)scene->itemCount*sizeof(SceneItemDesc));
    if(!grown) { surface->prevValid=false;return false; }
    surface->prevItems=grown;surface->prevCapacity=scene->itemCount;
  }
  for(int32_t i=0;i<scene->itemCount;++i) surface->prevItems[i]=*sceneItem(scene,i);
  surface->prevCount=scene->itemCount;
  surface->prevFullHash=scene->fullHash;
  surface->prevValid=true;
  return true;
}
static bool sameCacheParams(const CacheParams *a,const CacheParams *b) {
  if(a->width!=b->width || a->height!=b->height) return false;
  if(memcmp(&a->dpi,&b->dpi,sizeof(float))!=0) return false;
  if(memcmp(a->matrix,b->matrix,sizeof(a->matrix))!=0) return false;
  if(memcmp(a->background,b->background,sizeof(a->background))!=0) return false;
  if(memcmp(&a->designWidth,&b->designWidth,sizeof(float))!=0) return false;
  if(memcmp(&a->designHeight,&b->designHeight,sizeof(float))!=0) return false;
  return true;
}
static void fillSceneItem(const LeafCanvasScene *scene,SceneItemDesc *item,
    int32_t start,int32_t end,bool isGroup) {
  item->start=start;item->end=end;item->isGroup=isGroup?1:0;
  if(isGroup) {
    const LeafCanvasCommandData *data=&sceneCommand(scene,start)->data;
    for(int k=0;k<6;++k) item->matrix[k]=data->matrix[k];
    item->transformSimple=(fabsf(item->matrix[1])<1e-6f && fabsf(item->matrix[2])<1e-6f &&
      item->matrix[0]>0.0f && item->matrix[3]>0.0f)?1:0;
  } else {
    item->matrix[0]=1.0f;item->matrix[1]=0.0f;item->matrix[2]=0.0f;
    item->matrix[3]=1.0f;item->matrix[4]=0.0f;item->matrix[5]=0.0f;
    item->transformSimple=1;
  }
  int paintUnits=0;int firstPaint=-1;bool safe=true;
  for(int32_t k=start;k<end;++k) {
    const LeafCanvasCommandData *data=&sceneCommand(scene,k)->data;
    if(data->kind==4 || ((data->flags&2)&&data->strokeWidth>0)) safe=false;
    const int paints=((data->flags&1)?1:0)+((data->flags&2)?1:0);
    if(paints>0) {
      paintUnits+=paints;
      if(firstPaint<0) firstPaint=k;
    }
  }
  uint64_t exactHash=14695981039346656037ULL;
  uint64_t bodyHash=14695981039346656037ULL;
  uint64_t noAlphaHash=14695981039346656037ULL;
  float alpha=1.0f;
  for(int32_t k=start;k<end;++k) {
    const NativeCommand *command=sceneCommand(scene,k);
    const bool skipMatrix=isGroup && k==start && command->data.kind==5;
    const uint64_t exactCommand=commandHash(command,false,false);
    const uint64_t bodyCommand=skipMatrix?commandHash(command,true,false):exactCommand;
    exactHash=hashU64(exactHash,exactCommand);
    bodyHash=hashU64(bodyHash,bodyCommand);
    if(paintUnits==1) {
      const uint64_t normalized=paintUnits==1 && k==firstPaint?
        commandHash(command,skipMatrix,true):bodyCommand;
      noAlphaHash=hashU64(noAlphaHash,normalized);
      if(k==firstPaint) {
        const LeafCanvasCommandData *data=&command->data;
        alpha=(data->flags&1)?data->fill[3]:data->stroke[3];
      }
    }
  }
  if(paintUnits!=1) noAlphaHash=0;
  item->exactHash=exactHash;item->bodyHash=bodyHash;item->noAlphaHash=noAlphaHash;
  item->cacheSafe=safe?1:0;
  item->uniformAlpha=(safe && paintUnits==1)?1:0;
  item->alpha=alpha;
}
static HRESULT buildSceneItems(LeafCanvasScene *scene) {
  int32_t itemCount=0;
  for(int32_t i=0;i<scene->count;) {
    int32_t end;
    if(scene->commands[i].data.kind==5) {
      int depth=1;int32_t j=i+1;
      while(j<scene->count) {
        int32_t kind=scene->commands[j].data.kind;
        if(kind==5) depth++;
        else if(kind==6) { depth--;if(depth==0) { j++;break; } }
        j++;
      }
      if(depth!=0) return E_INVALIDARG;
      end=j;
    } else end=i+1;
    itemCount++;i=end;
  }
  SceneItemDesc *items=NULL;
  if(itemCount>0) {
    items=(SceneItemDesc*)calloc((size_t)itemCount,sizeof(SceneItemDesc));
    if(!items) return E_OUTOFMEMORY;
  }
  int32_t index=0;
  uint64_t fullHash=0;
  for(int32_t i=0;i<scene->count;) {
    int32_t end;bool isGroup=false;
    if(scene->commands[i].data.kind==5) {
      isGroup=true;int depth=1;int32_t j=i+1;
      while(j<scene->count) {
        int32_t kind=scene->commands[j].data.kind;
        if(kind==5) depth++;
        else if(kind==6) { depth--;if(depth==0) { j++;break; } }
        j++;
      }
      end=j;
    } else end=i+1;
    int32_t itemIndex=index++;
    SceneItemDesc *item=&items[itemIndex];
    fillSceneItem(scene,item,i,end,isGroup);
    fullHash+=leaf_canvas_mix_item((uint32_t)itemIndex,item->exactHash);
    i=end;
  }
  scene->items=items;scene->itemCount=itemCount;scene->fullHash=fullHash;
  return S_OK;
}
static int32_t itemIndexForCommand(const LeafCanvasScene *root,int32_t commandIndex) {
  int32_t low=0,high=root->itemCount-1,result=-1;
  while(low<=high) {
    int32_t middle=low+((high-low)>>1);
    if(root->items[middle].start<=commandIndex) { result=middle;low=middle+1; }
    else high=middle-1;
  }
  return result;
}
static HRESULT buildDerivedSceneItems(LeafCanvasScene *scene) {
  const LeafCanvasScene *root=scene->base;
  if(!root->items) return S_OK;
  scene->itemCount=root->itemCount;
  int32_t capacity=scene->overrideCount;
  int32_t *affected=capacity?(int32_t*)malloc((size_t)capacity*sizeof(int32_t)):NULL;
  if(capacity && !affected) return E_OUTOFMEMORY;
  int32_t count=0;
  for(int32_t i=0;i<scene->overrideCount;++i) {
    int32_t item=itemIndexForCommand(root,scene->overrides[i].index);
    if(item<0) { free(affected);return E_INVALIDARG; }
    if(count==0 || affected[count-1]!=item) affected[count++]=item;
  }
  scene->fullHash=root->fullHash;
  if(count>0) {
    scene->itemOverrides=(SceneItemOverride*)calloc((size_t)count,sizeof(SceneItemOverride));
    if(!scene->itemOverrides) { free(affected);return E_OUTOFMEMORY; }
    scene->itemOverrideCount=count;
    for(int32_t i=0;i<count;++i) {
      const SceneItemDesc *bounds=&root->items[affected[i]];
      scene->itemOverrides[i].index=affected[i];
      fillSceneItem(scene,&scene->itemOverrides[i].item,bounds->start,bounds->end,bounds->isGroup!=0);
      scene->fullHash=leaf_canvas_replace_item_hash(scene->fullHash,(uint32_t)affected[i],
        bounds->exactHash,scene->itemOverrides[i].item.exactHash);
    }
  }
  free(affected);
  return S_OK;
}
int32_t leaf_canvas_new(void *window,int32_t software,LeafCanvasSurface **output) {
  if(!output) return E_POINTER;
  *output=NULL;
  if(!window || !IsWindow((HWND)window)) return E_INVALIDARG;
  LeafCanvasSurface *surface=calloc(1,sizeof(LeafCanvasSurface));
  if(!surface) return E_OUTOFMEMORY;
  InterlockedIncrement(&surfaces);
  surface->window=(HWND)window;
  const bool testHardwareAttempt=(software==-1);
  surface->cacheEnabled=(software==0 || software==2 || testHardwareAttempt);
  surface->mode=(software==0 || testHardwareAttempt)?D2D1_RENDER_TARGET_TYPE_HARDWARE:D2D1_RENDER_TARGET_TYPE_SOFTWARE;
  surface->width=surface->height=1;
  HRESULT status=D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,&factoryIid,NULL,(void**)&surface->factory);
  if(surface->factory) InterlockedIncrement(&factories);
  if(SUCCEEDED(status)) {
    status=DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED,&writeIid,(IUnknown**)&surface->write);
    if(surface->write) InterlockedIncrement(&factories);
  }
  if(SUCCEEDED(status)) {
    status=createTarget(surface);
    if(FAILED(status) && testHardwareAttempt) {
      const HRESULT hardwareStatus=status;
      if(surface->target) { RELEASE(RT(surface->target));surface->target=NULL;InterlockedDecrement(&targets); }
      if(surface->brush) { RELEASE(BRUSH(surface->brush));surface->brush=NULL;InterlockedDecrement(&brushes); }
      // Test-only classification: the same window/factory must still accept a
      // software target; formal path (software==0) keeps the original HRESULT.
      surface->mode=D2D1_RENDER_TARGET_TYPE_SOFTWARE;
      const HRESULT probeStatus=createTarget(surface);
      if(SUCCEEDED(probeStatus)) {
        leaf_canvas_release(surface);
        return LEAF_CANVAS_STATUS_HARDWARE_UNAVAILABLE;
      }
      status=hardwareStatus;
    }
  }
  if(FAILED(status)) { leaf_canvas_release(surface); return status; }
  *output=surface; return S_OK;
}
static HRESULT createRoundedGeometry(LeafCanvasScene *scene,const LeafCanvasCommandData *data,
    RoundedGeometry **output) {
  *output=NULL;
  if(data->kind!=0 || !(data->flags&8)) return S_OK;
  RoundedGeometry *resource=(RoundedGeometry*)calloc(1,sizeof(RoundedGeometry));
  if(!resource) return E_OUTOFMEMORY;
  D2D1_ROUNDED_RECT box={rectangle(data->values[0],data->values[1],
    data->values[0]+data->values[2],data->values[1]+data->values[3]),data->values[4],data->values[4]};
  ID2D1RoundedRectangleGeometry *geometry=NULL;
  HRESULT status=CALL(scene->owner->factory,CreateRoundedRectangleGeometry,&box,&geometry);
  if(FAILED(status) || !geometry) {
    if(geometry) RELEASE(geometry);
    free(resource);
    return FAILED(status)?status:E_OUTOFMEMORY;
  }
  resource->geometry=(void*)geometry;
  InterlockedIncrement(&geometries);
  resource->refs=1;
  *output=resource;
  return S_OK;
}
void leaf_canvas_scene_release(LeafCanvasScene *scene) {
  if(!scene) return;
  if(scene->refs>1) { scene->refs--;return; }
  LeafCanvasScene *base=scene->base;
  if(base) {
    for(int32_t i=0;i<scene->overrideCount;++i)
      dropRoundedGeometry(scene->overrides[i].command.rounded);
  } else {
    for(int32_t i=0;i<scene->count;++i) {
      NativeCommand *command=&scene->commands[i];
      dropRoundedGeometry(command->rounded);
      DROP(command->text,textLayouts);
      DROP(command->clip,geometries); DROP(command->layer,layers);
    }
    while(scene->paths) {
      ScenePath *entry=scene->paths;scene->paths=entry->next;
      PathKey *key=entry->key;
      if(--key->refs==0) { DROP(key->geometry,geometries);free(key); }
      free(entry);
    }
    free(scene->pathTable);
    free(scene->items);
    free(scene->commands);
  }
  free(scene->overrides);
  free(scene->itemOverrides);
  if(scene->previous) scene->previous->next=scene->next;
  else if(scene->owner) scene->owner->scenes=scene->next;
  if(scene->next) scene->next->previous=scene->previous;
  free(scene); InterlockedDecrement(&scenes);
  if(base) leaf_canvas_scene_release(base);
}
void leaf_canvas_release(LeafCanvasSurface *surface) {
  if(!surface) return;
  clearCaches(surface);
  free(surface->prevItems);surface->prevItems=NULL;surface->prevValid=false;
  while(surface->scenes) leaf_canvas_scene_release(surface->scenes);
  DROP(surface->brush,brushes); DROP(surface->target,targets);
  DROP(surface->write,factories); DROP(surface->factory,factories);
  free(surface); InterlockedDecrement(&surfaces);
}
_Static_assert(sizeof(ScenePath)+sizeof(PathKey)>=sizeof(RoundedGeometry),
  "per-command pool reserve must cover one rounded wrapper");
uint64_t leaf_canvas_scene_bytes(int32_t count) {
  if(count<0 || count>100000) return UINT64_MAX;
  // Per-command path-pool reserve also bounds an optional RoundedGeometry wrapper;
  // retained/derived helpers charge the actual wrapper pointers in roundedBytes.
  return sizeof(LeafCanvasScene)+(uint64_t)count*(sizeof(NativeCommand)+sizeof(ScenePath)+sizeof(PathKey))+
    (uint64_t)pathBuckets(count)*sizeof(ScenePath*);
}
uint64_t leaf_canvas_scene_cache_bytes(int32_t count) {
  if(count<0 || count>100000) return UINT64_MAX;
  return (uint64_t)count*sizeof(SceneItemDesc);
}
static void insertScene(LeafCanvasSurface *surface,LeafCanvasScene *scene) {
  scene->next=surface->scenes;
  if(scene->next) scene->next->previous=scene;
  surface->scenes=scene;
  InterlockedIncrement(&scenes);
}
static uint64_t sceneOwnUpperBytes(const LeafCanvasScene *scene) {
  uint64_t storage=0;
  if(scene->base) {
    storage=(uint64_t)scene->overrideCapacity*sizeof(SceneOverride)+
      (uint64_t)scene->itemOverrideCount*sizeof(SceneItemOverride);
  } else {
    storage=(uint64_t)scene->count*sizeof(NativeCommand)+scene->pathBytes;
    if(scene->pathTable) storage+=(uint64_t)scene->pathCapacity*sizeof(ScenePath*);
    if(scene->items) storage+=(uint64_t)scene->itemCount*sizeof(SceneItemDesc);
  }
  return leaf_canvas_scene_owned_sum(sizeof(LeafCanvasScene),storage,scene->roundedBytes);
}
uint64_t leaf_canvas_scene_retained_bytes(const LeafCanvasScene *scene) {
  if(!scene) return 0;
  uint64_t total=sceneOwnUpperBytes(scene);
  if(scene->base) total+=leaf_canvas_scene_retained_bytes(scene->base);
  return total;
}
uint64_t leaf_canvas_scene_derived_bytes(const LeafCanvasScene *accepted,int32_t changes) {
  if(!accepted || changes<0) return UINT64_MAX;
  uint64_t total=leaf_canvas_scene_retained_bytes(accepted);
  total+=leaf_canvas_scene_derived_extra_sum(sizeof(LeafCanvasScene),(uint64_t)changes,
    sizeof(SceneOverride),sizeof(SceneItemOverride),sizeof(RoundedGeometry));
  return total;
}
int32_t leaf_canvas_scene_new(LeafCanvasSurface *surface,int32_t count,LeafCanvasScene **output) {
  if(!surface || !output || count<0 || count>100000) return E_INVALIDARG;
  *output=NULL;
  LeafCanvasScene *scene=(LeafCanvasScene*)calloc(1,sizeof(LeafCanvasScene));
  if(!scene) return E_OUTOFMEMORY;
  if(count) {
    scene->commands=(NativeCommand*)calloc((size_t)count,sizeof(NativeCommand));
    if(!scene->commands) { free(scene); return E_OUTOFMEMORY; }
  }
  scene->count=count;scene->owner=surface;scene->refs=1;
  insertScene(surface,scene); *output=scene;
  return S_OK;
}
int32_t leaf_canvas_scene_derive(LeafCanvasSurface *surface,LeafCanvasScene *accepted,
    int32_t count,int32_t changes,LeafCanvasScene **output) {
  if(!surface || !output || !accepted || accepted->owner!=surface || !accepted->ready ||
      count!=accepted->count || count<0 || changes<0) return E_INVALIDARG;
  *output=NULL;
  LeafCanvasScene *root=sceneRoot(accepted);
  int32_t copyCount=accepted->base?accepted->overrideCount:0;
  int32_t capacity=copyCount+changes;
  if(capacity>count) capacity=count;
  LeafCanvasScene *scene=(LeafCanvasScene*)calloc(1,sizeof(LeafCanvasScene));
  if(!scene) return E_OUTOFMEMORY;
  scene->owner=surface;scene->base=root;scene->count=count;scene->refs=1;
  scene->overrideCapacity=capacity;
  if(scene->overrideCapacity>0) {
    scene->overrides=(SceneOverride*)calloc((size_t)scene->overrideCapacity,sizeof(SceneOverride));
    if(!scene->overrides) { free(scene);return E_OUTOFMEMORY; }
  }
  insertScene(surface,scene);
  root->refs++;
  int32_t kept=0;
  for(int32_t i=0;i<copyCount;++i) {
    const SceneOverride *source=&accepted->overrides[i];
    const NativeCommand *baseCommand=&root->commands[source->index];
    if(sameCommandData(&source->command.data,&baseCommand->data) &&
        source->command.resourceHash==baseCommand->resourceHash) continue;
    SceneOverride *target=&scene->overrides[kept++];
    target->index=source->index;
    target->command=source->command;
    target->command.path=baseCommand->path;
    target->command.text=baseCommand->text;
    target->command.clip=baseCommand->clip;
    target->command.layer=baseCommand->layer;
    if(target->command.rounded) {
      target->command.rounded->refs++;
      if(target->command.rounded!=baseCommand->rounded)
        scene->roundedBytes+=sizeof(RoundedGeometry);
    }
  }
  scene->overrideCount=kept;
  *output=scene;
  return S_OK;
}
int32_t leaf_canvas_scene_derive_set(LeafCanvasScene *scene,int32_t index,
    const LeafCanvasCommandData *data) {
  if(!scene || !scene->base || !data || index<0 || index>=scene->count ||
      data->kind<0 || data->kind>6 || scene->ready) return E_INVALIDARG;
  const NativeCommand *baseCommand=&scene->base->commands[index];
  if(!baseCommand->initialized || data->kind!=baseCommand->data.kind) return E_INVALIDARG;
  if(data->kind==5 && ((data->flags&4)!=(baseCommand->data.flags&4) ||
      memcmp(data->values,baseCommand->data.values,4*sizeof(float))!=0)) return E_INVALIDARG;
  int32_t low=0,high=scene->overrideCount-1;
  while(low<=high) {
    int32_t middle=low+((high-low)>>1);
    if(scene->overrides[middle].index==index) { low=middle;break; }
    if(scene->overrides[middle].index<index) low=middle+1; else high=middle-1;
  }
  bool existing=low<scene->overrideCount && scene->overrides[low].index==index;
  if(sameCommandData(data,&baseCommand->data)) {
    if(existing) {
      RoundedGeometry *removed=scene->overrides[low].command.rounded;
      if(removed && removed!=baseCommand->rounded)
        scene->roundedBytes-=sizeof(RoundedGeometry);
      dropRoundedGeometry(removed);
      if(low+1<scene->overrideCount)
        memmove(&scene->overrides[low],&scene->overrides[low+1],
          (size_t)(scene->overrideCount-low-1)*sizeof(SceneOverride));
      scene->overrideCount--;
    }
    return S_OK;
  }
  if(!existing) {
    if(scene->overrideCount>=scene->overrideCapacity) {
      int32_t next=scene->overrideCapacity?scene->overrideCapacity*2:4;
      if(next>scene->count) next=scene->count;
      if(next<=scene->overrideCount) return E_OUTOFMEMORY;
      SceneOverride *grown=(SceneOverride*)realloc(scene->overrides,(size_t)next*sizeof(SceneOverride));
      if(!grown) return E_OUTOFMEMORY;
      scene->overrides=grown;scene->overrideCapacity=next;
    }
    if(low<scene->overrideCount)
      memmove(&scene->overrides[low+1],&scene->overrides[low],(size_t)(scene->overrideCount-low)*sizeof(SceneOverride));
    memset(&scene->overrides[low],0,sizeof(SceneOverride));
    scene->overrides[low].index=index;
    scene->overrideCount++;
  }
  NativeCommand *target=&scene->overrides[low].command;
  RoundedGeometry *oldRounded=target->rounded;
  RoundedGeometry *newRounded=NULL;
  if(data->kind==0 && (data->flags&8)) {
    if(existing && oldRounded && memcmp(data->values,target->data.values,5*sizeof(float))==0) {
      newRounded=oldRounded;
    } else if(baseCommand->rounded && memcmp(data->values,baseCommand->data.values,5*sizeof(float))==0) {
      newRounded=baseCommand->rounded;newRounded->refs++;
    } else {
      HRESULT status=createRoundedGeometry(scene,data,&newRounded);
      if(FAILED(status)) return status;
    }
  }
  target->data=*data;target->initialized=true;
  target->path=baseCommand->path;target->text=baseCommand->text;
  target->clip=baseCommand->clip;target->layer=baseCommand->layer;
  target->rounded=newRounded;target->resourceHash=baseCommand->resourceHash;
  if(oldRounded && oldRounded!=baseCommand->rounded)
    scene->roundedBytes-=sizeof(RoundedGeometry);
  if(newRounded && newRounded!=baseCommand->rounded)
    scene->roundedBytes+=sizeof(RoundedGeometry);
  if(oldRounded && oldRounded!=newRounded) dropRoundedGeometry(oldRounded);
  return S_OK;
}
int32_t leaf_canvas_scene_set(LeafCanvasScene *scene,int32_t index,const LeafCanvasCommandData *data) {
  if(!scene || scene->base || !data || index<0 || index>=scene->count || data->kind<0 || data->kind>6 || scene->ready) return E_INVALIDARG;
  NativeCommand *command=&scene->commands[index];
  if(command->initialized) return E_UNEXPECTED;
  command->data=*data;command->initialized=true;
  command->resourceHash=0;
  if(data->kind==4) scene->hasText=true;
  if(data->kind==0 && (data->flags&8)) {
    HRESULT status=createRoundedGeometry(scene,data,&command->rounded);
    if(FAILED(status)) return status;
    if(command->rounded) scene->roundedBytes+=sizeof(RoundedGeometry);
  }
  if(data->kind==5 && (data->flags&4)) {
    D2D1_RECT_F box=rectangle(data->values[0],data->values[1],data->values[0]+data->values[2],data->values[1]+data->values[3]);
    HRESULT status=CALL(scene->owner->factory,CreateRectangleGeometry,&box,&command->clip);
    if(command->clip) InterlockedIncrement(&geometries);
    if(FAILED(status)) return status;
    status=CALL(RT(scene->owner->target),CreateLayer,NULL,&command->layer);
    if(command->layer) InterlockedIncrement(&layers);
    return status;
  }
  return S_OK;
}
static ScenePath **pathSlot(LeafCanvasScene *scene,const LeafCanvasPathSegment *data,
                           int32_t count,int32_t evenOdd,uint64_t hash) {
  if(!scene || !scene->pathTable) return NULL;
  const uint32_t mask=scene->pathCapacity-1;
  uint32_t slot=(uint32_t)hash&mask;
  for(int probe=0;probe<8;++probe) {
    ScenePath **cell=&scene->pathTable[slot];
    if(!*cell) return cell;
    const PathKey *key=(*cell)->key;
    if(key->hash==hash && key->count==count && key->evenOdd==evenOdd &&
        memcmp(key->segments,data,(size_t)count*sizeof(*data))==0) return cell;
    slot=(slot+1)&mask;
  }
  return NULL;
}
int32_t leaf_canvas_scene_path(LeafCanvasScene *scene,LeafCanvasScene *accepted,int32_t index,
    const LeafCanvasPathSegment *data,int32_t count,int32_t evenOdd) {
  if(!scene || scene->base || index<0 || index>=scene->count || !data || count<=0 || count>250000 || scene->ready ||
      (accepted && (accepted->owner!=scene->owner || !accepted->ready))) return E_INVALIDARG;
  NativeCommand *command=&scene->commands[index];
  if(!command->initialized || command->data.kind!=3 || command->path) return E_UNEXPECTED;
  if(!scene->pathTable) {
    scene->pathCapacity=pathBuckets(scene->count);
    scene->pathTable=calloc(scene->pathCapacity,sizeof(ScenePath*));
    if(!scene->pathTable) return E_OUTOFMEMORY;
  }
  const size_t bytes=(size_t)count*sizeof(*data);
  uint64_t hash=14695981039346656037ULL;
  const unsigned char *raw=(const unsigned char*)data;
  for(size_t i=0;i<bytes;++i) { hash^=raw[i];hash*=1099511628211ULL; }
  evenOdd=evenOdd!=0;
  hash^=(uint32_t)count;hash*=1099511628211ULL;
  hash^=evenOdd;hash*=1099511628211ULL;
  command->resourceHash=hash;
  ScenePath **cell=pathSlot(scene,data,count,evenOdd,hash);
  if(cell && *cell) {
    command->path=(*cell)->key->geometry;return S_OK;
  }
  ScenePath *entry=malloc(sizeof(*entry));
  if(!entry) return E_OUTOFMEMORY;
  ScenePath **previous=cell?pathSlot(accepted,data,count,evenOdd,hash):NULL;
  PathKey *key;
  if(previous && *previous) {
    key=(*previous)->key;
    ++key->refs;
  } else {
    key=malloc(sizeof(*key)+bytes);
    if(!key) { free(entry);return E_OUTOFMEMORY; }
    *key=(PathKey){.hash=hash,.count=count,.evenOdd=evenOdd,.refs=1};
    memcpy(key->segments,data,bytes);
  }
  entry->key=key;entry->next=scene->paths;scene->paths=entry;
  scene->pathBytes+=sizeof(ScenePath)+sizeof(PathKey)+bytes;
  if(previous && *previous) {
    command->path=key->geometry;
    if(cell) *cell=entry;
    return S_OK;
  }
  HRESULT status=CALL(scene->owner->factory,CreatePathGeometry,&key->geometry);
  command->path=key->geometry;
  if(key->geometry) InterlockedIncrement(&geometries);
  if(FAILED(status)) return status;
  ID2D1GeometrySink *sink=NULL;
  status=CALL(command->path,Open,&sink);
  if(FAILED(status)) { if(sink) RELEASE(sink); return status; }
  CALL(SINK(sink),SetFillMode,evenOdd?D2D1_FILL_MODE_ALTERNATE:D2D1_FILL_MODE_WINDING);
  bool open=false;
  for(int32_t i=0;i<count;++i) {
    const LeafCanvasPathSegment *segment=&data[i];
    switch(segment->kind) {
      case 0:
        if(open) CALL(SINK(sink),EndFigure,D2D1_FIGURE_END_OPEN);
        CALL(SINK(sink),BeginFigure,point(segment->points[0],segment->points[1]),D2D1_FIGURE_BEGIN_FILLED);
        open=true;break;
      case 1:
        if(!open) { status=E_INVALIDARG;break; }
        CALL(sink,AddLine,point(segment->points[0],segment->points[1]));break;
      case 2: {
        if(!open) { status=E_INVALIDARG;break; }
        D2D1_BEZIER_SEGMENT curve={point(segment->points[0],segment->points[1]),point(segment->points[2],segment->points[3]),point(segment->points[4],segment->points[5])};
        CALL(sink,AddBezier,&curve);break;
      }
      case 3:
        if(!open) { status=E_INVALIDARG;break; }
        CALL(SINK(sink),EndFigure,D2D1_FIGURE_END_CLOSED);open=false;break;
      default:status=E_INVALIDARG;
    }
    if(FAILED(status)) break;
  }
  if(open) CALL(SINK(sink),EndFigure,D2D1_FIGURE_END_OPEN);
  const HRESULT closed=CALL(SINK(sink),Close); RELEASE(sink);
  status=FAILED(status)?status:closed;
  if(SUCCEEDED(status) && cell) *cell=entry;
  return status;
}
int32_t leaf_canvas_scene_text(LeafCanvasScene *scene,int32_t index,const uint16_t *text,int32_t count,const uint16_t *font,float size) {
  if(!scene || scene->base || index<0 || index>=scene->count || !text || !font || count<0 || size<=0 || scene->ready) return E_INVALIDARG;
  NativeCommand *command=&scene->commands[index];
  if(!command->initialized || command->data.kind!=4 || command->text) return E_UNEXPECTED;
  uint64_t hash=14695981039346656037ULL;
  hash=hashBytes(hash,text,(size_t)count*sizeof(uint16_t));
  hash=hashU64(hash,(uint64_t)(uint32_t)count);
  for(int i=0;font[i];++i) hash=hashBytes(hash,&font[i],sizeof(uint16_t));
  hash=hashFloat(hash,size);
  command->resourceHash=hash;
  IDWriteTextFormat *format=NULL;
  HRESULT status=CALL(scene->owner->write,CreateTextFormat,(const WCHAR*)font,NULL,DWRITE_FONT_WEIGHT_NORMAL,
    DWRITE_FONT_STYLE_NORMAL,DWRITE_FONT_STRETCH_NORMAL,size,L"en-US",&format);
  if(FAILED(status)) { if(format) RELEASE(format);return status; }
  status=CALL(format,SetWordWrapping,DWRITE_WORD_WRAPPING_NO_WRAP);
  if(SUCCEEDED(status)) status=CALL(scene->owner->write,CreateTextLayout,(const WCHAR*)text,count,format,16384.f,16384.f,&command->text);
  if(command->text) InterlockedIncrement(&textLayouts);
  RELEASE(format);return status;
}
int32_t leaf_canvas_scene_ready(LeafCanvasScene *scene) {
  if(!scene || scene->ready) return E_INVALIDARG;
  if(scene->base) {
    if(!scene->base->ready) return E_INVALIDARG;
    for(int32_t i=0;i<scene->overrideCount;++i) {
      const SceneOverride *entry=&scene->overrides[i];
      if(entry->index<0 || entry->index>=scene->count || !entry->command.initialized ||
          entry->command.data.kind!=scene->base->commands[entry->index].data.kind) return E_INVALIDARG;
    }
    if(scene->owner->cacheEnabled) {
      HRESULT status=buildDerivedSceneItems(scene);
      if(FAILED(status)) return status;
    }
    if(scene->overrideCapacity>scene->overrideCount) {
      if(scene->overrideCount==0) {
        free(scene->overrides);scene->overrides=NULL;scene->overrideCapacity=0;
      } else {
        SceneOverride *shrunk=(SceneOverride*)realloc(scene->overrides,
          (size_t)scene->overrideCount*sizeof(SceneOverride));
        if(shrunk) { scene->overrides=shrunk;scene->overrideCapacity=scene->overrideCount; }
      }
    }
    scene->ready=true;return S_OK;
  }
  int depth=0;
  for(int i=0;i<scene->count;++i) {
    NativeCommand *command=&scene->commands[i];
    if(!command->initialized || (command->data.kind==3 && !command->path) || (command->data.kind==4 && !command->text)) return E_INVALIDARG;
    if(command->data.kind==5) { if(++depth>64) return E_INVALIDARG; }
    if(command->data.kind==6) { if(--depth<0) return E_INVALIDARG; }
  }
  if(depth) return E_INVALIDARG;
  if(scene->owner->cacheEnabled) {
    HRESULT status=buildSceneItems(scene);
    if(FAILED(status)) return status;
  }
  scene->ready=true;return S_OK;
}
int32_t leaf_canvas_scene_contains(LeafCanvasScene *scene,int32_t index,float x,float y,int32_t *inside) {
  if(!inside) return E_POINTER;
  *inside=0;
  if(!scene || !scene->ready || index<0 || index>=scene->count) return E_INVALIDARG;
  const NativeCommand *command=sceneCommand(scene,index);
  if(command->data.kind==4) {
    if(!command->text || !(command->data.flags&1) || command->data.fill[3]<=0) return S_OK;
    BOOL trailing=FALSE, inLayout=FALSE;
    DWRITE_HIT_TEST_METRICS metrics={0};
    HRESULT status=CALL(command->text,HitTestPoint,x-command->data.values[0],y-command->data.values[1],
      &trailing,&inLayout,&metrics);
    if(SUCCEEDED(status)) *inside=inLayout && metrics.isText && metrics.length>0;
    return status;
  }
  ID2D1Geometry *geometry=NULL;
  if(command->data.kind==3 && command->path) geometry=GEO(command->path);
  else if(command->data.kind==0 && command->rounded) geometry=GEO(command->rounded->geometry);
  else return E_INVALIDARG;
  BOOL contains=FALSE;
  HRESULT status=S_OK;
  if((command->data.flags&1) && command->data.fill[3]>0) {
    status=CALL(geometry,FillContainsPoint,point(x,y),NULL,0.25f,&contains);
    if(FAILED(status)) return status;
    if(contains) { *inside=1;return S_OK; }
  }
  if((command->data.flags&2) && command->data.stroke[3]>0 && command->data.strokeWidth>0) {
    status=CALL(geometry,StrokeContainsPoint,point(x,y),command->data.strokeWidth,NULL,NULL,0.25f,&contains);
    if(SUCCEEDED(status)) *inside=contains;
  }
  return status;
}
static void drawFullBitmap(ID2D1RenderTarget *target,CachedBitmap *entry,float dpi) {
  D2D1_RECT_F destination=rectangle(0,0,(float)entry->width*96.0f/dpi,(float)entry->height*96.0f/dpi);
  D2D1_MATRIX_3X2_F unit=identity();
  CALL(target,SetTransform,&unit);
  CALL(target,DrawBitmap,entry->bitmap,&destination,1.0f,
    D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR,NULL);
}
static bool prepareItemCache(LeafCanvasSurface *surface,LeafCanvasScene *scene,const SceneItemDesc *item,
    bool normalized,const D2D1_MATRIX_3X2_F *canvasMatrix,float dpi) {
  if(!item->cacheSafe) return false;
  uint64_t key=normalized?item->noAlphaHash:item->bodyHash;
  if(findCache(surface,cacheItem,key,normalized,0,0)) return true;
  float scale=fmaxf(fabsf(canvasMatrix->_11),fabsf(canvasMatrix->_22))*dpi/96.0f;
  if(!(scale>0.0f) || !isfinite(scale)) return false;
  float bounds[4];
  if(!itemBounds(scene,item,bounds,1.5f/scale)) return false;
  float widthD=bounds[2]-bounds[0],heightD=bounds[3]-bounds[1];
  double pixelWidthD=ceil((double)widthD*(double)scale);
  double pixelHeightD=ceil((double)heightD*(double)scale);
  if(!(pixelWidthD>=1.0) || !(pixelHeightD>=1.0) ||
      pixelWidthD>16384.0 || pixelHeightD>16384.0 ||
      pixelWidthD*(double)pixelHeightD>32000000.0) return false;
  uint32_t pixelWidth=(uint32_t)pixelWidthD,pixelHeight=(uint32_t)pixelHeightD;
  if((uint64_t)pixelWidth*pixelHeight*4u>LEAF_CANVAS_CACHE_MAX_ENTRY_BYTES) return false;
  // Expand the destination bounds to the exact bitmap pixel extent so ceil()
  // never compresses/resamples every cached pixel back into the old bounds.
  float alignedBounds[4]={bounds[0],bounds[1],
    bounds[0]+(float)pixelWidth/scale,bounds[1]+(float)pixelHeight/scale};
  D2D1_MATRIX_3X2_F translate={1,0,0,1,-bounds[0],-bounds[1]};
  D2D1_MATRIX_3X2_F scaleMatrix={scale,0,0,scale,0,0};
  D2D1_MATRIX_3X2_F transform=multiply(&translate,&scaleMatrix);
  CachedBitmap *entry=NULL;
  HRESULT status=renderToEntry(surface,scene,cacheItem,key,normalized,pixelWidth,pixelHeight,
    item->start,item->end,&transform,item->isGroup!=0,false,0,0,false,NULL,alignedBounds,&entry);
  return SUCCEEDED(status) && entry!=NULL;
}
static uint64_t runKey(const LeafCanvasScene *scene,int32_t first,int32_t last) {
  uint64_t key=14695981039346656037ULL;
  for(int32_t i=first;i<=last;++i) key=hashU64(key,sceneItem(scene,i)->exactHash);
  return key;
}
static const LeafCanvasScene *sceneRootConst(const LeafCanvasScene *scene) {
  return scene->base?scene->base:scene;
}
static bool sceneHasAnyText(const LeafCanvasScene *scene) {
  return sceneRootConst(scene)->hasText;
}
static bool rangeHasText(const LeafCanvasScene *scene,int32_t start,int32_t end) {
  if(!sceneHasAnyText(scene)) return false;
  for(int32_t i=start;i<end;++i)
    if(sceneCommand(scene,i)->data.kind==4) return true;
  return false;
}
static bool prepareRunCache(LeafCanvasSurface *surface,LeafCanvasScene *scene,int32_t first,int32_t last,
    uint64_t key,const D2D1_MATRIX_3X2_F *pixelMatrix,uint32_t width,uint32_t height) {
  // Transparent interval targets cannot preserve DirectWrite ClearType; keep
  // content containing text on the direct path.
  if(rangeHasText(scene,sceneItem(scene,first)->start,sceneItem(scene,last)->end)) return false;
  if(findCache(surface,cacheRun,key,false,width,height)) return true;
  CachedBitmap *entry=NULL;
  // Run bitmaps stay transparent/unclipped; the single design clip is applied
  // once by renderContent when compositing all runs and items.
  HRESULT status=renderToEntry(surface,scene,cacheRun,key,false,width,height,
    sceneItem(scene,first)->start,sceneItem(scene,last)->end,pixelMatrix,false,false,0,0,
    false,NULL,NULL,&entry);
  return SUCCEEDED(status) && entry!=NULL;
}
static HRESULT renderContent(LeafCanvasSurface *surface,LeafCanvasScene *scene,ID2D1RenderTarget *target,
    ID2D1SolidColorBrush *brush,uint32_t width,uint32_t height,float dpi,
    const D2D1_MATRIX_3X2_F *matrix,const D2D1_COLOR_F *background,float designWidth,float designHeight,
    CachedBitmap *fullEntry) {
  D2D1_MATRIX_3X2_F unit=identity();
  const bool designClip=designWidth>0 && designHeight>0;
  D2D1_MATRIX_3X2_F matrixValue=*matrix;
  if(fullEntry) {
    drawFullBitmap(target,fullEntry,dpi);
    return S_OK;
  }
  if(surface->cacheEnabled && surface->prevValid && surface->prevCount==scene->itemCount &&
      sceneHasItems(scene) && scene->itemCount>0 &&
      scene->itemCount<=LEAF_CANVAS_PREV_MAX_ITEMS) {
    int32_t changedCount=0;
    int32_t runCount=0;
    bool inRun=false;
    for(int32_t i=0;i<scene->itemCount;++i) {
      bool same=surface->prevItems[i].exactHash==sceneItem(scene,i)->exactHash;
      if(!same) changedCount++;
      else if(!inRun) { runCount++;inRun=true; }
      if(!same) inRun=false;
    }
    if(changedCount>0 && changedCount<=LEAF_CANVAS_COMPOSITE_MAX_ITEMS &&
        runCount<=LEAF_CANVAS_STATIC_MAX_RUNS) {
      bool anyCache=false;
      D2D1_MATRIX_3X2_F pixelScale={dpi/96.0f,0,0,dpi/96.0f,0,0};
      D2D1_MATRIX_3X2_F pixelMatrix=multiply(matrix,&pixelScale);
      int32_t i=0;
      while(i<scene->itemCount) {
        bool same=surface->prevItems[i].exactHash==sceneItem(scene,i)->exactHash;
        if(same) {
          int32_t runEnd=i;
          while(runEnd+1<scene->itemCount &&
              surface->prevItems[runEnd+1].exactHash==sceneItem(scene,runEnd+1)->exactHash) runEnd++;
          uint64_t key=runKey(scene,i,runEnd);
          if(prepareRunCache(surface,scene,i,runEnd,key,&pixelMatrix,width,height)) anyCache=true;
          i=runEnd+1;
        } else {
          const SceneItemDesc *current=sceneItem(scene,i);
          const SceneItemDesc *previous=&surface->prevItems[i];
          bool normalized=false;
          bool eligible=false;
          if(current->cacheSafe && current->isGroup && current->transformSimple &&
              previous->bodyHash==current->bodyHash) {
            eligible=true;normalized=false;
          } else if(current->cacheSafe && current->uniformAlpha &&
              previous->noAlphaHash==current->noAlphaHash &&
              (!current->isGroup || current->transformSimple)) {
            eligible=true;normalized=true;
          }
          if(eligible && prepareItemCache(surface,scene,current,normalized,matrix,dpi)) anyCache=true;
          i++;
        }
      }
      if(anyCache) {
        if(designClip) {
          CALL(target,SetTransform,&matrixValue);
          D2D1_RECT_F clip=rectangle(0,0,designWidth,designHeight);
          CALL(target,PushAxisAlignedClip,&clip,D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        }
        i=0;
        while(i<scene->itemCount) {
          bool same=surface->prevItems[i].exactHash==sceneItem(scene,i)->exactHash;
          if(same) {
            int32_t runEnd=i;
            while(runEnd+1<scene->itemCount &&
                surface->prevItems[runEnd+1].exactHash==sceneItem(scene,runEnd+1)->exactHash) runEnd++;
            uint64_t key=runKey(scene,i,runEnd);
            CachedBitmap *entry=findCache(surface,cacheRun,key,false,width,height);
            if(entry) {
              surface->cacheHits++;
              drawFullBitmap(target,entry,dpi);
            } else {
              HRESULT status=renderCommands(target,surface,scene,
                sceneItem(scene,i)->start,sceneItem(scene,runEnd)->end,&matrixValue,false,false,true,false,
                designWidth,designHeight,brush);
              surface->directDraws++;
              if(FAILED(status)) { if(designClip) CALL(target,PopAxisAlignedClip);return status; }
            }
            i=runEnd+1;
          } else {
            const SceneItemDesc *current=sceneItem(scene,i);
            const SceneItemDesc *previous=&surface->prevItems[i];
            CachedBitmap *entry=NULL;
            bool normalized=false;
            if(current->cacheSafe && current->isGroup && current->transformSimple &&
                previous->bodyHash==current->bodyHash) {
              entry=findCache(surface,cacheItem,current->bodyHash,false,0,0);
            } else if(current->cacheSafe && current->uniformAlpha &&
                previous->noAlphaHash==current->noAlphaHash &&
                (!current->isGroup || current->transformSimple)) {
              normalized=true;
              entry=findCache(surface,cacheItem,current->noAlphaHash,true,0,0);
            }
            if(entry) {
              surface->cacheHits++;
              surface->compositeDraws++;
              D2D1_MATRIX_3X2_F itemMatrix=identity();
              if(current->isGroup) itemMatrix=matrixOf(current->matrix);
              D2D1_MATRIX_3X2_F drawMatrix=multiply(&itemMatrix,&matrixValue);
              CALL(target,SetTransform,&drawMatrix);
              D2D1_RECT_F destination=rectangle(entry->bounds[0],entry->bounds[1],
                entry->bounds[2],entry->bounds[3]);
              float opacity=normalized?current->alpha:1.0f;
              if(opacity<0.0f) opacity=0.0f;
              if(opacity>1.0f) opacity=1.0f;
              CALL(target,DrawBitmap,entry->bitmap,&destination,opacity,
                D2D1_BITMAP_INTERPOLATION_MODE_LINEAR,NULL);
            } else {
              HRESULT status=renderCommands(target,surface,scene,current->start,current->end,
                &matrixValue,false,false,true,false,designWidth,designHeight,brush);
              surface->directDraws++;
              if(FAILED(status)) { if(designClip) CALL(target,PopAxisAlignedClip);return status; }
            }
            i++;
          }
        }
        if(designClip) CALL(target,PopAxisAlignedClip);
        CALL(target,SetTransform,&unit);
        return S_OK;
      }
    }
  }
  surface->directDraws++;
  HRESULT status=renderCommands(target,surface,scene,0,scene->count,&matrixValue,false,false,true,
    designClip,designWidth,designHeight,brush);
  CALL(target,SetTransform,&unit);
  return status;
}
int32_t leaf_canvas_draw(LeafCanvasSurface *surface,LeafCanvasScene *scene,int32_t width,int32_t height,float dpi,
    const float *matrix,const float *background,float designWidth,float designHeight) {
  if(!surface || !scene || scene->owner!=surface || !scene->ready || !surface->target || !surface->brush ||
      width<=0 || height<=0 || width>16384 || height>16384 || (int64_t)width*height>32000000 || dpi<=0 || !matrix || !background) return E_INVALIDARG;
#ifdef LEAF_CANVAS_CYCLE_PROBE
  ULONG64 cpuBegin=0,cpuRecorded=0,cpuEnd=0;
  const BOOL beginOk=QueryThreadCycleTime(GetCurrentThread(),&cpuBegin);
#endif
  if(width!=surface->width || height!=surface->height) {
    D2D1_SIZE_U size={width,height};
    const HRESULT resized=CALL(surface->target,Resize,&size);
    if(FAILED(resized)) return resized;
    surface->width=width;surface->height=height;
  }
  D2D1_MATRIX_3X2_F matrixValue=matrixOf(matrix);
  D2D1_COLOR_F clear=colorOf(background);
  CacheParams params;
  params.width=width;params.height=height;params.dpi=dpi;
  memcpy(params.matrix,matrix,sizeof(params.matrix));
  memcpy(params.background,background,sizeof(params.background));
  params.designWidth=designWidth;params.designHeight=designHeight;
  if(!surface->cacheParamsValid || !sameCacheParams(&surface->cacheParams,&params)) {
    clearCaches(surface);
    surface->cacheParams=params;surface->cacheParamsValid=true;
  }
  if(surface->fullCache && surface->fullCache->key!=scene->fullHash) {
    dropCacheEntry(surface,surface->fullCache);
  }
  ID2D1RenderTarget *target=RT(surface->target);
  CALL(target,SetDpi,dpi,dpi);
  CachedBitmap *fullEntry=NULL;
  const bool sceneHasText=sceneHasAnyText(scene);
  if(surface->cacheEnabled && !sceneHasText && sceneHasItems(scene) && scene->itemCount>0) {
    CachedBitmap *full=findCache(surface,cacheFull,scene->fullHash,false,width,height);
    if(full) {
      surface->cacheHits++;
      fullEntry=full;
    } else if(surface->prevValid && surface->prevCount==scene->itemCount &&
        surface->prevFullHash==scene->fullHash && clear.a>=0.999f) {
      D2D1_MATRIX_3X2_F pixelScale={dpi/96.0f,0,0,dpi/96.0f,0,0};
      D2D1_MATRIX_3X2_F pixelMatrix=multiply(&matrixValue,&pixelScale);
      const bool designClip=designWidth>0 && designHeight>0;
      CachedBitmap *entry=NULL;
      HRESULT built=renderToEntry(surface,scene,cacheFull,scene->fullHash,false,width,height,
        0,scene->count,&pixelMatrix,false,designClip,designWidth,designHeight,true,&clear,NULL,&entry);
      if(SUCCEEDED(built) && entry) {
        surface->cacheHits++;
        fullEntry=entry;
      }
    }
  }
  CALL(target,BeginDraw);
  D2D1_MATRIX_3X2_F unit=identity();
  CALL(target,SetTransform,&unit);
  CALL(target,Clear,&clear);
HRESULT contentStatus=renderContent(surface,scene,target,surface->brush,
    (uint32_t)width,(uint32_t)height,dpi,&matrixValue,&clear,designWidth,designHeight,fullEntry);
#ifdef LEAF_CANVAS_CYCLE_PROBE
  const BOOL recordOk=QueryThreadCycleTime(GetCurrentThread(),&cpuRecorded);
#endif
  const HRESULT endStatus=CALL(target,EndDraw,NULL,NULL);
  const HRESULT status=FAILED(contentStatus)?contentStatus:endStatus;
#ifdef LEAF_CANVAS_CYCLE_PROBE
  const BOOL endOk=QueryThreadCycleTime(GetCurrentThread(),&cpuEnd);
  if(beginOk && recordOk && endOk && cpuBegin<=cpuRecorded && cpuRecorded<=cpuEnd) {
    surface->recordCycles+=cpuRecorded-cpuBegin;surface->endDrawCycles+=cpuEnd-cpuRecorded;
  } else if(SUCCEEDED(status)) return E_FAIL;
#endif
  if(FAILED(status)) {
    clearCaches(surface);
    surface->prevValid=false;
    return status;
  }
  if(surface->cacheEnabled) savePreviousItems(surface,scene);
  return status;
}
#ifdef LEAF_CANVAS_CYCLE_PROBE
int32_t leaf_canvas_draw_cycle_counts(LeafCanvasSurface *surface,uint64_t *record,uint64_t *endDraw) {
  if(!surface || !record || !endDraw) return E_POINTER;
  *record=surface->recordCycles;*endDraw=surface->endDrawCycles;return S_OK;
}
#endif
int32_t leaf_canvas_cache_stats(LeafCanvasSurface *surface,uint64_t *hits,uint64_t *misses,
    uint64_t *composites,uint64_t *directs,uint32_t *itemWidth,uint32_t *itemHeight) {
  if(!surface || !hits || !misses || !composites || !directs || !itemWidth || !itemHeight) return E_POINTER;
  *hits=surface->cacheHits;*misses=surface->cacheMisses;
  *composites=surface->compositeDraws;*directs=surface->directDraws;
  *itemWidth=surface->lastItemCacheWidth;*itemHeight=surface->lastItemCacheHeight;
  return S_OK;
}
int32_t leaf_canvas_rebuild(LeafCanvasSurface *surface) {
  if(!surface || !IsWindow(surface->window)) return E_INVALIDARG;
  clearCaches(surface);
  surface->cacheParamsValid=false;
  surface->prevValid=false;
  for(LeafCanvasScene *scene=surface->scenes;scene;scene=scene->next) {
    if(scene->base) continue;
    for(int i=0;i<scene->count;++i) {
      NativeCommand *command=&scene->commands[i];
      DROP(command->layer,layers);
    }
  }
  DROP(surface->brush,brushes);DROP(surface->target,targets);
  HRESULT status=createTarget(surface);
  if(FAILED(status)) return status;
  for(LeafCanvasScene *scene=surface->scenes;scene;scene=scene->next) {
    if(scene->base) continue;
    for(int i=0;i<scene->count;++i) {
      NativeCommand *command=&scene->commands[i];
      if(command->clip) {
        status=CALL(RT(surface->target),CreateLayer,NULL,&command->layer);
        if(command->layer) InterlockedIncrement(&layers);
        if(FAILED(status)) return status;
      }
    }
  }
  for(LeafCanvasScene *scene=surface->scenes;scene;scene=scene->next) {
    if(!scene->base) continue;
    for(int32_t i=0;i<scene->overrideCount;++i) {
      SceneOverride *entry=&scene->overrides[i];
      const NativeCommand *baseCommand=&scene->base->commands[entry->index];
      entry->command.path=baseCommand->path;
      entry->command.text=baseCommand->text;
      entry->command.clip=baseCommand->clip;
      entry->command.layer=baseCommand->layer;
    }
  }
  return S_OK;
}
void leaf_canvas_validate_paint(LeafCanvasSurface *surface) {
  if(!surface || !IsWindow(surface->window)) return;
  PAINTSTRUCT paint;BeginPaint(surface->window,&paint);EndPaint(surface->window,&paint);
}
void leaf_canvas_counts(LeafCanvasCounts *output) {
  if(!output) return;
  output->surfaces=surfaces;output->scenes=scenes;output->geometries=geometries;output->textLayouts=textLayouts;
  output->layers=layers;output->brushes=brushes;output->targets=targets;output->factories=factories;
  output->cacheTargets=cacheTargets;output->cacheBitmaps=cacheBitmaps;
}
