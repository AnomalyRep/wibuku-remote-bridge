import SwiftUI

@main
struct WibukuRemoteApp: App {
    @StateObject private var discovery: BridgeDiscovery
    @StateObject private var client: BridgeClient

    init() {
        let disc = BridgeDiscovery()
        _discovery = StateObject(wrappedValue: disc)
        _client = StateObject(wrappedValue: BridgeClient(discovery: disc))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(discovery)
                .environmentObject(client)
                .preferredColorScheme(.dark)
        }
    }
}
