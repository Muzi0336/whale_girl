# Validation entry point used before review. It never edits generated indexes.
$ErrorActionPreference = 'Stop'
$flutter = Get-Command flutter -ErrorAction SilentlyContinue
if (-not $flutter) {
  throw 'Flutter SDK not found on PATH.'
}
flutter pub get
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
