# Rosa Fondos

App SwiftUI para iPhone y iPad con iOS o iPadOS 17 en adelante. Procesa en el dispositivo el video elegido con el selector de Fotos. Permite seleccionar hasta 2 segundos, ajustar el encuadre, previsualizar y guardar una Live Photo sin sonido o la portada. El video original se conserva intacto.

## Instalación

Abre RosaFondos.xcodeproj en Xcode, selecciona tu equipo en Signing & Capabilities y ejecuta la app en tu iPhone o iPad. Si trabajas desde el repositorio, genera primero el proyecto con `xcodegen generate` en la raíz. La compilación de GitHub Actions verifica el destino iOS sin firmar.

## Uso

Elige un video, selecciona el formato y ajusta el fragmento. Pulsa **Guardar Live Photo** y permite añadir el resultado a Fotos. En Ajustes → Fondo de pantalla, añade un fondo nuevo desde Fotos y elige el resultado. Activa el movimiento si el sistema lo ofrece. El dispositivo decide si la Live Photo admite ese efecto. Una Live Photo reproducible en Fotos puede quedar estática como fondo.

Las Live Photos de la compilación 1 deben volver a generarse desde el video original. La compilación 2 enlaza ambas pistas de metadatos con el video HEVC de 60 fps y usa su primer fotograma como portada HEIC. Si el sistema no ofrece movimiento, prueba a editar la foto clave en Fotos y vuelve a elegir la nueva copia.

La animación se reproduce al despertar la pantalla bloqueada en dispositivos compatibles. La pantalla de inicio utiliza una imagen fija. La app no cambia tus ajustes por sí sola.

[Guía de Apple para iPhone](https://support.apple.com/es-mx/120734) · [Guía de Apple para iPad](https://support.apple.com/guide/ipad/create-a-custom-lock-screen-ipad782d4de8/ipados)

## Prueba en dispositivo

Comprueba un video horizontal y uno vertical, un clip corto y otro de más de tres segundos. Verifica el inicio elegido, la portada, el encuadre, la reproducción en Fotos y si aparece el botón de movimiento al elegir el fondo. Deniega el permiso para añadir fotos y comprueba que la app explica cómo activarlo.

RosaTiming.mov contiene solo pistas de metadatos de [apple-video-to-livephotos](https://github.com/tmfadhlul/apple-video-to-livephotos), bajo licencia MIT. Ver Timing-LICENSE.txt. La app genera sus propios fotogramas y un identificador nuevo para cada par.
