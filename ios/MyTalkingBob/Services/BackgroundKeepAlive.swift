import AVFoundation
import Foundation
import UIKit

/// Keeps the iOS 12 socket alive in background on jailbroken / VoIP devices when enabled in settings.
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()

    private var silentPlayer: AVAudioPlayer?
    private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
    private var isPausedForInteraction = false

    private init() {}

    func startIfEnabled() {
        guard AppSettings.shared.backgroundKeepAliveEnabled, !isPausedForInteraction else { return }
        ensureSilentPlayer()
        if silentPlayer?.isPlaying == false {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            silentPlayer?.play()
        }
    }

    func stop() {
        silentPlayer?.stop()
        endBackgroundTask()
    }

    func pauseForAudioInteraction() {
        isPausedForInteraction = true
        silentPlayer?.stop()
    }

    func resumeIfNeeded() {
        isPausedForInteraction = false
        startIfEnabled()
    }

    func beginShortBackgroundTask() {
        endBackgroundTask()
        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "BobKeepAlive") { [weak self] in
            self?.endBackgroundTask()
        }
    }

    func endBackgroundTask() {
        if bgTaskId != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskId)
            bgTaskId = .invalid
        }
    }

    private func ensureSilentPlayer() {
        if silentPlayer != nil { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bob-silence.wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            let wavData = generateSilentWav(durationSeconds: 1, sampleRate: 8000)
            try? wavData.write(to: url)
        }
        if let player = try? AVAudioPlayer(contentsOf: url) {
            player.volume = 0.0
            player.numberOfLoops = -1
            player.prepareToPlay()
            silentPlayer = player
        }
    }

    private func generateSilentWav(durationSeconds: Int, sampleRate: Int) -> Data {
        let numSamples = durationSeconds * sampleRate
        let dataSize = UInt32(numSamples * 2)
        let chunkSize = UInt32(36 + dataSize)

        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        data.append(littleEndian(chunkSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(littleEndian(UInt32(16))) // PCM
        data.append(littleEndian(UInt16(1)))  // Linear PCM
        data.append(littleEndian(UInt16(1)))  // Mono
        data.append(littleEndian(UInt32(sampleRate)))
        data.append(littleEndian(UInt32(sampleRate * 2)))
        data.append(littleEndian(UInt16(2)))
        data.append(littleEndian(UInt16(16)))
        data.append("data".data(using: .ascii)!)
        data.append(littleEndian(dataSize))
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private func littleEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: MemoryLayout<T>.size)
    }
}
