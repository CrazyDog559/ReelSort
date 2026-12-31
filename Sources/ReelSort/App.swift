import ReelSortCore
import SwiftUI

@main
struct ReelSortApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    var body: some Scene {
        Window("ReelSort", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 600)
                .onOpenURL { model.setDropIn($0) }
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Drop-in Folder…") { model.chooseDropIn() }.keyboardShortcut("o").disabled(!model.isIdle)
                Button("Choose Sorted Folder…") { model.chooseDestination() }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(!model.isIdle)
            }
        }
    }

    final class Delegate: NSObject, NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .setup: SetupView()
            case .working(let progress): WorkingView(progress: progress)
            case .review: ReviewView()
            case .done(let result): DoneView(result: result)
            }
        }
        .alert("ReelSort couldn't finish", isPresented: .init(get: { model.errorText != nil }, set: { if !$0 { model.errorText = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorText ?? "") }
        .confirmationDialog("Undo the last sort?", isPresented: $model.confirmingUndo) {
            Button("Undo Last Sort", role: .destructive) { model.undo() }
        } message: {
            Text("Copies made by the last sort go to the Trash. Files that were moved go back where they came from. If you've already used the sorted files in a Premiere project, it will lose track of them.")
        }
    }
}
