#requires -Version 5.1
<#
.SYNOPSIS
    So sánh báo cáo Before/After của LAPTOPHN IT Support Toolkit; chạy độc lập.
.DESCRIPTION
    . ./modules/diff.ps1
    Compare-DeviceReports -BeforePath ... -AfterPath ... [-ExportPath <txt|json>]
    Nếu không truyền -ExportPath: in tóm tắt ASCII và trả object kết quả.
    -ExportPath: ghi UTF-8 không BOM, tạo thư mục đích nếu cần; trả ExportPath/Format.
    Chỉ đọc hai báo cáo; từ chối ExportPath trùng tệp Before/After. Không có lời gọi hệ thống.
#>
$script:LthnDiffUtf8NoBom = New-Object System.Text.UTF8Encoding($false)

function ConvertTo-LthnDiffValue {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) { $text = $Value.Trim(); if ($text -ne "") { return $text }; return $null }
    if ($Value -is [System.Collections.IDictionary]) {
        $parts = @()
        foreach ($key in @($Value.Keys | Sort-Object)) { $v = ConvertTo-LthnDiffValue -Value $Value[$key]; if ($null -ne $v) { $parts += ("{0}={1}" -f $key,$v) } }
        if ($parts.Count -gt 0) { return ($parts -join "; ") }
        return $null
    }
    if ($Value -is [Array] -or ($Value -is [System.Collections.IEnumerable] -and -not $Value -is [string])) {
        $parts = @()
        foreach ($item in $Value) { $v = ConvertTo-LthnDiffValue -Value $item; if ($null -ne $v) { $parts += $v } }
        if ($parts.Count -gt 0) { return ($parts -join "; ") }
        return $null
    }
    $text = ([string]$Value).Trim()
    if ($text -eq "") { return $null }
    return $text
}
function ConvertTo-LthnDiffArray {
    param([AllowNull()]$Value, [string]$Field)
    if ($null -eq $Value) { return @() }
    foreach ($item in $Value) {
        if ($null -ne $item -and -not ($item -is [System.Management.Automation.PSCustomObject])) { throw "Trường $Field phải là mảng đối tượng." }
    }
    return @($Value)
}

function ConvertTo-LthnDiffTimestamp {
    param([AllowNull()]$Value, [string]$Label)
    $text = ConvertTo-LthnDiffValue -Value $Value
    if ($null -eq $text) { return [pscustomobject]@{ Text = ""; Value = $null } }
    if ($Value -is [DateTime] -or $Value -is [DateTimeOffset]) { $text = $Value.ToString("yyyy-MM-ddTHH:mm:sszzz", [Globalization.CultureInfo]::InvariantCulture) }
    $dt = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse($text, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AllowWhiteSpaces, [ref]$dt)) { throw "Trường timestamp của $Label không hợp lệ: $text" }
    return [pscustomobject]@{ Text = $text; Value = $dt }
}

function Read-LthnReport {
    param([Parameter(Mandatory = $true)][string]$Path, [string]$Label, [string]$ExpectedStage)
    try {
        $resolved = Resolve-Path -LiteralPath $Path -ErrorAction Stop
        if ($resolved.Provider.Name -ne "FileSystem") { throw "phải là tệp trên ổ đĩa" }
        $fullPath = [IO.Path]::GetFullPath($resolved.ProviderPath)
        $json = [IO.File]::ReadAllText($fullPath, $script:LthnDiffUtf8NoBom)
        $report = ConvertFrom-Json -InputObject $json -ErrorAction Stop
    } catch { throw "Không đọc được báo cáo $Label ($Path): $($_.Exception.Message)" }
    if ($null -eq $report -or $report -is [Array] -or -not ($report -is [System.Management.Automation.PSCustomObject])) { throw "Báo cáo $Label không phải một object JSON: $fullPath" }
    foreach ($field in @("job_code", "stage", "timestamp", "device", "installed_apps", "notes")) {
        if ($null -eq $report.PSObject.Properties[$field]) { throw "Báo cáo $Label thiếu trường bắt buộc: $field" }
    }
    if ($null -eq $report.device -or -not ($report.device -is [System.Management.Automation.PSCustomObject]) -or $report.device -is [DateTime]) { throw "Báo cáo ${Label}: device phải là một object." }
    $stage = ConvertTo-LthnDiffValue -Value $report.stage
    if ($stage -ne $ExpectedStage) { throw "Báo cáo $Label phải có stage $ExpectedStage, nhận $stage." }
    $apps = ConvertTo-LthnDiffArray -Value $report.installed_apps -Field "installed_apps"
    $time = ConvertTo-LthnDiffTimestamp -Value $report.timestamp -Label $Label
    return [pscustomobject]@{ Path = $fullPath; Report = $report; Apps = $apps; Timestamp = $time.Text; TimeValue = $time.Value }
}

