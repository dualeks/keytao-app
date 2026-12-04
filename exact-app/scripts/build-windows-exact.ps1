param(
    [ValidateSet("x64")]
    [string]$Arch = "x64",
    [string]$MakeNsis = "makensis.exe",
    [switch]$DryRun,
    [string]$LibrimeVersion = $env:LIBRIME_VERSION
)

$ErrorActionPreference = "Stop"
$exactAppDir = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$repoRoot = [IO.Path]::GetFullPath((Join-Path $exactAppDir ".."))
$librimeVersions = ConvertFrom-StringData (Get-Content -LiteralPath (Join-Path $repoRoot "scripts\librime-versions.env") -Raw)
if (-not $LibrimeVersion) {
    $LibrimeVersion = $librimeVersions.LIBRIME_VERSION
}
$manifest = Get-Content -LiteralPath (Join-Path $exactAppDir "Cargo.toml") -Raw
if ($manifest -notmatch '(?ms)^\[workspace\.package\]\s*.*?^version\s*=\s*"(?<version>[^"\r\n]+)"') {
    throw "Missing exact-app/Cargo.toml [workspace.package].version"
}
$version = $Matches.version
if ($version -notmatch '^(\d+)\.(\d+)\.(\d+)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$') {
    throw "Invalid Exact version: $version"
}
$numericVersion = "$($Matches[1]).$($Matches[2]).$($Matches[3]).0"
$productName = "KeyTao"
$identifier = "ink.rea.keytao-app"
$workDir = Join-Path $repoRoot "target\keytao-windows-exact"
$exactOutDir = Join-Path $workDir "exact-host"
$bundleDir = Join-Path $workDir "bundle"
$uninstallFiles = Join-Path $workDir "uninstall-files.nsh"
$installFiles = Join-Path $workDir "install-files.nsh"
$installer = Join-Path $repoRoot "target\release\bundle\nsis\keytao-exact-$version-windows-$Arch-setup.exe"
$setupHelper = Join-Path $repoRoot "target\keytao-windows-tools\keytao-setup-helper-x64.exe"
$setupHelperArm64 = Join-Path $repoRoot "target\keytao-windows-tools\keytao-setup-helper-arm64.exe"

if ($DryRun) {
    Write-Host "$productName Exact ($identifier): $version ($numericVersion); perMachine; HKLM uninstall key: $productName"
    Write-Host "IME: x86 -> x64 -> arm64 -> arm64x (scripts/build-windows-ime.ps1 + build-windows-arm64x.ps1)"
    Write-Host "Setup helper: x64 + arm64 (static CRT, built with each IME runtime)"
    Write-Host "Exact host: bun third_party/exact/host/windows/build.mjs exact-app --release --out $exactOutDir"
    Write-Host "Bundle: $bundleDir"
    Write-Host "makensis: packaging/windows/keytao.nsi (/DEXACT_RUNTIME) -> $installer"
    return
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw "Building the Windows Exact bundle requires Windows; use -DryRun elsewhere"
}

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}

$bun = (Get-Command bun -ErrorAction Stop).Source
$powershell = (Get-Command powershell.exe -ErrorAction Stop).Source
$python = (Get-Command python.exe -ErrorAction Stop).Source
$cargo = (Get-Command cargo -ErrorAction Stop).Source

