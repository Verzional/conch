import SwiftUI

@MainActor
struct ContentView: View {
    let appState: AppState

    var body: some View {
        TerminalHostView(appState: appState)
            .frame(minWidth: 780, minHeight: 500)
    }
}
