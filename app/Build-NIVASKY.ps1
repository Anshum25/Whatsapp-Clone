# Builds the internal ARM64 test client on this Windows workstation.
$ErrorActionPreference = "Stop"
$kit = "D:\NIVASKY-Zulip"
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
$env:GRADLE_USER_HOME = "$kit\gradle"
$env:PUB_CACHE = "$kit\pub"
$env:TEMP = "$kit\temp"
$env:TMP = $env:TEMP
$env:Path = "C:\Program Files\Git\bin;$env:ANDROID_HOME\ndk\28.2.13676358\prebuilt\windows-x86_64\bin;$kit\flutter\bin;$env:Path"
$source = Join-Path $PSScriptRoot "mobile"
$build = "$kit\app-build"
robocopy $source $build /E /XD .git .dart_tool build ephemeral .plugin_symlinks /XF .flutter-plugins-dependencies local.properties /R:1 /W:1 /NFL /NDL /NJH /NJS
if ($LASTEXITCODE -ge 8) { throw "Source copy failed" }
Push-Location $build
try {
    flutter.bat build apk --debug --target-platform android-arm64
    if ($LASTEXITCODE -ne 0) { throw "Flutter build failed" }
    $apk = "build\app\outputs\flutter-apk\app-debug.apk"
    & "$env:ANDROID_HOME\build-tools\36.0.0\apksigner.bat" verify $apk
    if ($LASTEXITCODE -ne 0) { throw "Signature verification failed" }
    Copy-Item -LiteralPath $apk -Destination "$PSScriptRoot\NIVASKY-arm64-debug.apk"
} finally {
    Pop-Location
}
