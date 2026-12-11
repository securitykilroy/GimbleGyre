//
//  GimbleGyreExtensionMainView.swift
//  GimbleGyreExtension
//
//  Created by Ric Messier on 12/8/26.
//

import SwiftUI

enum GyreTheme {
    static let background = Color(red: 0.08, green: 0.09, blue: 0.11)
    static let panel = Color(red: 0.12, green: 0.13, blue: 0.16)
    static let line = Color(red: 0.28, green: 0.30, blue: 0.35)
    static let text = Color(red: 0.88, green: 0.90, blue: 0.93)
    static let dim = Color(red: 0.55, green: 0.58, blue: 0.64)
    static let speaker = Color(red: 0.62, green: 0.66, blue: 0.74)
    static let accent = Color(red: 0.25, green: 0.80, blue: 0.78)

    private static let sources: [Color] = [
        accent,
        Color(red: 1.00, green: 0.62, blue: 0.30),
        Color(red: 0.62, green: 0.55, blue: 1.00),
        Color(red: 0.98, green: 0.45, blue: 0.62),
        Color(red: 0.55, green: 0.85, blue: 0.40),
        Color(red: 0.98, green: 0.85, blue: 0.35)
    ]
    static func sourceColor(_ i: Int) -> Color { sources[i % sources.count] }
}

struct GimbleGyreExtensionMainView: View {
    var parameterTree: ObservableAUParameterGroup
    var snapshot: () -> GyreDisplaySnapshot

    private var motion: ObservableAUParameter { parameterTree.global.motion }
    private var direction: ObservableAUParameter { parameterTree.global.direction }
    private var sync: ObservableAUParameter { parameterTree.global.syncMode }
    private var rate: ObservableAUParameter { parameterTree.global.rate }
    private var division: ObservableAUParameter { parameterTree.global.division }
    private var depth: ObservableAUParameter { parameterTree.global.depth }
    private var rotation: ObservableAUParameter { parameterTree.global.rotation }
    private var width: ObservableAUParameter { parameterTree.global.width }
    private var mix: ObservableAUParameter { parameterTree.global.mix }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 6) {
                Text("GIMBLEGYRE")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(4)
                    .foregroundStyle(GyreTheme.accent)
                GyreFieldView(snapshot: snapshot)
            }
            .frame(minWidth: 300, maxWidth: .infinity)

            ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                GyreSection("Motion") {
                    MotionPicker(param: motion)
                    DirectionPicker(param: direction)
                }

                GyreSection("Speed") {
                    SegmentedParameter(param: sync, labels: GyreStrings.syncModes)
                    if sync.value >= 0.5 {
                        DivisionPicker(param: division)
                    } else {
                        GyreSlider(param: rate, title: "Rate", logarithmic: true) { GyreFormat.rate($0) }
                    }
                }

                GyreSection("Shape") {
                    GyreSlider(param: depth, title: "Depth") { String(format: "%.0f%%", $0) }
                    GyreSlider(param: rotation, title: "Rotation") { String(format: "%.0f°", $0) }
                    // Re-check the input format periodically: the host may change it after the UI opens.
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        let stereoIn = snapshot().inputIsStereo
                        GyreSlider(param: width, title: "Stereo Width") { String(format: "%.0f%%", $0) }
                            .disabled(!stereoIn)
                            .opacity(stereoIn ? 1 : 0.4)
                            .help("Only applies to stereo input: 0% sums to mono, 100% keeps L and R apart.")
                    }
                }

                GyreSection("Output") {
                    GyreSlider(param: mix, title: "Mix") { String(format: "%.0f%%", $0) }
                }
            }
            }
            .frame(width: 300)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GyreTheme.background)
        .foregroundStyle(GyreTheme.text)
        .tint(GyreTheme.accent)
        .environment(\.colorScheme, .dark)
    }
}
