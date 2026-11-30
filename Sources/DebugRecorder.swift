import Foundation

/// Writes every input report to a CSV for offline analysis (Tools/analyze_capture.py).
/// Raw counts only; the raw hex column keeps bytes we do not decode yet.
final class DebugRecorder {
    static let header = "host_s,side,len,counter,buttons,mouse_x,mouse_y,motion_ts,ax,ay,az,gx,gy,gz,raw_hex"
    let url: URL
    private let handle: FileHandle
    private(set) var rows = 0

    init(directory: URL, now: Date = Date()) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        url = directory.appendingPathComponent("capture-\(f.string(from: now)).csv")
        FileManager.default.createFile(atPath: url.path, contents: Data((Self.header + "\n").utf8))
        handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
    }

    static func row(hostTime: Double, side: Side, report r: Report, raw: Data) -> String {
        let imu: String
        if let m = r.imu {
            imu = "\(m.motionTimestamp),\(m.accel.x),\(m.accel.y),\(m.accel.z),\(m.gyro.x),\(m.gyro.y),\(m.gyro.z)"
        } else {
            imu = ",,,,,,"
        }
        let rawHex = raw.map { String(format: "%02x", $0) }.joined()
        return String(format: "%.6f,", hostTime) + "\(side.rawValue),\(r.length),\(r.counter),"
            + String(format: "0x%08X", r.buttons) + ",\(r.mouseX),\(r.mouseY),\(imu),\(rawHex)"
    }

    func write(hostTime: Double, side: Side, report: Report, raw: Data) {
        handle.write(Data((Self.row(hostTime: hostTime, side: side, report: report, raw: raw) + "\n").utf8))
        rows += 1
    }

    func close() { try? handle.close() }
}
