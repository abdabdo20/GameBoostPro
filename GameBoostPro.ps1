param(
    [switch]$NoElevate,
    [ValidateSet('ar','en')][string]$Lang = 'ar',
    [string]$StartCat = 'ai',
    [ValidateSet('blue','purple','crimson','emerald','gold')][string]$Theme = 'purple',
    [switch]$SmokeTest,
    [switch]$AutoScan,
    [string]$ScreenshotPath = ''
)

$ErrorActionPreference = 'Stop'
$script:ScriptPath = $MyInvocation.MyCommand.Path
$script:ScriptDir  = Split-Path -Parent $script:ScriptPath

# Self-elevate to Administrator unless -NoElevate or -SmokeTest
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdmin) -and -not $NoElevate -and -not $SmokeTest) {
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$script:ScriptPath`" -Lang $Lang"
        exit
    } catch {
        # Continue in limited mode if UAC declined
    }
}

Write-Host 'GameBoost Pro v3.5 — AI & Driver Diagnostics | Developer: abdol is starting...' -ForegroundColor Cyan

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

$tweaksFile = Join-Path $script:ScriptDir 'Tweaks.ps1'
if (-not (Test-Path $tweaksFile)) {
    throw "Missing required file: $tweaksFile"
}
. $tweaksFile

$aiFile = Join-Path $script:ScriptDir 'AIEngine.ps1'
if (-not (Test-Path $aiFile)) {
    throw "Missing required file: $aiFile"
}
. $aiFile

# ==============================================================================
# Application State
# ==============================================================================
$script:CurrentLang = $Lang
$script:CurrentCat  = $StartCat
$script:CurrentMode = 'apply' # 'apply' | 'undo'
$script:SelectedIds = [System.Collections.Generic.HashSet[string]]::new()
$script:LogLines    = [System.Collections.Generic.List[string]]::new()
$script:IsRunning   = $false
$script:HwInfo      = Get-SystemHardwareInfo
$script:NavButtons  = @{}
$script:CardChecks  = @{}
$script:CardBorders = @{}
$script:LastDiag    = $null
$script:AIChatItems = [System.Collections.Generic.List[object]]::new()
$script:LastAIFixes = @()
$script:AIConfig    = Load-AIConfig

function Add-AppLog([string]$Message, [string]$Level = 'INFO') {
    $ts = Get-Date -Format 'HH:mm:ss'
    $line = "[$ts] [$Level] $Message"
    $script:LogLines.Add($line) | Out-Null
    try {
        Add-Content -Path $script:LogPath -Value "$(Get-Date -Format 'yyyy-MM-dd') $line" -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
}

$script:IsAdmin = Test-IsAdmin
Add-AppLog "Started $($script:AppBrand.Name) v$($script:AppBrand.Version) | Admin: $($script:IsAdmin) | RAM: $($script:HwInfo.RamGB) GB | Disk: $($script:HwInfo.DiskType)"

# ==============================================================================
# Localized UI Text Helper
# ==============================================================================
$script:UiText = @{
    ar = @{
        LangToggle      = 'English'
        MemoryLabel     = 'الذاكرة'
        FreeRamBtn      = 'تفريغ الرام الآن'
        SelectRec       = 'تحديد الموصى به'
        Clear           = 'مسح'
        ClearAll        = 'مسح كل الاختيارات'
        Apply           = 'تطبيق'
        Undo            = 'تراجع'
        RestoreFirst    = 'نقطة استعادة أولاً'
        Ready           = 'جاهز'
        Running         = 'جارٍ التنفيذ...'
        Done            = 'اكتمل'
        LogBtn          = 'السجل'
        RunSelectedFmt  = 'تشغيل المحدد ({0})'
        BadgeSafe       = 'آمن'
        BadgeWarn       = 'تحذير'
        DetectedFmt     = 'تم اكتشاف: {0} جيجا رام، نوع قرص النظام: {1}. الموصى به: "{2}". اختر إعداداً جاهزاً حتى يحدد تعديلاته. تكدر تغيّر أي شي بكل قسم.'
        RecSafeBal      = 'آمن ومتوازن" أو "ألعاب كامل'
        RecLowEnd       = 'جهاز ضعيف" أو "آمن ومتوازن'
        AdminWarn       = 'تنبيه: الأداة تعمل بدون صلاحيات المسؤول — بعض التعديلات تحتاج تشغيل كمسؤول.'
        LogTitle        = 'سجل العمليات'
        Copy            = 'نسخ'
        Close           = 'إغلاق'
        CreatingRP      = 'جارٍ إنشاء نقطة استعادة...'
        NothingSelected = 'لم يتم تحديد أي عنصر.'
        PresetApplied   = 'تم تحديد الإعداد الجاهز:'
        FreeRamDone     = 'تم تفريغ الرام!'
    }
    en = @{
        LangToggle      = 'العربية'
        MemoryLabel     = 'Memory'
        FreeRamBtn      = 'Free RAM Now'
        SelectRec       = 'Select Recommended'
        Clear           = 'Clear'
        ClearAll        = 'Clear All Selections'
        Apply           = 'Apply'
        Undo            = 'Undo'
        RestoreFirst    = 'Restore Point First'
        Ready           = 'Ready'
        Running         = 'Running...'
        Done            = 'Done'
        LogBtn          = 'Log'
        RunSelectedFmt  = 'Run Selected ({0})'
        BadgeSafe       = 'Safe'
        BadgeWarn       = 'Warning'
        DetectedFmt     = 'Detected: {0} GB RAM, OS drive: {1}. Recommended: "{2}". Pick a preset to pre-select tweaks. You can customize anything per tab.'
        RecSafeBal      = 'Safe & Balanced" or "Full Gaming'
        RecLowEnd       = 'Low-End PC" or "Safe & Balanced'
        AdminWarn       = 'Warning: Running without Administrator privileges — some tweaks require elevation.'
        LogTitle        = 'Activity Log'
        Copy            = 'Copy'
        Close           = 'Close'
        CreatingRP      = 'Creating restore point...'
        NothingSelected = 'No items selected.'
        PresetApplied   = 'Preset selected:'
        FreeRamDone     = 'RAM trimmed!'
    }
}

$script:UiText.ar.SearchHint   = 'بحث سريع...'
$script:UiText.en.SearchHint   = 'Search tweaks...'
$script:UiText.ar.CreatorBadge = 'المطور: abdol'
$script:UiText.en.CreatorBadge = 'Developer: abdol'
$script:UiText.ar.LogTitle     = 'سجل العمليات — GameBoost Pro (المطور: abdol)'
$script:UiText.en.LogTitle     = 'Activity Log — GameBoost Pro (Dev: abdol)'
$script:UiText.ar.AiScanBtn    = 'فحص شامل بالذكاء الاصطناعي'
$script:UiText.en.AiScanBtn    = 'AI Full System Scan'
$script:UiText.ar.AiFixAllBtn  = 'إصلاح الكل بضغطة واحدة'
$script:UiText.en.AiFixAllBtn  = 'One-Click AI Fix'
$script:UiText.ar.AiScoreLbl   = 'تقييم الأداء والشبكة'
$script:UiText.en.AiScoreLbl   = 'PC & Network Health'
$script:UiText.ar.AiChatTitle  = 'محادثة المساعد الذكي (AI Assistant)'
$script:UiText.en.AiChatTitle  = 'AI Assistant Chat'
$script:UiText.ar.AiSendBtn    = 'إرسال'
$script:UiText.en.AiSendBtn    = 'Send'
$script:UiText.ar.AiInputHint  = 'اكتب مشكلتك هنا (مثال: البنج عالي أو الواي فاي بيفصل)...'
$script:UiText.en.AiInputHint  = 'Describe your issue (e.g. high ping or Wi-Fi drops)...'
$script:UiText.ar.AiApplyFix   = 'تطبيق الحل المقترح ({0})'
$script:UiText.en.AiApplyFix   = 'Apply Suggested Fixes ({0})'
$script:UiText.ar.AiKeyHint    = 'مفتاح Gemini API (اختياري للذكاء السحابي — يعمل محلياً بدونه):'
$script:UiText.en.AiKeyHint    = 'Gemini API Key (optional — works 100% offline without it):'
$script:UiText.ar.AiSaveKey    = 'حفظ'
$script:UiText.en.AiSaveKey    = 'Save'
$script:SoundEnabled           = $true
$script:SearchQuery            = ''

# Native helper to trigger Windows Arabic Voice Typing (Win+H)
if (-not ([System.Management.Automation.PSTypeName]'GameBoost.VoiceNative').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace GameBoost {
    public static class VoiceNative {
        [DllImport("user32.dll")]
        public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
        public static void TriggerWinH() {
            const byte VK_LWIN = 0x5B;
            const byte VK_H = 0x48;
            const uint KEYEVENTF_KEYUP = 0x0002;
            keybd_event(VK_LWIN, 0, 0, UIntPtr.Zero);
            keybd_event(VK_H, 0, 0, UIntPtr.Zero);
            keybd_event(VK_H, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
            keybd_event(VK_LWIN, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        }
    }
}
"@ -ErrorAction SilentlyContinue
}

function Play-DoneChime {
    if (-not $script:SoundEnabled) { return }
    try {
        $sampleRate = 22050
        $notes = @(
            @{ Freq = 587.33; Ms = 90 },   # D5
            @{ Freq = 783.99; Ms = 100 },  # G5
            @{ Freq = 1046.50; Ms = 190 }  # C6
        )
        $pcm = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($pcm)
        foreach ($n in $notes) {
            $samples = [int]($sampleRate * $n.Ms / 1000.0)
            for ($i = 0; $i -lt $samples; $i++) {
                $env = 1.0
                if ($i -lt 250) { $env = $i / 250.0 }
                elseif ($i -gt ($samples - 600)) { $env = [math]::Max(0, ($samples - $i) / 600.0) }
                $val = [math]::Sin(2 * [math]::PI * $n.Freq * $i / $sampleRate) * 0.28 * $env
                $s = [int16]([math]::Max(-32767, [math]::Min(32767, $val * 32767)))
                $bw.Write($s)
            }
        }
        $bw.Flush()
        $audioData = $pcm.ToArray()
        $wav = New-Object System.IO.MemoryStream
        $wbw = New-Object System.IO.BinaryWriter($wav)
        $wbw.Write([System.Text.Encoding]::ASCII.GetBytes('RIFF'))
        $wbw.Write([int](36 + $audioData.Length))
        $wbw.Write([System.Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
        $wbw.Write([int]16)
        $wbw.Write([int16]1)
        $wbw.Write([int16]1)
        $wbw.Write([int]$sampleRate)
        $wbw.Write([int]($sampleRate * 2))
        $wbw.Write([int16]2)
        $wbw.Write([int16]16)
        $wbw.Write([System.Text.Encoding]::ASCII.GetBytes('data'))
        $wbw.Write([int]$audioData.Length)
        $wbw.Write($audioData)
        $wbw.Flush()
        $wav.Position = 0
        $player = New-Object System.Media.SoundPlayer($wav)
        $player.Play()
    } catch {
        try { [System.Media.SystemSounds]::Asterisk.Play() } catch {}
    }
}

function Invoke-ArabicVoiceInput {
    $isAr = ($script:CurrentLang -eq 'ar')
    if ($script:ActiveAIInputBox) {
        $script:ActiveAIInputBox.Focus() | Out-Null
    }
    try {
        [GameBoost.VoiceNative]::TriggerWinH()
        $c.StatusText.Text = if ($isAr) { '🎤 تكلّم الآن بالعربية... (تم فتح الإملاء الصوتي Win+H)' } else { '🎤 Speak now... (Voice Typing Win+H opened)' }
        Add-AppLog 'Opened Windows Voice Typing (Win+H) for Arabic voice input.' 'INFO'
    } catch {
        $c.StatusText.Text = if ($isAr) { 'اضغط Win + H في الكيبورد للتحدث بالعربية' } else { 'Press Win + H on keyboard to use Voice Typing' }
    }
}

function T([string]$Key) {
    return $script:UiText[$script:CurrentLang][$Key]
}

# ==============================================================================
# WPF Main Window XAML (Exact EvaAsu Purple Dark Obsidian Theme)
# ==============================================================================
$script:CurrentTheme = $Theme
function Convert-ThemeText([string]$Text) {
    if ($script:CurrentTheme -eq 'purple') {
        $map = [ordered]@{
            '#040812'='#080410'; '#050A16'='#0B0616'; '#050B18'='#090514'; '#060B17'='#0B0616';
            '#070D1B'='#0F091D'; '#070E1E'='#100A20'; '#071126'='#160D2A'; '#081022'='#110B21';
            '#081122'='#130C24'; '#081226'='#170E2B'; '#0B1426'='#150D29'; '#0C1528'='#170E2B';
            '#0D182E'='#1A1030'; '#0D1930'='#1C1134'; '#0D1A32'='#1E1238'; '#0E2244'='#28164A';
            '#0F254A'='#2D1854'; '#102448'='#28164A'; '#11203B'='#21133E'; '#12213D'='#231442';
            '#122952'='#321B5E'; '#122B54'='#341C61'; '#152749'='#2A164F'; '#162745'='#271547';
            '#162848'='#28164A'; '#163366'='#3B1F70'; '#192E52'='#2F1B57'; '#1A3054'='#321C5C';
            '#1B3156'='#341E61'; '#1C3258'='#331D5E'; '#1C335A'='#371F66'; '#1D355E'='#3A216B';
            '#1E3660'='#3D2270'; '#1E40AF'='#6D28D9'; '#1D4ED8'='#5B21B6'; '#223E6E'='#482682';
            '#234780'='#5B2DA6'; '#244173'='#512A8E'; '#254780'='#5C2DA8'; '#2563EB'='#7C3AED';
            '#2E5699'='#7039C7'; '#3B5C8E'='#7355A3'; '#0EA5E9'='#A855F7'; '#38BDF8'='#C084FC';
            '#5D7CA8'='#957BBF'; '#6E8CB5'='#A28AC9'; '#7DD3FC'='#D8B4FE'; '#89A4C9'='#B19DD1';
            '#8EA8CC'='#B5A2D4'; '#97B0D1'='#BEA9DC'; '#A2B8D6'='#C7B5E3'; '#BAE6FD'='#E9D5FF';
            '#DBEAFE'='#F3E8FF'; '#E0F2FE'='#F3E8FF'; '#E2EEFF'='#F5ECFF'; '#F0F9FF'='#FAF5FF'
        }
    } elseif ($script:CurrentTheme -eq 'emerald') {
        $map = [ordered]@{
            '#040812'='#050B0C'; '#050A16'='#060D0E'; '#050B18'='#050B0C'; '#060B17'='#060D0E';
            '#070D1B'='#091416'; '#070E1E'='#091517'; '#071126'='#071A19'; '#081022'='#091517';
            '#081122'='#091618'; '#081226'='#0C1C1F'; '#0B1426'='#0B171A'; '#0C1528'='#0D1B1E';
            '#0D182E'='#0D1D20'; '#0D1930'='#0C1C1F'; '#0D1A32'='#0C1E20'; '#0E2244'='#0F2A2B';
            '#0F254A'='#0F2F28'; '#102448'='#0F2A2B'; '#11203B'='#0F2225'; '#12213D'='#12262A';
            '#122952'='#103230'; '#122B54'='#113030'; '#152749'='#132E30'; '#162745'='#142A2C';
            '#162848'='#152E30'; '#163366'='#123C38'; '#192E52'='#183336'; '#1A3054'='#163437';
            '#1B3156'='#183639'; '#1C3258'='#1A3538'; '#1C335A'='#193B3D'; '#1D355E'='#193C3B';
            '#1E3660'='#1A3B3D'; '#1E40AF'='#0F766E'; '#1D4ED8'='#047857'; '#223E6E'='#193D3B';
            '#234780'='#1B4B47'; '#244173'='#1E4242'; '#254780'='#1F4D48'; '#2563EB'='#0D9488';
            '#2E5699'='#2D6A64'; '#3B5C8E'='#3B6E6B'; '#0EA5E9'='#14B8A6'; '#38BDF8'='#34D399';
            '#5D7CA8'='#5A8380'; '#6E8CB5'='#6C9491'; '#7DD3FC'='#5EEAD4'; '#89A4C9'='#7FA5A2';
            '#8EA8CC'='#82A6A3'; '#97B0D1'='#8BB2AF'; '#A2B8D6'='#93B8B5'; '#BAE6FD'='#A7F3D0';
            '#DBEAFE'='#CBEAE6'; '#E0F2FE'='#CCFBF1'; '#E2EEFF'='#D1EAE7'; '#F0F9FF'='#ECFDF5'
        }
    } elseif ($script:CurrentTheme -eq 'crimson') {
        $map = [ordered]@{
            '#040812'='#0A0406'; '#050A16'='#0E0608'; '#050B18'='#0C0507'; '#060B17'='#0E0608';
            '#070D1B'='#11070A'; '#070E1E'='#12080B'; '#071126'='#19090E'; '#081022'='#12080B';
            '#081122'='#14090D'; '#081226'='#1B0B10'; '#0B1426'='#180B10'; '#0C1528'='#1A0C11';
            '#0D182E'='#1D0D13'; '#0D1930'='#200F15'; '#0D1A32'='#211016'; '#0E2244'='#2D1119';
            '#0F254A'='#36131D'; '#102448'='#2D1119'; '#11203B'='#241016'; '#12213D'='#261118';
            '#122952'='#3D1522'; '#122B54'='#3E1623'; '#152749'='#33131E'; '#162745'='#2E131C';
            '#162848'='#2F131D'; '#163366'='#4A1928'; '#192E52'='#361621'; '#1A3054'='#381722';
            '#1B3156'='#3B1824'; '#1C3258'='#3A1723'; '#1C335A'='#3E1825'; '#1D355E'='#421A27';
            '#1E3660'='#451B29'; '#1E40AF'='#9F1239'; '#1D4ED8'='#B91C1C'; '#223E6E'='#541F30';
            '#234780'='#6E1E33'; '#244173'='#5E1F31'; '#254780'='#6E2136'; '#2563EB'='#E11D48';
            '#2E5699'='#8F243D'; '#3B5C8E'='#8A4355'; '#0EA5E9'='#F43F5E'; '#38BDF8'='#FB7185';
            '#5D7CA8'='#A86B79'; '#6E8CB5'='#B57A88'; '#7DD3FC'='#FDA4AF'; '#89A4C9'='#C296A0';
            '#8EA8CC'='#C49AA4'; '#97B0D1'='#CCA3AD'; '#A2B8D6'='#D4AEB7'; '#BAE6FD'='#FECDD3';
            '#DBEAFE'='#FFE4E6'; '#E0F2FE'='#FFE4E6'; '#E2EEFF'='#FFE9EC'; '#F0F9FF'='#FFF1F2'
        }
    } elseif ($script:CurrentTheme -eq 'gold') {
        $map = [ordered]@{
            '#040812'='#080603'; '#050A16'='#0B0905'; '#050B18'='#0A0804'; '#060B17'='#0B0905';
            '#070D1B'='#0E0B06'; '#070E1E'='#100C06'; '#071126'='#171108'; '#081022'='#110D07';
            '#081122'='#130E07'; '#081226'='#171209'; '#0B1426'='#161108'; '#0C1528'='#171209';
            '#0D182E'='#1B150A'; '#0D1930'='#1E170B'; '#0D1A32'='#1F180B'; '#0E2244'='#2B1F0A';
            '#0F254A'='#33250B'; '#102448'='#2B1F0A'; '#11203B'='#221A0D'; '#12213D'='#241C0E';
            '#122952'='#38280D'; '#122B54'='#3B2B0E'; '#152749'='#30230D'; '#162745'='#2B200E';
            '#162848'='#2D210F'; '#163366'='#473311'; '#192E52'='#332612'; '#1A3054'='#362812';
            '#1B3156'='#382A13'; '#1C3258'='#362812'; '#1C335A'='#3A2B14'; '#1D355E'='#3E2E15';
            '#1E3660'='#423117'; '#1E40AF'='#92400E'; '#1D4ED8'='#B45309'; '#223E6E'='#543D18';
            '#234780'='#6E4E16'; '#244173'='#5C4319'; '#254780'='#6B4B19'; '#2563EB'='#D97706';
            '#2E5699'='#8F6620'; '#3B5C8E'='#8A7045'; '#0EA5E9'='#F59E0B'; '#38BDF8'='#FBBF24';
            '#5D7CA8'='#A89066'; '#6E8CB5'='#B59E75'; '#7DD3FC'='#FCD34D'; '#89A4C9'='#BFA982';
            '#8EA8CC'='#C4AF8A'; '#97B0D1'='#CCB896'; '#A2B8D6'='#D4C2A3'; '#BAE6FD'='#FDE68A';
            '#DBEAFE'='#FEF3C7'; '#E0F2FE'='#FEF3C7'; '#E2EEFF'='#FFF5D6'; '#F0F9FF'='#FFFBEB'
        }
    } else {
        return $Text
    }
    $out = $Text
    foreach ($k in $map.Keys) { $out = $out.Replace($k, $map[$k]) }
    return $out
}
[string]$xamlRaw = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="GameBoost Pro — المطور: abdol"
        Width="1110" Height="730"
        MinWidth="960" MinHeight="630"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        ResizeMode="CanResizeWithGrip"
        WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI">

    <Window.Resources>
        <LinearGradientBrush x:Key="WindowCanvasBrush" StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#050A16" Offset="0"/>
            <GradientStop Color="#081226" Offset="0.55"/>
            <GradientStop Color="#050B18" Offset="1"/>
        </LinearGradientBrush>
        <!-- Subtle Purple Scrollbar -->
        <Style TargetType="ScrollBar">
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="#081022" Margin="0,4,0,4">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border CornerRadius="3.5" Background="#1E40AF" Margin="0,1,0,1"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Custom Rounded Checkbox -->
        <Style x:Key="AbdCheckBox" TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Foreground" Value="#E2EEFF"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box"
                                    Width="20" Height="20"
                                    CornerRadius="5"
                                    Background="#070D1B"
                                    BorderBrush="#2E5699"
                                    BorderThickness="1.5"
                                    VerticalAlignment="Center">
                                <Path x:Name="CheckMark"
                                      Data="M 4,10 L 8.2,14 L 15.5,5.5"
                                      Stroke="White"
                                      StrokeThickness="2.2"
                                      StrokeStartLineCap="Round"
                                      StrokeEndLineCap="Round"
                                      StrokeLineJoin="Round"
                                      Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="8,0,0,0"
                                              VerticalAlignment="Center"
                                              RecognizesAccessKey="True"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Box" Property="BorderBrush" Value="#0EA5E9"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Box" Property="Background">
                                    <Setter.Value>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#0EA5E9" Offset="0"/>
                                            <GradientStop Color="#2563EB" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Setter.Value>
                                </Setter>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#7DD3FC"/>
                                <Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Dark Ghost Pill Button -->
        <Style x:Key="GhostButton" TargetType="Button">
            <Setter Property="Foreground" Value="#E0F2FE"/>
            <Setter Property="Background" Value="#11203B"/>
            <Setter Property="BorderBrush" Value="#244173"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Padding" Value="16,7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bg"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="9"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bg" Property="Background" Value="#152749"/>
                                <Setter TargetName="Bg" Property="BorderBrush" Value="#2563EB"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bg" Property="Background" Value="#163366"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bg" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Primary Glowing Purple CTA Button -->
        <Style x:Key="PrimaryPurpleButton" TargetType="Button">
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Padding" Value="24,10"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bg" CornerRadius="12" Padding="{TemplateBinding Padding}" BorderThickness="1" BorderBrush="#7DD3FC">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#0EA5E9" Offset="0"/>
                                    <GradientStop Color="#2563EB" Offset="0.55"/>
                                    <GradientStop Color="#1D4ED8" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <Border.Effect>
                                <DropShadowEffect Color="#2563EB" BlurRadius="16" ShadowDepth="0" Opacity="0.55"/>
                            </Border.Effect>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bg" Property="BorderBrush" Value="#BAE6FD"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bg" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bg" Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Topbar Chrome Icon Button -->
        <Style x:Key="ChromeBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#97B0D1"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bg" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bg" Property="Background" Value="#162745"/>
                                <Setter Property="Foreground" Value="White"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <!-- Outer Rounded Frame with Subtle Shadow -->
    <Border x:Name="RootBorder"
            Margin="10"
            CornerRadius="16"
            BorderBrush="#223E6E"
            BorderThickness="1"
            Background="{StaticResource WindowCanvasBrush}"
            FlowDirection="RightToLeft">
        <Border.Effect>
            <DropShadowEffect Color="#000000" BlurRadius="26" ShadowDepth="4" Opacity="0.65"/>
        </Border.Effect>

        <Grid>
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="236"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- ========================================================== -->
            <!-- SIDEBAR (Right in Arabic RTL, Left in English LTR)         -->
            <!-- ========================================================== -->
            <Border Grid.Column="0"
                    Background="#070D1B"
                    BorderBrush="#162745"
                    BorderThickness="0,0,1,0"
                    CornerRadius="15,0,0,15"
                    x:Name="SidebarBorder">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <!-- Brand Header (Draggable) -->
                    <Border x:Name="BrandDragArea" Grid.Row="0" Background="Transparent" Padding="18,22,18,16" Cursor="Arrow">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <!-- Geometric Cyber-Emerald Hexagon 'V' Logo -->
                            <Grid Grid.Column="0" Width="46" Height="46" Margin="0,0,12,0" FlowDirection="LeftToRight">
                                <Polygon Points="23,1 43,12 43,34 23,45 3,34 3,12"
                                         Stroke="#38BDF8" StrokeThickness="2">
                                    <Polygon.Fill>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                            <GradientStop Color="#38BDF8" Offset="0"/>
                                            <GradientStop Color="#1D4ED8" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Polygon.Fill>
                                    <Polygon.Effect>
                                        <DropShadowEffect Color="#0EA5E9" BlurRadius="16" ShadowDepth="0" Opacity="0.7"/>
                                    </Polygon.Effect>
                                </Polygon>
                                <Polygon Points="23,6 38,14.5 38,31.5 23,40 8,31.5 8,14.5"
                                         Fill="#071126" Stroke="#38BDF8" StrokeThickness="1.2"/>
                                <TextBlock x:Name="LogoLetter" Text="G" FontSize="21" FontWeight="ExtraBold" Foreground="#F0F9FF"
                                           HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-1,0,0"/>
                            </Grid>

                            <StackPanel Grid.Column="1" VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center" FlowDirection="LeftToRight" HorizontalAlignment="Left">
                                    <TextBlock x:Name="BrandTitleText" Text="GameBoost"
                                               FontSize="19" FontWeight="Bold" Foreground="#F0F9FF"/>
                                    <Border CornerRadius="4" Background="#0F254A" BorderBrush="#0EA5E9" BorderThickness="1"
                                            Padding="5,1,5,1" Margin="5,1,0,0" VerticalAlignment="Center">
                                        <TextBlock Text="PRO" FontSize="8.8" FontWeight="Bold" Foreground="#7DD3FC"/>
                                    </Border>
                                </StackPanel>
                                <TextBlock x:Name="BrandSubText" Text="AI Edition • abdol"
                                           FontSize="10.8" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,0"
                                           HorizontalAlignment="Left"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- Navigation Tabs -->
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="10,2,10,8">
                        <StackPanel x:Name="NavPanel"/>
                    </ScrollViewer>

                    <!-- Live RAM Widget Card -->
                    <Border Grid.Row="2"
                            Margin="14,6,14,16"
                            Padding="14,12,14,12"
                            CornerRadius="12"
                            Background="#0D182E"
                            BorderBrush="#1C3258"
                            BorderThickness="1">
                        <StackPanel>
                            <TextBlock x:Name="RamWidgetLabel" Text="الذاكرة"
                                       FontSize="11.5" Foreground="#89A4C9" Margin="0,0,0,2"/>
                            <TextBlock x:Name="RamWidgetValue" Text="0.0 / 0.0 GB"
                                       FontSize="16" FontWeight="SemiBold" Foreground="#F0F9FF"
                                       FlowDirection="LeftToRight" HorizontalAlignment="Left" Margin="0,0,0,8"/>
                            <!-- Thin Progress Track -->
                            <Grid Height="5" Margin="0,0,0,9">
                                <Border CornerRadius="2.5" Background="#192E52"/>
                                <Border x:Name="RamBarFill" CornerRadius="2.5" HorizontalAlignment="Left" Width="40">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                            <GradientStop Color="#2563EB" Offset="0"/>
                                            <GradientStop Color="#7DD3FC" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                </Border>
                            </Grid>
                            <!-- Live Wi-Fi / Network Status Pill -->
                            <Border CornerRadius="7" Background="#081122" BorderBrush="#1A3054" BorderThickness="1"
                                    Padding="8,4,8,4" Margin="0,0,0,9">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center" FlowDirection="LeftToRight" HorizontalAlignment="Center">
                                    <Ellipse x:Name="NetDot" Width="7" Height="7" Fill="#38BDF8" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                    <TextBlock x:Name="NetStatusText" Text="Checking..." FontSize="11" Foreground="#E0F2FE" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Border>
                            <Button x:Name="FreeRamSideBtn" Style="{StaticResource GhostButton}"
                                    Content="تفريغ الرام الآن" FontSize="12" Padding="10,7"/>
                        </StackPanel>
                    </Border>
                </Grid>
            </Border>

            <!-- ========================================================== -->
            <!-- MAIN CONTENT AREA                                          -->
            <!-- ========================================================== -->
            <Grid Grid.Column="1" Background="Transparent">
                <Grid.RowDefinitions>
                    <RowDefinition Height="42"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="74"/>
                </Grid.RowDefinitions>

                <!-- Top Custom Window Bar (Draggable) -->
                <Border x:Name="TopBarDragArea" Grid.Row="0" Background="Transparent" Padding="18,8,18,0">
                    <Grid>
                        <Border HorizontalAlignment="Left" VerticalAlignment="Center" CornerRadius="7"
                                Background="#0D1A32" BorderBrush="#1D355E" BorderThickness="1" Padding="10,3,10,3" Margin="8,0,0,0">
                            <TextBlock x:Name="TopCreatorBadge" Text="المطور: abdol" FontSize="11" FontWeight="SemiBold" Foreground="#7DD3FC"/>
                        </Border>
                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,12,0" FlowDirection="LeftToRight">
                                <Button x:Name="ThemePurpleBtn" Width="16" Height="16" Margin="0,0,5,0" Cursor="Hand" ToolTip="Royal Purple" Background="Transparent" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Ring" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="2">
                                                <Ellipse Fill="#A855F7"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="ThemeBlueBtn" Width="16" Height="16" Margin="0,0,5,0" Cursor="Hand" ToolTip="Cyber Blue" Background="Transparent" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Ring" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="2">
                                                <Ellipse Fill="#38BDF8"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="ThemeCrimsonBtn" Width="16" Height="16" Margin="0,0,5,0" Cursor="Hand" ToolTip="Crimson Gaming" Background="Transparent" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Ring" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="2">
                                                <Ellipse Fill="#F43F5E"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="ThemeEmeraldBtn" Width="16" Height="16" Margin="0,0,5,0" Cursor="Hand" ToolTip="Cyber Emerald" Background="Transparent" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Ring" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="2">
                                                <Ellipse Fill="#10B981"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="ThemeGoldBtn" Width="16" Height="16" Margin="0,0,10,0" Cursor="Hand" ToolTip="Obsidian Gold" Background="Transparent" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Ring" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="2">
                                                <Ellipse Fill="#F59E0B"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="SoundToggleBtn" Style="{StaticResource ChromeBtn}" Content="🔊" FontSize="12" Padding="6,2" ToolTip="Toggle scan chime sound"/>
                            </StackPanel>
                            <Button x:Name="LangToggleBtn" Style="{StaticResource ChromeBtn}" Content="English" FontSize="12" Margin="0,0,12,0"/>
                            <Button x:Name="MinBtn" Style="{StaticResource ChromeBtn}" Content="—" Width="32" Margin="0,0,4,0"/>
                            <Button x:Name="CloseBtn" Style="{StaticResource ChromeBtn}" Content="×" FontSize="16" Width="32"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- Page Header (Title + Subtitle + Search + Select Recommended / Clear) -->
                <Grid Grid.Row="1" Margin="28,4,28,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel Grid.Column="0">
                        <TextBlock x:Name="PageTitleText" Text="الإعدادات الجاهزة"
                                   FontSize="24" FontWeight="Bold" Foreground="#F0F9FF"/>
                        <TextBlock x:Name="PageSubText" Text=""
                                   FontSize="12.2" Foreground="#89A4C9" Margin="0,3,0,0" TextWrapping="Wrap"/>
                    </StackPanel>
                    <StackPanel x:Name="HeaderActionsPanel" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Bottom" Margin="14,0,0,2">
                        <Border CornerRadius="9" Background="#0D182E" BorderBrush="#244173" BorderThickness="1"
                                Padding="8,4,8,4" Margin="0,0,8,0" Width="170" VerticalAlignment="Center">
                            <Grid>
                                <TextBox x:Name="SearchBox" Background="Transparent" BorderThickness="0"
                                         Foreground="#F0F9FF" CaretBrush="#7DD3FC" FontSize="12" VerticalAlignment="Center"/>
                                <TextBlock x:Name="SearchPlaceholder" Text="بحث سريع..." FontSize="11.5"
                                           Foreground="#5D7CA8" VerticalAlignment="Center" IsHitTestVisible="False" Margin="2,0,2,0"/>
                            </Grid>
                        </Border>
                        <Button x:Name="SelectRecBtn" Style="{StaticResource GhostButton}" Content="تحديد الموصى به" Margin="0,0,8,0"/>
                        <Button x:Name="ClearCatBtn" Style="{StaticResource GhostButton}" Content="مسح"/>
                    </StackPanel>
                </Grid>

                <!-- Dynamic Content Area (Scrollable) -->
                <ScrollViewer x:Name="MainScroll" Grid.Row="2"
                              Margin="22,0,22,8"
                              VerticalScrollBarVisibility="Auto"
                              HorizontalScrollBarVisibility="Disabled">
                    <StackPanel x:Name="ContentHost" Margin="6,2,10,12"/>
                </ScrollViewer>

                <!-- Bottom Action Footer Bar -->
                <Border Grid.Row="3"
                        Background="#070D1B"
                        BorderBrush="#162745"
                        BorderThickness="0,1,0,0"
                        CornerRadius="0,0,15,0"
                        Padding="22,0,22,0">
                    <Grid VerticalAlignment="Center">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>

                        <!-- Apply / Undo Segmented Toggle -->
                        <Border Grid.Column="0"
                                CornerRadius="10"
                                Background="#0D182E"
                                BorderBrush="#1C335A"
                                BorderThickness="1"
                                Padding="3"
                                Margin="0,0,16,0">
                            <StackPanel Orientation="Horizontal">
                                <Button x:Name="ModeApplyBtn" Content="تطبيق" Cursor="Hand"
                                        Foreground="White" FontSize="12.5" FontWeight="SemiBold"
                                        Padding="16,6" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Bg" CornerRadius="7" Padding="{TemplateBinding Padding}">
                                                <Border.Background>
                                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                                        <GradientStop Color="#0EA5E9" Offset="0"/>
                                                        <GradientStop Color="#2563EB" Offset="1"/>
                                                    </LinearGradientBrush>
                                                </Border.Background>
                                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button x:Name="ModeUndoBtn" Content="تراجع" Cursor="Hand"
                                        Foreground="#97B0D1" FontSize="12.5" FontWeight="Normal"
                                        Padding="16,6" BorderThickness="0" Background="Transparent">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="Bg" CornerRadius="7" Padding="{TemplateBinding Padding}" Background="{TemplateBinding Background}">
                                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                            </StackPanel>
                        </Border>

                        <!-- Create Restore Point First Checkbox -->
                        <CheckBox x:Name="RestorePointChk" Grid.Column="1"
                                  Style="{StaticResource AbdCheckBox}"
                                  Content="نقطة استعادة أولاً"
                                  IsChecked="True"
                                  FontSize="12.5"
                                  Margin="0,0,22,0"/>

                        <!-- Progress Bar + Status -->
                        <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,18,0">
                            <TextBlock x:Name="StatusText" Text="جاهز" FontSize="11.5" Foreground="#97B0D1" Margin="0,0,0,5"/>
                            <Grid Height="5">
                                <Border CornerRadius="2.5" Background="#162848"/>
                                <Border x:Name="RunProgressFill" CornerRadius="2.5" HorizontalAlignment="Left" Width="0">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                            <GradientStop Color="#2563EB" Offset="0"/>
                                            <GradientStop Color="#7DD3FC" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                </Border>
                            </Grid>
                        </StackPanel>

                        <!-- Log Button -->
                        <Button x:Name="LogBtn" Grid.Column="3"
                                Style="{StaticResource GhostButton}"
                                Content="السجل" Padding="18,9" Margin="0,0,10,0"/>

                        <!-- Run Selected Primary Button -->
                        <Button x:Name="RunBtn" Grid.Column="4"
                                Style="{StaticResource PrimaryPurpleButton}"
                                Content="تشغيل المحدد (0)" MinWidth="156"/>
                    </Grid>
                </Border>
            </Grid>
        </Grid>
    </Border>
</Window>
"@

[xml]$xaml = (Convert-ThemeText $xamlRaw)
$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Grab Controls
$c = @{}
foreach ($n in @(
    'RootBorder','SidebarBorder','BrandDragArea','BrandTitleText','BrandSubText','LogoLetter',
    'TopBarDragArea','TopCreatorBadge','NavPanel','RamWidgetLabel','RamWidgetValue','RamBarFill','NetDot','NetStatusText','FreeRamSideBtn',
    'ThemePurpleBtn','ThemeBlueBtn','ThemeCrimsonBtn','ThemeEmeraldBtn','ThemeGoldBtn','SoundToggleBtn','LangToggleBtn','MinBtn','CloseBtn','PageTitleText','PageSubText','HeaderActionsPanel','SearchBox','SearchPlaceholder',
    'SelectRecBtn','ClearCatBtn','MainScroll','ContentHost','ModeApplyBtn','ModeUndoBtn',
    'RestorePointChk','StatusText','RunProgressFill','LogBtn','RunBtn'
)) {
    $c[$n] = $window.FindName($n)
}

$c.BrandTitleText.Text = 'GameBoost'
$c.BrandSubText.Text   = 'المطور: abdol'
$window.Title          = 'GameBoost Pro — AI Edition | Developer: abdol'

# Brushes
function New-Brush([string]$Hex) {
    $mapped = Convert-ThemeText $Hex; return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($mapped)
}
$brCardBg        = New-Brush '#0C1528'
$brCardBgHover   = New-Brush '#12213D'
$brCardBgSel     = New-Brush '#102448'
$brCardBorder    = New-Brush '#1C3258'
$brCardBorderSel = New-Brush '#2563EB'
$brNavActiveBg   = New-Brush '#122952'
$brNavText       = New-Brush '#A2B8D6'
$brNavTextActive = New-Brush '#FFFFFF'
$brDotIdle       = New-Brush '#3B5C8E'
$brDotActive     = New-Brush '#7DD3FC'
$brSafeBg        = New-Brush '#0F254A'
$brSafeFg        = New-Brush '#7DD3FC'
$brWarnBg        = New-Brush '#332410'
$brWarnFg        = New-Brush '#FBBF24'
$brTitleFg       = New-Brush '#F0F9FF'
$brDescFg        = New-Brush '#8EA8CC'
$brPresetAccent  = New-Brush '#38BDF8'

$brPurpleGrad = New-Object System.Windows.Media.LinearGradientBrush
$brPurpleGrad.StartPoint = New-Object System.Windows.Point(0,0)
$brPurpleGrad.EndPoint   = New-Object System.Windows.Point(1,1)
$brPurpleGrad.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString((Convert-ThemeText '#0EA5E9'))), 0))
$brPurpleGrad.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString((Convert-ThemeText '#2563EB'))), 1))

# ==============================================================================
# UI Helpers (Nav, Mode Toggle, Selection Counter, Card Rendering)
# ==============================================================================
function Update-ModeVisuals {
    $applyBg = $c.ModeApplyBtn.Template.FindName('Bg', $c.ModeApplyBtn)
    $undoBg  = $c.ModeUndoBtn.Template.FindName('Bg', $c.ModeUndoBtn)
    if ($script:CurrentMode -eq 'apply') {
        if ($applyBg) { $applyBg.Background = $brPurpleGrad }
        $c.ModeApplyBtn.Foreground = [System.Windows.Media.Brushes]::White
        $c.ModeApplyBtn.FontWeight = 'SemiBold'
        if ($undoBg) { $undoBg.Background = [System.Windows.Media.Brushes]::Transparent }
        $c.ModeUndoBtn.Foreground = New-Brush '#97B0D1'
        $c.ModeUndoBtn.FontWeight = 'Normal'
    } else {
        if ($undoBg) { $undoBg.Background = $brPurpleGrad }
        $c.ModeUndoBtn.Foreground = [System.Windows.Media.Brushes]::White
        $c.ModeUndoBtn.FontWeight = 'SemiBold'
        if ($applyBg) { $applyBg.Background = [System.Windows.Media.Brushes]::Transparent }
        $c.ModeApplyBtn.Foreground = New-Brush '#97B0D1'
        $c.ModeApplyBtn.FontWeight = 'Normal'
    }
}

function Update-RunCount {
    $cnt = $script:SelectedIds.Count
    $c.RunBtn.Content = (T 'RunSelectedFmt') -f $cnt
}

function Update-NavVisuals {
    foreach ($cat in $script:Categories) {
        $btn = $script:NavButtons[$cat.Id]
        if (-not $btn) { continue }
        $isActive = ($cat.Id -eq $script:CurrentCat)
        $bg  = $btn.Tag.Border
        $dot = $btn.Tag.Dot
        $txt = $btn.Tag.Text
        $txt.Text = if ($script:CurrentLang -eq 'ar') { $cat.Ar } else { $cat.En }
        if ($isActive) {
            $bg.Background = $brNavActiveBg
            $dot.Fill = $brDotActive
            $txt.Foreground = $brNavTextActive
            $txt.FontWeight = 'SemiBold'
        } else {
            $bg.Background = [System.Windows.Media.Brushes]::Transparent
            $dot.Fill = $brDotIdle
            $txt.Foreground = $brNavText
            $txt.FontWeight = 'Normal'
        }
    }
}

function Build-SidebarNav {
    $c.NavPanel.Children.Clear()
    $script:NavButtons.Clear()

    foreach ($cat in $script:Categories) {
        $catId = $cat.Id

        $b = New-Object System.Windows.Controls.Border
        $b.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $b.Padding = New-Object System.Windows.Thickness(12, 9, 12, 9)
        $b.Margin  = New-Object System.Windows.Thickness(0, 1.5, 0, 1.5)
        $b.Cursor  = [System.Windows.Input.Cursors]::Hand
        $b.Background = [System.Windows.Media.Brushes]::Transparent

        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Orientation = 'Horizontal'
        $sp.VerticalAlignment = 'Center'

        # Small diamond indicator matching screenshot
        $dot = New-Object System.Windows.Shapes.Rectangle
        $dot.Width = 4.5
        $dot.Height = 4.5
        $dot.Fill = $brDotIdle
        $dot.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
        $dot.RenderTransform = New-Object System.Windows.Media.RotateTransform(45)
        $dot.Margin = New-Object System.Windows.Thickness(0, 0, 10, 0)
        $dot.VerticalAlignment = 'Center'

        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = if ($script:CurrentLang -eq 'ar') { $cat.Ar } else { $cat.En }
        $tb.FontSize = 12.5
        $tb.Foreground = $brNavText
        $tb.VerticalAlignment = 'Center'

        $sp.Children.Add($dot) | Out-Null
        $sp.Children.Add($tb) | Out-Null
        $b.Child = $sp
        $b.Tag = @{ Id = $catId; Border = $b; Dot = $dot; Text = $tb }

        $b.Add_MouseEnter({
            param($s, $e)
            if ($s.Tag.Id -ne $script:CurrentCat) {
                $s.Background = New-Brush '#102448'
            }
        })
        $b.Add_MouseLeave({
            param($s, $e)
            if ($s.Tag.Id -ne $script:CurrentCat) {
                $s.Background = [System.Windows.Media.Brushes]::Transparent
            }
        })
        $b.Add_MouseLeftButtonUp({
            param($s, $e)
            $script:CurrentCat = $s.Tag.Id
            Render-Page
        })

        $script:NavButtons[$catId] = $b
        $c.NavPanel.Children.Add($b) | Out-Null
    }
    Update-NavVisuals
}

function Set-CardSelectedVisual([string]$TweakId, [bool]$Selected) {
    if ($script:CardBorders.ContainsKey($TweakId)) {
        $bd = $script:CardBorders[$TweakId]
        $bd.BorderBrush = if ($Selected) { $brCardBorderSel } else { $brCardBorder }
        $bd.Background  = if ($Selected) { $brCardBgSel } else { $brCardBg }
    }
}

function Render-PresetsPage {
    $c.HeaderActionsPanel.Visibility = 'Collapsed'

    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 2
    $grid.Margin = New-Object System.Windows.Thickness(0, 2, 0, 8)

    foreach ($preset in $script:Presets) {
        $pRef = $preset
        $card = New-Object System.Windows.Controls.Border
        $card.CornerRadius = New-Object System.Windows.CornerRadius(12)
        $card.Background = $brCardBg
        $card.BorderBrush = $brCardBorder
        $card.BorderThickness = New-Object System.Windows.Thickness(1)
        $card.Padding = New-Object System.Windows.Thickness(16, 10, 16, 10)
        $card.Margin  = New-Object System.Windows.Thickness(5)
        $card.Cursor  = [System.Windows.Input.Cursors]::Hand
        $card.Tag     = $pRef

        $sp = New-Object System.Windows.Controls.StackPanel
        $title = New-Object System.Windows.Controls.TextBlock
        $title.Text = if ($script:CurrentLang -eq 'ar') { $pRef.NameAr } else { $pRef.NameEn }
        $title.FontSize = 16
        $title.FontWeight = 'SemiBold'
        $title.Foreground = $brTitleFg
        $title.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $desc = New-Object System.Windows.Controls.TextBlock
        $desc.Text = if ($script:CurrentLang -eq 'ar') { $pRef.DescAr } else { $pRef.DescEn }
        $desc.FontSize = 12
        $desc.Foreground = $brDescFg
        $desc.TextWrapping = 'Wrap'
        $desc.LineHeight = 17.5

        $sp.Children.Add($title) | Out-Null
        $sp.Children.Add($desc) | Out-Null
        $card.Child = $sp

        $card.Add_MouseEnter({
            param($s, $e)
            $s.Background  = $brCardBgHover
            $s.BorderBrush = $brCardBorderSel
        })
        $card.Add_MouseLeave({
            param($s, $e)
            $s.Background  = $brCardBg
            $s.BorderBrush = $brCardBorder
        })
        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            $p = $s.Tag
            $script:SelectedIds.Clear()
            foreach ($tid in $p.Tweaks) { $script:SelectedIds.Add($tid) | Out-Null }
            Update-RunCount
            $pName = if ($script:CurrentLang -eq 'ar') { $p.NameAr } else { $p.NameEn }
            $c.StatusText.Text = "$(T 'PresetApplied') $pName ($($p.Tweaks.Count))"
            Add-AppLog "Preset '$($p.NameEn)' applied ($($p.Tweaks.Count) tweaks selected)."
        })

        $grid.Children.Add($card) | Out-Null
    }

    $c.ContentHost.Children.Add($grid) | Out-Null

    # Hardware Detection Info Line
    $recName = if ($script:HwInfo.RamGB -le 8) { T 'RecLowEnd' } else { T 'RecSafeBal' }
    $info = New-Object System.Windows.Controls.TextBlock
    $info.Text = (T 'DetectedFmt') -f $script:HwInfo.RamGB, $script:HwInfo.DiskType, $recName
    $info.FontSize = 12.2
    $info.Foreground = $brPresetAccent
    $info.TextWrapping = 'Wrap'
    $info.Margin = New-Object System.Windows.Thickness(6, 8, 6, 10)
    $c.ContentHost.Children.Add($info) | Out-Null

    # Clear All Selections Button
    $clearAllBtn = New-Object System.Windows.Controls.Button
    $clearAllBtn.Style = $window.FindResource('GhostButton')
    $clearAllBtn.Content = T 'ClearAll'
    $clearAllBtn.HorizontalAlignment = 'Left'
    $clearAllBtn.Margin = New-Object System.Windows.Thickness(6, 0, 6, 0)
    $clearAllBtn.Padding = New-Object System.Windows.Thickness(20, 8, 20, 8)
    $clearAllBtn.Add_Click({
        $script:SelectedIds.Clear()
        Update-RunCount
        $c.StatusText.Text = T 'Ready'
    })
    $c.ContentHost.Children.Add($clearAllBtn) | Out-Null

    if (-not $script:IsAdmin) {
        $warn = New-Object System.Windows.Controls.TextBlock
        $warn.Text = T 'AdminWarn'
        $warn.FontSize = 11.5
        $warn.Foreground = $brWarnFg
        $warn.Margin = New-Object System.Windows.Thickness(6, 10, 6, 0)
        $warn.TextWrapping = 'Wrap'
        $c.ContentHost.Children.Add($warn) | Out-Null
    }
}

function Set-TweakSelection {
    param($ItemObj, [bool]$NewState)
    $id = $ItemObj.Id
    if ($NewState) {
        if ($ItemObj.Group) {
            $peers = $script:Tweaks | Where-Object { $_.Group -eq $ItemObj.Group -and $_.Id -ne $id }
            foreach ($p in $peers) {
                $script:SelectedIds.Remove($p.Id) | Out-Null
                if ($script:CardChecks.ContainsKey($p.Id)) {
                    $script:CardChecks[$p.Id].IsChecked = $false
                    Set-CardSelectedVisual $p.Id $false
                }
            }
        }
        $script:SelectedIds.Add($id) | Out-Null
    } else {
        $script:SelectedIds.Remove($id) | Out-Null
    }
    Set-CardSelectedVisual $id $NewState
    Update-RunCount
}

function Render-TweakListPage([string]$CategoryId) {
    $c.HeaderActionsPanel.Visibility = 'Visible'
    $q = if ($script:SearchQuery) { $script:SearchQuery.Trim() } else { '' }
    if ($q) {
        $items = $script:Tweaks | Where-Object {
            $_.NameAr -like "*$q*" -or $_.NameEn -like "*$q*" -or $_.DescAr -like "*$q*" -or $_.DescEn -like "*$q*"
        }
    } else {
        $items = $script:Tweaks | Where-Object { $_.Cat -eq $CategoryId }
    }
    $script:CardChecks.Clear()
    $script:CardBorders.Clear()

    foreach ($t in $items) {
        $tRef = $t
        $isChecked = $script:SelectedIds.Contains($tRef.Id)

        $card = New-Object System.Windows.Controls.Border
        $card.CornerRadius = New-Object System.Windows.CornerRadius(10)
        $card.Background = if ($isChecked) { $brCardBgSel } else { $brCardBg }
        $card.BorderBrush = if ($isChecked) { $brCardBorderSel } else { $brCardBorder }
        $card.BorderThickness = New-Object System.Windows.Thickness(1)
        $card.Padding = New-Object System.Windows.Thickness(16, 10, 16, 10)
        $card.Margin  = New-Object System.Windows.Thickness(0, 0, 0, 6)
        $card.Cursor  = [System.Windows.Input.Cursors]::Hand
        $card.Tag     = $tRef

        $row = New-Object System.Windows.Controls.Grid
        $col0 = New-Object System.Windows.Controls.ColumnDefinition; $col0.Width = 'Auto'
        $col1 = New-Object System.Windows.Controls.ColumnDefinition; $col1.Width = '*'
        $row.ColumnDefinitions.Add($col0)
        $row.ColumnDefinitions.Add($col1)

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.Style = $window.FindResource('AbdCheckBox')
        $chk.IsChecked = $isChecked
        $chk.VerticalAlignment = 'Center'
        $chk.Margin = New-Object System.Windows.Thickness(0, 0, 14, 0)
        $chk.Tag = $tRef
        [System.Windows.Controls.Grid]::SetColumn($chk, 0)

        $textStack = New-Object System.Windows.Controls.StackPanel
        $textStack.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($textStack, 1)

        # Title + optional Safe/Warning badge
        $titleRow = New-Object System.Windows.Controls.WrapPanel
        $titleRow.VerticalAlignment = 'Center'

        $titleTb = New-Object System.Windows.Controls.TextBlock
        $titleTb.Text = if ($script:CurrentLang -eq 'ar') { $tRef.NameAr } else { $tRef.NameEn }
        $titleTb.FontSize = 13.5
        $titleTb.FontWeight = 'SemiBold'
        $titleTb.Foreground = $brTitleFg
        $titleTb.VerticalAlignment = 'Center'
        if ($CategoryId -eq 'apps') { $titleTb.FlowDirection = 'LeftToRight' }
        $titleRow.Children.Add($titleTb) | Out-Null

        if ($tRef.Badge -eq 'safe' -or $tRef.Badge -eq 'warn') {
            $badge = New-Object System.Windows.Controls.Border
            $badge.CornerRadius = New-Object System.Windows.CornerRadius(5)
            $badge.Padding = New-Object System.Windows.Thickness(8, 2, 8, 2)
            $badge.Margin  = New-Object System.Windows.Thickness(8, 0, 8, 0)
            $badge.VerticalAlignment = 'Center'
            $badge.Background = if ($tRef.Badge -eq 'safe') { $brSafeBg } else { $brWarnBg }

            $bt = New-Object System.Windows.Controls.TextBlock
            $bt.Text = if ($tRef.Badge -eq 'safe') { T 'BadgeSafe' } else { T 'BadgeWarn' }
            $bt.FontSize = 10.5
            $bt.FontWeight = 'SemiBold'
            $bt.Foreground = if ($tRef.Badge -eq 'safe') { $brSafeFg } else { $brWarnFg }
            $badge.Child = $bt
            $titleRow.Children.Add($badge) | Out-Null
        }

        $descTb = New-Object System.Windows.Controls.TextBlock
        $descTb.Text = if ($script:CurrentLang -eq 'ar') { $tRef.DescAr } else { $tRef.DescEn }
        $descTb.FontSize = 11.8
        $descTb.Foreground = $brDescFg
        $descTb.TextWrapping = 'Wrap'
        $descTb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        if ($CategoryId -eq 'apps') { $descTb.FlowDirection = 'LeftToRight'; $descTb.HorizontalAlignment = 'Left' }

        $textStack.Children.Add($titleRow) | Out-Null
        $textStack.Children.Add($descTb) | Out-Null

        $row.Children.Add($chk) | Out-Null
        $row.Children.Add($textStack) | Out-Null
        $card.Child = $row

        $script:CardChecks[$tRef.Id] = $chk
        $script:CardBorders[$tRef.Id] = $card

        $toggleHandler = {
            param($itemObj, [bool]$newState)
            $id = $itemObj.Id
            if ($newState) {
                # Mutual exclusivity group (e.g., Cloudflare DNS vs Google DNS)
                if ($itemObj.Group) {
                    $peers = $script:Tweaks | Where-Object { $_.Group -eq $itemObj.Group -and $_.Id -ne $id }
                    foreach ($p in $peers) {
                        $script:SelectedIds.Remove($p.Id) | Out-Null
                        if ($script:CardChecks.ContainsKey($p.Id)) {
                            $script:CardChecks[$p.Id].IsChecked = $false
                            Set-CardSelectedVisual $p.Id $false
                        }
                    }
                }
                $script:SelectedIds.Add($id) | Out-Null
            } else {
                $script:SelectedIds.Remove($id) | Out-Null
            }
            Set-CardSelectedVisual $id $newState
            Update-RunCount
        }

        $chk.Add_Checked({
            param($s, $e)
            Set-TweakSelection -ItemObj $s.Tag -NewState $true
        })
        $chk.Add_Unchecked({
            param($s, $e)
            Set-TweakSelection -ItemObj $s.Tag -NewState $false
        })

        # Clicking anywhere on the card toggles its checkbox
        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            if ($e.OriginalSource -is [System.Windows.Controls.CheckBox]) { return }
            $id = $s.Tag.Id
            if ($script:CardChecks.ContainsKey($id)) {
                $cb = $script:CardChecks[$id]
                $cb.IsChecked = -not [bool]$cb.IsChecked
            }
        })
        $card.Add_MouseEnter({
            param($s, $e)
            $s.BorderBrush = $brCardBorderSel
        })
        $card.Add_MouseLeave({
            param($s, $e)
            $id = $s.Tag.Id
            $s.BorderBrush = if ($script:SelectedIds.Contains($id)) { $brCardBorderSel } else { $brCardBorder }
        })

        $c.ContentHost.Children.Add($card) | Out-Null
    }
}

function Invoke-AIScanUI {
    $c.StatusText.Text = if ($script:CurrentLang -eq 'ar') { 'جارٍ الفحص الذكي للجهاز والواي فاي...' } else { 'Running AI system & Wi-Fi scan...' }
    $diag = Invoke-SystemDiagnosis -IncludePing:(-not $SmokeTest)
    $script:LastDiag = $diag
    $script:LastAIFixes = @($diag.FixIds)
    if ($script:AIChatItems.Count -eq 1 -and $script:AIChatItems[0].Role -eq 'ai') {
        $script:AIChatItems.Clear()
    }
    Add-AppLog "AI Diagnosis finished | Score: $($diag.Score)/100 | RAM: $($diag.RamPercent)% | Temp: $($diag.TempMB) MB | Net: $($diag.Network) | Suggested fixes: $($diag.FixIds.Count)" 'OK'
    $c.StatusText.Text = if ($script:CurrentLang -eq 'ar') { "اكتمل الفحص الذكي — التقييم: $($diag.Score)/100" } else { "AI Scan Complete — Score: $($diag.Score)/100" }
    if (-not $SmokeTest) { Play-DoneChime }
    if ($script:CurrentCat -eq 'ai') { Render-Page }
}

function Invoke-AIChatSend([string]$Question) {
    $q = ($Question -as [string]).Trim()
    if (-not $q) { return }
    $isAr = ($script:CurrentLang -eq 'ar')
    $script:AIChatItems.Add([PSCustomObject]@{ Role = 'user'; Source = ''; Text = $q; Fixes = @() }) | Out-Null

    if (-not $script:LastDiag) {
        $script:LastDiag = Invoke-SystemDiagnosis
    }

    $apiKey = if ($script:AIConfig -and $script:AIConfig.GeminiApiKey) { $script:AIConfig.GeminiApiKey.Trim() } else { '' }
    $localRes = Invoke-LocalAIAdvisor -Question $q -Diag $script:LastDiag -Lang $script:CurrentLang
    $finalRes = $localRes

    if ($apiKey) {
        try {
            $gemRes = Invoke-GeminiAIAdvisor -ApiKey $apiKey -Question $q -Diag $script:LastDiag -Lang $script:CurrentLang
            $gemRes.Fixes = $localRes.Fixes
            $finalRes = $gemRes
        } catch {
            Add-AppLog "Gemini API fallback to Local AI: $($_.Exception.Message)" 'WARN'
            $finalRes.Reply = $localRes.Reply + $(if ($isAr) { "`n(ملاحظة: تعذر الاتصال بـ Gemini API، تم استخدام الذكاء المحلي)" } else { "`n(Note: Gemini API unavailable, used Local AI instead)" })
        }
    }

    if ($finalRes.Fixes -and $finalRes.Fixes.Count -gt 0) {
        $script:LastAIFixes = @($finalRes.Fixes)
    }
    $script:AIChatItems.Add([PSCustomObject]@{ Role = 'ai'; Source = $finalRes.Source; Text = $finalRes.Reply; Fixes = @($finalRes.Fixes) }) | Out-Null
    Add-AppLog "AI Chat [$($finalRes.Source)]: $q" 'INFO'
    if ($script:CurrentCat -eq 'ai') { Render-Page }
}

function Apply-AIFixesNow([string[]]$FixList, [switch]$RunImmediately) {
    if (-not $FixList -or $FixList.Count -eq 0) { return }
    $script:SelectedIds.Clear()
    foreach ($fid in $FixList) { $script:SelectedIds.Add($fid) | Out-Null }
    $script:CurrentMode = 'apply'
    Update-ModeVisuals
    Update-RunCount
    $c.StatusText.Text = if ($script:CurrentLang -eq 'ar') { "تم تحديد $($FixList.Count) إصلاح مقترح من الذكاء الاصطناعي" } else { "Selected $($FixList.Count) AI-recommended fixes" }
    if ($RunImmediately) {
        Start-SelectedExecution
    }
}

function Render-AIAssistantPage {
    $c.HeaderActionsPanel.Visibility = 'Collapsed'
    $isAr = ($script:CurrentLang -eq 'ar')
    $diag = $script:LastDiag

    # 1) Hero Health Score + Action Buttons Card
    $hero = New-Object System.Windows.Controls.Border
    $hero.CornerRadius = New-Object System.Windows.CornerRadius(14)
    $hero.Background = New-Brush '#0D1930'
    $hero.BorderBrush = New-Brush '#234780'
    $hero.BorderThickness = New-Object System.Windows.Thickness(1)
    $hero.Padding = New-Object System.Windows.Thickness(18, 14, 18, 14)
    $hero.Margin = New-Object System.Windows.Thickness(0, 2, 0, 10)

    $hg = New-Object System.Windows.Controls.Grid
    $hc0 = New-Object System.Windows.Controls.ColumnDefinition; $hc0.Width = 'Auto'
    $hc1 = New-Object System.Windows.Controls.ColumnDefinition; $hc1.Width = '*'
    $hc2 = New-Object System.Windows.Controls.ColumnDefinition; $hc2.Width = 'Auto'
    $hg.ColumnDefinitions.Add($hc0); $hg.ColumnDefinitions.Add($hc1); $hg.ColumnDefinitions.Add($hc2)

    # Score Circle
    $scoreColor = if (-not $diag) { '#38BDF8' } elseif ($diag.Score -ge 80) { '#34D399' } elseif ($diag.Score -ge 55) { '#FBBF24' } else { '#F87171' }
    $scoreRing = New-Object System.Windows.Controls.Border
    $scoreRing.Width = 76; $scoreRing.Height = 76
    $scoreRing.CornerRadius = New-Object System.Windows.CornerRadius(38)
    $scoreRing.Background = New-Brush '#070E1E'
    $scoreRing.BorderBrush = New-Brush $scoreColor
    $scoreRing.BorderThickness = New-Object System.Windows.Thickness(3.5)
    $scoreRing.FlowDirection = 'LeftToRight'
    $scoreRing.Margin = New-Object System.Windows.Thickness(0, 0, 16, 0)
    [System.Windows.Controls.Grid]::SetColumn($scoreRing, 0)

    $sStack = New-Object System.Windows.Controls.StackPanel
    $sStack.VerticalAlignment = 'Center'; $sStack.HorizontalAlignment = 'Center'
    $sNum = New-Object System.Windows.Controls.TextBlock
    $sNum.Text = if ($diag) { "$($diag.Score)" } else { '--' }
    $sNum.FontSize = 24; $sNum.FontWeight = 'Bold'; $sNum.Foreground = New-Brush $scoreColor
    $sNum.HorizontalAlignment = 'Center'
    $sSub = New-Object System.Windows.Controls.TextBlock
    $sSub.Text = '/ 100'; $sSub.FontSize = 10; $sSub.Foreground = New-Brush '#89A4C9'; $sSub.HorizontalAlignment = 'Center'
    $sStack.Children.Add($sNum) | Out-Null; $sStack.Children.Add($sSub) | Out-Null
    $scoreRing.Child = $sStack

    # Summary Info
    $mid = New-Object System.Windows.Controls.StackPanel
    $mid.VerticalAlignment = 'Center'
    $mid.Margin = New-Object System.Windows.Thickness(8, 0, 12, 0)
    [System.Windows.Controls.Grid]::SetColumn($mid, 1)

    $mTitle = New-Object System.Windows.Controls.WrapPanel
    $mTitle.VerticalAlignment = 'Center'
    $mTitleTxt = New-Object System.Windows.Controls.TextBlock
    $mTitleTxt.Text = if ($diag) {
        "$(T 'AiScoreLbl'): $($diag.Score)/100"
    } else {
        if ($isAr) { 'اضغط فحص شامل لتحليل الجهاز والواي فاي' } else { 'Click AI Full Scan to analyze FPS, RAM & Wi-Fi' }
    }
    $mTitleTxt.FontSize = 13.8; $mTitleTxt.FontWeight = 'SemiBold'; $mTitleTxt.Foreground = $brTitleFg
    $mTitleTxt.TextWrapping = 'Wrap'
    $mTitle.Children.Add($mTitleTxt) | Out-Null
    if ($diag) {
        $mTimeTxt = New-Object System.Windows.Controls.TextBlock
        $mTimeTxt.Text = "$($diag.Timestamp)"
        $mTimeTxt.FontSize = 11.5; $mTimeTxt.Foreground = New-Brush '#89A4C9'
        $mTimeTxt.FlowDirection = 'LeftToRight'; $mTimeTxt.VerticalAlignment = 'Center'
        $mTimeTxt.Margin = New-Object System.Windows.Thickness(12, 0, 12, 0)
        $mTitle.Children.Add($mTimeTxt) | Out-Null
    }

    $mDesc = New-Object System.Windows.Controls.TextBlock
    $mDesc.Text = if ($diag) {
        "RAM: $($diag.RamUsedGB)/$($diag.RamTotalGB) GB ($($diag.RamPercent)%)  •  Temp: $($diag.TempMB) MB  •  $($diag.Network)" + $(if ($null -ne $diag.AvgPingMs) { "  •  Ping: $($diag.AvgPingMs) ms" } else { '' })
    } else {
        if ($isAr) { 'يعمل محلياً فوراً بدون مفتاح API — ويدعم مفتاح Gemini اختيارياً بالأسفل.' } else { 'Works 100% offline locally — optional Gemini API key supported below.' }
    }
    $mDesc.FontSize = 11.6; $mDesc.Foreground = $brDescFg; $mDesc.TextWrapping = 'Wrap'
    $mDesc.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
    $mid.Children.Add($mTitle) | Out-Null; $mid.Children.Add($mDesc) | Out-Null

    # Action Buttons
    $btns = New-Object System.Windows.Controls.StackPanel
    $btns.Orientation = 'Horizontal'; $btns.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($btns, 2)

    $scanBtn = New-Object System.Windows.Controls.Button
    $scanBtn.Style = $window.FindResource('GhostButton')
    $scanBtn.Content = T 'AiScanBtn'
    $scanBtn.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $scanBtn.Add_Click({ Invoke-AIScanUI })

    $fixBtn = New-Object System.Windows.Controls.Button
    $fixBtn.Style = $window.FindResource('PrimaryPurpleButton')
    $fixBtn.Content = T 'AiFixAllBtn'
    $fixBtn.Padding = New-Object System.Windows.Thickness(16, 8, 16, 8)
    $fixBtn.FontSize = 12.5
    $fixBtn.Add_Click({
        if (-not $script:LastDiag) { Invoke-AIScanUI }
        $list = if ($script:LastDiag -and $script:LastDiag.FixIds.Count -gt 0) { @($script:LastDiag.FixIds) } else { @('perf_powerplan','game_gamemode','net_tcp','net_throttle_off','wifi_power_perf','ram_free_now','tool_temp') }
        Apply-AIFixesNow -FixList $list -RunImmediately
    })

    $btns.Children.Add($scanBtn) | Out-Null; $btns.Children.Add($fixBtn) | Out-Null
    $hg.Children.Add($scoreRing) | Out-Null; $hg.Children.Add($mid) | Out-Null; $hg.Children.Add($btns) | Out-Null
    $hero.Child = $hg
    $c.ContentHost.Children.Add($hero) | Out-Null

    # 2) Findings Grid (if scan exists)
    if ($diag -and $diag.Findings.Count -gt 0) {
        $fg = New-Object System.Windows.Controls.Primitives.UniformGrid
        $fg.Columns = 2
        $fg.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
        foreach ($f in $diag.Findings) {
            $accent = switch ($f.Severity) { 'critical' { '#F87171' } 'warn' { '#FBBF24' } 'good' { '#34D399' } default { '#38BDF8' } }
            $fc = New-Object System.Windows.Controls.Border
            $fc.CornerRadius = New-Object System.Windows.CornerRadius(9)
            $fc.Background = New-Brush '#0C1528'
            $fc.BorderBrush = New-Brush '#1B3156'
            $fc.BorderThickness = New-Object System.Windows.Thickness(1)
            $fc.Padding = New-Object System.Windows.Thickness(12, 8, 12, 8)
            $fc.Margin = New-Object System.Windows.Thickness(3)

            $fs = New-Object System.Windows.Controls.StackPanel
            $ftRow = New-Object System.Windows.Controls.StackPanel
            $ftRow.Orientation = 'Horizontal'
            $fDot = New-Object System.Windows.Shapes.Ellipse
            $fDot.Width = 7; $fDot.Height = 7; $fDot.Fill = New-Brush $accent
            $fDot.Margin = New-Object System.Windows.Thickness(0, 0, 7, 0); $fDot.VerticalAlignment = 'Center'
            $ft = New-Object System.Windows.Controls.TextBlock
            $ft.Text = if ($isAr) { $f.TitleAr } else { $f.TitleEn }
            $ft.FontSize = 12; $ft.FontWeight = 'SemiBold'; $ft.Foreground = $brTitleFg
            $ftRow.Children.Add($fDot) | Out-Null; $ftRow.Children.Add($ft) | Out-Null

            $fd = New-Object System.Windows.Controls.TextBlock
            $fd.Text = if ($isAr) { $f.DescAr } else { $f.DescEn }
            $fd.FontSize = 10.9; $fd.Foreground = $brDescFg; $fd.TextWrapping = 'Wrap'
            $fd.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
            $fs.Children.Add($ftRow) | Out-Null; $fs.Children.Add($fd) | Out-Null
            $fc.Child = $fs
            $fg.Children.Add($fc) | Out-Null
        }
        $c.ContentHost.Children.Add($fg) | Out-Null
    }

    # 3) AI Chat Card
    $chatCard = New-Object System.Windows.Controls.Border
    $chatCard.CornerRadius = New-Object System.Windows.CornerRadius(12)
    $chatCard.Background = New-Brush '#0B1426'
    $chatCard.BorderBrush = New-Brush '#1E3660'
    $chatCard.BorderThickness = New-Object System.Windows.Thickness(1)
    $chatCard.Padding = New-Object System.Windows.Thickness(14, 12, 14, 12)

    $cs = New-Object System.Windows.Controls.StackPanel
    $ctHdr = New-Object System.Windows.Controls.TextBlock
    $ctHdr.Text = T 'AiChatTitle'
    $ctHdr.FontSize = 13.5; $ctHdr.FontWeight = 'SemiBold'; $ctHdr.Foreground = New-Brush '#7DD3FC'
    $ctHdr.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    $cs.Children.Add($ctHdr) | Out-Null

    # Quick Prompt Chips
    $chips = New-Object System.Windows.Controls.WrapPanel
    $chips.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    $chipList = if ($isAr) {
        @('فحص التعريفات','البنج مرتفع','الواي فاي 5GHz و 2.4GHz','رفع FPS في الألعاب','تنظيف الجهاز','استهلاك الرام عالي')
    } else {
        @('Scan Drivers','High Ping Fix','Wi-Fi 5GHz vs 2.4GHz','Boost Gaming FPS','Clean Junk Files','High RAM Usage')
    }
    foreach ($cp in $chipList) {
        $cb = New-Object System.Windows.Controls.Button
        $cb.Style = $window.FindResource('GhostButton')
        $cb.Content = $cp; $cb.FontSize = 11.2; $cb.Padding = New-Object System.Windows.Thickness(11, 4, 11, 4)
        $cb.Margin = New-Object System.Windows.Thickness(0, 0, 6, 4)
        $cb.Tag = $cp
        $cb.Add_Click({ param($s,$e) Invoke-AIChatSend $s.Tag })
        $chips.Children.Add($cb) | Out-Null
    }
    $cs.Children.Add($chips) | Out-Null

    # Messages Area
    $msgStack = New-Object System.Windows.Controls.StackPanel
    if ($script:AIChatItems.Count -eq 0) {
        $welcome = Invoke-LocalAIAdvisor -Question 'hello' -Diag $diag -Lang $script:CurrentLang
        $script:AIChatItems.Add([PSCustomObject]@{ Role = 'ai'; Source = $welcome.Source; Text = $welcome.Reply; Fixes = @($welcome.Fixes) }) | Out-Null
        $script:LastAIFixes = @($welcome.Fixes)
    }
    foreach ($m in $script:AIChatItems) {
        $mb = New-Object System.Windows.Controls.Border
        $mb.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $mb.Padding = New-Object System.Windows.Thickness(12, 8, 12, 8)
        $mb.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
        $mb.Background = if ($m.Role -eq 'user') { New-Brush '#122B54' } else { New-Brush '#070D1B' }
        $mb.BorderBrush = if ($m.Role -eq 'user') { New-Brush '#0EA5E9' } else { New-Brush '#1C3258' }
        $mb.BorderThickness = New-Object System.Windows.Thickness(1)
        $mTxt = New-Object System.Windows.Controls.TextBlock
        $prefix = if ($m.Role -eq 'user') { if ($isAr) { 'أنت: ' } else { 'You: ' } } else { "[$($m.Source)] `n" }
        $mTxt.Text = $prefix + $m.Text
        $mTxt.FontSize = 11.9; $mTxt.Foreground = if ($m.Role -eq 'user') { New-Brush '#F0F9FF' } else { New-Brush '#DBEAFE' }
        $mTxt.TextWrapping = 'Wrap'; $mTxt.LineHeight = 18
        $mb.Child = $mTxt
        $msgStack.Children.Add($mb) | Out-Null
    }
    $cs.Children.Add($msgStack) | Out-Null

    # Apply Last AI Fixes Button
    if ($script:LastAIFixes -and $script:LastAIFixes.Count -gt 0) {
        $afBtn = New-Object System.Windows.Controls.Button
        $afBtn.Style = $window.FindResource('GhostButton')
        $afBtn.Content = (T 'AiApplyFix') -f $script:LastAIFixes.Count
        $afBtn.HorizontalAlignment = 'Left'
        $afBtn.Margin = New-Object System.Windows.Thickness(0, 2, 0, 8)
        $afBtn.Foreground = New-Brush '#7DD3FC'
        $afBtn.BorderBrush = New-Brush '#0EA5E9'
        $afBtn.Add_Click({ Apply-AIFixesNow -FixList $script:LastAIFixes })
        $cs.Children.Add($afBtn) | Out-Null
    }

    # Input Row (Text + Arabic Voice Mic + Send)
    $ig = New-Object System.Windows.Controls.Grid
    $ic0 = New-Object System.Windows.Controls.ColumnDefinition; $ic0.Width = '*'
    $ic1 = New-Object System.Windows.Controls.ColumnDefinition; $ic1.Width = 'Auto'
    $ic2 = New-Object System.Windows.Controls.ColumnDefinition; $ic2.Width = 'Auto'
    $ig.ColumnDefinitions.Add($ic0); $ig.ColumnDefinitions.Add($ic1); $ig.ColumnDefinitions.Add($ic2)

    $inBorder = New-Object System.Windows.Controls.Border
    $inBorder.CornerRadius = New-Object System.Windows.CornerRadius(9)
    $inBorder.Background = New-Brush '#060B17'
    $inBorder.BorderBrush = New-Brush '#244173'
    $inBorder.BorderThickness = New-Object System.Windows.Thickness(1)
    $inBorder.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
    $inBorder.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    [System.Windows.Controls.Grid]::SetColumn($inBorder, 0)

    $inBox = New-Object System.Windows.Controls.TextBox
    $inBox.Background = [System.Windows.Media.Brushes]::Transparent
    $inBox.BorderThickness = New-Object System.Windows.Thickness(0)
    $inBox.Foreground = New-Brush '#F0F9FF'; $inBox.CaretBrush = New-Brush '#7DD3FC'
    $inBox.FontSize = 12.2
    $script:ActiveAIInputBox = $inBox
    $inBox.Add_KeyDown({
        param($s,$e)
        if ($e.Key -eq 'Return') { Invoke-AIChatSend $script:ActiveAIInputBox.Text }
    })
    $inBorder.Child = $inBox

    $micBtn = New-Object System.Windows.Controls.Button
    $micBtn.Style = $window.FindResource('GhostButton')
    $micBtn.Content = '🎤'
    $micBtn.FontSize = 15
    $micBtn.Padding = New-Object System.Windows.Thickness(12, 5, 12, 5)
    $micBtn.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $micBtn.ToolTip = if ($isAr) { 'تكلّم بالعربية (الإملاء الصوتي Win+H)' } else { 'Voice Input (Windows Voice Typing Win+H)' }
    $micBtn.Foreground = New-Brush '#7DD3FC'
    $micBtn.BorderBrush = New-Brush '#0EA5E9'
    [System.Windows.Controls.Grid]::SetColumn($micBtn, 1)
    $micBtn.Add_Click({ Invoke-ArabicVoiceInput })

    $sendBtn = New-Object System.Windows.Controls.Button
    $sendBtn.Style = $window.FindResource('PrimaryPurpleButton')
    $sendBtn.Content = T 'AiSendBtn'
    $sendBtn.Padding = New-Object System.Windows.Thickness(20, 7, 20, 7)
    $sendBtn.FontSize = 12.5
    [System.Windows.Controls.Grid]::SetColumn($sendBtn, 2)
    $sendBtn.Add_Click({ Invoke-AIChatSend $script:ActiveAIInputBox.Text })

    $ig.Children.Add($inBorder) | Out-Null; $ig.Children.Add($micBtn) | Out-Null; $ig.Children.Add($sendBtn) | Out-Null
    $cs.Children.Add($ig) | Out-Null

    # Optional Gemini API Key Bar
    $kg = New-Object System.Windows.Controls.Grid
    $kg.Margin = New-Object System.Windows.Thickness(0, 10, 0, 0)
    $kc0 = New-Object System.Windows.Controls.ColumnDefinition; $kc0.Width = 'Auto'
    $kc1 = New-Object System.Windows.Controls.ColumnDefinition; $kc1.Width = '*'
    $kc2 = New-Object System.Windows.Controls.ColumnDefinition; $kc2.Width = 'Auto'
    $kg.ColumnDefinitions.Add($kc0); $kg.ColumnDefinitions.Add($kc1); $kg.ColumnDefinitions.Add($kc2)

    $kLbl = New-Object System.Windows.Controls.TextBlock
    $kLbl.Text = T 'AiKeyHint'; $kLbl.FontSize = 10.8; $kLbl.Foreground = New-Brush '#6E8CB5'
    $kLbl.VerticalAlignment = 'Center'; $kLbl.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    [System.Windows.Controls.Grid]::SetColumn($kLbl, 0)

    $kBoxBorder = New-Object System.Windows.Controls.Border
    $kBoxBorder.CornerRadius = New-Object System.Windows.CornerRadius(6)
    $kBoxBorder.Background = New-Brush '#060B17'; $kBoxBorder.BorderBrush = New-Brush '#1B3156'
    $kBoxBorder.BorderThickness = New-Object System.Windows.Thickness(1)
    $kBoxBorder.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
    $kBoxBorder.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
    [System.Windows.Controls.Grid]::SetColumn($kBoxBorder, 1)
    $kBox = New-Object System.Windows.Controls.TextBox
    $kBox.Background = [System.Windows.Media.Brushes]::Transparent
    $kBox.BorderThickness = New-Object System.Windows.Thickness(0)
    $kBox.Foreground = New-Brush '#BAE6FD'; $kBox.FontSize = 11
    $kBox.FlowDirection = 'LeftToRight'
    if ($script:AIConfig -and $script:AIConfig.GeminiApiKey) { $kBox.Text = $script:AIConfig.GeminiApiKey }
    $script:ActiveAIKeyBox = $kBox
    $kBoxBorder.Child = $kBox

    $kSave = New-Object System.Windows.Controls.Button
    $kSave.Style = $window.FindResource('GhostButton')
    $kSave.Content = T 'AiSaveKey'; $kSave.FontSize = 11; $kSave.Padding = New-Object System.Windows.Thickness(12, 3, 12, 3)
    [System.Windows.Controls.Grid]::SetColumn($kSave, 2)
    $kSave.Add_Click({
        $ok = Save-AIConfig $script:ActiveAIKeyBox.Text
        $script:AIConfig = Load-AIConfig
        $c.StatusText.Text = if ($ok) { if ($script:CurrentLang -eq 'ar') { 'تم حفظ مفتاح Gemini بنجاح' } else { 'Gemini API key saved' } } else { 'Save failed' }
    })

    $kg.Children.Add($kLbl) | Out-Null; $kg.Children.Add($kBoxBorder) | Out-Null; $kg.Children.Add($kSave) | Out-Null
    $cs.Children.Add($kg) | Out-Null

    $chatCard.Child = $cs
    $c.ContentHost.Children.Add($chatCard) | Out-Null
}

