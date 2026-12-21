/* love.audio: WAV/OGG/MP3 decoding, a software mixer, and Lua-facing natives. */
#include "lr.h"
#include "lr_plugin.h"
#include <ctype.h>
#include "love_audio.h"
#define STB_VORBIS_NO_PUSHDATA_API
#include "stb_vorbis_impl.h"
/* stb_vorbis and minimp3 both use a file-local get_bits helper. */
#define get_bits minimp3_get_bits
#define MINIMP3_IMPLEMENTATION
#include "minimp3.h"
#undef get_bits

typedef struct Source {
  Sound *snd;
  float vol, pitch;
  int loop, state;
  double pos;
  float x, y, z, rolloff;
  int positional;
} Source;

enum { S_STOPPED, S_PLAYING, S_PAUSED };

static Source *active[256];
static int nactive;
static float master = 1.0f;
static int audio_ok;
static float listener_x, listener_y, listener_z;

/* ---------- decoding ---------- */

static Sound *sound_from_pcm(int16_t *pcm, int frames, int rate) {
  Sound *s = malloc(sizeof *s);
  s->pcm = pcm; s->frames = frames; s->rate = rate;
  return s;
}

static int16_t *to_stereo16(const float *data, int frames, int channels) {
  int16_t *out = malloc((size_t)frames * 2 * sizeof(int16_t));
  for (int i = 0; i < frames; i++) {
    float l = data[i * channels], r = channels > 1 ? data[i * channels + 1] : l;
    l = l > 1 ? 1 : l < -1 ? -1 : l;
    r = r > 1 ? 1 : r < -1 ? -1 : r;
    out[2 * i] = (int16_t)(l * 32767); out[2 * i + 1] = (int16_t)(r * 32767);
  }
  return out;
}

