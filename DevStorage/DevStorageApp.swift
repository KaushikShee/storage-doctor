import DevStorageCore
import QuickLook
import SwiftUI

@main
struct DevStorageApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Storage Doctor", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1190, minHeight: 740)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Again") { model.startScan() }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning)
                Button("Stop Scan") { model.stopScan() }
                    .keyboardShortcut(".")
                    .disabled(!model.isScanning)
            }
            CommandMenu("Item") {
                Button("Show in Finder") { model.inspected.map(model.reveal) }
                    .keyboardShortcut(.return)
                    .disabled(model.inspected?.path == nil)
                Button("Quick Look") { model.inspected.map(model.preview) }
                    .keyboardShortcut("y")
                    .disabled(model.inspected?.path == nil)
            }
            CommandGroup(after: .sidebar) {
                ForEach(Array(Screen.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.title) { model.show(screen) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                        .disabled(model.phase != .results)
                }
                Divider()
            }
        }

        Settings { SettingsView().environment(model) }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .setup: SetupView()
            case .scanning: ScanningView()
            case .results: ResultsView()
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .ignoresSafeArea(edges: .top)
        .quickLookPreview($model.previewURL)
        .sheet(isPresented: Binding(get: { model.plan != nil }, set: { if !$0 { model.cancelMove() } })) {
            if let plan = model.plan { MoveSheet(plan: plan) }
        }
        .sheet(isPresented: Binding(get: { model.toolPlan != nil }, set: { if !$0 { model.cancelRemoval() } })) {
            if let plan = model.toolPlan { RemovalSheet(plan: plan) }
        }
        .sheet(item: $model.browsing) { SmallFilesSheet(summaryID: $0.id) }
        .alert("Not everything worked", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSystemState()
        }
    }
}

struct ResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch model.screen {
                case .overview: OverviewView()
                case .packages: PackagesView()
                case .xcode: XcodeView()
                case .tools: ToolsView()
                case .leftovers: LeftoversView()
                case .largeFiles: LargeFilesView()
                case .review: ReviewView()
                case .history: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.opacity)
            Dock().padding(.bottom, 16)
        }
    }
}
