// Run locally with swift Scripts/codec-check.swift. No sample media or network access.
import CoreMedia
import Foundation
import VideoToolbox

#if arch(arm64)
print("Architecture: arm64")
#else
print("Run natively on an Apple silicon Mac for release testing.")
#endif
print(ProcessInfo.processInfo.operatingSystemVersionString)
let codecs: [(String, CMVideoCodecType)] = [
    ("H.264", kCMVideoCodecType_H264),
    ("HEVC", kCMVideoCodecType_HEVC),
    ("AV1", kCMVideoCodecType_AV1),
    ("VP9", kCMVideoCodecType_VP9),
    ("ProRes 422", kCMVideoCodecType_AppleProRes422)
]
for (name, type) in codecs {
    let supported = VTIsHardwareDecodeSupported(type)
    print("\(name) hardware decode: \(supported ? "reported" : "not reported")")
}
print("This checks codec families only. Test real files for profile, bit depth and frame rate.")