function Get-LthnField {
    param([AllowNull()]$Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-LthnDiffValueText {
    param([AllowNull()]$Object, [string]$Name)
    $text = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $Object -Name $Name))
    if ($text -eq "") { return "(chưa có dữ liệu)" }
    return $text
}

function Test-LthnIsVirtualGpu {
    param([AllowNull()]$Gpu)
    $flag = Get-LthnField -Object $Gpu -Name "is_virtual"
    if ($null -ne $flag) { return ($flag -eq $true) }
    $pnp = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $Gpu -Name "pnp_device_id"))
    if ($pnp -match "^ROOT\\DISPLAY\\" -and (ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $Gpu -Name "name")) -match "(?i)Virtual") { return $true }
    $name = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $Gpu -Name "name"))
    if (Get-Command -Name Test-LthnVirtualDisplayName -CommandType Function -ErrorAction SilentlyContinue) { return [bool](Test-LthnVirtualDisplayName -Name $name) }
    if ($pnp -match "(?i)^(?:ROOT\\DISPLAY|SUPERDISPLAY\\DISPLAY|USB\\VID_C0B5&PID_0)") { return $true }
    return ($name -match "(?i)Virtual|SudoMaker|SuperDisplay|Parsec|Indirect\s+Display")
}

function Get-LthnDiffGpus {
    param([AllowNull()][object[]]$Gpus, [string]$Label)
    $map = @{}
    foreach ($gpu in (ConvertTo-LthnDiffArray -Value $Gpus -Field "$Label.device.gpus")) {
        if ($null -eq $gpu -or -not ($gpu -is [System.Management.Automation.PSCustomObject])) { throw "Mục GPUs không hợp lệ trong $Label." }
        $name = ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "name")
        if ($null -eq $name) { $name = "(chưa có tên adapter)" }
        $virtual = [bool](Test-LthnIsVirtualGpu -Gpu $gpu)
        $pnp = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "pnp_device_id"))
        if ($pnp -ne "") { $id = $pnp.ToUpperInvariant() }
        else { $id = "NAME:" + $name.ToLowerInvariant() }
        $key = ($virtual.ToString() + "|" + $id)
        $entry = [pscustomobject][ordered]@{
            name = $name
            is_virtual = $virtual
            driver_version = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "driver_version"))
            status = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "status"))
        }
        if (-not $map.ContainsKey($key)) { $map[$key] = New-Object System.Collections.Generic.List[object] }
        $map[$key].Add($entry)
    }
    foreach ($listKey in @($map.Keys)) { $map[$listKey] = @($map[$listKey] | Sort-Object name, status, driver_version) }
    return $map
}

function Get-LthnDiffDisks {
    param([AllowNull()][object[]]$Disks, [string]$Label)
    $map = @{}; $used = @{}
    foreach ($disk in (ConvertTo-LthnDiffArray -Value $Disks -Field "$Label.device.disks")) {
        if ($null -eq $disk -or -not ($disk -is [System.Management.Automation.PSCustomObject])) { throw "Mục disks không hợp lệ trong $Label." }
        $model = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "model"))
        $serial = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "serial"))
        if ($serial -ne "") { $base = "ser:" + $serial.ToLowerInvariant() }
        else {
            $modelKey = "noserial:" + $model.ToLowerInvariant()
            $used[$modelKey] = 1 + [int]$used[$modelKey]
            $base = $modelKey + "#" + $used[$modelKey]
        }
        if ($map.ContainsKey($base)) { throw "Trùng serial trong $Label; không thể ghép ổ đĩa an toàn." }
        $name = $model; if ($name -eq "") { $name = "(chưa có model)" }
        $map[$base] = [pscustomobject][ordered]@{
            key = $base; model = $name
            serial = $serial; bus_type = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "bus_type"))
            size_gb = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "size_gb"))
            firmware_version = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "firmware_version"))
            health_status = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "health_status"))
            smart_status = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disk -Name "smart_status"))
        }
    }
    return $map
}

