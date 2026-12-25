import AVFoundation
import Photos
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct ConversionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum LiveMaker {
    static func save(source: URL, start: Double, seconds: Double, size: CGSize,
                     anchor: CGFloat, stillOnly: Bool) async throws {
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw ConversionError("Permite añadir fotos en Ajustes para guardar tu fondo.")
        }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ConversionError("No hay una pista de video utilizable.")
        }
        let duration = try await asset.load(.duration).seconds
        let length = min(seconds, duration - start)
        guard length.isFinite, length >= 0.5 else {
            throw ConversionError("Elige un video de al menos medio segundo.")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("Rosa.jpg")
        let movie = dir.appendingPathComponent("Rosa.mov")
        let identifier = UUID().uuidString
        let time = CMTime(seconds: start, preferredTimescale: 600)
        let range = CMTimeRange(start: time, duration: CMTime(seconds: length, preferredTimescale: 600))
        let natural = try await track.load(.naturalSize)
        let orientation = try await track.load(.preferredTransform)
        let rect = CGRect(origin: .zero, size: natural).applying(orientation).standardized
        let scale = max(size.width / rect.width, size.height / rect.height)
        let transform = orientation
            .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (size.width - rect.width * scale) * anchor,
                                             y: (size.height - rect.height * scale) * anchor))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = composition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let middle = CMTime(value: Int64(floor(length * 15)), timescale: 30)
        let frame = try await generator.image(at: time + middle).image
        guard let dest = CGImageDestinationCreateWithURL(photo as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ConversionError("No se pudo crear la imagen.")
        }
        var properties: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: 0.97]
        if !stillOnly { properties[kCGImagePropertyMakerAppleDictionary as String] = ["17": identifier] }
        CGImageDestinationAddImage(dest, frame, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ConversionError("No se pudo guardar la imagen.") }
        if !stillOnly {
            try await encode(asset, track, range, composition, movie, identifier, middle)
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: photo, options: nil)
            if !stillOnly { request.addResource(with: .pairedVideo, fileURL: movie, options: nil) }
        }
    }

    private static func encode(_ asset: AVAsset, _ track: AVAssetTrack, _ range: CMTimeRange,
                               _ composition: AVVideoComposition, _ url: URL, _ identifier: String,
                               _ middle: CMTime) async throws {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = composition
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let tag = AVMutableMetadataItem()
        tag.identifier = .quickTimeMetadataContentIdentifier
        tag.dataType = kCMMetadataBaseDataType_UTF8 as String
        tag.value = identifier as NSString
        writer.metadata = [tag]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(composition.renderSize.width),
            AVVideoHeightKey: Int(composition.renderSize.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12000000]
        ])
        let key = "mdta/com.apple.quicktime.still-image-time"
        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: key,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8
        ]
        var format: CMFormatDescription?
        guard CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &format) == noErr else {
            throw ConversionError("No se pudo preparar la Live Photo.")
        }
        let metadata = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
        let adapter = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadata)
        guard reader.canAdd(output), writer.canAdd(video), writer.canAdd(metadata) else {
            throw ConversionError("Prueba con un video en formato MOV o MP4.")
        }
        reader.add(output)
        writer.add(video)
        writer.add(metadata)
        guard writer.startWriting(), reader.startReading() else {
            throw writer.error ?? reader.error ?? ConversionError("No se pudo iniciar la conversión.")
        }
        writer.startSession(atSourceTime: range.start)
        let marker = AVMutableMetadataItem()
        marker.identifier = AVMetadataIdentifier(rawValue: key)
        marker.dataType = kCMMetadataBaseDataType_SInt8 as String
        marker.value = NSNumber(value: Int8(0))
        let group = AVTimedMetadataGroup(items: [marker], timeRange: CMTimeRange(
            start: range.start + middle, duration: composition.frameDuration))
        guard adapter.append(group) else {
            writer.cancelWriting()
            throw ConversionError("No se pudo marcar el fotograma de portada.")
        }
        metadata.markAsFinished()
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            let deadline = Date().addingTimeInterval(15)
            while !video.isReadyForMoreMediaData {
                guard writer.status == .writing, Date() < deadline else {
                    throw writer.error ?? ConversionError("El codificador dejó de responder.")
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard video.append(sample) else { throw writer.error ?? ConversionError("Error al codificar el video.") }
            count += 1
        }
        guard reader.status == .completed, count > 0 else {
            writer.cancelWriting()
            throw reader.error ?? ConversionError("No se pudo leer el fragmento.")
        }
        video.markAsFinished()
        writer.endSession(atSourceTime: range.end)
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? ConversionError("No se pudo finalizar la Live Photo.")
        }
    }
}
