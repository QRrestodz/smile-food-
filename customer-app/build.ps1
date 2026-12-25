# Builds SmileFood.apk (customer app) with the Android SDK command-line tools (no Gradle needed).
#
# Requirements: JDK 17+ (JAVA_HOME) and Android SDK with "platforms;android-34" + "build-tools;35.0.0".
# Usage:  pwsh -File build.ps1
#         pwsh -File build.ps1 -Sdk "C:\path\to\android-sdk"
param(
  [string]$Sdk = $(if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } elseif ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:TEMP 'android-build\sdk' }),
  [string]$Keystore = (Join-Path $PSScriptRoot '..\..\smile-food-admin-signing\smilefood-admin.jks'),
  [string]$StorePass = 'SmileFood-Admin-Keystore-2026',
  [string]$KeyAlias = 'smilefood',
  [string]$Out = (Join-Path $PSScriptRoot 'SmileFood.apk')
)
$ErrorActionPreference = 'Stop'
$androidJar = Join-Path $Sdk 'platforms\android-34\android.jar'
# prefer the newest installed build-tools (d8 from 34.0.0 crashes on javac 21 class files)
$bt = @('35.0.0', '36.0.0', '34.0.0') | ForEach-Object { Join-Path $Sdk ("build-tools\" + $_) } | Where-Object { Test-Path (Join-Path $_ 'd8.bat') } | Select-Object -First 1
if (-not $bt) { throw "Android build-tools not found under $Sdk\build-tools (install build-tools;35.0.0)" }
foreach ($p in $androidJar, $bt, (Join-Path $bt 'aapt2.exe'), (Join-Path $bt 'd8.bat'), (Join-Path $bt 'zipalign.exe'), (Join-Path $bt 'apksigner.bat')) {
  if (-not (Test-Path $p)) { throw "Android SDK component missing: $p  (see customer-app/README.md)" }
}

$work = Join-Path $env:TEMP 'sf-apk-build-customer'
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $work | Out-Null
Push-Location $PSScriptRoot
try {
  # 1. compile resources (launcher icons)
  & (Join-Path $bt 'aapt2.exe') compile --dir res -o "$work\res.zip"
  if ($LASTEXITCODE -ne 0) { throw 'aapt2 compile failed' }

  # 2. link resources + manifest -> base apk with resources.arsc + AndroidManifest.xml
  & (Join-Path $bt 'aapt2.exe') link -o "$work\base.apk" -I $androidJar --manifest AndroidManifest.xml -R "$work\res.zip" --java "$work\gen" --auto-add-overlay --min-sdk-version 24 --target-sdk-version 34
  if ($LASTEXITCODE -ne 0) { throw 'aapt2 link failed' }

  # 3. compile Java
  $classes = Join-Path $work 'classes'; New-Item -ItemType Directory -Force -Path $classes | Out-Null
  $javaFiles = @(Get-ChildItem src -Recurse -Filter *.java | ForEach-Object { $_.FullName })
  $javaFiles += @(Get-ChildItem (Join-Path $work 'gen') -Recurse -Filter *.java | ForEach-Object { $_.FullName })
  & javac -encoding UTF-8 --release 11 -nowarn -classpath $androidJar -d $classes $javaFiles
  if ($LASTEXITCODE -ne 0) { throw 'javac failed' }

  # 4. dex
  $dexOut = Join-Path $work 'dex'; New-Item -ItemType Directory -Force -Path $dexOut | Out-Null
  $classFiles = @(Get-ChildItem $classes -Recurse -Filter *.class | ForEach-Object { $_.FullName })
  & (Join-Path $bt 'd8.bat') --lib $androidJar --min-api 24 --output $dexOut $classFiles
  if ($LASTEXITCODE -ne 0) { throw 'd8 failed' }
  $dex = Join-Path $dexOut 'classes.dex'

  # 5. add classes.dex to the apk
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::Open("$work\base.apk", 'Update')
  [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $dex, 'classes.dex', 'Optimal') | Out-Null
  $zip.Dispose()

  # 6. align
  & (Join-Path $bt 'zipalign.exe') -f -p 4 "$work\base.apk" "$work\aligned.apk"
  if ($LASTEXITCODE -ne 0) { throw 'zipalign failed' }

  # 7. signing key (shared with the admin app; kept OUTSIDE the repo — back it up!)
  if (-not (Test-Path $Keystore)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $Keystore) | Out-Null
    & keytool -genkeypair -keystore $Keystore -alias $KeyAlias -keyalg RSA -keysize 2048 -validity 10000 -storepass $StorePass -keypass $StorePass -dname 'CN=Smile Food, OU=Admin, O=Smile Food, L=Jijel, C=DZ'
    if ($LASTEXITCODE -ne 0) { throw 'keytool failed' }
  }

  # 8. sign
  & (Join-Path $bt 'apksigner.bat') sign --ks $Keystore --ks-key-alias $KeyAlias --ks-pass "pass:$StorePass" --key-pass "pass:$StorePass" --out $Out "$work\aligned.apk"
  if ($LASTEXITCODE -ne 0) { throw 'apksigner failed' }

  # 9. verify + remove the .idsig side-car (not needed)
  & (Join-Path $bt 'apksigner.bat') verify --print-certs $Out | Select-Object -First 4
  if ($LASTEXITCODE -ne 0) { throw 'apksigner verify failed' }
  Remove-Item "$Out.idsig" -Force -ErrorAction SilentlyContinue
  "OK -> $Out ($([math]::Round((Get-Item $Out).Length / 1KB)) KB)"
} finally {
  Pop-Location
}
