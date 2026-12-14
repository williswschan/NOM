# Watches present USB devices until the process is stopped.
# A device that disconnects and returns inside the 3-minute gap is not logged.

$Script:LogFile = Join-Path -Path $env:TEMP -ChildPath "UsbDeviceWatch.log"
$Script:PollIntervalSeconds = 180

Function Write-UsbLog {
    Param(
        [String]$Message
    )

    $Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $LogLine = "$Timestamp $Message"
    Add-Content -Path $Script:LogFile -Value $LogLine -Encoding UTF8
}

Function Get-ConnectedUsbDevice {
    $DeviceList = @(Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { $_.InstanceId -Like "USB\*" })
    $ConnectedDevice = @{}

    ForEach ($Device In $DeviceList) {
        $FriendlyName = [String]$Device.FriendlyName
        If ([String]::IsNullOrWhiteSpace($FriendlyName)) {
            $FriendlyName = $Device.InstanceId
        }

        $ConnectedDevice[$Device.InstanceId] = [PSCustomObject]@{
            FriendlyName = $FriendlyName
            DeviceClass  = [String]$Device.Class
            Status       = [String]$Device.Status
            InstanceId   = [String]$Device.InstanceId
        }
    }

    Return $ConnectedDevice
}

Function Write-InitialUsbDevice {
    Param(
        [Hashtable]$CurrentDevice
    )

    $SortedInstanceId = @($CurrentDevice.Keys | Sort-Object)
    Write-UsbLog "[INFO] Initial USB device list. Count=$($SortedInstanceId.Count)"

    ForEach ($InstanceId In $SortedInstanceId) {
        $Device = $CurrentDevice[$InstanceId]
        Write-UsbLog "[INFO] Connected: $($Device.FriendlyName) | Class=$($Device.DeviceClass) | Status=$($Device.Status) | $InstanceId"
    }
}

Function Write-UsbDeviceChange {
    Param(
        [Hashtable]$PreviousDevice,
        [Hashtable]$CurrentDevice
    )

    $AddedInstanceId = @()
    $RemovedInstanceId = @()

    ForEach ($InstanceId In $CurrentDevice.Keys) {
        If (-Not $PreviousDevice.ContainsKey($InstanceId)) {
            $AddedInstanceId += $InstanceId
        }
    }

    ForEach ($InstanceId In $PreviousDevice.Keys) {
        If (-Not $CurrentDevice.ContainsKey($InstanceId)) {
            $RemovedInstanceId += $InstanceId
        }
    }

    If ($AddedInstanceId.Count -Eq 0 -And $RemovedInstanceId.Count -Eq 0) {
        Return
    }

    ForEach ($InstanceId In ($RemovedInstanceId | Sort-Object)) {
        $Device = $PreviousDevice[$InstanceId]
        Write-UsbLog "[WARN] Device removed: $($Device.FriendlyName) | Class=$($Device.DeviceClass) | Status=$($Device.Status) | $InstanceId"
    }

    ForEach ($InstanceId In ($AddedInstanceId | Sort-Object)) {
        $Device = $CurrentDevice[$InstanceId]
        Write-UsbLog "[INFO] Device added: $($Device.FriendlyName) | Class=$($Device.DeviceClass) | Status=$($Device.Status) | $InstanceId"
    }
}

Function Start-UsbDeviceWatch {
    $PreviousDevice = @{}
    $IsFirstScan = $True

    Write-UsbLog "[INFO] USB device watch started. ProcessId=$PID. PollIntervalSeconds=$Script:PollIntervalSeconds. LogFile=$Script:LogFile"

    While ($True) {
        Try {
            $CurrentDevice = Get-ConnectedUsbDevice

            If ($CurrentDevice.Count -Eq 0) {
                Write-UsbLog "[WARN] USB scan returned no devices. Previous device list was kept."
            }
            ElseIf ($IsFirstScan -Eq $True) {
                Write-InitialUsbDevice -CurrentDevice $CurrentDevice
                $PreviousDevice = $CurrentDevice
                $IsFirstScan = $False
            }
            Else {
                Write-UsbDeviceChange -PreviousDevice $PreviousDevice -CurrentDevice $CurrentDevice
                $PreviousDevice = $CurrentDevice
            }
        }
        Catch {
            Write-UsbLog "[ERROR] USB device scan failed: $($_.Exception.Message)"
        }

        Start-Sleep -Seconds $Script:PollIntervalSeconds
    }
}

Start-UsbDeviceWatch
