import AVFoundation
import Foundation
import ImageIO

@main struct Check {
    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("test.mov")
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 480
        ])
        let writer = try AVAssetWriter(outputURL: source, fileType: .mov)
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480])
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<60 {
            while !input.isReadyForMoreMediaData {
                precondition(writer.status == .writing)
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adapter.pixelBufferPool!, &buffer)
            let pixel = buffer!
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel)!, Int32(4*i), CVPixelBufferGetBytesPerRow(pixel)*480)
            CVPixelBufferUnlockBaseAddress(pixel, [])
            precondition(adapter.append(pixel, withPresentationTime: CMTime(value: Int64(i), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed)
        for boost in [false, true] {
        let photo = dir.appendingPathComponent("photo-\(boost).heic")
        let movie = dir.appendingPathComponent("paired-\(boost).mov")
        try await LiveMaker.render(source: source, start: 0.25, seconds: 1.05,
            size: CGSize(width: 1080, height: 2340), anchor: 0.5, stillOnly: false, photo: photo, movie: movie, boost: boost)
        let output = AVURLAsset(url: movie)
        let meta = try await output.loadTracks(withMediaType: .metadata)
        let video = try await output.loadTracks(withMediaType: .video)
        let duration = try await output.load(.duration)
        precondition(meta.count == 2 && video.count == 1 && abs(duration.seconds - 2.0) < 0.001)
        let formats = try await video[0].load(.formatDescriptions)
        let rate = try await video[0].load(.nominalFrameRate)
        let scale = try await video[0].load(.naturalTimeScale)
        precondition(CMFormatDescriptionGetMediaSubType(formats[0]) == kCMVideoCodecType_HEVC)
        precondition(abs(rate - 60) < 0.01 && scale == 600, "fps \(rate), timescale \(scale)")
        for track in meta {
            let refs = try await track.loadAssociatedTracks(ofType: .metadataReferent)
            precondition(refs.contains { $0.trackID == video[0].trackID }, "Falta referencia de \(track.trackID) a video")
        }
        var mapping = ""
        var marker = -1.0
        var counts = [Int]()
        for track in video + meta {
            let reader = try AVAssetReader(asset: output)
            let samples = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(samples)
            precondition(reader.startReading())
            var first = -1.0
            var count = 0
            while let sample = samples.copyNextSampleBuffer() {
                if CMSampleBufferGetTotalSampleSize(sample) > 0 {
                    if track.mediaType == .metadata && count == 0 {
                        let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                        first = t
                    }
                    count += CMSampleBufferGetNumSamples(sample)
                }
            }
            precondition(reader.status == .completed)
            if count == 1 {
                let segments = try await track.load(.segments)
                let edits = segments.filter { !$0.isEmpty }
                mapping = "PTS \(first) " + segments.map { "\($0.isEmpty) \($0.timeMapping.source.start.seconds) -> \($0.timeMapping.target.start.seconds) for \($0.timeMapping.target.duration.seconds)" }.joined(separator: ", ")
                marker = edits.first?.timeMapping.target.start.seconds ?? first
                print(mapping)
            }
            counts.append(count)
        }
        precondition(counts[0] == 120 && counts.dropFirst().sorted() == [1,120], "Muestras reales \(counts)")
        let decoder = AVAssetImageGenerator(asset: output)
        decoder.requestedTimeToleranceBefore = .zero
        decoder.requestedTimeToleranceAfter = .zero
        var levels = [Int]()
        for index in [0, 6, 13, 15, 18, 22, 25, 90] {
            let frame = try await decoder.image(at: CMTime(value: Int64(index), timescale: 60)).image
            let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.draw(frame, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            levels.append(Int(ctx.data!.load(as: UInt8.self)))
        }
        print("Niveles decodificados", levels)
        if boost {
        precondition(abs(levels[0] - levels[6]) < 10 && levels[2] - levels[0] > 70 &&
                     levels[3] - levels[6] > 55 && levels[3] > levels[4] && levels[4] > levels[5] &&
                     levels[5] > levels[6] && levels[7] - levels[6] > 40, "Movimiento insuficiente \(levels)")
        } else {
            precondition(levels[6] - levels[0] > 10 && levels[7] - levels[0] > 65, "Video sin avance \(levels)")
        }
        precondition(abs(marker - 250.0/600) < 0.001, "Marca de foto incorrecta \(marker) \(mapping), niveles \(levels)")
        let src = CGImageSourceCreateWithURL(photo as CFURL, nil)!
        precondition(CGImageSourceGetType(src) as String? == "public.heic")
        let properties = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)! as NSDictionary
        let maker = properties[kCGImagePropertyMakerAppleDictionary] as? NSDictionary
        let id = maker?["17"] as? String
        let tags = try await output.load(.metadata)
        let identifier = tags.first { $0.identifier == .quickTimeMetadataContentIdentifier }
        let movieID = try await identifier?.load(.stringValue)
        precondition(id != nil && id == movieID)
        print("Live Photo con identificador compartido y dos pistas de metadatos.")
        }
    }
}
