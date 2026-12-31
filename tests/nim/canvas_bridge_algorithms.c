#include "../../src/leaf/backends/win32/canvas_bridge.h"

uint64_t leaf_test_rounded_wrapper_bytes(void) {
  return leaf_canvas_rounded_wrapper_bytes();
}
uint64_t leaf_test_mix_item(uint32_t index,uint64_t hash) {
  return leaf_canvas_mix_item(index,hash);
}
uint64_t leaf_test_full_hash(const uint64_t *hashes,int32_t count) {
  uint64_t full=0;
  for(int32_t i=0;i<count;++i) full+=leaf_canvas_mix_item((uint32_t)i,hashes[i]);
  return full;
}
uint64_t leaf_test_replace_at(uint64_t full,const uint64_t *hashes,int32_t count,
    int32_t index,uint64_t newHash) {
  if(index<0 || index>=count) return full;
  return leaf_canvas_replace_item_hash(full,(uint32_t)index,hashes[index],newHash);
}
uint64_t leaf_test_owned_sum(uint64_t header,uint64_t storage,uint64_t wrappers) {
  return leaf_canvas_scene_owned_sum(header,storage,wrappers);
}
uint64_t leaf_test_derived_extra(uint64_t shell,uint64_t changes,uint64_t overrides,
    uint64_t items,uint64_t wrapper) {
  return leaf_canvas_scene_derived_extra_sum(shell,changes,overrides,items,wrapper);
}

uint64_t leaf_test_full_preflight_bytes(uint64_t frameBytes,uint64_t sceneBytes,
    uint64_t pathSegmentCount,uint64_t nativeSegmentBytes,uint64_t cacheBytes,
    int32_t cacheEnabled) {
  return leaf_canvas_full_preflight_bytes(frameBytes,sceneBytes,pathSegmentCount,
    nativeSegmentBytes,cacheBytes,cacheEnabled);
}
int32_t leaf_test_preflight_fits(uint64_t required,uint64_t remaining) {
  return leaf_canvas_preflight_fits(required,remaining);
}
int32_t leaf_test_derived_preflight_fits(uint64_t frameBytes,uint64_t derivedBytes,
    uint64_t remaining) {
  return leaf_canvas_derived_preflight_fits(frameBytes,derivedBytes,remaining);
}
