function ConvertFrom-NvcpPackedVersion([string]$Value) {
    $v = [uint64]::Parse($Value, [Globalization.CultureInfo]::InvariantCulture)
    return [version]::new([int](($v -shr 48) -band 65535), [int](($v -shr 32) -band 65535), [int](($v -shr 16) -band 65535), [int]($v -band 65535))
}

function Select-NvcpPackage([object[]]$Packages, [version]$OsVersion) {
    $candidates = @(
        foreach ($p in $Packages) {
            if ($p.PackageFullName -cnotmatch '^NVIDIACorp\.NVIDIAControlPanel_([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)_x64__56jybvy8sckqj$') { continue }
            $version = [version]$Matches[1]
            if ($p.PackageFormat -cne 'Appx' -or $p.Architectures -notcontains 'x64' -or $p.HashAlgorithm -cne 'SHA256') { continue }
            if (@($p.FrameworkDependencies).Count -gt 0) { throw 'New framework dependencies were published; this NVIDIA-only script must be updated before installation.' }
            $platforms = @($p.PlatformDependencies | Where-Object { $_.PlatformName -ceq 'Windows.Desktop' -and (ConvertFrom-NvcpPackedVersion $_.MinVersion) -le $OsVersion })
            if ($platforms.Count -eq 0) { continue }
            $bytes = [Convert]::FromBase64String($p.Hash)
            if ($bytes.Length -ne 32) { throw 'Invalid package SHA-256 from Microsoft catalog.' }
            [pscustomobject]@{FullName=$p.PackageFullName; Version=$version; Sha256=([BitConverter]::ToString($bytes).Replace('-','')); Source=$p}
        }
    )
    $chosen = $candidates | Sort-Object Version -Descending | Select-Object -First 1
    if ($null -eq $chosen) { throw 'Microsoft catalog returned no compatible original x64 NVIDIA AppX.' }
    return $chosen
}

function Test-NvcpPackage([string]$Path, $Expected, [version]$OsVersion) {
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -cne $Expected.Sha256) { throw 'Downloaded package SHA-256 does not match the Microsoft catalog.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate) { throw "Package signature verification failed: $($signature.Status)" }
    Add-Type -AssemblyName System.IO.Compression
    $file = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $zip = [IO.Compression.ZipArchive]::new($file, [IO.Compression.ZipArchiveMode]::Read, $true)
        try {
            $entries = @($zip.Entries | Where-Object { $_.FullName -ceq 'AppxManifest.xml' })
            if ($entries.Count -ne 1 -or $entries[0].Length -gt 1MB) { throw 'Invalid package manifest.' }
            $reader = [IO.StreamReader]::new($entries[0].Open(), [Text.Encoding]::UTF8, $true)
            try { $manifest = Read-NvcpXml $reader.ReadToEnd() } finally { $reader.Dispose() }
            $identity = $manifest.Package.Identity
            if ($identity.Name -cne $script:NvcpName -or $identity.Publisher -cne $script:NvcpPublisher -or $identity.ProcessorArchitecture -cne 'x64' -or [version]$identity.Version -ne $Expected.Version) { throw 'Downloaded package is not the expected original NVIDIA Control Panel.' }
            $ns = [Xml.XmlNamespaceManager]::new($manifest.NameTable)
            $ns.AddNamespace('p', $manifest.DocumentElement.NamespaceURI)
            if ($manifest.SelectNodes('/p:Package/p:Dependencies/p:PackageDependency', $ns).Count -gt 0) { throw 'Unexpected AppX framework dependencies; installation stopped.' }
            $platform = $manifest.SelectSingleNode('/p:Package/p:Dependencies/p:TargetDeviceFamily[@Name="Windows.Desktop"]', $ns)
            if ($null -eq $platform -or [version]$platform.MinVersion -gt $OsVersion) { throw 'The downloaded AppX requires a newer Windows version.' }
        } finally { $zip.Dispose() }
    } finally { $file.Dispose() }
    return $signature.SignerCertificate.Subject
}

