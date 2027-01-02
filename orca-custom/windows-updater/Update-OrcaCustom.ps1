[CmdletBinding(DefaultParameterSetName = 'Update')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Check')][switch]$Check,
    [Parameter(Mandatory, ParameterSetName = 'Bootstrap')]
    [ValidatePattern('^[0-9a-f]{40}$')][string]$BootstrapRevision,
    [Parameter(Mandatory, ParameterSetName = 'Bootstrap')]
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$BootstrapArchiveSha256
)

$ErrorActionPreference = 'Stop'
$repository = 'jiseong-choi/orca'
$api = "https://api.github.com/repos/$repository"
$assetName = 'Orca-Custom-windows-x64.exe'
$idleSafeLabel = 'Orca Custom Windows x64 (idle-safe v1)'
$versionPattern = '[0-9]+\.[0-9]+\.[0-9]+'
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\orca'
$resources = Join-Path $installDir 'resources'
$cli = Join-Path $resources 'bin\orca.exe'
$updaterDir = Join-Path $env:LOCALAPPDATA 'Orca\custom-updater'
$bootstrapPath = Join-Path $updaterDir 'bootstrap.json'
$statusPath = Join-Path $updaterDir 'status.json'
$state = [ordered]@{ Status = ''; CheckedAt = (Get-Date).ToUniversalTime().ToString('o') }
$bootstrap = $PSCmdlet.ParameterSetName -eq 'Bootstrap'

function Save-Json([string]$Path, $Value) {
    $temp = "$Path.$PID.tmp"
    try {
        $Value | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $temp -Encoding UTF8
        Move-Item -LiteralPath $temp -Destination $Path -Force
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    }
}

function Write-Status([string]$Status, [string]$Detail = '') {
    $state.Status = $Status
    $state.Detail = $Detail
    if (!$Check) { Save-Json $statusPath $state }
    [pscustomobject]$state
}

function Read-Json([string]$Path) {
    Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
}

function Get-ArchiveHash {
    (Get-FileHash -LiteralPath (Join-Path $resources 'app.asar') -Algorithm SHA256).Hash
}

function Get-InstalledBuild([switch]$RequirePackagedMarker) {
    if (Test-Path -LiteralPath (Join-Path $resources 'app-update.yml')) {
        throw 'The installed Orca has an upstream update feed. This task only updates Orca Custom.'
    }
    if (!(Test-Path -LiteralPath $cli -PathType Leaf)) { throw 'The per-user Orca CLI is missing.' }
    $version = (& $cli --version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $version -cnotmatch "^$versionPattern$") {
        throw 'Cannot determine the installed Orca version.'
    }
    $markerPath = Join-Path $resources 'orca-custom-build.json'
    if (Test-Path -LiteralPath $markerPath -PathType Leaf) {
        $build = Read-Json $markerPath
        if ($build.repository -cne $repository -or $build.version -cne $version -or
            $build.revision -cnotmatch '^[0-9a-f]{40}$') {
            throw 'The installed Custom build marker is invalid.'
        }
        return $build
    }
    if ($RequirePackagedMarker) { throw 'The new installation is missing its packaged Custom build marker.' }

    if ($bootstrap) {
        if ((Get-ArchiveHash) -ne $BootstrapArchiveSha256) {
            throw 'The installed app archive differs from the verified Custom build.'
        }
        $build = [pscustomobject]@{
            repository = $repository
            revision = $BootstrapRevision
            version = $version
            archiveSha256 = $BootstrapArchiveSha256
        }
        Save-Json $bootstrapPath $build
        return $build
    }

    if (!(Test-Path -LiteralPath $bootstrapPath -PathType Leaf)) {
        throw 'The installed build has no Custom marker or verified bootstrap record.'
    }
    $build = Read-Json $bootstrapPath
    if ($build.repository -cne $repository -or $build.version -cne $version -or
        $build.revision -cnotmatch '^[0-9a-f]{40}$' -or $build.archiveSha256 -ne (Get-ArchiveHash)) {
        throw 'The installed app no longer matches the verified Custom bootstrap record.'
    }
    $build
}

