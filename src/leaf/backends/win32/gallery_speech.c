/* Windows Desktop SAPI only. No shared recognizer, UI prompts, token search,
   external SDK, file output, or setup of an input during capability probing. */
#define COBJMACROS
#include <windows.h>
#include <mmsystem.h>
#include <sapi.h>
#include <sperror.h>
#include <wchar.h>
#include <stdlib.h>
#include "gallery_speech.h"

/* WinSDK sperror.h defines these as errors in FACILITY_ITF with base 0x5000.
   Some MinGW-w64 desktop headers omit them; the ABI values are unchanged. */
#ifndef SPERR_DEVICE_BUSY
#define SPERR_DEVICE_BUSY MAKE_HRESULT(SEVERITY_ERROR, FACILITY_ITF, 0x5006)
#endif
#ifndef SPERR_NO_DRIVER
#define SPERR_NO_DRIVER MAKE_HRESULT(SEVERITY_ERROR, FACILITY_ITF, 0x5009)
#endif
#ifndef SPERR_ENGINE_BUSY
#define SPERR_ENGINE_BUSY MAKE_HRESULT(SEVERITY_ERROR, FACILITY_ITF, 0x5014)
#endif

/* Microsoft WinSDK SPENDSRSTREAMFLAGS: SPESF_EMULATED is bit 1.
   Older MinGW-w64 SAPI headers omit the enum member. */
static const unsigned leaf_sapi_stream_emulated = 1u << 1;

/* Microsoft WinSDK sapi.h MIDL_INTERFACE / DECLSPEC_UUID declarations.
   Local GUID values avoid importing sapi.dll or linking its GUID library. */
static const GUID token_class = {0xef411752,0x3736,0x4cb4,{0x9c,0x8c,0x8e,0xf4,0xcc,0xb5,0x8e,0xfe}};
static const GUID token_iid = {0x14056589,0xe16c,0x11d2,{0xbb,0x90,0x00,0xc0,0x4f,0x8e,0xe6,0xc0}};
static const GUID recognizer_class = {0x41b89b6b,0x9399,0x11d2,{0x96,0x23,0x00,0xc0,0x4f,0x8e,0xe6,0x28}};
static const GUID recognizer_iid = {0xc2b5f241,0xdaa0,0x4507,{0x9e,0x16,0x5a,0x1e,0xaa,0x2b,0x7a,0x5c}};
static const GUID result_iid = {0x20b053be,0xe235,0x43cd,{0x9a,0x2a,0x8d,0x17,0xa4,0x8b,0x78,0x42}};
static const GUID audio_class = {0xcf3d2e50,0x53f2,0x11d2,{0x96,0x0c,0x00,0xc0,0x4f,0x8e,0xe6,0x28}};
static const GUID audio_iid = {0x15806f6e,0x1d70,0x4b48,{0x98,0xe6,0x3b,0x1a,0x00,0x75,0x09,0xab}};

enum { NONE, NO_PIN, ENGINE_MISSING, PIN_MISMATCH, LANGUAGE_MISSING, NO_DEVICE,
    PERMISSION, BUSY, APARTMENT, NATIVE_FAILURE, STREAM_ENDED, BUDGET };
struct LeafSpeech {
    DWORD owner;
    LANGID language;
    ISpRecognizer *recognizer;
    ISpRecoContext *context;
    ISpRecoGrammar *grammar;
    ISpMMSysAudio *audio;
    BOOL notify, input, readable, closing;
};

static void fail(LeafSpeechFailure *f, int problem, HRESULT hr) {
    if (SUCCEEDED(hr)) return;
    if (f->problem == NONE) {
        f->problem = problem; f->code = (int32_t)hr;
        if (hr == E_ACCESSDENIED) f->problem = PERMISSION;
        else if (hr == SPERR_DEVICE_BUSY || hr == SPERR_ENGINE_BUSY ||
            hr == HRESULT_FROM_WIN32(ERROR_BUSY) || hr == HRESULT_FROM_WIN32(ERROR_SHARING_VIOLATION))
            f->problem = BUSY;
        else if (hr == SPERR_NO_DRIVER || hr == HRESULT_FROM_WIN32(ERROR_DEVICE_NOT_CONNECTED))
            f->problem = NO_DEVICE;
    } else if (!f->cleanup_code) f->cleanup_code = (int32_t)hr;
}

