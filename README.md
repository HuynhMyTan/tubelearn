# TubeLearn

Personal, open-source Flutter media client (Android & iOS) built **for learning purposes**.
Not affiliated with YouTube/Google. Respect the ToS of any service you query.

## Stack
`youtube_explode_dart` · `media_kit` (video + audio) · `audio_service` + `audio_session` · Riverpod · Hive CE · Dio

## First-time setup
Native boilerplate (Gradle wrapper, Xcode project, icons) is generated, while our hand-written
native config (`AndroidManifest.xml`, `MainActivity.kt`, `Info.plist`, `Podfile`) is preserved:

```powershell
# Windows
./tool/bootstrap.ps1
flutter pub get
```
```bash
# macOS / Linux
bash tool/bootstrap.sh && flutter pub get
```

## CI
`.github/workflows/build.yml` produces `app-release.apk` and `app-unsigned.ipa`
(sideload with ESign / AltStore) as workflow artifacts.
