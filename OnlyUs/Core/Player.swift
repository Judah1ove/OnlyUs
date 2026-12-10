import Foundation
import AVFoundation
import SwiftUI
import UIKit
import CoreImage

/**
 Serves encrypted vault files to AVPlayer through a custom URL scheme (ouvault://media/<id>).
 AVPlayer asks for byte ranges; each range is decrypted in memory and handed over. No
 decrypted file is ever written.
 */
final class VaultResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let reader: VaultReader
    private let contentType: String
    let queue = DispatchQueue(label: "onlyus.loader", qos: .userInitiated)

    init(reader: VaultReader, contentType: String) {
        self.reader = reader
        self.contentType = contentType
    }

    deinit { reader.close() }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = reader.plainLength
            info.isByteRangeAccessSupported = true
        }
        guard let dataRequest = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return true
        }
        // Serve on a worker queue so one long request never blocks seeks or other requests.
        let reader = self.reader
        DispatchQueue.global(qos: .userInitiated).async {
            var offset = dataRequest.currentOffset != 0 ? dataRequest.currentOffset : dataRequest.requestedOffset
            let end: Int64 = dataRequest.requestsAllDataToEndOfResource
                ? reader.plainLength
                : min(reader.plainLength, dataRequest.requestedOffset + Int64(dataRequest.requestedLength))
            do {
                while offset < end {
                    if loadingRequest.isCancelled || loadingRequest.isFinished { return }
                    let len = Int(min(Int64(512 * 1024), end - offset))
                    let data = try reader.read(offset: offset, length: len)
                    if data.isEmpty { break }
                    dataRequest.respond(with: data)
                    offset += Int64(data.count)
                }
                if !loadingRequest.isCancelled { loadingRequest.finishLoading() }
            } catch {
                if !loadingRequest.isCancelled { loadingRequest.finishLoading(with: error) }
            }
        }
        return true
    }
}

