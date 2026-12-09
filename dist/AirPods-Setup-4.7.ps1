<#
.SYNOPSIS
    AirPods для Windows 4.7: заряд, громкость с памятью и подключение AirPods одним нажатием.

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
        powershell -ExecutionPolicy Bypass -File .\AirPods-Setup-4.7.ps1 -Install

    УДАЛЕНИЕ: «Параметры > Приложения > Установленные приложения > AirPods для Windows > Удалить»
    или:  powershell -ExecutionPolicy Bypass -File .\AirPods-Setup-4.7.ps1 -Uninstall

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
$AppVersion    = '4.7'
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
// AirPods для Windows: значок в трее, заряд, громкость с памятью, что играет и кнопки ⏮ ⏯ ⏭, Ctrl+Alt+A,
// пауза, когда вынули наушник. https://github.com/jamshid-karimov/airpods-windows (MIT)
// Собирается встроенным в Windows компилятором C# 5 (.NET Framework 4.x).
#pragma warning disable 649, 169, 414, 67
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;
#if !NO_WINRT
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Media.Control;
using Windows.Security.Cryptography;
using Windows.Storage.Streams;
#endif

[assembly: System.Reflection.AssemblyTitle("AirPods для Windows")]
[assembly: System.Reflection.AssemblyProduct("AirPods для Windows")]
[assembly: System.Reflection.AssemblyDescription("Заряд, громкость и подключение AirPods одним нажатием")]
[assembly: System.Reflection.AssemblyVersion("4.7.0.0")]
[assembly: System.Reflection.AssemblyFileVersion("4.7.0.0")]
[assembly: System.Reflection.AssemblyInformationalVersion("4.7")]

namespace AirPodsConnect
{
    // ===================================================================== запуск
    public static class Program
    {
        [STAThread]
        public static int Main(string[] args)
        {
            Options o = Options.Parse(args, true);
            if (o.Uninstall) return Uninstaller.Run();
            if (o.Connect || o.Disconnect) return Audio.ConnectWithMessages(o.Name, o.Disconnect);
            return TrayApp.Run(o);
        }
    }

    public sealed class Options
    {
        public string Name = "AirPods";
        public string Hotkey = "CTRL+ALT+A";
        public bool Connect, Disconnect, Tray, ShowPanel, FirstRun, Updated, Uninstall;

        // ConnectAirPods.exe                   - открыть панель (и запустить значок в трее, если он ещё не запущен)
        // ConnectAirPods.exe /tray             - только значок в трее (автозапуск)
        // ConnectAirPods.exe /connect          - подключить один раз (ярлык на рабочем столе), /disconnect - отключить
        // ConnectAirPods.exe /uninstall        - удалить программу («Параметры > Приложения»)
        // Имя наушников и сочетание клавиш хранятся в реестре (их записывает установщик); параметры
        // «"часть имени"» и /hotkey:CTRL+ALT+A в командной строке важнее.
        public static Options Parse(string[] args, bool useSettings)
        {
            Options o = new Options();
            if (useSettings)
            {
                o.Name = NonEmpty(Settings.GetString("DeviceName", null), o.Name);
                o.Hotkey = NonEmpty(Settings.GetString("Hotkey", null), o.Hotkey);
            }
            bool named = false;
            foreach (string arg in args)
            {
                string a = arg.Trim();
                if (a.Length == 0) continue;
                if (a[0] != '/' && a[0] != '-') { o.Name = a; named = true; continue; }
                string flag = a.TrimStart('-', '/');
                if (Is(flag, "connect")) o.Connect = true;
                else if (Is(flag, "disconnect")) o.Disconnect = true;
                else if (Is(flag, "tray") || Is(flag, "listen")) o.Tray = true;
                else if (Is(flag, "show")) o.ShowPanel = true;
                else if (Is(flag, "firstrun")) o.FirstRun = true;
                else if (Is(flag, "updated")) o.Updated = true;
                else if (Is(flag, "uninstall")) o.Uninstall = true;
                else if (flag.StartsWith("hotkey:", StringComparison.OrdinalIgnoreCase)) o.Hotkey = flag.Substring(7);
            }
            // ярлык из версий 1-3 «ConnectAirPods.exe "AirPods"» - подключить один раз
            if (named && !o.Tray && !o.ShowPanel && !o.Disconnect && !o.Uninstall) o.Connect = true;
            if (!o.Tray && !o.Connect && !o.Disconnect && !o.Uninstall) o.ShowPanel = true;
            return o;
        }

        static bool Is(string flag, string name) { return flag.Equals(name, StringComparison.OrdinalIgnoreCase); }
        static string NonEmpty(string value, string fallback) { return string.IsNullOrEmpty(value) ? fallback : value; }
    }

    // ===================================================================== приложение: настройки, автозапуск, ярлыки, удаление
    public static class AppInfo
    {
        public const string Name = "AirPods для Windows";
        public const string Version = "4.7";
        public const string ShowEventName = @"Local\ConnectAirPods.Show";
        public const string QuitEventName = @"Local\ConnectAirPods.Quit";      // установщик просит закрыться перед обновлением

        public static string ExePath { get { return Application.ExecutablePath; } }

        public static string InstallDir
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ConnectAirPods"); }
        }
    }

    // HKCU\Software\ConnectAirPods
    public static class Settings
    {
        public const string KeyPath = @"Software\ConnectAirPods";

        static object Get(string name)
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(KeyPath))
                    return key == null ? null : key.GetValue(name);
            }
            catch (Exception) { return null; }
        }

        public static bool GetBool(string name, bool fallback) { object v = Get(name); return v is int ? (int)v != 0 : fallback; }
        public static int GetInt(string name, int fallback) { object v = Get(name); return v is int ? (int)v : fallback; }
        public static string GetString(string name, string fallback) { string s = Get(name) as string; return s ?? fallback; }

        public static void SetString(string name, string value)
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(KeyPath))
                    key.SetValue(name, value, RegistryValueKind.String);
            }
            catch (Exception ex) { Log.Write("Настройка " + name + ": " + ex.Message); }
        }

        public static void SetInt(string name, int value)
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(KeyPath))
                    key.SetValue(name, value, RegistryValueKind.DWord);
            }
            catch (Exception ex) { Log.Write("Настройка " + name + ": " + ex.Message); }
        }
    }

    // Автозапуск через HKCU\...\Run: так программа видна в «Диспетчер задач > Автозагрузка» и в «Параметры > Приложения > Автозагрузка».
    public static class Autostart
    {
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
        public const string ValueName = "ConnectAirPods";

        public static string Command(string exePath) { return "\"" + exePath + "\" /tray"; }

        public static bool IsEnabled()
        {
            try
            {
                using (RegistryKey run = Registry.CurrentUser.OpenSubKey(RunKey))
                    if (run == null || run.GetValue(ValueName) == null) return false;
                using (RegistryKey approved = Registry.CurrentUser.OpenSubKey(ApprovedKey))
                    return approved == null || !IsDisabledByUser(approved.GetValue(ValueName) as byte[]);
            }
            catch (Exception) { return false; }
        }

        // Если автозапуск выключили в Диспетчере задач, Windows пишет отметку в StartupApproved:
        // первый байт 02 или 06 - включено, 03 или 07 - выключено.
        public static bool IsDisabledByUser(byte[] approved)
        {
            return approved != null && approved.Length > 0 && (approved[0] & 1) != 0;
        }

        public static void Set(bool on, string exePath)
        {
            Remove();
            if (on)
            {
                try
                {
                    using (RegistryKey run = Registry.CurrentUser.CreateSubKey(RunKey))
                        run.SetValue(ValueName, Command(exePath), RegistryValueKind.String);
                }
                catch (Exception ex) { Log.Write("Автозапуск: " + ex.Message); }
            }
            Settings.SetInt("Autostart", on ? 1 : 0);
            Shortcuts.DeleteLegacyStartup();
        }

        public static void Remove()
        {
            try
            {
                using (RegistryKey run = Registry.CurrentUser.OpenSubKey(RunKey, true))
                    if (run != null) run.DeleteValue(ValueName, false);
                using (RegistryKey approved = Registry.CurrentUser.OpenSubKey(ApprovedKey, true))
                    if (approved != null) approved.DeleteValue(ValueName, false);
            }
            catch (Exception ex) { Log.Write("Автозапуск (удаление): " + ex.Message); }
        }
    }

    public static class Shortcuts
    {
        public const string StartMenuName = "AirPods для Windows.lnk";
        public const string DesktopName = "Подключить AirPods.lnk";
        static readonly string[] LegacyStartupNames = { "AirPods в трее.lnk", "Подключить AirPods (сочетание клавиш).lnk" };

        // Ярлыки автозагрузки из версий 2-3: теперь автозапуск идёт через реестр.
        public static void DeleteLegacyStartup()
        {
            string dir = Folder(Environment.SpecialFolder.Startup);
            if (dir == null) return;
            foreach (string name in LegacyStartupNames) TryDelete(Path.Combine(dir, name));
        }

        public static void DeleteAll()
        {
            DeleteLegacyStartup();
            string programs = Folder(Environment.SpecialFolder.Programs);
            if (programs != null) TryDelete(Path.Combine(programs, StartMenuName));
            string desktop = Folder(Environment.SpecialFolder.Desktop);
            if (desktop != null) TryDelete(Path.Combine(desktop, DesktopName));
        }

        static string Folder(Environment.SpecialFolder f)
        {
            try { string p = Environment.GetFolderPath(f); return string.IsNullOrEmpty(p) ? null : p; }
            catch (Exception) { return null; }
        }

        static void TryDelete(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch (Exception) { }
        }
    }

    // Удаление из «Параметры > Приложения > Установленные приложения» (UninstallString = "ConnectAirPods.exe" /uninstall).
    public static class Uninstaller
    {
        public const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ConnectAirPods";

        public static int Run()
        {
            const uint MB_YESNO = 0x4, MB_ICONQUESTION = 0x20, MB_ICONINFORMATION = 0x40, MB_ON_TOP = 0x10000 | 0x40000;
            if (Native.MessageBox(IntPtr.Zero,
                    "Удалить «" + AppInfo.Name + "»?\n\nБудут удалены программа, значок в трее, ярлыки, автозапуск и настройки. " +
                    "Сопряжение AirPods с компьютером не изменится.",
                    AppInfo.Name, MB_YESNO | MB_ICONQUESTION | MB_ON_TOP) != 6)      // 6 = IDYES
                return 1;

            int me = Process.GetCurrentProcess().Id;
            foreach (Process p in Process.GetProcessesByName("ConnectAirPods"))
            {
                if (p.Id == me) continue;
                try { p.Kill(); p.WaitForExit(3000); } catch (Exception) { }
            }
            Shortcuts.DeleteAll();
            Autostart.Remove();
            try { Registry.CurrentUser.DeleteSubKeyTree(Settings.KeyPath, false); } catch (Exception) { }
            try { Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false); } catch (Exception) { }

            Native.MessageBox(IntPtr.Zero, "Программа «" + AppInfo.Name + "» удалена.", AppInfo.Name, MB_ICONINFORMATION | MB_ON_TOP);
            ScheduleFolderRemoval();
            return 0;
        }

        // Запущенный exe не может удалить сам себя: папку удаляет cmd через 2 секунды после выхода программы.
        // Удаляется только своя папка %LOCALAPPDATA%\ConnectAirPods.
        static void ScheduleFolderRemoval()
        {
            try
            {
                string dir = Path.GetFullPath(Path.GetDirectoryName(AppInfo.ExePath)).TrimEnd('\\');
                string expected = Path.GetFullPath(AppInfo.InstallDir).TrimEnd('\\');
                if (!string.Equals(dir, expected, StringComparison.OrdinalIgnoreCase)) return;
                ProcessStartInfo psi = new ProcessStartInfo("cmd.exe", "/c ping 127.0.0.1 -n 3 >nul & rmdir /s /q \"" + dir + "\"");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                psi.WorkingDirectory = Path.GetTempPath();
                Process.Start(psi);
            }
            catch (Exception) { }
        }
    }

    public static class Hotkeys
    {
        public const uint MOD_ALT = 0x1, MOD_CONTROL = 0x2, MOD_SHIFT = 0x4, MOD_WIN = 0x8, MOD_NOREPEAT = 0x4000;

        public static bool Parse(string text, out uint modifiers, out uint vk)
        {
            modifiers = 0;
            vk = 0;
            foreach (string raw in text.Split('+'))
            {
                string part = raw.Trim().ToUpperInvariant();
                if (part.Length == 0) continue;
                if (part == "CTRL" || part == "CONTROL") modifiers |= MOD_CONTROL;
                else if (part == "ALT") modifiers |= MOD_ALT;
                else if (part == "SHIFT") modifiers |= MOD_SHIFT;
                else if (part == "WIN") modifiers |= MOD_WIN;
                else if (part.Length == 1 && ((part[0] >= 'A' && part[0] <= 'Z') || (part[0] >= '0' && part[0] <= '9'))) vk = part[0];
                else if (part.Length >= 2 && part[0] == 'F')
                {
                    int n;
                    if (!int.TryParse(part.Substring(1), out n) || n < 1 || n > 24) return false;
                    vk = (uint)(0x70 + n - 1);
                }
                else return false;
            }
            return vk != 0 && modifiers != 0;
        }

        public static string Pretty(string text)
        {
            StringBuilder sb = new StringBuilder();
            foreach (string raw in text.Split('+'))
            {
                string u = raw.Trim().ToUpperInvariant();
                if (u.Length == 0) continue;
                string nice = u == "CTRL" || u == "CONTROL" ? "Ctrl" : u == "ALT" ? "Alt" : u == "SHIFT" ? "Shift" : u == "WIN" ? "Win" : u;
                if (sb.Length > 0) sb.Append('+');
                sb.Append(nice);
            }
            return sb.ToString();
        }
    }

    public static class Log
    {
        static readonly object gate = new object();
        public static string FilePath;

        public static void Init()
        {
            try
            {
                string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ConnectAirPods");
                Directory.CreateDirectory(dir);
                FilePath = Path.Combine(dir, "log.txt");
                FileInfo fi = new FileInfo(FilePath);
                if (fi.Exists && fi.Length > 512 * 1024) fi.Delete();
            }
            catch (Exception) { FilePath = null; }
        }

        public static void Write(string message)
        {
            if (FilePath == null) return;
            lock (gate)
            {
                try { File.AppendAllText(FilePath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "  " + message + Environment.NewLine, Encoding.UTF8); }
                catch (Exception) { }
            }
        }
    }

    // Строки, которые Audio.Run пишет о подключении, - в журнал программы.
    public sealed class LogWriter : TextWriter
    {
        public override Encoding Encoding { get { return Encoding.UTF8; } }
        public override void WriteLine(string value) { Log.Write("  " + value); }
    }

    // ===================================================================== данные из Bluetooth-рекламы AirPods
    public sealed class PodsReport
    {
        public ushort Model;
        public int Rssi;
        public ulong Address;
        public int Left = -1, Right = -1, Case = -1;      // проценты, -1 = неизвестно
        public bool LeftCharging, RightCharging, CaseCharging;
        public bool LeftInEar, RightInEar, LeftInCase, RightInCase, BothInCase, LidOpen;

        public PodsReport Clone() { return (PodsReport)MemberwiseClone(); }
    }

    // Пакет Apple Continuity «Proximity Pairing» (тип 0x07, 27 байт после кода компании 0x004C).
    public static class ApplePacket
    {
        public const ushort AppleCompanyId = 0x004C;

        public static PodsReport Parse(byte[] d)
        {
            if (d == null || d.Length != 27 || d[0] != 0x07 || d[1] != 0x19) return null;
            PodsReport r = new PodsReport();
            r.Model = (ushort)(d[3] | (d[4] << 8));

            byte status = d[5];
            bool currInEar = (status & 0x02) != 0;
            bool bothInCase = (status & 0x04) != 0;
            bool otherInEar = (status & 0x08) != 0;
            bool fromLeft = (status & 0x20) != 0;     // пакет отправил левый наушник

            int curr = d[6] & 0x0F, other = (d[6] >> 4) & 0x0F, box = d[7] & 0x0F;
            bool currCharging = (d[7] & 0x10) != 0, otherCharging = (d[7] & 0x20) != 0;

            r.Left = Percent(fromLeft ? curr : other);
            r.Right = Percent(fromLeft ? other : curr);
            r.Case = Percent(box);
            r.LeftCharging = fromLeft ? currCharging : otherCharging;
            r.RightCharging = fromLeft ? otherCharging : currCharging;
            r.CaseCharging = (d[7] & 0x40) != 0;
            r.LeftInEar = !r.LeftCharging && (fromLeft ? currInEar : otherInEar);
            r.RightInEar = !r.RightCharging && (fromLeft ? otherInEar : currInEar);
            r.BothInCase = bothInCase;
            r.LidOpen = (d[8] & 0x08) == 0;
            r.LeftInCase = bothInCase || (r.LeftCharging && !r.LeftInEar);
            r.RightInCase = bothInCase || (r.RightCharging && !r.RightInEar);

            if (HasSingleBattery(r.Model))
            {
                int single = Percent(curr) >= 0 ? Percent(curr) : Percent(other);
                bool charging = Percent(curr) >= 0 ? currCharging : otherCharging;
                r.Left = r.Right = single;
                r.LeftCharging = r.RightCharging = charging;
                r.Case = -1;
                r.CaseCharging = false;
            }
            if (IsW1Beats(r.Model))
            {
                r.BothInCase = r.LidOpen = r.LeftInCase = r.RightInCase = false;
                r.LeftInEar = r.RightInEar = false;
            }
            return r;
        }

        static int Percent(int v) { return v <= 10 ? v * 10 : -1; }

        public static bool HasSingleBattery(ushort m)
        {
            return m == 0x200A || m == 0x201F || m == 0x202D || IsW1Beats(m);
        }

        static bool IsW1Beats(ushort m) { return m == 0x2003 || m == 0x2005 || m == 0x2006; }

        public static string ModelName(ushort m)
        {
            switch (m)
            {
                case 0x2002: return "AirPods 1";
                case 0x200F: return "AirPods 2";
                case 0x2013: return "AirPods 3";
                case 0x2019: return "AirPods 4";
                case 0x201B: return "AirPods 4 ANC";
                case 0x200E: return "AirPods Pro";
                case 0x2014: return "AirPods Pro 2";
                case 0x2024: return "AirPods Pro 2 USB-C";
                case 0x2027: return "AirPods Pro 3";
                case 0x200A: case 0x201F: case 0x202D: return "AirPods Max";
                default: return "0x" + m.ToString("X4");
            }
        }

        // Модель, у которой номер в Bluetooth (PID в Windows) точно совпадает с кодом в рекламе BLE: по ней можно отсеивать чужие.
        // AirPods Max (несколько кодов) и Beats не отсеиваем.
        public static bool FilterableModel(ushort m)
        {
            return m != 0x200A && m != 0x201F && m != 0x202D && !ModelName(m).StartsWith("0x", StringComparison.Ordinal);
        }
    }

    // Последний известный заряд наших AirPods. Обновляется, пока наушники подключены к ПК (значит, это точно наши),
    // и сохраняется между запусками. Нужен, чтобы отличать наши от чужих той же модели: заряд не может скакнуть.
    public sealed class PodsAnchor
    {
        public ushort Model;
        public int Left = -1, Right = -1;
        public DateTime Utc;

        public double AgeMinutes(DateTime nowUtc) { return Math.Max(0, (nowUtc - Utc).TotalMinutes); }

        // Могли ли наши наушники за прошедшее время прийти к такому заряду? Другая модель - нет (первые 30 минут).
        public bool Allows(PodsReport r, DateTime nowUtc)
        {
            double minutes = AgeMinutes(nowUtc);
            if (r.Model != Model) return minutes > 30;
            return Plausible(Left, r.Left, minutes) && Plausible(Right, r.Right, minutes);
        }

        // Разряд не быстрее 0,5% в минуту, заряд в футляре не быстрее 4% в минуту, плюс шаг рекламы 10%.
        public static bool Plausible(int was, int now, double minutes)
        {
            if (was < 0 || now < 0) return true;
            if (now <= was) return was - now <= PodsTracker.Slack + PodsTracker.DrainPerMinute * minutes;
            return now - was <= PodsTracker.Slack + PodsTracker.ChargePerMinute * minutes;
        }

        public string Serialize()
        {
            return Model + ";" + Left + ";" + Right + ";" + Utc.Ticks;
        }

        public static PodsAnchor Parse(string s)
        {
            if (string.IsNullOrEmpty(s)) return null;
            string[] p = s.Split(';');
            ushort model;
            int l, r;
            long ticks;
            if (p.Length != 4 || !ushort.TryParse(p[0], out model) || !int.TryParse(p[1], out l) || !int.TryParse(p[2], out r) ||
                !long.TryParse(p[3], out ticks) || ticks <= 0 || ticks > DateTime.MaxValue.Ticks)
                return null;
            PodsAnchor a = new PodsAnchor();
            a.Model = model;
            a.Left = l;
            a.Right = r;
            a.Utc = new DateTime(ticks, DateTimeKind.Utc);
            return a;
        }
    }

    // Выбирает «наши» AirPods среди всех пакетов вокруг (в офисе бывают чужие, даже той же модели) и сглаживает данные.
    // 1) Пока наши слышны, на другие не переключаемся, даже если их сигнал сильнее: чужие могут лежать на соседнем
    //    столе, а наши в ушах прикрыты головой (так и было: 6 переключений за 15 минут из-за чужих Л80 П30).
    // 2) Новый выбор («голосование» 2,5 с) - при запуске, при подключении к ПК и если наши замолчали на 30 с.
    //    При подключении к ПК предпочитаем наушники в ушах; невозможный скачок заряда относительно наших - штраф,
    //    а без подключения такие наушники не принимаются вовсе.
    // 3) Без подключения к ПК новые AirPods захватываются, только если рядом открыли футляр.
    // 4) Ошибку выбора исправляет «претендент»: если выбранные не в ушах, а другие 45 с подряд в ушах и намного ближе.
    public sealed class PodsTracker
    {
        public const int RssiFloorLinked = -80;
        public const int RssiFloorAlone = -65;
        public const double FreshSeconds = 30;
        public const double ElectionSeconds = 2.5;
        public const int Slack = 10;
        public const double DrainPerMinute = 0.5, ChargePerMinute = 4;
        public const double ChallengeSeconds = 45;
        public const int InEarBonus = 20, ImplausiblePenalty = 25;

        PodsReport current, lastAccepted;
        DateTime lastUtc = DateTime.MinValue, caseUtc = DateTime.MinValue, electionStart = DateTime.MinValue, inEarUtc = DateTime.MinValue;
        DateTime anchorSavedUtc = DateTime.MinValue;
        bool lidOpen, reelect, linked;
        double ourRssi;
        readonly Dictionary<ulong, DateTime> ours = new Dictionary<ulong, DateTime>();
        readonly List<int> leftHistory = new List<int>(), rightHistory = new List<int>();
        readonly List<PodsReport> ballot = new List<PodsReport>();

        // претендент: другие наушники, которые слышны вместо выбранных
        PodsReport challenger;
        DateTime challengerSince, challengerLast;
        int challengerCount, challengerInEar;
        double challengerRssi;

        public PodsAnchor Anchor;          // последний заряд наших (см. PodsAnchor)
        public bool AnchorChanged;         // сохранить Anchor (сбрасывает вызывающий)
        public ushort ExpectedModel;       // модель наших AirPods по данным Windows (0 - неизвестна)
        public string LastSwitchReason;

        // Счётчики для журнала (обнуляются снаружи).
        public int RejectedFar, RejectedModel, RejectedBattery, RejectedWeaker, RejectedPartial, RejectedStranger, RejectedImplausible, Switches, Elections;
        public readonly Dictionary<ulong, bool> SeenAddresses = new Dictionary<ulong, bool>();

        public bool LinkedToPc
        {
            get { return linked; }
            set { if (value && !linked) reelect = true; linked = value; }   // только что подключились к ПК: выбрать заново
        }

        public PodsReport Current { get { return current; } }
        public PodsReport LastAccepted { get { return lastAccepted; } }   // пакет, который принят последним (после выбора - выбранный)
        public DateTime LastUtc { get { return lastUtc; } }
        public DateTime CaseUtc { get { return caseUtc; } }
        public int OurRssi { get { return (int)Math.Round(ourRssi); } }

        public bool IsFresh(DateTime nowUtc)
        {
            return current != null && (nowUtc - lastUtc).TotalSeconds <= FreshSeconds;
        }

        public void ResetCounters()
        {
            RejectedFar = RejectedModel = RejectedBattery = RejectedWeaker = RejectedPartial = RejectedStranger = RejectedImplausible = Switches = Elections = 0;
            SeenAddresses.Clear();
        }

        public bool Offer(PodsReport r, DateTime nowUtc, out bool lidJustOpened)
        {
            lidJustOpened = false;
            Prune(nowUtc);
            SeenAddresses[r.Address] = true;
            if (ExpectedModel != 0 && r.Model != ExpectedModel) { RejectedModel++; return false; }   // другая модель - точно не наши
            bool known = ours.ContainsKey(r.Address);
            if (r.Rssi < (linked ? RssiFloorLinked : RssiFloorAlone) && !known) { RejectedFar++; return false; }

            bool fresh = IsFresh(nowUtc);
            bool caseOpenNearby = IsCaseOpen(r);
            bool newDevice;
            string reason = null;
            if (fresh && !reelect)
            {
                if (r.Model != current.Model) { RejectedModel++; return false; }
                if (Differs(current.Left, r.Left) || Differs(current.Right, r.Right))
                {
                    // другой заряд - другие наушники: пока выбранные слышны, не переключаемся
                    if (!Challenge(r, nowUtc)) { RejectedBattery++; return false; }
                    newDevice = true;
                    reason = "прежние давно не в ушах, а эти " + (int)ChallengeSeconds + " с в ушах и намного ближе";
                }
                else
                {
                    if (!known)
                    {
                        // новый адрес с тем же зарядом: второй наушник или смена адреса - если не стирает данные и не дальше наших
                        if ((current.Left >= 0 && r.Left < 0) || (current.Right >= 0 && r.Right < 0)) { RejectedPartial++; return false; }
                        if (r.Rssi < ourRssi - 12) { RejectedWeaker++; return false; }
                    }
                    newDevice = false;
                }
            }
            else
            {
                if (!linked && !known && !caseOpenNearby) { RejectedStranger++; return false; }
                if (linked && r.BothInCase && !r.LidOpen) { RejectedStranger++; return false; }   // из закрытого футляра к ПК не подключаются
                if (!linked && !known && Anchor != null && !Anchor.Allows(r, nowUtc)) { RejectedImplausible++; return false; }  // чужой футляр
                if (electionStart == DateTime.MinValue || (nowUtc - electionStart).TotalSeconds > 10)
                {
                    electionStart = nowUtc;
                    ballot.Clear();
                }
                ballot.Add(r);
                if ((nowUtc - electionStart).TotalSeconds < ElectionSeconds) return false;
                r = Elect(ballot, nowUtc);
                electionStart = DateTime.MinValue;
                ballot.Clear();
                reelect = false;
                Elections++;
                newDevice = current == null || current.Model != r.Model || Differs(current.Left, r.Left) || Differs(current.Right, r.Right);
                caseOpenNearby = IsCaseOpen(r);
                reason = linked ? "новый выбор при подключении к ПК или после тишины" : "открыли футляр рядом с ПК";
            }

            if (newDevice)
            {
                if (current != null) { Switches++; LastSwitchReason = reason; }
                ours.Clear();
                leftHistory.Clear();
                rightHistory.Clear();
                caseUtc = DateTime.MinValue;
                inEarUtc = DateTime.MinValue;
                challenger = null;
            }
            ourRssi = ours.Count == 0 ? r.Rssi : ourRssi * 0.8 + r.Rssi * 0.2;

            PodsReport merged = r.Clone();
            merged.Left = Smooth(leftHistory, r.Left);
            merged.Right = Smooth(rightHistory, r.Right);
            if (r.Case >= 0) caseUtc = nowUtc;
            else merged.Case = newDevice || current == null ? -1 : current.Case;
            if (r.LeftInEar || r.RightInEar) inEarUtc = nowUtc;

            if (caseOpenNearby && (!lidOpen || !fresh || newDevice)) lidJustOpened = true;
            lidOpen = caseOpenNearby;

            current = merged;
            lastAccepted = r;
            lastUtc = nowUtc;
            ours[r.Address] = nowUtc;
            if (linked) UpdateAnchor(merged, nowUtc);
            return true;
        }

        // Другие наушники вместо выбранных: переключиться, только если выбранные давно не в ушах (лежат),
        // а эти 45 с подряд в ушах и в среднем на 10 dB ближе. Так исправляется ошибка выбора, но лежащие рядом
        // чужие наушники никогда не перехватывают наши, которые в ушах.
        bool Challenge(PodsReport r, DateTime nowUtc)
        {
            if (!linked) return false;
            bool same = challenger != null && challenger.Model == r.Model && !Differs(challenger.Left, r.Left) &&
                        !Differs(challenger.Right, r.Right) && (nowUtc - challengerLast).TotalSeconds <= 10;
            if (!same)
            {
                challenger = r.Clone();
                challengerSince = nowUtc;
                challengerCount = challengerInEar = 0;
                challengerRssi = 0;
            }
            challengerLast = nowUtc;
            challengerCount++;
            if (r.LeftInEar || r.RightInEar) challengerInEar++;
            challengerRssi += r.Rssi;
            bool oursWorn = (nowUtc - inEarUtc).TotalSeconds < ChallengeSeconds;
            return !oursWorn &&
                   (nowUtc - challengerSince).TotalSeconds >= ChallengeSeconds &&
                   challengerCount >= 20 &&
                   challengerInEar >= challengerCount * 0.8 &&
                   challengerRssi / challengerCount >= ourRssi + 10;
        }

        // Anchor.Utc - когда наши последний раз были слышны; сохранять - при изменении заряда и раз в 5 минут.
        void UpdateAnchor(PodsReport m, DateTime nowUtc)
        {
            if (Anchor == null) Anchor = new PodsAnchor();
            bool changed = Anchor.Model != m.Model || (m.Left >= 0 && m.Left != Anchor.Left) || (m.Right >= 0 && m.Right != Anchor.Right);
            if (Anchor.Model != m.Model) Anchor.Left = Anchor.Right = -1;
            Anchor.Model = m.Model;
            if (m.Left >= 0) Anchor.Left = m.Left;
            if (m.Right >= 0) Anchor.Right = m.Right;
            Anchor.Utc = nowUtc;
            if (changed || (nowUtc - anchorSavedUtc).TotalMinutes >= 5)
            {
                AnchorChanged = true;
                anchorSavedUtc = nowUtc;
            }
        }

        static bool IsCaseOpen(PodsReport r)
        {
            return r.LidOpen && (r.BothInCase || r.LeftInCase || r.RightInCase);
        }

        // Группируем пакеты по устройствам (модель и согласованный заряд) и берём лучшее:
        // сигнал (dBm) + 20, если подключены к ПК и наушники в ушах, - 25, если заряд не похож на наш.
        PodsReport Elect(List<PodsReport> candidates, DateTime nowUtc)
        {
            List<List<PodsReport>> groups = new List<List<PodsReport>>();
            foreach (PodsReport c in candidates)
            {
                List<PodsReport> home = null;
                foreach (List<PodsReport> g in groups)
                    if (g[0].Model == c.Model && !Differs(g[0].Left, c.Left) && !Differs(g[0].Right, c.Right)) { home = g; break; }
                if (home == null) { home = new List<PodsReport>(); groups.Add(home); }
                home.Add(c);
            }
            List<PodsReport> best = null;
            double bestScore = double.MinValue;
            foreach (List<PodsReport> g in groups)
            {
                double score = Score(g, nowUtc);
                if (score > bestScore) { bestScore = score; best = g; }
            }
            return best[best.Count - 1];
        }

        double Score(List<PodsReport> g, DateTime nowUtc)
        {
            double sum = 0;
            bool inEar = false;
            foreach (PodsReport c in g)
            {
                sum += c.Rssi;
                inEar |= c.LeftInEar || c.RightInEar;
            }
            double score = sum / g.Count;
            if (linked && inEar) score += InEarBonus;
            if (Anchor != null && !Anchor.Allows(g[g.Count - 1], nowUtc)) score -= ImplausiblePenalty;
            return score;
        }

        // Медиана трёх последних значений: одиночный выброс не меняет показания.
        static int Smooth(List<int> history, int value)
        {
            if (value >= 0)
            {
                history.Add(value);
                if (history.Count > 3) history.RemoveAt(0);
            }
            if (history.Count == 0) return -1;
            if (history.Count < 3) return history[history.Count - 1];
            int[] sorted = history.ToArray();
            Array.Sort(sorted);
            return sorted[1];
        }

        static bool Differs(int x, int y) { return x >= 0 && y >= 0 && Math.Abs(x - y) > 10; }

        void Prune(DateTime nowUtc)
        {
            if (ours.Count == 0) return;
            List<ulong> old = null;
            foreach (KeyValuePair<ulong, DateTime> kv in ours)
                if ((nowUtc - kv.Value).TotalSeconds > 120)
                {
                    if (old == null) old = new List<ulong>();
                    old.Add(kv.Key);
                }
            if (old != null) foreach (ulong a in old) ours.Remove(a);
        }
    }

    [Flags]
    public enum EarActions { None = 0, Pause = 1, Resume = 2, ToSpeakers = 4, ToHeadphones = 8 }

    // Датчик «в ухе» (из рекламы AirPods): вынули наушник - пауза, вставили обратно - музыка продолжается;
    // сняли оба - звук уходит на колонки ПК, надели - возвращается в наушники. Как на iPhone: после того как
    // сняли оба, музыка сама не включается. Здесь только решения - команды плееру и Windows отдаёт вызывающий.
    public sealed class EarGuard
    {
        public const int ConfirmReports = 2;       // состояние должно повториться в двух пакетах подряд (дребезг)
        public const double GraceSeconds = 2;      // после нашей паузы плеер ещё мгновение считается играющим
        public const double AddressHoldSeconds = 8; // столько молчит «наш» адрес, прежде чем поверим другому

        public bool PauseEnabled = true, SpeakersEnabled = true;
        public int Count = -1;                     // сколько наушников в ушах; -1 - ещё не знаем
        public bool Left, Right;
        public bool PausedByUs;                    // паузу поставили мы - можно продолжить, когда наушник вернут
        public int OutSides;                       // что вынуто при нашей паузе: 1 - левый, 2 - правый, 3 - оба
        public DateTime PausedUtc;
        bool candLeft, candRight;
        int candCount;
        ulong address;
        DateTime addressUtc;

        public bool Known { get { return Count >= 0; } }

        // Слушаем один адрес Bluetooth. В офисе рядом могут быть такие же AirPods с таким же зарядом: если их пакеты
        // перемешаются с нашими, музыка вставала бы на паузу, когда наушник вынимает сосед. Адрес у AirPods меняется
        // раз в несколько минут, поэтому другому адресу верим, только когда прежний замолчал.
        public bool Accepts(ulong from, DateTime nowUtc)
        {
            if (from != address)
            {
                if (address != 0 && (nowUtc - addressUtc).TotalSeconds < AddressHoldSeconds) return false;
                address = from;
                candCount = 0;
            }
            addressUtc = nowUtc;
            return true;
        }

        // Связь с ПК пропала, наушники сменились или данных давно нет: начинаем с чистого листа.
        public void Reset()
        {
            Count = -1;
            Left = Right = PausedByUs = false;
            OutSides = 0;
            candCount = 0;
            address = 0;
        }

        // Пользователь сам включил музыку - больше её не трогаем.
        public void NoteMedia(bool playing, DateTime nowUtc)
        {
            if (PausedByUs && playing && (nowUtc - PausedUtc).TotalSeconds > GraceSeconds) { PausedByUs = false; OutSides = 0; }
        }

        // playingHere - плеер играет и звук идёт в эти наушники; onSpeakers - звук сейчас на колонках по нашей команде.
        public EarActions Offer(bool left, bool right, bool playingHere, bool onSpeakers, DateTime nowUtc)
        {
            if (Count >= 0 && left == Left && right == Right) { candCount = 0; return EarActions.None; }
            if (candCount > 0 && left == candLeft && right == candRight) candCount++;
            else { candLeft = left; candRight = right; candCount = 1; }
            if (candCount < ConfirmReports) return EarActions.None;
            candCount = 0;

            int prev = Count;
            Left = left;
            Right = right;
            Count = (left ? 1 : 0) + (right ? 1 : 0);
            EarActions a = EarActions.None;
            if (prev < 0)
            {
                // первое наблюдение: музыку не трогаем; если звук остался на колонках с прошлого раза, а наушники надеты - вернуть
                if (Count > 0 && onSpeakers) a |= EarActions.ToHeadphones;
                return a;
            }
            if (Count < prev)
            {
                if (PauseEnabled && playingHere)
                {
                    a |= EarActions.Pause;
                    PausedByUs = true;
                    PausedUtc = nowUtc;
                }
                if (PausedByUs) OutSides = (left ? 0 : 1) | (right ? 0 : 2);
                if (Count == 0 && SpeakersEnabled && !onSpeakers) a |= EarActions.ToSpeakers;
            }
            else if (Count > prev)
            {
                if (onSpeakers) a |= EarActions.ToHeadphones;
                if (PausedByUs)
                {
                    if (prev > 0 && Count == 2 && !playingHere) a |= EarActions.Resume;     // вернули вынутый наушник
                    if (prev == 0 || Count == 2) { PausedByUs = false; OutSides = 0; }      // после «сняли оба» сама не включается
                }
            }
            else if (PausedByUs) OutSides = (left ? 0 : 1) | (right ? 0 : 2);               // поменяли один на другой
            return a;
        }
    }

#if !NO_WINRT
    // Слушает Bluetooth LE-рекламу Apple (только пакеты AirPods) через Windows Runtime API.
    sealed class BleScanner : IDisposable
    {
        BluetoothLEAdvertisementWatcher watcher;
        System.Threading.Timer restartTimer;
        volatile bool disposed;
        string lastStatus;

        public event Action<PodsReport> Report;
        public event Action<string> StatusChanged;

        public void Start()
        {
            StartWatcher();
        }

        void StartWatcher()
        {
            if (disposed) return;
            try
            {
                BluetoothLEAdvertisementWatcher w = new BluetoothLEAdvertisementWatcher();
                w.ScanningMode = BluetoothLEScanningMode.Passive;
                // Тип 0xFF (данные производителя), начинается с 4C 00 (Apple) 07 19 (Proximity Pairing).
                w.AdvertisementFilter.BytePatterns.Add(new BluetoothLEAdvertisementBytePattern(0xFF, 0, ToBuffer(new byte[] { 0x4C, 0x00, 0x07, 0x19 })));
                w.Received += OnReceived;
                w.Stopped += OnStopped;
                watcher = w;
                w.Start();
                Raise("сканирование Bluetooth LE запущено");
            }
            catch (Exception ex)
            {
                Raise("не удалось запустить сканирование: " + ex.Message);
                ScheduleRestart();
            }
        }

        void OnReceived(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementReceivedEventArgs args)
        {
            try
            {
                foreach (BluetoothLEManufacturerData md in args.Advertisement.GetManufacturerDataByCompanyId(ApplePacket.AppleCompanyId))
                {
                    PodsReport r = ApplePacket.Parse(ToBytes(md.Data));
                    if (r == null) continue;
                    r.Rssi = args.RawSignalStrengthInDBm;
                    r.Address = args.BluetoothAddress;
                    Action<PodsReport> h = Report;
                    if (h != null) h(r);
                }
            }
            catch (Exception ex)
            {
                Log.Write("BLE: ошибка разбора пакета: " + ex.Message);
            }
        }

        // byte[] <-> IBuffer средствами самой Windows (CryptographicBuffer): эти типы описаны в тех же файлах
        // Windows, что и Bluetooth API, поэтому компилятор не видит «два разных IBuffer».
        static IBuffer ToBuffer(byte[] bytes)
        {
            return CryptographicBuffer.CreateFromByteArray(bytes);
        }

        static byte[] ToBytes(IBuffer buffer)
        {
            if (buffer == null || buffer.Length == 0) return null;
            byte[] bytes;
            CryptographicBuffer.CopyToByteArray(buffer, out bytes);
            return bytes;
        }

        void OnStopped(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementWatcherStoppedEventArgs args)
        {
            if (disposed) return;
            Raise("сканирование остановлено: " + args.Error);
            ScheduleRestart();
        }

        void ScheduleRestart()
        {
            if (disposed) return;
            if (restartTimer == null) restartTimer = new System.Threading.Timer(_ => StartWatcher(), null, 15000, Timeout.Infinite);
            else restartTimer.Change(15000, Timeout.Infinite);
        }

        void Raise(string status)
        {
            if (status == lastStatus) return;
            lastStatus = status;
            Log.Write("BLE: " + status);
            Action<string> h = StatusChanged;
            if (h != null) h(status);
        }

        public void Dispose()
        {
            disposed = true;
            try { if (watcher != null) watcher.Stop(); } catch (Exception) { }
            if (restartTimer != null) restartTimer.Dispose();
        }
    }
#endif

    // ===================================================================== состояние для отображения
    // ===================================================================== что играет и кнопки ⏮ ⏯ ⏭
    // То же, что делают нажатия на ножку AirPods и мультимедийные клавиши: Windows передаёт команду
    // текущему плееру (Spotify, YouTube в браузере, Медиаплеер и т.д.).
    public sealed class MediaInfo
    {
        public bool Available;          // Windows сообщает, что играет (иначе кнопки работают как мультимедийные клавиши)
        public bool HasSession;         // какой-то плеер открыт (играет или на паузе)
        public string App, Title, Artist;
        public string AppId;            // AppUserModelId программы - чтобы открыть её по щелчку
        public bool Playing;
        public bool CanPrevious = true, CanNext = true, CanPlayPause = true;
        public Bitmap Artwork;          // обложка или кадр видео (может не быть)
        public int Seq;

        // ход трека: позиция на момент PositionUtc; пока играет, идёт со скоростью Rate
        public bool HasTimeline, CanSeek;
        public TimeSpan Start, Position, Duration;
        public DateTime PositionUtc;
        public double Rate = 1;

        public TimeSpan PositionAt(DateTime nowUtc)
        {
            if (!HasTimeline) return TimeSpan.Zero;
            TimeSpan p = Position;
            if (Playing && PositionUtc != DateTime.MinValue && nowUtc > PositionUtc)
                p += TimeSpan.FromMilliseconds((nowUtc - PositionUtc).TotalMilliseconds * (Rate > 0 ? Rate : 1));
            if (p < TimeSpan.Zero) p = TimeSpan.Zero;
            if (Duration > TimeSpan.Zero && p > Duration) p = Duration;
            return p;
        }

        public double FractionAt(DateTime nowUtc)
        {
            return HasTimeline && Duration.Ticks > 0 ? PositionAt(nowUtc).Ticks / (double)Duration.Ticks : 0;
        }

        // 0:07, 3:45, 1:02:03
        public static string FormatTime(TimeSpan t)
        {
            long s = (long)Math.Floor(t.TotalSeconds);
            if (s < 0) s = 0;
            if (s >= 3600) return string.Format("{0}:{1:00}:{2:00}", s / 3600, s / 60 % 60, s % 60);
            return string.Format("{0}:{1:00}", s / 60, s % 60);
        }

        public string Key { get { return App + "|" + Title + "|" + Artist; } }
        public MediaInfo Clone() { return (MediaInfo)MemberwiseClone(); }

        public string Line1()
        {
            if (!Available) return "Музыка и видео";
            if (!HasSession) return "Ничего не играет";
            if (!string.IsNullOrEmpty(Title)) return Title;
            return string.IsNullOrEmpty(App) ? "Воспроизведение" : App;
        }

        public string Line2()
        {
            if (!Available) return "Как медиаклавиши";
            if (!HasSession) return "Включите музыку";
            bool titled = !string.IsNullOrEmpty(Title);
            string artist = string.IsNullOrEmpty(Artist) ? null : Artist;
            string app = titled ? App : null;
            if (artist != null && !string.IsNullOrEmpty(app)) return artist + " · " + app;
            return artist ?? app ?? "";
        }

        // «Spotify.exe» -> «Spotify», «MSEdge» -> «Edge», «Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic» -> «Медиаплеер»
        static readonly string[,] KnownApps =
        {
            // сначала более точные совпадения
            { "yandex.music", "Яндекс Музыка" }, { "yandexmusic", "Яндекс Музыка" }, { "zunemusic", "Медиаплеер" }, { "zunevideo", "Кино и ТВ" },
            { "applemusic", "Apple Music" }, { "spotify", "Spotify" }, { "msedge", "Edge" }, { "chrome", "Chrome" }, { "firefox", "Firefox" },
            { "yandex", "Яндекс Браузер" }, { "opera", "Opera" }, { "brave", "Brave" }, { "vivaldi", "Vivaldi" }, { "telegram", "Telegram" },
            { "vlc", "VLC" }, { "itunes", "iTunes" }, { "teams", "Teams" }
        };

        public static string AppName(string aumid)
        {
            if (string.IsNullOrEmpty(aumid)) return null;
            string a = aumid.ToLowerInvariant();
            for (int i = 0; i < KnownApps.GetLength(0); i++)
                if (a.Contains(KnownApps[i, 0])) return KnownApps[i, 1];
            string s = aumid;
            int bang = s.IndexOf('!');
            if (bang > 0) s = s.Substring(0, bang);                   // приложение из Store: «Издатель.Программа_хеш!App»
            int slash = Math.Max(s.LastIndexOf('\\'), s.LastIndexOf('/'));
            if (slash >= 0) s = s.Substring(slash + 1);
            if (s.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) s = s.Substring(0, s.Length - 4);
            int us = s.IndexOf('_');
            if (us > 0) s = s.Substring(0, us);
            if (s.Length == 16 && IsHex(s)) return "Браузер";      // так Windows называет Firefox и некоторые другие программы
            int dot = s.LastIndexOf('.');
            if (dot >= 0 && dot < s.Length - 1) s = s.Substring(dot + 1);
            return s.Length == 0 ? null : char.ToUpperInvariant(s[0]) + s.Substring(1);
        }

        static bool IsHex(string s)
        {
            foreach (char c in s) if (!Uri.IsHexDigit(c)) return false;
            return true;
        }

        // Обложку уменьшаем до 96 px по короткой стороне: для значка 40×40 хватает с запасом и для 200% масштаба.
        public static Bitmap DecodeArtwork(byte[] bytes)
        {
            if (bytes == null || bytes.Length == 0) return null;
            try
            {
                using (MemoryStream ms = new MemoryStream(bytes))
                using (Image img = Image.FromStream(ms))
                {
                    double scale = 96.0 / Math.Min(img.Width, img.Height);
                    if (scale > 1) scale = 1;
                    int w = Math.Max(1, (int)Math.Round(img.Width * scale)), h = Math.Max(1, (int)Math.Round(img.Height * scale));
                    Bitmap bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
                    using (Graphics g = Graphics.FromImage(bmp))
                    {
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.DrawImage(img, new Rectangle(0, 0, w, h));
                    }
                    return bmp;
                }
            }
            catch (Exception) { return null; }
        }
    }

    public static class MediaKeys
    {
        public const byte Next = 0xB0, Previous = 0xB1, PlayPause = 0xB3;

        public static void Send(byte vk)
        {
            try
            {
                Native.keybd_event(vk, 0, 0x1, UIntPtr.Zero);          // KEYEVENTF_EXTENDEDKEY
                Native.keybd_event(vk, 0, 0x1 | 0x2, UIntPtr.Zero);    // + KEYEVENTF_KEYUP
            }
            catch (Exception ex) { Log.Write("Медиа-клавиша: " + ex.Message); }
        }
    }

#if NO_WINRT
    public sealed class MediaController : IDisposable
    {
        public event Action<MediaInfo> Changed;
        public void Start()
        {
            Action<MediaInfo> h = Changed;
            if (h != null) h(new MediaInfo());
        }
        public void TogglePlayPause() { MediaKeys.Send(MediaKeys.PlayPause); }
        public void Pause() { }
        public void Play() { }
        public void Next() { MediaKeys.Send(MediaKeys.Next); }
        public void Previous() { MediaKeys.Send(MediaKeys.Previous); }
        public void Seek(TimeSpan position) { }
        public void Dispose() { }
    }
#else
    // Текущий плеер Windows (GlobalSystemMediaTransportControls, Windows 10 1809+). События приходят из фоновых потоков.
    public sealed class MediaController : IDisposable
    {
        readonly object gate = new object();
        readonly Windows.Foundation.TypedEventHandler<GlobalSystemMediaTransportControlsSessionManager, CurrentSessionChangedEventArgs> onCurrent;
        readonly Windows.Foundation.TypedEventHandler<GlobalSystemMediaTransportControlsSessionManager, SessionsChangedEventArgs> onSessions;
        readonly Windows.Foundation.TypedEventHandler<GlobalSystemMediaTransportControlsSession, MediaPropertiesChangedEventArgs> onProps;
        readonly Windows.Foundation.TypedEventHandler<GlobalSystemMediaTransportControlsSession, PlaybackInfoChangedEventArgs> onPlayback;
        readonly Windows.Foundation.TypedEventHandler<GlobalSystemMediaTransportControlsSession, TimelinePropertiesChangedEventArgs> onTimeline;
        GlobalSystemMediaTransportControlsSessionManager manager;
        GlobalSystemMediaTransportControlsSession session;
        MediaInfo lastInfo;
        string artKey;
        Bitmap art;
        int generation, seq, artLoadSeq;
        bool disposed;

        public event Action<MediaInfo> Changed;

        public MediaController()
        {
            onCurrent = delegate { Attach(); };
            onSessions = delegate { Attach(); };
            onProps = delegate { Refresh(true); };          // новое название или обложка: обложку загрузить заново
            onPlayback = delegate { Refresh(false); };
            onTimeline = delegate { RefreshTimeline(); };
        }

        public void Start()
        {
            Windows.Foundation.IAsyncOperation<GlobalSystemMediaTransportControlsSessionManager> op = GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            op.Completed = delegate(Windows.Foundation.IAsyncOperation<GlobalSystemMediaTransportControlsSessionManager> o, Windows.Foundation.AsyncStatus st)
            {
                try
                {
                    if (st != Windows.Foundation.AsyncStatus.Completed) { Log.Write("Медиа: Windows не дала доступ к плееру (" + st + ")"); return; }
                    GlobalSystemMediaTransportControlsSessionManager m = o.GetResults();
                    lock (gate) { if (disposed || m == null) return; manager = m; }
                    m.CurrentSessionChanged += onCurrent;
                    m.SessionsChanged += onSessions;
                    Attach();
                }
                catch (Exception ex) { Log.Write("Медиа: " + ex.Message); }
            };
        }

        void Attach()
        {
            try
            {
                GlobalSystemMediaTransportControlsSessionManager m;
                lock (gate) { if (disposed) return; m = manager; }
                if (m == null) return;
                GlobalSystemMediaTransportControlsSession s = m.GetCurrentSession();
                GlobalSystemMediaTransportControlsSession old = null;
                bool changed;
                lock (gate)
                {
                    if (disposed) return;
                    changed = !ReferenceEquals(s, session);
                    if (changed) { old = session; session = s; }
                }
                if (changed)
                {
                    if (old != null) Unsubscribe(old);
                    if (s != null)
                    {
                        s.MediaPropertiesChanged += onProps;
                        s.PlaybackInfoChanged += onPlayback;
                        s.TimelinePropertiesChanged += onTimeline;
                    }
                    Log.Write("Медиа: " + (s == null ? "ничего не воспроизводится" : "текущий плеер - " + MediaInfo.AppName(s.SourceAppUserModelId)));
                }
                Refresh(changed);
            }
            catch (Exception ex) { Log.Write("Медиа: " + ex.Message); }
        }

        void Unsubscribe(GlobalSystemMediaTransportControlsSession s)
        {
            try { s.MediaPropertiesChanged -= onProps; } catch (Exception) { }
            try { s.PlaybackInfoChanged -= onPlayback; } catch (Exception) { }
            try { s.TimelinePropertiesChanged -= onTimeline; } catch (Exception) { }
        }

        // reloadArt: плеер сообщил новые данные трека - обложку загрузить заново, даже если трек тот же.
        // (Chrome сначала присылает свой значок, а настоящую обложку - чуть позже, когда скачает.)
        void Refresh(bool reloadArt)
        {
            try
            {
                GlobalSystemMediaTransportControlsSession s;
                int gen;
                lock (gate) { if (disposed) return; s = session; gen = ++generation; }
                MediaInfo info = new MediaInfo();
                info.Available = true;
                if (s == null) { Publish(info); return; }
                info.HasSession = true;
                info.AppId = s.SourceAppUserModelId;
                info.App = MediaInfo.AppName(info.AppId);
                GlobalSystemMediaTransportControlsSessionPlaybackInfo pb = s.GetPlaybackInfo();
                if (pb != null)
                {
                    info.Playing = pb.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
                    GlobalSystemMediaTransportControlsSessionPlaybackControls c = pb.Controls;
                    if (c != null)
                    {
                        info.CanPrevious = c.IsPreviousEnabled;
                        info.CanNext = c.IsNextEnabled;
                        info.CanPlayPause = c.IsPlayPauseToggleEnabled || c.IsPlayEnabled || c.IsPauseEnabled;
                        info.CanSeek = c.IsPlaybackPositionEnabled;
                    }
                    double? rate = pb.PlaybackRate;
                    info.Rate = rate.HasValue && rate.Value > 0 ? rate.Value : 1;
                }
                ReadTimeline(s, info);
                info.CanSeek = info.CanSeek && info.HasTimeline;
                Windows.Foundation.IAsyncOperation<GlobalSystemMediaTransportControlsSessionMediaProperties> op = s.TryGetMediaPropertiesAsync();
                op.Completed = delegate(Windows.Foundation.IAsyncOperation<GlobalSystemMediaTransportControlsSessionMediaProperties> o, Windows.Foundation.AsyncStatus st)
                {
                    IRandomAccessStreamReference thumb = null;
                    try
                    {
                        if (st == Windows.Foundation.AsyncStatus.Completed)
                        {
                            GlobalSystemMediaTransportControlsSessionMediaProperties p = o.GetResults();
                            if (p != null) { info.Title = p.Title; info.Artist = p.Artist; thumb = p.Thumbnail; }
                        }
                    }
                    catch (Exception ex) { Log.Write("Медиа (название): " + ex.Message); }
                    string key = info.Key;
                    int loadSeq = 0;
                    lock (gate)
                    {
                        if (disposed || gen != generation) return;            // уже есть данные новее
                        if (key == artKey) info.Artwork = art;                // пока грузится новая - показываем прежнюю
                        if (thumb != null && (key != artKey || reloadArt)) loadSeq = ++artLoadSeq;
                    }
                    Publish(info);
                    if (loadSeq != 0) LoadArtwork(thumb, key, loadSeq);
                };
            }
            catch (Exception ex) { Log.Write("Медиа: " + ex.Message); }
        }

        // Обложка: поток -> байты -> картинка. Любая ошибка - просто без обложки.
        void LoadArtwork(IRandomAccessStreamReference thumb, string key, int loadSeq)
        {
            try
            {
                Windows.Foundation.IAsyncOperation<IRandomAccessStreamWithContentType> open = thumb.OpenReadAsync();
                open.Completed = delegate(Windows.Foundation.IAsyncOperation<IRandomAccessStreamWithContentType> o, Windows.Foundation.AsyncStatus st)
                {
                    IRandomAccessStreamWithContentType stream = null;
                    try
                    {
                        if (st != Windows.Foundation.AsyncStatus.Completed) { ArtworkDone(key, loadSeq, null); return; }
                        stream = o.GetResults();
                        ulong size = stream.Size;
                        if (size == 0 || size > 8 * 1024 * 1024) { stream.Dispose(); ArtworkDone(key, loadSeq, null); return; }
                        DataReader reader = new DataReader(stream);
                        IRandomAccessStreamWithContentType owned = stream;
                        DataReaderLoadOperation load = reader.LoadAsync((uint)size);
                        load.Completed = delegate(Windows.Foundation.IAsyncOperation<uint> lo, Windows.Foundation.AsyncStatus st2)
                        {
                            Bitmap bmp = null;
                            try
                            {
                                if (st2 == Windows.Foundation.AsyncStatus.Completed)
                                {
                                    byte[] bytes = new byte[lo.GetResults()];
                                    reader.ReadBytes(bytes);
                                    bmp = MediaInfo.DecodeArtwork(bytes);
                                }
                            }
                            catch (Exception ex) { Log.Write("Медиа (обложка): " + ex.Message); }
                            finally
                            {
                                try { reader.Dispose(); } catch (Exception) { }
                                try { owned.Dispose(); } catch (Exception) { }
                            }
                            ArtworkDone(key, loadSeq, bmp);
                        };
                    }
                    catch (Exception ex)
                    {
                        Log.Write("Медиа (обложка): " + ex.Message);
                        if (stream != null) try { stream.Dispose(); } catch (Exception) { }
                        ArtworkDone(key, loadSeq, null);
                    }
                };
            }
            catch (Exception ex) { Log.Write("Медиа (обложка): " + ex.Message); ArtworkDone(key, loadSeq, null); }
        }

        // Побеждает последняя запрошенная загрузка: ответ на более раннюю (например, значок Chrome) отбрасывается.
        void ArtworkDone(string key, int loadSeq, Bitmap bmp)
        {
            MediaInfo latest;
            lock (gate)
            {
                if (bmp == null || disposed || loadSeq != artLoadSeq) return;
                artKey = key;
                art = bmp;
                latest = lastInfo;
            }
            if (latest == null || latest.Key != key) return;          // пока грузили, трек сменился
            MediaInfo withArt = latest.Clone();
            withArt.Artwork = bmp;
            Publish(withArt);
        }

        static void ReadTimeline(GlobalSystemMediaTransportControlsSession s, MediaInfo info)
        {
            info.HasTimeline = false;
            info.Start = info.Position = info.Duration = TimeSpan.Zero;
            info.PositionUtc = DateTime.MinValue;
            try
            {
                GlobalSystemMediaTransportControlsSessionTimelineProperties tl = s.GetTimelineProperties();
                if (tl == null || tl.EndTime <= tl.StartTime) { info.CanSeek = false; return; }
                info.HasTimeline = true;
                info.Start = tl.StartTime;
                info.Duration = tl.EndTime - tl.StartTime;
                info.Position = tl.Position - tl.StartTime;
                DateTime updated = tl.LastUpdatedTime.UtcDateTime;
                info.PositionUtc = updated.Year > 2000 && updated <= DateTime.UtcNow.AddSeconds(5) ? updated : DateTime.UtcNow;
            }
            catch (Exception) { info.HasTimeline = false; info.CanSeek = false; }
        }

        // Плеер сообщил новую позицию (перемотка, пауза): обновить только ход трека.
        void RefreshTimeline()
        {
            try
            {
                GlobalSystemMediaTransportControlsSession s;
                MediaInfo last;
                lock (gate) { if (disposed) return; s = session; last = lastInfo; }
                if (s == null || last == null || !last.HasSession) return;
                MediaInfo copy = last.Clone();
                bool canSeek = copy.CanSeek;
                ReadTimeline(s, copy);
                copy.CanSeek = canSeek && copy.HasTimeline;
                Publish(copy);
            }
            catch (Exception ex) { Log.Write("Медиа (позиция): " + ex.Message); }
        }

        // Перемотка: позиция от начала трека.
        public void Seek(TimeSpan position)
        {
            GlobalSystemMediaTransportControlsSession s;
            MediaInfo last;
            lock (gate) { s = session; last = lastInfo; }
            if (s == null || last == null || !last.HasTimeline) return;
            try
            {
                Windows.Foundation.IAsyncOperation<bool> op = s.TryChangePlaybackPositionAsync((last.Start + position).Ticks);
                op.Completed = delegate(Windows.Foundation.IAsyncOperation<bool> o, Windows.Foundation.AsyncStatus st)
                {
                    bool ok = false;
                    try { ok = st == Windows.Foundation.AsyncStatus.Completed && o.GetResults(); } catch (Exception) { }
                    if (!ok) Log.Write("Медиа: плеер не перемотал (" + MediaInfo.FormatTime(position) + ")");
                    RefreshTimeline();
                };
            }
            catch (Exception ex) { Log.Write("Медиа (перемотка): " + ex.Message); }
        }

        void Publish(MediaInfo info)
        {
            lock (gate)
            {
                if (disposed) return;
                info.Seq = ++seq;
                lastInfo = info;
            }
            Action<MediaInfo> h = Changed;
            if (h != null) h(info);
        }

        public void TogglePlayPause() { Command(MediaKeys.PlayPause); }
        public void Next() { Command(MediaKeys.Next); }
        public void Previous() { Command(MediaKeys.Previous); }

        // Именно пауза и именно продолжение (для датчика «в ухе»): мультимедийная клавиша тут не годится,
        // она переключает и могла бы включить музыку вместо паузы.
        public void Pause() { Exact(true); }
        public void Play() { Exact(false); }

        void Exact(bool pause)
        {
            GlobalSystemMediaTransportControlsSession s;
            lock (gate) s = session;
            if (s == null) return;
            try
            {
                Windows.Foundation.IAsyncOperation<bool> op = pause ? s.TryPauseAsync() : s.TryPlayAsync();
                op.Completed = delegate(Windows.Foundation.IAsyncOperation<bool> o, Windows.Foundation.AsyncStatus st)
                {
                    bool ok = false;
                    try { ok = st == Windows.Foundation.AsyncStatus.Completed && o.GetResults(); } catch (Exception) { }
                    if (!ok) Log.Write(pause ? "Медиа: плеер не поставил паузу" : "Медиа: плеер не продолжил воспроизведение");
                };
            }
            catch (Exception ex) { Log.Write("Медиа (" + (pause ? "пауза" : "продолжить") + "): " + ex.Message); }
        }

        // Команда текущему плееру; если плеера нет или он отказал - мультимедийная клавиша (как ножка AirPods).
        void Command(byte vk)
        {
            GlobalSystemMediaTransportControlsSession s;
            lock (gate) s = session;
            if (s == null) { MediaKeys.Send(vk); return; }
            try
            {
                Windows.Foundation.IAsyncOperation<bool> op = vk == MediaKeys.PlayPause ? s.TryTogglePlayPauseAsync()
                                                            : vk == MediaKeys.Next ? s.TrySkipNextAsync() : s.TrySkipPreviousAsync();
                op.Completed = delegate(Windows.Foundation.IAsyncOperation<bool> o, Windows.Foundation.AsyncStatus st)
                {
                    bool ok = false;
                    try { ok = st == Windows.Foundation.AsyncStatus.Completed && o.GetResults(); } catch (Exception) { }
                    if (!ok) MediaKeys.Send(vk);
                };
            }
            catch (Exception ex)
            {
                Log.Write("Медиа (команда): " + ex.Message);
                MediaKeys.Send(vk);
            }
        }

        public void Dispose()
        {
            GlobalSystemMediaTransportControlsSessionManager m;
            GlobalSystemMediaTransportControlsSession s;
            lock (gate)
            {
                disposed = true;
                m = manager;
                s = session;
                manager = null;
                session = null;
            }
            if (m != null)
            {
                try { m.CurrentSessionChanged -= onCurrent; } catch (Exception) { }
                try { m.SessionsChanged -= onSessions; } catch (Exception) { }
            }
            if (s != null) Unsubscribe(s);
        }
    }
#endif

    // ===================================================================== открыть программу, которая играет
    // Windows сообщает только идентификатор программы (AppUserModelId): «Chrome», «MSEdge», «Spotify.exe»,
    // «Издатель.Программа_хеш!App» для приложений из Store. Приложения из Store активируются самой Windows,
    // для остальных ищем окно программы: сначала то, в заголовке которого есть название трека (вкладка с видео).
    public static class AppSwitcher
    {
        public sealed class Candidate
        {
            public IntPtr Handle;
            public string Title;
            public bool Cloaked;     // окно на другом рабочем столе или скрыто системой
        }

        static readonly string[] Browsers = { "chrome", "msedge", "firefox", "browser", "opera", "brave", "vivaldi" };

        // Имена процессов (без .exe), чьи окна искать.
        public static string[] ProcessNamesFor(string aumid)
        {
            if (string.IsNullOrEmpty(aumid)) return new string[0];
            string a = aumid.ToLowerInvariant();
            if (a.Contains("msedge")) return new string[] { "msedge" };
            if (a.Contains("chrome")) return new string[] { "chrome" };
            if (a.Contains("firefox") || (aumid.Length == 16 && IsHex(aumid))) return new string[] { "firefox" };
            if (a.Contains("yandex") && !a.Contains("music")) return new string[] { "browser" };      // Яндекс Браузер
            if (a.Contains("opera")) return new string[] { "opera" };
            if (a.Contains("brave")) return new string[] { "brave" };
            if (a.Contains("vivaldi")) return new string[] { "vivaldi" };
            if (a.Contains("spotify")) return new string[] { "Spotify" };
            if (a.Contains("telegram")) return new string[] { "Telegram" };
            string s = aumid;
            int bang = s.IndexOf('!');
            if (bang > 0) s = s.Substring(0, bang);
            int slash = Math.Max(s.LastIndexOf('\\'), s.LastIndexOf('/'));
            if (slash >= 0) s = s.Substring(slash + 1);
            if (s.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) s = s.Substring(0, s.Length - 4);
            int us = s.IndexOf('_');
            if (us > 0) s = s.Substring(0, us);
            if (s.Length == 0) return new string[0];
            int dot = s.LastIndexOf('.');
            string last = dot >= 0 && dot < s.Length - 1 ? s.Substring(dot + 1) : s;
            return last == s ? new string[] { s } : new string[] { s, last };
        }

        // Лучшее окно: с названием трека в заголовке (вкладка браузера с этим видео), иначе самое верхнее.
        public static int Choose(List<Candidate> windows, string title, string artist)
        {
            int best = -1, bestScore = int.MinValue;
            for (int i = 0; i < windows.Count; i++)
            {
                Candidate c = windows[i];
                string t = c.Title ?? "";
                int score = -i;                                       // EnumWindows идёт сверху вниз
                if (!string.IsNullOrEmpty(title) && t.IndexOf(title, StringComparison.OrdinalIgnoreCase) >= 0) score += 1000;
                if (!string.IsNullOrEmpty(artist) && t.IndexOf(artist, StringComparison.OrdinalIgnoreCase) >= 0) score += 500;
                if (c.Cloaked) score -= 200;
                if (score > bestScore) { bestScore = score; best = i; }
            }
            return best;
        }

        // Вывести программу на передний план. Возвращает, что получилось (для журнала).
        public static string Show(string aumid, string title, string artist)
        {
            if (string.IsNullOrEmpty(aumid)) return "Windows не сообщила, какая программа играет";
            if (aumid.IndexOf('!') > 0 && ActivatePackaged(aumid)) return "открыто приложение из Store";
            string[] names = ProcessNamesFor(aumid);
            List<Candidate> windows = WindowsOf(names);
            int i = Choose(windows, title, artist);
            if (i >= 0)
            {
                Candidate c = windows[i];
                return Activate(c.Handle) ? "окно «" + c.Title + "»" : "переключение на «" + c.Title + "» запрошено";
            }
            // окна нет (программа свёрнута в трей): повторный запуск покажет её окно; браузер так открыл бы новое окно
            foreach (string n in names)
            {
                if (Array.IndexOf(Browsers, n.ToLowerInvariant()) >= 0) continue;
                foreach (Process p in Process.GetProcessesByName(n))
                {
                    try
                    {
                        string exe = p.MainModule.FileName;
                        Process.Start(exe);
                        return "окна нет - запущен " + Path.GetFileName(exe) + ", он покажет своё окно";
                    }
                    catch (Exception) { }
                    finally { p.Dispose(); }
                }
            }
            return "окно программы не найдено (" + string.Join(", ", names) + ")";
        }

        static List<Candidate> WindowsOf(string[] names)
        {
            Dictionary<uint, bool> pids = new Dictionary<uint, bool>();
            foreach (string n in names)
                foreach (Process p in Process.GetProcessesByName(n))
                {
                    pids[(uint)p.Id] = true;
                    p.Dispose();
                }
            List<Candidate> list = new List<Candidate>();
            if (pids.Count == 0) return list;
            EnumWindowsProc callback = delegate(IntPtr h, IntPtr unused)
            {
                uint pid;
                GetWindowThreadProcessId(h, out pid);
                if (!pids.ContainsKey(pid) || !IsWindowVisible(h) || GetWindow(h, 4) != IntPtr.Zero) return true;   // GW_OWNER
                if ((GetWindowLong(h, -20) & 0x80) != 0) return true;                                                  // WS_EX_TOOLWINDOW
                int len = GetWindowTextLength(h);
                if (len <= 0) return true;
                StringBuilder sb = new StringBuilder(len + 1);
                GetWindowText(h, sb, sb.Capacity);
                Candidate c = new Candidate();
                c.Handle = h;
                c.Title = sb.ToString();
                int cloaked;
                c.Cloaked = DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0;                        // DWMWA_CLOAKED
                list.Add(c);
                return true;
            };
            EnumWindows(callback, IntPtr.Zero);
            GC.KeepAlive(callback);
            return list;
        }

        static bool Activate(IntPtr h)
        {
            if (IsIconic(h)) ShowWindow(h, 9);                                       // SW_RESTORE
            if (Native.SetForegroundWindow(h) && Native.GetForegroundWindow() == h) return true;
            SwitchToThisWindow(h, true);                                             // как Alt+Tab, если Windows не разрешила сразу
            return Native.GetForegroundWindow() == h;
        }

        static bool ActivatePackaged(string aumid)
        {
            try
            {
                IApplicationActivationManager m = (IApplicationActivationManager)new ApplicationActivationManagerComObject();
                uint pid;
                return m.ActivateApplication(aumid, null, 0, out pid) == 0;           // AO_NONE
            }
            catch (Exception) { return false; }
        }

        static bool IsHex(string s)
        {
            foreach (char c in s) if (!Uri.IsHexDigit(c)) return false;
            return true;
        }

        delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint cmd);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr hwnd);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int maxCount);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmd);
        [DllImport("user32.dll")] static extern void SwitchToThisWindow(IntPtr hwnd, bool altTab);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);
    }

    // shobjidl.h: запуск/активация приложений из Store по AppUserModelId
    [ComImport, Guid("2E941141-7F97-4756-BA1D-9DECDE894A3D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IApplicationActivationManager
    {
        [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, [MarshalAs(UnmanagedType.LPWStr)] string arguments, int options, out uint processId);
        [PreserveSig] int ActivateForFile([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, IntPtr itemArray, [MarshalAs(UnmanagedType.LPWStr)] string verb, out uint processId);
        [PreserveSig] int ActivateForProtocol([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, IntPtr itemArray, out uint processId);
    }

    [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
    class ApplicationActivationManagerComObject { }

    // ===================================================================== сопряжённые Bluetooth-наушники
    public sealed class BtDeviceInfo
    {
        public string Name;
        public ulong Address;
        public uint ClassOfDevice;
        public bool Connected;

        // Класс устройства Bluetooth: основной класс 4 - «Аудио/видео» (наушники, гарнитуры, колонки).
        public bool IsAudio { get { return ((ClassOfDevice >> 8) & 0x1F) == 0x04; } }
        public string AddressHex { get { return Address.ToString("X12"); } }
    }

    // Что Windows знает об устройстве: производитель и модель (из ID устройства) и заряд (если наушники его сообщают).
    public sealed class BtDetails
    {
        public int Vendor = -1, Product = -1;    // Bluetooth Device ID: Apple = 0x004C, модель AirPods = PID
        public int Battery = -1;                 // DEVPKEY_Bluetooth_Battery, %
        public bool IsApple { get { return Vendor == 0x004C; } }
    }

    public static class BluetoothDevices
    {
        // Сопряжённые аудиоустройства, как в «Параметры > Bluetooth и устройства».
        public static List<BtDeviceInfo> PairedAudio()
        {
            List<BtDeviceInfo> list = new List<BtDeviceInfo>();
            BLUETOOTH_DEVICE_SEARCH_PARAMS p = new BLUETOOTH_DEVICE_SEARCH_PARAMS();
            p.dwSize = (uint)Marshal.SizeOf(typeof(BLUETOOTH_DEVICE_SEARCH_PARAMS));
            p.fReturnAuthenticated = 1;
            p.fReturnRemembered = 1;
            p.fReturnConnected = 1;
            BLUETOOTH_DEVICE_INFO info = NewInfo();
            IntPtr find = BluetoothFindFirstDevice(ref p, ref info);
            if (find == IntPtr.Zero) return list;
            try
            {
                do
                {
                    if (info.fRemembered != 0 || info.fAuthenticated != 0)
                    {
                        BtDeviceInfo d = new BtDeviceInfo();
                        d.Name = (info.szName ?? "").Trim();
                        d.Address = info.Address;
                        d.ClassOfDevice = info.ulClassofDevice;
                        d.Connected = info.fConnected != 0;
                        if (d.IsAudio && d.Name.Length > 0 && !list.Exists(delegate(BtDeviceInfo x) { return x.Address == d.Address; })) list.Add(d);
                    }
                    info = NewInfo();
                }
                while (BluetoothFindNextDevice(find, ref info));
            }
            finally { BluetoothFindDeviceClose(find); }
            return list;
        }

        // Какое из сопряжённых устройств имеется в виду: точное имя, иначе подключённое с этой частью имени, иначе первое такое.
        public static BtDeviceInfo Match(List<BtDeviceInfo> devices, string name)
        {
            if (devices == null || string.IsNullOrEmpty(name)) return null;
            BtDeviceInfo partial = null;
            foreach (BtDeviceInfo d in devices)
            {
                if (string.Equals(d.Name, name, StringComparison.OrdinalIgnoreCase)) return d;
                if (d.Name.IndexOf(name, StringComparison.OrdinalIgnoreCase) >= 0 && (partial == null || (d.Connected && !partial.Connected))) partial = d;
            }
            return partial;
        }

        // Если наушники ещё ни разу не выбирали и по имени не нашлись: единственные сопряжённые (или единственные подключённые).
        public static BtDeviceInfo OnlyChoice(List<BtDeviceInfo> devices)
        {
            if (devices == null || devices.Count == 0) return null;
            if (devices.Count == 1) return devices[0];
            BtDeviceInfo connected = null;
            foreach (BtDeviceInfo d in devices)
            {
                if (!d.Connected) continue;
                if (connected != null) return null;
                connected = d;
            }
            return connected;
        }

        // По всем узлам устройства в диспетчере устройств (BTHENUM\...<адрес>...): VID/PID и заряд.
        public static BtDetails Details(ulong address)
        {
            BtDetails r = new BtDetails();
            if (address == 0) return r;
            string hex = address.ToString("X12");
            IntPtr set = SetupDiGetClassDevsW(IntPtr.Zero, "BTHENUM", IntPtr.Zero, DIGCF_ALLCLASSES);
            if (set == IntPtr.Zero || set == new IntPtr(-1)) return r;
            try
            {
                SP_DEVINFO_DATA dev = new SP_DEVINFO_DATA();
                dev.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVINFO_DATA));
                StringBuilder id = new StringBuilder(512);
                for (uint i = 0; SetupDiEnumDeviceInfo(set, i, ref dev); i++)
                {
                    int needed;
                    id.Length = 0;
                    if (!SetupDiGetDeviceInstanceIdW(set, ref dev, id, id.Capacity, out needed)) continue;
                    string s = id.ToString().ToUpperInvariant();
                    if (s.IndexOf(hex, StringComparison.Ordinal) < 0) continue;
                    ParseIds(s, r);
                    if (r.Battery < 0) r.Battery = ReadBattery(set, ref dev);
                }
            }
            finally { SetupDiDestroyDeviceInfoList(set); }
            return r;
        }

        // «BTHENUM\{0000110B-...}_VID&0001004C_PID&2027\7&...&0&B8F12A3C4D5E_C00000000» -> Apple, AirPods Pro 3
        public static void ParseIds(string instanceId, BtDetails r)
        {
            int v = instanceId.IndexOf("VID&", StringComparison.OrdinalIgnoreCase);
            int p = instanceId.IndexOf("PID&", StringComparison.OrdinalIgnoreCase);
            int vendor, product;
            if (v >= 0 && v + 12 <= instanceId.Length && int.TryParse(instanceId.Substring(v + 8, 4), System.Globalization.NumberStyles.HexNumber, null, out vendor))
                r.Vendor = vendor;
            if (p >= 0 && p + 8 <= instanceId.Length && int.TryParse(instanceId.Substring(p + 4, 4), System.Globalization.NumberStyles.HexNumber, null, out product))
                r.Product = product;
        }

        // Apple ли это (заряд тогда берём из рекламы AirPods): по Bluetooth Device ID, иначе по имени.
        public static bool LooksApple(BtDetails details, string name)
        {
            if (details != null && details.Vendor >= 0) return details.IsApple;
            string n = (name ?? "").ToLowerInvariant();
            return n.Contains("airpods") || n.Contains("beats");
        }

        static int ReadBattery(IntPtr set, ref SP_DEVINFO_DATA dev)
        {
            DEVPROPKEY key = new DEVPROPKEY();
            key.fmtid = new Guid("104EA319-6EE2-4701-BD47-8DDBF425BBE5");    // DEVPKEY_Bluetooth_Battery
            key.pid = 2;
            byte[] buf = new byte[4];
            uint type, needed;
            if (!SetupDiGetDevicePropertyW(set, ref dev, ref key, out type, buf, (uint)buf.Length, out needed, 0)) return -1;
            return type == 0x3 && needed >= 1 && buf[0] <= 100 ? buf[0] : -1;   // DEVPROP_TYPE_BYTE
        }

        static BLUETOOTH_DEVICE_INFO NewInfo()
        {
            BLUETOOTH_DEVICE_INFO info = new BLUETOOTH_DEVICE_INFO();
            info.dwSize = (uint)Marshal.SizeOf(typeof(BLUETOOTH_DEVICE_INFO));
            return info;
        }

        const uint DIGCF_ALLCLASSES = 0x4;

        [StructLayout(LayoutKind.Sequential)]
        struct BLUETOOTH_DEVICE_SEARCH_PARAMS
        {
            public uint dwSize;
            public int fReturnAuthenticated, fReturnRemembered, fReturnUnknown, fReturnConnected, fIssueInquiry;
            public byte cTimeoutMultiplier;
            public IntPtr hRadio;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct SYSTEMTIME { public ushort Year, Month, DayOfWeek, Day, Hour, Minute, Second, Milliseconds; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct BLUETOOTH_DEVICE_INFO
        {
            public uint dwSize;
            public ulong Address;
            public uint ulClassofDevice;
            public int fConnected, fRemembered, fAuthenticated;
            public SYSTEMTIME stLastSeen, stLastUsed;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 248)] public string szName;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct SP_DEVINFO_DATA { public uint cbSize; public Guid ClassGuid; public uint DevInst; public IntPtr Reserved; }

        [StructLayout(LayoutKind.Sequential)]
        struct DEVPROPKEY { public Guid fmtid; public uint pid; }

        [DllImport("bthprops.cpl", SetLastError = true)]
        static extern IntPtr BluetoothFindFirstDevice(ref BLUETOOTH_DEVICE_SEARCH_PARAMS p, ref BLUETOOTH_DEVICE_INFO info);
        [DllImport("bthprops.cpl", SetLastError = true)]
        static extern bool BluetoothFindNextDevice(IntPtr find, ref BLUETOOTH_DEVICE_INFO info);
        [DllImport("bthprops.cpl")]
        static extern bool BluetoothFindDeviceClose(IntPtr find);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr SetupDiGetClassDevsW(IntPtr classGuid, string enumerator, IntPtr hwndParent, uint flags);
        [DllImport("setupapi.dll", SetLastError = true)]
        static extern bool SetupDiEnumDeviceInfo(IntPtr set, uint index, ref SP_DEVINFO_DATA data);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool SetupDiGetDeviceInstanceIdW(IntPtr set, ref SP_DEVINFO_DATA data, StringBuilder id, int size, out int required);
        [DllImport("setupapi.dll", SetLastError = true)]
        static extern bool SetupDiGetDevicePropertyW(IntPtr set, ref SP_DEVINFO_DATA data, ref DEVPROPKEY key, out uint type, byte[] buffer, uint size, out uint required, uint flags);
        [DllImport("setupapi.dll")]
        static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

        public static int StructSizes(out int deviceInfo, out int searchParams, out int devInfoData)
        {
            deviceInfo = Marshal.SizeOf(typeof(BLUETOOTH_DEVICE_INFO));
            searchParams = Marshal.SizeOf(typeof(BLUETOOTH_DEVICE_SEARCH_PARAMS));
            devInfoData = Marshal.SizeOf(typeof(SP_DEVINFO_DATA));
            return IntPtr.Size;
        }
    }

    public enum PcLink { Unknown, NotPaired, Disconnected, Connected }
    public enum Tone { Neutral, Good, Info, Bad, Warn }

    public sealed class ViewState
    {
        public string Title = "AirPods";
        public PcLink Link = PcLink.Unknown;
        public bool Busy;
        public string BusyText;
        public PodsReport Pods;
        public MediaInfo Media;
        public bool AppleDevice = true;   // заряд левого/правого/футляра (AirPods, Beats)
        public int SingleBattery = -1;    // один заряд от Windows (наушники других марок), %
        public bool EarKnown;             // под кольцами показывать «в ухе / вынут»
        public int EarPausedSides;        // музыка на паузе, потому что вынули: 1 - левый, 2 - правый, 3 - оба; 0 - нет
        public bool OnSpeakers;           // наушники сняты, звук идёт на колонки ПК
        public bool IconPercent;          // на значке в трее - цифра заряда
        public bool Fresh;
        public int AgeSeconds = -1;
        public int CaseAgeSeconds = -1;
        public string HotkeyText = "Ctrl+Alt+A";
        public bool BleAvailable = true;

        // громкость: при подключении - текущая громкость наушников, без подключения - та, что будет выставлена при подключении
        public int Volume = -1;
        public bool VolumeLive;        // ползунок управляет подключёнными наушниками
        public bool VolumeEnabled;     // ползунок можно двигать
        public bool Muted;
        public bool HeadsetMode;       // сейчас звук идёт через гарнитуру (звонок, микрофон)
        public bool RestoreVolume = true;

        public string Status = "";
        public Tone StatusTone;
        public int Lowest = -1;        // заряд самого разряженного наушника в работе (вне футляра)

        public void Derive()
        {
            Lowest = -1;
            if (Pods != null && AgeSeconds >= 0 && AgeSeconds <= 120)    // кольцо на иконке не мигает при редких пакетах
            {
                int l = Usable(Pods.Left, Pods.LeftCharging, Pods.LeftInCase);
                int r = Usable(Pods.Right, Pods.RightCharging, Pods.RightInCase);
                Lowest = l >= 0 && r >= 0 ? Math.Min(l, r) : Math.Max(l, r);
            }
            if (Lowest < 0 && SingleBattery >= 0) Lowest = SingleBattery;

            if (Busy) { Status = BusyText; StatusTone = Tone.Neutral; return; }
            if (Link == PcLink.Connected)
            {
                if (OnSpeakers) { Status = "Сняты — звук идёт на колонки ПК"; StatusTone = Tone.Info; return; }
                if (EarPausedSides != 0)
                {
                    Status = EarPausedSides == 1 ? "Пауза — вынут левый наушник" : EarPausedSides == 2 ? "Пауза — вынут правый наушник" : "Пауза — наушники сняты";
                    StatusTone = Tone.Warn;
                    return;
                }
                Status = "Подключены к этому ПК";
                StatusTone = Lowest >= 0 && Lowest <= 20 ? Tone.Bad : Tone.Good;
                return;
            }
            if (Link == PcLink.NotPaired) { Status = "Не сопряжены с этим ПК"; StatusTone = Tone.Neutral; return; }
            if (Fresh && Pods != null)
            {
                if (Pods.LeftInEar || Pods.RightInEar) { Status = "На другом устройстве (вероятно, iPhone)"; StatusTone = Tone.Info; return; }
                if (Pods.BothInCase) { Status = Pods.LidOpen ? "В футляре, крышка открыта" : "В футляре"; StatusTone = Tone.Neutral; return; }
                Status = "Вне футляра, не подключены к ПК";
                StatusTone = Tone.Neutral;
                return;
            }
            Status = BleAvailable ? "Не подключены (в футляре или далеко)" : "Не подключены к ПК";
            StatusTone = Tone.Neutral;
        }

        static int Usable(int value, bool charging, bool inCase)
        {
            return value >= 0 && !charging && !inCase ? value : -1;
        }

        public string ShortStatus()
        {
            if (Busy) return BusyText;
            if (Link == PcLink.Connected) return OnSpeakers ? "колонки ПК" : EarPausedSides != 0 ? "на ПК, пауза" : "на ПК";
            if (StatusTone == Tone.Info) return "на телефоне";
            if (Fresh && Pods != null && Pods.BothInCase) return "в футляре";
            return "не подключены";
        }

        public string Tooltip()
        {
            StringBuilder sb = new StringBuilder();
            sb.Append(Title).Append('\n').Append(ShortStatus());
            if (Pods != null && (Pods.Left >= 0 || Pods.Right >= 0))
            {
                sb.Append(" · Л ").Append(Pct(Pods.Left)).Append(" П ").Append(Pct(Pods.Right));
                if (Pods.Case >= 0) sb.Append(" Ф ").Append(Pct(Pods.Case));
            }
            else if (SingleBattery >= 0) sb.Append(" · ").Append(SingleBattery).Append('%');
            string text = sb.ToString();
            return text.Length <= 63 ? text : text.Substring(0, 62) + "…";
        }

        static string Pct(int v) { return v >= 0 ? v + "%" : "—"; }

        // Подпись под кольцом наушника: 0 - нет, 1 - «в ухе», 2 - «вынут», 3 - «в футляре».
        public int EarTag(bool left)
        {
            if (!EarKnown || Pods == null) return 0;
            if (left ? Pods.LeftInEar : Pods.RightInEar) return 1;
            if (Pods.BothInCase || (left ? Pods.LeftInCase || Pods.LeftCharging : Pods.RightInCase || Pods.RightCharging)) return 3;
            return 2;
        }

        // Подсказка в нижней строке панели, когда сработал датчик «в ухе» (иначе null).
        public string EarHint()
        {
            if (Link != PcLink.Connected || Busy) return null;
            if (OnSpeakers) return "Наденьте наушники — звук вернётся в них";
            if (EarPausedSides == 3) return "Наденьте наушники и включите музыку кнопкой ▶";
            if (EarPausedSides != 0) return "Вставьте наушник — музыка продолжится сама";
            return null;
        }
    }

    // ===================================================================== цвета Windows (тема и акцент)
    public sealed class Theme
    {
        public bool Dark;
        public Color Bg, Border, Text, TextSecondary, TextMuted, Track, Accent, OnAccent, ButtonBg, ButtonBorder, ButtonHover, Thumb, Good, Warn, Bad;

        public static Theme FromSystem()
        {
            bool light = ReadDword(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "SystemUsesLightTheme", 0) != 0;
            return Create(!light, ReadAccent(!light));
        }

        public static Theme Create(bool dark, Color accent)
        {
            Theme t = new Theme();
            t.Dark = dark;
            t.Accent = accent;
            t.OnAccent = Luminance(accent) > 0.5 ? Color.Black : Color.White;
            if (dark)
            {
                t.Bg = Rgb(0x2C, 0x2C, 0x2C); t.Border = Rgb(0x45, 0x45, 0x45);
                t.Text = Color.White; t.TextSecondary = Rgb(0xC8, 0xC8, 0xC8); t.TextMuted = Rgb(0x9A, 0x9A, 0x9A);
                t.Track = Rgb(0x46, 0x46, 0x46);
                t.ButtonBg = Rgb(0x37, 0x37, 0x37); t.ButtonBorder = Rgb(0x48, 0x48, 0x48); t.ButtonHover = Rgb(0x3E, 0x3E, 0x3E);
                t.Thumb = Rgb(0x45, 0x45, 0x45);
                t.Good = Rgb(0x6C, 0xCB, 0x5F); t.Warn = Rgb(0xFC, 0xE1, 0x00); t.Bad = Rgb(0xFF, 0x99, 0xA4);
            }
            else
            {
                t.Bg = Rgb(0xF9, 0xF9, 0xF9); t.Border = Rgb(0xE0, 0xE0, 0xE0);
                t.Text = Rgb(0x1A, 0x1A, 0x1A); t.TextSecondary = Rgb(0x5C, 0x5C, 0x5C); t.TextMuted = Rgb(0x8A, 0x8A, 0x8A);
                t.Track = Rgb(0xE3, 0xE3, 0xE3);
                t.ButtonBg = Color.White; t.ButtonBorder = Rgb(0xDD, 0xDD, 0xDD); t.ButtonHover = Rgb(0xF3, 0xF3, 0xF3);
                t.Thumb = Color.White;
                t.Good = Rgb(0x0F, 0x7B, 0x0F); t.Warn = Rgb(0x9D, 0x5D, 0x00); t.Bad = Rgb(0xC4, 0x2B, 0x1C);
            }
            return t;
        }

        // Акцент как у кнопок Windows 11: в тёмной теме «светлый 2», в светлой - «тёмный 1» из палитры акцента.
        static Color ReadAccent(bool dark)
        {
            try
            {
                byte[] pal = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent", "AccentPalette", null) as byte[];
                if (pal != null && pal.Length >= 32)
                {
                    int o = dark ? 4 : 16;
                    return Rgb(pal[o], pal[o + 1], pal[o + 2]);
                }
                object v = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM", "AccentColor", null);
                if (v is int)
                {
                    int abgr = (int)v;
                    return Rgb(abgr & 0xFF, (abgr >> 8) & 0xFF, (abgr >> 16) & 0xFF);
                }
            }
            catch (Exception) { }
            return dark ? Rgb(0x4C, 0xC2, 0xFF) : Rgb(0x00, 0x67, 0xC0);
        }

        static int ReadDword(string key, string name, int fallback)
        {
            try
            {
                object v = Registry.GetValue(@"HKEY_CURRENT_USER\" + key, name, null);
                if (v is int) return (int)v;
            }
            catch (Exception) { }
            return fallback;
        }

        static double Luminance(Color c)
        {
            return (0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B) / 255.0;
        }

        static Color Rgb(int r, int g, int b) { return Color.FromArgb(r, g, b); }
    }

    // ===================================================================== рисование (панель и иконка)
    // Области панели, по которым можно щёлкнуть (в пикселях окна).
    public sealed class FlyoutHit
    {
        public RectangleF Primary, Secondary, Slider, Track, Speaker, MediaPrev, MediaPlay, MediaNext, MediaOpen, Progress, ProgressTrack;
        public bool SliderEnabled, SpeakerEnabled, MediaPrevEnabled, MediaPlayEnabled, MediaNextEnabled, MediaOpenEnabled, ProgressEnabled;

        public const int None = 0, PrimaryButton = 1, SecondaryButton = 2, VolumeSlider = 3, SpeakerIcon = 4,
                         MediaPrevious = 5, MediaPlayPause = 6, MediaNextTrack = 7, MediaOpenApp = 8, MediaSeek = 9;

        public int Test(PointF p)
        {
            if (Primary.Contains(p)) return PrimaryButton;
            if (Secondary.Contains(p)) return SecondaryButton;
            if (MediaPrevEnabled && MediaPrev.Contains(p)) return MediaPrevious;
            if (MediaPlayEnabled && MediaPlay.Contains(p)) return MediaPlayPause;
            if (MediaNextEnabled && MediaNext.Contains(p)) return MediaNextTrack;
            if (MediaOpenEnabled && MediaOpen.Contains(p)) return MediaOpenApp;
            if (ProgressEnabled && Progress.Contains(p)) return MediaSeek;
            if (SliderEnabled && Slider.Contains(p)) return VolumeSlider;
            if (SpeakerEnabled && Speaker.Contains(p)) return SpeakerIcon;
            return None;
        }

        // Доля трека (0..1) по координате X на полосе хода трека.
        public double ProgressAt(float x)
        {
            if (ProgressTrack.Width <= 0) return 0;
            return Math.Max(0, Math.Min(1, (x - ProgressTrack.Left) / (double)ProgressTrack.Width));
        }

        // Положение ползунка (0..100) по координате X.
        public int LevelAt(float x)
        {
            if (Track.Width <= 0) return 0;
            int v = (int)Math.Round((x - Track.Left) / Track.Width * 100f);
            return Math.Max(0, Math.Min(100, v));
        }
    }

    public static class Painter
    {
        public const int LogicalWidth = 360, LogicalHeight = 371;
        public const float EarTagH = 13;            // строка «в ухе / вынут» под кольцами (с версии 4.7)
        public const float MediaY = 169, ProgressY = 216, VolumeY = 243, ButtonsY = 297, FooterY = 340;
        public static readonly string[] EarTags = { "", "в ухе", "вынут", "в футляре" };

        public static FlyoutHit DrawFlyout(Graphics g, Size size, ViewState s, Theme t, float k, int hover, bool dragging, bool roundedBySystem)
        {
            return DrawFlyout(g, size, s, t, k, hover, dragging, roundedBySystem, -1);
        }

        // seekPreview: доля трека, куда сейчас тянут полосу хода (-1 - не тянут).
        public static FlyoutHit DrawFlyout(Graphics g, Size size, ViewState s, Theme t, float k, int hover, bool dragging, bool roundedBySystem, double seekPreview)
        {
            FlyoutHit hit = new FlyoutHit();
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            g.Clear(t.Bg);
            if (!roundedBySystem)
                using (Pen p = new Pen(t.Border)) g.DrawRectangle(p, 0, 0, size.Width - 1, size.Height - 1);

            float pad = 16 * k;
            float w = size.Width;

            // заголовок: значок, имя, строка состояния
            DrawHeadphones(g, new RectangleF(pad, pad, 24 * k, 24 * k), t.Text, 2f * k);
            using (Font f = UiFont(15f * k, true))
            using (Brush b = new SolidBrush(t.Text))
            using (StringFormat sf = Ellipsis())
                g.DrawString(s.Title, f, b, new RectangleF(pad + 34 * k, pad - 4 * k, w - pad * 2 - 34 * k, 22 * k), sf);
            using (Brush b = new SolidBrush(ToneColor(s.StatusTone, t)))
                g.FillEllipse(b, pad + 35 * k, pad + 23 * k, 8 * k, 8 * k);
            using (Font f = UiFont(12.5f * k, false))
            using (Brush b = new SolidBrush(t.TextSecondary))
            using (StringFormat sf = Ellipsis())
                g.DrawString(s.Status, f, b, new RectangleF(pad + 48 * k, pad + 18 * k, w - pad * 2 - 48 * k, 19 * k), sf);

            // три кольца заряда
            float top = 66 * k, colW = (w - pad * 2) / 3f, d = 60 * k;
            bool podsFresh = s.AgeSeconds >= 0 && s.AgeSeconds <= 120;
            bool caseFresh = s.CaseAgeSeconds >= 0 && s.CaseAgeSeconds <= 120;
            PodsReport p0 = s.Pods;
            if (p0 == null && (!s.AppleDevice || s.SingleBattery >= 0))
                DrawBattery(g, pad + colW * 1.5f, top, d, s.SingleBattery, false, true, "Наушники", 0, t, k);   // один заряд от Windows
            else
            {
                DrawBattery(g, pad + colW * 0.5f, top, d, p0 == null ? -1 : p0.Left, p0 != null && p0.LeftCharging, podsFresh, "Левый", s.EarTag(true), t, k);
                DrawBattery(g, pad + colW * 1.5f, top, d, p0 == null ? -1 : p0.Right, p0 != null && p0.RightCharging, podsFresh, "Правый", s.EarTag(false), t, k);
                DrawBattery(g, pad + colW * 2.5f, top, d, p0 == null ? -1 : p0.Case, p0 != null && p0.CaseCharging, caseFresh, "Футляр", 0, t, k);
            }

            // что играет и громкость
            DrawMedia(g, s.Media, t, k, pad, w, hover, hit);
            DrawProgress(g, s.Media, t, k, pad, w, hover, seekPreview, hit);
            DrawVolume(g, s, t, k, pad, w, hover, dragging, hit);

            // кнопки
            float gap = 8 * k, bw = (w - pad * 2 - gap) / 2f;
            hit.Primary = new RectangleF(pad, ButtonsY * k, bw, 32 * k);
            hit.Secondary = new RectangleF(pad + bw + gap, ButtonsY * k, bw, 32 * k);
            string ptext = s.Busy ? s.BusyText : s.Link == PcLink.Connected ? "Отдать телефону" : "Подключить к ПК";
            DrawButton(g, hit.Primary, ptext, true, hover == FlyoutHit.PrimaryButton, s.Busy, t, k);
            DrawButton(g, hit.Secondary, "Параметры Bluetooth", false, hover == FlyoutHit.SecondaryButton, false, t, k);

            // подсказка внизу
            string foot = s.EarHint();
            if (foot != null) { }
            else if (!s.BleAvailable && s.AppleDevice && s.SingleBattery < 0) foot = "Заряд недоступен: нет Bluetooth LE · " + s.HotkeyText;
            else if (s.AgeSeconds > 120) foot = "Заряд обновлён " + Ago(s.AgeSeconds) + " · " + s.HotkeyText;
            else foot = s.HotkeyText + " — подключить к ПК или отдать телефону";
            using (Font f = UiFont(11.5f * k, false))
            using (Brush b = new SolidBrush(t.TextMuted))
            using (StringFormat sf = Ellipsis())
                g.DrawString(foot, f, b, new RectangleF(pad, FooterY * k, w - pad * 2, 18 * k), sf);
            return hit;
        }

        public static string VolumeCaption(ViewState s)
        {
            if (!s.VolumeLive)
            {
                if (s.Link == PcLink.Connected) return "Громкость";
                return s.RestoreVolume ? "Громкость при подключении" : "Громкость (память выключена в меню)";
            }
            return s.HeadsetMode ? "Громкость гарнитуры (звонок)" : "Громкость";
        }

        public static string VolumeText(ViewState s)
        {
            if (s.Volume < 0) return "—";
            if (s.VolumeLive && s.Muted) return "Без звука";
            return s.Volume + "%";
        }

        // Что играет: обложка, название, исполнитель · программа и кнопки ⏮ ⏯ ⏭ (как на экране блокировки iPhone).
        static void DrawMedia(Graphics g, MediaInfo m, Theme t, float k, float pad, float w, int hover, FlyoutHit hit)
        {
            if (m == null) m = new MediaInfo();
            float top = MediaY * k;
            RectangleF cover = new RectangleF(pad, top + 2 * k, 40 * k, 40 * k);
            float d = 34 * k, gap = 4 * k, cy = top + 22 * k;
            float xNext = w - pad - d, xPlay = xNext - gap - d, xPrev = xPlay - gap - d;
            float tx = cover.Right + 10 * k, tw = xPrev - 6 * k - tx;

            // обложка и название - одна кнопка: открыть программу, которая играет
            hit.MediaOpen = new RectangleF(cover.X - 4 * k, cover.Y - 3 * k, tx + tw - cover.X + 6 * k, cover.Height + 6 * k);
            hit.MediaOpenEnabled = m.HasSession && !string.IsNullOrEmpty(m.AppId);
            if (hover == FlyoutHit.MediaOpenApp && hit.MediaOpenEnabled)
                using (GraphicsPath hp = RoundRect(hit.MediaOpen, 6 * k))
                using (Brush b = new SolidBrush(t.ButtonHover))
                    g.FillPath(b, hp);

            using (GraphicsPath path = RoundRect(cover, 6 * k))
            {
                if (m.Artwork != null)
                {
                    GraphicsState saved = g.Save();
                    g.SetClip(path);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(m.Artwork, CoverRect(cover, m.Artwork.Width, m.Artwork.Height));
                    g.Restore(saved);
                }
                else
                {
                    using (Brush b = new SolidBrush(t.Track)) g.FillPath(b, path);
                    DrawNote(g, cover, t.TextMuted, k);
                }
            }

            hit.MediaPrev = new RectangleF(xPrev, cy - d / 2, d, d);
            hit.MediaPlay = new RectangleF(xPlay, cy - d / 2, d, d);
            hit.MediaNext = new RectangleF(xNext, cy - d / 2, d, d);
            // без открытого плеера кнопки работают как мультимедийные клавиши, поэтому доступны
            hit.MediaPrevEnabled = !m.HasSession || m.CanPrevious;
            hit.MediaPlayEnabled = !m.HasSession || m.CanPlayPause;
            hit.MediaNextEnabled = !m.HasSession || m.CanNext;
            DrawMediaButton(g, hit.MediaPrev, 0, hit.MediaPrevEnabled, hover == FlyoutHit.MediaPrevious, false, t, k);
            DrawMediaButton(g, hit.MediaPlay, m.HasSession && m.Playing ? 2 : 1, hit.MediaPlayEnabled, hover == FlyoutHit.MediaPlayPause, true, t, k);
            DrawMediaButton(g, hit.MediaNext, 3, hit.MediaNextEnabled, hover == FlyoutHit.MediaNextTrack, false, t, k);

            bool active = m.Available && m.HasSession;
            using (Font f = UiFont(13f * k, true))
            using (Brush b = new SolidBrush(active ? t.Text : t.TextSecondary))
            using (StringFormat sf = Ellipsis())
                g.DrawString(m.Line1(), f, b, new RectangleF(tx, top + 2 * k, tw, 20 * k), sf);
            using (Font f = UiFont(12f * k, false))
            using (Brush b = new SolidBrush(t.TextMuted))
            using (StringFormat sf = Ellipsis())
                g.DrawString(m.Line2(), f, b, new RectangleF(tx, top + 23 * k, tw, 18 * k), sf);
        }

        // Ход трека: 1:23 ━━━━━○──── 3:45. Щелчок или перетаскивание - перемотка (если плеер разрешает).
        static void DrawProgress(Graphics g, MediaInfo m, Theme t, float k, float pad, float w, int hover, double seekPreview, FlyoutHit hit)
        {
            float cy = (ProgressY + 9) * k, labelW = 40 * k;
            float x0 = pad + labelW + 6 * k, x1 = w - pad - labelW - 6 * k;
            hit.ProgressTrack = new RectangleF(x0, cy - 1.5f * k, x1 - x0, 3 * k);
            hit.Progress = new RectangleF(x0 - 6 * k, cy - 9 * k, x1 - x0 + 12 * k, 18 * k);
            if (m == null || !m.HasSession) return;                  // ничего не играет - строку не рисуем
            bool has = m.HasTimeline;
            hit.ProgressEnabled = has && m.CanSeek;
            DateTime now = DateTime.UtcNow;
            bool seeking = seekPreview >= 0 && has;
            double f = !has ? 0 : seeking ? seekPreview : m.FractionAt(now);
            f = Math.Max(0, Math.Min(1, f));
            bool active = seeking || (hover == FlyoutHit.MediaSeek && hit.ProgressEnabled);
            float h = (active ? 4 : 3) * k;
            using (GraphicsPath p = RoundRect(new RectangleF(x0, cy - h / 2, x1 - x0, h), h / 2))
            using (Brush b = new SolidBrush(t.Track))
                g.FillPath(b, p);
            if (!has) return;
            float fx = x0 + (float)((x1 - x0) * f);
            if (fx - x0 > 0.5f)
                using (GraphicsPath p = RoundRect(new RectangleF(x0, cy - h / 2, fx - x0, h), h / 2))
                using (Brush b = new SolidBrush(active ? t.Accent : t.TextSecondary))
                    g.FillPath(b, p);
            if (active)
            {
                float r = 6 * k;
                using (Brush b = new SolidBrush(t.Accent)) g.FillEllipse(b, fx - r, cy - r, r * 2, r * 2);
            }
            TimeSpan pos = seeking ? TimeSpan.FromTicks((long)(m.Duration.Ticks * f)) : m.PositionAt(now);
            using (Font font = UiFont(11f * k, false))
            using (Brush b = new SolidBrush(t.TextMuted))
            using (StringFormat left = new StringFormat())
            using (StringFormat right = new StringFormat())
            {
                left.Alignment = StringAlignment.Far;
                left.LineAlignment = right.LineAlignment = StringAlignment.Center;
                left.FormatFlags = right.FormatFlags = StringFormatFlags.NoWrap;
                g.DrawString(MediaInfo.FormatTime(pos), font, b, new RectangleF(pad - 6 * k, cy - 9 * k, labelW + 6 * k, 18 * k), left);
                g.DrawString(MediaInfo.FormatTime(m.Duration), font, b, new RectangleF(x1 + 6 * k, cy - 9 * k, labelW + 6 * k, 18 * k), right);
            }
        }

        // Обложка заполняет квадрат, лишнее обрезается (кадры видео бывают 16:9).
        public static RectangleF CoverRect(RectangleF box, int iw, int ih)
        {
            float scale = Math.Max(box.Width / Math.Max(1, iw), box.Height / Math.Max(1, ih));
            float w = iw * scale, h = ih * scale;
            return new RectangleF(box.X + (box.Width - w) / 2, box.Y + (box.Height - h) / 2, w, h);
        }

        // icon: 0 - предыдущий, 1 - играть, 2 - пауза, 3 - следующий; main - круглая кнопка с рамкой
        static void DrawMediaButton(Graphics g, RectangleF r, int icon, bool enabled, bool hover, bool main, Theme t, float k)
        {
            if (main || (hover && enabled))
            {
                using (Brush b = new SolidBrush(hover && enabled ? t.ButtonHover : t.ButtonBg)) g.FillEllipse(b, r);
                if (main) using (Pen p = new Pen(t.ButtonBorder, Math.Max(1f, k))) g.DrawEllipse(p, r);
            }
            float cx = r.X + r.Width / 2, cy = r.Y + r.Height / 2, s = 12 * k;
            using (Brush b = new SolidBrush(enabled ? t.Text : t.TextMuted))
            {
                if (icon == 1)
                    g.FillPolygon(b, new PointF[] { new PointF(cx - s * 0.32f, cy - s * 0.5f), new PointF(cx + s * 0.55f, cy), new PointF(cx - s * 0.32f, cy + s * 0.5f) });
                else if (icon == 2)
                {
                    using (GraphicsPath bar = RoundRect(new RectangleF(cx - s * 0.42f, cy - s * 0.5f, s * 0.3f, s), 1.2f * k)) g.FillPath(b, bar);
                    using (GraphicsPath bar = RoundRect(new RectangleF(cx + s * 0.12f, cy - s * 0.5f, s * 0.3f, s), 1.2f * k)) g.FillPath(b, bar);
                }
                else
                {
                    float dir = icon == 0 ? -1 : 1;           // ⏮ - влево, ⏭ - вправо
                    using (GraphicsPath bar = RoundRect(new RectangleF(cx + dir * s * 0.47f - s * 0.08f, cy - s * 0.45f, s * 0.16f, s * 0.9f), 0.8f * k)) g.FillPath(b, bar);
                    g.FillPolygon(b, new PointF[] { new PointF(cx - dir * s * 0.5f, cy - s * 0.45f), new PointF(cx + dir * s * 0.33f, cy), new PointF(cx - dir * s * 0.5f, cy + s * 0.45f) });
                }
            }
        }

        // ♫ - когда обложки нет
        static void DrawNote(Graphics g, RectangleF r, Color c, float k)
        {
            float x = r.X, y = r.Y, w = r.Width, h = r.Height;
            using (Brush b = new SolidBrush(c))
            using (Pen stem = new Pen(c, 1.6f * k))
            using (Pen beam = new Pen(c, 3.2f * k))
            {
                g.FillEllipse(b, x + w * 0.24f, y + h * 0.60f, w * 0.20f, h * 0.15f);
                g.FillEllipse(b, x + w * 0.54f, y + h * 0.54f, w * 0.20f, h * 0.15f);
                g.DrawLine(stem, x + w * 0.43f, y + h * 0.67f, x + w * 0.43f, y + h * 0.30f);
                g.DrawLine(stem, x + w * 0.73f, y + h * 0.61f, x + w * 0.73f, y + h * 0.24f);
                g.DrawLine(beam, x + w * 0.43f, y + h * 0.30f, x + w * 0.73f, y + h * 0.24f);
            }
        }

        // Подпись, значок динамика и ползунок в стиле Windows 11.
        static void DrawVolume(Graphics g, ViewState s, Theme t, float k, float pad, float w, int hover, bool dragging, FlyoutHit hit)
        {
            float capY = VolumeY * k, cy = (VolumeY + 30) * k;
            bool enabled = s.VolumeEnabled && s.Volume >= 0;
            using (Font f = UiFont(12f * k, false))
            using (Brush b = new SolidBrush(t.TextSecondary))
            using (StringFormat sf = Ellipsis())
                g.DrawString(VolumeCaption(s), f, b, new RectangleF(pad, capY, w - pad * 2 - 84 * k, 18 * k), sf);
            using (Font f = UiFont(12.5f * k, true))
            using (Brush b = new SolidBrush(enabled ? t.Text : t.TextMuted))
            using (StringFormat sf = Ellipsis())
            {
                sf.Alignment = StringAlignment.Far;
                g.DrawString(VolumeText(s), f, b, new RectangleF(w - pad - 84 * k, capY - 0.5f * k, 84 * k, 19 * k), sf);
            }

            RectangleF icon = new RectangleF(pad, cy - 10 * k, 20 * k, 20 * k);
            hit.Speaker = RectangleF.Inflate(icon, 5 * k, 6 * k);
            hit.SpeakerEnabled = s.VolumeLive;
            bool muted = s.VolumeLive && s.Muted;
            Color iconColor = !enabled ? t.TextMuted : hover == FlyoutHit.SpeakerIcon ? t.Accent : t.Text;
            DrawSpeaker(g, icon, iconColor, s.Volume, muted, k);

            float x0 = pad + 36 * k, x1 = w - pad - 10 * k;
            hit.Track = new RectangleF(x0, cy - 2 * k, x1 - x0, 4 * k);
            hit.Slider = new RectangleF(x0 - 12 * k, cy - 15 * k, x1 - x0 + 24 * k, 30 * k);
            hit.SliderEnabled = enabled;
            float v = Math.Max(0, Math.Min(100, s.Volume)) / 100f;
            float fx = x0 + (x1 - x0) * v;
            Color fill = !enabled || muted ? t.TextMuted : t.Accent;
            using (GraphicsPath track = RoundRect(hit.Track, 2 * k))
            using (Brush b = new SolidBrush(t.Track))
                g.FillPath(b, track);
            if (s.Volume > 0 && fx - x0 > 1)
                using (GraphicsPath part = RoundRect(new RectangleF(x0, cy - 2 * k, fx - x0, 4 * k), 2 * k))
                using (Brush b = new SolidBrush(fill))
                    g.FillPath(b, part);
            if (s.Volume < 0) return;
            float ro = 10 * k;
            RectangleF outer = new RectangleF(fx - ro, cy - ro, ro * 2, ro * 2);
            using (Brush b = new SolidBrush(t.Thumb)) g.FillEllipse(b, outer);
            using (Pen p = new Pen(t.ButtonBorder, Math.Max(1f, k))) g.DrawEllipse(p, outer);
            float ri = (dragging ? 4.5f : hover == FlyoutHit.VolumeSlider && enabled ? 6.5f : 5.5f) * k;
            using (Brush b = new SolidBrush(fill)) g.FillEllipse(b, fx - ri, cy - ri, ri * 2, ri * 2);
        }

        // Динамик с 0-3 «волнами» по громкости или с крестиком, если звук выключен.
        static void DrawSpeaker(Graphics g, RectangleF r, Color c, int level, bool muted, float k)
        {
            float x = r.X, y = r.Y, w = r.Width, h = r.Height;
            PointF[] body =
            {
                new PointF(x + w * 0.06f, y + h * 0.37f), new PointF(x + w * 0.26f, y + h * 0.37f),
                new PointF(x + w * 0.50f, y + h * 0.15f), new PointF(x + w * 0.50f, y + h * 0.85f),
                new PointF(x + w * 0.26f, y + h * 0.63f), new PointF(x + w * 0.06f, y + h * 0.63f)
            };
            using (Pen p = new Pen(c, 1.4f * k))
            {
                p.LineJoin = LineJoin.Round;
                p.StartCap = LineCap.Round;
                p.EndCap = LineCap.Round;
                g.DrawPolygon(p, body);
                if (muted)
                {
                    g.DrawLine(p, x + w * 0.64f, y + h * 0.36f, x + w * 0.92f, y + h * 0.64f);
                    g.DrawLine(p, x + w * 0.92f, y + h * 0.36f, x + w * 0.64f, y + h * 0.64f);
                    return;
                }
                int waves = level <= 0 ? 0 : level <= 33 ? 1 : level <= 66 ? 2 : 3;
                float cx = x + w * 0.50f, cyy = y + h * 0.5f;
                for (int i = 1; i <= waves; i++)
                {
                    float rad = w * (0.03f + 0.15f * i);
                    g.DrawArc(p, cx - rad, cyy - rad, rad * 2, rad * 2, -48, 96);
                }
            }
        }

        // earTag: 0 - без подписи, 1 - «в ухе», 2 - «вынут» (кольцо приглушено), 3 - «в футляре».
        static void DrawBattery(Graphics g, float cx, float top, float d, int value, bool charging, bool fresh, string label, int earTag, Theme t, float k)
        {
            float stroke = 5 * k;
            RectangleF rr = new RectangleF(cx - d / 2 + stroke / 2, top + stroke / 2, d - stroke, d - stroke);
            using (Pen track = new Pen(t.Track, stroke)) g.DrawEllipse(track, rr);
            if (earTag != 0)
                using (Font f = UiFont(10.5f * k, false))
                using (Brush b = new SolidBrush(earTag == 1 ? t.Good : t.TextMuted))
                using (StringFormat sf = Center())
                    g.DrawString(EarTags[earTag], f, b, new RectangleF(cx - d, top + d + 21 * k, d * 2, (EarTagH + 2) * k), sf);
            if (value >= 0)
            {
                Color c = fresh ? LevelColor(value, t) : t.TextMuted;
                if (earTag == 2) c = Color.FromArgb(115, c);
                using (Pen p = new Pen(c, stroke))
                {
                    p.StartCap = LineCap.Round;
                    p.EndCap = LineCap.Round;
                    if (value >= 100) g.DrawEllipse(p, rr);
                    else g.DrawArc(p, rr, -90, Math.Max(1f, 360f * value / 100f));
                }
            }
            using (Font f = UiFont(14f * k, true))
            using (Brush b = new SolidBrush(value >= 0 && fresh ? t.Text : t.TextMuted))
            using (StringFormat sf = Center())
                g.DrawString(value >= 0 ? value + "%" : "—", f, b, new RectangleF(cx - d / 2, top, d, d), sf);

            using (Font f = UiFont(12f * k, false))
            using (Brush b = new SolidBrush(t.TextSecondary))
            {
                SizeF sz = g.MeasureString(label, f);
                float boltW = charging ? 12 * k : 0;
                float x = cx - (sz.Width + boltW) / 2;
                float y = top + d + 5 * k;
                g.DrawString(label, f, b, x, y);
                if (charging) DrawBolt(g, new RectangleF(x + sz.Width + 3 * k, y + 3 * k, 8 * k, 12 * k), t.Good);
            }
        }

        static void DrawButton(Graphics g, RectangleF r, string text, bool primary, bool hover, bool busy, Theme t, float k)
        {
            bool accent = primary && !busy;
            Color fill = accent ? (hover ? Shade(t.Accent, t.Dark ? -0.10f : 0.12f) : t.Accent) : (hover ? t.ButtonHover : t.ButtonBg);
            Color fg = accent ? t.OnAccent : (busy ? t.TextMuted : t.Text);
            using (GraphicsPath path = RoundRect(r, 4 * k))
            {
                using (Brush b = new SolidBrush(fill)) g.FillPath(b, path);
                if (!accent) using (Pen p = new Pen(t.ButtonBorder, Math.Max(1f, k))) g.DrawPath(p, path);
            }
            using (Font f = UiFont(12.5f * k, false))
            using (Brush b = new SolidBrush(fg))
            using (StringFormat sf = Center())
                g.DrawString(text, f, b, r, sf);
        }

        public static void DrawHeadphones(Graphics g, RectangleF r, Color c, float stroke)
        {
            using (Pen p = new Pen(c, stroke))
            {
                p.StartCap = LineCap.Round;
                p.EndCap = LineCap.Round;
                g.DrawArc(p, new RectangleF(r.X + r.Width * 0.14f, r.Y + r.Height * 0.10f, r.Width * 0.72f, r.Height * 0.80f), 180, 180);
            }
            float cw = r.Width * 0.26f, ch = r.Height * 0.40f, cy = r.Y + r.Height * 0.48f;
            using (Brush b = new SolidBrush(c))
            {
                using (GraphicsPath gp = RoundRect(new RectangleF(r.X + r.Width * 0.06f, cy, cw, ch), cw * 0.4f)) g.FillPath(b, gp);
                using (GraphicsPath gp = RoundRect(new RectangleF(r.Right - r.Width * 0.06f - cw, cy, cw, ch), cw * 0.4f)) g.FillPath(b, gp);
            }
        }

        static void DrawBolt(Graphics g, RectangleF r, Color c)
        {
            PointF[] pts =
            {
                new PointF(r.X + r.Width * 0.62f, r.Y),
                new PointF(r.X + r.Width * 0.05f, r.Y + r.Height * 0.58f),
                new PointF(r.X + r.Width * 0.45f, r.Y + r.Height * 0.58f),
                new PointF(r.X + r.Width * 0.32f, r.Bottom),
                new PointF(r.X + r.Width * 0.95f, r.Y + r.Height * 0.38f),
                new PointF(r.X + r.Width * 0.55f, r.Y + r.Height * 0.38f)
            };
            using (Brush b = new SolidBrush(c)) g.FillPolygon(b, pts);
        }

        // Иконка в трее: значок наушников, кольцо заряда и точка-индикатор (телефон или низкий заряд).
        public static Bitmap TrayBitmap(int size, ViewState s, Theme t)
        {
            Bitmap bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.Clear(Color.Transparent);

                Color fg = t.Dark ? Color.White : Color.FromArgb(0x1A, 0x1A, 0x1A);
                bool on = s.Link == PcLink.Connected;
                if (on && s.IconPercent && s.Lowest >= 0)
                {
                    DrawPercentIcon(g, size, s.Lowest, fg, t);
                    return bmp;
                }
                float stroke = Math.Max(1.5f, size / 10f);
                RectangleF ring = new RectangleF(stroke / 2, stroke / 2, size - stroke, size - stroke);
                using (Pen p = new Pen(Color.FromArgb(on ? 90 : 60, fg), stroke)) g.DrawEllipse(p, ring);
                if (s.Lowest >= 0)
                {
                    using (Pen p = new Pen(on ? LevelColor(s.Lowest, t) : Color.FromArgb(170, fg), stroke))
                    {
                        p.StartCap = LineCap.Round;
                        p.EndCap = LineCap.Round;
                        if (s.Lowest >= 100) g.DrawEllipse(p, ring);
                        else g.DrawArc(p, ring, -90, Math.Max(1f, 360f * s.Lowest / 100f));
                    }
                }
                float inset = size * 0.24f;
                DrawHeadphones(g, new RectangleF(inset, inset, size - inset * 2, size - inset * 2), Color.FromArgb(on ? 255 : 160, fg), Math.Max(1.2f, size / 14f));

                Color? badge = null;
                if (on && s.Lowest >= 0 && s.Lowest <= 20) badge = t.Bad;
                else if (!on && s.StatusTone == Tone.Info) badge = t.Accent;
                if (badge.HasValue)
                {
                    float bd = size * 0.38f, bx = size - bd, by = size - bd;
                    g.CompositingMode = CompositingMode.SourceCopy;
                    using (Brush clear = new SolidBrush(Color.Transparent)) g.FillEllipse(clear, bx - 1, by - 1, bd + 2, bd + 2);
                    g.CompositingMode = CompositingMode.SourceOver;
                    using (Brush b = new SolidBrush(badge.Value)) g.FillEllipse(b, bx, by, bd, bd);
                }
            }
            return bmp;
        }

        public static string IconKey(ViewState s, Theme t, int size)
        {
            return size + "|" + t.Dark + "|" + s.Link + "|" + s.Lowest + "|" + s.StatusTone + "|" + t.Accent.ToArgb() + "|" + s.IconPercent;
        }

        // Цифры 3x5 точек: на значке 16x16 обычный шрифт не читается, а такие остаются чёткими при любом масштабе экрана.
        static readonly string[] Digits =
        {
            "111101101101111", "010110010010111", "111001111100111", "111001111001111", "101101111001001",
            "111100111001111", "111100111101111", "111001001001001", "111101111101111", "111101111001111",
        };

        // Размеры значка с процентом: клетка, ширина цифр и зазор между ними (100 - узкая единица и два нуля).
        public static void PercentLayout(int size, int value, out int cell, out int gap, out int width)
        {
            cell = Math.Max(1, size / 8);
            if (value >= 100) { gap = Math.Max(1, cell / 2); width = cell * 7 + gap * 2; }
            else if (value >= 10) { gap = cell; width = cell * 6 + gap; }
            else { gap = 0; width = cell * 3; }
        }

        // Значок «цифра заряда и полоска под ней» (меньший из двух наушников), когда наушники подключены к ПК.
        static void DrawPercentIcon(Graphics g, int size, int value, Color fg, Theme t)
        {
            value = Math.Max(0, Math.Min(100, value));
            g.SmoothingMode = SmoothingMode.None;
            g.PixelOffsetMode = PixelOffsetMode.None;
            int cell, gap, width;
            PercentLayout(size, value, out cell, out gap, out width);
            int barW = Math.Min(size, cell * 7), height = cell * 5 + cell + cell;       // цифры, зазор, полоска
            int x = (size - width) / 2, y = (size - height) / 2;
            bool low = value <= 20;
            using (Brush b = new SolidBrush(low ? t.Bad : fg))
            {
                string text = value.ToString();
                for (int i = 0; i < text.Length; i++)
                {
                    bool narrow = value >= 100 && i == 0;
                    string glyph = Digits[text[i] - '0'];
                    for (int row = 0; row < 5; row++)
                        for (int col = 0; col < 3; col++)
                        {
                            if (narrow ? col != 0 : glyph[row * 3 + col] != '1') continue;
                            g.FillRectangle(b, x + col * cell, y + row * cell, cell, cell);
                        }
                    x += (narrow ? cell : cell * 3) + gap;
                }
            }
            int bx = (size - barW) / 2, by = y + cell * 6;
            using (Brush track = new SolidBrush(Color.FromArgb(90, fg))) g.FillRectangle(track, bx, by, barW, cell);
            using (Brush fill = new SolidBrush(low ? t.Bad : LevelColor(value, t)))
                g.FillRectangle(fill, bx, by, Math.Max(cell, (int)Math.Round(barW * value / 100.0)), cell);
        }

        public static Color LevelColor(int v, Theme t)
        {
            return v >= 50 ? t.Good : v > 20 ? t.Warn : t.Bad;
        }

        static Color ToneColor(Tone tone, Theme t)
        {
            switch (tone)
            {
                case Tone.Good: return t.Good;
                case Tone.Info: return t.Accent;
                case Tone.Bad: return t.Bad;
                case Tone.Warn: return t.Warn;
                default: return t.TextMuted;
            }
        }

        static string Ago(int seconds)
        {
            if (seconds < 3600) return Math.Max(1, seconds / 60) + " мин назад";
            return (seconds / 3600) + " ч назад";
        }

        static Color Shade(Color c, float f)
        {
            if (f >= 0) return Color.FromArgb(c.A, (int)(c.R + (255 - c.R) * f), (int)(c.G + (255 - c.G) * f), (int)(c.B + (255 - c.B) * f));
            float m = 1 + f;
            return Color.FromArgb(c.A, (int)(c.R * m), (int)(c.G * m), (int)(c.B * m));
        }

        public static GraphicsPath RoundRect(RectangleF r, float radius)
        {
            GraphicsPath path = new GraphicsPath();
            float d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
            if (d <= 0.5f) { path.AddRectangle(r); return path; }
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        static Font UiFont(float px, bool semibold)
        {
            return new Font(semibold ? "Segoe UI Semibold" : "Segoe UI", px, FontStyle.Regular, GraphicsUnit.Pixel);
        }

        static StringFormat Center()
        {
            StringFormat sf = new StringFormat();
            sf.Alignment = StringAlignment.Center;
            sf.LineAlignment = StringAlignment.Center;
            sf.FormatFlags = StringFormatFlags.NoWrap;
            return sf;
        }

        static StringFormat Ellipsis()
        {
            StringFormat sf = new StringFormat();
            sf.Trimming = StringTrimming.EllipsisCharacter;
            sf.FormatFlags = StringFormatFlags.NoWrap;
            return sf;
        }
    }

    // ===================================================================== окно-панель у трея
    public sealed class FlyoutForm : Form
    {
        readonly TrayApp app;
        readonly bool peek;
        ViewState state;
        Theme theme;
        float k = 1f;
        FlyoutHit hit;
        int hover, pressed, wheel;
        bool dragging, seeking;
        double seekPreview = -1;
        System.Windows.Forms.Timer tick;
        bool roundedBySystem;
        System.Windows.Forms.Timer autoClose;

        public FlyoutForm(TrayApp app, ViewState state, Theme theme, bool peek)
        {
            this.app = app;
            this.state = state;
            this.theme = theme;
            this.peek = peek;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            TopMost = !peek;               // всплывающее окно получает «поверх всех» через стиль окна, без активации
            StartPosition = FormStartPosition.Manual;
            AutoScaleMode = AutoScaleMode.None;
            KeyPreview = true;
            Text = AppInfo.Name;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            k = Native.SystemScale();
            ClientSize = new Size((int)Math.Round(Painter.LogicalWidth * k), (int)Math.Round(Painter.LogicalHeight * k));
            BackColor = theme.Bg;
            // пока трек играет, время и полоса идут
            tick = new System.Windows.Forms.Timer();
            tick.Interval = 500;
            tick.Tick += delegate
            {
                MediaInfo m = state != null ? state.Media : null;
                if (m != null && m.Playing && m.HasTimeline && !seeking) Invalidate();
            };
            tick.Start();
        }

        public bool IsPeek { get { return peek; } }

        // Закрыть, когда мышь уйдёт с панели (для всплывающего окна и если Windows не дала панели фокус).
        void StartAutoClose()
        {
            if (autoClose != null) return;
            autoClose = new System.Windows.Forms.Timer();
            autoClose.Interval = 6000;
            autoClose.Tick += delegate { if (!dragging && !Bounds.Contains(Cursor.Position)) Close(); };
            autoClose.Start();
        }

        protected override bool ShowWithoutActivation { get { return peek; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080;                    // WS_EX_TOOLWINDOW: не показывать в Alt+Tab
                if (peek) cp.ExStyle |= 0x08000000 | 0x00000008;   // WS_EX_NOACTIVATE | WS_EX_TOPMOST: поверх всех, не отнимая фокус
                return cp;
            }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            roundedBySystem = Native.TryRoundCorners(Handle, theme.Border);
        }

        // anchor - точка щелчка по значку в трее; null - в правом нижнем углу (всплывающее окно, запуск из меню «Пуск»).
        public void ShowNear(Point? anchor)
        {
            Rectangle wa, bounds;
            int m = (int)(12 * k);
            if (peek || !anchor.HasValue)
            {
                wa = Screen.PrimaryScreen.WorkingArea;
                Location = new Point(wa.Right - Width - m, wa.Bottom - Height - m);
            }
            else
            {
                Point a = anchor.Value;
                Screen scr = Screen.FromPoint(a);
                wa = scr.WorkingArea;
                bounds = scr.Bounds;
                int x = Math.Max(wa.Left + m, Math.Min(a.X - Width / 2, wa.Right - Width - m));
                int y;
                if (wa.Top > bounds.Top && a.Y < wa.Top) y = wa.Top + m;                 // панель задач сверху
                else if (wa.Right < bounds.Right && a.X >= wa.Right) { x = wa.Right - Width - m; y = Math.Max(wa.Top + m, Math.Min(a.Y - Height / 2, wa.Bottom - Height - m)); }
                else if (wa.Left > bounds.Left && a.X < wa.Left) { x = wa.Left + m; y = Math.Max(wa.Top + m, Math.Min(a.Y - Height / 2, wa.Bottom - Height - m)); }
                else y = wa.Bottom - Height - m;
                Location = new Point(x, y);
            }
            Show();
            if (peek) { StartAutoClose(); return; }
            Activate();
            Native.SetForegroundWindow(Handle);
            if (Native.GetForegroundWindow() != Handle) StartAutoClose();   // Windows не дала фокус: закроется сама
        }

        public void ActivatePanel()
        {
            Native.SetForegroundWindow(Handle);
            Activate();
        }

        public void UpdateState(ViewState s, Theme t)
        {
            state = s;
            theme = t;
            BackColor = t.Bg;
            Invalidate();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            hit = Painter.DrawFlyout(e.Graphics, ClientSize, state, theme, k, hover, dragging, roundedBySystem, seeking ? seekPreview : -1);
        }

        int HitTest(Point p) { return hit == null ? FlyoutHit.None : hit.Test(p); }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            if (dragging) { app.SetVolume(hit.LevelAt(e.X)); return; }
            if (seeking) { seekPreview = hit.ProgressAt(e.X); Invalidate(); return; }
            int h = HitTest(e.Location);
            if (h != hover) { hover = h; Cursor = h != FlyoutHit.None ? Cursors.Hand : Cursors.Default; Invalidate(); }
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button != MouseButtons.Left) return;
            pressed = HitTest(e.Location);
            if (pressed == FlyoutHit.MediaSeek)
            {
                seeking = true;
                Capture = true;
                seekPreview = hit.ProgressAt(e.X);
                Invalidate();
                return;
            }
            if (pressed != FlyoutHit.VolumeSlider) return;
            dragging = true;
            Capture = true;
            app.SetVolume(hit.LevelAt(e.X));
            Invalidate();
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (seeking)
            {
                seeking = false;
                Capture = false;
                app.SeekMedia(hit.ProgressAt(e.X));
                seekPreview = -1;
                Invalidate();
                return;
            }
            if (!dragging) return;
            dragging = false;
            Capture = false;
            Invalidate();
        }

        protected override void OnMouseCaptureChanged(EventArgs e)
        {
            base.OnMouseCaptureChanged(e);
            if (dragging && !Capture) { dragging = false; Invalidate(); }
            if (seeking && !Capture) { seeking = false; seekPreview = -1; Invalidate(); }
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            if (hover != 0 && !dragging) { hover = 0; Invalidate(); }
        }

        protected override void OnMouseClick(MouseEventArgs e)
        {
            base.OnMouseClick(e);
            if (e.Button != MouseButtons.Left) return;
            int h = HitTest(e.Location);
            if (h != pressed) return;     // нажали в одном месте, отпустили в другом (протащили ползунок до кнопки)
            if (h == FlyoutHit.PrimaryButton) app.PrimaryAction();
            else if (h == FlyoutHit.SecondaryButton) { app.OpenBluetoothSettings(); Close(); }
            else if (h == FlyoutHit.SpeakerIcon) app.ToggleMute();
            else if (h == FlyoutHit.MediaPrevious || h == FlyoutHit.MediaPlayPause || h == FlyoutHit.MediaNextTrack) app.MediaCommand(h);
            else if (h == FlyoutHit.MediaOpenApp)
            {
                app.OpenMediaApp();     // окно программы выходит вперёд, панель закроется, потеряв фокус
                if (peek) Close();
            }
        }

        // Колесо мыши над панелью: ±2% за щелчок колеса, как у регулятора громкости Windows.
        protected override void OnMouseWheel(MouseEventArgs e)
        {
            base.OnMouseWheel(e);
            if (hit == null || !hit.SliderEnabled) return;
            wheel += e.Delta;
            int steps = wheel / 120;
            if (steps == 0) return;
            wheel -= steps * 120;
            app.NudgeVolume(steps * 2);
        }

        protected override bool IsInputKey(Keys keyData)
        {
            Keys key = keyData & Keys.KeyCode;
            if (key == Keys.Up || key == Keys.Down || key == Keys.Left || key == Keys.Right) return true;
            return base.IsInputKey(keyData);
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            base.OnKeyDown(e);
            if (e.KeyCode == Keys.Escape) { Close(); return; }
            if (hit == null || !hit.SliderEnabled) return;
            if (e.KeyCode == Keys.Up || e.KeyCode == Keys.Right) app.NudgeVolume(2);
            else if (e.KeyCode == Keys.Down || e.KeyCode == Keys.Left) app.NudgeVolume(-2);
        }

        protected override void OnActivated(EventArgs e)
        {
            base.OnActivated(e);
            // панель получила фокус (например, по щелчку) - дальше она закроется обычным образом, при потере фокуса
            if (!peek && autoClose != null) { autoClose.Dispose(); autoClose = null; }
        }

        protected override void OnDeactivate(EventArgs e)
        {
            base.OnDeactivate(e);
            if (!peek) Close();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (autoClose != null) autoClose.Dispose();
            tick.Dispose();
            app.OnFlyoutClosed(this);
            base.OnFormClosed(e);
        }
    }

    // Невидимое окно только для получения WM_HOTKEY.
    public sealed class HotkeyWindow : NativeWindow, IDisposable
    {
        const int WM_HOTKEY = 0x0312;
        bool registered;
        public event Action Pressed;

        public HotkeyWindow()
        {
            CreateParams cp = new CreateParams();
            cp.Parent = new IntPtr(-3);  // HWND_MESSAGE
            CreateHandle(cp);
        }

        public bool Register(uint modifiers, uint vk)
        {
            if (registered) return true;
            registered = Native.RegisterHotKey(Handle, 1, modifiers | Hotkeys.MOD_NOREPEAT, vk);
            return registered;
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_HOTKEY)
            {
                Action h = Pressed;
                if (h != null) h();
            }
            base.WndProc(ref m);
        }

        public void Dispose()
        {
            if (registered) Native.UnregisterHotKey(Handle, 1);
            DestroyHandle();
        }
    }

    // ===================================================================== приложение в трее
    public sealed class TrayApp : ApplicationContext
    {
        readonly Options opt;
        readonly SynchronizationContext ui;
        readonly NotifyIcon icon;
        readonly ContextMenuStrip menu;
        readonly ToolStripMenuItem miAction, miLidPopup, miLowBattery, miVolume, miAutostart, miDevices;
        readonly ToolStripMenuItem miEarPause, miEarSpeakers, miKeepAlive, miIconPercent;
        readonly EarGuard ears = new EarGuard();
        System.Windows.Forms.Timer earTimer;      // отложенные шаги датчика «в ухе»: колонки после паузы, музыка после возврата звука
        EarActions earPending;
        readonly HotkeyWindow hotkey;
        PodsTracker tracker = new PodsTracker();
        AudioMonitor monitor;
        readonly System.Windows.Forms.Timer clockTimer;
        readonly EventWaitHandle showEvent, quitEvent;
        readonly RegisteredWaitHandle showWait, quitWait;
        BtDeviceInfo device;                  // выбранные наушники среди сопряжённых (null - не нашлись)
        bool appleDevice = true;              // AirPods/Beats: заряд из их рекламы; иначе - из Windows
        bool exiting;
        System.Windows.Forms.Timer hotkeyRetry;
        int hotkeyAttempts;
        uint hkMods, hkVk;
#if !NO_WINRT
        BleScanner ble;
#endif
        bool bleAvailable = true;
        FlyoutForm flyout;
        DateTime flyoutClosedUtc = DateTime.MinValue, lastPeekUtc = DateTime.MinValue;
        Theme theme;
        IntPtr lastHicon = IntPtr.Zero;
        string lastIconKey;
        volatile PcLink link = PcLink.Unknown;
        string title;
        AudioState audio;
        MediaController media;
        MediaInfo mediaInfo = new MediaInfo();
        int uiSeq, pendingVolume = -1, pendingMute = -1;   // изменения из панели, которые фоновый поток ещё не применил
        int busy;
        string busyText;
        DateTime connectFailedUtc = DateTime.MinValue;
        bool notified20, notified10, notifiedCase;

        public static int Run(Options o)
        {
            bool first;
            Mutex single = new Mutex(true, @"Local\ConnectAirPods.Tray", out first);
            if (!first)
            {
                if (o.ShowPanel) SignalShow();      // программа уже в трее: пусть она откроет панель
                return 0;
            }
            Log.Init();
            Log.Write("Запуск " + AppInfo.Version + ": устройство '" + o.Name + "', сочетание " + o.Hotkey + (o.ShowPanel ? ", открыть панель" : ""));
            Native.MakeDpiAware();
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e) { Log.Write("Ошибка интерфейса: " + e.Exception); };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs e) { Log.Write("Необработанная ошибка: " + e.ExceptionObject); };
            TrayApp app = new TrayApp(o);
            Application.Run(app);
            GC.KeepAlive(single);
            return 0;
        }

        static void SignalShow()
        {
            try
            {
                bool created;
                using (EventWaitHandle ev = new EventWaitHandle(false, EventResetMode.AutoReset, AppInfo.ShowEventName, out created))
                {
                    if (created) return;                    // первая копия ещё запускается
                    Native.AllowSetForegroundWindow(-1);    // ASFW_ANY: разрешить ей вывести панель на передний план
                    ev.Set();
                }
            }
            catch (Exception) { }
        }

        TrayApp(Options o)
        {
            opt = o;
            ui = new WindowsFormsSynchronizationContext();
            SynchronizationContext.SetSynchronizationContext(ui);
            theme = Theme.FromSystem();
            ResolveDevice();
            audio = new AudioState();
            audio.MemoryStereo = VolumeGuard.Clamp(AudioMonitor.LoadVolume("Volume", DeviceKey));
            tracker.Anchor = PodsAnchor.Parse(Settings.GetString("PodsAnchor", null));
            if (tracker.Anchor != null)
                Log.Write(string.Format("Последний заряд наших: {0}, Л {1} П {2}, {3:0} мин назад", ApplePacket.ModelName(tracker.Anchor.Model),
                    tracker.Anchor.Left, tracker.Anchor.Right, tracker.Anchor.AgeMinutes(DateTime.UtcNow)));

            menu = new ContextMenuStrip();
            menu.ShowImageMargin = false;
            menu.ShowCheckMargin = true;
            ToolStripMenuItem miOpen = new ToolStripMenuItem("Открыть панель", null, delegate { ShowFlyout(false, Cursor.Position); });
            miOpen.Font = new Font(miOpen.Font, FontStyle.Bold);
            miAction = new ToolStripMenuItem("Подключить к ПК", null, delegate { PrimaryAction(); });
            miVolume = new ToolStripMenuItem("Запоминать громкость наушников", null, delegate
            {
                Toggle(miVolume, "RestoreVolume");
                monitor.RestoreEnabled = miVolume.Checked;
                Refresh();
            });
            miLidPopup = new ToolStripMenuItem("Окно при открытии футляра", null, delegate { Toggle(miLidPopup, "LidPopup"); });
            miLowBattery = new ToolStripMenuItem("Уведомлять о низком заряде", null, delegate { Toggle(miLowBattery, "LowBattery"); });
            miAutostart = new ToolStripMenuItem("Запускать вместе с Windows", null, delegate { ToggleAutostart(); });
            miDevices = new ToolStripMenuItem("Наушники");
            miDevices.DropDownItems.Add(new ToolStripMenuItem("…"));      // чтобы была стрелка; список - при открытии
            miDevices.DropDownOpening += delegate { FillDevicesMenu(); };
            miEarPause = new ToolStripMenuItem("Пауза, когда вынули наушник", null, delegate { Toggle(miEarPause, "EarPause"); EarSettingsChanged(); });
            miEarSpeakers = new ToolStripMenuItem("Звук на колонки, когда сняли оба", null, delegate { Toggle(miEarSpeakers, "EarSpeakers"); EarSettingsChanged(); });
            miKeepAlive = new ToolStripMenuItem("Звук без задержки", null, delegate { Toggle(miKeepAlive, "KeepAlive"); UpdateKeepAlive(); });
            miIconPercent = new ToolStripMenuItem("Процент заряда на значке", null, delegate { Toggle(miIconPercent, "IconPercent"); Refresh(); });
            miEarPause.Checked = Settings.GetBool("EarPause", true);
            miEarSpeakers.Checked = Settings.GetBool("EarSpeakers", true);
            miKeepAlive.Checked = Settings.GetBool("KeepAlive", true);
            miIconPercent.Checked = Settings.GetBool("IconPercent", true);
            ears.PauseEnabled = miEarPause.Checked;
            ears.SpeakersEnabled = miEarSpeakers.Checked;
            miVolume.Checked = Settings.GetBool("RestoreVolume", true);
            miLidPopup.Checked = Settings.GetBool("LidPopup", true);
            miLowBattery.Checked = Settings.GetBool("LowBattery", true);
            miAutostart.Checked = Autostart.IsEnabled();
            menu.Items.Add(miOpen);
            menu.Items.Add(miAction);
            menu.Items.Add(miDevices);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(miEarPause);
            menu.Items.Add(miEarSpeakers);
            menu.Items.Add(miKeepAlive);
            menu.Items.Add(miIconPercent);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(miVolume);
            menu.Items.Add(miLidPopup);
            menu.Items.Add(miLowBattery);
            menu.Items.Add(miAutostart);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("Параметры Bluetooth", null, delegate { OpenBluetoothSettings(); }));
            menu.Items.Add(new ToolStripMenuItem("Журнал", null, delegate { OpenLog(); }));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("Выход", null, delegate { ExitApp(); }));
            menu.Opening += delegate
            {
                miAction.Text = link == PcLink.Connected ? "Отдать телефону" : "Подключить к ПК";
                miAutostart.Checked = Autostart.IsEnabled();      // могли выключить в Диспетчере задач
                miEarPause.Enabled = miEarSpeakers.Enabled = appleDevice && bleAvailable;   // датчик «в ухе» есть только у AirPods и Beats
                ApplyMenuTheme();
            };
            ApplyMenuTheme();

            icon = new NotifyIcon();
            icon.ContextMenuStrip = menu;
            icon.MouseClick += delegate(object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) ToggleFlyout(); };
            icon.BalloonTipClicked += delegate { ShowFlyout(false, null); };
            Refresh();
            icon.Visible = true;

            hotkey = new HotkeyWindow();
            hotkey.Pressed += PrimaryAction;
            RegisterHotkey();

            StartMonitor();

            try { StartMedia(); }
            catch (Exception ex)
            {
                media = null;
                Log.Write("Медиа: плеер Windows недоступен, кнопки работают как мультимедийные клавиши (" + ex.Message + ")");
            }

            clockTimer = new System.Windows.Forms.Timer();
            clockTimer.Interval = 15000;                    // обновлять «N мин назад» и свежесть данных
            clockTimer.Tick += delegate { Refresh(); LogBleStats(); };
            clockTimer.Start();

            StartBle();
            SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;

            // повторный запуск (меню «Пуск», ярлык) просит открыть панель
            showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, AppInfo.ShowEventName);
            showWait = ThreadPool.RegisterWaitForSingleObject(showEvent, delegate { ui.Post(delegate { ShowFromOutside(); }, null); },
                                                              null, Timeout.Infinite, false);
            // установщик (MSI) просит закрыться перед обновлением или удалением
            quitEvent = new EventWaitHandle(false, EventResetMode.AutoReset, AppInfo.QuitEventName);
            quitWait = ThreadPool.RegisterWaitForSingleObject(quitEvent, delegate { ui.Post(delegate { Log.Write("Установщик попросил закрыться"); ExitApp(); }, null); },
                                                              null, Timeout.Infinite, true);

            if (o.FirstRun)
                icon.ShowBalloonTip(8000, "AirPods теперь в трее",
                    "Нажмите на значок наушников у часов. Если его не видно - нажмите «^» и перетащите значок на панель задач.",
                    ToolTipIcon.Info);
            else if (o.Updated)
                icon.ShowBalloonTip(8000, AppInfo.Name + " " + AppInfo.Version,
                    "Новое: пауза, когда вынули наушник; звук на колонки, когда сняли оба; звук без задержки; процент заряда на значке. Всё выключается в меню значка.",
                    ToolTipIcon.Info);
            if (o.ShowPanel) ui.Post(delegate { ShowFlyout(false, null); }, null);
        }

        // ------------------------------------------------------------- данные
        // ------------------------------------------------------------- какие наушники
        string DeviceKey { get { return device != null ? device.Name : opt.Name; } }
        string Brand { get { return appleDevice ? "AirPods" : "Наушники"; } }

        // Найти наушники среди сопряжённых по имени из настроек; узнать, Apple ли это и какая модель.
        void ResolveDevice()
        {
            device = null;
            BtDetails details = null;
            try
            {
                List<BtDeviceInfo> paired = BluetoothDevices.PairedAudio();
                device = BluetoothDevices.Match(paired, opt.Name);
                if (device == null && string.IsNullOrEmpty(Settings.GetString("DeviceName", null)))
                {
                    device = BluetoothDevices.OnlyChoice(paired);       // новая установка, наушники не AirPods: взять единственные
                    if (device != null) { opt.Name = device.Name; Settings.SetString("DeviceName", device.Name); }
                }
                if (device != null) details = BluetoothDevices.Details(device.Address);
            }
            catch (Exception ex) { Log.Write("Bluetooth: " + ex.Message); }
            appleDevice = BluetoothDevices.LooksApple(details, DeviceKey);
            tracker.ExpectedModel = details != null && details.IsApple && details.Product > 0 && ApplePacket.FilterableModel((ushort)details.Product)
                                    ? (ushort)details.Product : (ushort)0;
            Log.Write("Наушники: " + (device != null ? device.Name + " (" + device.AddressHex + ")" : "«" + opt.Name + "» не найдены среди сопряжённых") +
                      (appleDevice ? ", Apple" + (tracker.ExpectedModel != 0 ? " " + ApplePacket.ModelName(tracker.ExpectedModel) : "")
                                   : ", заряд - из Windows" + (details != null && details.Battery >= 0 ? " (" + details.Battery + "%)" : "")));
        }

        void StartMonitor()
        {
            monitor = new AudioMonitor(DeviceKey, device != null ? device.Address : 0);
            monitor.RestoreEnabled = miVolume.Checked;
            AudioMonitor m = monitor;
            m.Changed += delegate(AudioState a) { ui.Post(delegate { if (m == monitor) OnAudio(a); }, null); };
            UpdateKeepAlive();
            m.Start();
        }

        // ------------------------------------------------------------- датчик «в ухе»
        void EarSettingsChanged()
        {
            ears.PauseEnabled = miEarPause.Checked;
            ears.SpeakersEnabled = miEarSpeakers.Checked;
            Refresh();
        }

        // Тихий поток нужен, только пока наушники подключены и надеты: иначе он зря мешал бы компьютеру засыпать.
        void UpdateKeepAlive()
        {
            if (monitor == null) return;
            bool wanted = link == PcLink.Connected && (!appleDevice || !bleAvailable || !ears.Known || ears.Count > 0);
            monitor.SetKeepAlive(miKeepAlive.Checked, wanted);
        }

        void EarReset()
        {
            ears.Reset();
            earPending = EarActions.None;
            if (earTimer != null) earTimer.Stop();
        }

        // Пакет от наших наушников: вынули или вставили?
        void EarStep(PodsReport a)
        {
            if (link != PcLink.Connected || audio == null || audio.Headset)      // не на ПК или идёт звонок - не вмешиваемся
            {
                if (ears.Known) EarReset();
                return;
            }
            DateTime now = DateTime.UtcNow;
            if (!ears.Accepts(a.Address, now)) return;
            bool playingHere = mediaInfo.Available && mediaInfo.Playing && audio.OursDefault;
            EarActions act = ears.Offer(a.LeftInEar, a.RightInEar, playingHere, audio.OnSpeakers, now);
            if (act != EarActions.None) ApplyEar(act);
            UpdateKeepAlive();
        }

        void ApplyEar(EarActions act)
        {
            Log.Write(string.Format("Датчик «в ухе»: левый {0}, правый {1} -{2}{3}{4}{5}", ears.Left ? "в ухе" : "вынут", ears.Right ? "в ухе" : "вынут",
                (act & EarActions.Pause) != 0 ? " пауза" : "", (act & EarActions.ToSpeakers) != 0 ? " звук на колонки" : "",
                (act & EarActions.ToHeadphones) != 0 ? " звук в наушники" : "", (act & EarActions.Resume) != 0 ? " продолжить" : ""));
            earPending = EarActions.None;
            if (earTimer != null) earTimer.Stop();
            if ((act & EarActions.Pause) != 0) MediaExact(true);
            if ((act & EarActions.ToHeadphones) != 0) monitor.RequestRoute(false, false);
            if ((act & EarActions.ToSpeakers) != 0)
            {
                // сначала пауза, потом колонки: иначе хвост трека прозвучал бы на всю комнату
                if ((act & EarActions.Pause) != 0) EarLater(EarActions.ToSpeakers, 900);
                else monitor.RequestRoute(true, miEarPause.Checked);
            }
            if ((act & EarActions.Resume) != 0)
            {
                if ((act & EarActions.ToHeadphones) != 0) EarLater(EarActions.Resume, 700);      // сначала звук в наушники
                else MediaExact(false);
            }
        }

        void EarLater(EarActions what, int ms)
        {
            earPending = what;
            if (earTimer == null)
            {
                earTimer = new System.Windows.Forms.Timer();
                earTimer.Tick += delegate
                {
                    earTimer.Stop();
                    EarActions p = earPending;
                    earPending = EarActions.None;
                    if (link != PcLink.Connected) return;
                    if (p == EarActions.ToSpeakers && ears.Count == 0) monitor.RequestRoute(true, miEarPause.Checked);
                    else if (p == EarActions.Resume && ears.Count > 0) MediaExact(false);
                };
            }
            earTimer.Interval = ms;
            earTimer.Start();
        }

        // Пауза или продолжение текущего плеера (не переключатель) и сразу новое состояние в панели.
        void MediaExact(bool pause)
        {
            MediaController m = media;
            if (m == null) return;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try { if (pause) m.Pause(); else m.Play(); }
                catch (Exception ex) { Log.Write("Медиа: " + ex.Message); }
            });
            if (mediaInfo.Available && mediaInfo.HasSession && mediaInfo.Playing == pause)
            {
                MediaInfo c = mediaInfo.Clone();
                c.Playing = !pause;
                mediaInfo = c;
            }
            Refresh();
        }

        void FillDevicesMenu()
        {
            miDevices.DropDownItems.Clear();
            List<BtDeviceInfo> list = null;
            try { list = BluetoothDevices.PairedAudio(); }
            catch (Exception ex) { Log.Write("Bluetooth: " + ex.Message); }
            if (list == null || list.Count == 0)
            {
                ToolStripMenuItem none = new ToolStripMenuItem(list == null ? "Bluetooth недоступен" : "Нет сопряжённых наушников");
                none.Enabled = false;
                miDevices.DropDownItems.Add(none);
            }
            else
            {
                foreach (BtDeviceInfo d in list)
                {
                    BtDeviceInfo dev = d;
                    ToolStripMenuItem item = new ToolStripMenuItem(d.Name + (d.Connected ? "   · подключены" : ""), null, delegate { SelectDevice(dev); });
                    item.Checked = device != null ? device.Address == d.Address : d.Name.IndexOf(opt.Name, StringComparison.OrdinalIgnoreCase) >= 0;
                    miDevices.DropDownItems.Add(item);
                }
            }
            miDevices.DropDownItems.Add(new ToolStripSeparator());
            miDevices.DropDownItems.Add(new ToolStripMenuItem("Добавить наушники…", null, delegate { OpenPairing(); }));
            ApplyMenuTheme();
        }

        // Переключиться на другие наушники без переустановки.
        void SelectDevice(BtDeviceInfo d)
        {
            if (device != null && device.Address == d.Address) return;
            Log.Write("Выбраны наушники: " + d.Name);
            opt.Name = d.Name;
            Settings.SetString("DeviceName", d.Name);
            Settings.SetString("PodsAnchor", "");             // заряд прежних наушников больше не ориентир
            if (monitor != null) monitor.Dispose();
            tracker = new PodsTracker();
            EarReset();
            ResolveDevice();
            title = d.Name;
            link = PcLink.Unknown;
            audio = new AudioState();
            audio.MemoryStereo = VolumeGuard.Clamp(AudioMonitor.LoadVolume("Volume", DeviceKey));
            pendingVolume = pendingMute = -1;
            notified20 = notified10 = notifiedCase = false;
            StartMonitor();
            Refresh();
        }

        // Окно Windows «Добавить устройство» (сопряжение новых наушников).
        void OpenPairing()
        {
            try { Process.Start("ms-settings-connectabledevices:devicediscovery"); }
            catch (Exception) { OpenBluetoothSettings(); }
        }

        // Отдельный метод: если в Windows нет нужного API, ошибка загрузки типов поймается в конструкторе.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        void StartMedia()
        {
            MediaController m = new MediaController();
            m.Changed += delegate(MediaInfo info) { ui.Post(delegate { OnMedia(info); }, null); };
            media = m;
            m.Start();
        }

        void OnMedia(MediaInfo m)
        {
            if (m.Seq != 0 && m.Seq < mediaInfo.Seq) return;      // из фоновых потоков могут прийти не по порядку
            mediaInfo = m;
            ears.NoteMedia(m.Available && m.Playing, DateTime.UtcNow);      // музыку включили сами - датчик её больше не трогает
            Refresh();
        }

        void OnAudio(AudioState a)
        {
            bool batteryChanged = audio == null || audio.WinBattery != a.WinBattery;
            audio = a;
            if (a.Seq >= uiSeq) { pendingVolume = -1; pendingMute = -1; }
            if (a.Title != null) title = a.Title;
            tracker.LinkedToPc = a.Link == PcLink.Connected;
            if (a.Link != link)
            {
                Log.Write("Подключение к ПК: " + link + " -> " + a.Link);
                link = a.Link;
                // ошибку уже показали, а AirPods всё-таки подключились - сказать об этом
                if (link == PcLink.Connected && (DateTime.UtcNow - connectFailedUtc).TotalSeconds < 120)
                {
                    connectFailedUtc = DateTime.MinValue;
                    Notify(Brand + " подключились", "Подключились чуть позже - можно слушать.", ToolTipIcon.Info);
                }
                if (link != PcLink.Connected) EarReset();
            }
            UpdateKeepAlive();
            ViewState vs = Refresh();
            if (batteryChanged && !appleDevice) CheckBattery(vs);
        }

        void StartBle()
        {
#if NO_WINRT
            bleAvailable = false;
            Log.Write("BLE: программа собрана без Windows Runtime, заряд недоступен");
#else
            try
            {
                ble = new BleScanner();
                ble.Report += delegate(PodsReport r) { ui.Post(delegate { OnReport(r); }, null); };
                ble.StatusChanged += delegate(string st) { ui.Post(delegate { bleAvailable = st.StartsWith("сканирование Bluetooth LE запущено"); Refresh(); }, null); };
                ble.Start();
            }
            catch (Exception ex)
            {
                bleAvailable = false;
                Log.Write("BLE недоступен: " + ex);
            }
#endif
        }

        int reportsLogged, rawReports, acceptedReports, statsTicks;
        int bestRssi = -999;

        // Первые 10 минут раз в минуту пишет в журнал, сколько пакетов AirPods пришло и сколько принято.
        void LogBleStats()
        {
            if (!bleAvailable || ++statsTicks % 4 != 0 || statsTicks > 40) return;
            Log.Write(string.Format("BLE за минуту: пакетов AirPods {0} от {1} источников, принято {2}; отклонено: далеко {3}, другая модель {4}, " +
                                    "другой заряд {5}, слабее наших {6}, неполные {7}, чужие {8}, невозможный заряд {9}; выборов {10}, смен устройства {11}; " +
                                    "лучший сигнал {12} dBm, наш {13} dBm",
                rawReports, tracker.SeenAddresses.Count, acceptedReports, tracker.RejectedFar, tracker.RejectedModel,
                tracker.RejectedBattery, tracker.RejectedWeaker, tracker.RejectedPartial, tracker.RejectedStranger, tracker.RejectedImplausible,
                tracker.Elections, tracker.Switches, rawReports > 0 ? bestRssi.ToString() : "-", tracker.Current != null ? tracker.OurRssi.ToString() : "-"));
            rawReports = acceptedReports = 0;
            bestRssi = -999;
            tracker.ResetCounters();
        }

        void OnReport(PodsReport r)
        {
            if (!appleDevice) return;                         // выбраны наушники не Apple: заряд берём из Windows
            rawReports++;
            if (r.Rssi > bestRssi) bestRssi = r.Rssi;
            bool lidOpened;
            int switchesBefore = tracker.Switches;
            if (!tracker.Offer(r, DateTime.UtcNow, out lidOpened)) return;
            acceptedReports++;
            bool switched = tracker.Switches != switchesBefore;
            PodsReport a = tracker.LastAccepted ?? r;          // после выбора - выбранные наушники, а не пакет, на котором он закончился
            if (reportsLogged < 5 || lidOpened || switched)
            {
                reportsLogged++;
                Log.Write(string.Format("AirPods{0}: {1}, адрес …{2}, RSSI {3}, Л {4} П {5} Ф {6}, в ушах {7}/{8}, в футляре {9}, крышка {10}",
                    switched ? " (смена устройства: " + tracker.LastSwitchReason + ")" : "", ApplePacket.ModelName(a.Model),
                    (a.Address & 0xFFFF).ToString("X4"), a.Rssi, a.Left, a.Right, a.Case, a.LeftInEar, a.RightInEar, a.BothInCase,
                    a.LidOpen ? "открыта" : "закрыта"));
            }
            if (tracker.AnchorChanged && tracker.Anchor != null)
            {
                tracker.AnchorChanged = false;
                Settings.SetString("PodsAnchor", tracker.Anchor.Serialize());
            }
            if (switched) EarReset();                         // другие наушники - прежнее «в ухе» к ним не относится
            EarStep(a);
            ViewState s = Refresh();
            CheckBattery(s);
            if (lidOpened) MaybePeek(r);
        }

        ViewState BuildState()
        {
            DateTime now = DateTime.UtcNow;
            ViewState s = new ViewState();
            s.Title = title ?? DeviceKey;
            s.Link = link;
            s.Busy = busy != 0;
            s.BusyText = busyText;
            s.AppleDevice = appleDevice;
            if (appleDevice)
            {
                s.Pods = tracker.Current;
                s.Fresh = tracker.IsFresh(now);
                s.AgeSeconds = tracker.Current == null ? -1 : (int)(now - tracker.LastUtc).TotalSeconds;
                s.CaseAgeSeconds = tracker.CaseUtc == DateTime.MinValue ? -1 : (int)(now - tracker.CaseUtc).TotalSeconds;
            }
            // один заряд от Windows: для наушников не Apple, а для AirPods - если программа собрана без Bluetooth LE
            if (link == PcLink.Connected && audio != null && (!appleDevice || !bleAvailable)) s.SingleBattery = audio.WinBattery;
            s.IconPercent = miIconPercent.Checked;
            s.EarKnown = appleDevice && s.Fresh && s.Pods != null;
            if (link == PcLink.Connected && audio != null && appleDevice && bleAvailable)
            {
                s.OnSpeakers = audio.OnSpeakers;
                s.EarPausedSides = ears.PausedByUs ? ears.OutSides : 0;
            }
            s.HotkeyText = Hotkeys.Pretty(opt.Hotkey);
            s.BleAvailable = bleAvailable && appleDevice;
            s.Media = mediaInfo;
            FillVolume(s, audio, miVolume.Checked, pendingVolume, pendingMute);
            s.Derive();
            return s;
        }

        // Подключены - ползунок показывает и меняет громкость наушников; нет - громкость, которая будет при подключении.
        public static void FillVolume(ViewState s, AudioState a, bool restore, int pendingVolume, int pendingMute)
        {
            s.RestoreVolume = restore;
            if (s.Link == PcLink.Connected)
            {
                s.Volume = a != null ? a.Volume : -1;
                s.Muted = a != null && a.Muted;
                s.HeadsetMode = a != null && a.Headset;
                s.VolumeLive = s.Volume >= 0;
                s.VolumeEnabled = s.VolumeLive;
                if (pendingMute >= 0 && s.VolumeLive) s.Muted = pendingMute == 1;
            }
            else
            {
                s.Volume = a != null && a.MemoryStereo >= 0 ? a.MemoryStereo : VolumeGuard.DefaultStereo;
                s.VolumeLive = false;
                s.VolumeEnabled = restore;
            }
            if (pendingVolume >= 0 && s.VolumeEnabled) s.Volume = pendingVolume;
        }

        ViewState Refresh()
        {
            ViewState s = BuildState();
            int size = SystemInformation.SmallIconSize.Width;
            string key = Painter.IconKey(s, theme, size);
            if (key != lastIconKey)
            {
                using (Bitmap bmp = Painter.TrayBitmap(size, s, theme))
                {
                    IntPtr h = bmp.GetHicon();
                    Icon old = icon.Icon;
                    icon.Icon = Icon.FromHandle(h);
                    if (lastHicon != IntPtr.Zero) Native.DestroyIcon(lastHicon);
                    if (old != null) old.Dispose();
                    lastHicon = h;
                }
                lastIconKey = key;
            }
            icon.Text = s.Tooltip();
            if (flyout != null && !flyout.IsDisposed) flyout.UpdateState(s, theme);
            return s;
        }

        void CheckBattery(ViewState s)
        {
            if (!miLowBattery.Checked) return;
            if (s.Pods == null)
            {
                if (s.Link == PcLink.Connected && s.SingleBattery >= 0) CheckLow(s.SingleBattery, "Наушники");
                return;
            }
            if (!s.Fresh) return;
            if (s.Link == PcLink.Connected && s.Lowest >= 0) CheckLow(s.Lowest, Which(s.Pods, s.Lowest));
            CheckCase(s);
        }

        void CheckLow(int lowest, string which)
        {
            string what = appleDevice ? "AirPods" : DeviceKey;
            if (lowest >= 40) notified20 = notified10 = false;
            else if (lowest <= 10 && !notified10)
            {
                notified10 = notified20 = true;
                Notify(what + ": осталось " + lowest + "%", which + (appleDevice ? " скоро разрядится. Положите AirPods в футляр." : " скоро разрядятся. Поставьте их на зарядку."), ToolTipIcon.Warning);
            }
            else if (lowest <= 20 && !notified20)
            {
                notified20 = true;
                Notify(what + ": осталось " + lowest + "%", which + (appleDevice ? " разряжается." : " разряжаются."), ToolTipIcon.Warning);
            }
        }

        void CheckCase(ViewState s)
        {
            if (s.Pods.Case >= 0 && s.CaseAgeSeconds >= 0 && s.CaseAgeSeconds < 30)
            {
                if (s.Pods.Case >= 30) notifiedCase = false;
                else if (s.Pods.Case <= 10 && !s.Pods.CaseCharging && !notifiedCase)
                {
                    notifiedCase = true;
                    Notify("Футляр AirPods: " + s.Pods.Case + "%", "Поставьте футляр на зарядку.", ToolTipIcon.Warning);
                }
            }
        }

        static string Which(PodsReport p, int lowest)
        {
            bool l = p.Left == lowest && !p.LeftInCase, r = p.Right == lowest && !p.RightInCase;
            return l && r ? "Оба наушника" : l ? "Левый наушник" : "Правый наушник";
        }

        void MaybePeek(PodsReport r)
        {
            if (!miLidPopup.Checked || r.Rssi < -70) return;
            if ((DateTime.UtcNow - lastPeekUtc).TotalSeconds < 20) return;
            if (flyout != null && !flyout.IsDisposed) return;
            lastPeekUtc = DateTime.UtcNow;
            ShowFlyout(true, null);
        }

        // ------------------------------------------------------------- громкость (из панели)
        public void SetVolume(int percent)
        {
            ViewState s = BuildState();
            if (!s.VolumeEnabled) return;
            percent = Math.Max(0, Math.Min(100, percent));
            bool unmute = s.VolumeLive && s.Muted;          // как в Windows: движение ползунка включает звук
            if (percent == s.Volume && !unmute) return;
            pendingVolume = percent;
            uiSeq++;
            monitor.RequestVolume(uiSeq, percent);
            if (unmute) { pendingMute = 0; monitor.RequestMute(uiSeq, false); }
            Refresh();
        }

        public void NudgeVolume(int delta)
        {
            ViewState s = BuildState();
            if (s.VolumeEnabled && s.Volume >= 0) SetVolume(s.Volume + delta);
        }

        public void ToggleMute()
        {
            ViewState s = BuildState();
            if (!s.VolumeLive) return;
            pendingMute = s.Muted ? 0 : 1;
            uiSeq++;
            monitor.RequestMute(uiSeq, !s.Muted);
            Refresh();
        }

        // ------------------------------------------------------------- плеер (кнопки ⏮ ⏯ ⏭ в панели)
        public void MediaCommand(int button)
        {
            byte vk = button == FlyoutHit.MediaPrevious ? MediaKeys.Previous : button == FlyoutHit.MediaNextTrack ? MediaKeys.Next : MediaKeys.PlayPause;
            MediaController m = media;
            if (m == null) MediaKeys.Send(vk);
            else ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    if (vk == MediaKeys.PlayPause) m.TogglePlayPause();
                    else if (vk == MediaKeys.Next) m.Next();
                    else m.Previous();
                }
                catch (Exception ex) { Log.Write("Медиа: " + ex.Message); MediaKeys.Send(vk); }
            });
            if (vk == MediaKeys.PlayPause && mediaInfo.Available && mediaInfo.HasSession)
            {
                MediaInfo c = mediaInfo.Clone();      // сразу показать новое состояние, Windows подтвердит через мгновение
                c.Playing = !c.Playing;
                mediaInfo = c;
                Refresh();
            }
        }

        public void SeekMedia(double fraction)
        {
            MediaInfo m = mediaInfo;
            MediaController c = media;
            if (c == null || m == null || !m.HasTimeline || !m.CanSeek) return;
            TimeSpan pos = TimeSpan.FromTicks((long)(m.Duration.Ticks * Math.Max(0, Math.Min(1, fraction))));
            ThreadPool.QueueUserWorkItem(delegate
            {
                try { c.Seek(pos); } catch (Exception ex) { Log.Write("Медиа: " + ex.Message); }
            });
            MediaInfo copy = m.Clone();              // сразу показать новую позицию, плеер подтвердит
            copy.Position = pos;
            copy.PositionUtc = DateTime.UtcNow;
            mediaInfo = copy;
            Refresh();
        }

        // Щелчок по обложке или названию: вывести вперёд программу, которая играет.
        // Вызывается сразу по щелчку: только сейчас Windows разрешает нам переключить окно.
        public void OpenMediaApp()
        {
            MediaInfo m = mediaInfo;
            if (m == null || !m.HasSession || string.IsNullOrEmpty(m.AppId)) return;
            string result;
            try { result = AppSwitcher.Show(m.AppId, m.Title, m.Artist); }
            catch (Exception ex) { result = "ошибка: " + ex.Message; }
            Log.Write("Медиа: открыть " + (m.App ?? m.AppId) + " - " + result);
        }

        // ------------------------------------------------------------- действия
        public void PrimaryAction()
        {
            StartAction(link == PcLink.Connected);
        }

        void StartAction(bool disconnect)
        {
            if (Interlocked.CompareExchange(ref busy, 1, 0) != 0) return;
            busyText = disconnect ? "Отключаю от ПК…" : "Подключаю…";
            Refresh();
            Log.Write(disconnect ? "Отдаю телефону (отключаю от ПК)" : "Подключаю к ПК");
            Thread worker = new Thread(delegate()
            {
                int result;
                string error = null;
                try
                {
                    result = Audio.Run(DeviceKey, disconnect, Audio.ConnectTimeoutSeconds, new LogWriter(), delegate(int attempt)
                    {
                        ui.Post(delegate { busyText = appleDevice ? "Подключаю… (ждём AirPods)" : "Подключаю… (ждём наушники)"; Refresh(); }, null);
                    });
                }
                catch (Exception ex) { result = Audio.Failed; error = ex.Message; }
                ui.Post(delegate { FinishAction(disconnect, result, error); }, null);
            });
            worker.IsBackground = true;
            worker.SetApartmentState(ApartmentState.MTA);
            worker.Start();
        }

        void FinishAction(bool disconnect, int result, string error)
        {
            Interlocked.Exchange(ref busy, 0);
            busyText = null;
            Log.Write("Результат: " + result + (error != null ? " (" + error + ")" : ""));
            monitor.Wake();
            if (result == Audio.NotFound)
                Notify(Brand + " не найдены", "Нет сопряжённых наушников «" + DeviceKey + "». Выберите их в меню значка: «Наушники».", ToolTipIcon.Warning);
            else if (result == Audio.TimedOut)
            {
                connectFailedUtc = DateTime.UtcNow;
                Notify(Brand + " не подключились за " + Audio.ConnectTimeoutSeconds + " с",
                       appleDevice ? "Если они в футляре - откройте крышку. Если идёт звонок на iPhone - нажмите ещё раз после звонка."
                                   : "Включите наушники и проверьте, что они рядом и не заняты другим устройством.", ToolTipIcon.Warning);
            }
            else if (result == Audio.Failed)
                Notify("Ошибка", error ?? "Не удалось выполнить команду.", ToolTipIcon.Error);
            Refresh();
        }

        public void OpenBluetoothSettings()
        {
            try { Process.Start("ms-settings:bluetooth"); } catch (Exception ex) { Log.Write("ms-settings: " + ex.Message); }
        }

        void OpenLog()
        {
            try { if (Log.FilePath != null) Process.Start("notepad.exe", "\"" + Log.FilePath + "\""); } catch (Exception) { }
        }

        void Notify(string titleText, string text, ToolTipIcon kind)
        {
            Log.Write("Уведомление: " + titleText + " - " + text);
            icon.ShowBalloonTip(6000, titleText, text, kind);
        }

        // ------------------------------------------------------------- панель
        void ToggleFlyout()
        {
            if (flyout != null && !flyout.IsDisposed) { flyout.Close(); return; }
            if ((DateTime.UtcNow - flyoutClosedUtc).TotalMilliseconds < 400) return;   // щелчок по значку только что закрыл панель
            ShowFlyout(false, Cursor.Position);
        }

        void ShowFlyout(bool peek, Point? anchor)
        {
            if (flyout != null && !flyout.IsDisposed) flyout.Close();
            theme = Theme.FromSystem();
            flyout = new FlyoutForm(this, BuildState(), theme, peek);
            flyout.ShowNear(anchor);
        }

        // Запуск из меню «Пуск» или ярлыка, когда программа уже в трее.
        void ShowFromOutside()
        {
            if (flyout != null && !flyout.IsDisposed && !flyout.IsPeek) { flyout.ActivatePanel(); return; }
            ShowFlyout(false, null);
        }

        public void OnFlyoutClosed(FlyoutForm f)
        {
            if (flyout == f) flyout = null;
            flyoutClosedUtc = DateTime.UtcNow;
        }

        // ------------------------------------------------------------- сочетание клавиш
        void RegisterHotkey()
        {
            if (!Hotkeys.Parse(opt.Hotkey, out hkMods, out hkVk))
            {
                Log.Write("Не удалось разобрать сочетание " + opt.Hotkey);
                return;
            }
            if (hotkey.Register(hkMods, hkVk)) { Log.Write("Сочетание " + opt.Hotkey + " зарегистрировано"); return; }
            // Проводник может ещё несколько секунд держать сочетание за старым ярлыком.
            hotkeyRetry = new System.Windows.Forms.Timer();
            hotkeyRetry.Interval = 1000;
            hotkeyRetry.Tick += delegate
            {
                hotkeyAttempts++;
                if (hotkey.Register(hkMods, hkVk))
                {
                    hotkeyRetry.Stop();
                    Log.Write("Сочетание " + opt.Hotkey + " зарегистрировано (попытка " + hotkeyAttempts + ")");
                }
                else if (hotkeyAttempts >= 30)
                {
                    hotkeyRetry.Stop();
                    Notify("Сочетание " + Hotkeys.Pretty(opt.Hotkey) + " занято", "Его использует другая программа. Переустановите с другим сочетанием, например -Hotkey 'CTRL+ALT+P'.", ToolTipIcon.Warning);
                }
            };
            hotkeyRetry.Start();
        }

        // ------------------------------------------------------------- настройки, тема, выход
        static void Toggle(ToolStripMenuItem item, string name)
        {
            item.Checked = !item.Checked;
            Settings.SetInt(name, item.Checked ? 1 : 0);
        }

        void ToggleAutostart()
        {
            Autostart.Set(!Autostart.IsEnabled(), AppInfo.ExePath);
            miAutostart.Checked = Autostart.IsEnabled();
            Log.Write("Автозапуск " + (miAutostart.Checked ? "включён" : "выключен"));
        }

        void OnUserPreferenceChanged(object sender, UserPreferenceChangedEventArgs e)
        {
            theme = Theme.FromSystem();
            lastIconKey = null;
            Refresh();
        }

        void ApplyMenuTheme()
        {
            Theme t = Theme.FromSystem();
            menu.Renderer = new MenuRenderer(t);
            menu.BackColor = t.Bg;
            foreach (ToolStripItem item in menu.Items)
            {
                item.ForeColor = t.Text;
                if (item is ToolStripMenuItem) item.Padding = new Padding(4, 3, 4, 3);
            }
            if (miDevices != null)
            {
                miDevices.DropDown.Renderer = menu.Renderer;
                miDevices.DropDown.BackColor = t.Bg;
                ToolStripDropDownMenu dd = miDevices.DropDown as ToolStripDropDownMenu;
                if (dd != null) { dd.ShowImageMargin = false; dd.ShowCheckMargin = true; }
                foreach (ToolStripItem item in miDevices.DropDownItems)
                {
                    item.ForeColor = t.Text;
                    if (item is ToolStripMenuItem) item.Padding = new Padding(4, 3, 4, 3);
                }
            }
        }

        void ExitApp()
        {
            if (exiting) return;
            exiting = true;
            Log.Write("Выход");
            quitWait.Unregister(null);
            quitEvent.Dispose();
            SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
            showWait.Unregister(null);
            showEvent.Dispose();
            monitor.Dispose();
            if (media != null) media.Dispose();
            if (earTimer != null) earTimer.Dispose();
            clockTimer.Dispose();
            if (hotkeyRetry != null) hotkeyRetry.Dispose();
#if !NO_WINRT
            if (ble != null) ble.Dispose();
#endif
            hotkey.Dispose();
            if (flyout != null && !flyout.IsDisposed) flyout.Close();
            icon.Visible = false;
            icon.Dispose();
            if (lastHicon != IntPtr.Zero) Native.DestroyIcon(lastHicon);
            ExitThread();
        }
    }

    // Меню по правому щелчку в цветах темы Windows (галочка рисуется цветом текста, иначе в тёмной теме её не видно).
    sealed class MenuRenderer : ToolStripProfessionalRenderer
    {
        readonly Theme t;
        public MenuRenderer(Theme t) : base(new MenuColors(t)) { this.t = t; RoundedEdges = false; }

        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            e.TextColor = t.Text;
            base.OnRenderItemText(e);
        }

        protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e)
        {
            Rectangle r = e.ImageRectangle;
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (Pen p = new Pen(t.Text, Math.Max(1.5f, r.Height / 8f)))
            {
                p.StartCap = LineCap.Round;
                p.EndCap = LineCap.Round;
                e.Graphics.DrawLines(p, new PointF[]
                {
                    new PointF(r.X + r.Width * 0.22f, r.Y + r.Height * 0.52f),
                    new PointF(r.X + r.Width * 0.42f, r.Y + r.Height * 0.72f),
                    new PointF(r.X + r.Width * 0.78f, r.Y + r.Height * 0.30f)
                });
            }
        }
    }

    sealed class MenuColors : ProfessionalColorTable
    {
        readonly Theme t;
        public MenuColors(Theme t) { this.t = t; UseSystemColors = false; }
        public override Color ToolStripDropDownBackground { get { return t.Bg; } }
        public override Color MenuBorder { get { return t.Border; } }
        public override Color MenuItemBorder { get { return t.ButtonHover; } }
        public override Color MenuItemSelected { get { return t.ButtonHover; } }
        public override Color MenuItemSelectedGradientBegin { get { return t.ButtonHover; } }
        public override Color MenuItemSelectedGradientEnd { get { return t.ButtonHover; } }
        public override Color ImageMarginGradientBegin { get { return t.Bg; } }
        public override Color ImageMarginGradientMiddle { get { return t.Bg; } }
        public override Color ImageMarginGradientEnd { get { return t.Bg; } }
        public override Color SeparatorDark { get { return t.Border; } }
        public override Color SeparatorLight { get { return t.Border; } }
        public override Color CheckBackground { get { return t.ButtonHover; } }
        public override Color CheckSelectedBackground { get { return t.ButtonHover; } }
        public override Color CheckPressedBackground { get { return t.ButtonHover; } }
    }

    // ===================================================================== Win32
    public static class Native
    {
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll")]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        [DllImport("user32.dll")]
        public static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool AllowSetForegroundWindow(int processId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int MessageBox(IntPtr hWnd, string text, string caption, uint type);

        [DllImport("user32.dll")]
        public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extraInfo);

        [DllImport("user32.dll")]
        static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        static extern uint GetDpiForSystem();

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

        public static void MakeDpiAware()
        {
            try { SetProcessDPIAware(); } catch (Exception) { }
        }

        public static float SystemScale()
        {
            try { uint dpi = GetDpiForSystem(); if (dpi > 0) return dpi / 96f; }
            catch (Exception) { }
            try { using (Graphics g = Graphics.FromHwnd(IntPtr.Zero)) return g.DpiX / 96f; }
            catch (Exception) { return 1f; }
        }

        // Скруглённые углы и цвет рамки как у панелей Windows 11 (на Windows 10 вызов просто не сработает).
        public static bool TryRoundCorners(IntPtr hwnd, Color border)
        {
            try
            {
                int round = 2;                                       // DWMWCP_ROUND
                if (DwmSetWindowAttribute(hwnd, 33, ref round, 4) != 0) return false;
                int colorRef = border.R | (border.G << 8) | (border.B << 16);
                DwmSetWindowAttribute(hwnd, 34, ref colorRef, 4);    // DWMWA_BORDER_COLOR
                return true;
            }
            catch (Exception) { return false; }
        }
    }

    // ===================================================================== громкость наушников с памятью
    // Сразу после подключения Windows получает громкость от самих наушников (часто 100%, например после iPhone).
    // Поэтому для каждого выхода AirPods (стерео и гарнитура):
    //   - при подключении ставим запомненную громкость (если её ещё нет - не громче 30%);
    //   - первые 3 с держим её, до 10 с возвращаем после резкого скачка вверх;
    //   - дальше запоминаем громкость, которую выбирает пользователь. Резкий скачок вверх не запоминаем,
    //     пока громкость не тронут вручную, - иначе при следующем подключении снова будет 100%.
    public sealed class VolumeGuard
    {
        public const int DefaultStereo = 30;
        public const double ExactSeconds = 3, GuardSeconds = 10;
        public const int Tolerance = 4;       // устройства округляют громкость до своих шагов (у гарнитуры их 16)
        public const int JumpUp = 15;         // скачок за одну проверку (0,25 с) в первые 10 с - синхронизация с наушниками
        public const int JumpSuspect = 25;    // скачок вверх позже - не запоминаем
        public const int LoudAtStartup = 90;  // программа запустилась, а наушники уже подключены и орут, памяти нет

        public int Memory = -1;               // запомненная громкость, %
        public int Ceiling = -1;              // если памяти нет: потолок при подключении, %
        public bool Enabled = true;
        public bool MemoryChanged;            // Memory изменилась - сохранить в реестр (сбрасывает вызывающий)

        bool present, user, suspect;
        DateTime since;
        int target = -1, last = -1;

        public bool Present { get { return present; } }
        public bool InWindow(DateTime now) { return present && (now - since).TotalSeconds <= GuardSeconds; }
        public double SecondsConnected(DateTime now) { return present ? (now - since).TotalSeconds : 0; }
        public static int Clamp(int v) { return v < 0 ? -1 : Math.Min(100, v); }

        // level - текущая громкость, % (-1: выход не подключён); startup - первая проверка после запуска программы.
        // Возвращает громкость, которую нужно выставить сейчас, или -1.
        public int Step(DateTime now, int level, bool startup)
        {
            if (level < 0) { present = false; return -1; }
            if (!present)
            {
                present = true;
                since = now;
                user = suspect = false;
                target = !Enabled ? -1
                       : Memory >= 0 ? Memory
                       : Ceiling >= 0 && level > Ceiling && (!startup || level >= LoudAtStartup) ? Ceiling
                       : -1;
                last = level;
                if (target >= 0 && Math.Abs(level - target) > 1) { last = target; return target; }
                return -1;
            }
            double t = (now - since).TotalSeconds;
            int set = -1;
            if (target >= 0 && !user && Enabled)
            {
                if (t <= ExactSeconds) { if (Math.Abs(level - target) > Tolerance) set = target; }
                else if (t <= GuardSeconds) { if (level - last >= JumpUp && level > target + Tolerance) set = target; }
            }
            if (set < 0 && t > GuardSeconds)
            {
                if (level - last >= JumpSuspect) suspect = true;
                else if (level != last) suspect = false;
                if (!suspect) SetMemory(level);
            }
            last = set >= 0 ? set : level;
            return set;
        }

        // Пользователь сам выставил громкость в панели: запоминаем и больше не вмешиваемся до следующего подключения.
        public void UserSet(int level)
        {
            user = true;
            suspect = false;
            target = level;
            last = level;
            SetMemory(level);
        }

        public void SetMemory(int level)
        {
            if (Memory == level) return;
            Memory = level;
            MemoryChanged = true;
        }
    }

    // Снимок для интерфейса (публикует фоновый поток).
    public sealed class AudioState
    {
        public PcLink Link = PcLink.Unknown;
        public string Title;
        public int Volume = -1;          // громкость выхода AirPods, который сейчас показывает ползунок, %
        public bool Muted, Headset;
        public int MemoryStereo = -1;    // громкость, которая будет выставлена при подключении
        public int WinBattery = -1;      // заряд, который сообщила Windows (наушники не Apple), %
        public bool OursDefault;         // Windows сейчас выводит звук в эти наушники
        public bool OnSpeakers;          // звук ушёл на колонки ПК по нашей команде (сняли оба наушника)
        public int Seq;                  // номер последнего выполненного запроса из панели

        public bool SameAs(AudioState o)
        {
            return o != null && o.Link == Link && o.Title == Title && o.Volume == Volume && o.Muted == Muted &&
                   o.Headset == Headset && o.MemoryStereo == MemoryStereo && o.WinBattery == WinBattery &&
                   o.OursDefault == OursDefault && o.OnSpeakers == OnSpeakers && o.Seq == Seq;
        }
    }

    public sealed class EndpointVolume
    {
        public string Id;
        public bool Headset, IsDefault, Muted;
        public int Level = -1;
        internal IAudioEndpointVolume Control;
        internal IMMDevice Device;
    }

    public sealed class AudioSnapshot
    {
        public PcLink Link = PcLink.Unknown;
        public string Title;
        public string DefaultId;         // куда Windows сейчас выводит звук
        public string OtherActiveId;     // любой другой работающий выход (колонки, монитор) - запасной вариант
        public readonly List<EndpointVolume> Endpoints = new List<EndpointVolume>();

        public bool OursDefault { get { foreach (EndpointVolume e in Endpoints) if (e.IsDefault) return true; return false; } }

        public EndpointVolume Find(bool headset)
        {
            EndpointVolume best = null;
            foreach (EndpointVolume e in Endpoints)
                if (e.Headset == headset && (best == null || (e.IsDefault && !best.IsDefault))) best = e;
            return best;
        }

        // Ползунок показывает выход AirPods, выбранный в Windows по умолчанию, иначе стерео.
        public EndpointVolume Primary()
        {
            foreach (EndpointVolume e in Endpoints) if (e.IsDefault) return e;
            return Find(false) ?? Find(true);
        }
    }

    // Фоновый поток (MTA): подключение к ПК, громкость и её восстановление.
    // О подключении Windows сообщает сразу (IMMNotificationClient); дополнительно проверка раз в 2 с,
    // а в первые 10 с после подключения - каждые 0,25 с.
    public sealed class AudioMonitor : IDisposable
    {
        readonly string name, stereoKey, headsetKey;
        readonly ulong address;
        readonly AutoResetEvent wake = new AutoResetEvent(false);
        readonly VolumeGuard stereo = new VolumeGuard(), headset = new VolumeGuard();
        readonly object gate = new object();
        int reqSeq, reqVolume = -1, reqMute = -1, appliedSeq;
        volatile bool stopping, restore = true;
        Thread thread;

        // поля ниже - только для фонового потока
        AudioState last;
        PcLink lastLink = PcLink.Unknown;
        string lastTitle;
        EndpointVolume primary;
        DateTime lastScanUtc = DateTime.MinValue, batteryUtc = DateTime.MinValue, silentRetryUtc = DateTime.MinValue;
        bool firstScan = true;
        int winBattery = -1;
        AudioSnapshot lastSnap;
        bool stereoPresent;
        string speakerId, routedId;                 // колонки, на которые возвращается звук; куда мы его увели (null - не уводили)
        readonly SilentStream silent = new SilentStream();
        bool silentFailed;

        // запросы из интерфейса
        int routeRequest;                            // 1 - звук на колонки, 2 - обратно в наушники
        volatile bool routeOnlyIfQuiet, keepAlive, keepAliveWanted;

        public event Action<AudioState> Changed;

        // name - имя наушников (как в Параметрах Bluetooth); address - их адрес, чтобы читать заряд из Windows (0 - не знаем).
        public AudioMonitor(string name, ulong address)
        {
            this.name = name;
            this.address = address;
            stereoKey = VolumeKey("Volume", name);
            headsetKey = VolumeKey("VolumeHeadset", name);
            stereo.Memory = VolumeGuard.Clamp(LoadVolume("Volume", name));
            stereo.Ceiling = VolumeGuard.DefaultStereo;
            headset.Memory = VolumeGuard.Clamp(LoadVolume("VolumeHeadset", name));
            speakerId = NullIfEmpty(Settings.GetString("SpeakerId", null));
            routedId = NullIfEmpty(Settings.GetString("RoutedTo", null));
        }

        static string NullIfEmpty(string s) { return string.IsNullOrEmpty(s) ? null : s; }

        // Звук на колонки ПК (сняли оба наушника) или обратно в наушники. onlyIfQuiet - не переключать, если в наушниках
        // всё ещё что-то играет (плеер, который не удалось поставить на паузу): в офисе это прозвучало бы на всю комнату.
        public void RequestRoute(bool toSpeakers, bool onlyIfQuiet)
        {
            routeOnlyIfQuiet = onlyIfQuiet;
            Interlocked.Exchange(ref routeRequest, toSpeakers ? 1 : 2);
            wake.Set();
        }

        // «Звук без задержки»: включено в меню; wanted - наушники сейчас в ушах (или мы этого не знаем).
        public void SetKeepAlive(bool enabled, bool wanted)
        {
            if (keepAlive == enabled && keepAliveWanted == wanted) return;
            keepAlive = enabled;
            keepAliveWanted = wanted;
            wake.Set();
        }

        // Своя память громкости у каждых наушников. Если для этих ещё нет - общая из версий 4.0-4.5.
        public static string VolumeKey(string kind, string device) { return kind + ":" + device; }

        public static int LoadVolume(string kind, string device)
        {
            int v = Settings.GetInt(VolumeKey(kind, device), -1);
            return v >= 0 ? v : Settings.GetInt(kind, -1);
        }

        public bool RestoreEnabled { get { return restore; } set { restore = value; wake.Set(); } }

        public void Start()
        {
            thread = new Thread(Loop);
            thread.IsBackground = true;
            thread.Name = "AirPods audio";
            thread.SetApartmentState(ApartmentState.MTA);
            thread.Start();
        }

        public void Wake() { wake.Set(); }

        public void RequestVolume(int seq, int percent)
        {
            lock (gate) { reqSeq = seq; reqVolume = percent; }
            wake.Set();
        }

        public void RequestMute(int seq, bool mute)
        {
            lock (gate) { reqSeq = seq; reqMute = mute ? 1 : 0; }
            wake.Set();
        }

        public void Dispose()
        {
            stopping = true;
            wake.Set();
            if (thread != null) thread.Join(1500);
        }

        void Loop()
        {
            IMMDeviceEnumerator en = null;
            EndpointWatcher watcher = null;
            int errors = 0;
            bool signaled = true;
            while (!stopping)
            {
                int wait = 2000;
                try
                {
                    if (en == null)
                    {
                        en = Audio.CreateEnumerator();
                        watcher = EndpointWatcher.Register(en, wake);
                    }
                    DateTime now = DateTime.UtcNow;
                    bool requested = ApplyRequests();
                    bool window = stereo.InWindow(now) || headset.InWindow(now);
                    // тихий поток пополняется каждые 0,5 с; сами выходы при этом проверяем как раньше - раз в 2 с или по сигналу
                    bool feedOnly = !signaled && silent.Running && !window && (now - lastScanUtc).TotalMilliseconds < 1900;
                    if (!feedOnly && (!requested || (now - lastScanUtc).TotalMilliseconds >= 250)) Scan(en, now);
                    if (ApplyRoute(en)) Scan(en, now);
                    UpdateSilent(now);
                    Publish();
                    wait = window ? 250 : silent.Running ? 500 : 2000;
                    errors = 0;
                }
                catch (Exception ex)
                {
                    if (errors++ < 3) Log.Write("Звук: " + ex.Message);
                    EndpointWatcher.Unregister(en, watcher);
                    silent.Stop();
                    en = null;
                    watcher = null;
                    primary = null;
                    lastSnap = null;
                    wait = 3000;
                }
                signaled = wake.WaitOne(wait);
            }
            silent.Stop();
            EndpointWatcher.Unregister(en, watcher);
        }

        // Выполнить запрос «на колонки / в наушники». true - выход по умолчанию изменился.
        bool ApplyRoute(IMMDeviceEnumerator en)
        {
            int rq = Interlocked.Exchange(ref routeRequest, 0);
            AudioSnapshot snap = lastSnap;
            if (rq == 0 || snap == null) return false;
            EndpointVolume st = snap.Find(false);
            if (rq == 2)
            {
                if (routedId == null) return false;
                bool back = snap.DefaultId == routedId && st != null;
                string err = back ? Audio.SetDefault(st.Id) : null;
                Log.Write(!back ? "Звук: на колонки переключали мы, но выход с тех пор сменили - не трогаю"
                                : err == null ? "Звук: возвращён в наушники" : "Звук: не удалось вернуть в наушники (" + err + ")");
                SetRouted(null);
                return back && err == null;
            }
            if (routedId != null || snap.Link != PcLink.Connected || st == null) return false;
            if (!snap.OursDefault) { Log.Write("Звук: наушники сняты, но звук и так идёт не в них - не трогаю"); return false; }
            string target = speakerId != null && Audio.IsActive(en, speakerId) ? speakerId : snap.OtherActiveId;
            if (target == null) { Log.Write("Звук: наушники сняты, но другого выхода (колонок) у ПК нет"); return false; }
            if (routeOnlyIfQuiet)
            {
                float peak = Audio.Peak(st.Device);
                if (peak > 0.0005f)
                {
                    Log.Write("Звук: наушники сняты, но в них ещё что-то играет - на колонки не переключаю");
                    return false;
                }
            }
            string error = Audio.SetDefault(target);
            if (error != null) { Log.Write("Звук: не удалось переключить на колонки (" + error + ")"); return false; }
            Log.Write("Звук: наушники сняты - переключён на колонки ПК");
            SetRouted(target);
            return true;
        }

        void SetRouted(string id)
        {
            if (routedId == id) return;
            routedId = id;
            Settings.SetString("RoutedTo", id ?? "");
        }

        void UpdateSilent(DateTime now)
        {
            EndpointVolume st = lastSnap != null && lastLink == PcLink.Connected ? lastSnap.Find(false) : null;
            bool want = keepAlive && keepAliveWanted && st != null && st.Device != null;
            if (silent.Running && (!want || silent.Id != st.Id))
            {
                silent.Stop();
                Log.Write("Звук без задержки: остановлен" + (!keepAlive ? " (выключен в меню)" : st == null ? " (наушники отключены)" : " (наушники не в ушах)"));
            }
            if (want && !silent.Running && now >= silentRetryUtc)
            {
                if (silent.Start(st))
                {
                    silentFailed = false;
                    Log.Write("Звук без задержки: включён (тихий поток в наушники)");
                }
                else
                {
                    if (!silentFailed) Log.Write("Звук без задержки: не удалось включить (" + silent.Error + ")");
                    silentFailed = true;
                    silentRetryUtc = now.AddSeconds(30);
                }
            }
            else if (silent.Running && !silent.Feed())
            {
                Log.Write("Звук без задержки: поток прервался (" + silent.Error + ") - включу заново");
                silent.Stop();
                silentRetryUtc = now.AddSeconds(3);
            }
        }

        void Scan(IMMDeviceEnumerator en, DateTime now)
        {
            AudioSnapshot snap = Audio.Scan(en, name);
            lastSnap = snap;
            lastScanUtc = now;
            lastLink = snap.Link;
            if (snap.Title != null) lastTitle = snap.Title;
            bool startup = firstScan;
            firstScan = false;
            stereo.Enabled = headset.Enabled = restore;
            Guard(stereo, snap.Find(false), now, startup, stereoKey, "наушники");
            Guard(headset, snap.Find(true), now, startup, headsetKey, "гарнитура");
            primary = snap.Primary();
            TrackRoute(snap, startup);
            // заряд, который знает Windows (Sony, Samsung и др.; AirPods его обычно не сообщают): при подключении и раз в 30 с
            if (snap.Link != PcLink.Connected || address == 0) { winBattery = -1; batteryUtc = DateTime.MinValue; }
            else if ((now - batteryUtc).TotalSeconds >= 30)
            {
                batteryUtc = now;
                try { winBattery = BluetoothDevices.Details(address).Battery; } catch (Exception) { winBattery = -1; }
            }
        }

        // Запоминаем колонки (последний выход, который не наушники) и следим за тем, что мы увели на них звук.
        void TrackRoute(AudioSnapshot snap, bool startup)
        {
            EndpointVolume st = snap.Find(false);
            bool had = stereoPresent;
            stereoPresent = st != null;
            if (snap.DefaultId != null && !snap.OursDefault && snap.DefaultId != speakerId)
            {
                speakerId = snap.DefaultId;
                Settings.SetString("SpeakerId", speakerId);
            }
            if (routedId == null) return;
            if (snap.DefaultId != routedId)
            {
                Log.Write("Звук: выход по умолчанию сменился - больше не считаю, что он на колонках из-за снятых наушников");
                SetRouted(null);
            }
            else if (st != null && !had && !startup)
            {
                // наушники убирали в футляр и подключили снова: Windows оставила бы звук на колонках, потому что их выбрали мы
                string err = Audio.SetDefault(st.Id);
                Log.Write(err == null ? "Звук: наушники подключились - возвращён в них" : "Звук: не удалось вернуть в наушники (" + err + ")");
                SetRouted(null);
                if (err == null) { st.IsDefault = true; snap.DefaultId = st.Id; }
            }
        }

        void Guard(VolumeGuard g, EndpointVolume ep, DateTime now, bool startup, string key, string what)
        {
            if (ep != null && ep.Level < 0) return;          // громкость не прочиталась - ничего не меняем
            bool wasPresent = g.Present;
            int before = ep == null ? -1 : ep.Level;
            int set = g.Step(now, before, startup);
            if (ep != null && !wasPresent)
                Log.Write("Громкость (" + what + ") при подключении: " + before + "%" +
                          (g.Memory >= 0 ? ", запомнено " + g.Memory + "%" : ", запомненной нет") + (startup ? " (запуск программы)" : ""));
            if (set >= 0 && ep != null && ep.Control != null)
            {
                bool ok = Audio.SetLevel(ep.Control, set);
                Log.Write(string.Format("Громкость ({0}): {1}% -> {2}% через {3:0.0} с после подключения{4}",
                    what, before, set, g.SecondsConnected(now), ok ? "" : " - не удалось"));
                if (ok) ep.Level = set;
            }
            Save(g, key);
        }

        static void Save(VolumeGuard g, string key)
        {
            if (!g.MemoryChanged) return;
            g.MemoryChanged = false;
            Settings.SetInt(key, g.Memory);
        }

        bool ApplyRequests()
        {
            int seq, vol, mute;
            lock (gate)
            {
                seq = reqSeq;
                vol = reqVolume;
                mute = reqMute;
                reqVolume = reqMute = -1;
            }
            if (seq == appliedSeq) return false;
            EndpointVolume ep = lastLink == PcLink.Connected ? primary : null;
            if (vol >= 0)
            {
                if (ep != null && ep.Control != null)
                {
                    if (Audio.SetLevel(ep.Control, vol)) ep.Level = vol;
                    VolumeGuard g = ep.Headset ? headset : stereo;
                    g.UserSet(vol);
                    Save(g, ep.Headset ? headsetKey : stereoKey);
                }
                else
                {
                    stereo.SetMemory(vol);                    // не подключены: это громкость для следующего подключения
                    Save(stereo, stereoKey);
                }
            }
            if (mute >= 0 && ep != null && ep.Control != null && Audio.SetMute(ep.Control, mute == 1)) ep.Muted = mute == 1;
            appliedSeq = seq;
            return true;
        }

        void Publish()
        {
            AudioState s = new AudioState();
            s.Link = lastLink;
            s.Title = lastTitle;
            if (lastLink == PcLink.Connected && primary != null)
            {
                s.Volume = primary.Level;
                s.Muted = primary.Muted;
                s.Headset = primary.Headset;
            }
            s.MemoryStereo = stereo.Memory;
            s.WinBattery = winBattery;
            s.OursDefault = lastLink == PcLink.Connected && lastSnap != null && lastSnap.OursDefault;
            s.OnSpeakers = lastLink == PcLink.Connected && routedId != null;
            s.Seq = appliedSeq;
            if (s.SameAs(last)) return;
            last = s;
            Action<AudioState> h = Changed;
            if (h != null) h(s);
        }
    }

    // «Звук без задержки»: пока в наушники идёт хоть какой-то поток (у нас - тишина), Bluetooth-канал не засыпает,
    // и первый звук не обрезается и не запаздывает. Работает только в фоновом потоке AudioMonitor.
    sealed class SilentStream
    {
        const uint AUDCLNT_STREAMFLAGS_NOPERSIST = 0x00080000, AUDCLNT_BUFFERFLAGS_SILENT = 2;
        const long BufferHns = 20000000;            // буфер 2 с, пополняется каждые 0,5 с
        IAudioClient client;
        IAudioRenderClient render;
        uint frames;
        public string Id;
        public string Error;

        public bool Running { get { return client != null; } }

        public bool Start(EndpointVolume ep)
        {
            Error = null;
            IntPtr format = IntPtr.Zero;
            try
            {
                Guid iid = typeof(IAudioClient).GUID;
                object obj;
                int hr = ep.Device.Activate(ref iid, 0x17, IntPtr.Zero, out obj);
                if (hr != 0 || obj == null) return Fail("Activate", hr);
                IAudioClient c = (IAudioClient)obj;
                if ((hr = c.GetMixFormat(out format)) != 0) return Fail("GetMixFormat", hr);
                if ((hr = c.Initialize(0, AUDCLNT_STREAMFLAGS_NOPERSIST, BufferHns, 0, format, IntPtr.Zero)) != 0) return Fail("Initialize", hr);
                if ((hr = c.GetBufferSize(out frames)) != 0) return Fail("GetBufferSize", hr);
                Guid rid = typeof(IAudioRenderClient).GUID;
                object r;
                if ((hr = c.GetService(ref rid, out r)) != 0 || r == null) return Fail("GetService", hr);
                client = c;
                render = (IAudioRenderClient)r;
                Id = ep.Id;
                if (!Feed()) { Stop(); return false; }
                if ((hr = c.Start()) != 0) { Stop(); return Fail("Start", hr); }
                return true;
            }
            catch (Exception ex)
            {
                Stop();
                Error = ex.Message;
                return false;
            }
            finally { if (format != IntPtr.Zero) Marshal.FreeCoTaskMem(format); }
        }

        bool Fail(string step, int hr)
        {
            Error = step + ": код 0x" + hr.ToString("X8");
            return false;
        }

        // Дописать тишину в свободную часть буфера. false - поток больше не годится (выход отключили, сменился формат).
        public bool Feed()
        {
            if (client == null) return false;
            try
            {
                uint padding;
                int hr = client.GetCurrentPadding(out padding);
                if (hr != 0) return Fail("GetCurrentPadding", hr);
                uint free = frames > padding ? frames - padding : 0;
                if (free == 0) return true;
                IntPtr data;
                if ((hr = render.GetBuffer(free, out data)) != 0) return Fail("GetBuffer", hr);
                if ((hr = render.ReleaseBuffer(free, AUDCLNT_BUFFERFLAGS_SILENT)) != 0) return Fail("ReleaseBuffer", hr);
                return true;
            }
            catch (Exception ex)
            {
                Error = ex.Message;
                return false;
            }
        }

        public void Stop()
        {
            try { if (client != null) client.Stop(); } catch (Exception) { }
            try { if (render != null) Marshal.ReleaseComObject(render); } catch (Exception) { }
            try { if (client != null) Marshal.ReleaseComObject(client); } catch (Exception) { }
            client = null;
            render = null;
            Id = null;
        }
    }

    // Windows сразу сообщает о подключении и отключении аудиоустройств - не ждём следующей проверки.
    public sealed class EndpointWatcher : IMMNotificationClient
    {
        readonly AutoResetEvent wake;

        EndpointWatcher(AutoResetEvent wake) { this.wake = wake; }

        internal static EndpointWatcher Register(IMMDeviceEnumerator en, AutoResetEvent wake)
        {
            try
            {
                EndpointWatcher w = new EndpointWatcher(wake);
                int hr = en.RegisterEndpointNotificationCallback(w);
                if (hr == 0) return w;
                Log.Write("Уведомления о подключении недоступны: 0x" + hr.ToString("X8"));
            }
            catch (Exception ex) { Log.Write("Уведомления о подключении недоступны: " + ex.Message); }
            return null;
        }

        internal static void Unregister(IMMDeviceEnumerator en, EndpointWatcher w)
        {
            if (en == null || w == null) return;
            try { en.UnregisterEndpointNotificationCallback(w); } catch (Exception) { }
        }

        void Poke() { try { wake.Set(); } catch (Exception) { } }

        public void OnDeviceStateChanged(string deviceId, uint newState) { Poke(); }
        public void OnDeviceAdded(string deviceId) { Poke(); }
        public void OnDeviceRemoved(string deviceId) { Poke(); }
        public void OnDefaultDeviceChanged(int flow, int role, string defaultDeviceId) { if (flow == 0) Poke(); }
        public void OnPropertyValueChanged(string deviceId, PROPERTYKEY key) { }
    }

    // ===================================================================== Windows Core Audio: подключение и состояние
    public static class Audio
    {
        public const int Ok = 0;
        public const int NotFound = 1;
        public const int TimedOut = 2;
        public const int Failed = 3;

        const int eRender = 0;
        const uint DEVICE_STATE_ACTIVE = 1, DEVICE_STATE_DISABLED = 2, DEVICE_STATE_UNPLUGGED = 8;
        const uint DEVICE_STATEMASK_ALL = 0xF;
        const uint CLSCTX_ALL = 0x17;
        const uint STGM_READ = 0;
        const ushort VT_LPWSTR = 31;
        const uint KSPROPERTY_TYPE_GET = 1;
        const uint KSPROPERTY_ONESHOT_RECONNECT = 0;
        const uint KSPROPERTY_ONESHOT_DISCONNECT = 1;
        static readonly Guid KSPROPSETID_BtAudio = new Guid("7FA06C40-B8F6-4C7E-8556-E8C33A12E54D");
        static readonly Guid PKEY_Device_FriendlyName_Fmtid = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0");
        const uint PKEY_Device_FriendlyName_Pid = 14;
        static readonly Guid PKEY_AudioEndpoint_FormFactor_Fmtid = new Guid("1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E");
        const uint PKEY_AudioEndpoint_FormFactor_Pid = 0;
        const uint FormFactorHeadset = 5;           // EndpointFormFactor: Headphones = 3 (стерео), Headset = 5 (гарнитура)
        const int eMultimedia = 1;
        const ushort VT_UI4 = 19;
        static Guid volumeContext = new Guid("8D4A2C1B-6F3E-4B7A-9C2D-5E1F0A3B7C64");   // метка наших изменений громкости

        public static int ConnectWithMessages(string name, bool disconnect)
        {
            int result;
            try { result = Run(name, disconnect, ConnectTimeoutSeconds, null); }
            catch (Exception ex)
            {
                Show("Ошибка: " + ex.Message, 0x10);
                return Failed;
            }
            if (result == NotFound)
                Show("Не найдено сопряжённое Bluetooth-аудиоустройство «" + name + "».\n\n" +
                     "Проверьте, что наушники есть в «Параметры > Bluetooth и устройства», а имя совпадает с именем там.", 0x30);
            else if (result == TimedOut)
                Show("Наушники «" + name + "» не подключились за " + ConnectTimeoutSeconds + " секунд.\n\n" +
                     "Если AirPods в футляре - откройте крышку. Если идёт звонок на iPhone - нажмите ещё раз после звонка.", 0x30);
            return result;
        }

        // Быстрая проверка: подключены ли наушники к ПК (без обращения к драйверу).
        public static PcLink Probe(string name, out string title)
        {
            title = null;
            IMMDeviceEnumerator enumerator = CreateEnumerator();
            IMMDeviceCollection collection;
            if (enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE | DEVICE_STATE_DISABLED | DEVICE_STATE_UNPLUGGED, out collection) != 0 || collection == null)
                return PcLink.Unknown;
            uint count;
            if (collection.GetCount(out count) != 0) return PcLink.Unknown;
            bool any = false, active = false;
            for (uint i = 0; i < count; i++)
            {
                IMMDevice device;
                if (collection.Item(i, out device) != 0 || device == null) continue;
                string friendly = GetFriendlyName(device);
                if (friendly == null || friendly.IndexOf(name, StringComparison.OrdinalIgnoreCase) < 0) continue;
                any = true;
                uint state;
                if (device.GetState(out state) == 0 && state == DEVICE_STATE_ACTIVE) active = true;
                string t = CleanTitle(friendly);
                if (title == null || t.Length < title.Length) title = t;
            }
            return !any ? PcLink.NotPaired : active ? PcLink.Connected : PcLink.Disconnected;
        }

        // За один проход: подключены ли AirPods, их имя и громкость каждого активного выхода (стерео и гарнитура).
        internal static AudioSnapshot Scan(IMMDeviceEnumerator enumerator, string name)
        {
            AudioSnapshot snap = new AudioSnapshot();
            IMMDeviceCollection collection;
            if (enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE | DEVICE_STATE_DISABLED | DEVICE_STATE_UNPLUGGED, out collection) != 0 || collection == null)
                return snap;
            uint count;
            if (collection.GetCount(out count) != 0) return snap;
            string defaultId = null;
            IMMDevice def;
            if (enumerator.GetDefaultAudioEndpoint(eRender, eMultimedia, out def) == 0 && def != null) def.GetId(out defaultId);
            snap.DefaultId = defaultId;
            bool any = false, active = false;
            for (uint i = 0; i < count; i++)
            {
                IMMDevice device;
                if (collection.Item(i, out device) != 0 || device == null) continue;
                IPropertyStore store;
                if (device.OpenPropertyStore(STGM_READ, out store) != 0 || store == null) continue;
                string friendly = ReadString(store, PKEY_Device_FriendlyName_Fmtid, PKEY_Device_FriendlyName_Pid);
                uint state;
                if (friendly == null || friendly.IndexOf(name, StringComparison.OrdinalIgnoreCase) < 0)
                {
                    if (snap.OtherActiveId == null && device.GetState(out state) == 0 && state == DEVICE_STATE_ACTIVE) device.GetId(out snap.OtherActiveId);
                    continue;
                }
                any = true;
                string t = CleanTitle(friendly);
                if (snap.Title == null || t.Length < snap.Title.Length) snap.Title = t;
                if (device.GetState(out state) != 0 || state != DEVICE_STATE_ACTIVE) continue;
                active = true;
                EndpointVolume ep = new EndpointVolume();
                ep.Device = device;
                device.GetId(out ep.Id);
                ep.IsDefault = ep.Id != null && ep.Id == defaultId;
                ep.Headset = ReadUInt(store, PKEY_AudioEndpoint_FormFactor_Fmtid, PKEY_AudioEndpoint_FormFactor_Pid) == FormFactorHeadset;
                Guid iid = typeof(IAudioEndpointVolume).GUID;
                object obj;
                if (device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out obj) == 0 && obj != null)
                {
                    ep.Control = (IAudioEndpointVolume)obj;
                    float level;
                    int mute;
                    if (ep.Control.GetMasterVolumeLevelScalar(out level) == 0) ep.Level = ToPercent(level);
                    if (ep.Control.GetMute(out mute) == 0) ep.Muted = mute != 0;
                }
                snap.Endpoints.Add(ep);
            }
            snap.Link = !any ? PcLink.NotPaired : active ? PcLink.Connected : PcLink.Disconnected;
            return snap;
        }

        // Работает ли сейчас этот выход (колонки могли отключить).
        internal static bool IsActive(IMMDeviceEnumerator enumerator, string id)
        {
            if (string.IsNullOrEmpty(id)) return false;
            try
            {
                IMMDevice d;
                uint state;
                return enumerator.GetDevice(id, out d) == 0 && d != null && d.GetState(out state) == 0 && state == DEVICE_STATE_ACTIVE;
            }
            catch (Exception) { return false; }
        }

        // Сделать выход устройством по умолчанию (как выбор в «Параметры > Звук»). Для звонков (роль «связь») не трогаем.
        // Интерфейс IPolicyConfig не документирован Microsoft, но им пользуются все переключатели звука; прав администратора не нужно.
        internal static string SetDefault(string id)
        {
            const int eConsole = 0;
            try
            {
                IPolicyConfig pc = (IPolicyConfig)new PolicyConfigClientComObject();
                int hr = pc.SetDefaultEndpoint(id, eConsole);
                int hr2 = pc.SetDefaultEndpoint(id, eMultimedia);
                return hr == 0 && hr2 == 0 ? null : "код 0x" + (hr != 0 ? hr : hr2).ToString("X8");
            }
            catch (Exception first)
            {
                try
                {
                    IPolicyConfigVista pc = (IPolicyConfigVista)new PolicyConfigVistaClientComObject();
                    int hr = pc.SetDefaultEndpoint(id, eConsole);
                    int hr2 = pc.SetDefaultEndpoint(id, eMultimedia);
                    return hr == 0 && hr2 == 0 ? null : "код 0x" + (hr != 0 ? hr : hr2).ToString("X8");
                }
                catch (Exception) { return first.Message; }
            }
        }

        // Наибольший уровень сигнала на выходе за ~0,2 с (0..1): идёт ли в наушники какой-нибудь звук прямо сейчас.
        internal static float Peak(IMMDevice device)
        {
            try
            {
                Guid iid = typeof(IAudioMeterInformation).GUID;
                object obj;
                if (device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out obj) != 0 || obj == null) return -1;
                IAudioMeterInformation meter = (IAudioMeterInformation)obj;
                float max = 0;
                for (int i = 0; i < 5; i++)
                {
                    float v;
                    if (meter.GetPeakValue(out v) != 0) return -1;
                    if (v > max) max = v;
                    if (i < 4) Thread.Sleep(50);
                }
                Marshal.ReleaseComObject(meter);
                return max;
            }
            catch (Exception) { return -1; }
        }

        public static int ToPercent(float scalar)
        {
            return Math.Max(0, Math.Min(100, (int)Math.Round(scalar * 100f)));
        }

        internal static bool SetLevel(IAudioEndpointVolume control, int percent)
        {
            try { return control.SetMasterVolumeLevelScalar(Math.Max(0, Math.Min(100, percent)) / 100f, ref volumeContext) == 0; }
            catch (Exception) { return false; }
        }

        internal static bool SetMute(IAudioEndpointVolume control, bool mute)
        {
            try { return control.SetMute(mute ? 1 : 0, ref volumeContext) == 0; }
            catch (Exception) { return false; }
        }

        // «Наушники (AirPods Pro (Alex))» -> «AirPods Pro (Alex)»
        public static string CleanTitle(string friendly)
        {
            string s = friendly.Trim();
            int open = s.IndexOf('(');
            if (open >= 0 && s.EndsWith(")"))
                s = s.Substring(open + 1, s.Length - open - 2).Trim();
            string[] suffixes = { " Hands-Free AG Audio", " Hands-Free AG", " Hands-Free", " Stereo" };
            foreach (string sfx in suffixes)
                if (s.EndsWith(sfx, StringComparison.OrdinalIgnoreCase)) s = s.Substring(0, s.Length - sfx.Length).Trim();
            return s.Length > 0 ? s : friendly;
        }

        public const int ConnectTimeoutSeconds = 30;
        public const int RetrySeconds = 6;

        // Когда повторить команду «подключить»: через 6, 12, 18 и 24 с. Сразу после звонка AirPods не сразу
        // отпускают iPhone: первая команда может «зависнуть» на 20+ секунд, а повторная срабатывает за 1-3 с.
        public static bool ShouldRetry(int elapsedMs, int attemptsSoFar)
        {
            return elapsedMs >= attemptsSoFar * RetrySeconds * 1000;
        }

        public static int Run(string name, bool disconnect, int timeoutSeconds, TextWriter log)
        {
            return Run(name, disconnect, timeoutSeconds, log, null);
        }

        // Подключить (или отключить) и дождаться результата. onRetry(n) - перед n-й попыткой.
        public static int Run(string name, bool disconnect, int timeoutSeconds, TextWriter log, Action<int> onRetry)
        {
            IMMDeviceEnumerator enumerator = CreateEnumerator();
            List<BtEndpoint> endpoints = FindEndpoints(enumerator, name, log);
            if (endpoints.Count == 0) return NotFound;

            bool active = IsAnyActive(enumerator, endpoints);
            if (!disconnect && active) { Say(log, "Уже подключены к этому компьютеру."); return Ok; }
            if (disconnect && !active) { Say(log, "Уже отключены."); return Ok; }

            SendCommand(endpoints, disconnect, log);
            if (disconnect) return Ok;

            int start = Environment.TickCount, attempts = 1;
            while (Environment.TickCount - start < timeoutSeconds * 1000)
            {
                Thread.Sleep(100);
                if (IsAnyActive(enumerator, endpoints)) { Say(log, "Подключено через " + ((Environment.TickCount - start) / 1000.0).ToString("0.0") + " с, попыток " + attempts); return Ok; }
                if (ShouldRetry(Environment.TickCount - start, attempts))
                {
                    attempts++;
                    Say(log, "ещё не подключились - повторяю команду (попытка " + attempts + ")");
                    if (onRetry != null) onRetry(attempts);
                    SendCommand(endpoints, false, log);
                }
            }
            return TimedOut;
        }

        // Команда драйверу, как кнопка «Подключить»/«Отключить» в Параметрах.
        // Сначала стерео-профиль (A2DP, звук), затем гарнитура (HFP, микрофон).
        static void SendCommand(List<BtEndpoint> endpoints, bool disconnect, TextWriter log)
        {
            uint property = disconnect ? KSPROPERTY_ONESHOT_DISCONNECT : KSPROPERTY_ONESHOT_RECONNECT;
            Dictionary<string, bool> done = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
            for (int pass = 0; pass < 2; pass++)
            {
                foreach (BtEndpoint ep in endpoints)
                {
                    bool handsFree = IsHandsFree(ep.DriverId);
                    if (handsFree != (pass == 1) || done.ContainsKey(ep.DriverId)) continue;
                    done[ep.DriverId] = true;
                    KSPROPERTY request = new KSPROPERTY();
                    request.Set = KSPROPSETID_BtAudio;
                    request.Id = property;
                    request.Flags = KSPROPERTY_TYPE_GET;
                    uint returned;
                    int hr = ep.Ks.KsProperty(ref request, (uint)Marshal.SizeOf(typeof(KSPROPERTY)), IntPtr.Zero, 0, out returned);
                    Say(log, string.Format("команда драйверу ({0}, {1}): код 0x{2:X8}", disconnect ? "отключить" : "подключить", handsFree ? "гарнитура" : "стерео", hr));
                }
            }
        }

        static bool IsHandsFree(string driverId)
        {
            return driverId.IndexOf("bthhfenum", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        internal static IMMDeviceEnumerator CreateEnumerator()
        {
            return (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
        }

        static List<BtEndpoint> FindEndpoints(IMMDeviceEnumerator enumerator, string name, TextWriter log)
        {
            List<BtEndpoint> bluetooth = new List<BtEndpoint>();
            List<BtEndpoint> other = new List<BtEndpoint>();
            IMMDeviceCollection collection;
            Check(enumerator.EnumAudioEndpoints(eRender, DEVICE_STATEMASK_ALL, out collection), "EnumAudioEndpoints");
            uint count;
            Check(collection.GetCount(out count), "IMMDeviceCollection.GetCount");
            for (uint i = 0; i < count; i++)
            {
                IMMDevice device;
                if (collection.Item(i, out device) != 0 || device == null) continue;
                string friendly = GetFriendlyName(device);
                if (friendly == null || friendly.IndexOf(name, StringComparison.OrdinalIgnoreCase) < 0) continue;
                string endpointId;
                if (device.GetId(out endpointId) != 0 || endpointId == null) continue;
                string driverId;
                IKsControl ks = GetDriverControl(enumerator, device, out driverId);
                if (ks == null) continue;
                BtEndpoint ep = new BtEndpoint();
                ep.Name = friendly;
                ep.EndpointId = endpointId;
                ep.DriverId = driverId;
                ep.Ks = ks;
                bool isBluetooth = driverId.StartsWith(@"{2}.\\?\bth", StringComparison.OrdinalIgnoreCase) ||
                                   driverId.StartsWith(@"{2}.\\?\apxenum", StringComparison.OrdinalIgnoreCase);
                if (isBluetooth) bluetooth.Add(ep); else other.Add(ep);
                Say(log, "найдено: " + friendly);
            }
            return bluetooth.Count > 0 ? bluetooth : other;
        }

        // Аудио-эндпоинт -> топология -> устройство драйвера -> IKsControl (как в ToothTray).
        static IKsControl GetDriverControl(IMMDeviceEnumerator enumerator, IMMDevice endpoint, out string driverId)
        {
            driverId = null;
            Guid iidTopology = typeof(IDeviceTopology).GUID;
            object obj;
            if (endpoint.Activate(ref iidTopology, CLSCTX_ALL, IntPtr.Zero, out obj) != 0 || obj == null) return null;
            IDeviceTopology topology = (IDeviceTopology)obj;
            uint connectors;
            if (topology.GetConnectorCount(out connectors) != 0) return null;
            for (uint i = 0; i < connectors; i++)
            {
                IConnector connector;
                if (topology.GetConnector(i, out connector) != 0 || connector == null) continue;
                IConnector connectedTo;
                if (connector.GetConnectedTo(out connectedTo) != 0 || connectedTo == null) continue;
                IPart part = connectedTo as IPart;
                if (part == null) continue;
                IDeviceTopology driverTopology;
                if (part.GetTopologyObject(out driverTopology) != 0 || driverTopology == null) continue;
                string id;
                if (driverTopology.GetDeviceId(out id) != 0 || string.IsNullOrEmpty(id)) continue;
                IMMDevice driverDevice;
                if (enumerator.GetDevice(id, out driverDevice) != 0 || driverDevice == null) continue;
                Guid iidKs = typeof(IKsControl).GUID;
                object ks;
                if (driverDevice.Activate(ref iidKs, CLSCTX_ALL, IntPtr.Zero, out ks) != 0 || ks == null) continue;
                driverId = id;
                return (IKsControl)ks;
            }
            return null;
        }

        static bool IsAnyActive(IMMDeviceEnumerator enumerator, List<BtEndpoint> endpoints)
        {
            foreach (BtEndpoint ep in endpoints)
            {
                IMMDevice device;
                uint state;
                if (enumerator.GetDevice(ep.EndpointId, out device) == 0 && device != null &&
                    device.GetState(out state) == 0 && state == DEVICE_STATE_ACTIVE)
                    return true;
            }
            return false;
        }

        static string GetFriendlyName(IMMDevice device)
        {
            IPropertyStore store;
            if (device.OpenPropertyStore(STGM_READ, out store) != 0 || store == null) return null;
            return ReadString(store, PKEY_Device_FriendlyName_Fmtid, PKEY_Device_FriendlyName_Pid);
        }

        static string ReadString(IPropertyStore store, Guid fmtid, uint pid)
        {
            PROPERTYKEY key = new PROPERTYKEY();
            key.fmtid = fmtid;
            key.pid = pid;
            PROPVARIANT value;
            if (store.GetValue(ref key, out value) != 0) return null;
            try { return value.vt == VT_LPWSTR && value.pointer != IntPtr.Zero ? Marshal.PtrToStringUni(value.pointer) : null; }
            finally { PropVariantClear(ref value); }
        }

        static uint ReadUInt(IPropertyStore store, Guid fmtid, uint pid)
        {
            PROPERTYKEY key = new PROPERTYKEY();
            key.fmtid = fmtid;
            key.pid = pid;
            PROPVARIANT value;
            if (store.GetValue(ref key, out value) != 0) return uint.MaxValue;
            try { return value.vt == VT_UI4 ? value.uintValue : uint.MaxValue; }
            finally { PropVariantClear(ref value); }
        }

        static void Check(int hr, string what)
        {
            if (hr != 0) throw new COMException(what + " failed", hr);
        }

        static void Say(TextWriter log, string message)
        {
            if (log != null) log.WriteLine(message);
        }

        static void Show(string text, uint icon)
        {
            Native.MessageBox(IntPtr.Zero, text, "Подключить AirPods", icon | 0x10000 | 0x40000);
        }

        [DllImport("ole32.dll")]
        static extern int PropVariantClear(ref PROPVARIANT pvar);
    }

    sealed class BtEndpoint
    {
        public string Name;
        public string EndpointId;
        public string DriverId;
        public IKsControl Ks;
    }

    // ---------------- COM interop (mmdeviceapi.h, devicetopology.h, ks.h, propsys.h) ----------------

    [StructLayout(LayoutKind.Sequential)]
    struct KSPROPERTY
    {
        public Guid Set;
        public uint Id;
        public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PROPERTYKEY
    {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Explicit)]
    struct PROPVARIANT
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr pointer;
        [FieldOffset(8)] public uint uintValue;
        [FieldOffset(16)] public IntPtr padding;
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumeratorComObject { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, uint stateMask, out IMMDeviceCollection devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
        [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        [PreserveSig] int RegisterEndpointNotificationCallback(IMMNotificationClient client);
        [PreserveSig] int UnregisterEndpointNotificationCallback(IMMNotificationClient client);
    }

    // mmdeviceapi.h: обратный вызов о подключении/отключении устройств (реализуется в EndpointWatcher).
    [ComImport, Guid("7991EEC9-7E89-4D85-8390-6C703CEC60C0"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IMMNotificationClient
    {
        void OnDeviceStateChanged([MarshalAs(UnmanagedType.LPWStr)] string deviceId, uint newState);
        void OnDeviceAdded([MarshalAs(UnmanagedType.LPWStr)] string deviceId);
        void OnDeviceRemoved([MarshalAs(UnmanagedType.LPWStr)] string deviceId);
        void OnDefaultDeviceChanged(int flow, int role, [MarshalAs(UnmanagedType.LPWStr)] string defaultDeviceId);
        void OnPropertyValueChanged([MarshalAs(UnmanagedType.LPWStr)] string deviceId, PROPERTYKEY key);
    }

    // endpointvolume.h: громкость аудиовыхода (порядок методов как в заголовке Windows SDK).
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume
    {
        [PreserveSig] int RegisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int UnregisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int GetChannelCount(out uint count);
        [PreserveSig] int SetMasterVolumeLevel(float levelDB, ref Guid eventContext);
        [PreserveSig] int SetMasterVolumeLevelScalar(float level, ref Guid eventContext);
        [PreserveSig] int GetMasterVolumeLevel(out float levelDB);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float level);
        [PreserveSig] int SetChannelVolumeLevel(uint channel, float levelDB, ref Guid eventContext);
        [PreserveSig] int SetChannelVolumeLevelScalar(uint channel, float level, ref Guid eventContext);
        [PreserveSig] int GetChannelVolumeLevel(uint channel, out float levelDB);
        [PreserveSig] int GetChannelVolumeLevelScalar(uint channel, out float level);
        [PreserveSig] int SetMute(int mute, ref Guid eventContext);
        [PreserveSig] int GetMute(out int mute);
        [PreserveSig] int GetVolumeStepInfo(out uint step, out uint stepCount);
        [PreserveSig] int VolumeStepUp(ref Guid eventContext);
        [PreserveSig] int VolumeStepDown(ref Guid eventContext);
        [PreserveSig] int QueryHardwareSupport(out uint hardwareSupportMask);
        [PreserveSig] int GetVolumeRange(out float minDB, out float maxDB, out float incrementDB);
    }

    // Выбор устройства по умолчанию. Порядок методов - как в PolicyConfig.h (заголовок восстановлен сообществом, им пользуются
    // SoundSwitch, Sunshine, AudioSwitcher); нам нужен только SetDefaultEndpoint.
    [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")]
    class PolicyConfigClientComObject { }

    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPolicyConfig
    {
        [PreserveSig] int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string id, out IntPtr format);
        [PreserveSig] int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, int isDefault, out IntPtr format);
        [PreserveSig] int ResetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id);
        [PreserveSig] int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr endpointFormat, IntPtr mixFormat);
        [PreserveSig] int GetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string id, int isDefault, out long defaultPeriod, out long minimumPeriod);
        [PreserveSig] int SetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string id, ref long period);
        [PreserveSig] int GetShareMode([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr mode);
        [PreserveSig] int SetShareMode([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr mode);
        [PreserveSig] int GetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string id, ref PROPERTYKEY key, IntPtr value);
        [PreserveSig] int SetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string id, ref PROPERTYKEY key, IntPtr value);
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
        [PreserveSig] int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string id, int visible);
    }

    // Старый вариант того же интерфейса (без ResetDeviceFormat) - запасной.
    [ComImport, Guid("294935CE-F637-4E7C-A41B-AB255460B862")]
    class PolicyConfigVistaClientComObject { }

    [ComImport, Guid("568B9108-44BF-40B4-9006-86AFE5B5A620"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPolicyConfigVista
    {
        [PreserveSig] int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string id, out IntPtr format);
        [PreserveSig] int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, int isDefault, out IntPtr format);
        [PreserveSig] int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr endpointFormat, IntPtr mixFormat);
        [PreserveSig] int GetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string id, int isDefault, out long defaultPeriod, out long minimumPeriod);
        [PreserveSig] int SetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string id, ref long period);
        [PreserveSig] int GetShareMode([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr mode);
        [PreserveSig] int SetShareMode([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr mode);
        [PreserveSig] int GetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string id, ref PROPERTYKEY key, IntPtr value);
        [PreserveSig] int SetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string id, ref PROPERTYKEY key, IntPtr value);
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
        [PreserveSig] int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string id, int visible);
    }

    // audioclient.h: поток воспроизведения (порядок методов как в заголовке Windows SDK).
    [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioClient
    {
        [PreserveSig] int Initialize(int shareMode, uint streamFlags, long bufferDuration, long periodicity, IntPtr format, IntPtr sessionGuid);
        [PreserveSig] int GetBufferSize(out uint frames);
        [PreserveSig] int GetStreamLatency(out long latency);
        [PreserveSig] int GetCurrentPadding(out uint frames);
        [PreserveSig] int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closestMatch);
        [PreserveSig] int GetMixFormat(out IntPtr format);
        [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
        [PreserveSig] int Start();
        [PreserveSig] int Stop();
        [PreserveSig] int Reset();
        [PreserveSig] int SetEventHandle(IntPtr handle);
        [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object service);
    }

    [ComImport, Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioRenderClient
    {
        [PreserveSig] int GetBuffer(uint frames, out IntPtr data);
        [PreserveSig] int ReleaseBuffer(uint frames, uint flags);
    }

    // endpointvolume.h: уровень сигнала на выходе.
    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioMeterInformation
    {
        [PreserveSig] int GetPeakValue(out float peak);
        [PreserveSig] int GetMeteringChannelCount(out uint count);
        [PreserveSig] int GetChannelsPeakValues(uint count, IntPtr values);
        [PreserveSig] int QueryHardwareSupport(out uint mask);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int Item(uint index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, uint clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object itf);
        [PreserveSig] int OpenPropertyStore(uint access, out IPropertyStore store);
        [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        [PreserveSig] int GetState(out uint state);
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PROPERTYKEY key);
        [PreserveSig] int GetValue(ref PROPERTYKEY key, out PROPVARIANT value);
        [PreserveSig] int SetValue(ref PROPERTYKEY key, ref PROPVARIANT value);
        [PreserveSig] int Commit();
    }

    [ComImport, Guid("2A07407E-6497-4A18-9787-32F79BD0D98F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceTopology
    {
        [PreserveSig] int GetConnectorCount(out uint count);
        [PreserveSig] int GetConnector(uint index, out IConnector connector);
        [PreserveSig] int GetSubunitCount(out uint count);
        [PreserveSig] int GetSubunit(uint index, out IntPtr subunit);
        [PreserveSig] int GetPartById(uint id, out IntPtr part);
        [PreserveSig] int GetDeviceId([MarshalAs(UnmanagedType.LPWStr)] out string deviceId);
        [PreserveSig] int GetSignalPath(IntPtr partFrom, IntPtr partTo, int rejectMixedPaths, out IntPtr parts);
    }

    [ComImport, Guid("9C2C4058-23F5-41DE-877A-DF3AF236A09E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IConnector
    {
        [PreserveSig] int GetConnectorType(out int type);
        [PreserveSig] int GetDataFlow(out int flow);
        [PreserveSig] int ConnectTo(IntPtr connectTo);
        [PreserveSig] int Disconnect();
        [PreserveSig] int IsConnected(out int connected);
        [PreserveSig] int GetConnectedTo(out IConnector connectedTo);
        [PreserveSig] int GetConnectorIdConnectedTo([MarshalAs(UnmanagedType.LPWStr)] out string connectorId);
        [PreserveSig] int GetDeviceIdConnectedTo([MarshalAs(UnmanagedType.LPWStr)] out string deviceId);
    }

    [ComImport, Guid("AE2DE0E4-5BCA-4F2D-AA46-5D13F8FDB3A9"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPart
    {
        [PreserveSig] int GetName(out IntPtr name);
        [PreserveSig] int GetLocalId(out uint id);
        [PreserveSig] int GetGlobalId(out IntPtr globalId);
        [PreserveSig] int GetPartType(out int partType);
        [PreserveSig] int GetSubType(out Guid subType);
        [PreserveSig] int GetControlInterfaceCount(out uint count);
        [PreserveSig] int GetControlInterface(uint index, out IntPtr controlInterface);
        [PreserveSig] int EnumPartsIncoming(out IntPtr parts);
        [PreserveSig] int EnumPartsOutgoing(out IntPtr parts);
        [PreserveSig] int GetTopologyObject(out IDeviceTopology topology);
    }

    [ComImport, Guid("28F54685-06FD-11D2-B27A-00A0C9223196"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IKsControl
    {
        [PreserveSig] int KsProperty(ref KSPROPERTY property, uint propertyLength, IntPtr propertyData, uint dataLength, out uint bytesReturned);
        [PreserveSig] int KsMethod(IntPtr method, uint methodLength, IntPtr methodData, uint dataLength, out uint bytesReturned);
        [PreserveSig] int KsEvent(IntPtr ksEvent, uint eventLength, IntPtr eventData, uint dataLength, out uint bytesReturned);
    }
}
'@

# Значок программы (.ico: 16-64 px и 256 px)
$IconBase64 = @'
AAABAAgAEBAAAAEAIABoBAAAhgAAABQUAAABACAAuAYAAO4EAAAYGAAAAQAgAIgJAACmCwAAICAAAAEAIACoEAAALhUAACgoAAAB
ACAAaBoAANYlAAAwMAAAAQAgAKglAAA+QAAAQEAAAAEAIAAoQgAA5mUAAAAAAAABACAAUU8AAA6oAAAoAAAAEAAAACAAAAABACAA
AAAAAEAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPdmdEj8bHvR+md6/Pdkev74Ynz/+GB9//def//3XIH/91qC//ZYhP/2VoX+91WJ
+vtVjszzTodEAAAAAPdtcEb8b3b5/256//hod/75aHv/+GZ8//hifP/4YH7/915///dcgf/3XIT/9luG//ZXhv//WI3/+VOM9/NR
i0L6cHHT/3N3//lsc/v5aHP/+V1t//hecf/4ZHv/+GJ8//hgff/3X3//91R6//ZOef/2VYH/9VaG+/9Xjf/1UYnU+XFv/vpwcf76
a3D/+nd+//yxt//7m6X/+GJ1//hle//4Y33/91x6//mOpf/7q77/+GqP//ZVgf/1V4b+9VSG/vt0bv/6dHH/+mZn//3Bwv//////
//////uGkv/4YXT/+GJ4//lziv///v7///////3L1//3UXv/9lqF//ZWhv/7dmz/+3Zw//poZv/9ysr///z9///+/v/7kpr/+WFx
//hidv/5fZD///z8///8/f/91t//91Z8//dbg//2WIT/+3hq//t4bv/7amT//c7N////////////+5Sa//ljb//5ZHT/+n+P////
/////////drh//dXev/3XoL/91qD//x6af/7emz/+21j//ysqP////7///Ly//t/g//6aXH/+Wp1//lvfv/+6ez///////uyv//3
V3b/92CB//dcgf/8fGf//Hpp//t4a//7cGb//+3s//7n5//6Z2j/+nF2//pvd//5YW3//uXo//7r7v/4X3b/+GJ8//hhfv/3Xn//
/H5m//x8Z//8fGv/+25g//3BvP//////+5iX//phYf/6XmP/+5Sa///////8usL/+Fxv//hnff/4Ynz/+GB+//2AZP/8fmb//H1o
//x3Zv/7gXT///Hv///////9wMD//cDA////////7/D/+XR///lldf/5Z3r/+GR7//hifP/8gWL+/YBk//x+Zv/8fWn//HVj//yL
f//+29j////////////+2dn/+4OG//lmb//5bHf/+Wh3//lmef/3ZHr+/oRh//yBYv79gGT//H1l//x9af/8dWT/+3Nl//uFfP/7
g37/+mxq//prbP/6b3T/+Wx0//lqdv/4aHf++md5//yFX9n/iWX/+4Fi/P2AZP/8fmX//H1o//x7av/7dGb/+3Jo//t1bv/6c3D/
+nBx//pucv/5a3P7/256//lodtn7hVxF/Ylh+f+JZP/8gWL+/YBk//x+Zf/8fGf//Htq//t5a//7dmz/+3Rt//pyb//6cHD//3N3
//xudvn3a3JFAAAAAPuDXEj/i2LR/IVi/PyBYv79gGT//H5m//x8Z//8emn/+3hq//t2bP/6dG7++3Nx+vx0dcz3anFIAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAoAAAAFAAAACgAAAAB
ACAAAAAAAJAGAAAAAAAAAAAAAAAAAAAAAAAA/39/AgAAAADxXWsT/Gt6cPpne6X5ZHuq+WN8qvdgfav3X32r9l1+q/ZcgKv2WoGr
9lmDq/ZYhar3V4eq+laJpfpWi2rpP38MAAAAAP8AfwIAAAAA8mdzKvtteNr/b37//2x+//9qf///aYH//2eC//9mg///ZIX//2KG
//9hh///X4n//12K//9bi///Woz//1mP//pVjNTyUIgpAAAAAP91dQ36bXPd/3N8//hqdfr4aXb8+Wl5/Phoe/z3ZHr892J7/Pdh
ffz3X3789l5//PZcgfz3XYP89luF/PVYhPz0VYX7/1qS//VTiNr/TokN+m5ubP92eP/5bHL7+mx0//lqdf/5YG//+V1v//hkeP/4
ZXv/+GJ8//hhff/3YH//911///ZSef/3UHr/9liD//ZYhf/0VYX7/1mP//VSiGz5cm+q/3Z1/vlvcfz6bXP/+Wpy//uZof/7nqf/
+W19//hjd//4ZXv/+GN8//hgfP/3YYD/+pas//qSq//3XIP/9liC//VYhPz/Woz+9lSHqvp0bqv/eHT/+XNy/Ppmaf/8rK//////
///////9zdL/+WFy//hnev/4Znz/+Fl0//y4xf////////////u2x//3UXv/9luF/P9bi//2Voar+nVrq/96c//6dHH8+mdn//3N
zf///v7///39//7s7f/5anf/+Wd4//hnev/4XXX//dvg///9/f///f3//dnh//dVe//2XIP8/12K//ZXhKv6d2ur/3ty//p2b/z6
aWb//cjH/////////////ubo//lrdf/5aXb/+Wl5//hfdP/91dv////////////91Nz/91d6//Zegfz/X4n/9lmDq/p4aav/fXD/
+nhv/PtqY//9zs3////////////+7u//+mx0//lqdf/5a3j/+WBy//3d4f////////////3c4v/3WHj/9l+A/P9hh//2WoGr/Hpo
q/9/b//6eW38+29l//yhnP//+vr///////26u//6Z23/+m11//lsd//5YXD/+6ix///+/v///Pz/+6Kx//hZdv/3YX/8/2KG//Zc
gKv8e2ar/4Bu//t4avz7em3/+2he//7Ixv///v7/+nh3//psbv/6b3T/+m11//loc//5cH3///7+//zEzP/4VW3/+GV+//dhffz/
ZIX/9l1+q/x9Zav/gmz/+3po/Px7bP/7b2P//KGb///////8qqj/+mJh//pydP/6cXb/+Vxl//umrP//////+5ej//hdcf/4Znz/
92J7/P9mg//3X32r/H5jq/+Ea//7e2f8/Htp//x4af/7d2v//uvq///5+f/8k5D/+mlo//poav/7j5P///n5//7p6//5aXb/+Wd4
//hmef/3ZHr8/2eC//dgfav8gGKr/4Vp//t9Zvz8fGf//Hxq//tzZP/8joT///Py///////+5OP//uPj////////8/P/+4WL//ll
cP/5anj/+Wd4//hlefz/aYH/92J7q/yBYqv/h2j//H9l/Px9Zv/8e2f//Hxq//tyY//7hXr//cbC///t7P//7ez//cTD//t9f//6
Z2z/+m52//lqdf/5aXf/+Gd4/P9qf//3Y3qr/YNgqf+IZ/78gGP8/H9l//x9Zv/8e2f//Hxq//t1Zv/7bmH/+3Nq//txa//6aWX/
+m1t//pxc//6bXP/+Wx0//lqdf/4aXb8/2x+/vhmeKn8hV9z/4xn//yBYfv9gWP//H9l//x9Zv/8fGf//Htp//x7bP/7d2v/+3Zs
//t2cP/7c3D/+nFw//pvcf/6bXP/+mx0//dpdPv/b37/9mZ3c/+NYxL9hWDf/4xn//uBYfv8gGP8/H9l/Pt9Zvz7e2f8+3po/Pt4
avz6d2v8+nVs/Pp0bfz6cm/8+XBw/Plvcfz5bHL7/3N8//pqdd//cX8SAAAAAP+IXSn9imLa/4xn//+IZ///h2j//4Vp//+Ea///
gmz//4Bt//9/b///fXD//3xy//96c///eHT//3Z1//92eP/8cHbX+Gl2KQAAAAD/f38CAAAAAPF4UBP8iGFw/YZipf2CY6r9gWOq
/H5jq/x9Zav8e2ar/Hpoq/p4aav6d2ur/HZtqvxzbar9dXKl/HNzav9iYg0AAAAA/39/AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKAAAABgAAAAwAAAAAQAgAAAA
AABgCQAAAAAAAAAAAAAAAAAAAAAAAAAAAAD///8BAAAAAAAAAADzY3kX/2l9P/tme0b3YntG92B6R/dgfUf0XX1H9F19R/RdfUf0
WYFH9FmBR/RZgUf3V4ZG91eKRv9ZjT/zUYsWAAAAAAAAAAD/AP8BAAAAAP///wEAAAAA/2J1DftreJb7anrq/Gl7//5ofP/+Zn3/
/mV///5kgP/+YoH//WGC//1gg//9XoT//V2F//1chv/8Wof//FmI//pXif/6Voro+VWKiuJVcQkAAAAA/wD/Af9/fwL/an8M+211
yv91gP/8a3j/+Gh3//hmeP73ZXn+92R6/vdie/73YXz+92B9/vZefv72XX/+9lyA/vZbgf72WYL+9ViD/vVXhP/5V4j//12V//dT
iMDnRYsL/39/AgAAAAD5bXGQ/3h+//lrc/j4anX++Wl2//lod//5Z3j/+GV5//hkev/4Y3v/+GF8//hgfv/3X3//912A//dcgf/3
W4L/91mD//ZYhP/1VoT+9VWF+P9dlf/1U4iKAAAAAP95bRX5b3Du/XBz/fltcv75bHT/+Wt1//lrd//5ann/+Wl6//hmev/4ZHr/
+GN8//hhff/4YH7/919///dggv/3X4P/912D//dZg//2WIT/9VeE/vpXif32VIfu/1WFFfdzcEL+c3L/+m9w/vpvcv/6bXP/+W11
//llcP/5X23/+V5u//lkdv/4Znr/+GR6//hje//4Yn3/+F58//dUdv/2U3f/91V7//dcg//3WYP/9liE//VXhf76V4n/91WDQvdx
bUj/dXH/+XFv/vpwcf/6cHP/+mht//uMkv/9xsr//L3D//p1g//5ZHX/+GZ6//hle//4YXr/+GmD//y1w//8w8//+Ymj//dWfP/3
XIP/91qD//VYg/78WYj/9FWDSPdya0f/d3D/+nJu/vpxcP/6b3D/+nF0///u7/////////////3M0f/5X2//+Wl6//hofP/3WXH/
/LbB//////////////v8//hri//3WX7/91yC//ZZgv78Wof/9FaER/d2a0f/eG//+nNt/vtzb//6b23/+nt8///29v///f3///39
//3b3f/5ZHH/+Wl4//lpev/4W3H//MfP///9/f//+vv///////h5lP/3V3v/912C//Zbgf79XIb/9FmBR/d2a0f/em7/+nVs/vt1
bv/7cGz/+nt5///z8/////////////3X2f/5ZW//+Wt3//lqef/5XW///cTM/////////f3///3+//l4kf/3WXr/91+B//ZcgP79
XYX/9FmBR/t2aEf/e23/+nZr/vt2bf/7cmv/+3x4///6+v////////////7d3//5ZW3/+Wx2//lseP/5XW7//crP/////////f3/
//////l6kf/4Wnn/92CA//Zdf/79XoT/9FmBR/t6aEf/fGz/+ndq/vt3bP/7dm7/+3Bp//3Jx/////////v7//yoqv/6Zmz/+m52
//ltd//5YnD/+5Wg///5+f///////dHY//hjfP/4YXz/+GB+//Zefv79YIP/9F19R/t6aEf/fmv/+3lp/vt4av/7d2z/+3Rr//tv
af//6ur//vX1//pubv/6bnL/+m1z//psdP/5a3X/+Wd1//7z9f/+6uz/+GJ2//hieP/4ZHz/+GF8//dgff79YYL/9F19R/t6ZEf/
f2r/+3po/vx5af/7eGr/+3lu//tsY//9yMX///////uUlP/6ZWb/+nN2//pyd//5YWr/+pCX///////9wsn/+Vxv//hofP/4ZHr/
+GN7//dhfP7+YoH/9F19R/t9ZEf/gGn/+3tn/vx7aP/8eWn/+3ls//txZf/8kIn///////7i4f/6d3b/+mVm//pjZ//6c3j//uHi
///////6h5H/+WJx//loev/4ZXn/+GR6//die/7+ZID/92B9R/t9ZEf/gmf/+31m/vx8Z//8e2j//Hlp//t6bP/7b2P//b25////
////8vL//bu7//27u///8vL///////y5vf/5Ym3/+Wt4//lod//5Z3j/+GV5//dkev7+ZX//92B6R/t9YEf/g2b/+35l/vx9Zv/8
fGf//Hto//x5af/7eGv/+3Fl//2xrP//9PT/////////////9PT//K6v//pnbf/6bHT/+Wt1//lpdv/5aHf/+Wd4//dlef7+Zn3/
92B6R/uDX0j/hGX//H9k/vx+Zf/8fWb//Hxn//x7aP/8emr/+3lr//tuYv/7e3P//JOO//yRj//6eHb/+mdo//pvc//6bnP/+Wx0
//lrdf/5aXb/+Wh3//hmeP7+aHz/92N4SPuDYEL+hWP//YFj/v2AZP/8fmX//H1m//x8Z//8e2j//Hlp//t6bP/7dWn/+25l//tt
Zv/7cW3/+nNy//pwcf/6b3L/+m1z//lsdP/5a3X/+Wl2//hod/79aHr/92R3Qv+FYRX8g2Dw/4Vj/fyBY/79gGT//H5l//x9Zv/8
fGf//Hto//x5af/7eGv/+3ht//t3bv/7dG7/+3Jv//pxcP/6cHH/+m9y//ptc//5bHT/+Gp1/vxreP34aHfw/215FQAAAAD9hF+W
/5Bq//yBYfj8gWP+/YBk//x+Zf/8fWb//Hxn//x7aP/8eWn/+3hq//t2a//7dWz/+3Ru//pyb//6cXD/+nBx//pvcv/5bXP++Wt0
+P91gP/4aXWWAAAAAP9/fwL/f1sO/YZg0P+Qav//hGP//YFj//x/ZP77fmX++3xm/vt7Z/77emj++3lp/vp3av76dmv++nVs/vpz
bf76cm7++XFv/vlvcP/+cHP//3h+//ttdcr/an8M/39/Av//AAEAAAAA/4hVD/2IYpb9h2Pq/4Vj//+EZf//g2b//4Jo//+Aaf//
f2r//35r//98bP//e23//3lu//94b///d3D//3Vx//1zcv/8c3Po+3F0kP9idQ0AAAAA////AQAAAAD//wABAAAAAAAAAAD/hWMX
/4llP/+DYkb/f2JG+31kR/t9ZEf7fWRH+3poR/t6aEf7dmhH93ZrR/d2a0f7dG1G+3RwRv91dT//c3MWAAAAAAAAAAD/AP8BAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAACgAAAAgAAAAQAAAAAEAIAAAAAAAgBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/
//8B/39/AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAD/f38C/wD/AQAAAAAAAAAAAAAAAAAAAAAAAAAA/39/AgAAAAAAAAAA+2l5Qftqeov6aHu0+WZ6
ufhkerr4Ynu6+GJ7uvhhfLr4X3669l5+uvZef7r2XX+69luAuvZagLr2WoK69lmDuvVXg7r1VoS6+FaHufpWiLH7VoqI9lWIPAAA
AAAAAAAA/39/AgAAAAAAAAAAAAAAAP9/fwIAAAAA82NuF/xteK//b33//3CA//9tf///bID//2uB//9qgv//aYL//2iD//9nhP//
ZoX//2WG//9kh///Y4j//2GI//9gif//X4r//16L//9djP//XIz//1uO//9ckf//WY7/+lWMrfJMfxQAAAAA/wD/AQAAAAD/f38C
/39/Av9ocxb7bnfU/3R+//hqdfz4aHX7+Gh3/PhnePz4Znj892V5/Pdle/z3ZX3892R9/PdhfPz3XXv89lx8/PZdfvz2X4H89l+C
/PZcgvz2WoL89lmD/PVYg/z1V4T89VaF+/VVhvz/W5L/+FSK1P9QhhP/AH8C/wB/AqpVVQMAAAAA+m1xs/92ff/4a3P5+Wt1//lq
dv/5aXb/+Wh3//lneP/5aHv/+GJ3//dZcf/4WXP/+GF7//hphP/4aIT/9159//dUd//2UXf/91l+//deg//3W4P/91mD//ZYhP/2
V4X/9laG//VVhvn/W5L/9FKHsQAAAAD/f38CAAAAAPpvdDn/dHf/+m1y+/ptc//5bHT/+Wt1//lqdf/5a3j/+Wd2//ldb//5cYP/
+6i0//3Y3v//8/X///7////+///+8vX//dff//qkt//3aYn/9lF4//dagf/3XIT/91mD//ZYhP/2V4X/9laG//ZVhvv/WY//9lWG
OQAAAAAAAAAA+W9vi/94ef75bnH7+m5y//ptc//5bHT/+W13//llcf/5aHb//La9/////////////djd//y1wP/7oa//+6Cv//y0
wf/9197////////////7sMH/91yA//dWff/3XIT/91mD//ZYhP/2V4X/9VaF+/9ckf71VIWLAAAAAAAAAAD5cm+1/3h3//lwcPz6
b3L/+m5y//pvdf/5Zm//+nqD//7k5v///////LO7//pxgf/4XHD/91lv//dZcf/3WHL/91Vy//hXdP/5aob/+6++///////+4uj/
+G2O//dVff/3XIT/91mD//ZYhP/1V4T8/1uO//VVh7UAAAAAAAAAAPpybrv/eXb/+XFw/Ppwcf/6cXP/+mlu//p8gf//9PX//unq
//p8hv/5Xmz/+Wd2//lpev/5aHv/+Gd8//hmfP/4Zn3/+GR+//hgfP/3VHT/+HKO//7m7P//8/b/+GyO//dWff/3XIT/91mD//VY
hPz/XIz/9VWFuwAAAAAAAAAA+nNtuv96df/5cW/8+nFw//pvcP/6bXD//ubn//7r7P/6bHT/+WZw//loc//5YnD/+Wh3//lneP/5
Znn/+GV6//hke//4Y3v/+Ft2//heev/4Wnn/92B///7p7f/+4+n/91p///dbgf/3W4P/9lmD/P9djP/1V4S6AAAAAAAAAAD6dGy6
/3t0//pybvz6dHL/+mdm//28vP//////+4CE//pnbf/5a3P/+oaO//uPmP/5anf/+WZ2//lneP/5Znn/+GR5//hkev/6iJr/+YKX
//hgfP/4WXj/+HOO///////7s8T/9lB4//dehP/2WoL8/16L//VXg7oAAAAAAAAAAPp1bLr/fHP/+nRu/Ptwa//7fHr///////25
uv/6ZGf/+mlu//uYnf////////////3Gyv/5Y3H/+Wl4//lpev/4XXH//LbA////////////+5+v//hceP/4VHT/+7HA///////3
aYn/91l+//Zcgvz/X4r/9lmDugAAAAAAAAAA+ndquv99cv/6d2/8+2lj//2xrv///f3/+np5//pwcf/6ZGj//Lq8/////////v7/
/u3u//lrdv/5aXb/+Wp5//lgcv/93OD///7+///////8ydL/+Fh0//hhfP/5aob///39//qluP/2UXb/9l+C/P9gif/2WoK6AAAA
AAAAAAD6d2q6/35x//p3bfz7bGP//t/d//7d3f/6aGX/+nV0//pmZ//8tbf///7+///////+5uj/+Wt1//lqdf/5a3j/+WJy//3W
2v////////7+//zDy//4WXP/+GeA//dWdP/+2N///dnh//dUd//2X4H8/2KI//ZagLoAAAAAAAAAAPx4abr/f3H/+nZr/Pt1a///
9PP//bm2//toY//6d3T/+mZl//27u/////////////7t7//6bHT/+Wt1//lsd//5YnD//d3h/////////////MnR//hZcf/4aID/
91Vy//y0wf/+9Pf/915+//Zefvz/Y4j/9luAugAAAAAAAAAA/Hppuv+AcP/6dWj8+35z///////9vLn/+2pi//t3cv/6bGn/+5OS
///39////f3//b/B//pmbf/6bXX/+W13//libv/8rbT///39///7+//7mqf/+F1y//hofv/3WHL/+6Cv///////4aIT/9lx8/P9k
h//2XX+6AAAAAAAAAAD8e2i6/4Fv//t3aPz7eWz//tvY//2wqv/7bWT/+3Vv//t2cf/6ZGH//bi4///5+f/6bnH/+m1y//pudP/6
bHT/+Wt1//lodP//+Pn//Le+//lYa//5aXv/+Gd8//dZcf/7oK////////hqhP/3XXv8/2WG//Zef7oAAAAAAAAAAPx7Zrr/gm7/
+3lp/Px4af/8lYv//IZ8//t0af/7dW3/+3Vv//ttaP/7kI3///////uVlv/6Y2b/+nJ2//pxd//5X2j/+pKZ///////6h5L/+WFx
//lpev/5aXv/91lv//y1v//+9Pb/+GF7//dhfPz/ZoX/9l5+ugAAAAAAAAAA/Hxmuv+Dbf/7e2j8/Hdm//2Wiv/8lYr/+3Ro//t2
bf/7dW3/+3Vv//tsaP/+3Nz//vLy//t9fv/6ZGb/+mNn//t6gP//8vL//dvd//ljb//5anj/+Wh3//lpev/5W3D//tre//7a4P/4
WXP/92R9/P9nhP/4X366AAAAAAAAAAD8fmW6/4Rs//t8aPz8eGX//Yp7//2flP/7em3/+3Zr//t2bP/7dm7/+3Fr//t8eP/+5+f/
//////7V1f/+1NX///////7m5//6dn3/+Why//lrd//5anf/+WV1//lxgf///f3/+6m1//dYcP/3ZX38/2iD//hhfLoAAAAAAAAA
APx+Zbr/hWv/+3xm/Px7Zv/8fmv//aCT//yMfv/7dGf/+3hs//t2bP/7dm7/+3Bp//t2cf/9sbD//uDg//7g4P/8sLH/+nF1//pp
b//6bXX/+Wt1//luef/5W2r//La9///////5cYP/+GJ3//dle/z/aYP/+GJ7ugAAAAAAAAAA/X9kuv+Ga//7fWX8/H1n//x5ZP/8
jn7//aGU//x9bv/7dmn/+3hs//t2bP/7dm7/+3Ns//tpZP/6aWb/+mhn//pmZ//6bnD/+m90//psc//6b3f/+WRv//p9h///////
/Li///lcbv/5aXv/92V5/P9qgv/4Ynu6AAAAAAAAAAD8gGK6/4dq//t+Zfz8fmb//H1m//x7Z//9mov//ZuN//x5af/7dmn/+3hs
//t2bP/7dW3/+3Zw//t0cP/6c3H/+nNy//pwcf/6b3L/+nF2//pnbf/6bXX//urs//7l5//5Z3X/+Wd3//lneP/4Znj8/2uB//hk
eroAAAAAAAAAAP2CYrr/iGn//H9k/Px/Zf/8fmb//Hxl//x/a//9npD//ZuO//x9bv/7dWf/+3Zr//t2bf/7dW3/+3Zv//t1cf/6
dHL/+nNy//ptbv/6YmX/+4CD//7p6v//9PX/+nqD//llcf/5a3j/+Wh3//hnePz/bID/+GV6ugAAAAAAAAAA/YJht/+JaP/8gGP8
/YBk//x/Zf/8fmb//Hxl//x/a//9mov//aGU//yMfv/7em3/+3Rp//tzaf/7bWT/+2pj//toY//6aGb/+np5//23uP///////uTl
//t8gv/5Zm//+W13//lqdf/5aXb/+Gh3/P9tf//5ZXm3AAAAAAAAAAD9g2KP/41p/vyBYvv9gWP//YBk//x/Zf/8fmb//Htl//x7
Z//8jn7//aCT//2fk//8lIr/+4Z8//2wqv/9urb//bm2//7b2v////////////26uv/6bnH/+mlu//pvdf/5bHT/+Wt1//lqdv/4
aHX7/3CA/vlneY8AAAAAAAAAAP+HXj7/i2b//YNh+/2CY//9gWP//YBk//x/Zf/8fmb//H1m//x5ZP/8fWv//Yp7//2Wiv/8lYv/
/tvY////////8/L//t3b//2wrf/7fHr/+mdm//pvcP/6cHP/+m5y//ptc//5bHT/+Wt1//lpdfv/b33/+mZ3PgAAAAD/f38CAAAA
AP2EYLf/jmn//IJh+f2CYv/9gWP//YBk//x/Zf/8fmb//H1n//x7Zv/8eGX//Hdm//x4af/7eWz/+35z//t1a//7bGT/+2lj//tw
a//6dHH/+nFw//pwcf/6b3L/+m5y//ptc//4a3P5/3R+//lpdLMAAAAAqlVVA/9/fwL/f38C/4tcFv2HYtT/jmj//IJh/PyBYvv8
gGP8/H9k/Pt+Zfz7fWX8+3xm/Pt8aPz7e2j8+3lp/Pt4aPz6dWj8+nZq/Pp3bfz6d2/8+nRu/Ppybvz5cm/8+XFw/PlvcPz5bnH7
+W5y/P92fP/7bnXU/2hzFv9/fwL/f38CAAAAAP9/fwIAAAAA/3lYF/+IYrP/i2b//41p//+JaP//iGn//4dq//+Ga///hWv//4Rs
//+Dbf//gm7//4Fv//+BcP//f3H//35x//99cv//fHP//3t0//96df//eHb//3h3//94ef//dXf//XF2r/NjbhcAAAAA/39/AgAA
AAAAAAAAAAAAAP9/fwIAAAAAAAAAAP+FYkH9h2OL/YVjtP2CY7n8gGK6/X9kuvx+Zbr8fmW6/Hxmuvx7Zrr8emi6/Hppuvx4abr6
d2q6+ndquvp1bLr6dGy6+nNtuvxzb7n8dHGx/XRyiPpycjwAAAAAAAAAAP9/fwIAAAAAAAAAAAAAAAAAAAAAAAAAAP///wH///8B
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAP9/fwL///8BAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAoAAAAKAAAAFAAAAABACAAAAAAAEAaAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
/39/Av9/fwR/f38CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH9/fwL/P38E/39/AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAA/1VVAwAAAAAAAAAAAAAAAP9iiQ3/aXgR8Gl4EfBpeBHwWngR8Fp4EfBaeBHwWngR8Fp4EfBaeBHwWngR8FqHEfBaeBHw
WocR8FqHEfBahxHwWocR8FqHEfBahxHwWocR/1qHEf9ciwsAAAAAAAAAAAAAAAD/VaoDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAA/39/AgAAAAD3Z3cg/Gt7fvtpesP6Z3ro+WZ67vdkee/3ZHrv92N67/die+/3Ynvv92F87/dgfe/3Xn3v9l5+
7/ZdgO/2XIDv9luB7/Zbge/2WoLv9lmC7/ZYg+/1WITv9VeE7/dXhe74Vofm+VeJw/xXjHjuTH8eAAAAAP9/fwIAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAABqlVVAwAAAAD6a3Vv+2168P9wgP//bX3//ml6//1oev/9Z3v//Gd8//xmfP/8ZX3//GR+//xjfv/8
Y3///GKA//xhgP/7YIH/+1+C//tfgv/7XoP/+12E//tchP/7W4X/+1uG//pahv/6WYf//FiI//9ajP//W5H/+laL7/VViGkAAAAA
/1VVAwAAAAAAAAAAAAAAAAAAAAAAAAAA/1WqAwAAAAD3anON/3V///trdv/4aXX7+Gl2/Phnd/74Z3f++GZ4/vdlef73ZHn+92R6
/vdjev73Ynz+92N9/vdifv73Yn/+9mGA/vZggP72X4D+9l2A/vZcgP72W4H+9lqB/vZZgv71WYP+9ViD/vVXhP71V4X89VWF+/hW
iP//W5L/9FOFjQAAAAD/VaoDAAAAAAAAAAAAAAAA/1VVAwAAAAD6bXJt/3Z+//lsdPr3a3T++Wp1//lqdv/5aXb/+Wh3//lneP/5
Znj/+GZ5//hme//4Znz/+GN6//hdd//4WXX/+FZ0//hVdf/3Vnf/91l6//ddf//3X4L/916C//dcgv/3W4L/91qD//ZZg//2WIT/
9leF//ZXhf/1VYX+9lWG+v9bk//3VYdmAAAAAP9VqgMAAAAA/39/AgAAAAD/cnId+2909Pxvdfz6bHP9+mx0//lrdf/5anX/+Wp2
//lpdv/5aHf/+Wh5//loev/4X3P/+Ftx//hmfP/5eo7/+o2f//uaq//7mqz/+ouh//h3kf/3YID/9lN3//dWe//3XoL/912C//da
gv/3WoP/9lmD//ZYhP/2V4X/9leF//VVhv36V4n8+FSI9P9VhBsAAAAA/wB/AsxmZgUAAAAA+m9xfP94ev/5bXH7+m5z//ptc//5
bHT/+Wt1//lqdf/5aXb/+Wt5//lkc//5X3H/+oOS//y+xv/+7vD//////////////////////////////////u3x//y7yP/4fJf/
91R5//dYff/3XoT/91qC//dag//2WYP/9liE//ZXhf/2V4X/9FWF+/9bkf/2U4d6AAAAAP9/fwT/f38CAAAAAPlwcMX/dXb++W9x
/Ppucv/6bnP/+m1z//lsdP/5a3X/+W14//lgbv/6eIT//crP/////////////u7w//3I0P/7qrb/+5uq//ubq//7qbf//cfR//7u
8f////////////zG0v/4bY3/9lJ5//dehP/3W4L/91qD//ZZg//2WIT/9leF//VXhfz/Woz+9VWFxgAAAAD/f38CAAAAAP9zXAv5
cG/p/nNz//lvcP76b3L/+m5y//puc//6bXP/+m52//lha//7lp7///b3///////91tr/+46b//lnef/4XHH/91pw//hacf/4WXL/
91dy//hYdP/4Yn7/+omf//3U3P///////vX3//mNpv/2UXj/916D//dbgv/3WoP/9lmD//ZYhP/1V4T+/FmI//VVhennXIsLAAAA
AAAAAAD/f2MS+nJu8P5zcf/5cHD++nBx//pvcv/6bnL/+nB1//pjav/8qa7////////5+f/7naX/+WJw//lgcP/5Z3f/+Wh6//ho
e//4Z3z/+GZ8//hmff/4ZX7/+GF8//hYdv/4WHf/+paq///4+v//////+qG1//ZReP/3XoT/91qC//dag//2WYP/9ViD/vpZh//1
VoTw8FWNEgAAAAAAAAAA/3hpEfpzbe//dHH/+XFv/vpxcP/6cHH/+nF0//pmav/7mZ3///////7v8P/6gor/+V9q//ltef/5bXr/
+Wl5//lneP/5Znj/+GZ5//hlev/4ZHr/+GN7//hkff/4ZoD/+GWA//dUdP/5eJL//u7x///////5jqb/9lJ5//deg//3WoL/91qD
//VZg/76Wob/9VeE7/BahxEAAAAAAAAAAP94aRH6dG3v/3Vw//lybv76cnD/+nJx//psbf/7fH////X1///39//7hIn/+WNr//lw
ef/5Y2//+V9t//lkcv/5aXj/+Wd4//lmeP/4Znn/+GV6//hle//4YHj/+Fhz//hZdf/4ZYH/+FZ1//l4kv/+9vj//vT2//hsjP/3
WH7/912C//dbgv/2WoL++1uG//VYhO/wWocRAAAAAAAAAAD/eGkR+nRs7/92cP/6c27++3Jv//pzcf/6aWj//dDQ///////8oaT/
+mJn//pxd//5Z2//+o+W//uiqf/6gIr/+WNx//lpeP/5Z3j/+WZ4//hnev/4YHX/+XSI//uerf/6j6H/+F55//hlgP/4VHP/+pis
///////9ytX/9lR5//degv/3W4L/9lqB/vtbhf/2WIPv8FqHEQAAAAAAAAAA/3hpEfp1a+//d2//+nNt/vt1cP/6bGn/+4yL////
///+2tr/+mhq//pydf/6Zmv//KCk//////////////f4//qAiv/5ZHL/+Wl4//loeP/5ZHb/+XGD//7t7/////////////uruP/4
WXX/+GWA//hYd//91t7///////l8mP/3Vnr/916C//Zbgf77XIT/9lmC7/BahxEAAAAAAAAAAP94aRH6dmvv/3hu//p0bP77dnD/
+2pk//3GxP//////+5WV//poaf/6c3b/+mRo//3Mzv////////n5///////7paz/+V9s//lref/5ann/+V9w//uQnf////////r6
///+/v/93OH/+Fx2//hlf//4WHb/+omf///////8vcv/9lN3//dfgv/2XID++12E//Zagu/wWocRAAAAAAAAAAD/eGkR+nZq7/94
bv/6dWz++3Rs//t1b///8vL//vLx//pzcf/6cHD/+nJz//pmaP/9yMn////////7+////v7/+6Ko//lhbP/5bHj/+Wt4//lgcP/7
jpr///7+///8/P///////dbc//hddf/4ZH3/+GF8//hifv/+8PP//vDz//dggP/3XX//9l2A/vteg//2W4Hv8FqHEQAAAAAAAAAA
/3hpEfp3au//eW3/+nds/vtwZ//8ioP///////7Ozf/6amb/+nRy//pzcv/6Z2j//cnK///+/v//+/v///7+//yjqP/5YWv/+W13
//lreP/5YW//+4+a///+/v///Pz///7///3W3f/4XnX/+GV8//hlfv/4WHT//MjR///////4eJL/91h6//ZfgP77X4L/9luB7/Ba
hxEAAAAAAAAAAP94aRH7eGnv/3ps//p4bP77bmP//JuV///+/v/9sa3/+2lk//t1cf/6dHL/+mZm//3LzP////////v7///////8
o6f/+WJr//ltd//5bHf/+WJv//uPmf////////z8///////92d//+F1z//hmfP/4Zn3/91dy//upt///////+oyi//dWd//2YID+
+1+C//ZcgO/wWngRAAAAAAAAAAD/eGkR+3lo7/97bP/6eWz++21h//yqo////////K+r//tqY//7dXH/+3Rw//psav/7kZD///T0
///+/v/+4OD/+nd8//pqcf/6bXX/+Wx1//lqdf/5bXn//dba///+/v//9vf/+5Wh//hfc//4Z3v/+GZ8//hZcv/7m6v///////ua
rP/4VXX/9mGA/vtggf/2XYDv8FqHEQAAAAAAAAAA/3hpEft6aO//fGv/+npr/vtxY//8mpH///X1//ynof/7bGT/+3Zv//tzbv/7
dXL/+mNh//2zs////v7/+4iK//pmaf/6b3T/+m1z//lsdP/5bXb/+WJu//qDjf///v7//K+3//lXav/5aXv/+GZ5//hnfP/4WnH/
+5ur///////7m6z/+FZ0//dif/78YYD/9l5+7/BaeBEAAAAAAAAAAP94aRH7emfv/3xq//t5af77d2j/+4B0//ylnf/7hXz/+3Np
//t1bv/7dG7/+3Vw//psaP/7k5L///////yxsv/6ZGb/+nN2//puc//6bXT/+nB4//lfaf/8r7T///////qMl//5YXH/+Wl5//lm
eP/4aHv/91pw//uqtv//////+o6g//hZdf/3Y37+/GKA//defe/wWngRAAAAAAAAAAD/eGkR+3tn7/99av/7emj+/Hho//x/cf/8
npX//JCG//t0af/7dm3/+3Vt//t0bv/7c27/+3Fu//7r6///9PT/+nt8//plZ//6b3L/+m5z//piaf/6d3////P0//7q7P/5aXX/
+Wl2//loeP/5Z3j/+Wl6//hccf/8ydD///////l7j//4XXf/92N9/vxjf//3YH3v8Fp4EQAAAAAAAAAA/3hpEft8Zu//fmn/+3tn
/vx6aP/8emr//ZqP//yZj//7d2v/+3Zs//t2bP/7dW3/+3Zv//tsZ//8lJL///////7p6f/7jI3/+m9y//pucv/7io///unq////
///6j5b/+WNu//lreP/5aXb/+Wh4//lnd//5aHr//vDy//7x8//4Znz/+GJ6//dje/78Y37/92F87/BaeBEAAAAAAAAAAP94aRH7
fGXv/39o//t7Z/78fGj//Hhm//2Pgf/9opf/+4F1//t1af/7d2z/+3Zs//t0bf/7dnD/+2tm//ygnf//+/v////////09P//9PT/
///////6+//8nKD/+WNs//ltd//5anX/+Wp2//lreP/5X3D/+o+b///////8wMj/+Fpx//hmfP/3Y3r+/GR+//die+/wWngRAAAA
AAAAAAD/eGkR+31l7/+AaP/7fGb+/Hxo//x5Zv/8gXD//aGV//yUiP/7dmj/+3ds//t2bP/7dmz/+3Rt//t1b//7a2b/+4F+//24
t//+29v//tvb//23uP/6fYD/+mZr//pvdf/5bHT/+Wt1//lqdf/5a3f/+WFw//3Y3P//////+oOS//hfc//4Znv/92R6/vxlff/3
Ynvv8Fp4EQAAAAAAAAAA/3hpEfx+ZO//gGf/+31m/vx9Zv/8fGj//Hlm//2ThP/9o5f//IV4//t1Z//7eGz/+3Zs//t2bP/7dG3/
+3Zw//tvav/6aGX/+mpo//ppaP/6Zmf/+mtu//pwdP/6bXP/+m1z//lsdP/5b3j/+V9q//uepv///////c7T//lfcP/5aHr/+GZ5
//dkef78Znz/92N67/BpeBEAAAAAAAAAAP+HaRH8gGTv/4Fm//t+Zf78fWb//H1n//x7Zv/8fmz//Z6Q//2ekv/8fnD/+3Zo//t4
bP/7dmz/+3Zs//t0bf/7dW//+3Vw//t0cP/6c3H/+nNy//pxcv/6b3H/+m5y//puc//6cHf/+WNr//qCiv//9/f///X2//p2g//5
ZHT/+Wh5//lmeP/3ZXn+/Gd8//dkeu/waXgRAAAAAAAAAAD/h2kR/IBj7/+CZv/7fmT+/H5l//x9Zv/8fWf//Hpl//yGdP/9opX/
/ZyP//x+cP/7dWf/+3hr//t3bP/7dmz/+3Vt//t0bv/7c27/+3Jv//pycP/6cXD/+nBx//pxdP/6cHT/+mJo//uDif//7/D/////
//uXnv/5YW7/+Wt5//lod//5Z3j/+GZ4/v1ne//3ZHnv8Gl4EQAAAAAAAAAA/41jEvyAYvD/g2X//H9k/vx/Zf/8fmX//H1m//x9
Z//8eWX//Ip4//2ilf/9npL//IV4//t2aP/7dWn/+3Zs//t2bf/7dW7/+3Zw//t1cP/7dXH/+nNy//pwcP/6aGn/+mhq//ygov//
+fn///////yprv/5YWv/+W13//lqdv/5aXb/+Wh3//hnd/79aHr/92Z58PBjcRIAAAAAAAAAAP+JTg38gmHr/4Rl//yAY/79gGT/
/H9l//x+Zf/8fWb//H1n//x5Zf/8hnT//Z6Q//2jl//8lIj/+4J1//t3bP/7dGn/+3Np//tsZP/7amT/+2lk//pqZv/6cnD/+5WV
//7Y2P////////b2//yZnf/6Y2r/+m52//lrdf/5anX/+Wp2//lpdv/4aHf+/ml6//hneOvrYnUNAAAAAP9/fwIAAAAA/IJhx/+I
Z/78gWP8/YBj//2AZP/8f2X//H5l//x9Zv/8fWf//Hpl//x+bP/9k4T//aGV//2il//8mY///I+G//uFfP/9p6H//a6p//2xrf/+
zcz//u/v/////////////c3N//t9f//6ZWn/+nB1//ptc//5bHT/+Wt1//lqdf/5anb/+Gl2/P9tff74ZnfHAAAAAP9/fwL/f38E
AAAAAP2DYYD/jWn//IJh+/2BY//9gGP//YBk//x/Zf/8fmX//H1m//x9Z//8e2b//Hll//yBcP/9j4L//ZqP//yflf/8pJz/////
///////////////////v7//9w8L/+4yK//ppaP/6bG3/+nF0//pucv/6bnP/+m1z//lsdP/5a3X/+Wt1//dpdfv/cX//+Wd3gAAA
AAD/f38E/39/AgAAAAD/g2Ad/IVi9/+FY/z8gWL+/YFj//2AY//9gGT//H9l//x+Zf/8fWb//H1n//x8aP/8eWb//Hhl//x6av/8
f3D/+4B0//yakf/8p6H//JuU//yJgv/7dW//+2pl//psaf/6c3H/+nJx//pwcf/6b3L/+m5y//puc//6bXP/+mx0//hrdP37bHf8
+mt39PZpch0AAAAA/39/AgAAAAD/qlUDAAAAAPyCYG//j2n//INh+vyBYf79gWP//YBj//2AZP/8f2X//H5l//x9Zv/8fGb//Hxo
//x8af/8emj//Hho//t3aP/7cWP/+25h//tuZP/7cGf/+3Rs//t2cP/7dXD/+3Jv//pxcP/6cXD/+nBx//pvcv/6bnL/+m5z//ls
c/75bHT6/3V///dpdG0AAAAA/1VVAwAAAAAAAAAAAAAAAP+qVQMAAAAA+4Rfjf+Paf/+hGL//IJh+/yBY/z8gGP+/H9k/vt+ZP77
fmX++31m/vt8Zv77e2f++3to/vt6aP77eWn++npr/vp5bP76eGz++ndt/vp1bP76dGz++nNt/vpzbv75cm7++XFv/vlwcP75b3D+
+W9x/Pltcfv8b3T//3Z9//lqc40AAAAA/1WqAwAAAAAAAAAAAAAAAAAAAAD/AAAB/1VVAwAAAAD8hWFx/Ydk8v+Naf//iGb//4Rl
//+DZf//gmb//4Fm//+AZ///gGj//39o//9+af//fWr//3xq//98a///e2z//3ps//95bf//eG7//3hu//93b///dnD//3Vw//90
cf/+c3H//3Nz//91dv//eHr//HF18Ppucm8AAAAAqlVVAwAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/f38CAAAAAPeDXCH/
h2N+/YVjw/2DYuj9gWPu/IBj7/yAZO/8fmTv+31l7/t8Ze/7fGbv+3tn7/t6Z+/7eWjv+3lo7/t4ae/6d2rv+nZq7/p2a+/6dWvv
+nRs7/p0be/6c23v+nJv7vpzceb8c3HD/HR0e/dvbyAAAAAA/39/AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AP+qVQMAAAAAAAAAAAAAAAD/iWIN/4dpEf94WhH/h2kR/3hpEf94aRH/eGkR/3hpEf94aRH/eGkR/3hpEf94aRH/eGkR/3hpEf94
aRH/eGkR/3hpEf94aRH/eGkR8HhpEf94eBH/c3MLAAAAAAAAAAAAAAAA/1VVAwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAA/39/Av9/fwT/f38CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH9/fwL/f38E/39/AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAKAAAADAAAABgAAAAAQAgAAAAAACAJQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAA/wAAAf9VVQP/f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E/39/BP9/fwT/
f38E/39/BP9/fwT/P38E/z9/BP8/fwT/P38E/z9/BP8/fwT/P38E/z9/BP8/fwT/P38E/z9/BP8/fwT/P38E/1VVAwAAAAEAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/VVUDAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/VaoDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAA/wAAAf///wEAAAAAfwB/Avpqezz6aXt0+2d7l/pme5/3ZHmg+GR6oPhieqD4Ynqg+GF8oPhhfKD4YXyg
+F99oPhffaD3X32g915/oPdef6D3XH+g91yBoPdcgaD3WoKg91qCoPdZgqD1WYKg9VeEoPVXhKD1VoSg+FiGn/hXiJf6Vohw/1mN
NgAAAAAAAAAA/39/Av8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/f38CAAAAAAAAAAD8anhd+2t50P9s
e///b4D//26A//9tgf//bIH//2yC//9rg///aoP//2mE//9phP//aIX//2eG//9nhv//Zof//2WH//9liP//ZIj//2OJ//9iiv//
Yor//2GL//9gi///YIz//1+M//9ejf//XY3//12O//9cj///XJD/+1eK//tWi8v2VYhaAAAAAAAAAAD/AP8BAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAP///wEAAAAA7mZ3D/psdrD/cn7//216//dodv74Z3b7+Gd3+/hmd/v4Znj792V4+/dkefv3ZHn792N6
+/dievv3Ynv792F8+/dgfPv3YH379199+/Zefvv2Xn779l2A+/ZcgPv2XIH79luB+/Zagvv2WoL79lmD+/VZg/v1WIT79VeE+/VX
hfv1VoX79VWF/v9YjP//WpD/+VWKqudFcwsAAAAAfwB/AgAAAAAAAAAAAAAAAAAAAAAAAAAA/wD/Af9/fwL/bW0O+251zv9zff/4
anT7+Gl0/flpdv/5aXf/+Wh3//lneP/5Z3j/+WZ5//hmef/4ZXr/+GR6//hje//4Y3v/+GJ8//hiff/4YX3/+GF+//hgf//3X3//
915///ddgP/3XYD/91yB//dbgf/3W4L/91qC//dZg//2WYP/9liE//ZYhP/2V4X/9laG//VVhv31VIb7/1uS//hVib//XIsL/39/
Av8A/wEAAAAAAAAAAAAAAAAAAAAA/1VVAwAAAAD5bHKw/3V8//lrc/n5a3X/+Wt1//lqdv/5aXb/+Wl3//lod//5Z3j/+Wd4//lm
ef/4Znn/+GV6//hle//4Zn3/+GV9//hjff/4YHv/+F57//hde//4Xn3/92B///dhgf/3YIL/916B//dcgf/3XIH/91uC//dagv/3
WYP/9lmD//ZYhP/2WIT/9leF//ZWhv/2Vob/9VWG+f9bk//0U4asAAAAAP9VVQMAAAAAAAAAAAAAAAD/qqoDAAAAAPlucVr/dnv/
+m1z+vptc//5bHT/+Wt0//lrdf/5anb/+Wl2//lpd//5aHf/+Wd4//lneP/5Z3r/+Gh7//hid//4WnL/+Fly//hed//4Zn//+GyF
//hrhf/4ZIH/91t6//dUdv/3VHf/91p9//dfgv/3XYL/91uB//dbgv/3WoL/91mD//ZZg//2WIT/9liE//ZXhf/2Vob/9laG//ZU
hvr/WpH/9lOIVgAAAAD/VaoDAAAAAP8AAAH///8B/39/AvlucNX/c3f++W5y/Pptc//6bXP/+Wx0//lrdP/5a3X/+Wp2//lpdv/5
aXf/+Wh3//lqev/5YXP/+V1w//lxg//6maf//L/I//3Z3//+6+7///X2///19v/+6+7//dng//y9yv/6lar/+GqI//ZTeP/3V3z/
91+D//dcgv/3W4L/91qC//dZg//2WYP/9liE//ZYhP/2V4X/9laG//VWhfz9WIz+9VOF0v9/fwL///8BAAAAAP9/fwIAAAAA/3Bw
NPxzdP/5b3H++m9y//pucv/6bXP/+m1z//lsdP/5a3T/+Wt1//lqdf/5a3j/+Wh2//lebv/6foz//cHI///z9P//////////////
/////////////////////////////////////////vL0//y9y//4dpP/9lJ4//dcgP/3XYP/91uC//dagv/3WYP/9lmD//ZYhP/2
WIT/9leF//ZWhf/1VYX++leK//pYiTQAAAAA/3//AsxmZgUAAAAA+nBwcf95eP/5b3D7+m9x//pvcv/6bnL/+m1z//ptc//5bHT/
+Wt0//ltd//5ZXH/+Wp2//y2vf//+vr////////////+4+b//LrD//qaqP/5hJb/+XqO//l6j//5gpf/+pip//y4xf/+4uf/////
////////+fr/+7HB//ddgf/3Vnz/916D//dbgv/3WoL/91mD//ZZg//2WIT/9liE//ZXhf/1VoX7/1yQ//hVh3EAAAAAzGZmBf9/
fwQAAAAA+nJumv95d//5cG/7+nBx//pvcf/6b3L/+m5y//ptc//6bHP/+m92//lkbv/6fYb//t7h/////////////dPY//uOmv/5
ZXf/+Ftw//hccf/4XnT/+F92//hedv/4XHX/+Fh0//hXdP/4X3z/+omf//3R2v////////////3b4//4cZD/91R6//dehP/3W4L/
91qC//dZg//2WYP/9liE//ZYhP/1V4X7/1yP//VWhpoAAAAA/z9/BP9/fwQAAAAA+nNuof96d//5cW/7+nFw//pwcf/6b3H/+m9y
//pucv/6cHX/+mVs//qCiP/+8PH///////7x8v/7maH/+WFw//lgcP/5Z3j/+Wl6//loe//4Z3v/+GZ7//hle//4ZXz/+GV9//hl
fv/4YX3/+Fh2//hYd//6kqf//u/z///////+7/L/+HWT//dUev/3XoP/91uC//dagv/3WYP/9lmD//ZYhP/1V4X7/12O//VXhaEA
AAAA/z9/BP9/fwQAAAAA+nJtoP96dv/5cW77+nFw//pxcP/6cHH/+m9x//pwdP/6aW3/+3+E///w8f///////uDi//p6g//5X2z/
+Wt4//lref/5aHf/+Wd4//lneP/5Znn/+GZ5//hlev/4ZHr/+GN7//hje//4Ynz/+GN+//hjf//3VXT/+HCL//3d5P///////u/y
//hxkP/3Vnz/912D//dbgv/3WoL/91mD//ZZg//1WIT7/12O//VXhKAAAAAA/z9/BP9/fwQAAAAA+nRtoP97df/6cm77+nJv//px
cP/6cXD/+nBx//pvcf/6bnL//uPj///////+4eL/+m52//lmb//5b3n/+Wx4//lreP/5a3n/+Wh3//lneP/5Z3j/+WZ5//hmef/4
ZXr/+GR6//hke//4ZX3/+GR+//hkf//4ZYH/+Fp5//hhgP/93uT///////3f5v/3XYD/91yA//dcgv/3W4L/91qC//dZg//1WYP7
/16N//VXhKAAAAAA/z9/BP9/fwQAAAAA+nRsoP98df/6cm37+3Jv//pyb//6cXD/+nNy//pmZ//9vLz////////x8f/7fIH/+mdu
//pvd//5aHL/+WFs//lgbf/5X23/+Wh2//lod//5Z3j/+Wd4//lmef/4ZXn/+GV6//hjev/4WXL/+Flz//hXc//4Xnn/+GWA//ha
ef/5cIv//vDz///////7s8P/9lF3//dfg//3W4H/91uC//dagv/2WYP7/1+M//VXhKAAAAAA/z9/BP9/fwQAAAAA+nRsoP98dP/6
c237+3Nu//tyb//6c3D/+mxr//uGhv//+/v///7+//ydn//6Y2j/+nF3//ppcP/6d37//Lq+//3Gyv/8rrT/+Wx4//lndf/5aXj/
+Wd4//lneP/5Znn/+GV5//hlev/7qbX//MTN//y3w//5con/+Fx5//hlgf/4VHT/+pOo///+/v//+vv/+HaT//dXfP/3XoL/91uB
//dbgv/2WoL7/2CM//VZgqAAAAAA/z9/BP9/fwQAAAAA+nVsoP99dP/6dGz7+3Ru//tzbv/7dXH/+mhm//3Hxv///////tnZ//po
av/6cXT/+m90//pobv/+19n//////////////////MLH//lhbv/5a3n/+Wh3//lneP/5aXr/+Fxw//ywuv/////////////////+
4+f/+GN9//hhfP/4Y3//+Fh3//3U3P///////MDM//ZTd//3X4L/91yB//dbgf/2WoL7/2CL//dZgqAAAAAA/z9/BP9/fwQAAAAA
+nVsoP9+c//6dGz7+3Rt//t0bv/7cWv/+315///29v//////+5aV//poaf/6cnT/+mxv//p4fP//9/f///39///7+////f3//uvt
//lqdv/5aXb/+Wl3//lod//5aXn/+WBy//3a3v///f3///v7///9/f//////+XyQ//hcd//4ZX//+Fh2//qJn////////vX3//hr
if/3Wn3/916B//dcgf/2W4H7/2GL//dagqAAAAAA/z9/BP9/fwQAAAAA+ndqoP9/c//6dWv7+3Vt//t3b//7a2T//KSh///////+
5+b/+nBv//pxcP/6cXL/+m1v//p4fP//9PX////////9/f///////ufp//lrdf/5anX/+Wp2//lpd//5aXj/+WFy//3Y3P//////
//39/////////v7/+XuP//hdd//4ZH3/+GF9//hgfP/+5On///////qXrP/2VHf/92CC//ddgP/2XIH7/2KK//dagqAAAAAA/z9/
BP9/fwQAAAAA+ndqoP9/cv/6dmv7+3Zs//t3b//7a2P//cjF///////9wb//+mhl//p0cv/6cXH/+m5u//p5e///9fX////////9
/f///////ujq//lrdf/5anX/+Wp2//lpdv/5anj/+WJx//3Y3P////////39////////////+XyP//hedv/4ZHz/+GV+//hWc//8
ucX///////y/zP/2VHb/92GB//degP/2XID7/2KK//dcgaAAAAAA/z9/BP9/fwQAAAAA+nlpoP+Acf/6dmr7+3ds//t3bf/7cWj/
/t7c///////8pKH/+2ll//p0cf/6cnH/+m5u//p7e///9fX////////9/f///v7//ujq//ptdf/5a3T/+Wt1//lqdv/5a3f/+WNx
//3Z3f///v7///39/////////v//+X6P//hedf/4ZXz/+GV9//hYc//7mar///////3Z4f/3W3r/92B///def//2XYD7/2OJ//dc
gaAAAAAA/z9/BP9/fwQAAAAA+3lpoP+Bcf/6d2r7+3dr//t1av/7enD//u7t///////8j4r/+21o//t0cP/6cnD/+nBu//p2df//
9fX////////8/P///////ufo//pqcP/5bHX/+Wx1//lrdf/5bHf/+WFu//3U2f////////z8////////////+XeJ//hgdv/4ZXv/
+GV9//hcdf/6gpf///////7s7//4ZYH/+F59//dff//2Xn77/2SI//dcf6AAAAAA/z9/BP9/fwQAAAAA+3lpoP+BcP/6eGn7+3lr
//t1aP/7gXf///n4///////8kIr/+25n//t0cP/7cm//+nNx//praf/8qan///n5///8/P//8fH/+5mc//pnbf/6bnX/+Wx0//lr
dP/5bHb/+WVx//qIkv/+7e////39///5+v/8srv/+WB0//hnev/4ZXr/+GV7//hedv/5eo/////////29//4a4b/+F17//hgf//2
Xn77/2WI//def6AAAAAA/39/BP9/fwQAAAAA+3pnoP+CcP/7eGn7+3lq//t3af/7em7//ufl///5+f/8ioP/+3Bo//t1b//7c27/
+3Jv//p0cf/6Y2H//cTD///////8rK3/+mBj//pxdf/6bXP/+m1z//lsdP/5a3T/+W54//lbaP/7p67///////3Ax//5WGr/+Wl6
//lmef/4Znn/+GZ7//hfdv/5eo/////////19//4bIX/+F57//hhfv/3X337/2WH//def6AAAAAA/39/BP9/fwQAAAAA+3pnoP+D
b//7eWj7/Hlp//t5av/7d2n//J2U//yoof/7e3H/+3Rr//t1bf/7dG7/+3Nu//t1cf/6aWb//Kmo///////9ycr/+mZp//pydf/6
bnL/+m1z//ptc//6bHT/+W53//libP/9x8z///////ujrP/5X2//+Wp6//lneP/5Znn/+Gd7//hedP/6hJX///////7s7//4ZoD/
+GB7//hhff/3YH37/2aH//dffaAAAAAA/39/BP9/fwQAAAAA+3xnoP+Db//7emj7/Hpp//x5af/7eGn//JOI//yelv/7hHr/+3Np
//t2bf/7dG3/+3Ru//t0b//7bmr/+4SC///8/P//9/f/+n+A//ppa//6cnX/+m9z//pudP/6cHf/+WZu//p7g///9/f///v8//p9
iP/5ZHP/+Wl4//lneP/5Z3j/+Wh7//hbcP/6m6j///////3a4P/4Xnj/+GN9//hiff/3YHz7/2eG//hffaAAAAAA/39/BP9/fwQA
AAAA+3xnoP+Ebv/7emf7/Hto//x6af/8d2b//I+D//yjmv/8jIL/+3Rp//t2bf/7dW3/+3Rt//t0bv/7dXD/+2ll//3JyP//////
/tjY//pvcP/6Zmj/+mxw//pscP/6ZGr/+mxz//7X2f///////cbK//lgbf/5bHj/+Wl3//lod//5Z3j/+Wl6//lbb//8u8T/////
//zByv/4WXL/+GV9//hifP/3YXz7/2eG//hffaAAAAAA/39/BP9/fwQAAAAA+3xmoP+Fbv/7e2f7/Hto//x7af/8d2b//IZ3//yh
l//8loz/+3dr//t3a//7dmz/+3Vs//t0bf/7dG7/+3Fs//t7eP/+7u7///////7g4P/7lZb/+np8//p5fP/7lJf//uDh///////+
7u//+XV9//loc//5a3b/+Wl2//lpd//5aHf/+Wd4//lmd//+5ej///////ubqf/4WnL/+GZ9//hje//3Ynv7/2iF//hhfKAAAAAA
/39/BP9/fwQAAAAA+31moP+Gbf/7e2b7/Hxn//x7aP/8emf//Hxs//2ckP/8oJX/+4F1//t1af/7d2z/+3Zs//t1bf/7dG3/+3Vv
//tuaP/8hoP//uPj//////////////n5///5+v////////////7i4//7gYf/+WZv//ltdv/5a3X/+Wp2//lpdv/5a3n/+WBw//uP
m/////////X3//lxg//4Ynf/+GV7//hje//3Ynr7/2mE//hhfKAAAAAA/39/BP9/fwQAAAAA+31koP+GbP/7fGX7/Hxn//x8Z//8
fGj//Hhm//2Qgv/9o5f//JOI//t2aP/7eGz/+3dr//t2bP/7dW3/+3Rt//t2b//7bmn/+3Rx//ytq//+3t3///X1///19f/+3d3/
/Kut//pwdP/6aG7/+m91//lsdP/5a3X/+Wt1//lqdv/5a3j/+WFw//3W2v///////cPK//lccP/4aHv/+GV6//hkev/3Y3r7/2mE
//hifKAAAAAA/39/BP9/fwQAAAAA+39koP+HbP/7fWX7/H1m//x8Z//8fGf//Hpm//yAbv/9npH//aCU//yEd//7dWf/+3hs//t2
a//7dmz/+3Vt//t0bf/7dW//+3Jt//tpZf/6bmz/+nl4//p5eP/6bG3/+mVo//pucf/6b3T/+m1z//ptc//5bHT/+Wt0//lueP/5
X2z/+5qi///+/v//+vv/+n6M//lhc//5Z3r/+GZ5//hlev/3ZHn7/2qD//hieqAAAAAA/39/BP9/fwQAAAAA/X9koP+Ia//7fmX7
/H5m//x9Zv/8fGf//Hxo//x4Zf/8jn7//aKW//2bj//8fG7/+3dp//t4a//7dmv/+3Zs//t1bf/7dG3/+3Ru//t1cP/7c2//+nBt
//pvbv/6cXH/+nJz//pwcv/6b3L/+m5y//ptc//6bHP/+m92//lmb//6eoP//vHy///////8uL//+V1u//lqev/5Z3j/+WZ5//hm
ef/3ZHn7/2uD//hieqAAAAAA/39/BP9/fwQAAAAA/X9ioP+Ia//8fmT7/H9l//x+Zv/8fWb//H1n//x8Z//8e2j//ZiJ//2jlv/9
l4r/+3lq//t2af/7eGz/+3Zr//t2bP/7dW3/+3Vt//t0bv/7c27/+3Nv//pzcP/6cnD/+nFw//pwcf/6b3H/+m9y//pucv/6cHb/
+mdu//pudv/+4OL///////7i5P/5aXb/+Wh2//lod//5Z3j/+Wd4//lmef/3ZXj7/2yC//hkeqAAAAAA/39/BP9/fwQAAAAA/YFi
oP+Jav/8gGP7/X9k//x/Zf/8fmb//H1m//x9Z//8e2b//H9t//2cjv/9opX//ZaK//t8bv/7dWf/+3hr//t3bP/7dmz/+3Vs//t1
bf/7dG7/+3Nu//tyb//6cm//+nFw//pxcP/6cHH/+nFz//pwdP/6Y2j/+3yB//7g4f///////vDx//p9hv/5ZXH/+Wt4//lpd//5
aHf/+Wd4//lneP/4ZXj7/2yC//hkeaAAAAAA/39/BP9/fwQAAAAA/YFiof+Kav/8gGP7/YBk//1/ZP/8f2X//H5m//x9Zv/8fWf/
/Hpl//yAbv/9nI7//aOW//2bj//8hHf/+3Zo//t1af/7d2v/+3Zt//t2bf/7dW3/+3Vv//t0b//7dHD/+nRx//p0cv/6cXD/+mhp
//ppa//8nJ7///Hx////////8PH/+oKI//lkbv/5bXf/+Wp1//lpdv/5aXf/+Wh3//lneP/4Znf7/22B//hleaEAAAAA/39/BP9/
fwQAAAAA/YNimf+Laf/8gWL7/YBj//2AZP/9f2T//H9l//x+Zv/8fWb//H1n//x6Zf/8f23//ZiJ//2jlv/9oJX//JOI//uCdf/7
d2v/+3Rp//tzaf/7dGv/+3Bo//tuZ//7bWj/+2lm//poZf/6cG//+5WV//7W1v////////////7f4P/7gIX/+mVs//pvd//5a3T/
+Wt1//lqdv/5aXb/+Wl3//lod//4Z3f7/26B//pleZkAAAAA/39/BP9mZgUAAAAA/IJidf+Maf78gWL7/YFj//2AY//9gGT//X9k
//x/Zf/8fmb//H1m//x9Z//8emb//Hto//yOfv/9npL//aOX//yglf/8loz//IyC//uEev/7enH//IqD//yPif/8j4r//aOg//3A
vv/+5eT/////////////+vr//Lm6//pvcv/6aW3/+m91//psc//5bHT/+Wt0//lrdf/5anb/+Wl2//lpd//4Z3b7/2+B/vhmd3UA
AAAAzGZmBf+qVQMAAAAA/4NgOv+IZf/9gmH9/YJi//2BY//9gGP//YBk//1/ZP/8f2X//H5m//x9Zv/8fWf//Hxn//x4Zf/8gG7/
/ZCC//2ckP/8oZf//KOa//yelv/8p6D///7+//////////////////////////////Tz//3FxP/7hob/+mZn//pvcf/6cHT/+m5y
//ptc//6bXP/+Wx0//lrdP/5a3X/+Wp2//lpdv/5aHb9/mt7//ppdjoAAAAA/1WqA/8AAAH//wAB/38/BP2DYNX/iGX+/IJi/P2C
Yv/9gWP//YBj//2AZP/9f2T//H9l//x+Zv/8fWb//H1n//x8aP/8emb//Hhm//x8bP/8hnj//I+D//yTiP/8nZX//ufl///19f/+
7ez//t7c//3Fw//8o5//+315//ppZv/6bGv/+nNy//pwcf/6b3H/+m9y//pucv/6bXP/+m1z//lsdP/5a3T/+Wt1//hqdfz9bXr+
92h11v8/fwT///8B/wAAAQAAAAD/fz8EAAAAAPyDX13/jmn//IJg+v2CYv/9gmL//YFj//2AY//9gGT//X9k//x/Zf/8fmb//H1m
//x8Z//8fGf//Hxo//x6Z//8d2b//HZm//t4af/7d2n/+3pu//uAdf/7eXD/+3Fo//trZP/7a2T/+3Br//t1cf/6c3D/+nFw//px
cP/6cHH/+m9x//pvcv/6bnL/+m1z//ptc//5bHT/+Wt1//lrdfr/cn//+Wt3WgAAAAD/qqoDAAAAAAAAAAAAAAAA/1VVA///AAH8
g1+z/45o//uBYPr9gmL//YJi//2BY//9gGP//YBk//1/ZP/8f2X//H5m//x9Zv/8fGf//Hxn//x7aP/8e2n//Hpq//x5af/7eWr/
+3dp//t1aP/7dWr/+3dt//t3b//7dm//+3Vu//tzbv/7cm//+nJv//pxcP/6cXD/+nBx//pvcf/6b3L/+m5y//ptc//6bXP/+Wtz
+f90fv/5anSyAAAAAP9VVQMAAAAAAAAAAAAAAAAAAAAA/38AAv//AAH/f18Q/YZh0v+OaP/8gmD6/IJh/f2CYv/9gWP//YBj//2A
ZP/9f2T//H9l//x+Zv/8fWb//Hxn//x8Z//8e2j//Hpo//x6af/8eWn/+3lq//t4a//7eGv/+3ds//t2bP/7dWz/+3Vt//t0bv/7
c27/+3Jv//pyb//6cXD/+nFw//pwcf/6b3H/+m9y//ltcf35bHL7/3V8//tudc7/dXUN////Af8A/wEAAAAAAAAAAAAAAAAAAAAA
AAAAAP9/fwIAAAAA/4daEf2GYrD/jmj//4hl//uBYf78gmL7/IFi+/yAY/v8gGP7/H5k+/t+ZPv7fWX7+3xl+/t7Zvv7e2f7+3pn
+/t6aPv7eWj7+3hp+/p4afv6d2r7+nZq+/p2a/v6dWv7+nRs+/p0bPv6c237+nJt+/pybvv5cW77+XFv+/lwb/v5b3D7+W5x/v9z
dv//dnr/+m91rv9mdw8AAAAAf39/AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/f38CAAAAAAAAAAD/h2Jg/YZj0P+IZf//
jGn//4tp//+Kav//iWr//4hr//+Ia///h2z//4Zs//+Gbf//hW7//4Ru//+Db///g2///4Jw//+BcP//gXH//4Bx//9/cv//f3P/
/35z//99dP//fHT//3x1//97df//enb//3p2//95d///eXj//nJz//xydc/8cHNdAAAAAAAAAAD///8BAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAA//8AAf//AAEAAAAA/38AAvqIYTz8hmJ0/YNjl/2DY5/7gWKg/X9ioP1/ZKD7f2Sg+31koPt9
ZqD7fGag+3xnoPt8Z6D7emeg+3pnoPt5aaD7eWmg+nlpoPp3aqD6d2qg+nVsoPp1bKD6dGyg+nRsoPp0baD6cm2g+3Nwn/t0cZf8
dHFw/3Z2NgAAAAAAAAAAf39/Av8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/qlUD
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/VVUDAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAf+qVQP/f38E/39/BP9/fwT/f38E/39/BP9/fwT/
f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E/39/BP9/fwT/f38E
/39/BP9/fwT/f38E/1VVA/8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACgAAABAAAAAgAAAAAEA
IAAAAAAAAEIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAAB////Af9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/
f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C
/39/Av9/fwL/f38C/39/Av9/fwL/f38C////Af8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAf8/fwT/VVUDAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/1WqA/9VqgP/AAAB
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAA/1WqAwAAAAAAAAAAAAAAAP9/fwb/cIQZ+Gh8J/hidSf4aHwn+GJ8J/hifCf4Ynwn+GJ8J/hifCf4Ynwn+GJ8J/hi
fCf4Ynwn+GJ8J/hifCf4YoIn+FuCJ/hbgif4W4In+FuCJ/hbgif4W4In+FuCJ/hbgif4W4In+FuCJ/hbgif4W4In+FuCJ/hbgif4
VYIn8VWCJ/hbiSf/W44Z/1WqAwAAAAAAAAAAAAAAAP9VqgMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/f38CAQAAAAAAAADsW20O/G17W/xpeqv7aXrd+md58/lmef74ZXn++GV5
//hkev/4ZHr/+GR7//hje//4Y3v/+GJ8//hifP/4YX3/+GF9//hgff/3YH7/919+//dff//3Xn//915///ddgP/3XYD/91yB//dc
gf/3W4H/91uC//dagv/3WoP/9lmD//ZZg//2WIT/9liE//VXhf72V4X+91eH8/dWiNn6WIml/FiMWelVfwwAAAAA/wAAAf9/fwIA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACqVVUDAAAAAAAAAAH8bHhu
/Gt53v9wf///bn7//2t7//xoef/6Z3j/+mZ5//lmef/4ZXr/+WV6//lkev/5ZHv/+WN7//ljfP/5Ynz/+WJ8//lhff/5YX3/+WB+
//hgfv/4X37/+F9///hef//4XoD/+F2A//hdgP/4XIH/+FyB//hbgv/4W4L/+FqC//hag//3WYP/9lmE//dYhP/3WIT/9leF//lY
hv/+WYr//1uO//9bj//6V4re91WKawAAAAEAAAAAqlVVAwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAD/VVUDAAAAAPBmbSP7bXjB/3J///9sef/3aHX8+Gh2/Phndv34Z3f++Wd4/vhmeP75Znn++GV5/vdlef74ZHr+
+GR6/vhke/74Y3v++GN7/vhifP74Ynz++GF9/vhhff74YH3+92B+/vdffv72X3/+915//vdef/73XYD+912A/vdcgf73XIH+91uB
/vdbgv72WoL+91qD/vZZg/71WYP+9liE/vZYhP71V4X+9VaF/fVWhfz0VoX8/FeK//9bkf/6Voq9709/IAAAAAD/VaoDAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/f38CAAAAAPhtcyr7bnfm/3J8//hqdPr4aXX9+Wp2//lpdv/5
aXf/+Wh3//loeP/5Z3j/+Wd4//lmef/4Znn/+GV6//hlev/4ZHr/+GR7//hje//4Y3z/+GJ8//hifP/4YX3/+GF9//hgfv/4YH7/
919+//dff//3Xn//916A//ddgP/3XYD/91yB//dcgf/3W4L/91uC//dagv/3WoP/91mD//ZZhP/2WIT/9liE//ZXhf/2V4X/9laG
//VVhv30VYb7/1qP//pXiuTyVYUqAAAAAP9/fwIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/f38C/wAAAf9y
ch37bnbm/3B5//dqc/v5a3X/+Wp1//lqdv/5anb/+Wl2//lpd//5aHf/+Wh4//lneP/5Z3j/+WZ5//hmef/4ZXr/+GV6//hkev/4
ZHv/+GN7//hjfP/4Ynz/+GJ8//hhff/4YX3/+GB+//hgfv/3X37/919///def//3XoD/912A//ddgP/3XIH/91yB//dbgv/3W4L/
91qC//dag//3WYP/9lmE//ZYhP/2WIT/9leF//ZXhf/2Vob/9laG//RVhfv/WI3/+VaJ5vVRiBz/AAAB/39/AgAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAB/1VVA/9VVQP7bXLE/3R6//lrcvv6bHT/+Wt0//lrdf/5anX/+Wp2//lqdv/5aXb/+Wl3//lo
d//5aHj/+Wd4//lneP/5Znn/+GZ5//hlev/4ZXr/+GR6//hlfP/4ZX3/+GV+//hkff/4Ynz/+GF9//hgff/4YH7/+GJ///digP/3
YYH/91+A//degP/3XYD/912A//dcgf/3XIH/91uC//dbgv/3WoL/91qD//dZg//2WYT/9liE//ZYhP/2V4X/9leF//ZWhv/2Vob/
9FWF+/9akP/1VIbB/39/Av9VVQMAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/39/BAAAAAD6bXJr/3d8//ltcvr6bXP/+mx0
//lsdP/5a3T/+Wt1//lqdf/5anb/+Wp2//lpdv/5aXf/+Wh3//loeP/5Z3j/+Wd4//lmef/4Z3r/+Gd8//hlev/4X3b/+Fpy//hY
cv/4W3X/+GB6//hifP/4YX3/+F57//hYd//3VXX/91V2//dZe//3Xn//92CC//degf/3XYD/91yB//dcgf/3W4L/91uC//dagv/3
WoP/91mD//ZZhP/2WIT/9liE//ZXhf/2V4X/9laG//ZWhv/0VIX7/1yS//dUiGcAAAAA/1WqAwAAAAAAAAAAAAAAAAAAAAAAAAAA
/wAAAf8AAAH/c3ML+m5y5P1xdf75bXL9+m1z//ptc//6bHT/+Wx0//lrdP/5a3X/+Wp1//lqdv/5anb/+Wl2//lpd//5aHf/+Wh4
//loef/5aXr/+WJ2//hbb//4Y3j/+XuO//udq//8vMb//dDX//7f5f/+5er//uXq//7f5f/9z9j//LvI//qarv/4d5H/91x9//ZT
dv/3Wnz/92CC//degf/3XIH/91yB//dbgv/3W4L/91qC//dag//3WYP/9lmE//ZYhP/2WIT/9leF//ZXhf/2Vob/9VWG/fxYi/32
VIbl/1yLC/8AAAH/AAABAAAAAAAAAAAAAAAAAAAAAP9/fwQAAAAA+W9vWf93eP/5bnH8+m5y//pucv/6bXP/+m1z//psdP/5bHT/
+Wt0//lrdf/5anX/+Wp2//lqdv/5aXb/+Wl3//lref/5ZHX/+V1v//p3hv/8rLb//t/j///7/P//////////////////////////
//////////////////////////////v8//3e5P/7qLr/+G+M//ZTd//3WX3/91+C//dcgf/3XIH/91uC//dbgv/3WoL/91qD//dZ
g//2WYT/9liE//ZYhP/2V4X/9leF//ZWhv/1VoX8/1uP//ZVhlkAAAAA/z9/BAAAAAAAAAAAAAAAAAAAAAD/qqoDAAAAAPpwcKj/
d3j++W9w+/pvcv/6bnL/+m5y//ptc//6bXP/+mx0//lsdP/5a3T/+Wt1//lrdf/5anX/+Wp3//lqd//5Xm7/+naE//y7wv//9vf/
////////////////////////////9vf//uzv//7l6f/+5en//uzv///29/////////////////////////////719//7tsX/+G2M
//ZSd//3XoH/912C//dcgf/3W4L/91uC//dagv/3WoP/91mD//ZZhP/2WIT/9liE//ZXhf/2V4X/9VaG+/9cjv73VYeoAAAAAP9V
qgMAAAAAAAAAAAAAAAAAAAAAAAAAAP9VVQP5cG/b/3R0//lvcP36b3H/+m9y//pucv/6bnL/+m1z//ptc//6bHT/+Wx0//lsdP/5
a3X/+Wx3//lodP/5Ym///Kau///09f//////////////////+Pj//dLY//unsv/5hpf/+XOH//hpfv/4ZHv/+GN7//hogP/5cYj/
+YSZ//uktP/90Nn///f5//////////////////709v/6oLT/91V6//dafv/3XoL/91yB//dbgv/3W4L/91qC//dag//3WYP/9lmE
//ZYhP/2WIT/9leF//VWhf3+WYr/9VaE2/9VqgMAAAAAAAAAAAAAAAAAAAAA//8AAQAAAAD/dWsa+XBu9v1ycf/5cHD++nBx//pv
cf/6b3L/+m5y//pucv/6bXP/+m1z//ptdP/5bHT/+W52//lmcf/5b3n//c3R//////////////////7x8//8sbn/+niH//lfcv/5
W3D/+F9z//hhd//4Y3n/+GR6//hke//4Ynr/+F95//hbdv/4V3P/+Fl3//lyi//7rrz//vH0//////////////////zJ1f/3YoT/
91h8//dfg//3XIH/91uC//dbgv/3WoL/91qD//dZg//2WYT/9liE//ZYhP/1V4T++VeG//RWhfb/WIkaAAAAAP8A/wEAAAAAAAAA
AP9/fwIAAAAA/3lyKPtyb//7cXD/+nFw/vpwcP/6cHH/+m9x//pvcv/6bnL/+m5y//ptc//6bXP/+m92//lmb//6dn7//uXn////
//////////////y7wf/6cn//+V1t//lkdP/5aXn/+Wl6//loev/4Znr/+GV6//hlev/4ZHr/+GR7//hkfP/4ZH3/+GV+//hjfv/4
XXr/+FV0//hqhv/8t8X//////////////////uLo//hpif/3Vnv/916D//dcgf/3W4L/91uC//dagv/3WoP/91mD//ZZhP/2WIT/
9liE/vdXhf/3V4X/+FKFKAAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP91byf6cm//+nJv//pxcP76cXD/+nBw//pwcf/6b3H/+m9y
//pucv/6bnL/+m91//pob//6d37//ufp/////////////u3v//qOl//5Xmz/+WZ0//lref/5aXj/+Wh4//lneP/5Z3j/+WZ5//hm
ef/4ZXr/+GV6//hkev/4ZHv/+GN7//hjfP/4Ynz/+GN9//hkf//4Xnv/+FR0//qGnf/+7PD////////////+5er/+GiJ//dYfP/3
XoL/91yB//dbgv/3W4L/91qC//dag//3WYP/9lmE//ZYhP73WIX/9leF//hVgicAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/dW8n
+3Nu//tzb//5cm/++nFw//pxcP/6cHD/+nBx//pvcf/6b3L/+m9z//pscP/6cXb//ubn/////////////uDi//p2gP/5YW3/+W14
//lqd//5aXb/+Wl3//lod//5aHj/+Wd4//lneP/5Znn/+GZ5//hlev/4ZXr/+GR6//hke//4Y3v/+GN8//hifP/4Ynz/+GJ+//hk
gP/4VnX/+WyI//3d5P////////////7j6f/3YYP/91p+//ddgv/3XIH/91uC//dbgv/3WoL/91qD//dZg//1WYP+91iE//ZYhP/4
W4InAAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/3VvJ/tzbv/8c27/+nJv/vpyb//6cXD/+nFw//pwcP/6cHH/+nBx//pwc//6Z2v/
/dHS/////////////uHi//ptdf/5Z3D/+W54//lqdf/5anb/+Wp2//lpdv/5aXf/+Wh3//loeP/5Z3j/+Wd4//lmef/4Znn/+GV6
//hlev/4ZHr/+GR7//hje//4Y3z/+GJ8//hifP/4YX3/+GSA//hbef/4YH///d7k/////////////MvW//dVev/3XoH/91yB//dc
gf/3W4L/91uC//dagv/3WoP/9lmD/vZZhP/2WIT/+FuCJwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP91byf7dG7//HNu//tzbv77
cm//+nJv//pxcP/6cXD/+nBw//pyc//6ZWf//Kus/////////v7//u/w//p4fv/6aG//+m52//lrdP/5bHb/+Wx2//lqdf/5anb/
+Wt4//lpd//5aHf/+Wh4//lneP/5Z3j/+WZ5//hmef/4ZXr/+GV6//hkev/4Zn3/+GN7//hie//4Y33/+GR+//hhff/4Y3//+Ft5
//hsiP/+7fH///3+///////6obX/9lJ3//dggv/3XIH/91yB//dbgv/3W4L/91qC//dag/73WYP/9lmD//hbgicAAAAA/39/AgAA
AAAAAAAA/39/AgAAAAD/dW8n+3Rt//x0bv/6c27++3Nu//tyb//6cm//+nFw//pycf/6bW3/+n1+///39////v7///7+//uRlf/6
ZGr/+nB2//psc//6bXX/+WZv//llcP/5a3X/+Wl0//lgbf/5aXb/+Wl3//lod//5aHj/+Wd4//lneP/5Znn/+GZ5//hlev/4ZXr/
+Fty//hhef/4ZHv/+F53//hbdv/4Y33/+GB9//hkf//4VnX/+oee///9/v///v7///b3//hti//3WX3/916B//dcgf/3XIH/91uC
//dbgv/3WoL++FqD//ZZg//4W4InAAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/3VvJ/t1bf/8dG3/+3Ru/vtzbv/7c27/+3Jv//py
b//6dHL/+mZm//3Cwf////////////3Bwv/6Y2f/+nF1//ptc//6bnT/+mZu//uLkf/919r//ufo//7k5v/8sbf/+Wh0//lodv/5
aXf/+Wh3//loeP/5Z3j/+Wd4//lmef/4Znn/+GF2//uptf/+4eX//uXp//3X3f/6ip3/+Ft2//hjfv/4YX3/+GSA//hTc//8usf/
///////////8usj/9lJ2//dggv/3XYD/91yB//dcgf/3W4L/91uC/vhagv/3WoP/+FuCJwAAAAD/f38CAAAAAAAAAAD/f38CAAAA
AP91byf7dWz//HVt//t0bf77dG7/+3Nu//tzbv/7c3D/+m5r//qAf///+Pj///7+///09P/6eHr/+m1v//pvc//6b3P/+mpw//p5
f///9/f///////////////////////yxuP/5YG7/+Wt4//lpd//5aHf/+Wh4//lneP/5aHr/+V1x//uhrf//////////////////
//////39//l6j//4XXj/+GN9//hifv/4Xnv/+GqG//7z9f///v7///f5//hvjf/3Wn3/916B//ddgP/3XIH/91yB//dbgf74W4L/
91qC//hbgicAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/dW8n+3Zs//x1bP/7dW3++3Rt//t0bv/7c27/+3Vx//poZP/8tbP/////
///////8uLj/+mVn//pydP/6b3L/+nF0//pkaf/8oqX////////8/P///v7///z8///9/f/+6Or/+Wh0//lqdv/5aXb/+Wl3//lo
d//5aHj/+Wl5//lfcf/91tv///3+///7/P///v7///r7///////7r7v/91dy//hlfv/4Ynz/+GR///hVc//7sL7////////////7
q7z/9lJ2//dggv/3XYD/912A//dcgf/3XIH++FuC//dbgv/4W4InAAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/3VoJ/t2bP/8dmz/
+3Vs/vt1bf/7dG3/+3Ru//tzbv/7cWz//uTk////////+fn/+oGA//psbP/6cXL/+m9x//pxdP/6ZWj//KWo///+/v///f3/////
///+/v///////ujq//lrdf/5anX/+Wp2//lpdv/5aXf/+Wh3//lpef/5YXL//djc/////////f3////////8/f//////+7K9//dY
cf/4ZX7/+GJ8//hjff/4XHn/+XOM///4+f///////uHn//dcff/3Xn//916A//ddgP/3XYD/91yB/vhcgf/3W4H/+FuCJwAAAAD/
f38CAAAAAAAAAAD/f38CAAAAAP91aCf7d2v//HZs//t2bP77dWz/+3Vt//t1bv/7b2n//ImE///8/P///////tfX//pqaf/6cnH/
+nBw//pwcf/6cnP/+mVo//ylp/////////39/////////v7///////7o6v/5a3X/+Wp1//lqdv/5anb/+Wl2//lpd//5aXj/+WFy
//3Y3P////////39/////////P3///////uyvf/3WHH/+GZ9//hjfP/4Ynz/+GN+//hZd//909r////////8/P/4eJL/91l6//df
gP/3XoD/912A//ddgP74XIH/91yB//hbgicAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/dWgn+3dr//x3a//7dmz++3Zs//t1bP/7
d2//+2tj//2opP////////////yvrf/6aGX/+nRy//pxcP/6cHD/+nJz//pmZ//8paf////////9/f////////7+///////+6Or/
+Wx0//lrdf/5a3X/+Wp2//lqdv/5aXb/+Wp4//licf/92Nz////////9/f////////z9///////7srz/91lw//hmff/4Y3v/+GN8
//hlfv/4VnP/+6W1////////////+5yu//dUdv/3YYH/915///degP/3XYD++F2A//dcgf/4W4InAAAAAP9/fwIAAAAAAAAAAP9/
fwIAAAAA/3VoJ/t4av/8eGv/+3dr/vt2bP/7dmz/+3dv//trYv/9xcL////////////8ko//+mxo//p0cf/6cXD/+nFw//pycv/6
Zmf//KWm/////////f3////////+/v///////ujq//psdP/5a3T/+Wt1//lqdf/5anb/+Wp2//lqd//5YnH//djc/////////f3/
///////8/f//////+7K8//dZcP/4Z3z/+GR7//hje//4ZH3/+Ft2//qFmf///v////////y9yf/3VHT/92KA//dff//3Xn//915/
/vhdgP/3XYD/+FuCJwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP98aCf7eGr//Hhq//t3a/77d2v/+3Zs//t3bf/7bmX//tfU////
////+Pj/+4F8//twa//7c3D/+nJv//pxcP/6c3L/+mZm//yoqP///v7///39/////////v7///7+//7q6//6bXT/+Wx0//lsdP/5
a3X/+Wp1//lqdv/5a3f/+WNw//3a3v///v7///39/////////P3///7+//u0vf/3WnD/+Gd8//hkev/4ZHv/+GR8//hfeP/4con/
/vf5///////90dn/+Fh3//hhf//3X37/919///def/74XoD/912A//hbgicAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/fGgn+3lq
//t4av/6eGr++3dr//t3a//7dmz/+3Rq//7k4v///////u3r//t3cv/7cm3/+3Nv//tyb//6cm//+nNx//pqaf/7kJD/////////
//////////39///////+1df/+mZs//pudf/6bHT/+Wt0//lrdf/5a3X/+Wx4//lgbf/9wcf////////9/f////////7+///////7
mab/+Fxx//hnfP/4ZXr/+GR6//hkfP/4Ynr/+GeA//7s7////////uDm//hfe//4YH7/+GB+//dffv/2X3/++F5///def//4W4In
AAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/3xoJ/x5af/8eWr/+nhq/vt4av/7eGv/+3dr//t3bf/+6+r///39//7u7f/7eHL/+3Nt
//t0bv/7c27/+3Jv//pyb//6c3H/+mtq//26uv///P3///39///+/v/+5+f/+4KG//ppb//6bnT/+m10//lsdP/5a3T/+Wt1//lr
dv/5Z3P/+nR///7d4P///v7///39///9/f/9xMv/+WR2//lmef/4Znn/+GV6//hlev/4ZHr/+GR7//hje//+5en///////7m6v/4
YX3/+GB9//hgfv/4YH7/919+/vdff//3Xn//+FuCJwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP98aCf8emn//Xlp//t5av77eGr/
+3hq//t4bP/7c2f//t7c///////+6+n/+3dv//t0bP/7dG7/+3Nu//tzbv/7cm//+nJv//pzcf/6YmL//cjI////////+fn/+4CD
//pmav/6cHT/+m1z//ptc//6bHT/+Wx0//lsdP/5a3X/+Wx3//ljb//6eYT///n6///////9xcv/+Vpr//loeP/5Z3n/+WZ5//hm
ef/4ZXr/+GV6//hkev/4ZHv//uXq///////+5+v/+GJ9//hhff/4YX3/+GB+//hgfv74X37/919///hbgicAAAAA/39/AgAAAAAA
AAAA/39/AgAAAAD/fGgn/Hpo//16af/8eWn+/Hlq//t4av/7eGv/+3Ro//yelv/9zcj//Kaf//tzav/7dW3/+3Rt//t0bv/7c27/
+3Nu//tyb//6dHL/+mhm//ytrP////////7+//uTlP/6aWz/+nBz//pucv/6bXP/+m1z//psdP/5bHT/+Wx0//ltd//5ZG//+5CY
///+/////////Kiw//lebv/5a3r/+Wd4//lneP/5Znn/+GZ5//hlev/4Y3n/+Gl+//7s7////////uHm//hgev/4Ynz/+GF9//hh
ff/4YH3++WB+//dffv/4YoInAAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/3xoJ/x7aP/9emj/+3pp/vx5af/8eWr/+3hq//t2af/8
kIb//JiP//yXj//7enH/+3Rr//t1bf/7dG3/+3Ru//tzbv/7c27/+3Rw//psaf/7jo3///7////////9xcb/+mRm//pydf/6bnL/
+m5y//ptc//6bXP/+m10//psdP/5b3f/+V9q//3Dx/////////7///qIkv/5YnH/+Wl4//loeP/5Z3j/+Wd4//lmef/4Znr/+GF3
//h0h//+9/j///////3R2P/4W3X/+GN9//hifP/4YX3/+GF9/vlgfv/4YH7/+GJ8JwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP98
aCf8e2j//Xto//t6aP78emn//Hlp//x6av/7dmf//I6D//ygmP/8nZX/+391//t0av/7dm3/+3Vt//t0bf/7dG7/+3Nu//tzbv/7
c3D/+m9s//7i4v///v7///n5//uHiP/6aGr/+nJ1//pucv/6bnL/+m1z//ptc//6cHf/+WRt//qDiv//+fn///7+//7g4//5ZnP/
+Wl2//lpd//5aHf/+Wh4//lneP/5Z3j/+Wh6//hfc//6iJf///7////////8vsj/+Fhx//hlfv/4Ynz/+GJ8//hhff75YX3/+GB9
//hifCcAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/fGgn/Hxn//17aP/7e2j+/Hpo//x6af/8emr//HZn//uGef/8n5X//J6W//uH
ff/7dGn/+3dt//t1bP/7dW3/+3Rt//t0bv/7c27/+3Vw//pqZv/7nZv////////////+5OT/+nR1//pnaP/6cHL/+nB0//pwdP/6
bnT/+mRq//pwd//+4+T////////////7mJ//+WFt//lseP/5aXb/+Wl3//lod//5aHj/+Wd4//lpev/5W3D/+6iz////////////
+5+s//hZcv/4ZX3/+GN8//hifP/4Ynz++WF9//hhff/4YnwnAAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/3xoJ/x8Z//9fGf/+3to
/vx7aP/8emj//Hpp//x4Z//8f3D//J2S//yflv/8koj/+3Vp//t3bP/7dmz/+3Vs//t1bf/7dG3/+3Ru//tzbv/7dHD/+mtn//3N
zf////////////7o6P/7lJX/+m1v//pmaf/6Zmn/+mxw//uSlv/+6On////////////9y87/+WNt//lsdv/5anb/+Wp2//lpdv/5
aXf/+Wh3//loeP/5aXn/+V9y//3U2f////////z8//l8jv/4X3b/+GV8//hje//4Y3z/+GJ8/vlifP/4YX3/+GJ8JwAAAAD/f38C
AAAAAAAAAAD/f38CAAAAAP98aCf8fWb//Xxn//t8Z/78e2j//Hto//x6aP/8emn//Hlo//2Xi//8n5X//JyS//t8cP/7dmr/+3Zs
//t2bP/7dWz/+3Vt//t0bf/7dG7/+3Rv//tybf/7dHD//tva//////////////////7l5f/9y8v//cvM//7k5f//////////////
///+2tz/+m11//lqc//5bHb/+Wp1//lqdv/5anb/+Wl2//lpd//5aXj/+WR0//p4h///+fr///////7i5v/4Y3j/+GV6//hkev/4
ZHv/+GN7//hje/75Ynz/+GJ8//hifCcAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/fGgn/H1m//19Zv/7fGf+/Hxn//x7aP/8e2j/
/Htp//x3Zv/9i3z//aCV//yflf/7in//+3Vo//t4bP/7dmz/+3Zs//t1bP/7dW3/+3Rt//t0bv/7dG//+3Bs//tyb//9wcD///7+
///////////////////////////////////+/v/9wML/+m1z//pqcf/6bXX/+Wt0//lrdf/5anX/+Wp2//lqdv/5aXb/+Wt5//ld
bf/8tLz////////////8rrj/+Fpv//hofP/4ZXr/+GR6//hke//4Y3v++WN8//hifP/4YnwnAAAAAP9/fwIAAAAAAAAAAP9/fwIA
AAAA/3xiJ/x+Zv/9fWb/+31m/vx8Z//8fGf//Hto//x7aP/8eWf//H5t//2dkf/9n5T//JuQ//t6bf/7d2r/+3dr//t2bP/7dmz/
+3Vs//t1bf/7dG3/+3Ru//t0b//7cm3/+mpm//uOjP/9wsH//uTk///y8v//8vL//uTk//3Bwv/7i47/+mVq//ptcv/6bnT/+mx0
//lsdP/5a3T/+Wt1//lqdf/5anb/+Wp3//lndP/5cn////T1///+/v//+Pn/+neG//lidv/4Z3r/+GV6//hlev/4ZHr/+GR7/vlj
e//4Y3v/+GJ8JwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP98aCf8fmX//X5m//t9Zv78fWb//Hxn//x8Z//8e2j//Htp//x4Zf/8
j4D//aGU//2glf/8jYH/+3Vn//t4bP/7d2v/+3Zs//t2bP/7dWz/+3Vt//t0bf/7dG7/+3Rv//t1cP/6bGn/+mhl//pxb//6enn/
+np5//pvcP/6Zmf/+mls//pwdP/6b3P/+m1z//ptc//6bHT/+Wx0//lrdP/5a3X/+Wp1//ltef/5XWv//L7E/////////////L7F
//lcbv/5aXr/+WZ5//hmef/4ZXr/+GV6//hkev75ZHv/+GN7//hifCcAAAAA/39/AgAAAAAAAAAA/39/AgAAAAD/gmgn/H9l//x+
Zf/8fmb+/H1m//x9Zv/8fGf//Hxn//x7aP/8emf//H5s//2dkP/9n5L//Z+U//uBdP/7dmj/+3hs//t3a//7dmz/+3Zs//t1bP/7
dW3/+3Rt//t0bv/7c27/+3Rw//t0cf/6cm//+m9t//pvbv/6cHD/+nJz//pxcv/6b3L/+m5y//pucv/6bXP/+m1z//psdP/5bHT/
+Wt0//lueP/5YWz/+o6X///+/v///v7///b3//p2g//5ZHT/+Wh5//lneP/5Znn/+GZ5//hlev/4ZHr++WR6//hke//4YnwnAAAA
AP9/fwIAAAAAAAAAAP9/fwIAAAAA/4JiJ/1/ZP/9f2X/+35l/vx+Zv/8fWb//H1m//x8Z//8fGf//Hxo//x4Zf/8inn//aGV//2f
k//9mo//+3tt//t3af/7eGv/+3dr//t2bP/7dmz/+3Vs//t1bf/7dG3/+3Ru//tzbv/7c27/+3Nv//pzcP/6cnD/+nFw//pwcP/6
cHH/+m9x//pvcv/6bnL/+m5y//ptc//6bXP/+mxz//pudv/5Z3D/+nZ///7v8P///v7///////uor//5Xm3/+Wt5//lnd//5Z3j/
+Wd4//lmef/4Znn/92V5/vllev/4ZHr/+GJ8JwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP+CYif9gGT//n9k//x/Zf78fmX//H5m
//x9Zv/8fWb//Hxn//x8Z//8fGj//Hlm//2ThP/9oZT//Z+T//2Xi//7eGr/+3dp//t4bP/7d2v/+3Zs//t2bP/7dWz/+3Vt//t0
bf/7dG7/+3Nu//tzbv/7cm//+nJv//pxcP/6cXD/+nBw//pwcf/6b3H/+m9y//pucv/6bnL/+m1z//pwdv/6aG//+m11//7h4v//
//////////3P0//5Ym//+Wp3//lpd//5aHf/+Wh4//lneP/5Z3j/+WZ5//hlef74ZXr/+GR6//hifCcAAAAA/39/AgAAAAAAAAAA
/39/AgAAAAD/gmIn/YBk//6AZP/9f2T+/H9l//x+Zf/8fmb//H1m//x9Zv/8fGf//Hxn//x7Z//8fGn//ZmL//2glP/9oJP//ZeL
//t7bf/7dWj/+3hs//t3a//7dmz/+3Zs//t1bP/7dW3/+3Rt//t0bv/7c27/+3Nu//tyb//6cm//+nFw//pxcP/6cHD/+nBx//pv
cf/6b3L/+m9z//pxdf/6ZGr/+nh+//7g4f////////////7m6P/5bnj/+Wh0//lqd//5aXb/+Wl3//lod//5aHj/+Wd4//lneP/5
Znn++WZ5//hlef/4aHwnAAAAAP9/fwIAAAAAAAAAAP9/fwIAAAAA/4JiJ/2BY//+gGT//IBk/v1/ZP/8f2X//H5l//x+Zv/8fWb/
/H1m//x8Z//8fGf//Hpm//x9a//9moz//aGU//2fk//9mo//+4F0//t1Z//7d2r/+3hs//t2bP/7dmz/+3Vs//t1bf/7dG3/+3Ru
//tzbv/7c27/+3Jv//pyb//6cXD/+nFw//pwcP/6cXL/+nJz//ptb//6Y2f/+5GU//7u7/////////////7n6f/5dn7/+WZx//ls
d//5anX/+Wp2//lpdv/5aXf/+Wh3//loeP/5Z3j/+GZ4/vpmef/4ZXn/+GJ8JwAAAAD/f38CAAAAAAAAAAD/f38CAAAAAP+FXyj+
gWP//oFj//yAZP79gGT//X9k//x/Zf/8fmX//H5m//x9Zv/8fWb//Hxn//x8aP/8emb//H1r//2Zi//9oZX//Z+S//2flP/8jYH/
+3pt//t1aP/7dmr/+3ds//t3bf/7dm3/+3Vt//t0bf/7dG7/+3Ru//tzb//7c3D/+nNw//pzcv/6c3L/+m1s//pmZ//6eHr//b6/
//////////////////7l5v/6d37/+WZv//ludv/5a3X/+Wt1//lqdv/5anb/+Wl2//lpd//5aHf/+Wh4//lneP76Z3j/+WZ5//hs
fygAAAAA/39/AgAAAAAAAAAA//8AAQAAAAD/iWIa/IFi9v+CZP/8gGP+/YBk//2AZP/9f2T//H9l//x+Zf/8fmb//H1m//x9Zv/8
fGf//Hxo//x6Zv/8fGn//ZOE//2hlf/9n5L//aCV//ybkP/7in//+3tw//t1af/7dGn/+3Rq//t0a//7dW7/+3Ns//tzbf/7cm3/
+3Br//psaP/6aGX/+mpp//uAgP/8trb///Ly//////////////////3P0P/6cnf/+mhv//pvdv/5bHT/+Wx0//lrdf/5anX/+Wp2
//lqdv/5aXb/+Wl3//lod//4Z3f+/Gh5//hmePb/a38aAAAAAP8A/wEAAAAAAAAAAAAAAAAAAAAA/5lmBfyBYeD/hmX//IFi/f2B
Y//9gGT//YBk//1/ZP/8f2X//H5l//x+Zv/8fWb//H1m//x8Z//8fGf//Htn//x5Zv/8iXn//Z2Q//2hlP/9n5T//J+V//yckv/8
kon/+4d9//t/df/7enH/+3Nq//t4cP/7eHH/+3hx//uAfP/8ko7//K6s//7V1f//+Pj///////////////////X1//yqrP/6aGv/
+mxw//pvdf/6bXP/+m10//lsdP/5a3T/+Wt1//lqdf/5anb/+Wp2//lpdv/5aXf/+Gd2/f5re//4Znjg/2ZmBQAAAAAAAAAAAAAA
AAAAAAAAAAAA/1VVAwAAAAD9g2Kt/4po/vyCYvv9gWP//YFj//2AZP/9gGT//X9k//x/Zf/8fmX//H5m//x9Zv/8fWb//Hxn//x8
Z//8e2j//Hhl//x+bP/8j4D//Z2Q//2glf/8n5X//J+W//yelv/8nZX//JeP//ymn//+6Of//u3s///t7P//9/b/////////////
////////////////9vb//b+///p9fv/6Zmf/+nBz//pvc//6bnL/+m1z//ptc//6bHT/+Wx0//lrdP/5a3X/+Wp1//lqdv/5anb/
+Wl2//hod/v/b37++Wh3rQAAAAD/VVUDAAAAAAAAAAAAAAAAAAAAAP9/PwQAAAAA/INfW/+MaP/8gWH8/YJi//2BY//9gWP//YBk
//2AZP/9f2T//H9l//x+Zf/8fmb//H1m//x9Zv/8fGf//Hxn//x8aP/8emf//Hhl//x+bf/9i33//ZeL//ydkv/8n5X//KGZ//yX
jv/90s3///////////////////////////////////v7//7i4f/8srH/+4B///pnZv/6bW3/+nJz//pvcf/6b3L/+m5y//pucv/6
bXP/+m1z//psdP/5bHT/+Wt0//lrdf/5anX/+Wp2//lqdv/4aHX8/3B///lndVsAAAAA/39/BAAAAAAAAAAAAAAAAAAAAAD//wAB
/wAAAf+JYg39gmHk/4dk/fyCYf39gmL//YFj//2BY//9gGT//YBk//1/ZP/8f2X//H5l//x+Zv/8fWb//H1m//x8Z//8fGf//Hto
//x8af/8eWf//Hdm//x5aP/8f3D/+4d5//yOg//8kIb//J6W//7d2v/+6ef//uPh//7V0//9xMD//aej//yIhP/7cWz/+mhl//pu
a//6dHL/+nJx//pwcP/6cHH/+m9x//pvcv/6bnL/+m5y//ptc//6bXP/+mx0//lsdP/5a3T/+Wt1//lqdf/4anX9/Wx5/fppduT/
YnUN/wAAAf8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAP9/PwQAAAAA/4Nha/+Oaf/8gmH6/YJi//2CYv/9gWP//YFj//2AZP/9gGT/
/X9k//x/Zf/8fmX//H5m//x9Zv/8fWb//Hxn//x8Z//8e2j//Hto//x7af/8emn//Hhn//x3Z//7dWf/+3dp//t0aP/7dGj/+3Zs
//t0av/7bmX/+2tj//trY//7b2n/+3Ru//t1cf/7c3D/+nJv//pxcP/6cXD/+nBw//pwcf/6b3H/+m9y//pucv/6bnL/+m1z//pt
c//6bHT/+Wx0//lrdP/5a3X/+Gp0+v9zf//3aHdrAAAAAP9/fwQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAAB/1VVA/9mZgX8
g2DI/4tn//yCYfv9gmL//YJi//2BY//9gWP//YBk//2AZP/9f2T//H9l//x+Zf/8fmb//H1m//x9Zv/8fGf//Hxn//x7aP/8e2j/
/Hpo//x6af/8emr//Hpq//t4av/7eWv/+3hs//t3a//7dmz/+3hu//t3b//7d2//+3Vu//t0bv/7c27/+3Nu//tyb//6cm//+nFw
//pxcP/6cHD/+nBx//pvcf/6b3L/+m5y//pucv/6bXP/+m1z//psdP/6bHT/92pz+/9yfP/4anTF/1VVA/9VVQMAAAABAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAP9/fwIAAAAA/4dfIP2HY+b/iGX//IJh+/2CYv/9gmL//YFj//2BY//9gGT//YBk//1/ZP/8
f2X//H5l//x+Zv/8fWb//H1m//x8Z//8fGf//Hto//x7aP/8emj//Hpp//x5af/8eWr/+3hq//t4av/7d2v/+3dr//t2bP/7dmz/
+3Vs//t1bf/7dG3/+3Ru//tzbv/7c27/+3Jv//pyb//6cXD/+nFw//pwcP/6cHH/+m9x//pvcv/6bnL/+m5y//ptc//6bXP/+Wty
+/9wef/7bnfm92xzIf8AAAH/f38CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/39/AgAAAAD/f2Eq/Ydj5v+L
Z//8gmH6/IJh/f2CYv/9gWP//YFj//2AZP/9gGT//X9k//x/Zf/8fmX//H5m//x9Zv/8fWb//Hxn//x8Z//8e2j//Hto//x6aP/8
emn//Hlp//x5av/7eGr/+3hq//t3a//7d2v/+3Zs//t2bP/7dWz/+3Vt//t0bf/7dG7/+3Nu//tzbv/7cm//+nJv//pxcP/6cXD/
+nBw//pwcf/6b3H/+m9y//pucv/5bXH9+W1z+v90ev/8b3fk+G1zKgAAAAD/f38CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAD/qlUDAAAAAPd7XiP9hmPD/41o//+GZP/8gWH8/IFi/PyBYv38gGP+/IBk/vyAZP78f2T+/H9l/vt+
Zf78fmb++31m/vt9Zv77fGf++3xn/vt7aP77e2j++3po/vt6af78eWn++3lq/vt4av76eGr++3dr/vt3a/77dmz++3Zs/vt1bP77
dW3++3Rt/vt0bv76c27++3Nu/vpyb/75cm/++nFw/vpxcP75cHD++W9w/flvcPz5bnH8/3F1//92e//8cHXB9mpzHwAAAAD/VVUD
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP9VVQMAAAAA/1VVA/+GY27/h2Pe/4xo
//+KaP//hWX//4Jk//6BY//+gGT//oBk//5/ZP/9f2X//H5l//1+Zv/9fWb//X1m//18Z//9fGf//Xto//17aP/9emj//Xpp//15
af/8eWr//Hhq//x4av/8d2v//Hdr//x2bP/8dmz//HVs//x1bf/8dG3//HRu//xzbv/8c27/+3Jv//tyb//7cXD//XJx//90dP//
d3j//3d4//xxdd78cXNuAAAAAQAAAACqVVUDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAA/39/AgAAAAAAAAAA7H9bDv+JZFv9hGOr/YRj3f2DY/P8gWP+/IBj/v2AZP/9gGT//X9k//x/Zf/8fmX//H5m
//x9Zv/8fWb//Hxn//x8Z//8e2j//Hto//x6aP/8emn//Hlp//t5av/7eGr/+3hq//t3a//7d2v/+3Zs//t2bP/7dWz/+3Vt//t0
bf/7dG7/+3Nu//tzbv/6cm/++nJv/vtycfP6cXDZ/XNzpfxydVnpamoMAAAAAAAAAAD/f38CAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/6pVAwAAAAAAAAAAAAAAAP9/fwb/jmYZ
/4JoJ/+CYif/gmIn/4JiJ/+CYif/gmgn/3xoJ/98Yif/fGgn/3xoJ/98aCf/fGgn/3xoJ/98aCf/fGgn/3xoJ/98aCf/fGgn/3xo
J/91aCf/dWgn/3VoJ/91aCf/dW8n/3VvJ/91byf/dW8n/3VvJ/91byf/dW8n+HVvJ/91dSf/enoZ/6qqAwAAAAAAAAAAAAAAAP9V
qgMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAD//wAB/38/BP9VVQMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAD/VVUD/6qqA/8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAf///wH/f38C/39/Av9/fwL/
f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C
/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av9/fwL/f38C/39/Av///wH/AAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACJUE5HDQoaCgAAAA1JSERSAAABAAAAAQAIBgAA
AFxyqGYAAE8YSURBVHja7b13nGVVlff9W3ufGyt1rM4BpOmmAzk2oQFFHPUxIIUBFXFemFcRlXEwvOPzKep1nnnG4VF0VEbREccx
MF0GdNQBEQREQZrQTdsNTeqmc6gOlW48e6/nj33OvedWuqeqbzi36uzPpz7VXTedc+75rrX2ikC4whWucIUrXOEKV7jCFa5whStc
4QpXuMIVrnCFK1zhCle4whWucIUrXOEKV7jCFa5whStc4QpXuMIVrnCFK1zhCle4whWucIUrXOEKV7jCFa6ALgovAQAwgcOrMFXu
cmaACACIw0szhSDv7ARtXQVauQW0dRV45RaDfVcX6ZCSqbc6O1k4/xQAsHUreOVKcFcXeKoIB5rMwHesh1i5BQRAjwX5LV/iRCaH
eCoDzmd7J3RN2kKear96nQvf6/8l0WgbJxKgbBaZO+6g9GjP6+hguXIlaOtWcHc39GQVCDQZoQeA7mtIeR+5sZOTKoElEjhF22qN
1rTEElhq28wELCNBzVoziDyXhMtcIC7zRy5zsdnHF1Pmtit7W7JHxfk4Bxr6IJc5Pu3jBvNxjDTai7n09TTS476uHxfsfxICWvMA
iF8SRCRYblIq3xNJyA1CW7uOHcNrd91FKe/7re9g2Q1gsgmDSSEAOjpYoqMU+g9/kVtEDucorS8hwloAK4gwPxITUgiAldkLAoC2
AT30JhwH/DQhuMZz8x4f/HU7vuOB38/xjfL+NOLjpU8kIljS/Fk40lFrIJ/PKzDtZeanLEs8DciHlMJGr7XQ2clWOasyFAA10vbr
O6CJDArXdva0JmMzL2WNdzD0FdISC6U0X6yyAa0YxFoxwOSev/kPEQ9RLj7hKl5EHlVrlTxvjMfdJ1GZx93Xl/3yJioAiMc8RvJx
DmPuop3HXWfcsOd535+c55UcX+njBeXu/Lfk+Ia+efE1TM4rmQtnIoiEkNKCZQGCgFwOANs7wXhIkPXzTP7ww1/72qw+8zqma66B
6O4utTZDAVAD8L3a/oYv5NZqGfkQWP+VZYmFRICdB5RSGoAmBoHMvQYmmrBGGlXz8yTS/Fx/ze/Hwpqg5i9/fMyOQGAyQkJKK0qW
ZQRRPq92k+B7KK//4//8S+y5RhcE1GimvnuR33Tzi7GF8098N5jeT0JcISVg5wBlK00EzSBBnq1v9W7KEP7JA//Ix8fM2ng7WFhW
TEQsIJezFYEeEiRv/+cv0wNuVGHrVlAjCYLGEADM1HkbqKuL9I03PhWxTzj9A4LlLVYUq1kBuaxiYmgGBNFwDR/CH8JfqeNz7ANF
RFYsGoHWAGv9Jy3EP3zpS/TfrqJav764NQ0FwHGsdZ1sPdJFNgD89f/iKwD9hUhcnKdygMorR9KSrP1NGcI/1eAfcnwMsGYGxaJR
wQxorR9QSn/xy/8SeXCoxRoKgOPQ+h/u5PkU01+SlngPa8DOKWX29CTKhtJC+EP4q358rFiDYrGo0IqhWd2dzuc+/41vNO01QiC4
ocNACoCO9SxdJ9+H/xffLAQ+Ly20ZzNKG28wCV9x9BD+EP4aHh+DFRiUSESFnVd7AXzqn++w7nH9A0EMG1JQ4f/AZ3tnRlub74zE
xDW5DMBKKSKPqR/CH8IfIPiHWK+2JSOWZRGUre8ZyA987BvfaDvc2clWl7OdDQUARszNtrq6yL6uK3dhJCrvtiJiWSatbGLIEude
CH8If0DhJ6+zENCJeFTatnopl8++/46vNz15440cuesuyocCYJTY/oe/YN8govJOaFh2XtlEZNF40mdD+EP4g3B87qVmbUcjMQvQ
/Tnb/uSXvxb7bpD8AiIQzr5OkIFf3SGj8i6d11LllQrhD+FvZPhN1qSwcnZOKY2WaCT6b3/38Vxndzepzk44eUZT2QJgpo5uo/mv
/wd1V6JJ3JAeUIrZxPND+EP4Gxn+0ltdMxHp5mRUplL5b9/+teiNHR0s13dDUx0tAQoK/PGkuCE9oPJEiACEEP4Q/skCf/H4GADy
iUQ0kskEQwiIujXnuM2Y/R74bSIK4Q/hn6Twu/+iSCqVs+PxyA233py7q7ub1G2dINRpOyDq1JlHdnWRHgK/NfqXHsIfwt/A8A+r
piQrlcra8Xjkhk/dnLurq4t0ZydkPYSAqH2oD7Kri+wP/f/5O5w9fz6EP4R/UsPPw19ARFY6nc03xSM3fOoj6Tu6usg2QmAS+wDc
JJ/rbrNviCXkXfm8ssGQQOjwC+GfOvB7K4sAUtFI1ErnMjfecWfi2+s7WF5Tw/oBqjn8nbnzI3H5J63BrJgQevtD+Kci/IW+K8yC
JAtBlM1l197xzaYnapk2TLXy+DOAa/8J0xJaP0VCnGDnbSYSIoQ/hH+qwu8JEepIJEJK6+15K3VOa2vbsdu6wLWIDNTEB9B5GyQR
cczW347ExIl2ztYh/CH8IfyFZCGRz9sqFo2cKLKJb3Z1kb6tRv4Aqpnp/wX7pkRSfj0zGKb3hvCH8I9sKMOOx6JWOpV+95e+lVxf
C39AdQVAJwt0gd/fOTA7Gk2+AEIb20xhYU8Ifwj/CIegWUtpAdA9SudOa5rddBBdQBeq5w+o6hagY5XpcWvJxNcjUTFd28wh/CH8
IfyjnAORUMrW8Wikndj6p64u0qvWV1dJU7VN/+u7cusiycjD+YxWBIT1/CH8Ifzlj1FZliRl68u+eGf00Wq2FhPV8vqv3AJ+080v
xiDkl1iBwTrU/HWCnzz9/N0f6f4I8yM8v4UwPfHJ85oQ/urCT0PuVSGk0Mxf6Ohg2XBRgI5uiK4u0nPbT3xPPCnOsnNKE4mwjVcV
4Scy0Hon4JpGlYDS5retnN95YHAQ6Bso/vQ7vwcGgVTK/GSzgFaAUkVBUBAQKAqGEP7jh3/IJ8hsNqsS8eglS2blru3uJrW+SoKA
qhXz/9BtiJGlN0YscbJtKw4beFYI/pKuM8Uf7/UhAqR0h2Eazc4MxKIErRmxCGHpYsKsmUXh4U7pOXIUOHSIYVlAJgscPGRGJvX2
A6wB2zaCRgjAsgBLFkdrFY4lhP+47wPWrCORCNm2ejEfj5zx5S8jU42R5haqEfPvIvv6L/A7YwmxPJtyevmF8E8YfnIuEGsDmHJ8
wkIAEQuIRgzc0QgQixlAY1HzBpYsau9sFli5XODcMwXaWv19n6mU+cx9Bxh2HnhtN6OnBzjYwzh0iNHXZ55DZARCxBouEEL4x38f
EJHI5/MqHo8t56x9GVHkN04nIRVoC8Cdub5TqAejCbkun1E67Ns/fvgFecx4Nma/FEajJ+OEWAxIxg3oUjp7OSpaA97fREabn7qS
8IZ1ojAI0/uxNHS2HsbY+zsrnTEWwqvbGXv2Ajt2MA71MNJp80bRCBCJOO/NxoII4R/PfcAqFo2JbCb7+8Tc2BUAUOkUYaqG5/9D
/8jnRASetPNaE4/uZwjhH9o+qjg0U2vz/2iUkYgBLU2ERMJAJUXpgE3XMigMFx3y9koBba3AtVfLwtaAyO+OrvQ3hjgUvUtr4MBB
xo7XGH/Zwti1m3HwkDk+VxgAXBA+Ifx+OgxDRyIRIWz73C/8a3RDpSMCFd0CdADoBkB5+0bZZMHOsYbbwz+EfwxzzzHtbQf6CNDU
BLQ2G20fscwbaAd0Ww2ZgjsG0EIY7b/8JAHLMu8hxuH6HcsaGCochADmzSXMm0u44DwgkwFeepnx3GbGC9s0DvWYbUw8bqyWgr8g
hH/U+5TB2pIk0jl9I4ANBcgCZwGwGbL94S9yC7L6JSHFHG0rRjirb+SmEChqemazf25tBtpaCMkEEIkYWLRHuw/zurM/gHN54Or/
IbBwPhW2BKha3VepQHCXEQYaGzcxntus0dtrBF00Yo5H6xD+kY6PmdmSEbKVfYBbostuv536GUyVKhSyKhn66wYUMrgkEhdzclml
iYZr/6kOf0HbO0ZcIg60tRKmtQKxiHmZ1gzb9sSHafzHN5IlUIvl3Rp4hUE8DqxZLbBmNXDsmMDTzzKe2qCxc6fZEsTj5hhLBMEU
h9/8n8i28zoWi81RA9lLAPz6mg4IVMgZKCpp/pvzsTsc7HUI/3BT2rYNFC3NwNJFhNctJcyZZbzntgKU5mI4b4LHNxRIrYFDh0fe
y1dbGLh5A661ozUwbRrh9ZcJ3Pp3Fm7+mIXVq41lMjjoEVYh/N7HtSAgrw1mHR1B2wI45n/HZ460tTS1viCknDvU/J+q8Hs1vpTA
tBbCjOlG85t4Lzxm+fGn9462BVgwl9DxdjFuH0A1twne49i7l/HwwxobntJIp4BkYgSLYGrCD4bZBijb3g8eXPHFu2b0VmobICpl
/gNAU3z6WVZUzlVK6RB+FDzwADBzGuF1SwgL5wOJWFEbeuP8lYbfhS0aAXbtZWz6Cw/Txu6P8mQMao/voRoWg2sZuJEDZmD+fML7
3ifx6VstXHKxAHMxv6DEZzHF4PduA6LR6FyIlrMA4JqOyrBbkTdZucU5B6nXOWEmPZXhd81urYHmJuCERQb8WNRsATQPz/2uBPxD
gfXm/idiwB8e19i8lUtTej11AHLI34bu56shGNzPcd9/3jzC+66V+OQtFlatImSzQC7nPA9TD37P0pYASOt1ALByZWWs90o5AbW5
OHy+NhPPqBCPnkLwu8k7tm1M/LnthJZm87hte4CsQFWfNzLg/fEKAqWMVs9lHaGkgHt+ovD7dsLqlYSF8wlEwJ69jFTKvHbhApNv
oDUwZzaZxKPkyHF/ryAYs2hoHM5D9z2XLCHc9DELz29l3Huvwms7GPG4iZawnnLwQxBIaYCJz/cyV38fgLP/f+uNe5LtC+c+L6VY
rJTS5XL/JyP87j5/1gzCrBlGoypVuao+11dQKPxxLA2lzD4/m3F+Zxm2MpqzIHw8753PG8FgyaKgcKGyrKIga2kGhARmzyQ0NQEL
5xNmzzZaun2WERQjCYTjFQZDBZxSwO8e0HjwQYWBPpMjwUNqICYr/J5pw9qSUaFUfmeMe07pumtBqhJ+AKtCQoTb22cuEhJztdJM
TOW3FpMEfjeebyugtQWY105IxM3/Xa1/PPB7gXKTZ3J5IJ0GUmkgk2Hkcs7WosSnULQ2pCjVtJblgYyH5xd404fBwCu9JlT39LNc
qDNobTUWwsKFhNedCCxZTJg2jUrO181mnIgwcF+jtTnvK98kcOZZhJ+sV3huEyORMH/XavLD70wVEkrZTELMTWVnLgKw7bZiBnf9
BEBHN6gbAEet06yIiOZtpcbK/Z9U8DtmtRRGK86cbuDJ22PE733Az0Oq+rQGsjlTsjs4yEhnTUkvuNT8t6whGnSE6zyS5nQ/j4c8
T5DJ45SyVEiwBvr6gCOHGX/ZoiEE0NYGLFpIOGWFwKpVhLlzaFhR0ESiD15n4ezZhI/cZOEPj2j86r8UBgfM9sRrZU1O+N3/ax21
YlHk9WkAtm3tAB1vVqBVMQcgsFwIc2vTFNH8yjZOvgXzCPFY8UYkTMzsBxcr+JiNBu4fAPoHGOlMsS5fEGA59QDMw83mSibR8ChC
wpImd8Fd6TTwl62M5zYrNP0aWLyIcOoaRxjMpRKNPhGrwI1eAMDF6wRWrCT86D8Unt/KaG4e5XudJPB7vl8WAmCLl1fKEXjcAmDr
VnOYkukEVkUH4GSFn2C8+Mxmbzy33fytYO5PoJkHc9EDrxRw9BhwrJcxmPZA79Tfgz1vw/Vr48XuYBtnSQkkLef6KOCllxgvvKCQ
+BWw7CTCOecKnHmGKFgpExEEXiEyezbh5k9a+OW9Cr+7XyMSNQKpkDcwyeB3zp+ce+8EL3v1tQBWuvciLxszNDRJ4FcKiEhg/lzC
tDbHgYaJwe+axZY0Drujx4DePqPtvdAXrqsfv2+devi5Ww72pP664dAtWxmb/6Lw24UaZ50hcNHFAi0tExcErjUgBPCOqySWnkBY
/yOF/n5nS2BPPviLjUIAYizzsheMakBGZrLDb9tAUxJYPN/U45c4+cYBv3vzSmmKZA4fBfr7uRDv9kLPPI5wTYAaeHp9DW60YP9+
xr2/UPjjHxVWrxZYd6nAvHlUEASC/MelvNbA6WcILFxE+P53FV58ntE2bYzoSyPDX+wdmEEgUoGZCQS87dae5tnN07dIKRcppUpL
gCfJnl8pYHobYcFcA65rmo8HftexJhyNf7DHaHylim22mCdv917haHrbNoIvmQTOPkfgLW+RaGsrAj1eZ6Ebfk2ngfU/Uvjz4xrN
zSN0JGpg+N0ZYpaMCtvO71Kqb9Xt3501YITCxEOBFbAAiGP2sQhAbY4ZSJ5i5kkD/6wZhAXzjAmm9MQ0v2WZm//gQeDoMUY+b/b+
rtNvMsNPHqtASqC52cD+6CMaWzZrXHSxxGWXC8Tjw8ufyy03UpJIANf9tURTE/D732kkm5ycBl3+pIMOv3N85Phd2myKRJzxolT3
LUAkBiaCPRm9/VoDC+eZxJ5hXn4f8LvmPhFwtNe00MpkzU07FviTuW+/95ybm00V4L0/V3h6g8Zb3ipwxlli3NaAaz0xA1e/R2LB
QsKPv68QixczDBsc/mL7NoIdi4IDVQ7MXMrxZIV/vK27Lcsk7uzYxdi1h5HLG2818dj59FNlaId2zPe2VuDgQca/fUfhm3faOHSI
S6AeT5GR1sAFFwlc+yGJbBpDmqA0JvxD3pMC2xW4rGOhweCfOX14Rl85+Nmz3+05Ahw4ZPb5bkYe63BiD3j4NisaNdfsuU2M7a/Y
eOvbJC5eNzFrQCngvLXmBT+827UEuESYNCT8CPJgEC5z0FMEfkuYVOAduxh79pk0WkuG47rKHZ9bEdiUBPI54Ec/UPjmN2z09Y3R
G2AMv4ArBK69XiKb4RJLoLHh5wDOBXCbW05h+MEG9L5+YM8+Y+67yTujDcwI4R/hO2ATKWlpMdbA3j15XPtBC8tX0LjyBrxCALDw
w7ttYwlgEsDfGzALYCqb/ew4QIQA9h80mt9Wnsy9UPOP+/jcKsXmZqC/F7jzqzbu/40uOFT9WgOlloCFbHp4nUZDwe8qkrYGGA/e
MPDD3CQL5k4MfilMaHDnHrPfd2/SEP7jPz6tACti/AP3/kTh37+jkE6Pb0tQIgQ+ZCE1OIoAaAT4KzzMQ0x1+N2iHreGvyTBxyf8
uRzw2i7GsV4u5LqHI7ord3xu38TWNuDxP2n867/Y6OnhcQsBrYDzLhK47I0Cg/3F+YmNtOenhhgP3mDpvdPbTJLPeEJ9zAxLmpr8
V3YwUuliCm8If4V7+HknHLUB219lfPmfbOzexQWPv69tqjBC4Kr3WDjnQoG+Y44QaAT4uRqTfKslABoow68pCSyYO0Jobqzjc+Af
TBnNr3SxWUcIf3UbeCplUohTg8CdX7GxaycXMgF9tR1zcgs63mdh2QpCerBMeDFA8DeOAGgA+JlNVd/i+VQcU+UTfiGMp9+F322h
FcJfm+69SpmuROlB4Jv/YuPFF/xvB9yswEQSuO5GC00tprmKoOBrfm6EPIDh5lQwe/iBgfnzTFVfiQlZbs8vgf5BYMdOLtQEcLjn
r2nffnISg6IxIJMGvv6lPF7epn1vB4SzFZg+k/De6yzTXYmmjtlfHQHQQJ18tFPcM63Vf1Ufe8z+3XsYJIpaI4S/Pn37tTZ+l0gU
uPsuG7vHsR0QzvNWny7whjdLDPZ5nIKNAH9v4LcAAYXf6dU/t32cml+U7vlFqPkDMbFHaxN5MT6BPHbvHN92QGvgze+UWL6akE4N
3woEDn4fCWX1KQaC11ERTLPfbb21YB6NAsbIe34pTFPOEP5gzupztwPpQeBfv5LH0cP+hIDbNVkI4H3XW0gkiiPaAwt/hWOBFREA
bQ0ysUdrYE6708CT/aX3Epm8/t17TXaf0/g0hD9gs/q0Mm3IBvuBf/+2jXRqpDLgUUKDGpgxi/C2Dol0uqSdzaTb89ctESgI8Lc2
AzOnO/t+n7n9RMDe/cb8D0N9wR3U6fZrTCSBl55n/ORHti8BUHAKauD8SyROPVMgNVA6SyEQ8DOqkgwkJvOe39tnX0pg3lwzhnqk
fdRIVX1SmrZdboZfCH/wp/QqBbROB554TOOB36iCx99vj8GrrpVoaRldSUwm+GuSCBSUQZ2zZxjTf6R94UiaXwqgb8Dk9oeav7FG
dCsbaG4BfvNzhZe26YLHv6xDUAEzZxFe/xZpthBicsNfHQEQsBHdSgHJODBzhkeq+zD787YZmklhqK+h4B9q2v/w32wM9BeTtcr5
A5iBS14vsfgEQjY9PEuwnvBT4PMAAga/u9rbnTFVPtt4ETn1/LbT2SeEv7HgZ5PaHYkBR3uAe75nD5uiNFaWoLSAt79bOsNPgqP5
ufL9QKrnBAwC/FqbCbetzcP3gTRKnbWUpk9/X78zfiuEv+HgL/h+FJBsBjY9rfHEH5Sv0KAQRngsO0VgxWphcgPGcx9U2+znBvAB
BEXzCwG0zyT/ml+YeXwHDrIvL3AIf3Dh95YSJxLAL7sVDh9iX5EB9+G3vEsiFnf6EU5C+GveEKRW8Lsz5ae1EprGnB5b2refCNh3
gMfs+9/o8LvttITw/FCxielkgr+Q/GWZ/IB771G+BIBrKSxYTDhnrUBmDIdgIzn8qt4SjEa9MWur+d0Q3ozpziw1Kj+xR0rgWJ+Z
xjtZGni6YLugszbCMJsFUinnZxBIp8zflHL68XmEA6Fx4fcmCSWbgOee1dj8rPadKswMrLtSIpEAtD36+9cE/ip1CK5IU9BeAE0B
MfsBcyPPnEZIxk0WH/nQ/HnbDO0otPJqUPi9DTPtnJlJwLo4jUdKM1k3HvOENgnIZoBDTvvygQEUxpVFIuaHMEKP/gaA38MfLAn8
+qcKy1YIxOJD5wWMbAXMnkM46wKBxx7UaGoxfoXJAn/FBEAbUDoWqI7wA4AkR/uzv0GdlgUcOmi0oGU1Zt9+crR9zgZyWXMNZs8i
LFlKWLSQsGgRYe5cIBolJJMjH1IqBeRyjP37gV27GLt3Mna8xug5aBKjYjHTn4/1yNcoqPC7voBYHNizk/HYQwpveIssdBguty65
UuKpP+rhjuQGh786g0F45DOpFfxaAS1NQMLrvBljRLcQ7mhuLpjJjQS/q/GzWXMe7bOBVecIrFlDWLbMzNobzbwdGgJLJoFkkjBt
GrBihfnETAZ4+SWNzc8xtm7ROHQIiEaMMPBaBEGGvxAV0CZV+LGHFM67WKK5pbwVwGysgJNOEdi6SSORdEaa1wn+SucDWNXMA6g1
/O7jM2fSmF1Vh37JB3uAfL44q69R4BfCHHcuByxdQjj3HIFzzxFoaSkNhQ5Ndx2tr/7QkeSAKbBZvUZg9Rqgv19iw581Njyp8doO
RjRqtgfl2qkFZUQ3s7FgjhwC7r/XxtUftMpaAe5sx8veLPD8Zu1jvgNX/z7gIFsAdYRfa6P5m5KO828M+NnZKqQzZkS3FI0DPzkX
a3AQmD4duPoqiYsuFIWGFi70rrff93dFGDaV16vlW1qAy98gsO4ygT8+pnH/bxSOHUVhSzGW9RSUEd3aNg7Bpx7XuOSNjPa5NObY
MdcKOGGZwOKlhF3bGfH4aE7ExoK/dj0BawC/G95payNYJTCPrPnhSPajR50a8AYx+6Vk5HLG5L/iDQKf/1wE6y4RhU447PHiUwVs
RW/I0B3dJSVwyTqBz30+gtdfIQrbj5I22wGE331cSNM74LEH/fUUZ0dAnLVWjNw+rEbwcyPlAdTa7NfaTN2d1gKPWcejfr4QxkPe
18+FGv+gwy8Eo7/f9DT4+McsXH2VRHNzURtVCvpywsC93s0twFUdEjd9wkJ7O6G/fzy58/Wb0us6BDc/ozA4UBRuY9UIAMBp50i0
TQNUfuh15pq3SG+MTMAawe9W/LU2m26xmseG3632O3LUaC4hgg2/AY8xMACcf57A3/2thRXLqUTj13p5LYLlKwi3fNrCeRcIDAwU
BVEQ4S/4AqLA4UPAE4+ostqVyAiNljZg1ZkC2Yw3MYhr7PtpwMEg1YTfC0lrq6n3J+axu8qSGQjS18ejSv8gwQ8wBgeB118u8OEP
SSSTxXHZE9X47t5+WGx/AhaB1sYPcN1fS1z+BoHBgbGuYX3hL7ECosCzT2jY+TKDbT1vc9q5olA12OjwV1wAkE9wKv2lMwOxCJBM
mAaeYx2f2xewr984AEfSnkGCn5mRyQAffL/EuzvkhLS+q6nd13ojAd6IwEjPG681cPV7JN7/IYlsujQLM0jwu99vNAbsfo2xZaM2
11qVd5AuPUlgVjtg57jwPo0Kf3WmA9cYfuGY/01NQMTiUbu/0BAh0Ns7cmFI0EJ9uZyB/8K1Ytxa34XS68hzX5tKAem0+Umlhjv8
3G2VX0HgtQYuuEjg2g9J5HKjX9S6wu8JWwsBbHjMhPfGyvd3r0csDixbJZDLctn6gKDDD1Q6DFhj+F2Yicz+n0eJ6Xq/dEFAOmt6
/I3osAqQw6+318B/wfkCSo3uZR/NvHdBzmaB115jvPoqY8d2jXQaOHSQC+fPGpjdTkjEgaUnCJx4ImHxEkIsXnT4EfkTPO5wjvPW
CuRywI++Z6O1zfXLBAh+57xiMeDlFzR6DjJmzxk7JOiuNWcJPP4Q+evgG2D4K58IRLWF373ZoxFGMkGj7+U948BIOrnuujjMM4jw
Dw4Cb7xCYN0lohB687O8VsK+fYw/P6GxcSObPH+7qOEjQ775V1421tPGZ1WhXuD0MwjnXSAwdx6VvDd8TuK9+FKBA/sEHnlQI9nk
J4Ou9oM6hQUM9gHPb9KY/UY55j1Q2AYsE5g9Bzh22EmN5trBTz67IQUmEajaEp+ZkYibG1qpsb9014wbGPAU/QQU/tNOJby7Q46Z
qjpU67tm+P79jIce1HjqKY3UoDFb4/Gxt2lSlnaeOXqUcd9vGH94VOOsswUue31REPg5JtdRdvV7LRw5bGPzRo2mZKklUG/4CxEh
C9iykXHxFeW3AW4IcdEJEof2K0SioxdIVQP+hkoEqjb8RKZIpbmJhoVyRvrShQAyOSCVGdLfP0AZfvk8MHMm8IH3WyUOu3Ja3xVu
9/23xhf/ycYf/mCSA1panRRn17mnh0cA3OIe7XmOZQGtrebYHntE4/Z/tHH/b3TJZ/nJKmQG3nedhRkzTNpyuZ4DtR7RrTUQjQK7
XtE4fJDLnpv7naw4jYY7nBsM/upnAlbV3GNjGgvT8UWPVPfPwzWkW+paiFMHrLAnlwOuudpCS7M/Teua5T09jH/5qo2f/9w0vWhq
KnbIZZ7A8XHRompqMsdx708UvnaHjZ4e/5N3mE3C0LveayGfG+V86gS/1/pJDQJbN+ryz3eIWXKSQDJJxWvQgPBXRwBQbeAHA9Am
/BeLjDA1iUe+GQcH/df817qwZ3AQWHuBwOmn+XNGuc/ZtYvxf2638eKLbLS2Ww9QoU4+7k3e2ga8tI3x5X+ysXsX++6xpzVw6hkC
510okBo0qbhBgZ88vSBf3MIlmX8jno/zxtNnEWbOJdi5UogaCf6qtQWvBfxEZj+ZSJBxkOmxv3Qik/qbzjpfYsA0fz4PTJsGvOud
clyaf9cuxte/ZmNw0Gjqgh+kCm28lDKfYQZx2r4HcbrC9+0dFtqmwSTeBAV+xzqMRIE9r2n095YfKeY6ZZecKJDPc4GiRoO/JnMB
qqL5PSsW93lTOJV/hZsvYM08cjngf7zF5PaXEwBuiM+FP5024axqwu8VArGoKaa58ys2du0s30fBuxX4q7dLk0pLwYDf2zew9wiw
a7suX3jjPDZvEY3dPyLg8Fc+E9AnOJWA34UgGfekzPLYHvLUoDe9NhjwCydOv2QxYe0Fwhf8REB/P/DNb9pIpYwTq2J70TJwkWca
b2oQ+M43zOANEj7y6Rk4/0KJxUsJ2cwYW5w6zJdwsy5f3ebDD+B80OKTBOIJAit/xxg0+CubCVhjzc9sQn8xNwzj4+bLZMu0ha5H
A0+nLuGKN8hCSm05AcAM/PAHNo4cRmlteg2792oNxBPAkcOMH33fLltT4F53IYHLr5QjTmmq62QpxwrYs5N9ZQUCwMw5hNZppSPF
awI/N1Jb8CrAX0wAMlEA9rEHzdsY3Qtdxwae+TwwZ7aJ+5cL+bn7/oce0njmGUZzc23MfhrVJ8BoagY2PqXx8O/KD95wz23NGQKz
20f4Puo4WYqZYUmgZ78ubFGYxxZmsRgws10UokqNBn9N5wJUEn445n4sSv5mvjmg5e3Rw1D1aN1NZBp4rl0rC2b8aALAtQx6eoD7
71OFisB69+13KwF/++vygzfcGHs0Cpx/sakVKGjauo6V44J10n8MONrDZf0A7vcxaw5BKa4p/NQwAqAa8HsOOhLxnyGXzYwCWB37
9rMyFYxnnyV8n8cDDyj09jq9+Lj+Qzvcrsr9vcDv7vM3eAMAzjxXmAabdv3hh6dDVC7L2LvThx/AeWzWvNEdgZWGnxpiPDhVF/5C
ARCAeBS+U2Vz+eAN7chmTTPPmTPHLvF1Tf9DB4ENT2oT7tPBmdjjDt54+s8ahw6MHRp0/RwzZhEWnyCQy5aed73gJ0+qb88B//f5
vIUEyxouBIJs9lc/DFhF+If2dvNTplriAAzIuC6Ccf6tOVX41pq/+51Cyq1i1MGa2COkmTD00G+Vrx57RMCa0wi27UkeqyP8RUcg
Yf9uXTYhyF2R2HAFFHSzvyZ5ANWE340ARKP+wGEe4iwLAPxam0k9q1eLsscuBNDfBzy7USORKHV6BmVcF2sTkdj0jEmmGbPPnvMh
p5wq0NQ8ytitWsPvURiD/TyssGw0h+bseQItbcVIQCPBX3kBUCPNP56GiURmPFihECUAgzrdxJ9FCwmzZ41t/rsQPf20Rl+vyUCb
UG5/lfv2MwMyYpxoz2xQY7YJd4XDrHbCgsU0vC9jneB3/RlHDnIhQsE+BomO12wPCvyVFQDj3MccD/xuCNAd5OGWwRYm3w5pXuFW
uAVpSm8+DyxdSmVvMvfxTc9pk/LMAR7U6aTIbt5YPpbubgOWnCCg7OG+o1rDX6IwbCCbZl9by1jM5AMou1gnUHX4Oeg9Aaus+QGn
fp2KX1g6bbRqLm9SfnO54uP5rHmOoGDA72qOBQuFrzLfnh5g5w42HY91cKf0Fkprt+tCSFCXec2CxShbnFUr+N3+/wN9wKH97KsX
v5BAIulpRlMT+Dl4DUFEjcz+oXCkM8DMGcCyEwgL55Pxlh8GXn6VsXuvmeIybG9WZ/i1s1+eP9/ftd3+KiOVMoU4I5rVAZrSKySQ
GgB2vKoxq10aZ6Ucy4suEIursr0cqw3/UO1ujYMMO19D+IkDPhy0yvB7Ta9sFjh1JeGSCwSi0eJzFs4HzlhD2LiZ8dgTemyHTo3h
JzIOyWQSmDmjfPYfAOzerQuhTw4w/OQ5lz27gLPPL+9Emz7DTCtODZhU3HJNXaoGv6eenNmpG/HZBm9mOxkBRo2j+WuWB1Bpze+G
Z7QGTjmZ8IZ1opBF5+aju/8+fQ3h0osE+vp5ZNBqDL93j9k+mwpRjNEEgCvs9uwxaaoIOPzeoSt7d43tB3DPLRoz03ftIVmadYHf
7TJtM/bt5LKf7wqrGe0EHmWvUw34qVHyAKoBv7tXi0aAteeIklBZwQnoaWu9+hTCnNk0vB1VHeD3viIeH7vRZyGDMQf0HGJEhmjH
QMLvmcDbc1Ajmy3vSZcSiMUpEPDTCOPA/Cxl10bzN0YmYJXhFzD58ycsocJcvHIm9KmryWTO1Rl+V0ClB/13+c3nzPOFNY6CkzqP
6BYSyKbNsfv1G7jThISoP/wTmZDUSGZ/1fMAqgU/eVKB22eR74jIwvlUjJ/XCX4pTWQimwFWrSRcfrk/CTDQz2ibTkgPYpiZHDT4
3WNLD5qMusEBfzfvZW+SOOdCUXhtuVZoNYGfj3MXHGCzvyZzAaoBv/czmI9va1JL+IUwDTwWLiC8610SK1fSmNrD+/d58wmf/ZyF
Bx/UePC3CplMaQOQIMGvbOMRv/xNEm94i0Bzy9hOTtfMPuEkwl9/3MKu7Yzf/FRh21+0KRTSdYCfGwD+IPcD4GrCP8G1ey+X1GzX
Gv502kz1/dSnLKxcSeMeyCkt4I1XCnzsExYSCRP9ECJ48McTwPUftfCO98gC/OMZYbboBMLf/J2Fi14v0N83wuSmAJn9o16XBoK/
KgKgVvCPB6DB1HGmzx4H/IODwJrVhOuvL0719Ttma2gvvkWLCTd9wkJTEwoTbYOw5wcbAXDd/2vh1LNMg4zxfD/euYJaA1d9wMKl
VzodhEXwzX5uUPirnAlYXc0/nkQNqpPDL58HZs0E3u8M+fA7Wms0H4JSwKJFhA/fYJWax/V0+AkTM3/zOyVOWm7Set0szXHfjKJY
knvVByysOkMgnSqTwVkl+Mt1mRr63TQi/NWZDlwD+AUBh3r8Tc1xnYCWHHuGW6VDfW63n3e8XaKlZfwjvccSAstOJqy9yNGQVD/4
iYBcBlhyIuGyN8lCVx0cp0fdPaR3vFciHsfITTerBD87JcHzFlPZfYJ77x05yKAxGzkGE/4qJQJVF352LvyhQ+x7H9eUHDsJqBrw
53PAnHbg1NOE76YlvgFhYO1FYnhuQC3Nfk8783MvFCbKoitznm6b8VlzCCvWCGQyI8Xlq2T2OxOkk83+td5hd9IyNxb8NZ0LUDGH
n+Ol9dMOzF22jfEl0RwH/O5zcllg+QpRNttvomby/AWEefMxrJS2VvCDTR1/sglYsVpUPFblhmxXnTFSyy2ualMXZnPP+F2j3otV
gj+gmYA8agil0t5+17Pud0DlnHZCS7NpXUWoLvzeScTLT65Oy0V3Ms2JJwnk8/WBXwino/E8wgwnJ0NU8HRJmANYepJAUws8UZwq
wk/mHmluBWbPJX+DWRWQSfFwC6UK8Ac7E7AWoT5PN6CDPewr1RQwabcj+gCqAL/7PCmB6dOra75Nn0HDoxs1gN8riFrbqKRJSaVX
UyshXuiCVF3N72p/KYF4gnw1ac1lgZ79DMu7Hau22d8ocwEqDf9QCeh3Jl0kAsyaOUbBSSXhR2norprLfX+i2sM/EW/5hPSKdsHi
qrdzI6e0d+ZsQiTqfzrz+PthctWaoAZGAFQDfngkdF8/sP+gv6YNUqJQN1Ar+P1GKI7XIUijZq9VH/5qt6sa6cOr2tfBEThNrVQ2
muHec4f2agz0lpYyNwr81c8ErDD8Q7+ofN6nMwnAgnlU1Jg1gL8Wi0Y9Rq762LaanjOPzyyecL4HmWlHcxcJ39ZNPuejSWtA4a9u
JmAV4Xdr6nfv8X9V2mcbx9KkgJ/Hyr3mGs5srL3Aq2pTF6d/wcw5/r+DfbsYdp7H7joVUPirkwlI1YXf+x4HDvk/toULCPHYSOO0
qgQ/11sy1AB+nkTwF6YeE+Yt9hHWdB7r2du48FcnE7AG8LuTXA8e4rKOmsIk15mEtlYMmUpbRc3P9TAFQvgnCj+RyWtonQbMmF0+
BOg6mHv2MyxJYyQBBRf+6vQD4OrD7/Zv7+lh5LL+J7m2zyJPEU0VNT/XylYeuZ3uZIIfNYDfOz9i1lyBaHzsCIA3BHj0gC4NATYQ
/JUVALo2mr/QdkoAvX0mH8DvJNeFC91JrpPF7Odx1suH8I96DgQomzF/CRUKkso5lg/vZ/QdM92ahmeaVg9+aqjx4FWAi5yss0wG
2L7D/x150kk04siqahxfPZxlkx5+rhL8hRoTwgnLfez/nffY9bJGNs2lIcMqwk/ud8wNJACqAZfXbNu913/PtqWLCW1tGN4cpErH
VzNNyFNE86M68BMBOg+0TQcWnijK53A4j+3bySP0ZKii2d8IeQC1gh8wKcHbt5u+/2Plobt+gNZWYPEiKk4NamT43R72ddb81OCa
v1C9mQEWLBVomVY+A1AIo0R2vqQRiZDZ/jaQ2V+7TMAqwqW1UxNwCDhypHxqsGv2r1guiuO1Ghl+17fB/szVqsHPjav5vc9VmrFs
dfkEILf9/7FDjMP7GVbEve+qDH+jJAJxrTSrU5GWSgOvbvefkH7qGoGmJEYdRVXJ46tZJmCN4ac6wY9Ka34AolDWTDjlTB/7f+dW
2/mSNt2KZOPCX51MQK4N/N7HN2/lsvu2wkjqWcYX4DbWrJrm52CAUQ3463V+VGH43cy/XBZY+DqBGXOobOcm9x7btlE793rjwl+d
TMAaws9sWmTv3OmvNNjd2516qhi9Uq8SxxfC3xDwF8J/irHyTOEr/EfCtEHb/YpGJMoYtQCoAeCvfCYg19asdnsDHDoEvPJq+XwA
d61aLZBIjOAzaACzP4S/gvA7DT3iScIpZ5Q3/917a8c2jZ59DMstGW5Q+GvSEKSacJHTIFQpYOMm9tdrjoHZs4CTlxEymdJRVCH8
wYPfj3U1UfiFMCPMTlzpz/x3X7t1g4LWo9QA1KglXkMlAlWziYPWQCwKPP+CLuzr/WwDzj9flnRwaWj4eQrA78c6mEDEQjPj7Iul
L/NfSCCXYby0WSMao+HZr7WAv+EyAbm6TRy8dQF+tgGun+DUUwkLF5pZfYKq116q2mHASa/5ufKa39vSfP5SgVPOcjo3y/LX+rUX
GYcPcKFjUK3NfmqkRKBqw19swMnQGnjmWe27isuygHPOlsjnxhAAx3l8UlaXjcJACqoT/FxuaEcFNLz0MRB1ApqfBJDLMU5fK2FF
RtnLj/B5zz2uAM3HOZUpOL0nRNVsshrBDxhPbDwObHpOo6+vfDTA/fIuukhg9mwgb489N2Dcx+f4JY4crq7de+RwmZTVasMvgL5j
POrU4kqsgWOMTLp0LsBxw0+AnQNmzCGc50xpJirv/R/oZTz/lEYs7mlV3sDwV28uQA3h9/YJ7O0FnnasgHICQGugqcmEBDOZ0efs
TeT4yPFN7Nmlq9YLEAD27tJmDBfX3ux3IzBHDjFSAxOc2Oyn594+8/5CjqClJ5ilSI7zb9WZEsnm4rzGsRqTutq/76iGjAwfNd+I
8FcnE7DG8Hv/F7GADU/qsl+od116WXFoZ6UaS0Kb/IQXX9AVHQriTXc+sI+xdxcjFh05nFlN+N1kL2kB/X3Aq9t01ToEb3nGJNoP
87gfR4qyVkCiCbjwTdL3jAKtgY1/0IhEvbn/jQ1/VRqC1AN+F7pYFHjtNcarr3JBy48VEtQaaG8Hzj1XIJXCyBN2xgs/m3zxaBTY
vQt4aVv5Yxn3NSbgyT9pMxvQqgP8Q67jhsd0ReF3R4z19wJ/2aBKTe7jhF9IINXPOOMiiVnzqOzAVleZvLZNY/erGtHY6N9lo8Ff
8TyAMXPTqwg/ecDQGvjtbxX8tOV2fQVveavEjBnFkdvHA//QIZc/61Yln3Vc2l+ZG3jfbsZjDykkm8zgzHrBrzWQSAJbnlHY+KSC
kGZMeEWsSAJ+c08eA/3G0gAfP/wEZ+/fTrjiasuXdeY+/OgvbSOY6t0SL6h5APXS/N4LqrVxBm57kXHgIMpqXhfKlhZg3TqJVAqQ
4vjh9x7Lnl2M7h+rwmdNVAi48KdTwI/utgszAblO8HthjSeBX/zQxp4dDGlNfCAKs3mtkMCGRxSeelQjmURZh5tfsIQAMoOMtW+0
0NxWvuxXa2P+9+zTeGWLRiwx8v3UqPDXLA+gFvCXZHdlgYceVOOatrtuncDixTSmQ3C8cLEGkgng97/V6P6RKgz2VMqfIGA2N5zW
Rfjv+moeO7cz4omR/Ra1hN8cI8OSQGoAuOv2HPa8xpCyeNzsc9yba2pLCWx4VGH9t20zEqxCZclExvG3YKnA+VfIcflmHvu1QjY1
8lah5ma/84S2RskDqCX8LjSJBPDkkxoHx2EFxBPA294uS7oFHQ/87vFpDbS0Ao88qPH9f1Po6zWAuJ/hWgVDf9xjE8L8vLhV46v/
O4/tL7PxXKv6w+++WGvTdDWTAr5zew6bntSF4y57nlQ8z0wa+OUPbPzkOzZicU+L+Qo1mlWKceV7LMSTPrU/ma6/G/+gkEgO2W7V
oRO29/16K4SohSrmAdQa/kLKpgAG+oEHH1R473tlWS3kOgRPPY1w2umEjc+y6RlwvHB5bqamZuDJxxVeeVHj7PMF1pwmMH8hIRod
/bgG+oGd2zX+/JjGlue08V4ngwW/e+NqDURiBuIffCOPp/4gcPp5Aq87RWDaTBoVtlwOOHqIsXmDwrN/0ti/SyPZTMVMygrALySQ
7gdWnSux8mxR1vHnHRLy2K9spAeBptbSHhL1hL+SuwCr2g0aagm/d7+cTAJP/lnj4osFFi4s7+11LYGrrrbw8ot55G3jD6hUuafW
jKYmYGCAcd9/Kfz+foVZswkzZ4/81ecyjIP7Gf19ZiuRSJpvKwhm/2hTelkbh52MAM9v0tj6jEZzKzBnISEWp4Kj1vsWhw8yeo8w
0oOMSIzQ3ErQaliHrYmD5fT7b2oF3voBy/fATyGBfTs0nn1UITHE2VpP+Cu9rKrkbVP94HcvqBDA4CDwi18o3HST5SsioLVpGPKO
qyS+/z2FlpZKlXsWTWUpgJZmZ6jEIcaBfTzqjRuJGEfisG1MAOEvSeBxtmGAmd+4YxuDvWaY55/SMmnZTS2mGm8062Yi94Fr3Q30
A9d8xMKMdvKl/d3zuv/HNrJpINlSPK7JovmrZwGg/vC7sCWTwPNbGS9uY5y8vPyX724F1l4ksPk5jU0bGc1NY8PnF/6heQKAAXzY
FoCHz0Bgbgz4RzpHQUAsMXoSD3udgKgs/FICqX5gzXkC51wufcHvPueVLRovbtJINAcDfjRKPwAOAPwl47MJ+OlPVcG5xz68xQDw
vg9YmDXTaLByzii/8BOP7uXX2txoWhtTesSQYYPAP8wdNMI5eqMEhMrDLwSQzwLT24F33Rgp3X6UyWJVNvCb7+dLnh8Y+Ln8EJ5g
TAeuM/xe7/Rr2xkP/177FgBam9yAD1xvlY1pTxT+oDXzqBb81erkU/YaOjkF13wkYhx4fgSAE/f/0302dr1s4v6sAwY/B70nYEDg
936p8QRw/30Kh3vKNwzxbgWWnUz4H2+X6O8bubQ3hD+Y8EsLGOhjXPluCyeuFCaJSpTX/kIARw4yHv65jUSSggV/lfYDYjJq/pEG
iQ70A93rbd9Va64QuOJNAhdcKNDbWyoEQviDC3/fEcY5l0lc+nZZyKD0U38AAn51dx6DfSaS4Sf9uD79MLkx+gHUG37vl9vUBGza
yPjTH3UBbr9Zgte8T+Lk5WRSheVY30MIfz3hFxJIDwCvWy3w9usjhTp++Eyz3vCQwl+e1Ei2eMJ+AYW/Lej9AIICP3lz1hPAvT9T
OHzY31bAFQCJBPChGyw0N5sWYlKE8AcOfqddd1Mr8N6bI76y/VzlIKRJRvrvH+RNzF8HF34KZE/A3mBq/mG9AyWQGgR+8O92wQPt
1x8wYwZw0yctJJPmRivdU4bw1x3+LBBvAj78uSimzfIX72d2nOoa+MmdeWQGzT3ix9lWL/gr3aKxMgKgbXgSUJDgH5oh+PxWxq9+
oXxZAV4hsHAR4aOfsJBsAmzbvcFC+OsNv20DiWbgrz8Xxfyl/uAvaH8BPHCPjZc2aSTcnI9JvOevngVQ7sTqDL/7uFJAczNw/30a
m59j3/4AdyLswsWE62+0kM8Bts0lN1oIfx3gz5t4//s+HsH8pVR2UvTQff/zTyk8fK+N5jYn4Seg8FOjzQUIIvzeFY0AP/q+jSNH
4FsIuGWuJy0nfOxTEvG4MT2FGGeMOoS/cmZ/Erjhf0ZMuE/768Ts5vof62H87Fu2ycbkBoAfDdAPgBsAfrBJwx0YAL73HRvplP+O
Pa6wOHmFwEc+EUHC8QlYMoS/lt5+d89//WejeN0q4d/sd84zk2Lc89U8Uv3OiC/dIPBT0KcDBxz+obUCL77AWD/Ojj3e7cBHPxlB
ssk06xhR+4TwVzzOnxk0TT3dPb9fsx9czPb7xb/ZeHWLqfTT9tTT/NXLBKTgw+8uZQNtbcCfH9f46X86TkHtfyiH1kYI/O3nIlj6
OkJfr9O/LoS/ekk+RxmLTyZ89AtFh5/fASyu6f+r7+Xx7CMKrdMIKt9g8HPQMwG5MeAf6hR88AGNJ/6kTWNL5fPiOduBmbMJf/Px
CM67UKDvWGlj0RD+ChT2OEVd/UcZZ18qcf1nor5LewvC3nH6Pf17hcd+pdDUUr6B6WTW/KhqQxBqDPi9+8KmJuCH31MgAOetFVDK
n2ZxhUAiCXzwBgtz5yv89y8UBMG0kFYh/Mdb0pvPmmv85mstXPZOqySE57ehqpTAMw8r/PRf80g2N9Cev8rlAFblm4FwQC6of7jY
mXEXjwM/vNsQO14h4PoP3vgWiaUnEn58t8KRHi7cbMwh/OPt5COEqeef0U54199YOGm1KPTqIzG+bsrPPKLwkzvziCWKNSINCX+g
nIA0jqcFFP5CtxWn8ivmCIE//8mM3fK7HXBvWK2Bk08R+NvPW1h9usBgX7HJRAi//x5+rIDBPmDl2QI3/UPEwK9KG42OC/5v5AuN
SRoW/mDnAXBDmf2jpQsTuULAHrcQ8G4JWloJN3zcwruvk4hETNts780bwj+6EE33A1YUuOoGC9fdGkFzGxUceH6XmmTwV8snULWW
YA0FPw8VAlwQAoCF89aKcTmcvCnGF14msXyVwL33KPxloxEosfjY24KpBr/buSmXMVp75dkCb/2ghZlzqHCNhBjfEBV3z++a/Y0O
f+H4KagCgNxRvZ559Q0Gv3fcuNcSYGXh/Is9+08fX4L7HK2BWe2E/+fjFjZu0LjvFwp7djISSdOnQKupDb+QZlxXZpCxYKnAG662
sOZ8UdKfbzyThdzqvqceUvjZtyYP/EPGznGgBEAuB4omYIEAJmdf0aDwD80YSzhCYM9ugXe91xr3jem1Bk4/R2DFGoFHf6vw+CMa
Rw4xEk2lTsSpAL/rxNMKGOwFps8mXPZ2iYv+yiq04QKNE34nwYck8F935/HHXyskmxvb4Tfa8THDyuQrYwtUQAAwMffkmdFLhFZi
HwmLAYe/BC4yQz0efkBjcMBGx/stJBLwHSEYag3E48Ab3yZx/iUC9/1C4ZknNAYHjLVhRZybnycn/C74dh7IDjASScIFV0hccbVE
y3SakNb3OvsyKcYvvmPj2Udt02ZcTzLNDzAREYF7k9l83qjbujoBiTs7Qd/97ux+EG+zJIHKXdJGgt/Tube5BfjzHzW+9ZU8eg4V
59+N62KL4riw1mmEa66z8Mn/GcHFrxdoaiYM9hlzWJTRfo0GvzsmLJ8znv2mFmDtGy3c9IUorrrBQst0KpThThT+IwcY3/vfeTz9
sF0cLjLZND/AlrQAwrbP/HJ2f2cniMrXoNYsDyDa6Gb/WHApBbS2ATteYXzlH/O45gMWTj3TjOfl8cRnyQDumvxz5xOu/qCFK/sY
TzyssfFJjb27uOCDcCcAu4krQYffO1aLyACaTgGsGfOWCJx6vsR5lws0t1HJDL7xgu9u0YQEtjyp8Ivv5DHYC7ROb8D03vEfXzRI
PgABQIOxUQhcwgweEYYGht9bOxBPAJkM8N1v2Lj8TRJvfZcshP7GcxO7zkRXELS0Eq54m8Rlb5bYtEHjmcc1XtlmtgdSmqxCtxWZ
5jHOpV7wO4KNHK2cTQPKZsSThOWnCZxxkcCa8yQsC8cFvlfraw3c/8M8Hv0vhWjEVAdOZvgJYGE8mhsBAA877AUjDMj7Rr1qkwB+
9+lam9JfKwk88GuFnTs03nOdhVntVDLVd6KCwLKAsy4QOOsCgQN7GS9s1tiyUWPXq4zBPnPjR6IogMSOOnRHctUKfiJPtMcRjpks
oBUj0UQ4cQXhlLMsLD9NoH0BDZu6OxHwCyFBCRzez/jZt/J4+TmFplaz8Wz0qj7y6/hl7AuMBbB1qznkiJSbTEiLRckpTyL4acj8
u+ZW4OUXGHf8Qx5vfqfEhZfJCTuyvOFFF5I58wlz5kusu1Li4F7G889pvLiFsfc1jd5jxqwW0jgPpXccNxeHaxaGbE7kOg8tavJY
ILZtnHlaGc3fOh04cYXAsjUCy08XaJ9Pw8Z/ub6AiSxve+8nfqvwwH/mkR6ASRJSjd/Mw9fxaRaaARbWJgBY1X784cDjFgDd3eYg
bFvtAFGWSEZrZo7WAf6hN2UiYZxb//nvClufY7zzvRKz2ifu0fYmvRTAIaB9PqF9vsS6NwG9Rxm7XmXseFljz2uMnv0a/b1ANgVo
ZkhpxnFbkeI+2Wumj3n9uJgRqW0H9rzxQSjFEIIQiQEtbcDseQLzlhCWLhNYdCKhdUap4Hen8fjNnRgrvOdq/V/9ex5bN2jEk55R
6VMBfgaIJOVVPquR2wEAHSuPXwAcdxjBhCKIb7mFE4z8i1JGFio7pwESkxn+ksed8FZqAGhpBS67UuLSKyWkxIS2BaMmufDIMGVS
QM8BxoE9Gj0HGft2MVIDjMMHGEoBA31Fy0DZPOY1lBYVnJTNrcaymDGHkGwizFtMmDmHMGehwKw5hHjS/zFO1NwnMg7YP/yXjcd+
ZWOgDya+r4uW2JSAH6yliAlb5XbHkTj5U92UNu6244sCVCSZoKODZXc3qY/fkv1pIha9KpvJKQLJqQB/CTxOp6BMClh8AuEtV0us
WC1KzHqqhMjlUkBGe8/0IJDLMg7tN81LM2lg304uVtLxcG07bzEZzaqBWXMJ0Rgh0XR8xzGRc3OtoJc2adz3ozx2v6IRTxCkFey+
/dWBH2CwSkSSMpNL3/v/dSff6TIXiEzAlSvNuRD4WSJcBfY0MZ8C8NOQ0dJNzcDeXYxv32Hj5FUCf/VOicUnUMUEwdDXu5qQPaW0
JEzbrEQToc1jmq88Y+KmOHvTvKly0A8FnwjY/YrGA/9p4+XNhvamViexZwrCXxIBIH4EAFYeDEwmYNERKEk8pPL6NqJRqrUnMfwl
oMCE7UDA889pbH9J48zzBNa9UWKO4xwreO0rUI851CM/1Izm8bSUouEZjK5AqRDrI87kc4XJwd2MP/7GxsbHFHIZRryJCv6WQA3q
rCH8zv9lTilFHPkDANx2KXTXI0AAfABD/AA6/7JlWfOVypcOZpoC8I90fG6OQCZlHIZnni9w0Rsk5i0cHhqjahAWwDXUzAeA/Ts1
Hr9fYdNjCplBA763XftUhp/BbIko2Sq/NxrrPfnWH8wbrMT+v4J5AMTr17O85hpK3/KJ3AMRi66zbSgi5/2nKPwFuGG2BVoBf3xI
4+nHNV63XGDdlQInnSIKILg3uyBUR93WlXongQlFM19r4NUtGo/92sb25zWyKZM4lHRSeUP4C69TUcuybJ174NYfzBtc38GSKrD/
r2giUHe3awvobs24rlBnMIXh9x6fW/bb1Gxu7Oef09j2F42FSwhnni9w2rkCbdNLrYJKOteCAL0bFuo7wtj8hMLGxzT27tDQGojF
gGSzqQnwlkhPdfidv5v4P3M3qtnGvxLbgFtv5RY7l98mLWuesovbgKkMP8YoE85nTJy9dRqw8gyBNWcJnLhcIJ5AQwqDQigQpf6N
bJrx6vOMrU8qPP+MQv9RhhUhRGNO+rA+jp4Ikxh+1/xXKr9PZhPLP/NL6q+U+V/hVGDizk62urqo/5aPZ38ctehvU3mzDQjhH2Vr
wMZZGHNGjP35YY0nH9WY2Q4sWymw6gyB1y0XppElRhAIKDrQ6gV7IfrgMe3d48mmgVe3ajz/tMIrWzSOHGCwNufr9eozQvhp9NRf
FZOWNaiyP/7ML6m/cx1b9AjZCGhLMA0AbOO72Zz6OJGQI7fhndrwe4+voDGlSXBhmEy/Pz2o8MTvFWbPISxYSjjlVIFFrxOYPYeG
9cYrxOM9nRhoyO/jTcgpSSv2hgA90QetgJ79jF2vaGx7VmPvdpOlyJoRiZr8ApPROnYGXwh/ybvIrJ23peTvAsBtj0B3BXMLYFZn
J4uuLtKf/ET2oXg0elkul1PwJgWF8Jct6SUPuHYOyOcBZtNAY2Y7YfGJAnMXmhTcWXOpZLswFsR+MucKFoWPEGUmDRzex3jtRY39
uxi7X9E4fICRSTHAhEjUzN0jjNCZJ4S/7PExs4pHEjKdS//+8z9putxlC0FuCrp1q2OZav0FrfU6ZqLh48JC+Mf6cC+oVsRU/wHG
QXZgN2P3dgUwEI0DbdOAme0CM+cY4bBgCSESBdrnCxCZZKAJWQNUzCZkBg7u0bDzwJ7tjCMHGYf3Mw4f0Og/Zpp5urUHVgRINlGh
tyJr/51tQ/iHPM4gZgYJ/QUAWLW18gq7KrtHV1Ld8vHshlgsenYul1Pg4anBIfzjr+f3WgemQMepytPGSrCcQqCWNvOOs+YQ4gmC
ss2AjekzqZCvX1IA5Lz3scOMIwcY0gKyGUbPfmOR9Pc6n2cziAhSADJi5vW5nY6KwHP1ruEUgZ9htH8ml37473/SdFk1tH/V2oIX
rAASn2fm+1iDhmqfEP6JNfNglDYPtaxi1R+YCvv01KB5zo5tDHZewArQeuzJTUKQMf2dLYAVMY9HY64VYfzP7DHrC2E7DuGv1PGZ
5nqMqBRd1dL+qGa6ScEKuDn7+3gsemnW4wsI4a9BJx8qWgslNyaVuXE91oCXZ9Z+rmEIfyWOzy38SedSVdX+QIXHgw+3ApgAdZvS
SrunHsJfozZebojOSazRGoUkG+8PK6fuXxWfx7r427uPD+GvzfEJEFgrDVK3VVP7V1UAdHeTWr8e4o6vJR/J5/V/JOIRCWY7hL8x
p/SG8Nfm+AC2k9GEzNjZ//j77tZH1newvKZCab813QI4JyM6O4FDhwbbmyKxTSAxS2kbxKMHmEL4Q/inKvwE1hZFoKB7BNunDa5s
OoguoAvVMf+ragE4p6RXbQXdeWfz/rzWN0ciQoBHP5kQ/hD+qQs/AEBHIhGhOH/zp7ub96/aCqom/DUQAMA13aQ6O9n6ytdi6zOZ
XHciHrF46FYghD+Ef4rDz8x2Mpq0BjOpu/++u2V9tU3/Gm0BCl5Nuq0T1NfXO83STU9JYZ2QzWe1IFMIG8Ifwj+l4QermBWXtspv
FtGjFzyZnZtZ3w1dqYKfuloATkyTAeCOO6Ydydt8jWaVsqQkZs2E0WbhhfCH8E8Fza/ZIou0Vinm/LW3/mDe4MqV4FrAXzMBAABd
XaQ7O9n6yjeiT2Vz+ZuklCSFtAtZKiH8IfxTbs/PLEjaloyIbD5902e7Wzav72BZrZh/XQWAIwTsG2/kyFfvTHwvn813JRNWBIAd
wh/CPwUdfmAmuykej2Ty6Vs+/7O2733rrKcitdj319wHgOFZglZXF9mfuil3VzIZuSGVytlEZIXwh/BPGfjBdnMsaQ3m0t/+3Prk
jZ3r2OqqYJ1/IC2AoiUA1dnJ4kvfiN6YyeS/nUxGLebSyW4h/CH8Uwb+Tha3PQJVDxapfu3imK7pgOjuJnXrzbm74vHIDel0Ng8g
Qkwh/CH8k3HPD2bKN8cTERf+9R0sO2rk8Q+UABgqBD51c+6upnjkhnQqp5hZEI1SvR7CH8LfoN5+IqGbYwk5EBD467YF8IYH13dD
d3ay+NLXojem07mvRCJRKYQAg1UIfwj/ZInzSxGhqBWXg7nsLa7ZX2/4EZzu80wdjiXw6Y9lb5DSuhMQVj6fdZyDIfwh/I2b4ReL
JC2w6s+pzCc/1938XTPXDxp1hr/uFoAXr24nZfifvx77dj6TvZS1eimRiFnMrFgzA36rqUL4Q/gDUNXHmhmsmmJJS2v72XS2/9LP
dTd/t3MdW2aoZ/3hRxDnz7g50Dd9oHdmy7Tk1y1pvSdvayiVt4VrDYTwh/AHGn62LRmxolYEedv+zsH0sb+9/Zez++sV6msoAQAU
x40DwKdvst8jBX8pGrHmp9JZDQIXRo+H8IfwB6yTj2BQMpYUOTu/VzF/6rPrY/eYe3q97O6+RgWNNQruVClPmPDDg/OtZPQfiOT1
QhKy2YwCE3mnEIfwh/DXs4EnMSgeTQqlbGjw3al07+e7fjl7L3eyQFftcvsnjQAYuiUAgFs/mn99RNLnLClfbysgb2eV02hMUgh/
CH9t4Wdm1sSgWCQpGABr9YBG/ouf+c/Eg0Pv3aAuaoxx0kzd10C4F/MzH81+mEjeErHkamYgl8s6netI0Cjd70P4Q/grNauPAAUm
K2YloAGwzj8giG7/u3siD7jgByHEN2kEgNc3sH49NBFxZwdHVTveZLP6mJTyCkuYCTq2ymiAjDAgiPF86SH8IfwjHh9Dg1gzs7Bk
XESlRNbOKQI9xES3f9YBv7OTxdatoO6Aa/2GFQAjbQsA4O8/klurQB8ShL+S0looCsIgqwnQRCBmt0P2KBZCCH8Iv2tuMjETs+nM
D2mJGEUtCa2BnJ3bLYB7SOA/Pn1P7LlGBb+hBYA3eci1CACg8+ae1qxuu1SweAdDXWHJyEJLmBbXtgKUyoOhFdgM4COHe3KEA485
jaPYY3/E3iXewZwY8rwxwCIMmZk32vO4zL3rCyyuq3CqrPDk4xJgZGx5dh5nZ2qpIJJCiggiUoIIyNk2wHonEz1EoJ+njvU+3HXf
rL6hjupGpaiBBUDp1qADpv+g+7dbP8wt0aR9jp3XlxBjLQgriGh+NBKRQjgTbZxpBUoBPNoQu3pnIDaC5h8iADGKgKQyj3sF6FiP
D4PfM9RkqIQe9jzncUESUpodonCkv9ZATmUUgfYA9DSIH5VS/LG1KbLlb+6ilPs2nevYwqXQtWzcEQqAcVgFQ4UBAHTeyEklsQTS
PkXbvEaxXmKRWKqVZgYtk4KatdYlRZu+NReNDyzfYFesLLrBzX49stnPEzwHSQKa1QCAl0hIYuZNrFVPMhrbkLPVrvRg7LWuXxWB
d7edANAozr0pKgCGC4OVK0HA2NL6lls40Z5BPJMCZ5O9xWvSC6BtjI/oRbgquNp8XtK24/iMTKSN43lQNI/Mp7opPZZVufIgaGt7
N3d3d2hMIuiniAAYLhA6O0GrtoK2rASt2grestLohslgyoULE5pfCQB42ESLVrWbe6KryxnOPQUWhbeBEQ4cXoQptcjfBitc4QpX
uMIVrnCFK1zhCle4whWucIUrXOEKV7jCFa5whStc4QpXuMIVrnCFK1zhCle4whWucIUrXOEKV7jCFa5whStc4QpXuMIVrnCFK1zh
Cle46rX+L6hir/V46EHEAAAAAElFTkSuQmCC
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
    Write-Host '    powershell -ExecutionPolicy Bypass -File .\AirPods-Setup-4.7.ps1 -Install'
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
