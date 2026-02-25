import AVFoundation
import AppKit
import Foundation

public final class VisualizationRecorder: NSObject {
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime: CMTime = .zero
    private var frameCount: Int64 = 0
    private var fps: Int32 = 60
    private(set) var outputURL: URL?
    private var isRecording: Bool = false

    public var isRunning: Bool {
        return isRecording
    }

    public override init() {
        super.init()
        #if os(macOS)
        NotificationCenter.default.addObserver(self, selector: #selector(willResignActive),
                                               name: NSApplication.willResignActiveNotification,
                                               object: nil)
        #endif
    }

    deinit {
        #if os(macOS)
        NotificationCenter.default.removeObserver(self, name: NSApplication.willResignActiveNotification, object: nil)
        #endif
    }

    public func startRecording(size: CGSize, fps: Int32 = 60) throws -> URL {
        guard !isRecording else {
            throw NSError(domain: "VisualizationRecorder",
                          code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Recording already in progress"])
        }

        self.fps = fps

        // Create output URL in Movies directory with timestamped filename
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dateString = formatter.string(from: Date())

        let filename = "MuVis-Recording-\(dateString).mp4"
        let moviesURLs = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)
        guard let moviesURL = moviesURLs.first else {
            throw NSError(domain: "VisualizationRecorder",
                          code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Could not locate Movies directory"])
        }
        let outputURL = moviesURL.appendingPathComponent(filename)

        // Remove file if it already exists
        try? FileManager.default.removeItem(at: outputURL)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        // Video settings - H264, width and height from size
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true

        let sourcePixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelFormatOpenGLESCompatibility as String: true
        ]

        let pixelAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput,
                                                                sourcePixelBufferAttributes: sourcePixelBufferAttributes)

        guard writer.canAdd(videoInput) else {
            throw NSError(domain: "VisualizationRecorder",
                          code: -3,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot add video input to writer"])
        }
        writer.add(videoInput)

        if !writer.startWriting() {
            throw NSError(domain: "VisualizationRecorder",
                          code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to start writing"])
        }

        writer.startSession(atSourceTime: .zero)

        self.writer = writer
        self.videoInput = videoInput
        self.pixelAdaptor = pixelAdaptor
        self.outputURL = outputURL
        self.isRecording = true
        self.frameCount = 0
        self.startTime = .zero

        return outputURL
    }

    public func appendFrame(from view: NSView) {
        guard isRecording,
              let writer = writer,
              let videoInput = videoInput,
              let pixelAdaptor = pixelAdaptor,
              writer.status == .writing,
              videoInput.isReadyForMoreMediaData
        else {
            return
        }

        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)

        guard let pixelBuffer = makePixelBuffer(width: width, height: height) else {
            return
        }

        // Lock pixel buffer base address for drawing
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        }

        // Create CGColorSpace sRGB
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return
        }

        // Create CGContext with pixel buffer base address
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

        guard let context = CGContext(data: baseAddress,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else {
            return
        }

        // Flip context vertically to match macOS coordinate system
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        // Clear context
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))

        // Render view into context
        #if os(macOS)
        if let bitmapRep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            bitmapRep.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: bitmapRep)
            context.draw(bitmapRep.cgImage!, in: CGRect(origin: .zero, size: view.bounds.size))
        } else if let layer = view.layer {
            layer.render(in: context)
        }
        #endif

        let presentationTime = CMTime(value: frameCount, timescale: fps)

        if !pixelAdaptor.append(pixelBuffer, withPresentationTime: presentationTime) {
            // Failed to append pixel buffer
            return
        }

        frameCount += 1
    }

    public func stopRecording(completion: @escaping (URL?) -> Void) {
        guard isRecording,
              let writer = writer,
              let videoInput = videoInput
        else {
            completion(nil)
            return
        }

        isRecording = false

        videoInput.markAsFinished()

        writer.finishWriting { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }

            let success = writer.status == .completed
            let url = success ? self.outputURL : nil

            self.writer = nil
            self.videoInput = nil
            self.pixelAdaptor = nil
            self.outputURL = nil

            DispatchQueue.main.async {
                completion(url)
            }
        }
    }

    @objc private func willResignActive() {
        if isRecording {
            stopRecording { _ in }
        }
    }

    private func makePixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?

        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]

        let status = CVPixelBufferCreate(kCFAllocatorDefault,
                                         width,
                                         height,
                                         kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary,
                                         &pixelBuffer)

        guard status == kCVReturnSuccess else {
            return nil
        }

        return pixelBuffer
    }
}
