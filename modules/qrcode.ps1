#requires -Version 5.1
# Offline QR matrix adapter for Windows PowerShell. Runs bundled qrcode-generator (MIT) in Windows Script Host.
function ConvertTo-LthnJsString {
    param([AllowEmptyString()][string]$Text)
    $quoted = ConvertTo-Json -InputObject $Text -Compress
    return [regex]::Replace($quoted,'[^ -~]', { param($m) ('\u{0:x4}' -f [int][char]$m.Value) })
}
function New-LthnClassicQrMatrix {
    param([AllowEmptyString()][string]$Text, [ValidateRange(1, 51)][int]$Version = 3)
    if ($null -eq $Text) { if ($Version -eq 3) { throw 'Nội dung QR tối đa 53 byte UTF-8.' }; $Text = '' }
    if ([Text.Encoding]::UTF8.GetBytes($Text).Length -gt 53) { throw 'Nội dung QR tối đa 53 byte UTF-8.' }
    $source = Join-Path (Split-Path -Parent $PSScriptRoot) 'vendor\qrcode-classic.js'
    $runtimeSource = Join-Path $PSScriptRoot 'qr-classic-runtime.js'
    foreach ($asset in @($source,$runtimeSource)) { if (-not [IO.File]::Exists($asset)) { throw ('Thiếu thành phần QR: ' + $asset) } }
    $scratch = Join-Path ([IO.Path]::GetTempPath()) ('lthn-qr-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($scratch)
    $tempPath = [IO.Path]::GetTempPath().TrimEnd([char]92)
    $isOwnScratch = ([IO.Path]::GetDirectoryName($scratch) -eq $tempPath -and [IO.Path]::GetFileName($scratch) -match '^lthn-qr-[a-f0-9]{32}$')
    if (-not $isOwnScratch) { throw 'Thư mục QR tạm không hợp lệ.' }
    $p = $null
    try {
        $payloadFile = Join-Path $scratch 'payload.json'
        $outputFile = Join-Path $scratch 'rows.json'
        $runtimeFile = Join-Path $scratch 'runner.js'
        [IO.File]::Copy($runtimeSource,$runtimeFile,$true)
        $runner = [IO.File]::ReadAllText($runtimeFile,(New-Object Text.UTF8Encoding($false)))
        $runner = $runner.Replace('__SOURCE__',(ConvertTo-LthnJsString $source)).Replace('__PAYLOAD__',(ConvertTo-LthnJsString $payloadFile)).Replace('__OUTPUT__',(ConvertTo-LthnJsString $outputFile)).Replace('__VERSION__',[string]$Version)
        [IO.File]::WriteAllText($runtimeFile,$runner,(New-Object Text.UTF8Encoding($false)))
        [IO.File]::WriteAllText($payloadFile,$Text,(New-Object Text.UTF8Encoding($false)))
        $scriptHost = Join-Path ([Environment]::GetFolderPath('System')) 'cscript.exe'
        if (-not [IO.File]::Exists($scriptHost)) { throw 'Không tìm thấy Windows Script Host.' }
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName=$scriptHost; $psi.Arguments=('//Nologo //B //T:15 "' + $runtimeFile + '"')
        $psi.WorkingDirectory=$scratch; $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
        $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
        $psi.StandardOutputEncoding=[Text.Encoding]::UTF8; $psi.StandardErrorEncoding=[Text.Encoding]::UTF8
        $p=[Diagnostics.Process]::Start($psi)
        if ($null -eq $p) { throw 'Không chạy được tiến trình QR.' }
        $stderr=$p.StandardError.ReadToEndAsync(); $p.StandardOutput.ReadToEnd() | Out-Null
        if (-not $p.WaitForExit(16000)) { throw 'Mã hóa QR quá thời gian.' }
        if ($p.ExitCode -ne 0) { $detail=''; if ($stderr.Wait(1000)) { $detail=$stderr.Result }; throw ('Windows Script Host không tạo được QR: ' + $detail) }
        if (-not [IO.File]::Exists($outputFile)) { throw 'Windows Script Host không trả dữ liệu QR.' }
        $rows=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($outputFile,[Text.Encoding]::UTF8)) -ErrorAction Stop
        $expected=4*$Version+17
        if ($null -eq $rows -or @($rows).Count -ne $expected) { throw 'Mã QR trả kích thước không hợp lệ.' }
        foreach ($row in $rows) { if ($row -isnot [string] -or $row.Length -ne $expected -or $row -notmatch '^[01]+$') { throw 'Mã QR trả dữ liệu ma trận không hợp lệ.' } }
        return [pscustomobject]@{ Rows=[string[]]$rows; Version=$Version }
    } finally {
        if ($null -ne $p) { $p.Dispose() }
        if ($isOwnScratch -and [IO.Directory]::Exists($scratch)) {
            foreach ($entry in [IO.Directory]::GetFileSystemEntries($scratch)) { if ([IO.File]::Exists($entry)) { [IO.File]::Delete($entry) } }
            [IO.Directory]::Delete($scratch,$false)
        }
    }
}
