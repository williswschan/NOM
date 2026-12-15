#Requires -Version 5.1
<#
.SYNOPSIS
  Simple captive-portal redirect monitor.

.DESCRIPTION
  Each pass: send a few HTTP requests, print whether each was redirected.
  Loops every IntervalSeconds until Ctrl+C.
#>

Param(
  [Int]$IntervalSeconds = 5,
  [Int]$HttpTimeoutSec = 5
)

$Script:Probes = @(
  [PSCustomObject]@{ Name = "NCSI";   Url = "http://www.msftconnecttest.com/connecttest.txt"; ExpectedBody = "Microsoft Connect Test"; ExpectExact = $True }
  [PSCustomObject]@{ Name = "NCSI2";  Url = "http://www.msftncsi.com/ncsi.txt";               ExpectedBody = "Microsoft NCSI";         ExpectExact = $True }
  [PSCustomObject]@{ Name = "Apple";  Url = "http://captive.apple.com/hotspot-detect.html";   ExpectedBody = "Success";                ExpectExact = $False }
  [PSCustomObject]@{ Name = "HTTP";   Url = "http://neverssl.com/";                           ExpectedBody = $Null;                    ExpectExact = $False }
  [PSCustomObject]@{ Name = "Example"; Url = "http://example.com/";                           ExpectedBody = $Null;                    ExpectExact = $False }
)

$Script:BrowserUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"

