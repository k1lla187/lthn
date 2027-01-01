#requires -Version 5.1
<#
.SYNOPSIS
    Tra cứu lỗi laptop thường gặp trong kho tri thức cục bộ (config/kb_errors.json).
.DESCRIPTION
    . .\modules\kb.ps1
    Get-LthnKnowledgeBase -KbPath <json>: đọc/kiểm tra JSON; trả version và các entry (id,title,keywords).
    Search-LthnKnowledgeBase -KbPath <json> -Query <từ khóa>: tìm không phân biệt hoa thường trên tiêu đề,
        từ khóa và triệu chứng; mã lỗi (ví dụ 0x422) cũng là từ khóa. Trả các mục phù hợp; không tự gọi web.
    Format-LthnKbEntry: văn bản ngắn Triệu chứng -> Nguyên nhân thường gặp -> Các bước kiểm tra/xử lý.
    Invoke-LthnKbMenu -KbPath <json> -ReadLine <scriptblock>: tra theo chuỗi, xem toàn bộ mục, thoát.
    KB chỉ là hướng kiểm tra; không thay quy trình sửa chữa, không tự chạy lệnh trên máy khách.
#>
function Get-LthnKnowledgeBase {
    param([Parameter(Mandatory = $true)][string]$KbPath)
    if (-not (Test-Path -LiteralPath $KbPath -PathType Leaf)) { throw "Không tìm thấy kho lỗi: $KbPath" }
    $json = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($KbPath, [Text.Encoding]::UTF8)) -ErrorAction Stop
    if ($null -eq $json -or $null -eq $json.entries) { throw "kb_errors.json không có entries." }
    if ([int]$json.version -ne 1) { throw "Phiên bản KB không hỗ trợ: $($json.version)" }
    $entries = @($json.entries | ForEach-Object {
        if ([string]::IsNullOrWhiteSpace([string]$_.id) -or [string]::IsNullOrWhiteSpace([string]$_.title) -or [string]::IsNullOrWhiteSpace([string]$_.symptoms)) { throw "KB có mục thiếu id/title/symptoms." }
        [pscustomobject][ordered]@{ id=[string]$_.id; title=[string]$_.title; keywords=@($_.keywords); symptoms=[string]$_.symptoms; causes=@($_.causes); checks=@($_.checks) }
    })
    return [pscustomobject][ordered]@{ Version = [int]$json.version; Entries = $entries }
}
function Search-LthnKnowledgeBase {
    param([Parameter(Mandatory = $true)]$Kb, [AllowNull()][AllowEmptyString()][string]$Query = "")
    if ([string]::IsNullOrWhiteSpace($Query)) { return @() }
    $terms = @([regex]::Split($Query.Trim(), "\s+") | Where-Object { $_.Length -ge 2 })
    if ($terms.Count -eq 0) { return @() }
    $matchesList = @()
    foreach ($entry in $Kb.Entries) {
        $haystack = (@($entry.title, $entry.symptoms) + @($entry.keywords)) -join " "
        $hit = $false
        foreach ($term in $terms) { if ($haystack.IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hit = $true; break } }
        if ($hit) { $matchesList += $entry }
    }
    return $matchesList
}
function Format-LthnKbEntry {
    param([Parameter(Mandatory = $true)]$Entry)
    $lines = @()
    $lines += ("[{0}] {1}" -f $Entry.id, $Entry.title)
    $lines += ("Triệu chứng: " + $Entry.symptoms)
    $lines += "Nguyên nhân thường gặp:"
    foreach ($cause in @($Entry.causes)) { $lines += ("  - " + $cause) }
    $lines += "Các bước kiểm tra/xử lý:"
    $i = 0; foreach ($check in @($Entry.checks)) { $i++; $lines += ("  {0}. {1}" -f $i, $check) }
    return ($lines -join [Environment]::NewLine)
}
function Invoke-LthnKbMenu {
    param([Parameter(Mandatory = $true)][string]$KbPath, [Parameter(Mandatory = $true)][scriptblock]$ReadLine)
    try {
        $kb = Get-LthnKnowledgeBase -KbPath $KbPath
        Write-Host ""
        Write-Host "Chủ đề có trong kho lỗi:"
        foreach ($entry in $kb.Entries) { Write-Host ("  {0} {1}" -f $entry.id, $entry.title) }
        while ($true) {
            $query = (& $ReadLine "Nhập triệu chứng/mã lỗi (vd 0x422, mất wifi; L: xem toàn bộ, Enter để thoát): ")
            if ([string]::IsNullOrWhiteSpace($query)) { Write-Host "Kết thúc tra cứu."; return }
            $q = $query.Trim()
            if ($q -match "^(?i:L|LIST|ALL)$") { foreach ($entry in $kb.Entries) { Write-Host ""; Write-Host (Format-LthnKbEntry -Entry $entry) }; continue }
            $found = @(Search-LthnKnowledgeBase -Kb $kb -Query $q)
            if ($found.Count -eq 0) { Write-Host "Không tìm thấy mục phù hợp. Thử từ khóa khác."; continue }
            Write-Host ("Tìm thấy {0} mục:" -f $found.Count)
            foreach ($entry in $found) { Write-Host ""; Write-Host (Format-LthnKbEntry -Entry $entry) }
        }
    } catch { Write-Warning $_.Exception.Message }
}
