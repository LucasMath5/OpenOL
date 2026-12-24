#pragma once
#include <stdint.h>
#include <math.h>
#include "duo_voice.h"

typedef struct {
    float ambient, normal;  /* measured dBFS */
    float manual;           /* 0 = automatic, otherwise -90 to -1 dBFS */
} DvCalibration;

typedef struct { float previous_input, previous_output; } DvFilter;

/* Local gain is applied after classification, independently of microphone
 * calibration and distance. Saturation prevents loud samples wrapping sign. */
static inline int16_t dv_scale_sample(float sample, float gain) {
    const float value = sample * gain;
    if (value >= 32767.f) return 32767;
    if (value <= -32768.f) return -32768;
    return (int16_t)value;
}

/* Remove DC and low-frequency rumble before measuring/sending the voice. */
static inline void dv_filter_frame(DvFilter *f, int16_t *samples) {
    for (int i = 0; i < DV_SAMPLES; i++) {
        float input = (float)samples[i];
        float output = 0.96f * (f->previous_output + input - f->previous_input);
        f->previous_input = input;
        f->previous_output = output;
        if (output > 32767.0f) output = 32767.0f;
        if (output < -32768.0f) output = -32768.0f;
        samples[i] = (int16_t)output;
    }
}

static inline float dv_dbfs(const int16_t *samples) {
    double energy = 0.0;
    for (int i = 0; i < DV_SAMPLES; i++) {
        double value = (double)samples[i] / 32768.0;
        energy += value * value;
    }
    double rms = sqrt(energy / DV_SAMPLES);
    return rms > 0.00001 ? (float)(20.0 * log10(rms)) : -100.0f;
}

static inline int dv_calibration_valid(const DvCalibration *c) {
    return c->ambient >= -100.0f && c->normal >= -87.0f && c->normal < 0.0f && c->normal >= c->ambient + 6.0f &&
           (c->manual == 0.0f || (c->manual >= -90.0f && c->manual <= -1.0f));
}

static inline float dv_threshold(const DvCalibration *c) {
    if (c->manual != 0.0f) return c->manual;
    /* Leave room for quiet speech, even with a very quiet microphone. */
    float threshold = fmaxf(c->ambient + 6.0f, c->normal - 18.0f);
    return fmaxf(-90.0f, fminf(threshold, c->normal - 3.0f));
}

static inline unsigned dv_classify(const DvCalibration *c, float db) {
    if (db < dv_threshold(c)) return 0;
    /* The gate controls transmission only. Distance still follows voice level. */
    if (db < c->normal - 6.0f) return 1;
    if (db < c->normal + 6.0f) return 2;
    if (db < c->normal + 12.0f) return 3;
    return 4;
}

typedef struct { unsigned level, candidate, count; } DvGate;

/* Require two consecutive frames to open the gate or increase the level.
 * Three frames for a decrease prevent chatter from momentary pauses. */
static inline unsigned dv_gate(DvGate *gate, unsigned level) {
    if (level == gate->level) { gate->count = 0; return level; }
    if (gate->level == 0 && level > 0) {
        gate->candidate = level;
        if (++gate->count >= 2u) { gate->level = level; gate->count = 0; }
        return gate->level;
    }
    if (gate->candidate != level || gate->count == 0) {
        gate->candidate = level;
        gate->count = 1;
    } else {
        gate->count++;
    }
    if (gate->count >= (level > gate->level ? 2u : 3u)) {
        gate->level = level;
        gate->count = 0;
    }
    return gate->level;
}
