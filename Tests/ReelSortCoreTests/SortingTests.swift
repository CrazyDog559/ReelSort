import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ReelSortCore

/// A throwaway project with a drop-in folder and a sorted folder.
final class Project {
    let root: URL, dropIn: URL, sorted: URL
    let fm = FileManager.default
    init() throws {
        root = fm.temporaryDirectory.appending(path: "reelsort-tests-" + UUID().uuidString)
        dropIn = root.appending(path: "Drop In")
        sorted = root.appending(path: "Sorted")
        try fm.createDirectory(at: dropIn, withIntermediateDirectories: true)
    }
    deinit { try? fm.removeItem(at: root) }

    func write(_ name: String, _ text: String = UUID().uuidString) throws {
        let url = dropIn.appending(path: name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func picture(_ name: String, hue: CGFloat, stripes: Bool = false) throws {
        let c = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(red: hue, green: 0.5, blue: 1 - hue, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        if stripes { for x in stride(from: 0, to: 400, by: 20) { c.fill(CGRect(x: x, y: 0, width: 10, height: 300)) } }
        else { c.fillEllipse(in: CGRect(x: 100, y: 50, width: 200, height: 200)) }
        let d = CGImageDestinationCreateWithURL(dropIn.appending(path: name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(d))
    }

    var options: SortOptions { var o = SortOptions(); o.engine = .basic; return o }
    func plan() async throws -> SortPlan { try await Sorter().plan(dropIn: dropIn, destination: sorted, options: options) { _ in } }
    @discardableResult func sort(_ transfer: SortOptions.Transfer = .copy) async throws -> TransferResult {
        try await Mover.apply(try await plan(), transfer: transfer) { _ in }
    }

    /// Every visible file with its contents, change date and file identity.
    func snapshot(_ folder: URL) throws -> [String: String] {
        var out: [String: String] = [:]
        for case let url as URL in fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)! where !url.hasDirectoryPath {
            let a = try fm.attributesOfItem(atPath: url.path)
            out[String(url.standardizedFileURL.path.dropFirst(folder.standardizedFileURL.path.count))] = "\(try Data(contentsOf: url).hashValue) \(a[.modificationDate]!) \(a[.systemFileNumber]!)"
        }
        return out
    }
}

@Suite struct ResortingTests {
    @Test(arguments: [SortOptions.Transfer.copy, .move])
    func resortingLeavesSortedFilesUntouched(transfer: SortOptions.Transfer) async throws {
        let p = try Project()
        try p.picture("a.jpg", hue: 0.1); try p.picture("b.jpg", hue: 0.12); try p.write("clip.mp4"); try p.write("whoosh.wav")
        #expect(try await p.sort(transfer).sorted == 4)
        let before = try p.snapshot(p.sorted)

        #expect(try await p.sort(transfer).sorted == 0)
        #expect(try p.snapshot(p.sorted) == before)

        try p.picture("c.jpg", hue: 0.11); try p.write("another whoosh.wav"); try p.write("clip.mp4", "a different clip with the same name")
        let second = try await p.sort(transfer)
        #expect(second.failures.isEmpty)
        #expect(second.sorted == 3)
        let after = try p.snapshot(p.sorted)
        for (path, state) in before { #expect(after[path] == state, "\(path) changed") }
        #expect(after.count == before.count + 3)
    }

    @Test func newLookalikesContinueTheNumbering() async throws {
        let p = try Project()
        try p.picture("a.jpg", hue: 0.1); try p.picture("b.jpg", hue: 0.12)
        try await p.sort()
        let first = try p.snapshot(p.sorted).keys.sorted()
        #expect(first.count == 2 && first[0].hasSuffix("_001.jpg") && first[1].hasSuffix("_002.jpg"))
        try p.picture("c.jpg", hue: 0.11)
        try await p.sort()
        let added = Set(try p.snapshot(p.sorted).keys).subtracting(first)
        #expect(added == [first[0].replacingOccurrences(of: "_001", with: "_003")])
    }

    @Test func noTwoSortedFilesShareAName() async throws {
        #expect(NameAssigner.distinct("Mountain View", taken: ["mountain view", "mountain view 2"]) == "Mountain View 3")
        let p = try Project()
        try p.picture("a.jpg", hue: 0.1); try p.picture("b.jpg", hue: 0.12); try p.picture("c.jpg", hue: 0.9, stripes: true)
        var plan = try await p.plan()
        // As if the user typed the same name for everything.
        for i in plan.files.indices { plan.files[i].subject = "Same Name"; plan.files[i].category = .objects }
        plan.refreshNames()
        #expect(Set(plan.files.map(\.newName)).count == 3)
        _ = try await Mover.apply(plan, transfer: .copy) { _ in }
        try p.picture("d.jpg", hue: 0.5, stripes: true)
        plan = try await p.plan()
        for i in plan.files.indices { plan.files[i].subject = "Same Name"; plan.files[i].category = .objects }
        plan.refreshNames()
        #expect(plan.files.map(\.newName) == ["Same-Name_004.jpg"])
    }

    @Test func renamedMovedOrDeletedSortedFilesStayThatWay() async throws {
        let p = try Project()
        for i in 1...3 { try p.write("whoosh \(i).wav") }
        try await p.sort()
        let names = try p.snapshot(p.sorted).keys.sorted()
        try p.fm.moveItem(at: p.sorted.appending(path: names[0]), to: p.sorted.appending(path: "my favourite.wav"))
        try p.fm.removeItem(at: p.sorted.appending(path: names[2]))
        let before = try p.snapshot(p.sorted)
        try await p.sort()
        #expect(try p.snapshot(p.sorted) == before)
        // The deleted number isn't handed to a different sound.
        try p.write("whoosh 4.wav")
        try await p.sort()
        #expect(Set(try p.snapshot(p.sorted).keys).subtracting(before.keys) == [names[0].replacingOccurrences(of: "_001", with: "_004")])
    }

    @Test func neverOverwritesAFileTheUserPutThere() async throws {
        let p = try Project()
        try p.write("whoosh.wav")
        let taken = p.sorted.appending(path: "Audio/SFX/Transitions/SFX_Whoosh_001.wav")
        try p.fm.createDirectory(at: taken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: taken)
        try await p.sort()
        #expect(try String(contentsOf: taken, encoding: .utf8) == "mine")
        #expect(p.fm.fileExists(atPath: p.sorted.appending(path: "Audio/SFX/Transitions/SFX_Whoosh_002.wav").path))
    }

    @Test func aFileAddedAfterReviewDoesNotGetOverwritten() async throws {
        let p = try Project()
        try p.write("whoosh.wav")
        let plan = try await p.plan()
        let taken = p.sorted.appending(path: plan.files[0].targetFolder + "/" + plan.files[0].newName)
        try p.fm.createDirectory(at: taken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: taken)
        #expect(try await Mover.apply(plan, transfer: .copy) { _ in }.sorted == 1)
        #expect(try String(contentsOf: taken, encoding: .utf8) == "mine")
    }
}

@Suite struct DropInTests {
    @Test func onlyMediaInTheDropInFolderIsTouched() async throws {
        let p = try Project()
        try p.write("clip.mp4"); try p.write("edit.prproj"); try p.write("notes.txt"); try p.write("Adobe Premiere Pro Video Previews/render.mp4")
        try Data("outside".utf8).write(to: p.root.appending(path: "outside.mp4"))
        let plan = try await p.plan()
        #expect(plan.files.map(\.source.url.lastPathComponent) == ["clip.mp4"])
        #expect(plan.containsPremiereProject)
        try await p.sort(.move)
        #expect(Set(try p.snapshot(p.dropIn).keys) == ["/edit.prproj", "/notes.txt", "/Adobe Premiere Pro Video Previews/render.mp4"])
        #expect(p.fm.fileExists(atPath: p.root.appending(path: "outside.mp4").path))
    }

    @Test func aSortedFolderInsideTheDropInIsSkipped() async throws {
        let p = try Project()
        let inner = p.dropIn.appending(path: "Sorted")
        try p.write("one.mp4")
        _ = try await Mover.apply(try await Sorter().plan(dropIn: p.dropIn, destination: inner, options: p.options) { _ in }, transfer: .move) { _ in }
        #expect(try await Sorter().plan(dropIn: p.dropIn, destination: inner, options: p.options) { _ in }.files.isEmpty)
        // Even when sorting somewhere else entirely.
        #expect(try await p.plan().files.isEmpty)
    }

    @Test func refusesFoldersThatWouldMixSortedAndUnsorted() async throws {
        let p = try Project()
        try p.write("one.mp4")
        #expect(throws: ReelSortError.self) { try Scanner.validate(dropIn: p.dropIn, destination: p.dropIn) }
        try await p.sort()
        #expect(throws: ReelSortError.self) { try Scanner.validate(dropIn: p.sorted, destination: p.root.appending(path: "Other")) }
        #expect(throws: ReelSortError.self) { try Scanner.validate(dropIn: p.sorted.appending(path: "Video"), destination: p.sorted) }
        // A drop-in folder living beside the sorted folders in one project is fine.
        #expect(throws: Never.self) { try Scanner.validate(dropIn: p.dropIn, destination: p.root) }
    }

    @Test func aDamagedRecordStopsInsteadOfSortingTwice() async throws {
        let p = try Project()
        try p.write("one.mp4")
        try await p.sort()
        try Data("{".utf8).write(to: Library.url(in: p.sorted))
        await #expect(throws: ReelSortError.self) { try await p.plan() }
    }

    @Test func companionsTravelTogetherAndDuplicatesAreSkipped() async throws {
        let p = try Project()
        try p.picture("IMG_1.jpg", hue: 0.3)
        try p.write("IMG_1.cr2"); try p.write("IMG_1.cr2.xmp"); try p.write("clip.mp4"); try p.write("clip.srt")
        try p.fm.copyItem(at: p.dropIn.appending(path: "IMG_1.jpg"), to: p.dropIn.appending(path: "IMG_1 copy.jpg"))
        let plan = try await p.plan()
        #expect(plan.files.count == 2)
        #expect(plan.skipped.map(\.url.lastPathComponent) == ["IMG_1 copy.jpg"])
        try await p.sort(.move)
        let names = Set(try p.snapshot(p.sorted).keys.map { ($0 as NSString).lastPathComponent })
        let photo = names.first { $0.hasSuffix(".jpg") }!.dropLast(4)
        #expect(names.isSuperset(of: ["\(photo).cr2", "\(photo).cr2.xmp"]))
        #expect(names.contains { $0.hasSuffix(".srt") })
    }
}

@Suite struct UndoTests {
    @Test func undoingAMovePutsEverythingBack() async throws {
        let p = try Project()
        try p.write("card/clip.mp4"); try p.write("card/clip.srt"); try p.write("whoosh.wav")
        let before = try p.snapshot(p.dropIn)
        try await p.sort(.move)
        #expect(try p.snapshot(p.dropIn).isEmpty)
        #expect(try Mover.undoLast(in: p.sorted).restored == 2)
        #expect(try p.snapshot(p.dropIn) == before)
        #expect(try p.snapshot(p.sorted).isEmpty)
        #expect(try await p.plan().files.count == 2)
    }

    @Test func undoOnlyTakesBackTheLastSortAndKeepsChangedFiles() async throws {
        let p = try Project()
        try p.write("whoosh one.wav")
        try await p.sort(.move)
        let first = try p.snapshot(p.sorted)
        try p.write("boom.wav"); try p.write("beep.wav")
        try await p.sort(.move)
        let edited = try p.snapshot(p.sorted).keys.first { $0.contains("Boom") }!
        try Data("edited by the user".utf8).write(to: p.sorted.appending(path: edited))
        let r = try Mover.undoLast(in: p.sorted)
        #expect(r.restored == 1 && r.kept == 1)
        let after = try p.snapshot(p.sorted)
        for (k, v) in first { #expect(after[k] == v) }
        #expect(after[edited] != nil)
    }
}

@Suite struct NamingAndRuleTests {
    @Test func subjects() {
        #expect(Naming.cleanSubject("a cup of the espresso!") == "Cup Of Espresso")
        #expect(Naming.cleanSubject("../../etc/passwd") == "Etc Passwd")
        #expect(Naming.baseName(category: .bRoll, subject: "Ocean Waves") == "B-Roll_Ocean-Waves")
        #expect(Naming.baseName(category: .landscapes, subject: "Ocean Waves") == "Ocean-Waves")
        #expect(Naming.meaningfulWords(in: "IMG_0231").isEmpty)
        #expect(Naming.meaningfulWords(in: "whoosh-cinematic_03") == ["whoosh", "cinematic"])
    }

    @Test func videoKinds() {
        var s = VideoSignals()
        s.duration = 30; s.hasAudio = true; s.speechFraction = 0.9; s.prominentFaceFraction = 1; s.peopleFraction = 1
        #expect(Rules.video(s).category == .talkingHead)
        s.twoFaceFraction = 0.8
        #expect(Rules.video(s).category == .interview)
        s.twoFaceFraction = 0; s.faceDrift = 0.3
        #expect(Rules.video(s).category == .mainFootage)
        s.folderName = "B-Roll"
        #expect(Rules.video(s).category == .bRoll)
        #expect(Rules.video(VideoSignals()).category == .bRoll)
    }
}
