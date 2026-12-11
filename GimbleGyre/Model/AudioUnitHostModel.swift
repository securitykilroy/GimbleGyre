//
//  AudioUnitHostModel.swift
//  GimbleGyre
//
//  Created by Ric Messier on 12/8/26.
//

import SwiftUI
import CoreMIDI
import AudioToolbox
import AVFAudio

@MainActor
@Observable
class AudioUnitHostModel {
    /// The playback engine used to play audio.
    private let playEngine: any AudioUnitPlayback
    private(set) var isLoading = false
    private(set) var loadError: String?

    /// The model providing information about the current Audio Unit
    var viewModel = AudioUnitViewModel()

    var isPlaying: Bool { playEngine.isPlaying }
    
    var audioUnitCrashed = false

    /// Audio Component Description
    let type: String
    let subType: String
    let manufacturer: String

    let wantsAudio: Bool
    let wantsMIDI: Bool
    let isFreeRunning: Bool

    let auValString: String
    
    private let instanceInvalidationNotifcation = Notification.Name(String(kAudioComponentInstanceInvalidationNotification))

    var validationResult: AudioComponentValidationResult?
    var currentValidationData: String?
    
    init(type: String = "aufx", subType: String = "APAN", manufacturer: String = "WHAC",
         playEngine: (any AudioUnitPlayback)? = nil, automaticallyLoad: Bool = true) {
        self.playEngine = playEngine ?? SimplePlayEngine()
        self.type = type
        self.subType = subType
        self.manufacturer = manufacturer
        let wantsAudio = type.fourCharCode == kAudioUnitType_MusicEffect || type.fourCharCode == kAudioUnitType_Effect
        self.wantsAudio = wantsAudio

        let wantsMIDI = type.fourCharCode == kAudioUnitType_MIDIProcessor ||
        type.fourCharCode == kAudioUnitType_MusicDevice ||
        type.fourCharCode == kAudioUnitType_MusicEffect
        self.wantsMIDI = wantsMIDI

        let isFreeRunning = type.fourCharCode == kAudioUnitType_MIDIProcessor ||
        type.fourCharCode == kAudioUnitType_MusicDevice ||
        type.fourCharCode == kAudioUnitType_Generator
        self.isFreeRunning = isFreeRunning

        auValString = "\(type) \(subType) \(manufacturer)"

        setupNotifications()
        if automaticallyLoad { Task { await loadAudioUnit() } }
    }

    func loadAudioUnit() async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        audioUnitCrashed = false
        validationResult = nil
        currentValidationData = nil
        viewModel = AudioUnitViewModel(title: auValString, message: "Loading GimbleGyre…")
        defer { isLoading = false }

        do {
            let viewController = try await playEngine.initComponent(type: type, subType: subType, manufacturer: manufacturer)
            viewModel = AudioUnitViewModel(showAudioControls: wantsAudio,
                                          showMIDIContols: wantsMIDI,
                                          title: auValString,
                                          message: "Successfully loaded (\(auValString))",
                                          viewController: viewController)
            if isFreeRunning { playEngine.startPlaying() }
            if let audioUnit = playEngine.avAudioUnit {
                let (result, data) = await validateAU(audioUnit: audioUnit)
                validationResult = result
                currentValidationData = data
            }
        } catch {
            loadError = error.localizedDescription
            viewModel = AudioUnitViewModel(title: auValString, message: error.localizedDescription)
        }
    }

    private func setupNotifications() {
        let notificationName = Notification.Name(instanceInvalidationNotifcation.rawValue)
        NotificationCenter.default.addObserver(forName: notificationName, object: nil, queue: nil) { [weak self] notification in
            guard let self = self else { return }
            if let _ = notification.object as? AUAudioUnit {
                Task { @MainActor in
                    self.audioUnitCrashed = true
                }
            }
        }
    }
    
    private func validateAU(audioUnit: AVAudioUnit) async -> (AudioComponentValidationResult, String) {
        await withCheckedContinuation { continuation in
            let validationParameters: [String: Any] = ["ForceValidation": true]

            AudioComponentValidateWithResults(audioUnit.withAUAudioUnit { $0.component }, validationParameters as CFDictionary) { @Sendable result, output in
                let formattedOutput: String

                if let validationDict = output as? [String: Any],
                   let rawOutput = validationDict["Output"] as? [String] {
                    formattedOutput = rawOutput.joined(separator: "\n")
                } else {
                    formattedOutput = "Validation probably crashed"
                }

                print(formattedOutput)
                
                continuation.resume(returning: (result, formattedOutput))
            }
        }
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self, name: instanceInvalidationNotifcation, object: nil)
    }

    func startPlaying() {
        playEngine.startPlaying()
    }

    func stopPlaying() {
        playEngine.stopPlaying()
    }
}
