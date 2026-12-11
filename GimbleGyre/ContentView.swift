//
//  ContentView.swift
//  GimbleGyre
//
//  Created by Ric Messier on 12/8/26.
//

import AudioToolbox
import SwiftUI

struct ContentView: View {
    let hostModel: AudioUnitHostModel
    @State private var isSheetPresented = false
    #if os(macOS)
    @State private var install = InstallModel()
    #endif
    
    var margin = 10.0
    var doubleMargin: Double {
        margin * 2.0
    }
    
    var body: some View {
        VStack() {
            #if os(macOS)
            InstallStatusView(model: install)
                .padding([.horizontal, .top], doubleMargin)
            #endif
            VStack {
                if hostModel.audioUnitCrashed {
                    HStack(spacing: 2) {
                        Text("(\(hostModel.viewModel.title))")
                            .textSelection(.enabled)
                        Text("crashed!")
                    }
                    ValidationView(hostModel: hostModel, isSheetPresented: $isSheetPresented)
                } else {
                    VStack {
                        Text("\(hostModel.viewModel.title)")
                            .textSelection(.enabled)
                            .bold()
                        ValidationView(hostModel: hostModel, isSheetPresented: $isSheetPresented)
                        if let viewController = hostModel.viewModel.viewController {
                            AUViewControllerUI(viewController: viewController)
                                .padding(margin)
                        } else {
                            VStack(spacing: 12) {
                                Text(hostModel.viewModel.message)
                                    .multilineTextAlignment(.center)
                                    .textSelection(.enabled)
                                if hostModel.isLoading { ProgressView() }
                                if hostModel.loadError != nil {
                                    Button("Retry") { Task { await hostModel.loadAudioUnit() } }
                                        .disabled(hostModel.isLoading)
                                }
                            }
                            .padding()
                            .frame(minWidth: 720, minHeight: 460)
                        }
                    }
                }
            }
            .padding(doubleMargin)
            
            if hostModel.viewModel.showAudioControls {
                Text("Audio Playback")
                Button {
                    hostModel.isPlaying ? hostModel.stopPlaying() : hostModel.startPlaying()
                    
                } label: {
                    Text(hostModel.isPlaying ? "Stop" : "Play")
                }
            }
            if hostModel.viewModel.showMIDIContols {
                Text("MIDI Input: Enabled")
            }
            Spacer()
                .frame(height: margin)
        }
    }
}

#Preview {
    ContentView(hostModel: AudioUnitHostModel())
}
