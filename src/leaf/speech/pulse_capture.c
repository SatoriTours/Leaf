#include <pulse/pulseaudio.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stddef.h>

enum {
  LEAF_PULSE_IDLE = 0,
  LEAF_PULSE_CONNECTING = 1,
  LEAF_PULSE_RUNNING = 2,
  LEAF_PULSE_ERROR = 3,
  LEAF_PULSE_ENDED = 4,
  LEAF_PULSE_STOPPED = 5
};

typedef struct {
  pa_mainloop *loop;
  pa_context *context;
  pa_stream *stream;
  int status;
  int rate;
  int channels;
  int frag;
  char *server;
  char *source_name;
  char error[256];
} LeafPulse;

static void set_error(LeafPulse *p, const char *message) {
  if (p == NULL) return;
  snprintf(p->error, sizeof(p->error), "%s", message);
  p->status = LEAF_PULSE_ERROR;
}

static int valid_server(const char *server) {
  if (server == NULL || strncmp(server, "unix:", 5) != 0) return 0;
  const char *path = server + 5;
  if (path[0] != '/' || path[1] == '\0') return 0;
  if (strchr(path, ',') != NULL) return 0;
  for (const unsigned char *c = (const unsigned char *)path; *c; ++c) {
    if (*c <= 0x20 || *c == 0x7f || *c == ',') return 0;
  }
  return 1;
}

static int valid_source(const char *source) {
  if (source == NULL || source[0] == '\0') return 0;
  if (strchr(source, '@') != NULL) return 0;
  if (strstr(source, "monitor") != NULL) return 0;
  for (const unsigned char *c = (const unsigned char *)source; *c; ++c) {
    if (*c <= 0x20 || *c == 0x7f) return 0;
  }
  return 1;
}

static void context_state_cb(pa_context *context, void *userdata) {
  LeafPulse *p = (LeafPulse *)userdata;
  switch (pa_context_get_state(context)) {
    case PA_CONTEXT_FAILED:
    case PA_CONTEXT_TERMINATED:
      set_error(p, "pulse context failed");
      break;
    default:
      break;
  }
}

static void stream_state_cb(pa_stream *stream, void *userdata) {
  LeafPulse *p = (LeafPulse *)userdata;
  switch (pa_stream_get_state(stream)) {
    case PA_STREAM_FAILED:
      set_error(p, "pulse record stream failed");
      break;
    case PA_STREAM_TERMINATED:
      p->status = LEAF_PULSE_ENDED;
      break;
    default:
      break;
  }
}

void *leaf_pulse_new(const char *server, const char *source, int rate, int channels, int frag) {
  LeafPulse *p = (LeafPulse *)calloc(1, sizeof(LeafPulse));
  if (p == NULL) return NULL;
  p->status = LEAF_PULSE_IDLE;
  p->rate = rate;
  p->channels = channels;
  p->frag = frag;
  p->server = server ? strdup(server) : NULL;
  p->source_name = source ? strdup(source) : NULL;
  p->error[0] = '\0';
  return p;
}

const char *leaf_pulse_error(void *handle) {
  LeafPulse *p = (LeafPulse *)handle;
  return p ? p->error : "invalid pulse handle";
}

