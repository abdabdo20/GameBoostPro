<#
.SYNOPSIS
    GameBoost Pro v3.0 — AI Diagnostic & Auto-Fix Engine
    Developer: abdol
    Works 100% offline with built-in smart diagnostics + optional Gemini API key.
#>

function Get-AIConfigPath {
    return (Join-Path $script:AppBrand.DataDir 'config.json')
}

function Load-AIConfig {
    $p = Get-AIConfigPath
    if (Test-Path $p) {
        try {
            $raw = Get-Content -Path $p -Raw -Encoding UTF8
            if ($raw) { return ($raw | ConvertFrom-Json) }
        } catch {}
    }
    return [PSCustomObject]@{ GeminiApiKey = '' }
}

function Save-AIConfig([string]$ApiKey) {
    try {
        $obj = @{ GeminiApiKey = ($ApiKey -as [string]).Trim() }
        $obj | ConvertTo-Json | Set-Content -Path (Get-AIConfigPath) -Encoding UTF8
        return $true
    } catch { return $false }
}

function Get-DriverHealthReport {
    $broken = New-Object System.Collections.Generic.List[object]
    $old    = New-Object System.Collections.Generic.List[object]
    $keyOk  = New-Object System.Collections.Generic.List[object]
    $now    = Get-Date

    # 1) Detect devices with driver errors / missing drivers (Code 10, 28, 43, etc.)
    try {
        $errs = Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object {
            $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 0
        }
        foreach ($d in $errs) {
            # Ignore code 22 (manually disabled by user) if needed? Keep it clearly labeled
            $code = [int]$d.ConfigManagerErrorCode
            $hintAr = switch ($code) {
                28 { 'التعريف مفقود (يحتاج تثبيت)' }
                10 { 'الجهاز لا يعمل (قد يحتاج تحديث/إعادة تثبيت التعريف)' }
                43 { 'توقف الجهاز بسبب خطأ في التعريف أو العتاد' }
                22 { 'الجهاز معطّل يدوياً' }
                default { "خطأ في الجهاز (Code $code)" }
            }
            $hintEn = switch ($code) {
                28 { 'Missing driver (needs installation)' }
                10 { 'Device failed to start (reinstall/update driver)' }
                43 { 'Device reported problem / driver crash' }
                22 { 'Device is manually disabled' }
                default { "Device error (Code $code)" }
            }
            $broken.Add([PSCustomObject]@{
                Name   = if ($d.Name) { $d.Name } else { 'Unknown Device' }
                Code   = $code
                HintAr = $hintAr
                HintEn = $hintEn
                Class  = $d.PNPClass
            })
        }
    } catch {}

    # 2) Check age & versions of core signed drivers (GPU, Network/Wi-Fi, Audio)
    try {
        $signed = Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop | Where-Object {
            $_.DeviceClass -in @('DISPLAY','NET','MEDIA') -and $_.DeviceName -and $_.DriverDate
        }
        $seen = @{}
        foreach ($s in $signed) {
            if ($seen.ContainsKey($s.DeviceName)) { continue }
            $seen[$s.DeviceName] = $true
            # Skip virtual/WAN/miniport noise
            if ($s.DeviceName -match 'WAN Miniport|Virtual|Loopback|Kernel Debug|Teredo|IPHTTPS|6to4|Hyper-V|RAS Async|Microsoft Wi-Fi Direct') { continue }
            try {
                $dt = $s.DriverDate
                if ($dt -is [string]) { $dt = [Management.ManagementDateTimeConverter]::ToDateTime($dt) }
                $years = [math]::Round(($now - $dt).TotalDays / 365.25, 1)
                $entry = [PSCustomObject]@{
                    Name     = $s.DeviceName
                    Class    = $s.DeviceClass
                    Provider = $s.DriverProviderName
                    Version  = $s.DriverVersion
                    DateStr  = $dt.ToString('yyyy-MM-dd')
                    AgeYears = $years
                }
                if ($s.DeviceClass -eq 'DISPLAY' -and $years -ge 2.0) {
                    $old.Add($entry)
                } elseif ($s.DeviceClass -eq 'NET' -and $years -ge 4.0) {
                    $old.Add($entry)
                } elseif ($s.DeviceClass -eq 'MEDIA' -and $years -ge 5.0) {
                    $old.Add($entry)
                } else {
                    $keyOk.Add($entry)
                }
            } catch {}
        }
    } catch {}

    return [PSCustomObject]@{
        BrokenCount = $broken.Count
        OldCount    = $old.Count
        Broken      = $broken
        Outdated    = $old
        CoreOk      = $keyOk
    }
}

