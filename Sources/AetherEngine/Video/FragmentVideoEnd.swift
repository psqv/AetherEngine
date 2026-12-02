import Foundation

/// Where the video of a produced fMP4 segment ends on the item axis, read back from its bytes.
///
/// A folded index that AVPlayer reaches by playing on (`VideoSegmentProvider.foldReanchorContinuesRun`)
/// is rebuilt by a producer whose gate opens after the hole. AVPlayer is in the middle of a run there,
/// so it carries on from where the segment before the fold ENDED, not from where the playlist says the
/// folded index starts: a pin to the advertised start leaves the stretch between the two empty on both
/// tracks, the picture waits it out and the sound does not, and every such seam moves the sound that
/// far ahead of the picture for the rest of the session (measured by ear on an Apple TV 4K, 2nd
/// generation, on a Matroska file with zeroed clusters at about 1188 s and 1316 s). The producer's own
/// segments end exactly where their bytes say, so this reads them rather than any ledger.
enum FragmentVideoEnd {
    /// The muxer writes video as the first stream, so its track is 1 (`MP4SegmentMuxer`).
    static let videoTrackID: UInt32 = 1

    /// Seconds at which the last video sample of `segment` ends: its fragment's `tfdt` plus the
    /// durations its `trun` boxes give, in the timescale the init segment's `mdhd` declares for the
    /// video track. nil when either is missing or malformed.
    static func seconds(initSegment: Data, segment: Data) -> Double? {
        guard let timescale = videoTimescale(initSegment: initSegment), timescale > 0,
              let end = videoEndTicks(segment: segment) else { return nil }
        return Double(end) / Double(timescale)
    }

    static func videoTimescale(initSegment: Data) -> UInt32? {
        let bytes = [UInt8](initSegment)
        for moov in boxes(bytes, 0, bytes.count) where moov.type == "moov" {
            for trak in boxes(bytes, moov.body, moov.end) where trak.type == "trak" {
                var trackID: UInt32?
                var timescale: UInt32?
                for child in boxes(bytes, trak.body, trak.end) where child.body < child.end {
                    if child.type == "tkhd" {
                        let version = bytes[child.body]
                        trackID = be32(bytes, child.body + (version == 1 ? 20 : 12))
                    } else if child.type == "mdia" {
                        for mdhd in boxes(bytes, child.body, child.end) where mdhd.type == "mdhd" && mdhd.body < mdhd.end {
                            let version = bytes[mdhd.body]
                            timescale = be32(bytes, mdhd.body + (version == 1 ? 20 : 12))
                        }
                    }
                }
                if trackID == videoTrackID { return timescale }
            }
        }
        return nil
    }

    /// The furthest end of the video track over every fragment in `segment`, in its own timescale.
    static func videoEndTicks(segment: Data) -> UInt64? {
        let bytes = [UInt8](segment)
        var furthest: UInt64?
        for moof in boxes(bytes, 0, bytes.count) where moof.type == "moof" {
            for traf in boxes(bytes, moof.body, moof.end) where traf.type == "traf" {
                var trackID: UInt32?
                var defaultDuration: UInt32 = 0
                var decodeTime: UInt64?
                var total: UInt64 = 0
                for child in boxes(bytes, traf.body, traf.end) where child.body + 4 <= child.end {
                    let flags = Int(be32(bytes, child.body) ?? 0) & 0x00FF_FFFF
                    let version = bytes[child.body]
                    var p = child.body + 4
                    switch child.type {
                    case "tfhd":
                        trackID = be32(bytes, p); p += 4
                        if flags & 0x01 != 0 { p += 8 }
                        if flags & 0x02 != 0 { p += 4 }
                        if flags & 0x08 != 0 { defaultDuration = be32(bytes, p) ?? 0 }
                    case "tfdt":
                        decodeTime = version == 1 ? be64(bytes, p) : be32(bytes, p).map(UInt64.init)
                    case "trun":
                        guard let count = be32(bytes, p) else { return nil }
                        p += 4
                        if flags & 0x01 != 0 { p += 4 }
                        if flags & 0x04 != 0 { p += 4 }
                        for _ in 0..<count {
                            var duration = defaultDuration
                            if flags & 0x100 != 0 { guard let d = be32(bytes, p) else { return nil }; duration = d; p += 4 }
                            if flags & 0x200 != 0 { p += 4 }
                            if flags & 0x400 != 0 { p += 4 }
                            if flags & 0x800 != 0 { p += 4 }
                            total += UInt64(duration)
                        }
                    default:
                        break
                    }
                }
                if trackID == videoTrackID, let decodeTime {
                    furthest = max(furthest ?? 0, decodeTime + total)
                }
            }
        }
        return furthest
    }

    private struct Box { let type: String; let body: Int; let end: Int }

    private static func boxes(_ b: [UInt8], _ start: Int, _ end: Int) -> [Box] {
        var out: [Box] = []
        var p = start
        while p + 8 <= end, let size32 = be32(b, p) {
            let type = String(decoding: b[(p + 4)..<(p + 8)], as: UTF8.self)
            var header = 8
            var size = Int(size32)
            if size32 == 1 {
                guard let large = be64(b, p + 8), large <= UInt64(Int.max) else { break }
                size = Int(large); header = 16
            } else if size32 == 0 {
                size = end - p
            }
            guard size >= header, p + size <= end else { break }
            out.append(Box(type: type, body: p + header, end: p + size))
            p += size
        }
        return out
    }

    private static func be32(_ b: [UInt8], _ p: Int) -> UInt32? {
        guard p >= 0, p + 4 <= b.count else { return nil }
        return b[p..<(p + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func be64(_ b: [UInt8], _ p: Int) -> UInt64? {
        guard p >= 0, p + 8 <= b.count else { return nil }
        return b[p..<(p + 8)].reduce(0) { $0 << 8 | UInt64($1) }
    }
}
