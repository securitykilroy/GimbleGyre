//
//  GimbleGyreSpeakerLayout.hpp
//  GimbleGyreExtension
//
//  Speaker geometry and a constant-power ring panner.
//
//  Conventions: azimuth in degrees, 0 = front centre, positive = clockwise
//  (to the listener's right), range (-180, 180]. A position in the field is
//  a 2-D vector (x = right, y = front) inside the unit disk; its length is
//  "focus": 1 = on the speaker ring, 0 = spread evenly over every speaker.
//
//  Real-time safe: no allocation, fixed-size storage.
//

#pragma once

#import <AudioToolbox/AudioToolbox.h>
#include <cmath>
#include <algorithm>

namespace gyre {

constexpr int kMaxChannels = 16;
constexpr float kPi = 3.14159265358979f;
constexpr float kDegToRad = kPi / 180.0f;

struct Vec2 { float x = 0.0f; float y = 0.0f; };

inline Vec2 vecFromAzimuth(float azDeg, float radius = 1.0f) {
    float a = azDeg * kDegToRad;
    return { radius * std::sin(a), radius * std::cos(a) };
}

inline float wrapDegrees(float a) {
    a = std::fmod(a + 180.0f, 360.0f);
    if (a < 0.0f) { a += 360.0f; }
    return a - 180.0f;
}

struct SpeakerPosition {
    float azimuth = 0.0f;
    float elevation = 0.0f;
    bool isLFE = false;
};

/// Maps a Core Audio channel label to a nominal speaker position.
/// `hasRearPair` lets 7.1-style layouts place Ls/Rs at the sides.
inline SpeakerPosition speakerPositionForLabel(AudioChannelLabel label, bool hasRearPair) {
    switch (label) {
        case kAudioChannelLabel_Left:                 return { -30, 0 };
        case kAudioChannelLabel_Right:                return { 30, 0 };
        case kAudioChannelLabel_Center:
        case kAudioChannelLabel_Mono:                 return { 0, 0 };
        case kAudioChannelLabel_LFEScreen:
        case kAudioChannelLabel_LFE2:                 return { 0, 0, true };
        case kAudioChannelLabel_LeftSurround:         return { hasRearPair ? -90.0f : -110.0f, 0 };
        case kAudioChannelLabel_RightSurround:        return { hasRearPair ? 90.0f : 110.0f, 0 };
        case kAudioChannelLabel_LeftCenter:           return { -15, 0 };
        case kAudioChannelLabel_RightCenter:          return { 15, 0 };
        case kAudioChannelLabel_CenterSurround:
        case kAudioChannelLabel_CenterSurroundDirect: return { 180, 0 };
        case kAudioChannelLabel_LeftSurroundDirect:   return { -90, 0 };
        case kAudioChannelLabel_RightSurroundDirect:  return { 90, 0 };
        case kAudioChannelLabel_RearSurroundLeft:     return { -150, 0 };
        case kAudioChannelLabel_RearSurroundRight:    return { 150, 0 };
        case kAudioChannelLabel_LeftWide:             return { -60, 0 };
        case kAudioChannelLabel_RightWide:            return { 60, 0 };
        case kAudioChannelLabel_TopCenterSurround:    return { 0, 90 };
        case kAudioChannelLabel_VerticalHeightLeft:   return { -30, 45 };
        case kAudioChannelLabel_VerticalHeightCenter: return { 0, 45 };
        case kAudioChannelLabel_VerticalHeightRight:  return { 30, 45 };
        case kAudioChannelLabel_TopBackLeft:          return { -150, 45 };
        case kAudioChannelLabel_TopBackCenter:        return { 180, 45 };
        case kAudioChannelLabel_TopBackRight:         return { 150, 45 };
        case kAudioChannelLabel_LeftTopMiddle:        return { -90, 45 };
        case kAudioChannelLabel_RightTopMiddle:       return { 90, 45 };
        case kAudioChannelLabel_LeftTopRear:          return { -135, 45 };
        case kAudioChannelLabel_CenterTopRear:        return { 180, 45 };
        case kAudioChannelLabel_RightTopRear:         return { 135, 45 };
        default:                                      return { 0, 0 };
    }
}

/// One horizontal ring of speakers (ear level or height).
struct SpeakerRing {
    int count = 0;
    int channel[kMaxChannels] = {};   // output channel index, sorted by azimuth
    float azimuth[kMaxChannels] = {}; // ascending
    bool frontal = false;             // no speakers behind the listener (stereo, LCR...)
    float frontalHalfWidth = 30.0f;   // widest |azimuth| of a frontal ring

    void clear() { count = 0; }

    void add(int ch, float az) {
        if (count >= kMaxChannels) { return; }
        channel[count] = ch;
        azimuth[count] = wrapDegrees(az);
        ++count;
    }

