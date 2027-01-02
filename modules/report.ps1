$script:LthnHandoverUtf8 = New-Object System.Text.UTF8Encoding($false)
function ConvertTo-LthnQrCodewords {
    param([Parameter(Mandatory = $true)][string]$Text)
    $data = [Text.Encoding]::UTF8.GetBytes($Text)
    if ($data.Length -gt 53) { throw "Nội dung QR quá dài; tối đa 53 byte UTF-8 cho mã hồ sơ bàn giao." }
    $bits = New-Object System.Collections.Generic.List[int]
    $n = 4
    for ($i = 3; $i -ge 0; $i--) { [void]$bits.Add(($n -shr $i) -band 1) }
    for ($i = 7; $i -ge 0; $i--) { [void]$bits.Add(($n -shr $i) -band 1) }
    foreach ($byte in $data) { for ($i = 7; $i -ge 0; $i--) { [void]$bits.Add(($byte -shr $i) -band 1) } }
    for ($i = 0; $i -lt 4 -and $bits.Count -lt 440; $i++) { [void]$bits.Add(0) }
    while ($bits.Count % 8 -ne 0) { [void]$bits.Add(0) }
    $words = New-Object System.Collections.Generic.List[int]
    for ($i = 0; $i -lt $bits.Count; $i += 8) {
        $v = 0
        for ($j = 0; $j -lt 8; $j++) { $v = $v -shl 1; if ($bits[$i + $j] -eq 1) { $v = $v -bor 1 } }
        [void]$words.Add([int]$v)
    }
    $pads = @(236,17); $k = 0
    while ($words.Count -lt 55) { [void]$words.Add($pads[$k % 2]); $k++ }
    return [int[]]$words.ToArray()
}
function Get-LthnQrGfField {
    $exp = New-Object int[] 512; $log = New-Object int[] 256; $v = 1
    for ($i = 0; $i -lt 255; $i++) { $exp[$i] = $v; $log[$v] = $i; $v = $v -shl 1; if (($v -band 256) -ne 0) { $v = $v -bxor 0x11D } }
    for ($i = 255; $i -lt 512; $i++) { $exp[$i] = $exp[$i - 255] }
    return [pscustomobject]@{ Exp = $exp; Log = $log }
}
function Get-LthnQr3LParity {
    param([Parameter(Mandatory = $true)][int[]]$Words)
    if ($Words.Count -ne 55) { throw "Cần đúng 55 codeword dữ liệu cho QR phiên bản 3-L." }
    $gen = @(1,29,196,111,163,112,74,10,105,105,139,132,151,32,134,26)
    $gf = Get-LthnQrGfField
    $out = New-Object int[] 15
    $lead = 0; $term = 0; $k = 0; $j = 0; $i = 0; $l = 0; $co = 0; $tip = 0
    for ($k = 0; $k -lt 55; $k++) {
        $lead = [int]$Words[$k] -bxor [int]$out[0]
        for ($j = 0; $j -lt 14; $j++) { $out[$j] = $out[$j + 1] }
        $out[14] = 0
        if ($lead -ne 0) {
            $l = [int]$gf.Log[$lead]
            for ($i = 1; $i -lt 16; $i++) {
                $co = [int]$gen[$i]; $tip = $l + [int]$gf.Log[$co]; $term = [int]$gf.Exp[$tip]; $j = $i - 1
                $out[$j] = [int]($out[$j] -bxor $term)
            }
        }
    }
    return [int[]]$out
}
function New-LthnQrPayload {
    param([Parameter(Mandatory = $true)][string]$Text)
    $words = ConvertTo-LthnQrCodewords -Text $Text
    $parity = @(Get-LthnQr3LParity -Words ([int[]]$words))
    $all = New-Object int[] 70
    for ($i = 0; $i -lt 55; $i++) { $all[$i] = $words[$i] }
    for ($i = 0; $i -lt 15; $i++) { $all[55 + $i] = $parity[$i] }
    return $all
}
function Get-LthnQrMaskBit {
    param([int]$x,[int]$y,[int]$Mask = 2)
    if ($Mask -ne 2) { throw "Bộ mã QR này dùng cố định mask 2." }
    return (($x % 3) -eq 0)
}
function ConvertTo-LthnHandoverHtml {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ($null -eq $Text) { return "" }
    return [Net.WebUtility]::HtmlEncode([string]$Text).Replace("`n", "<br>")
}
function Get-LthnHandoverProperty {
    param($Object,[string]$Name)
    if ($null -eq $Object) { return $null }
    $property=$Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}
