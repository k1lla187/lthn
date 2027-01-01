#requires -Version 5.1
<#
.SYNOPSIS
    Collector chỉ đọc cho LAPTOPHN IT Support Toolkit: thu thập phần cứng, pin, ứng dụng đã cài.
.DESCRIPTION
    Dot-source từ toolkit.ps1 (cùng scope) hoặc gọi trực tiếp:

        . (Join-Path $PSScriptRoot "modules\collector.ps1")
        Export-DeviceReport -JobCode "LTHN-2026-0001" -Stage before -PortableRoot $PSScriptRoot

    Get-DeviceReport -JobCode <mã> -Stage before|after [-Notes <text>] [-BatteryReportPath <xml>] [-TimeoutSeconds 30]
        Trả về một đối tượng đúng schema. Không tự ghi report JSON; không ghi đè tệp pin đã có.
        -BatteryReportPath là nơi lưu XML gốc của powercfg /batteryreport (Export tự tạo đường dẫn).
        Nếu bỏ qua -BatteryReportPath thì battery_wear_pct là null và notes ghi rõ lý do.

    Export-DeviceReport -JobCode <mã> -Stage before|after [-PortableRoot <thư mục gốc>] [-Notes <text>]
                        [-Force] [-TimeoutSeconds 30]
        Tạo output/<JobCode>/, logs/ và ghi report_<stage>.json UTF-8 KHÔNG BOM.
        -PortableRoot mặc định là thư mục cha của modules/. -Force là yêu cầu rõ ràng để ghi đè JSON.
        Báo cáo cũ không bị ghi đè nếu thiếu -Force. XML pin và log luôn dùng tên mới, không ghi đè.
        Trả về ReportPath, LogPath, BatteryReportPath (null nếu không tạo được báo cáo pin).

    timezone của timestamp lấy từ hệ điều hành; timestamp dùng ISO-8601 có độ lệch múi giờ.
    JobCode chỉ chấp nhận chữ/số ASCII, dấu chấm, gạch dưới, gạch nối; bắt đầu bằng chữ/số,
    tối đa 128 ký tự, không chứa hai dấu chấm liên tiếp hay tên thiết bị dành riêng của Windows.

    Cấu trúc các object (các giá trị không đọc được là chuỗi rỗng hoặc null):
      device.gpus[]: name, driver_version, pnp_device_id, status, is_virtual (từ Win32_VideoController).
          is_virtual chỉ là phân loại theo tên hiển thị để lọc adapter ảo; tên không khớp danh sách thì false,
          không đủ để khẳng định đó là GPU vật lý.
      device.disks[]: index (số|null), model, serial, size_gb (số|null), interface_type, media_type
          (HDD|SSD|SCM|""), bus_type (NVMe|SATA|USB|...|""), firmware_version, health_status
          (Healthy|Warning|Unhealthy|""), smart_status (failure_predicted|no_failure_predicted|"").
          model/serial/size lấy từ Win32_DiskDrive; media_type/bus_type/firmware/health được bổ sung
          từ MSFT_PhysicalDisk (Storage WMI) khi ghép được đúng ổ. smart_status lấy từ
          MSStorageDriver_FailurePredictStatus (root/wmi) và chỉ là tín hiệu dự đoán, KHÔNG phải
          kết luận ổ khỏe hay hỏng. Chuỗi rỗng nghĩa là chưa đọc được tín hiệu, không phải trạng thái tốt.
      installed_apps[]: name, version, publisher, source. Registry lấy từ khóa Uninstall của HKLM/HKCU
          (gồm cả vị trí WOW6432Node); source là đường dẫn registry tương ứng. MSIX đọc bằng
          Get-AppxPackage cho người dùng hiện tại, source = "MSIX", name là tên gói (Package Name).
          Loại trùng theo bộ ba name/version/publisher (không phân biệt hoa thường/space hai đầu).
      device.battery_wear_pct: phần trăm chai, null nếu không có đủ DesignCapacity > 0 và
          FullChargeCapacity > 0. Nếu nhiều pin, tính (1 - tổng Full/tổng Design)*100 trên các pin
          hợp lệ; giá trị âm (Full vượt Design) được chặn ở 0 và có ghi chú. Nguồn: powercfg XML.

    GHI CHÚ: collector chỉ đọc. API bị thiếu quyền, không hỗ trợ hoặc lỗi sẽ được ghi trong notes
    (các dòng [Collector]) và log, không tự bịa hoặc mặc định là khỏe mạnh. Một lỗi nhóm này không
    chặn các nhóm khác. Log chỉ ghi khi chạy qua Export-DeviceReport.
#>

$script:LthnModuleRoot = $PSScriptRoot
$script:LthnLogPath = $null
$script:LthnCollectState = $null
$script:LthnUtf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-LthnLog {
    param([string]$Level = "INFO", [AllowNull()][AllowEmptyString()][string]$Message = "")
    $stamp = [DateTimeOffset]::Now.ToString("yyyy-MM-ddTHH:mm:ss.fffzzz", [Globalization.CultureInfo]::InvariantCulture)
    $line = "[$stamp] [$Level] $Message"
    if (-not [string]::IsNullOrWhiteSpace($script:LthnLogPath)) {
        try { [IO.File]::AppendAllText($script:LthnLogPath, $line + [Environment]::NewLine, $script:LthnUtf8NoBom) }
        catch { Write-Verbose ("Không ghi được log: " + $_.Exception.Message) }
    }
    Write-Verbose $line
}

function Add-LthnWarning {
    param([string]$Message)
    if ([string]::IsNullOrWhiteSpace($Message)) { return }
    $state = $script:LthnCollectState
    if ($null -ne $state) { if (-not $state.Warnings.Contains($Message)) { $state.Warnings.Add($Message) } }
    Write-LthnLog -Level "WARN" -Message $Message
}

function Add-LthnInfoNote {
    param([string]$Message)
    if ([string]::IsNullOrWhiteSpace($Message)) { return }
    $state = $script:LthnCollectState
    if ($null -ne $state -and -not $state.Info.Contains($Message)) { $state.Info.Add($Message) }
}

function ConvertTo-LthnText {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return "" }
    if ($Value -is [array]) {
        $parts = @($Value | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne "" })
        return ($parts -join "; ").Trim()
    }
    return ([string]$Value).Trim()
}

