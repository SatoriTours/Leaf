#ifndef LEAF_ANDROID_H
#define LEAF_ANDROID_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Internal synchronous Views ABI: version 1 basic controls, version 2 adds
 * controlled input/reset, version 3 adds remaining basic controls/checked facts,
 * version 4 adds typed virtual lists and scroll facts,
 * version 5 adds typed navigation and begin/cancel/confirm back facts,
 * version 6 adds the multiline input creation mode; version 7 adds bounded
 * explicit font_size in DIP for ordinary text, button and input; version 8
 * adds exact weight for the same widgets on API 28+. ABI9 adds typed P1
 * roles, vectors, bounded images and field links to LAV7; ABI10 (LAVA)
 * includes those same records with the LAV8 font-weight field.
 * ABI15/16 add bounded action metadata; ABI17/18 add negotiated LAVJ visual
 * increments for spinner/skeleton updates on the API26-27/API28+ branches.
 * New JNI prefers optional MAX_VISUAL_ABI (17/18) and falls back to
 * MAX_ACTION_ABI (15/16) for old host classes; baseline JNI reads only
 * MAX_ACTION_ABI, so API26-27 never negotiates the API28+ weight branch.
 * Borrowed payloads expire when
 * command returns. All calls require the Nim initialization UI thread.
 * command tags: 1 measure, 2 stage, 3 apply, 4 discard, 5 replay, 6 rebind,
 * 7 dispose, 8 editor effects, 9 resume editor facts, 10 pause editor facts,
 * 11 query current UTF16 selection (two doubles; no business callback),
 * 12 replay accepted geometry using the existing Views (no creates/writes).
 * LAV1 (basic) / LAV2 (input) / LAV3 (checked/progress) / LAV4 (lists) / LAV5 (navigation) / LAV6 (multiline) / LAV7 (font size) / LAV8 (weight) are payloads
 * documented by wire.nim and LeafView.kt; the callback structure is unchanged.
 * A command must report Java exceptions as failure, clearing them temporarily
 * to permit accepted replay; the enclosing JNI call restores the primary one. */
typedef int32_t (*LeafAndroidCommand)(void *,uint32_t,const uint8_t *,size_t,
                                    double,double,double *);
typedef struct LeafAndroidCallbacks {
    uint32_t abi_version, struct_size;
    void *context;
    LeafAndroidCommand command;
} LeafAndroidCallbacks;
/* output slots must be zero. create failure may return a nonzero cleanup owner;
 * preserve it and call close explicitly. Never serialize these process IDs.
 * create owns no View; attach transfers the platform's new view context to
 * either a Session or a retained cleanup owner, including a failed attempt. */
int32_t leaf_android_create(const LeafAndroidCallbacks *,uint64_t *owner);
/* Optional host-resource ABI v1, independent of the Views payload version.
 * Paths are borrowed strict UTF-8, copied by create; directory roots must exist.
 * read_asset is synchronous on the owning thread: first (NULL,0) queries length,
 * then a caller-owned buffer receives exactly that many binary bytes. Set the
 * zero length slot on success; never retain path/output pointers. No exception
 * crosses C. The context remains alive until successful close, including a
 * nonzero cleanup owner returned by failed creation. */
typedef int32_t (*LeafAndroidReadAsset)(void *,const uint8_t *,size_t,
                                      uint8_t *,size_t,size_t *);
typedef struct LeafAndroidResources {
    uint32_t abi_version, struct_size;
    void *context;
    LeafAndroidReadAsset read_asset;
    const uint8_t *data_directory;
    size_t data_length;
    const uint8_t *cache_directory;
    size_t cache_length;
} LeafAndroidResources;
int32_t leaf_android_create_with_resources(const LeafAndroidCallbacks *,
                                          const LeafAndroidResources *,uint64_t *owner);

int32_t leaf_android_attach(uint64_t,double,double,double,uint64_t *mount);
/* Resize an existing foreground mount in DIP; preserves event/editor bindings.
 * Requires the ABI4+ geometry callback. Older hosts need not call it. */
int32_t leaf_android_resize(uint64_t owner,uint64_t mount,double width,double height);
/* Detailed resize: 0 committed, 7 previous geometry intact (no self-retry),
 * any other status cannot be used to continue this request. Legacy ABI above
 * still maps 7 to its original failure status 6. */
#define LEAF_ANDROID_RESIZE_RESTORED 7
int32_t leaf_android_resize_result(uint64_t owner,uint64_t mount,double width,double height);
/* phases 1 resume, 2 pause, 3 turn, 4 detach; rejected/stale = 5, failure = 6 */
int32_t leaf_android_phase(uint64_t,uint64_t,uint32_t);
/* Read-only scheduler hint for a resumed foreground mount: 1 while pending
 * tasks, animations, queued events/row viewports or unprojected list/protection
 * delivery still need another ordinary turn; 0 for idle, paused, stale or
 * unknown owners. Never pumps, commits or creates work. */