static const WCHAR *token_id(LANGID lang) {
    switch (lang) {
    case 0x0409: return SPCAT_RECOGNIZERS L"\\Tokens\\MS-1033-80-DESK";
    case 0x0804: return SPCAT_RECOGNIZERS L"\\Tokens\\MS-2052-80-DESK";
    default: return NULL;
    }
}

static BOOL language_matches(const WCHAR *s, LANGID lang) {
    for (unsigned i = 0; s && *s && i < 16; ++i) {
        WCHAR *end;
        unsigned long n = wcstoul(s, &end, 16);
        if (end == s || (*end != 0 && *end != L';')) return FALSE;
        if (n == lang) return TRUE;
        s = *end ? end + 1 : end;
    }
    return FALSE;
}

static ISpObjectToken *checked_token(LANGID lang, const WCHAR *pin, LeafSpeechFailure *f, BOOL fail_after_token) {
    const WCHAR *id = token_id(lang);
    GUID expected, actual;
    ISpObjectToken *token = NULL;
    ISpDataKey *attributes = NULL;
    WCHAR *name = NULL, *clsid = NULL, *vendor = NULL, *language = NULL;
    int problem = LANGUAGE_MISSING;
    HRESULT hr = id ? CLSIDFromString(pin, &expected) : E_INVALIDARG;
    if (FAILED(hr)) { fail(f, PIN_MISMATCH, hr); return NULL; }
    hr = CoCreateInstance(&token_class, NULL, CLSCTX_INPROC_SERVER,
        &token_iid, (void **)&token);
    if (FAILED(hr)) { fail(f, ENGINE_MISSING, hr); return NULL; }
    if (fail_after_token) { problem = NATIVE_FAILURE; hr = E_ABORT; goto done; }
    hr = ISpObjectToken_SetId(token, NULL, id, FALSE);
    if (FAILED(hr)) goto done;
    problem = PIN_MISMATCH;
    hr = ISpObjectToken_GetId(token, &name);
    if (FAILED(hr)) goto done;
    hr = ISpObjectToken_GetStringValue(token, L"CLSID", &clsid);
    if (FAILED(hr)) goto done;
    if (!name || _wcsicmp(id, name) || !clsid || FAILED(CLSIDFromString(clsid, &actual)) ||
        !IsEqualGUID(&expected, &actual)) { hr = E_INVALIDARG; goto done; }
    hr = ISpObjectToken_OpenKey(token, L"Attributes", &attributes);
    if (FAILED(hr)) goto done;
    hr = ISpDataKey_GetStringValue(attributes, L"Vendor", &vendor);
    if (FAILED(hr)) goto done;
    if (!vendor || (_wcsicmp(vendor, L"Microsoft") && _wcsicmp(vendor, L"Microsoft Corporation"))) {
        hr = E_INVALIDARG; goto done;
    }
    problem = LANGUAGE_MISSING;
    hr = ISpDataKey_GetStringValue(attributes, L"Language", &language);
    if (SUCCEEDED(hr) && !language_matches(language, lang)) hr = E_INVALIDARG;
done:
    if (attributes) ISpDataKey_Release(attributes);
    CoTaskMemFree(name); CoTaskMemFree(clsid); CoTaskMemFree(vendor); CoTaskMemFree(language);
    if (FAILED(hr)) { fail(f, problem, hr); ISpObjectToken_Release(token); return NULL; }
    return token;
}

static BOOL device_available(UINT devices, LeafSpeechFailure *f) {
    if (devices != 0) return TRUE;
    fail(f, NO_DEVICE, HRESULT_FROM_WIN32(ERROR_DEVICE_NOT_CONNECTED));
    return FALSE;
}

static BOOL device_exists(LeafSpeechFailure *f) {
    return device_available(waveInGetNumDevs(), f); /* Enumeration, not waveInOpen. */
}

