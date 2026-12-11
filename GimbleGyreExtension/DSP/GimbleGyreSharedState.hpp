#pragma once

#include <atomic>

namespace gyre {

// Copy support is needed by Swift/C++ value interop. The live kernel is kept in
// place; copies load values atomically rather than copying atomic storage.
template <typename T> class AtomicValue {
    static_assert(std::atomic<T>::is_always_lock_free);
    std::atomic<T> value;
public:
    AtomicValue(T initial = {}) : value(initial) {}
    AtomicValue(const AtomicValue &other) : value(other.load()) {}
    AtomicValue &operator=(const AtomicValue &other) { return *this = other.load(); }
    AtomicValue &operator=(T next) { value.store(next, std::memory_order_relaxed); return *this; }
    T load() const { return value.load(std::memory_order_relaxed); }
    operator T() const { return load(); }
};

// Both sides make exactly one attempt. Audio never waits for the UI: a busy
// mailbox simply drops a display update. The UI keeps its last complete frame.
// All accesses to payload are protected, including its channel-layout metadata.
template <typename T> class SnapshotMailbox {
    mutable std::atomic_flag busy = ATOMIC_FLAG_INIT;
    T payload {};
public:
    SnapshotMailbox() = default;
    SnapshotMailbox(const SnapshotMailbox &other) { other.tryRead(payload); }
    SnapshotMailbox &operator=(const SnapshotMailbox &other) {
        T copy {};
        if (other.tryRead(copy)) { publish(copy); }
        return *this;
    }
    bool publish(const T &next) {
        if (busy.test_and_set(std::memory_order_acquire)) { return false; }
        payload = next;
        busy.clear(std::memory_order_release);
        return true;
    }
    bool tryRead(T &result) const {
        if (busy.test_and_set(std::memory_order_acquire)) { return false; }
        result = payload;
        busy.clear(std::memory_order_release);
        return true;
    }
};

} // namespace gyre
