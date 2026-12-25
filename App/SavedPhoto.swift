import SwiftUI
import PhotosUI

struct MotionSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if reduced {
                Label("Reducir movimiento está activo. Para probar el fondo, desactívalo temporalmente en Ajustes → Accesibilidad → Movimiento.", systemImage: "figure.walk.motion")
            }
            if lowPower {
                Label("Modo de bajo consumo activo. Prueba el fondo con este modo desactivado en Ajustes → Batería.", systemImage: "battery.25")
            }
        }
        .font(.callout)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

private struct LivePlayer: UIViewRepresentable {
    let photo: PHLivePhoto
    let playCount: Int
    final class Coordinator { var last = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.isMuted = true
        view.contentMode = .scaleAspectFit
        view.livePhoto = photo
        return view
    }
    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        if context.coordinator.last != playCount {
            context.coordinator.last = playCount
            view.startPlayback(with: .full)
        }
    }
}

struct SavedPhoto: View {
    let output: LiveOutput
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PHLivePhoto?
    @State private var failed = false
    @State private var plays = 0
    @State private var request: PHLivePhotoRequestID?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    MotionSettings()
                    if let photo {
                        LivePlayer(photo: photo, playCount: plays)
                            .frame(height: 300)
                        Button { plays += 1 } label: {
                            Label("Reproducir Live Photo", systemImage: "livephoto.play")
                        }.buttonStyle(.borderedProminent)
                        Text("Fotos reconoce el archivo como Live Photo. La pantalla bloqueada decide por separado si admite la animación.")
                    } else if failed {
                        Text("El archivo se guardó, pero no se pudo cargar como Live Photo aquí. Comprueba si aparece LIVE en Fotos.")
                    } else {
                        ProgressView("Comprobando la Live Photo…")
                    }
                    Text("En Ajustes → Fondo de pantalla → Añadir fondo → Fotos → Live Photo, elige la copia nueva. Activa el botón de reproducción antes de añadirla.")
                    Text("Si queda fija, prueba como fondo una Live Photo tomada con Cámara. Si tampoco se anima, revisa los ajustes de movimiento del dispositivo.")
                        .foregroundStyle(.secondary)
                }.padding().frame(maxWidth: 500)
            }
            .navigationTitle("Guardada en Fotos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { dismiss() } }
        }
        .onAppear {
            request = PHLivePhoto.request(withResourceFileURLs: output.files, placeholderImage: nil,
                                          targetSize: .zero, contentMode: .aspectFit) { value, info in
                if info[PHLivePhotoInfoIsDegradedKey] as? Bool == true { return }
                DispatchQueue.main.async {
                    photo = value
                    failed = value == nil
                }
            }
        }
        .onDisappear {
            if let request { PHLivePhoto.cancelRequest(withRequestID: request) }
        }
    }
}
