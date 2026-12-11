//
//  GimbleGyreMotion.hpp
//  GimbleGyreExtension
//
//  Motion paths. Every motion is a pure function of the cycle position
//  (a running count of revolutions), so tempo-synced playback is
//  repeatable: the same song position always gives the same pan position,
//  including the "random" wander.
//

#pragma once

#include <cmath>
#include <cstdint>
#include "GimbleGyreSpeakerLayout.hpp"

namespace gyre {

enum class Motion : int {
    circle = 0,
    pingPong = 1,
    frontBack = 2,
    figureEight = 3,
    random = 4
};

/// Where the motion currently is.
/// `point`      - used when the input is a mono or stereo source being moved around.
/// `fieldAngle` - used when the input is a surround field: the whole field is rotated by this.
/// `fieldFocus` - how sharply the rotated field stays on the speakers (1 = sharp).
struct MotionState {
    Vec2 point;
    float fieldAngle = 0.0f;
    float fieldFocus = 1.0f;
};

namespace detail {

inline uint32_t hash32(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352dU;
    x ^= x >> 15; x *= 0x846ca68bU;
    x ^= x >> 16;
    return x;
}

/// Deterministic value in [0, 1) for segment `index` and stream `stream`.
inline float unitRandom(int64_t index, uint32_t stream) {
    uint32_t h = hash32(uint32_t(index) ^ hash32(uint32_t(index >> 32) + stream * 0x9e3779b9U));
    return float(h >> 8) * (1.0f / 16777216.0f);
}

inline float catmullRom(float p0, float p1, float p2, float p3, float t) {
    float t2 = t * t, t3 = t2 * t;
    return 0.5f * ((2.0f * p1) + (-p0 + p2) * t + (2.0f * p0 - 5.0f * p1 + 4.0f * p2 - p3) * t2 + (-p0 + 3.0f * p1 - 3.0f * p2 + p3) * t3);
}

inline Vec2 randomPoint(int64_t index) {
    float angle = unitRandom(index, 1) * 2.0f * kPi;
    float radius = 0.6f + 0.4f * unitRandom(index, 2);
    return { radius * std::sin(angle), radius * std::cos(angle) };
}

inline Vec2 rotate(Vec2 v, float degrees) {
    // Clockwise rotation (matches azimuth convention).
    float a = degrees * kDegToRad;
    float c = std::cos(a), s = std::sin(a);
    return { v.x * c + v.y * s, -v.x * s + v.y * c };
}

} // namespace detail

/// - cycles:    revolutions elapsed (fractional), already signed for direction.
/// - depth:     0...1
/// - rotation:  degrees, rotates the whole path.
inline MotionState evaluateMotion(Motion motion, double cycles, float depth, float rotation) {
    using namespace detail;
    MotionState s;
    double whole = std::floor(cycles);
    float phase = float(cycles - whole);          // 0..1
    float w = 2.0f * kPi * phase;

    switch (motion) {
        case Motion::circle: {
            float angle = rotation + 360.0f * phase;
            s.point = vecFromAzimuth(angle, depth);
            s.fieldAngle = angle;
            s.fieldFocus = depth;
            break;
        }
        case Motion::pingPong: {
            // Sweep side to side along the front arc (L -> C -> R and back).
            float angle = rotation + depth * 90.0f * std::sin(w);
            s.point = vecFromAzimuth(angle, 1.0f);
            s.fieldAngle = angle;
            break;
        }
        case Motion::frontBack: {
            // Straight line front <-> back through the middle of the room.
            s.point = rotate({ 0.0f, depth * std::cos(w) }, rotation);
            // A field can't pass through the listener, so it turns around and back instead.
            s.fieldAngle = rotation + depth * 180.0f * 0.5f * (1.0f - std::cos(w));
            break;
        }
        case Motion::figureEight: {
            // Lemniscate with lobes on the left and right, crossing in the middle.
            Vec2 p { std::sin(w), 0.7f * std::sin(2.0f * w) };
            s.point = rotate({ depth * p.x, depth * p.y }, rotation);
            // Field: sway side to side while nodding front/back.
            s.fieldAngle = rotation + depth * (90.0f * std::sin(w) + 30.0f * std::sin(2.0f * w));
            break;
        }
        case Motion::random: {
            int64_t i = int64_t(whole);
            Vec2 p0 = randomPoint(i - 1), p1 = randomPoint(i), p2 = randomPoint(i + 1), p3 = randomPoint(i + 2);
            Vec2 p { catmullRom(p0.x, p1.x, p2.x, p3.x, phase), catmullRom(p0.y, p1.y, p2.y, p3.y, phase) };
            float len = std::sqrt(p.x * p.x + p.y * p.y);
            if (len > 1.0f) { p.x /= len; p.y /= len; }
            s.point = rotate({ depth * p.x, depth * p.y }, rotation);
            float a = catmullRom(unitRandom(i - 1, 3), unitRandom(i, 3), unitRandom(i + 1, 3), unitRandom(i + 2, 3), phase);
            s.fieldAngle = rotation + depth * 180.0f * (2.0f * a - 1.0f);
            break;
        }
    }
    return s;
}

} // namespace gyre
