import AVKit
import ReelSortCore
import SwiftUI

struct ReviewView: View {
    enum Filter: Hashable { case all, flagged, skipped, category(ReelSortCore.Category) }

    @Environment(AppModel.self) private var model
    @State private var filter: Filter? = .all
    @State private var selection: Set<UUID> = []

    var body: some View {
        if let plan = model.plan {
            VStack(spacing: 0) {
                HSplitView {
                    sidebar(plan).frame(minWidth: 190, idealWidth: 220, maxWidth: 300)
                    Group {
                        if filter == .skipped { SkippedList(files: plan.skipped) } else { grid(visible(plan)) }
                    }.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                    Inspector(files: plan.files.filter { selection.contains($0.id) }).frame(minWidth: 250, idealWidth: 270, maxWidth: 340)
                }
                Divider()
                footer(plan)
            }
            .onChange(of: filter) { selection = [] }
        }
    }

    private func visible(_ plan: SortPlan) -> [PlannedFile] {
        let files = switch filter {
        case .flagged: plan.files.filter { $0.reviewNote != nil }
        case .category(let c): plan.files.filter { $0.category == c }
        default: plan.files
        }
        return files.sorted { a, b in
            if a.include != b.include { return a.include }
            let order = ReelSortCore.Category.allCases // Same order as the sidebar.
            let x = order.firstIndex(of: a.category)!, y = order.firstIndex(of: b.category)!
            return x != y ? x < y : a.targetStem.localizedStandardCompare(b.targetStem) == .orderedAscending
        }
    }