function Render-Page {
    $cat = $script:Categories | Where-Object { $_.Id -eq $script:CurrentCat } | Select-Object -First 1
    if ($cat) {
        $c.PageTitleText.Text = if ($script:CurrentLang -eq 'ar') { $cat.Ar } else { $cat.En }
        $c.PageSubText.Text   = if ($script:CurrentLang -eq 'ar') { $cat.SubAr } else { $cat.SubEn }
    }
    $c.ContentHost.Children.Clear()
    if ($script:CurrentCat -eq 'ai') {
        Render-AIAssistantPage
    } elseif ($script:CurrentCat -eq 'presets') {
        Render-PresetsPage
    } else {
        Render-TweakListPage -CategoryId $script:CurrentCat
    }
    $c.MainScroll.ScrollToTop()
    Update-NavVisuals
}

function Apply-Language {
    $isAr = ($script:CurrentLang -eq 'ar')
    $c.RootBorder.FlowDirection = if ($isAr) { 'RightToLeft' } else { 'LeftToRight' }
    $c.SidebarBorder.BorderThickness = if ($isAr) {
        New-Object System.Windows.Thickness(0, 0, 1, 0)
    } else {
        New-Object System.Windows.Thickness(0, 0, 1, 0)
    }
    $c.SidebarBorder.CornerRadius = New-Object System.Windows.CornerRadius(15, 0, 0, 15)

    $c.BrandTitleText.Text          = 'GameBoost'
    $c.BrandSubText.Text            = T 'CreatorBadge'
    $c.TopCreatorBadge.Text         = T 'CreatorBadge'
    $c.LogoLetter.Text              = 'G'
    $c.BrandTitleText.FlowDirection = 'LeftToRight'
    $c.BrandSubText.FlowDirection   = if ($isAr) { 'RightToLeft' } else { 'LeftToRight' }
    $c.SearchPlaceholder.Text       = T 'SearchHint'
    $c.LangToggleBtn.Content        = T 'LangToggle'
    $c.RamWidgetLabel.Text     = T 'MemoryLabel'
    $c.FreeRamSideBtn.Content  = T 'FreeRamBtn'
    $c.SelectRecBtn.Content    = T 'SelectRec'
    $c.ClearCatBtn.Content     = T 'Clear'
    $c.ModeApplyBtn.Content    = T 'Apply'
    $c.ModeUndoBtn.Content     = T 'Undo'
    $c.RestorePointChk.Content = T 'RestoreFirst'
    $c.LogBtn.Content          = T 'LogBtn'
    if (-not $script:IsRunning) {
        $c.StatusText.Text = T 'Ready'
    }
    Update-RunCount
    Update-ModeVisuals
    Render-Page
}

