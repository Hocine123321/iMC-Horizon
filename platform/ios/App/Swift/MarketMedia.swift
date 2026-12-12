import SwiftUI

/// Pictures and videos for a project page (the Media section). A picture is shown only from an address its source is allowed
/// to give: the registry's image host, or Modrinth's CDN (HZMarketIndex.isRegistryImageURL, HZModrinthClient.isGalleryImageURL).
/// A video is never played inside the app: it is a link that opens in the browser.
struct MarketImage: Identifiable, Equatable {
    let id: Int
    let url: URL
    let title: String
    let caption: String
}

struct MarketVideo: Identifiable, Equatable {
    let url: URL
    let label: String
    var id: String { url.absoluteString }
    var host: String { (url.host ?? "").replacingOccurrences(of: "www.", with: "") }
}

enum MediaScan {
    private static let pattern = try? NSRegularExpression(
        pattern: #"https?://(?:www\.)?(?:youtube\.com/(?:watch\?v=|embed/|shorts/)|youtu\.be/|vimeo\.com/)([A-Za-z0-9_-]{5,20})"#,
        options: [.caseInsensitive])

    /// YouTube and Vimeo links in a description (the author's own words and embeds), as plain watch addresses, once each, at most six.
    static func videos(in text: String) -> [MarketVideo] {
        guard let re = pattern else { return [] }
        let ns = text as NSString
        var seen = Set<String>()
        var out: [MarketVideo] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let whole = ns.substring(with: m.range).lowercased()
            let id = ns.substring(with: m.range(at: 1))
            let vimeo = whole.contains("vimeo.com")
            let key = (vimeo ? "v:" : "y:") + id
            if seen.contains(key) { continue }
            seen.insert(key)
            let address = vimeo ? "https://vimeo.com/\(id)" : "https://www.youtube.com/watch?v=\(id)"
            guard let url = URL(string: address) else { continue }
            out.append(MarketVideo(url: url, label: vimeo ? "Vimeo video" : "YouTube video"))
            if out.count >= 6 { break }
        }
        return out
    }
}

/// The Preview section, as on an App Store page: a large heading, then one row of pictures that scrolls sideways (tap one
/// to see it large and swipe through the rest), then the video links.
struct MediaSection: View {
    let images: [MarketImage]
    let videos: [MarketVideo]
    @State private var viewing: MarketImage? = nil
    @Environment(\.brand) private var brand

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !images.isEmpty {
                Text("Preview").font(.system(.title2, design: .rounded).weight(.heavy)).padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(images.enumerated()), id: \.element.id) { index, image in
                            Button { Haptics.select(); viewing = image } label: { thumbnail(image) }
                                .buttonStyle(.press)
                                .accessibilityLabel(image.title.isEmpty ? "Picture \(index + 1) of \(images.count)" : image.title)
                                .accessibilityHint("Opens it full screen")
                        }
                    }
                }
            }
            if !videos.isEmpty {
                Text("Videos").font(.system(.title2, design: .rounded).weight(.heavy)).padding(.horizontal, 4).padding(.top, images.isEmpty ? 0 : 6)
                GlassGroup {
                    ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                        if index > 0 { Sep(inset: 16) }
                        Link(destination: video.url) {
                            RowLabel(symbol: "play.rectangle.fill", title: video.label, detail: "Opens \(video.host) in your browser")
                        }.buttonStyle(.press)
                    }
                }
            }
        }
        .fullScreenCover(item: $viewing) { start in MediaViewer(images: images, start: start.id) }
    }

    /// 16:9, 300 wide: about one and a bit on a phone, so the next one peeks in and the row reads as sideways.
    private func thumbnail(_ image: MarketImage) -> some View {
        Color.clear
            .frame(width: 300, height: 300 * 9 / 16)
            .overlay {
                AsyncImage(url: image.url) { phase in
                    if let loaded = phase.image { loaded.resizable().scaledToFill() }
                    else if phase.error != nil { Image(systemName: "photo").foregroundStyle(.secondary) }
                    else { ProgressView() }
                }
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(brand.opacity(0.35), lineWidth: 1))
            .overlay(alignment: .bottomLeading) {
                if !image.title.isEmpty {
                    Text(image.title).font(.caption.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule()).padding(8)
                }
            }
    }
}

/// The classic page's Media section: a two-column grid of pictures (tap one to see it large and swipe through the rest), then the video links.
struct MediaGrid: View {
    let images: [MarketImage]
    let videos: [MarketVideo]
    @State private var viewing: MarketImage? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !images.isEmpty {
                SectionLabel("Pictures")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(images) { image in
                        Button { Haptics.select(); viewing = image } label: { thumbnail(image) }
                            .buttonStyle(.press)
                            .accessibilityLabel(image.title.isEmpty ? "Picture" : image.title)
                    }
                }
            }
            if !videos.isEmpty {
                SectionLabel("Videos")
                GlassGroup {
                    ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                        if index > 0 { Sep(inset: 16) }
                        Link(destination: video.url) {
                            RowLabel(symbol: "play.rectangle.fill", title: video.label, detail: "Opens \(video.host) in your browser")
                        }.buttonStyle(.press)
                    }
                }
            }
        }
        .fullScreenCover(item: $viewing) { start in MediaViewer(images: images, start: start.id) }
    }

    private func thumbnail(_ image: MarketImage) -> some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                AsyncImage(url: image.url) { phase in
                    if let loaded = phase.image { loaded.resizable().scaledToFill() }
                    else if phase.error != nil { Image(systemName: "photo").foregroundStyle(.secondary) }
                    else { ProgressView() }
                }
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if !image.title.isEmpty {
                    Text(image.title).font(.caption.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule()).padding(6)
                }
            }
    }
}

/// Full screen, one picture at a time, swipe for the next. The close button is top left, like the app's back buttons.
private struct MediaViewer: View {
    let images: [MarketImage]
    @State private var selection: Int
    @Environment(\.dismiss) private var dismiss

    init(images: [MarketImage], start: Int) {
        self.images = images
        _selection = State(initialValue: start)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(images) { image in
                    VStack(spacing: 12) {
                        AsyncImage(url: image.url) { phase in
                            if let loaded = phase.image { loaded.resizable().scaledToFit() }
                            else if phase.error != nil { Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary) }
                            else { ProgressView().tint(.white) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !image.title.isEmpty || !image.caption.isEmpty {
                            VStack(spacing: 2) {
                                if !image.title.isEmpty { Text(image.title).font(.subheadline.weight(.semibold)) }
                                if !image.caption.isEmpty { Text(image.caption).font(.footnote).foregroundStyle(.white.opacity(0.7)) }
                            }
                            .multilineTextAlignment(.center).padding(.horizontal, 20).padding(.bottom, 40)
                        }
                    }
                    .tag(image.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white).padding(12)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(16)
            .accessibilityLabel("Close")
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}
