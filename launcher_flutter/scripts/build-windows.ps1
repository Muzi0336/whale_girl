param(
  [Parameter(Mandatory = $true)]
  [string]$Version,
  [string]$Flutter = ''
)

$ErrorActionPreference = 'Stop'

if ($Version -notmatch '^\d+\.\d+(?:\.\d+){0,2}$') {
  throw "Version must contain 2-4 numeric parts: $Version"
}
if (-not $Flutter) {
  $command = Get-Command flutter -ErrorAction SilentlyContinue
  if ($command) {
    $Flutter = $command.Source
  }
}
if (-not $Flutter -or -not (Test-Path -LiteralPath $Flutter)) {
  throw 'Flutter SDK not found. Put flutter on PATH or pass -Flutter <path-to-flutter.bat>.'
}

$project = Split-Path -Parent $PSScriptRoot
$pubspec = Join-Path $project 'pubspec.yaml'
$original = [IO.File]::ReadAllText($pubspec)
$versionLine = [regex]::Match($original, '(?m)^version:\s*\S+\s*$')
if (-not $versionLine.Success) {
  throw 'launcher_flutter/pubspec.yaml has no version line.'
}

$replacement = "version: $Version"
$temporary = $original.Remove($versionLine.Index, $versionLine.Length).Insert($versionLine.Index, $replacement)
$utf8 = [Text.UTF8Encoding]::new($false)

try {
  [IO.File]::WriteAllText($pubspec, $temporary, $utf8)

  Push-Location $project
  try {
    & $Flutter clean
    if ($LASTEXITCODE -ne 0) { throw 'flutter clean failed.' }

    & $Flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed.' }

    & $Flutter build windows --release --no-tree-shake-icons
    if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed.' }
  } finally {
    Pop-Location
  }

  $release = Join-Path $project 'build\windows\x64\runner\Release'
  $required = @(
    'WhaleLauncher.exe',
    'flutter_windows.dll',
    'launcher_runtime\icudtl.dat',
    'launcher_runtime\app.so',
    'launcher_runtime\flutter_assets\AssetManifest.bin',
    'launcher_runtime\voice_host\voice_host.exe'
  )
  $missing = $required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $release $_)) }
  if ($missing) {
    throw "Flutter Windows release is incomplete: $($missing -join ', ')"
  }

  $exe = Get-Item -LiteralPath (Join-Path $release 'WhaleLauncher.exe')
  if ($exe.VersionInfo.ProductVersion -ne $Version) {
    throw "WhaleLauncher.exe ProductVersion is $($exe.VersionInfo.ProductVersion), expected $Version"
  }

  Write-Output $release
} finally {
  [IO.File]::WriteAllText($pubspec, $original, $utf8)
}
