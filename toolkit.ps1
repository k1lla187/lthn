#requires -Version 5.1
<#
.SYNOPSIS
    Menu CLI của LAPTOPHN IT Support Toolkit (Windows PowerShell 5.1+).
.DESCRIPTION
    Chạy: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\toolkit.ps1
    Dot-source collector/diff trong cùng scope. Chọn 1-2 để quét Before/After; 3 so sánh
    (mã job hoặc đường dẫn Before); 4 thông báo tính năng cài đặt đang phát triển; 0 thoát.
    Không tự thay đổi service/hệ thống; không gọi winget trong phiên bản này.
    Có thể tổ chức phiên tương tác bằng cách gọi Invoke-LthnTimedMenu với Timeline và DelayMs.
.PARAMETER PortableRoot
    Tùy chọn: thư mục gốc đặt output/; mặc định thư mục chứa toolkit.ps1 (có thể chạy từ USB/LAN).
#>
param(
    [AllowNull()][AllowEmptyString()][string]$PortableRoot = ""
)

$ErrorActionPreference = "Stop"
$script:ToolkitRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($script:ToolkitRoot)) { $script:ToolkitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path }
if ([string]::IsNullOrWhiteSpace($script:ToolkitRoot) -or -not [IO.Directory]::Exists($script:ToolkitRoot)) { throw "Không xác định được thư mục chứa toolkit.ps1. Chạy trực tiếp bằng -File từ thư mục dự án." }

function Read-LthnMenuLine {
    param([string]$Prompt)
    Write-Host -NoNewline $Prompt
    try { return [Console]::In.ReadLine() }
    catch { throw "Không đọc được bàn phím. Hãy chạy trong cửa sổ Console/PowerShell tương tác; không gọi từ pipe hay task không tương tác." }
}

function Wait-LthnMenuEnter {
    Write-Host ""
    $null = Read-LthnMenuLine "Nhấn Enter để quay lại menu..."
}

function Show-LthnMenu {
    Write-Host ""
    Write-Host "===== LAPTOPHN IT SUPPORT TOOLKIT | NHÓM 8 ====="
    Write-Host "  1. Quét cấu hình Before"
    Write-Host "  2. Quét cấu hình After"
    Write-Host "  3. So sánh Before vs After"
    Write-Host "  4. Cài đặt phần mềm nhanh (winget)"
    Write-Host "  0. Thoát"
}

function Invoke-LthnMenuCollect {
    param([Parameter(Mandatory = $true)][ValidateSet("before", "after")][string]$Stage)
    Write-Host ""
    Write-Host "Quét cấu hình $Stage."
    $job = Read-LthnMenuLine "Nhập mã job (ví dụ LTHN-2026-0001; để trống để huỷ): "
    if ([string]::IsNullOrWhiteSpace($job)) { Write-Host "Đã huỷ."; return }
    $message = Read-LthnMenuLine "Ghi chú tuỳ chọn (Enter để bỏ qua): "
    try { $validJob = Resolve-LthnJobCode -JobCode $job; $reportPath = Join-Path (Join-Path (Join-Path $script:ToolkitRoot "output") $validJob) ("report_{0}.json" -f $Stage) }
    catch { Write-Warning $_.Exception.Message; return }
    $redo = $false
    if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
        $answer = Read-LthnMenuLine "Báo cáo $Stage của mã này đã tồn tại. Ghi đè? Nhập Y để xác nhận (mặc định không): "
        if ($answer -notmatch "^[Yy]$") { Write-Host "Đã giữ nguyên báo cáo cũ."; return }
        $redo = $true
    } elseif (Test-Path -LiteralPath $reportPath) {
        Write-Warning "Đường dẫn báo cáo đang là thư mục; không thể ghi đè. $reportPath"
        return
    }
    Write-Host "Đang quét; vui lòng chờ..."
    try {
        $exportArgs = @{ JobCode = $validJob; Stage = $Stage; PortableRoot = $script:ToolkitRoot; Notes = $message }
        if ($redo) { $exportArgs.Force = $true }
        $result = Export-DeviceReport @exportArgs
        if ($null -eq $result) { throw "Export-DeviceReport không trả về thông tin tệp." }
        Write-Host "Đã lưu báo cáo: $($result.ReportPath)"
        Write-Host "Log: $($result.LogPath)"
        if ($null -ne $result.BatteryReportPath) { Write-Host "Báo cáo pin gốc: $($result.BatteryReportPath)" }
        else { Write-Host "Chưa tạo được báo cáo pin; xem ghi chú cảnh báo trong JSON/log." }
    } catch {
        Write-Warning $_.Exception.Message
        Write-Host "Xem thông báo trên để xử lý; có thể thử lại hoặc chọn menu khác."
    }
}

