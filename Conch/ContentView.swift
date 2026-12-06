//
//  ContentView.swift
//  Conch
//
//  Created by Valentino Manuel Gunawan on 06/12/26.
//

import SwiftUI
import GhosttyTerminal

struct ContentView: View {
    @StateObject private var terminal = TerminalViewState()

    var body: some View {
        TerminalSurfaceView(context: terminal)
            .frame(minWidth: 720, minHeight: 480)
            .onAppear {
                // Defaults to `.exec` (real local PTY + bundled OSC 7/133 shell integration)
                terminal.configuration = TerminalSurfaceOptions()
            }
    }
}
