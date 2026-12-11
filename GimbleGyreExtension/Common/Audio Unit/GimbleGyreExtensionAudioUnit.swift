//
//  GimbleGyreExtensionAudioUnit.swift
//  GimbleGyreExtension
//
//  Created by Ric Messier on 12/8/26.
//

import AVFoundation

/// What the UI needs to draw the panning field.
struct GyreDisplaySnapshot {
    struct Speaker { var azimuth: Float; var elevation: Float; var isLFE: Bool; var name: String }
    struct Source { var x: Float; var y: Float; var name: String }

    var speakers: [Speaker] = []
    var sources: [Source] = []
    var frontalOnly = true
    var inputChannelCount = 2
    var inputIsStereo = true
    var inputIsField = false
    var cyclesPerSecond: Double = 0
}

public class GimbleGyreExtensionAudioUnit: AUAudioUnit, @unchecked Sendable
{
    static let maxChannels: AVAudioChannelCount = 16

    // C++ Objects
    //
    // The kernel lives behind a stable pointer instead of as a stored `var`. Swift
    // imports the kernel's `const` methods (setParameter, setBypass, getParameter...)
    // as non-mutating, and to call one on a stored C++ value it copies the whole
    // kernel and calls the method on the temporary. Every parameter change then landed
    // on a throwaway copy, so the render thread never saw it. Calls through `pointee`
    // run on the real object, and avoid Swift exclusivity checks between the host's
    // parameter thread and the UI's display timer.
    let kernel: UnsafeMutablePointer<GimbleGyreExtensionDSPKernel> = {
        let pointer = UnsafeMutablePointer<GimbleGyreExtensionDSPKernel>.allocate(capacity: 1)
        pointer.initialize(to: GimbleGyreExtensionDSPKernel())
        return pointer
    }()
    var processHelper: AUProcessHelper?
    var inputBus = BufferedInputBus()
    var outputBus = BufferedOutputBus()

    private var _inputBusses: AUAudioUnitBusArray!
    private var _outputBusses: AUAudioUnitBusArray!

    private var inputLabels: [AudioChannelLabel] = GyreChannelLayouts.defaultLabels(for: 2)
    private var outputLabels: [AudioChannelLabel] = GyreChannelLayouts.defaultLabels(for: 2)

    @objc override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try super.init(componentDescription: componentDescription, options: options)

        inputBus.initialize(format, Self.maxChannels)
        outputBus.initialize(format, Self.maxChannels)

