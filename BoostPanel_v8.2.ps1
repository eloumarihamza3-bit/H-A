try {
# Boost Panel v8.2 - H/A Team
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
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        $pn = $p.Name.ToLower()
        if ($names -contains $pn) {
            if ($script:AntiCheatServices -contains $pn) { $skipped += $p.Name; continue }
            if (Test-ProcessProtected $pn) { $skipped += $p.Name; continue }
            try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; $stopped += $p.Name } catch { $skipped += $p.Name }
        }
    }
    return @{ stopped = $stopped; skipped = $skipped }
}

function Remove-TreeSafe($item, $cutoff) {
    try {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return }
        if ($item.PSIsContainer) {
            Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue | ForEach-Object { Remove-TreeSafe $_ $cutoff }
            Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
        } else {
            if ($item.LastWriteTime -lt $cutoff) {
                $script:TCFreed += $item.Length
                $script:TCFiles++
                Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
            }
        }
    } catch { }
}
function Invoke-SafeTempCleanup {
    $script:TCFreed = 0; $script:TCFiles = 0
    $cutoff = (Get-Date).AddHours(-24)
    $targets = @(
        (Join-Path $env:TEMP '*'),
        'C:\Windows\Temp\*',
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\INetCache\*'),
        (Join-Path $env:LOCALAPPDATA 'CrashDumps\*'),
        (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache\*'),
        (Join-Path $env:LOCALAPPDATA 'D3DSCache\*')
    )
    foreach ($t in $targets) {
        Get-ChildItem -Path $t -Force -ErrorAction SilentlyContinue | ForEach-Object { Remove-TreeSafe $_ $cutoff }
    }
    try { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } catch { }
    Write-Log ("Temp cleanup: {0} files, {1:N1} MB" -f $script:TCFiles, ($script:TCFreed/1MB))
    return @{ files = $script:TCFiles; mb = [math]::Round($script:TCFreed/1MB, 1) }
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
title='Boost Panel v8.2 - H/A Team'; boost='Boost'; pcinfo='PC Info'; network='Network'; gamemode='Game Mode'; browser='Browser'; startup='Startup'; optimize='Optimize'; apps='Apps'; gear='Gear'; assistant='Assistant'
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
aiProvider='Provider'; aiModel='Model'; aiKey='API Key'; aiSave='Save Key (DPAPI)'; aiGetKey='Jib Key'; aiSend='Send'; aiOffline='(offline fallback)'
aiSaved='Key tsejjlet (mchaffra)'; aiErr='AI error: {0}'
langSet='Language set. Panel ghadi y3awed t7ell.'; confirmTitle='Confirmation'
gameRunningWarn='Game/anti-cheat khddam! Ba3d l''actions ghadi ytsfaw bach ma t7remch.'
err='Error: {0}'; logBtn='Open Log Folder'; done='Dayer!'; checkAll='Checki kolchi'; clearAll='Ne9yi kolchi'; gFixAll='Fix Game (kolchi)'; netFixAll='Fix Network (kolchi)'; confirmBrowsers='Ghadi ytsddo l''browsers ({0})! Chats ghadi ytsddo. Kmml?'; uninstallAsk='Ghadi t-uninstalli ({0}) apps b droits admin:{1}Kmml?'
}
fr = @{
title='Boost Panel v8.2 - H/A Team'; boost='Boost'; pcinfo='PC Info'; network='Réseau'; gamemode='Game Mode'; browser='Navigateur'; startup='Démarrage'; optimize='Optimiser'; apps='Applications'; gear='Périphériques'; assistant='Assistant'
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
aiProvider='Fournisseur'; aiModel='Modèle'; aiKey='Clé API'; aiSave='Enregistrer la clé (DPAPI)'; aiGetKey='Obtenir la clé'; aiSend='Envoyer'; aiOffline='(secours hors ligne)'
aiSaved='Clé enregistrée (chiffrée)'; aiErr='Erreur IA : {0}'
langSet='Langue définie. Le panneau va redémarrer.'; confirmTitle='Confirmation'
gameRunningWarn='Jeu/anti-cheat en cours ! Certaines actions seront ignorées.'
err='Erreur : {0}'; logBtn='Ouvrir les logs'; done='Fait !'; checkAll='Tout cocher'; clearAll='Tout décocher'; gFixAll='Réparer Jeu (tout)'; netFixAll='Réparer Réseau (tout)'; confirmBrowsers='Ces navigateurs vont fermer ({0}) ! Les chats seront fermés. Continuer ?'; uninstallAsk='Désinstaller ({0}) apps en admin :{1}Continuer ?'
}
en = @{
title='Boost Panel v8.2 - H/A Team'; boost='Boost'; pcinfo='PC Info'; network='Network'; gamemode='Game Mode'; browser='Browser'; startup='Startup'; optimize='Optimize'; apps='Apps'; gear='Gear'; assistant='Assistant'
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
aiProvider='Provider'; aiModel='Model'; aiKey='API Key'; aiSave='Save Key (DPAPI)'; aiGetKey='Get API Key'; aiSend='Send'; aiOffline='(offline fallback)'
aiSaved='Key saved (encrypted)'; aiErr='AI error: {0}'
langSet='Language set. Panel will restart.'; confirmTitle='Confirmation'
gameRunningWarn='Game/anti-cheat running! Some actions will be skipped.'
err='Error: {0}'; logBtn='Open Log Folder'; done='Done!'; checkAll='Check All'; clearAll='Uncheck All'; gFixAll='Fix Game (All)'; netFixAll='Fix Network (All)'; confirmBrowsers='These browsers will close ({0})! Chats will be closed. Continue?'; uninstallAsk='Uninstall ({0}) apps as admin:{1}Continue?'
}
ar = @{
title='Boost Panel v8.2 - H/A Team'; boost='تسريع'; pcinfo='معلومات PC'; network='الشبكة'; gamemode='وضع الألعاب'; browser='المتصفح'; startup='بدء التشغيل'; optimize='تحسين'; apps='التطبيقات'; gear='الأجهزة'; assistant='المساعد'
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
aiProvider='المزود'; aiModel='النموذج'; aiKey='مفتاح API'; aiSave='حفظ المفتاح (DPAPI)'; aiGetKey='احصل على المفتاح'; aiSend='إرسال'; aiOffline='(رد دون اتصال)'
aiSaved='تم حفظ المفتاح (مشفّر)'; aiErr='خطأ AI: {0}'
langSet='تم تعيين اللغة. سيُعاد تشغيل اللوحة.'; confirmTitle='تأكيد'
gameRunningWarn='اللعبة/مكافحة الغش تعمل! سيتم تجاهل بعض الإجراءات.'
err='خطأ: {0}'; logBtn='فتح السجلات'; done='تم!'; checkAll='تحديد الكل'; clearAll='إلغاء التحديد'; gFixAll='إصلاح الألعاب (الكل)'; netFixAll='إصلاح الشبكة (الكل)'; confirmBrowsers='ستُغلق هذه المتصفحات ({0})! ستُغلق المحادثات. متابعة؟'; uninstallAsk='إلغاء تثبيت ({0}) تطبيقاً بصلاحيات المدير:{1}متابعة؟'
}
}

function T([string]$k) {
    if ($script:L.ContainsKey($script:Lang) -and $script:L[$script:Lang].ContainsKey($k)) { return $script:L[$script:Lang][$k] }
    return $script:L['en'][$k]
}

$script:Providers = @('Groq','Gemini','OpenRouter','Mistral','Cerebras','OpenAI','Claude','Ollama')

$script:DefaultModels = @{
    'Groq' = 'openai/gpt-oss-120b'
    'Gemini' = 'gemini-2.0-flash'
    'OpenRouter' = 'openai/gpt-oss-120b'
    'Mistral' = 'mistral-small-latest'
    'Cerebras' = 'llama-3.3-70b'
    'OpenAI' = 'gpt-4o-mini'
    'Claude' = 'claude-sonnet-4-5'
    'Ollama' = 'llama3.2'
}