int leaf_pulse_start(void *handle) {
  LeafPulse *p = (LeafPulse *)handle;
  if (p == NULL) return -1;
  if (p->status == LEAF_PULSE_RUNNING || p->status == LEAF_PULSE_CONNECTING) return -2;
  if (!valid_server(p->server)) {
    set_error(p, "explicit single absolute unix: pulse server required");
    return -3;
  }
  if (!valid_source(p->source_name)) {
    set_error(p, "explicit non-empty pulse source name required");
    return -4;
  }
  p->loop = pa_mainloop_new();
  if (p->loop == NULL) { set_error(p, "pulse mainloop allocation failed"); return -5; }
  p->context = pa_context_new(pa_mainloop_get_api(p->loop), "leaf-capture");
  if (p->context == NULL) { set_error(p, "pulse context allocation failed"); return -6; }
  pa_context_set_state_callback(p->context, context_state_cb, p);
  p->status = LEAF_PULSE_CONNECTING;
  if (pa_context_connect(p->context, p->server, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) {
    set_error(p, "pulse context connect failed");
    return -7;
  }
  /* Submission only. Context and record stream readiness are pumped by
     leaf_pulse_poll; no sleep/retry loop is allowed here. */
  return 0;
}

static int create_stream(LeafPulse *p) {
  pa_sample_spec spec;
  spec.format = PA_SAMPLE_S16LE;
  spec.rate = (uint32_t)p->rate;
  spec.channels = (uint8_t)p->channels;
  pa_buffer_attr attr;
  memset(&attr, 0xff, sizeof(attr));
  attr.maxlength = (uint32_t)(p->frag * 4);
  attr.fragsize = (uint32_t)p->frag;
  p->stream = pa_stream_new(p->context, "leaf-capture", &spec, NULL);
  if (p->stream == NULL) {
    set_error(p, "pulse record stream allocation failed");
    return -1;
  }
  pa_stream_set_state_callback(p->stream, stream_state_cb, p);
  if (pa_stream_connect_record(p->stream, p->source_name, &attr,
                               PA_STREAM_ADJUST_LATENCY | PA_STREAM_DONT_MOVE) < 0) {
    set_error(p, "pulse record connect failed");
    return -2;
  }
  return 0;
}

int leaf_pulse_poll(void *handle, void *buffer, int capacity, int *bytes, int *status) {
  LeafPulse *p = (LeafPulse *)handle;
  if (bytes) *bytes = 0;
  if (status) *status = p ? p->status : LEAF_PULSE_ERROR;
  if (p == NULL || p->loop == NULL) return -1;
  int ret = 0;
  pa_mainloop_iterate(p->loop, 0, &ret);
  if (p->status == LEAF_PULSE_ERROR) { if (status) *status = p->status; return -2; }
  if (p->status == LEAF_PULSE_ENDED) { if (status) *status = p->status; return -3; }
  if (p->stream == NULL && pa_context_get_state(p->context) == PA_CONTEXT_READY) {
    if (create_stream(p) != 0) { if (status) *status = p->status; return -4; }
  }
  if (p->stream != NULL && pa_stream_get_state(p->stream) == PA_STREAM_READY) {
    p->status = LEAF_PULSE_RUNNING;
  }
  if (status) *status = p->status;
  if (p->status != LEAF_PULSE_RUNNING) return 0;
  size_t available = pa_stream_readable_size(p->stream);
  if (available == (size_t)-1) {
    set_error(p, "pulse readable size failed");
    return -5;
  }
  if (available == 0) return 0;
  const void *data = NULL;
  size_t length = 0;
  if (pa_stream_peek(p->stream, &data, &length) < 0) {
    set_error(p, "pulse stream peek failed");
    return -6;
  }
  if (data == NULL) {
    /* A hole is dropped explicitly; it is not delivered as PCM. */
    pa_stream_drop(p->stream);
    return 0;
  }
  if (length > (size_t)capacity) {
    pa_stream_drop(p->stream);
    set_error(p, "pulse read exceeds capture buffer");
    return -7;
  }
  if (length > 0) memcpy(buffer, data, length);
  if (bytes) *bytes = (int)length;
  pa_stream_drop(p->stream);
  return 0;
}

int leaf_pulse_stop(void *handle) {
  LeafPulse *p = (LeafPulse *)handle;
  if (p == NULL) return -1;
  if (p->stream != NULL) {
    pa_stream_disconnect(p->stream);
    pa_stream_unref(p->stream);
    p->stream = NULL;
  }
  if (p->context != NULL) {
    pa_context_disconnect(p->context);
    pa_context_unref(p->context);
    p->context = NULL;
  }
  if (p->loop != NULL) {
    pa_mainloop_free(p->loop);
    p->loop = NULL;
  }
  if (p->status != LEAF_PULSE_ERROR) p->status = LEAF_PULSE_STOPPED;
  return 0;
}

void leaf_pulse_free(void *handle) {
  LeafPulse *p = (LeafPulse *)handle;
  if (p == NULL) return;
  leaf_pulse_stop(p);
  free(p->server);
  free(p->source_name);
  free(p);
}