int32_t leaf_android_pending(uint64_t owner,uint64_t mount);
int32_t leaf_android_event(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                          uint64_t,uint64_t,uint64_t,uint32_t);
/* Same eight identity fields as event. kind=1 change/2 submit, phase=0..4,
 * selection is nonnegative UTF-16 code units. Borrowed strict scalar UTF-8,
 * max 1 MiB, NULL iff empty; never retained. Foreign/paused/stale facts do not
 * mutate editor metadata. Reset advances the per-control binding generation. */
int32_t leaf_android_input(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                          uint64_t,uint64_t,uint64_t,uint32_t,
                          const uint8_t *,size_t,uint32_t,int32_t,int32_t);
/* ABI3 checkbox/toggle fact; same eight identity fields, checked must be 0/1.
 * No composition/selection/text facts apply to these controls. */
int32_t leaf_android_checked(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                            uint64_t,uint64_t,uint64_t,uint32_t);
/* ABI9/10 optional P1 Views: typed off/on/mixed request (0/1/2).
 * The ABI3 checked function still rejects tri-state handles. */
int32_t leaf_android_check_state(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                                 uint64_t,uint64_t,uint64_t,uint32_t);
/* ABI4: owner/activity/session/event-mount/list/sequence/revision/source.
 * A finite desired DIP offset only records an intent. No row builder or native
 * layout runs here. Accepted per-list sequences must increase in this mount. */
int32_t leaf_android_scroll(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                           uint64_t,uint64_t,uint64_t,double);
/* ABI4 row protection: owner/activity/session/event-mount/control/sequence/
 * revision/binding. Complete mask: bit 0 focused, bit 1 composing (input only),
 * zero releases; other bits are rejected. Records facts and replaces queued
 * row requests before the next ordinary turn; runs no business/native layout.
 * Foreign, paused, removed or stale controls cannot pin replacement rows. */
int32_t leaf_android_protect(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                            uint64_t,uint64_t,uint64_t,uint32_t);
/* ABI5: borrowed fixed-width fact, copied before return. phase=0 begin,
 * 1 cancel, 2 confirm. Success queues a fact; only an ordinary resumed turn
 * may commit business history. Root back remains the platform host's action.
 * Identity fields describe the accepted container, never a native history. */
typedef struct LeafAndroidBackFact {
    uint64_t session, mount, handle, binding, sequence, revision, request;
    uint64_t router, history, current, previous;
    uint32_t depth, phase;
} LeafAndroidBackFact;
int32_t leaf_android_back(uint64_t,uint64_t,const LeafAndroidBackFact *);
/* ABI15: owner/activity/session/event-mount/trigger/sequence/revision/binding.
 * The owner revalidates the accepted frame, trigger identity, revision and
 * current enabled actions, records a menu receipt, then asks the host to show
 * the transient list. Opening is not a business click. */
int32_t leaf_android_menu(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                          uint64_t,uint64_t,uint64_t);
/* ABI15: same identities plus the owner-confirmed per-open generation and a
 * bounded UTF-8 stable action id. The owner matches the generation to the
 * current receipt exactly and still checks session/mount/trigger/binding/
 * revision/current actions before one click fact. A popup from an older open
 * is rejected even if its event sequence is later and normally ordered. */
int32_t leaf_android_action(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                            uint64_t,uint64_t,uint64_t,uint64_t,
                            const uint8_t*,size_t);
/* ABI15: owner/activity/session/event-mount/close-control/sequence/revision/
 * binding/generation/reason (0 manual, 1 timeout). The owner checks the
 * accepted close button and its current toast generation, claims that
 * generation once per request, queues one click fact ("timeout" or empty) and
 * settles it. Same generation is not re-armed; pause marks its timer expired
 * so a stale timeout cannot fire while manual requests remain allowed. */
int32_t leaf_android_toast(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
                           uint64_t,uint64_t,uint64_t,uint64_t,uint32_t);
/* Private 15/16 only: a controlled Dialog onDismiss request, never a click.
 * source: Escape=0, standard X=1, scrim=2, system Back=4. */
int32_t leaf_android_overlay_dismiss(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
    uint64_t,uint64_t,uint64_t,uint32_t);
/* Private ABI15/16 Popover request: 0 trigger toggle; otherwise
 * 1 + PopoverDismiss (Esc, outside, close, Tab, Shift-Tab, system Back). */
int32_t leaf_android_popover(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
    uint64_t,uint64_t,uint64_t,uint32_t);
/* Private ABI15/16: submit the accepted Command query with StructuredKey.enter.
 * The ordinary editor binding is checked before minting a revision-bound fact. */
int32_t leaf_android_command_submit(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
    uint64_t,uint64_t,uint64_t);
/* Private 15/16: request the accepted Tab strip's enabled item at index. */
int32_t leaf_android_tab(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,
    uint64_t,uint64_t,uint32_t);
int32_t leaf_android_close(uint64_t);
#ifdef __cplusplus
}
#endif
#endif
