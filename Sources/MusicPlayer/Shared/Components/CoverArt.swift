import Foundation
import PlayerCore
import SwiftUI
import UIKit

struct CoverArt: View {
    let url: URL?
    var placeholder = "music.note"
    @State private var thumbnail: (url: URL, image: UIImage)?

    var body: some View {
        ZStack {
            Rectangle().fill(.tint.opacity(0.11))
            if let thumbnail, url == thumbnail.url {
                Image(uiImage: thumbnail.image)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
            } else {
                GeometryReader { bounds in
                    let side = min(bounds.size.width, bounds.size.height) * 0.4
                    Image(systemName: placeholder)
                        .resizable()
                        .scaledToFit()
                        .frame(width: side, height: side)
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else {
                thumbnail = nil
                return
            }
            guard thumbnail?.url != url else { return }
            thumbnail = nil
            // Only decode the store’s bounded, local thumbnail, never the original attachment.
            let read = Task.detached(priority: .utility) {
                Task.isCancelled ? nil : LibraryStorage.artworkData(at: url)
            }
            let data = await withTaskCancellationHandler {
                await read.value
            } onCancel: {
                read.cancel()
            }
            guard !Task.isCancelled, let data, let image = UIImage(data: data) else { return }
            thumbnail = (url, image)
        }
    }
}
