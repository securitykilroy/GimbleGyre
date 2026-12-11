//
//  GimbleGyreExtensionDSPKernel.hpp
//  GimbleGyreExtension
//
//  Created by Ric Messier on 12/8/26.
//
//  Auto-panner kernel. Every block of kControlInterval samples it works out
//  where each input channel should be (from the motion), turns that into an
//  input x output gain matrix, and then per sample glides the live matrix
//  toward it and mixes. Works for any input/output channel counts up to
//  gyre::kMaxChannels, and never allocates on the render thread.
//

#pragma once

#import <AudioToolbox/AudioToolbox.h>
#import <algorithm>
#import <span>
#import <cmath>

#import "GimbleGyreExtensionParameterAddresses.h"
#import "GimbleGyreSpeakerLayout.hpp"
#import "GimbleGyreMotion.hpp"
#import "GimbleGyreSharedState.hpp"

// A value copy of one complete display frame, including its routing metadata.
struct GyreKernelDisplaySnapshot {
    bool valid = false;
    int inputCount = 0, outputCount = 0, sourceCount = 0;
    bool frontalOnly = true;
    double cyclesPerSecond = 0;
    AudioChannelLabel inputLabels[gyre::kMaxChannels] = {};
    AudioChannelLabel outputLabels[gyre::kMaxChannels] = {};
    float x[gyre::kMaxChannels] = {}, y[gyre::kMaxChannels] = {};
    int channel[gyre::kMaxChannels] = {};
    AudioChannelLabel inputLabel(int i) const { return inputLabels[i]; }
    AudioChannelLabel outputLabel(int i) const { return outputLabels[i]; }
    float sourceX(int i) const { return x[i]; }
    float sourceY(int i) const { return y[i]; }
    int sourceChannel(int i) const { return channel[i]; }
};

/*
 GimbleGyreExtensionDSPKernel
 As a non-ObjC class, this is safe to use from render thread.
 */
class GimbleGyreExtensionDSPKernel {
public:
    static constexpr int kMaxChannels = gyre::kMaxChannels;
    static constexpr int kControlInterval = 32;
    static constexpr int kDivisionCount = 13;

    // MARK: - Setup (main thread, before rendering)

    void setInputChannelLabel(int channel, AudioChannelLabel label) {
        if (channel >= 0 && channel < kMaxChannels) { mInputLabels[channel] = label; }
    }

    void setOutputChannelLabel(int channel, AudioChannelLabel label) {
        if (channel >= 0 && channel < kMaxChannels) { mOutputLabels[channel] = label; }
    }

    void initialize(int inputChannelCount, int outputChannelCount, double inSampleRate) {
        mSampleRate = inSampleRate;
        mInputCount = std::clamp(inputChannelCount, 0, kMaxChannels);
        mOutputCount = std::clamp(outputChannelCount, 0, kMaxChannels);
        mInput.configure(mInputCount, mInputLabels);
        mOutput.configure(mOutputCount, mOutputLabels);
        mSmoothing = float(1.0 - std::exp(-1.0 / (0.005 * mSampleRate))); // ~5 ms glide
        mCycles = 0.0;
        mControlCountdown = 0;
        mSnapGains = true;
        buildDryMatrix();
        mRenderDisplay = {};
        mRenderDisplay.valid = true;
        mRenderDisplay.inputCount = mInputCount;
        mRenderDisplay.outputCount = mOutputCount;
        mRenderDisplay.frontalOnly = mOutput.isFrontalOnly();
        std::copy_n(mInputLabels, mInputCount, mRenderDisplay.inputLabels);
        std::copy_n(mOutputLabels, mOutputCount, mRenderDisplay.outputLabels);
        mDisplayMailbox.publish(mRenderDisplay);
    }

    void deInitialize() {
    }

    // MARK: - Bypass
    bool isBypassed() const {
        return mBypassed;
    }

    void setBypass(bool shouldBypass) const {
        mBypassed = shouldBypass;
    }

