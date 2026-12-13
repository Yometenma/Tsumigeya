$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$out = "..\..\Sources\TsumigeyaCore\Resources\Wine\tsmg-memhelper.exe"
$env:GOOS = "windows"
$env:GOARCH = "amd64"
$env:CGO_ENABLED = "0"
go build -trimpath -ldflags="-s -w -H=windowsgui" -o $out .
Get-Item $out | Select-Object FullName, Length
