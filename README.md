# GimbleGyre

A surround-aware auto-panner Audio Unit (AUv3 effect) for macOS. GimbleGyre moves a sound around the room. It moves a mono or stereo source along a path through the speakers, and it rotates a whole surround mix as one field.

## Motions

| Motion | Moving a mono/stereo source | Rotating a surround field |
|---|---|---|
| **Circle** | Travels around the speaker ring | Spins the field |
| **Ping-Pong** | Sweeps left ↔ right across the front | Swings side to side |
| **Front/Back** | Travels straight through the room, front ↔ back | Turns to face the rear and back again |
| **Figure-8** | Loops through left and right lobes, crossing in the middle | Sways while nodding front/back |
| **Random** | Wanders smoothly between random points | Drifts to random angles |

Each motion depends only on the cycle position, so tempo-synced playback repeats exactly. The same song position always gives the same pan position, even with Random.

## Parameters

| Parameter | Range | Notes |
|---|---|---|
| Motion | Circle, Ping-Pong, Front/Back, Figure-8, Random | |
| Direction | Clockwise / Counter-clockwise | |
| Rate Mode | Free / Sync | Sync locks to the host's tempo and song position |
| Rate | 0.01 – 20 Hz | Free mode |
| Sync Rate | 8 bars … 1/16, including dotted and triplet values | Sync mode |
| Depth | 0 – 100 % | How far from the centre the motion reaches |
| Rotation | −180° – 180° | Rotates the whole path |
| Stereo Width | 0 – 100 % | Stereo input only. 0 % sums to mono, 100 % keeps L and R apart |
| Mix | 0 – 100 % | Dry/wet |

## Channel layouts

Supported input → output pairs:

- Mono → mono, stereo
- Stereo → stereo
- Mono or stereo → any of the surround layouts below
- Matching surround in and out: LCR, quad, 5.0, 5.1, 6.1/7.0, 7.1, 7.1.2, 7.1.4, 9.1.6

Speaker positions come from the host's channel layout, including Logic's Atmos layouts. Height channels pan on their own ring, and the LFE channel is passed straight through.

On a stereo output there are no speakers behind the listener, so only side-to-side movement can be heard. Some motions then sound alike.

## Building

Requirements: Xcode with the macOS 27 SDK. The deployment target is macOS 27.2.

1. Open `GimbleGyre.xcodeproj`.
2. Build and run the **GimbleGyre** scheme. The app contains the plug-in, and macOS registers the plug-in while the app is on disk.
3. For everyday use, keep the built app in `/Applications`.

The host app has three jobs:

- It shows whether the plug-in is installed and which copy of it is registered.
- It can uninstall the plug-in.
- It can play a test loop through the effect.

## Using it in Logic Pro

Insert **GimbleGyre** (listed under WasHere Associates) on a track with a surround output. If it isn't listed, go to **Settings ▸ Plug-in Manager** and choose **Reset & Rescan Selection**.

### Versioning

Logic caches Audio Units by their component version. This version is the `version` integer under `AudioComponents` in `GimbleGyreExtension/Info.plist`, and it is separate from the app's `MARKETING_VERSION`. Bump it whenever the plug-in changes so that Logic loads the new build. The integer packs major, minor and bugfix as `0xMMMMmmbb`. For example, `67073` = `0x00010601` = **1.6.1**.

## Tests

The DSP regression tests build and run the C++ kernel without Xcode's test runner:

```sh
bash Tests/run-dsp-tests.sh          # normal build
bash Tests/run-dsp-tests.sh --tsan   # with ThreadSanitizer
```

## Project layout

| Path | Contents |
|---|---|
| `GimbleGyreExtension/DSP/` | Real-time kernel (`GimbleGyreExtensionDSPKernel.hpp`), motions, speaker layouts and panner, lock-free shared state |
| `GimbleGyreExtension/Parameters/` | Parameter addresses and the parameter tree |
| `GimbleGyreExtension/UI/` | SwiftUI plug-in interface: field view and controls |
| `GimbleGyreExtension/Common/` | AUAudioUnit subclass, render helper, buffers |
| `GimbleGyre/` | Host app: install status, test playback |
| `Tests/` | DSP regression tests |

### A note on Swift ↔ C++ interop

The Swift audio unit holds the DSP kernel through an `UnsafeMutablePointer` rather than storing it as a plain `var`. That's because Swift copies a stored C++ object to call one of its `const` methods. A `const` setter would then change a temporary copy, and the render thread would never see the change. Keep calls going through `kernel.pointee`.