#ifdef LEAF_SPEECH_PROTOCOL_PROBES
void leaf_speech_failure_probe(int32_t code, int32_t cleanup_code, LeafSpeechFailure *f) {
    ZeroMemory(f, sizeof(*f));
    fail(f, NATIVE_FAILURE, (HRESULT)code);
    fail(f, NATIVE_FAILURE, (HRESULT)cleanup_code);
}

void leaf_speech_no_device_probe(LeafSpeechFailure *f) {
    ZeroMemory(f, sizeof(*f));
    device_available(0, f);
}
#endif

static void probe_token(uint16_t lang, const uint16_t *pin, LeafSpeechFailure *f, BOOL inject) {
    ZeroMemory(f, sizeof(*f));
    HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) { fail(f, APARTMENT, hr); return; } /* includes RPC_E_CHANGED_MODE */
    ISpObjectToken *token = checked_token(lang, (const WCHAR *)pin, f, inject);
    if (token) { ISpObjectToken_Release(token); device_exists(f); }
    CoUninitialize(); /* S_OK and S_FALSE both acquire one count. */
}

void leaf_speech_probe(uint16_t lang, const uint16_t *pin, LeafSpeechFailure *f) {
    probe_token(lang, pin, f, FALSE);
}

#ifdef LEAF_SPEECH_PROTOCOL_PROBES
void leaf_speech_probe_token_failure(uint16_t lang, const uint16_t *pin, LeafSpeechFailure *f) {
    probe_token(lang, pin, f, TRUE);
}
#endif

static void clear_event(SPEVENT *event) {
    if (event->lParam) {
        switch (event->elParamType) {
        case SPET_LPARAM_IS_TOKEN:
        case SPET_LPARAM_IS_OBJECT: IUnknown_Release((IUnknown *)event->lParam); break;
        case SPET_LPARAM_IS_POINTER:
        case SPET_LPARAM_IS_STRING: CoTaskMemFree((void *)event->lParam); break;
        }
    }
    ZeroMemory(event, sizeof(*event));
}

static HRESULT result_fact(ISpRecoResult *res, LANGID lang, LeafSpeechFact *fact, int *problem) {
    WCHAR *text = NULL;
    SPPHRASE *phrase = NULL;
    HRESULT hr = ISpRecoResult_GetText(res, SP_GETWHOLEPHRASE, SP_GETWHOLEPHRASE, TRUE, &text, NULL);
    fact->confidence = -2;
    if (SUCCEEDED(hr) && text) {
        unsigned n = 0;
        while (n <= LEAF_SPEECH_UNITS && text[n]) ++n;
        if (n > LEAF_SPEECH_UNITS) {
            *problem = BUDGET; hr = HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW);
        } else if (n) {
            fact->units = (uint16_t)n;
            CopyMemory(fact->text, text, n * sizeof(WCHAR));
            if (SUCCEEDED(ISpRecoResult_GetPhrase(res, &phrase)) && phrase) {
                if (phrase->LangID && phrase->LangID != lang) {
                    *problem = LANGUAGE_MISSING; hr = E_INVALIDARG;
                } else if (phrase->Rule.Confidence >= -1 && phrase->Rule.Confidence <= 1)
                    fact->confidence = phrase->Rule.Confidence;
            }
        }
    }
    CoTaskMemFree(phrase);
    CoTaskMemFree(text);
    return hr;
}

/* At most one finite GetEvents call plus bounded decoding. On overflow the
   owner abandons the stream, not a growing queue. The context retains only
   its configured event interests; all fetched lParam leases are released. */
