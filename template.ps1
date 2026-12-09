<#
.SYNOPSIS
    AirPods для Windows __VERSION__: заряд, громкость с памятью и подключение AirPods одним нажатием.

.DESCRIPTION
    - Значок наушников в трее: кольцо заряда, точка «на телефоне» или «мало заряда».
    - Щелчок по значку: панель с зарядом левого, правого наушника и футляра, громкостью
      и кнопками «Подключить к ПК» / «Отдать телефону».
    - Громкость наушников запоминается: при подключении возвращается ваша, а не 100%.
    - Что сейчас играет (обложка, название, исполнитель) и кнопки ⏮ ⏯ ⏭.
    - Окно как на iPhone, когда рядом с ПК открывают футляр; уведомления при заряде 20% и 10%.
    - Ctrl+Alt+A: подключить к ПК или отдать телефону.
    - Выбор наушников в меню значка («Наушники»), заряд наушников других марок (если его сообщает Windows).
    - Пауза, когда вынули наушник; звук на колонки, когда сняли оба; звук без задержки; процент заряда на значке
      (каждое выключается в меню значка).

    Устанавливается как обычное приложение: меню «Пуск», автозапуск при входе в Windows
    (виден в «Диспетчере задач > Автозагрузка»), удаление через «Параметры > Приложения».
    Программа собирается из исходного кода прямо на этом компьютере встроенным компилятором
    .NET Framework. Права администратора не нужны.

    УСТАНОВКА / ОБНОВЛЕНИЕ (PowerShell в папке с этим файлом):
        powershell -ExecutionPolicy Bypass -File .\__SCRIPT_NAME__ -Install

    УДАЛЕНИЕ: «Параметры > Приложения > Установленные приложения > AirPods для Windows > Удалить»
    или:  powershell -ExecutionPolicy Bypass -File .\__SCRIPT_NAME__ -Uninstall

.PARAMETER DeviceName
    Часть имени наушников, как в «Параметры > Bluetooth и устройства». По умолчанию: AirPods.

.PARAMETER Install
    Собрать программу, зарегистрировать её как приложение и запустить.

.PARAMETER Hotkey
    Сочетание клавиш. По умолчанию: CTRL+ALT+A (CTRL/ALT/SHIFT/WIN + буква, цифра или F1-F24).

.PARAMETER Uninstall
    Удалить программу, ярлыки, автозапуск и настройки.
#>
param(
    [string]$DeviceName = 'AirPods',
    [switch]$Install,
    [string]$Hotkey = 'CTRL+ALT+A',
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

$AppName       = 'AirPods для Windows'
$AppVersion    = '__VERSION__'
$InstallDir    = Join-Path $env:LOCALAPPDATA 'ConnectAirPods'
$ExePath       = Join-Path $InstallDir 'ConnectAirPods.exe'
$SrcPath       = Join-Path $InstallDir 'ConnectAirPods.cs'
$IconPath      = Join-Path $InstallDir 'AirPods.ico'
$DesktopLink   = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Подключить AirPods.lnk'
$StartMenuLink = Join-Path ([Environment]::GetFolderPath('Programs')) 'AirPods для Windows.lnk'
$StartupDir    = [Environment]::GetFolderPath('Startup')
$OldStartup    = @((Join-Path $StartupDir 'AirPods в трее.lnk'), (Join-Path $StartupDir 'Подключить AirPods (сочетание клавиш).lnk'))
$SettingsKey   = 'HKCU:\Software\ConnectAirPods'
$RunKey        = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$ApprovedKey   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$UninstallKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ConnectAirPods'
$RunValue      = 'ConnectAirPods'

# ---------------------------------------------------------------------------
# Исходный код программы (C# 5, .NET Framework 4.x + Windows Runtime)
# ---------------------------------------------------------------------------
$Source = @'
__CSHARP_SOURCE__
'@

# Значок программы (.ico: 16-64 px и 256 px)
$IconBase64 = @'
__ICON_BASE64__
'@

function Stop-AirPodsApp {
    $procs = @(Get-Process -Name 'ConnectAirPods' -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) {
        $procs | Stop-Process -Force -ErrorAction SilentlyContinue
        $procs | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 300
}

# Освободить место под новый ConnectAirPods.exe. Если старый файл занят (например, его держит окно PowerShell,
# в котором ставили прошлую версию), Windows не даёт его удалить, но разрешает переименовать.
function Clear-ExeSlot {
    Get-ChildItem -LiteralPath $InstallDir -Filter 'ConnectAirPods.old-*.exe' -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $ExePath)) { return }
    try {
        Remove-Item -LiteralPath $ExePath -Force -ErrorAction Stop
    } catch {
        try {
            Rename-Item -LiteralPath $ExePath -NewName ('ConnectAirPods.old-' + (Get-Date -Format 'yyyyMMddHHmmss') + '.exe') -Force -ErrorAction Stop
            Write-Host '     старый файл программы был занят - переименовал его, он удалится при следующей установке' -ForegroundColor DarkGray
        } catch {
            throw 'Файл программы занят другим процессом. Закройте все окна PowerShell, откройте новое и запустите установку ещё раз.'
        }
    }
}

