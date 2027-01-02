#requires -Version 5.1
<#
.SYNOPSIS
    Cài app theo danh mục LAPTOPHN IT Support Toolkit (winget, chọn thủ công, xác nhận trước khi cài).
.DESCRIPTION
    Get-LthnAppCatalog -CatalogPath <json>: nạp/kiểm tra apps.json.
    Get-LthnWingetCommand: tìm winget.exe; không tự cài winget.
    Select-LthnInstallApps -Catalog <obj> -Selection <g1|a1,a3>: trả các món đã chọn, loại trùng.
    Invoke-LthnWingetInstall: chạy một món đã duyệt, lưu log và exit code.
    Invoke-LthnInstallMenu: menu chọn, xác nhận Y từng món. Không có auto cài toàn bộ.
#>
function Get-LthnAppCatalog {
    param([Parameter(Mandatory = $true)][string]$CatalogPath)
    if (-not (Test-Path -LiteralPath $CatalogPath -PathType Leaf)) { throw "Không tìm thấy danh mục ứng dụng: $CatalogPath" }
    $json = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($CatalogPath, [Text.Encoding]::UTF8)) -ErrorAction Stop
    if ($null -eq $json -or $null -eq $json.packages) { throw "apps.json không có danh sách packages." }
    $index = 0; $appIndex = 0; $packages = @()
    foreach ($package in @($json.packages)) {
        $index++
        $apps = @()
        foreach ($app in @($package.apps)) {
            $appIndex++
            if ([string]::IsNullOrWhiteSpace([string]$app.winget_id) -or [string]::IsNullOrWhiteSpace([string]$app.name)) { throw "Gói $($package.id) có ứng dụng thiếu winget_id hoặc name." }
            $apps += [pscustomobject][ordered]@{ Index = $appIndex; PackageIndex = $index; PackageId = [string]$package.id; PackageName = [string]$package.name; Name = [string]$app.name; WingetId = [string]$app.winget_id; Note = [string]$app.note }
        }
        $packages += [pscustomobject][ordered]@{ Index = $index; Id = [string]$package.id; Name = [string]$package.name; Description = [string]$package.description; Apps = $apps }
    }
    return [pscustomobject][ordered]@{ Version = [int]$json.version; Packages = $packages }
}

function Select-LthnInstallApps {
    param([Parameter(Mandatory = $true)]$Catalog, [Parameter(Mandatory = $true)][string]$Selection)
    $picked = @{}; $apps = @()
    foreach ($token in ($Selection -split ",")) {
        $text = $token.Trim()
        if ($text -eq "") { continue }
        if ($text -match "^[gG]([0-9]+)$") {
            $b = [int]$matches[1]
            $pkg = @($Catalog.Packages | Where-Object { $_.Index -eq $b })
            if ($pkg.Count -ne 1) { throw "Không có gói số $b." }
            foreach ($item in $pkg[0].Apps) { if (-not $picked.ContainsKey($item.WingetId)) { $picked[$item.WingetId] = $true; $apps += $item } }
        } elseif ($text -match "^[aA]([0-9]+)$") {
            $b = [int]$matches[1]
            $item = @($Catalog.Packages | ForEach-Object { $_.Apps } | Where-Object { $_.Index -eq $b })
            if ($item.Count -ne 1) { throw "Không có app số $b." }
            if (-not $picked.ContainsKey($item[0].WingetId)) { $picked[$item[0].WingetId] = $true; $apps += $item[0] }
        } else { throw "Mã lựa chọn không hợp lệ: $text. Dùng g<gói> hoặc a<app>." }
    }
    if ($apps.Count -eq 0) { throw "Không chọn món nào để cài." }
    return @($apps | Sort-Object WingetId)
}

