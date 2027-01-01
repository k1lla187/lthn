#requires -Version 5.1
<#
.SYNOPSIS
    Tác vụ tùy chọn an toàn: dọn file tạm, chạy sfc/DISM có xác nhận, hoặc mở công cụ Windows chỉ để xem.
.DESCRIPTION
    . .\modules\tweaks.ps1
    Dọn %TEMP% của người dùng hiện tại và Windows\Temp (cần quyền ghi); BỎ QUA file đang khóa hoặc
    thư mục lồng nhau. Không xóa thư mục, registry, tải xuống hay dữ liệu khách. -OlderThanHours hạn chế
    filequá tuổi (0: mọi file tạm hợp lệ). Từng file vẫn qua xác nhận trước khi dọn khi chạy menu.
    sfc /scannow và DISM /RestoreHealth chỉ chạy khi -Confirm:$true (menu hỏi Y riêng từng lệnh). Không tự
    nâng quyền, không tắt/khởi động service, không sửa Windows Update hay bảo mật.
    Các thao tác mở cmd/GUI chỉ xem: dùng menu tương tác; ứng dụng quản lý thiết bị/Windows Update có thể
    đòi admin với thao tác sau; mở cửa sổ không tự thay đổi thiết lập. Mỗi thao tác ghi log tweaks.
    output/<JobCode>/tweaks_log.txt, hoặc output/tweaks_logs/tweaks_<UTC>.log nếu mã job rỗng.
    -DryRun không xóa hay chạy sfc/DISM; chỉ ghi mục DRY-RUN vào log.