function Get-OpenAiContent($r) {
    $c = $r.choices[0].message.content
    if ($c -is [System.Array]) { return (($c | ForEach-Object { if ($_.text) { $_.text } else { [string]$_ } }) -join '') }
    return [string]$c
}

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
        return ((@($r.candidates[0].content.parts) | ForEach-Object { $_.text }) -join '')
    }
    if ($provider -eq 'Claude') {
        $bytes = [Text.Encoding]::UTF8.GetBytes((@{ model = $model; max_tokens = 1024; system = $sys; messages = @(@{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 6))
        $r = Invoke-RestMethod -Uri 'https://api.anthropic.com/v1/messages' -Method Post -Body $bytes -ContentType 'application/json' -Headers @{ 'x-api-key' = $key; 'anthropic-version' = '2023-06-01' } -TimeoutSec 60
        return ((@($r.content) | ForEach-Object { $_.text }) -join '')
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
        return (Get-OpenAiContent $r)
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
                    return (Get-OpenAiContent $r)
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

$script:C = @{
    Bg     = [Drawing.Color]::FromArgb(18, 20, 28)
    Card   = [Drawing.Color]::FromArgb(30, 33, 46)
    Card2  = [Drawing.Color]::FromArgb(42, 46, 64)
    Border = [Drawing.Color]::FromArgb(58, 63, 88)
    Accent = [Drawing.Color]::FromArgb(124, 92, 255)
    Accent2 = [Drawing.Color]::FromArgb(34, 198, 197)
    Text   = [Drawing.Color]::FromArgb(235, 238, 245)
    Muted  = [Drawing.Color]::FromArgb(150, 156, 178)
    Danger = [Drawing.Color]::FromArgb(255, 105, 105)
    Ok     = [Drawing.Color]::FromArgb(80, 220, 130)
}

function New-LogoBitmap([int]$size) {
    $bmp = New-Object Drawing.Bitmap($size, $size)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $rect = New-Object Drawing.Rectangle(1, 1, ($size - 2), ($size - 2))
    $gp = New-Object Drawing.Drawing2D.GraphicsPath
    $gp.AddEllipse($rect)
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush($rect, $script:C.Accent, [Drawing.Color]::FromArgb(56, 36, 140), 45)
    $g.FillPath($brush, $gp)
    $pen = New-Object Drawing.Pen([Drawing.Color]::White, [math]::Max(2, $size / 12))
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
    $pts = @(
        (New-Object Drawing.PointF(($size * 0.60), ($size * 0.14))),
        (New-Object Drawing.PointF(($size * 0.36), ($size * 0.55))),
        (New-Object Drawing.PointF(($size * 0.54), ($size * 0.55))),
        (New-Object Drawing.PointF(($size * 0.40), ($size * 0.88)))
    )
    $g.DrawLines($pen, $pts)
    $g.Dispose(); $pen.Dispose(); $brush.Dispose(); $gp.Dispose()
    return $bmp
}

function Set-Rounded($ctrl, [int]$r) {
    try {
        $gp = New-Object Drawing.Drawing2D.GraphicsPath
        $gp.AddArc(0, 0, (2 * $r), (2 * $r), 180, 90)
        $gp.AddArc(($ctrl.Width - 2 * $r - 1), 0, (2 * $r), (2 * $r), 270, 90)
        $gp.AddArc(($ctrl.Width - 2 * $r - 1), ($ctrl.Height - 2 * $r - 1), (2 * $r), (2 * $r), 0, 90)
        $gp.AddArc(0, ($ctrl.Height - 2 * $r - 1), (2 * $r), (2 * $r), 90, 90)
        $gp.CloseFigure()
        $ctrl.Region = New-Object Drawing.Region($gp)
        $gp.Dispose()
    } catch { }
}

$script:ActionButtons = @()

function Style-Button($b, $color, [int]$r = 9) {
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(
        [math]::Min(255, $color.R + 30), [math]::Min(255, $color.G + 30), [math]::Min(255, $color.B + 30))
    $b.BackColor = $color
    $b.ForeColor = [Drawing.Color]::White
    $b.Font = New-Object Drawing.Font('Segoe UI', 9.75, [Drawing.FontStyle]::Bold)
    $b.Cursor = 'Hand'
    $script:ActionButtons += $b
    if ($b.Width -gt 0 -and $b.Height -gt 0) { Set-Rounded $b $r }
}

function New-Card([int]$x, [int]$y, [int]$w, [int]$h) {
    $p = New-Object Windows.Forms.Panel
    $p.Location = New-Object Drawing.Point($x, $y)
    $p.Size = New-Object Drawing.Size($w, $h)
    $p.BackColor = $script:C.Card
    $p.Add_Paint({ param($s, $e)
        try {
            $pen = New-Object Drawing.Pen($script:C.Border, 1)
            $e.Graphics.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1))
            $pen.Dispose()
        } catch { }
    })
    return $p
}

function New-Label([string]$text, [int]$x, [int]$y, [double]$fontSize = 10, [bool]$bold = $false) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object Drawing.Point($x, $y)
    $l.AutoSize = $true
    $l.ForeColor = $script:C.Text
    $l.BackColor = [Drawing.Color]::Transparent
    $fs = [Drawing.FontStyle]::Regular
    if ($bold) { $fs = [Drawing.FontStyle]::Bold }
    $l.Font = New-Object Drawing.Font('Segoe UI', $fontSize, $fs)
    return $l
}

$script:TabIcons = New-Object Windows.Forms.ImageList
$script:TabIcons.ImageSize = New-Object Drawing.Size(20, 20)
$script:TabIcons.ColorDepth = 'Depth32Bit'
$script:TabIconCount = 0
function Add-TabIcon([string]$emoji) {
    try {
        $bmp = New-Object Drawing.Bitmap(20, 20)
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.TextRenderingHint = 'AntiAlias'
        $f = New-Object Drawing.Font('Segoe UI Emoji', 9.5)
        $sf = New-Object Drawing.StringFormat
        $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $g.DrawString($emoji, $f, [Drawing.Brushes]::White, (New-Object Drawing.RectangleF(0, 0, 20, 20)), $sf)
        $g.Dispose(); $f.Dispose(); $sf.Dispose()
        $script:TabIcons.Images.Add($bmp)
        $bmp.Dispose()
    } catch { $script:TabIcons.Images.Add((New-Object Drawing.Bitmap(20, 20))) }
    $script:TabIconCount++
    return ($script:TabIconCount - 1)
}

$script:IconDir = Join-Path $AppDir 'icons'
if (-not (Test-Path $script:IconDir)) { New-Item -ItemType Directory -Path $script:IconDir -Force | Out-Null }

$script:AppIcons = New-Object Windows.Forms.ImageList
$script:AppIcons.ImageSize = New-Object Drawing.Size(20, 20)
$script:AppIcons.ColorDepth = 'Depth32Bit'
[void]$script:AppIcons.Images.Add((New-Object Drawing.Bitmap(20, 20)))
$script:IconCache = @{}

function Add-IconToImageList([string]$exePath) {
    if ([string]::IsNullOrEmpty($exePath)) { return 0 }
    if ($script:IconCache.ContainsKey($exePath)) { return $script:IconCache[$exePath] }
    $idx = 0
    try {
        $ico = [Drawing.Icon]::ExtractAssociatedIcon($exePath)
        if ($ico) {
            $bmp = $ico.ToBitmap()
            $small = New-Object Drawing.Bitmap($bmp, 20, 20)
            $script:AppIcons.Images.Add($small)
            $idx = $script:AppIcons.Images.Count - 1
            $small.Dispose(); $bmp.Dispose(); $ico.Dispose()
        }
    } catch { $idx = 0 }
    $script:IconCache[$exePath] = $idx
    return $idx
}

function New-LetterTile([string]$letter) {
    $bmp = New-Object Drawing.Bitmap(20, 20)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.FillEllipse([Drawing.Brushes]::RoyalBlue, 1, 1, 18, 18)
    $f = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $sf = New-Object Drawing.StringFormat
    $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString($letter.Substring(0, 1).ToUpper(), $f, [Drawing.Brushes]::White, (New-Object Drawing.RectangleF(0, 0, 20, 20)), $sf)
    $g.Dispose(); $f.Dispose(); $sf.Dispose()
    return $bmp
}

function Get-LetterIndex([string]$letter) {
    if ([string]::IsNullOrWhiteSpace($letter)) { return 0 }
    $letter = $letter.Substring(0, 1).ToUpper()
    $tileKey = 'tile:' + $letter
    if (-not $script:IconCache.ContainsKey($tileKey)) {
        $script:AppIcons.Images.Add((New-LetterTile $letter))
        $script:IconCache[$tileKey] = $script:AppIcons.Images.Count - 1
    }
    return $script:IconCache[$tileKey]
}

function Get-IconFromFile([string]$raw) {
    try {
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        $p = $raw.Trim().Trim('"')
        if ($p -match ',') { $p = ($p -split ',')[0].Trim().Trim('"') }
        $p = [Environment]::ExpandEnvironmentVariables($p)
        if (-not (Test-Path $p)) { return $null }
        return [Drawing.Icon]::ExtractAssociatedIcon($p)
    } catch { return $null }
}

$script:IconPaths = @{
    discord = @("$env:LOCALAPPDATA\Discord\app-*\Discord.exe")
    spotify = @("$env:APPDATA\Spotify\Spotify.exe")
    steam = @("C:\Program Files (x86)\Steam\steam.exe", "$env:ProgramFiles\Steam\steam.exe")
    steamwebhelper = @("C:\Program Files (x86)\Steam\steam.exe", "$env:ProgramFiles\Steam\steam.exe")
    epicgameslauncher = @("C:\Program Files (x86)\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe")
    epicwebhelper = @("C:\Program Files (x86)\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe")
    onedrive = @("$env:LOCALAPPDATA\Microsoft\OneDrive\*\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe")
    skype = @("$env:ProgramFiles\Microsoft Office\root\Office*\skype.exe")
    teams = @("$env:LOCALAPPDATA\Microsoft\Teams\current\Teams.exe", "$env:LOCALAPPDATA\Microsoft\TeamsMeetingAddin\*")
    slack = @("$env:LOCALAPPDATA\slack\app-*\slack.exe")
    zoom = @("$env:APPDATA\Zoom\bin\Zoom.exe")
    firefox = @("C:\Program Files\Mozilla Firefox\firefox.exe", "C:\Program Files (x86)\Mozilla Firefox\firefox.exe")
    chrome = @("C:\Program Files\Google\Chrome\Application\chrome.exe", "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")
    msedge = @("C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe", "C:\Program Files\Microsoft\Edge\Application\msedge.exe")
    brave = @("C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe", "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\Application\brave.exe")
    opera = @("$env:LOCALAPPDATA\Programs\Opera\opera.exe", "$env:LOCALAPPDATA\Programs\Opera GX\opera.exe")
    operagx = @("$env:LOCALAPPDATA\Programs\Opera GX\opera.exe", "$env:LOCALAPPDATA\Programs\Opera\opera.exe")
    yourphone = @("C:\Program Files\WindowsApps\Microsoft.YourPhone_*\YourPhone.exe")
    gamebar = @("C:\Windows\System32\XboxGameBar.exe", "C:\Windows\System32\Windows.Gaming.GameBar.PresenceServerInternal.exe")
    creativecloud = @("C:\Program Files\Adobe\Adobe Creative Cloud\ACC\Creative Cloud.exe")
    wallpaperengine = @("C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine\wallpaper32.exe")
    rainmeter = @("C:\Program Files\Rainmeter\Rainmeter.exe")
    icue = @("C:\Program Files\Corsair\CORSAIR iCUE Software\iCUE.exe", "C:\Program Files\Corsair\CORSAIR iCUE 4 Software\iCUE.exe")
}

$script:AppNames = @{
    discord = 'Discord'; spotify = 'Spotify'; steam = 'Steam'; steamwebhelper = 'Steam'
    epicgameslauncher = 'Epic Games'; epicwebhelper = 'Epic Games'; onedrive = 'OneDrive'
    skype = 'Skype'; teams = 'Microsoft Teams'; slack = 'Slack'; zoom = 'Zoom'
    firefox = 'Firefox'; chrome = 'Google Chrome'; msedge = 'Microsoft Edge'; brave = 'Brave'
    opera = 'Opera'; operagx = 'Opera GX'; yourphone = 'Your Phone'; gamebar = 'Xbox Game Bar'
    creativecloud = 'Adobe Creative Cloud'; wallpaperengine = 'Wallpaper Engine'
    rainmeter = 'Rainmeter'; icue = 'CORSAIR iCUE'
}

function Find-AppExe([string]$procName) {
    $proc = Get-Process -Name $procName -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Select-Object -First 1
    if ($proc) { return $proc.Path }
    if ($script:IconPaths.ContainsKey($procName)) {
        foreach ($pat in $script:IconPaths[$procName]) {
            try {
                $hit = Resolve-Path $pat -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($hit) { return $hit.Path }
            } catch { }
        }
    }
    $disp = $procName
    if ($script:AppNames.ContainsKey($procName)) { $disp = $script:AppNames[$procName] }
    try {
        if (-not $script:ShortcutIndex) {
            $script:ShortcutIndex = @{}
            $sh = New-Object -ComObject WScript.Shell
            foreach ($menu in @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))) {
                Get-ChildItem $menu -Filter *.lnk -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        $target = $sh.CreateShortcut($_.FullName).TargetPath
                        if ($target) {
                            $base = [IO.Path]::GetFileNameWithoutExtension($_.Name).ToLower()
                            if (-not $script:ShortcutIndex.ContainsKey($base)) { $script:ShortcutIndex[$base] = $target }
                        }
                    } catch { }
                }
            }
        }
        foreach ($k in @($disp.ToLower(), $procName.ToLower())) {
            if ($script:ShortcutIndex.ContainsKey($k)) {
                $t = $script:ShortcutIndex[$k]
                if (Test-Path $t) { return $t }
            }
        }
    } catch { }
    return $null
}

