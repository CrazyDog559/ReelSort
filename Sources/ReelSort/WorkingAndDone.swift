import ReelSortCore
import SwiftUI

struct WorkingView: View {
    @Environment(AppModel.self) private var model
    let progress: SortProgress

    private var title: String {
        switch progress.phase {
        case .scanning: "Finding new files"
        case .reading: "Looking and listening"
        case .naming: "Naming what's in them"
        case .transferring: model.options.transfer == .copy ? "Copying into folders" : "Moving into folders"
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            Thumbnail(url: progress.current, size: 260)
                .frame(width: 260, height: 170)
                .background(.quaternary.opacity(0.4)).clipShape(.rect(cornerRadius: 12))
            Text(title).font(.title2.weight(.semibold))
            Group {
                if progress.total > 0 { ProgressView(value: Double(progress.done), total: Double(progress.total)) } else { ProgressView().progressViewStyle(.linear) }
            }.frame(width: 340)
            Text(progress.total > 0 ? "\(progress.done) of \(progress.total)" + (progress.current.map { "  ·  \($0.lastPathComponent)" } ?? "") : " ")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 420)
            Button("Stop") { model.cancel() }.keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DoneView: View {
    @Environment(AppModel.self) private var model
    let result: TransferResult

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: result.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 52)).foregroundStyle(result.failures.isEmpty ? .green : .orange)
            Text(result.cancelled ? "Stopped after \(result.sorted) files" : "\(result.sorted) \(result.sorted == 1 ? "file" : "files") sorted").font(.title.weight(.semibold))
            if let d = model.destination { Text("In “\(d.lastPathComponent)”. Add more to the drop-in folder and sort again whenever you like.").foregroundStyle(.secondary) }
            if !result.failures.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(result.failures.count) couldn't be sorted and are still in the drop-in folder:").fontWeight(.medium)
                    ScrollView {
                        ForEach(Array(result.failures.enumerated()), id: \.offset) { _, f in
                            Text("\(f.name): \(f.reason)").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.frame(maxHeight: 140)
                }.frame(width: 460).padding(14).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
            }
            HStack {
                if model.destinationHistory?.canUndo == true, result.sorted > 0 { Button("Undo…") { model.confirmingUndo = true } }
                Button("Sort More") { model.startOver() }
                Button("Show in Finder") { if let d = model.destination { NSWorkspace.shared.open(d) } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.controlSize(.large).padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