function Invoke-LthnMenuCompare {
    param([AllowNull()][AllowEmptyString()][string]$BeforePath = "", [AllowNull()][AllowEmptyString()][string]$AfterPath = "")
    Write-Host ""
    Write-Host "So sánh Before vs After."
    if ([string]::IsNullOrWhiteSpace($BeforePath) -and [string]::IsNullOrWhiteSpace($AfterPath)) {
        $entered = Read-LthnMenuLine "Nhập mã job hoặc đường dẫn báo cáo Before (Enter để huỷ): "
        if ([string]::IsNullOrWhiteSpace($entered)) { Write-Host "Đã huỷ."; return }
        $entered = [Environment]::ExpandEnvironmentVariables($entered.Trim().Trim('"'))
        if ($entered -match "(?i)\.json$" -or $entered -match "[\\/]" -or $entered.StartsWith(".")) { $BeforePath = $entered }
        else {
            try { $validJob = Resolve-LthnJobCode -JobCode $entered }
            catch { Write-Warning $_.Exception.Message; return }
            $BeforePath = Join-Path (Join-Path (Join-Path $script:ToolkitRoot "output") $validJob) "report_before.json"
        }
    }
    if ([string]::IsNullOrWhiteSpace($AfterPath)) {
        if ([string]::IsNullOrWhiteSpace($BeforePath)) {
            $AfterPath = [Environment]::ExpandEnvironmentVariables(((Read-LthnMenuLine "Nhập đường dẫn báo cáo After (Enter để huỷ): ").Trim().Trim('"')))
            if ([string]::IsNullOrWhiteSpace($AfterPath)) { Write-Host "Đã huỷ."; return }
        } else {
            $resolvedBefore = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BeforePath)
            if ((Split-Path -Leaf $resolvedBefore) -match "(?i)^report_before\.json$") { $AfterPath = Join-Path (Split-Path -Parent $resolvedBefore) "report_after.json" }
            else {
                $suggestion = Join-Path (Split-Path -Parent $resolvedBefore) "report_after.json"
                $ShowAfter = Read-LthnMenuLine "Đường dẫn After (Enter dùng đề xuất $suggestion): "
                if ([string]::IsNullOrWhiteSpace($ShowAfter)) { $AfterPath = $suggestion }
                else { $AfterPath = [Environment]::ExpandEnvironmentVariables($ShowAfter.Trim().Trim('"')) }
            }
        }
    }
    try {
        $null = Compare-DeviceReports -BeforePath $BeforePath -AfterPath $AfterPath
        $comparison = Compare-DeviceReports -BeforePath $BeforePath -AfterPath $AfterPath
        Write-Host ""
        $prompt = "Lưu kết quả? (J: diff_report.json, T: diff_report.txt, Enter để bỏ qua): "
        $outputFolder = [IO.Path]::GetDirectoryName($comparison.BeforePath)
        if ([string]::IsNullOrWhiteSpace($outputFolder)) { $outputFolder = Join-Path $script:ToolkitRoot "output" }
        $reportName = Split-Path -Leaf $comparison.BeforePath
        $isLegacyReport = ($reportName -match "^(?i:report_(before|after)(?:_.*)?|report)\.json$")
        if ($isLegacyReport) { $outputFolder = Join-Path (Join-Path $script:ToolkitRoot "output") ($comparison.JobCode.Trim()) }
        Write-Host ("Thư mục xuất kết quả: " + $outputFolder)
        $save = Read-LthnMenuLine $prompt
        $saveChoice = ([string]$save).Trim()
        if ($saveChoice -match "^(?i:J|JSON|T|TXT)$") {
            $extension = "json"
            if ($saveChoice -match "^(?i:T|TXT)$") { $extension = "txt" }
            $exportPath = Join-Path $outputFolder ("diff_report." + $extension)
            $exportResult = $null
            $exportResult = Compare-DeviceReports -BeforePath $BeforePath -AfterPath $AfterPath -ExportPath $exportPath
            if ($null -eq $exportResult.ExportPath) { throw "Không ghi được kết quả xuất." }
            Write-Host "Đã lưu kết quả so sánh: $exportPath"
        } elseif (-not [string]::IsNullOrWhiteSpace($save)) {
            Write-Host "Không lưu. Bỏ chọn."
        }
    } catch { Write-Warning $_.Exception.Message }
}