$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or -not $vsInstall) { throw "Visual Studio C++ tools were not found" }
$vsInstall = @($vsInstall)[0]
$vcvars = Join-Path $vsInstall "VC\Auxiliary\Build\vcvarsall.bat"
$buildEnvironment = & cmd.exe /d /s /c "call `"$vcvars`" x64 >nul && set"
if ($LASTEXITCODE -ne 0) { throw "Unable to initialize the x64 MSVC environment" }
foreach ($line in $buildEnvironment) {
    $separator = $line.IndexOf("=")
    if ($separator -gt 0) {
        [Environment]::SetEnvironmentVariable($line.Substring(0, $separator), $line.Substring($separator + 1), "Process")
    }
}
if (-not (Get-Command $MakeNsis -ErrorAction SilentlyContinue)) {
    $MakeNsis = Join-Path ${env:ProgramFiles(x86)} "NSIS\makensis.exe"
}
if (-not (Test-Path -LiteralPath $MakeNsis) -and -not (Get-Command $MakeNsis -ErrorAction SilentlyContinue)) {
    throw "Install NSIS 3 (including its standard plugins), or pass -MakeNsis"
}

$exactToolchainToml = Get-Content -LiteralPath (Join-Path $repoRoot "third_party\exact\rust-toolchain.toml") -Raw
if ($exactToolchainToml -match '(?m)^channel\s*=\s*"([^"]+)"') {
    $exactRustToolchain = $Matches[1]
} else {
    $exactRustToolchain = $env:RUSTUP_TOOLCHAIN
}

Push-Location $repoRoot
try {
    foreach ($imeArch in @("x86", "x64", "arm64")) {
        $imeArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "scripts\build-windows-ime.ps1", "-Arch", $imeArch, "-Version", $LibrimeVersion)
        if ($imeArch -ne "x64") { $imeArgs += "-SkipAppRuntime" }
        Invoke-Checked $powershell $imeArgs
    }
    Invoke-Checked $powershell @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "scripts\build-windows-arm64x.ps1")

    $imeRuntime = Join-Path $repoRoot "target\keytao-windows-ime-runtime"
    $x64Runtime = Join-Path $imeRuntime "current"
    $arm64Runtime = Join-Path $imeRuntime "arm64x"
    $appRuntime = Join-Path $repoRoot "target\keytao-windows-app-runtime"
    $bundleEngine = Join-Path $repoRoot "scripts\bundle-libjd-engine.py"
    Invoke-Checked $python @($bundleEngine, "windows-x86_64", $x64Runtime, $x64Runtime)
    Invoke-Checked $python @($bundleEngine, "windows-arm64", $arm64Runtime, $arm64Runtime)
    Copy-Item -Force -Path (Join-Path $x64Runtime "libjd-engine*") -Destination $appRuntime

    $x64RimeEnv = Join-Path $repoRoot "vendor\librime\windows-x64\env.ps1"
    if (-not (Test-Path -LiteralPath $x64RimeEnv -PathType Leaf)) {
        throw "Missing vendored x64 librime environment script: $x64RimeEnv"
    }
    . $x64RimeEnv

    if (Test-Path -LiteralPath $exactOutDir) { Remove-Item -LiteralPath $exactOutDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $exactOutDir | Out-Null

    $prevToolchain = $env:RUSTUP_TOOLCHAIN
    $prevTrust = $env:EXACT_UPDATE_TRUST
    $prevFeedback = $env:EXACT_FEEDBACK
    try {
        if ($exactRustToolchain) { $env:RUSTUP_TOOLCHAIN = $exactRustToolchain }
        $env:EXACT_UPDATE_TRUST = "production"
        $env:EXACT_FEEDBACK = "0"
        $exactRepoDir = Join-Path $repoRoot "third_party\exact"
        if (-not (Test-Path -LiteralPath (Join-Path $exactRepoDir "node_modules") -PathType Container)) {
            Invoke-Checked $bun @("install", "--frozen-lockfile", "--cwd", $exactRepoDir)
        }
        Invoke-Checked $cargo @("fetch", "--manifest-path", (Join-Path $exactAppDir "Cargo.toml"))
        Invoke-Checked $bun @((Join-Path $repoRoot "third_party\exact\host\windows\build.mjs"), $exactAppDir, "--release", "--out", $exactOutDir)
    } finally {
        $env:RUSTUP_TOOLCHAIN = $prevToolchain
        $env:EXACT_UPDATE_TRUST = $prevTrust
        $env:EXACT_FEEDBACK = $prevFeedback
    }

    $exactExe = Join-Path $exactOutDir "KeyTao.exe"
    if (-not (Test-Path -LiteralPath $exactExe -PathType Leaf)) {
        $fallbackExe = Get-ChildItem -LiteralPath $exactOutDir -Filter "*.exe" -File | Select-Object -First 1
        if (-not $fallbackExe) { throw "Exact Windows build produced no executable in $exactOutDir" }
        $exactExe = $fallbackExe.FullName
    }

    if (Test-Path -LiteralPath $bundleDir) { Remove-Item -LiteralPath $bundleDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $bundleDir | Out-Null
    Copy-Item -LiteralPath $exactExe -Destination (Join-Path $bundleDir "keytao-app.exe") -Force
    foreach ($dll in Get-ChildItem -LiteralPath $exactOutDir -Filter "*.dll" -File) {
        Copy-Item -LiteralPath $dll.FullName -Destination $bundleDir -Force
    }
    foreach ($extra in @("assets", "compat.json")) {
        $src = Join-Path $exactOutDir $extra
        if (Test-Path -LiteralPath $src) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $bundleDir $extra) -Recurse -Force
        }
    }
    Copy-Item -Path (Join-Path $appRuntime "*") -Destination $bundleDir -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $x64Runtime "rime-data") -Destination (Join-Path $bundleDir "rime-data") -Recurse -Force
    $bundleImeRoot = Join-Path $bundleDir "keytao-windows-ime-runtime"
    New-Item -ItemType Directory -Force -Path $bundleImeRoot | Out-Null
    foreach ($rt in @("current", "x86", "arm64x")) {
        Copy-Item -LiteralPath (Join-Path $imeRuntime $rt) -Destination (Join-Path $bundleImeRoot $rt) -Recurse -Force
    }

    $lines = @()
    $installLines = @()
    foreach ($file in Get-ChildItem -LiteralPath $bundleDir -Recurse -File | Sort-Object FullName) {
        $relative = $file.FullName.Substring($bundleDir.Length + 1)
        if ($relative -match '[\r\n$"`]') { throw "Unsafe NSIS payload filename: $relative" }
        $lines += 'Delete "$INSTDIR\' + $relative + '"'
        $installLines += '!insertmacro InstallPayloadFile "' + $relative + '"'
    }
    foreach ($directory in Get-ChildItem -LiteralPath $bundleDir -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending) {
        $relative = $directory.FullName.Substring($bundleDir.Length + 1)
        if ($relative -match '[\r\n$"`]') { throw "Unsafe NSIS payload directory: $relative" }
        $lines += 'RMDir "$INSTDIR\' + $relative + '"'
    }
    $lines | Set-Content -LiteralPath $uninstallFiles -Encoding UTF8
    $installLines | Set-Content -LiteralPath $installFiles -Encoding UTF8
    & (Join-Path $PSScriptRoot "verify-windows-exact.ps1") -ReleaseDir $bundleDir -SkipInstaller -LayoutOnly

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $installer) | Out-Null
    if (Test-Path -LiteralPath $installer) { Remove-Item -LiteralPath $installer -Force }
    Invoke-Checked $MakeNsis @("/INPUTCHARSET", "UTF8", "/V3", "/DEXACT_RUNTIME=1", "/DVERSION=$version", "/DVERSION_NUMERIC=$numericVersion",
        "/DREPO_ROOT=$repoRoot", "/DBUNDLE_DIR=$bundleDir", "/DUNINSTALL_FILES=$uninstallFiles", "/DINSTALL_FILES=$installFiles",
        "/DSETUP_HELPER=$setupHelper", "/DSETUP_HELPER_ARM64=$setupHelperArm64",
        "/DOUTPUT_FILE=$installer", (Join-Path $repoRoot "packaging\windows\keytao.nsi"))
    & (Join-Path $PSScriptRoot "verify-windows-exact.ps1") -ReleaseDir $bundleDir -InstallerPath $installer
    Write-Host "Windows Exact installer ready: $installer"
} finally { Pop-Location }