#>
function Write-LthnTweakLog {
    param([AllowNull()][string]$JobCode, [Parameter(Mandatory = $true)][string]$PortableRoot, [Parameter(Mandatory = $true)][string]$Message)
    $root = [IO.Path]::GetFullPath($PortableRoot)
    $directory = Join-Path $root "output"
    if (-not [string]::IsNullOrWhiteSpace($JobCode)) {
        if ($JobCode -notmatch "^[A-Za-z0-9][A-Za-z0-9._-]*$" -or $JobCode.Contains("..")) { throw "Mã job dùng cho log tweaks không hợp lệ: $JobCode" }
        $directory = Join-Path $directory $JobCode; $name = "tweaks_log.txt"
    } else {
        $directory = Join-Path $directory "tweaks_logs"
        $name = "tweaks_" + [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss-ffffff") + "-" + $PID + ".log"
    }
    if (-not [IO.Directory]::Exists($directory)) { $null = [IO.Directory]::CreateDirectory($directory) }
    $path = Join-Path $directory $name
    [IO.File]::AppendAllText($path, ("[{0}] {1}`r`n" -f [DateTimeOffset]::Now.ToString("o"), $Message), (New-Object Text.UTF8Encoding($false)))
    return $path
}
function Get-LthnTweakRoots {
    param([string[]]$UserTemp = @(), [string[]]$WindowsTemp = @())
    if ($UserTemp.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($env:TEMP)) { $UserTemp = @($env:TEMP) }
    if ($WindowsTemp.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($env:SystemRoot)) { $WindowsTemp = @((Join-Path $env:SystemRoot "Temp")) }
    $seen = @{}; $result = @()
    foreach ($item in @($UserTemp) + @($WindowsTemp)) {
        if ([string]::IsNullOrWhiteSpace($item)) { continue }
        try {
            $full = [IO.Path]::GetFullPath($item).TrimEnd([char]92)
            if ($full.Length -le 3 -or -not [IO.Directory]::Exists($full)) { continue }
            $attr = [IO.File]::GetAttributes($full)
            if (($attr -band [IO.FileAttributes]::ReparsePoint) -or ($attr -band [IO.FileAttributes]::ReadOnly)) { continue }
            if (-not $seen.ContainsKey($full.ToLowerInvariant())) { $seen[$full.ToLowerInvariant()] = $true; $result += $full }
        } catch { continue }
    }
    return @($result)
}
function Get-LthnTemporaryFiles {
    param([Parameter(Mandatory = $true)][string[]]$Roots, [double]$OlderThanHours = 0, [string[]]$SkipNames = @())
    $files = @(); $warnings = @(); $seen = @{}
    foreach ($dir in $Roots) {
        $resolvedDir = [IO.Path]::GetFullPath($dir).TrimEnd([char]92)
        $attr = [IO.File]::GetAttributes($resolvedDir)
        if ($attr -band [IO.FileAttributes]::ReparsePoint) { $warnings += "Bỏ qua thư mục liên kết: $resolvedDir"; continue }
        try { $entries = @(Get-ChildItem -LiteralPath $resolvedDir -Force -ErrorAction Stop) }
        catch { $warnings += "Không đọc được $resolvedDir : $($_.Exception.Message)"; continue }
        $threshold = [DateTime]::UtcNow.AddHours(-[Math]::Max(0, $OlderThanHours))
        foreach ($entry in $entries) {
            if ($SkipNames -contains $entry.Name) { continue }
            if ($entry.PSIsContainer -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            $parent = [IO.Path]::GetDirectoryName($entry.FullName).TrimEnd([char]92)
            if (-not [string]::Equals($parent, $resolvedDir, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($entry.LastWriteTimeUtc -gt $threshold) { continue }
            if (-not $seen.ContainsKey($entry.FullName.ToLowerInvariant())) { $seen[$entry.FullName.ToLowerInvariant()] = $true; $files += $entry }
        }
    }
    return [pscustomobject]@{ Files = $files; Warnings = $warnings }
}
function Invoke-LthnTempCleanup {
    param([Parameter(Mandatory = $true)][string]$PortableRoot, [AllowNull()][string]$JobCode = "", [Parameter(Mandatory = $true)][scriptblock]$ConfirmFile, [string[]]$Roots = @(), [double]$OlderThanHours = 0, [switch]$DryRun, [int]$MaxFiles = 50)
    $logPath = $null; $deleted = 0; $skipped = 0; $failed = 0; $reviewed = 0; $limitReached = $false
    try {
        $logPath = Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("TEMP cleanup requested; DryRun=$DryRun OlderThanHours=$OlderThanHours")
        $bounds = @($Roots | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd([char]92) })
        if ($bounds.Count -eq 0) {
            $defaultRoots = @(Get-LthnTweakRoots)
            if ($defaultRoots.Count -eq 0) { throw "Không có thư mục tạm hợp lệ nào để dọn." }
            $bounds = @($defaultRoots)
        }
        foreach ($dir in $bounds) {
            $attr = [IO.File]::GetAttributes($dir)
            if ($dir.Length -le 3 -or ($attr -band [IO.FileAttributes]::ReparsePoint) -or ($attr -band [IO.FileAttributes]::ReadOnly)) { throw "Từ chối thư mục không đủ điều kiện: $dir" }
        }
        $scan = Get-LthnTemporaryFiles -Roots $bounds -OlderThanHours $OlderThanHours
        foreach ($note in $scan.Warnings) { Write-Warning $note; [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("TEMP warning: " + $note)) }
        $coveredBy = $null
        foreach ($file in $scan.Files) {
            if ($reviewed -ge $MaxFiles) { $limitReached = $true; break }
            $reviewed++
            try {
                $parent = [IO.Path]::GetDirectoryName($file.FullName).TrimEnd([char]92)
                $mustBeIn = @($bounds | Where-Object { [string]::Equals($_, $parent, [StringComparison]::OrdinalIgnoreCase) })
                if ($mustBeIn.Count -eq 0) { throw "Tệp hoặc thư mục nguồn đã thay đổi; bỏ qua." }
                $current = [IO.File]::GetAttributes($file.FullName)
                if ($current -band [IO.FileAttributes]::Directory) { throw "Đã thành thư mục; không xóa đệ quy." }
                if (($current -band [IO.FileAttributes]::ReparsePoint) -or ($current -band [IO.FileAttributes]::ReadOnly)) { throw "Đã thành liên kết hoặc chỉ đọc; bỏ qua." }
                $file.Refresh()
                $cutoff = [DateTime]::UtcNow.AddHours(-[Math]::Max(0, $OlderThanHours))
                if ($file.LastWriteTimeUtc -gt $cutoff) { throw "Tệp vừa được cập nhật; bỏ qua." }
                if ($DryRun) { $skipped++; [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("DRY-RUN TEMP " + $file.FullName)); continue }
                if (-not [bool](& $ConfirmFile $file.FullName)) { $skipped++; [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("SKIP TEMP " + $file.FullName)); continue }
                $coveredBy = [IO.Path]::GetDirectoryName($file.FullName).TrimEnd([char]92)
                [IO.File]::Delete($file.FullName)
                $deleted++; [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("DELETED TEMP " + $file.FullName))
            } catch {
                $failed++; Write-Warning ("Không xóa file tạm $($file.FullName): $($_.Exception.Message)")
                [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("FAIL TEMP " + $file.FullName + " : " + $_.Exception.Message))
            }
        }
        return [pscustomobject][ordered]@{ Deleted = $deleted; Skipped = $skipped; Failed = $failed; Reviewed = $reviewed; LimitReached = $limitReached; DryRun = [bool]$DryRun; LogPath = $logPath }
    } catch {
        if ($null -ne $logPath) { try { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("ERROR TEMP: " + $_.Exception.Message)) } catch { } }
        throw
    }
}
function Invoke-LthnSafeRepair {
    param([Parameter(Mandatory = $true)][ValidateSet("sfc", "dism")][string]$Action, [Parameter(Mandatory = $true)][string]$PortableRoot, [AllowNull()][string]$JobCode = "", [switch]$Confirm, [switch]$DryRun)
    $logPath = $null; $exit = $null; $command = ""
    try {
        if ($Action -eq "sfc") { $command = "C:\Windows\System32\sfc.exe /scannow" } else { $command = "C:\Windows\System32\Dism.exe /Online /Cleanup-Image /RestoreHealth" }
        $logPath = Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("REPAIR $Action requested DryRun=$DryRun Confirm=$Confirm")
        if (-not $Confirm -and -not $DryRun) { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message "REPAIR not confirmed; no command executed."); return [pscustomobject][ordered]@{ Action = $Action; Executed = $false; ExitCode = $null; TimedOut = $false; LogPath = $logPath; Message = "Chưa xác nhận nên không chạy $command." } }
        if ($DryRun) { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("DRY-RUN " + $command)); return [pscustomobject][ordered]@{ Action = $Action; Executed = $false; ExitCode = $null; TimedOut = $false; LogPath = $logPath; Message = "Dry-run: chưa chạy $command." } }
        if ($env:OS -ne "Windows_NT") { throw "sfc/DISM chỉ hỗ trợ Windows." }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $command.Substring(0, $command.IndexOf(" ")); $arguments = $command.Substring($command.IndexOf(" ") + 1)
        $psi.Arguments = $arguments; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $proc = New-Object System.Diagnostics.Process; $proc.StartInfo = $psi; $outText = ""; $errText = ""; $timedOut = $false; $success = $false
        try {
            $success = $proc.Start()
            if (-not $proc.WaitForExit(3600000)) { $timedOut = $true; try { $proc.Kill() } catch { }; [void]$proc.WaitForExit(5000) } else { $exit = $proc.ExitCode }
            try { $outText = $proc.StandardOutput.ReadToEnd() } catch { }
            try { $errText = $proc.StandardError.ReadToEnd() } catch { }
        } catch { throw "Không chạy được $command : $($_.Exception.Message)" } finally { $proc.Dispose() }
        [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("REPAIR $Action EXIT=$exit TIMEOUT=$timedOut"))
        if ($outText -ne "") { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("--- stdout ---`r`n" + $outText)) }
        if ($errText -ne "") { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("--- stderr ---`r`n" + $errText)) }
        $note = ""; if ($timedOut) { $note = "Hết thời gian chờ." } elseif ($exit -eq 0) { $note = "Hoàn tất. Đọc kết quả cụ thể trong log; không thay thế chẩn đoán phần cứng." } else { $note = "Cần xem log và thử chẩn đoán; exit code khác 0." }
        return [pscustomobject][ordered]@{ Action = $Action; Executed = $true; ExitCode = $exit; TimedOut = $timedOut; LogPath = $logPath; Message = $note }
    } catch {
        if ($null -ne $logPath) { try { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("ERROR REPAIR: " + $_.Exception.Message)) } catch { } }
        throw
    }
}
function Open-LthnDiagnosticTool {
    param([Parameter(Mandatory = $true)][ValidateSet("WindowsUpdate", "DeviceManager", "BatteryHtml")][string]$Tool, [Parameter(Mandatory = $true)][string]$PortableRoot, [AllowNull()][string]$JobCode = "", [switch]$DryRun)
    $logPath = Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("OPEN $Tool requested DryRun=$DryRun")
    try {
        if ($Tool -eq "BatteryHtml") {
            $base = [IO.Path]::GetFullPath($PortableRoot)
            if ([string]::IsNullOrWhiteSpace($JobCode)) { throw "Cần mã job để lưu báo cáo pin HTML." }
            $id = $JobCode.Trim()
            if ($id -notmatch "^[A-Za-z0-9][A-Za-z0-9._-]*$" -or $id.Contains("..") -or $id.Length -gt 128) { throw "Mã job không hợp lệ; chưa mở báo cáo pin." }
            $folder = Join-Path (Join-Path $base "output") $id
            if (-not (Test-Path -LiteralPath $folder -PathType Container)) { $null = New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop }
            $dest = Join-Path $folder ("battery_report_" + [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss-fff") + ".html")
            if ($DryRun) { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("DRY-RUN battery html -> " + $dest)); return [pscustomobject][ordered]@{ Tool=$Tool; Opened=$false; Target=$dest; LogPath=$logPath; Message="Dry-run: chưa gọi powercfg." } }
            if ($env:OS -ne "Windows_NT") { throw "Chỉ hỗ trợ sinh báo cáo pin trên Windows." }
            $exe = Join-Path $env:SystemRoot "System32\powercfg.exe"
            [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("POWERCFG batteryreport /output " + $dest))
            $p = Start-Process -FilePath $exe -ArgumentList @("/batteryreport", "/output", $dest) -PassThru -Wait -WindowStyle Hidden -ErrorAction Stop
            if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dest -PathType Leaf)) { throw ("powercfg /batteryreport thất bại (exit " + $p.ExitCode + "); kiểm tra dịch vụ quản lý nguồn hoặc driver pin.") }
            [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("POWERCFG exit=0 file=" + $dest))
        } else {
            if ($Tool -eq "WindowsUpdate") { $uri = "ms-settings:windowsupdate" } else { $uri = "devmgmt.msc" }
            if ($DryRun) { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("DRY-RUN open " + $uri)); return [pscustomobject][ordered]@{ Tool=$Tool; Opened=$false; Target=$uri; LogPath=$logPath; Message="Dry-run: chỉ định mở $uri, không chạy." } }
            Start-Process -FilePath $uri -ErrorAction Stop | Out-Null
            [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("OPENED " + $uri))
            $dest = $uri
        }
        if ($Tool -eq "BatteryHtml") { Start-Process -FilePath $dest -ErrorAction Stop | Out-Null }
        return [pscustomobject][ordered]@{ Tool=$Tool; Opened=$true; Target=$dest; LogPath=$logPath; Message="Mở $dest" }
    } catch {
        try { [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ("ERROR OPEN " + $Tool + ": " + $_.Exception.Message)) } catch { }; throw
    }
}
function Invoke-LthnTweaksMenu {
    param([Parameter(Mandatory = $true)][string]$PortableRoot, [AllowNull()][string]$JobCode = "", [Parameter(Mandatory = $true)][scriptblock]$ReadLine, [switch]$DryRun)
    try {
        if ([string]::IsNullOrWhiteSpace($JobCode)) {
            $JobCode = (& $ReadLine "Mã job để lưu log tweaks (Enter nếu không có mã): ")
            if ($null -ne $JobCode) { $JobCode = $JobCode.Trim() }
        }
        if (-not [string]::IsNullOrWhiteSpace($JobCode) -and ($JobCode -notmatch "^[A-Za-z0-9][A-Za-z0-9._-]*$" -or $JobCode.Contains(".."))) { Write-Warning "Mã job không hợp lệ; chưa chạy thao tác."; return }
        Write-Host "Chọn tác vụ an toàn (không tắt Defender/Windows Update/dịch vụ):"
        Write-Host "  1. Dọn file tạm (mặc định bỏ qua file dùng <24 giờ; không đệ quy)"
        Write-Host "  2. Chạy sfc /scannow (có xác nhận)"
        Write-Host "  3. Chạy DISM /RestoreHealth (có xác nhận)"
        Write-Host "  4. Mở Windows Update (chỉ xem)"
        Write-Host "  5. Mở Device Manager (chỉ xem)"
        Write-Host "  6. Tạo và mở báo cáo pin HTML (không thay đổi service)"
        $choice = (& $ReadLine "Chọn [1-6], Enter để huỷ: ")
        if ([string]::IsNullOrWhiteSpace($choice)) { Write-Host "Đã huỷ."; return }
        $pick = $choice.Trim()
        if ($pick -eq "1") {
            $ageRaw = (& $ReadLine "Chỉ dọn file cũ hơn bao nhiêu giờ? (Enter = 24; 0 = mọi file tạm): ")
            if ([string]::IsNullOrWhiteSpace($ageRaw)) { $ageRaw = "24" }
            $age = 0.0; if (-not [double]::TryParse($ageRaw, [ref]$age) -or $age -lt 0) { Write-Warning "Số giờ không hợp lệ."; return }
            $confirm = { param([string]$Path) $answer = (& $ReadLine ("Xóa file tạm này? [Y/N] " + $Path + " : ")); return ([string]$answer -match "^(?i:Y|YES)$") }
            $res = Invoke-LthnTempCleanup -PortableRoot $PortableRoot -JobCode $JobCode -ConfirmFile $confirm -OlderThanHours $age -DryRun:$DryRun
            Write-Host ("File tạm: xóa={0}; bỏ qua={1}; lỗi={2}; xem xét={3}; log={4}" -f $res.Deleted,$res.Skipped,$res.Failed,$res.Reviewed,$res.LogPath); return
        }
        if ($pick -eq "2" -or $pick -eq "3") {
            $action = "sfc"; if ($pick -eq "3") { $action = "dism" }
            $yes = (& $ReadLine ("Chạy " + $action + " trên máy này? [Y/N]: "))
            if ([string]$yes -notmatch "^(?i:Y|YES)$") { Write-Host "Không xác nhận; chưa chạy $action."; [void](Write-LthnTweakLog -JobCode $JobCode -PortableRoot $PortableRoot -Message ($action + " cancelled; nothing executed.")); return }
            $res = Invoke-LthnSafeRepair -Action $action -PortableRoot $PortableRoot -JobCode $JobCode -Confirm -DryRun:$DryRun
            Write-Host ($action + ": " + $res.Message + " Log: " + $res.LogPath); return
        }
        if ($pick -eq "4" -or $pick -eq "5" -or $pick -eq "6") {
            $tool = "WindowsUpdate"; if ($pick -eq "5") { $tool = "DeviceManager" }; if ($pick -eq "6") { $tool = "BatteryHtml" }
            if ($pick -eq "6" -and [string]::IsNullOrWhiteSpace($JobCode)) { Write-Warning "Cần mã job để lưu báo cáo pin HTML."; return }
            $res = Open-LthnDiagnosticTool -Tool $tool -PortableRoot $PortableRoot -JobCode $JobCode -DryRun:$DryRun
            Write-Host ($res.Message + " Log: " + $res.LogPath); return
        }
        Write-Warning "Lựa chọn không hợp lệ (1-6)."
    } catch { Write-Warning $_.Exception.Message }
}
