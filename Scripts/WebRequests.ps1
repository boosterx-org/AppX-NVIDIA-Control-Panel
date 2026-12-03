function Assert-NvcpUri([uri]$Uri, [switch]$Package) {
    # The HTTP exception is only for Microsoft package bytes. Their expected
    # SHA-256 is obtained over HTTPS and must match before deployment.
    if ($Package -and $Uri.Scheme -ceq 'http' -and $Uri.Host -ceq $script:NvcpHttpPackageHost -and
        $Uri.Port -eq 80 -and -not $Uri.UserInfo -and $Uri.AbsolutePath -match '^/filestreamingservice/files/[a-fA-F0-9-]{36}$') { return }
    if ($Uri.Scheme -cne 'https' -or $Uri.UserInfo -or $Uri.Port -ne 443 -or
        ($Uri.Host -cne 'displaycatalog.mp.microsoft.com' -and $Uri.Host -notmatch '(^|\.)delivery\.mp\.microsoft\.com$')) {
        throw 'Refusing an unapproved Microsoft endpoint or transport.'
    }
}

function Invoke-NvcpRequest([uri]$Uri, [string]$Body = '', [string]$Destination = '') {
    Assert-NvcpUri $Uri -Package:([bool]$Destination)
    Write-Verbose "Request: $($Uri.Host)$($Uri.AbsolutePath)"
    $request = [Net.HttpWebRequest]::Create($Uri)
    $request.AllowAutoRedirect = $false
    $request.Timeout = $script:NvcpTimeoutMs; $request.ReadWriteTimeout = $script:NvcpTimeoutMs
    $request.UserAgent = 'NVCPL-Standalone/1.0'
    if ($Body) {
        # Upstream FE3 compatibility identity, not the installed Windows Update version.
        $request.UserAgent = 'Windows-Update-Agent/10.0.10011.16384 Client-Protocol/2.1'
        $request.Method = 'POST'; $request.ContentType = 'application/soap+xml; charset=utf-8'
        $data = [Text.Encoding]::UTF8.GetBytes($Body); $request.ContentLength = $data.Length
        $stream = $request.GetRequestStream()
        try { $stream.Write($data, 0, $data.Length) } finally { $stream.Dispose() }
    }
    try { $response = $request.GetResponse() }
    catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause -is [Net.WebException] -and $null -ne $cause.Response) {
            $failedResponse = $cause.Response
            try {
                $errorReader = [IO.StreamReader]::new($failedResponse.GetResponseStream())
                try {
                    $chars = [char[]]::new(4096)
                    $count = $errorReader.Read($chars, 0, $chars.Length)
                    $detail = [string]::new($chars, 0, $count)
                } finally { $errorReader.Dispose() }
                throw "Microsoft HTTP $([int]$failedResponse.StatusCode) from $($Uri.Host)$($Uri.AbsolutePath): $detail"
            } finally { $failedResponse.Dispose() }
        }
        throw
    }
    try {
        if ([int]$response.StatusCode -ne 200) { throw "Unexpected HTTP status $([int]$response.StatusCode); redirects are not followed." }
        $limit = if ($Destination) { $script:NvcpPackageLimit } else { $script:NvcpXmlLimit }
        if ($response.ContentLength -gt $limit) { throw 'Response exceeds the size limit.' }
        $inputStream = $response.GetResponseStream()
        $output = if ($Destination) { [IO.File]::Open($Destination, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None) } else { [IO.MemoryStream]::new() }
        try {
            $buffer = [byte[]]::new(65536); $total = 0L
            while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $total += $read
                if ($total -gt $limit) { throw 'Response exceeds the size limit.' }
                $output.Write($buffer, 0, $read)
                if ($Destination -and $response.ContentLength -gt 0) {
                    Write-Progress -Activity 'Downloading original NVIDIA Control Panel' -Status "$total / $($response.ContentLength) bytes" -PercentComplete ([Math]::Min(100, [int](100 * $total / $response.ContentLength)))
                }
            }
            if ($response.ContentLength -ge 0 -and $total -ne $response.ContentLength) { throw 'Incomplete HTTP response.' }
            if (-not $Destination) { return [Text.UTF8Encoding]::new($false,$true).GetString($output.ToArray()) }
        } finally { $output.Dispose(); $inputStream.Dispose() }
    } finally { $response.Dispose(); if ($Destination) { Write-Progress -Activity 'Downloading original NVIDIA Control Panel' -Completed } }
}
