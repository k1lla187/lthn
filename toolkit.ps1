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
if ([string]::IsNullOrWhiteSpace($script:ToolkitRoot) -and $PSCommandPath) { $script:ToolkitRoot = Split-Path -Parent $PSCommandPath }
if ([string]::IsNullOrWhiteSpace($script:ToolkitRoot) -and $MyInvocation.MyCommand.Path) { $script:ToolkitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path }
if ([string]::IsNullOrWhiteSpace($script:ToolkitRoot) -or -not [IO.Directory]::Exists($script:ToolkitRoot)) {
    # PS5 có thể bỏ trống tên path khi nạp script trong bộ nhớ; chỉ dùng thư mục chứa toolkit.ps1 hoặc dự án đã đặt đúng làm việc.
    $script:ToolkitRoot = (Get-Location).ProviderPath
}
if ([string]::IsNullOrWhiteSpace($script:ToolkitRoot) -or -not [IO.Directory]::Exists($script:ToolkitRoot)) { throw "Không xác định được thư mục chứa toolkit.ps1. Hãy chạy trực tiếp bằng -File từ thư mục dự án." }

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
    Write-Host ""; Write-Host "===== LAPTOPHN IT SUPPORT TOOLKIT | NHÓM 8 ====="
    Write-Host "  1. Quét cấu hình Before"; Write-Host "  2. Quét cấu hình After"; Write-Host "  3. So sánh Before vs After"
    Write-Host "  4. Cài đặt phần mềm nhanh (winget, xác nhận từng món)"; Write-Host "  5. Kiểm tra và dọn dẹp an toàn (có xác nhận)"
    Write-Host "  6. Tra cứu lỗi laptop (KB offline)"; Write-Host "  7. Tạo biên bản bàn giao HTML (A4)"
    Write-Host "  0. Thoát"
}

