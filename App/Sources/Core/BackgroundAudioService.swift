import AVFoundation
import Foundation

// MARK: - 后台音频保活（P4）
// 循环播放无声音频，让 iOS 把 App 视为"正在播放音频"，从而延长后台存活时间，
// 提高 Background Fetch 被系统唤醒的概率。音量 0.01 + mixWithOthers，不干扰用户正在播的音乐。
final class BackgroundAudioService: @unchecked Sendable {
    static let shared = BackgroundAudioService()

    private let lock = NSLock()
    private var player: AVAudioPlayer?

    private init() {}

    /// 幂等：已在播则直接返回。失败不抛错（保活只是提高概率，不是续签必需）。
    func ensureStarted() {
        let playing = lock.withLock { player?.isPlaying ?? false }
        if playing { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true, options: [])
            let url = try silentWavURL()
            let p = try AVAudioPlayer(contentsOf: url)
            p.volume = 0.01
            p.numberOfLoops = -1 // 无限循环
            p.play()
            lock.withLock { player = p }
        } catch {
            // 保活失败就放弃，续签仍可走 Background Fetch，只是唤醒概率低一些
        }
    }

    func stop() {
        lock.withLock {
            player?.stop()
            player = nil
        }
    }

    // MARK: - 现场生成 1 秒无声 WAV（8000Hz / 16bit / 单声道，约 16KB）
    private func silentWavURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("p4-silence-1s.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let sampleRate: UInt32 = 8000
        let numSamples: UInt32 = sampleRate // 1 秒
        var data = Data()
        func appendU32(_ v: UInt32) {
            var x = v
            data.append(Data(bytes: &x, count: 4))
        }
        func appendU16(_ v: UInt16) {
            var x = v
            data.append(Data(bytes: &x, count: 2))
        }
        func appendStr(_ s: String) {
            data.append(contentsOf: s.utf8)
        }
        appendStr("RIFF")
        appendU32(36 + numSamples * 2)
        appendStr("WAVE")
        appendStr("fmt ")
        appendU32(16)
        appendU16(1) // PCM
        appendU16(1) // 单声道
        appendU32(sampleRate)
        appendU32(sampleRate * 2) // byteRate
        appendU16(2) // blockAlign
        appendU16(16) // bitsPerSample
        appendStr("data")
        appendU32(numSamples * 2)
        data.append(Data(count: Int(numSamples * 2))) // 全 0 = 无声
        try data.write(to: url, options: .atomic)
        return url
    }
}
