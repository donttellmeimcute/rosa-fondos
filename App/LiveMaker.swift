import AVFoundation
import Photos
import ImageIO
import VideoToolbox
import UniformTypeIdentifiers
import Foundation

struct ConversionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum LiveMaker {
    static func save(source: URL, start: Double, seconds: Double, size: CGSize,
                     anchor: CGFloat, stillOnly: Bool, boost: Bool) async throws {
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw ConversionError("Permite añadir fotos en Ajustes para guardar tu fondo.")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent(stillOnly ? "Rosa.jpg" : "Rosa.heic")
        let movie = dir.appendingPathComponent("Rosa.mov")
        try await render(source: source, start: start, seconds: seconds, size: size,
                         anchor: anchor, stillOnly: stillOnly, photo: photo, movie: movie, boost: boost)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: photo, options: nil)
            if !stillOnly { request.addResource(with: .pairedVideo, fileURL: movie, options: nil) }
        }
    }

    static func render(source: URL, start: Double, seconds: Double, size: CGSize,
                       anchor: CGFloat, stillOnly: Bool, photo: URL, movie: URL, boost: Bool = true) async throws {
        let original = AVURLAsset(url: source)
        guard let input = try await original.loadTracks(withMediaType: .video).first else {
            throw ConversionError("No hay una pista de video utilizable.")
        }
        let duration = try await original.load(.duration).seconds
        let length = min(seconds, duration - start)
        guard length.isFinite, length >= 0.5 else {
            throw ConversionError("Elige un video de al menos medio segundo.")
        }
        let identifier = UUID().uuidString
        let time = CMTime(seconds: start, preferredTimescale: 600)
        // Normaliza el segmento para las pistas temporales de la Live Photo.
        let asset = AVMutableComposition()
        guard let track = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ConversionError("No se pudo preparar el fragmento.")
        }
        let segment = CMTimeRange(start: time, duration: CMTime(seconds: length, preferredTimescale: 600))
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 1200, timescale: 600))
        if boost && !stillOnly {
            // RosaTiming sitúa la foto clave en 0,5 s. Llegamos a ella de vuelta
            // al primer fotograma y luego reproducimos el fragmento completo.
            let quarter = CMTime(value: 150, timescale: 600)
            try track.insertTimeRange(segment, of: input, at: .zero)
            track.scaleTimeRange(CMTimeRange(start: .zero, duration: segment.duration), toDuration: quarter)
            // Cada corte ocupa un fotograma de salida. El lector decodifica
            // los cortes sin guardar en memoria una copia del clip completo.
            for i in 0..<15 {
                let offset = segment.duration.value * Int64(15 - i) / 16
                let span = CMTime(value: segment.duration.value / 16, timescale: 600)
                let slice = CMTimeRange(start: time + CMTime(value: offset, timescale: 600), duration: span)
                let at = CMTime(value: Int64(150 + 10 * i), timescale: 600)
                try track.insertTimeRange(slice, of: input, at: at)
                track.scaleTimeRange(CMTimeRange(start: at, duration: span),
                                     toDuration: CMTime(value: 10, timescale: 600))
            }
            let key = CMTime(value: 300, timescale: 600)
            try track.insertTimeRange(segment, of: input, at: key)
            track.scaleTimeRange(CMTimeRange(start: key, duration: segment.duration), toDuration: range.duration - key)
        } else {
            try track.insertTimeRange(segment, of: input, at: .zero)
            track.scaleTimeRange(CMTimeRange(start: .zero, duration: segment.duration), toDuration: range.duration)
        }
        let natural = try await input.load(.naturalSize)
        let orientation = try await input.load(.preferredTransform)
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
        instruction.timeRange = range
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: 60)
        // La portada de la Live Photo se obtiene del video ya codificado.
        let generator: AVAssetImageGenerator
        if stillOnly {
            generator = AVAssetImageGenerator(asset: asset)
            generator.videoComposition = composition
        } else {
            try await encode(asset, track, range, composition, movie, identifier)
            generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        }
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: .zero).image
        let imageType = stillOnly ? UTType.jpeg : UTType.heic
        guard let dest = CGImageDestinationCreateWithURL(photo as CFURL, imageType.identifier as CFString, 1, nil) else {
            throw ConversionError("No se pudo crear la imagen.")
        }
        var properties: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: 0.97]
        if !stillOnly { properties[kCGImagePropertyMakerAppleDictionary as String] = ["17": identifier] }
        CGImageDestinationAddImage(dest, frame, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ConversionError("No se pudo guardar la imagen.") }
        if !stillOnly {
            guard let src = CGImageSourceCreateWithURL(photo as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
                  let apple = props[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any],
                  apple["17"] as? String == identifier else {
                throw ConversionError("No se pudo vincular la portada al video.")
            }
        }
    }

    private static func encode(_ asset: AVAsset, _ track: AVAssetTrack, _ range: CMTimeRange,
                               _ composition: AVVideoComposition, _ url: URL, _ identifier: String) async throws {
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
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(composition.renderSize.width),
            AVVideoHeightKey: Int(composition.renderSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12000000,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoAllowFrameReorderingKey: false
            ]
        ])
        video.mediaTimeScale = 600
        writer.movieTimeScale = 600
        guard let timingURL = Bundle.main.url(forResource: "RosaTiming", withExtension: "mov"),
              reader.canAdd(output), writer.canAdd(video) else {
            throw ConversionError("Faltan los datos de movimiento.")
        }
        reader.add(output)
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
                                                          sourcePixelBufferAttributes: nil)
        writer.add(video)
        // El recurso solo contiene metadatos temporales, sin imagen ni sonido.
        let timing = AVURLAsset(url: timingURL)
        let timingReader = try AVAssetReader(asset: timing)
        let tracks = try await timing.loadTracks(withMediaType: .metadata)
        guard tracks.count == 2 else { throw ConversionError("Metadatos incompletos.") }
        var streams: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(output, video)]
        var stillStream: Int?
        for item in tracks {
            let span = try await item.load(.timeRange)
            if span.duration.seconds < 1 { stillStream = streams.count }
            let source = AVAssetReaderTrackOutput(track: item, outputSettings: nil)
            let formats = try await item.load(.formatDescriptions)
            let sink = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formats.first)
            guard timingReader.canAdd(source), writer.canAdd(sink) else {
                throw ConversionError("No se pudo añadir el movimiento.")
            }
            timingReader.add(source)
            writer.add(sink)
            let referent = AVAssetTrack.AssociationType.metadataReferent.rawValue
            guard sink.canAddTrackAssociation(withTrackOf: video, type: referent) else {
                throw ConversionError("No se pudo vincular el movimiento a la pista de video.")
            }
            sink.addTrackAssociation(withTrackOf: video, type: referent)
            streams.append((source, sink))
        }
        guard let stillStream else { throw ConversionError("Falta la marca de foto clave.") }
        guard writer.startWriting(), reader.startReading(), timingReader.startReading() else {
            throw writer.error ?? reader.error ?? timingReader.error ?? ConversionError("No se pudo iniciar la conversión.")
        }
        writer.startSession(atSourceTime: .zero)
        // El lector puede entregar menos fotogramas que los solicitados.
        // Muestreamos por tiempo y conservamos únicamente dos imágenes en memoria.
        var nextFrame = output.copyNextSampleBuffer()
        var currentFrame: CVPixelBuffer?
        var active = Set(streams.indices)
        var counts = Array(repeating: 0, count: streams.count)
        var deadline = Date().addingTimeInterval(20)
        while !active.isEmpty {
            guard writer.status == .writing, Date() < deadline else {
                throw writer.error ?? ConversionError("El codificador dejó de responder.")
            }
            var progressed = false
            for i in streams.indices where active.contains(i) {
                let (source, sink) = streams[i]
                guard sink.isReadyForMoreMediaData else { continue }
                if i == 0 {
                    let pts = CMTime(value: Int64(counts[0] * 10), timescale: 600)
                    while let next = nextFrame, currentFrame == nil || CMSampleBufferGetPresentationTimeStamp(next) <= pts {
                        if let pixel = CMSampleBufferGetImageBuffer(next) { currentFrame = pixel }
                        nextFrame = output.copyNextSampleBuffer()
                    }
                    guard let frame = currentFrame, pixels.append(frame, withPresentationTime: pts) else {
                        throw reader.error ?? writer.error ?? ConversionError("No se pudo preparar el video a 60 fps.")
                    }
                    counts[0] += 1
                    if counts[0] == 120 {
                        while output.copyNextSampleBuffer() != nil {}
                        sink.markAsFinished()
                        active.remove(i)
                    }
                } else if let sample = source.copyNextSampleBuffer() {
                    // Los segmentos vacíos de la plantilla no son fotogramas.
                    if CMSampleBufferGetTotalSampleSize(sample) == 0 { continue }
                    var timed = sample
                    if i == stillStream {
                        var info = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 600),
                                                      presentationTimeStamp: CMTime(value: 300, timescale: 600),
                                                      decodeTimeStamp: .invalid)
                        var copy: CMSampleBuffer?
                        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
                            sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &info,
                            sampleBufferOut: &copy)
                        guard status == noErr, let copy else { throw ConversionError("No se pudo ajustar la foto clave.") }
                        timed = copy
                    }
                    guard sink.append(timed) else {
                        throw writer.error ?? ConversionError("No se pudo codificar el movimiento.")
                    }
                    counts[i] += CMSampleBufferGetNumSamples(sample)
                } else {
                    sink.markAsFinished()
                    active.remove(i)
                }
                progressed = true
            }
            if progressed { deadline = Date().addingTimeInterval(20) }
            else { try await Task.sleep(nanoseconds: 5_000_000) }
        }
        guard reader.status == .completed, timingReader.status == .completed, !counts.contains(0) else {
            writer.cancelWriting()
            throw reader.error ?? timingReader.error ?? ConversionError("No se pudo leer el fragmento. Muestras por pista \(counts).")
        }
        writer.endSession(atSourceTime: range.end)
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? ConversionError("No se pudo finalizar la Live Photo.")
        }
    }
}
