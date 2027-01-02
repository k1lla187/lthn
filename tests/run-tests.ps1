#requires -Version 5.1
# PS5 regression suite. Temp fixtures only; no real winget/SFC/DISM/temp cleanup.
# Run: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1
param([switch]$KeepTemp)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('lthn-overnight-tests-' + [guid]::NewGuid().ToString('N'))
$pass = 0; $fail = 0; $assertions = 0
function Test-Case {
    param([string]$Name,[scriptblock]$Body)
    try { & $Body; $script:pass++; Write-Host ('PASS ' + $Name) }
    catch { $script:fail++; Write-Host ('FAIL ' + $Name + ': ' + $_.Exception.Message) }
}
function Assert-Equal { param($Actual,$Expected,[string]$Label='') ; if ($Actual -cne $Expected) { throw ("$Label expected [$Expected] actual [$Actual]") } ; $script:assertions++ }
function Assert-True { param([bool]$Condition,[string]$Label) ; if (-not $Condition) { throw ("Assertion: $Label") } ; $script:assertions++ }
function Read-Utf8 { param([string]$Path) ; return [IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8) }
function Read-Json { param([string]$Path) ; return ConvertFrom-Json -InputObject (Read-Utf8 $Path) -ErrorAction Stop }
function New-FixtureReport {
    param([string]$Job,[string]$Stage,[string]$Timestamp)
    $r = New-LthnEmptyReport -JobCode $Job -Stage $Stage -Timestamp $Timestamp -Notes 'Synthetic fixture only'
    $r.device.manufacturer = 'FixtureMaker'; $r.device.model = 'Fixture Model'; $r.device.serial = 'TEST-SN-001'; $r.device.bios_version='F.01'; $r.device.os = 'FixtureOS'; $r.device.cpu = 'Fixture CPU'; $r.device.ram_gb=16
    $r.device.gpus = @([pscustomobject]@{ name='Fixture GPU'; status='OK'; is_virtual=$false })
    $r.device.disks = @([pscustomobject]@{ name='Fixture SSD'; model='Test SSD'; status='OK'; health_status='Healthy'; smart_status='no_failure_predicted'; manufacturer='FixtureMaker'; media_type='SSD'; bus_type='NVMe'; size_gb=512 })
    $r.installed_apps = @([pscustomobject]@{ name='Fixture App'; version='1.0'; publisher='FixtureMaker'; source='fixture' })
    return $r
}
function Save-Json {
    param($Object,[string]$Path)
    [IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding($false)))
}
function Invoke-Inputs {
    param([string[]]$Lines)
    $script:queue = New-Object System.Collections.Queue
    foreach ($line in $Lines) { [void]$script:queue.Enqueue($line) }
    return { param([string]$Prompt) ; if ($script:queue.Count -eq 0) { throw ('Hết dữ liệu nhập tại: ' + $Prompt) } ; return [string]$script:queue.Dequeue() }
}
function Invoke-ChoiceStep {
    param([string]$Choice,[string[]]$Lines)
    $reader = Invoke-Inputs -Lines $Lines
    $r = Invoke-LthnMenuStep -Choice $Choice -InputReader $reader
    Assert-Equal $script:queue.Count 0 ('prompt consumed count for menu ' + $Choice)
    $script:queue.Clear()
    return $r
}
# Define unit helpers outside the test try; no interactive input is ever read.
. (Join-Path $repo 'modules\collector.ps1')
. (Join-Path $repo 'modules\diff.ps1')
. (Join-Path $repo 'modules\installer.ps1')
. (Join-Path $repo 'modules\tweaks.ps1')
. (Join-Path $repo 'modules\kb.ps1')
. (Join-Path $repo 'modules\report.ps1')
. (Join-Path $repo 'toolkit.ps1')
try {
    Test-Case 'static: PS5 parser and PowerShell/JSON configuration' {
        foreach ($file in @('run.ps1','toolkit.ps1') + @(Get-ChildItem -LiteralPath (Join-Path $repo 'modules') -Filter '*.ps1' | ForEach-Object FullName)) {
            $tokens=$null; $errors=$null; [void][Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors); Assert-Equal @($errors).Count 0 ('PS5 parse '+$file)
        }
        foreach ($file in @('config\apps.json','config\kb_errors.json')) { $j=Read-Json (Join-Path $repo $file); Assert-True ($null -ne $j) ('JSON '+$file) }
        $catalog = Get-LthnAppCatalog -CatalogPath (Join-Path $repo 'config\apps.json'); Assert-True ($catalog.Packages.Count -ge 1) 'catalog packages'; Assert-True (@($catalog.Packages | ForEach-Object Apps).Count -ge 1) 'catalog apps'
    }
    Test-Case 'kb: offline lookup wifi, 0x422 and formatting' {
        $kbFile=Join-Path $repo 'config\kb_errors.json'; $kb=Get-LthnKnowledgeBase -KbPath $kbFile
        Assert-True ($kb.Entries.Count -ge 12) 'KB entries count'; Assert-Equal @(Search-LthnKnowledgeBase -Kb $kb -Query '0x422').Count 1 'lookup 0x422'; Assert-Equal @(Search-LthnKnowledgeBase -Kb $kb -Query 'wifi').Count 1 'lookup wifi'; Assert-Equal @(Search-LthnKnowledgeBase -Kb $kb -Query '').Count 0 'empty lookup'; Assert-Equal @(Search-LthnKnowledgeBase -Kb $kb -Query 'NO-SUCH-QUERY-XYZ').Count 0 'missing lookup'
        $formatted=Format-LthnKbEntry -Entry @(Search-LthnKnowledgeBase -Kb $kb -Query '0x422')[0]; Assert-True ($formatted -match '0x422') 'KB formatter keeps issue code'
    }
    Test-Case 'installer: catalog, package/personal choices and dedupe' {
        $cat=Get-LthnAppCatalog -CatalogPath (Join-Path $repo 'config\apps.json'); $all=@($cat.Packages | ForEach-Object Apps)
        $one=@(Select-LthnInstallApps -Catalog $cat -Selection 'a1'); Assert-Equal $one.Count 1 'one app'; Assert-True ($one[0].WingetId -match '^[A-Za-z0-9.-]+$') 'id format'
        $group=@(Select-LthnInstallApps -Catalog $cat -Selection 'g1'); Assert-True ($group.Count -ge 1) 'group picks'; $dup=@(Select-LthnInstallApps -Catalog $cat -Selection ('g1,a'+$group[0].Index)); Assert-Equal $dup.Count $group.Count 'duplicate app removed'
        $threw=$false; try { $null=Select-LthnInstallApps -Catalog $cat -Selection 'bad' } catch { $threw=$true }; Assert-True $threw 'bad selection rejected'
        $real=Get-LthnWingetCommand; if ($real.Found) { Write-Host ('INFO winget present; mock test overrides lookup: ' + $real.Path) } else { Assert-True (-not $real.Found) 'winget absent is safe missing result' }
    }
    Test-Case 'installer: mock winget per-app Y/N, cancel selection, exit + log' {
        # Test-Case calls this scriptblock directly so helper overrides resolve; sort.exe is ONLY a harmless process for log/exit checks.
        $mockRoot=Join-Path $tempRoot 'installer'
        [void][IO.Directory]::CreateDirectory($mockRoot)
        $catPath=Join-Path $repo 'config\apps.json'
        . (Join-Path $repo 'modules\installer.ps1')
        function Get-LthnWingetCommand { return [pscustomobject]@{ Found=$true; Path=(Join-Path $env:SystemRoot 'System32\sort.exe'); Message='' } }
        $cat=Get-LthnAppCatalog -CatalogPath $catPath
        $script:selectedApps=@(Select-LthnInstallApps -Catalog $cat -Selection 'g1')
        Assert-True (@($script:selectedApps).Count -ge 2) 'group g1 has multiple apps'
        $reader=Invoke-Inputs -Lines @('g1','Y','N','N','N','N')

        Invoke-LthnInstallMenu -CatalogPath $catPath -PortableRoot $mockRoot -JobCode 'MOCK-WINGET' -ReadLine $reader -TimeoutSeconds 30
        Assert-Equal $script:queue.Count 0 'all per-app prompts consumed'
        $logPath=Join-Path $mockRoot 'output\MOCK-WINGET\install_log.txt'
        Assert-True ([IO.File]::Exists($logPath)) 'mock process log created'
        $log=Read-Utf8 $logPath
        Assert-Equal ([regex]::Matches($log,'START id=')).Count 1 'Y executes first only'
        Assert-True ($log -match ('START id=' + [regex]::Escape($script:selectedApps[0].WingetId))) 'first selected item logged'
        Assert-True ($log -notmatch ('START id=' + [regex]::Escape($script:selectedApps[1].WingetId))) 'N does not run second item'
        Assert-True ($log -match 'STATUS=failed') 'sort exits nonzero; displayed as failed mock'
        . (Join-Path $repo 'modules\installer.ps1')
        function Get-LthnWingetCommand { return [pscustomobject]@{ Found=$true; Path=(Join-Path $env:SystemRoot 'System32\sort.exe'); Message='' } }
        $cancel=Invoke-Inputs -Lines @('g1')
        Invoke-LthnInstallMenu -CatalogPath $catPath -PortableRoot (Join-Path $tempRoot 'cancel') -JobCode 'MOCK-CANCEL' -ReadLine $cancel -TimeoutSeconds 30
        Assert-Equal $script:queue.Count 0 'selection cancel reads one prompt'
        Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot 'cancel\output\MOCK-CANCEL\install_log.txt'))) 'cancel does not invoke mock'
        . (Join-Path $repo 'modules\installer.ps1')
        function Get-LthnWingetCommand { return [pscustomobject]@{ Found=$true; Path=(Join-Path $env:SystemRoot 'System32\sort.exe'); Message='' } }
        $no=Invoke-Inputs -Lines @('a1','N')
        Invoke-LthnInstallMenu -CatalogPath $catPath -PortableRoot (Join-Path $tempRoot 'no') -JobCode 'MOCK-NO' -ReadLine $no -TimeoutSeconds 30
        Assert-Equal $script:queue.Count 0 'N per-app consumes both prompts'
        Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot 'no\output\MOCK-NO\install_log.txt'))) 'N does not invoke mock'
        $script:savedSortPath = Get-LthnWingetCommand; $script:noJobReader=Invoke-Inputs -Lines @('a1','Y')
        function Get-LthnWingetCommand { return [pscustomobject]@{ Found=$true; Path=(Join-Path $env:SystemRoot 'System32\sort.exe'); Message='' } }
        try {
            Invoke-LthnInstallMenu -CatalogPath $catPath -PortableRoot $mockRoot -ReadLine $script:noJobReader -TimeoutSeconds 30 | Out-Null
            $noJobLogs = @(Get-ChildItem -LiteralPath (Join-Path $mockRoot 'output\install_logs') -Filter 'install_*.log' -File)
            Assert-Equal $noJobLogs.Count 1 'no-job install log under output/install_logs'
            Assert-True ((Read-Utf8 $noJobLogs[0].FullName) -match 'STATUS=failed') 'no-job install log records mock failure'
            Assert-True ([IO.Directory]::Exists((Join-Path $mockRoot 'output\install_logs'))) 'no-job output directory exists'
        } finally { . (Join-Path $repo 'modules\installer.ps1'); function Get-LthnWingetCommand { return $script:savedSortPath } }
    }
    Test-Case 'tweaks: synthetic temp dry-run never deletes; repair/UI confirm false never executes' {
        $tw=Join-Path $tempRoot 'tweaks'; $fx=Join-Path $tw 'fake-temp'; $non=Join-Path $fx 'nested'; $appData=Join-Path $tw 'output'
        [void][IO.Directory]::CreateDirectory($fx); [void][IO.Directory]::CreateDirectory($non); [void][IO.Directory]::CreateDirectory($appData)
        $oldFile=Join-Path $fx 'old.tmp'; $newFile=Join-Path $fx 'new.tmp'; $nestedFile=Join-Path $non 'deep.tmp'
        [IO.File]::WriteAllText($oldFile,'old'); [IO.File]::WriteAllText($newFile,'new'); [IO.File]::WriteAllText($nestedFile,'deep')
        [IO.File]::SetLastWriteTimeUtc($oldFile,[DateTime]::UtcNow.AddHours(-80)); [IO.File]::SetLastWriteTimeUtc($newFile,[DateTime]::UtcNow); [IO.File]::SetLastWriteTimeUtc($nestedFile,[DateTime]::UtcNow.AddHours(-80))
        $roots=@(Get-LthnTweakRoots -UserTemp @($fx) -WindowsTemp @($fx)); Assert-Equal $roots.Count 1 'duplicate temp root deduped'; $listed=@(Get-LthnTemporaryFiles -Roots $roots -OlderThanHours 24 -SkipNames @('new.tmp'))
        Assert-True ($listed.Count -ge 1) 'old temp identified'; Assert-True (-not ($listed -contains $nestedFile)) 'nested old file ignored';
        $script:confirmCalls=0; $confirm={ param([string]$Path) $script:confirmCalls++; return $true }
        $res=Invoke-LthnTempCleanup -PortableRoot $tw -JobCode 'DRYRUN' -ConfirmFile $confirm -Roots $roots -OlderThanHours 24 -DryRun -MaxFiles 10
        Assert-Equal $res.Deleted 0 'dry-run deletes zero'; Assert-Equal $script:confirmCalls 0 'dry-run never asks to delete'; Assert-True ([IO.File]::Exists($oldFile)) 'old file remains'; Assert-True ([IO.File]::Exists($newFile)) 'recent remains'; Assert-True ([IO.File]::Exists($nestedFile)) 'nested remains'
        $res2=Invoke-LthnTempCleanup -PortableRoot $tw -JobCode 'DRYRUN' -ConfirmFile $confirm -Roots $roots -OlderThanHours 24 -DryRun -MaxFiles 10; Assert-Equal $res2.Deleted 0 'repeat dry-run zero delete'; Assert-True ([IO.File]::Exists($oldFile)) 'old file still remains'
        foreach ($act in @('sfc','dism')) {
            $noop=Invoke-LthnSafeRepair -Action $act -PortableRoot $appData -JobCode 'DRYRUN'; Assert-True (-not $noop.Executed) ('repair without Confirm '+$act)
            $dr=Invoke-LthnSafeRepair -Action $act -PortableRoot $appData -JobCode 'DRYRUN' -Confirm -DryRun; Assert-True (-not $dr.Executed) ('repair DryRun '+$act)
            $actionPick = $(if ($act -eq 'sfc') { '2' } else { '3' }); Invoke-LthnTempCleanup -PortableRoot $appData -JobCode 'DRYRUN' -ConfirmFile $confirm -Roots $roots -OlderThanHours 24 -DryRun | Out-Null; $reader=Invoke-Inputs -Lines @('772',$actionPick,'N'); Invoke-LthnTweaksMenu -PortableRoot $appData -ReadLine $reader; Assert-Equal $script:queue.Count 0 ('repair menu N '+$act)
        }
        $reader=Invoke-Inputs -Lines @('772','1','24'); Invoke-LthnTweaksMenu -PortableRoot $appData -ReadLine $reader -DryRun; Assert-Equal $script:queue.Count 0 'temp dry-run menu prompts'; Assert-True ([IO.File]::Exists($oldFile)) 'menu dry-run preserves old file'
        Assert-True (Test-Path -LiteralPath (Join-Path $appData 'output\772\tweaks_log.txt')) 'tweaks logs under temp root'
    }
    Test-Case 'diff: full synthetic before/after (battery null, RAM, apps; no output writes)' {
        $diffRoot=Join-Path $tempRoot 'diff'; [void][IO.Directory]::CreateDirectory($diffRoot)
        $b=New-FixtureReport -Job 'LTHN-2026-9001' -Stage 'before' -Timestamp '2027-01-02T09:00:02+07:00'
        $a=New-FixtureReport -Job 'LTHN-2026-9001' -Stage 'after' -Timestamp '2027-01-02T10:00:02+07:00'
        $b.device.battery_wear_pct=$null; $a.device.battery_wear_pct=12.5; $a.device.ram_gb=32; $a.device.bios_version='F.02'
        $a.installed_apps=@($b.installed_apps + ([pscustomobject]@{ name='Added App'; version='2.0'; publisher='FixtureMaker'; source='fixture' }))
        $beforePath=Join-Path $diffRoot 'before.json'; $afterPath=Join-Path $diffRoot 'after.json'; Save-Json $b $beforePath; Save-Json $a $afterPath
        $diff=Compare-DeviceReports -BeforePath $beforePath -AfterPath $afterPath
        Assert-True ($null -ne $diff) 'diff object'; $names=@($diff.PSObject.Properties.Name); Write-Host ('INFO diff keys: ' + ($names -join ','))
        Assert-Equal $diff.Battery.Status 'unavailable' 'null battery before is unavailable'
        $ram=@($diff.Hardware | Where-Object { $_.field -eq 'ram_gb' }); $bios=@($diff.Hardware | Where-Object { $_.field -eq 'bios_version' })
        Assert-True ($ram.Count -eq 1 -and [int]$ram[0].before -eq 16 -and [int]$ram[0].after -eq 32) 'RAM change shown'
        Assert-True ($bios.Count -eq 1 -and [string]$bios[0].after -eq 'F.02') 'BIOS change shown'
        $newNames=@($diff.Apps.new | ForEach-Object { $_.name }); Assert-True ($newNames -contains 'Added App') 'added app shown'
        Assert-True ([IO.File]::Exists($afterPath)) 'after fixture remains unchanged'
    }
    Test-Case 'report: A4 HTML, escaping, diff, overwrite Y/N and native QR geometry' {
        . (Join-Path $repo 'modules\qrcode.ps1')
        $rp=Join-Path $tempRoot 'report'
        $jobDir=Join-Path $rp 'output\LTHN-2026-9001'
        [void][IO.Directory]::CreateDirectory($jobDir)
        $b=New-FixtureReport -Job 'LTHN-2026-9001' -Stage 'before' -Timestamp '2027-01-02T09:00:02+07:00'
        $b.notes='note <script>alert(1)</script> & synthetic'
        Save-Json $b (Join-Path $jobDir 'report_before.json')
        $a=New-FixtureReport -Job 'LTHN-2026-9001' -Stage 'after' -Timestamp '2027-01-02T10:00:02+07:00'
        $a.device.ram_gb=32
        $a.device.bios_version='F.02'
        $a.installed_apps=@($b.installed_apps + ([pscustomobject]@{ name='Added App'; version='2.0'; publisher='FixtureMaker'; source='fixture' }))
        Save-Json $a (Join-Path $jobDir 'report_after.json')
        $utf8=(New-Object Text.UTF8Encoding($false))
        [IO.File]::WriteAllText((Join-Path $jobDir 'install_log.txt'),'<img src=x onerror=alert(1)> synthetic log',$utf8)
        [IO.File]::WriteAllText((Join-Path $jobDir 'tweaks_log.txt'),'synthetic tweaks log',$utf8)
        $params=@{PortableRoot=$rp; JobCode='LTHN-2026-9001'; Customer='Customer <b>X</b>'; Phone='0900 & test'; Received='2027-01-02'; RepairNote='note <script>x</script>'; HandoverDate='2027-01-02'; TemplatePath=(Join-Path $repo 'templates\handover.html'); Force=$true}
        $res=New-LthnHandoverReport @params
        $htmlPath=Join-Path $jobDir 'handover_report.html'
        Assert-True ([IO.File]::Exists($htmlPath)) 'report created'
        $html=Read-Utf8 $htmlPath
        Assert-True ($html -match 'A4 portrait') 'A4 portrait'
        Assert-True ($html -match 'Times New Roman') 'serif font'
        Assert-True ($html -match 'LTHN-2026-9001') 'job code in report'
        Assert-True ($html -match 'TEST-SN-001') 'serial present'
        Assert-True ($html -match ([regex]::Escape('LTHN-2026-9001'))) 'job code in report' ; Assert-True ($html -match 'Added App') 'added app embedded' ; Assert-True ($html -match 'ram_gb') 'hardware rows embedded'
        Assert-True ($html -match 'F.02') 'BIOS after in table'
        Assert-True ($html -match 'synthetic tweaks log') 'tweaks log embedded'
        Assert-True ($html -match '&lt;script&gt;') 'notes HTML escaped'
        Assert-True ($html -notmatch '<script>') 'no unescaped script tag'
        Assert-True ($html -match '&lt;img') 'log HTML escaped'
        Assert-True ($html -notmatch 'onerror=alert(1)<') 'no unescaped image tag'
        Assert-True ($html -match '<svg') 'verified local QR embedded'
        Assert-Equal ([regex]::Matches($html,'<svg\b').Count) 1 'single inline QR'
        $svgText=[regex]::Match($html,'<svg\b[^>]*>.*?</svg>').Value
        $xml=New-Object Xml.XmlDocument; $xml.XmlResolver=$null; $xml.LoadXml($svgText)
        $verifiedRows=New-Object Collections.Generic.List[string]
        $grid=[char[]](('0'*37)*37).Clone()
        foreach($run in [regex]::Matches($svgText,'M(\d+) (\d+)h(\d+)v1h-(\d+)z')) { $gx=[int]$run.Groups[1].Value; $gy=[int]$run.Groups[2].Value; $gw=[int]$run.Groups[3].Value; Assert-Equal ([int]$run.Groups[3].Value) ([int]$run.Groups[4].Value) 'balanced QR run'; for($i=0;$i -lt $gw;$i++){$grid[$gy*37+$gx+$i]='d'} }
        for($i=0;$i -lt 29;$i++){ $cells=@(); for($j=0;$j -lt 29;$j++){ if($grid[(($i+4)*37)+($j+4)] -eq 'd'){ $cells+= '1' } else { $cells+='0' } }; $verifiedRows.Add((-join $cells)) }
        $qrExpected=New-LthnClassicQrMatrix -Text $res.QrPayload -Version 3
        Assert-Equal ([string]::Join('', $verifiedRows.ToArray())) ([string]::Join('',[string[]]$qrExpected.Rows)) 'reported SVG geometry matches local classic encoder modules'
        Assert-True ($html -notmatch 'QR chưa phát hành') 'withheld QR warning removed'
        Assert-True (-not $html.Contains('{{JOB_CODE}}')) 'job token replaced'
        Assert-True ($html.Contains('&lt;script&gt;alert(1)&lt;/script&gt;')) 'before notes escaped embedded'
        Assert-Equal $res.QrPayload 'LTHN-2026-9001|TEST-SN-001|2027-01-02' 'QR intended payload retained for later review'
        [IO.File]::WriteAllText($htmlPath,'SENTINEL',[Text.Encoding]::UTF8)
        $n=Invoke-Inputs -Lines @('N')
        $params.ReadLine=$n
        $params.Force=$false
        $kept=New-LthnHandoverReport @params
        Assert-Equal $script:queue.Count 0 'overwrite N one prompt'
        Assert-True ($null -eq $kept) 'N returns null'
        Assert-Equal (Read-Utf8 $htmlPath) 'SENTINEL' 'N preserves old report'
        $y=Invoke-Inputs -Lines @('Y')
        $params.ReadLine=$y
        $again=New-LthnHandoverReport @params
        Assert-Equal $script:queue.Count 0 'overwrite Y one prompt'
        $renderedAgain=Read-Utf8 $htmlPath
        Assert-True ($renderedAgain -match 'BIÊN BẢN BÀN GIAO') 'Y overwrites HTML'
        Assert-True ($renderedAgain -match '<svg') 'overwrite retains verified QR'
    }
    Test-Case 'qr: UTF8 geometry matches encoder; empty input is rejected' {
        . (Join-Path $repo 'modules\qrcode.ps1')
        foreach($sample in @('abc','hồ sơ','a"b','LTHN-2026-9001|TEST-SN-001|2027-01-02')) {
            $qr=New-LthnClassicQrMatrix -Text $sample -Version 3
            $actual=New-LthnQrSvg -Text $sample
            $expectedRows=$qr.Rows -join ''
            $svgMask=[regex]::Matches($actual,'M(\d+) (\d+)h(\d+)v1h-(\d+)z'); $checked=0
            foreach($m in $svgMask){$x=[int]$m.Groups[1].Value-4;$y=[int]$m.Groups[2].Value-4;$len=[int]$m.Groups[3].Value;Assert-Equal $len ([int]$m.Groups[4].Value) 'balanced SVG run';Assert-True ($x -ge 0 -and $x+$len -le 29 -and $y -ge 0 -and $y -lt 29) 'SVG run inside symbol';for($k=0;$k -lt $len;$k++){ $checked++; Assert-True ($expectedRows.Substring($y*29+$x+$k,1) -eq '1') 'dark module matches original matrix' }}
            Assert-Equal $checked ([regex]::Matches($expectedRows,'1').Count) 'all dark runs emitted once'
        }
        $empty=$false; try { $null=New-LthnQrSvg -Text '' } catch {$empty=$true}; Assert-True $empty 'empty payload rejected'
    }
    Test-Case 'menu: initialize global functions and route choices 0–7 without side effects' {
        . (Join-Path $repo 'modules\collector.ps1')
        $global:localPathsBefore=@(Get-ChildItem -LiteralPath (Join-Path $repo 'output') -Directory -Force -ErrorAction Stop | % FullName)
        $before=(Get-Location).ProviderPath
        Initialize-LthnMenuModules -Root $repo
        Assert-Equal (Get-Location).ProviderPath $before 'init does not chdir'
        foreach ($fn in @('Get-LthnKnowledgeBase','Invoke-LthnKbMenu','Compare-DeviceReports','Invoke-LthnInstallMenu','Invoke-LthnTweaksMenu','Invoke-LthnHandoverReportMenu')) { Assert-True ([bool](Get-Command $fn -CommandType Function -ErrorAction SilentlyContinue)) ('menu global function '+$fn) }
        $global:mc=@()
        function global:Invoke-LthnMenuCollect { param([Parameter(Mandatory=$true)][ValidateSet('before','after')][string]$Stage) $global:mc += ('legacy-module '+$Stage) }
        function global:Invoke-LthnMenuCompare { param($ReadLine) $global:mc += 'Compare' }
        function global:Invoke-LthnInstallMenu { param($CatalogPath,$PortableRoot,$JobCode,$ReadLine,$TimeoutSeconds) $global:mc += 'Install' }
        function global:Invoke-LthnTweaksMenu { param($PortableRoot,$JobCode,$ReadLine) $global:mc += 'Tweaks' }
        function global:Invoke-LthnKbMenu { param($KbPath,$ReadLine) $global:mc += 'KB' }
        function global:Invoke-LthnHandoverReportMenu { param($PortableRoot,$TemplatePath,$ReadLine) $global:mc += 'Report' }
        # ReadLine absent intentionally, like the legacy module-helpers; reject the two observe inputs before any export.
        $global:mc=@()
        $cases=@(@('1',@('!invalid!','')),@('2',@('!invalid!','')),@('3',@()),@('4',@('MOCK-JOB')),@('5',@('MOCK-JOB','')),@('6',@()),@('7',@()),@('0',@()))
        foreach ($c in $cases) {
            $reader=Invoke-Inputs -Lines $c[1]
            $result=Invoke-LthnMenuStep -Choice $c[0] -InputReader $reader
            if ($c[0] -eq '0') { Assert-True (-not $result) 'choice 0 exits' } else { Assert-True $result ('choice continues '+$c[0]) }
        }
        Assert-True ($global:mc -contains 'Install') 'menu choice 4 delegated to mock'
        Assert-True ($global:mc -contains 'Compare') 'menu choice 3 delegated to mock'
        Assert-Equal (@($global:mc | Where-Object { $_ }) -join ',') 'Compare,Install,Tweaks,KB,Report' 'observe routes bypass legacy module mocks; other routes still work'
        # Regression: the current wrapper receives a typed reader containing deliberately invalid job.
        # Use empty note also, so absence of ReadLine binding error is observed in real function execution.
        function global:Resolve-LthnJobCode { param($JobCode) throw ('Stale outer validator called '+$JobCode) }
        $reader=Invoke-Inputs -Lines @('!invalid!','')
        $global:mc=@()
        $global:menuWarnings=@()
        $result=Invoke-LthnMenuStep -Choice 1 -InputReader $reader -WarningVariable menuWarnings -WarningAction SilentlyContinue 4>$null
        Assert-Equal $script:queue.Count 0 'current handler reads both mocked prompts'
        Assert-Equal @($menuWarnings | Where-Object { $_ -and $_.Message -match 'ReadLine|parameter name|Hết dữ liệu nhập' }).Count 0 'binding and input errors absent'
        Assert-True (@($menuWarnings | Where-Object { $_ -and $_.ToString() -match 'JobCode không hợp lệ' }).Count -ge 1) 'current observer resolves validator inside its function scope'
        Assert-Equal @($global:mc | Where-Object { $_ -like 'legacy-module*' }).Count 0 'legacy module callback unreachable'
        Assert-Equal @(Get-ChildItem -LiteralPath (Join-Path $repo 'output') -Directory -Force -ErrorAction Stop | % FullName).Count $global:localPathsBefore.Count 'menu test creates no output prefix in repo'
    }
} catch { Write-Host ('UNHANDLED: ' + $_.Exception.Message + ' AT ' + $_.InvocationInfo.PositionMessage); $fail++; } finally { if (-not $KeepTemp -and [IO.Directory]::Exists($tempRoot)) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue } }
Write-Host ('RESULT pass=' + $pass + ' fail=' + $fail + ' assertions=' + $assertions + ' temp=' + $tempRoot)
if ($fail -gt 0) { exit 1 }
exit 0
