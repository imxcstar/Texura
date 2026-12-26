#requires -Version 5.1
# Texura CLI for Windows. This script is also served as /install.ps1.
& {
    [CmdletBinding(DefaultParameterSetName='Edition')]
    param(
        [Parameter(ParameterSetName='Edition')]
        [ValidateSet('standard', 'computer-use')][string]$Variant,
        [Parameter(ParameterSetName='Computer')][switch]$ComputerUse,
        [string]$InstallDir,
        [switch]$NoModifyPath
    )
    $ErrorActionPreference = 'Stop'
    Set-StrictMode -Version 3
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        throw 'For macOS and Linux use install.sh.'
    }
    $arch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE', 'Machine')
    if (!$arch) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    if (!$arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    if ($arch -ne 'AMD64') { throw "No native Texura CLI build for Windows $arch. Supported: x64." }
    $rid = 'win-x64'
    if (!$InstallDir) { $InstallDir = Join-Path $env:LOCALAPPDATA 'Programs\TexuraCLI' }
    $dir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir)
    if ($dir.IndexOfAny([char[]]";`r`n") -ge 0) { throw 'Invalid install directory.' }
    $target = Join-Path $dir 'texura-cli.exe'
    $marker = Join-Path $dir '.texura-cli-install'
    $edition = if ($ComputerUse) { 'computer-use' } elseif ($Variant) {
        $Variant.ToLowerInvariant()
    } elseif (![Console]::IsInputRedirected -and [Environment]::UserInteractive) {
        $choice = Read-Host 'Include Computer Use? The plugin starts disabled. [y/N]'
        if ($choice -match '^(?i:y|yes)$') { 'computer-use' }
        elseif ($choice -match '^(?i:n|no|)$') { 'standard' }
        else { throw 'Run again and answer y or n.' }
    } else { 'standard' }

    $curl = (Get-Command curl.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $tar = (Get-Command tar.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    function Save-TexuraDownload([string]$Url, [string]$File, [long]$Limit) {
        & $curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 --max-time 600 --max-filesize $Limit --output $File $Url
        if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $File).Length -gt $Limit) {
            throw "Could not download $Url"
        }
    }

    function Test-TexuraIdentity([string]$Exe) {
        $identity = & $Exe --update-identity
        if ($LASTEXITCODE -ne 0 -or "$identity" -cne "$version $rid $edition") {
            throw 'CLI version, architecture or edition check failed.'
        }
    }

    function Add-TexuraPath([string]$Bin) {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
        try {
            $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $entries = @($raw.Split(';') | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Trim('"')).TrimEnd('\') })
            if ($entries -notcontains $Bin.TrimEnd('\')) {
                $kind = if ($raw) { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
                $newPath = if ($raw) { "$Bin;$raw" } else { $Bin }
                [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
                if ($key.GetValueKind('Path') -ne $kind) { $key.SetValue('Path', $newPath, $kind) }
            }
        } finally { $key.Dispose() }
        if ($env:Path.Split(';') -notcontains $Bin) { $env:Path = "$Bin;$env:Path" }
    }

    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $stage = Join-Path $dir ('.install-' + [Guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($stage) | Out-Null
    $backup = Join-Path $stage 'previous.exe'
    $preserve = $false
    try {
        $manifest = Join-Path $stage 'feed.json'
        Save-TexuraDownload 'https://raw.githubusercontent.com/imxcstar/Texura/main/updates/texura-cli-update.json' $manifest 2097152
        $feed = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($feed.schemaVersion -ne 1) { throw 'Unknown Texura CLI feed format.' }
        $pkg = $feed.platforms.$rid.$edition
        $version = [string]$pkg.version
        $name = "texura-cli-$rid-$edition.tar.gz"
        $path = "updates/cli/$version/$name"
        if ($version.Length -gt 80 -or $version -cnotmatch '\A[0-9]+\.[0-9]+\.[0-9]+(?:\+[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*)?\z' -or
            $pkg.file -cne $name -or $pkg.path -cne $path -or [long]$pkg.size -le 0 -or [long]$pkg.size -gt 512MB -or
            $pkg.sha256 -cnotmatch '\A[a-f0-9]{64}\z' -or $pkg.executableSha256 -cnotmatch '\A[a-f0-9]{64}\z') {
            throw 'Invalid CLI release metadata.'
        }
        Write-Host "Texura CLI $version ($rid, $edition)"
        $existing = Test-Path -LiteralPath $target
        if ($existing -and ((Get-Item -Force -LiteralPath $target).Attributes -band
                ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint))) {
            throw "Refusing to replace a directory or link at $target"
        }
        $hash = if ($existing) { (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash }
        if (Test-Path -LiteralPath $marker) {
            if ((Get-Item -Force -LiteralPath $marker).Attributes -band
                    ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint) -or
                [IO.File]::ReadAllText($marker) -cne 'Texura CLI') { throw "Invalid installer marker: $marker" }
        } elseif ($existing -and $hash -notin @($feed.platforms.$rid.PSObject.Properties | ForEach-Object { $_.Value.executableSha256 })) {
            throw "Unmanaged file at $target. Choose another -InstallDir."
        }
        if ($existing -and $hash -eq $pkg.executableSha256) {
            Test-TexuraIdentity $target
        } else {
            if ($existing -and (Get-Process -Name 'texura-cli' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $target })) {
                throw 'Exit this CLI and stop its services before switching editions, or run texura-cli update for an in-place update.'
            }
            $archive = Join-Path $stage $name
            Save-TexuraDownload "https://media.githubusercontent.com/media/imxcstar/Texura/main/$path" $archive ([long]$pkg.size)
            if ((Get-Item -LiteralPath $archive).Length -ne $pkg.size -or
                (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $pkg.sha256) {
                throw 'Archive size or SHA-256 mismatch.'
            }
            $entries = @(& $tar -tzf $archive)
            if ($LASTEXITCODE -ne 0 -or $entries.Count -ne 1 -or $entries[0] -cne 'texura-cli.exe') {
                throw 'Unexpected CLI archive entries.'
            }
            $listing = & $tar -tvzf $archive
            if ($LASTEXITCODE -ne 0 -or "$listing" -notmatch '^-') { throw 'Expected a regular executable.' }
            & $tar -xzf $archive -C $stage texura-cli.exe
            if ($LASTEXITCODE -ne 0) { throw 'CLI extraction failed.' }
            $exe = Join-Path $stage 'texura-cli.exe'
            if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $pkg.executableSha256) {
                throw 'CLI executable SHA-256 mismatch.'
            }
            Test-TexuraIdentity $exe
            if ($existing) { [IO.File]::Replace($exe, $target, $backup) }
            else { [IO.File]::Move($exe, $target) }
            try { Test-TexuraIdentity $target }
            catch {
                if ($existing) {
                    $preserve = $true
                    [IO.File]::Replace($backup, $target, $exe)
                    $preserve = $false
                } else { [IO.File]::Delete($target) }
                throw
            }
        }
        if (!(Test-Path -LiteralPath $marker)) { [IO.File]::WriteAllText($marker, 'Texura CLI') }
        if (!$NoModifyPath) { Add-TexuraPath $dir }
        Write-Host "Installed $target"
        if (!$NoModifyPath) { Write-Host 'Run: texura-cli init' }
    } finally {
        if ($preserve) { Write-Warning "Restore the previous CLI from $backup" }
        elseif ([IO.Path]::GetDirectoryName($stage) -eq $dir.TrimEnd('\') -and
                [IO.Path]::GetFileName($stage) -match '^\.install-[0-9a-f]{32}$' -and
                !((Get-Item -Force -LiteralPath $stage).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Remove-Item -LiteralPath $stage -Force -Recurse
        }
    }
} @args
