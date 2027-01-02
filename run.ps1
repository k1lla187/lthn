#requires -Version 5.1
<#
.SYNOPSIS
    Chạy toolkit offline; hoặc bootstrap trong bộ nhớ từ URL run.ps1 nhánh main.
.DESCRIPTION
    Offline: giữ nguyên cách chạy các tệp cạnh toolkit.ps1; không tải lại từ GitHub.
    Online:  irm https://raw.githubusercontent.com/k1lla187/lthn/main/run.ps1 | iex
             Tải ZIP main (60 giây kết nối, tối đa 300 giây) về %TEMP%\lthn-toolkit, ghi đè bản cũ,
             rồi mở toolkit.ps1 trong tiến trình Windows PowerShell có -ExecutionPolicy Bypass.
    Chỉ dùng URL chính thức đang công bố. Không đổi ExecutionPolicy vĩnh viễn; không lưu khóa bí mật.
    Với bộ nhớ, mở cửa sổ PowerShell mới để nhập liệu trực tiếp; in lại lệnh offline sau khi tải.
#>
# LTHN_REMOTE_ENTRY: dấu hiệu protocol cho bản tải qua iex; file local không có cặp dấu dưới đây.
$ErrorActionPreference = "Stop"
$script:LthnRunFromNetwork = $false
try { $script:LthnSourcePath = [string]$MyInvocation.MyCommand.Path; $script:LthnBlockText = [string]$MyInvocation.MyCommand.ScriptBlock.ToString() } catch { $script:LthnSourcePath = ""; $script:LthnBlockText = "" }
if ([string]::IsNullOrWhiteSpace($script:LthnSourcePath)) { $script:LthnRunFromNetwork = $true }
$script:LthnRunRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($script:LthnRunRoot) -and $PSCommandPath) { $script:LthnRunRoot = Split-Path -Parent $PSCommandPath }
if ($PSVersionTable.PSVersion.Major -lt 6 -and -not $script:LthnRunFromNetwork -and [string]::IsNullOrWhiteSpace($script:LthnRunRoot)) { $script:LthnRunRoot = (Get-Location).ProviderPath }
$script:LthnBootstrapUrl = "https://raw.githubusercontent.com/k1lla187/lthn/main/run.ps1"
$script:LthnZipUrl = "https://codeload.github.com/k1lla187/lthn/zip/refs/heads/main"

function Resolve-LthnLocalToolkit {
    try {
        $root = $script:LthnRunRoot
        if ([string]::IsNullOrWhiteSpace($root)) { $root = $PSScriptRoot }
        if ([string]::IsNullOrWhiteSpace($root) -and $PSCommandPath) { $root = Split-Path -Parent $PSCommandPath }
        if ([string]::IsNullOrWhiteSpace($root)) { return $null }
        $candidate = Join-Path $root "toolkit.ps1"
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction Stop) { return $candidate }
        return $null
    } catch { Write-Warning ("Không kiểm tra được bản offline: " + $_.Exception.Message); return $null }
}

