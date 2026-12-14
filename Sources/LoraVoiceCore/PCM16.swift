import Accelerate
import Foundation

/// Convert native Float32 microphone samples to signed little-endian PCM on macOS.
/// Accelerate rounds half steps to the nearest even integer on Apple Silicon.
public enum PCM16 {
    public static func encode(_ samples: UnsafeRawBufferPointer) -> Data {
        let count = samples.count / MemoryLayout<Float>.size
        guard count > 0 else { return Data() }
        var data = Data(count: count * MemoryLayout<Int16>.size)
        var lo: Float = -1, hi: Float = 1, scale: Float = 32767
        data.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
            withUnsafeTemporaryAllocation(of: Float.self, capacity: min(count, 4096)) { buffer in
                let tmp = buffer.baseAddress!
                let input = samples.bindMemory(to: Float.self).baseAddress!
                let out = output.bindMemory(to: Int16.self).baseAddress!
                for offset in stride(from: 0, to: count, by: buffer.count) {
                    let n = vDSP_Length(min(count - offset, buffer.count))
                    vDSP_vclip(input + offset, 1, &lo, &hi, tmp, 1, n)
                    vDSP_vsmul(tmp, 1, &scale, tmp, 1, n)
                    vDSP_vfixr16(tmp, 1, out + offset, 1, n)
                }
            }
        }
        return data
    }
}
