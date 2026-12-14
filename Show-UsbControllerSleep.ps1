# Lists Universal Serial Bus controller devices and whether Windows may power each one off.

Function Get-VidPid {
    Param(
        [String]$InstanceId
    )

    If ($InstanceId -Match "VID_[0-9A-F]{4}&PID_[0-9A-F]{4}") {
        Return $Matches[0]
    }

    Return ""
}

Function Get-UsbControllerSortOrder {
    Param(
        [String]$FriendlyName
    )

    If ($FriendlyName -Like "Generic SuperSpeed*") {
        Return 0
    }
    If ($FriendlyName -Like "Generic USB Hub*") {
        Return 1
    }
    If ($FriendlyName -Like "*Host Controller*") {
        Return 2
    }
    If ($FriendlyName -Like "USB Composite*") {
        Return 3
    }
    If ($FriendlyName -Like "USB Root Hub*") {
        Return 4
    }

    Return 5
}

Function Get-HubIdentity {
    Param(
        [String]$InstanceId
    )

    $VidPid = Get-VidPid -InstanceId $InstanceId
    $LastSegment = ($InstanceId -Split "\\")[-1]
    $SegmentPart = @($LastSegment -Split "&")

    If ($SegmentPart.Count -Ge 2) {
        $PortSuffix = ($SegmentPart | Select-Object -Last 2) -Join "&"
        Return "$VidPid\...\$PortSuffix"
    }

    If ($VidPid -Ne "") {
        Return $VidPid
    }

    Return $InstanceId
}

Function Get-CompositeIdentity {
    Param(
        [String]$InstanceId,
        [Object[]]$PresentDevice
    )

    $VidPid = Get-VidPid -InstanceId $InstanceId
    $SpecificName = @()
    $GenericName = @(
        "USB Composite Device",
        "USB Input Device",
        "USB Device",
        "Unknown USB Device"
    )

    ForEach ($Device In $PresentDevice) {
        If ($Device.InstanceId -Eq $InstanceId) {
            Continue
        }
        If ((Get-VidPid -InstanceId $Device.InstanceId) -Ne $VidPid) {
            Continue
        }
        If ($Device.Status -Ne "OK") {
            Continue
        }

        $Name = [String]$Device.FriendlyName
        If ([String]::IsNullOrWhiteSpace($Name)) {
            Continue
        }
        If ($GenericName -Contains $Name -Or $Name -Like "HID-compliant*") {
            Continue
        }
        If ($SpecificName -NotContains $Name) {
            $SpecificName += $Name
        }
    }

    If ($SpecificName.Count -Gt 0) {
        Return (($SpecificName -Join ", ") + ", " + $VidPid)
    }

    If ($VidPid -Ne "") {
        Return $VidPid
    }

    Return $InstanceId
}

Function Get-DeviceIdentity {
    Param(
        [String]$FriendlyName,
        [String]$InstanceId,
        [Object[]]$PresentDevice
    )

    If ($InstanceId -Like "PCI\*") {
        Return "PCI host controller"
    }

    If ($InstanceId -Match "ROOT_HUB") {
        $RootName = ($InstanceId -Split "\\")[1]
        Return "USB\$RootName\..."
    }

    If ($FriendlyName -Eq "USB Composite Device") {
        Return (Get-CompositeIdentity -InstanceId $InstanceId -PresentDevice $PresentDevice)
    }

    Return (Get-HubIdentity -InstanceId $InstanceId)
}

Function Get-AllowedToSleepLabel {
    Param(
        [String]$InstanceId,
        [Hashtable]$PowerPolicy
    )

    $PolicyKey = $InstanceId.ToUpper()
    If (-Not $PowerPolicy.ContainsKey($PolicyKey)) {
        Return "No power checkbox"
    }
    If ($PowerPolicy[$PolicyKey] -Eq $True) {
        Return "Yes"
    }

    Return "No"
}

Function Get-UsbControllerSleepSetting {
    $PowerPolicy = @{}
    $PowerEntry = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction Stop)
    ForEach ($Entry In $PowerEntry) {
        $PolicyInstanceId = ([String]$Entry.InstanceName) -Replace "_\d+$", ""
        $PowerPolicy[$PolicyInstanceId.ToUpper()] = [Bool]$Entry.Enable
    }

    $PresentDevice = @(Get-PnpDevice -PresentOnly -ErrorAction Stop)
    $ControllerDevice = @($PresentDevice | Where-Object {
        ($_.Class -Eq "USB") -Or ($_.FriendlyName -Like "*USB*Host Controller*" -And $_.InstanceId -Like "PCI\*")
    })

    $SettingRow = ForEach ($Device In $ControllerDevice) {
        $FriendlyName = [String]$Device.FriendlyName
        If ([String]::IsNullOrWhiteSpace($FriendlyName)) {
            $FriendlyName = [String]$Device.InstanceId
        }

        [PSCustomObject]@{
            Device = $FriendlyName
            "Allowed to sleep" = Get-AllowedToSleepLabel -InstanceId $Device.InstanceId -PowerPolicy $PowerPolicy
            "How to tell them apart" = Get-DeviceIdentity -FriendlyName $FriendlyName -InstanceId $Device.InstanceId -PresentDevice $PresentDevice
            SortOrder = Get-UsbControllerSortOrder -FriendlyName $FriendlyName
        }
    }

    Return @($SettingRow | Sort-Object SortOrder, Device, "How to tell them apart" | Select-Object Device, "Allowed to sleep", "How to tell them apart")
}

Get-UsbControllerSleepSetting | Format-Table -AutoSize -Wrap