static void read_batch(LeafSpeech *s, LeafSpeechBatch *b, BOOL final_only) {
    SPEVENT events[LEAF_SPEECH_FACTS + 1];
    ULONG count = 0;
    const ULONG max = LEAF_SPEECH_FACTS + (final_only ? 1 : 0);
    ZeroMemory(events, sizeof(events));
    HRESULT hr = ISpRecoContext_GetEvents(s->context, max, events, &count);
    fail(&b->failure, NATIVE_FAILURE, hr);
    if (count > max) { count = max; fail(&b->failure, BUDGET, E_UNEXPECTED); }
    if (final_only && count > LEAF_SPEECH_FACTS) fail(&b->failure, BUDGET, HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW));
    b->observed = count;
    b->more = (count == max && !final_only);
    for (ULONG i = 0; i < count; ++i) {
        SPEVENT *event = &events[i];
        if (!b->failure.problem) {
            LeafSpeechFact *next = &b->facts[b->count];
            if (!final_only && event->eEventId == SPEI_START_SR_STREAM && !(event->wParam & leaf_sapi_stream_emulated)) {
                next->kind = 0; ++b->count;
            } else if (!final_only && event->eEventId == SPEI_END_SR_STREAM && !(event->wParam & leaf_sapi_stream_emulated)) {
                next->kind = 3; ++b->count;
            } else if ((event->eEventId == SPEI_RECOGNITION && !(event->wParam & SPREF_Emulated)) ||
                (!final_only && event->eEventId == SPEI_HYPOTHESIS)) {
                int problem = NATIVE_FAILURE;
                next->kind = event->eEventId == SPEI_HYPOTHESIS ? 1 : 2;
                if (!event->lParam || event->elParamType != SPET_LPARAM_IS_OBJECT)
                    fail(&b->failure, NATIVE_FAILURE, E_UNEXPECTED);
                else {
                    ISpRecoResult *res = NULL;
                    hr = IUnknown_QueryInterface((IUnknown *)event->lParam, &result_iid, (void **)&res);
                    if (SUCCEEDED(hr) && res) {
                        hr = result_fact(res, s->language, next, &problem);
                        ISpRecoResult_Release(res);
                    }
                    fail(&b->failure, problem, hr);
                    if (SUCCEEDED(hr) && next->units) ++b->count;
                }
            }
        }
        clear_event(event);
    }
}

typedef struct {
    HRESULT (*quiet)(LeafSpeech *);
    HRESULT (*detach)(LeafSpeech *);
    HRESULT (*stop)(LeafSpeech *);
    HRESULT (*close_audio)(LeafSpeech *);
    HRESULT (*status)(LeafSpeech *, SPAUDIOSTATE *);
    void (*release_objects)(LeafSpeech *);
    void (*leave_apartment)(LeafSpeech *);
} SpeechCloseOps;

static HRESULT quiet_native(LeafSpeech *s) {
    return ISpRecoContext_SetInterest(s->context, SPFEI_FLAGCHECK, SPFEI_FLAGCHECK);
}
static HRESULT detach_native(LeafSpeech *s) { return ISpRecoContext_SetNotifySink(s->context, NULL); }
static HRESULT stop_native(LeafSpeech *s) {
    return ISpRecognizer_SetRecoState(s->recognizer, SPRST_INACTIVE_WITH_PURGE);
}
static HRESULT close_audio_native(LeafSpeech *s) { return ISpMMSysAudio_SetState(s->audio, SPAS_CLOSED, 0); }
static HRESULT audio_status_native(LeafSpeech *s, SPAUDIOSTATE *state) {
    SPAUDIOSTATUS status;
    HRESULT hr = ISpMMSysAudio_GetStatus(s->audio, &status);
    if (hr == S_OK) *state = status.State;
    return hr;
}
static void release_objects_native(LeafSpeech *s) {
    if (s->grammar) ISpRecoGrammar_Release(s->grammar);
    if (s->context) ISpRecoContext_Release(s->context);
    if (s->recognizer) ISpRecognizer_Release(s->recognizer);
    if (s->audio) ISpMMSysAudio_Release(s->audio);
}
static void leave_native(LeafSpeech *s) {
    HeapFree(GetProcessHeap(), 0, s);
    CoUninitialize();
}
static const SpeechCloseOps native_close = {
    quiet_native, detach_native, stop_native, close_audio_native,
    audio_status_native, release_objects_native, leave_native
};
static HRESULT expected_success(HRESULT hr) { return SUCCEEDED(hr) && hr != S_OK ? E_UNEXPECTED : hr; }