function Get-AppImage([string]$procName) {
    if ([string]::IsNullOrWhiteSpace($procName)) { return 0 }
    $cacheKey = 'app:' + $procName
    if ($script:IconCache.ContainsKey($cacheKey)) { return $script:IconCache[$cacheKey] }
    $png = Join-Path $script:IconDir ($procName + '.png')
    if (Test-Path $png) {
        try {
            $bmp = [Drawing.Bitmap]::FromFile($png)
            $small = New-Object Drawing.Bitmap($bmp, 20, 20)
            $script:AppIcons.Images.Add($small)
            $idx = $script:AppIcons.Images.Count - 1
            $small.Dispose(); $bmp.Dispose()
            $script:IconCache[$cacheKey] = $idx
            return $idx
        } catch { }
    }
    $idx = 0
    $exe = Find-AppExe $procName
    if ($exe) {
        $idx = Add-IconToImageList $exe
        if ($idx -gt 0) {
            try {
                $ico = [Drawing.Icon]::ExtractAssociatedIcon($exe)
                if ($ico) { ($ico.ToBitmap()).Save($png, [Drawing.Imaging.ImageFormat]::Png); $ico.Dispose() }
            } catch { }
        }
    }
    if ($idx -eq 0) {
        $idx = Get-LetterIndex $procName
    }
    $script:IconCache[$cacheKey] = $idx
    return $idx
}

function Get-ExeFromCmd([string]$cmd) {
    if ([string]::IsNullOrWhiteSpace($cmd)) { return $null }
    if ($cmd -like '*.lnk') { if (Test-Path $cmd) { return $cmd }; return $null }
    $s = $cmd.Trim()
    if ($s.StartsWith('"')) {
        $end = $s.IndexOf('"', 1)
        if ($end -gt 1) { $s = $s.Substring(1, $end - 1) } else { $s = $s.Trim('"') }
    } else {
        $sp = $s.IndexOf(' ')
        if ($sp -gt 0) { $s = $s.Substring(0, $sp) }
    }
    $s = [Environment]::ExpandEnvironmentVariables($s)
    if (-not (Test-Path $s)) {
        if ($s -notmatch '[\\/]') {
            try { $resolved = (Get-Command $s -ErrorAction SilentlyContinue).Source; if ($resolved) { $s = $resolved } } catch { }
        }
    }
    if (Test-Path $s) { return $s }
    return $null
}

$form = New-Object Windows.Forms.Form
$form.Text = T 'title'
$form.Size = New-Object Drawing.Size(1060, 720)
$form.MinimumSize = New-Object Drawing.Size(1060, 720)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
$form.BackColor = $script:C.Bg
try { $form.Icon = [Drawing.Icon]::FromHandle((New-LogoBitmap 32).GetHicon()) } catch { }
if ($script:Lang -eq 'ar') { $form.RightToLeft = 'Yes'; $form.RightToLeftLayout = $true }

$statusBar = New-Object Windows.Forms.StatusStrip
$statusBar.BackColor = $script:C.Card
$statusBar.SizingGrip = $false
$statusLabel = New-Object Windows.Forms.ToolStripStatusLabel
$statusLabel.Text = T 'ready'
$statusLabel.Spring = $true
$statusLabel.ForeColor = $script:C.Muted
[void]$statusBar.Items.Add($statusLabel)
$gameStatus = New-Object Windows.Forms.ToolStripStatusLabel
$gameStatus.ForeColor = $script:C.Danger
$gameStatus.Text = ''
[void]$statusBar.Items.Add($gameStatus)
$form.Controls.Add($statusBar)

$header = New-Object Windows.Forms.Panel
$header.Dock = 'Top'
$header.Height = 64
$header.Add_Paint({ param($s, $e)
    try {
        $rect = New-Object Drawing.Rectangle(0, 0, $s.Width, $s.Height)
        $brush = New-Object Drawing.Drawing2D.LinearGradientBrush($rect, $script:C.Accent, [Drawing.Color]::FromArgb(30, 24, 58), 20)
        $e.Graphics.FillRectangle($brush, $rect)
        $brush.Dispose()
    } catch { }
})
$logoBox = New-Object Windows.Forms.PictureBox
$logoBox.Size = New-Object Drawing.Size(40, 40)
$logoBox.Location = New-Object Drawing.Point(14, 12)
$logoBox.SizeMode = 'Zoom'
$logoBox.BackColor = [Drawing.Color]::Transparent
$logoBox.Image = (New-LogoBitmap 40)
$header.Controls.Add($logoBox)
$titleLbl = New-Label 'BOOST PANEL' 64 6 15 $true
$titleLbl.ForeColor = [Drawing.Color]::White
$verLbl = New-Label 'v8.2  •  H/A TEAM' 66 37 8.5 $false
$verLbl.ForeColor = [Drawing.Color]::FromArgb(216, 208, 255)
$langLbl = New-Label 'Lang:' 800 20 9.5 $false
$langLbl.ForeColor = [Drawing.Color]::White
$langCombo = New-Object Windows.Forms.ComboBox
$langCombo.Location = New-Object Drawing.Point(855, 17)
$langCombo.Width = 105
$langCombo.DropDownStyle = 'DropDownList'
$langCombo.FlatStyle = 'Flat'
[void]$langCombo.Items.Add('Darija'); [void]$langCombo.Items.Add('Francais'); [void]$langCombo.Items.Add('English'); [void]$langCombo.Items.Add('العربية')
$langCombo.SelectedIndex = @('darija','fr','en','ar').IndexOf($script:Lang)
$logBtn = New-Object Windows.Forms.Button
$logBtn.Text = T 'logBtn'
$logBtn.Location = New-Object Drawing.Point(968, 16)
$logBtn.Size = New-Object Drawing.Size(80, 28)
Style-Button $logBtn $script:C.Card2 6
$logBtn.Font = New-Object Drawing.Font('Segoe UI', 8, [Drawing.FontStyle]::Bold)
$header.Controls.AddRange(@($logoBox, $titleLbl, $verLbl, $langLbl, $langCombo, $logBtn))
$form.Controls.Add($header)

