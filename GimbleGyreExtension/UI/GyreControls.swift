//
//  GyreControls.swift
//  GimbleGyreExtension
//
//  Small SwiftUI controls bound to ObservableAUParameter, sending proper
//  touch / release automation events to the host.
//

import SwiftUI

extension ObservableAUParameter {
    /// Discrete value, set as a single touch-value-release gesture.
    var index: Int {
        get { Int(value.rounded()) }
        set {
            onEditingChanged(true)
            value = AUValue(newValue)
            onEditingChanged(false)
        }
    }
}

struct GyreSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(1.5)
                .foregroundStyle(GyreTheme.dim)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(GyreTheme.panel))
    }
}

struct MotionPicker: View {
    @Bindable var param: ObservableAUParameter
    private let symbols = ["arrow.clockwise.circle", "arrow.left.and.right", "arrow.up.and.down", "infinity", "scribble"]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(GyreStrings.motions.indices, id: \.self) { i in
                let selected = param.index == i
                Button {
                    param.index = i
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: symbols[i])
                            .font(.system(size: 16, weight: .medium))
                            .frame(height: 18)
                        Text(GyreStrings.motions[i])
                            .font(.system(size: 9, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7).fill(selected ? GyreTheme.accent.opacity(0.22) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? GyreTheme.accent : GyreTheme.line, lineWidth: 1))
                    .foregroundStyle(selected ? GyreTheme.accent : GyreTheme.text)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(GyreStrings.motions[i])
            }
        }
    }
}

struct DirectionPicker: View {
    @Bindable var param: ObservableAUParameter

    var body: some View {
        Picker("Direction", selection: $param.index) {
            Label("Clockwise", systemImage: "arrow.clockwise").tag(0)
            Label("Counter", systemImage: "arrow.counterclockwise").tag(1)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

struct SegmentedParameter: View {
    @Bindable var param: ObservableAUParameter
    let labels: [String]

    var body: some View {
        Picker(param.displayName, selection: $param.index) {
            ForEach(labels.indices, id: \.self) { Text(labels[$0]).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

struct DivisionPicker: View {
    @Bindable var param: ObservableAUParameter

    var body: some View {
        HStack {
            Text("One cycle every")
                .font(.system(size: 12))
            Spacer()
            Picker("Sync Rate", selection: $param.index) {
                ForEach(GyreStrings.divisions.indices, id: \.self) { Text(GyreStrings.divisions[$0]).tag($0) }
            }
            .labelsHidden()
            .frame(width: 110)
        }
    }
}

struct GyreSlider: View {
    @Bindable var param: ObservableAUParameter
    let title: String
    var logarithmic = false
    let format: (AUValue) -> String

    init(param: ObservableAUParameter, title: String, logarithmic: Bool = false, format: @escaping (AUValue) -> String) {
        self.param = param
        self.title = title
        self.logarithmic = logarithmic
        self.format = format
    }

    private var position: Binding<Double> {
        Binding(
            get: {
                let v = Double(param.value), lo = Double(param.min), hi = Double(param.max)
                if logarithmic { return log(max(v, lo) / lo) / log(hi / lo) }
                return (v - lo) / (hi - lo)
            },
            set: { t in
                let lo = Double(param.min), hi = Double(param.max)
                let v = logarithmic ? lo * pow(hi / lo, t) : lo + (hi - lo) * t
                param.value = AUValue(v)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                Text(format(param.value))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(GyreTheme.accent)
            }
            Slider(value: position, in: 0...1, onEditingChanged: param.onEditingChanged)
                .controlSize(.small)
                .accessibilityLabel(title)
        }
    }
}
