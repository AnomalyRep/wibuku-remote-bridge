import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var discovery: BridgeDiscovery

    var body: some View {
        TabView {
            HomeView()
                .tabItem {
                    Label("Home", systemImage: "house.fill")
                }

            SearchView()
                .tabItem {
                    Label("Cari", systemImage: "magnifyingglass")
                }

            SettingsView()
                .tabItem {
                    Label("Bridge", systemImage: "antenna.radiowaves.left.and.right")
                }
        }
        .task {
            if !discovery.activeBridgeURL.isEmpty {
                await discovery.checkHealth()
            }
        }
    }
}
