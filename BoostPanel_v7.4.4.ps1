try {
# Boost Panel v7.4 - H/A Team
# Merged edition: v7.3 safety layer + v7.2 Groq Fix AI Setup

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$script:AppDir  = Join-Path $env:APPDATA 'BoostPanel'
$script:SnapDir = Join-Path $AppDir 'snapshots'
$script:LogDir  = Join-Path $AppDir 'logs'
$script:KeyFile = Join-Path $AppDir 'keys.json'
$script:CfgFile = Join-Path $AppDir 'config.json'
foreach ($d in @($AppDir, $SnapDir, $LogDir)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

function Write-Log([string]$msg) {
    try { ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) | Add-Content -Encoding UTF8 (Join-Path $LogDir 'boostpanel.log') } catch {}
}

Write-Log ("BOOT start. PS=" + $PSVersionTable.PSVersion.ToString() + " PID=" + $PID)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security

Add-Type -Namespace Win32 -Name Native -MemberDefinition '
[DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr hProcess);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);'

[Windows.Forms.Application]::add_ThreadException([System.Threading.ThreadExceptionEventHandler]{ param($s, $e)
    try { Write-Log ("UI error: " + $e.Exception.Message + " @ " + $e.Exception.StackTrace) } catch {}
})
[Win32.Native]::SetProcessDPIAware() | Out-Null
Write-Log "BOOT: assemblies + P/Invoke loaded OK"

$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Log "BOOT: not admin, requesting elevation"
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"{0}"' -f $PSCommandPath))
    Write-Log "BOOT: elevation request sent, exiting non-elevated instance"
    exit
}
Write-Log "BOOT: running with admin rights"

$script:Protected = @('explorer','svchost','csrss','smss','wininit','winlogon','lsass','services','system','idle','dwm','fontdrvhost','sihost','taskhostw','conhost','runtimebroker','powershell','pwsh','cmd','msmpeng','securityhealthservice','securityhealthsystray','nissrv','wudfhost','spoolsv','searchindexer','shellexperiencehost','startmenuexperiencehost','textinputhost','widgets','applicationframehost')

$script:Presets = @('discord','spotify','steam','steamwebhelper','epicgameslauncher','epicwebhelper','onedrive','skype','teams','slack','zoom','firefox','chrome','msedge','brave','opera','operagx','yourphone','gamebar','creativecloud','wallpaperengine','rainmeter','icue')

$script:AntiCheatServices = @('easyanticheat','easyanticheat_eos','beservice','bedaisy','beclient','vgc','vgk','faceitclient','ricochet','anticheatexpert')

$script:GameProcesses = @('javaw','robloxplayerbeta','fortniteclient-win64-shipping','valorant-win64','riotclientservices','r5apex','tslgame','gta5','cs2','dota2','leagueoflegends','leagueclient','overwatch','genshinimpact','pubg','warzone','fivem','rustclient','minecraft')

$script:OptServices = @('sysmain','wsearch','diagtrack','dmwappushservice','mapsbroker','fax','retaildemo','remoteregistry','wmpnetworksvc','xblauthmanager','xblgamesave','xboxnetapisvc','xboxgipsvc','wersvc','wecsvc')

function Test-GameRunning {
    $svc = Get-Service -ErrorAction SilentlyContinue | Where-Object { $script:AntiCheatServices -contains $_.Name.ToLower() -and $_.Status -eq 'Running' }
    if ($svc) { return $true }
    $proc = Get-Process -ErrorAction SilentlyContinue | Where-Object { $script:GameProcesses -contains $_.Name.ToLower() }
    return [bool]$proc
}

function Get-ProtectionNote {
    if (Test-GameRunning) { return (T 'gameRunningWarn') }
    return ''
}

function Save-ActionSnapshot([string]$module, [object]$data) {
    try {
        $file = Join-Path $SnapDir ("{0}_{1:yyyyMMdd_HHmmss}.json" -f $module, (Get-Date))
        [ordered]@{ module = $module; date = (Get-Date).ToString('o'); data = $data } |
            ConvertTo-Json -Depth 8 | Set-Content -Path $file -Encoding UTF8
        Write-Log "Snapshot saved: $module"
        return $file
    } catch { Write-Log "Snapshot failed: $module / $_"; return $null }
}

function Get-LatestSnapshotFile([string]$module) {
    return Get-ChildItem -Path $SnapDir -Filter "$module`_*.json" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Invoke-RegistryRestore([object]$reg) {
    foreach ($r in @($reg)) {
        try {
            if ($null -eq $r.value -or $r.value -eq '') {
                Remove-ItemProperty -Path $r.path -Name $r.name -ErrorAction SilentlyContinue
            } else {
                if (-not (Test-Path $r.path)) { New-Item -Path $r.path -Force | Out-Null }
                New-ItemProperty -Path $r.path -Name $r.name -PropertyType $r.type -Value $r.value -Force | Out-Null
            }
        } catch { Write-Log "Registry restore failed: $($r.path)\$($r.name) / $_" }
    }
}

function Invoke-ServiceRestore([object]$svc) {
    foreach ($s in @($svc)) {
        try { Set-Service -Name $s.name -StartupType $s.startType -ErrorAction Stop } catch { Write-Log "Service restore failed: $($s.name) / $_" }
    }
}

function Invoke-DnsRestore([object]$dns) {
    foreach ($d in @($dns)) {
        try {
            if ($null -eq $d.servers -or @($d.servers).Count -eq 0) {
                Set-DnsClientServerAddress -InterfaceIndex $d.ifIndex -ResetServerAddresses -ErrorAction Stop
            } else {
                Set-DnsClientServerAddress -InterfaceIndex $d.ifIndex -ServerAddresses @($d.servers) -ErrorAction Stop
            }
        } catch { Write-Log "DNS restore failed: ifIndex $($d.ifIndex) / $_" }
    }
}

function Undo-LatestModuleSnapshot([string]$module) {
    $file = Get-LatestSnapshotFile $module
    if (-not $file) { return $false }
    try {
        $snap = Get-Content -Path $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($snap.data.registry) { Invoke-RegistryRestore $snap.data.registry }
        if ($snap.data.services) { Invoke-ServiceRestore $snap.data.services }
        if ($snap.data.dns)      { Invoke-DnsRestore $snap.data.dns }
        Move-Item -Path $file.FullName -Destination ($file.FullName + '.undone') -Force
        Write-Log "Undo applied: $module"
        return $true
    } catch { Write-Log "Undo failed: $module / $_"; return $false }
}

function Get-RegSnapshot([string]$path, [string]$name) {
    try {
        $v = Get-ItemProperty -Path $path -Name $name -ErrorAction Stop
        $type = (Get-Item $path).GetValueKind($name).ToString()
        return @{ path = $path; name = $name; type = $type; value = $v.$name }
    } catch { return @{ path = $path; name = $name; type = 'DWord'; value = $null } }
}

function Set-RegWithSnapshot([string]$path, [string]$name, [string]$type, [object]$value) {
    $before = Get-RegSnapshot $path $name
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -PropertyType $type -Value $value -Force | Out-Null
    return $before
}

function Test-ProcessProtected([string]$name) {
    return ($script:Protected -contains $name.ToLower())
}

function Stop-ProcessList([string[]]$names) {
    $stopped = @(); $skipped = @()
    $gameOn = Test-GameRunning
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        $pn = $p.Name.ToLower()
        if ($names -contains $pn) {
            if ($gameOn -and $script:AntiCheatServices -contains $pn) { $skipped += $p.Name; continue }
            if (Test-ProcessProtected $pn) { $skipped += $p.Name; continue }
            try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; $stopped += $p.Name } catch { $skipped += $p.Name }
        }
    }
    return @{ stopped = $stopped; skipped = $skipped }
}

function Invoke-SafeTempCleanup {
    $freed = 0; $files = 0
    $targets = @(
        (Join-Path $env:TEMP '*'),
        'C:\Windows\Temp\*',
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\INetCache\*'),
        (Join-Path $env:LOCALAPPDATA 'CrashDumps\*'),
        (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache\*'),
        (Join-Path $env:LOCALAPPDATA 'D3DSCache\*')
    )
    foreach ($t in $targets) {
        Get-ChildItem -Path $t -Force -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                if ($_.PSIsContainer) {
                    $size = (Get-ChildItem $_.FullName -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                    Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop
                } else {
                    $size = $_.Length
                    Remove-Item $_.FullName -Force -ErrorAction Stop
                }
                if ($size) { $freed += $size; $files++ }
            } catch { }
        }
    }
    try { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } catch {}
    Write-Log ("Temp cleanup: {0} files, {1:N1} MB" -f $files, ($freed/1MB))
    return @{ files = $files; mb = [math]::Round($freed/1MB, 1) }
}