    private func sidebar(_ plan: SortPlan) -> some View {
        List(selection: $filter) {
            Label("All New Files", systemImage: "square.grid.2x2").badge(plan.files.count).tag(Filter.all)
            let flagged = plan.files.filter { $0.reviewNote != nil }.count
            if flagged > 0 { Label("Worth a Look", systemImage: "eye").badge(flagged).tag(Filter.flagged) }
            if !plan.skipped.isEmpty { Label("Skipped", systemImage: "arrow.uturn.right").badge(plan.skipped.count).tag(Filter.skipped) }
            ForEach(MediaKind.allCases, id: \.self) { kind in
                let used = ReelSortCore.Category.options(for: kind).compactMap { c in
                    let n = plan.files.filter { $0.category == c }.count
                    return n > 0 ? (c, n) : nil
                }
                if !used.isEmpty {
                    Section(kind.folder) {
                        ForEach(used, id: \.0) { c, n in Label(c.title, systemImage: "folder").badge(n).tag(Filter.category(c)) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func grid(_ files: [PlannedFile]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 230), spacing: 14, alignment: .top)], spacing: 16) {
                ForEach(files) { f in
                    Card(file: f, selected: selection.contains(f.id))
                        .onTapGesture {
                            if NSEvent.modifierFlags.contains(.command) { selection.formSymmetricDifference([f.id]) }
                            else if NSEvent.modifierFlags.contains(.shift), let from = files.firstIndex(where: { selection.contains($0.id) }), let to = files.firstIndex(where: { $0.id == f.id }) {
                                selection.formUnion(files[min(from, to)...max(from, to)].map(\.id))
                            } else { selection = [f.id] }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selection.contains(f.id) ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { selection = [f.id] }
                }
            }.padding(18)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay { if files.isEmpty { ContentUnavailableView("Nothing here", systemImage: "folder") } }
    }

    private func footer(_ plan: SortPlan) -> some View {
        let count = plan.files.filter(\.include).count
        let moving = model.options.transfer == .move
        return HStack(spacing: 12) {
            Button("Back") { model.startOver() }
            VStack(alignment: .leading, spacing: 2) {
                Text("Going into “\(plan.destination.lastPathComponent)”. Files already there won't change.").foregroundStyle(.secondary)
                if moving, plan.containsPremiereProject {
                    Label("There's a Premiere project in the drop-in folder. Moving files it uses will unlink them.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if plan.aiMisses > 0 {
                    Text("The AI couldn't describe \(plan.aiMisses) of these, so they have simpler names.").foregroundStyle(.secondary)
                }
            }.font(.callout)
            Spacer()
            Button("\(moving ? "Move" : "Copy") \(count) \(count == 1 ? "File" : "Files")") { model.apply() }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(count == 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

private struct Card: View {
    let file: PlannedFile
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Thumbnail(url: file.source.url, size: 230)
                .frame(height: 118)
                .background(.quaternary.opacity(0.5))
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    if let d = file.duration {
                        Text(Duration.seconds(d).formatted(.time(pattern: .minuteSecond))).font(.caption2.monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.black.opacity(0.65), in: .rect(cornerRadius: 4)).foregroundStyle(.white).padding(5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if file.reviewNote != nil { Image(systemName: "eye.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .orange).font(.title3).padding(5) }
                }
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: selected ? 3 : 0.5) }
            Text(file.include ? file.newName : "Not sorting").font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
            Text(file.source.url.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .opacity(file.include ? 1 : 0.45)
        .contentShape(.rect)
        .help(file.include ? "\(file.targetFolder)/\(file.newName)" : "Will stay in the drop-in folder")
    }
}

private struct Inspector: View {
    @Environment(AppModel.self) private var model
    let files: [PlannedFile]
    @State private var subject = ""
    @FocusState private var editing: Bool

    private var ids: Set<UUID> { Set(files.map(\.id)) }

    var body: some View {
        ScrollView {
            if let first = files.first {
                VStack(alignment: .leading, spacing: 14) {
                    if files.count == 1 { Preview(file: first) }
                    Text(files.count == 1 ? first.source.url.lastPathComponent : "\(files.count) files selected").font(.headline).lineLimit(2).truncationMode(.middle)
                    if files.count == 1, let note = first.reviewNote { Label(note, systemImage: "eye").font(.callout).foregroundStyle(.orange) }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Name").font(.callout).foregroundStyle(.secondary)
                        TextField("Several names", text: $subject).textFieldStyle(.roundedBorder).focused($editing).accessibilityLabel("Name")
                            .onChange(of: subject) { if editing { rename() } }
                        let mates = groupMates(first)
                        if files.count == 1, mates > 1 {
                            Text("Used for all \(mates) look-alikes.").font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if Set(files.map(\.source.kind)).count == 1 {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Folder").font(.callout).foregroundStyle(.secondary)
                            Picker("Folder", selection: Binding<ReelSortCore.Category?>(
                                get: { Set(files.map(\.category)).count == 1 ? first.category : nil },
                                set: { c in if let c { model.edit(ids) { $0.category = c; $0.reviewNote = nil } } }
                            )) {
                                if Set(files.map(\.category)).count > 1 { Text("Mixed").tag(ReelSortCore.Category?.none) }
                                ForEach(ReelSortCore.Category.options(for: first.source.kind)) { Text($0.title).tag(ReelSortCore.Category?.some($0)) }
                            }.labelsHidden()
                        }
                    }
                    Toggle(files.count == 1 ? "Sort this file" : "Sort these files", isOn: Binding(
                        get: { files.allSatisfy(\.include) }, set: { on in model.edit(ids) { $0.include = on } }))

                    if files.count == 1, first.include {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Will become").font(.callout).foregroundStyle(.secondary)
                            Text("\(first.targetFolder)/\(first.newName)").font(.callout).textSelection(.enabled)
                            if !first.source.companions.isEmpty {
                                Text("Along with \(first.source.companions.map(\.lastPathComponent).joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Select a file to preview it, rename it or change its folder.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24).padding(.top, 60).frame(maxWidth: .infinity)
            }
        }
        .onChange(of: ids, initial: true) {
            editing = false
            subject = Set(files.map(\.subject)).count == 1 ? files[0].subject : ""
        }
    }

    private func groupMates(_ f: PlannedFile) -> Int { model.plan?.files.filter { $0.groupID == f.groupID }.count ?? 1 }

    private func rename() {
        if files.count == 1, let f = files.first { model.rename(group: f.groupID, to: subject); return }
        let clean = Naming.cleanSubject(subject, maxWords: 6)
        if !clean.isEmpty { model.edit(ids) { $0.subject = clean } }
    }
}

private struct Preview: View {
    let file: PlannedFile
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if file.source.kind == .photo {
                Thumbnail(url: file.source.url, size: 340).frame(height: 190)
            } else if let player {
                PlayerView(player: player).frame(height: file.source.kind == .audio ? 60 : 190)
            } else { Color.clear.frame(height: 190) }
        }
        .background(.quaternary.opacity(0.5)).clipShape(.rect(cornerRadius: 8))
        .task(id: file.source.url) {
            player?.pause()
            player = file.source.kind == .photo ? nil : AVPlayer(url: file.source.url)
        }
        .onDisappear { player?.pause() }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .inline
        v.player = player
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
}

private struct SkippedList: View {
    let files: [SkippedFile]
    var body: some View {
        List(files) { f in
            VStack(alignment: .leading, spacing: 2) {
                Text(f.url.lastPathComponent)
                Text(reason(f.reason)).font(.callout).foregroundStyle(.secondary)
            }.padding(.vertical, 2)
        }
    }
    private func reason(_ r: SkippedFile.Reason) -> String {
        switch r {
        case .alreadySorted: "Already sorted earlier"
        case .duplicate(let other): "Exact duplicate of \(other)"
        case .unreadable: "Empty, or can't be read"
        }
    }
}
