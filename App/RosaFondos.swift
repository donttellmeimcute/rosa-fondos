import SwiftUI
import PhotosUI
import AVKit
import UniformTypeIdentifiers

@main struct RosaFondosApp: App {
    var body: some Scene { WindowGroup { Editor() } }
}

struct Clip: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let target = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: target)
            return Clip(url: target)
        }
    }
}

enum CanvasSize: String, CaseIterable {
    case phone = "iPhone", tablet = "iPad", landscape = "iPad horizontal"
    var pixels: CGSize {
        switch self {
        case .phone: return CGSize(width: 1080, height: 2340)
        case .tablet: return CGSize(width: 1440, height: 1920)
        case .landscape: return CGSize(width: 1920, height: 1440)
        }
    }
}

struct Preview: UIViewRepresentable {
    final class Screen: UIView {
        let video = AVPlayerLayer()
        var ratio = CGFloat(1)
        var anchor = CGFloat(0.5)
        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            video.videoGravity = .resizeAspectFill
            layer.addSublayer(video)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            let w = max(bounds.width, bounds.height * ratio)
            let h = w / ratio
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video.frame = CGRect(x: (bounds.width-w)*anchor, y: (bounds.height-h)*anchor, width: w, height: h)
            CATransaction.commit()
        }
    }
    var player: AVPlayer
    var ratio, anchor: CGFloat
    func makeUIView(context: Context) -> Screen { Screen(frame: .zero) }
    func updateUIView(_ view: Screen, context: Context) {
        view.video.player = player
        view.ratio = ratio
        view.anchor = anchor
        view.setNeedsLayout()
    }
}

struct Editor: View {
    @State private var picker: PhotosPickerItem?
    @State private var url: URL?
    @State private var player = AVPlayer()
    @State private var duration = 0.0
    @State private var start = 0.0
    @State private var anchor = 0.5
    @State private var ratio = 1.0
    @State private var target: CanvasSize = UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
    @State private var busy = false
    @State private var message = ""
    @State private var boost = false
    @State private var result: LiveOutput?
    @State private var help = false
    private var length: Double { min(duration, 2.0) }
    private let pink = Color(red: 0.78, green: 0.13, blue: 0.39)
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    MotionSettings()
                    ZStack {
                        LinearGradient(colors: [.indigo, .pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
                        if url != nil {
                            Preview(player: player, ratio: ratio, anchor: anchor)
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "livephoto").font(.system(size: 54))
                                Text("Tu video, al despertar").font(.headline)
                                Text("Elige un clip de Fotos").font(.subheadline)
                            }.foregroundStyle(.white)
                        }
                    }
                    .aspectRatio(target.pixels.width / target.pixels.height, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.4), lineWidth: 2))
                    .frame(maxHeight: 365)
                    .shadow(color: .purple.opacity(0.16), radius: 14, y: 8)
                    PhotosPicker(selection: $picker, matching: .videos) {
                        Label(url == nil ? "Elegir video" : "Cambiar video", systemImage: "photo.on.rectangle")
                    }.buttonStyle(.bordered)
                    if busy { ProgressView("Preparando el fondo…") }
                    if !message.isEmpty { Text(message).font(.callout).multilineTextAlignment(.center) }
                    if let url {
                        Picker("Formato", selection: $target) {
                            ForEach(CanvasSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        VStack(spacing: 6) {
                            HStack {
                                Text("Fragmento").bold()
                                Spacer()
                                Text(String(format: "%.1f – %.1f s", start, start + length)).monospacedDigit()
                            }
                            if duration > length {
                                Slider(value: $start, in: 0...(duration-length), onEditingChanged: { ended in
                                    if ended { player.pause() } else { preview() }
                                })
                            }
                            HStack {
                                Text("Encuadre").bold()
                                Spacer()
                                Button("Centrar") { anchor = 0.5 }
                            }
                            Slider(value: $anchor, in: 0...1)
                            Button { preview() } label: { Label("Ver fragmento", systemImage: "play.fill") }
                        }
                        Toggle("Resaltar movimiento al despertar", isOn: $boost)
                        Text(boost ? "La Live Photo empieza con una ida y vuelta rápida. Elige una escena con movimiento claro." : "Modo natural recomendado. Elige un video con movimiento desde el inicio.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button { export(url, still: false) } label: {
                            Label("Guardar Live Photo", systemImage: "livephoto").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                        Button("Guardar solo la portada") { export(url, still: true) }
                    }
                    DisclosureGroup("Cómo usar el fondo", isExpanded: $help) {
                        Text("En Ajustes → Fondo de pantalla, añade la nueva Live Photo y activa el botón Live sin tachar. Bloquea el dispositivo y despierta la pantalla sin desbloquearlo. La animación es breve y solo aparece al despertar, si el sistema la admite. Para comprobar el archivo, mantenlo pulsado en Fotos.")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }
                    Text("Procesado en tu dispositivo · Sin sonido").font(.footnote).foregroundStyle(.secondary)
                }
                .disabled(busy)
                .frame(maxWidth: 540).padding(22).frame(maxWidth: .infinity)
            }
            .background(Color.pink.opacity(0.045))
            .navigationTitle("Rosa Fondos")
            .onChange(of: picker) { _, item in
                if let item { Task { await load(item) } }
            }
            .onChange(of: start) { _, time in
                player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: time+length, preferredTimescale: 600)
                player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }.tint(pink)
        .sheet(item: $result) { output in SavedPhoto(output: output) }
    }
    private func preview() {
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: start+length, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }
    @MainActor private func load(_ item: PhotosPickerItem) async {
        busy = true
        message = ""
        defer { busy = false; picker = nil }
        do {
            guard let clip = try await item.loadTransferable(type: Clip.self) else {
                throw ConversionError("No se pudo abrir el video.")
            }
            defer { if url != clip.url { try? FileManager.default.removeItem(at: clip.url) } }
            let asset = AVURLAsset(url: clip.url)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds >= 0.5,
                  let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw ConversionError("Elige un video de al menos medio segundo.")
            }
            let transform = try await track.load(.preferredTransform)
            let size = try await track.load(.naturalSize).applying(transform)
            guard size.height != 0, size.width != 0 else { throw ConversionError("Formato de video no compatible.") }
            ratio = abs(size.width/size.height)
            player.isMuted = true
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            if let old = url { try? FileManager.default.removeItem(at: old) }
            url = clip.url
            duration = seconds
            start = 0
            anchor = 0.5
            preview()
        } catch { message = error.localizedDescription }
    }
    private func export(_ source: URL, still: Bool) {
        player.pause()
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                result = try await LiveMaker.save(source: source, start: start, seconds: length,
                                         size: target.pixels, anchor: anchor, stillOnly: still, boost: boost)
                message = still ? "Imagen guardada en Fotos." : "Live Photo guardada en Fotos. Elige la copia nueva como fondo y activa Live. Bloquea y despierta la pantalla."
                help = true
            } catch { message = error.localizedDescription }
        }
    }
}
