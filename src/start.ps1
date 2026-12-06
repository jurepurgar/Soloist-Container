$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/download.ps1"

try {
    if ([string]::IsNullOrWhiteSpace($env:SOLOIST_API_KEY)) {
        throw 'SOLOIST_API_KEY must be set.'
    }
    $name = if ($env:SOLOIST_DEVICE_NAME) { $env:SOLOIST_DEVICE_NAME } else { 'Spotify Soloist' }
    $device = if ($env:ALSA_DEVICE) { $env:ALSA_DEVICE } else { 'default' }
    if ($device -notmatch '^[a-zA-Z0-9_,:.=\-]+$') {
        throw 'ALSA_DEVICE contains unsupported characters.'
    }

    $env:XDG_RUNTIME_DIR = "/tmp/soloist-runtime-$([System.Environment]::UserName)"
    [System.IO.Directory]::CreateDirectory($env:XDG_RUNTIME_DIR) | Out-Null
    & chmod 700 $env:XDG_RUNTIME_DIR
    if ($LASTEXITCODE -ne 0) { throw 'Could not secure the audio runtime directory.' }
    $env:PULSE_SERVER = "unix:$env:XDG_RUNTIME_DIR/pulse/native"

    $binary = Update-Soloist -Directory '/var/lib/soloist'
    $audioInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $audioInfo.FileName = 'pulseaudio'
    $audioInfo.UseShellExecute = $false
    foreach ($argument in @(
        '--daemonize=no', '--exit-idle-time=-1', '--fail=yes', '-n',
        '--load=module-native-protocol-unix', "--load=module-alsa-sink device=$device"
    )) { $audioInfo.ArgumentList.Add($argument) }
    $audio = [System.Diagnostics.Process]::Start($audioInfo)
    try {
        $ready = $false
        for ($i = 0; $i -lt 50; $i++) {
            $audio.Refresh()
            if ($audio.HasExited) { throw "PulseAudio exited during startup (exit $($audio.ExitCode)). Check ALSA_DEVICE and /dev/snd permissions." }
            $sinks = @(& pactl list short sinks 2>$null)
            if ($LASTEXITCODE -eq 0 -and $sinks.Count -gt 0) { $ready = $true; break }
            Start-Sleep -Milliseconds 100
        }
        if (-not $ready) { throw 'PulseAudio did not expose a playback sink within five seconds.' }

        $arguments = [System.Collections.Generic.List[string]]::new()
        $arguments.AddRange([string[]]@('--device-name', $name, '--api-key', $env:SOLOIST_API_KEY,
                '--data-dir', '/var/lib/soloist/data', '--cache-dir', '/var/lib/soloist/cache'))
        $processInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $processInfo.FileName = $binary
        $processInfo.UseShellExecute = $false
        foreach ($argument in $arguments) { $processInfo.ArgumentList.Add($argument) }
        $soloist = [System.Diagnostics.Process]::Start($processInfo)
        try {
            while (-not $soloist.WaitForExit(1000)) {
                $audio.Refresh()
                if ($audio.HasExited) {
                    $soloist.Kill()
                    $soloist.WaitForExit()
                    throw "PulseAudio exited unexpectedly (exit $($audio.ExitCode))."
                }
            }
            $exitCode = $soloist.ExitCode
            if ($exitCode -eq 10) { Write-Error 'Spotify Soloist has expired; Spotify must publish a newer build.' -ErrorAction Continue }
            exit $exitCode
        } finally { $soloist.Dispose() }
    } finally {
        $audio.Refresh()
        if (-not $audio.HasExited) { $audio.Kill(); $audio.WaitForExit() }
        $audio.Dispose()
    }
} catch {
    [Console]::Error.WriteLine("Startup failed: $($_.Exception.Message)")
    exit 1
}
