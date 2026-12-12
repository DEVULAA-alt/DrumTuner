import SwiftUI

/// Root 3-tab dark-mode navigation shell for DrumTuner.
public struct ContentView: View {
    @State private var audioManager = AudioEngineManager()
    @State private var kitStore = KitStore()
    @State private var selectedTab: Int = 0

    public init() {}

    public var body: some View {
        TabView(selection: $selectedTab) {
            TunerView(audioManager: audioManager)
                .tabItem {
                    Label("Tuner", systemImage: "tuningfork")
                }
                .tag(0)

            LugMapView(audioManager: audioManager, isActiveTab: selectedTab == 1)
                .tabItem {
                    Label("Lug Map", systemImage: "circle.dotted")
                }
                .tag(1)

            KitsPresetsView(
                audioManager: audioManager,
                kitStore: kitStore,
                onSelectTunerTab: {
                    selectedTab = 0
                }
            )
            .tabItem {
                Label("Kits", systemImage: "slider.horizontal.3")
            }
            .tag(2)
        }
        .tint(.cyan)
        .preferredColorScheme(.dark)
        .task {
            await audioManager.requestPermissionAndStart()
        }
    }
}