function Get-GitHub([string]$Route) {
    Invoke-RestMethod -Uri "$api/$Route" -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 30 `
        -Headers @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' } `
        -UserAgent 'Orca-Custom-Windows-Updater/1'
}

function Test-Installer([string]$Path, $Asset) {
    (Test-Path -LiteralPath $Path -PathType Leaf) -and
        (Get-Item -LiteralPath $Path).Length -eq $Asset.size -and
        (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Asset.digest.Substring(7)
}

function Test-OrcaBusy {
    $installPrefix = "$installDir\"
    $processes = Get-Process -Name Orca,orca-sidecar,orca-terminal-host -ErrorAction SilentlyContinue
    foreach ($process in $processes) {
        if (!$process.Path -or $process.Path.StartsWith($installPrefix, 'OrdinalIgnoreCase')) { return $true }
    }
    $setups = Get-Process -Name 'Orca-Custom-windows-x64','orca-windows-setup','Uninstall Orca' `
        -ErrorAction SilentlyContinue
    if ($setups) { return $true }

    $installLock = Join-Path $env:LOCALAPPDATA 'Orca\install.lock'
    if (Test-Path -LiteralPath $installLock -PathType Leaf) {
        $lockedPid = 0
        if (![int]::TryParse((Get-Content -LiteralPath $installLock -Raw).Trim(), [ref]$lockedPid)) { return $true }
        $owner = Get-Process -Id $lockedPid -ErrorAction SilentlyContinue
        if ($owner) {
            $started = $owner.StartTime
            return !$started -or $started -le (Get-Item -LiteralPath $installLock).LastWriteTime
        }
    }
    $false
}

$lock = $null
if (!$Check) {
    New-Item -Path $updaterDir -ItemType Directory -Force | Out-Null
    try {
        $lock = [IO.File]::Open((Join-Path $updaterDir 'update.lock'), 'OpenOrCreate', 'Write', 'None')
    } catch [IO.IOException] {
        if (($_.Exception.HResult -band 0xFFFF) -ne 32) { throw }
        [pscustomobject]@{ Status = 'AlreadyRunning' }
        return
    }
}

try {
    $installed = Get-InstalledBuild
    $state.InstalledVersion = $installed.version
    $state.InstalledRevision = $installed.revision
    if ($bootstrap) {
        if ($installed.revision -cne $BootstrapRevision) { throw 'The bootstrap revision does not match the installed build.' }
        Write-Status 'Bootstrapped'
        return
    }

    $release = Get-GitHub 'releases/latest'
    if ($release.draft -ne $false -or $release.prerelease -ne $false -or !$release.published_at -or
        $release.tag_name -cnotmatch "^custom-v($versionPattern)-([0-9a-f]{12})$") {
        throw 'The latest GitHub release is not a finalized Orca Custom release.'
    }
    $version = $Matches[1]
    $shortRevision = $Matches[2]
    $revision = $release.target_commitish
    $tag = $release.tag_name
    $state.ReleaseTag = $tag
    if ($revision -cnotmatch '^[0-9a-f]{40}$' -or !$revision.StartsWith($shortRevision, 'Ordinal')) {
        throw 'The release tag and full revision disagree.'
    }
    $ref = Get-GitHub "git/ref/tags/$tag"
    if ($ref.ref -cne "refs/tags/$tag" -or $ref.object.type -cne 'commit' -or $ref.object.sha -cne $revision) {
        throw 'The release tag does not point at the declared source commit.'
    }
    if ([version]$version -lt [version]$installed.version) {
        Write-Status 'NonAdvancingRelease' 'The release version is older than the installed build.'
        return
    }

    $assets = @($release.assets | Where-Object { $_.name -ceq $assetName })
    if ($assets.Count -eq 0 -or ($assets.Count -eq 1 -and $assets[0].label -cne $idleSafeLabel)) {
        Write-Status 'NoCompatibleAsset' 'This release has no Windows installer marked for unattended updates.'
        return
    }
    if ($assets.Count -ne 1) { throw 'The release contains duplicate Windows installers.' }
    $asset = $assets[0]
    $downloadUrl = "https://github.com/$repository/releases/download/$tag/$assetName"
    if ($asset.state -cne 'uploaded' -or $asset.browser_download_url -cne $downloadUrl -or
        $asset.size -le 0 -or $asset.digest -cnotmatch '^sha256:[0-9a-f]{64}$') {
        throw 'The Windows installer does not have verified release metadata.'
    }
    if ($revision -ceq $installed.revision) {
        if ($version -cne $installed.version) { throw 'The same revision has conflicting version metadata.' }
        Write-Status 'Current'
        return
    }
    if ([version]$version -eq [version]$installed.version) {
        $comparison = Get-GitHub "compare/$($installed.revision)...${revision}?per_page=1"
        if ($comparison.status -cne 'ahead' -or $comparison.merge_base_commit.sha -cne $installed.revision) {
            Write-Status 'NonAdvancingRelease' 'The same-version release does not descend from the installed revision.'
            return
        }
    }
    if ($Check) {
        Write-Status 'Available'
        return
    }

    $installer = Join-Path $updaterDir $assetName
    if (!(Test-Installer $installer $asset)) {
        $partial = "$installer.$PID.download"
        try {
            Invoke-WebRequest -Uri $downloadUrl -UseBasicParsing -TimeoutSec 900 -OutFile $partial
            if (!(Test-Installer $partial $asset)) { throw 'The downloaded installer failed the SHA-256 or size check.' }
            Move-Item -LiteralPath $partial -Destination $installer -Force
        } finally {
            if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
        }
    }
    if (Test-OrcaBusy) {
        Write-Status 'Deferred' 'The verified installer is staged. Orca or an installer is still running.'
        return
    }
    if (!(Test-Installer $installer $asset)) { throw 'The staged installer changed before execution.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $installer
    if ($signature.Status -notin @('NotSigned', 'Valid')) { throw "Installer signature status: $($signature.Status)." }

    $previousIdleFlag = $env:ORCA_CUSTOM_INSTALL_IDLE_ONLY
    $previousBackgroundFlag = $env:ORCA_BACKGROUND_LAUNCH
    try {
        $env:ORCA_CUSTOM_INSTALL_IDLE_ONLY = '1'
        $env:ORCA_BACKGROUND_LAUNCH = '1'
        $setup = Start-Process -FilePath $installer -ArgumentList '/S','--updated' -WindowStyle Hidden -PassThru
        $setup.WaitForExit()
    } finally {
        $env:ORCA_CUSTOM_INSTALL_IDLE_ONLY = $previousIdleFlag
        $env:ORCA_BACKGROUND_LAUNCH = $previousBackgroundFlag
    }
    if ($setup.ExitCode -eq 75) {
        Write-Status 'Deferred' 'The installer found Orca in use and left it running.'
        return
    }
    if ($setup.ExitCode -ne 0) { throw "Orca Custom installer exited with code $($setup.ExitCode)." }
    $updated = Get-InstalledBuild -RequirePackagedMarker
    if ($updated.revision -cne $revision -or $updated.version -cne $version) {
        throw 'Installed Custom build does not match the verified release.'
    }
    $state.InstalledVersion = $updated.version
    $state.InstalledRevision = $updated.revision
    Remove-Item -LiteralPath $installer -Force
    Write-Status 'Installed'
} catch {
    if (!$Check) { $null = Write-Status 'Error' $_.Exception.Message }
    throw
} finally {
    if ($lock) { $lock.Dispose() }
}
