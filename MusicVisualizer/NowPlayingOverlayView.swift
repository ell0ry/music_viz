import SwiftUI

struct NowPlayingOverlayView: View {
    let trackName: String
    let artistName: String?
    let artwork: UIImage?

    var body: some View {
        VStack {
            Spacer()

            HStack {
                HStack(spacing: 16) {
                    if let artwork {
                        Image(uiImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(trackName)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if let artistName {
                            Text(artistName)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))

                Spacer()
            }
            .padding(.leading, 60)
            .padding(.bottom, 60)
        }
    }
}
