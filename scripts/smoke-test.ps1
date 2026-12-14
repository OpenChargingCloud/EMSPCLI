# Smoke test for a built EMSPCLI binary (Windows CI):
#   1. --help exits 0
#   2. GET /               returns 200 with the embedded SPA (<title>EMSP</title>)
#   3. GET /api/v1/status  returns 401 when unauthenticated
#   4. SSH on port 22124   answers with an SSH-2.0-* banner

param(
    [string]$Assembly = "EMSPCLI/bin/Release/net11.0/cloud.charging.open.EMSP.dll",
    [int]$HttpPort    = 18124,
    [int]$SshPort     = 22124
)

$ErrorActionPreference = "Stop"

# Verify CLI help parses and exits 0.
& dotnet $Assembly --help | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "--help exited with code $LASTEXITCODE"
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("emspcli-smoke-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null

$stdoutLog = Join-Path $tmp "stdout.log"
$stderrLog = Join-Path $tmp "stderr.log"
$proc = $null

try {
    $args = @(
        $Assembly,
        "--port",     $HttpPort,
        "--ssh-port", $SshPort,
        "--accounts", (Join-Path $tmp "accounts"),
        "--config",   (Join-Path $tmp "configuration.json"),
        "--log-file", (Join-Path $tmp "logs")
    )

    $proc = Start-Process -FilePath "dotnet" -ArgumentList $args -NoNewWindow -PassThru `
        -RedirectStandardOutput $stdoutLog -RedirectStandardError $stderrLog

    $handler = [System.Net.Http.HttpClientHandler]::new()
    $client  = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(5)

    $rootCode = 0
    $rootBody = ""
    for ($i = 0; $i -lt 60; $i++) {
        try {
            $resp = $client.GetAsync("http://127.0.0.1:$HttpPort/").GetAwaiter().GetResult()
            $rootCode = [int]$resp.StatusCode
            $rootBody = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $resp.Dispose()
            break
        } catch {
            if ($proc.HasExited) { break }
            Start-Sleep -Seconds 1
        }
    }

    $apiCode = 0
    try {
        $resp = $client.GetAsync("http://127.0.0.1:$HttpPort/api/v1/status").GetAwaiter().GetResult()
        $apiCode = [int]$resp.StatusCode
        $resp.Dispose()
    } catch { }

    $client.Dispose()
    $handler.Dispose()

    $sshBanner = ""
    try {
        $tcp = [System.Net.Sockets.TcpClient]::new()
        if ($tcp.ConnectAsync("127.0.0.1", $SshPort).Wait(5000)) {
            $stream = $tcp.GetStream()
            $stream.ReadTimeout = 5000
            $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::ASCII)
            $sshBanner = ($reader.ReadLine() ?? "").Trim()
            $reader.Dispose()
        }
        $tcp.Dispose()
    } catch { }

    $running = -not $proc.HasExited
    if ($running) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        $proc.WaitForExit(5000) | Out-Null
    }
    $proc = $null

    Write-Output "GET /                -> $rootCode"
    Write-Output "GET /api/v1/status   -> $apiCode"
    Write-Output "SSH $SshPort            -> $(if ($sshBanner) { $sshBanner } else { 'nothing' })"

    $logLines = @()
    if (Test-Path $stdoutLog) { $logLines += Get-Content $stdoutLog }
    if (Test-Path $stderrLog) { $logLines += Get-Content $stderrLog }

    $inBuiltFrom = $false
    $builtFromLines = @()
    foreach ($line in $logLines) {
        if ($line -match '^  built from') { $inBuiltFrom = $true }
        elseif ($inBuiltFrom -and $line -notmatch '^                 ') { $inBuiltFrom = $false }
        if ($inBuiltFrom) { $builtFromLines += $line }
    }
    if ($builtFromLines.Count -gt 0) {
        $builtFromLines | ForEach-Object { Write-Output $_ }
        if (($builtFromLines -join "`n") -match '(unknown|-dirty)') {
            Write-Output "::warning::Build provenance stamp contains 'unknown' or '-dirty'."
        }
    }

    $fault = $false
    if ($rootCode -ne 200) {
        Write-Output "The web interface did not answer."
        $fault = $true
    } elseif ($rootBody -notmatch '<title>EMSP</title>') {
        Write-Output "Something answered, but it is not the embedded web interface."
        $fault = $true
    }
    if ($apiCode -ne 401) {
        Write-Output "The JSON API answered $apiCode where 401 was expected: it is supposed to be shut to anyone not signed in."
        $fault = $true
    }
    if ($sshBanner -notlike 'SSH-2.0-*') {
        Write-Output "The SSH server did not answer on $SshPort."
        $fault = $true
    }

    if ($fault) {
        Write-Output ""
        Write-Output $(if ($running) { "It was still running when it was asked." } else { "It was no longer running when it was asked." })
        Write-Output "What it said, without first-start secrets:"
        $skip = $false
        foreach ($line in $logLines) {
            if ($line -match 'BEGIN OPENSSH PRIVATE KEY') { $skip = $true; continue }
            if ($line -match 'END OPENSSH PRIVATE KEY')   { $skip = $false; continue }
            if ($skip) { continue }
            if ($line -match 'password') { continue }
            Write-Output $line
        }
        exit 1
    }
}
finally {
    if ($null -ne $proc -and -not $proc.HasExited) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