        _inputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus.bus!])
        _outputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus.bus!])

        processHelper = AUProcessHelper(&kernel.pointee, &inputBus, &outputBus)

        // Configure a default stereo layout so the UI has something to draw before playback.
        applyLayouts(sampleRate: format.sampleRate)
    }

    deinit {
        processHelper = nil   // drops its reference to the kernel first
        kernel.deinitialize(count: 1)
        kernel.deallocate()
    }

    public override var inputBusses: AUAudioUnitBusArray {
        return _inputBusses
    }

    public override var outputBusses: AUAudioUnitBusArray {
        return _outputBusses
    }

    /// Input/output channel-count pairs offered to the host. Logic uses these to list the
    /// plug-in as Mono, Stereo, Mono->5.1, Stereo->5.1, 5.1, 7.1.4 and so on.
    public override var channelCapabilities: [NSNumber] {
        Self.channelPairs.flatMap { [NSNumber(value: $0.0), NSNumber(value: $0.1)] }
    }

    /// 1 mono, 2 stereo, 3 LCR, 4 quad, 5 5.0, 6 5.1, 7 6.1/7.0, 8 7.1, 10 7.1.2, 12 7.1.4, 16 9.1.6
    static let channelPairs: [(Int, Int)] = {
        var pairs = [(1, 1), (1, 2), (2, 2)]
        for n in [3, 4, 5, 6, 7, 8, 10, 12, 16] {
            pairs += [(1, n), (2, n), (n, n)]
        }
        return pairs
    }()

    static func supports(input: Int, output: Int) -> Bool {
        channelPairs.contains { $0.0 == input && $0.1 == output }
    }

    public override var maximumFramesToRender: AUAudioFrameCount {
        get {
            return kernel.pointee.maximumFramesToRender()
        }

        set {
            kernel.pointee.setMaximumFramesToRender(newValue)
        }
    }

    public override var shouldBypassEffect: Bool {
        get {
            return kernel.pointee.isBypassed()
        }

        set {
            kernel.pointee.setBypass(newValue)
        }
    }

    public override var canProcessInPlace: Bool { false }

    // MARK: - Rendering
    public override var internalRenderBlock: AUInternalRenderBlock {
        return processHelper!.internalRenderBlock()
    }

    public override func allocateRenderResources() throws {
        let inputFormat = inputBusses[0].format
        let outputFormat = outputBusses[0].format

        guard Self.supports(input: Int(inputFormat.channelCount), output: Int(outputFormat.channelCount)) else {
            setRenderResourcesAllocated(false)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported), userInfo: nil)
        }

        try super.allocateRenderResources()

        inputBus.allocateRenderResources(self.maximumFramesToRender)
        outputBus.allocateRenderResources(self.maximumFramesToRender)

        inputLabels = GyreChannelLayouts.labels(for: inputFormat)
        outputLabels = GyreChannelLayouts.labels(for: outputFormat)

        kernel.pointee.setMusicalContextBlock(self.musicalContextBlock)
        kernel.pointee.setTransportStateBlock(self.transportStateBlock)
        applyLayouts(sampleRate: outputFormat.sampleRate)

        processHelper?.setChannelCount(inputFormat.channelCount, outputFormat.channelCount)
    }

    public override func deallocateRenderResources() {
        kernel.pointee.deInitialize()
        inputBus.deallocateRenderResources()
        outputBus.deallocateRenderResources()
        super.deallocateRenderResources()
    }

    private func applyLayouts(sampleRate: Double) {
        for (i, label) in inputLabels.enumerated() { kernel.pointee.setInputChannelLabel(Int32(i), label) }
        for (i, label) in outputLabels.enumerated() { kernel.pointee.setOutputChannelLabel(Int32(i), label) }
        kernel.pointee.initialize(Int32(inputLabels.count), Int32(outputLabels.count), sampleRate)
    }

    // MARK: - Display

    @MainActor private var lastDisplaySnapshot = GyreDisplaySnapshot()

    @MainActor func displaySnapshot() -> GyreDisplaySnapshot {
        let frame = kernel.pointee.displaySnapshot()
        guard frame.valid else { return lastDisplaySnapshot }
        let inputLabels = (0..<Int(frame.inputCount)).map { frame.inputLabel(Int32($0)) }
        let outputLabels = (0..<Int(frame.outputCount)).map { frame.outputLabel(Int32($0)) }
        var snapshot = GyreDisplaySnapshot()
        let rears = outputLabels.contains(kAudioChannelLabel_RearSurroundLeft) || outputLabels.contains(kAudioChannelLabel_RearSurroundRight)
        snapshot.speakers = outputLabels.map { label in
            let p = GyreChannelLayouts.position(for: label, hasRearPair: rears)
            return .init(azimuth: p.azimuth, elevation: p.elevation, isLFE: p.isLFE, name: GyreChannelLayouts.shortName(for: label))
        }
        snapshot.frontalOnly = frame.frontalOnly

        let realInputs = inputLabels.filter { $0 != kAudioChannelLabel_LFEScreen && $0 != kAudioChannelLabel_LFE2 }
        snapshot.inputChannelCount = inputLabels.count
        snapshot.inputIsStereo = realInputs.count == 2
        snapshot.inputIsField = realInputs.count > 2

        let count = Int(frame.sourceCount)
        for i in 0..<count {
            let channel = Int(frame.sourceChannel(Int32(i)))
            let name = channel < inputLabels.count ? GyreChannelLayouts.shortName(for: inputLabels[channel]) : ""
            snapshot.sources.append(.init(x: frame.sourceX(Int32(i)), y: frame.sourceY(Int32(i)), name: name))
        }
        snapshot.cyclesPerSecond = frame.cyclesPerSecond
        lastDisplaySnapshot = snapshot
        return snapshot
    }

    // MARK: - Parameters

    public func setupParameterTree(_ parameterTree: AUParameterTree) {
        self.parameterTree = parameterTree

        // Set the Parameter default values before setting up the parameter callbacks
        for param in parameterTree.allParameters {
            kernel.pointee.setParameter(param.address, param.value)
        }

        setupParameterCallbacks()
    }

    private func setupParameterCallbacks() {
        parameterTree?.implementorValueObserver = { [weak self] param, value -> Void in
            self?.kernel.pointee.setParameter(param.address, value)
        }

        parameterTree?.implementorValueProvider = { [weak self] param in
            return self?.kernel.pointee.getParameter(param.address) ?? param.value
        }

        parameterTree?.implementorStringFromValueCallback = { param, valuePtr in
            let value = valuePtr?.pointee ?? param.value
            return GyreFormat.string(for: param, value: value)
        }
    }
}

