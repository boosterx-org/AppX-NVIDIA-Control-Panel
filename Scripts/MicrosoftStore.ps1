<#
FE3 protocol adapted from https://github.com/mjishnu/StoreListings
MIT License, Copyright (c) 2024 Dongle
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
#>
function Read-NvcpXml([string]$Text) {
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.MaxCharactersInDocument = $script:NvcpXmlLimit
    $inputReader = [IO.StringReader]::new($Text)
    $reader = [Xml.XmlReader]::Create($inputReader, $settings)
    try {
        $doc = [Xml.XmlDocument]::new(); $doc.XmlResolver = $null
        $doc.Load($reader)
        return ,$doc
    } finally { $reader.Dispose(); $inputReader.Dispose() }
}

function Expand-NvcpTemplate {
    param(
        [ValidateSet('Envelope','GetCookie','SyncUpdates','GetExtendedUpdateInfo2')][string]$Name,
        [hashtable]$Values,
        [string[]]$Raw = @()
    )
    $text = [IO.File]::ReadAllText((Join-Path $script:NvcpTemplateRoot ($Name + '.xml')))
    foreach ($key in $Values.Keys) {
        $value = [string]$Values[$key]
        if ($Raw -cnotcontains $key) { $value = [Security.SecurityElement]::Escape($value) }
        $text = $text.Replace(('{{' + $key + '}}'), $value)
    }
    if ($text -match '\{\{[A-Z_]+\}\}') { throw "Unresolved placeholder in $Name SOAP template." }
    return $text
}

function New-NvcpSoap([string]$Action, [string]$Body, [switch]$Secured) {
    $to = $script:NvcpSoapAddress
    if ($Secured) { $to += '/secured' }
    # RFC 3339 UTC: do not inherit a local calendar or time separator.
    $created = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
    return Expand-NvcpTemplate 'Envelope' @{
        ACTION="$script:NvcpSoapNamespace/$Action"; MESSAGE_ID=[guid]::NewGuid().ToString()
        TO=$to; CREATED=$created; EXPIRES=$script:NvcpSoapExpiry; BODY=$Body
    } -Raw 'BODY'
}

function Invoke-NvcpSoap([string]$Action, [string]$Body, [switch]$Secured) {
    Write-Host "Microsoft FE3: $Action"
    $endpoint = $script:NvcpEndpoint
    if ($Secured) { $endpoint += '/secured' }
    $text = Invoke-NvcpRequest ([uri]$endpoint) (New-NvcpSoap $Action $Body -Secured:$Secured)
    return ,(Read-NvcpXml $text)
}

function Get-NvcpFileUrl([string]$Category, [string]$FullName, [version]$OsVersion) {
    $cookieBody = Expand-NvcpTemplate 'GetCookie' @{CURRENT_TIME=[DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)}
    $doc = Invoke-NvcpSoap 'GetCookie' $cookieBody
    $cookie = $doc.SelectSingleNode('//*[local-name()="GetCookieResult"]')
    if ($null -eq $cookie) { throw 'Microsoft FE3 returned no update cookie.' }
    $known = [Collections.Generic.HashSet[string]]::new()
    $attrs = "BranchReadinessLevel=CB;CurrentBranch=ge_release;FlightRing=Retail;AttrDataVer=21;InstallLanguage=en-US;OSUILocale=en-US;InstallationType=Client;FlightingBranchName=Retail;OSSkuId=48;FlightContent=Mainline;App=WU_STORE;AppVer=0.0.0.0;OSArchitecture=AMD64;IsFlightingEnabled=0;IsDeviceRetailDemo=0;OSVersion=$OsVersion;DeviceFamily=Windows.Desktop;"
    for ($page = 0; $page -lt $script:NvcpMaxPages; $page++) {
        $cached = ($known | ForEach-Object { '<int>' + $_ + '</int>' }) -join ''
        $body = Expand-NvcpTemplate 'SyncUpdates' @{
            COOKIE_EXPIRATION=$cookie.SelectSingleNode('*[local-name()="Expiration"]').InnerText
            COOKIE_DATA=$cookie.SelectSingleNode('*[local-name()="EncryptedData"]').InnerText
            CACHED_IDS=$cached; CATEGORY=$Category; DEVICE_ATTRIBUTES=$attrs
        } -Raw 'CACHED_IDS'
        $doc = Invoke-NvcpSoap 'SyncUpdates' $body
        $result = $doc.SelectSingleNode('//*[local-name()="SyncUpdatesResult"]')
        if ($null -eq $result) { throw 'Invalid FE3 sync response.' }
        $newCookie = $result.SelectSingleNode('*[local-name()="NewCookie"]')
        if ($null -ne $newCookie) { $cookie = $newCookie }
        $updates = @($result.SelectNodes('*[local-name()="ExtendedUpdateInfo"]/*[local-name()="Updates"]/*[local-name()="Update"]'))
        if ($updates.Count -eq 0) { break }
        $core = @{}
        foreach ($item in $result.SelectNodes('*[local-name()="NewUpdates"]/*[local-name()="UpdateInfo"]')) {
            $core[$item.SelectSingleNode('*[local-name()="ID"]').InnerText] = $item.SelectSingleNode('*[local-name()="Xml"]').InnerText
        }
        $newCount = 0
        foreach ($update in $updates) {
            $id = $update.SelectSingleNode('*[local-name()="ID"]').InnerText
            if ($id -notmatch '^[0-9]+$') { throw 'Invalid FE3 cache identifier.' }
            if ($known.Add($id)) { $newCount++ }
            if (-not $core.ContainsKey($id)) { continue }
            $fragment = Read-NvcpXml ('<Xml>' + $core[$id] + $update.SelectSingleNode('*[local-name()="Xml"]').InnerText + '</Xml>')
            $file = $fragment.SelectSingleNode('//*[local-name()="File" and @InstallerSpecificIdentifier="' + $FullName + '"]')
            if ($null -eq $file) { continue }
            $identity = $fragment.SelectSingleNode('//*[local-name()="UpdateIdentity"]')
            $updateId = [guid]$identity.GetAttribute('UpdateID')
            $revision = [uint32]$identity.GetAttribute('RevisionNumber')
            $digest = $file.GetAttribute('Digest')
            $urlBody = Expand-NvcpTemplate 'GetExtendedUpdateInfo2' @{UPDATE_ID=$updateId.ToString(); REVISION=$revision; DEVICE_ATTRIBUTES=$attrs}
            $urls = Invoke-NvcpSoap 'GetExtendedUpdateInfo2' $urlBody -Secured
            foreach ($location in $urls.SelectNodes('//*[local-name()="FileLocation"]')) {
                if ($location.SelectSingleNode('*[local-name()="FileDigest"]').InnerText -cne $digest) { continue }
                $uri = [uri]$location.SelectSingleNode('*[local-name()="Url"]').InnerText
                Assert-NvcpUri $uri -Package
                return $uri
            }
        }
        if ($newCount -eq 0) { break }
    }
    throw 'Microsoft FE3 returned no download URL for the catalog-approved NVIDIA package.'
}
