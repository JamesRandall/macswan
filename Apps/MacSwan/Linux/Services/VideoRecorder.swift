import SwanKit
import CGStreamer
import Foundation

/// Records the picture and sound to a movie with GStreamer, at the console's
/// own time, so it plays at the right speed whatever the computer was doing.
final class VideoRecorder: @unchecked Sendable {
    let url: URL
    private let hz: Double
    private let lock = NSLock()
    private var pipeline: UnsafeMutablePointer<GstElement>?
    private var bus: UnsafeMutablePointer<GstBus>?
    private var video: UnsafeMutablePointer<GstAppSrc>?, audio: UnsafeMutablePointer<GstAppSrc>?
    /// Settled by the first picture.
    private var size = (width: 0, height: 0)
    private var start: UInt64?
    private var written: UInt64 = 0
    private var failure: String?
    private let encoder: String, sound: String

    /// (Its shape's the first picture's, so which way up it is needn't be said.)
    init(url: URL, hz: Double, upright: Bool) throws {
        (self.url, self.hz) = (url, hz)
        gst_init(nil, nil)
        let have = { (all: [(String, String)]) in
            all.first { name, _ in
                guard let f = gst_element_factory_find(name) else { return false }
                gst_object_unref(UnsafeMutableRawPointer(f))
                return true
            }
        }
        guard let v = have([("x264enc", "bitrate=8000 speed-preset=veryfast"), ("openh264enc", "bitrate=8000000"), ("vah264enc", "bitrate=8000")]) else {
            throw SwanError("There’s nothing here to make H.264 with. GStreamer’s “ugly” plugins have it.")
        }
        guard let a = have([("avenc_aac", "bitrate=192000"), ("voaacenc", "bitrate=192000"), ("fdkaacenc", "bitrate=192000")]) else {
            throw SwanError("There’s nothing here to make AAC sound with. GStreamer’s “libav” plugins have it.")
        }
        (encoder, sound) = (v.0 + " " + v.1, a.0 + " " + a.1)
        // (Now, so that a folder that can't be written to is known about now.)
        try? FileManager.default.removeItem(at: url)
        try Data().write(to: url)
    }

    private func begin(_ p: Picture) {
        // Whole lines, and a width to make the dots the shape they were.
        let h = p.height * max(1, (576 + p.height - 1) / p.height), w = Int((Double(h) * p.aspect / 2).rounded()) * 2
        size = (w, h / 2 * 2)
        let rate = Int(Swan.soundRate.rounded())
        let description = """
            appsrc name=video format=time block=true max-buffers=60 caps=video/x-raw,format=RGBx,width=\(size.width),height=\(size.height),framerate=0/1,max-framerate=120/1 \
              ! queue ! videoconvert ! \(encoder) ! h264parse ! queue ! mux. \
            appsrc name=audio format=time block=true max-bytes=\(rate * 8) caps=audio/x-raw,format=S16LE,rate=\(rate),channels=2,layout=interleaved \
              ! queue ! audioconvert ! audioresample ! audio/x-raw,rate=48000 ! \(sound) ! queue ! mux. \
            mp4mux name=mux ! filesink name=file
            """
        var error: UnsafeMutablePointer<GError>?
        pipeline = gst_parse_launch(description, &error)
        if let error { failure = String(cString: error.pointee.message); g_error_free(error) }
        guard let pipeline, failure == nil, let sink = gst_bin_get_by_name(UnsafeMutableRawPointer(pipeline).assumingMemoryBound(to: GstBin.self), "file") else { return }
        linux_gst_set_string(sink, "location", url.path)
        gst_object_unref(sink)
        (video, audio, bus) = (linux_gst_app_src(pipeline, "video"), linux_gst_app_src(pipeline, "audio"), gst_element_get_bus(pipeline))
        if gst_element_set_state(pipeline, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE { failure = problem() ?? "GStreamer wouldn’t start." }
    }

    private func problem() -> String? {
        guard let bus, let m = gst_bus_pop_filtered(bus, GST_MESSAGE_ERROR) else { return nil }
        defer { gst_message_unref(m) }
        guard let t = linux_gst_error_text(m) else { return nil }
        defer { g_free(t) }
        return String(cString: t)
    }

    func add(_ p: Picture, at now: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if start == nil { start = now; begin(p) }
        if failure == nil { failure = problem() }
        guard now >= start!, failure == nil, let video else { return }
        let (w, h) = size, high = min(h, Int((Double(w) / p.aspect).rounded())), wide = min(w, Int((Double(high) * p.aspect).rounded()))
        guard let fits = p.image?.scaled(width: wide, height: high) else { return }
        var px = fits.pixels
        if wide != w || high != h {
            // (Its shape's changed since: so it goes in the middle.)
            var all = [UInt32](repeating: 0xFF00_0000, count: w * h)
            let (x0, y0) = ((w - wide) / 2, (h - high) / 2)
            for y in 0..<high { all.replaceSubrange((y0 + y) * w + x0..<(y0 + y) * w + x0 + wide, with: px[y * wide..<(y + 1) * wide]) }
            px = all
        }
        let at = GstClockTime(Double(now - start!) / hz * 1e9)
        let b = px.withUnsafeBytes { linux_gst_buffer($0.baseAddress, gsize($0.count), at, GstClockTime.max) }
        _ = gst_app_src_push_buffer(video, b)
    }

    func add(sound s: UnsafeBufferPointer<Int16>) {
        lock.lock(); defer { lock.unlock() }
        guard start != nil, failure == nil, let audio, s.count >= 2 else { return }
        let rate = Swan.soundRate, n = UInt64(s.count / 2)
        let b = linux_gst_buffer(s.baseAddress, gsize(s.count * 2), GstClockTime(Double(written) / rate * 1e9), GstClockTime(Double(n) / rate * 1e9))
        written += n
        _ = gst_app_src_push_buffer(audio, b)
    }

    func finish() async throws {
        // (It waits for the file: somewhere other than here.)
        let r: String? = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: self.end()) } }
        if let r { throw SwanError(r) }
    }
    private func end() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let pipeline else {
            try? FileManager.default.removeItem(at: url)
            return failure ?? "Nothing was recorded: the console was paused."
        }
        if failure == nil, let video, let audio {
            gst_app_src_end_of_stream(video)
            gst_app_src_end_of_stream(audio)
            if let m = gst_bus_timed_pop_filtered(bus, 30_000_000_000, GstMessageType(rawValue: GST_MESSAGE_EOS.rawValue | GST_MESSAGE_ERROR.rawValue)) {
                if let t = linux_gst_error_text(m) { failure = String(cString: t); g_free(t) }
                gst_message_unref(m)
            } else { failure = "The movie wouldn’t finish." }
        }
        gst_element_set_state(pipeline, GST_STATE_NULL)
        if let video { linux_gst_unref_app_src(video) }
        if let audio { linux_gst_unref_app_src(audio) }
        if let bus { gst_object_unref(bus) }
        gst_object_unref(pipeline)
        (self.pipeline, video, audio, bus) = (nil, nil, nil, nil)
        return failure
    }
}