    // MARK: - Parameter Getter / Setter
    void setParameter(AUParameterAddress address, AUValue value) const {
        switch (address) {
            case GimbleGyreExtensionParameterAddress::motion:
                mMotion = std::clamp(int(std::lround(value)), 0, 4);
                break;
            case GimbleGyreExtensionParameterAddress::direction:
                mDirection = std::clamp(int(std::lround(value)), 0, 1);
                break;
            case GimbleGyreExtensionParameterAddress::syncMode:
                mSync = value >= 0.5f;
                break;
            case GimbleGyreExtensionParameterAddress::rate:
                mRate = std::clamp(value, 0.001f, 100.0f);
                break;
            case GimbleGyreExtensionParameterAddress::division:
                mDivision = std::clamp(int(std::lround(value)), 0, kDivisionCount - 1);
                break;
            case GimbleGyreExtensionParameterAddress::depth:
                mDepth = std::clamp(value, 0.0f, 100.0f);
                break;
            case GimbleGyreExtensionParameterAddress::rotation:
                mRotation = value;
                break;
            case GimbleGyreExtensionParameterAddress::width:
                mWidth = std::clamp(value, 0.0f, 100.0f);
                break;
            case GimbleGyreExtensionParameterAddress::mix:
                mMix = std::clamp(value, 0.0f, 100.0f);
                break;
        }
    }

    AUValue getParameter(AUParameterAddress address) const {
        switch (address) {
            case GimbleGyreExtensionParameterAddress::motion:    return AUValue(mMotion);
            case GimbleGyreExtensionParameterAddress::direction: return AUValue(mDirection);
            case GimbleGyreExtensionParameterAddress::syncMode:      return mSync ? 1.0f : 0.0f;
            case GimbleGyreExtensionParameterAddress::rate:      return mRate;
            case GimbleGyreExtensionParameterAddress::division:  return AUValue(mDivision);
            case GimbleGyreExtensionParameterAddress::depth:     return mDepth;
            case GimbleGyreExtensionParameterAddress::rotation:  return mRotation;
            case GimbleGyreExtensionParameterAddress::width:     return mWidth;
            case GimbleGyreExtensionParameterAddress::mix:       return mMix;
            default: return 0.f;
        }
    }

    // MARK: - Max Frames
    AUAudioFrameCount maximumFramesToRender() const {
        return mMaxFramesToRender;
    }

    void setMaximumFramesToRender(const AUAudioFrameCount &maxFrames) const {
        mMaxFramesToRender = maxFrames;
    }

    // MARK: - Host context
    void setMusicalContextBlock(AUHostMusicalContextBlock contextBlock) {
        mMusicalContextBlock = contextBlock;
    }

    void setTransportStateBlock(AUHostTransportStateBlock transportBlock) {
        mTransportStateBlock = transportBlock;
    }

    /// Called once at the start of every render call (before any events/segments).
    /// Reads tempo and song position so tempo-synced motion lines up with the host.
    void beginRender() {
        mHostTempo = 120.0;
        mBeatsPerBar = 4.0;
        bool haveBeat = false;
        double beatPosition = 0.0;

        if (mMusicalContextBlock) {
            double tempo = 0.0, numerator = 0.0, downbeat = 0.0;
            NSInteger denominator = 0, offsetToNextBeat = 0;
            if (mMusicalContextBlock(&tempo, &numerator, &denominator, &beatPosition, &offsetToNextBeat, &downbeat)) {
                if (tempo > 1.0) { mHostTempo = tempo; }
                if (numerator > 0.0 && denominator > 0) { mBeatsPerBar = numerator * 4.0 / double(denominator); }
                haveBeat = true;
            }
        }

        bool playing = false;
        if (mTransportStateBlock) {
            AUHostTransportStateFlags flags = 0;
            if (mTransportStateBlock(&flags, nullptr, nullptr, nullptr)) {
                playing = (flags & AUHostTransportStateMoving) != 0;
            }
        }

        if (mSync && playing && haveBeat) {
            // Lock phase to the song position: same bar, same pan position, every time.
            mCycles = beatPosition / beatsPerCycle() * directionSign();
        }
    }

    // Returns an invalid frame on contention; the UI retains its previous frame.
    GyreKernelDisplaySnapshot displaySnapshot() const {
        GyreKernelDisplaySnapshot snapshot;
        mDisplayMailbox.tryRead(snapshot);
        return snapshot;
    }