function Resolve-LthnJobCode {
    param([AllowNull()][AllowEmptyString()][string]$JobCode)
    if ([string]::IsNullOrWhiteSpace($JobCode)) { throw "Thiếu -JobCode. Ví dụ: LTHN-2026-0001." }
    $value = $JobCode.Trim()
    if ($value.Length -gt 128 -or $value -notmatch "^[A-Za-z0-9][A-Za-z0-9._-]*$") {
        throw "JobCode không hợp lệ: chỉ dùng chữ/số ASCII, dấu chấm, gạch dưới, gạch nối; bắt đầu bằng chữ/số, tối đa 128 ký tự. Không dùng khoảng trắng, dấu hai chấm, dấu gạch chéo."
    }
    if ($value.Contains("..") -or $value.EndsWith(".")) { throw "JobCode không hợp lệ: không được chứa hai dấu chấm liên tiếp hoặc kết thúc bằng dấu chấm." }
    $baseName = ($value -split "\.", 2)[0]
    if ([regex]::IsMatch($baseName, "^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$")) { throw "JobCode không hợp lệ: trùng tên thiết bị dành riêng của Windows ($baseName)." }
    return $value
}

function Resolve-LthnStage {
    param([AllowNull()][AllowEmptyString()][string]$Stage)
    if ([string]::IsNullOrWhiteSpace($Stage)) { throw "Thiếu -Stage. Chỉ chấp nhận before hoặc after." }
    $value = $Stage.Trim().ToLowerInvariant()
    if ($value -ne "before" -and $value -ne "after") { throw "Stage không hợp lệ: $Stage. Chỉ chấp nhận before hoặc after." }
    return $value
}

function Resolve-LthnPortableRoot {
    param([AllowNull()][AllowEmptyString()][string]$PortableRoot)
    if ([string]::IsNullOrWhiteSpace($PortableRoot)) { $candidate = Split-Path -Parent $script:LthnModuleRoot } else { $candidate = $PortableRoot }
    try { $resolved = Resolve-Path -LiteralPath $candidate -ErrorAction Stop }
    catch { throw "Không tìm thấy -PortableRoot: $candidate. Hãy truyền thư mục gốc dự án đã tồn tại." }
    if ($resolved.Provider.Name -ne "FileSystem") { throw "-PortableRoot phải là thư mục trên hệ thống tệp: $candidate" }
    $rootPath = [IO.Path]::GetFullPath($resolved.ProviderPath)
    if (-not [IO.Directory]::Exists($rootPath)) { throw "-PortableRoot không phải thư mục: $rootPath" }
    return $rootPath
}

function Get-LthnUniqueFilePath {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not [IO.File]::Exists($Path) -and -not [IO.Directory]::Exists($Path)) { return $Path }
    $dir = [IO.Path]::GetDirectoryName($Path)
    $base = [IO.Path]::GetFileNameWithoutExtension($Path)
    $ext = [IO.Path]::GetExtension($Path)
    for ($i = 1; $i -lt 10000; $i++) {
        $candidate = Join-Path $dir ("{0}_{1}{2}" -f $base, $i, $ext)
        if (-not [IO.File]::Exists($candidate) -and -not [IO.Directory]::Exists($candidate)) { return $candidate }
    }
    throw "Không tìm được tên tệp mới cho: $Path"
}

function New-LthnEmptyDevice {
    return [pscustomobject][ordered]@{
        manufacturer = ""; model = ""; serial = ""; bios_version = ""; os = ""; cpu = "";
        ram_gb = $null; gpus = @(); disks = @(); battery_wear_pct = $null
    }
}

function New-LthnEmptyReport {
    param([string]$JobCode, [string]$Stage, [string]$Timestamp, [AllowNull()][AllowEmptyString()][string]$Notes = "")
    return [pscustomobject][ordered]@{
        job_code = $JobCode; stage = $Stage; timestamp = $Timestamp;
        device = (New-LthnEmptyDevice); installed_apps = @(); notes = $Notes
    }
}

function Invoke-LthnCimQuery {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ClassName,
        [string]$Namespace = "root/cimv2",
        [AllowNull()][AllowEmptyString()][string]$Filter = "",
        [int]$TimeoutSeconds = 30
    )
    $cimError = ""
    $cimCommand = Get-Command -Name Get-CimInstance -ErrorAction SilentlyContinue
    if ($null -ne $cimCommand) {
        try {
            $cimParams = @{ Namespace = $Namespace; ClassName = $ClassName; ErrorAction = "Stop" }
            if (-not [string]::IsNullOrWhiteSpace($Filter)) { $cimParams.Filter = $Filter }
            if ($cimCommand.Parameters.ContainsKey("OperationTimeoutSec")) { $cimParams.OperationTimeoutSec = [uint32]$TimeoutSeconds }
            return @(Get-CimInstance @cimParams)
        } catch {
            $cimError = $_.Exception.Message
            Write-LthnLog -Level "WARN" -Message "Get-CimInstance $Namespace/$ClassName lỗi: $cimError"
        }
    } else { $cimError = "Get-CimInstance không khả dụng" }
    $wmiError = ""
    $wmiCommand = Get-Command -Name Get-WmiObject -ErrorAction SilentlyContinue
    if ($null -ne $wmiCommand) {
        try {
            $wmiParams = @{ Namespace = $Namespace; Class = $ClassName; ErrorAction = "Stop" }
            if (-not [string]::IsNullOrWhiteSpace($Filter)) { $wmiParams.Filter = $Filter }
            $rows = @(Get-WmiObject @wmiParams)
            Write-LthnLog -Level "WARN" -Message "Đã fallback Get-WmiObject cho $Namespace/$ClassName."
            return $rows
        } catch { $wmiError = $_.Exception.Message }
    }
    $detail = "CIM: $cimError"
    if ($wmiError -ne "") { $detail += "; WMI: $wmiError" }
    throw "Không truy vấn được $Namespace/$ClassName ($detail)."
}

