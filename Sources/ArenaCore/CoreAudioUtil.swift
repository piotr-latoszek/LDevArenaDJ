import AVFoundation
import CoreAudio
import AudioToolbox
import Synchronization

public struct OutputDevice: Identifiable, Hashable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
}

public enum CoreAudioUtil {
    static func address(_ sel: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    public static func outputDevices() -> [OutputDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard outputChannels(id) > 0 else { return nil }
            return OutputDevice(id: id, uid: string(id, kAudioDevicePropertyDeviceUID) ?? "\(id)",
                                name: string(id, kAudioObjectPropertyName) ?? "Urządzenie \(id)")
        }
    }

    public static func defaultOutputDevice() -> AudioDeviceID {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    static func outputChannels(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = address(sel)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func uint32(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var addr = address(sel, scope)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v)
        return v
    }

    public static func deviceName(_ id: AudioDeviceID) -> String { string(id, kAudioObjectPropertyName) ?? "?" }
    public static func deviceUID(_ id: AudioDeviceID) -> String? { string(id, kAudioDevicePropertyDeviceUID) }

    public static func currentDevice(of au: AudioUnit) -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioUnitGetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size)
        return id
    }

    @discardableResult
    public static func setCurrentDevice(_ id: AudioDeviceID, of au: AudioUnit) -> Bool {
        var dev = id
        return AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &dev, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }

    @discardableResult
    public static func setBufferFrameSize(_ frames: UInt32, device: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyBufferFrameSize)
        var v = frames
        return AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }

    public static func bufferFrameSize(_ device: AudioDeviceID) -> UInt32 {
        uint32(device, kAudioDevicePropertyBufferFrameSize)
    }

    /// Deklarowana latencja prezentacji (urządzenie + strumień) w ramkach oraz safety offset.
    public static func outputLatencyFrames(_ device: AudioDeviceID) -> (latency: UInt32, safety: UInt32) {
        let dev = uint32(device, kAudioDevicePropertyLatency, kAudioDevicePropertyScopeOutput)
        let safety = uint32(device, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyScopeOutput)
        var stream: UInt32 = 0
        var addr = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size >= 4 {
            var ids = [AudioStreamID](repeating: 0, count: Int(size) / 4)
            if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &ids) == noErr, let first = ids.first {
                stream = uint32(first, kAudioStreamPropertyLatency)
            }
        }
        return (dev + stream, safety)
    }

    public static func nominalSampleRate(_ device: AudioDeviceID) -> Double {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var v: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &v)
        return v
    }
}

public enum HostClock {
    static let tb: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return t
    }()
    @inline(__always) public static func nanos(_ ticks: UInt64) -> UInt64 {
        ticks &* UInt64(tb.numer) / UInt64(tb.denom)
    }
    @inline(__always) public static func nowNanos() -> UInt64 { nanos(mach_absolute_time()) }
    /// NSEvent.timestamp (sekundy od startu systemu, zegar mach_absolute_time) -> ns
    public static func nanos(fromUptime t: TimeInterval) -> UInt64 { UInt64(max(0, t) * 1e9) }
}

/// Podsłuch na wyjściu (render notify jednostki wyjściowej). Działa w wątku czasu rzeczywistego:
/// tylko operacje atomowe, bez alokacji i blokad.
public final class RenderTap: @unchecked Sendable {
    let peakL = Atomic<UInt32>(0)
    let peakR = Atomic<UInt32>(0)
    let armed = Atomic<Bool>(false)
    let detectedNs = Atomic<UInt64>(0)
    let detectedCbNs = Atomic<UInt64>(0)
    let lastSoundNs = Atomic<UInt64>(0)
    let renderCount = Atomic<UInt64>(0)
    let soundFrames = Atomic<UInt64>(0)
    let outRateBits = Atomic<UInt64>(48_000.0.bitPattern)
    let threshold: Float = 1e-7

    public init() {}