function Get-LthnWingetCommand {
    try {
        $file = Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps") -Filter "winget.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $file -and (Test-Path -LiteralPath $file.FullName -PathType Leaf)) { return [pscustomobject][ordered]@{ Found = $true; Path = $file.FullName; Message = "" } }
        $cmd = Get-Command -Name "winget.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) { return [pscustomobject][ordered]@{ Found = $true; Path = $cmd.Source; Message = "" } }
        return [pscustomobject][ordered]@{ Found = $false; Path = $null; Message = "Không tìm thấy winget. Cần App Installer (Microsoft Store) sau khi kết nối mạng; toolkit không tự cài winget." }
    } catch { return [pscustomobject][ordered]@{ Found = $false; Path = $null; Message = "Không kiểm tra được winget: $($_.Exception.Message)" } }
}

function Add-LthnInstallLog {
    param([Parameter(Mandatory = $true)][string]$LogPath, [AllowNull()][string]$Text = "")
    $parent = [IO.Path]::GetDirectoryName($LogPath)
    if (-not [IO.Directory]::Exists($parent)) { $null = [IO.Directory]::CreateDirectory($parent) }
    [IO.File]::AppendAllText($LogPath, ([string]$Text) + [Environment]::NewLine, (New-Object Text.UTF8Encoding($false)))
}

