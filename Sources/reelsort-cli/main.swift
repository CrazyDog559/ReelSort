// Developer tool: runs the same engine as the app from Terminal.
// usage: reelsort-cli <drop-in> <sorted> [--engine apple|basic|<ollama model>] [--similarity 0.55] [--move] [--apply]
import Foundation
import ReelSortCore

let args = Array(CommandLine.arguments.dropFirst())
func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
guard args.count >= 2 else { print("usage: reelsort-cli <drop-in> <sorted> [--engine apple|basic|<model>] [--similarity n] [--move] [--apply]"); exit(2) }
var options = SortOptions()
switch value("--engine") {
case nil, "apple": options.engine = .apple
case "basic": options.engine = .basic
case let model?: options.engine = .ollama(model)
}
if let s = value("--similarity").flatMap(Double.init) { options.similarity = s }
if args.contains("--move") { options.transfer = .move }
do {
    let start = Date()
    let plan = try await Sorter().plan(dropIn: URL(fileURLWithPath: args[0]), destination: URL(fileURLWithPath: args[1]), options: options) { _ in }
    for f in plan.files.sorted(by: { $0.targetStem < $1.targetStem }) {
        print("\(f.source.url.lastPathComponent)  ->  \(f.targetFolder)/\(f.newName)" + (f.source.companions.isEmpty ? "" : "  +\(f.source.companions.count)") + (f.reviewNote.map { "   [\($0)]" } ?? ""))
    }
    for s in plan.skipped { print("skipped \(s.url.lastPathComponent): \(s.reason)") }
    print("left alone: \(plan.ignoredCount)   AI misses: \(plan.aiMisses)   \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
    if args.contains("--apply") {
        let r = try await Mover.apply(plan, transfer: options.transfer) { _ in }
        print("sorted \(r.sorted), failed \(r.failures)")
    }
} catch { print("ERROR: \(error.localizedDescription)"); exit(1) }
