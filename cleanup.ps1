# Очистка системы Windows 7–11 (плагин RDS «Очистка системы»). MODE: scan — только подсчёт, clean — удаление выбранного.
$ErrorActionPreference = 'SilentlyContinue'
$Mode = '%RDS_MODE%'; $What = ('%RDS_P_what%' -split ',') | Where-Object { $_ }; $AgeS = '%RDS_P_age%'; if ($AgeS -notmatch '^\d+$') { $AgeS = '1' }; $Age = [int]$AgeS   # в «Анализе» параметра нет — считаем как для «старше 1 дня»
if ($Mode -eq 'scan') { $What = @('temp','wu','recycle','dumps','do','thumbs','browsers','logs','dism') }
function Prog([string]$st, [int]$pct, [string]$txt) {
    if (-not $env:RDS_PROGRESS) { return }
    try { [IO.File]::WriteAllText($env:RDS_PROGRESS, ($st + '|' + $pct + '|-1|' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + '|' + $txt), (New-Object Text.UTF8Encoding $false)) } catch {}
}
function Say([string]$t) { [Console]::Out.WriteLine($t) }   # не Write-Output: из функции он попал бы в возвращаемую сумму
function Mb([double]$b) { '{0:N0} МБ' -f ($b / 1MB) }
$cutoff = (Get-Date).AddDays(-[Math]::Max(0, $Age))
# файлы rds-* (rds-job-*.ps1/.prog — работающее задание агента) не трогаем
function Files([string[]]$paths, [bool]$aged) {
    $all = @()
    foreach ($p in $paths) { if (Test-Path -LiteralPath $p) { $all += Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike 'rds-*' -and (-not $aged -or $_.LastWriteTime -lt $cutoff) } } }
    $all
}
function Sweep([string]$name, [string[]]$paths, [bool]$aged) {
    $f = @(Files $paths $aged); $size = ($f | Measure-Object Length -Sum).Sum
    if ($Mode -eq 'scan') { Say ('  {0,-38} {1,10}  ({2} файлов)' -f $name, (Mb $size), $f.Count); return [double]$size }
    $freed = 0.0
    foreach ($x in $f) { try { $l = $x.Length; Remove-Item -LiteralPath $x.FullName -Force -ErrorAction Stop; $freed += $l } catch {} }
    foreach ($p in $paths) { if (Test-Path -LiteralPath $p) { Get-ChildItem -LiteralPath $p -Recurse -Force -Directory -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { if (-not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } } } }
    Say ('  {0,-38} освобождено {1}' -f $name, (Mb $freed)); return $freed
}
$users = @(Get-ChildItem 'C:\Users' -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','Default User','All Users') } | ForEach-Object { $_.FullName })
$sysDrive = $env:SystemDrive; if (-not $sysDrive) { $sysDrive = 'C:' }
$free0 = (Get-PSDrive $sysDrive.TrimEnd(':')).Free
Say ($(if ($Mode -eq 'scan') { 'Анализ (ничего не удаляется):' } else { 'Очистка:' }))
$total = 0.0; $n = 0; $cnt = $What.Count
foreach ($w in $What) {
    $n++; Prog 'clean' ([int](100 * ($n - 1) / [Math]::Max(1, $cnt))) $w
    switch ($w) {
        'temp' {
            $p = @("$env:windir\Temp") + ($users | ForEach-Object { "$_\AppData\Local\Temp" })
            $total += Sweep ("Временные файлы (старше $Age дн.)") $p $true }
        'wu' {
            if ($Mode -ne 'scan') { Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue }
            $total += Sweep 'Кэш обновлений Windows' @("$env:windir\SoftwareDistribution\Download") $false
            if ($Mode -ne 'scan') { Start-Service bits, wuauserv -ErrorAction SilentlyContinue -WarningAction SilentlyContinue } }
        'recycle' {
            $rb = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root + '$Recycle.Bin' })
            $total += Sweep 'Корзина (все пользователи)' $rb $false }
        'dumps' {
            $p = @("$env:windir\Minidump", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$env:windir\LiveKernelReports") + ($users | ForEach-Object { "$_\AppData\Local\CrashDumps" })
            $total += Sweep 'Дампы и отчёты об ошибках' $p $false
            if (Test-Path "$env:windir\MEMORY.DMP") { $s = (Get-Item "$env:windir\MEMORY.DMP" -Force).Length; if ($Mode -eq 'scan') { Say ('  {0,-38} {1,10}' -f 'MEMORY.DMP', (Mb $s)) } else { Remove-Item "$env:windir\MEMORY.DMP" -Force; Say ('  {0,-38} освобождено {1}' -f 'MEMORY.DMP', (Mb $s)) }; $total += $s } }
        'do' {
            if ($Mode -ne 'scan') {   # файлы держит служба DoSvc: штатная очистка (Win10+) или остановка службы
                if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) { $f0 = (Get-PSDrive $sysDrive.TrimEnd(':')).Free; Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue *> $null; $d = [Math]::Max([double]0, [double]((Get-PSDrive $sysDrive.TrimEnd(':')).Free - $f0)); Say ('  {0,-38} освобождено {1}' -f 'Кэш оптимизации доставки', (Mb $d)); $total += $d; break }
                Stop-Service dosvc -Force -ErrorAction SilentlyContinue }
            $total += Sweep 'Кэш оптимизации доставки' @("$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache", "$env:windir\SoftwareDistribution\DeliveryOptimization") $false
            if ($Mode -ne 'scan') { Start-Service dosvc -ErrorAction SilentlyContinue -WarningAction SilentlyContinue } }
        'thumbs' {
            $p = $users | ForEach-Object { "$_\AppData\Local\Microsoft\Windows\Explorer" }
            $f = @(foreach ($d in $p) { Get-ChildItem -LiteralPath $d -Filter 'thumbcache_*.db' -Force -ErrorAction SilentlyContinue }); $s = ($f | Measure-Object Length -Sum).Sum
            if ($Mode -eq 'scan') { Say ('  {0,-38} {1,10}' -f 'Кэш эскизов', (Mb $s)) } else { $fr = 0.0; foreach ($x in $f) { try { $l = $x.Length; Remove-Item -LiteralPath $x.FullName -Force -ErrorAction Stop; $fr += $l } catch {} }; Say ('  {0,-38} освобождено {1} (занятые проводником пропущены)' -f 'Кэш эскизов', (Mb $fr)); $s = $fr }
            $total += $s }
        'browsers' {
            $p = foreach ($u in $users) {
                foreach ($b in @('Google\Chrome', 'Microsoft\Edge', 'Yandex\YandexBrowser', 'BraveSoftware\Brave-Browser')) {
                    Get-ChildItem -LiteralPath "$u\AppData\Local\$b\User Data" -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)\Cache"; "$($_.FullName)\Code Cache"; "$($_.FullName)\GPUCache" } }
                Get-ChildItem -LiteralPath "$u\AppData\Local\Mozilla\Firefox\Profiles" -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)\cache2" } }
            $total += Sweep 'Кэш браузеров (не пароли и не история)' @($p) $false }
        'logs' {
            $total += Sweep ("Журналы установки и CBS (старше $Age дн.)") @("$env:windir\Logs\CBS", "$env:windir\Logs\DISM", "$env:windir\Panther", "$env:windir\inf\setupapi.dev.log.old") $true }
        'dism' {
            if ($Mode -eq 'scan') { Say ('  {0,-38} {1,10}' -f 'Хранилище компонентов (WinSxS)', 'оценка — DISM /AnalyzeComponentStore'); }
            else {
                Prog 'dism' 0 'DISM: очистка хранилища компонентов (10–40 мин)'
                $d = & dism.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart 2>&1 | ForEach-Object { ([string]$_ -replace '\[[= ]*[\d.,]*%[= ]*\]', '').Trim() } | Where-Object { $_ } | Select-Object -Last 1
                Say ('  {0,-38} {1}' -f 'Хранилище компонентов (WinSxS)', ($d -join ' ')) } }
    }
}
$free1 = (Get-PSDrive $sysDrive.TrimEnd(':')).Free
if ($Mode -eq 'scan') { Say ''; Say ('Можно освободить около {0}. Свободно на диске {1} сейчас: {2}' -f (Mb $total), $sysDrive, (Mb $free0)) }
else { Say ''; Say ('Свободно на диске {0} было {1}, стало {2} (+{3})' -f $sysDrive, (Mb $free0), (Mb $free1), (Mb ([Math]::Max([double]0, [double]($free1 - $free0))))) }
Prog 'done' 100 'готово'
exit 0