    void finalize() {
        // Insertion sort by azimuth (n <= 16).
        for (int i = 1; i < count; ++i) {
            for (int j = i; j > 0 && azimuth[j - 1] > azimuth[j]; --j) {
                std::swap(azimuth[j - 1], azimuth[j]);
                std::swap(channel[j - 1], channel[j]);
            }
        }
        // A ring is "frontal" when the biggest gap between neighbours exceeds 180°:
        // there is nothing to pan to behind the listener.
        float maxGap = 0.0f;
        for (int i = 0; i < count; ++i) {
            float next = (i + 1 < count) ? azimuth[i + 1] : azimuth[0] + 360.0f;
            maxGap = std::max(maxGap, next - azimuth[i]);
        }
        frontal = count < 3 || maxGap > 180.0f;
        frontalHalfWidth = 1.0f;
        for (int i = 0; i < count; ++i) {
            frontalHalfWidth = std::max(frontalHalfWidth, std::fabs(azimuth[i]));
        }
    }

    /// Adds constant-power gains for a source at `pos` into `gains` (indexed by output channel).
    void pan(Vec2 pos, float scale, float *gains) const {
        if (count == 0) { return; }
        if (count == 1) { gains[channel[0]] += scale; return; }

        if (frontal) {
            // Only left/right exists: project onto the x axis and pan across the front arc.
            float x = std::clamp(pos.x, -1.0f, 1.0f);
            panPair(x * frontalHalfWidth, scale, gains, /*wrap*/ false);
            return;
        }

        float r = std::sqrt(pos.x * pos.x + pos.y * pos.y);
        float focus = std::min(r, 1.0f);
        float az = (r > 1e-6f) ? std::atan2(pos.x, pos.y) / kDegToRad : 0.0f;

        // Power-preserving blend between a point source and an even spread.
        float directional[kMaxChannels] = {};
        panPair(az, 1.0f, directional, /*wrap*/ true);
        float diffusePower = (1.0f - focus) / float(count);
        for (int i = 0; i < count; ++i) {
            int ch = channel[i];
            float d = directional[ch];
            gains[ch] += scale * std::sqrt(focus * d * d + diffusePower);
        }
    }

private:
    void panPair(float az, float scale, float *gains, bool wrap) const {
        if (!wrap) {
            if (az <= azimuth[0]) { gains[channel[0]] += scale; return; }
            if (az >= azimuth[count - 1]) { gains[channel[count - 1]] += scale; return; }
            for (int i = 0; i + 1 < count; ++i) {
                if (az <= azimuth[i + 1]) {
                    float t = (az - azimuth[i]) / std::max(azimuth[i + 1] - azimuth[i], 1e-6f);
                    gains[channel[i]] += scale * std::cos(t * kPi * 0.5f);
                    gains[channel[i + 1]] += scale * std::sin(t * kPi * 0.5f);
                    return;
                }
            }
            return;
        }

        az = wrapDegrees(az);
        // Find the pair (lo, hi) that brackets az, going clockwise, with wrap-around.
        int lo = count - 1;
        for (int i = 0; i < count; ++i) {
            if (azimuth[i] <= az) { lo = i; }
        }
        if (az < azimuth[0]) { lo = count - 1; }
        int hi = (lo + 1) % count;
        float start = azimuth[lo];
        float span = azimuth[hi] - start;
        if (span <= 0.0f) { span += 360.0f; }
        float offset = az - start;
        if (offset < 0.0f) { offset += 360.0f; }
        float t = std::clamp(offset / span, 0.0f, 1.0f);
        gains[channel[lo]] += scale * std::cos(t * kPi * 0.5f);
        gains[channel[hi]] += scale * std::sin(t * kPi * 0.5f);
    }
};

/// A complete bus layout: per-channel positions plus the rings used for panning.
struct SpeakerLayout {
    int channelCount = 0;
    SpeakerPosition position[kMaxChannels] = {};
    AudioChannelLabel label[kMaxChannels] = {};
    SpeakerRing ear;
    SpeakerRing height;
    int lfeChannel = -1;
    int nonLFECount = 0;

    void configure(int count, const AudioChannelLabel *labels) {
        channelCount = std::clamp(count, 0, kMaxChannels);
        bool hasRearPair = false;
        for (int i = 0; i < channelCount; ++i) {
            if (labels[i] == kAudioChannelLabel_RearSurroundLeft || labels[i] == kAudioChannelLabel_RearSurroundRight) {
                hasRearPair = true;
            }
        }
        ear.clear();
        height.clear();
        lfeChannel = -1;
        nonLFECount = 0;
        for (int i = 0; i < channelCount; ++i) {
            label[i] = labels[i];
            position[i] = speakerPositionForLabel(labels[i], hasRearPair);
            if (position[i].isLFE) {
                if (lfeChannel < 0) { lfeChannel = i; }
                continue;
            }
            ++nonLFECount;
            if (position[i].elevation > 1.0f) {
                height.add(i, position[i].azimuth);
            } else {
                ear.add(i, position[i].azimuth);
            }
        }
        ear.finalize();
        height.finalize();
    }

    /// Pans a source into `gains`. Height sources use the height ring when there is one.
    void pan(Vec2 pos, bool elevated, float scale, float *gains) const {
        const SpeakerRing &ring = (elevated && height.count > 0) || ear.count == 0 ? height : ear;
        ring.pan(pos, scale, gains);
    }

    bool isFrontalOnly() const { return ear.count > 0 && ear.frontal && height.count == 0; }
};

} // namespace gyre
