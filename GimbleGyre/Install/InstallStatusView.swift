//
//  InstallStatusView.swift
//  GimbleGyre
//

#if os(macOS)
import SwiftUI

struct InstallStatusView: View {
    @Bindable var model: InstallModel
    @State private var confirmUninstall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !model.isInApplicationsFolder {
                notice(
                    "GimbleGyre is running from outside the Applications folder.",
                    detail: "The plug-in only stays installed while this copy exists. Moving or deleting it (or cleaning an Xcode build) removes the plug-in from Logic.",
                    action: ("Install to Applications", { Task { await model.installToApplications() } })
                )
            }

            if !model.otherRegistrations.isEmpty {
                notice(
                    "\(model.otherRegistrations.count) other copy\(model.otherRegistrations.count == 1 ? " is" : "ies are") registered.",
                    detail: model.otherRegistrations.map(\.path).joined(separator: "\n")
                        + "\nLogic may load any one of them. Remove the others so only this copy is used.",
                    action: ("Remove Other Copies", { Task { await model.removeOtherRegistrations() } })
                )
            }

            Divider()

            HStack {
                Text("In Logic Pro, if GimbleGyre isn't listed: Settings ▸ Plug-in Manager ▸ Reset & Rescan Selection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Show in Finder") { model.revealInFinder() }
                Button("Uninstall…", role: .destructive) { confirmUninstall = true }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
        .task { await model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        .confirmationDialog("Uninstall GimbleGyre?", isPresented: $confirmUninstall) {
            Button("Move to Trash", role: .destructive) { Task { await model.uninstall() } }
        } message: {
            Text("This removes the plug-in from Logic and every other host, moves the GimbleGyre app to the Trash and quits. Projects that use it will show it as missing.")
        }
        .alert("GimbleGyre", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.system(size: 30))
                .foregroundStyle(statusColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle).font(.headline)
                Text(statusDetail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRefreshing { ProgressView().controlSize(.small) }
            Toggle("Plug-in enabled", isOn: Binding(
                get: { model.isEnabled },
                set: { enabled in Task { await model.setEnabled(enabled) } }
            ))
            .toggleStyle(.switch)
            .disabled(model.ownRegistration == nil)
        }
    }

    private var statusSymbol: String {
        if !model.isInstalled { return model.isEnabled ? "hourglass" : "xmark.octagon.fill" }
        return "checkmark.seal.fill"
    }

    private var statusColor: Color {
        if model.isInstalled { return model.isInApplicationsFolder && model.otherRegistrations.isEmpty ? .green : .orange }
        return model.isEnabled ? .secondary : .red
    }

    private var statusTitle: String {
        if model.isInstalled { return "GimbleGyre is installed and available to Logic" }
        if model.ownRegistration != nil && !model.isEnabled { return "GimbleGyre is installed but disabled" }
        return "GimbleGyre isn't registered yet"
    }

    private var statusDetail: String {
        let version = model.componentVersion.map { "Version \($0)" } ?? model.ownRegistration.map { "Version \($0.version)" } ?? ""
        let location = model.appURL.deletingLastPathComponent().path
        return [version, "from \(location)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func notice(_ title: String, detail: String, action: (String, () -> Void)) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Button(action.0, action: action.1)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
    }
}
#endif
