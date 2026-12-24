/* Private Duo voice channel. The outer marker separates voice peers from game
 * players; the enclosed handshake and transport use OpenOL's existing crypto. */
#pragma once
#include <stdint.h>
#include <math.h>

#define DV_MARKER 0xF5
#define DV_SAMPLE_RATE 16000
#define DV_SAMPLES 320               /* 20 ms, mono signed PCM16 */
#define DV_PCM_BYTES (DV_SAMPLES * 2)
#define DV_MAX_PEERS 4 /* two voice clients and two short-lived follow requests */
#define DV_FRAME_SIZE (4 + DV_PCM_BYTES)
#define DV_AUDIO_SIZE (6 + DV_PCM_BYTES)
#define DV_NOISE_SIZE 21

#define DV_BIND  0x01 /* [type][nick length][nick] */
#define DV_FRAME 0x02 /* [type][sequence LE2][level][PCM16 mono] */
#define DV_BYE   0x03 /* [type] */
#define DV_STATUS 0x04 /* [type][status][game player ID LE4][count][len][nick]... */
#define DV_AUDIO 0x05 /* [type][sequence LE2][level][gain 0..255][pan -127..127][PCM16 mono] */
#define DV_FOLLOW 0x06 /* [type][nick length][requester's game nickname] */
#define DV_FOLLOW_REPLY 0x07 /* [type][result] */
#define DV_FOLLOW_SENT 1
#define DV_FOLLOW_PENDING 2
#define DV_FOLLOW_SAME 3
#define DV_FOLLOW_NO_PLAYER 4
#define DV_FOLLOW_NO_PARTNER 5
#define DV_FOLLOW_NO_WORLD 6
#define DV_FOLLOW_NO_CHECKPOINT 7
#define DV_FOLLOW_BUSY 8
#define DV_READY 0x20 /* sealed handshake result: [type][connection ID LE8] */
#define DV_REFUSED 0x21 /* sealed handshake result: [type] */

#define DV_WAITING 0
#define DV_LINKED 1
#define DV_AMBIGUOUS 2
#define DV_ALREADY_LINKED 3

static inline uint16_t dv_read16(const uint8_t *p) {
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}
static inline uint32_t dv_read32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static inline void dv_write16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8);
}
static inline void dv_write32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}

/* Initial tuning in world units (100 uu/m): silence, whisper, normal, loud,
 * shout. Keep this mapping identical in voice routing and AI noise events. */
static inline uint16_t dv_radius(unsigned level) {
    static const uint16_t ranges[] = {0, 200, 800, 1500, 2500};
    return level < sizeof(ranges) / sizeof(ranges[0]) ? ranges[level] : 0;
}

static inline int dv_spatial(const float source[3], const float listener[3], uint16_t yaw,
                             unsigned level, uint8_t *gain, int8_t *pan) {
    const float dx = source[0] - listener[0], dy = source[1] - listener[1], dz = source[2] - listener[2];
    const float distance = sqrtf(dx * dx + dy * dy + dz * dz);
    const float range = (float)dv_radius(level);
    if (!(range > 0.0f) || !(distance < range)) return 0;
    const float horizontal = sqrtf(dx * dx + dy * dy);
    const float angle = (float)yaw * (6.28318530718f / 65536.0f);
    float side = horizontal > 1.0f ? (-sinf(angle) * dx + cosf(angle) * dy) / horizontal : 0.0f;
    if (side > 1.0f) side = 1.0f;
    if (side < -1.0f) side = -1.0f;
    /* Full volume up close; linear falloff after 15% of the radius. */
    float amount = (1.0f - distance / range) / 0.85f;
    if (amount > 1.0f) amount = 1.0f;
    *gain = (uint8_t)(amount * 255.0f + 0.5f);
    *pan = (int8_t)(side * 127.0f);
    return *gain != 0;
}