function Get-LthnDiffDiskLabel {
    param([Parameter(Mandatory = $true)]$Disk)
    $parts = @($Disk.model); if ($Disk.bus_type -ne "") { $parts += $Disk.bus_type }
    if ($Disk.size_gb -ne "") { $parts += "$($Disk.size_gb) GB" }
    if ($Disk.serial -ne "") { $parts += "Serial: $($Disk.serial)" }
    return ($parts -join " | ")
}

function Get-LthnDiffApps {
    param([AllowNull()][object[]]$Apps, [string]$Label)
    $result = @{}
    foreach ($app in (ConvertTo-LthnDiffArray -Value $Apps -Field "$Label.installed_apps")) {
        if ($null -eq $app -or -not ($app -is [System.Management.Automation.PSCustomObject])) { throw "Mục installed_apps không hợp lệ trong $Label." }
        $name = ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $app -Name "name")
        if ($null -eq $name) { continue }
        $version = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $app -Name "version"))
        $publisher = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $app -Name "publisher"))
        $appSource = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $app -Name "source"))
        $nameNorm = [regex]::Replace($name, "\s+", " ").ToLowerInvariant()
        $key = $nameNorm + [char]0 + $version.ToLowerInvariant() + [char]0 + $publisher.ToLowerInvariant() + [char]0 + $appSource.ToLowerInvariant()
        if (-not $result.ContainsKey($key)) { $result[$key] = [pscustomobject][ordered]@{ name = $name; version = $version; publisher = $publisher; source = $appSource } }
    }
    return $result
}

function Test-LthnDiffFiniteNumber {
    param([AllowNull()]$Value)
    $numeric = @([byte], [sbyte], [int16], [uint16], [int32], [uint32], [int64], [uint64], [single], [double], [decimal])
    if ($null -eq $Value -or $Value -is [bool]) { return $false }
    foreach ($type in $numeric) { if ($Value -is $type) { return (-not ([double]::IsNaN([double]$Value) -or [double]::IsInfinity([double]$Value))) } }
    return $false
}

function Get-LthnDiffBattery {
    param([Parameter(Mandatory = $true)]$Before, [Parameter(Mandatory = $true)]$After)
    $beforeValue = Get-LthnField -Object $Before -Name "battery_wear_pct"
    $afterValue = Get-LthnField -Object $After -Name "battery_wear_pct"
    $beforeValid = Test-LthnDiffFiniteNumber -Value $beforeValue
    $afterValid = Test-LthnDiffFiniteNumber -Value $afterValue
    if ($beforeValid -and $afterValid) {
        $delta = [math]::Round(([double]$afterValue - [double]$beforeValue), 2)
        return [pscustomobject][ordered]@{
            Status = "compared"; BeforePct = [double]$beforeValue; AfterPct = [double]$afterValue;
            DeltaPct = $delta; Message = "Độ chai pin đã so sánh được."
        }
    }
    $why = @()
    if (-not $beforeValid) { $why += "Before không có số liệu hợp lệ" }
    if (-not $afterValid) { $why += "After không có số liệu hợp lệ" }
    return [pscustomobject][ordered]@{
        Status = "unavailable"; BeforePct = $(if ($beforeValid) { [double]$beforeValue } else { $null }); AfterPct = $(if ($afterValid) { [double]$afterValue } else { $null });
        DeltaPct = $null; Message = "Độ chai pin chưa so sánh được: " + ($why -join "; ") + ". Không gán giá trị 0% hay xu hướng."
    }
}

function Format-LthnDiffEntry {
    param([Parameter(Mandatory = $true)]$App)
    $parts = @($App.name); if ($App.version -ne "") { $parts += "v$($App.version)" }; if ($App.source -ne "") { $parts += "[$($App.source)]" }
    return ($parts -join " ")
}