    /**
     MARK: - Internal Process
     */
    void process(std::span<float const*> inputBuffers, std::span<float *> outputBuffers, AUEventSampleTime bufferStartTime, AUAudioFrameCount frameCount) {
        const int nIn = std::min<int>(int(inputBuffers.size()), mInputCount);
        const int nOut = std::min<int>(int(outputBuffers.size()), mOutputCount);

        for (UInt32 frame = 0; frame < frameCount; ++frame) {
            if (mControlCountdown <= 0) {
                updateTargets();
                mControlCountdown = kControlInterval;
            }
            --mControlCountdown;
            mCycles += mCycleIncrement;

            // Read every input first so processing in place is safe.
            float x[kMaxChannels];
            for (int i = 0; i < nIn; ++i) { x[i] = inputBuffers[i][frame]; }

            for (int o = 0; o < nOut; ++o) {
                float acc = 0.0f;
                for (int i = 0; i < nIn; ++i) {
                    float &g = mGain[i][o];
                    g += (mTarget[i][o] - g) * mSmoothing;
                    acc += g * x[i];
                }
                outputBuffers[o][frame] = acc;
            }
        }

        // Any output channels we don't know about stay silent.
        for (size_t o = size_t(nOut); o < outputBuffers.size(); ++o) {
            std::fill_n(outputBuffers[o], frameCount, 0.0f);
        }
    }

    void handleOneEvent(AUEventSampleTime now, AURenderEvent const *event) {
        switch (event->head.eventType) {
            case AURenderEventParameter:
            case AURenderEventParameterRamp: {
                handleParameterEvent(now, event->parameter);
                break;
            }

            default:
                break;
        }
    }

    void handleParameterEvent(AUEventSampleTime now, AUParameterEvent const& parameterEvent) {
        setParameter(parameterEvent.parameterAddress, parameterEvent.value);
    }

private:
    // Quarter-note beats per cycle; negative values are bars. Must match GyreStrings.divisions.
    static constexpr double kDivisionBeats[kDivisionCount] = {
        -8.0, -4.0, -2.0, -1.0,          // bars
        2.0, 4.0 / 3.0, 1.5, 1.0, 2.0 / 3.0, 0.75, 0.5, 1.0 / 3.0, 0.25
    };

    double beatsPerCycle() const {
        double b = kDivisionBeats[mDivision];
        return b < 0.0 ? -b * mBeatsPerBar : b;
    }

    double directionSign() const { return mDirection == 0 ? 1.0 : -1.0; }

    double cyclesPerSecond() const {
        if (mSync) { return (mHostTempo / 60.0) / beatsPerCycle(); }
        return mRate;
    }

    void clearMatrix(float m[kMaxChannels][kMaxChannels]) {
        for (int i = 0; i < kMaxChannels; ++i) {
            for (int o = 0; o < kMaxChannels; ++o) { m[i][o] = 0.0f; }
        }
    }

    /// Dry = each input channel sent to the matching output speaker, or panned to its
    /// nominal position when the output has no such speaker (e.g. mono into stereo).
    void buildDryMatrix() {
        clearMatrix(mDry);
        for (int i = 0; i < mInputCount; ++i) {
            const auto &pos = mInput.position[i];
            if (pos.isLFE) {
                if (mOutput.lfeChannel >= 0) { mDry[i][mOutput.lfeChannel] = 1.0f; }
                continue;
            }
            int match = -1;
            for (int o = 0; o < mOutputCount; ++o) {
                if (mOutputLabels[o] == mInputLabels[i] && !mOutput.position[o].isLFE) { match = o; break; }
            }
            if (match >= 0) {
                mDry[i][match] = 1.0f;
            } else {
                mOutput.pan(gyre::vecFromAzimuth(pos.azimuth), pos.elevation > 1.0f, 1.0f, mDry[i]);
            }
        }
    }