    public var renders: UInt64 { renderCount.load(ordering: .relaxed) }
    public var framesWithSound: UInt64 { soundFrames.load(ordering: .relaxed) }
    public func resetSoundFrames() { soundFrames.store(0, ordering: .relaxed) }

    /// Szczyty od ostatniego odczytu (zerowane przy odczycie).
    public func takePeaks() -> (Float, Float) {
        (Float(bitPattern: peakL.exchange(0, ordering: .relaxed)),
         Float(bitPattern: peakR.exchange(0, ordering: .relaxed)))
    }

    /// Czas (ns) ostatniego bufora wyjściowego zawierającego dźwięk.
    public var lastSoundNanos: UInt64 { lastSoundNs.load(ordering: .acquiring) }

    public func arm() {
        detectedNs.store(0, ordering: .releasing)
        armed.store(true, ordering: .releasing)
    }
    public func disarm() { armed.store(false, ordering: .releasing) }
    /// Czas (ns, zegar hosta) pierwszej niezerowej próbki od uzbrojenia; 0 = jeszcze nie.
    public var detectedNanos: UInt64 { detectedNs.load(ordering: .acquiring) }
    /// Czas wywołania callbacku renderu, w którym wykryto dźwięk (diagnostyka).
    public var detectedCallbackNanos: UInt64 { detectedCbNs.load(ordering: .acquiring) }

    func setOutputRate(_ r: Double) { outRateBits.store(r.bitPattern, ordering: .relaxed) }

    @inline(__always)
    func process(_ ts: UnsafePointer<AudioTimeStamp>, _ frames: UInt32, _ io: UnsafeMutablePointer<AudioBufferList>) {
        renderCount.wrappingAdd(1, ordering: .relaxed)
        let abl = UnsafeMutableAudioBufferListPointer(io)
        let n = Int(frames)
        var mL: Float = 0, mR: Float = 0
        var first = -1
        var last = -1
        for (ci, buf) in abl.enumerated() {
            guard let d = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let chs = Int(buf.mNumberChannels)
            let total = min(Int(buf.mDataByteSize) / 4, n * max(1, chs))
            var i = 0
            while i < total {
                let v = abs(d[i])
                if v > threshold {
                    let frame = chs > 1 ? i / chs : i
                    if first < 0 || frame < first { first = frame }
                    if frame > last { last = frame }
                }
                let isLeft = chs > 1 ? (i % chs == 0) : (ci == 0)
                if isLeft { if v > mL { mL = v } } else { if v > mR { mR = v } }
                i += 1
            }
        }
        if mL > Float(bitPattern: peakL.load(ordering: .relaxed)) { peakL.store(mL.bitPattern, ordering: .relaxed) }
        if mR > Float(bitPattern: peakR.load(ordering: .relaxed)) { peakR.store(mR.bitPattern, ordering: .relaxed) }
        guard first >= 0 else { return }
        soundFrames.wrappingAdd(UInt64(last - first + 1), ordering: .relaxed)
        let hostNs: UInt64
        if ts.pointee.mFlags.contains(.hostTimeValid) {
            hostNs = HostClock.nanos(ts.pointee.mHostTime)
        } else {
            hostNs = HostClock.nowNanos()
        }
        let rate = Double(bitPattern: outRateBits.load(ordering: .relaxed))
        let at = hostNs &+ UInt64(Double(first) / rate * 1e9)
        lastSoundNs.store(hostNs &+ UInt64(Double(last) / rate * 1e9), ordering: .releasing)
        if armed.load(ordering: .acquiring) {
            armed.store(false, ordering: .relaxed)
            detectedCbNs.store(HostClock.nowNanos(), ordering: .relaxed)
            detectedNs.store(at, ordering: .releasing)
        }
    }
}

let renderNotifyCallback: AURenderCallback = { refCon, flags, ts, bus, frames, io in
    guard flags.pointee.contains(.unitRenderAction_PostRender), bus == 0, let io else { return noErr }
    let tap = Unmanaged<RenderTap>.fromOpaque(refCon).takeUnretainedValue()
    tap.process(ts, frames, io)
    return noErr
}