# ==============================================================================
# Live RAM Monitor Timer
# ==============================================================================
function Update-RamWidget {
    $m = Get-MemoryStats
    $c.RamWidgetValue.Text = "{0:0.0} / {1:0.0} GB" -f $m.UsedGB, $m.TotalGB
    $trackWidth = 178.0
    $c.RamBarFill.Width = [math]::Max(4, ($m.Percent / 100.0) * $trackWidth)
}

function Update-NetWidget {
    $n = Get-LiveNetworkSummary
    $c.NetStatusText.Text = $n.Label
    $c.NetDot.Fill = switch ($n.Mode) {
        'Wi-Fi'    { New-Brush '#34D399' }
        'Ethernet' { New-Brush '#38BDF8' }
        default    { New-Brush '#F87171' }
    }
}

$ramTimer = New-Object System.Windows.Threading.DispatcherTimer
$ramTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:NetTickCount = 0
$ramTimer.Add_Tick({
    Update-RamWidget
    $script:NetTickCount++
    if ($script:NetTickCount -ge 5) {
        $script:NetTickCount = 0
        Update-NetWidget
    }
})

# ==============================================================================
# Log Modal Dialog
# ==============================================================================
function Show-LogModal {
    $isAr = ($script:CurrentLang -eq 'ar')
    $fd = if ($isAr) { 'RightToLeft' } else { 'LeftToRight' }
    [string]$logXamlRaw = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$(T 'LogTitle')" Width="760" Height="480"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI">
    <Border CornerRadius="14" Background="#070D1B" BorderBrush="#254780" BorderThickness="1" FlowDirection="$fd" Margin="8">
        <Border.Effect>
            <DropShadowEffect Color="#000000" BlurRadius="22" ShadowDepth="4" Opacity="0.7"/>
        </Border.Effect>
        <Grid Margin="18">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock Grid.Row="0" Text="$(T 'LogTitle')" FontSize="18" FontWeight="Bold" Foreground="#F0F9FF" Margin="0,0,0,12"/>
            <TextBox x:Name="LogBox" Grid.Row="1" IsReadOnly="True" VerticalScrollBarVisibility="Auto"
                     HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap"
                     Background="#040812" Foreground="#DBEAFE" BorderBrush="#1C3258" BorderThickness="1"
                     FontFamily="Consolas" FontSize="12" Padding="10" FlowDirection="LeftToRight"/>
            <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
                <Button x:Name="CopyBtn" Content="$(T 'Copy')" Margin="0,0,8,0" Padding="16,7" Background="#122952" Foreground="#BAE6FD" BorderBrush="#1E40AF" BorderThickness="1" Cursor="Hand"/>
                <Button x:Name="CloseLogBtn" Content="$(T 'Close')" Padding="18,7" Background="#2563EB" Foreground="White" BorderThickness="0" Cursor="Hand"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
"@
    [xml]$logXaml = (Convert-ThemeText $logXamlRaw)
    $lr = New-Object System.Xml.XmlNodeReader $logXaml
    $lw = [Windows.Markup.XamlReader]::Load($lr)
    $lw.Owner = $window
    $script:ActiveLogBox = $lw.FindName('LogBox'); $script:ActiveLogWin = $lw
    $script:ActiveLogBox.Text = ($script:LogLines -join "`r`n")
    $script:ActiveLogBox.ScrollToEnd()
    $lw.FindName('CopyBtn').Add_Click({
        if ($script:ActiveLogBox) { [System.Windows.Clipboard]::SetText($script:ActiveLogBox.Text) }
    })
    $lw.FindName('CloseLogBtn').Add_Click({ if ($script:ActiveLogWin) { $script:ActiveLogWin.Close() } })
    $lw.ShowDialog() | Out-Null
}

