import ReelSortCore
import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    dropIn
                    if model.dropIn != nil { destination; settings }
                }
                .frame(maxWidth: 640)
                .padding(32)
                .frame(maxWidth: .infinity)
            }
            if model.dropIn != nil {
                Divider()
                HStack(spacing: 12) {
                    if let problem = model.folderProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else if let info = model.infoText {
                        Label(info, systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    } else {
                        Text("You'll see every new name before anything is sorted.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Preview Sort") { model.analyze() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.folderProblem != nil)
                }
                .padding(.horizontal, 24).padding(.vertical, 14)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            model.setDropIn(u)
            return true
        } isTargeted: { targeted = $0 }
        .task { await model.refreshAI() }
    }

    private var dropIn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Drop-in folder").font(.headline)
            if let url = model.dropIn {
                FolderRow(url: url, icon: "tray.and.arrow.down.fill", tint: .orange) { model.chooseDropIn() }
                    .overlay { if targeted { RoundedRectangle(cornerRadius: 12).strokeBorder(.orange, lineWidth: 2) } }
            } else {
                Button { model.chooseDropIn() } label: {
                    VStack(spacing: 12) {
                        Image(systemName: "tray.and.arrow.down").font(.system(size: 44, weight: .light)).foregroundStyle(.orange)
                        Text("Drag a folder here").font(.title2.weight(.semibold))
                        Text("or click to choose one").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).frame(height: 260)
                    .background(targeted ? AnyShapeStyle(.orange.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.4)), in: .rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(targeted ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Text("Only videos, photos and sounds in this folder get sorted. Everything else on your Mac is left alone, including Premiere projects.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sorted folder").font(.headline)
            if let url = model.destination {
                FolderRow(url: url, icon: "folder.fill", tint: .teal) { model.chooseDestination() }
            }
            HStack {
                Text(model.destinationHistory.map { "\($0.count) files sorted so far. They stay exactly as they are when you sort again." } ?? "Files already in here are never renamed, moved or replaced, so you can add clips and sort again at any time.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.destinationHistory?.canUndo == true {
                    Spacer()
                    Button("Undo Last Sort…") { model.confirmingUndo = true }.controlSize(.small)
                }
            }
        }
    }

    private var settings: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            Text("Options").font(.headline)
            VStack(alignment: .leading, spacing: 14) {
                Row("Files") {
                    Picker("Files", selection: $model.options.transfer) {
                        Text("Copy").tag(SortOptions.Transfer.copy)
                        Text("Move").tag(SortOptions.Transfer.move)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                } note: {
                    model.options.transfer == .copy ? "Originals stay in the drop-in folder. On the same drive, copies take almost no extra space." : "Files leave the drop-in folder. A Premiere project that already uses them will need relinking."
                }
                Divider()
                Row("Naming AI") {
                    Picker("Naming AI", selection: $model.options.engine) {
                        if model.appleProblem == nil { Text("Apple Intelligence").tag(SortOptions.Engine.apple) }
                        ForEach(ollamaChoices, id: \.self) { Text("Ollama: \($0)").tag(SortOptions.Engine.ollama($0)) }
                        Text("Basic (fastest, plainer names)").tag(SortOptions.Engine.basic)
                    }.labelsHidden().fixedSize()
                } note: { aiNote }
                Divider()
                Row("Look-alikes") {
                    HStack(spacing: 8) {
                        Text("Strict").font(.callout).foregroundStyle(.secondary)
                        Slider(value: $model.options.similarity, in: 0.3...0.8).frame(width: 180).accessibilityLabel("How loosely look-alikes are grouped")
                        Text("Loose").font(.callout).foregroundStyle(.secondary)
                    }
                } note: { "Photos and clips that look alike share a name and are numbered together." }
            }
            .padding(16)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
        }
    }

    private var ollamaChoices: [String] {
        var m = model.ollamaModels ?? []
        if case .ollama(let current) = model.options.engine, !m.contains(current) { m.append(current) }
        return m
    }

    private var aiNote: String {
        switch model.options.engine {
        case .apple: "Runs on this Mac. Nothing is uploaded."
        case .ollama: model.ollamaModels == nil ? "Ollama isn't running. Open it, or choose another option." : "Runs on this Mac through Ollama. Nothing is uploaded. Slower, and needs a lot of memory."
        case .basic: model.appleProblem.map { "Apple Intelligence: \($0)" } ?? "Uses simple picture labels instead of descriptions."
        }
    }
}

private struct Row<Control: View>: View {
    let title: String
    let control: Control
    let note: String
    init(_ title: String, @ViewBuilder control: () -> Control, note: () -> String) {
        self.title = title; self.control = control(); self.note = note()
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                control
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct FolderRow: View {
    let url: URL, icon: String, tint: Color
    let change: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(tint).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).fontWeight(.medium).lineLimit(1)
                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Change…", action: change)
        }
        .padding(14)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    }
}