/* The lease itself is the retry receipt. No release of pointers or apartment
   count without native evidence; S_FALSE is not positive state evidence.
   Always attempt device close even if recognition or notification stop fails.
   There are no sleeps, waits, retries or calls to SetInput(NULL) here. */
static void close_owned(LeafSpeech **owner, DWORD thread, LeafSpeechFailure *f,
                        const SpeechCloseOps *ops, LeafSpeechBatch *snapshot) {
    LeafSpeech *s = *owner;
    if (!s) return;
    f->retained = TRUE;
    if (s->owner != thread) { fail(f, APARTMENT, RPC_E_WRONG_THREAD); return; }
    if (s->closing) { fail(f, BUSY, HRESULT_FROM_WIN32(ERROR_BUSY)); return; }
    s->closing = TRUE;
    BOOL snapshot_allowed = s->readable;
    s->readable = FALSE; /* No reads during or after the first close request. */
    if (snapshot && snapshot_allowed) read_batch(s, snapshot, TRUE);
    if (s->context && s->notify) {
        fail(f, NATIVE_FAILURE, expected_success(ops->quiet(s)));
        HRESULT hr = ops->detach(s);
        if (hr == S_OK) s->notify = FALSE;
        else fail(f, NATIVE_FAILURE, expected_success(hr));
    }
    BOOL recognition_stopped = !s->input;
    if (s->input) {
        HRESULT hr = ops->stop(s);
        if (hr == S_OK) { recognition_stopped = TRUE; s->input = FALSE; }
        else fail(f, NATIVE_FAILURE, expected_success(hr));
    }
    BOOL audio_closed = !s->audio;
    if (s->audio) {
        HRESULT hr = ops->close_audio(s);
        if (hr == S_OK) audio_closed = TRUE;
        else {
            /* GetStatus must return a real SPAUDIOSTATUS.State, not just
               success from an unrelated operation or last-interface Release. */
            fail(f, NATIVE_FAILURE, expected_success(hr));
            SPAUDIOSTATE actual = SPAS_RUN;
            hr = ops->status(s, &actual);
            if (hr == S_OK && actual == SPAS_CLOSED) audio_closed = TRUE;
            else fail(f, NATIVE_FAILURE, hr == S_OK ? E_UNEXPECTED : expected_success(hr));
        }
    }
    if (!recognition_stopped || !audio_closed) {
        s->closing = FALSE; /* Permit one later explicit attempt on this owner. */
        return;
    }
    /* No C callback is passed to SAPI's HWND-notification route (integer
       cookie/nonce only). Context destruction cannot expose a freed callback.
       Keep the busy flag across Release and apartment release reentry. */
    ops->release_objects(s);
    *owner = NULL;
    ops->leave_apartment(s);
    f->retained = FALSE;
}