# ==============================================================================
# Async Execution Engine (Runspace + DispatcherTimer)
# ==============================================================================
$script:ExecState = [hashtable]::Synchronized(@{
    Queue     = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))
    Done      = $false
    Progress  = 0
    Status    = ''
})
$script:ExecTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ExecTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:ActiveRunspace = $null
$script:ActivePS = $null
$script:ActiveAsync = $null

$script:ExecTimer.Add_Tick({
    while ($script:ExecState.Queue.Count -gt 0) {
        $msg = $script:ExecState.Queue.Dequeue()
        if ($msg.Log) { Add-AppLog $msg.Log $msg.Level }
        if ($msg.Status) { $c.StatusText.Text = $msg.Status }
        if ($null -ne $msg.Progress) {
            $barParent = $c.RunProgressFill.Parent
            $w = if ($barParent.ActualWidth -gt 0) { $barParent.ActualWidth } else { 200 }
            $c.RunProgressFill.Width = ($msg.Progress / 100.0) * $w
        }
    }
    if ($script:ExecState.Done) {
        $script:ExecTimer.Stop()
        try {
            if ($script:ActivePS) { $script:ActivePS.EndInvoke($script:ActiveAsync) | Out-Null; $script:ActivePS.Dispose() }
            if ($script:ActiveRunspace) { $script:ActiveRunspace.Close(); $script:ActiveRunspace.Dispose() }
        } catch {}
        $script:IsRunning = $false
        $c.RunBtn.IsEnabled = $true
        $c.ModeApplyBtn.IsEnabled = $true
        $c.ModeUndoBtn.IsEnabled = $true
        $c.FreeRamSideBtn.IsEnabled = $true
        Update-RamWidget
        $c.StatusText.Text = if ($script:ExecState.Status) { $script:ExecState.Status } else { T 'Done' }
        Play-DoneChime
    }
})