function New-AirPodsShortcut([string]$Path, [string]$Arguments, [string]$Description) {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    $lnk.TargetPath       = $ExePath
    $lnk.Arguments        = $Arguments
    $lnk.WorkingDirectory = $InstallDir
    $lnk.Description      = $Description
    $lnk.IconLocation     = "$ExePath,0"
    $lnk.Save()
}

function Set-RegValue([string]$Key, [string]$Name, $Value, [string]$Type = 'String') {
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key | Out-Null }   # без -Force: он стирает значения ключа
    New-ItemProperty -LiteralPath $Key -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# Путь к сборке .NET Framework, нужной компилятору для Windows Runtime (из GAC или папки .NET).
function Find-Reference([string]$FullName, [string]$FileName) {
    try {
        $asm = [Reflection.Assembly]::Load($FullName)
        if ($asm.Location -and (Test-Path -LiteralPath $asm.Location)) { return $asm.Location }
    } catch { }
    $runtimeDir = [Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
    $candidate = Join-Path $runtimeDir $FileName
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    $gac = Join-Path $env:windir 'Microsoft.NET\assembly\GAC_MSIL'
    $hit = Get-ChildItem -LiteralPath $gac -Filter $FileName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    return $null
}

function Invoke-Compiler([string[]]$Arguments) {
    $csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) { throw "Не найден компилятор C#: $csc" }
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $csc @Arguments 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    return New-Object PSObject -Property @{ Code = $code; Output = $output }
}

# Сборка со значком; если компилятор не примет значок - без него (программа от этого не меняется).
function Invoke-Build([string[]]$Extra) {
    $result = Invoke-Compiler ($script:common + $script:iconArg + $Extra)
    if ($result.Code -ne 0 -and $script:iconArg.Count -gt 0 -and $result.Output -match '(?i)\.ico\b|win32icon|icon file') {
        Write-Host '     значок не подошёл компилятору - собираю без него' -ForegroundColor DarkGray
        $script:iconArg = @()
        $result = Invoke-Compiler ($script:common + $Extra)
    }
    return $result
}

# ---------------------------------------------------------------------------
# Удаление
# ---------------------------------------------------------------------------
# версия из MSI обновляется и удаляется только через MSI (иначе две записи в «Установленных приложениях»)
if (Test-Path -LiteralPath (Join-Path $InstallDir 'setup\AirPodsSetup.exe')) {
    throw "$AppName уже установлена из MSI. Обновляйте её новым файлом .msi, а удаляйте в «Параметры > Приложения»."
}
if ($Uninstall) {
    Stop-AirPodsApp
    Remove-Item -LiteralPath (@($DesktopLink, $StartMenuLink) + $OldStartup) -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty -LiteralPath $RunKey -Name $RunValue -ErrorAction SilentlyContinue
    Remove-ItemProperty -LiteralPath $ApprovedKey -Name $RunValue -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $SettingsKey, $UninstallKey -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "$AppName удалена: программа, ярлыки, автозапуск и настройки." -ForegroundColor Green
    return
}