function Get-LthnGpuChangeList {
    param([hashtable]$OldMap, [hashtable]$NewMap)
    $result = New-Object System.Collections.Generic.List[object]
    $fields = @("name", "driver_version", "status")
    foreach ($key in @($OldMap.Keys | Sort-Object)) {
        if ($key.StartsWith("True|")) { continue }
        $oldList = @($OldMap[$key] | Sort-Object -Property $fields); $newList = @($NewMap[$key] | Sort-Object -Property $fields)
        if ($newList.Count -eq 0) {
            $removedNames = @($oldList | ForEach-Object { $_.name } | Select-Object -Unique)
            $result.Add([pscustomobject][ordered]@{ action = "removed"; name = ($removedNames -join ", "); changes = @() })
            continue
        }
        $statuses = @{ old = @{}; new = @{} }
        foreach ($side in @("old", "new")) {
            $entries = if ($side -eq "old") { $oldList } else { $newList }
            $primary = $entries[0]
            $allSame = $true
            foreach ($entry in $entries) { if ($entry.name -cne $primary.name -or $entry.driver_version -cne $primary.driver_version -or $entry.status -match "^\d+x ") { $allSame = $false; break } }
            if (-not $allSame) { continue }
            $counts = @{}
            foreach ($entry in $entries) { $counts[$entry.status] = 1 + [int]$counts[$entry.status] }
            $chunks = @(); foreach ($statusItem in @($counts.Keys | Sort-Object)) { $chunks += ("{0}x {1}" -f $counts[$statusItem], $statusItem) }
            $statuses[$side] = @{ key = $primary.name + [char]0 + $primary.driver_version; text = ($chunks -join ", ") }
        }
        if ($statuses.old.Count -gt 0 -and $statuses.new.Count -gt 0 -and $statuses.old.key -ceq $statuses.new.key) {
            if ($statuses.old.text -cne $statuses.new.text) {
                $result.Add([pscustomobject][ordered]@{ action = "changed"; name = $oldList[0].name; changes = @([pscustomobject][ordered]@{ field = "status"; before = $statuses.old.text; after = $statuses.new.text }) })
            }
            continue
        }
        $newSeen = @{}
        foreach ($old in $oldList) {
            $found = $false
            foreach ($new in $newList) {
                $newKey = $new.name + [char]0 + $new.driver_version + [char]0 + $new.status
                $oldName = $old.name + [char]0 + $old.driver_version + [char]0 + $old.status
                if ($oldName -ceq $newKey) { $found = $true; $newSeen[$newKey] = 1 + [int]$newSeen[$newKey]; break }
                if ($old.driver_version -ceq $new.driver_version -and $old.status -ceq $new.status -and -not $newSeen.ContainsKey($newKey)) { $found = $true; $newSeen[$newKey] = 1 + [int]$newSeen[$newKey]; break }
            }
            if ($found -or $old.status -match "^\d+x ") { continue }
            $changeList = New-Object System.Collections.Generic.List[object]
            foreach ($field in $fields) { if ($old.$field -cne $newList[0].$field) { $changeList.Add([pscustomobject][ordered]@{ field = $field; before = $old.$field; after = $newList[0].$field }) } }
            if ($changeList.Count -gt 0) { $result.Add([pscustomobject][ordered]@{ action = "changed"; name = $old.name; changes = @($changeList.ToArray()) }) }
        }
        foreach ($new in $newList) {
            $newKey = $new.name + [char]0 + $new.driver_version + [char]0 + $new.status
            if ($newSeen.ContainsKey($newKey)) { continue }
            if ($new.status -match "^\d+x ") { continue }
            $changeList = New-Object System.Collections.Generic.List[object]
            foreach ($field in $fields) { if ($oldList[0].$field -cne $new.$field) { $changeList.Add([pscustomobject][ordered]@{ field = $field; before = $oldList[0].$field; after = $new.$field }) } }
            if ($changeList.Count -gt 0) { $result.Add([pscustomobject][ordered]@{ action = "changed"; name = $new.name; changes = @($changeList.ToArray()) }) }
        }
    }
    return $result
}