function Invoke-LthnMenuStep {
    param([AllowNull()][AllowEmptyString()][string]$Choice)
    switch ($Choice.Trim()) {
        "1" { Invoke-LthnMenuCollect -Stage before; Wait-LthnMenuEnter }
        "2" { Invoke-LthnMenuCollect -Stage after; Wait-LthnMenuEnter }
        "3" { Invoke-LthnMenuCompare; Wait-LthnMenuEnter }
        "4" { Write-Host ""; Write-Host "Cài đặt phần mềm nhanh: Đang phát triển."; Wait-LthnMenuEnter }
        "0" { Write-Host "Tạm biệt."; return $false }
        default { Write-Host "Lựa chọn không hợp lệ. Nhập 0, 1, 2, 3 hoặc 4." }
    }
    return $true
}

function Invoke-LthnMenu {
    while ($true) {
        Show-LthnMenu
        try { $choice = Read-LthnMenuLine "Chọn chức năng [0-4]: " } catch { Write-Warning $_.Exception.Message; return }
        if ($null -eq $choice) { Write-Host ""; Write-Host "Kết thúc nhập liệu. Tạm biệt."; return }
        $keepGoing = Invoke-LthnMenuStep -Choice $choice
        if (-not [bool]$keepGoing) { return }
    }
}

function Initialize-LthnMenuModules {
    param([AllowNull()][AllowEmptyString()][string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $rootToUse = $script:ToolkitRoot } else { $rootToUse = $Root }
    $rootToUse = Resolve-LthnPortableRoot -PortableRoot $rootToUse
    foreach ($module in @("modules\collector.ps1", "modules\diff.ps1")) {
        $path = Join-Path $rootToUse $module
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Thiếu module bắt buộc: $path" }
        . $path
    }
    $script:ToolkitRoot = $rootToUse
}

function Invoke-LthnTimedMenu {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Timeline,
        [int]$DelayMs = 40,
        [AllowNull()][AllowEmptyString()][string]$BeforePath = "",
        [AllowNull()][AllowEmptyString()][string]$AfterPath = ""
    )
    if ($DelayMs -lt 0 -or $DelayMs -gt 5000) { throw "DelayMs phải từ 0 đến 5000." }
    if ($DelayMs -gt 0) { foreach ($entry in $Timeline) {
        for ($i = 0; $i -lt $entry.Length; $i++) { [Console]::Write($entry[$i]); Start-Sleep -Milliseconds $DelayMs }
        [Console]::WriteLine()
    } } else { foreach ($entry in $Timeline) { [Console]::WriteLine($entry) } }
    if (-not [string]::IsNullOrWhiteSpace($BeforePath) -and -not [string]::IsNullOrWhiteSpace($AfterPath)) {
        Invoke-LthnMenuCompare -BeforePath $BeforePath -AfterPath $AfterPath
    } else { Invoke-LthnMenu }
}

if ($MyInvocation.InvocationName -ne "." -and $MyInvocation.InvocationName -ne "&") {
    Initialize-LthnMenuModules -Root $PortableRoot
    try { Invoke-LthnMenu } catch { Write-Warning ("Lỗi toolkit: " + $_.Exception.Message); exit 1 }
}