function Invoke-RamClean {
    $before = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB, 2)
    Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not (Test-ProcessProtected $_.Name)) {
            try { [Win32.Native]::EmptyWorkingSet($_.Handle) | Out-Null } catch {}
        }
    }
    try { [GC]::Collect(); [GC]::WaitForPendingFinalizers() } catch {}
    Start-Sleep -Milliseconds 400
    $after = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB, 2)
    return @{ before = $before; after = $after }
}

function ConvertFrom-JsonToHash([string]$json) {
    if ($PSVersionTable.PSVersion.Major -ge 6) { return ($json | ConvertFrom-Json -AsHashtable) }
    $obj = $json | ConvertFrom-Json
    $h = @{}
    $obj.PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value }
    return $h
}

function Save-AiKey([string]$provider, [string]$key) {
    try {
        $store = @{}
        if (Test-Path $KeyFile) { $store = ConvertFrom-JsonToHash (Get-Content $KeyFile -Raw) }
        if ([string]::IsNullOrEmpty($key)) { $store.Remove($provider) | Out-Null }
        else {
            $enc = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($key), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
            $store[$provider] = [Convert]::ToBase64String($enc)
        }
        $store | ConvertTo-Json | Set-Content -Path $KeyFile -Encoding UTF8
        return $true
    } catch { Write-Log "Save key failed: $_"; return $false }
}

function Get-AiKey([string]$provider) {
    try {
        if (-not (Test-Path $KeyFile)) { return '' }
        $store = ConvertFrom-JsonToHash (Get-Content $KeyFile -Raw)
        if (-not $store.ContainsKey($provider)) { return '' }
        $enc = [Convert]::FromBase64String($store[$provider])
        return [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect($enc, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser))
    } catch { return '' }
}

function Save-Config {
    @{ lang = $script:Lang; provider = $script:Provider; model = $script:Model } |
        ConvertTo-Json | Set-Content -Path $CfgFile -Encoding UTF8
}

function Load-Config {
    if (Test-Path $CfgFile) {
        try {
            $c = Get-Content $CfgFile -Raw | ConvertFrom-Json
            $script:Lang     = if ($c.lang) { $c.lang } else { 'darija' }
            $script:Provider = if ($c.provider) { $c.provider } else { 'Groq' }
            $script:Model    = if ($c.model) { $c.model } else { '' }
        } catch { $script:Lang = 'darija'; $script:Provider = 'Groq'; $script:Model = '' }
    } else { $script:Lang = 'darija'; $script:Provider = 'Groq'; $script:Model = '' }
}

$script:L = @{
darija = @{
title='Boost Panel v7.4 - H/A Team'; boost='Boost'; pcinfo='PC Info'; network='Network'; gamemode='Game Mode'; browser='Browser'; startup='Startup'; optimize='Optimize'; apps='Apps'; gear='Gear'; assistant='Assistant'
freeRam='Freer RAM (sdd apps)'; cleanRam='Clean RAM'; tempClean='Safe Temp Cleanup'; flushDns='Flush DNS'; ready='Ready'; working='Kandir...'
freedMB='{0} fichiers, {1} MB tfre8o'; ramFreed='RAM: {1} GB freer (mn {0} GB)'
pcCpu='Processor'; pcGpu='Graphics'; pcRam='RAM'; pcOs='System'; pcUp='Uptime'; pcDisk='Disk'; refresh='Refresh'
dnsPreset='DNS Presets'; dnsAuto='Auto (ISP)'; dnsCloud='Cloudflare'; dnsGoogle='Google'; dnsOpen='OpenDNS'; adapter='Adapter'
netReset='Reset Winsock (needs reboot)'; pingTest='Ping Test'; pingMs='Latency: {0} ms'
gDvrOff='GameDVR OFF'; gModeOn='Game Mode ON'; gHwSch='GPU Scheduling (HAGS)'; gBgOff='Background Apps OFF'; gPower='Power: High Performance'; gPowerUlt='Power: Ultimate Performance'
browserStop='Close Browser'; browserCache='Clean Cache'; browserSel='Browser'; confirmClose='Sdd {0}? Chats ghadi ytsddo!'
stoppedSkipped='Tsddo: {0} | Tsfaw: {1}'
startupScan='Scan Startup'; startupDisable='Disable'
optTelemetry='Telemetry OFF'; optServices='Services -> Manual'; optVisual='Visual FX: Performance'; optMenu='Menu Delay -> 0'; optUndo='UNDO Last Action'; undone='Undo done: {0}'; noUndo='Ma kaynach snapshot'
appsScan='Scan Installed Apps'; appsUninstall='Uninstall Selected'; storeScan='Scan Store Apps'; storeRemove='Remove Selected'; wingetUp='Winget Upgrade All'
mouseSpeed='Mouse Speed'; mouseAccel='Pointer Precision OFF'; kbRate='Keyboard Repeat Rate'; kbDelay='Keyboard Delay'; apply='Apply'
aiProvider='Provider'; aiModel='Model'; aiKey='API Key'; aiSave='Save Key (DPAPI)'; aiSend='Send'; aiOffline='(offline fallback)'
aiSaved='Key tsejjlet (mchaffra)'; aiErr='AI error: {0}'
langSet='Language set. Panel ghadi y3awed t7ell.'; confirmTitle='Confirmation'
gameRunningWarn='Game/anti-cheat khddam! Ba3d l''actions ghadi ytsfaw bach ma t7remch.'
err='Error: {0}'; logBtn='Open Log Folder'; done='Dayer!'
}
fr = @{
title='Boost Panel v7.4 - H/A Team'; boost='Boost'; pcinfo='PC Info'; network='Réseau'; gamemode='Game Mode'; browser='Navigateur'; startup='Démarrage'; optimize='Optimiser'; apps='Applications'; gear='Périphériques'; assistant='Assistant'
freeRam='Libérer RAM (fermer apps)'; cleanRam='Nettoyer RAM'; tempClean='Nettoyage Temp sûr'; flushDns='Vider le DNS'; ready='Prêt'; working='En cours...'
freedMB='{0} fichiers, {1} MB libérés'; ramFreed='RAM : {1} Go libérés (sur {0} Go)'
pcCpu='Processeur'; pcGpu='Carte graphique'; pcRam='RAM'; pcOs='Système'; pcUp='Disponibilité'; pcDisk='Disque'; refresh='Rafraîchir'
dnsPreset='Préréglages DNS'; dnsAuto='Auto (FAI)'; dnsCloud='Cloudflare'; dnsGoogle='Google'; dnsOpen='OpenDNS'; adapter='Carte réseau'
netReset='Réinitialiser Winsock (redémarrage requis)'; pingTest='Test Ping'; pingMs='Latence : {0} ms'
gDvrOff='GameDVR OFF'; gModeOn='Game Mode ON'; gHwSch='Ordonnancement GPU (HAGS)'; gBgOff='Apps en arrière-plan OFF'; gPower='Alimentation : Hautes perf.'; gPowerUlt='Alimentation : Perf. ultime'
browserStop='Fermer le navigateur'; browserCache='Nettoyer le cache'; browserSel='Navigateur'; confirmClose='Fermer {0} ? Les chats seront fermés !'
stoppedSkipped='Fermés : {0} | Ignorés : {1}'
startupScan='Scanner le démarrage'; startupDisable='Désactiver'
optTelemetry='Télémétrie OFF'; optServices='Services -> Manuel'; optVisual='Effets visuels : Performance'; optMenu='Délai menu -> 0'; optUndo='ANNULER dernière action'; undone='Annulé : {0}'; noUndo='Aucun snapshot'
appsScan='Scanner les apps installées'; appsUninstall='Désinstaller la sélection'; storeScan='Scanner apps Store'; storeRemove='Supprimer la sélection'; wingetUp='Winget Tout mettre à jour'
mouseSpeed='Vitesse souris'; mouseAccel='Précision du pointeur OFF'; kbRate='Vitesse de répétition'; kbDelay='Délai clavier'; apply='Appliquer'
aiProvider='Fournisseur'; aiModel='Modèle'; aiKey='Clé API'; aiSave='Enregistrer la clé (DPAPI)'; aiSend='Envoyer'; aiOffline='(secours hors ligne)'
aiSaved='Clé enregistrée (chiffrée)'; aiErr='Erreur IA : {0}'
langSet='Langue définie. Le panneau va redémarrer.'; confirmTitle='Confirmation'
gameRunningWarn='Jeu/anti-cheat en cours ! Certaines actions seront ignorées.'
err='Erreur : {0}'; logBtn='Ouvrir les logs'; done='Fait !'
}
en = @{
title='Boost Panel v7.4 - H/A Team'; boost='Boost'; pcinfo='PC Info'; network='Network'; gamemode='Game Mode'; browser='Browser'; startup='Startup'; optimize='Optimize'; apps='Apps'; gear='Gear'; assistant='Assistant'
freeRam='Free RAM (close apps)'; cleanRam='Clean RAM'; tempClean='Safe Temp Cleanup'; flushDns='Flush DNS'; ready='Ready'; working='Working...'
freedMB='{0} files, {1} MB freed'; ramFreed='RAM: {1} GB freed (from {0} GB)'
pcCpu='Processor'; pcGpu='Graphics'; pcRam='RAM'; pcOs='System'; pcUp='Uptime'; pcDisk='Disk'; refresh='Refresh'
dnsPreset='DNS Presets'; dnsAuto='Auto (ISP)'; dnsCloud='Cloudflare'; dnsGoogle='Google'; dnsOpen='OpenDNS'; adapter='Adapter'
netReset='Reset Winsock (reboot needed)'; pingTest='Ping Test'; pingMs='Latency: {0} ms'
gDvrOff='GameDVR OFF'; gModeOn='Game Mode ON'; gHwSch='GPU Scheduling (HAGS)'; gBgOff='Background Apps OFF'; gPower='Power: High Performance'; gPowerUlt='Power: Ultimate Performance'
browserStop='Close Browser'; browserCache='Clean Cache'; browserSel='Browser'; confirmClose='Close {0}? Chats will be closed!'
stoppedSkipped='Stopped: {0} | Skipped: {1}'
startupScan='Scan Startup'; startupDisable='Disable'
optTelemetry='Telemetry OFF'; optServices='Services -> Manual'; optVisual='Visual FX: Performance'; optMenu='Menu Delay -> 0'; optUndo='UNDO Last Action'; undone='Undo done: {0}'; noUndo='No snapshot found'
appsScan='Scan Installed Apps'; appsUninstall='Uninstall Selected'; storeScan='Scan Store Apps'; storeRemove='Remove Selected'; wingetUp='Winget Upgrade All'
mouseSpeed='Mouse Speed'; mouseAccel='Pointer Precision OFF'; kbRate='Keyboard Repeat Rate'; kbDelay='Keyboard Delay'; apply='Apply'
aiProvider='Provider'; aiModel='Model'; aiKey='API Key'; aiSave='Save Key (DPAPI)'; aiSend='Send'; aiOffline='(offline fallback)'
aiSaved='Key saved (encrypted)'; aiErr='AI error: {0}'
langSet='Language set. Panel will restart.'; confirmTitle='Confirmation'
gameRunningWarn='Game/anti-cheat running! Some actions will be skipped.'
err='Error: {0}'; logBtn='Open Log Folder'; done='Done!'
}
ar = @{
title='Boost Panel v7.4 - H/A Team'; boost='تسريع'; pcinfo='معلومات PC'; network='الشبكة'; gamemode='وضع الألعاب'; browser='المتصفح'; startup='بدء التشغيل'; optimize='تحسين'; apps='التطبيقات'; gear='الأجهزة'; assistant='المساعد'
freeRam='تحرير RAM (إغلاق التطبيقات)'; cleanRam='تنظيف RAM'; tempClean='تنظيف Temp بأمان'; flushDns='تفريغ DNS'; ready='جاهز'; working='جارٍ التنفيذ...'
freedMB='{0} ملفات، تم تحرير {1} ميغابايت'; ramFreed='RAM: تم تحرير {1} GB (من {0} GB)'
pcCpu='المعالج'; pcGpu='كرت الرسوميات'; pcRam='الذاكرة'; pcOs='النظام'; pcUp='مدة التشغيل'; pcDisk='القرص'; refresh='تحديث'
dnsPreset='إعدادات DNS'; dnsAuto='تلقائي'; dnsCloud='Cloudflare'; dnsGoogle='Google'; dnsOpen='OpenDNS'; adapter='بطاقة الشبكة'
netReset='إعادة Winsock (يحتاج إعادة تشغيل)'; pingTest='اختبار Ping'; pingMs='زمن الاستجابة: {0} ms'
gDvrOff='إيقاف GameDVR'; gModeOn='تشغيل وضع الألعاب'; gHwSch='جدولة GPU (HAGS)'; gBgOff='إيقاف تطبيقات الخلفية'; gPower='الطاقة: أداء عالٍ'; gPowerUlt='الطاقة: أداء أقصى'
browserStop='إغلاق المتصفح'; browserCache='تنظيف الكاش'; browserSel='المتصفح'; confirmClose='إغلاق {0}؟ سيتم إغلاق المحادثات!'
stoppedSkipped='أُغلقت: {0} | تم تجاهلها: {1}'
startupScan='فحص بدء التشغيل'; startupDisable='تعطيل'
optTelemetry='إيقاف التتبع'; optServices='الخدمات -> يدوي'; optVisual='المؤثرات: أداء'; optMenu='تأخير القائمة -> 0'; optUndo='تراجع عن آخر إجراء'; undone='تم التراجع: {0}'; noUndo='لا يوجد سجل'
appsScan='فحص التطبيقات المثبتة'; appsUninstall='إزالة المحدد'; storeScan='فحص تطبيقات المتجر'; storeRemove='إزالة المحدد'; wingetUp='تحديث الكل (winget)'
mouseSpeed='سرعة الفأرة'; mouseAccel='إيقاف دقة المؤشر'; kbRate='معدل التكرار'; kbDelay='تأخير لوحة المفاتيح'; apply='تطبيق'
aiProvider='المزود'; aiModel='النموذج'; aiKey='مفتاح API'; aiSave='حفظ المفتاح (DPAPI)'; aiSend='إرسال'; aiOffline='(رد دون اتصال)'
aiSaved='تم حفظ المفتاح (مشفّر)'; aiErr='خطأ AI: {0}'
langSet='تم تعيين اللغة. سيُعاد تشغيل اللوحة.'; confirmTitle='تأكيد'
gameRunningWarn='اللعبة/مكافحة الغش تعمل! سيتم تجاهل بعض الإجراءات.'
err='خطأ: {0}'; logBtn='فتح السجلات'; done='تم!'
}
}

