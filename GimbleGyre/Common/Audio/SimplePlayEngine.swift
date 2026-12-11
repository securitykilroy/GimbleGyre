//
//  SimplePlayEngine.swift
//  GimbleGyre
//
//  Created by Ric Messier on 12/8/26.
//

import Foundation
import CoreAudioKit
import AVFoundation
@preconcurrency import AVFAudio

#if os(iOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Wraps and Audio Unit extension and provides helper functions.
extension AVAudioUnit {

    var wantsAudioInput: Bool {
        let componentType = withAUAudioUnit { $0.componentDescription.componentType }
        return componentType == kAudioUnitType_MusicEffect || componentType == kAudioUnitType_Effect
    }

    @MainActor
    fileprivate func loadAudioUnitViewController() async -> ViewController? {
        let viewController: ViewController? = await withCheckedContinuation { continuation in
            withAUAudioUnit { audioUnit in
                audioUnit.requestViewController { continuation.resume(returning: $0) }
            }
        }
        if let viewController { return viewController }

        // The AU has no custom UI: fall back to a generic parameter view.
        let genericViewController = AUGenericViewController()
        genericViewController.auAudioUnit = withAUAudioUnit { copy $0 }
        return genericViewController
    }
}

/// Manages the interaction with the AudioToolbox and AVFoundation frameworks.
@MainActor
@Observable
public class SimplePlayEngine: AudioUnitPlayback {
    private let loader = AudioUnitLoader()
    
    var avAudioUnit: AVAudioUnit?
    
    // Synchronizes starting/stopping the engine and scheduling file segments.
    private let stateChangeQueue = DispatchQueue(label: "com.example.apple-samplecode.StateChangeQueue")
    
    // Playback engine.
    private let engine = AVAudioEngine()
    
    // Engine's player node.
    private let player = AVAudioPlayerNode()
    
    // File to play.
    private var file: AVAudioFile?
    
    // Whether we are playing.
    private(set) var isPlaying = false
    
    // This block will be called every render cycle and will receive MIDI events
    private let midiOutBlock: AUMIDIOutputEventBlock = { sampleTime, cable, length, data in return noErr }
    
    // This block can be used to send MIDI UMP events to the Audio Unit
    var scheduleMIDIEventListBlock: AUMIDIEventListBlock? = nil
    
    // MARK: Initialization
    
    public init() {
        engine.attach(player)
        
        guard let fileURL = Bundle.main.url(forResource: "Synth", withExtension: "aif") else {
            fatalError("\"Synth.aif\" file not found.")
        }
        setPlayerFile(fileURL)
        
        engine.prepare()
    }
    
    private func setupMIDI() {
        if !MIDIManager.shared.setupPort(midiProtocol: MIDIProtocolID._2_0, receiveBlock: { [weak self] eventList, _ in
            if let scheduleMIDIEventListBlock = self?.scheduleMIDIEventListBlock {
                _ = scheduleMIDIEventListBlock(AUEventSampleTimeImmediate, 0, eventList)
            }
        }) {
            fatalError("Failed to setup Core MIDI")
        }
    }
    
    func initComponent(type: String, subType: String, manufacturer: String) async throws -> ViewController? {
        reset()
        let audioUnit = try await loader.load(type: type, subType: subType, manufacturer: manufacturer)
        connect(avAudioUnit: audioUnit)
        return await audioUnit.loadAudioUnitViewController()
    }

    private func setPlayerFile(_ fileURL: URL) {
        do {
            let file = try AVAudioFile(forReading: fileURL)
            self.file = file
            wire(player, to: engine.mainMixerNode, format: file.processingFormat)
        } catch {
            fatalError("Could not create AVAudioFile instance. error: \(error).")
        }
    }
    
    /// Connects two nodes, reporting a failure instead of silently leaving the graph unwired.
    private func wire(_ source: AVAudioNode, to destination: AVAudioNode, format: AVAudioFormat?) {
        do {
            try engine.connectNode(source, to: destination, format: format)
        } catch {
            print("Could not connect \(source) to \(destination). error: \(error).")
        }
    }