if (-not $Install) {
    Write-Host 'Установка или обновление:' -ForegroundColor Cyan
    Write-Host '    powershell -ExecutionPolicy Bypass -File .\__SCRIPT_NAME__ -Install'
    Write-Host 'Удаление: «Параметры > Приложения > Установленные приложения» или тот же запуск с -Uninstall.'
    return
}

# ---------------------------------------------------------------------------
# Установка / обновление
# ---------------------------------------------------------------------------
if ($PSVersionTable.PSEdition -eq 'Core') {
    throw 'Запустите установку через Windows PowerShell (powershell.exe), а не PowerShell 7 (pwsh).'
}

$wasInstalled = (Test-Path -LiteralPath $ExePath) -or (Test-Path -LiteralPath $SettingsKey)
Write-Host "$AppName $AppVersion`: установка" -ForegroundColor Cyan
Write-Host '1/4  Останавливаю старую версию ...'
Stop-AirPodsApp
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
Clear-ExeSlot
[IO.File]::WriteAllText($SrcPath, $Source, (New-Object Text.UTF8Encoding $true))
[IO.File]::WriteAllBytes($IconPath, [Convert]::FromBase64String(($IconBase64 -replace '\s', '')))

Write-Host '2/4  Собираю программу ...'
$common = @('/nologo', '/noconfig', '/target:winexe', '/optimize+', '/platform:anycpu', '/codepage:65001', "/out:$ExePath",
            '/r:System.dll', '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll')
$iconArg = @("/win32icon:$IconPath")

$winRefs = @()
$missing = @()
$facades = @(   # имя сборки, файл, обязательна ли
    @('System.Runtime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a', 'System.Runtime.dll', $true),
    @('System.Runtime.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089', 'System.Runtime.WindowsRuntime.dll', $false),
    @('System.Runtime.InteropServices.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a', 'System.Runtime.InteropServices.WindowsRuntime.dll', $true),
    @('System.ObjectModel, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a', 'System.ObjectModel.dll', $false),
    @('System.Threading.Tasks, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a', 'System.Threading.Tasks.dll', $false)
)
foreach ($f in $facades) {
    $path = Find-Reference $f[0] $f[1]
    if ($path) { $winRefs += "/r:$path" } elseif ($f[2]) { $missing += $f[1] }
}
$winmdDir = Join-Path $env:windir 'System32\WinMetadata'
$winmds = @(Get-ChildItem -LiteralPath $winmdDir -Filter '*.winmd' -ErrorAction SilentlyContinue)
foreach ($w in $winmds) { $winRefs += "/r:$($w.FullName)" }

$built = $false
$withBattery = $false
$firstErrors = $null
if ($winmds.Count -gt 0 -and $missing.Count -eq 0) {
    $result = Invoke-Build ($winRefs + @($SrcPath))
    if ($result.Code -eq 0 -and (Test-Path -LiteralPath $ExePath)) { $built = $true; $withBattery = $true }
    else { $firstErrors = $result.Output }
} else {
    $firstErrors = "Не найдены: " + (($missing + $(if ($winmds.Count -eq 0) { @("$winmdDir\*.winmd") } else { @() })) -join ', ')
}

if (-not $built) {
    Write-Warning 'Не удалось собрать часть, которая читает заряд по Bluetooth. Собираю без неё (трей, громкость, Ctrl+Alt+A и подключение будут работать).'
    Write-Host ($firstErrors.Trim() -split "`r?`n" | Select-Object -First 15 | Out-String) -ForegroundColor DarkYellow
    $result = Invoke-Build @('/define:NO_WINRT', $SrcPath)
    if ($result.Code -ne 0 -or -not (Test-Path -LiteralPath $ExePath)) {
        Write-Host $result.Output -ForegroundColor Red
        throw 'Сборка не удалась. Пришлите скриншот этого окна.'
    }
}
if ($withBattery) { Write-Host '     собрано полностью, с показом заряда' -ForegroundColor Green }

