# Prepares the Windows native dependencies and builds Torus Trooper with V.
[CmdletBinding()]
param(
    [string]$CacheDirectory = '',
    [string]$SdkDirectory = '',
    [string]$OutputPath = 'torus_trooper.exe',
    [switch]$Check,
    [switch]$PrepareOnly,
    [switch]$Verify,
    [switch]$TestedV
)
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
if ($Check -and ($PrepareOnly -or $Verify)) { throw '-Check cannot be combined with -PrepareOnly or -Verify.' }
$ProjectDirectory = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'windows_setup_tools.ps1')
$PinFile = Join-Path $ProjectDirectory 'compatibility.json'
$Pins = Get-Content -LiteralPath $PinFile -Raw | ConvertFrom-Json
if ($Pins.schema_version -ne 1) { throw 'Unsupported compatibility manifest schema.' }
$RootManifest = Get-Content -LiteralPath (Join-Path $ProjectDirectory 'v.mod') -Raw
foreach ($Match in [regex]::Matches($RootManifest, "'antono2\.([a-z0-9_]+)@([^']+)'")) {
    $Name = $Match.Groups[1].Value
    if ($Pins.modules.$Name -ne $Match.Groups[2].Value) { throw "v.mod and compatibility.json disagree for $Name" }
}
foreach ($Command in @('git', 'cmake')) {
    if (-not (Get-Command $Command -ErrorAction SilentlyContinue)) {
        throw "Install $Command and add it to PATH, then rerun setup."
    }
}
if (-not $SdkDirectory) {
    $SdkDirectory = $env:VULKAN_SDK
    foreach ($Scope in @('User', 'Machine')) {
        if ($SdkDirectory) { break }
        $SdkDirectory = [Environment]::GetEnvironmentVariable('VULKAN_SDK', $Scope)
    }
}
if (-not $SdkDirectory -or -not (Test-Path -LiteralPath (Join-Path $SdkDirectory 'Lib\vulkan-1.lib'))) {
    throw 'Install the LunarG Vulkan SDK, or pass -SdkDirectory with an SDK containing Lib\vulkan-1.lib.'
}
$SdkDirectory = [IO.Path]::GetFullPath($SdkDirectory)
if ($Verify) {
    $ShaderCompiler = @('glslangValidator', 'glslang') | Where-Object {
        (Get-Command $_ -ErrorAction SilentlyContinue) -or
        (Test-Path -LiteralPath (Join-Path $SdkDirectory "Bin\$_.exe"))
    } | Select-Object -First 1
    if (-not $ShaderCompiler -or
        (-not (Get-Command spirv-val -ErrorAction SilentlyContinue) -and
        -not (Test-Path -LiteralPath (Join-Path $SdkDirectory 'Bin\spirv-val.exe')))) {
        throw 'Verification requires glslangValidator (or glslang) and spirv-val from the Vulkan SDK shader tools.'
    }
}
$InstalledV = Get-Command v.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$UseTestedV = $TestedV -or -not $InstalledV
if ($Check) {
    Write-Host 'Build prerequisites found. Setup will prepare MinGW Clang, Ninja, GLFW and V modules.'
    if ($UseTestedV) { Write-Host 'Setup will use the cached tested V compiler.' }
    else { Write-Host "Setup will use V from PATH ($($InstalledV.Source))." }
    Write-Host 'A Vulkan-capable graphics driver is required to run the graphical game.'
    return
}
if (-not $CacheDirectory) {
    $CacheKey = (Get-FileHash -LiteralPath $PinFile -Algorithm SHA256).Hash.Substring(0, 12).ToLowerInvariant()
    $CacheDirectory = Join-Path $env:LOCALAPPDATA "antono2\torus-trooper\windows\$CacheKey"
}
$CacheDirectory = [IO.Path]::GetFullPath($CacheDirectory)
New-Item -ItemType Directory -Force -Path $CacheDirectory | Out-Null
Get-WindowsSetupArchive $Pins.clang_url $Pins.clang_sha256 (Join-Path $CacheDirectory 'clang.zip') (Join-Path $CacheDirectory 'clang') "$($Pins.clang_directory)\bin\clang.exe"
Get-WindowsSetupArchive $Pins.ninja_url $Pins.ninja_sha256 (Join-Path $CacheDirectory 'ninja.zip') (Join-Path $CacheDirectory 'ninja') 'ninja.exe'
$ClangBin = Join-Path $CacheDirectory "clang\$($Pins.clang_directory)\bin"
$env:Path = "$ClangBin;$(Join-Path $CacheDirectory 'ninja');$(Join-Path $SdkDirectory 'Bin');$env:Path"
$env:V_C_ERROR_BUG_REPORT_DISABLED = '1'
if ($UseTestedV) {
    $VDirectory = Join-Path $CacheDirectory 'v'
    Get-WindowsSetupCheckout 'https://github.com/vlang/v.git' $Pins.v $VDirectory
    Get-WindowsSetupCheckout 'https://github.com/vlang/vc.git' $Pins.vc (Join-Path $VDirectory 'vc')
    $VExecutable = Join-Path $VDirectory 'v.exe'
    if (-not (Test-Path -LiteralPath $VExecutable)) {
        $SavedCFlags = $env:CFLAGS
        $SavedVExe = $env:VEXE
        Push-Location $VDirectory
        try {
            $env:CFLAGS = '-Wno-incompatible-pointer-types -Wno-incompatible-function-pointer-types'
            $env:VEXE = $null
            Invoke-WindowsSetupCommand (Join-Path $VDirectory 'makev.bat') @('-clang', '--local')
        } finally {
            $env:CFLAGS = $SavedCFlags
            $env:VEXE = $SavedVExe
            Pop-Location
        }
    }
} else {
    $VExecutable = $InstalledV.Source
}
$env:Path = "$(Split-Path -Parent $VExecutable);$env:Path"
Write-Host "Using V compiler: $VExecutable"
$Options = @('run', (Join-Path $PSScriptRoot 'setup_windows_native.vsh'), '--cache', $CacheDirectory, '--sdk', $SdkDirectory, '--output', $OutputPath)
if ($PrepareOnly) { $Options += '--prepare-only' }
if ($Verify) { $Options += '--verify' }
try {
    Invoke-WindowsSetupCommand $VExecutable $Options
} catch {
    if (-not $UseTestedV) {
        Write-Host 'If V is incompatible, update it with v up or rerun setup_windows.ps1 -TestedV.'
    }
    throw
}
$env:VULKAN_SDK = Join-Path $CacheDirectory 'sdk'
$env:GLFW_INCLUDE = Join-Path $CacheDirectory 'glfw-install\include'
$env:GLFW_LIB = Join-Path $CacheDirectory 'glfw-install\lib'
$ModuleKey = (Get-FileHash -LiteralPath (Join-Path $ProjectDirectory 'v.mod') -Algorithm SHA256).Hash.Substring(0, 12).ToLowerInvariant()
$env:VMODULES = Join-Path $CacheDirectory "modules-$ModuleKey"
$env:V_MACOS_V3_NO_FALLBACK = '1'
