import AVFoundation
import CoreImage
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, FlutterStreamHandler {
  private let methodChannelName = "com.quickpic.smartphoto/video_encoder"
  private let progressChannelName = "com.quickpic.smartphoto/video_progress"
  private var progressSink: FlutterEventSink?
  private var cancelRequested = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterEventChannel(name: progressChannelName, binaryMessenger: messenger)
      .setStreamHandler(self)

    let channel = FlutterMethodChannel(name: methodChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any] ?? [:]

      switch call.method {
      case "cancelVideo":
        self.cancelRequested = true
        result(nil)

      case "getAvailableStorageBytes":
        do {
          let attrs = try FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
          let freeSize = (attrs[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
          result(freeSize)
        } catch {
          result(Int64(0))
        }

      case "openExternalUrl":
        guard let urlStr = args["url"] as? String, let url = URL(string: urlStr) else {
          result(FlutterError(code: "INVALID_ARGS", message: "Valid url required", details: nil))
          return
        }
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:]) { ok in
            result(ok)
          }
        }

      case "normalizeImage":
        guard let src = args["sourcePath"] as? String,
              let dst = args["destPath"] as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "sourcePath and destPath required", details: nil))
          return
        }
        let maxDim = (args["maxDim"] as? NSNumber)?.intValue ?? 1600
        DispatchQueue.global(qos: .userInitiated).async {
          let out = self.normalizeImageNative(sourcePath: src, destPath: dst, maxDim: maxDim)
          DispatchQueue.main.async {
            if let out = out {
              result(out)
            } else {
              result(FlutterError(code: "NORMALIZE_FAILED", message: "Could not decode image", details: nil))
            }
          }
        }

      case "detectFaces":
        guard let imagePath = args["imagePath"] as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "imagePath required", details: nil))
          return
        }
        let maxFaces = (args["maxFaces"] as? NSNumber)?.intValue ?? 20
        DispatchQueue.global(qos: .userInitiated).async {
          let faces = self.detectFacesNative(imagePath: imagePath, maxFaces: maxFaces)
          DispatchQueue.main.async { result(faces) }
        }

      case "extractVideoFrames":
        guard let videoPath = args["videoPath"] as? String,
              let outputDir = args["outputDir"] as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "videoPath and outputDir required", details: nil))
          return
        }
        let maxFrames = (args["maxFrames"] as? NSNumber)?.intValue ?? 24
        let maxDim = (args["maxDim"] as? NSNumber)?.intValue ?? 960
        DispatchQueue.global(qos: .userInitiated).async {
          let out = self.extractVideoFramesNative(
            videoPath: videoPath,
            outputDir: outputDir,
            maxFrames: maxFrames,
            maxDim: maxDim
          )
          DispatchQueue.main.async { result(out) }
        }

      case "trimVideoClip":
        guard let videoPath = args["videoPath"] as? String,
              let outputPath = args["outputPath"] as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "videoPath and outputPath required", details: nil))
          return
        }
        let startMs = (args["startMs"] as? NSNumber)?.int64Value ?? 0
        let endMs = (args["endMs"] as? NSNumber)?.int64Value ?? 0
        self.trimVideoClipNative(
          videoPath: videoPath,
          outputPath: outputPath,
          startMs: startMs,
          endMs: endMs
        ) { exported, err in
          DispatchQueue.main.async {
            if let exported = exported {
              result(exported)
            } else {
              result(FlutterError(code: "VIDEO_TRIM_FAILED", message: err ?? "Trim failed", details: nil))
            }
          }
        }

      case "encodeSlideshowMp4":
        guard let photoPaths = args["photoPaths"] as? [String],
              let outputPath = args["outputPath"] as? String,
              !photoPaths.isEmpty else {
          result(FlutterError(code: "INVALID_ARGS", message: "photoPaths and outputPath required", details: nil))
          return
        }
        let durationSec = (args["durationSec"] as? NSNumber)?.doubleValue ?? 2.6
        let resolution = (args["resolution"] as? NSNumber)?.intValue ?? 720
        self.cancelRequested = false
        DispatchQueue.global(qos: .userInitiated).async {
          self.encodeSlideshowNative(
            photoPaths: photoPaths,
            outputPath: outputPath,
            durationSec: durationSec,
            resolution: resolution
          ) { outPath, err in
            DispatchQueue.main.async {
              if let outPath = outPath {
                result(outPath)
              } else {
                result(FlutterError(code: "VIDEO_ENCODE_FAILED", message: err ?? "Encode failed", details: nil))
              }
            }
          }
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func onListen(withArguments arguments: Any?, events: @escaping FlutterEventSink) -> FlutterError? {
    progressSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    progressSink = nil
    return nil
  }

  private func emitProgress(_ progress: Double) {
    DispatchQueue.main.async { [weak self] in
      self?.progressSink?(min(1.0, max(0.0, progress)))
    }
  }

  private func normalizeImageNative(sourcePath: String, destPath: String, maxDim: Int) -> [String: Any]? {
    guard let image = UIImage(contentsOfFile: sourcePath) else { return nil }
    let oriented = fixOrientation(image)
    let origW = Int(oriented.size.width)
    let origH = Int(oriented.size.height)
    let maxSide = max(origW, origH)
    let scale = maxSide > maxDim ? CGFloat(maxDim) / CGFloat(maxSide) : 1.0
    let targetSize = CGSize(
      width: max(1, (oriented.size.width * scale).rounded()),
      height: max(1, (oriented.size.height * scale).rounded())
    )
    let renderer = UIGraphicsImageRenderer(size: targetSize)
    let scaled = renderer.image { _ in
      oriented.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    guard let jpeg = scaled.jpegData(compressionQuality: 0.90) else { return nil }
    let dstUrl = URL(fileURLWithPath: destPath)
    try? FileManager.default.createDirectory(at: dstUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? jpeg.write(to: dstUrl)
    return [
      "width": Int(targetSize.width),
      "height": Int(targetSize.height),
      "origWidth": origW,
      "origHeight": origH
    ]
  }

  private func fixOrientation(_ image: UIImage) -> UIImage {
    if image.imageOrientation == .up { return image }
    let renderer = UIGraphicsImageRenderer(size: image.size)
    return renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: image.size))
    }
  }

  private func detectFacesNative(imagePath: String, maxFaces: Int) -> [[String: Any]] {
    guard let uiImg = UIImage(contentsOfFile: imagePath),
          let ciImg = CIImage(image: fixOrientation(uiImg)) else { return [] }
    let detector = CIDetector(
      ofType: CIDetectorTypeFace,
      context: nil,
      options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
    )
    let features = detector?.features(in: ciImg) as? [CIFaceFeature] ?? []
    let imgH = ciImg.extent.height
    var out: [[String: Any]] = []
    for f in features.prefix(maxFaces) {
      let b = f.bounds
      out.append([
        "left": Double(b.origin.x),
        "top": Double(imgH - b.origin.y - b.size.height),
        "width": Double(b.size.width),
        "height": Double(b.size.height),
        "confidence": 0.9
      ])
    }
    return out
  }

  private func extractVideoFramesNative(
    videoPath: String,
    outputDir: String,
    maxFrames: Int,
    maxDim: Int
  ) -> [String: Any] {
    let dirUrl = URL(fileURLWithPath: outputDir)
    try? FileManager.default.createDirectory(at: dirUrl, withIntermediateDirectories: true)

    let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
    let durationSec = CMTimeGetSeconds(asset.duration)
    let durationMs = durationSec.isFinite && durationSec > 0 ? Int64(durationSec * 1000.0) : 0
    var videoW = 0
    var videoH = 0
    if let track = asset.tracks(withMediaType: .video).first {
      let size = track.naturalSize.applying(track.preferredTransform)
      videoW = Int(abs(size.width))
      videoH = Int(abs(size.height))
    }

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
    generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)
    generator.maximumSize = CGSize(width: maxDim, height: maxDim)

    let targetByDuration = durationMs > 0 ? Int(durationMs / 1000) + 1 : 1
    let count = max(1, min(maxFrames, targetByDuration))
    var framePaths: [String] = []
    var timestampsMs: [Int64] = []
    var thumbnailPath = ""

    let startSec = durationSec > 0.5 ? min(0.2, durationSec * 0.1) : 0.0
    let endSec = max(startSec, durationSec - 0.2)
    let step = count > 1 ? (endSec - startSec) / Double(count - 1) : 0.0

    for i in 0..<count {
      let tSec = startSec + Double(i) * step
      let cmTime = CMTime(seconds: tSec, preferredTimescale: 600)
      if let cgImg = try? generator.copyCGImage(at: cmTime, actualTime: nil) {
        let uiImg = UIImage(cgImage: cgImg)
        if videoW == 0 { videoW = Int(uiImg.size.width) }
        if videoH == 0 { videoH = Int(uiImg.size.height) }
        if let data = uiImg.jpegData(compressionQuality: 0.88) {
          let frameUrl = dirUrl.appendingPathComponent("frame_\(i).jpg")
          try? data.write(to: frameUrl)
          framePaths.append(frameUrl.path)
          timestampsMs.append(Int64(tSec * 1000.0))
          if thumbnailPath.isEmpty {
            let thumbUrl = dirUrl.appendingPathComponent("thumb.jpg")
            try? data.write(to: thumbUrl)
            thumbnailPath = thumbUrl.path
          }
        }
      }
    }

    return [
      "durationMs": durationMs,
      "width": videoW,
      "height": videoH,
      "thumbnailPath": thumbnailPath,
      "framePaths": framePaths,
      "timestampsMs": timestampsMs
    ]
  }

  private func trimVideoClipNative(
    videoPath: String,
    outputPath: String,
    startMs: Int64,
    endMs: Int64,
    completion: @escaping (String?, String?) -> Void
  ) {
    let outUrl = URL(fileURLWithPath: outputPath)
    try? FileManager.default.createDirectory(at: outUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: outUrl)

    let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
    guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
      completion(nil, "Could not create AVAssetExportSession")
      return
    }
    let start = CMTime(value: max(0, startMs), timescale: 1000)
    let end = CMTime(value: max(startMs + 500, endMs), timescale: 1000)
    exporter.outputURL = outUrl
    exporter.outputFileType = .mp4
    exporter.timeRange = CMTimeRange(start: start, end: end)
    exporter.exportAsynchronously {
      if exporter.status == .completed {
        completion(outputPath, nil)
      } else {
        completion(nil, exporter.error?.localizedDescription ?? "Export failed")
      }
    }
  }

  private func encodeSlideshowNative(
    photoPaths: [String],
    outputPath: String,
    durationSec: Double,
    resolution: Int,
    completion: @escaping (String?, String?) -> Void
  ) {
    let outUrl = URL(fileURLWithPath: outputPath)
    try? FileManager.default.createDirectory(at: outUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: outUrl)

    let width = resolution >= 1080 ? 1080 : (resolution <= 480 ? 480 : 720)
    let height = width == 1080 ? 1920 : (width == 480 ? 854 : 1280)
    let fps: Int32 = 24
    let framesPerPhoto = max(12, Int(durationSec * Double(fps)))

    guard let writer = try? AVAssetWriter(outputURL: outUrl, fileType: .mp4) else {
      completion(nil, "Could not initialize AVAssetWriter")
      return
    }
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
      ]
    )
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    var frameIndex: Int64 = 0
    let totalFrames = photoPaths.count * framesPerPhoto
    for path in photoPaths {
      if cancelRequested {
        writer.cancelWriting()
        completion(nil, "Cancelled")
        return
      }
      guard let rawImg = UIImage(contentsOfFile: path) else { continue }
      let img = fixOrientation(rawImg)
      guard let buffer = pixelBuffer(from: img, width: width, height: height) else { continue }
      for _ in 0..<framesPerPhoto {
        while !input.isReadyForMoreMediaData {
          Thread.sleep(forTimeInterval: 0.01)
        }
        let pts = CMTime(value: frameIndex, timescale: fps)
        adaptor.append(buffer, withPresentationTime: pts)
        frameIndex += 1
        if frameIndex % 6 == 0 {
          emitProgress(Double(frameIndex) / Double(max(1, totalFrames)))
        }
      }
    }

    input.markAsFinished()
    writer.finishWriting {
      if writer.status == .completed {
        self.emitProgress(1.0)
        completion(outputPath, nil)
      } else {
        completion(nil, writer.error?.localizedDescription ?? "AVAssetWriter failed")
      }
    }
  }

  private func pixelBuffer(from image: UIImage, width: Int, height: Int) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32ARGB,
      attrs as CFDictionary,
      &pb
    )
    guard status == kCVReturnSuccess, let buffer = pb else { return nil }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let ctx = CGContext(
      data: CVPixelBufferGetBaseAddress(buffer),
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
    ) else { return nil }
    ctx.setFillColor(UIColor.black.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if let cg = image.cgImage {
      let aspect = min(CGFloat(width) / image.size.width, CGFloat(height) / image.size.height)
      let drawW = image.size.width * aspect
      let drawH = image.size.height * aspect
      let drawRect = CGRect(
        x: (CGFloat(width) - drawW) / 2.0,
        y: (CGFloat(height) - drawH) / 2.0,
        width: drawW,
        height: drawH
      )
      ctx.draw(cg, in: drawRect)
    }
    return buffer
  }
}
