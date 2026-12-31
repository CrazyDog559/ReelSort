import QuickLookThumbnailing
import ReelSortCore
import SwiftUI

@MainActor
private enum ThumbnailCache {
    static let images: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 600; return c }()
}

struct Thumbnail: View {
    let url: URL?
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: icon).font(.system(size: size / 5)).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url, MediaKind(fileExtension: url.pathExtension) != .audio else { return }
            let key = "\(url.path)-\(Int(size))" as NSString
            if let hit = ThumbnailCache.images.object(forKey: key) { image = hit; return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: 2, representationTypes: .thumbnail)
            guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage, !Task.isCancelled else { return }
            ThumbnailCache.images.setObject(made, forKey: key)
            image = made
        }
    }

    private var icon: String {
        switch url.flatMap({ MediaKind(fileExtension: $0.pathExtension) }) {
        case .audio: "waveform"
        case .video: "film"
        case .photo: "photo"
        case nil: "magnifyingglass"
        }
    }
}
