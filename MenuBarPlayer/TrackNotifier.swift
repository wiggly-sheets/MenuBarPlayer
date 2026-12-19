import Foundation
import AppKit
import UserNotifications

/// Posts a local notification when the playing track changes.
@MainActor
final class TrackNotifier {
    private let coordinator: Coordinator
    private let settings: AppSettings
    private var lastNotifiedIdentity: String?

    init(coordinator: Coordinator, settings: AppSettings) {
        self.coordinator = coordinator
        self.settings = settings
    }

    func noteTrack() {
        guard let track = coordinator.state.track else {
            lastNotifiedIdentity = nil
            return
        }
        let key = track.title + "|" + track.artist + "|" + track.album
        let previous = lastNotifiedIdentity
        defer { lastNotifiedIdentity = key }
        guard settings.notificationsEnabled, let previous, previous != key else { return }
        postTrackNotification(track: track)
    }

    private func postTrackNotification(track: Track) {
        let content = UNMutableNotificationContent()
        content.title = track.title
        content.body = [track.album, track.artist]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        let requestID = "track-change"
        // Local artwork attaches immediately; remote art upgrades below.
        if let url = track.artworkURL, url.isFileURL, FileManager.default.fileExists(atPath: url.path),
           let attachment = try? UNNotificationAttachment(identifier: "art", url: url) {
            content.attachments = [attachment]
        }
        Task { try? await center.add(UNNotificationRequest(identifier: requestID, content: content, trigger: nil)) }
        guard let url = track.artworkURL, !url.isFileURL else { return }
        Task { @MainActor in
            guard let image = await ArtworkStore.shared.image(for: url),
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return }
            let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("mbp-notif-art.png")
            guard (try? png.write(to: fileURL, options: .atomic)) != nil,
                  let attachment = try? UNNotificationAttachment(identifier: "art", url: fileURL) else { return }
            content.attachments = [attachment]
            try? await center.add(UNNotificationRequest(identifier: requestID, content: content, trigger: nil))
        }
    }
}