LeafSpeech *leaf_speech_open(uint16_t lang, const uint16_t *pin, void *window, uint32_t msg,
    uintptr_t cookie, uintptr_t nonce, LeafSpeechGate gate, LeafSpeechFailure *f) {
    ZeroMemory(f, sizeof(*f));
    if (!window || !IsWindow((HWND)window) || !cookie || !nonce || !gate) {
        fail(f, NATIVE_FAILURE, E_INVALIDARG); return NULL;
    }
    HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) { fail(f, APARTMENT, hr); return NULL; }
    LeafSpeech *s = HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(*s));
    if (!s) { fail(f, NATIVE_FAILURE, E_OUTOFMEMORY); CoUninitialize(); return NULL; }
    s->owner = GetCurrentThreadId();
    s->language = lang;
    int problem = ENGINE_MISSING;
    ISpObjectToken *token = checked_token(lang, (const WCHAR *)pin, f, FALSE);
    if (!token || !device_exists(f)) goto bad;
    hr = CoCreateInstance(&recognizer_class, NULL, CLSCTX_INPROC_SERVER,
        &recognizer_iid, (void **)&s->recognizer);
    if (FAILED(hr)) goto error;
    hr = ISpRecognizer_SetRecognizer(s->recognizer, token);
    if (FAILED(hr)) goto error;
    hr = ISpRecognizer_SetRecoState(s->recognizer, SPRST_INACTIVE);
    if (FAILED(hr)) goto error;
    hr = ISpRecognizer_CreateRecoContext(s->recognizer, &s->context);
    if (FAILED(hr)) goto error;
    hr = ISpRecoContext_CreateGrammar(s->context, 1, &s->grammar);
    if (FAILED(hr)) goto error;
    hr = ISpRecoGrammar_LoadDictation(s->grammar, NULL, SPLO_STATIC);
    if (FAILED(hr)) goto error;
    problem = NATIVE_FAILURE;
    const ULONGLONG mask = SPFEI(SPEI_START_SR_STREAM) | SPFEI(SPEI_END_SR_STREAM) |
        SPFEI(SPEI_HYPOTHESIS) | SPFEI(SPEI_RECOGNITION);
    s->notify = TRUE;
    hr = ISpRecoContext_SetNotifyWindowMessage(s->context, (HWND)window, msg, cookie, nonce);
    if (FAILED(hr)) goto error;
    hr = ISpRecoContext_SetInterest(s->context, mask, mask);
    if (FAILED(hr)) goto error;
    hr = ISpRecoGrammar_SetDictationState(s->grammar, SPRS_ACTIVE);
    if (FAILED(hr)) goto error;
    problem = NO_DEVICE;
    /* Revalidate after any apartment reentry and before audio acquisition,
       attachment and activation. The gate reads the actual accepted owner. */
    if (!gate(cookie, nonce)) {
        fail(f, PERMISSION, HRESULT_FROM_WIN32(ERROR_CANCELLED)); goto bad;
    }
    /* First acquisition of an audio object: only inside explicit Start. Use
       the Windows multimedia default input, not another SAPI COM token. */
    hr = CoCreateInstance(&audio_class, NULL, CLSCTX_INPROC_SERVER,
        &audio_iid, (void **)&s->audio);
    if (FAILED(hr)) goto error;
    hr = ISpMMSysAudio_SetDeviceId(s->audio, WAVE_MAPPER);
    if (FAILED(hr)) goto error;
    if (!gate(cookie, nonce)) {
        fail(f, PERMISSION, HRESULT_FROM_WIN32(ERROR_CANCELLED)); goto bad;
    }
    s->input = TRUE;
    hr = ISpRecognizer_SetInput(s->recognizer, (IUnknown *)s->audio, TRUE);
    if (FAILED(hr)) goto error;
    if (!gate(cookie, nonce)) {
        fail(f, PERMISSION, HRESULT_FROM_WIN32(ERROR_CANCELLED)); goto bad;
    }
    hr = ISpRecognizer_SetRecoState(s->recognizer, SPRST_ACTIVE);
    if (FAILED(hr)) goto error;
    ISpObjectToken_Release(token);
    s->readable = TRUE;
    return s;
error:
    fail(f, problem, hr);
bad:
    if (token) ISpObjectToken_Release(token);
    close_owned(&s, GetCurrentThreadId(), f, &native_close, NULL);
    return s; /* A failed open can still carry a quarantined input lease. */
}

void leaf_speech_read(LeafSpeech *s, LeafSpeechBatch *batch) {
    ZeroMemory(batch, sizeof(*batch));
    if (!s || s->owner != GetCurrentThreadId()) {
        fail(&batch->failure, APARTMENT, RPC_E_WRONG_THREAD); return;
    }
    if (!s->readable || s->closing) {
        fail(&batch->failure, NATIVE_FAILURE, E_ABORT); return;
    }
    read_batch(s, batch, FALSE);
}

void leaf_speech_close(LeafSpeech **owner, int graceful, LeafSpeechBatch *batch) {
    ZeroMemory(batch, sizeof(*batch));
    close_owned(owner, GetCurrentThreadId(), &batch->failure, &native_close,
        graceful ? batch : NULL);
    if (batch->failure.retained) { batch->count = 0; batch->more = 0; }
}