function New-LthnDiffWarningList {
    param([Parameter(Mandatory = $true)]$BeforeSource, [Parameter(Mandatory = $true)]$AfterSource)
    $warningSets = @{}
    $warnings = New-Object System.Collections.Generic.List[object]
    $addWarning = {
        param([string]$Key, [string]$Message, [string]$Phase)
        if ([string]::IsNullOrWhiteSpace($Key)) { return }
        if (-not $warningSets.ContainsKey($Key)) {
            $warningSets[$Key] = [pscustomobject]@{ key = $Key; message = $Message; before = $false; after = $false }
            $warnings.Add($warningSets[$Key])
        }
        if ($Phase -eq "before") { $warningSets[$Key].before = $true }
        if ($Phase -eq "after") { $warningSets[$Key].after = $true }
    }
    foreach ($source in @($BeforeSource, $AfterSource)) {
        $phase = $source.Report.stage
        $disks = @(ConvertTo-LthnDiffArray -Value (Get-LthnField -Object $source.Report.device -Name "disks") -Field "$phase.device.disks")
        $mountSeen = @{}
        for ($i = 0; $i -lt $disks.Count; $i++) {
            $diskName = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disks[$i] -Name "model"))
            $serial = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disks[$i] -Name "serial"))
            if ($serial -ne "") { $id = $diskName + "|" + $serial.ToLowerInvariant() } else {
                $seen = $diskName.ToLowerInvariant(); $mountSeen[$seen] = 1 + [int]$mountSeen[$seen]
                $id = $diskName + "|(không serial)#" + $mountSeen[$seen]
            }
            $smart = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disks[$i] -Name "smart_status"))
            if ($smart -eq "") { & $addWarning ("smart_unknown|" + $id) "Chưa đọc được tín hiệu SMART cho ổ $diskName (smart_status rỗng; không kết luận ổ khỏe)." $phase }
            if ($smart -eq "failure_predicted") { & $addWarning ("smart_failure|" + $id) "Có tín hiệu SMART dự đoán lỗi cho ổ $diskName." $phase }
            $health = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $disks[$i] -Name "health_status"))
            if ($health -eq "" -or $health -eq "Warning" -or $health -eq "Unhealthy") {
                if ($health -eq "") { $health = "chưa đọc được" }
                & $addWarning ("health|" + $id) "Tình trạng ổ $diskName cần kiểm tra: health_status=$health." $phase
            }
        }
        foreach ($gpu in (ConvertTo-LthnDiffArray -Value (Get-LthnField -Object $source.Report.device -Name "gpus") -Field "$phase.device.gpus")) {
            if (-not (Test-LthnIsVirtualGpu -Gpu $gpu)) { continue }
            $status = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "status"))
            if ($status -eq "OK") { continue }
            $name = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "name"))
            $pnp = [string](ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $gpu -Name "pnp_device_id"))
            if ($status -eq "") { $status = "chưa đọc được" }
            & $addWarning ("virtual_error|" + $name + "|" + $pnp) "Adapter ảo $name báo trạng thái $status (không tính là GPU vật lý)." $phase
        }
        $notes = [string](Get-LthnField -Object $source.Report -Name "notes")
        if ([string]::IsNullOrWhiteSpace($notes)) { continue }
        foreach ($line in ([regex]::Split($notes, "\r\n|\n|\r"))) {
            $line = $line.Trim()
            if ($line -eq "") { continue }
            if ($line -match "(?i)chưa truyền -BatteryReportPath") {
                & $addWarning "battery_query" "Chưa truyền đường dẫn XML pin; collector đã bỏ qua việc đo pin." $phase
            } elseif ($line -match "(?i)powercfg|batteryreport|báo cáo pin|0x0*422\b") {
                if ($line -match "(?i)0x0*422\b") {
                    $why = "Không tạo được báo cáo pin (mã 0x422): dịch vụ quản lý nguồn/pin đang bị tắt hoặc không khả dụng."
                    & $addWarning "battery_0x422" $why $phase
                } else { & $addWarning ("battery_other|" + $line) "Collector ghi nhận: $line" $phase }
            } elseif ($line -match "^\[Collector\] Dữ liệu chưa đầy đủ: (.+)$") {
                $warningsFound = @($matches[1] -split ";\s*" | Where-Object { $_ -and $_ -notmatch "(?i)powercfg|batteryreport|báo cáo pin|^battery_wear_pct|^installed_apps rỗng|^Win32_VideoController không|^Win32_DiskDrive không" })
                foreach ($part in $warningsFound) {
                    if ($part -match "(?i)Không có dữ liệu MSStorageDriver_FailurePredictStatus|bản ghi dự đoán lỗi SMART") { & $addWarning "smart_query" "Collector ghi nhận: $part" $phase }
                    else { & $addWarning ("collector|" + $part) "Collector ghi nhận: $part" $phase }
                }
            }
        }
    }
    $priority = { param($Item) if ($Item.key -like "battery*") { return 0 }; return 1 }
    return @($warnings | Sort-Object -Property @{ Expression = $priority }, key)
}