Function Test-LooksLikePortalPage {
  Param([String]$Body)

  If ([String]::IsNullOrWhiteSpace($Body)) {
    Return $False
  }

  $Lower = $Body.ToLowerInvariant()
  If ($Lower -Match "web authentication redirect") { Return $True }
  If ($Lower -Match "meta\s+http-equiv\s*=\s*[`"']?refresh") { Return $True }
  If ($Lower -Match "captive" -Or $Lower -Match "hotspot") { Return $True }
  If ($Lower -Match "<form" -And ($Lower -Match "login" -Or $Lower -Match "password" -Or $Lower -Match "username")) { Return $True }
  If ($Lower -Match "window\.location" -And ($Lower -Match "http://" -Or $Lower -Match "https://")) { Return $True }
  Return $False
}

Function Get-ResponseBodyText {
  Param($Response)

  If ($Response -Eq $Null) { Return "" }

  Try {
    If ($Response.PSObject.Properties.Name -Contains "Content") {
      Return [String]$Response.Content
    }
  }
  Catch { }

  Try {
    $Stream = $Response.GetResponseStream()
    If ($Stream -Ne $Null) {
      $Reader = New-Object System.IO.StreamReader($Stream)
      $Text = $Reader.ReadToEnd()
      $Reader.Close()
      Return [String]$Text
    }
  }
  Catch { }

  Return ""
}

Function Format-ShortUrl {
  Param(
    [String]$Url,
    [Int]$MaxLen = 70
  )

  If ([String]::IsNullOrWhiteSpace($Url)) { Return "-" }
  If ($Url.Length -Le $MaxLen) { Return $Url }
  Return ($Url.Substring(0, $MaxLen - 3) + "...")
}

Function Get-HttpProbeResult {
  Param(
    [Object]$Probe,
    [Int]$TimeoutSec
  )

  $Result = [PSCustomObject]@{
    Name       = $Probe.Name
    SentTo     = $Probe.Url
    Redirected = $False
    Target     = "-"
    Status     = "FAIL"
    Detail     = ""
  }

  Try {
    $Response = Invoke-WebRequest -Uri $Probe.Url `
      -MaximumRedirection 0 `
      -UseBasicParsing `
      -TimeoutSec $TimeoutSec `
      -UserAgent $Script:BrowserUserAgent `
      -Headers @{ "Cache-Control" = "no-cache"; "Pragma" = "no-cache" } `
      -ErrorAction Stop

    $StatusCode = [Int]$Response.StatusCode
    $Location = $Null
    Try { $Location = [String]$Response.Headers["Location"] } Catch { $Location = $Null }
    $Body = [String]$Response.Content

    $Result.Status = "HTTP $StatusCode"
    Return (Set-RedirectFlags -Result $Result -Probe $Probe -StatusCode $StatusCode -Location $Location -Body $Body)
  }
  Catch {
    $WebResponse = $_.Exception.Response
    If ($WebResponse -Ne $Null) {
      $StatusCode = [Int]$WebResponse.StatusCode
      $Location = $Null
      Try { $Location = [String]$WebResponse.Headers["Location"] } Catch { $Location = $Null }
      $Body = Get-ResponseBodyText -Response $WebResponse
      $Result.Status = "HTTP $StatusCode"
      Return (Set-RedirectFlags -Result $Result -Probe $Probe -StatusCode $StatusCode -Location $Location -Body $Body)
    }

    $Result.Status = "ERROR"
    $Result.Detail = [String]$_.Exception.Message
    Return $Result
  }
}

Function Set-RedirectFlags {
  Param(
    [Object]$Result,
    [Object]$Probe,
    [Int]$StatusCode,
    [String]$Location,
    [String]$Body
  )

  $HasLocation = -Not [String]::IsNullOrWhiteSpace($Location)
  $Is3xx = ($StatusCode -Ge 300 -And $StatusCode -Lt 400)
  $LooksPortal = Test-LooksLikePortalPage -Body $Body
  $BodyMismatch = $False

  If (-Not [String]::IsNullOrWhiteSpace($Probe.ExpectedBody)) {
    $Trimmed = ([String]$Body).Trim()
    If ($Probe.ExpectExact -Eq $True) {
      $BodyMismatch = ($Trimmed -Ne $Probe.ExpectedBody)
    }
    Else {
      $BodyMismatch = ($Trimmed -NotLike ("*" + $Probe.ExpectedBody + "*"))
    }
  }

  If (($Is3xx -And $HasLocation) -Or ($HasLocation -And $LooksPortal) -Or $BodyMismatch -Or $LooksPortal) {
    $Result.Redirected = $True
    If ($HasLocation) {
      $Result.Target = $Location
    }
    Else {
      $Result.Target = "(portal page in body, no Location header)"
    }
  }
  Else {
    $Result.Redirected = $False
    $Result.Target = "(direct / not redirected)"
  }

  Return $Result
}

Function Invoke-CaptivePortalCheck {
  Param(
    [Int]$HttpTimeoutSec,
    [Int]$PassNumber
  )

  Try { Clear-DnsClientCache -ErrorAction SilentlyContinue } Catch { }

  $Stamp = (Get-Date).ToString("HH:mm:ss")
  Write-Host ""
  Write-Host ("---- Pass #{0}  {1} ----" -F $PassNumber, $Stamp)
  Write-Host ("{0,-10} {1,-42} {2,-12} {3}" -F "NAME", "TRAFFIC SENT TO", "REDIRECTED?", "GOES TO")
  Write-Host ("{0,-10} {1,-42} {2,-12} {3}" -F "----", "---------------", "-----------", "-------")

  $AnyRedirect = $False
  $AnyOk = $False

  ForEach ($Probe In $Script:Probes) {
    $Row = Get-HttpProbeResult -Probe $Probe -TimeoutSec $HttpTimeoutSec

    If ($Row.Status -Eq "ERROR") {
      Write-Host ("{0,-10} {1,-42} {2,-12} {3}" -F $Row.Name, (Format-ShortUrl -Url $Row.SentTo -MaxLen 42), "NO (error)", (Format-ShortUrl -Url $Row.Detail -MaxLen 60))
      Continue
    }

    $AnyOk = $True
    $Flag = "NO"
    If ($Row.Redirected -Eq $True) {
      $Flag = "YES"
      $AnyRedirect = $True
    }

    Write-Host ("{0,-10} {1,-42} {2,-12} {3}" -F $Row.Name, (Format-ShortUrl -Url $Row.SentTo -MaxLen 42), $Flag, (Format-ShortUrl -Url $Row.Target -MaxLen 70))
  }

  Write-Host ""
  If ($AnyRedirect -Eq $True) {
    Write-Host "[RESULT] YES — traffic is being redirected to the captive portal."
  }
  ElseIf ($AnyOk -Eq $True) {
    Write-Host "[RESULT] NO  — traffic goes out without captive redirect."
  }
  Else {
    Write-Host "[RESULT] ?   — no usable responses (network error / timeout)."
  }
}

Write-Host "[INFO] Captive portal redirect monitor"
Write-Host "[INFO] Shows: traffic sent -> redirected YES/NO -> where it goes"
Write-Host ("[INFO] Every {0}s | Stop with Ctrl+C" -F $IntervalSeconds)

$PassNumber = 0
Try {
  While ($True) {
    $PassNumber++
    Invoke-CaptivePortalCheck -HttpTimeoutSec $HttpTimeoutSec -PassNumber $PassNumber
    Start-Sleep -Seconds $IntervalSeconds
  }
}
Finally {
  Write-Host ""
  Write-Host ("[INFO] Stopped after {0} pass(es)." -F $PassNumber)
}
