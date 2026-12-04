#ifndef LEAF_GALLERY_SPEECH_H
#define LEAF_GALLERY_SPEECH_H
#include <stdint.h>
#define LEAF_SPEECH_FACTS 16
#define LEAF_SPEECH_UNITS 2048
typedef struct LeafSpeech LeafSpeech;
typedef int (*LeafSpeechGate)(uintptr_t cookie, uintptr_t nonce);
typedef struct {
    int32_t problem, code, cleanup_code, retained;
} LeafSpeechFailure;
typedef struct {
    int32_t kind, confidence; /* 0=start, 1=partial, 2=final, 3=end; -2=unavailable */
    uint16_t units;
    uint16_t text[LEAF_SPEECH_UNITS + 1];
} LeafSpeechFact;
typedef struct {
    LeafSpeechFailure failure;
    uint32_t count, more, observed;
    LeafSpeechFact facts[LEAF_SPEECH_FACTS];
} LeafSpeechBatch;

void leaf_speech_probe(uint16_t lang, const uint16_t *pin, LeafSpeechFailure *failure);
#ifdef LEAF_SPEECH_PROTOCOL_PROBES
void leaf_speech_probe_token_failure(uint16_t lang, const uint16_t *pin, LeafSpeechFailure *failure);
void leaf_speech_failure_probe(int32_t code, int32_t cleanup_code, LeafSpeechFailure *failure);
void leaf_speech_no_device_probe(LeafSpeechFailure *failure);
typedef struct {
    LeafSpeechFailure first, retry, nested;
    int32_t kept_first, readable_first, drops_first, uninit_first, audio_first, kept_retry;
    int32_t quiet, detach, stop, audio, status, drops, uninit;
} LeafSpeechCloseProbe;
void leaf_speech_close_probe(uint32_t scenario, LeafSpeechCloseProbe *probe);

#endif
LeafSpeech *leaf_speech_open(uint16_t lang, const uint16_t *pin, void *window, uint32_t msg,
    uintptr_t cookie, uintptr_t nonce, LeafSpeechGate gate, LeafSpeechFailure *failure);
void leaf_speech_read(LeafSpeech *session, LeafSpeechBatch *batch);
void leaf_speech_close(LeafSpeech **owner, int graceful, LeafSpeechBatch *batch);
#endif
