# Windows equivalent of tool/bootstrap.sh (see that file for rationale).
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$keep = @(
  'pubspec.yaml',
  'lib/main.dart',
  'lib/app.dart',
  'test/widget_test.dart',
  'android/app/src/main/AndroidManifest.xml',
  'android/app/src/main/kotlin/dev/learn/tubelearn/MainActivity.kt',
  'ios/Runner/Info.plist',
  'ios/Runner/AppDelegate.swift',
  'ios/Podfile'
)

$tmp = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
foreach ($f in $keep) {
  $dest = Join-Path $tmp $f
  New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
  Copy-Item $f $dest
}

flutter create . --org dev.learn --project-name tubelearn --platforms=android,ios
if ($LASTEXITCODE -ne 0) { throw 'flutter create failed' }

foreach ($f in $keep) { Copy-Item (Join-Path $tmp $f) $f -Force }
Remove-Item $tmp -Recurse -Force

$pbx = 'ios/Runner.xcodeproj/project.pbxproj'
if (Test-Path $pbx) {
  (Get-Content $pbx -Raw) -replace 'IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 13.0;' |
    Set-Content $pbx -NoNewline
}

$gradle = 'android/app/build.gradle.kts'
if (Test-Path $gradle) {
  (Get-Content $gradle -Raw) -replace 'compileSdk = flutter\.compileSdkVersion', 'compileSdk = 37' |
    Set-Content $gradle -NoNewline
}
Write-Host 'Bootstrap complete.'