function Start-SelectedExecution {
    if ($script:IsRunning) { return }
    if ($script:SelectedIds.Count -eq 0) {
        $c.StatusText.Text = T 'NothingSelected'
        return
    }

    $ids = @($script:SelectedIds)
    $mode = $script:CurrentMode
    $doRestore = ([bool]$c.RestorePointChk.IsChecked -and $mode -eq 'apply')
    $tweaksPath = Join-Path $script:ScriptDir 'Tweaks.ps1'
    $appScript = $script:ScriptPath

    $script:IsRunning = $true
    $c.RunBtn.IsEnabled = $false
    $c.ModeApplyBtn.IsEnabled = $false
    $c.ModeUndoBtn.IsEnabled = $false
    $c.FreeRamSideBtn.IsEnabled = $false
    $c.RunProgressFill.Width = 0
    $c.StatusText.Text = T 'Running'

    $script:ExecState.Queue.Clear()
    $script:ExecState.Done = $false
    $script:ExecState.Status = ''

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('Sync', $script:ExecState)
    $rs.SessionStateProxy.SetVariable('Ids', $ids)
    $rs.SessionStateProxy.SetVariable('Mode', $mode)
    $rs.SessionStateProxy.SetVariable('DoRestore', $doRestore)
    $rs.SessionStateProxy.SetVariable('TweaksPath', $tweaksPath)
    $rs.SessionStateProxy.SetVariable('AppScript', $appScript)
    $rs.SessionStateProxy.SetVariable('CurLang', $script:CurrentLang)

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $null = $ps.AddScript({
        try {
            . $TweaksPath
            $total = $Ids.Count + $(if ($DoRestore) { 1 } else { 0 })
            $step = 0

            if ($DoRestore) {
                $Sync.Queue.Enqueue(@{ Status = $(if ($CurLang -eq 'ar') { 'جارٍ إنشاء نقطة استعادة...' } else { 'Creating restore point...' }); Progress = 2; Log = 'Creating System Restore Point...'; Level = 'INFO' })
                try {
                    $rpMsg = Invoke-RestorePointCreate
                    $Sync.Queue.Enqueue(@{ Log = $rpMsg; Level = 'OK' })
                } catch {
                    $Sync.Queue.Enqueue(@{ Log = "Restore point warning: $($_.Exception.Message)"; Level = 'WARN' })
                }
                $step++
            }

            $okCount = 0; $errCount = 0
            foreach ($id in $Ids) {
                $meta = $script:Tweaks | Where-Object { $_.Id -eq $id } | Select-Object -First 1
                $label = if ($meta) { if ($CurLang -eq 'ar') { $meta.NameAr } else { $meta.NameEn } } else { $id }
                $pct = [math]::Round(($step / [math]::Max(1, $total)) * 100)
                $Sync.Queue.Enqueue(@{ Status = "$label"; Progress = $pct; Log = "[$($Mode.ToUpper())] $id ($label)"; Level = 'INFO' })
                try {
                    $res = Invoke-AbdTweak -Id $id -Mode $Mode -AppScriptPath $AppScript
                    $Sync.Queue.Enqueue(@{ Log = "  -> $res"; Level = 'OK' })
                    $okCount++
                } catch {
                    $Sync.Queue.Enqueue(@{ Log = "  -> ERROR: $($_.Exception.Message)"; Level = 'ERR' })
                    $errCount++
                }
                $step++
            }

            $doneMsg = if ($CurLang -eq 'ar') { "اكتمل: $okCount نجح، $errCount أخطاء" } else { "Done: $okCount succeeded, $errCount errors" }
            $Sync.Queue.Enqueue(@{ Progress = 100; Status = $doneMsg; Log = $doneMsg; Level = 'INFO' })
            $Sync.Status = $doneMsg
        } catch {
            $Sync.Queue.Enqueue(@{ Log = "Fatal runner error: $($_.Exception.Message)"; Level = 'ERR' })
            $Sync.Status = "Error: $($_.Exception.Message)"
        } finally {
            $Sync.Done = $true
        }
    })

    $script:ActiveRunspace = $rs
    $script:ActivePS = $ps
    $script:ActiveAsync = $ps.BeginInvoke()
    $script:ExecTimer.Start()
}

