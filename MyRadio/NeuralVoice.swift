import Foundation
import voicevox_core

/// 端末の中だけで動く日本語音声（VOICEVOX Nemo）。通信も利用料もかからない。
/// すべての合成は専用の列で1つずつ行い、使い終えた声は少しだけ残しておく。
final class NeuralVoice: @unchecked Sendable {
    static let shared = NeuralVoice()

    struct Line: Hashable {
        let text: String
        let style: UInt32
        let speed: Double
        let intonation: Double
        let pitch: Double

        init?(_ payload: [String: Any]) {
            guard let text = payload["text"] as? String, !text.isEmpty, text.count <= 600,
                  let style = payload["style"] as? Int, (10000...10008).contains(style) else { return nil }
            func value(_ key: String, _ standard: Double, _ range: ClosedRange<Double>) -> Double {
                min(range.upperBound, max(range.lowerBound, (payload[key] as? NSNumber)?.doubleValue ?? standard))
            }
            self.text = text
            self.style = UInt32(style)
            speed = value("speed", 1, 0.7...1.5)
            intonation = value("intonation", 1, 0.5...1.6)
            pitch = value("pitch", 0, -0.1...0.1)
        }
    }

    private let queue = DispatchQueue(label: "jp.myradio.neuralvoice", qos: .userInitiated)
    // Touched only on the queue.
    private var synthesizer: OpaquePointer?
    private var triedToLoad = false
    private var cache: [Line: Data] = [:]
    private var cacheOrder: [Line] = []
    // Guarded by the lock: newer preparation requests replace older waiting ones.
    private let lock = NSLock()
    private var ticket = 0

    func warmUp() {
        queue.async {
            _ = self.load()
            #if DEBUG
            // Lets an automated launch confirm that both hosts can speak.
            if ProcessInfo.processInfo.environment["RADIO_VOICE_CHECK"] != nil {
                for style in [10007, 10000] {
                    let made = Line(["text": "こんばんは。ラジオの時間です。", "style": style]).flatMap { self.make($0) }
                    NSLog("MyRadio neural voice: check style %d -> %d bytes", style, made?.count ?? 0)
                }
            }
            #endif
        }
    }

    func prepare(_ lines: [Line]) {
        lock.lock(); ticket += 1; let mine = ticket; lock.unlock()
        for line in lines.prefix(4) {
            queue.async {
                self.lock.lock(); let current = self.ticket == mine; self.lock.unlock()
                if current { _ = self.make(line) }
            }
        }
    }

    func synthesize(_ line: Line, completion: @escaping (Data?) -> Void) {
        queue.async {
            let data = self.make(line)
            DispatchQueue.main.async { completion(data) }
        }
    }

    private func load() -> OpaquePointer? {
        if triedToLoad { return synthesizer }
        triedToLoad = true
        let started = Date()
        guard let folder = Bundle.main.url(forResource: "voice", withExtension: nil) else {
            NSLog("MyRadio neural voice: files are missing")
            return nil
        }
        var runtime: OpaquePointer?
        var dictionary: OpaquePointer?
        var model: OpaquePointer?
        var made: OpaquePointer?
        func ok(_ code: Int32, _ step: String) -> Bool {
            if code != 0 { NSLog("MyRadio neural voice: %@ failed (%d)", step, code) }
            return code == 0
        }
        guard ok(voicevox_onnxruntime_init_once(&runtime), "runtime"),
              ok(voicevox_open_jtalk_rc_new(folder.appendingPathComponent("open_jtalk_dic_utf_8-1.11").path, &dictionary), "dictionary") else { return nil }
        defer { voicevox_open_jtalk_rc_delete(dictionary) }
        var options = voicevox_make_default_initialize_options()
        options.cpu_num_threads = UInt16(max(1, min(3, ProcessInfo.processInfo.activeProcessorCount - 1)))
        guard ok(voicevox_synthesizer_new(runtime, dictionary, options, &made), "synthesizer"),
              ok(voicevox_voice_model_file_open(folder.appendingPathComponent("n0.vvm").path, &model), "model file") else { return nil }
        defer { voicevox_voice_model_file_delete(model) }
        guard ok(voicevox_synthesizer_load_voice_model(made, model, voicevox_make_default_load_voice_model_options()), "model") else { return nil }
        synthesizer = made
        NSLog("MyRadio neural voice: ready in %.2fs", Date().timeIntervalSince(started))
        return made
    }

    private func make(_ line: Line) -> Data? {
        if let ready = cache[line] { return ready }
        guard let engine = load() else { return nil }
        let started = Date()
        var queryPointer: UnsafeMutablePointer<CChar>?
        guard voicevox_synthesizer_create_audio_query(engine, line.text, line.style, &queryPointer) == 0,
              let query = queryPointer else { return nil }
        let original = String(cString: query)
        voicevox_json_free(query)
        guard var settings = (try? JSONSerialization.jsonObject(with: Data(original.utf8))) as? [String: Any] else { return nil }
        settings["speedScale"] = line.speed
        settings["intonationScale"] = line.intonation
        settings["pitchScale"] = line.pitch
        settings["volumeScale"] = 1.6
        settings["prePhonemeLength"] = 0.04
        settings["postPhonemeLength"] = 0.08
        guard let bytes = try? JSONSerialization.data(withJSONObject: settings),
              let edited = String(data: bytes, encoding: .utf8) else { return nil }
        var length: UInt = 0
        var wav: UnsafeMutablePointer<UInt8>?
        guard voicevox_synthesizer_synthesis(engine, edited, line.style, voicevox_make_default_synthesis_options(), &length, &wav) == 0,
              let audio = wav else { return nil }
        let data = Data(bytes: audio, count: Int(length))
        voicevox_wav_free(audio)
        NSLog("MyRadio neural voice: style %d, %d chars, %.1fs of speech in %.2fs", line.style, line.text.count, Double(data.count) / 48000, Date().timeIntervalSince(started))
        cache[line] = data
        cacheOrder.append(line)
        if cacheOrder.count > 14 { cache[cacheOrder.removeFirst()] = nil }
        return data
    }
}
