#pragma once
#include <stdint.h>
#include <math.h>
#include "duo_voice.h"

typedef struct {
    float ambient, whisper, normal, shout;  /* measured dBFS */
} DvCalibration;

typedef struct { float previous_input, previous_output; } DvFilter;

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
    return c->ambient >= -100.0f && c->shout < 0.0f &&
           c->whisper >= c->ambient + 6.0f && c->normal >= c->whisper + 3.0f &&
           c->shout >= c->normal + 3.0f;
}

static inline unsigned dv_classify(const DvCalibration *c, float db) {
    float threshold = c->ambient + 5.0f;
    float near_whisper = c->whisper - 3.0f;
    if (near_whisper > threshold) threshold = near_whisper;
    if (db < threshold) return 0;
    if (db < (c->whisper + c->normal) * 0.5f) return 1;
    if (db < (c->normal + c->shout) * 0.5f) return 2;
    if (db < c->normal + (c->shout - c->normal) * 0.8f) return 3;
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
