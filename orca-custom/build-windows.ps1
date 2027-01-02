param(
    [Parameter(Mandatory)][string]$SourceDirectory,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$Revision
)

$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $SourceDirectory).Path
$output = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName

function Invoke-BuildStep([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
}

Push-Location -LiteralPath $source
$originalConfigs = @{}
$scratch = $null
try {
    $actualRevision = & git.exe rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $actualRevision -cne $Revision) { throw 'Source checkout does not match the release revision' }
    $package = Get-Content -LiteralPath 'package.json' -Raw | ConvertFrom-Json
    $base = Get-Content -LiteralPath 'orca-custom/base.json' -Raw | ConvertFrom-Json
    $version = $package.version
    if ($version -notmatch '^\d+\.\d+\.\d+$' -or $base.tag -cne "v$version") { throw 'Package version does not match the Orca Custom base tag' }
    $processCheck = Get-Content -LiteralPath 'config/nsis/orca-process-check.nsh' -Raw
    if ($processCheck -cnotmatch '(?m)^\s*ReadEnvStr \$orcaInstallIdleOnly "ORCA_CUSTOM_INSTALL_IDLE_ONLY"\s*$' -or
        $processCheck -cnotmatch '(?m)^\s*!define ORCA_INSTALL_DEFERRED_EXIT_CODE 75\s*$') {
        throw 'The Windows installer has no idle-only update guard'
    }
    $pnpmVersion = & pnpm.cmd --version
    if ($LASTEXITCODE -ne 0 -or "pnpm@$pnpmVersion" -cne ($package.packageManager -split '\+', 2)[0]) { throw 'Incorrect pnpm version' }

    $scratch = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("orca-custom-build-" + [guid]::NewGuid().ToString('N')))
    $marker = Join-Path $scratch.FullName 'orca-custom-build.json'
    $identity = [ordered]@{ repository = 'jiseong-choi/orca'; revision = $Revision; version = $version }
    $identity | ConvertTo-Json | Set-Content -LiteralPath $marker -Encoding utf8NoBOM
    $env:ORCA_BACKGROUND_LAUNCH = '1'
    $env:CSC_IDENTITY_AUTO_DISCOVERY = 'false'
    $env:ORCA_LOCAL_BUILD_VERSION = $version
    $env:ORCA_CUSTOM_SOURCE_DIRECTORY = $source
    $env:ORCA_CUSTOM_BUILD_MARKER = $marker

    Invoke-BuildStep pnpm.cmd @('install', '--frozen-lockfile', '--ignore-scripts')
    Invoke-BuildStep pnpm.cmd @('rebuild', 'bun')
    Invoke-BuildStep pnpm.cmd @('-C', 'mobile', 'install', '--frozen-lockfile')

    # Rolldown can miss package-form tsconfig extends under Windows pnpm links.
    foreach ($name in 'tsconfig.node.json', 'tsconfig.web.json') {
        $config = Join-Path $source "config\$name"
        if (!(Test-Path -LiteralPath $config -PathType Leaf)) { continue }
        $text = [IO.File]::ReadAllText($config)
        $resolved = $text.Replace('"@electron-toolkit/tsconfig/', '"../node_modules/@electron-toolkit/tsconfig/')
        if ($resolved -cne $text) {
            $originalConfigs[$config] = [IO.File]::ReadAllBytes($config)
            [IO.File]::WriteAllText($config, $resolved)
        }
    }

    Invoke-BuildStep pnpm.cmd @('run', 'build:release')
    Invoke-BuildStep node.exe @('config/scripts/native-build/node-addons/ensure-native-runtime.mjs', '--runtime=electron')
    $env:ORCA_REUSE_PREPARED_NATIVE_RUNTIME = '1'
    $builder = Join-Path $PSScriptRoot 'windows-builder.cjs'
    Invoke-BuildStep pnpm.cmd @('exec', 'electron-builder', '--config', $builder, '--win', '--x64', '--publish', 'never')

    $resources = Join-Path $source 'dist\win-unpacked\resources'
    $packaged = Get-Content -LiteralPath (Join-Path $resources 'orca-custom-build.json') -Raw | ConvertFrom-Json
    foreach ($field in $identity.Keys) {
        if ($packaged.$field -cne $identity[$field]) { throw "Incorrect packaged identity: $field" }
    }
    if (Test-Path -LiteralPath (Join-Path $resources 'app-update.yml')) { throw 'The packaged app contains an Electron update feed' }
    $cli = Join-Path $resources 'bin\orca.exe'
    $appVersion = & $cli --version
    if ($LASTEXITCODE -ne 0 -or $appVersion -cne $version) { throw "Incorrect packaged CLI version: $appVersion" }

    Copy-Item -LiteralPath (Join-Path $source 'dist\orca-windows-setup.exe') -Destination (Join-Path $output 'Orca-Custom-windows-x64.exe')
} finally {
    foreach ($config in $originalConfigs.Keys) { [IO.File]::WriteAllBytes($config, $originalConfigs[$config]) }
    if ($scratch) { Remove-Item -LiteralPath (Join-Path $scratch.FullName 'orca-custom-build.json') -ErrorAction SilentlyContinue }
    Pop-Location
}