$tabs = New-Object Windows.Forms.TabControl
$tabs.Dock = 'Fill'
$tabs.ImageList = $script:TabIcons
$tabs.DrawMode = 'OwnerDrawFixed'
$tabs.SizeMode = 'Fixed'
$tabs.ItemSize = New-Object Drawing.Size(101, 36)
$tabs.Padding = New-Object Drawing.Point(14, 6)
$tabs.Add_DrawItem({ param($s, $e)
    try {
        $tc = $s
        $selected = ($e.Index -eq $tc.SelectedIndex)
        $bg = $script:C.Card
        if ($selected) { $bg = $script:C.Accent }
        $fg = $script:C.Muted
        if ($selected) { $fg = [Drawing.Color]::White }
        $rect = $e.Bounds
        $bgBrush = New-Object Drawing.SolidBrush($bg)
        $e.Graphics.FillRectangle($bgBrush, $rect)
        $bgBrush.Dispose()
        $imgIdx = $tc.TabPages[$e.Index].ImageIndex
        if ($imgIdx -ge 0 -and $imgIdx -lt $script:TabIcons.Images.Count) {
            $e.Graphics.DrawImage($script:TabIcons.Images[$imgIdx], ($rect.X + 5), ($rect.Y + [int](($rect.Height - 20) / 2)), 20, 20)
        }
        $font = New-Object Drawing.Font('Segoe UI', 9)
        if ($selected) { $font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold) }
        $textBrush = New-Object Drawing.SolidBrush($fg)
        $sf = New-Object Drawing.StringFormat
        $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $e.Graphics.DrawString($tc.TabPages[$e.Index].Text, $font, $textBrush, (New-Object Drawing.RectangleF(($rect.X + 24), $rect.Y, ($rect.Width - 26), $rect.Height)), $sf)
        $textBrush.Dispose(); $font.Dispose(); $sf.Dispose()
    } catch { }
})
$form.Controls.Add($tabs)
$tabs.BringToFront()

function New-Tab([string]$title, [string]$emoji) {
    $t = New-Object Windows.Forms.TabPage
    $t.Text = $title
    $t.Padding = New-Object Windows.Forms.Padding(12)
    $t.AutoScroll = $true
    $t.BackColor = $script:C.Bg
    $t.ForeColor = $script:C.Text
    $t.ImageIndex = Add-TabIcon $emoji
    [void]$tabs.TabPages.Add($t)
    return $t
}

function Set-Status([string]$msg) {
    $statusLabel.Text = $msg
    $busy = ($msg -eq (T 'working'))
    $form.UseWaitCursor = $busy
    foreach ($b in $script:ActionButtons) { try { $b.Enabled = (-not $busy) } catch { } }
    [Windows.Forms.Application]::DoEvents()
}

$tabBoost = New-Tab (T 'boost') '⚡'
$lblWarn = New-Label (Get-ProtectionNote) 12 8 9.5 $false
$lblWarn.ForeColor = $script:C.Danger
$tabBoost.Controls.Add($lblWarn)
$btnBoostAll = New-Object Windows.Forms.Button
$btnBoostAll.Text = T 'checkAll'
$btnBoostAll.Location = New-Object Drawing.Point(820, 4)
$btnBoostAll.Size = New-Object Drawing.Size(100, 24)
Style-Button $btnBoostAll $script:C.Card2 6
$btnBoostAll.Font = New-Object Drawing.Font('Segoe UI', 8, [Drawing.FontStyle]::Bold)
$btnBoostNone = New-Object Windows.Forms.Button
$btnBoostNone.Text = T 'clearAll'
$btnBoostNone.Location = New-Object Drawing.Point(928, 4)
$btnBoostNone.Size = New-Object Drawing.Size(100, 24)
Style-Button $btnBoostNone $script:C.Card2 6
$btnBoostNone.Font = New-Object Drawing.Font('Segoe UI', 8, [Drawing.FontStyle]::Bold)
$tabBoost.Controls.AddRange(@($btnBoostAll, $btnBoostNone))

$boostCard = New-Card 12 32 1020 330
$tabBoost.Controls.Add($boostCard)
$boostFlow = New-Object Windows.Forms.FlowLayoutPanel
$boostFlow.Location = New-Object Drawing.Point(10, 10)
$boostFlow.Size = New-Object Drawing.Size(1000, 308)
$boostFlow.FlowDirection = 'LeftToRight'
$boostFlow.WrapContents = $true
$boostFlow.AutoScroll = $true
$boostFlow.BackColor = $script:C.Card
$boostFlow.Padding = New-Object Windows.Forms.Padding(6)
$script:AppChecks = @{}
foreach ($app in ($script:Presets | Select-Object -Unique)) {
    $disp = $app
    if ($script:AppNames.ContainsKey($app)) { $disp = $script:AppNames[$app] }
    $row = New-Object Windows.Forms.Panel
    $row.Size = New-Object Drawing.Size(238, 32)
    $row.BackColor = $script:C.Card
    $pb = New-Object Windows.Forms.PictureBox
    $pb.Size = New-Object Drawing.Size(20, 20)
    $pb.Location = New-Object Drawing.Point(4, 6)
    $pb.SizeMode = 'Zoom'
    try {
        $imgIdx = Get-AppImage $app
        if ($imgIdx -ge 0 -and $imgIdx -lt $script:AppIcons.Images.Count) { $pb.Image = $script:AppIcons.Images[$imgIdx] }
    } catch { }
    $cb = New-Object Windows.Forms.CheckBox
    $cb.Text = $disp
    $cb.Location = New-Object Drawing.Point(28, 5)
    $cb.AutoSize = $true
    $cb.ForeColor = $script:C.Text
    $cb.Tag = $app
    $row.Controls.Add($pb)
    $row.Controls.Add($cb)
    $boostFlow.Controls.Add($row)
    $script:AppChecks[$app] = $cb
}
Write-Log ("BOOT: boost checks = " + $script:AppChecks.Count + ", icons = " + $script:AppIcons.Images.Count)

$btnFreeRam = New-Object Windows.Forms.Button
$btnFreeRam.Text = T 'freeRam'
$btnFreeRam.Location = New-Object Drawing.Point(12, 366)
$btnFreeRam.Size = New-Object Drawing.Size(245, 44)
Style-Button $btnFreeRam $script:C.Danger 10
$btnCleanRam = New-Object Windows.Forms.Button
$btnCleanRam.Text = T 'cleanRam'
$btnCleanRam.Location = New-Object Drawing.Point(269, 366)
$btnCleanRam.Size = New-Object Drawing.Size(245, 44)
Style-Button $btnCleanRam $script:C.Accent 10
$btnTemp = New-Object Windows.Forms.Button
$btnTemp.Text = T 'tempClean'
$btnTemp.Location = New-Object Drawing.Point(526, 366)
$btnTemp.Size = New-Object Drawing.Size(245, 44)
Style-Button $btnTemp $script:C.Accent 10
$btnFlush = New-Object Windows.Forms.Button
$btnFlush.Text = T 'flushDns'
$btnFlush.Location = New-Object Drawing.Point(783, 366)
$btnFlush.Size = New-Object Drawing.Size(245, 44)
Style-Button $btnFlush $script:C.Accent2 10
$tabBoost.Controls.AddRange(@($btnFreeRam, $btnCleanRam, $btnTemp, $btnFlush))

