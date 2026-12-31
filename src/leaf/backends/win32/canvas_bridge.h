#ifndef LEAF_CANVAS_BRIDGE_H
#define LEAF_CANVAS_BRIDGE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct LeafCanvasSurface LeafCanvasSurface;
typedef struct LeafCanvasScene LeafCanvasScene;
typedef struct LeafCanvasCommandData {
  int32_t kind, flags;
  float values[8], fill[4], stroke[4], strokeWidth, matrix[6];
} LeafCanvasCommandData;
typedef struct LeafCanvasPathSegment { int32_t kind; float points[6]; } LeafCanvasPathSegment;
typedef struct LeafCanvasRoundedGeometryResource { void *geometry; uint32_t refs; } LeafCanvasRoundedGeometryResource;
static inline uint64_t leaf_canvas_rounded_wrapper_bytes(void) {
  return (uint64_t)sizeof(LeafCanvasRoundedGeometryResource);
}
static inline uint64_t leaf_canvas_mix_item(uint32_t index,uint64_t exactHash) {
  uint64_t hash=14695981039346656037ULL;
  hash^=(uint64_t)index;hash*=1099511628211ULL;
  hash^=exactHash;hash*=1099511628211ULL;
  hash^=hash>>33;hash*=0xff51afd7ed558ccdULL;
  hash^=hash>>33;
  return hash;
}
static inline uint64_t leaf_canvas_replace_item_hash(uint64_t fullHash,uint32_t index,
    uint64_t oldHash,uint64_t newHash) {
  return fullHash-leaf_canvas_mix_item(index,oldHash)+leaf_canvas_mix_item(index,newHash);
}
static inline uint64_t leaf_canvas_scene_owned_sum(uint64_t header,uint64_t storage,
    uint64_t roundedWrappers) {
  return header+storage+roundedWrappers;
}
static inline uint64_t leaf_canvas_scene_derived_extra_sum(uint64_t shell,uint64_t changes,
    uint64_t overrideBytes,uint64_t itemOverrideBytes,uint64_t wrapperBytes) {
  return shell+changes*(overrideBytes+itemOverrideBytes+wrapperBytes);
}
static inline uint64_t leaf_canvas_full_preflight_bytes(uint64_t frameBytes,
    uint64_t sceneBytes,uint64_t pathSegmentCount,uint64_t nativeSegmentBytes,
    uint64_t cacheBytes,int32_t cacheEnabled) {
  uint64_t total=frameBytes;
  if(sceneBytes>UINT64_MAX-total) return UINT64_MAX;
  total+=sceneBytes;
  if(pathSegmentCount!=0 && nativeSegmentBytes>UINT64_MAX/pathSegmentCount) return UINT64_MAX;
  uint64_t pathBytes=pathSegmentCount*nativeSegmentBytes;
  if(pathBytes>UINT64_MAX-total) return UINT64_MAX;
  total+=pathBytes;
  if(cacheEnabled) {
    if(cacheBytes>UINT64_MAX-total) return UINT64_MAX;
    total+=cacheBytes;
  }
  return total;
}
static inline int32_t leaf_canvas_preflight_fits(uint64_t required,uint64_t remaining) {
  return required<=remaining?1:0;
}
static inline int32_t leaf_canvas_derived_preflight_fits(uint64_t frameBytes,
    uint64_t derivedBytes,uint64_t remaining) {
  if(derivedBytes==UINT64_MAX || frameBytes>UINT64_MAX-derivedBytes) return 0;
  return frameBytes+derivedBytes<=remaining?1:0;
}
typedef struct LeafCanvasCounts {
  int32_t surfaces, scenes, geometries, textLayouts, layers, brushes, targets, factories;
  int32_t cacheTargets, cacheBitmaps;
} LeafCanvasCounts;
int32_t leaf_canvas_new(void *window, int32_t software, LeafCanvasSurface **output);
void leaf_canvas_release(LeafCanvasSurface *surface);
uint64_t leaf_canvas_scene_bytes(int32_t commands);
uint64_t leaf_canvas_scene_retained_bytes(const LeafCanvasScene *scene);
uint64_t leaf_canvas_scene_derived_bytes(const LeafCanvasScene *accepted, int32_t changes);
int32_t leaf_canvas_scene_new(LeafCanvasSurface *surface, int32_t commands, LeafCanvasScene **output);
int32_t leaf_canvas_scene_derive(LeafCanvasSurface *surface, LeafCanvasScene *accepted,
  int32_t commands, int32_t changes, LeafCanvasScene **output);
int32_t leaf_canvas_scene_derive_set(LeafCanvasScene *scene, int32_t index,
  const LeafCanvasCommandData *data);
void leaf_canvas_scene_release(LeafCanvasScene *scene);
int32_t leaf_canvas_scene_set(LeafCanvasScene *scene, int32_t index, const LeafCanvasCommandData *data);
int32_t leaf_canvas_scene_path(LeafCanvasScene *scene, LeafCanvasScene *accepted, int32_t index, const LeafCanvasPathSegment *segments, int32_t count, int32_t evenOdd);
int32_t leaf_canvas_scene_text(LeafCanvasScene *scene, int32_t index, const uint16_t *text, int32_t count, const uint16_t *font, float size);
int32_t leaf_canvas_scene_ready(LeafCanvasScene *scene);
int32_t leaf_canvas_scene_contains(LeafCanvasScene *scene, int32_t index, float x, float y, int32_t *inside);
int32_t leaf_canvas_draw(LeafCanvasSurface *surface, LeafCanvasScene *scene, int32_t width, int32_t height, float dpi,
  const float *matrix, const float *background, float designWidth, float designHeight);
int32_t leaf_canvas_rebuild(LeafCanvasSurface *surface);
void leaf_canvas_validate_paint(LeafCanvasSurface *surface);
void leaf_canvas_counts(LeafCanvasCounts *output);
int32_t leaf_canvas_cache_stats(LeafCanvasSurface *surface,uint64_t *hits,uint64_t *misses,
  uint64_t *composites,uint64_t *directs,uint32_t *itemWidth,uint32_t *itemHeight);
#define LEAF_CANVAS_STATUS_HARDWARE_UNAVAILABLE ((int32_t)0x8899F001)
uint64_t leaf_canvas_scene_cache_bytes(int32_t commands);
#ifdef LEAF_CANVAS_CYCLE_PROBE
int32_t leaf_canvas_draw_cycle_counts(LeafCanvasSurface *surface, uint64_t *record, uint64_t *endDraw);
#endif
#ifdef __cplusplus
}
#endif
#endif