# ==============================================================================
# Event Wiring
# ==============================================================================
function Switch-AppTheme([string]$NewTheme) {
    if ($NewTheme -eq $script:CurrentTheme) { return }
    $argsList = @('-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',"`"$($script:ScriptPath)`"",'-Lang',$script:CurrentLang,'-StartCat',$script:CurrentCat,'-Theme',$NewTheme)
    if (-not $script:IsAdmin) { $argsList += '-NoElevate' }
    Start-Process powershell.exe -ArgumentList ($argsList -join ' ')
    $window.Close()
}
$c.ThemePurpleBtn.Add_Click({ Switch-AppTheme 'purple' })
$c.ThemeBlueBtn.Add_Click({ Switch-AppTheme 'blue' })
$c.ThemeCrimsonBtn.Add_Click({ Switch-AppTheme 'crimson' })
$c.ThemeEmeraldBtn.Add_Click({ Switch-AppTheme 'emerald' })
$c.ThemeGoldBtn.Add_Click({ Switch-AppTheme 'gold' })
$c.SoundToggleBtn.Add_Click({
    $script:SoundEnabled = -not $script:SoundEnabled
    $c.SoundToggleBtn.Content = if ($script:SoundEnabled) { '🔊' } else { '🔇' }
    if ($script:SoundEnabled) { Play-DoneChime }
})
$activeThemeBtn = switch ($script:CurrentTheme) {
    'purple'  { $c.ThemePurpleBtn }
    'emerald' { $c.ThemeEmeraldBtn }
    'crimson' { $c.ThemeCrimsonBtn }
    'gold'    { $c.ThemeGoldBtn }
    default   { $c.ThemeBlueBtn }
}
$activeThemeBtn.ApplyTemplate() | Out-Null
$ring = $activeThemeBtn.Template.FindName('Ring', $activeThemeBtn)
if ($ring) { $ring.BorderBrush = [System.Windows.Media.Brushes]::White }

$c.CloseBtn.Add_Click({ $window.Close() })
$c.MinBtn.Add_Click({ $window.WindowState = 'Minimized' })
$c.TopBarDragArea.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ButtonState -eq 'Pressed') { $window.DragMove() } })
$c.BrandDragArea.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ButtonState -eq 'Pressed') { $window.DragMove() } })

$c.LangToggleBtn.Add_Click({
    $script:CurrentLang = if ($script:CurrentLang -eq 'ar') { 'en' } else { 'ar' }
    if ($script:AIChatItems.Count -eq 1 -and $script:AIChatItems[0].Role -eq 'ai') {
        $script:AIChatItems.Clear()
    }
    Apply-Language
})

$c.ModeApplyBtn.Add_Click({
    $script:CurrentMode = 'apply'
    Update-ModeVisuals
})
$c.ModeUndoBtn.Add_Click({
    $script:CurrentMode = 'undo'
    Update-ModeVisuals
})

$c.SelectRecBtn.Add_Click({
    $recs = $script:Tweaks | Where-Object { $_.Cat -eq $script:CurrentCat -and $_.Rec }
    foreach ($r in $recs) {
        $script:SelectedIds.Add($r.Id) | Out-Null
        if ($script:CardChecks.ContainsKey($r.Id)) {
            $script:CardChecks[$r.Id].IsChecked = $true
            Set-CardSelectedVisual $r.Id $true
        }
    }
    Update-RunCount
})

$c.ClearCatBtn.Add_Click({
    $items = $script:Tweaks | Where-Object { $_.Cat -eq $script:CurrentCat }
    foreach ($it in $items) {
        $script:SelectedIds.Remove($it.Id) | Out-Null
        if ($script:CardChecks.ContainsKey($it.Id)) {
            $script:CardChecks[$it.Id].IsChecked = $false
            Set-CardSelectedVisual $it.Id $false
        }
    }
    Update-RunCount
})

$c.FreeRamSideBtn.Add_Click({
    $msg = Invoke-FreeRam
    Add-AppLog $msg 'OK'
    $c.StatusText.Text = T 'FreeRamDone'
    Update-RamWidget
})

$c.SearchBox.Add_TextChanged({
    $script:SearchQuery = $c.SearchBox.Text
    $c.SearchPlaceholder.Visibility = if ([string]::IsNullOrEmpty($script:SearchQuery)) { 'Visible' } else { 'Collapsed' }
    if ($script:CurrentCat -ne 'presets') {
        $c.ContentHost.Children.Clear()
        Render-TweakListPage -CategoryId $script:CurrentCat
    }
})

$c.LogBtn.Add_Click({ Show-LogModal })
$c.RunBtn.Add_Click({ Start-SelectedExecution })

$window.Add_Loaded({
    Update-RamWidget
    Update-NetWidget
    Update-ModeVisuals
    $ramTimer.Start()

    if ($AutoScan) {
        Invoke-AIScanUI
    }

    if ($SmokeTest -or $ScreenshotPath) {
        $window.UpdateLayout()
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
        Start-Sleep -Milliseconds 350
        $window.UpdateLayout()

        if ($ScreenshotPath) {
            $w = [int][math]::Ceiling($window.ActualWidth)
            $h = [int][math]::Ceiling($window.ActualHeight)
            $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
            $rtb.Render($window)
            $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
            $fs = [System.IO.File]::Open($ScreenshotPath, [System.IO.FileMode]::Create)
            $enc.Save($fs)
            $fs.Close()
            Write-Host "Saved screenshot to $ScreenshotPath (${w}x${h})"
        }
        if ($SmokeTest) {
            Write-Host "SMOKE_TEST_OK | Categories=$($script:Categories.Count) | Presets=$($script:Presets.Count) | Tweaks=$($script:Tweaks.Count)"
            $window.Close()
        }
    }
})

$window.Add_Closed({
    $ramTimer.Stop()
    $script:ExecTimer.Stop()
})

Build-SidebarNav
Apply-Language
$null = $window.ShowDialog()