function Invoke-LthnMenuCollect {
    param([Parameter(Mandatory = $true)][ValidateSet("before", "after")][string]$Stage,[scriptblock]$ReadLine = $null)
    $reader = $(if ($null -ne $ReadLine) { $ReadLine } else { ${function:Read-LthnMenuLine} })
    $assetRoot = $script:ToolkitRoot
    Write-Host ""
    Write-Host "Quét cấu hình $Stage."
    $job = & $reader "Nhập mã job (ví dụ LTHN-2026-0001; để trống để huỷ): "
    if ([string]::IsNullOrWhiteSpace($job)) { Write-Host "Đã huỷ."; return }
    $message = & $reader "Ghi chú tuỳ chọn (Enter để bỏ qua): "
    try { $validJob = Resolve-LthnJobCode -JobCode $job; $reportPath = Join-Path (Join-Path (Join-Path $assetRoot "output") $validJob) ("report_{0}.json" -f $Stage) }
    catch { Write-Warning $_.Exception.Message; return }
    $redo = $false
    if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
        $answer = & $reader "Báo cáo $Stage của mã này đã tồn tại. Ghi đè? Nhập Y để xác nhận (mặc định không): "
        if ($answer -notmatch "^[Yy]$") { Write-Host "Đã giữ nguyên báo cáo cũ."; return }
        $redo = $true
    } elseif (Test-Path -LiteralPath $reportPath) {
        Write-Warning "Đường dẫn báo cáo đang là thư mục; không thể ghi đè. $reportPath"
        return
    }
    Write-Host "Đang quét; vui lòng chờ..."
    try {
        $exportArgs = @{ JobCode = $validJob; Stage = $Stage; PortableRoot = $assetRoot; Notes = $message }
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
    param([AllowNull()][AllowEmptyString()][string]$BeforePath = "", [AllowNull()][AllowEmptyString()][string]$AfterPath = "", [scriptblock]$ReadLine = $null)
    $reader = $(if ($null -ne $ReadLine) { $ReadLine } else { ${function:Read-LthnMenuLine} })
    $assetRoot = $script:ToolkitRoot
    Write-Host ""
    Write-Host "So sánh Before vs After."
    if ([string]::IsNullOrWhiteSpace($BeforePath) -and [string]::IsNullOrWhiteSpace($AfterPath)) {
        $entered = & $reader "Nhập mã job hoặc đường dẫn báo cáo Before (Enter để huỷ): "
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
            $AfterPath = [Environment]::ExpandEnvironmentVariables(((& $reader "Nhập đường dẫn báo cáo After (Enter để huỷ): ").Trim().Trim('"')))
            if ([string]::IsNullOrWhiteSpace($AfterPath)) { Write-Host "Đã huỷ."; return }
        } else {
            $resolvedBefore = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BeforePath)
            if ((Split-Path -Leaf $resolvedBefore) -match "(?i)^report_before\.json$") { $AfterPath = Join-Path (Split-Path -Parent $resolvedBefore) "report_after.json" }
            else {
                $suggestion = Join-Path (Split-Path -Parent $resolvedBefore) "report_after.json"
                $ShowAfter = & $reader "Đường dẫn After (Enter dùng đề xuất $suggestion): "
                if ([string]::IsNullOrWhiteSpace($ShowAfter)) { $AfterPath = $suggestion }
                else { $AfterPath = [Environment]::ExpandEnvironmentVariables($ShowAfter.Trim().Trim('"')) }
            }
        }
    }
    try {
        $comparison = Compare-DeviceReports -BeforePath $BeforePath -AfterPath $AfterPath
        Write-Host ""
        $prompt = "Lưu kết quả? (J: diff_report.json, T: diff_report.txt, Enter để bỏ qua): "
        $outputFolder = [IO.Path]::GetDirectoryName($comparison.BeforePath)
        if ([string]::IsNullOrWhiteSpace($outputFolder)) { $outputFolder = Join-Path $assetRoot "output" }
        $reportName = Split-Path -Leaf $comparison.BeforePath
        $isLegacyReport = ($reportName -match "^(?i:report_(before|after)(?:_.*)?|report)\.json$")
        if ($isLegacyReport) { $outputFolder = Join-Path (Join-Path $assetRoot "output") ($comparison.JobCode.Trim()) }
        Write-Host ("Thư mục xuất kết quả: " + $outputFolder)
        $save = & $reader $prompt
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
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Choice, [scriptblock]$InputReader = $null)
    $reader = $(if ($null -ne $InputReader) { $InputReader } else { ${function:Read-LthnMenuLine} })
    # Giữ code/data gốc; PortableRoot chỉ là nơi ghi output/log.
    $assetRoot = $(if ($moduleRoot) { Split-Path -Parent $moduleRoot } else { $script:LthnMenuAssetRoot })
    $choiceText = ([string]$Choice).Trim()
    function Invoke-LthnMenuCollect {
    param([Parameter(Mandatory = $true)][ValidateSet("before", "after")][string]$Stage,[scriptblock]$ReadLine = $null)
    $reader = $(if ($null -ne $ReadLine) { $ReadLine } else { ${function:Read-LthnMenuLine} })
    $assetRoot = $script:ToolkitRoot
    Write-Host ""
    Write-Host "Quét cấu hình $Stage."
    $job = & $reader "Nhập mã job (ví dụ LTHN-2026-0001; để trống để huỷ): "
    if ([string]::IsNullOrWhiteSpace($job)) { Write-Host "Đã huỷ."; return }
    $message = & $reader "Ghi chú tuỳ chọn (Enter để bỏ qua): "
    try {
        $jobValidator = Join-Path (Join-Path (Split-Path -Parent $PSCommandPath) 'modules') 'collector.ps1'
        if (-not [IO.File]::Exists($jobValidator)) { throw ('Thiếu mô-đun xác thực: ' + $jobValidator) }
        $validatorModule = Import-Module -Name $jobValidator -PassThru -Global -Force -ErrorAction Stop
        $validJob = Resolve-LthnJobCode -JobCode $job
        $reportPath = Join-Path (Join-Path (Join-Path $assetRoot 'output') $validJob) ('report_{0}.json' -f $Stage)
    }
    catch { Write-Warning $_.Exception.Message; return }
    $redo = $false
    if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
        $answer = & $reader "Báo cáo $Stage của mã này đã tồn tại. Ghi đè? Nhập Y để xác nhận (mặc định không): "
        if ($answer -notmatch "^[Yy]$") { Write-Host "Đã giữ nguyên báo cáo cũ."; return }
        $redo = $true
    } elseif (Test-Path -LiteralPath $reportPath) {
        Write-Warning "Đường dẫn báo cáo đang là thư mục; không thể ghi đè. $reportPath"
        return
    }
    Write-Host "Đang quét; vui lòng chờ..."
    try {
        $exportArgs = @{ JobCode = $validJob; Stage = $Stage; PortableRoot = $assetRoot; Notes = $message }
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
    try {
        switch ($choiceText) {
            # Reuse the current helper in this dispatcher scope; old module globals may lack ReadLine.
            "1" { & ${function:Invoke-LthnMenuCollect} before $reader }
            "2" { & ${function:Invoke-LthnMenuCollect} after $reader }
            "3" { & ${function:Invoke-LthnMenuCompare} $reader }
            "4" {
                $code = (& $reader "Mã job để lưu log cài đặt (Enter bỏ qua): ")
                if ($null -eq $code) { return $true }
                $code = $code.Trim()
                if ($code -ne "" -and $code -notmatch "^[A-Za-z0-9][A-Za-z0-9._-]*$") { Write-Warning "Mã job không hợp lệ."; return $true }
                Invoke-LthnInstallMenu -CatalogPath (Join-Path $assetRoot "config\apps.json") -PortableRoot $script:ToolkitRoot -JobCode $code -ReadLine $reader
            }
            "5" { Invoke-LthnTweaksMenu -PortableRoot $script:ToolkitRoot -ReadLine $reader }
            "6" { Invoke-LthnKbMenu -KbPath (Join-Path $assetRoot "config\kb_errors.json") -ReadLine $reader }
            "7" { Invoke-LthnHandoverReportMenu -PortableRoot $script:ToolkitRoot -TemplatePath (Join-Path $assetRoot "templates\handover.html") -ReadLine $reader }
            "0" { Write-Host "Tạm biệt."; return $false }
            default { Write-Warning "Lựa chọn không hợp lệ. Nhập 0-7." }
        }
    } catch { Write-Warning ("Lỗi chức năng: " + $_.Exception.Message) }
    if ($null -ne $InputReader) { return $true }
    $more = & $reader "Nhấn Enter để tiếp tục..."
    # Cảnh báo từ lệnh con có thể làm pipeline không có giá trị; chỉ kết thúc khi reader trả về $null, không nhầm chuỗi rỗng.
    $keepGoing = $true
    if ($null -eq $more) { $keepGoing = $false }
    return $keepGoing

}
function Invoke-LthnMenu {
    while ($true) {
        Show-LthnMenu
        try { $choice = Read-LthnMenuLine "Chọn chức năng [0-7]: " } catch { Write-Warning $_.Exception.Message; return }
        if ($null -eq $choice) { Write-Host ""; Write-Host "Kết thúc nhập liệu. Tạm biệt."; return }
        $keepGoing = Invoke-LthnMenuStep -Choice $choice
        if (-not [bool]$keepGoing) { return }
    }
}
function Initialize-LthnMenuModules {
    param([AllowNull()][AllowEmptyString()][string]$Root)
    $codeRoot = $script:ToolkitRoot
    if (Test-Path -LiteralPath (Join-Path $codeRoot "modules\kb.ps1") -PathType Leaf) {
        $moduleRoot = Join-Path $codeRoot "modules"
    } else {
        $moduleRoot = Join-Path (Split-Path -Parent $codeRoot) "default-workspace\modules"
        if (-not (Test-Path -LiteralPath (Join-Path $moduleRoot "kb.ps1") -PathType Leaf)) { throw "Không xác định được thư mục modules." }
        $codeRoot = Split-Path -Parent $moduleRoot
    }
    $codeRoot = [IO.Path]::GetFullPath($codeRoot)
    $moduleRoot = [IO.Path]::GetFullPath($moduleRoot)
    $rootToUse = $codeRoot   # output/log root only; asset root always points at the source package.
    if (-not [string]::IsNullOrWhiteSpace($Root)) { $rootToUse = [IO.Path]::GetFullPath($Root) }
    if (-not (Test-Path -LiteralPath $rootToUse -PathType Container)) { [void][IO.Directory]::CreateDirectory($rootToUse) }
    foreach ($asset in @("config\apps.json", "config\kb_errors.json", "templates\handover.html", "modules\qrcode.ps1", "modules\qr-classic-runtime.js", "vendor\qrcode-classic.js")) {
        if (-not (Test-Path -LiteralPath (Join-Path $codeRoot $asset) -PathType Leaf)) { throw "Thiếu tài nguyên: $asset" }
    }
    $script:LthnMenuAssetRoot = $codeRoot
    $script:ToolkitRoot = $rootToUse
}
function Invoke-LthnTimedMenu {
    param([AllowEmptyCollection()][AllowEmptyString()][string[]]$Timeline = @(), [int]$DelayMs = 40, [AllowNull()][AllowEmptyString()][string]$BeforePath = "", [AllowNull()][AllowEmptyString()][string]$AfterPath = "", [scriptblock]$InputReader = $null)
    if ($DelayMs -lt 0 -or $DelayMs -gt 5000) { throw "DelayMs phải từ 0 đến 5000." }
    if ($null -ne $InputReader -and [string]::IsNullOrWhiteSpace($BeforePath) -and [string]::IsNullOrWhiteSpace($AfterPath)) {
        foreach ($entry in $Timeline) { [void](Invoke-LthnMenuStep -Choice ([string]$entry) -InputReader $InputReader) }
        return
    }
    if ($DelayMs -gt 0) { foreach ($entry in $Timeline) {
        foreach ($ch in ([string]$entry).ToCharArray()) { [Console]::Write([string]$ch); Start-Sleep -Milliseconds $DelayMs }
        [Console]::WriteLine()
    } } else { foreach ($entry in $Timeline) { [Console]::WriteLine($entry) } }
    if (-not [string]::IsNullOrWhiteSpace($BeforePath) -and -not [string]::IsNullOrWhiteSpace($AfterPath)) { Invoke-LthnMenuCompare -BeforePath $BeforePath -AfterPath $AfterPath } else { Invoke-LthnMenu }
}

if ($MyInvocation.InvocationName -ne "." -and $MyInvocation.InvocationName -ne "&") {
    try { Initialize-LthnMenuModules -Root $PortableRoot; Invoke-LthnMenu; exit 0 } catch { Write-Warning ("Lỗi toolkit: " + $_.Exception.Message); exit 1 }
}