function Invoke-SystemDiagnosis {
    param([switch]$IncludePing)

    $findings = New-Object System.Collections.Generic.List[object]
    $fixIds   = [System.Collections.Generic.HashSet[string]]::new()
    $score    = 100

    # 1) RAM Analysis
    $mem = Get-MemoryStats
    $topProcs = @()
    try {
        $topProcs = Get-Process -ErrorAction SilentlyContinue |
            Sort-Object WorkingSet64 -Descending |
            Select-Object -First 3 |
            ForEach-Object { "$($_.ProcessName) ($([math]::Round($_.WorkingSet64 / 1MB)) MB)" }
    } catch {}
    $topProcStr = if ($topProcs) { $topProcs -join ', ' } else { 'N/A' }

    if ($mem.Percent -ge 75) {
        $score -= 18
        $fixIds.Add('ram_free_now') | Out-Null
        $fixIds.Add('ram_browser_sleep') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'critical'; Cat = 'RAM'
            TitleAr = "استهلاك الرام مرتفع ($($mem.Percent)%)"
            TitleEn = "High RAM Usage ($($mem.Percent)%)"
            DescAr  = "المستخدم $($mem.UsedGB) / $($mem.TotalGB) GB. أعلى البرامج: $topProcStr"
            DescEn  = "Used $($mem.UsedGB) / $($mem.TotalGB) GB. Top apps: $topProcStr"
            Fixes   = @('ram_free_now','ram_browser_sleep')
        })
    } elseif ($mem.Percent -ge 55) {
        $score -= 8
        $fixIds.Add('ram_free_now') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'warn'; Cat = 'RAM'
            TitleAr = "استهلاك الرام متوسط ($($mem.Percent)%)"
            TitleEn = "Moderate RAM Usage ($($mem.Percent)%)"
            DescAr  = "المستخدم $($mem.UsedGB) / $($mem.TotalGB) GB. تفريغ الرام يعطي أداء أسرع للألعاب."
            DescEn  = "Used $($mem.UsedGB) / $($mem.TotalGB) GB. Trimming RAM frees headroom for games."
            Fixes   = @('ram_free_now')
        })
    } else {
        $findings.Add([PSCustomObject]@{
            Severity = 'good'; Cat = 'RAM'
            TitleAr = "حالة الرام ممتازة ($($mem.Percent)%)"
            TitleEn = "RAM Health Excellent ($($mem.Percent)%)"
            DescAr  = "المستخدم $($mem.UsedGB) / $($mem.TotalGB) GB — مساحة مريحة للألعاب."
            DescEn  = "Used $($mem.UsedGB) / $($mem.TotalGB) GB — plenty of headroom."
            Fixes   = @()
        })
    }

    # 2) Temp Junk Size (fast bounded scan)
    $tempBytes = 0
    $tempCount = 0
    try {
        $items = Get-ChildItem -Path $env:TEMP -File -Force -ErrorAction SilentlyContinue | Select-Object -First 800
        foreach ($it in $items) { $tempBytes += $it.Length; $tempCount++ }
    } catch {}
    $tempMB = [math]::Round($tempBytes / 1MB, 1)
    if ($tempMB -ge 200) {
        $score -= 10
        $fixIds.Add('tool_temp') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'warn'; Cat = 'Cleanup'
            TitleAr = "ملفات مؤقتة كثيرة (~$tempMB MB+)"
            TitleEn = "High Temp Junk (~$tempMB MB+)"
            DescAr  = "يُفضّل تنظيف الملفات المؤقتة وسلة المحذوفات لتحرير مساحة وتسريع النظام."
            DescEn  = "Clean temp files and Recycle Bin to reclaim space and keep Windows snappy."
            Fixes   = @('tool_temp')
        })
    } else {
        $findings.Add([PSCustomObject]@{
            Severity = 'good'; Cat = 'Cleanup'
            TitleAr = "الملفات المؤقتة نظيفة (~$tempMB MB)"
            TitleEn = "Temp Storage Clean (~$tempMB MB)"
            DescAr  = "لا توجد ملفات مؤقتة زائدة تبطئ الجهاز حالياً."
            DescEn  = "No excessive temporary clutter detected."
            Fixes   = @()
        })
    }

    # 3) Power Plan
    $planName = 'Unknown'
    try {
        $planLine = (powercfg /getactivescheme 2>$null) -join ' '
        if ($planLine -match '\((.+)\)') { $planName = $matches[1] }
    } catch {}
    if ($planName -match 'Balanced|Power saver|متوازن|توفير') {
        $score -= 12
        $fixIds.Add('perf_powerplan') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'warn'; Cat = 'Power'
            TitleAr = "خطة الطاقة ليست للأداء الأقصى ($planName)"
            TitleEn = "Sub-optimal Power Plan ($planName)"
            DescAr  = "تفعيل خطة الأداء الأقصى يمنع خنق المعالج أثناء الألعاب الثقيلة."
            DescEn  = "Switching to Ultimate Performance prevents CPU throttling in games."
            Fixes   = @('perf_powerplan')
        })
    } else {
        $findings.Add([PSCustomObject]@{
            Severity = 'good'; Cat = 'Power'
            TitleAr = "خطة الطاقة مضبوطة للأداء ($planName)"
            TitleEn = "Performance Power Plan Active ($planName)"
            DescAr  = "المعالج يعمل بأعلى كفاءة."
            DescEn  = "CPU is configured for peak responsiveness."
            Fixes   = @()
        })
    }

    # 4) Game Mode & Network Throttling
    $gmVal = $null
    try {
        $gmVal = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -ErrorAction SilentlyContinue).AutoGameModeEnabled
    } catch {}
    if ($gmVal -ne 1) {
        $score -= 8
        $fixIds.Add('game_gamemode') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'warn'; Cat = 'Gaming'
            TitleAr = "Game Mode غير مفعّل أو غير مضبوط للألعاب"
            TitleEn = "Game Mode Not Optimized"
            DescAr  = "تفعيل Game Mode وإيقاف التسجيل بالخلفية يحسن ثبات الإطارات FPS."
            DescEn  = "Enabling Game Mode and disabling background DVR improves frame pacing."
            Fixes   = @('game_gamemode')
        })
    }

    $nti = $null
    try {
        $nti = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'NetworkThrottlingIndex' -ErrorAction SilentlyContinue).NetworkThrottlingIndex
    } catch {}
    if ($null -ne $nti -and $nti -ne -1 -and $nti -ne 0xFFFFFFFF) {
        $score -= 10
        $fixIds.Add('net_throttle_off') | Out-Null
        $fixIds.Add('net_tcp') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'warn'; Cat = 'Network'
            TitleAr = "تقييد الشبكة أثناء الألعاب مفعّل"
            TitleEn = "Network Throttling Enabled"
            DescAr  = "إيقاف NetworkThrottlingIndex وتحسين TCP يقللان الـ Ping والتقطيع."
            DescEn  = "Disabling NetworkThrottlingIndex and tuning TCP reduces jitter & lag."
            Fixes   = @('net_throttle_off','net_tcp')
        })
    }

    # 5) Telemetry Service
    $dt = Get-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue
    if ($dt -and $dt.StartType -ne 'Disabled') {
        $score -= 6
        $fixIds.Add('priv_telemetry') | Out-Null
        $findings.Add([PSCustomObject]@{
            Severity = 'info'; Cat = 'Privacy'
            TitleAr = "خدمة التتبع (DiagTrack) ما زالت نشطة"
            TitleEn = "Telemetry Service (DiagTrack) Active"
            DescAr  = "تعطيلها يقلل نشاط الخلفية ويحمي الخصوصية."
            DescEn  = "Disabling DiagTrack cuts background overhead and improves privacy."
            Fixes   = @('priv_telemetry')
        })
    }

    # 6) Wi-Fi (5GHz / 2.4GHz) & DNS Health
    $net = Get-LiveNetworkSummary
    $wifiDetail = ''
    $avgPing = $null
    if ($net.Mode -eq 'Wi-Fi') {
        $bandInfo = ''
        $sig = $net.Signal
        try {
            $wlan = & netsh wlan show interfaces 2>$null
            $rLine = ($wlan | Select-String '^\s*Radio type\s*:\s*(.+)$' | Select-Object -First 1)
            $cLine = ($wlan | Select-String '^\s*Channel\s*:\s*(\d+)' | Select-Object -First 1)
            $ch = if ($cLine) { [int]$cLine.Matches[0].Groups[1].Value } else { 0 }
            $radio = if ($rLine) { $rLine.Matches[0].Groups[1].Value.Trim() } else { '' }
            if ($ch -ge 36) { $bandInfo = "5GHz (Ch $ch, $radio)" }
            elseif ($ch -ge 1) { $bandInfo = "2.4GHz (Ch $ch, $radio)" }
            else { $bandInfo = $radio }
        } catch {}
        $wifiDetail = "$($net.SSID) | $sig% | $bandInfo"

        if ($sig -ge 0 -and $sig -lt 65) {
            $score -= 14
            $fixIds.Add('wifi_power_perf') | Out-Null
            $fixIds.Add('wifi_roaming_low') | Out-Null
            $fixIds.Add('wifi_band_24ghz') | Out-Null
            $findings.Add([PSCustomObject]@{
                Severity = 'critical'; Cat = 'Wi-Fi'
                TitleAr = "إشارة الواي فاي ضعيفة ($sig%) — $bandInfo"
                TitleEn = "Weak Wi-Fi Signal ($sig%) — $bandInfo"
                DescAr  = "عند ضعف الإشارة، يفضل تفعيل 2.4GHz لثبات أعلى ومنع نوم الكرت وتقليل Roaming."
                DescEn  = "With weak signal, 2.4GHz + max adapter power + lower roaming boosts stability."
                Fixes   = @('wifi_power_perf','wifi_roaming_low','wifi_band_24ghz')
            })
        } else {
            $fixIds.Add('wifi_power_perf') | Out-Null
            $fixIds.Add('wifi_roaming_low') | Out-Null
            $findings.Add([PSCustomObject]@{
                Severity = 'info'; Cat = 'Wi-Fi'
                TitleAr = "اتصال Wi-Fi نشط ($sig%) — $bandInfo"
                TitleEn = "Wi-Fi Connected ($sig%) — $bandInfo"
                DescAr  = "لأفضل ثبات بنج: امنع نوم كرت الواي فاي وثبّت Roaming. للألعاب القريبة من الراوتر استخدم 5GHz."
                DescEn  = "For lowest jitter: disable Wi-Fi sleep and lower roaming. Prefer 5GHz near the router."
                Fixes   = @('wifi_power_perf','wifi_roaming_low')
            })
        }
    } elseif ($net.Mode -eq 'Ethernet') {
        $wifiDetail = "Ethernet ($($net.SSID))"
        $findings.Add([PSCustomObject]@{
            Severity = 'good'; Cat = 'Network'
            TitleAr = "متصل بكابل Ethernet (أفضل ثبات للألعاب)"
            TitleEn = "Ethernet Connected (Best Gaming Stability)"
            DescAr  = "اتصال الكابل أقل عرضة للتقطيع من الواي فاي."
            DescEn  = "Wired Ethernet provides the lowest jitter."
            Fixes   = @()
        })
    } else {
        $wifiDetail = 'Offline'
        $findings.Add([PSCustomObject]@{
            Severity = 'info'; Cat = 'Wi-Fi'
            TitleAr = "لا يوجد اتصال شبكة نشط حالياً"
            TitleEn = "No Active Network Detected"
            DescAr  = "اتصل بشبكة Wi-Fi (5GHz أو 2.4GHz) أو كابل Ethernet لإجراء فحص Ping الكامل."
            DescEn  = "Connect to Wi-Fi (5GHz / 2.4GHz) or Ethernet for live ping analysis."
            Fixes   = @()
        })
    }

    # Optional fast DNS / Ping check
    if ($IncludePing -and $net.Mode -ne 'Offline') {
        try {
            $pings = Test-Connection -ComputerName '1.1.1.1' -Count 2 -ErrorAction Stop | Select-Object -ExpandProperty ResponseTime
            $avgPing = [math]::Round(($pings | Measure-Object -Average).Average, 1)
            if ($avgPing -ge 85) {
                $score -= 15
                $fixIds.Add('net_dns_cf') | Out-Null
                $fixIds.Add('wifi_refresh_cache') | Out-Null
                $findings.Add([PSCustomObject]@{
                    Severity = 'critical'; Cat = 'Ping'
                    TitleAr = "البنج مرتفع ($avgPing ms)"
                    TitleEn = "High Ping Detected ($avgPing ms)"
                    DescAr  = "جرّب DNS سريع (Cloudflare 1.1.1.1) ومسح كاش DNS/ARP وتحسين TCP."
                    DescEn  = "Switch to Cloudflare 1.1.1.1 DNS, flush caches, and tune TCP."
                    Fixes   = @('net_dns_cf','wifi_refresh_cache','net_tcp')
                })
            } else {
                $findings.Add([PSCustomObject]@{
                    Severity = 'good'; Cat = 'Ping'
                    TitleAr = "البنج ممتاز ($avgPing ms)"
                    TitleEn = "Ping Looks Great ($avgPing ms)"
                    DescAr  = "استجابة سريعة لخادم Cloudflare (1.1.1.1)."
                    DescEn  = "Fast latency to Cloudflare (1.1.1.1)."
                    Fixes   = @()
                })
            }
        } catch {}
    }

    # 7) Hardware & Drivers Health Check (GPU, Wi-Fi/Net, Audio, Error Codes)
    $drv = Get-DriverHealthReport
    if ($drv.BrokenCount -gt 0) {
        $score -= [math]::Min(24, ($drv.BrokenCount * 10))
        $fixIds.Add('tool_drivers_scan') | Out-Null
        $fixIds.Add('tool_open_devmgmt') | Out-Null
        $topErrs = ($drv.Broken | Select-Object -First 2 | ForEach-Object { "$($_.Name) (Code $($_.Code))" }) -join ' | '
        $findings.Add([PSCustomObject]@{
            Severity = 'critical'; Cat = 'Drivers'
            TitleAr = "يوجد $($drv.BrokenCount) تعريف/جهاز به مشكلة!"
            TitleEn = "$($drv.BrokenCount) Driver/Device Error(s) Found!"
            DescAr  = "الأجهزة: $topErrs — افتح السجل أو إدارة الأجهزة لتحديث/تثبيت التعريف."
            DescEn  = "Devices: $topErrs — run Driver Scan or open Device Manager to fix."
            Fixes   = @('tool_drivers_scan','tool_open_devmgmt')
        })
    } elseif ($drv.OldCount -gt 0) {
        $score -= 6
        $fixIds.Add('tool_drivers_scan') | Out-Null
        $topOld = ($drv.Outdated | Select-Object -First 2 | ForEach-Object { "$($_.Name) ($($_.DateStr))" }) -join ' | '
        $findings.Add([PSCustomObject]@{
            Severity = 'warn'; Cat = 'Drivers'
            TitleAr = "تعريفات قديمة يُفضّل تحديثها ($($drv.OldCount))"
            TitleEn = "Outdated Core Driver(s) ($($drv.OldCount))"
            DescAr  = "$topOld — التحديث يحسن ثبات FPS والواي فاي."
            DescEn  = "$topOld — updating can boost FPS and Wi-Fi stability."
            Fixes   = @('tool_drivers_scan')
        })
    } else {
        $findings.Add([PSCustomObject]@{
            Severity = 'good'; Cat = 'Drivers'
            TitleAr = "تعريفات الجهاز سليمة (لا توجد أخطاء)"
            TitleEn = "All Device Drivers Healthy (0 Errors)"
            DescAr  = "لم يتم العثور على أجهزة ناقصة التعريف أو بأخطاء Code 10/28/43."
            DescEn  = "No missing drivers or Code 10/28/43 errors detected."
            Fixes   = @()
        })
    }

    $score = [math]::Max(15, [math]::Min(100, $score))
    return [PSCustomObject]@{
        Score      = $score
        RamUsedGB  = $mem.UsedGB
        RamTotalGB = $mem.TotalGB
        RamPercent = $mem.Percent
        TempMB     = $tempMB
        PowerPlan  = $planName
        Network    = $wifiDetail
        AvgPingMs  = $avgPing
        TopProcs   = $topProcStr
        Drivers    = $drv
        Findings   = $findings
        FixIds     = @($fixIds)
        Timestamp  = (Get-Date -Format 'HH:mm:ss')
    }
}