/// The one shared player: only one video plays (and makes sound) at a time.
@MainActor
final class PlayerController: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var currentId: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published var position: Double = 0     // seconds
    @Published private(set) var duration: Double = 0
    @Published private(set) var rate: Float = 1
    @Published private(set) var muted = false
    @Published private(set) var looping = true
    @Published private(set) var error: String?

    private weak var store: LibraryStore?
    private var loader: VaultResourceLoader?
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var lastSaved = Date.distantPast
    private var owner: UUID?
    private var frameOutput: AVPlayerItemVideoOutput?

    init(store: LibraryStore) {
        self.store = store
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let s = store.settings
        rate = Float(s.playbackSpeed)
        looping = s.loopVideos
        muted = s.startMuted
        player.isMuted = muted
        player.automaticallyWaitsToMinimizeStalling = false

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in self?.tick(t) }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = p.timeControlStatus == .playing
                self.isBuffering = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if !self.isPlaying { self.persist() }
            }
        })
    }

    private func tick(_ t: CMTime) {
        let s = CMTimeGetSeconds(t)
        if s.isFinite { position = s }
        if let d = player.currentItem?.duration, d.isNumeric {
            let ds = CMTimeGetSeconds(d)
            if ds.isFinite && ds > 0 && ds != duration {
                duration = ds
                if let id = currentId, let item = store?.mediaItem(id), item.durationMs <= 0 {
                    let size = player.currentItem?.presentationSize ?? .zero
                    store?.repairMedia(id, durationMs: Int64(ds * 1000), width: Int(size.width), height: Int(size.height))
                }
            }
        }
        if isPlaying && Date().timeIntervalSince(lastSaved) > 5 { persist() }
    }

    func load(_ item: MediaItem, autoplay: Bool) {
        error = nil
        if currentId != item.id {
            persist()
            stopObservingItem()
            guard let store, let reader = try? store.vault.reader(for: item.id) else {
                error = "This video couldn't be opened."
                return
            }
            let loader = VaultResourceLoader(reader: reader, contentType: item.contentType)
            self.loader = loader
            let asset = AVURLAsset(url: URL(string: "ouvault://media/\(item.id)")!)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            let playerItem = AVPlayerItem(asset: asset)
            currentId = item.id
            position = 0
            duration = Double(item.durationMs) / 1000
            player.replaceCurrentItem(with: playerItem)
            observations.append(playerItem.observe(\.status, options: [.new]) { [weak self] it, _ in
                Task { @MainActor in
                    if it.status == .failed {
                        self?.error = "This video's format isn't supported on this device."
                    }
                }
            })
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: playerItem, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.ended() }
            }
            if store.settings.resumePlayback, let saved = store.mediaItem(item.id)?.playbackPosMs,
               saved > 0, item.durationMs == 0 || saved < item.durationMs - 3000 {
                player.seek(to: CMTime(seconds: Double(saved) / 1000, preferredTimescale: 600))
            }
        }
        if autoplay { play() }
    }

    private func stopObservingItem() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if observations.count > 1 { observations.removeLast(observations.count - 1) }
    }

    private func ended() {
        if looping {
            player.seek(to: .zero)
            player.playImmediately(atRate: rate)
        } else {
            if let id = currentId { store?.savePlayback(mediaId: id, ms: 0) }
        }
    }

    /// Screens claim the shared player while they show it; leaving only stops playback
    /// if no newer screen has taken it over.
    func claim(_ token: UUID) { owner = token }
    func release(_ token: UUID) {
        guard owner == token else { return }
        owner = nil
        stop()
    }

    /// Grabs the frame currently shown, for picking a cover. Returns JPEG data.
    func attachFrameOutput() {
        guard let item = player.currentItem else { return }
        if let frameOutput, item.outputs.contains(frameOutput) { return }
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(out)
        frameOutput = out
    }

    func currentFrameJPEG() -> Data? {
        guard let out = frameOutput, let item = player.currentItem, item.outputs.contains(out) else { return nil }
        let t = item.currentTime()
        guard let buffer = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(ci, from: ci.extent) else { return nil }
        var image = UIImage(cgImage: cg)
        let maxSide: CGFloat = 1600
        let size = image.size
        if max(size.width, size.height) > maxSide {
            let scale = maxSide / max(size.width, size.height)
            let target = CGSize(width: size.width * scale, height: size.height * scale)
            image = UIGraphicsImageRenderer(size: target).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        }
        return image.jpegData(compressionQuality: 0.88)
    }

    func play() { player.playImmediately(atRate: rate) }
    func pause() { player.pause() }
    func toggle() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        let s = max(0, min(seconds, duration > 0 ? duration : seconds))
        position = s
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func seek(by delta: Double) { seek(to: position + delta) }

    func setRate(_ r: Float) {
        rate = r
        if isPlaying { player.rate = r }
    }

    func setMuted(_ m: Bool) { muted = m; player.isMuted = m }
    func setLooping(_ l: Bool) { looping = l }

    func stop() {
        persist()
        player.pause()
        player.replaceCurrentItem(with: nil)
        stopObservingItem()
        loader = nil
        frameOutput = nil
        currentId = nil
        position = 0
        duration = 0
    }

    private func persist() {
        guard let id = currentId, let store, store.settings.resumePlayback else { return }
        let ms = Int64(position * 1000)
        guard ms > 0 else { return }
        lastSaved = Date()
        store.savePlayback(mediaId: id, ms: ms)
    }
}

/// AVPlayerLayer host. Nothing is drawn over the picture.
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspect

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.backgroundColor = .clear
        v.playerLayer.player = player
        v.playerLayer.videoGravity = gravity
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
        v.playerLayer.videoGravity = gravity
    }

    static func dismantleUIView(_ v: PlayerView, coordinator: ()) {
        v.playerLayer.player = nil
    }
}
