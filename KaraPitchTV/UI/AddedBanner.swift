import SwiftUI

/// The session's current "added to queue" banner, sliding in at the bottom-right corner of whichever
/// screen shows it: the root view, and the search screen that covers it. It stays small and off to the
/// side so it doesn't hide the lyrics, which karaoke videos put along the bottom middle.
struct AddedBannerLayer: View {
    let session: KaraSession

    var body: some View {
        ZStack {
            if let banner = session.banner {
                AddedBanner(entry: banner, position: (session.queue.queue.firstIndex { $0.id == banner.id } ?? -1) + 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.35), value: session.banner)
    }
}

/// Slides in from the right for a few seconds whenever a song becomes ready to play.
struct AddedBanner: View {
    let entry: QueueEntry
    /// 1-based position in the queue, or 0 when it's no longer there.
    let position: Int

    var body: some View {
        HStack(spacing: 16) {
            AsyncImage(url: entry.thumb.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Theme.surfaceHigh
            }
            .frame(width: 128, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                Text(position > 0 ? "ADDED TO QUEUE · #\(position)" : "ADDED TO QUEUE")
                    .font(.system(size: 18, weight: .bold)).kerning(3).foregroundStyle(Theme.pink)
                Text(entry.title).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                HStack(spacing: 12) {
                    Text(entry.singer.isEmpty ? "No name" : entry.singer).font(.system(size: 22)).foregroundStyle(Theme.textDim).lineLimit(1)
                    if entry.presetKey != 0 { KeyChip(key: entry.presetKey) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(width: 560)
        .background(Theme.surface.opacity(0.95), in: RoundedRectangle(cornerRadius: 22))
        .padding(.trailing, 64)
        .padding(.bottom, 48)
    }
}