    void updateTargets() {
        double cps = cyclesPerSecond();
        mCycleIncrement = cps / mSampleRate * directionSign();
        mRenderDisplay.cyclesPerSecond = cps;

        const float depth = mDepth * 0.01f;
        const float width = mWidth * 0.01f;
        const float mix = mBypassed ? 0.0f : mMix * 0.01f;

        gyre::MotionState state = gyre::evaluateMotion(gyre::Motion(mMotion.load()), mCycles, depth, mRotation);

        // Field mode: more than two real input channels, rotate the whole field.
        const bool fieldMode = mInput.nonLFECount > 2;
        const bool frontalOut = mOutput.isFrontalOnly();
        const gyre::Vec2 lateral = frontalOut ? gyre::Vec2{ 1.0f, 0.0f }
                                              : gyre::vecFromAzimuth(90.0f + mRotation);

        clearMatrix(mWet);
        int shown = 0;
        for (int i = 0; i < mInputCount; ++i) {
            const auto &pos = mInput.position[i];
            if (pos.isLFE) {
                if (mOutput.lfeChannel >= 0) { mWet[i][mOutput.lfeChannel] = 1.0f; }
                continue;
            }

            gyre::Vec2 q;
            float scale = 1.0f;
            if (fieldMode) {
                q = gyre::vecFromAzimuth(pos.azimuth + state.fieldAngle, state.fieldFocus);
            } else if (mInput.nonLFECount == 1) {
                q = state.point;
            } else {
                // Stereo pair: keep L and R either side of the moving point.
                float side = pos.azimuth < 0.0f ? -1.0f : (pos.azimuth > 0.0f ? 1.0f : 0.0f);
                float spread = frontalOut ? width : 0.5f * width;
                q = { state.point.x + side * spread * lateral.x, state.point.y + side * spread * lateral.y };
                float len = std::sqrt(q.x * q.x + q.y * q.y);
                if (!frontalOut && len > 1.0f) { q.x /= len; q.y /= len; }
                // Summing a correlated pair to one spot needs ~-3 dB.
                scale = 0.7071f + 0.2929f * width;
            }
            mOutput.pan(q, pos.elevation > 1.0f, scale, mWet[i]);

            if (shown < kMaxChannels) {
                mRenderDisplay.x[shown] = frontalOut ? std::clamp(q.x, -1.0f, 1.0f) : q.x;
                mRenderDisplay.y[shown] = q.y;
                mRenderDisplay.channel[shown] = i;
                ++shown;
            }
        }
        mRenderDisplay.sourceCount = shown;
        mDisplayMailbox.publish(mRenderDisplay);

        for (int i = 0; i < mInputCount; ++i) {
            for (int o = 0; o < mOutputCount; ++o) {
                mTarget[i][o] = mDry[i][o] + (mWet[i][o] - mDry[i][o]) * mix;
                if (mSnapGains) { mGain[i][o] = mTarget[i][o]; }
            }
        }
        mSnapGains = false;
    }

    // MARK: Member Variables
    AUHostMusicalContextBlock mMusicalContextBlock = nullptr;
    AUHostTransportStateBlock mTransportStateBlock = nullptr;

    double mSampleRate = 44100.0;
    mutable gyre::AtomicValue<bool> mBypassed = false;
    mutable gyre::AtomicValue<AUAudioFrameCount> mMaxFramesToRender = 1024;

    // Parameters
    mutable gyre::AtomicValue<int> mMotion = 0;
    mutable gyre::AtomicValue<int> mDirection = 0;
    mutable gyre::AtomicValue<bool> mSync = false;
    mutable gyre::AtomicValue<float> mRate = 0.25f;
    mutable gyre::AtomicValue<int> mDivision = 3;
    mutable gyre::AtomicValue<float> mDepth = 100.0f;
    mutable gyre::AtomicValue<float> mRotation = 0.0f;
    mutable gyre::AtomicValue<float> mWidth = 100.0f;
    mutable gyre::AtomicValue<float> mMix = 100.0f;

    // Layout
    int mInputCount = 0;
    int mOutputCount = 0;
    AudioChannelLabel mInputLabels[kMaxChannels] = {};
    AudioChannelLabel mOutputLabels[kMaxChannels] = {};
    gyre::SpeakerLayout mInput;
    gyre::SpeakerLayout mOutput;

    // Motion
    double mCycles = 0.0;
    double mCycleIncrement = 0.0;
    double mHostTempo = 120.0;
    double mBeatsPerBar = 4.0;
    int mControlCountdown = 0;

    // Gains, indexed [input][output]
    float mDry[kMaxChannels][kMaxChannels] = {};
    float mWet[kMaxChannels][kMaxChannels] = {};
    float mTarget[kMaxChannels][kMaxChannels] = {};
    float mGain[kMaxChannels][kMaxChannels] = {};
    float mSmoothing = 0.01f;
    bool mSnapGains = true;

    // mRenderDisplay is owned by rendering/resource setup; only the mailbox is shared.
    GyreKernelDisplaySnapshot mRenderDisplay;
    gyre::SnapshotMailbox<GyreKernelDisplaySnapshot> mDisplayMailbox;
};
