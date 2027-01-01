#requires -Version 5.1
# Entry point mỏng: PowerShell 7 có thể chạy .\run.ps1; Windows PowerShell 5.1 đọc trực tiếp qua File.
$root = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($root)) { $root = Split-Path -Parent $MyInvocation.MyCommand.Path }
if ([string]::IsNullOrWhiteSpace($root)) { throw "Hãy chạy run.ps1 với đường dẫn tệp trên máy hoặc trực tiếp: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\toolkit.ps1" }
$toolkit = Join-Path $root "toolkit.ps1"
if (-not (Test-Path -LiteralPath $toolkit -PathType Leaf)) { throw "Thiếu toolkit.ps1 cạnh run.ps1: $toolkit" }
if ($PSVersionTable.PSVersion.Major -ge 6) {
    & $toolkit @args
    exit $LASTEXITCODE
}
# Windows PowerShell 5.1 không có đường vào -File cho .ps1; đọc nội dung trong scope hiện tại để hỗ trợ tham số như -PortableRoot.
. ([scriptblock]::Create([IO.File]::ReadAllText($toolkit)))