function Build-DiagnosisContextText($Diag) {
    if (-not $Diag) { return 'No diagnosis run yet.' }
    $items = ($Diag.Findings | ForEach-Object { "- [$($_.Severity)] $($_.TitleEn): $($_.DescEn)" }) -join "`n"
    return "PC Status: RAM $($Diag.RamUsedGB)/$($Diag.RamTotalGB) GB ($($Diag.RamPercent)%), Top procs: $($Diag.TopProcs), Temp: $($Diag.TempMB) MB, Power: $($Diag.PowerPlan), Network: $($Diag.Network), Ping: $($Diag.AvgPingMs) ms, Health Score: $($Diag.Score)/100.`nFindings:`n$items"
}

function Invoke-LocalAIAdvisor {
    param(
        [string]$Question,
        $Diag,
        [string]$Lang = 'ar'
    )
    $q = ($Question -as [string]).ToLower()
    $isAr = ($Lang -eq 'ar')
    $fixes = @()

    if ($q -match 'تعريف|تعريفات|درايفر|driver|drivers|كود 43|كود 28|كود 10|device manager|إدارة الأجهزة') {
        $drv = if ($Diag -and $Diag.Drivers) { $Diag.Drivers } else { Get-DriverHealthReport }
        $fixes = @('tool_drivers_scan','tool_open_devmgmt')
        if ($drv.BrokenCount -gt 0) {
            $listTxt = ($drv.Broken | Select-Object -First 4 | ForEach-Object { "• $($_.Name) — $(if ($isAr) { $_.HintAr } else { $_.HintEn })" }) -join "`n"
            $reply = if ($isAr) {
                "فحص التعريفات الذكي — تم اكتشاف $($drv.BrokenCount) مشكلة:`n$listTxt`n• اضغط (تطبيق الحل المقترح) لعرض التقرير الكامل في السجل وفتح إدارة الأجهزة."
            } else {
                "AI Driver Scan — Found $($drv.BrokenCount) issue(s):`n$listTxt`n• Click 'Apply Suggested Fixes' to log full details and open Device Manager."
            }
        } elseif ($drv.OldCount -gt 0) {
            $listTxt = ($drv.Outdated | Select-Object -First 4 | ForEach-Object { "• $($_.Name) — $($_.DateStr) ($($_.AgeYears) yrs)" }) -join "`n"
            $reply = if ($isAr) {
                "لا توجد تعريفات تالفة، لكن توجد $($drv.OldCount) تعريفات قديمة:`n$listTxt`n• أنصحك بتحديث تعريف كرت الشاشة من الموقع الرسمي (NVIDIA / AMD / Intel)."
            } else {
                "No broken drivers found, but $($drv.OldCount) core driver(s) look outdated:`n$listTxt`n• Recommend updating GPU/Wi-Fi drivers from NVIDIA/AMD/Intel."
            }
        } else {
            $reply = if ($isAr) {
                "ممتاز! جميع تعريفات الجهاز سليمة ولا توجد أي أجهزة ناقصة التعريف أو بها أخطاء (Code 10 / 28 / 43)."
            } else {
                "Great! All hardware drivers look healthy with zero missing or errored devices (no Code 10 / 28 / 43)."
            }
        }
    } elseif ($q -match 'بنج|بنق|ping|lag|تقطيع|لاگ|لاج|تاخير|تأخير') {
        $fixes = @('net_tcp','net_throttle_off','net_dns_cf','wifi_power_perf','wifi_roaming_low','wifi_refresh_cache','wifi_ping_test')
        $reply = if ($isAr) {
            "تحليل المساعد الذكي للـ Ping:`n• السبب الأشيع هو توفير طاقة كرت الواي فاي + تقييد الشبكة في ويندوز + DNS بطيء.`n• أنصحك فوراً بتطبيق: تحسين TCP، إيقاف NetworkThrottling، تفعيل Cloudflare DNS (1.1.1.1)، منع نوم الواي فاي، وتقليل Roaming.`n• اضغط زر (تطبيق الحل المقترح) بالأسفل لتحديد كل الإصلاحات بضغطة واحدة."
        } else {
            "AI Ping Analysis:`n• Common culprits: Wi-Fi adapter sleep, Windows NetworkThrottlingIndex, and slow ISP DNS.`n• Recommended fixes: TCP tuning, disable throttling, Cloudflare 1.1.1.1 DNS, Wi-Fi max performance, and lower roaming.`n• Click 'Apply Suggested Fixes' below to select all of them instantly."
        }
    } elseif ($q -match '5ghz|2\.4|تردد|واي فاي|وايفاي|wifi|wi-fi|شبك|راوتر|فصل|بيفصل') {
        $fixes = @('wifi_power_perf','wifi_roaming_low','wifi_prefer_5ghz','wifi_sense_off','wifi_refresh_cache','wifi_scan_channels')
        $reply = if ($isAr) {
            "نصيحة المساعد الذكي للواي فاي (5GHz / 2.4GHz):`n• إذا كنت قريباً من الراوتر: ثبّت تردد 5GHz لسرعة أعلى وبنج أقل وتشويش شبه معدوم.`n• إذا كان الراوتر بعيداً أو بينكم جدران: اختر تردد 2.4GHz لثبات الإشارة.`n• في كل الحالات: فعّل منع نوم الكرت + تقليل Roaming + فحص القنوات المزدحمة."
        } else {
            "AI Wi-Fi Advisor (5GHz / 2.4GHz):`n• Close to router: prefer 5GHz for higher speeds and lower interference.`n• Far / behind walls: switch to 2.4GHz for stronger range and stability.`n• Always disable Wi-Fi sleep and lower roaming aggressiveness, then scan nearby channels."
        }
    } elseif ($q -match 'رام|ذاكر|ram|memory|بطئ|بطيء|ممتلئ|مهنج|تهنيج') {
        $fixes = @('ram_free_now','ram_browser_sleep','priv_copilot_widgets','priv_bg_apps','priv_edge_bg','tool_temp')
        $ramNote = if ($Diag) { " ($($Diag.RamUsedGB)/$($Diag.RamTotalGB) GB — $($Diag.RamPercent)%)" } else { '' }
        $reply = if ($isAr) {
            "تحليل الذاكرة والسرعة${ramNote}:`n• اضغط تفريغ الرام الآن لتحرير الذاكرة الفورية.`n• فعّل نوم تبويبات المتصفح (Edge + Chrome) وإيقاف تطبيقات الخلفية وCopilot/Widgets وتنظيف الملفات المؤقتة."
        } else {
            "AI Memory Analysis${ramNote}:`n• Run Free RAM Now for immediate relief.`n• Enable Browser Memory Saver, disable background Store apps, Copilot/Widgets, and clean temp junk."
        }
    } elseif ($q -match 'لعب|العاب|ألعاب|fps|فريم|فريمات|جيم|game|gaming|كارت|gpu') {
        $fixes = @('perf_powerplan','perf_visual','game_gamemode','game_hags','game_mouseaccel','game_stickykeys','net_throttle_off','wifi_power_perf')
        $reply = if ($isAr) {
            "خطة تعزيز الألعاب ورفع ثبات FPS:`n• تفعيل خطة الأداء الأقصى (منع خنق المعالج)`n• تفعيل Game Mode وإيقاف DVR بالخلفية + جدولة GPU بالعتاد (HAGS)`n• تعطيل تسارع الماوس ونوافذ Sticky Keys + إيقاف تقييد الشبكة أثناء اللعب."
        } else {
            "AI FPS & Gaming Boost Plan:`n• Ultimate Performance power plan (no CPU throttling)`n• Game Mode ON, Game Bar/DVR off, Hardware GPU Scheduling (HAGS)`n• Disable Mouse Acceleration & Sticky Keys + disable Network Throttling."
        }
    } elseif ($q -match 'تنظيف|مساح|مؤقت|clean|junk|temp|كاش') {
        $fixes = @('tool_temp','tool_wu_cache','tool_reserved_storage','tool_defrag_trim')
        $reply = if ($isAr) {
            "خطة التنظيف الشامل:`n• مسح الملفات المؤقتة وسلة المحذوفات`n• تنظيف كاش تحديثات ويندوز`n• تحسين الأقراص (SSD TRIM / Defrag لـ HDD) + تحرير التخزين المحجوز عند الحاجة."
        } else {
            "AI Cleanup Plan:`n• Clean Temp files & Recycle Bin`n• Clear Windows Update download cache`n• Optimize drives (SSD TRIM / HDD Defrag) + optional Reserved Storage reclaim."
        }
    } else {
        $fixes = if ($Diag -and $Diag.FixIds.Count -gt 0) { @($Diag.FixIds) } else { @('perf_powerplan','game_gamemode','net_tcp','wifi_power_perf','ram_free_now','tool_temp') }
        $scoreTxt = if ($Diag) { "$($Diag.Score)/100" } else { '—' }
        $reply = if ($isAr) {
            "أهلاً بك في المساعد الذكي داخل GameBoost Pro (المطور: abdol)!`n• تقييم جهازك الحالي: $scoreTxt`n• اسألني عن: البنج، الواي فاي 5GHz/2.4GHz، رفع FPS، تنظيف الجهاز، أو الرام — أو اضغط (تطبيق الحل المقترح) لتنفيذ أهم الإصلاحات الآمنة الآن!"
        } else {
            "Welcome to GameBoost Pro AI Assistant (Developer: abdol)!`n• Current Health Score: $scoreTxt`n• Ask about: Ping/Lag, Wi-Fi 5GHz/2.4GHz, FPS Boost, RAM, or Cleanup — or click 'Apply Suggested Fixes' to apply the safest top tweaks!"
        }
    }

    return [PSCustomObject]@{
        Source = 'Local AI'
        Reply  = $reply
        Fixes  = $fixes
    }
}

