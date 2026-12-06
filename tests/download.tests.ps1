$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../src/download.ps1"

Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Threading;
using System.Threading.Tasks;

public sealed class TestHandler : HttpMessageHandler
{
    public HttpStatusCode Status = HttpStatusCode.OK;
    public string ETag;
    public string RequestETag;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
    {
        RequestETag = request.Headers.IfNoneMatch.ToString();
        var response = new HttpResponseMessage(Status) { Content = new StringContent("archive") };
        if (!String.IsNullOrEmpty(ETag)) response.Headers.ETag = EntityTagHeaderValue.Parse(ETag);
        return Task.FromResult(response);
    }
}
'@

function Assert($condition, $message) {
    if (-not $condition) { throw $message }
}

$dir = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
[System.IO.Directory]::CreateDirectory($dir) | Out-Null
$handler = [TestHandler]::new()
$client = [System.Net.Http.HttpClient]::new($handler)
$archive = Join-Path $dir 'archive'
try {
    $handler.ETag = '"v1"'
    $result = Save-SoloistArchive $client 'https://example.test/soloist' $archive '' $false
    Assert ($result.Downloaded -and $result.ETag -ceq '"v1"') 'Initial download failed.'
    Assert ((Get-Content -Raw $archive) -eq 'archive') 'Archive was not written.'
    Remove-Item $archive

    $handler.Status = [System.Net.HttpStatusCode]::NotModified
    $result = Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v1"' $true
    Assert (-not $result.Downloaded -and $handler.RequestETag -ceq '"v1"') '304 did not reuse the cached binary.'

    $failed = $false
    try { Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v1"' $false | Out-Null }
    catch { $failed = $true }
    Assert $failed 'A 304 without a cached binary was accepted.'

    $handler.Status = [System.Net.HttpStatusCode]::OK
    $result = Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v1"' $true
    Assert (-not $result.Downloaded -and -not (Test-Path $archive)) 'Matching 200 ETag downloaded the archive.'

    $handler.ETag = '"v2"'
    $result = Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v1"' $true
    Assert ($result.Downloaded -and $result.ETag -ceq '"v2"') 'Changed ETag did not download.'
    Remove-Item $archive

    $result = Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v2"' $false
    Assert ($result.Downloaded -and -not $handler.RequestETag) 'Missing binary incorrectly reused the ETag.'
    Remove-Item $archive

    $handler.ETag = $null
    $result = Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v2"' $true
    Assert ($result.Downloaded -and -not $result.ETag) 'Missing ETag did not force a download.'
    Remove-Item $archive

    $handler.Status = [System.Net.HttpStatusCode]::InternalServerError
    $failed = $false
    try { Save-SoloistArchive $client 'https://example.test/soloist' $archive '"v2"' $true | Out-Null }
    catch { $failed = $true }
    Assert ($failed -and -not (Test-Path $archive)) 'HTTP failure was not surfaced.'
    Write-Host 'Download tests passed.'
} finally {
    $client.Dispose()
    Remove-Item -LiteralPath $dir -Recurse -Force
}
