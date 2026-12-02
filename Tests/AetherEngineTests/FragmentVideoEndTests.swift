// A folded index AVPlayer plays on into is rebuilt from where the segment before it ENDED: a pin to the
// advertised start left both tracks empty for the stretch between, the picture waited it out, the sound
// did not, and every such seam put the sound further ahead of the picture (Apple TV 4K, 2nd generation,
// Matroska file with zeroed clusters). These pin down reading that end back from the segment's bytes.
import Foundation
import Testing
@testable import AetherEngine

@Suite("Video end of a produced segment")
struct FragmentVideoEndTests {

    private func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        be32(UInt32(body.count + 8)) + Array(type.utf8) + body
    }
    private func be32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (24 - 8 * $0)) } }
    private func be64(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8(truncatingIfNeeded: v >> (56 - 8 * $0)) } }

    private func trak(id: UInt32, timescale: UInt32) -> [UInt8] {
        let tkhd = box("tkhd", [0, 0, 0, 3] + be32(0) + be32(0) + be32(id) + [UInt8](repeating: 0, count: 68))
        let mdhd = box("mdhd", [0, 0, 0, 0] + be32(0) + be32(0) + be32(timescale) + be32(0) + [0, 0, 0, 0])
        return box("trak", tkhd + box("mdia", mdhd))
    }

    private func initSegment() -> Data {
        Data(box("ftyp", Array("iso6".utf8) + be32(0)) + box("moov", trak(id: 1, timescale: 16000) + trak(id: 2, timescale: 48000)))
    }

    private func traf(id: UInt32, tfdt: UInt64, durations: [UInt32]) -> [UInt8] {
        let tfhd = box("tfhd", [0, 0x02, 0, 0] + be32(id))
        let tfdtBox = box("tfdt", [1, 0, 0, 0] + be64(tfdt))
        let trun = box("trun", [0, 0, 0x01, 0x01] + be32(UInt32(durations.count)) + be32(0) + durations.flatMap(be32))
        return box("traf", tfhd + tfdtBox + trun)
    }

    @Test("The video track's end is its fragment start plus its sample durations")
    func readsVideoEnd() {
        // Video 95.92 s + 2.68 s at 16 kHz; audio on its own clock must not count.
        let segment = Data(box("moof", box("mfhd", [0, 0, 0, 0] + be32(1))
                                + traf(id: 1, tfdt: 1_534_720, durations: Array(repeating: 640, count: 67))
                                + traf(id: 2, tfdt: 4_605_936, durations: Array(repeating: 1024, count: 300)))
                           + box("mdat", []))
        #expect(FragmentVideoEnd.videoTimescale(initSegment: initSegment()) == 16000)
        #expect(FragmentVideoEnd.seconds(initSegment: initSegment(), segment: segment) == 98.6)
    }

    @Test("Bytes that are not a segment give no end")
    func garbageHasNoEnd() {
        #expect(FragmentVideoEnd.seconds(initSegment: initSegment(), segment: Data([0, 0, 0, 1, 2, 3])) == nil)
        #expect(FragmentVideoEnd.seconds(initSegment: Data(), segment: Data()) == nil)
    }

    @Test("A rebuilt segment continues from the end of the one before it")
    func continuesFromPreviousEnd() {
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 100, previousSegmentEnd: 98.6) == 98.6)
    }

    @Test("Also when an earlier repair let the segment before it run past the advertised start")
    func continuesPastAdvertisedStart() {
        // Field file, second damaged stretch: seg326 ended at 1314.6 s, seg327 is advertised at 1308 s.
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 1308, previousSegmentEnd: 1314.6) == 1314.6)
    }

    @Test("Without a usable end the advertised start stands")
    func keepsAdvertisedStart() {
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 100, previousSegmentEnd: nil) == 100)
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 100, previousSegmentEnd: 100) == 100)
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 100, previousSegmentEnd: 40) == 100)
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 100, previousSegmentEnd: 160) == 100)
        #expect(HLSVideoEngine.continuationStartSeconds(advertised: 100, previousSegmentEnd: .nan) == 100)
    }
}