# Проверка: видит ли Windows наушники (не обязательна для установки)
try {
    [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($ExePath))   # из памяти: файл не блокируется
    $foundTitle = $null
    $link = [AirPodsConnect.Audio]::Probe($DeviceName, [ref]$foundTitle)
    if ($link -eq [AirPodsConnect.PcLink]::NotPaired) {
        Write-Warning "Не найдены сопряжённые наушники со словом '$DeviceName' в имени. Если имя другое - переустановите с параметром -DeviceName 'имя'."
    } elseif ($foundTitle) {
        $linkText = if ($link -eq [AirPodsConnect.PcLink]::Connected) { 'сейчас подключены к ПК' } else { 'сейчас не подключены к ПК' }
        Write-Host "     найдены: $foundTitle ($linkText)"
    }
} catch {
    Write-Host "     (проверку наушников пропускаю: $($_.Exception.Message))" -ForegroundColor DarkGray
}

Write-Host '3/4  Регистрирую приложение: меню «Пуск», автозапуск, «Установленные приложения» ...'
# имя наушников: только если указано явно или ещё не выбрано (выбор в меню «Наушники» не затирается)
$savedName = (Get-ItemProperty -LiteralPath $SettingsKey -Name 'DeviceName' -ErrorAction SilentlyContinue).DeviceName
if ($PSBoundParameters.ContainsKey('DeviceName') -or -not $savedName) { Set-RegValue $SettingsKey 'DeviceName' $DeviceName }
Set-RegValue $SettingsKey 'Hotkey' $Hotkey

# автозапуск через реестр (вместо ярлыка в папке «Автозагрузка» из версии 3); если его выключали в меню - не включаем
foreach ($p in $OldStartup) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
$autostartSetting = (Get-ItemProperty -LiteralPath $SettingsKey -Name 'Autostart' -ErrorAction SilentlyContinue).Autostart
$autostart = $autostartSetting -ne 0
if ($autostart) {
    Set-RegValue $RunKey $RunValue ('"' + $ExePath + '" /tray')
    Remove-ItemProperty -LiteralPath $ApprovedKey -Name $RunValue -ErrorAction SilentlyContinue
    Set-RegValue $SettingsKey 'Autostart' 1 'DWord'
}

New-AirPodsShortcut -Path $StartMenuLink -Arguments '' -Description 'Заряд, громкость и подключение AirPods'
New-AirPodsShortcut -Path $DesktopLink -Arguments '/connect' -Description "Подключить $DeviceName к этому компьютеру"

$sizeKb = [int][Math]::Ceiling(((Get-ChildItem -LiteralPath $InstallDir -File | Measure-Object -Property Length -Sum).Sum) / 1KB)
Set-RegValue $UninstallKey 'DisplayName' $AppName
Set-RegValue $UninstallKey 'DisplayVersion' $AppVersion
Set-RegValue $UninstallKey 'DisplayIcon' "$ExePath,0"
Set-RegValue $UninstallKey 'InstallLocation' $InstallDir
Set-RegValue $UninstallKey 'InstallDate' (Get-Date -Format 'yyyyMMdd')
Set-RegValue $UninstallKey 'UninstallString' ('"' + $ExePath + '" /uninstall')
Set-RegValue $UninstallKey 'EstimatedSize' $sizeKb 'DWord'
Set-RegValue $UninstallKey 'NoModify' 1 'DWord'
Set-RegValue $UninstallKey 'NoRepair' 1 'DWord'

Write-Host '4/4  Запускаю ...'
$welcome = if ($wasInstalled) { '/updated' } else { '/firstrun' }
Start-Process -FilePath $ExePath -ArgumentList @('/tray', $welcome)

Write-Host ''
Write-Host "Готово. $AppName $AppVersion установлена как приложение:" -ForegroundColor Green
Write-Host '  - значок наушников в трее у часов: щелчок - панель с зарядом, плеером и громкостью, правый щелчок - меню;'
Write-Host "  - меню «Пуск» > «$AppName»;"
if ($autostart) { Write-Host '  - запускается вместе с Windows (выключить: меню значка или «Диспетчер задач > Автозагрузка»);' }
else { Write-Host '  - автозапуск выключен (включить: правый щелчок по значку > «Запускать вместе с Windows»);' }
Write-Host '  - удалить: «Параметры > Приложения > Установленные приложения».'
Write-Host "$Hotkey - подключить к ПК или отдать телефону."
if (-not $withBattery) { Write-Host 'Заряд пока не показывается: пришлите скриншот предупреждения выше, я поправлю.' -ForegroundColor Yellow }