function Get-LthnInstallLogPath {
    param([AllowNull()][string]$JobCode, [Parameter(Mandatory = $true)][string]$PortableRoot)
    $safeRoot = [IO.Path]::GetFullPath($PortableRoot)
    if (-not [string]::IsNullOrWhiteSpace($JobCode)) {
        if ($JobCode -notmatch "^[A-Za-z0-9][A-Za-z0-9._-]*$" -or $JobCode.Contains("..")) { throw "Mã job không hợp lệ để ghi log: $JobCode" }
        return (Join-Path (Join-Path (Join-Path $safeRoot "output") $JobCode) "install_log.txt")
    }
    $name = "install_" + [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss-ffffff") + ".log"
    return (Join-Path (Join-Path (Join-Path $safeRoot "output") "install_logs") $name)
}

function Invoke-LthnWingetInstall {
    param([Parameter(Mandatory = $true)]$App, [AllowNull()][string]$JobCode = "", [Parameter(Mandatory = $true)][string]$PortableRoot, [int]$TimeoutSeconds = 900)
    $logPath = $null
    try {
        if ($TimeoutSeconds -lt 30 -or $TimeoutSeconds -gt 3600) { throw "TimeoutSeconds phải trong khoảng 30-3600." }
        $winget = Get-LthnWingetCommand
        if (-not $winget.Found) { return [pscustomobject][ordered]@{ AppId = $App.WingetId; Name = $App.Name; ExitCode = $null; TimedOut = $false; Status = "winget_missing"; LogPath = $null; Message = $winget.Message } }
        $logPath = Get-LthnInstallLogPath -JobCode $JobCode -PortableRoot $PortableRoot
        $safeId = [string]$App.WingetId
        if ($safeId -notmatch "^[A-Za-z0-9][A-Za-z0-9._+-]*$") { throw "WingetId không hợp lệ: $safeId" }
        $arguments = "install --id `"$safeId`" -e --accept-package-agreements --accept-source-agreements"
        Add-LthnInstallLog -LogPath $logPath -Text ("[{0}] START id={1} name={2} command={3}" -f [DateTimeOffset]::Now.ToString("o"), $App.WingetId, $App.Name, $arguments)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $winget.Path; $psi.Arguments = $arguments; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = New-Object System.Diagnostics.Process; $p.StartInfo = $psi; $timedOut = $false; $exit = $null; $outText = ""; $errText = ""
        try {
            [void]$p.Start()
            if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { $timedOut = $true; try { $p.Kill() } catch { }; [void]$p.WaitForExit(3000) } else { $exit = $p.ExitCode }
            try { $outText = $p.StandardOutput.ReadToEnd() } catch { }
            try { $errText = $p.StandardError.ReadToEnd() } catch { }
        } catch { throw "Không chạy được winget: $($_.Exception.Message)" } finally { $p.Dispose() }
        $status = "failed"; if ($timedOut) { $status = "timed_out" } elseif ($exit -eq 0) { $status = "installed" }
        Add-LthnInstallLog -LogPath $logPath -Text ("[{0}] EXIT={1} TIMEOUT={2} STATUS={3}" -f [DateTimeOffset]::Now.ToString("o"), $exit, $timedOut, $status)
        if ($outText -ne "") { Add-LthnInstallLog -LogPath $logPath -Text ("--- stdout ---" + [Environment]::NewLine + $outText.TrimEnd()) }
        if ($errText -ne "") { Add-LthnInstallLog -LogPath $logPath -Text ("--- stderr ---" + [Environment]::NewLine + $errText.TrimEnd()) }
        return [pscustomobject][ordered]@{ AppId = $App.WingetId; Name = $App.Name; ExitCode = $exit; TimedOut = $timedOut; Status = $status; LogPath = $logPath; Message = "" }
    } catch {
        if ($null -ne $logPath) { try { Add-LthnInstallLog -LogPath $logPath -Text ("ERROR id={0}: {1}" -f $App.WingetId, $_.Exception.Message) } catch { } }
        throw
    }
}

function Show-LthnAppCatalogMenu {
    param([Parameter(Mandatory = $true)]$Catalog)
    Write-Host ""
    Write-Host "Gói phần mềm:"
    foreach ($pkg in $Catalog.Packages) { Write-Host ("  g{0} = {1}" -f $pkg.Index, $pkg.Name) }
    Write-Host ""
    Write-Host "Ứng dụng:"
    foreach ($pkg in $Catalog.Packages) { foreach ($item in $pkg.Apps) { Write-Host ("  a{0} = {1} ({2})" -f $item.Index, $item.Name, $item.WingetId) } }
}

function Invoke-LthnInstallMenu {
    param([Parameter(Mandatory = $true)][string]$CatalogPath, [Parameter(Mandatory = $true)][string]$PortableRoot, [AllowNull()][string]$JobCode = "", [Parameter(Mandatory = $true)][scriptblock]$ReadLine, [int]$TimeoutSeconds = 900)
    try {
        $catalog = Get-LthnAppCatalog -CatalogPath $CatalogPath
        $winget = Get-LthnWingetCommand
        if (-not $winget.Found) { Write-Host ("[winget] " + $winget.Message); return }
        if (-not [string]::IsNullOrWhiteSpace($JobCode)) { Write-Host "Log: output\$JobCode\install_log.txt" } else { Write-Host "Bỏ trống mã job: log nằm trong output\install_logs\." }
        Show-LthnAppCatalogMenu -Catalog $catalog
        $selection = (& $ReadLine "Chọn gói/app (ví dụ g1 hoặc a1,a3; Enter để huỷ): ")
        if ([string]::IsNullOrWhiteSpace($selection)) { Write-Host "Đã huỷ, không cài món nào."; return }
        $apps = @(Select-LthnInstallApps -Catalog $catalog -Selection $selection)
        Write-Host ""; Write-Host "Các món đã chọn (hỏi Y từng món):"
        foreach ($item in $apps) { Write-Host ("  - {0} ({1})" -f $item.Name, $item.WingetId) }
        $done = 0
        foreach ($item in $apps) {
            $yes = (& $ReadLine ("Cài {0} ({1})? [Y/N]: " -f $item.Name, $item.WingetId))
            if ([string]$yes -notmatch "^(?i:Y|YES|CÓ)$") { Write-Host ("Bỏ qua {0}." -f $item.Name); continue }
            Write-Host ("Đang cài {0}..." -f $item.Name)
            try {
                $result = Invoke-LthnWingetInstall -App $item -JobCode $JobCode -PortableRoot $PortableRoot -TimeoutSeconds $TimeoutSeconds
                if ($result.Status -eq "installed") { Write-Host ("Thành công: {0}" -f $item.Name) } else { Write-Host ("Thất bại/bị dừng: {0} (exit={1}, {2}). Log: {3}" -f $item.Name, $result.ExitCode, $result.Status, $result.LogPath) }
                $done++
            } catch { Write-Warning ("Lỗi cài {0}: {1}" -f $item.Name, $_.Exception.Message) }
        }
        Write-Host ("Đã xử lý {0}/{1} món được chọn." -f $done, $apps.Count)
    } catch { Write-Warning $_.Exception.Message }
}