function Compare-DeviceReports {
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [AllowNull()][AllowEmptyString()][Parameter(Mandatory = $true)][string]$BeforePath,
        [AllowNull()][AllowEmptyString()][Parameter(Mandatory = $true)][string]$AfterPath,
        [AllowNull()][AllowEmptyString()][string]$ExportPath = ""
    )
    $stage = "Đọc báo cáo"
    try {
        if ([string]::IsNullOrWhiteSpace($BeforePath)) { throw "Thiếu -BeforePath." }
        if ([string]::IsNullOrWhiteSpace($AfterPath)) { throw "Thiếu -AfterPath." }
        $beforeSource = Read-LthnReport -Path $BeforePath -Label "Before" -ExpectedStage "before"
        $afterSource = Read-LthnReport -Path $AfterPath -Label "After" -ExpectedStage "after"
        $stage = "So sánh báo cáo"
        $beforeReport = $beforeSource.Report; $afterReport = $afterSource.Report
        $beforeDevice = $beforeReport.device; $afterDevice = $afterReport.device
        $hardware = New-Object System.Collections.Generic.List[object]
        foreach ($field in @("cpu", "ram_gb", "bios_version", "serial", "os")) {
            if ($field -eq 'ram_gb') {
                $oldRaw = Get-LthnField -Object $beforeDevice -Name $field
                $newRaw = Get-LthnField -Object $afterDevice -Name $field
                if (Test-LthnDiffFiniteNumber -Value $oldRaw -and (Test-LthnDiffFiniteNumber -Value $newRaw)) { $old = [double]$oldRaw; $new = [double]$newRaw }
                else { $old = Get-LthnDiffValueText -Object $beforeDevice -Name $field; $new = Get-LthnDiffValueText -Object $afterDevice -Name $field }
            } else {
                $old = ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $beforeDevice -Name $field)
                $new = ConvertTo-LthnDiffValue -Value (Get-LthnField -Object $afterDevice -Name $field)
            }
            if ($old -cne $new) { $hardware.Add([pscustomobject][ordered]@{ field = $field; before = $old; after = $new }) }
        }
        $oldGpus = Get-LthnDiffGpus -Gpus (Get-LthnField -Object $beforeDevice -Name "gpus") -Label "Before"
        $newGpus = Get-LthnDiffGpus -Gpus (Get-LthnField -Object $afterDevice -Name "gpus") -Label "After"
        $gpuChanges = Get-LthnGpuChangeList -OldMap $oldGpus -NewMap $newGpus
        $oldDisks = Get-LthnDiffDisks -Disks (Get-LthnField -Object $beforeDevice -Name "disks") -Label "Before"
        $newDisks = Get-LthnDiffDisks -Disks (Get-LthnField -Object $afterDevice -Name "disks") -Label "After"
        $diskChanged = New-Object System.Collections.Generic.List[object]
        foreach ($key in @($oldDisks.Keys | Sort-Object)) {
            if (-not $newDisks.ContainsKey($key)) { continue }
            $old = $oldDisks[$key]; $new = $newDisks[$key]
            $changes = New-Object System.Collections.Generic.List[object]
            foreach ($field in @("model", "size_gb", "bus_type", "firmware_version", "health_status", "smart_status")) {
                if ($old.$field -cne $new.$field) { $changes.Add([pscustomobject][ordered]@{ field = $field; before = $old.$field; after = $new.$field }) }
            }
            if ($changes.Count -gt 0) { $diskChanged.Add([pscustomobject][ordered]@{ before = $old; after = $new; changes = @($changes.ToArray()) }) }
        }
        $appBefore = Get-LthnDiffApps -Apps $beforeSource.Apps -Label "Before"
        $appAfter = Get-LthnDiffApps -Apps $afterSource.Apps -Label "After"
        $stage = "Tổng hợp cảnh báo"
        $combinedWarnings = New-LthnDiffWarningList -BeforeSource $beforeSource -AfterSource $afterSource
        $jobBefore = [string](ConvertTo-LthnDiffValue -Value $beforeReport.job_code)
        $jobAfter = [string](ConvertTo-LthnDiffValue -Value $afterReport.job_code)
        $jobLabel = $jobBefore
        if ($jobBefore -cne $jobAfter) { $jobLabel = "$jobBefore -> $jobAfter" }
        $gpuBefore = [System.Collections.Generic.List[object]]::new()
        $gpuAfter = [System.Collections.Generic.List[object]]::new()
        $gpuAdded = [System.Collections.Generic.List[object]]::new()
        foreach ($itemKey in @($oldGpus.Keys | Sort-Object)) {
            if (-not $itemKey.StartsWith("True|")) { foreach ($item in $oldGpus[$itemKey]) { $gpuBefore.Add($item) } }
        }
        foreach ($itemKey in @($newGpus.Keys | Sort-Object)) {
            if ($itemKey.StartsWith("True|")) { continue }
            foreach ($item in $newGpus[$itemKey]) {
                $gpuAfter.Add($item)
                if (-not $oldGpus.ContainsKey($itemKey)) { $gpuAdded.Add($item) }
            }
        }
        $appNew = New-Object System.Collections.Generic.List[object]; $appRemoved = New-Object System.Collections.Generic.List[object]
        foreach ($appKey in @($appAfter.Keys)) { if (-not $appBefore.ContainsKey($appKey)) { $appNew.Add($appAfter[$appKey]) } }
        foreach ($appKey in @($appBefore.Keys)) { if (-not $appAfter.ContainsKey($appKey)) { $appRemoved.Add($appBefore[$appKey]) } }
        $diff = [pscustomobject][ordered]@{
            BeforePath = $beforeSource.Path
            AfterPath = $afterSource.Path
            JobCode = $jobLabel
            BeforeTimestamp = $beforeSource.Timestamp
            AfterTimestamp = $afterSource.Timestamp
            Hardware = @($hardware.ToArray())
            Gpus = [pscustomobject][ordered]@{
                before = @($gpuBefore.ToArray() | Sort-Object name, status, driver_version)
                after = @($gpuAfter.ToArray() | Sort-Object name, status, driver_version)
                removed = @($gpuChanges | Where-Object { $_.action -eq "removed" } | Sort-Object name)
                added = @($gpuAdded.ToArray() | Sort-Object name, status, driver_version)
                changes = @($gpuChanges | Where-Object { $_.action -eq "changed" } | Sort-Object name)
                virtual_changes_ignored = $true
            }
            Statuses = [pscustomobject][ordered]@{
                health_status = "Tình trạng do Windows/Storage báo."
                smart_status = "Tín hiệu dự đoán lỗi; rỗng = chưa đọc được, không phải ổ khỏe."
                installed_apps = "So theo tên, version, nhà phát hành, nguồn; khác version xuất hiện ở mới cài/đã gỡ."
            }
            Disks = [pscustomobject][ordered]@{
                before = @($oldDisks.Values | Sort-Object model, serial)
                after = @($newDisks.Values | Sort-Object model, serial)
                added = @($newDisks.Values | Where-Object { -not $oldDisks.ContainsKey($_.key) } | Sort-Object model, serial)
                removed = @($oldDisks.Values | Where-Object { -not $newDisks.ContainsKey($_.key) } | Sort-Object model, serial)
                matched = @($oldDisks.Keys | Where-Object { $newDisks.ContainsKey($_) } | Sort-Object)
                changes = @($diskChanged.ToArray() | Sort-Object { $_.before.model }, { $_.before.serial })
            }
            Battery = (Get-LthnDiffBattery -Before $beforeDevice -After $afterDevice)
            Apps = [pscustomobject][ordered]@{
                new = @($appNew.ToArray() | Sort-Object name, version, publisher, source)
                removed = @($appRemoved.ToArray() | Sort-Object name, version, publisher, source)
            }
            Warnings = $combinedWarnings
        }
        $stage = "Ghi kết quả"
        if (-not [string]::IsNullOrWhiteSpace($ExportPath)) {
            $extension = [IO.Path]::GetExtension($ExportPath).ToLowerInvariant()
            if ($extension -ne ".txt" -and $extension -ne ".json") { throw "-ExportPath phải có đuôi .txt hoặc .json." }
            $destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ExportPath)
            if ([IO.Directory]::Exists($destination)) { throw "-ExportPath đang là thư mục: $destination" }
            $destinationFull = [IO.Path]::GetFullPath($destination)
            foreach ($inputPath in @($beforeSource.Path, $afterSource.Path)) {
                if ([string]::Equals($destinationFull, $inputPath, [StringComparison]::OrdinalIgnoreCase)) { throw "Không cho phép -ExportPath ghi đè báo cáo đầu vào: $destination" }
            }
            $parent = [IO.Path]::GetDirectoryName($destinationFull)
            if (-not [string]::IsNullOrWhiteSpace($parent)) { $null = [IO.Directory]::CreateDirectory($parent) }
            if ($extension -eq ".txt") { $content = (Format-LthnDiffText -Diff $diff) + [Environment]::NewLine }
            else { $content = ($diff | ConvertTo-Json -Depth 16) + [Environment]::NewLine }
            [IO.File]::WriteAllText($destinationFull, $content, $script:LthnDiffUtf8NoBom)
            return [pscustomobject][ordered]@{ ExportPath = $destinationFull; Format = $extension.Substring(1) }
        }
        [Console]::Out.WriteLine((Format-LthnDiffText -Diff $diff))
        return $diff
    } catch {
        Write-Warning ("Compare-DeviceReports thất bại khi [$stage]: " + $_.Exception.Message)
        throw
    }
}