function ConvertTo-LthnHandoverValue {
    param($Value)
    if ($null -eq $Value) { return "(chưa có dữ liệu)" }
    if ($Value -is [string] -or $Value -is [ValueType]) { $s=[string]$Value; if ([string]::IsNullOrWhiteSpace($s)) { return "(chưa có dữ liệu)" }; return $s }
    if ($Value -is [Collections.IEnumerable] -and $Value -isnot [Collections.IDictionary]) { $rows=@(); foreach ($item in $Value) { if ($null -ne $item) { $rows+=@(ConvertTo-LthnHandoverValue $item) } }; if ($rows.Count -eq 0) { return "(chưa có dữ liệu)" }; return ($rows -join "; ") }
    if ($Value -is [Collections.IDictionary]) { $rows=@(); foreach ($key in @($Value.Keys | Sort-Object)) { if ($null -ne $Value[$key]) { $rows += ([string]$key + '=' + (ConvertTo-LthnHandoverValue $Value[$key])) } }; if ($rows.Count -eq 0) { return "(chưa có dữ liệu)" }; return ($rows -join ', ') }
    if ($Value -is [System.Management.Automation.PSCustomObject]) { $rows=@(); foreach ($p in $Value.PSObject.Properties) { if ($null -ne $p.Value) { $rows += ($p.Name + '=' + (ConvertTo-LthnHandoverValue $p.Value)) } }; if ($rows.Count -eq 0) { return "(chưa có dữ liệu)" }; return ($rows -join ', ') }
    return [string]$Value
}
function Read-LthnHandoverJson {
    param([string]$Path,[string]$JobCode,[string]$ExpectedStage = "")
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $item=Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($item.Length -gt 8MB) { throw "Tệp JSON vượt quá 8 MB: $Path" }
    $obj=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($item.FullName,$script:LthnHandoverUtf8)) -ErrorAction Stop
    if ($null -eq $obj -or $obj -isnot [pscustomobject]) { throw "JSON không phải đối tượng: $Path" }
    $id=[string](Get-LthnHandoverProperty $obj "job_code")
    if ([string]::IsNullOrWhiteSpace($id) -or $id.Trim().ToUpperInvariant() -ne $JobCode) { throw "Báo cáo trong $Path không thuộc job $JobCode." }
    $stage=[string](Get-LthnHandoverProperty $obj "stage")
    if ($stage -and $ExpectedStage -and $stage.Trim().ToLowerInvariant() -ne $ExpectedStage -and $stage -notmatch "^"+$ExpectedStage+"_") { throw "Báo cáo $Path có stage không khớp: $stage (cần $ExpectedStage)." }
    return $obj
}
function Read-LthnHandoverText {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "(chưa có log)" }
    $item=Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($item.Length -gt 64KB) { throw "Log quá lớn để đưa vào biên bản: $Path" }
    return [IO.File]::ReadAllText($item.FullName,$script:LthnHandoverUtf8)
}
function New-LthnQrSvg {
    param([Parameter(Mandatory = $true)][string]$Text)
    if ($null -eq $Text -or $Text -eq '' -or [Text.Encoding]::UTF8.GetBytes($Text).Length -gt 53) {
        throw "Nội dung QR phải dài 1–53 byte UTF-8."
    }
    $classic = Join-Path (Split-Path -Parent $PSScriptRoot) "vendor\qrcode-classic.js"
    if (-not [IO.File]::Exists($classic)) { throw "Thiếu bộ mã QR đi kèm: $classic" }
    # Classic Matrix/RS encoder (MIT), run by the OS JScript engine in a child host: no network or Node.
    if (-not (Get-Command New-LthnClassicQrMatrix -CommandType Function -ErrorAction SilentlyContinue)) { throw 'Thiếu mô-đun QR offline: modules\qrcode.ps1' }
    $qr = New-LthnClassicQrMatrix -Text $Text -Version 3
    $rows = [string]::Join('', $qr.Rows)
    if ($rows.Length -ne 841 -or $rows -notmatch '^[01]+$') { throw "Bộ mã QR trả dữ liệu ma trận không hợp lệ." }
    # A quiet-zone vector SVG, one path for all dark horizontal runs.
    $quiet=4; $path=New-Object Text.StringBuilder
    for ($y=0; $y -lt 29; $y++) {
        $x=0; $line=$rows.Substring($y*29,29)
        while ($x -lt 29) {
            if ($line[$x] -eq '1') {
                $start=$x; while ($x -lt 29 -and $line[$x] -eq '1') { $x++ }
                [void]$path.Append(('M{0} {1}h{2}v1h-{2}z' -f ($start+$quiet),($y+$quiet),($x-$start)))
            } else { $x++ }
        }
    }
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 37 37" width="160" height="160" role="img" aria-label="Mã QR đối chiếu hồ sơ"><rect width="37" height="37" fill="#fff"/><path fill="#000" d="' + $path.ToString() + '"/></svg>'
}
function ConvertTo-LthnHandoverHardwareRows {
    param($Report)
    $rows=@()
    if ($null -eq $Report) { return @() }
    foreach ($p in $Report.PSObject.Properties) {
        if ($p.Name -in @("installed_apps","notes","device","job_code","stage","timestamp")) { continue }
        if (-not ($p.Value -is [pscustomobject] -or ($p.Value -is [Collections.IEnumerable] -and $p.Value -isnot [string]))) { continue }
        $rows += [pscustomobject]@{ Label=$p.Name; Value=(ConvertTo-LthnHandoverValue $p.Value) }
    }
    $device=Get-LthnHandoverProperty $Report "device"
    if ($null -ne $device) {
        foreach ($p in $device.PSObject.Properties) {
            if (-not ($p.Value -is [pscustomobject] -or ($p.Value -is [Collections.IEnumerable] -and $p.Value -isnot [string]))) { continue }
            $rows += [pscustomobject]@{ Label=("device." + $p.Name); Value=(ConvertTo-LthnHandoverValue $p.Value) }
        }
    }
    return @($rows)
}
function Get-LthnHandoverDiffItems {
    param($Diff)
    $all=@()
    if ($null -eq $Diff) { return @() }
    foreach ($name in @("Hardware","Gpus","Disks","Apps","Battery","Statuses")) {
        $section=Get-LthnHandoverProperty $Diff $name
        if ($null -eq $section) { continue }
        $hasLists=$false
        foreach ($kind in @("added","removed","changes")) {
            $v=Get-LthnHandoverProperty $section $kind
            if ($null -eq $v) { continue }
            if ($v -is [Collections.IEnumerable] -and $v -isnot [string]) { $hasLists=$true; foreach ($item in $v) { $all+=("$name/$kind : " + (ConvertTo-LthnHandoverValue $item)) } }
            else { $all+=("$name/$kind : " + (ConvertTo-LthnHandoverValue $v)) }
        }
        if ($hasLists) { continue }
        if ($section -is [pscustomobject] -or $section -is [Collections.IEnumerable]) { foreach ($item in @($section)) { $all+=("$name : " + (ConvertTo-LthnHandoverValue $item)) } }
        else { $all+=("$name : " + (ConvertTo-LthnHandoverValue $section)) }
    }
    return @($all)
}
function New-LthnHandoverReport {
    param(
        [Parameter(Mandatory = $true)][string]$PortableRoot,
        [Parameter(Mandatory = $true)][string]$JobCode,
        [AllowNull()][AllowEmptyString()][string]$Customer = "",
        [AllowNull()][AllowEmptyString()][string]$Phone = "",
        [AllowNull()][AllowEmptyString()][string]$Received = "",
        [AllowNull()][AllowEmptyString()][string]$RepairNote = "",
        [string]$HandoverDate = "",
        [Parameter(Mandatory = $true)][string]$TemplatePath,
        [switch]$Force,
        [scriptblock]$ReadLine = $null
    )
    $validJob=Resolve-LthnJobCode -JobCode $JobCode
    $jobDir=Join-Path (Join-Path $PortableRoot "output") $validJob
    $before=Read-LthnHandoverJson -Path (Join-Path $jobDir "report_before.json") -JobCode $validJob -ExpectedStage before
    if ($null -eq $before) { throw "Chưa có report_before.json của job $validJob." }
    $after=Read-LthnHandoverJson -Path (Join-Path $jobDir "report_after.json") -JobCode $validJob -ExpectedStage after
    $diffPath=Join-Path $jobDir "diff_report.json"
    $diff=$null
    if ((Test-Path -LiteralPath $diffPath -PathType Leaf) -or ($null -ne $after)) {
        if (Test-Path -LiteralPath $diffPath -PathType Leaf) { $diff=ConvertFrom-Json -InputObject (Read-LthnHandoverText -Path $diffPath) -ErrorAction Stop }
        if ($null -ne $after) { $diff=Compare-DeviceReports -BeforePath (Join-Path $jobDir "report_before.json") -AfterPath (Join-Path $jobDir "report_after.json") }
    }
    if ([string]::IsNullOrWhiteSpace($HandoverDate)) { $HandoverDate=(Get-Date).ToString("yyyy-MM-dd",[Globalization.CultureInfo]::InvariantCulture) }
    $parsed=[datetime]::MinValue
    if (-not [datetime]::TryParseExact($HandoverDate,"yyyy-MM-dd",[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsed)) { throw "Ngày bàn giao phải theo dạng yyyy-MM-dd." }
    $serial=[string](Get-LthnHandoverProperty (Get-LthnHandoverProperty $before "device") "serial")
    if ([string]::IsNullOrWhiteSpace($serial)) { $serial="(chưa có serial)" }
    $payload=$validJob + "|" + $serial + "|" + $HandoverDate
    if ([Text.Encoding]::UTF8.GetBytes($payload).Length -gt 53) { throw "Nội dung QR vượt giới hạn 53 byte. Chưa xuất. Hãy rút gọn serial/mã job hoặc tạo mã QR bằng công cụ tin cậy." }
    if (-not (Test-Path -LiteralPath $TemplatePath -PathType Leaf)) { throw "Thiếu mẫu biên bản: $TemplatePath" }
    $template=Read-LthnHandoverText -Path $TemplatePath
    # Chỉ chèn SVG do encoder cục bộ tạo; nếu thiếu thành phần thì dừng, không xuất biên bản nửa vời.
    $svg=New-LthnQrSvg -Text $payload
    $dev=Get-LthnHandoverProperty $before "device"
    $fields=@{
        "JOB_CODE"=$validJob; "SERIAL"=(ConvertTo-LthnHandoverHtml $serial);
        "HARDWARE_ROWS"=""; "AFTER_STATUS"=""; "DIFF_ROWS"=""; "NOTES"=""; "INSTALL_LOGS"="";
        "CUSTOMER"=(ConvertTo-LthnHandoverHtml $Customer); "PHONE"=(ConvertTo-LthnHandoverHtml $Phone); "RECEIVED"=(ConvertTo-LthnHandoverHtml $Received); "REPAIR_NOTE"=(ConvertTo-LthnHandoverHtml $RepairNote); "HANDOVER_DATE"=(ConvertTo-LthnHandoverHtml $HandoverDate);
        "QR_SVG"=$svg
    }
    $deviceRows=@("manufacturer","model","serial","bios_version","os","cpu","ram_gb","battery_wear_pct");
    $h="<table class=`"data`"><thead><tr><th>Thông số</th><th>Before</th><th>After</th><th>Thay đổi</th></tr></thead><tbody>"
    $afterDev=Get-LthnHandoverProperty $after "device"
    foreach ($field in $deviceRows) {
        $beforeText=ConvertTo-LthnHandoverValue (Get-LthnHandoverProperty $dev $field)
        if ($null -eq $after) { $afterText="Chưa có After" } else { $afterText=ConvertTo-LthnHandoverValue (Get-LthnHandoverProperty $afterDev $field) }
        if ($null -eq $diff) { $difference="Chưa có diff" } elseif ($beforeText -eq $afterText) { $difference="Không đổi" } else { $difference="Có thay đổi" }
        $h += "<tr><th>" + (ConvertTo-LthnHandoverHtml $field) + "</th><td>" + (ConvertTo-LthnHandoverHtml $beforeText) + "</td><td>" + (ConvertTo-LthnHandoverHtml $afterText) + "</td><td>" + (ConvertTo-LthnHandoverHtml $difference) + "</td></tr>"
    }
    foreach ($section in @("gpus","disks")) {
        foreach ($label in @("Before","After")) {
            if ($label -eq "Before") { $devToRead=$dev } else { $devToRead=$afterDev }
            $items=ConvertTo-LthnHandoverValue (Get-LthnHandoverProperty $devToRead $section)
            $h += "<tr><th>" + $section + " (" + $label + ")</th><td colspan=`"3`">" + (ConvertTo-LthnHandoverHtml $items) + "</td></tr>"
        }
    }
    $h += "</tbody></table>"
    $fields["HARDWARE_ROWS"]=$h
    if ($null -eq $after) { $fields["AFTER_STATUS"]="<strong>Chưa có báo cáo After.</strong>" } else { $fields["AFTER_STATUS"]="Đã đọc report_after.json; thời điểm " + (ConvertTo-LthnHandoverHtml (ConvertTo-LthnHandoverValue (Get-LthnHandoverProperty $after "timestamp"))) }
    $diffItems=@(Get-LthnHandoverDiffItems $diff)
    if ($null -eq $diff) { $fields["DIFF_ROWS"]="Chưa có diff_report.json hoặc report_after.json." } elseif ($diffItems.Count -eq 0) { $fields["DIFF_ROWS"]="Không có thay đổi ở các nhóm được thu thập." } else { $fields["DIFF_ROWS"]=(ConvertTo-LthnHandoverHtml ($diffItems -join [Environment]::NewLine)) }
    $fields["AFTER_STATUS"]=$fields["AFTER_STATUS"] + "<p>Thay đổi phần cứng, thiết bị, ứng dụng và pin (từ diff):</p><p>" + $fields["DIFF_ROWS"] + "</p>"
    $fields["NOTES"]=(ConvertTo-LthnHandoverHtml (ConvertTo-LthnHandoverValue (Get-LthnHandoverProperty $before "notes")))
    $logLines=@()
    foreach ($logFile in @("install_log.txt","tweaks_log.txt")) { $logLines += ("### " + $logFile); $logLines += (Read-LthnHandoverText -Path (Join-Path $jobDir $logFile)) }
    $fields["INSTALL_LOGS"]=(ConvertTo-LthnHandoverHtml ($logLines -join [Environment]::NewLine))

    $rendered=$template; foreach ($name in $fields.Keys) { $rendered=$rendered.Replace(("{{"+$name+"}}"), [string]$fields[$name]) }
    $outputPath = Join-Path $jobDir "handover_report.html"
    if ((Test-Path -LiteralPath $outputPath -PathType Leaf) -and -not $Force) {
        $answer = ""; if ($null -ne $ReadLine) { $answer = & $ReadLine "Biên bản đã có. Ghi đè? [Y/N]: " } else { $answer = Read-Host "Biên bản đã có. Ghi đè? [Y/N]" }
        if ([string]$answer -notmatch "^(?i:Y|YES)$") { Write-Host "Đã giữ nguyên biên bản cũ."; return $null }
    }
    [IO.File]::WriteAllText($outputPath, $rendered, $script:LthnHandoverUtf8)
    return [pscustomobject]@{ JobCode=$validJob; OutputPath=$outputPath; QrPayload=$payload }
}
function Invoke-LthnHandoverReportMenu {
    param([Parameter(Mandatory = $true)][string]$PortableRoot, [Parameter(Mandatory = $true)][string]$TemplatePath, [Parameter(Mandatory = $true)][scriptblock]$ReadLine)
    try {
        $job = & $ReadLine "Mã job để tạo biên bản: "
        if ([string]::IsNullOrWhiteSpace($job)) { Write-Host "Đã huỷ."; return }
        $customer = & $ReadLine "Khách hàng (Enter bỏ qua): "
        $phone = & $ReadLine "Số điện thoại (Enter bỏ qua): "
        $received = & $ReadLine "Ngày/giờ tiếp nhận máy (Enter bỏ qua): "
        $note = & $ReadLine "Ghi chú sửa chữa/hiện trạng (Enter bỏ qua): "
        $date = & $ReadLine "Ngày bàn giao yyyy-MM-dd (Enter = hôm nay): "
        $created = New-LthnHandoverReport -PortableRoot $PortableRoot -JobCode $job -Customer $customer -Phone $phone -Received $received -RepairNote $note -HandoverDate $date -TemplatePath $TemplatePath -ReadLine $ReadLine
        if ($null -ne $created) { Write-Host ("Đã tạo biên bản: " + $created.OutputPath); Write-Host "Biên bản có QR đối chiếu cục bộ. Kiểm tra kỹ dữ liệu trước khi bàn giao." }
    } catch { Write-Warning ("Chưa tạo được biên bản: " + $_.Exception.Message) }
}