static uint32_t rd32(const unsigned char *p) { return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint32_t rd16(const unsigned char *p) { return p[0] | (p[1] << 8); }

static Sound *decode_wav(const unsigned char *d, size_t len) {
  int fmt = 0, ch = 0, rate = 0, bits = 0;
  const unsigned char *data = NULL;
  size_t dlen = 0;
  for (size_t p = 12; p + 8 <= len;) {
    uint32_t size = rd32(d + p + 4);
    if (memcmp(d + p, "fmt ", 4) == 0 && p + 24 <= len) {
      fmt = (int)rd16(d + p + 8); ch = (int)rd16(d + p + 10); rate = (int)rd32(d + p + 12); bits = (int)rd16(d + p + 22);
    } else if (memcmp(d + p, "data", 4) == 0) {
      data = d + p + 8;
      dlen = size > len - p - 8 ? len - p - 8 : size;
      break;
    }
    p += 8 + size + (size & 1);
  }
  if (!data || ch < 1 || (fmt != 1 && fmt != 3 && fmt != 0xFFFE)) return NULL;
  int bytes = bits / 8, frames = (int)(dlen / (size_t)(bytes * ch));
  float *tmp = malloc((size_t)frames * (size_t)ch * sizeof(float));
  for (int i = 0; i < frames * ch; i++) {
    const unsigned char *s = data + (size_t)i * (size_t)bytes;
    float v;
    if (bits == 8) v = (s[0] - 128) / 128.0f;
    else if (bits == 16) v = (int16_t)rd16(s) / 32768.0f;
    else if (bits == 24) v = (int)((s[0] << 8 | s[1] << 16 | (uint32_t)s[2] << 24)) / 2147483648.0f;
    else if (fmt == 3) { uint32_t u = rd32(s); memcpy(&v, &u, 4); }
    else v = (int32_t)rd32(s) / 2147483648.0f;
    tmp[i] = v;
  }
  int16_t *pcm = to_stereo16(tmp, frames, ch);
  free(tmp);
  return sound_from_pcm(pcm, frames, rate);
}

static Sound *decode_ogg(const char *path) {
  int ch, rate;
  short *out;
  int frames = stb_vorbis_decode_filename(path, &ch, &rate, &out);
  if (frames <= 0) return NULL;
  int16_t *pcm = malloc((size_t)frames * 2 * sizeof(int16_t));
  for (int i = 0; i < frames; i++) {
    pcm[2 * i] = out[i * ch];
    pcm[2 * i + 1] = ch > 1 ? out[i * ch + 1] : out[i * ch];
  }
  free(out);
  return sound_from_pcm(pcm, frames, rate);
}

static Sound *decode_mp3(const unsigned char *data, size_t len) {
  if (!data || len < 4 || len > INT_MAX) return NULL;

  size_t offset = 0;
  /* Skip an optional ID3v2 tag (its four-byte size is synchsafe). */
  if (len >= 10 && memcmp(data, "ID3", 3) == 0) {
    size_t tag_size = ((size_t)(data[6] & 0x7f) << 21) |
                      ((size_t)(data[7] & 0x7f) << 14) |
                      ((size_t)(data[8] & 0x7f) << 7) |
                      (size_t)(data[9] & 0x7f);
    offset = 10 + tag_size + ((data[5] & 0x10) ? 10 : 0);
    if (offset > len) return NULL;
  }

  mp3dec_t decoder;
  mp3dec_init(&decoder);
  mp3d_sample_t frame[MINIMP3_MAX_SAMPLES_PER_FRAME];
  int16_t *pcm = NULL;
  size_t frames = 0, capacity = 0;
  int rate = 0, channels = 0;

  while (offset + 4 <= len) {
    mp3dec_frame_info_t info = {0};
    int samples = mp3dec_decode_frame(&decoder, data + offset,
                                      (int)(len - offset), frame, &info);
    if (info.frame_bytes > 0) {
      if (samples > 0) {
        if (info.channels < 1 || info.channels > 2 || info.hz <= 0 ||
            (rate && (rate != info.hz || channels != info.channels)) ||
            (size_t)samples > (size_t)INT_MAX - frames) {
          free(pcm);
          return NULL;
        }
        rate = info.hz;
        channels = info.channels;
        size_t needed = frames + (size_t)samples;
        if (needed > capacity) {
          size_t next = capacity ? capacity : 1152;
          while (next < needed) {
            if (next > SIZE_MAX / 2) { free(pcm); return NULL; }
            next *= 2;
          }
          if (next > SIZE_MAX / (2 * sizeof(int16_t))) { free(pcm); return NULL; }
          int16_t *grown = realloc(pcm, next * 2 * sizeof(int16_t));
          if (!grown) { free(pcm); return NULL; }
          pcm = grown;
          capacity = next;
        }
        for (int i = 0; i < samples; i++) {
          int16_t left = frame[i * channels];
          int16_t right = channels > 1 ? frame[i * channels + 1] : left;
          pcm[2 * (frames + (size_t)i)] = left;
          pcm[2 * (frames + (size_t)i) + 1] = right;
        }
        frames = needed;
      }
      offset += (size_t)info.frame_bytes;
    } else {
      /* Scan past ID3 padding, junk, and corrupt bytes without stalling. */
      offset++;
    }
  }

  if (!frames || !pcm || !rate) { free(pcm); return NULL; }
  return sound_from_pcm(pcm, (int)frames, rate);
}

static Sound *load_file(const char *path) {
  FILE *fp = fopen(path, "rb");
  if (!fp) return NULL;
  if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
  long len = ftell(fp);
  if (len <= 0 || (unsigned long)len > SIZE_MAX - 1 || fseek(fp, 0, SEEK_SET) != 0) {
    fclose(fp);
    return NULL;
  }
  unsigned char *buf = malloc((size_t)len + 1);
  if (!buf) { fclose(fp); return NULL; }
  size_t got = fread(buf, 1, (size_t)len, fp);
  fclose(fp);
  Sound *s = NULL;
  if (got > 12 && memcmp(buf, "RIFF", 4) == 0) s = decode_wav(buf, got);
  else if (got > 4 && memcmp(buf, "OggS", 4) == 0) s = decode_ogg(path);
  else if (got > 3 && (memcmp(buf, "ID3", 3) == 0 || (buf[0] == 0xFF && (buf[1] & 0xE0) == 0xE0))) s = decode_mp3(buf, got);
  free(buf);
  return s;
}

/* ---------- mixer ---------- */

void audio_mix(int16_t *out, int frames) {
  static float acc[4096 * 2];
  if (frames > 4096) frames = 4096;
  memset(acc, 0, (size_t)frames * 2 * sizeof(float));
  for (int n = 0; n < nactive; n++) {
    Source *s = active[n];
    Sound *snd = s->snd;
    double step = s->pitch * snd->rate / (double)AUDIO_RATE;
    float vol = s->vol * master * (1.0f / 32768.0f);
    /* Spatial sources get distance attenuation and stereo panning from the
       listener's frame; non-positional sources keep the plain 2D mix. */
    float vl = vol, vr = vol;
    if (s->positional) {
      double dx = s->x - listener_x, dy = s->y - listener_y, dz = s->z - listener_z;
      double d = sqrt(dx * dx + dy * dy + dz * dz);
      float atten = 1.0f / (1.0f + s->rolloff * (float)d);
      double pan = d > 1e-9 ? dx / (d > 1.0 ? d : 1.0) : dx;
      if (pan < -1) pan = -1;
      if (pan > 1) pan = 1;
      vl = vol * atten * (pan > 0 ? 1.0f - (float)pan : 1.0f);
      vr = vol * atten * (pan < 0 ? 1.0f + (float)pan : 1.0f);
    }
    for (int i = 0; i < frames && s->state == S_PLAYING; i++) {
      int i0 = (int)s->pos, i1 = i0 + 1;
      if (i1 >= snd->frames) i1 = s->loop ? 0 : i0;
      float f = (float)(s->pos - i0);
      const int16_t *a = &snd->pcm[2 * i0], *b = &snd->pcm[2 * i1];
      acc[2 * i] += (a[0] + (b[0] - a[0]) * f) * vl;
      acc[2 * i + 1] += (a[1] + (b[1] - a[1]) * f) * vr;
      s->pos += step;
      if (s->pos >= snd->frames) {
        if (s->loop) s->pos -= snd->frames;
        else { s->state = S_STOPPED; s->pos = 0; }
      }
    }
  }
  int w = 0;
  for (int n = 0; n < nactive; n++) if (active[n]->state == S_PLAYING) active[w++] = active[n];
  nactive = w;
  for (int i = 0; i < frames * 2; i++) {
    float v = acc[i] * 32767.0f;
    out[i] = (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v);
  }
  lr_plugin_mix(out, frames);
}

static void activate(Source *s) {
  for (int i = 0; i < nactive; i++) if (active[i] == s) return;
  if (nactive < 256) active[nactive++] = s;
}

/* ---------- natives ---------- */

static Source *src_arg(Value *a, int32_t n) { return (Source *)(intptr_t)lr_checkint(a, n, 0, "source"); }

NATIVE(au_load) {
  Sound *s = load_file(lr_checkstr(a, n, 0, "newSource")->data);
  if (!s) return ret1(nil_v());
  return ret1(int_v((int64_t)(intptr_t)s));
}

NATIVE(au_sdnew) {
  int frames = (int)lr_checkint(a, n, 0, "newSoundData"), rate = (int)lr_optint(a, n, 1, 44100, "newSoundData");
  int16_t *pcm = calloc((size_t)frames * 2, sizeof(int16_t));
  return ret1(int_v((int64_t)(intptr_t)sound_from_pcm(pcm, frames, rate)));
}

NATIVE(au_sdset) {
  Sound *s = (Sound *)(intptr_t)lr_checkint(a, n, 0, "setSample");
  int64_t i = lr_checkint(a, n, 1, "setSample");
  double v = lr_checknum(a, n, 2, "setSample");
  if (i < 0 || i >= s->frames) lr_error("Attempt to set out-of-range sample!");
  v = v > 1 ? 1 : v < -1 ? -1 : v;
  audio_lock();
  s->pcm[2 * i] = s->pcm[2 * i + 1] = (int16_t)(v * 32767);
  audio_unlock();
  return 0;
}

NATIVE(au_sdinfo) {
  Sound *s = (Sound *)(intptr_t)lr_checkint(a, n, 0, "sound");
  return ret2(NUMI(s->frames), NUMI(s->rate));
}

NATIVE(au_srcnew) {
  Source *s = calloc(1, sizeof *s);
  s->snd = (Sound *)(intptr_t)lr_checkint(a, n, 0, "newSource");
  s->vol = 1; s->pitch = 1; s->rolloff = 1;
  return ret1(int_v((int64_t)(intptr_t)s));
}

NATIVE(au_setpos) {
  Source *s = src_arg(a, n);
  float x = (float)lr_checknum(a, n, 1, "setPosition");
  float y = (float)lr_checknum(a, n, 2, "setPosition");
  float z = (float)lr_checknum(a, n, 3, "setPosition");
  audio_lock();
  s->x = x; s->y = y; s->z = z; s->positional = 1;
  audio_unlock();
  return 0;
}

NATIVE(au_getpos) {
  Source *s = src_arg(a, n);
  audio_lock();
  lr_R[0] = NUMF(s->x); lr_R[1] = NUMF(s->y); lr_R[2] = NUMF(s->z);
  audio_unlock();
  return 3;
}

NATIVE(au_setrolloff) {
  Source *s = src_arg(a, n);
  float rolloff = (float)lr_checknum(a, n, 1, "setRolloff");
  audio_lock(); s->rolloff = rolloff < 0 ? 0 : rolloff; audio_unlock();
  return 0;
}

NATIVE(au_listener) {
  float x = (float)lr_checknum(a, n, 0, "setPosition");
  float y = (float)lr_checknum(a, n, 1, "setPosition");
  float z = (float)lr_checknum(a, n, 2, "setPosition");
  audio_lock();
  listener_x = x; listener_y = y; listener_z = z;
  audio_unlock();
  return 0;
}

NATIVE(au_getlistener) {
  audio_lock();
  lr_R[0] = NUMF(listener_x); lr_R[1] = NUMF(listener_y); lr_R[2] = NUMF(listener_z);
  audio_unlock();
  return 3;
}

NATIVE(au_play) {
  Source *s = src_arg(a, n);
  audio_lock();
  if (s->state == S_STOPPED) s->pos = 0;
  s->state = S_PLAYING;
  activate(s);
  audio_unlock();
  return 0;
}

NATIVE(au_pause) { Source *s = src_arg(a, n); audio_lock(); if (s->state == S_PLAYING) s->state = S_PAUSED; audio_unlock(); return 0; }
NATIVE(au_stop) { Source *s = src_arg(a, n); audio_lock(); s->state = S_STOPPED; s->pos = 0; audio_unlock(); return 0; }
NATIVE(au_setvol) { Source *s = src_arg(a, n); float v = (float)lr_checknum(a, n, 1, "setVolume"); audio_lock(); s->vol = v; audio_unlock(); return 0; }
NATIVE(au_setpitch) { Source *s = src_arg(a, n); float v = (float)lr_checknum(a, n, 1, "setPitch"); audio_lock(); s->pitch = v; audio_unlock(); return 0; }
NATIVE(au_setloop) { Source *s = src_arg(a, n); int v = truthy_v(arg_at(a, n, 1)); audio_lock(); s->loop = v; audio_unlock(); return 0; }
NATIVE(au_state) { Source *s = src_arg(a, n); audio_lock(); int state = s->state; audio_unlock(); return ret1(NUMI(state)); }
NATIVE(au_tell) { Source *s = src_arg(a, n); audio_lock(); double p = s->pos / s->snd->rate; audio_unlock(); return ret1(flt_v(p)); }
NATIVE(au_seek) { Source *s = src_arg(a, n); double p = lr_checknum(a, n, 1, "seek") * s->snd->rate; audio_lock(); s->pos = p; audio_unlock(); return 0; }
NATIVE(au_stopall) {
  audio_lock();
  for (int i = 0; i < nactive; i++) { active[i]->state = S_STOPPED; active[i]->pos = 0; }
  nactive = 0;
  audio_unlock();
  return 0;
}
NATIVE(au_master) { float v = (float)lr_checknum(a, n, 0, "setVolume"); audio_lock(); master = v; audio_unlock(); return 0; }
NATIVE(au_getmaster) { audio_lock(); float v = master; audio_unlock(); return ret1(flt_v(v)); }

void open_love_audio(Table *love) {
  Table *t = table_new(0, 24);
  Value v = tab_v(t);
  table_setstr(love, str_cstr("audio"), &v);
  lib_register(t, "_load", au_load); lib_register(t, "_sdnew", au_sdnew);
  lib_register(t, "_sdset", au_sdset); lib_register(t, "_sdinfo", au_sdinfo);
  lib_register(t, "_srcnew", au_srcnew); lib_register(t, "_play", au_play);
  lib_register(t, "_pause", au_pause); lib_register(t, "_stop", au_stop);
  lib_register(t, "_setvol", au_setvol); lib_register(t, "_setpitch", au_setpitch);
  lib_register(t, "_setloop", au_setloop); lib_register(t, "_state", au_state);
  lib_register(t, "_tell", au_tell); lib_register(t, "_seek", au_seek);
  lib_register(t, "_stopall", au_stopall);
  lib_register(t, "_setpos", au_setpos); lib_register(t, "_getpos", au_getpos);
  lib_register(t, "_setrolloff", au_setrolloff);
  lib_register(t, "_setlistener", au_listener); lib_register(t, "_getlistener", au_getlistener);
  lib_register(t, "setListenerPosition", au_listener);
  lib_register(t, "setVolume", au_master); lib_register(t, "getVolume", au_getmaster);
}

void audio_init(void) { audio_ok = aplat_open(AUDIO_RATE); }
void audio_frame(void) { if (audio_ok) aplat_pump(); }
void audio_shutdown(void) { if (audio_ok) aplat_close(); }