function Install-LthnOnlineToolkit {
    param([string]$InstallRoot, [int]$TimeoutSec = 60)
    if ([string]::IsNullOrWhiteSpace($InstallRoot)) { throw "Thiếu thư mục cài tạm." }
    $destination = [IO.Path]::GetFullPath($InstallRoot)
    $expectedParent = [IO.Path]::GetFullPath($env:TEMP).TrimEnd("\", "/")
    $parent = [IO.Path]::GetDirectoryName($destination).TrimEnd("\", "/")
    if (-not [string]::Equals($parent, $expectedParent, [StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($destination) -ne "lthn-toolkit") { throw "Thư mục bootstrap phải đúng $expectedParent\lthn-toolkit." }
    if ([IO.File]::Exists($destination) -or ([IO.Directory]::Exists($destination) -and ([IO.File]::GetAttributes($destination) -band [IO.FileAttributes]::ReparsePoint))) { throw "Không thể dùng lại đường dẫn hiện có $destination; hãy kiểm tra đó có phải thư mục tạm của bạn." }
    $runId = [Guid]::NewGuid().ToString("N")
    $archive = Join-Path $env:TEMP ("lthn-main-" + $runId + ".zip")
    $stage = Join-Path $env:TEMP ("lthn-stage-" + $runId)
    if ($TimeoutSec -lt 1 -or $TimeoutSec -gt 600) { throw "TimeoutSec phải trong khoảng 1-600 giây." }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    try {
        try { New-Item -ItemType File -Path $archive -ErrorAction Stop | Out-Null } catch { throw "Không tải được ZIP: không tạo được tệp tạm $archive. Chi tiết: $($_.Exception.Message)" }
        try { Invoke-WebRequest -Uri $script:LthnZipUrl -OutFile $archive -UseBasicParsing -TimeoutSec $TimeoutSec -Headers @{ "User-Agent" = "LaptopHN-Toolkit" } -ErrorAction Stop }
        catch { throw "Không tải được ZIP từ GitHub. Kiểm tra mạng, proxy hoặc chính sách tường lửa. Chi tiết: $($_.Exception.Message)" }
        if ((Get-Item -LiteralPath $archive -ErrorAction Stop).Length -le 0) { throw "ZIP tải về rỗng." }
        $null = New-Item -ItemType Directory -Path $stage -ErrorAction Stop
        try { Expand-Archive -LiteralPath $archive -DestinationPath $stage -Force -ErrorAction Stop }
        catch { throw "Không giải nén được ZIP (có thể tệp bị hỏng): $($_.Exception.Message)" }
        $children = @(Get-ChildItem -LiteralPath $stage -Force -ErrorAction Stop)
        if ($children.Count -ne 1 -or -not $children[0].PSIsContainer -or ($children[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "ZIP không có đúng một thư mục dự án." }
        $payload = $children[0].FullName
        foreach ($required in @("toolkit.ps1", "modules\collector.ps1", "modules\diff.ps1", "config\apps.json", "modules\qrcode.ps1", "modules\qr-classic-runtime.js", "vendor\qrcode-classic.js")) {
            if (-not (Test-Path -LiteralPath (Join-Path $payload $required) -PathType Leaf -ErrorAction Stop)) { throw "ZIP thiếu tệp bắt buộc: $required" }
        }
        if (Test-Path -LiteralPath $destination) {
            $existing = Get-Item -LiteralPath $destination -Force -ErrorAction Stop
            if (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not [string]::Equals([IO.Path]::GetDirectoryName($destination), $expectedParent, [StringComparison]::OrdinalIgnoreCase)) { throw "Không ghi đè thư mục cài tạm ngoài dự kiến: $destination" }
            Remove-Item -LiteralPath $destination -Recurse -Force -ErrorAction Stop
        }
        [IO.Directory]::Move($payload, $destination)
        return $destination
    } catch {
        Write-Warning ("Bootstrap chưa hoàn tất: " + $_.Exception.Message)
        throw "Chưa thể chuẩn bị toolkit online. Không thay đổi ExecutionPolicy hệ thống. Có thể tải ZIP main thủ công và chạy CHAY.bat offline."
    } finally {
        if ([IO.File]::Exists($archive)) { try { Remove-Item -LiteralPath $archive -Force -ErrorAction Stop } catch { Write-Warning ("Không dọn được ZIP tạm: " + $_.Exception.Message) } }
        if ([IO.Directory]::Exists($stage)) { try { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop } catch { Write-Warning ("Không dọn được thư mục stage: " + $_.Exception.Message) } }
    }
}

function Start-LthnOnlineToolkit {
    param([string]$InstallRoot)
    $toolkit = Join-Path $InstallRoot "toolkit.ps1"
    $escaped = $toolkit.Replace([string][char]39, ([string][char]39 + [string][char]39))
    $childScript = "& " + [string][char]39 + $escaped + [string][char]39
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childScript))
    $thisProcess = Get-Process -Id $PID -ErrorAction SilentlyContinue
    Write-Host "Đã cập nhật toolkit tạm cho phiên này: $InstallRoot"
    Write-Host "Có thể chạy lại offline bằng: powershell -NoProfile -ExecutionPolicy Bypass -File `"$InstallRoot\toolkit.ps1`""
    if ($null -eq $thisProcess -or $thisProcess.ProcessName -ne "powershell") { Write-Host "Nên mở PowerShell trước, rồi chạy lại lệnh irm | iex để có cửa sổ nhập liệu." }
    try {
        Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encoded) -WorkingDirectory $InstallRoot -ErrorAction Stop | Out-Null
        return
    } catch { Write-Warning ("Không mở được cửa sổ mới: " + $_.Exception.Message); throw ("Mở PowerShell tại $InstallRoot và chạy (chỉ tiến trình con):`n" + $childScript) }
}

# Nhánh online không dò file local; nếu thiếu marker thì đây là lệnh chạy file bình thường.
if ($script:LthnRunFromNetwork) {
    Write-Host "Đang tải LAPTOPHN IT Support Toolkit cho phiên này..."
    $lthnStage = Join-Path $env:TEMP "lthn-toolkit"
    try { $installed = Install-LthnOnlineToolkit -InstallRoot $lthnStage -TimeoutSec 60; Start-LthnOnlineToolkit -InstallRoot $installed }
    catch { Write-Warning ("Không hoàn tất khởi động online: " + $_.Exception.Message) }
    return
}
$lthnLocal = Join-Path $script:LthnRunRoot "toolkit.ps1"
if (-not [IO.File]::Exists($lthnLocal)) { Write-Warning "Không tìm thấy toolkit.ps1 cạnh run.ps1. Hãy mở Windows PowerShell rồi chạy lại lệnh irm trong README."; return }
. ([scriptblock]::Create([IO.File]::ReadAllText($lthnLocal)))