// MARK: - Formatting

enum GyreFormat {
    static func string(for param: AUParameter, value: AUValue) -> String {
        switch param.unit {
        case .indexed:
            let strings = param.valueStrings ?? []
            let index = Int(value.rounded())
            return strings.indices.contains(index) ? strings[index] : "\(index)"
        case .percent:
            return String(format: "%.0f%%", value)
        case .degrees:
            return String(format: "%.0f°", value)
        case .hertz:
            return rate(value)
        default:
            return String(format: "%.2f", value)
        }
    }

    static func rate(_ hz: AUValue) -> String {
        if hz >= 1 { return String(format: "%.2f Hz", hz) }
        return String(format: "%.2f Hz · %.1f s", hz, 1 / max(hz, 0.0001))
    }
}

// MARK: - Channel layouts

enum GyreChannelLayouts {
    /// Channel labels for a bus format, expanding layout tags and bitmaps into per-channel labels.
    static func labels(for format: AVAudioFormat) -> [AudioChannelLabel] {
        let count = Int(format.channelCount)
        guard let layout = format.channelLayout else { return defaultLabels(for: count) }

        var labels = labels(from: layout.layout)
        if labels.count != count || labels.contains(where: { !isPositional($0) }) {
            labels = defaultLabels(for: count)
        }
        return labels
    }

