# Compilación e instaladores

## Requisitos
- Flutter 3.50.3 (Dart 3.14.3).
- Android: Android SDK (plataforma 37, build-tools 36), JDK 17.
- Windows: Visual Studio 2022 con "Desarrollo de escritorio con C++", e Inno Setup 6 para el instalador.

```
flutter pub get
flutter test                      # pruebas (la de integración se omite sin modelos)
```
La base cifrada usa SQLite3 Multiple Ciphers, compilado automáticamente por el
*hook* de `sqlite3` (`hooks: user_defines: sqlite3: source: sqlite3mc` en pubspec.yaml).

Prueba de integración con modelos reales:
```
MINUTAS_MODELS=/ruta/modelos MINUTAS_FIXTURES=/ruta/fixtures flutter test test/integration
```
(en Linux, `LD_LIBRARY_PATH` debe incluir `~/.pub-cache/hosted/pub.dev/sherpa_onnx_linux-2.0.4/linux/x64`).

## Android
```
flutter build apk --release --target-platform android-arm64
```
Salida: `build/app/outputs/flutter-apk/app-release.apk` (sólo arm64-v8a).

### Firma de publicación (sin claves en el repositorio)
1. `keytool -genkey -v -keystore ~/minutas-release.jks -keyalg RSA -keysize 4096 -validity 10000 -alias minutas`
2. Copiar `android/key.properties.example` a `android/key.properties` y completar (está en `.gitignore`).
3. Compilar. Sin ese archivo el APK se firma con la clave de depuración (sólo pruebas internas).
Guarde el .jks y sus contraseñas fuera del repositorio: sin ellos no podrá publicar actualizaciones.

## Windows
```
flutter build windows --release
iscc /DAppVersion=1.0.0 installer\windows\minutas.iss
```
Salida: `build\installer\Minutas-1.0.0-Windows-x64-setup.exe` (instala por usuario, sin administrador).
Copie `msvcp140.dll`, `vcruntime140.dll`, `vcruntime140_1.dll` junto a `minutas.exe` antes de
empaquetar (el flujo de GitHub Actions lo hace).
Firma de código: opcional; con un certificado propio, `signtool sign /fd SHA256 /tr <TSA> /td SHA256 <exe>`.
Sin firma, Windows SmartScreen mostrará una advertencia al instalar.

## Integración continua
`.github/workflows/build.yml` ejecuta las pruebas en Windows, compila el ejecutable, hace una
prueba de arranque de 20 s, genera el instalador y el APK y los publica como artefactos.
