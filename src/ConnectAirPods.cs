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