function Invoke-LthnProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [AllowEmptyString()][string]$Arguments = "",
        [int]$TimeoutSeconds = 30
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    $started = $false
    $timedOut = $false
    $exitCode = $null
    $stdout = ""
    $stderr = ""
    try {
        $started = $process.Start()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            try { $process.Kill() } catch { }
            $null = $process.WaitForExit(3000)
        } else { $exitCode = $process.ExitCode }
        try { $stdout = $process.StandardOutput.ReadToEnd() } catch { }
        try { $stderr = $process.StandardError.ReadToEnd() } catch { }
    } catch {
        if ($started -and -not $process.HasExited) { try { $process.Kill() } catch { } }
        throw "Không chạy được tiến trình ${FilePath}: $($_.Exception.Message)"
    } finally { $process.Dispose() }
    return [pscustomobject]@{ ExitCode = $exitCode; TimedOut = $timedOut; StdOut = $stdout; StdErr = $stderr }
}

function Invoke-LthnPowercfgBatteryReport {
    param([Parameter(Mandatory = $true)][string]$OutputFile, [int]$TimeoutSeconds = 30)
    $exe = Join-Path $env:SystemRoot "System32\powercfg.exe"
    if (-not [IO.File]::Exists($exe)) {
        $cmd = Get-Command -Name powercfg.exe -ErrorAction SilentlyContinue
        if ($null -eq $cmd) { throw "Không tìm thấy powercfg.exe." }
        $exe = $cmd.Source
    }
    $arguments = "/batteryreport /xml /output `"$OutputFile`""
    return Invoke-LthnProcess -FilePath $exe -Arguments $arguments -TimeoutSeconds $TimeoutSeconds
}

function ConvertTo-LthnMilliwattHours {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $raw = $Text.Trim()
    if ($raw -notmatch "^(?i)(?<num>[0-9][0-9\s.,]*?)\s*(?:mWh)?$") { return $null }
    $token = ($matches["num"] -replace "\s", "")
    if ($token.Contains(".") -and $token.Contains(",")) {
        if ($token.LastIndexOf(".") -gt $token.LastIndexOf(",")) { $token = $token -replace ",", "" }
        else { $token = (($token -replace "\.", "") -replace ",", ".") }
    } elseif ($token.Contains(",") -or $token.Contains(".")) {
        $separator = ","
        if (-not $token.Contains(",")) { $separator = "." }
        $parts = $token.Split($separator)
        $grouped = $parts.Count -gt 1 -and $parts[0].Length -le 3
        for ($i = 1; $i -lt $parts.Count; $i++) { if ($parts[$i].Length -ne 3) { $grouped = $false } }
        if ($grouped) { $token = $token -replace [regex]::Escape($separator), "" }
        elseif ($separator -eq ",") { $token = $token -replace ",", "." }
    }
    $value = 0.0
    $styles = [Globalization.NumberStyles]::AllowDecimalPoint -bor [Globalization.NumberStyles]::AllowLeadingSign
    if ([double]::TryParse($token, $styles, [Globalization.CultureInfo]::InvariantCulture, [ref]$value)) { return $value }
    return $null
}

function Get-LthnBatteryWearFromReport {
    param([Parameter(Mandatory = $true)][string]$Path)
    $reader = $null
    try {
        $settings = New-Object System.Xml.XmlReaderSettings
        $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
        $settings.XmlResolver = $null
        $reader = [System.Xml.XmlReader]::Create($Path, $settings)
        $document = New-Object System.Xml.XmlDocument
        $document.XmlResolver = $null
        $document.Load($reader)
    } catch {
        throw "Không đọc được XML báo cáo pin: $($_.Exception.Message)"
    } finally { if ($null -ne $reader) { $reader.Dispose() } }
    $batteries = @($document.GetElementsByTagName("Battery"))
    $totalDesign = 0.0
    $totalFull = 0.0
    $valid = 0
    foreach ($battery in $batteries) {
        $designNode = $null
        $fullNode = $null
        foreach ($child in $battery.ChildNodes) {
            if ($child.LocalName -eq "DesignCapacity" -and $null -eq $designNode) { $designNode = $child }
            if ($child.LocalName -eq "FullChargeCapacity" -and $null -eq $fullNode) { $fullNode = $child }
        }
        if ($null -eq $designNode -or $null -eq $fullNode) { continue }
        $design = ConvertTo-LthnMilliwattHours -Text $designNode.InnerText
        $full = ConvertTo-LthnMilliwattHours -Text $fullNode.InnerText
        if ($null -ne $design -and $null -ne $full -and $design -gt 0 -and $full -gt 0) { $totalDesign += $design; $totalFull += $full; $valid++ }
    }
    $wear = $null
    $clamped = $false
    if ($valid -gt 0) {
        $rawWear = (1.0 - ($totalFull / $totalDesign)) * 100.0
        if ($rawWear -lt 0) { $rawWear = 0.0; $clamped = $true }
        $wear = [math]::Round($rawWear, 2)
    }
    return [pscustomobject]@{ WearPercent = $wear; BatteryCount = $batteries.Count; ValidBatteryCount = $valid; Clamped = $clamped }
}

function Get-LthnBatteryInfo {
    param([Parameter(Mandatory = $true)][string]$ReportPath, [int]$TimeoutSeconds = 30)
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportPath)
    $resolved = [IO.Path]::GetFullPath($resolved)
    $parent = [IO.Path]::GetDirectoryName($resolved)
    $rootPath = [IO.Path]::GetPathRoot($resolved)
    if ([string]::IsNullOrWhiteSpace($parent)) { $parent = $rootPath }
    if ([string]::IsNullOrWhiteSpace($parent) -or -not [IO.Directory]::Exists($parent)) { throw "Thư mục chứa báo cáo pin không tồn tại: $parent" }
    $temp = $resolved + "." + [Guid]::NewGuid().ToString("N") + ".tmp.xml"
    $moved = $false
    try {
        Write-LthnLog -Level "INFO" -Message "Chạy powercfg /batteryreport /xml (timeout ${TimeoutSeconds}s)."
        $process = Invoke-LthnPowercfgBatteryReport -OutputFile $temp -TimeoutSeconds $TimeoutSeconds
        if ($process.TimedOut) { throw "powercfg /batteryreport quá thời gian chờ ${TimeoutSeconds}s và đã bị dừng." }
        if ($process.ExitCode -ne 0) {
            $detail = (($process.StdErr + " " + $process.StdOut).Trim())
            if ($detail -match "(?i)(?:0x0*422\b|\b422\b)") {
                throw "Không tạo được báo cáo pin (mã 0x422): dịch vụ quản lý nguồn/pin đang bị tắt hoặc không khả dụng. battery_wear_pct = null."
            }
            if ($detail.Length -gt 400) { $detail = $detail.Substring(0, 400) }
            throw "powercfg /batteryreport thất bại (exit code $($process.ExitCode)): $detail"
        }
        if (-not [IO.File]::Exists($temp) -or (New-Object System.IO.FileInfo($temp)).Length -le 0) { throw "powercfg /batteryreport không tạo được tệp XML có dữ liệu." }
        $final = Get-LthnUniqueFilePath -Path $resolved
        [IO.File]::Move($temp, $final)
        $moved = $true
        Write-LthnLog -Level "INFO" -Message "Đã lưu báo cáo pin gốc: $final"
        try { $wear = Get-LthnBatteryWearFromReport -Path $final }
        catch { return [pscustomobject]@{ ReportSaved = $true; ReportPath = $final; WearPercent = $null; ValidBatteryCount = 0; Clamped = $false; Warning = "Đã lưu báo cáo pin gốc nhưng không đọc được XML: $($_.Exception.Message)" } }
        $warning = ""
        if ($wear.ValidBatteryCount -eq 0) { $warning = "Báo cáo pin gốc không có cặp DesignCapacity/FullChargeCapacity hợp lệ; battery_wear_pct = null." }
        elseif ($wear.Clamped) { $warning = "FullChargeCapacity vượt DesignCapacity; battery_wear_pct được chặn ở 0." }
        return [pscustomobject]@{ ReportSaved = $true; ReportPath = $final; WearPercent = $wear.WearPercent; ValidBatteryCount = $wear.ValidBatteryCount; Clamped = $wear.Clamped; Warning = $warning }
    } finally {
        if (-not $moved -and [IO.File]::Exists($temp)) { try { [IO.File]::Delete($temp) } catch { Write-LthnLog -Level "WARN" -Message "Không xóa được tệp pin tạm: $temp" } }
    }
}

function ConvertTo-LthnNormalizedToken {
    param([AllowNull()]$Value)
    $text = ConvertTo-LthnText -Value $Value
    if ($text -eq "") { return "" }
    return ($text -replace "[^A-Za-z0-9]", "").ToUpperInvariant()
}

function ConvertTo-LthnGb {
    param([AllowNull()]$Bytes)
    if ($null -eq $Bytes) { return $null }
    try { $number = [double]$Bytes } catch { return $null }
    if ($number -le 0) { return $null }
    return [math]::Round($number / 1GB, 2)
}

function ConvertTo-LthnMediaTypeName {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return "" }
    $number = 0
    if ([int]::TryParse(([string]$Value).Trim(), [ref]$number)) {
        switch ($number) { 3 { return "HDD" } 4 { return "SSD" } 5 { return "SCM" } default { return "" } }
    }
    $text = ([string]$Value).Trim().ToUpperInvariant()
    if ($text -eq "HDD" -or $text -eq "SSD" -or $text -eq "SCM") { return $text }
    return ""
}

function ConvertTo-LthnBusTypeName {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return "" }
    $number = 0
    if ([int]::TryParse(([string]$Value).Trim(), [ref]$number)) {
        switch ($number) {
            1 { return "SCSI" } 2 { return "ATAPI" } 3 { return "ATA" } 4 { return "IEEE 1394" }
            5 { return "SSA" } 6 { return "Fibre Channel" } 7 { return "USB" } 8 { return "RAID" }
            9 { return "iSCSI" } 10 { return "SAS" } 11 { return "SATA" } 12 { return "SD" }
            13 { return "MMC" } 14 { return "Virtual" } 15 { return "File Backed Virtual" }
            16 { return "Storage Spaces" } 17 { return "NVMe" } 18 { return "SCM" } 19 { return "UFS" }
            default { return "" }
        }
    }
    $text = ([string]$Value).Trim()
    if ($text -eq "" -or $text -eq "Unknown" -or $text -eq "Unspecified" -or $text -eq "0") { return "" }
    return $text
}

function ConvertTo-LthnHealthStatusName {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return "" }
    $number = 0
    if ([int]::TryParse(([string]$Value).Trim(), [ref]$number)) {
        switch ($number) { 0 { return "Healthy" } 1 { return "Warning" } 2 { return "Unhealthy" } default { return "" } }
    }
    $text = ([string]$Value).Trim()
    if ($text -eq "Healthy" -or $text -eq "Warning" -or $text -eq "Unhealthy") { return $text }
    return ""
}

function Get-LthnMatchingPhysicalDisk {
    param([Parameter(Mandatory = $true)]$Drive, [AllowNull()][object[]]$PhysicalDisks)
    if ($null -eq $PhysicalDisks -or $PhysicalDisks.Count -eq 0) { return $null }
    $serial = ConvertTo-LthnNormalizedToken -Value $Drive.SerialNumber
    if ($serial -ne "") {
        foreach ($disk in $PhysicalDisks) {
            if ((ConvertTo-LthnNormalizedToken -Value $disk.SerialNumber) -eq $serial) { return $disk }
        }
    }
    $driveIndex = ConvertTo-LthnText -Value $Drive.Index
    $driveSize = 0.0
    try { $driveSize = [double]$Drive.Size } catch { $driveSize = 0.0 }
    if ($driveIndex -ne "" -and $driveSize -gt 0) {
        foreach ($disk in $PhysicalDisks) {
            $diskIndex = ConvertTo-LthnText -Value $disk.DeviceId
            if ($diskIndex -ne $driveIndex) { continue }
            $diskSize = 0.0
            try { $diskSize = [double]$disk.Size } catch { $diskSize = 0.0 }
            if ($diskSize -gt 0 -and [math]::Abs($diskSize - $driveSize) -le 1048576) { return $disk }
        }
    }
    return $null
}

function Test-LthnSmartInstanceMatches {
    param([AllowNull()]$InstanceName, [AllowNull()]$PnpDeviceId)
    $pnp = ConvertTo-LthnNormalizedToken -Value $PnpDeviceId
    $instance = ConvertTo-LthnNormalizedToken -Value $InstanceName
    if ($pnp -eq "" -or $instance -eq "") { return $false }
    if (-not $instance.StartsWith($pnp, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    $rest = $instance.Substring($pnp.Length)
    return ($rest -eq "" -or $rest -match "^[0-9]+$")
}

function Get-LthnDisks {
    try { $drives = @(Invoke-LthnCimQuery -ClassName "Win32_DiskDrive" -TimeoutSeconds 30) }
    catch { Add-LthnWarning -Message "Không đọc được Win32_DiskDrive: $($_.Exception.Message)"; return @() }
    if ($drives.Count -eq 0) { Add-LthnWarning -Message "Win32_DiskDrive không trả về ổ đĩa nào; disks = []."; return @() }
    $physical = @()
    $physicalReadable = $true
    try { $physical = @(Invoke-LthnCimQuery -Namespace "root/Microsoft/Windows/Storage" -ClassName "MSFT_PhysicalDisk" -TimeoutSeconds 30) }
    catch { $physicalReadable = $false; Add-LthnWarning -Message "Không đọc được MediaType/BusType/HealthStatus qua MSFT_PhysicalDisk: $($_.Exception.Message)" }
    $smartEntries = @()
    $smartReadable = $true
    try { $smartEntries = @(Invoke-LthnCimQuery -Namespace "root/wmi" -ClassName "MSStorageDriver_FailurePredictStatus" -TimeoutSeconds 30) }
    catch { $smartReadable = $false; Add-LthnWarning -Message "Không đọc được tín hiệu dự đoán lỗi SMART qua MSStorageDriver_FailurePredictStatus: $($_.Exception.Message)" }
    $smartUsable = $false
    if ($smartReadable -and $smartEntries.Count -eq 0) { Add-LthnWarning -Message "Không có dữ liệu MSStorageDriver_FailurePredictStatus; smart_status để trống, không kết luận ổ khỏe mạnh." }
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($drive in $drives) {
        $pd = Get-LthnMatchingPhysicalDisk -Drive $drive -PhysicalDisks $physical
        if ($physicalReadable -and $physical.Count -gt 0 -and $null -eq $pd) { Write-LthnLog -Level "INFO" -Message "Không ghép được MSFT_PhysicalDisk cho Win32_DiskDrive index $((ConvertTo-LthnText -Value $drive.Index)); các trường bổ sung để trống." }
        $index = $null
        $parsedIndex = 0
        if ($null -ne $drive.Index -and [int]::TryParse(([string]$drive.Index), [ref]$parsedIndex)) { $index = $parsedIndex }
        $model = ConvertTo-LthnText -Value $drive.Caption
        if ($model -eq "") { $model = ConvertTo-LthnText -Value $drive.Model }
        $serial = ConvertTo-LthnText -Value $drive.SerialNumber
        $sizeValue = $drive.Size
        $firmware = ""; $mediaType = ""; $busType = ""; $health = ""
        if ($null -ne $pd) {
            if ($model -eq "") { $model = ConvertTo-LthnText -Value $pd.FriendlyName }
            if ($serial -eq "") { $serial = ConvertTo-LthnText -Value $pd.SerialNumber }
            if ($null -eq $sizeValue -or [string]::IsNullOrWhiteSpace([string]$sizeValue)) { $sizeValue = $pd.Size }
            $firmware = ConvertTo-LthnText -Value $pd.FirmwareVersion
            $mediaType = ConvertTo-LthnMediaTypeName -Value $pd.MediaType
            $busType = ConvertTo-LthnBusTypeName -Value $pd.BusType
            $health = ConvertTo-LthnHealthStatusName -Value $pd.HealthStatus
        }
        $smart = ""
        $pnp = ConvertTo-LthnText -Value $drive.PNPDeviceID
        foreach ($entry in $smartEntries) {
            if (-not (Test-LthnSmartInstanceMatches -InstanceName $entry.InstanceName -PnpDeviceId $pnp)) { continue }
            $active = $entry.Active
            $predict = $entry.PredictFailure
            if ($null -eq $predict -or $active -eq $false) { break }
            $predictText = ([string]$predict).ToLowerInvariant()
            if ($predictText -eq "true" -or $predictText -eq "1") { $smart = "failure_predicted"; $smartUsable = $true }
            elseif ($predictText -eq "false" -or $predictText -eq "0") { $smart = "no_failure_predicted"; $smartUsable = $true }
            break
        }
        $result.Add([pscustomobject][ordered]@{
            index = $index; model = $model; serial = $serial
            size_gb = (ConvertTo-LthnGb -Bytes $sizeValue)
            interface_type = (ConvertTo-LthnText -Value $drive.InterfaceType)
            media_type = $mediaType; bus_type = $busType; firmware_version = $firmware
            health_status = $health; smart_status = $smart
        })
    }
    if ($smartReadable -and $smartEntries.Count -gt 0 -and -not $smartUsable) { Add-LthnWarning -Message "Có bản ghi dự đoán lỗi SMART nhưng không ghép/đọc được tín hiệu cho ổ nào; smart_status để trống." }
    return @($result | Sort-Object -Property index, model)
}

function Test-LthnVirtualDisplayName {
    param([AllowNull()][AllowEmptyString()][string]$Name)
    # Phân loại theo tên hiển thị; một số driver ảo có tên riêng không chứa "Virtual".
    $pattern = "(?i)Virtual\s+Display|SudoMaker|SuperDisplay|Parsec|Indirect\s+Display|((?i:Meta|Oculus)\s+)?Virtual\s+Desktop|Microsoft\s+Remote\s+Display\s+Adapter|IDD\s+Driver|Virtual\s+Monitor|Displaylink.*Virtual|VDD\s+\p{L}*Display|Virtual\s+Graphics\s+Display|LuminonCore|Miracast\s+Display|RDP\s+DD\s+Driver|Citrix\s+Indirect\s+DisplayDriver|RustDesk\s+Idd|Todesk.*Virtual|Splashtop.*Virtual|Moonlight.*Virtual|WYGSYVID"
    return (-not [string]::IsNullOrWhiteSpace($Name) -and $Name -match $pattern)
}

function Get-LthnGpus {
    $rows = @(Invoke-LthnCimQuery -ClassName "Win32_VideoController" -TimeoutSeconds 30)
    $gpus = @()
    foreach ($row in $rows) {
        $gpuName = ConvertTo-LthnText -Value $row.Name
        $gpus += [pscustomobject][ordered]@{
            name = $gpuName
            driver_version = (ConvertTo-LthnText -Value $row.DriverVersion)
            pnp_device_id = (ConvertTo-LthnText -Value $row.PNPDeviceID)
            status = (ConvertTo-LthnText -Value $row.Status)
            is_virtual = (Test-LthnVirtualDisplayName -Name $gpuName)
        }
    }
    return @($gpus | Sort-Object -Property name, pnp_device_id)
}

function Add-LthnInstalledApp {
    param([Parameter(Mandatory = $true)][hashtable]$Unique, [string]$Name, [string]$Version, [string]$Publisher, [string]$Source)
    $key = $Name.ToLowerInvariant() + [char]0 + $Version.ToLowerInvariant() + [char]0 + $Publisher.ToLowerInvariant()
    if (-not $Unique.ContainsKey($key)) {
        $Unique[$key] = [pscustomobject][ordered]@{ name = $Name; version = $Version; publisher = $Publisher; source = $Source }
    }
}

function Get-LthnInstalledApps {
    $unique = @{}
    $sources = @(
        [pscustomobject]@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"; Source = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" },
        [pscustomobject]@{ Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"; Source = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall" },
        [pscustomobject]@{ Path = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"; Source = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" },
        [pscustomobject]@{ Path = "HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"; Source = "HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall" }
    )
    foreach ($item in $sources) {
        try { $exists = Test-Path -LiteralPath $item.Path -PathType Container -ErrorAction Stop }
        catch { Add-LthnWarning -Message "Không kiểm tra được registry $($item.Source): $($_.Exception.Message)"; continue }
        if (-not $exists) { Write-LthnLog -Level "INFO" -Message "Khóa registry không tồn tại trong view hiện tại (bỏ qua): $($item.Source)"; continue }
        try { $subKeys = @(Get-ChildItem -LiteralPath $item.Path -ErrorAction Stop) }
        catch { Add-LthnWarning -Message "Không liệt kê được registry $($item.Source): $($_.Exception.Message)"; continue }
        $failed = 0
        $firstError = ""
        foreach ($subKey in $subKeys) {
            try { $entry = Get-ItemProperty -LiteralPath $subKey.PSPath -ErrorAction Stop }
            catch { $failed++; if ($firstError -eq "") { $firstError = $_.Exception.Message }; continue }
            $name = ConvertTo-LthnText -Value $entry.DisplayName
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            Add-LthnInstalledApp -Unique $unique -Name $name -Version (ConvertTo-LthnText -Value $entry.DisplayVersion) -Publisher (ConvertTo-LthnText -Value $entry.Publisher) -Source $item.Source
        }
        if ($failed -gt 0) { Add-LthnWarning -Message "Không đọc được $failed mục registry trong $($item.Source): $firstError" }
    }
    try {
        $null = Get-Command -Name Get-AppxPackage -ErrorAction Stop
        $packages = @(Get-AppxPackage -ErrorAction Stop)
        if ($packages.Count -eq 0) { Add-LthnWarning -Message "Get-AppxPackage không trả về gói MSIX nào cho người dùng hiện tại." }
        foreach ($package in $packages) {
            $packageName = ConvertTo-LthnText -Value $package.Name
            if ([string]::IsNullOrWhiteSpace($packageName)) { continue }
            Add-LthnInstalledApp -Unique $unique -Name $packageName -Version (ConvertTo-LthnText -Value $package.Version) -Publisher (ConvertTo-LthnText -Value $package.Publisher) -Source "MSIX"
        }
    } catch { Add-LthnWarning -Message "Không đọc được danh sách MSIX bằng Get-AppxPackage (người dùng hiện tại): $($_.Exception.Message)" }
    return @($unique.Values | Sort-Object -Property name, version, source)
}

function Get-DeviceReport {
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string]$JobCode,
        [AllowNull()][AllowEmptyString()][string]$Stage,
        [AllowNull()][AllowEmptyString()][string]$Notes = "",
        [AllowNull()][AllowEmptyString()][string]$BatteryReportPath = "",
        [ValidateRange(1, 600)][int]$TimeoutSeconds = 30
    )
    $job = Resolve-LthnJobCode -JobCode $JobCode
    $normalizedStage = Resolve-LthnStage -Stage $Stage
    $timestamp = [DateTimeOffset]::Now.ToString("yyyy-MM-ddTHH:mm:sszzz", [Globalization.CultureInfo]::InvariantCulture)
    $previousState = $script:LthnCollectState
    $script:LthnCollectState = [pscustomobject]@{
        Warnings = (New-Object "System.Collections.Generic.List[string]")
        Info = (New-Object "System.Collections.Generic.List[string]")
    }
    try {
        $device = New-LthnEmptyDevice
        Write-LthnLog -Level "INFO" -Message "Bắt đầu thu thập: job=$job stage=$normalizedStage."

        try {
            $rows = @(Invoke-LthnCimQuery -ClassName "Win32_ComputerSystem" -TimeoutSeconds $TimeoutSeconds)
            if ($rows.Count -gt 0) {
                $cs = $rows[0]
                $device.manufacturer = ConvertTo-LthnText -Value $cs.Manufacturer
                $device.model = ConvertTo-LthnText -Value $cs.Model
                if ($null -ne $cs.TotalPhysicalMemory) {
                    try { $bytes = [double]$cs.TotalPhysicalMemory; if ($bytes -gt 0) { $device.ram_gb = [math]::Round($bytes / 1GB, 2) } } catch { }
                }
            } else { Add-LthnWarning -Message "Win32_ComputerSystem không trả về dữ liệu (hãng/model/RAM)." }
        } catch { Add-LthnWarning -Message "Không đọc được Win32_ComputerSystem: $($_.Exception.Message)" }

        try {
            $rows = @(Invoke-LthnCimQuery -ClassName "Win32_BIOS" -TimeoutSeconds $TimeoutSeconds)
            if ($rows.Count -gt 0) {
                $bios = $rows[0]
                $device.serial = ConvertTo-LthnText -Value $bios.SerialNumber
                $device.bios_version = ConvertTo-LthnText -Value $bios.SMBIOSBIOSVersion
                if ($device.bios_version -eq "") { $device.bios_version = ConvertTo-LthnText -Value $bios.BIOSVersion }
            } else { Add-LthnWarning -Message "Win32_BIOS không trả về dữ liệu (BIOS/serial)." }
        } catch { Add-LthnWarning -Message "Không đọc được Win32_BIOS (BIOS/serial): $($_.Exception.Message)" }

        if ($device.manufacturer -eq "" -or $device.model -eq "" -or $device.serial -eq "") {
            try {
                $rows = @(Invoke-LthnCimQuery -ClassName "Win32_ComputerSystemProduct" -TimeoutSeconds $TimeoutSeconds)
                if ($rows.Count -gt 0) {
                    $product = $rows[0]
                    if ($device.manufacturer -eq "") { $device.manufacturer = ConvertTo-LthnText -Value $product.Vendor }
                    if ($device.model -eq "") { $device.model = ConvertTo-LthnText -Value $product.Name }
                    if ($device.serial -eq "") { $device.serial = ConvertTo-LthnText -Value $product.IdentifyingNumber }
                }
            } catch { Add-LthnWarning -Message "Không đọc được fallback Win32_ComputerSystemProduct: $($_.Exception.Message)" }
        }
        if ($device.manufacturer -eq "") { Add-LthnWarning -Message "Không đọc được manufacturer (Win32_ComputerSystem/Win32_ComputerSystemProduct)." }
        if ($device.model -eq "") { Add-LthnWarning -Message "Không đọc được model (Win32_ComputerSystem/Win32_ComputerSystemProduct)." }
        if ($device.serial -eq "") { Add-LthnWarning -Message "Không đọc được serial (Win32_BIOS.SerialNumber/Win32_ComputerSystemProduct.IdentifyingNumber)." }
        if ($device.bios_version -eq "") { Add-LthnWarning -Message "Không đọc được phiên bản BIOS (Win32_BIOS)." }

        if ($null -eq $device.ram_gb) {
            try {
                $modules = @(Invoke-LthnCimQuery -ClassName "Win32_PhysicalMemory" -TimeoutSeconds $TimeoutSeconds)
                $sum = 0.0
                foreach ($module in $modules) { try { $capacity = [double]$module.Capacity; if ($capacity -gt 0) { $sum += $capacity } } catch { } }
                if ($sum -gt 0) { $device.ram_gb = [math]::Round($sum / 1GB, 2) }
            } catch { Add-LthnWarning -Message "Không đọc được fallback RAM Win32_PhysicalMemory: $($_.Exception.Message)" }
            if ($null -eq $device.ram_gb) { Add-LthnWarning -Message "Không đọc được dung lượng RAM (Win32_ComputerSystem/Win32_PhysicalMemory); ram_gb = null." }
        }

        try {
            $rows = @(Invoke-LthnCimQuery -ClassName "Win32_OperatingSystem" -TimeoutSeconds $TimeoutSeconds)
            if ($rows.Count -gt 0) {
                $os = $rows[0]
                $caption = ConvertTo-LthnText -Value $os.Caption
                $version = ConvertTo-LthnText -Value $os.Version
                $build = ConvertTo-LthnText -Value $os.BuildNumber
                $meta = @()
                if ($version -ne "") { $meta += "Version $version" }
                if ($build -ne "") { $meta += "Build $build" }
                $device.os = $caption
                if ($meta.Count -gt 0) { $device.os = ($caption + " (" + ($meta -join ", ") + ")").Trim() }
            } else { Add-LthnWarning -Message "Win32_OperatingSystem không trả về dữ liệu OS." }
        } catch { Add-LthnWarning -Message "Không đọc được OS từ Win32_OperatingSystem: $($_.Exception.Message)" }
        if ($device.os -eq "") { Add-LthnWarning -Message "Không đọc được thông tin OS; os để trống." }

        try {
            $rows = @(Invoke-LthnCimQuery -ClassName "Win32_Processor" -TimeoutSeconds $TimeoutSeconds)
            $names = @()
            foreach ($processor in $rows) { $name = ConvertTo-LthnText -Value $processor.Name; if ($name -ne "" -and $names -notcontains $name) { $names += $name } }
            $device.cpu = ($names -join "; ")
            if ($device.cpu -eq "") { Add-LthnWarning -Message "Không đọc được tên CPU từ Win32_Processor." }
        } catch { Add-LthnWarning -Message "Không đọc được CPU từ Win32_Processor: $($_.Exception.Message)" }

        try {
            $device.gpus = @(Get-LthnGpus)
            if ($device.gpus.Count -eq 0) { Add-LthnWarning -Message "Win32_VideoController không trả về GPU nào; gpus = []." }
        } catch { Add-LthnWarning -Message "Không đọc được GPU từ Win32_VideoController: $($_.Exception.Message)" }

        try { $device.disks = @(Get-LthnDisks) }
        catch { Add-LthnWarning -Message "Không thu thập được danh sách ổ đĩa: $($_.Exception.Message)" }

        if ([string]::IsNullOrWhiteSpace($BatteryReportPath)) {
            Add-LthnWarning -Message "Chưa truyền -BatteryReportPath nên bỏ qua đo pin; battery_wear_pct = null. Dùng Export-DeviceReport để lưu XML gốc."
        } else {
            try {
                $battery = Get-LthnBatteryInfo -ReportPath $BatteryReportPath -TimeoutSeconds $TimeoutSeconds
                if ($battery.ReportSaved) {
                    Add-LthnInfoNote -Message ("Nguồn pin: powercfg /batteryreport /xml; báo cáo gốc: {0}; wear tính từ DesignCapacity/FullChargeCapacity hợp lệ." -f [IO.Path]::GetFileName($battery.ReportPath))
                    $device.battery_wear_pct = $battery.WearPercent
                }
                if ($battery.Warning -ne "") { Add-LthnWarning -Message $battery.Warning }
            } catch { Add-LthnWarning -Message "Không đo được pin bằng powercfg /batteryreport: $($_.Exception.Message)" }
        }

        $installed = New-Object System.Collections.Generic.List[object]
        try {
            $apps = @(Get-LthnInstalledApps)
            foreach ($app in $apps) { $installed.Add($app) }
        } catch { Add-LthnWarning -Message "Không thu thập được installed_apps: $($_.Exception.Message)" }
        if ($installed.Count -eq 0) { Add-LthnWarning -Message "installed_apps rỗng: không đọc được ứng dụng nào từ registry/MSIX." }
        $report = [pscustomobject][ordered]@{
            job_code = $job
            stage = $normalizedStage
            timestamp = $timestamp
            device = $device
            installed_apps = @($installed.ToArray())
            notes = ""
        }
        $allNotes = New-Object System.Collections.Generic.List[string]
        if (-not [string]::IsNullOrWhiteSpace($Notes)) { $allNotes.Add($Notes) }
        foreach ($info in $script:LthnCollectState.Info) { $allNotes.Add("[Collector] $info") }
        if ($script:LthnCollectState.Warnings.Count -gt 0) { $allNotes.Add("[Collector] Dữ liệu chưa đầy đủ: " + ($script:LthnCollectState.Warnings -join "; ")) }
        $report.notes = ($allNotes -join [Environment]::NewLine)
        Write-LthnLog -Level "INFO" -Message "Thu thập xong: GPU=$($device.gpus.Count), disk=$($device.disks.Count), app=$($report.installed_apps.Count), cảnh báo=$($script:LthnCollectState.Warnings.Count)."
        return $report
    } finally { $script:LthnCollectState = $previousState }
}

function Export-DeviceReport {
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string]$JobCode,
        [AllowNull()][AllowEmptyString()][string]$Stage,
        [AllowNull()][AllowEmptyString()][string]$PortableRoot = "",
        [AllowNull()][AllowEmptyString()][string]$Notes = "",
        [switch]$Force,
        [ValidateRange(1, 600)][int]$TimeoutSeconds = 30
    )
    $job = Resolve-LthnJobCode -JobCode $JobCode
    $normalizedStage = Resolve-LthnStage -Stage $Stage
    $root = Resolve-LthnPortableRoot -PortableRoot $PortableRoot
    $outputDir = Join-Path (Join-Path $root "output") $job
    $logDir = Join-Path $outputDir "logs"
    $reportPath = Join-Path $outputDir ("report_{0}.json" -f $normalizedStage)
    if (Test-Path -LiteralPath $reportPath) {
        if (-not $Force) { throw "Báo cáo đã tồn tại: $reportPath. Không ghi đè. Dùng -Force nếu thực sự muốn thay báo cáo này." }
        if (-not [IO.File]::Exists($reportPath)) { throw "Đường dẫn báo cáo đang là thư mục, không thể ghi đè: $reportPath" }
    }
    try {
        $null = [IO.Directory]::CreateDirectory($outputDir)
        $null = [IO.Directory]::CreateDirectory($logDir)
    } catch { throw "Không thể tạo thư mục output/$job hoặc logs: $($_.Exception.Message)" }
    $runId = [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss-fff", [Globalization.CultureInfo]::InvariantCulture) + "-" + $PID + "-" + [Guid]::NewGuid().ToString("N").Substring(0, 8)
    $logPath = Join-Path $logDir ("collector_{0}_{1}.log" -f $normalizedStage, $runId)
    $batteryPath = Join-Path $outputDir ("batteryreport_{0}_{1}.xml" -f $normalizedStage, $runId)
    $script:LthnLogPath = $logPath
    try {
        Write-LthnLog -Level "INFO" -Message "Bắt đầu Export-DeviceReport: job=$job stage=$normalizedStage root=$root Force=$Force"
        try {
            $report = Get-DeviceReport -JobCode $job -Stage $normalizedStage -Notes $Notes -BatteryReportPath $batteryPath -TimeoutSeconds $TimeoutSeconds
        } catch {
            Write-LthnLog -Level "ERROR" -Message ("Lỗi thu thập ngoài dự kiến: " + $_.Exception.ToString())
            $stamp = [DateTimeOffset]::Now.ToString("yyyy-MM-ddTHH:mm:sszzz", [Globalization.CultureInfo]::InvariantCulture)
            $fallbackNote = "[Collector] Lỗi thu thập ngoài dự kiến: " + $_.Exception.Message
            if (-not [string]::IsNullOrWhiteSpace($Notes)) { $fallbackNote = $Notes + [Environment]::NewLine + $fallbackNote }
            $report = New-LthnEmptyReport -JobCode $job -Stage $normalizedStage -Timestamp $stamp -Notes $fallbackNote
        }
        $tempPath = Join-Path $outputDir ("report_{0}.{1}.tmp" -f $normalizedStage, [Guid]::NewGuid().ToString("N"))
        try {
            $json = $report | ConvertTo-Json -Depth 12
            if ($null -eq $json) { throw "ConvertTo-Json không tạo được nội dung." }
            [IO.File]::WriteAllText($tempPath, $json + [Environment]::NewLine, $script:LthnUtf8NoBom)
            if ([IO.File]::Exists($reportPath)) {
                if (-not $Force) { throw "Báo cáo đã tồn tại: $reportPath. Không ghi đè." }
                [IO.File]::Replace($tempPath, $reportPath, [NullString]::Value, $true)
            } else {
                [IO.File]::Move($tempPath, $reportPath)
            }
        } catch {
            Write-LthnLog -Level "ERROR" -Message ("Không ghi được báo cáo: " + $_.Exception.ToString())
            throw "Không ghi được báo cáo ${reportPath}: $($_.Exception.Message)"
        } finally {
            if ([IO.File]::Exists($tempPath)) { try { [IO.File]::Delete($tempPath) } catch { Write-LthnLog -Level "WARN" -Message "Không xóa được tệp tạm: $tempPath" } }
        }
        $savedBattery = $null
        if ([IO.File]::Exists($batteryPath)) { $savedBattery = $batteryPath }
        $batteryLabel = "không có"
        if ($null -ne $savedBattery) { $batteryLabel = $savedBattery }
        Write-LthnLog -Level "INFO" -Message "Đã ghi báo cáo: $reportPath; pin gốc: $batteryLabel."
        return [pscustomobject][ordered]@{ ReportPath = $reportPath; LogPath = $logPath; BatteryReportPath = $savedBattery }
    } finally { $script:LthnLogPath = $null }
}





