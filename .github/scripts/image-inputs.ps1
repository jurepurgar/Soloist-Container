param(
    [Parameter(Mandatory)] [string] $Dockerfile,
    [Parameter(Mandatory)] [string] $Image,
    [Parameter(Mandatory)] [string] $EventName
)

$ErrorActionPreference = 'Stop'

function Get-BaseImage($name) {
    $pattern = '^ARG ' + [regex]::Escape($name) + '=(\S+)$'
    $matches = @(Get-Content -LiteralPath $Dockerfile | Where-Object { $_ -match $pattern })
    if ($matches.Count -ne 1 -or $matches[0] -notmatch $pattern) {
        throw "Expected exactly one $name default in the Dockerfile."
    }
    return $Matches[1]
}

function Get-Manifest($reference, [switch] $Raw) {
    $arguments = @('buildx', 'imagetools', 'inspect', $reference)
    if ($Raw) { $arguments += '--raw' } else { $arguments += @('--format', '{{json .Manifest}}') }
    $json = & docker @arguments
    if ($LASTEXITCODE -ne 0) { throw "Cannot inspect image: $reference" }
    return ($json | Out-String | ConvertFrom-Json -AsHashtable)
}

$sdk = Get-BaseImage 'POWERSHELL_IMAGE'
$runtime = Get-BaseImage 'RUNTIME_IMAGE'
$sdkDigest = (Get-Manifest $sdk).digest
$runtimeDigest = (Get-Manifest $runtime).digest
foreach ($digest in @($sdkDigest, $runtimeDigest)) {
    if ($digest -notmatch '^sha256:[a-f0-9]{64}$') {
        throw 'Registry returned an invalid base-image digest.'
    }
}

$publish = $true
if ($EventName -eq 'schedule') {
    $published = Get-Manifest "${Image}:latest" -Raw
    $annotations = $published.annotations
    if ($null -ne $annotations -and
        $annotations['io.github.soloist-container.powershell-base'] -ceq "${sdk}@${sdkDigest}" -and
        $annotations['io.github.soloist-container.runtime-base'] -ceq "${runtime}@${runtimeDigest}") {
        $publish = $false
        Write-Host 'Both base images are unchanged; skipping the build.'
    } else {
        Write-Host 'Base images changed or the published image has no matching metadata.'
    }
}

@(
    "powershell_image=${sdk}@${sdkDigest}"
    "runtime_image=${runtime}@${runtimeDigest}"
    "publish=$($publish.ToString().ToLowerInvariant())"
) | Add-Content -LiteralPath $env:GITHUB_OUTPUT