    private static func labels(from layoutPtr: UnsafePointer<AudioChannelLayout>) -> [AudioChannelLabel] {
        let tag = layoutPtr.pointee.mChannelLayoutTag

        if tag == kAudioChannelLayoutTag_UseChannelDescriptions {
            return descriptions(of: layoutPtr)
        }

        var size: UInt32 = 0
        var status: OSStatus
        if tag == kAudioChannelLayoutTag_UseChannelBitmap {
            var bitmap = layoutPtr.pointee.mChannelBitmap
            status = AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForBitmap, UInt32(MemoryLayout<AudioChannelBitmap>.size), &bitmap, &size)
            guard status == noErr, size > 0 else { return [] }
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
            defer { buffer.deallocate() }
            status = AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForBitmap, UInt32(MemoryLayout<AudioChannelBitmap>.size), &bitmap, &size, buffer)
            guard status == noErr else { return [] }
            return descriptions(of: buffer.assumingMemoryBound(to: AudioChannelLayout.self))
        }

        var mutableTag = tag
        status = AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForTag, UInt32(MemoryLayout<AudioChannelLayoutTag>.size), &mutableTag, &size)
        guard status == noErr, size > 0 else { return [] }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
        defer { buffer.deallocate() }
        status = AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForTag, UInt32(MemoryLayout<AudioChannelLayoutTag>.size), &mutableTag, &size, buffer)
        guard status == noErr else { return [] }
        return descriptions(of: buffer.assumingMemoryBound(to: AudioChannelLayout.self))
    }

    private static func descriptions(of layoutPtr: UnsafePointer<AudioChannelLayout>) -> [AudioChannelLabel] {
        let n = Int(layoutPtr.pointee.mNumberChannelDescriptions)
        guard n > 0, let offset = MemoryLayout<AudioChannelLayout>.offset(of: \AudioChannelLayout.mChannelDescriptions) else { return [] }
        let first = UnsafeRawPointer(layoutPtr).advanced(by: offset).assumingMemoryBound(to: AudioChannelDescription.self)
        return (0..<n).map { first[$0].mChannelLabel }
    }

    private static func isPositional(_ label: AudioChannelLabel) -> Bool {
        label != kAudioChannelLabel_Unknown && label != kAudioChannelLabel_Unused && label < 100
    }

    static func defaultLabels(for count: Int) -> [AudioChannelLabel] {
        let L = kAudioChannelLabel_Left, R = kAudioChannelLabel_Right, C = kAudioChannelLabel_Center
        let LFE = kAudioChannelLabel_LFEScreen, Ls = kAudioChannelLabel_LeftSurround, Rs = kAudioChannelLabel_RightSurround
        let Rls = kAudioChannelLabel_RearSurroundLeft, Rrs = kAudioChannelLabel_RearSurroundRight
        let Cs = kAudioChannelLabel_CenterSurround
        let Vhl = kAudioChannelLabel_VerticalHeightLeft, Vhr = kAudioChannelLabel_VerticalHeightRight
        let Ltm = kAudioChannelLabel_LeftTopMiddle, Rtm = kAudioChannelLabel_RightTopMiddle
        let Ltr = kAudioChannelLabel_LeftTopRear, Rtr = kAudioChannelLabel_RightTopRear
        let Lw = kAudioChannelLabel_LeftWide, Rw = kAudioChannelLabel_RightWide

        switch count {
        case 1: return [kAudioChannelLabel_Mono]
        case 2: return [L, R]
        case 3: return [L, R, C]
        case 4: return [L, R, Ls, Rs]
        case 5: return [L, R, C, Ls, Rs]
        case 6: return [L, R, C, LFE, Ls, Rs]
        case 7: return [L, R, C, LFE, Ls, Rs, Cs]
        case 8: return [L, R, C, LFE, Ls, Rs, Rls, Rrs]
        case 10: return [L, R, C, LFE, Ls, Rs, Rls, Rrs, Ltm, Rtm]
        case 12: return [L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr]
        case 16: return [L, R, C, LFE, Ls, Rs, Rls, Rrs, Lw, Rw, Vhl, Vhr, Ltm, Rtm, Ltr, Rtr]
        default:
            let base: [AudioChannelLabel] = [L, R, C, LFE, Ls, Rs, Rls, Rrs, Lw, Rw, Vhl, Vhr, Ltm, Rtm, Ltr, Rtr]
            return Array(base.prefix(max(count, 0)))
        }
    }

    static func position(for label: AudioChannelLabel, hasRearPair: Bool) -> (azimuth: Float, elevation: Float, isLFE: Bool) {
        let p = gyre.speakerPositionForLabel(label, hasRearPair)
        return (p.azimuth, p.elevation, p.isLFE)
    }

    static func shortName(for label: AudioChannelLabel) -> String {
        switch label {
        case kAudioChannelLabel_Left: return "L"
        case kAudioChannelLabel_Right: return "R"
        case kAudioChannelLabel_Center: return "C"
        case kAudioChannelLabel_Mono: return "M"
        case kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LFE2: return "LFE"
        case kAudioChannelLabel_LeftSurround: return "Ls"
        case kAudioChannelLabel_RightSurround: return "Rs"
        case kAudioChannelLabel_LeftCenter: return "Lc"
        case kAudioChannelLabel_RightCenter: return "Rc"
        case kAudioChannelLabel_CenterSurround, kAudioChannelLabel_CenterSurroundDirect: return "Cs"
        case kAudioChannelLabel_LeftSurroundDirect: return "Lsd"
        case kAudioChannelLabel_RightSurroundDirect: return "Rsd"
        case kAudioChannelLabel_RearSurroundLeft: return "Lrs"
        case kAudioChannelLabel_RearSurroundRight: return "Rrs"
        case kAudioChannelLabel_LeftWide: return "Lw"
        case kAudioChannelLabel_RightWide: return "Rw"
        case kAudioChannelLabel_TopCenterSurround: return "Ts"
        case kAudioChannelLabel_VerticalHeightLeft: return "Ltf"
        case kAudioChannelLabel_VerticalHeightCenter: return "Ctf"
        case kAudioChannelLabel_VerticalHeightRight: return "Rtf"
        case kAudioChannelLabel_TopBackLeft: return "Ltb"
        case kAudioChannelLabel_TopBackCenter: return "Ctb"
        case kAudioChannelLabel_TopBackRight: return "Rtb"
        case kAudioChannelLabel_LeftTopMiddle: return "Ltm"
        case kAudioChannelLabel_RightTopMiddle: return "Rtm"
        case kAudioChannelLabel_LeftTopRear: return "Ltr"
        case kAudioChannelLabel_CenterTopRear: return "Ctr"
        case kAudioChannelLabel_RightTopRear: return "Rtr"
        default: return "?"
        }
    }
}
