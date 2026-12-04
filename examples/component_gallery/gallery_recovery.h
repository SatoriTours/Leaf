#ifndef LEAF_GALLERY_RECOVERY_H
#define LEAF_GALLERY_RECOVERY_H
#include <stdint.h>
typedef struct LeafGalleryRecovery LeafGalleryRecovery;
typedef struct { uint64_t surface, epoch; } LeafRecoveryAuthorization;
LeafGalleryRecovery *leaf_gallery_recovery_new(void);
int leaf_gallery_recovery_open(LeafGalleryRecovery *, const uint16_t *, int);
int leaf_gallery_recovery_present(LeafGalleryRecovery *, LeafRecoveryAuthorization,
    const uint16_t *, const uint16_t *);
int leaf_gallery_recovery_wait(LeafGalleryRecovery *, LeafRecoveryAuthorization *);
int leaf_gallery_recovery_close(LeafGalleryRecovery *);
void leaf_gallery_recovery_free(LeafGalleryRecovery *);
#ifdef LEAF_GALLERY_RECOVERY_PROBES
#include <windows.h>
typedef int (__cdecl *LeafRecoveryProbe)(void *data, HWND window, HWND button, int stage);
void leaf_gallery_recovery_probe(LeafGalleryRecovery *, LeafRecoveryProbe, void *);
int leaf_gallery_recovery_fresh(uint32_t, uint32_t);
#endif
#endif
