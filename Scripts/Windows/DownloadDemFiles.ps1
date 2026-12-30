param([string]$Gateway = "http://192.168.1.24:8763/ixigoproxy")

Write-Host "Copying the *.dem files from the server to the current folder" -ForegroundColor Green

$currentFolder = $PSScriptRoot

scp -o StrictHostKeyChecking=no marco@ixigo.selfip.net:/home/marco/cs2/game/csgo/replays/*.dem $currentFolder

Write-Host "Do you want to push the files to the server? (Y/N)" -ForegroundColor Green -NoNewline
$pushFiles = Read-Host " "
if ($pushFiles -ne "Y") {
    Write-Host "Script terminated." -ForegroundColor Red
    exit
}

# The upload goes to dem-manager from home, since the gateway is not on the internet. Only our own programs may upload
# (csgo_util, docs/security.md), so each call is signed with the key of ~/ixigo/.env on the mini PC: from the environment
# variable IXIGO_SECURITY_KEYS, or typed here (its first value is enough).
$ErrorActionPreference = "Stop"

$keys = $env:IXIGO_SECURITY_KEYS
if (-not $keys) { $keys = [System.Net.NetworkCredential]::new("", (Read-Host "IXIGO_SECURITY_KEYS" -AsSecureString)).Password }

# X-Ixigo-Signature as ServiceSignature.java makes it. It holds for five minutes, so each call gets its own
function New-SignedHeaders {
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $signatures = $keys -split "," | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object {
        $hmac = [System.Security.Cryptography.HMACSHA256]::new([Text.Encoding]::UTF8.GetBytes($_))
        ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes("ixigo-service:$now")) | ForEach-Object { $_.ToString("x2") }) -join ""
    }
    return @{ "X-Ixigo-Signature" = (@($now) + @($signatures)) -join "." }
}

$api = "$Gateway/ixigo-dem-manager/demmanager"
foreach ($file in Get-ChildItem -Filter "*.dem") {
    Write-Host "Uploading file: $($file.FullName)" -ForegroundColor Yellow
    $content = [System.Net.Http.MultipartFormDataContent]::new()
    $stream = [System.IO.FileStream]::new($file.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read)
    try {
        $header = [System.Net.Http.Headers.ContentDispositionHeaderValue]::new("form-data")
        $header.Name = "file"
        $header.FileName = $file.Name
        $part = [System.Net.Http.StreamContent]::new($stream)
        $part.Headers.ContentDisposition = $header
        $content.Add($part)
        Invoke-RestMethod "$api/files" -Method Post -Headers (New-SignedHeaders) -Body $content
    } finally { $stream.Dispose() }
}

Write-Host "Triggering parse DEM files" -ForegroundColor Cyan
Invoke-RestMethod "$api/parse/all" -Method Post -Headers (New-SignedHeaders) | ConvertTo-Json
