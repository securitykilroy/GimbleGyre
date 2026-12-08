//
//  GimbleGyreExtensionMainView.swift
//  GimbleGyreExtension
//
//  Created by Ric Messier on 12/8/26.
//

import SwiftUI

struct GimbleGyreExtensionMainView: View {
    var parameterTree: ObservableAUParameterGroup
    
    var body: some View {
        ParameterSlider(param: parameterTree.global.gain)
    }
}