$btnFreeRam.Add_Click({
    $sel = @()
    foreach ($k in $script:AppChecks.Keys) { if ($script:AppChecks[$k].Checked) { $sel += $k } }
    if ($sel.Count -eq 0) { $sel = @($script:Presets | Select-Object -Unique) }
    $browsers = @('chrome','msedge','firefox','brave','opera','operagx')
    $brHit = @($sel | Where-Object { $browsers -contains $_ })
    if ($brHit.Count -gt 0) {
        $brNames = (@($brHit | ForEach-Object { if ($script:AppNames.ContainsKey($_)) { $script:AppNames[$_] } else { $_ } }) -join ', ')
        if ([Windows.Forms.MessageBox]::Show(((T 'confirmBrowsers') -f $brNames), (T 'confirmTitle'), 'YesNo', 'Warning') -ne 'Yes') { return }
    }
    Set-Status (T 'working')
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

$btnBoostAll.Add_Click({ foreach ($k in $script:AppChecks.Keys) { $script:AppChecks[$k].Checked = $true } })
$btnBoostNone.Add_Click({ foreach ($k in $script:AppChecks.Keys) { $script:AppChecks[$k].Checked = $false } })

$tabInfo = New-Tab (T 'pcinfo') '🖥️'
$script:InfoLabels = @{}
$script:InfoEmo = @{ pcCpu = '⚙️'; pcGpu = '🎮'; pcRam = '🧠'; pcOs = '🪟'; pcUp = '⏱️'; pcDisk = '💾' }
$i = 0
foreach ($k in @('pcCpu','pcGpu','pcRam','pcOs','pcUp','pcDisk')) {
    $card = New-Card (12 + 344 * ($i % 3)) (12 + 162 * [math]::Floor($i / 3)) 332 150
    $emo = New-Label $script:InfoEmo[$k] 16 14 16 $false
    $ttl = New-Label (T $k) 52 20 11 $true
    $ttl.ForeColor = $script:C.Accent2
    $val = New-Label '' 16 58 9.75 $false
    $val.ForeColor = $script:C.Text
    $val.AutoSize = $false
    $val.Size = New-Object Drawing.Size(300, 80)
    $card.Controls.AddRange(@($emo, $ttl, $val))
    $tabInfo.Controls.Add($card)
    $script:InfoLabels[$k] = $val
    $i++
}
$btnRefreshInfo = New-Object Windows.Forms.Button
$btnRefreshInfo.Text = T 'refresh'
$btnRefreshInfo.Location = New-Object Drawing.Point(12, 340)
$btnRefreshInfo.Size = New-Object Drawing.Size(160, 38)
Style-Button $btnRefreshInfo $script:C.Accent 8
$tabInfo.Controls.Add($btnRefreshInfo)

function Update-PcInfo {
    Set-Status (T 'working')
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $script:InfoLabels['pcCpu'].Text = "⚙ $($cpu.Name.Trim())`n$($cpu.NumberOfCores)C / $($cpu.NumberOfLogicalProcessors)T - Load $($cpu.LoadPercentage)%"
    $gpu = Get-CimInstance Win32_VideoController | Select-Object -First 1
    $script:InfoLabels['pcGpu'].Text = "🎮 $($gpu.Name)`nVRAM approx $([math]::Round($gpu.AdapterRAM/1GB, 1)) GB"
    $os = Get-CimInstance Win32_OperatingSystem
    $total = [math]::Round($os.TotalVisibleMemorySize/1MB, 1)
    $free = [math]::Round($os.FreePhysicalMemory/1MB, 1)
    $script:InfoLabels['pcRam'].Text = "🧠 $total GB total - $free GB free`nUsage $([math]::Round((($total-$free)/$total)*100, 0))%"
    $script:InfoLabels['pcOs'].Text = "🪟 $($os.Caption)`nBuild $($os.BuildNumber)"
    $up = (Get-Date) - $os.LastBootUpTime
    $script:InfoLabels['pcUp'].Text = "⏱ {0}d {1}h {2}m" -f $up.Days, $up.Hours, $up.Minutes
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $script:InfoLabels['pcDisk'].Text = "💾 C: $([math]::Round($disk.FreeSpace/1GB, 0)) GB free / $([math]::Round($disk.Size/1GB, 0)) GB"
    $statusLabel.Text = T 'ready'
}
$btnRefreshInfo.Add_Click({ Update-PcInfo })

$tabNet = New-Tab (T 'network') '🌐'
$lblAd = New-Label (T 'adapter') 12 14 10 $true
$tabNet.Controls.Add($lblAd)
$netCombo = New-Object Windows.Forms.ComboBox
$netCombo.Location = New-Object Drawing.Point(12, 40)
$netCombo.Width = 500
$netCombo.DropDownStyle = 'DropDownList'
$netCombo.FlatStyle = 'Flat'
$tabNet.Controls.Add($netCombo)
$btnNetScan = New-Object Windows.Forms.Button
$btnNetScan.Text = T 'refresh'
$btnNetScan.Location = New-Object Drawing.Point(524, 38)
$btnNetScan.Size = New-Object Drawing.Size(110, 26)
Style-Button $btnNetScan $script:C.Card2 6
$btnNetScan.Font = New-Object Drawing.Font('Segoe UI', 8.5, [Drawing.FontStyle]::Bold)
$tabNet.Controls.Add($btnNetScan)
$lblDns = New-Label (T 'dnsPreset') 12 84 10 $true
$tabNet.Controls.Add($lblDns)
$dnsButtons = @()
$dn = 0
foreach ($d in @(@('dnsAuto', $null), @('dnsCloud', @('1.1.1.1','1.0.0.1')), @('dnsGoogle', @('8.8.8.8','8.8.4.4')), @('dnsOpen', @('208.67.222.222','208.67.220.220')))) {
    $b = New-Object Windows.Forms.Button
    $b.Text = T $d[0]
    $b.Tag = $d[1]
    $b.Location = New-Object Drawing.Point((12 + 160 * $dn), 112)
    $b.Size = New-Object Drawing.Size(150, 38)
    Style-Button $b $script:C.Accent 8
    $tabNet.Controls.Add($b)
    $dnsButtons += $b
    $dn++
}
$btnPing = New-Object Windows.Forms.Button
$btnPing.Text = T 'pingTest'
$btnPing.Location = New-Object Drawing.Point(12, 166)
$btnPing.Size = New-Object Drawing.Size(150, 38)
Style-Button $btnPing $script:C.Accent2 8
$btnWinsock = New-Object Windows.Forms.Button
$btnWinsock.Text = T 'netReset'
$btnWinsock.Location = New-Object Drawing.Point(172, 166)
$btnWinsock.Size = New-Object Drawing.Size(280, 38)
Style-Button $btnWinsock $script:C.Danger 8
$pingCard = New-Card 12 220 470 52
$pingLabel = New-Label '' 16 16 10.5 $true
$pingCard.Controls.Add($pingLabel)
$tabNet.Controls.Add($pingCard)
$btnNetFix = New-Object Windows.Forms.Button
$btnNetFix.Text = T 'netFixAll'
$btnNetFix.Location = New-Object Drawing.Point(464, 166)
$btnNetFix.Size = New-Object Drawing.Size(230, 38)
Style-Button $btnNetFix $script:C.Accent 8
$tabNet.Controls.Add($btnNetFix)
$btnNetFix.Add_Click({
    Set-Status (T 'working')
    try {
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        if ($netCombo.SelectedItem) {
            $ifIndex = [int]($netCombo.SelectedItem -replace ' .*$', '')
            $current = Get-DnsClientServerAddress -InterfaceIndex $ifIndex -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses.Count -gt 0 }
            Save-ActionSnapshot 'dns' @{ dns = @(@{ ifIndex = $ifIndex; servers = @($current.ServerAddresses) }) } | Out-Null
            Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses @('1.1.1.1','1.0.0.1')
        }
        $pings = Test-Connection -ComputerName '1.1.1.1' -Count 4 -ErrorAction Stop
        $avg = ($pings | Measure-Object -Property ResponseTime -Average).Average
        $pingLabel.ForeColor = $script:C.Ok
        $pingLabel.Text = (T 'pingMs') -f [math]::Round($avg, 0)
        $statusLabel.Text = T 'done'
    } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
})

function Invoke-DnsAction($servers) {
    if (-not $netCombo.SelectedItem) { $statusLabel.Text = (T 'err') -f 'no adapter selected'; return }
    Set-Status (T 'working')
    try {
        $ifIndex = [int]($netCombo.SelectedItem -replace ' .*$', '')
        $current = Get-DnsClientServerAddress -InterfaceIndex $ifIndex -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses.Count -gt 0 }
        Save-ActionSnapshot 'dns' @{ dns = @(@{ ifIndex = $ifIndex; servers = @($current.ServerAddresses) }) } | Out-Null
        if ($null -eq $servers) { Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses }
        else { Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $servers }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        $statusLabel.Text = T 'done'
    } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
}
$dnsButtons | ForEach-Object {
    $_.Add_Click({ Invoke-DnsAction $this.Tag })
}
$btnNetScan.Add_Click({
    $netCombo.Items.Clear()
    Get-NetAdapter -ErrorAction SilentlyContinue | ForEach-Object { [void]$netCombo.Items.Add("$($_.ifIndex) | $($_.Name) ($($_.Status))") }
    if ($netCombo.Items.Count -gt 0) { $netCombo.SelectedIndex = 0 }
    $statusLabel.Text = T 'done'
})
$btnPing.Add_Click({
    Set-Status (T 'working')
    try {
        $pings = Test-Connection -ComputerName '1.1.1.1' -Count 4 -ErrorAction Stop
        $avg = ($pings | Measure-Object -Property ResponseTime -Average).Average
        $pingLabel.Text = (T 'pingMs') -f [math]::Round($avg, 0)
        $pingLabel.ForeColor = $script:C.Ok
        $statusLabel.Text = T 'ready'
    } catch {
        $pingLabel.ForeColor = $script:C.Danger
        $pingLabel.Text = (T 'err') -f $_.Exception.Message
    }
})
$btnWinsock.Add_Click({
    if ([Windows.Forms.MessageBox]::Show((T 'netReset'), (T 'confirmTitle'), 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status (T 'working')
    netsh winsock reset | Out-Null
    $statusLabel.Text = T 'done'
})

function Invoke-GameAction([string]$action) {
    Set-Status (T 'working')
    try {
        switch ($action) {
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
            'fixall' {
                [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 'DWord' 0))
                [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 'DWord' 0))
                [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\SOFTWARE\Microsoft\GameBar' 'AutoGameModeEnabled' 'DWord' 1))
                [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 'DWord' 1))
                if (-not (Test-GameRunning)) {
                    [void]$script:GameSnap.Add((Set-RegWithSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 'DWord' 2))
                }
                powercfg /setactive SCHEME_MIN | Out-Null
            }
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
}

$tabGame = New-Tab (T 'gamemode') '🎮'
$script:GameSnap = New-Object System.Collections.ArrayList
$gameButtons = @()
$gy = 14
foreach ($g in @(@('gDvrOff', 'gdvr', $script:C.Accent), @('gModeOn', 'gmode', $script:C.Accent), @('gHwSch', 'hags', $script:C.Accent2), @('gBgOff', 'bgapps', $script:C.Accent2), @('gPower', 'power', $script:C.Card2), @('gPowerUlt', 'powerult', $script:C.Card2))) {
    $b = New-Object Windows.Forms.Button
    $b.Text = T $g[0]
    $b.Tag = $g[1]
    $b.Location = New-Object Drawing.Point(12, $gy)
    $b.Size = New-Object Drawing.Size(420, 44)
    Style-Button $b $g[2] 10
    $tabGame.Controls.Add($b)
    $gameButtons += $b
    $gy += 52
}
$gameButtons | ForEach-Object {
    $_.Add_Click({ Invoke-GameAction $this.Tag })
}
$btnGameAll = New-Object Windows.Forms.Button
$btnGameAll.Text = T 'gFixAll'
$btnGameAll.Location = New-Object Drawing.Point(12, ($gy + 8))
$btnGameAll.Size = New-Object Drawing.Size(420, 46)
Style-Button $btnGameAll $script:C.Accent 10
$tabGame.Controls.Add($btnGameAll)
$btnGameAll.Add_Click({ Invoke-GameAction 'fixall' })

$tabBrowser = New-Tab (T 'browser') '🧭'
$lblBr = New-Label (T 'browserSel') 12 14 10 $true
$tabBrowser.Controls.Add($lblBr)
$browserCombo = New-Object Windows.Forms.ComboBox
$browserCombo.Location = New-Object Drawing.Point(12, 40)
$browserCombo.Width = 260
$browserCombo.DropDownStyle = 'DropDownList'
$browserCombo.FlatStyle = 'Flat'
foreach ($br in @('Chrome','Edge','Firefox','Brave','Opera GX','All')) { [void]$browserCombo.Items.Add($br) }
$browserCombo.SelectedIndex = 0
$tabBrowser.Controls.Add($browserCombo)
$btnBrStop = New-Object Windows.Forms.Button
$btnBrStop.Text = T 'browserStop'
$btnBrStop.Location = New-Object Drawing.Point(12, 86)
$btnBrStop.Size = New-Object Drawing.Size(250, 42)
Style-Button $btnBrStop $script:C.Danger 8
$btnBrCache = New-Object Windows.Forms.Button
$btnBrCache.Text = T 'browserCache'
$btnBrCache.Location = New-Object Drawing.Point(274, 86)
$btnBrCache.Size = New-Object Drawing.Size(250, 42)
Style-Button $btnBrCache $script:C.Accent 8
$tabBrowser.Controls.AddRange(@($btnBrStop, $btnBrCache))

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

$tabStart = New-Tab (T 'startup') '🚀'
$btnStartScan = New-Object Windows.Forms.Button
$btnStartScan.Text = T 'startupScan'
$btnStartScan.Location = New-Object Drawing.Point(12, 10)
$btnStartScan.Size = New-Object Drawing.Size(180, 38)
Style-Button $btnStartScan $script:C.Accent 8
$btnStartOff = New-Object Windows.Forms.Button
$btnStartOff.Text = T 'startupDisable'
$btnStartOff.Location = New-Object Drawing.Point(204, 10)
$btnStartOff.Size = New-Object Drawing.Size(160, 38)
Style-Button $btnStartOff $script:C.Danger 8
$tabStart.Controls.AddRange(@($btnStartScan, $btnStartOff))
$startList = New-Object Windows.Forms.ListView
$startList.Location = New-Object Drawing.Point(12, 58)
$startList.Size = New-Object Drawing.Size(1016, 480)
$startList.View = 'Details'
$startList.CheckBoxes = $true
$startList.FullRowSelect = $true
$startList.BorderStyle = 'None'
$startList.BackColor = $script:C.Card
$startList.ForeColor = $script:C.Text
$startList.SmallImageList = $script:AppIcons
[void]$startList.Columns.Add('App', 460)
[void]$startList.Columns.Add('Source', 300)
[void]$startList.Columns.Add('Command', 250)
$tabStart.Controls.Add($startList)
$script:StartItems = @()

function Invoke-StartupScan {
    Set-Status (T 'working')
    $startList.Items.Clear()
    $script:StartItems = @()
    foreach ($rp in @(@{ key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; hive = 'HKCU' }, @{ key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; hive = 'HKLM' })) {
        try {
            $props = Get-ItemProperty -Path $rp.key -ErrorAction SilentlyContinue
            if ($props) {
                $props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
                    $script:StartItems += @{ name = $_.Name; cmd = $_.Value; key = $rp.key; disabledKey = "$($rp.key)BoostDisabled" }
                    $it = New-Object Windows.Forms.ListViewItem($_.Name)
                    $it.Tag = $script:StartItems[$script:StartItems.Count - 1]
                    $it.SubItems.Add("[$($rp.hive)]") | Out-Null
                    $it.SubItems.Add([string]$_.Value) | Out-Null
                    try {
                        $exe = Get-ExeFromCmd $_.Value
                        if ($exe) {
                            $sIdx = Add-IconToImageList $exe
                            if ($sIdx -gt 0) { $it.ImageIndex = $sIdx } else { $it.ImageIndex = Get-LetterIndex ([string]$_.Name) }
                        } else { $it.ImageIndex = Get-LetterIndex ([string]$_.Name) }
                    } catch { $it.ImageIndex = Get-LetterIndex ([string]$_.Name) }
                    [void]$startList.Items.Add($it)
                }
            }
        } catch { }
    }
    Get-ChildItem (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup') -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object {
        $script:StartItems += @{ name = $_.BaseName; cmd = $_.FullName; key = 'FOLDER'; disabledKey = (Join-Path $_.DirectoryName 'BoostDisabled') }
        $it = New-Object Windows.Forms.ListViewItem($_.BaseName)
        $it.Tag = $script:StartItems[$script:StartItems.Count - 1]
        $it.SubItems.Add('[Folder]') | Out-Null
        $it.SubItems.Add($_.FullName) | Out-Null
        try {
            $lIdx = Add-IconToImageList $_.FullName
            if ($lIdx -gt 0) { $it.ImageIndex = $lIdx } else { $it.ImageIndex = Get-LetterIndex ([string]$_.BaseName) }
        } catch { $it.ImageIndex = Get-LetterIndex ([string]$_.BaseName) }
        [void]$startList.Items.Add($it)
    }
    $statusLabel.Text = T 'done'
}
$btnStartScan.Add_Click({ Invoke-StartupScan })
$btnStartOff.Add_Click({
    Set-Status (T 'working')
    foreach ($it in $startList.CheckedItems) {
        $info = $it.Tag
        try {
            if ($info.key -eq 'FOLDER') {
                if (-not (Test-Path $info.disabledKey)) { New-Item -ItemType Directory -Path $info.disabledKey -Force | Out-Null }
                Move-Item $info.cmd -Destination (Join-Path $info.disabledKey (Split-Path $info.cmd -Leaf)) -Force
            } else {
                if (-not (Test-Path $info.disabledKey)) { New-Item -Path $info.disabledKey -Force | Out-Null }
                $v = (Get-ItemProperty -Path $info.key -Name $info.name -ErrorAction Stop).($info.name)
                New-ItemProperty -Path $info.disabledKey -Name $info.name -PropertyType String -Value $v -Force | Out-Null
                Remove-ItemProperty -Path $info.key -Name $info.name -Force
            }
            Write-Log "Startup disabled: $($info.name)"
        } catch { Write-Log "Startup disable failed: $($info.name) / $_" }
    }
    $startList.Items.Clear(); $script:StartItems = @()
    $statusLabel.Text = T 'done'
})

function Invoke-OptAction([string]$action) {
    Set-Status (T 'working')
    try {
        switch ($action) {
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
                        if ($svc.Status -eq 'Running') { try { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue } catch { } }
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
}

$tabOpt = New-Tab (T 'optimize') '🛠️'
$script:OptSnap = New-Object System.Collections.ArrayList
$optButtons = @()
$oy = 14
foreach ($o in @(@('optTelemetry', 'telemetry', $script:C.Accent), @('optServices', 'services', $script:C.Accent), @('optVisual', 'visual', $script:C.Accent2), @('optMenu', 'menu', $script:C.Accent2))) {
    $b = New-Object Windows.Forms.Button
    $b.Text = T $o[0]
    $b.Tag = $o[1]
    $b.Location = New-Object Drawing.Point(12, $oy)
    $b.Size = New-Object Drawing.Size(420, 44)
    Style-Button $b $o[2] 10
    $tabOpt.Controls.Add($b)
    $optButtons += $b
    $oy += 52
}
$btnUndo = New-Object Windows.Forms.Button
$btnUndo.Text = T 'optUndo'
$btnUndo.Location = New-Object Drawing.Point(12, ($oy + 10))
$btnUndo.Size = New-Object Drawing.Size(420, 46)
Style-Button $btnUndo $script:C.Danger 10
$tabOpt.Controls.Add($btnUndo)
$optButtons | ForEach-Object {
    $_.Add_Click({ Invoke-OptAction $this.Tag })
}
$btnUndo.Add_Click({
    Set-Status (T 'working')
    $any = $false
    foreach ($m in @('optimize','gamemode','dns','gear')) { if (Undo-LatestModuleSnapshot $m) { $any = $true; break } }
    if ($any) { $statusLabel.Text = (T 'undone') -f 'OK' } else { $statusLabel.Text = T 'noUndo' }
})

$tabApps = New-Tab (T 'apps') '📦'
$btnAppScan = New-Object Windows.Forms.Button
$btnAppScan.Text = T 'appsScan'
$btnAppScan.Location = New-Object Drawing.Point(12, 10)
$btnAppScan.Size = New-Object Drawing.Size(210, 38)
Style-Button $btnAppScan $script:C.Accent 8
$btnAppUn = New-Object Windows.Forms.Button
$btnAppUn.Text = T 'appsUninstall'
$btnAppUn.Location = New-Object Drawing.Point(234, 10)
$btnAppUn.Size = New-Object Drawing.Size(210, 38)
Style-Button $btnAppUn $script:C.Danger 8
$btnStoreScan = New-Object Windows.Forms.Button
$btnStoreScan.Text = T 'storeScan'
$btnStoreScan.Location = New-Object Drawing.Point(456, 10)
$btnStoreScan.Size = New-Object Drawing.Size(180, 38)
Style-Button $btnStoreScan $script:C.Accent2 8
$btnStoreRm = New-Object Windows.Forms.Button
$btnStoreRm.Text = T 'storeRemove'
$btnStoreRm.Location = New-Object Drawing.Point(648, 10)
$btnStoreRm.Size = New-Object Drawing.Size(180, 38)
Style-Button $btnStoreRm $script:C.Danger 8
$btnWinget = New-Object Windows.Forms.Button
$btnWinget.Text = T 'wingetUp'
$btnWinget.Location = New-Object Drawing.Point(840, 10)
$btnWinget.Size = New-Object Drawing.Size(188, 38)
Style-Button $btnWinget $script:C.Card2 8
$tabApps.Controls.AddRange(@($btnAppScan, $btnAppUn, $btnStoreScan, $btnStoreRm, $btnWinget))
$appList = New-Object Windows.Forms.ListView
$appList.Location = New-Object Drawing.Point(12, 58)
$appList.Size = New-Object Drawing.Size(1016, 480)
$appList.View = 'Details'
$appList.CheckBoxes = $true
$appList.FullRowSelect = $true
$appList.BorderStyle = 'None'
$appList.BackColor = $script:C.Card
$appList.ForeColor = $script:C.Text
$appList.SmallImageList = $script:AppIcons
[void]$appList.Columns.Add('App', 440)
[void]$appList.Columns.Add('Publisher', 260)
[void]$appList.Columns.Add('Type', 200)
$tabApps.Controls.Add($appList)
$script:AppItems = @()

function Invoke-AppsScan {
    Set-Status (T 'working')
    $appList.Items.Clear(); $script:AppItems = @()
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')
    Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } | Sort-Object DisplayName -Unique | ForEach-Object {
        $script:AppItems += @{ name = $_.DisplayName; quiet = $_.QuietUninstallString; normal = $_.UninstallString }
        $it = New-Object Windows.Forms.ListViewItem($_.DisplayName)
        $it.Tag = $script:AppItems[$script:AppItems.Count - 1]
        $it.SubItems.Add([string]$_.Publisher) | Out-Null
        $it.SubItems.Add('PC') | Out-Null
        try {
            $ico = Get-IconFromFile $_.DisplayIcon
            if ($ico) {
                $bmp = $ico.ToBitmap()
                $small = New-Object Drawing.Bitmap($bmp, 20, 20)
                $script:AppIcons.Images.Add($small)
                $it.ImageIndex = $script:AppIcons.Images.Count - 1
                $small.Dispose(); $bmp.Dispose(); $ico.Dispose()
            } else { $it.ImageIndex = Get-AppImage ([string]$_.DisplayName) }
        } catch { try { $it.ImageIndex = Get-LetterIndex ([string]$_.DisplayName) } catch { $it.ImageIndex = 0 } }
        [void]$appList.Items.Add($it)
    }
    $statusLabel.Text = T 'done'
}
$btnAppScan.Add_Click({ Invoke-AppsScan })
function Test-SafeUninstall([string]$cmd) {
    if ([string]::IsNullOrWhiteSpace($cmd)) { return $false }
    $low = $cmd.ToLower()
    foreach ($b in @('powershell','pwsh','cmd.exe','mshta','rundll32','regsvr32','certutil','bitsadmin','curl','wget','invoke-','http://','https://','-enc')) {
        if ($low -match [regex]::Escape($b)) { return $false }
    }
    $s = $cmd.Trim()
    $exe = $null
    if ($s.StartsWith('"')) {
        $end = $s.IndexOf('"', 1)
        if ($end -gt 1) { $exe = $s.Substring(1, $end - 1) }
    } else {
        $sp = $s.IndexOf(' ')
        if ($sp -gt 0) { $exe = $s.Substring(0, $sp) } else { $exe = $s }
    }
    if (-not $exe) { return $false }
    $exe = [Environment]::ExpandEnvironmentVariables($exe)
    if ($exe -notmatch '^[A-Za-z]:\\') { return $false }
    return (Test-Path $exe)
}
$btnAppUn.Add_Click({
    if ($appList.CheckedItems.Count -eq 0) { return }
    $safe = @()
    foreach ($it in $appList.CheckedItems) {
        $info = $it.Tag
        $cmd = $info.quiet
        if (-not $cmd) { $cmd = $info.normal }
        if (Test-SafeUninstall $cmd) { $safe += $it }
    }
    if ($safe.Count -eq 0) {
        $statusLabel.Text = (T 'err') -f 'no safe uninstall command found'
        return
    }
    $names = (@($safe | ForEach-Object { [string]$_.Tag.name }) | Select-Object -First 8) -join "`n"
    if ($safe.Count -gt 8) { $names += "`n..." }
    if ([Windows.Forms.MessageBox]::Show(((T 'uninstallAsk') -f $safe.Count, $names), (T 'confirmTitle'), 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status (T 'working')
    foreach ($it in $safe) {
        $info = $it.Tag
        try {
            if ($info.quiet -and (Test-SafeUninstall $info.quiet)) { Start-Process cmd -ArgumentList "/c $($info.quiet)" -Wait -WindowStyle Hidden }
            elseif ($info.normal -and (Test-SafeUninstall $info.normal)) { Start-Process cmd -ArgumentList "/c $($info.normal)" -WindowStyle Hidden }
            Write-Log "Uninstalled: $($info.name)"
        } catch { Write-Log "Uninstall failed: $($info.name) / $_" }
    }
    $statusLabel.Text = T 'done'
})
$btnStoreScan.Add_Click({
    Set-Status (T 'working')
    $appList.Items.Clear(); $script:AppItems = @()
    Get-AppxPackage | Where-Object { -not $_.IsFramework -and $_.Name -notmatch 'Microsoft\.NET|VCLibs|Microsoft\.UI|WindowsAudio|WindowsPhone|CanvasContainer|SegoeUI' } | Sort-Object Name | ForEach-Object {
        $script:AppItems += @{ name = $_.Name; pkg = $_.PackageFullName }
        $it = New-Object Windows.Forms.ListViewItem($_.Name)
        $it.Tag = $script:AppItems[$script:AppItems.Count - 1]
        $it.SubItems.Add('Microsoft Store') | Out-Null
        $it.SubItems.Add('Store') | Out-Null
        try { $it.ImageIndex = Get-AppImage ([string]$_.Name) } catch { try { $it.ImageIndex = Get-LetterIndex ([string]$_.Name) } catch { $it.ImageIndex = 0 } }
        [void]$appList.Items.Add($it)
    }
    $statusLabel.Text = T 'done'
})
$btnStoreRm.Add_Click({
    Set-Status (T 'working')
    foreach ($it in $appList.CheckedItems) {
        $info = $it.Tag
        try { Remove-AppxPackage -Package $info.pkg -ErrorAction Stop; Write-Log "Store removed: $($info.name)" }
        catch { Write-Log "Store remove failed: $($info.name) / $_" }
    }
    $statusLabel.Text = T 'done'
})
$btnWinget.Add_Click({
    Set-Status (T 'working')
    try { Start-Process cmd -ArgumentList '/c winget upgrade --all --silent' -WindowStyle Hidden; $statusLabel.Text = T 'done' }
    catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message }
})

$tabGear = New-Tab (T 'gear') '🎧'
$lblMouse = New-Label (T 'mouseSpeed') 12 18 10 $true
$tabGear.Controls.Add($lblMouse)
$mouseSlider = New-Object Windows.Forms.TrackBar
$mouseSlider.Location = New-Object Drawing.Point(160, 5)
$mouseSlider.Width = 320
$mouseSlider.Minimum = 1; $mouseSlider.Maximum = 20; $mouseSlider.TickFrequency = 1
try { $mouseSlider.Value = [int](Get-ItemProperty 'HKCU:\Control Panel\Mouse').MouseSensitivity } catch { $mouseSlider.Value = 10 }
$tabGear.Controls.Add($mouseSlider)
$cbAccel = New-Object Windows.Forms.CheckBox
$cbAccel.Text = T 'mouseAccel'
$cbAccel.Location = New-Object Drawing.Point(12, 55)
$cbAccel.AutoSize = $true
$cbAccel.ForeColor = $script:C.Text
try { $m = Get-ItemProperty 'HKCU:\Control Panel\Mouse'; $cbAccel.Checked = ($m.MouseSpeed -eq '0') } catch { }
$tabGear.Controls.Add($cbAccel)
$lblKbRate = New-Label (T 'kbRate') 12 100 10 $true
$tabGear.Controls.Add($lblKbRate)
$kbRateSlider = New-Object Windows.Forms.TrackBar
$kbRateSlider.Location = New-Object Drawing.Point(160, 90)
$kbRateSlider.Width = 320
$kbRateSlider.Minimum = 0; $kbRateSlider.Maximum = 31; $kbRateSlider.TickFrequency = 1
try { $kbRateSlider.Value = [int](Get-ItemProperty 'HKCU:\Control Panel\Keyboard').KeyboardSpeed } catch { $kbRateSlider.Value = 31 }
$tabGear.Controls.Add($kbRateSlider)
$lblKbDelay = New-Label (T 'kbDelay') 12 148 10 $true
$tabGear.Controls.Add($lblKbDelay)
$kbDelaySlider = New-Object Windows.Forms.TrackBar
$kbDelaySlider.Location = New-Object Drawing.Point(160, 138)
$kbDelaySlider.Width = 320
$kbDelaySlider.Minimum = 0; $kbDelaySlider.Maximum = 3; $kbDelaySlider.TickFrequency = 1
try { $kbDelaySlider.Value = [int](Get-ItemProperty 'HKCU:\Control Panel\Keyboard').KeyboardDelay } catch { $kbDelaySlider.Value = 0 }
$tabGear.Controls.Add($kbDelaySlider)
$btnGearApply = New-Object Windows.Forms.Button
$btnGearApply.Text = T 'apply'
$btnGearApply.Location = New-Object Drawing.Point(12, 195)
$btnGearApply.Size = New-Object Drawing.Size(200, 40)
Style-Button $btnGearApply $script:C.Accent 8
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

$script:KeyUrls = @{
    'Groq' = 'https://console.groq.com/keys'
    'Gemini' = 'https://aistudio.google.com/apikey'
    'OpenRouter' = 'https://openrouter.ai/keys'
    'Mistral' = 'https://console.mistral.ai/api-keys'
    'Cerebras' = 'https://cloud.cerebras.ai'
    'OpenAI' = 'https://platform.openai.com/api-keys'
    'Claude' = 'https://console.anthropic.com/settings/keys'
    'Ollama' = 'https://ollama.com'
}

$tabAi = New-Tab (T 'assistant') '🤖'
$aiCard = New-Card 12 10 1016 70
$lblProv = New-Label (T 'aiProvider') 16 12 9.5 $true
$lblProv.ForeColor = $script:C.Muted
$aiCard.Controls.Add($lblProv)
$provCombo = New-Object Windows.Forms.ComboBox
$provCombo.Location = New-Object Drawing.Point(16, 36)
$provCombo.Width = 150
$provCombo.DropDownStyle = 'DropDownList'
$provCombo.FlatStyle = 'Flat'
foreach ($p in $script:Providers) { [void]$provCombo.Items.Add($p) }
if ($script:Providers -contains $script:Provider) { $provCombo.SelectedItem = $script:Provider } else { $provCombo.SelectedItem = 'Groq' }
$aiCard.Controls.Add($provCombo)
$lblModel = New-Label (T 'aiModel') 186 12 9.5 $true
$lblModel.ForeColor = $script:C.Muted
$aiCard.Controls.Add($lblModel)
$modelBox = New-Object Windows.Forms.TextBox
$modelBox.Location = New-Object Drawing.Point(186, 34)
$modelBox.Width = 240
$modelBox.BorderStyle = 'FixedSingle'
$modelBox.Text = $script:Model
$aiCard.Controls.Add($modelBox)
$lblKey = New-Label (T 'aiKey') 446 12 9.5 $true
$lblKey.ForeColor = $script:C.Muted
$aiCard.Controls.Add($lblKey)
$keyBox = New-Object Windows.Forms.TextBox
$keyBox.Location = New-Object Drawing.Point(446, 34)
$keyBox.Width = 250
$keyBox.UseSystemPasswordChar = $true
$keyBox.BorderStyle = 'FixedSingle'
$aiCard.Controls.Add($keyBox)
$btnGetKey = New-Object Windows.Forms.Button
$btnGetKey.Text = T 'aiGetKey'
$btnGetKey.Location = New-Object Drawing.Point(708, 32)
$btnGetKey.Size = New-Object Drawing.Size(120, 30)
Style-Button $btnGetKey $script:C.Card2 6
$btnGetKey.Font = New-Object Drawing.Font('Segoe UI', 8.5, [Drawing.FontStyle]::Bold)
$aiCard.Controls.Add($btnGetKey)
$btnSaveKey = New-Object Windows.Forms.Button
$btnSaveKey.Text = T 'aiSave'
$btnSaveKey.Location = New-Object Drawing.Point(838, 32)
$btnSaveKey.Size = New-Object Drawing.Size(160, 30)
Style-Button $btnSaveKey $script:C.Accent2 6
$btnSaveKey.Font = New-Object Drawing.Font('Segoe UI', 8.5, [Drawing.FontStyle]::Bold)
$aiCard.Controls.Add($btnSaveKey)
$tabAi.Controls.Add($aiCard)
$chatBox = New-Object Windows.Forms.RichTextBox
$chatBox.Location = New-Object Drawing.Point(12, 90)
$chatBox.Size = New-Object Drawing.Size(1016, 430)
$chatBox.ReadOnly = $true
$chatBox.BackColor = $script:C.Card
$chatBox.ForeColor = $script:C.Text
$chatBox.BorderStyle = 'None'
$chatBox.Font = New-Object Drawing.Font('Consolas', 10)
$tabAi.Controls.Add($chatBox)
$inputBox = New-Object Windows.Forms.TextBox
$inputBox.Location = New-Object Drawing.Point(12, 530)
$inputBox.Width = 880
$inputBox.BorderStyle = 'FixedSingle'
$tabAi.Controls.Add($inputBox)
$btnSend = New-Object Windows.Forms.Button
$btnSend.Text = T 'aiSend'
$btnSend.Location = New-Object Drawing.Point(904, 527)
$btnSend.Size = New-Object Drawing.Size(124, 32)
Style-Button $btnSend $script:C.Accent 8
$tabAi.Controls.Add($btnSend)

$provCombo.Add_SelectedIndexChanged({
    if (-not $script:UiReady) { return }
    $p = $provCombo.SelectedItem
    $script:Provider = $p
    $keyBox.Text = Get-AiKey $p
    $modelBox.Text = [string]$script:DefaultModels[$p]
    $keyBox.Enabled = ($p -ne 'Ollama')
    Save-Config
})
$btnGetKey.Add_Click({
    $u = $script:KeyUrls[$provCombo.SelectedItem]
    if ($u) { try { Start-Process $u } catch { $statusLabel.Text = (T 'err') -f $_.Exception.Message } }
})
$btnSaveKey.Add_Click({
    if (Save-AiKey $provCombo.SelectedItem $keyBox.Text.Trim()) { $statusLabel.Text = T 'aiSaved' }
})
$btnSend.Add_Click({
    $prompt = $inputBox.Text.Trim()
    if (-not $prompt) { return }
    $chatBox.SelectionColor = $script:C.Accent2
    $chatBox.AppendText("You: $prompt`n")
    $inputBox.Clear()
    $provider = $provCombo.SelectedItem
    if (-not $provider) { return }
    if ([string]::IsNullOrWhiteSpace($modelBox.Text)) { $modelBox.Text = [string]$script:DefaultModels[$provider] }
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
        $chatBox.SelectionColor = $script:C.Text
        $chatBox.AppendText("Bot: $answer`n`n")
        $statusLabel.Text = T 'ready'
    } catch {
        $code = 0
        try { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } } catch { }
        $msg = [string]$_.Exception.Message
        if ($msg.Length -gt 140) { $msg = $msg.Substring(0, 140) + '...' }
        $chatBox.SelectionColor = $script:C.Danger
        if ($code -gt 0) { $chatBox.AppendText(("Bot: [{0} {1}] {2}`n" -f $provider, $code, $msg)) }
        else { $chatBox.AppendText(("Bot: [{0}] {1}`n" -f $provider, $msg)) }
        $chatBox.SelectionColor = [Drawing.Color]::DarkOrange
        $chatBox.AppendText("Bot: $(Get-OfflineAnswer $prompt)`n`n")
        $statusLabel.Text = (T 'aiErr') -f $msg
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
    try {
        Update-PcInfo
        $keyBox.Text = Get-AiKey $provCombo.SelectedItem
        if ([string]::IsNullOrWhiteSpace($modelBox.Text)) { $modelBox.Text = [string]$script:DefaultModels[$provCombo.SelectedItem] }
        if ($provCombo.SelectedItem -eq 'Ollama') { $keyBox.Enabled = $false }
        $gameStatus.Text = Get-ProtectionNote
        try { Invoke-StartupScan } catch { Write-Log ("Shown: startup scan error: " + $_.Exception.Message) }
        try { Invoke-AppsScan } catch { Write-Log ("Shown: apps scan error: " + $_.Exception.Message) }
        Write-Log ("SHOWN: boost checks = " + $script:AppChecks.Count + ", startup items = " + $startList.Items.Count + ", app items = " + $appList.Items.Count)
        $form.Activate()
    } catch { Write-Log ("Shown error: " + $_.Exception.Message) }
    $script:UiReady = $true
})

Write-Log "BOOT: form built OK, showing window"
[Windows.Forms.Application]::Run($form)
Write-Log 'Panel closed'
} catch {
    $errMsg = "Boost Panel fatal error:`n" + $_.Exception.Message + "`n`n" + $_.InvocationInfo.PositionMessage
    try { Write-Log ("FATAL: " + $errMsg) } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.MessageBox]::Show($errMsg, 'Boost Panel Error', 'OK', 'Error') | Out-Null
    } catch { }
    exit 1
}
