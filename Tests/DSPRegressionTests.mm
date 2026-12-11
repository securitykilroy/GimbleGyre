#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <thread>
#include "GimbleGyreExtensionDSPKernel.hpp"

using Address = GimbleGyreExtensionParameterAddress;
static constexpr AudioChannelLabel labels[] = {
    kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center,
    kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround
};

static void configure(GimbleGyreExtensionDSPKernel &kernel, int count) {
    for (int i = 0; i < count; ++i) {
        kernel.setInputChannelLabel(i, labels[i]);
        kernel.setOutputChannelLabel(i, labels[i]);
    }
    kernel.initialize(count, count, 48000);
}

struct Buffers {
    std::array<std::array<float, 64>, 6> input {}, output {};
    std::array<const float *, 6> in;
    std::array<float *, 6> out;
    Buffers() {
        for (int ch = 0; ch < 6; ++ch) {
            input[ch].fill(float(ch + 1) * 0.1f);
            in[ch] = input[ch].data(); out[ch] = output[ch].data();
        }
    }
    void render(GimbleGyreExtensionDSPKernel &kernel, int count) {
        kernel.beginRender();
        kernel.process({in.data(), size_t(count)}, {out.data(), size_t(count)}, 0, 64);
        for (int ch = 0; ch < count; ++ch) {
            for (float value : output[ch]) { assert(std::isfinite(value)); }
        }
    }
};

static void dryBypassAndLFE() {
    for (int count : {2, 6}) {
        GimbleGyreExtensionDSPKernel kernel;
        configure(kernel, count);
        Buffers buffers;
        kernel.setParameter(Address::mix, 0);
        buffers.render(kernel, count);
        for (int ch = 0; ch < count; ++ch) { assert(buffers.input[ch] == buffers.output[ch]); }
        kernel.setParameter(Address::mix, 100);
        for (int i = 0; i < 100; ++i) { buffers.render(kernel, count); }
        if (count == 6) { assert(buffers.input[3] == buffers.output[3]); }
        kernel.setBypass(true);
        for (int i = 0; i < 200; ++i) { buffers.render(kernel, count); }
        for (int ch = 0; ch < count; ++ch) {
            for (int i = 0; i < 64; ++i) {
                assert(std::fabs(buffers.input[ch][i] - buffers.output[ch][i]) < 0.0001f);
            }
        }
    }
}

// Hold a reader inside a payload copy to prove publication fails promptly,
// rather than spinning or waiting for the UI to release the mailbox.
struct HeldCopy {
    static inline std::atomic<bool> hold {false}, entered {false};
    int value = 0;
    HeldCopy &operator=(const HeldCopy &other) {
        if (hold.load()) {
            entered.store(true);
            while (hold.load()) { std::this_thread::yield(); }
        }
        value = other.value;
        return *this;
    }
};
static void mailboxNeverWaits() {
    gyre::SnapshotMailbox<HeldCopy> mailbox;
    HeldCopy initial; initial.value = 42;
    assert(mailbox.publish(initial));
    HeldCopy::hold = true;
    std::thread reader([&] { HeldCopy copy; assert(mailbox.tryRead(copy)); assert(copy.value == 42); });
    while (!HeldCopy::entered.load()) { std::this_thread::yield(); }
    assert(!mailbox.publish(initial));
    HeldCopy skipped; assert(!mailbox.tryRead(skipped));
    HeldCopy::hold = false;
    reader.join();
    assert(mailbox.publish(initial));
}

static void concurrentRenderingAndSnapshots() {
    GimbleGyreExtensionDSPKernel kernel;
    configure(kernel, 2);
    std::atomic<bool> done {false};
    std::atomic<int> reads {0};
    std::thread ui([&] {
        while (!done.load()) {
            const auto frame = kernel.displaySnapshot();
            if (!frame.valid) { continue; }
            assert(frame.inputCount == 2 || frame.inputCount == 6);
            assert(frame.outputCount == frame.inputCount);
            assert(frame.sourceCount == 0 || frame.sourceCount == (frame.inputCount == 6 ? 5 : 2));
            for (int i = 0; i < frame.inputCount; ++i) {
                assert(frame.inputLabel(i) == labels[i]);
                assert(frame.outputLabel(i) == labels[i]);
            }
            for (int i = 0; i < frame.sourceCount; ++i) {
                assert(frame.sourceChannel(i) >= 0 && frame.sourceChannel(i) < frame.inputCount);
                assert(frame.inputLabel(frame.sourceChannel(i)) != kAudioChannelLabel_LFEScreen);
                assert(std::isfinite(frame.sourceX(i)) && std::isfinite(frame.sourceY(i)));
            }
            ++reads;
        }
    });
    std::thread parameters([&] {
        int i = 0;
        while (!done.load()) {
            kernel.setParameter(Address::motion, i % 5);
            kernel.setParameter(Address::direction, i % 2);
            kernel.setParameter(Address::syncMode, i % 2);
            kernel.setParameter(Address::rate, 0.1f + i % 20);
            kernel.setParameter(Address::division, i % 13);
            kernel.setParameter(Address::depth, i % 101);
            kernel.setParameter(Address::rotation, i % 360 - 180);
            kernel.setParameter(Address::width, i % 101);
            kernel.setParameter(Address::mix, i % 101);
            kernel.setBypass(i % 2);
            for (int address = 0; address <= 8; ++address) { assert(std::isfinite(kernel.getParameter(address))); }
            (void)kernel.isBypassed();
            ++i;
        }
    });
    Buffers buffers;
    for (int i = 0; i < 20000; ++i) {
        int count = (i / 100) % 2 == 0 ? 2 : 6;
        if (i % 100 == 0) { configure(kernel, count); }
        // Render automation and UI parameter updates may happen concurrently.
        AUParameterEvent event {};
        event.parameterAddress = Address::mix; event.value = 75;
        kernel.handleParameterEvent(0, event);
        buffers.render(kernel, count);
    }
    done = true;
    ui.join(); parameters.join();
    assert(reads > 0);
}

int main() {
    dryBypassAndLFE();
    mailboxNeverWaits();
    concurrentRenderingAndSnapshots();
    std::puts("PASS: dry/bypass identity, LFE, nonblocking mailbox, concurrent parameters/layout snapshots");
}
