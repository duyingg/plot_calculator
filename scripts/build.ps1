param(
    [ValidateSet('all','android','web','test','check')][string]$Target = 'all',
    [string]$FlutterSdk = 'D:\download\flutter_windows_3.47.0-stable\flutter',
    [string]$DependencyRoot = 'D:\ChatGPT\dependence',
    [string]$AndroidSdk = "$env:LOCALAPPDATA\Android\Sdk"
)
$ErrorActionPreference = 'Stop'
$env:PUB_CACHE = Join-Path $DependencyRoot 'cache\pub'
$env:GRADLE_USER_HOME = Join-Path $DependencyRoot 'cache\gradle'
if (Test-Path 'C:\Program Files\Java\jdk-21.0.11') { $env:JAVA_HOME = 'C:\Program Files\Java\jdk-21.0.11' }
$dartPath = Join-Path $FlutterSdk 'bin\cache\dart-sdk\bin\dart.exe'
$flutterTool = Join-Path $FlutterSdk 'bin\cache\flutter_tools.snapshot'
if (!(Test-Path -LiteralPath $dartPath)) { throw '请通过 -FlutterSdk 指定现有 Flutter SDK（优先使用共享依赖目录中的 SDK）。' }
function Invoke-Flutter([string[]]$FlutterArguments) {
    & $dartPath $flutterTool @FlutterArguments
    if ($LASTEXITCODE -ne 0) { throw "Flutter 命令失败：$FlutterArguments" }
}
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
    Invoke-Flutter @('pub','get','--offline')
    if ($Target -in @('all','check')) {
        & $dartPath --suppress-analytics analyze
        if ($LASTEXITCODE -ne 0) { throw '静态检查失败' }
    }
    if ($Target -in @('all','test')) { Invoke-Flutter @('test','--no-pub') }
    if ($Target -in @('all','android')) {
        if (!(Test-Path -LiteralPath $AndroidSdk)) { throw '请通过 -AndroidSdk 指定 Android SDK。' }
        $appVersion = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*([^\s+]+)\+(\d+)')
        if (!$appVersion.Success) { throw 'pubspec.yaml 缺少有效版本号。' }
        $localConfig = @(
            ('sdk.dir=' + $AndroidSdk.Replace('\','\\'))
            ('flutter.sdk=' + $FlutterSdk.Replace('\','\\'))
            'flutter.buildMode=release'
            ('flutter.versionName=' + $appVersion.Groups[1].Value)
            ('flutter.versionCode=' + $appVersion.Groups[2].Value)
        )
        [IO.File]::WriteAllLines((Join-Path (Get-Location) 'android\local.properties'), $localConfig, [Text.UTF8Encoding]::new($false))
        Push-Location android
        try {
            & .\gradlew.bat --offline assembleRelease '-Ptarget-platform=android-arm,android-arm64,android-x64' '-Ptarget=lib/main.dart'
            if ($LASTEXITCODE -ne 0) { throw 'Android 构建失败' }
        } finally { Pop-Location }
    }
    if ($Target -in @('all','web')) { Invoke-Flutter @('build','web','--release','--no-pub','--no-web-resources-cdn','--no-wasm-dry-run') }
} finally { Pop-Location }
