import AVFoundation
import Foundation
import Testing
#if os(macOS)
import AppKit
#else
import UIKit
#endif
@testable import GimbleGyre

@MainActor
struct GimbleGyreTests {
    @Test func missingRegistrationDoesNotInstantiate() async {
        var instantiated = false
        let loader = AudioUnitLoader(find: { _, _, _ in nil }, instantiate: { _ in
            instantiated = true
            throw StubError.failed
        })
        do {
            _ = try await loader.load(type: "aufx", subType: "APAN", manufacturer: "WHAC")
            Issue.record("Expected a recoverable registration error")
        } catch {
            #expect(error is AudioUnitLoader.LoadError)
            #expect(error.localizedDescription.contains("registered"))
            #expect(error.localizedDescription.contains("Retry"))
        }
        #expect(!instantiated)
    }

    @Test func instantiationFailurePreservesUnderlyingMessage() async {
        let loader = AudioUnitLoader(find: { _, _, _ in AudioComponentDescription() }, instantiate: { _ in
            throw StubError.failed
        })
        do {
            _ = try await loader.load(type: "aufx", subType: "APAN", manufacturer: "WHAC")
            Issue.record("Expected an instantiation error")
        } catch {
            #expect(error.localizedDescription.contains("Extension unavailable"))
        }
    }

    @Test func failedStartupCanRetrySuccessfully() async {
        let engine = StubPlayback()
        let model = AudioUnitHostModel(playEngine: engine, automaticallyLoad: false)
        await model.loadAudioUnit()
        #expect(model.loadError != nil)
        #expect(!model.isLoading)
        #expect(!model.viewModel.showAudioControls)
        #expect(model.viewModel.viewController == nil)
        #expect(!model.viewModel.message.contains("Successfully"))

        engine.failure = nil
        await model.loadAudioUnit()
        #expect(engine.attempts == 2)
        #expect(model.loadError == nil)
        #expect(!model.isLoading)
        #expect(model.viewModel.showAudioControls)
        #expect(model.viewModel.viewController === engine.controller)
    }

    @Test func failedReloadClearsPreviouslyLoadedUI() async {
        let engine = StubPlayback()
        engine.failure = nil
        let model = AudioUnitHostModel(playEngine: engine, automaticallyLoad: false)
        await model.loadAudioUnit()
        #expect(model.viewModel.viewController != nil)
        engine.failure = AudioUnitLoader.LoadError.instantiationFailed("Extension unavailable")
        await model.loadAudioUnit()
        #expect(model.viewModel.viewController == nil)
        #expect(!model.viewModel.showAudioControls)
        #expect(model.loadError?.contains("Extension unavailable") == true)
    }

    @Test func simultaneousRetriesAreCoalesced() async {
        let engine = StubPlayback()
        engine.suspend = true
        let model = AudioUnitHostModel(playEngine: engine, automaticallyLoad: false)
        let first = Task { await model.loadAudioUnit() }
        while engine.pending == nil { await Task.yield() }
        #expect(model.isLoading)
        await model.loadAudioUnit()
        #expect(engine.attempts == 1)
        engine.pending?.resume()
        await first.value
        #expect(!model.isLoading)
    }
}

private enum StubError: LocalizedError {
    case failed
    var errorDescription: String? { "Extension unavailable" }
}

@MainActor
private final class StubPlayback: AudioUnitPlayback {
    var isPlaying = false
    var avAudioUnit: AVAudioUnit? { nil }
    var failure: Error? = AudioUnitLoader.LoadError.notRegistered
    var attempts = 0
    var suspend = false
    var pending: CheckedContinuation<Void, Never>?
    let controller = ViewController(nibName: nil, bundle: nil)

    func initComponent(type: String, subType: String, manufacturer: String) async throws -> ViewController? {
        attempts += 1
        if suspend { await withCheckedContinuation { pending = $0 } }
        if let failure { throw failure }
        return controller
    }
    func startPlaying() { isPlaying = true }
    func stopPlaying() { isPlaying = false }
}
