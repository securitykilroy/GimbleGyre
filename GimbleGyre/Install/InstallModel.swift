//
//  InstallModel.swift
//  GimbleGyre
//
//  Reports and manages the plug-in's installation. An AUv3 plug-in has no
//  installer: macOS registers the extension inside this app while the app is
//  on disk. So "install" means "keep the app in /Applications", "uninstall"
//  means "trash the app", and enable/disable is a system election made with
//  pluginkit. Requires the app (not the extension) to be unsandboxed.
//

#if os(macOS)
import AppKit
import AVFoundation
import Observation

@Observable
@MainActor
final class InstallModel {
    struct Registration: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let version: String
        /// pluginkit election: "+" use, "-" ignore, " " default (enabled), "=" superseded
        let election: Character
        var isEnabled: Bool { election != "-" }
    }

    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCC("APAN"),
        componentManufacturer: fourCC("WHAC"),
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private(set) var registrations: [Registration] = []
    private(set) var componentVersion: String?
    private(set) var isRefreshing = false
    var errorMessage: String?

    let extensionID = (Bundle.main.bundleIdentifier ?? "com.washere.GimbleGyre") + ".GimbleGyreExtension"
    let appURL = Bundle.main.bundleURL
    var extensionURL: URL {
        (Bundle.main.builtInPlugInsURL ?? appURL.appendingPathComponent("Contents/PlugIns"))
            .appendingPathComponent("GimbleGyreExtension.appex")
    }

    // MARK: - Derived state

    /// The registration belonging to this copy of the app.
    var ownRegistration: Registration? {
        registrations.first { samePath($0.path, extensionURL.path) }
    }

    /// Registrations from other copies of the app (old builds, Downloads, Xcode build folders).
    var otherRegistrations: [Registration] {
        registrations.filter { !samePath($0.path, extensionURL.path) }
    }

    var isInstalled: Bool { ownRegistration != nil && componentVersion != nil }
    var isEnabled: Bool { ownRegistration?.isEnabled ?? false }

    var isInApplicationsFolder: Bool {
        let path = appURL.resolvingSymlinksInPath().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    // MARK: - Actions

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }

        let output = await Self.run(["-m", "-A", "-D", "-v", "-i", extensionID]).output
        registrations = Self.parseRegistrations(output)

        let components = AVAudioUnitComponentManager.shared().components(matching: Self.componentDescription)
        componentVersion = components.first?.versionString
    }

    func setEnabled(_ enabled: Bool) async {
        let result = await Self.run(["-e", enabled ? "use" : "ignore", "-i", extensionID])
        if result.status != 0 { errorMessage = "Couldn't \(enabled ? "enable" : "disable") the plug-in.\n\(result.output)" }
        await refresh()
    }

    /// Unregisters other copies so hosts only ever see this one.
    func removeOtherRegistrations() async {
        for registration in otherRegistrations {
            _ = await Self.run(["-r", registration.path])
        }
        await refresh()
    }

    /// Copies the app into /Applications, retires this copy's registration and relaunches from there.
    func installToApplications() async {
        let destination = URL(fileURLWithPath: "/Applications").appendingPathComponent(appURL.lastPathComponent)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destination.path) {
                _ = await Self.run(["-r", destination.appendingPathComponent("Contents/PlugIns/GimbleGyreExtension.appex").path])
                try await NSWorkspace.shared.recycle([destination])
            }
            try fm.copyItem(at: appURL, to: destination)
        } catch {
            errorMessage = "Couldn't copy GimbleGyre to /Applications: \(error.localizedDescription)"
            return
        }

        _ = await Self.run(["-r", extensionURL.path])
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: destination, configuration: configuration)
            NSApp.terminate(nil)
        } catch {
            errorMessage = "Copied to /Applications, but couldn't open it: \(error.localizedDescription)"
        }
    }

    /// Unregisters the plug-in, moves this app to the Trash and quits.
    func uninstall() async {
        _ = await Self.run(["-r", extensionURL.path])
        do {
            try await NSWorkspace.shared.recycle([appURL])
            NSApp.terminate(nil)
        } catch {
            errorMessage = "Couldn't move GimbleGyre to the Trash: \(error.localizedDescription)"
            await refresh()
        }
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([appURL])
    }

    // MARK: - Helpers

    private func samePath(_ a: String, _ b: String) -> Bool {
        URL(fileURLWithPath: a).resolvingSymlinksInPath().standardizedFileURL.path
            == URL(fileURLWithPath: b).resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Parses `pluginkit -m -v` lines: "<election>    <id>(<version>)\t<uuid>\t<date>\t<path>"
    nonisolated static func parseRegistrations(_ output: String) -> [Registration] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 4, let path = fields.last.map(String.init), path.hasSuffix(".appex") else { return nil }
            let head = fields[0]
            let election = head.first ?? " "
            var version = ""
            if let open = head.firstIndex(of: "("), let close = head.lastIndex(of: ")"), open < close {
                version = String(head[head.index(after: open)..<close])
            }
            return Registration(path: path, version: version, election: election)
        }
    }

    nonisolated static func run(_ arguments: [String]) async -> (status: Int32, output: String) {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                return (-1, error.localizedDescription)
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}

private func fourCC(_ s: String) -> FourCharCode {
    s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
}
#endif