#ifdef LEAF_SPEECH_PROTOCOL_PROBES
/* No COM activation/audio object, even when run on a licensed Windows host.
   This substitutes operations under the exact production close_owned helper. */
typedef struct {
    LeafSpeech base;
    LeafSpeech **owner;
    LeafSpeechCloseProbe *out;
    HRESULT stop, close_audio, status, detach;
    SPAUDIOSTATE state;
    BOOL reenter;
} FakeClose;

static HRESULT fake_quiet(LeafSpeech *s) {
    FakeClose *f = (FakeClose *)s; ++f->out->quiet; return S_OK;
}
static HRESULT fake_detach(LeafSpeech *s) {
    FakeClose *f = (FakeClose *)s; ++f->out->detach; return f->detach;
}
static HRESULT fake_stop(LeafSpeech *s) {
    FakeClose *f = (FakeClose *)s; ++f->out->stop; return f->stop;
}
static HRESULT fake_audio(LeafSpeech *s) {
    FakeClose *f = (FakeClose *)s; ++f->out->audio; return f->close_audio;
}
static HRESULT fake_status(LeafSpeech *s, SPAUDIOSTATE *state) {
    FakeClose *f = (FakeClose *)s; ++f->out->status; *state = f->state; return f->status;
}
static const SpeechCloseOps fake_close;
static void fake_drop(LeafSpeech *s) {
    FakeClose *f = (FakeClose *)s; ++f->out->drops;
    if (f->reenter)
        close_owned(f->owner, 3, &f->out->nested, &fake_close, NULL);
}
static void fake_leave(LeafSpeech *s) { FakeClose *f = (FakeClose *)s; ++f->out->uninit; }
static const SpeechCloseOps fake_close = {
    fake_quiet, fake_detach, fake_stop, fake_audio, fake_status, fake_drop, fake_leave
};

void leaf_speech_close_probe(uint32_t scenario, LeafSpeechCloseProbe *p) {
    ZeroMemory(p, sizeof(*p));
    FakeClose f;
    ZeroMemory(&f, sizeof(f));
    LeafSpeech *held = &f.base;
    f.owner = &held;
    f.out = p;
    f.base.owner = 3;
    f.base.audio = (ISpMMSysAudio *)&f;
    f.base.context = (ISpRecoContext *)&f;
    f.base.input = TRUE;
    f.base.notify = TRUE;
    f.base.readable = TRUE;
    f.state = SPAS_CLOSED;
    switch (scenario) {
    case 0: /* Multiple faults; one bounded explicit retry can succeed. */
        f.stop = E_ABORT; f.close_audio = E_FAIL; f.status = E_ACCESSDENIED; break;
    case 1: /* Not closed: even a status call that succeeds is not proof. */
        f.close_audio = E_FAIL; f.state = SPAS_RUN; f.detach = E_ABORT; break;
    case 2: /* GetStatus observes CLOSED even though SetState failed. */
        f.close_audio = E_FAIL; break;
    case 3: /* Exact S_OK for stop + close; guard reentry during Release. */
        f.reenter = TRUE; break;
    case 4: /* Wrong-thread release passes no COM effects. */
        break;
    case 5: /* SetInput/Activate failed with a staged input: preserve it. */
        fail(&p->first, PERMISSION, E_ACCESSDENIED);
        f.close_audio = E_FAIL; f.status = E_UNEXPECTED; break;
    case 6: /* Device close is not enough while recognizer may reopen it. */
        f.stop = E_FAIL; break;
    default: /* Noncanonical success is not state evidence. */
        f.close_audio = S_FALSE; f.status = S_FALSE; break;
    }
    close_owned(&held, scenario == 4 ? 4 : 3, &p->first, &fake_close, NULL);
    p->kept_first = held != NULL;
    p->readable_first = held != NULL && held->readable;
    p->drops_first = p->drops;
    p->uninit_first = p->uninit;
    p->audio_first = p->audio;
    if (scenario != 1) {
        f.stop = S_OK; f.close_audio = S_OK; f.detach = S_OK;
    }
    close_owned(&held, 3, &p->retry, &fake_close, NULL);
    p->kept_retry = held != NULL;
}
#endif
