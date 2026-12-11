import AVFoundation
import Foundation

/// Lookup and instantiation are separate so failure paths can be tested without
/// depending on the machine's plug-in registrations or launching an extension.
@MainActor
struct AudioUnitLoader {
    var find: (String, String, String) -> AudioComponentDescription? = { type, subtype, manufacturer in
        guard let type = type.fourCharCode, let subtype = subtype.fourCharCode,
              let manufacturer = manufacturer.fourCharCode else { return nil }
        let description = AudioComponentDescription(componentType: type, componentSubType: subtype,
            componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)
        return AVAudioUnitComponentManager.shared().components(matching: description).first?.audioComponentDescription
    }
    var instantiate: (AudioComponentDescription) async throws -> AVAudioUnit = {
        try await AVAudioUnit.instantiate(with: $0, options: .loadOutOfProcess)
    }

    func load(type: String, subType: String, manufacturer: String) async throws -> AVAudioUnit {
        guard let description = find(type, subType, manufacturer) else {
            throw LoadError.notRegistered
        }
        do {
            return try await instantiate(description)
        } catch {
            throw LoadError.instantiationFailed(error.localizedDescription)
        }
    }

    enum LoadError: LocalizedError {
        case notRegistered
        case instantiationFailed(String)

        var errorDescription: String? {
            switch self {
            case .notRegistered:
                return "GimbleGyre isn't registered or is disabled. Check the plug-in installation, enable it, then choose Retry."
            case .instantiationFailed(let detail):
                return "Couldn't load GimbleGyre: \(detail)"
            }
        }
    }
}

@MainActor
protocol AudioUnitPlayback: AnyObject {
    var isPlaying: Bool { get }
    var avAudioUnit: AVAudioUnit? { get }
    func initComponent(type: String, subType: String, manufacturer: String) async throws -> ViewController?
    func startPlaying()
    func stopPlaying()
}