    private func setSessionActive(_ active: Bool) {
#if os(iOS) || os(visionOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(active)
        } catch {
            fatalError("Could not set Audio Session active \(active). error: \(error).")
        }
#endif
    }
    
    // MARK: Playback State
    
    public func startPlaying() {
        stateChangeQueue.sync {
            if !self.isPlaying { self.startPlayingInternal() }
        }
    }
    
    public func stopPlaying() {
        stateChangeQueue.sync {
            if self.isPlaying { self.stopPlayingInternal() }
        }
    }
    
    public func togglePlay() -> Bool {
        if isPlaying {
            stopPlaying()
        } else {
            startPlaying()
        }
        return isPlaying
    }
    
    private func startPlayingInternal() {
        guard let avAudioUnit = self.avAudioUnit else {
            return
        }
        
        // assumptions: we are protected by stateChangeQueue. we are not playing.
        setSessionActive(true)
        
        if avAudioUnit.wantsAudioInput {
            // Schedule buffers on the player.
            scheduleEffectLoop()
        }
        
        let hardwareFormat = engine.outputNode.outputFormat(forBus: 0)
        wire(engine.mainMixerNode, to: engine.outputNode, format: hardwareFormat)
        
        // Start the engine.
        do {
            try engine.start()
        } catch {
            isPlaying = false
            fatalError("Could not start engine. error: \(error).")
        }
        
        if avAudioUnit.wantsAudioInput {
            // Start the player.
            do {
                try player.playAudio()
            } catch {
                print("Could not start the player. error: \(error).")
            }
        }
        
        isPlaying = true
    }
    
    private func stopPlayingInternal() {
        guard let avAudioUnit = self.avAudioUnit else {
            return
        }
        
        if avAudioUnit.wantsAudioInput {
            player.stop()
        }
        engine.stop()
        isPlaying = false
        setSessionActive(false)
    }
    
    private func scheduleEffectLoop() {
        guard let file = file else {
            fatalError("`file` must not be nil in \(#function).")
        }
        
        Task {
            await player.scheduleFile(file, at: nil)
            if self.isPlaying {
                self.scheduleEffectLoop()
            }
        }
    }
    
    public func reset() {
        connect(avAudioUnit: nil)
    }

    public func connect(avAudioUnit: AVAudioUnit?, completion: @escaping (() -> Void) = {}) {
        let resumePlayback = isPlaying
        stopPlaying()
        if let previous = self.avAudioUnit {
            engine.disconnectNodeInput(engine.mainMixerNode)
            engine.detach(previous)
        }
        self.avAudioUnit = avAudioUnit
        scheduleMIDIEventListBlock = nil
        guard let avAudioUnit else {
            if let format = file?.processingFormat {
                wire(player, to: engine.mainMixerNode, format: format)
            }
            completion()
            return
        }

        // Internal function to resume playing and call the completion handler.
        func rewiringComplete() {
            scheduleMIDIEventListBlock = avAudioUnit.withAUAudioUnit { $0.scheduleMIDIEventListBlock }
            if scheduleMIDIEventListBlock != nil { setupMIDI() }
            if resumePlayback { startPlaying() }
            completion()
        }
        
        let hardwareFormat = engine.outputNode.outputFormat(forBus: 0)
        
        // Connect the main mixer -> output node
        wire(engine.mainMixerNode, to: engine.outputNode, format: hardwareFormat)
        
        avAudioUnit.withAUAudioUnit { auAudioUnit in
            if !auAudioUnit.midiOutputNames.isEmpty {
                auAudioUnit.midiOutputEventBlock = midiOutBlock
            }
        }
        
        // Attach the AVAudioUnit the graph.
        engine.attach(avAudioUnit)
        
        if avAudioUnit.wantsAudioInput {
            // Disconnect the player -> mixer.
            engine.disconnectNodeInput(engine.mainMixerNode)
            
            // Connect the player -> effect -> mixer.
            if let format = file?.processingFormat {
                wire(player, to: avAudioUnit, format: format)
                wire(avAudioUnit, to: engine.mainMixerNode, format: format)
            }
        } else {
            let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: hardwareFormat.sampleRate, channels: 2)
            wire(avAudioUnit, to: engine.mainMixerNode, format: stereoFormat)
        }
        rewiringComplete()
    }
}