function T([string]$k) {
    if ($script:L.ContainsKey($script:Lang) -and $script:L[$script:Lang].ContainsKey($k)) { return $script:L[$script:Lang][$k] }
    return $script:L['en'][$k]
}

$script:Providers = @('Groq','Gemini','OpenRouter','Mistral','Cerebras','OpenAI','Claude','Ollama')

function Invoke-AiRequest([string]$provider, [string]$model, [string]$key, [string]$prompt) {
    $pc = Get-CimInstance Win32_Processor | Select-Object -First 1
    $mem = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB, 0)
    $gpu = (Get-CimInstance Win32_VideoController | Select-Object -First 1).Name
    $os  = (Get-CimInstance Win32_OperatingSystem).Caption
    $sys = "You are the Boost Panel assistant, a Windows gaming optimization helper. User PC: CPU=$($pc.Name.Trim()), RAM=${mem}GB, GPU=$gpu, OS=$os. Answer in the same language as the user, concise and practical."
    $bytes = $null

    if ($provider -eq 'Gemini') {
        $url = "https://generativelanguage.googleapis.com/v1beta/models/$model`:generateContent?key=$key"
        $bytes = [Text.Encoding]::UTF8.GetBytes((@{ system_instruction = @{ parts = @(@{ text = $sys }) }; contents = @(@{ role = 'user'; parts = @(@{ text = $prompt }) }) } | ConvertTo-Json -Depth 6))
        $r = Invoke-RestMethod -Uri $url -Method Post -Body $bytes -ContentType 'application/json' -TimeoutSec 60
        return $r.candidates[0].content.parts[0].text
    }
    if ($provider -eq 'Claude') {
        $bytes = [Text.Encoding]::UTF8.GetBytes((@{ model = $model; max_tokens = 1024; system = $sys; messages = @(@{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 6))
        $r = Invoke-RestMethod -Uri 'https://api.anthropic.com/v1/messages' -Method Post -Body $bytes -ContentType 'application/json' -Headers @{ 'x-api-key' = $key; 'anthropic-version' = '2023-06-01' } -TimeoutSec 60
        return $r.content[0].text
    }
    if ($provider -eq 'Ollama') {
        $bytes = [Text.Encoding]::UTF8.GetBytes((@{ model = $model; stream = $false; messages = @(@{ role = 'system'; content = $sys }, @{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 6))
        $r = Invoke-RestMethod -Uri 'http://localhost:11434/api/chat' -Method Post -Body $bytes -ContentType 'application/json' -TimeoutSec 120
        return $r.message.content
    }

    $endpoints = @{
        'Groq' = 'https://api.groq.com/openai/v1/chat/completions'
        'OpenRouter' = 'https://openrouter.ai/api/v1/chat/completions'
        'Mistral' = 'https://api.mistral.ai/v1/chat/completions'
        'Cerebras' = 'https://api.cerebras.ai/v1/chat/completions'
        'OpenAI' = 'https://api.openai.com/v1/chat/completions'
    }
    $url = $endpoints[$provider]
    $headers = @{ Authorization = "Bearer $key" }
    if ($provider -eq 'OpenRouter') { $headers['HTTP-Referer'] = 'http://localhost'; $headers['X-Title'] = 'BoostPanel' }

    if ($provider -eq 'Groq') {
        $groqOld = @('llama-3.1-8b-instant','llama-3.3-70b-versatile','llama2-70b-4096','mixtral-8x7b-32768','gemma-7b-it')
        if ([string]::IsNullOrWhiteSpace($model) -or ($groqOld -contains $model)) {
            $model = 'openai/gpt-oss-120b'
            Write-Log "Groq fix: migrated model to $model"
        }
    }

    $bytes = [Text.Encoding]::UTF8.GetBytes((@{ model = $model; max_tokens = 1024; messages = @(@{ role = 'system'; content = $sys }, @{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 6))

    try {
        $r = Invoke-RestMethod -Uri $url -Method Post -Body $bytes -ContentType 'application/json' -Headers $headers -TimeoutSec 60
        return $r.choices[0].message.content
    } catch {
        $status = 0
        try { if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode } } catch {}
        if ($provider -eq 'Groq' -and ($status -eq 404 -or $_.Exception.Message -match 'model')) {
            try {
                $models = Invoke-RestMethod -Uri 'https://api.groq.com/openai/v1/models' -Headers $headers -TimeoutSec 30
                $pick = ($models.data | Where-Object { $_.id -match 'gpt-oss' } | Select-Object -First 1).id
                if (-not $pick) { $pick = ($models.data | Select-Object -First 1).id }
                if ($pick) {
                    $bytes = [Text.Encoding]::UTF8.GetBytes((@{ model = $pick; max_tokens = 1024; messages = @(@{ role = 'system'; content = $sys }, @{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 6))
                    $r = Invoke-RestMethod -Uri $url -Method Post -Body $bytes -ContentType 'application/json' -Headers $headers -TimeoutSec 60
                    return $r.choices[0].message.content
                }
            } catch { }
        }
        throw
    }
}

function Get-OfflineAnswer([string]$prompt) {
    $p = $prompt.ToLower()
    if ($p -match 'ram|memoire|mémoire|memory') { return "[offline] Bach tfre8 RAM: sdd apps (Discord, Spotify, Chrome) mn tab Boost, w dir Clean RAM. Ila bghiti t7ssen performance daima, nqi Startup w zid RAM ila 9derti." }
    if ($p -match 'fps|lag|game|l3ab') { return "[offline] Bach tzid FPS: dir Game Mode (GameDVR off, HAGS, power plan High/Ultimate), sdd apps f background mn tab Boost, w 9elles visual effects mn Optimize. Matqelqch anti-cheat ila l'game khddama!" }
    if ($p -match 'wifi|net|reseau|réseau|internet|dns|ping') { return "[offline] Bach t7ssen Network: bddel DNS l Cloudflare (1.1.1.1) mn tab Network, dir Flush DNS, w jarreb Ping Test. Ila l'ping dayer, 9areb l'router w sta3mel cable ila mumkin." }
    if ($p -match 'temp|clean|disk|disque|espace') { return "[offline] Bach tfre8 espace: dir Safe Temp Cleanup f tab Boost, w Clean Cache dyal browser f tab Browser. Recycle bin kaytfsakh m3ahom." }
    return "[offline] Ana assistant dyal Boost Panel. Nqdar n3awnek f: RAM, FPS/Gaming, Network/DNS, Temp cleanup. Bach tkhddem l'AI online, zid API key f tab Assistant w dir Save Key."
}

Load-Config
Write-Log ("BOOT: config loaded, lang=" + $script:Lang + ", provider=" + $script:Provider)
$script:UiReady = $false

$form = New-Object Windows.Forms.Form
$form.Text = T 'title'
$form.Size = New-Object Drawing.Size(1000, 700)
$form.MinimumSize = New-Object Drawing.Size(1000, 700)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
if ($script:Lang -eq 'ar') { $form.RightToLeft = 'Yes'; $form.RightToLeftLayout = $true }

$statusBar = New-Object Windows.Forms.StatusStrip
$statusLabel = New-Object Windows.Forms.ToolStripStatusLabel
$statusLabel.Text = T 'ready'
[void]$statusBar.Items.Add($statusLabel)
$form.Controls.Add($statusBar)

$topPanel = New-Object Windows.Forms.Panel
$topPanel.Dock = 'Top'; $topPanel.Height = 40
$langLabel = New-Object Windows.Forms.Label
$langLabel.Text = 'Lang:'; $langLabel.Location = New-Object Drawing.Point(10, 10); $langLabel.AutoSize = $true
$langCombo = New-Object Windows.Forms.ComboBox
$langCombo.Location = New-Object Drawing.Point(60, 7); $langCombo.Width = 120
$langCombo.DropDownStyle = 'DropDownList'
[void]$langCombo.Items.Add('Darija'); [void]$langCombo.Items.Add('Francais'); [void]$langCombo.Items.Add('English'); [void]$langCombo.Items.Add('العربية')
$langCombo.SelectedIndex = @('darija','fr','en','ar').IndexOf($script:Lang)
$logBtn = New-Object Windows.Forms.Button
$logBtn.Text = T 'logBtn'; $logBtn.Location = New-Object Drawing.Point(200, 6); $logBtn.Width = 140; $logBtn.Height = 26
$gameLabel = New-Object Windows.Forms.Label
$gameLabel.Location = New-Object Drawing.Point(370, 10); $gameLabel.AutoSize = $true
$gameLabel.ForeColor = [Drawing.Color]::Firebrick
$topPanel.Controls.AddRange(@($langLabel, $langCombo, $logBtn, $gameLabel))
$form.Controls.Add($topPanel)

$tabs = New-Object Windows.Forms.TabControl
$tabs.Dock = 'Fill'
$form.Controls.Add($tabs)
$tabs.BringToFront()

function New-Tab([string]$title) {
    $t = New-Object Windows.Forms.TabPage
    $t.Text = $title
    $t.Padding = New-Object Windows.Forms.Padding(10)
    $t.AutoScroll = $true
    [void]$tabs.TabPages.Add($t)
    return $t
}

function Set-Status([string]$msg) { $statusLabel.Text = $msg; [Windows.Forms.Application]::DoEvents() }

$tabBoost = New-Tab (T 'boost')
$lblWarn = New-Object Windows.Forms.Label
$lblWarn.Location = New-Object Drawing.Point(10, 5); $lblWarn.Size = New-Object Drawing.Size(940, 22)
$lblWarn.ForeColor = [Drawing.Color]::Firebrick
$lblWarn.Text = Get-ProtectionNote
$tabBoost.Controls.Add($lblWarn)

$script:AppChecks = @{}
$row = 0; $colI = 0
foreach ($app in ($script:Presets | Select-Object -Unique)) {
    $cb = New-Object Windows.Forms.CheckBox
    $cb.Text = $app; $cb.AutoSize = $true
    $cb.Location = New-Object Drawing.Point((10 + 165 * $colI), (30 + 24 * $row))
    $tabBoost.Controls.Add($cb)
    $script:AppChecks[$app] = $cb
    $colI++
    if ($colI -ge 5) { $colI = 0; $row++ }
}
$yLayout = 30 + 24 * ($row + 1)

$btnFreeRam = New-Object Windows.Forms.Button
$btnFreeRam.Text = T 'freeRam'; $btnFreeRam.Location = New-Object Drawing.Point(10, ($yLayout + 10)); $btnFreeRam.Size = New-Object Drawing.Size(225, 34)
$tabBoost.Controls.Add($btnFreeRam)

$btnCleanRam = New-Object Windows.Forms.Button
$btnCleanRam.Text = T 'cleanRam'; $btnCleanRam.Location = New-Object Drawing.Point(245, ($yLayout + 10)); $btnCleanRam.Size = New-Object Drawing.Size(225, 34)
$tabBoost.Controls.Add($btnCleanRam)

$btnTemp = New-Object Windows.Forms.Button
$btnTemp.Text = T 'tempClean'; $btnTemp.Location = New-Object Drawing.Point(480, ($yLayout + 10)); $btnTemp.Size = New-Object Drawing.Size(225, 34)
$tabBoost.Controls.Add($btnTemp)

$btnFlush = New-Object Windows.Forms.Button
$btnFlush.Text = T 'flushDns'; $btnFlush.Location = New-Object Drawing.Point(715, ($yLayout + 10)); $btnFlush.Size = New-Object Drawing.Size(200, 34)
$tabBoost.Controls.Add($btnFlush)

$btnFreeRam.Add_Click({
    Set-Status (T 'working')
    $sel = @($script:AppChecks.Keys | Where-Object { $script:AppChecks[$_].Checked })
    if ($sel.Count -eq 0) { $sel = @($script:Presets | Select-Object -Unique) }
    $r = Stop-ProcessList ([string[]]$sel)
    $statusLabel.Text = (T 'stoppedSkipped') -f (@($r.stopped) -join ','), (@($r.skipped) -join ',')
})
$btnCleanRam.Add_Click({
    Set-Status (T 'working')
    $r = Invoke-RamClean
    $statusLabel.Text = (T 'ramFreed') -f $r.after, ([math]::Round($r.after - $r.before, 2))
})
$btnTemp.Add_Click({
    Set-Status (T 'working')
    $r = Invoke-SafeTempCleanup
    $statusLabel.Text = (T 'freedMB') -f $r.files, $r.mb
})
$btnFlush.Add_Click({
    Set-Status (T 'working')
    try { Clear-DnsClientCache -ErrorAction Stop; $statusLabel.Text = T 'done' } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
})

$tabInfo = New-Tab (T 'pcinfo')
$script:InfoLabels = @{}
$i = 0
foreach ($k in @('pcCpu','pcGpu','pcRam','pcOs','pcUp','pcDisk')) {
    $card = New-Object Windows.Forms.GroupBox
    $card.Location = New-Object Drawing.Point((10 + 310 * ($i % 3)), (10 + 140 * [math]::Floor($i / 3)))
    $card.Size = New-Object Drawing.Size(300, 130)
    $title = New-Object Windows.Forms.Label
    $title.Text = T $k; $title.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
    $title.Location = New-Object Drawing.Point(10, 10); $title.AutoSize = $true
    $val = New-Object Windows.Forms.Label
    $val.Location = New-Object Drawing.Point(10, 40); $val.Size = New-Object Drawing.Size(280, 80)
    $card.Controls.Add($title); $card.Controls.Add($val)
    $tabInfo.Controls.Add($card)
    $script:InfoLabels[$k] = $val
    $i++
}
$btnRefreshInfo = New-Object Windows.Forms.Button
$btnRefreshInfo.Text = T 'refresh'; $btnRefreshInfo.Location = New-Object Drawing.Point(10, 300); $btnRefreshInfo.Size = New-Object Drawing.Size(140, 32)
$tabInfo.Controls.Add($btnRefreshInfo)

function Update-PcInfo {
    Set-Status (T 'working')
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $script:InfoLabels['pcCpu'].Text = "$($cpu.Name.Trim())`n$($cpu.NumberOfCores)C / $($cpu.NumberOfLogicalProcessors)T - Load $($cpu.LoadPercentage)%"
    $gpu = Get-CimInstance Win32_VideoController | Select-Object -First 1
    $script:InfoLabels['pcGpu'].Text = "$($gpu.Name)`nVRAM approx $([math]::Round($gpu.AdapterRAM/1GB, 1)) GB"
    $os = Get-CimInstance Win32_OperatingSystem
    $total = [math]::Round($os.TotalVisibleMemorySize/1MB, 1)
    $free = [math]::Round($os.FreePhysicalMemory/1MB, 1)
    $script:InfoLabels['pcRam'].Text = "$total GB total - $free GB free`nUsage $([math]::Round((($total-$free)/$total)*100, 0))%"
    $script:InfoLabels['pcOs'].Text = "$($os.Caption)`nBuild $($os.BuildNumber)"
    $up = (Get-Date) - $os.LastBootUpTime
    $script:InfoLabels['pcUp'].Text = "{0}d {1}h {2}m" -f $up.Days, $up.Hours, $up.Minutes
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $script:InfoLabels['pcDisk'].Text = "C: $([math]::Round($disk.FreeSpace/1GB, 0)) GB free / $([math]::Round($disk.Size/1GB, 0)) GB"
    $statusLabel.Text = T 'ready'
}
$btnRefreshInfo.Add_Click({ Update-PcInfo })

$tabNet = New-Tab (T 'network')
$lblAd = New-Object Windows.Forms.Label
$lblAd.Text = T 'adapter'; $lblAd.Location = New-Object Drawing.Point(10, 12); $lblAd.AutoSize = $true
$tabNet.Controls.Add($lblAd)
$netCombo = New-Object Windows.Forms.ComboBox
$netCombo.Location = New-Object Drawing.Point(110, 8); $netCombo.Width = 400
$netCombo.DropDownStyle = 'DropDownList'
$tabNet.Controls.Add($netCombo)
$btnNetScan = New-Object Windows.Forms.Button
$btnNetScan.Text = T 'refresh'; $btnNetScan.Location = New-Object Drawing.Point(530, 6); $btnNetScan.Size = New-Object Drawing.Size(110, 26)
$tabNet.Controls.Add($btnNetScan)
$lblDns = New-Object Windows.Forms.Label
$lblDns.Text = T 'dnsPreset'; $lblDns.Location = New-Object Drawing.Point(10, 48); $lblDns.AutoSize = $true
$tabNet.Controls.Add($lblDns)
$dnsButtons = @()
$dn = 0
foreach ($d in @(@('dnsAuto', $null), @('dnsCloud', @('1.1.1.1','1.0.0.1')), @('dnsGoogle', @('8.8.8.8','8.8.4.4')), @('dnsOpen', @('208.67.222.222','208.67.220.220')))) {
    $b = New-Object Windows.Forms.Button
    $b.Text = T $d[0]; $b.Tag = $d[1]
    $b.Location = New-Object Drawing.Point((10 + 155 * $dn), 70); $b.Size = New-Object Drawing.Size(145, 30)
    $tabNet.Controls.Add($b)
    $dnsButtons += $b
    $dn++
}
$btnPing = New-Object Windows.Forms.Button
$btnPing.Text = T 'pingTest'; $btnPing.Location = New-Object Drawing.Point(10, 115); $btnPing.Size = New-Object Drawing.Size(145, 30)
$tabNet.Controls.Add($btnPing)
$btnWinsock = New-Object Windows.Forms.Button
$btnWinsock.Text = T 'netReset'; $btnWinsock.Location = New-Object Drawing.Point(165, 115); $btnWinsock.Size = New-Object Drawing.Size(250, 30)
$tabNet.Controls.Add($btnWinsock)

$btnNetScan.Add_Click({
    $netCombo.Items.Clear()
    Get-NetAdapter -ErrorAction SilentlyContinue | ForEach-Object { [void]$netCombo.Items.Add("$($_.ifIndex) | $($_.Name) ($($_.Status))") }
    if ($netCombo.Items.Count -gt 0) { $netCombo.SelectedIndex = 0 }
    $statusLabel.Text = T 'done'
})
$dnsButtons | ForEach-Object {
    $b = $_
    $b.Add_Click({
        if (-not $netCombo.SelectedItem) { $statusLabel.Text = (T 'err') -f 'no adapter selected'; return }
        Set-Status (T 'working')
        try {
            $ifIndex = [int]($netCombo.SelectedItem -replace ' .*$', '')
            $servers = $b.Tag
            $current = Get-DnsClientServerAddress -InterfaceIndex $ifIndex -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses.Count -gt 0 }
            Save-ActionSnapshot 'dns' @{ dns = @(@{ ifIndex = $ifIndex; servers = @($current.ServerAddresses) }) } | Out-Null
            if ($null -eq $servers) { Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses }
            else { Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $servers }
            Clear-DnsClientCache -ErrorAction SilentlyContinue
            $statusLabel.Text = T 'done'
        } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
    })
}
$btnPing.Add_Click({
    Set-Status (T 'working')
    try {
        $pings = Test-Connection -ComputerName '1.1.1.1' -Count 4 -ErrorAction Stop
        $avg = ($pings | Measure-Object -Property ResponseTime -Average).Average
        $statusLabel.Text = (T 'pingMs') -f [math]::Round($avg, 0)
    } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
})
$btnWinsock.Add_Click({
    if ([Windows.Forms.MessageBox]::Show((T 'netReset'), (T 'confirmTitle'), 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status (T 'working')
    netsh winsock reset | Out-Null
    $statusLabel.Text = T 'done'
})

$tabGame = New-Tab (T 'gamemode')
$script:GameSnap = New-Object System.Collections.ArrayList
$gameButtons = @()
$gy = 15
foreach ($g in @(@('gDvrOff', 'gdvr'), @('gModeOn', 'gmode'), @('gHwSch', 'hags'), @('gBgOff', 'bgapps'), @('gPower', 'power'), @('gPowerUlt', 'powerult'))) {
    $b = New-Object Windows.Forms.Button
    $b.Text = T $g[0]; $b.Tag = $g[1]
    $b.Location = New-Object Drawing.Point(10, $gy); $b.Size = New-Object Drawing.Size(360, 36)
    $tabGame.Controls.Add($b)
    $gameButtons += $b
    $gy += 44
}
$gameButtons | ForEach-Object {
    $b = $_
    $b.Add_Click({
        Set-Status (T 'working')
        try {
            switch ($b.Tag) {
                'gdvr' {
                    [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 'DWord' 0))
                    [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 'DWord' 0))
                }
                'gmode' { [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\SOFTWARE\Microsoft\GameBar' 'AutoGameModeEnabled' 'DWord' 1)) }
                'hags' {
                    if (Test-GameRunning) { $statusLabel.Text = T 'gameRunningWarn'; return }
                    [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 'DWord' 2))
                }
                'bgapps' { [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 'DWord' 1)) }
                'power' { powercfg /setactive SCHEME_MIN | Out-Null }
                'powerult' {
                    $out = (powercfg /duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 2>$null) | Out-String
                    if ($out -match '([a-f0-9-]{36})') { powercfg /setactive $Matches[1] | Out-Null }
                    else { powercfg /setactive SCHEME_MIN | Out-Null }
                }
            }
            if ($script:GameSnap.Count -gt 0) { Save-ActionSnapshot 'gamemode' @{ registry = $script:GameSnap.ToArray() } | Out-Null; $script:GameSnap.Clear() }
            $statusLabel.Text = T 'done'
        } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
    })
}

$tabBrowser = New-Tab (T 'browser')
$lblBr = New-Object Windows.Forms.Label
$lblBr.Text = T 'browserSel'; $lblBr.Location = New-Object Drawing.Point(10, 14); $lblBr.AutoSize = $true
$tabBrowser.Controls.Add($lblBr)
$browserCombo = New-Object Windows.Forms.ComboBox
$browserCombo.Location = New-Object Drawing.Point(120, 10); $browserCombo.Width = 220
$browserCombo.DropDownStyle = 'DropDownList'
foreach ($br in @('Chrome','Edge','Firefox','Brave','Opera GX','All')) { [void]$browserCombo.Items.Add($br) }
$browserCombo.SelectedIndex = 0
$tabBrowser.Controls.Add($browserCombo)
$btnBrStop = New-Object Windows.Forms.Button
$btnBrStop.Text = T 'browserStop'; $btnBrStop.Location = New-Object Drawing.Point(10, 50); $btnBrStop.Size = New-Object Drawing.Size(230, 36)
$tabBrowser.Controls.Add($btnBrStop)
$btnBrCache = New-Object Windows.Forms.Button
$btnBrCache.Text = T 'browserCache'; $btnBrCache.Location = New-Object Drawing.Point(250, 50); $btnBrCache.Size = New-Object Drawing.Size(230, 36)
$tabBrowser.Controls.Add($btnBrCache)

$script:BrowserProcMap = @{
    'Chrome' = @('chrome'); 'Edge' = @('msedge'); 'Firefox' = @('firefox')
    'Brave' = @('brave'); 'Opera GX' = @('opera'); 'All' = @('chrome','msedge','firefox','brave','opera')
}
$script:BrowserCacheMap = @{
    'Chrome' = @("$env:LOCALAPPDATA\Google\Chrome\User Data\*\Cache\*", "$env:LOCALAPPDATA\Google\Chrome\User Data\*\Code Cache\*")
    'Edge' = @("$env:LOCALAPPDATA\Microsoft\Edge\User Data\*\Cache\*", "$env:LOCALAPPDATA\Microsoft\Edge\User Data\*\Code Cache\*")
    'Firefox' = @("$env:LOCALAPPDATA\Mozilla\Firefox\Profiles\*\cache2\*")
    'Brave' = @("$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data\*\Cache\*")
    'Opera GX' = @("$env:LOCALAPPDATA\Opera Software\Opera GX Stable\Cache\*", "$env:LOCALAPPDATA\Opera Software\Opera Stable\Cache\*")
}
$btnBrStop.Add_Click({
    $br = $browserCombo.SelectedItem
    if ([Windows.Forms.MessageBox]::Show(((T 'confirmClose') -f $br), (T 'confirmTitle'), 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status (T 'working')
    $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $script:BrowserProcMap[$br] -contains $_.Name.ToLower() } | Select-Object -ExpandProperty Id)
    Save-ActionSnapshot 'browser' @{ closed = $running } | Out-Null
    $r = Stop-ProcessList ([string[]]$script:BrowserProcMap[$br])
    $statusLabel.Text = (T 'stoppedSkipped') -f (@($r.stopped) -join ','), (@($r.skipped) -join ',')
})
$btnBrCache.Add_Click({
    $br = $browserCombo.SelectedItem
    Set-Status (T 'working')
    Stop-ProcessList ([string[]]$script:BrowserProcMap[$br]) | Out-Null
    $freed = 0; $files = 0
    $paths = if ($br -eq 'All') { @($script:BrowserCacheMap.Values | ForEach-Object { $_ }) } else { $script:BrowserCacheMap[$br] }
    foreach ($p in $paths) {
        Get-ChildItem -Path $p -Force -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                if ($_.PSIsContainer) { $s = (Get-ChildItem $_.FullName -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum; Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop }
                else { $s = $_.Length; Remove-Item $_.FullName -Force -ErrorAction Stop }
                if ($s) { $freed += $s; $files++ }
            } catch { }
        }
    }
    $statusLabel.Text = (T 'freedMB') -f $files, ([math]::Round($freed/1MB, 1))
})

$tabStart = New-Tab (T 'startup')
$btnStartScan = New-Object Windows.Forms.Button
$btnStartScan.Text = T 'startupScan'; $btnStartScan.Location = New-Object Drawing.Point(10, 10); $btnStartScan.Size = New-Object Drawing.Size(160, 30)
$tabStart.Controls.Add($btnStartScan)
$btnStartOff = New-Object Windows.Forms.Button
$btnStartOff.Text = T 'startupDisable'; $btnStartOff.Location = New-Object Drawing.Point(180, 10); $btnStartOff.Size = New-Object Drawing.Size(140, 30)
$tabStart.Controls.Add($btnStartOff)
$startList = New-Object Windows.Forms.CheckedListBox
$startList.Location = New-Object Drawing.Point(10, 50); $startList.Size = New-Object Drawing.Size(950, 480)
$startList.CheckOnClick = $true
$tabStart.Controls.Add($startList)
$script:StartItems = @()

$btnStartScan.Add_Click({
    Set-Status (T 'working')
    $startList.Items.Clear()
    $script:StartItems = @()
    foreach ($rp in @(@{ key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; hive = 'HKCU' }, @{ key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; hive = 'HKLM' })) {
        try {
            $props = Get-ItemProperty -Path $rp.key -ErrorAction SilentlyContinue
            if ($props) {
                $props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
                    $script:StartItems += @{ name = $_.Name; cmd = $_.Value; key = $rp.key; disabledKey = "$($rp.key)BoostDisabled" }
                    [void]$startList.Items.Add("$($_.Name)  [$($rp.hive)]")
                }
            }
        } catch { }
    }
    Get-ChildItem (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup') -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object {
        $script:StartItems += @{ name = $_.BaseName; cmd = $_.FullName; key = 'FOLDER'; disabledKey = (Join-Path $_.DirectoryName 'BoostDisabled') }
        [void]$startList.Items.Add("$($_.BaseName)  [Folder]")
    }
    $statusLabel.Text = T 'done'
})
$btnStartOff.Add_Click({
    Set-Status (T 'working')
    foreach ($idx in $startList.CheckedIndices) {
        $it = $script:StartItems[$idx]
        try {
            if ($it.key -eq 'FOLDER') {
                if (-not (Test-Path $it.disabledKey)) { New-Item -ItemType Directory -Path $it.disabledKey -Force | Out-Null }
                Move-Item $it.cmd -Destination (Join-Path $it.disabledKey (Split-Path $it.cmd -Leaf)) -Force
            } else {
                if (-not (Test-Path $it.disabledKey)) { New-Item -Path $it.disabledKey -Force | Out-Null }
                $v = (Get-ItemProperty -Path $it.key -Name $it.name -ErrorAction Stop).($it.name)
                New-ItemProperty -Path $it.disabledKey -Name $it.name -PropertyType String -Value $v -Force | Out-Null
                Remove-ItemProperty -Path $it.key -Name $it.name -Force
            }
            Write-Log "Startup disabled: $($it.name)"
        } catch { Write-Log "Startup disable failed: $($it.name) / $_" }
    }
    $startList.Items.Clear(); $script:StartItems = @()
    $statusLabel.Text = T 'done'
})

$tabOpt = New-Tab (T 'optimize')
$script:OptSnap = New-Object System.Collections.ArrayList
$optButtons = @()
$oy = 15
foreach ($o in @(@('optTelemetry', 'telemetry'), @('optServices', 'services'), @('optVisual', 'visual'), @('optMenu', 'menu'))) {
    $b = New-Object Windows.Forms.Button
    $b.Text = T $o[0]; $b.Tag = $o[1]
    $b.Location = New-Object Drawing.Point(10, $oy); $b.Size = New-Object Drawing.Size(360, 36)
    $tabOpt.Controls.Add($b)
    $optButtons += $b
    $oy += 44
}
$btnUndo = New-Object Windows.Forms.Button
$btnUndo.Text = T 'optUndo'
$btnUndo.Location = New-Object Drawing.Point(10, ($oy + 10)); $btnUndo.Size = New-Object Drawing.Size(360, 40)
$btnUndo.BackColor = [Drawing.Color]::Khaki
$tabOpt.Controls.Add($btnUndo)

$optButtons | ForEach-Object {
    $b = $_
    $b.Add_Click({
        Set-Status (T 'working')
        try {
            switch ($b.Tag) {
                'telemetry' {
                    [void]$script:OptSnap.Add((Set-RegWithSnapshot 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 'DWord' 0))
                }
                'services' {
                    if (Test-GameRunning) { $statusLabel.Text = T 'gameRunningWarn'; return }
                    $svcSnap = @()
                    foreach ($s in $script:OptServices) {
                        $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
                        if ($svc -and $svc.StartType -ne 'Manual') {
                            $svcSnap += @{ name = $s; startType = [string]$svc.StartType }
                            Set-Service -Name $s -StartupType Manual -ErrorAction SilentlyContinue
                            if ($svc.Status -eq 'Running') { try { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue } catch {} }
                        }
                    }
                    if ($svcSnap.Count -gt 0) { Save-ActionSnapshot 'optimize' @{ services = $svcSnap } | Out-Null }
                }
                'visual' {
                    [void]$script:OptSnap.Add((Set-RegWithSnapshot 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' 'DWord' 2))
                }
                'menu' {
                    [void]$script:OptSnap.Add((Set-RegWithSnapshot 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' 'String' '0'))
                    $res = [UIntPtr]::Zero
                    [Win32.Native]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$res) | Out-Null
                }
            }
            if ($script:OptSnap.Count -gt 0) { Save-ActionSnapshot 'optimize' @{ registry = $script:OptSnap.ToArray() } | Out-Null; $script:OptSnap.Clear() }
            $statusLabel.Text = T 'done'
        } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
    })
}
$btnUndo.Add_Click({
    Set-Status (T 'working')
    $any = $false
    foreach ($m in @('optimize','gamemode','dns','gear')) { if (Undo-LatestModuleSnapshot $m) { $any = $true; break } }
    if ($any) { $statusLabel.Text = (T 'undone') -f 'OK' } else { $statusLabel.Text = T 'noUndo' }
})

$tabApps = New-Tab (T 'apps')
$btnAppScan = New-Object Windows.Forms.Button
$btnAppScan.Text = T 'appsScan'; $btnAppScan.Location = New-Object Drawing.Point(10, 10); $btnAppScan.Size = New-Object Drawing.Size(200, 30)
$tabApps.Controls.Add($btnAppScan)
$btnAppUn = New-Object Windows.Forms.Button
$btnAppUn.Text = T 'appsUninstall'; $btnAppUn.Location = New-Object Drawing.Point(220, 10); $btnAppUn.Size = New-Object Drawing.Size(200, 30)
$tabApps.Controls.Add($btnAppUn)
$btnStoreScan = New-Object Windows.Forms.Button
$btnStoreScan.Text = T 'storeScan'; $btnStoreScan.Location = New-Object Drawing.Point(430, 10); $btnStoreScan.Size = New-Object Drawing.Size(180, 30)
$tabApps.Controls.Add($btnStoreScan)
$btnStoreRm = New-Object Windows.Forms.Button
$btnStoreRm.Text = T 'storeRemove'; $btnStoreRm.Location = New-Object Drawing.Point(620, 10); $btnStoreRm.Size = New-Object Drawing.Size(180, 30)
$tabApps.Controls.Add($btnStoreRm)
$btnWinget = New-Object Windows.Forms.Button
$btnWinget.Text = T 'wingetUp'; $btnWinget.Location = New-Object Drawing.Point(10, 46); $btnWinget.Size = New-Object Drawing.Size(200, 30)
$tabApps.Controls.Add($btnWinget)
$appList = New-Object Windows.Forms.CheckedListBox
$appList.Location = New-Object Drawing.Point(10, 86); $appList.Size = New-Object Drawing.Size(950, 450)
$appList.CheckOnClick = $true
$tabApps.Controls.Add($appList)
$script:AppItems = @()

$btnAppScan.Add_Click({
    Set-Status (T 'working')
    $appList.Items.Clear(); $script:AppItems = @()
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')
    Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } | Sort-Object DisplayName -Unique | ForEach-Object {
        $script:AppItems += @{ name = $_.DisplayName; quiet = $_.QuietUninstallString; normal = $_.UninstallString }
        [void]$appList.Items.Add($_.DisplayName)
    }
    $statusLabel.Text = T 'done'
})
$btnAppUn.Add_Click({
    if ($appList.CheckedIndices.Count -eq 0) { return }
    if ([Windows.Forms.MessageBox]::Show((T 'appsUninstall') + ' ?', (T 'confirmTitle'), 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status (T 'working')
    foreach ($idx in $appList.CheckedIndices) {
        $it = $script:AppItems[$idx]
        try {
            if ($it.quiet) { Start-Process cmd -ArgumentList "/c $($it.quiet)" -Wait -WindowStyle Hidden }
            elseif ($it.normal) { Start-Process cmd -ArgumentList "/c $($it.normal)" -WindowStyle Hidden }
            Write-Log "Uninstalled: $($it.name)"
        } catch { Write-Log "Uninstall failed: $($it.name) / $_" }
    }
    $statusLabel.Text = T 'done'
})
$btnStoreScan.Add_Click({
    Set-Status (T 'working')
    $appList.Items.Clear(); $script:AppItems = @()
    Get-AppxPackage | Where-Object { -not $_.IsFramework -and $_.Name -notmatch 'Microsoft\.NET|VCLibs|Microsoft\.UI|WindowsAudio|WindowsPhone|CanvasContainer|SegoeUI' } | Sort-Object Name | ForEach-Object {
        $script:AppItems += @{ name = $_.Name; pkg = $_.PackageFullName }
        [void]$appList.Items.Add($_.Name)
    }
    $statusLabel.Text = T 'done'
})
$btnStoreRm.Add_Click({
    Set-Status (T 'working')
    foreach ($idx in $appList.CheckedIndices) {
        try { Remove-AppxPackage -Package $script:AppItems[$idx].pkg -ErrorAction Stop; Write-Log "Store removed: $($script:AppItems[$idx].name)" }
        catch { Write-Log "Store remove failed: $($script:AppItems[$idx].name) / $_" }
    }
    $statusLabel.Text = T 'done'
})
$btnWinget.Add_Click({
    Set-Status (T 'working')
    try { Start-Process cmd -ArgumentList '/c winget upgrade --all --silent' -WindowStyle Hidden; $statusLabel.Text = T 'done' }
    catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
})

$tabGear = New-Tab (T 'gear')
$lblMouse = New-Object Windows.Forms.Label
$lblMouse.Text = T 'mouseSpeed'; $lblMouse.Location = New-Object Drawing.Point(10, 16); $lblMouse.AutoSize = $true
$tabGear.Controls.Add($lblMouse)
$mouseSlider = New-Object Windows.Forms.TrackBar
$mouseSlider.Location = New-Object Drawing.Point(130, 5); $mouseSlider.Width = 300
$mouseSlider.Minimum = 1; $mouseSlider.Maximum = 20; $mouseSlider.TickFrequency = 1
try { $mouseSlider.Value = [int](Get-ItemProperty 'HKCU:\Control Panel\Mouse').MouseSensitivity } catch { $mouseSlider.Value = 10 }
$tabGear.Controls.Add($mouseSlider)
$cbAccel = New-Object Windows.Forms.CheckBox
$cbAccel.Text = T 'mouseAccel'; $cbAccel.Location = New-Object Drawing.Point(10, 55); $cbAccel.AutoSize = $true
try { $m = Get-ItemProperty 'HKCU:\Control Panel\Mouse'; $cbAccel.Checked = ($m.MouseSpeed -eq '0') } catch {}
$tabGear.Controls.Add($cbAccel)
$lblKbRate = New-Object Windows.Forms.Label
$lblKbRate.Text = T 'kbRate'; $lblKbRate.Location = New-Object Drawing.Point(10, 100); $lblKbRate.AutoSize = $true
$tabGear.Controls.Add($lblKbRate)
$kbRateSlider = New-Object Windows.Forms.TrackBar
$kbRateSlider.Location = New-Object Drawing.Point(130, 90); $kbRateSlider.Width = 300
$kbRateSlider.Minimum = 0; $kbRateSlider.Maximum = 31; $kbRateSlider.TickFrequency = 1
try { $kbRateSlider.Value = [int](Get-ItemProperty 'HKCU:\Control Panel\Keyboard').KeyboardSpeed } catch { $kbRateSlider.Value = 31 }
$tabGear.Controls.Add($kbRateSlider)
$lblKbDelay = New-Object Windows.Forms.Label
$lblKbDelay.Text = T 'kbDelay'; $lblKbDelay.Location = New-Object Drawing.Point(10, 145); $lblKbDelay.AutoSize = $true
$tabGear.Controls.Add($lblKbDelay)
$kbDelaySlider = New-Object Windows.Forms.TrackBar
$kbDelaySlider.Location = New-Object Drawing.Point(130, 135); $kbDelaySlider.Width = 300
$kbDelaySlider.Minimum = 0; $kbDelaySlider.Maximum = 3; $kbDelaySlider.TickFrequency = 1
try { $kbDelaySlider.Value = [int](Get-ItemProperty 'HKCU:\Control Panel\Keyboard').KeyboardDelay } catch { $kbDelaySlider.Value = 0 }
$tabGear.Controls.Add($kbDelaySlider)
$btnGearApply = New-Object Windows.Forms.Button
$btnGearApply.Text = T 'apply'; $btnGearApply.Location = New-Object Drawing.Point(10, 185); $btnGearApply.Size = New-Object Drawing.Size(180, 34)
$tabGear.Controls.Add($btnGearApply)
$btnGearApply.Add_Click({
    Set-Status (T 'working')
    try {
        $gearSnap = @()
        $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseSensitivity' 'String' ([string]$mouseSlider.Value)
        if ($cbAccel.Checked) {
            $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseSpeed' 'String' '0'
            $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' 'String' '0'
            $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' 'String' '0'
        } else {
            $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseSpeed' 'String' '1'
            $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' 'String' '6'
            $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' 'String' '10'
        }
        $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Keyboard' 'KeyboardSpeed' 'String' ([string]$kbRateSlider.Value)
        $gearSnap += Set-RegWithSnapshot 'HKCU:\Control Panel\Keyboard' 'KeyboardDelay' 'String' ([string]$kbDelaySlider.Value)
        Save-ActionSnapshot 'gear' @{ registry = @($gearSnap) } | Out-Null
        $res = [UIntPtr]::Zero
        [Win32.Native]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$res) | Out-Null
        $statusLabel.Text = T 'done'
    } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
})

$tabAi = New-Tab (T 'assistant')
$lblProv = New-Object Windows.Forms.Label
$lblProv.Text = T 'aiProvider'; $lblProv.Location = New-Object Drawing.Point(10, 12); $lblProv.AutoSize = $true
$tabAi.Controls.Add($lblProv)
$provCombo = New-Object Windows.Forms.ComboBox
$provCombo.Location = New-Object Drawing.Point(110, 8); $provCombo.Width = 150
$provCombo.DropDownStyle = 'DropDownList'
foreach ($p in $script:Providers) { [void]$provCombo.Items.Add($p) }
$provCombo.SelectedItem = if ($script:Providers -contains $script:Provider) { $script:Provider } else { 'Groq' }
$tabAi.Controls.Add($provCombo)
$lblModel = New-Object Windows.Forms.Label
$lblModel.Text = T 'aiModel'; $lblModel.Location = New-Object Drawing.Point(280, 12); $lblModel.AutoSize = $true
$tabAi.Controls.Add($lblModel)
$modelBox = New-Object Windows.Forms.TextBox
$modelBox.Location = New-Object Drawing.Point(350, 8); $modelBox.Width = 260
$modelBox.Text = $script:Model
$tabAi.Controls.Add($modelBox)
$lblKey = New-Object Windows.Forms.Label
$lblKey.Text = T 'aiKey'; $lblKey.Location = New-Object Drawing.Point(10, 46); $lblKey.AutoSize = $true
$tabAi.Controls.Add($lblKey)
$keyBox = New-Object Windows.Forms.TextBox
$keyBox.Location = New-Object Drawing.Point(110, 42); $keyBox.Width = 380
$keyBox.UseSystemPasswordChar = $true
$tabAi.Controls.Add($keyBox)
$btnSaveKey = New-Object Windows.Forms.Button
$btnSaveKey.Text = T 'aiSave'; $btnSaveKey.Location = New-Object Drawing.Point(510, 40); $btnSaveKey.Size = New-Object Drawing.Size(200, 28)
$tabAi.Controls.Add($btnSaveKey)
$chatBox = New-Object Windows.Forms.RichTextBox
$chatBox.Location = New-Object Drawing.Point(10, 80); $chatBox.Size = New-Object Drawing.Size(950, 380)
$chatBox.ReadOnly = $true; $chatBox.BackColor = [Drawing.Color]::White
$tabAi.Controls.Add($chatBox)
$inputBox = New-Object Windows.Forms.TextBox
$inputBox.Location = New-Object Drawing.Point(10, 470); $inputBox.Width = 810
$tabAi.Controls.Add($inputBox)
$btnSend = New-Object Windows.Forms.Button
$btnSend.Text = T 'aiSend'; $btnSend.Location = New-Object Drawing.Point(840, 468); $btnSend.Size = New-Object Drawing.Size(120, 28)
$tabAi.Controls.Add($btnSend)

$provCombo.Add_SelectedIndexChanged({
    if (-not $script:UiReady) { return }
    $script:Provider = $provCombo.SelectedItem
    $keyBox.Text = Get-AiKey $provCombo.SelectedItem
    if ($provCombo.SelectedItem -eq 'Groq' -and [string]::IsNullOrWhiteSpace($modelBox.Text)) { $modelBox.Text = 'openai/gpt-oss-120b' }
    $keyBox.Enabled = ($provCombo.SelectedItem -ne 'Ollama')
})
$btnSaveKey.Add_Click({
    if (Save-AiKey $provCombo.SelectedItem $keyBox.Text.Trim()) { $statusLabel.Text = T 'aiSaved' }
})
$btnSend.Add_Click({
    $prompt = $inputBox.Text.Trim()
    if (-not $prompt) { return }
    $chatBox.SelectionColor = [Drawing.Color]::SteelBlue
    $chatBox.AppendText("You: $prompt`n")
    $inputBox.Clear()
    $provider = $provCombo.SelectedItem
    $model = $modelBox.Text.Trim()
    $key = Get-AiKey $provider
    if ($provider -ne 'Ollama' -and [string]::IsNullOrEmpty($key)) {
        $chatBox.SelectionColor = [Drawing.Color]::DarkOrange
        $chatBox.AppendText("Bot: $(Get-OfflineAnswer $prompt)`n`n")
        $statusLabel.Text = T 'ready'
        return
    }
    Set-Status (T 'working')
    try {
        $answer = Invoke-AiRequest $provider $model $key $prompt
        $script:Model = $model
        Save-Config
        $chatBox.SelectionColor = [Drawing.Color]::Black
        $chatBox.AppendText("Bot: $answer`n`n")
        $statusLabel.Text = T 'ready'
    } catch {
        $chatBox.SelectionColor = [Drawing.Color]::DarkOrange
        $chatBox.AppendText("Bot: $(Get-OfflineAnswer $prompt)`n`n")
        $statusLabel.Text = (T 'aiErr') -f $_.Exception.Message
    }
})
$inputBox.Add_KeyDown({
    if ($_.KeyCode -eq 'Enter') { $btnSend.PerformClick() }
})

$langCombo.Add_SelectedIndexChanged({
    if (-not $script:UiReady) { return }
    $langs = @('darija','fr','en','ar')
    $script:Lang = $langs[$langCombo.SelectedIndex]
    Save-Config
    [Windows.Forms.MessageBox]::Show((T 'langSet'), (T 'confirmTitle'), 'OK', 'Information') | Out-Null
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"{0}"' -f $PSCommandPath))
    $form.Close()
})
$logBtn.Add_Click({ Start-Process explorer.exe $LogDir })

$form.Add_Shown({
    Update-PcInfo
    $keyBox.Text = Get-AiKey $provCombo.SelectedItem
    if ($provCombo.SelectedItem -eq 'Groq' -and [string]::IsNullOrWhiteSpace($modelBox.Text)) { $modelBox.Text = 'openai/gpt-oss-120b' }
    if ($provCombo.SelectedItem -eq 'Ollama') { $keyBox.Enabled = $false }
    $gameLabel.Text = Get-ProtectionNote
    $script:UiReady = $true
})

Write-Log "BOOT: form built OK, showing window"
[Windows.Forms.Application]::Run($form)
Write-Log 'Panel closed'
} catch {
    $errMsg = "Boost Panel fatal error:`n" + $_.Exception.Message + "`n`n" + $_.InvocationInfo.PositionMessage
    try { Write-Log ("FATAL: " + $errMsg) } catch {}
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.MessageBox]::Show($errMsg, 'Boost Panel Error', 'OK', 'Error') | Out-Null
    } catch {}
    exit 1
}
