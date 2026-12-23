import Photos
import SwiftUI

/// Android's screenshot card: the video held still, a bar and a pair of buttons
/// to find the frame, and Capture.
///
/// Subtitles are not offered here. Android draws its own and can include them;
/// here they are either burnt into VLC's frame already or drawn by the system
/// over a picture this only gets without them.
struct PlayerFrameCard<Model: PlayerEngine>: View {
    @ObservedObject var model: Model
    let onClose: () -> Void
    /// Says how it went, over the video.
    let onResult: (String) -> Void

    @State private var scrub: Double?
    @State private var hidden = false
    @State private var saving = false

    private static var framesPerSecond: Double { 30 }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            ZStack(alignment: .bottom) {
                // The card covers part of what is being photographed, so a tap
                // on the picture moves it out of the way and back.
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { hidden.toggle() } }
                    .accessibilityHidden(true)

                card
                    .frame(width: geo.size.width * (wide ? 0.5 : 0.93))
                    .padding(.bottom, 32)
                    .opacity(hidden ? 0 : 1)
                    .allowsHitTesting(!hidden)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .onAppear { if model.isPlaying { model.togglePlay() } }
    }

    private var seconds: Double {
        if let scrub { return scrub * model.totalSeconds }
        return model.elapsedSeconds
    }

    private var card: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Screenshot").font(.headline)
                Spacer()
                Button(action: onClose) {
                    PlayerIcon("close").frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Close")
            }

            ChapterScrubber(
                fraction: scrub ?? Double(model.position),
                cuts: [],
                active: scrub != nil,
                onScrub: { scrub = $0 },
                onCommit: { fraction in
                    model.seekExact(seconds: fraction * model.totalSeconds)
                    scrub = nil
                }
            )

            HStack {
                Text("Frame: \(frame(seconds)) / \(frame(model.totalSeconds))")
                Spacer()
                Text(PlayerClock.format(seconds))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.7))

            HStack(spacing: 8) {
                round("skip_prev", "Previous frame") { model.stepFrame(forward: false) }
                round(model.isPlaying ? "pause" : "play", model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                round("skip_next", "Next frame") { model.stepFrame(forward: true) }
                Spacer(minLength: 8)
                Button(action: capture) {
                    HStack(spacing: 8) {
                        if saving {
                            ProgressView().tint(PanuraTheme.onAccent).frame(width: 20, height: 20)
                        } else {
                            PlayerIcon("camera", size: 20)
                        }
                        Text("Capture").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(PanuraTheme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(PanuraTheme.accent, in: Capsule())
                }
                .disabled(saving)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(16)
        .background(Color(hex: 0x1C1B1F), in: RoundedRectangle(cornerRadius: 16))
        // Taps on the card's own ground are not taps on the picture.
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {}
    }

    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PlayerIcon(icon)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.1), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
    }

    private func frame(_ seconds: Double) -> String {
        String(Int((max(0, seconds) * Self.framesPerSecond).rounded()))
    }

    private func capture() {
        saving = true
        Task { @MainActor in
            let result: PhotoSaver.Outcome
            if let image = await model.captureFrame() {
                result = await PhotoSaver.save(image)
            } else {
                result = .failed
            }
            saving = false
            switch result {
            case .saved: onResult("Screenshot saved to Photos")
            case .denied: onResult("Allow Photos access in Settings to save screenshots")
            case .failed: onResult("Failed to capture screenshot")
            }
        }
    }
}

/// Adds a picture to the photo library, asking for permission to add and
/// nothing more.
enum PhotoSaver {
    enum Outcome { case saved, denied, failed }

    static func save(_ image: UIImage) async -> Outcome {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        let saved: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, _ in
                continuation.resume(returning: success)
            }
        }
        return saved ? .saved : .failed
    }
}