function Install-NvcpControlPanel {
    [CmdletBinding()]
    param([string]$ResultPath)

    Set-StrictMode -Version 2
    $ErrorActionPreference = 'Stop'
    $root = Split-Path -Parent $PSScriptRoot
    $settings = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'Settings.psd1')
    foreach ($item in $settings.GetEnumerator()) { Set-Variable -Scope Script -Name $item.Key -Value $item.Value }
    $script:NvcpTemplateRoot = Join-Path $root $script:NvcpTemplateRoot
    . (Join-Path $PSScriptRoot 'WebRequests.ps1')
    . (Join-Path $PSScriptRoot 'MicrosoftStore.ps1')

    $work = Join-Path ([IO.Path]::GetTempPath()) ('NVCPL-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($work) | Out-Null
    if (-not $ResultPath) { $ResultPath = Join-Path $work 'result.json' }
    $log = Join-Path $work 'install.log'
    $report = [ordered]@{Success=$false; Action='Install'; WorkDirectory=$work; Log=$log; Installed=$false}
    Start-Transcript -LiteralPath $log | Out-Null
    try {
        if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64') { throw 'Run this script in 64-bit Windows PowerShell on x64 Windows 10/11.' }
        $os = [version](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Version
        if ($os.Major -ne 10) { throw 'Only Windows 10/11 are supported.' }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-Host 'Resolving the original NVIDIA Control Panel through Microsoft catalog/FE3 (no Store or WinGet).'
        $catalog = (Invoke-NvcpRequest ([uri]$script:NvcpCatalog)) | ConvertFrom-Json
        $product = $catalog.Product
        if ($product.Properties.PackageIdentityName -cne $script:NvcpName -or $product.Properties.PackageFamilyName -cne $script:NvcpFamily -or $product.Properties.PublisherCertificateName -cne $script:NvcpPublisher) { throw 'Unexpected Microsoft Store product identity.' }
        $sku = $product.DisplaySkuAvailabilities | Where-Object { $_.Sku.SkuId -ceq '0010' } | Select-Object -First 1
        if ($null -eq $sku) { throw 'Microsoft catalog returned no retail SKU.' }
        $selected = Select-NvcpPackage @($sku.Sku.Properties.Packages) $os
        $category = ([guid]$sku.Sku.Properties.FulfillmentData.WuCategoryId).ToString()
        $report.Version = $selected.Version.ToString(); $report.Sha256 = $selected.Sha256
        Write-Host "Selected $($selected.FullName)"
        $uri = Get-NvcpFileUrl $category $selected.FullName $os
        $path = Join-Path $work ($selected.FullName + '.appx')
        Invoke-NvcpRequest $uri -Destination $path
        $report.Package = $path
        $report.Signer = Test-NvcpPackage $path $selected $os
        Write-Host "Verified SHA-256, signature and NVIDIA identity. Signer: $($report.Signer)"
        if (-not (Get-Command Add-AppxPackage -ErrorAction SilentlyContinue)) { throw 'Windows AppX support is unavailable; installing Store or WinGet is not required, but AppX infrastructure must be intact.' }
        $service = Get-Service AppXSvc -ErrorAction Stop
        if ($service.StartType -eq 'Disabled') { throw 'AppX Deployment Service is disabled. No services were modified.' }
        $gpu = @(Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -match '^PCI\\VEN_10DE&DEV_' })
        if ($gpu.Count -eq 0) { Write-Warning 'No NVIDIA GPU was detected. AppX installation can be tested, but the panel needs a supported NVIDIA GPU/driver to function.' }
        $existing = @(Get-AppxPackage -Name $script:NvcpName | Where-Object { $_.Publisher -ceq $script:NvcpPublisher -and $_.Status -eq 'Ok' -and [version]$_.Version -ge $selected.Version })
        if ($existing.Count -gt 0) { Write-Host 'An equal or newer healthy package is already registered; no downgrade or reinstall.' }
        else {
            Add-AppxPackage -Path $path -ErrorAction Stop
            $report.Installed = $true
        }
        $confirmed = @(Get-AppxPackage -Name $script:NvcpName | Where-Object { $_.Publisher -ceq $script:NvcpPublisher -and $_.Status -eq 'Ok' -and [version]$_.Version -ge $selected.Version })
        if ($confirmed.Count -eq 0) { throw 'Windows did not confirm the expected registered NVIDIA package.' }
        $report.RegisteredVersion = $confirmed[0].Version.ToString()
        $report.InstallLocation = $confirmed[0].InstallLocation
        Write-Host 'NVIDIA Control Panel installation completed successfully.'
        $report.Success = $true
    } catch {
        $report.Error = $_.Exception.Message; $report.ErrorId = $_.FullyQualifiedErrorId
        $report.Position = $_.InvocationInfo.PositionMessage
        Write-Host "FAILED: $($report.Error)" -ForegroundColor Red
        Write-Host $report.Position
    } finally {
        Write-Host "Logs and package retained in: $work"
        Stop-Transcript | Out-Null
        $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
    }
    if (-not $report.Success) { exit 1 }
}
