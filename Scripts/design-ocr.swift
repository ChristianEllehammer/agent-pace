// Reads the lines of text in a picture, for widget-design.py: design-ocr <image.png>
// prints [{"text", "x", "y", "w", "h"}] with 0..1 coordinates from the top left.
import AppKit
import CoreML
import Vision

guard CommandLine.arguments.count == 2,
      let image = NSImage(contentsOfFile: CommandLine.arguments[1]),
      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { exit(2) }

let request = VNRecognizeTextRequest()
request.recognitionLevel = .fast
request.usesLanguageCorrection = false
// Headless runs can stall while Vision compiles a Neural Engine model.
if let cpu = MLComputeDevice.allComputeDevices.first(where: {
    if case .cpu = $0 { return true }
    return false
}) {
    request.setComputeDevice(cpu, for: .main)
}
try VNImageRequestHandler(cgImage: cgImage).perform([request])

let lines: [[String: Any]] = (request.results ?? []).compactMap { seen in
    guard let best = seen.topCandidates(1).first else { return nil }
    let box = seen.boundingBox
    return ["text": best.string, "x": box.minX, "y": 1 - box.maxY, "w": box.width, "h": box.height]
}
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: lines))