function Invoke-GeminiAIAdvisor {
    param(
        [string]$ApiKey,
        [string]$Question,
        $Diag,
        [string]$Lang = 'ar'
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ctx = Build-DiagnosisContextText $Diag
    $langHint = if ($Lang -eq 'ar') { 'Respond concisely in clear Arabic (Egyptian-friendly).' } else { 'Respond concisely in clear English.' }
    $prompt = "You are the built-in AI Assistant inside 'GameBoost Pro' (Windows optimizer, game booster & Wi-Fi 5GHz/2.4GHz fixer by developer abdol). $langHint Give practical advice based on the live PC status below (never tell the user to disable Windows Defender).`n`n$ctx`n`nUser question: $Question"

    $uri = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=$([uri]::EscapeDataString($ApiKey))"
    $bodyObj = @{
        contents = @(
            @{ parts = @( @{ text = $prompt } ) }
        )
    }
    $body = $bodyObj | ConvertTo-Json -Depth 6
    $resp = Invoke-RestMethod -Uri $uri -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 20 -ErrorAction Stop
    $text = $resp.candidates[0].content.parts[0].text
    if (-not $text) { throw 'Empty response from Gemini API.' }
    return [PSCustomObject]@{
        Source = 'Gemini AI'
        Reply  = $text.Trim()
        Fixes  = @()
    }
}
