param(
    [string]$Version = $env:LIBRIME_VERSION,
    [string]$Destination = "",
    [string]$LuaPluginRef = ""
)

& (Join-Path $PSScriptRoot "build-librime-windows.ps1") @PSBoundParameters -Arch arm64