function Format-LthnDiffText {
    param([Parameter(Mandatory = $true)]$Diff)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("SO SÁNH TRƯỚC / SAU - LAPTOPHN IT SUPPORT TOOLKIT")
    $lines.Add("Mã job: $($Diff.JobCode)")
    $lines.Add("Before: $($Diff.BeforeTimestamp)")
    $lines.Add("After:  $($Diff.AfterTimestamp)")
    $lines.Add("")
    if ($Diff.JobCode -eq "") { $lines.Add("[CẢNH BÁO] Hai báo cáo có mã job khác nhau; vẫn so sánh theo nội dung.") }
    if ($Diff.Hardware.Count -eq 0) { $lines.Add("PHẦN CỨNG VÀ HỆ ĐIỀU HÀNH: không có thay đổi ở các trường được so sánh.") }
    else {
        $lines.Add("PHẦN CỨNG VÀ HỆ ĐIỀU HÀNH: có thay đổi")
        foreach ($change in $Diff.Hardware) { $lines.Add("  - $($change.field): Before [$($change.before)] -> After [$($change.after)]") }
    }
    $lines.Add("")
    if ($Diff.Gpus.changes.Count -eq 0 -and $Diff.Gpus.removed.Count -eq 0 -and $Diff.Gpus.added.Count -eq 0) { $lines.Add("GPU VẬT LÝ: không có thay đổi ở các adapter được so sánh.") }
    else {
        $lines.Add("GPU VẬT LÝ:")
        foreach ($item in $Diff.Gpus.removed) { $lines.Add("  - Bớt: $($item.name)") }
        foreach ($item in $Diff.Gpus.added) { $lines.Add("  + Thêm: $($item.name)") }
        foreach ($item in $Diff.Gpus.changes) {
            $lines.Add("  * $($item.name)")
            foreach ($change in $item.changes) { $lines.Add("    $($change.field): Before [$($change.before)] -> After [$($change.after)]") }
        }
    }
    $lines.Add("")
    $lines.Add("Ổ ĐĨA:")
    foreach ($item in $Diff.Disks.removed) { $lines.Add("  - Bớt: $(Get-LthnDiffDiskLabel -Disk $item)") }
    foreach ($item in $Diff.Disks.added) { $lines.Add("  + Thêm: $(Get-LthnDiffDiskLabel -Disk $item)") }
    foreach ($item in $Diff.Disks.changes) {
        $lines.Add("  * $(Get-LthnDiffDiskLabel -Disk $item.before)")
        foreach ($change in $item.changes) { $lines.Add("    $($change.field): Before [$($change.before)] -> After [$($change.after)]") }
    }
    if ($Diff.Disks.removed.Count -eq 0 -and $Diff.Disks.added.Count -eq 0 -and $Diff.Disks.changes.Count -eq 0) { $lines.Add("  Không có thay đổi ở SMART/Health hay thông tin khác của ổ.") }
    $lines.Add("")
    if ($Diff.Battery.Status -eq "compared") {
        $trend = "không thay đổi độ chai"
        if ($Diff.Battery.DeltaPct -gt 0) { $trend = "độ chai tăng" } elseif ($Diff.Battery.DeltaPct -lt 0) { $trend = "độ chai giảm" }
        $lines.Add(("PIN: Before {0}% -> After {1}% (chênh {2:+0.##;-0.##;0} điểm phần trăm: {3})." -f $Diff.Battery.BeforePct, $Diff.Battery.AfterPct, $Diff.Battery.DeltaPct, $trend))
    } else { $lines.Add("PIN: $($Diff.Battery.Message)") }
    $lines.Add("")
    $lines.Add("ỨNG DỤNG MỚI CÀI ($($Diff.Apps.new.Count)):")
    foreach ($app in $Diff.Apps.new) { $lines.Add("  + $(Format-LthnDiffEntry -App $app)") }
    $lines.Add("ỨNG DỤNG ĐÃ GỠ ($($Diff.Apps.removed.Count)):")
    foreach ($app in $Diff.Apps.removed) { $lines.Add("  - $(Format-LthnDiffEntry -App $app)") }
    $lines.Add("")
    $lines.Add("CẢNH BÁO ĐÁNG CHÚ Ý:")
    foreach ($warning in $Diff.Warnings) {
        $at = @(); if ($warning.before) { $at += "Before" }; if ($warning.after) { $at += "After" }
        $mark = "Lưu ý"; if ($warning.before -or $warning.after) { $mark = "!! [" + ($at -join "+") + "]" }
        $lines.Add("  $mark $($warning.message)")
    }
    return ($lines -join [Environment]::NewLine)
}



