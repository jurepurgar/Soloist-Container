function Save-SoloistArchive {
    param(
        [Parameter(Mandatory)] [System.Net.Http.HttpClient] $Client,
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Archive,
        [string] $CachedETag,
        [bool] $HasBinary
    )

    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $Url)
    if ($HasBinary -and $CachedETag) {
        $request.Headers.IfNoneMatch.Add([System.Net.Http.Headers.EntityTagHeaderValue]::Parse($CachedETag))
    }
    $response = $null
    try {
        $response = $Client.SendAsync($request, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        if ($response.StatusCode -eq [System.Net.HttpStatusCode]::NotModified) {
            if (-not $HasBinary -or -not $CachedETag) {
                throw 'Server returned 304 without a cached binary and ETag.'
            }
            return @{ Downloaded = $false; ETag = $CachedETag }
        }
        $response.EnsureSuccessStatusCode() | Out-Null
        $etag = if ($response.Headers.ETag) { $response.Headers.ETag.ToString() } else { '' }
        if ($HasBinary -and $CachedETag -and $etag -ceq $CachedETag) {
            return @{ Downloaded = $false; ETag = $etag }
        }
        $inputStream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
        try {
            $outputStream = [System.IO.File]::Open($Archive, [System.IO.FileMode]::CreateNew)
            try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
        } finally { $inputStream.Dispose() }
        return @{ Downloaded = $true; ETag = $etag }
    } finally {
        if ($response) { $response.Dispose() }
        $request.Dispose()
    }
}

function Update-Soloist {
    param([Parameter(Mandatory)] [string] $Directory)

    $architecture = switch ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture) {
        X64 { 'x86_64' }
        Arm64 { 'arm64' }
        default { throw "Unsupported architecture: $_. This image supports x86_64 and arm64." }
    }
    $url = "https://soloist-builds.spotifycdn.com/soloist_release_$architecture.tar.gz"
    $cache = Join-Path $Directory "download-$architecture"
    $binary = Join-Path $cache 'soloist'
    $etagFile = Join-Path $cache 'etag'
    [System.IO.Directory]::CreateDirectory($cache) | Out-Null
    $temp = Join-Path $cache ([guid]::NewGuid().ToString())
    [System.IO.Directory]::CreateDirectory($temp) | Out-Null
    $client = [System.Net.Http.HttpClient]::new()
    $client.Timeout = [TimeSpan]::FromMinutes(5)
    try {
        $etag = if (Test-Path -LiteralPath $etagFile -PathType Leaf) {
            [System.IO.File]::ReadAllText($etagFile).Trim()
        } else { '' }
        $archive = Join-Path $temp 'soloist.tar.gz'
        $result = Save-SoloistArchive -Client $client -Url $url -Archive $archive -CachedETag $etag -HasBinary (Test-Path -LiteralPath $binary -PathType Leaf)
        if (-not $result.Downloaded) {
            Write-Host 'Spotify Soloist download is unchanged.'
        } else {
            Write-Host 'Downloaded Spotify Soloist; checking the executable.'
            & tar -xzf $archive -C $temp --no-same-owner --no-same-permissions soloist
            if ($LASTEXITCODE -ne 0) { throw 'Could not extract the Soloist executable from the archive.' }
            $candidate = Join-Path $temp 'soloist'
            $file = Get-Item -LiteralPath $candidate -Force
            if ($file.LinkType -or $file.PSIsContainer) { throw 'The downloaded Soloist executable is not a regular file.' }
            & chmod 755 $candidate
            if ($LASTEXITCODE -ne 0) { throw 'Could not make Soloist executable.' }
            & $candidate --version | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Downloaded Soloist failed its version check (exit $LASTEXITCODE)." }
            if (Test-Path -LiteralPath $etagFile) { Remove-Item -LiteralPath $etagFile -Force }
            [System.IO.File]::Move($candidate, $binary, $true)
            if ($result.ETag) {
                [System.IO.File]::WriteAllText($etagFile, $result.ETag)
            }
        }
    } finally {
        $client.Dispose()
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
    return $binary
}
