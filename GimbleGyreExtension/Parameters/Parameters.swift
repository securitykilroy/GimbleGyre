//
//  Parameters.swift
//  GimbleGyreExtension
//
//  Created by Ric Messier on 12/8/26.
//

import Foundation
import AudioToolbox

enum GyreStrings {
    static let motions = ["Circle", "Ping-Pong", "Front/Back", "Figure-8", "Random"]
    static let directions = ["Clockwise", "Counter-clockwise"]
    static let syncModes = ["Free", "Sync"]
    /// Must match kDivisionBeats in GimbleGyreExtensionDSPKernel.hpp
    static let divisions = ["8 Bars", "4 Bars", "2 Bars", "1 Bar", "1/2", "1/2 T", "1/4 .", "1/4", "1/4 T", "1/8 .", "1/8", "1/8 T", "1/16"]
}

let GimbleGyreExtensionParameterSpecs = ParameterTreeSpec {
    ParameterGroupSpec(identifier: "global", name: "Global") {
        ParameterSpec(
            address: .motion,
            identifier: "motion",
            name: "Motion",
            units: .indexed,
            valueRange: 0...Float(GyreStrings.motions.count - 1),
            defaultValue: 0,
            valueStrings: GyreStrings.motions
        )
        ParameterSpec(
            address: .direction,
            identifier: "direction",
            name: "Direction",
            units: .indexed,
            valueRange: 0...1,
            defaultValue: 0,
            valueStrings: GyreStrings.directions
        )
        ParameterSpec(
            address: .syncMode,
            identifier: "syncMode",
            name: "Rate Mode",
            units: .indexed,
            valueRange: 0...1,
            defaultValue: 0,
            valueStrings: GyreStrings.syncModes
        )
        ParameterSpec(
            address: .rate,
            identifier: "rate",
            name: "Rate",
            units: .hertz,
            valueRange: 0.01...20,
            defaultValue: 0.25,
            flags: [.flag_IsWritable, .flag_IsReadable, .flag_DisplayLogarithmic]
        )
        ParameterSpec(
            address: .division,
            identifier: "division",
            name: "Sync Rate",
            units: .indexed,
            valueRange: 0...Float(GyreStrings.divisions.count - 1),
            defaultValue: 3,
            valueStrings: GyreStrings.divisions
        )
        ParameterSpec(
            address: .depth,
            identifier: "depth",
            name: "Depth",
            units: .percent,
            valueRange: 0...100,
            defaultValue: 100
        )
        ParameterSpec(
            address: .rotation,
            identifier: "rotation",
            name: "Rotation",
            units: .degrees,
            valueRange: -180...180,
            defaultValue: 0
        )
        ParameterSpec(
            address: .width,
            identifier: "width",
            name: "Stereo Width",
            units: .percent,
            valueRange: 0...100,
            defaultValue: 100
        )
        ParameterSpec(
            address: .mix,
            identifier: "mix",
            name: "Mix",
            units: .percent,
            valueRange: 0...100,
            defaultValue: 100
        )
    }
}

extension ParameterSpec {
    init(
        address: GimbleGyreExtensionParameterAddress,
        identifier: String,
        name: String,
        units: AudioUnitParameterUnit,
        valueRange: ClosedRange<AUValue>,
        defaultValue: AUValue,
        unitName: String? = nil,
        flags: AudioUnitParameterOptions = [AudioUnitParameterOptions.flag_IsWritable, AudioUnitParameterOptions.flag_IsReadable],
        valueStrings: [String]? = nil,
        dependentParameters: [NSNumber]? = nil
    ) {
        self.init(address: address.rawValue,
                  identifier: identifier,
                  name: name,
                  units: units,
                  valueRange: valueRange,
                  defaultValue: defaultValue,
                  unitName: unitName,
                  flags: flags,
                  valueStrings: valueStrings,
                  dependentParameters: dependentParameters)
    }
}
