// AirPodsSetup.exe - помощник установщика MSI «AirPods для Windows».
// MSI кладёт его в %LOCALAPPDATA%\ConnectAirPods\setup\ вместе с исходным кодом программы и значком и вызывает:
//   /build      - собрать ConnectAirPods.exe компилятором C# из .NET Framework (как установщик PowerShell),
//                 закрыть старую версию, заменить exe, настроить автозапуск, убрать следы установки PowerShell
//   /launch     - запустить программу в трее после установки
//   /uninstall  - закрыть программу и удалить то, что создала она сама: exe, журнал, настройки, автозапуск
//   /quit       - только закрыть программу
// Готовый exe программы в MSI не входит: его собирает Windows на этом компьютере во время установки.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32;

[assembly: AssemblyTitle("AirPods для Windows - установка")]
[assembly: AssemblyProduct("AirPods для Windows")]
[assembly: AssemblyDescription("Помощник установщика: собирает программу на этом компьютере")]
[assembly: AssemblyVersion("4.7.0.0")]
[assembly: AssemblyFileVersion("4.7.0.0")]

namespace AirPodsSetup
{
    public static class Program
    {
        public const string AppName = "AirPods для Windows";
        public const string FolderName = "ConnectAirPods";
        public const string ExeName = "ConnectAirPods.exe";
        public const string SettingsKey = @"Software\ConnectAirPods";
        public const string InstallerKey = @"Software\ConnectAirPods\Installer";
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
        const string LegacyUninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ConnectAirPods";
        const string RunValue = "ConnectAirPods";
        const string QuitEventName = @"Local\ConnectAirPods.Quit";
        static readonly string[] LegacyStartupNames = { "AirPods в трее.lnk", "Подключить AirPods (сочетание клавиш).lnk" };

        static string setupDir, appDir, exePath, buildLog;
        static bool quiet;
        static readonly StringBuilder log = new StringBuilder();

        [STAThread]
        public static int Main(string[] args)
        {
            setupDir = Path.GetDirectoryName(Path.GetFullPath(Assembly.GetExecutingAssembly().Location));
            appDir = Path.GetDirectoryName(setupDir);
            exePath = Path.Combine(appDir, ExeName);
            buildLog = Path.Combine(appDir, "build.log");
            string command = "";
            foreach (string a in args)
            {
                string flag = a.Trim().TrimStart('/', '-').ToLowerInvariant();
                if (flag == "ui:2") quiet = true;                  // msiexec /qn: без окон
                else if (flag.Length > 0 && command.Length == 0) command = flag;
            }
            // работать только в своей папке %LOCALAPPDATA%\ConnectAirPods\setup
            if (!IsOurFolder(appDir) || !string.Equals(Path.GetFileName(setupDir), "setup", StringComparison.OrdinalIgnoreCase))
            {
                Show("Этот файл - часть установщика «" + AppName + "». Запускать его вручную не нужно.", MB_ICONINFORMATION);
                return 2;
            }
            try
            {
                switch (command)
                {
                    case "build": return Build();
                    case "launch": return Launch();
                    case "uninstall": return Uninstall();
                    case "quit": QuitApp(); return 0;
                }
                Show("Этот файл - часть установщика «" + AppName + "». Запускать его вручную не нужно.", MB_ICONINFORMATION);
                return 2;
            }
            catch (Exception ex)
            {
                Note("Ошибка: " + ex);
                if (command == "build")
                {
                    SaveLog();
                    Show("Установка «" + AppName + "» не удалась:\n" + ex.Message + "\n\nПодробности: " + buildLog, MB_ICONERROR);
                }
                return 1;
            }
        }

        public static bool IsOurFolder(string dir)
        {
            return !string.IsNullOrEmpty(dir) && string.Equals(Path.GetFileName(dir.TrimEnd('\\', '/')), FolderName, StringComparison.OrdinalIgnoreCase);
        }

        // ================================================================== сборка
        static int Build()
        {
            Note(AppName + ": сборка " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + ", Windows " + Environment.OSVersion.Version +
                 ", .NET " + Environment.Version + (Environment.Is64BitProcess ? ", 64 бит" : ", 32 бит"));
            bool wasInstalled = File.Exists(exePath) || KeyExists(SettingsKey);
            string source = Path.Combine(setupDir, "ConnectAirPods.cs");
            string icon = Path.Combine(setupDir, "AirPods.ico");
            if (!File.Exists(source)) throw new FileNotFoundException("Нет исходного кода программы: " + source);

            string runtimeDir = RuntimeEnvironment.GetRuntimeDirectory();
            string csc = Path.Combine(runtimeDir, "csc.exe");
            if (!File.Exists(csc))
                throw new Exception("Не найден компилятор C# из .NET Framework 4 (" + csc + "). Установите .NET Framework 4.8 и запустите установку ещё раз.");
            Note("Компилятор: " + csc);

            // собираем во временную папку: если сборка не удастся, установленная программа останется как была
            string tempDir = Path.Combine(setupDir, "build");
            DeleteDirectory(tempDir);
            Directory.CreateDirectory(tempDir);
            string tempExe = Path.Combine(tempDir, ExeName);

            List<string> common = new List<string>();
            common.AddRange(new string[] { "/nologo", "/noconfig", "/target:winexe", "/optimize+", "/platform:anycpu", "/codepage:65001", "/utf8output",
                                           "/out:" + tempExe, "/r:System.dll", "/r:System.Drawing.dll", "/r:System.Windows.Forms.dll" });
            bool useIcon = File.Exists(icon);

            // Windows Runtime (заряд по Bluetooth LE, «что играет»): сборки-фасады .NET и метаданные Windows
            List<string> winRefs = new List<string>();
            List<string> missing = new List<string>();
            string[,] facades = {
                { "System.Runtime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a", "System.Runtime.dll", "1" },
                { "System.Runtime.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089", "System.Runtime.WindowsRuntime.dll", "0" },
                { "System.Runtime.InteropServices.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a", "System.Runtime.InteropServices.WindowsRuntime.dll", "1" },
                { "System.ObjectModel, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a", "System.ObjectModel.dll", "0" },
                { "System.Threading.Tasks, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a", "System.Threading.Tasks.dll", "0" },
            };
            for (int i = 0; i < facades.GetLength(0); i++)
            {
                string path = FindReference(facades[i, 0], facades[i, 1], runtimeDir);
                if (path != null) winRefs.Add("/r:" + path);
                else if (facades[i, 2] == "1") missing.Add(facades[i, 1]);
            }
            string winmdDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), @"System32\WinMetadata");
            string[] winmds = Directory.Exists(winmdDir) ? Directory.GetFiles(winmdDir, "*.winmd") : new string[0];
            Array.Sort(winmds, StringComparer.OrdinalIgnoreCase);
            foreach (string w in winmds) winRefs.Add("/r:" + w);
            if (winmds.Length == 0) missing.Add(winmdDir + @"\*.winmd");

            bool built = false, full = false;
            if (missing.Count == 0)
            {
                built = full = Compile(csc, common, winRefs, null, source, ref useIcon, tempExe);
                if (!built) Note("Полная сборка не удалась - собираю без Windows Runtime (без заряда по Bluetooth LE и «что играет»)");
            }
            else Note("Не найдены: " + string.Join(", ", missing.ToArray()) + " - собираю без Windows Runtime");
            if (!built) built = Compile(csc, common, new List<string>(), "/define:NO_WINRT", source, ref useIcon, tempExe);
            if (!built)
            {
                SaveLog();
                DeleteDirectory(tempDir);
                Show("Не удалось собрать программу «" + AppName + "».\n\nПодробности в файле:\n" + buildLog +
                     "\n\nПришлите этот файл или скриншот этого окна.\n\n" + FirstErrors(), MB_ICONERROR);
                return 1;
            }

            // собрано: заменить программу
            QuitApp();
            ReplaceExe(tempExe);
            DeleteDirectory(tempDir);
            Note("Собрано " + (full ? "полностью" : "без Windows Runtime") + (useIcon ? "" : ", без значка") + ": " + exePath);

            // следы установки PowerShell (версии до 4.6): копии исходника и значка, своя запись в «Установленных приложениях»
            TryDelete(Path.Combine(appDir, "ConnectAirPods.cs"));
            TryDelete(Path.Combine(appDir, "AirPods.ico"));
            DeleteKey(LegacyUninstallKey);
            DeleteLegacyStartup();

            // автозапуск: если его выключали в меню программы - не включаем; выключение в Диспетчере задач тоже не трогаем
            object autostart = GetValue(SettingsKey, "Autostart");
            if (!(autostart is int) || (int)autostart != 0)
            {
                SetValue(RunKey, RunValue, "\"" + exePath + "\" /tray", RegistryValueKind.String);
                SetValue(SettingsKey, "Autostart", 1, RegistryValueKind.DWord);
            }
            SetValue(InstallerKey, "Welcome", wasInstalled ? "/updated" : "/firstrun", RegistryValueKind.String);
            SetValue(InstallerKey, "Build", full ? "full" : "no-winrt", RegistryValueKind.String);
            SaveLog();
            return 0;
        }

        static bool Compile(string csc, List<string> common, List<string> refs, string define, string source, ref bool useIcon, string output)
        {
            for (int attempt = 0; attempt < 2; attempt++)
            {
                List<string> args = new List<string>(common);
                if (useIcon) args.Add("/win32icon:" + Path.Combine(setupDir, "AirPods.ico"));
                if (define != null) args.Add(define);
                args.AddRange(refs);
                args.Add(source);
                TryDelete(output);
                string text;
                int code = Run(csc, args, out text);
                Note("csc " + (define ?? "") + (useIcon ? "" : " (без значка)") + ": код " + code + (text.Trim().Length > 0 ? "\r\n" + text.Trim() : ""));
                if (code == 0 && File.Exists(output)) return true;
                // значок не понравился компилятору - собрать без него (программа от этого не меняется)
                bool iconProblem = text.IndexOf(".ico", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                   text.IndexOf("win32icon", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                   text.IndexOf("icon file", StringComparison.OrdinalIgnoreCase) >= 0;
                if (!(useIcon && iconProblem)) return false;
                useIcon = false;
            }
            return false;
        }

        static int Run(string file, List<string> args, out string output)
        {
            StringBuilder line = new StringBuilder();
            foreach (string a in args)
            {
                if (line.Length > 0) line.Append(' ');
                line.Append(Quote(a));
            }
            ProcessStartInfo psi = new ProcessStartInfo(file, line.ToString());
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            psi.WorkingDirectory = setupDir;
            using (Process p = Process.Start(psi))
            {
                StringBuilder err = new StringBuilder();
                p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) lock (err) err.AppendLine(e.Data); };
                p.BeginErrorReadLine();
                string stdout = p.StandardOutput.ReadToEnd();
                if (!p.WaitForExit(180000)) { try { p.Kill(); } catch (Exception) { } output = stdout + "\r\nкомпилятор не ответил за 3 минуты"; return -1; }
                p.WaitForExit();
                lock (err) output = stdout + err;
                return p.ExitCode;
            }
        }

        // Аргумент командной строки в кавычках, если нужно (правила CommandLineToArgvW).
        public static string Quote(string arg)
        {
            if (arg.Length > 0 && arg.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0) return arg;
            StringBuilder sb = new StringBuilder("\"");
            int slashes = 0;
            foreach (char c in arg)
            {
                if (c == '\\') { slashes++; continue; }
                if (c == '"') sb.Append('\\', slashes * 2 + 1).Append('"');
                else sb.Append('\\', slashes).Append(c);
                slashes = 0;
            }
            sb.Append('\\', slashes * 2).Append('"');
            return sb.ToString();
        }

        // Путь к сборке .NET Framework для компилятора (как в установщике PowerShell): загрузить, папка .NET, GAC.
        static string FindReference(string fullName, string fileName, string runtimeDir)
        {
            try
            {
                Assembly asm = Assembly.Load(fullName);
                if (!string.IsNullOrEmpty(asm.Location) && File.Exists(asm.Location)) return asm.Location;
            }
            catch (Exception) { }
            string candidate = Path.Combine(runtimeDir, fileName);
            if (File.Exists(candidate)) return candidate;
            try
            {
                string gac = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), @"Microsoft.NET\assembly\GAC_MSIL");
                string[] hits = Directory.GetFiles(gac, fileName, SearchOption.AllDirectories);
                if (hits.Length > 0) return hits[0];
            }
            catch (Exception) { }
            return null;
        }

        // Старый exe удалить; если занят (Windows не даёт удалить запущенный файл, но даёт переименовать) - переименовать.
        static void ReplaceExe(string newExe)
        {
            foreach (string old in SafeFiles(appDir, "ConnectAirPods.old-*.exe")) TryDelete(old);
            if (File.Exists(exePath))
            {
                try { Retry(delegate { File.Delete(exePath); }); }
                catch (Exception)
                {
                    string renamed = Path.Combine(appDir, "ConnectAirPods.old-" + DateTime.Now.ToString("yyyyMMddHHmmss") + ".exe");
                    Retry(delegate { File.Move(exePath, renamed); });
                    Note("Старый exe занят - переименован в " + Path.GetFileName(renamed));
                }
            }
            // новый файл может ненадолго держать антивирус, который его проверяет
            Retry(delegate { File.Move(newExe, exePath); });
        }

        static void Retry(ThreadStart action)
        {
            for (int i = 0; ; i++)
            {
                try { action(); return; }
                catch (Exception)
                {
                    if (i >= 9) throw;
                    Thread.Sleep(400);
                }
            }
        }

        static string FirstErrors()
        {
            StringBuilder sb = new StringBuilder();
            int n = 0;
            foreach (string l in log.ToString().Split(new string[] { "\r\n", "\n" }, StringSplitOptions.RemoveEmptyEntries))
            {
                if (l.IndexOf("error", StringComparison.OrdinalIgnoreCase) < 0 && l.IndexOf("ошибка", StringComparison.OrdinalIgnoreCase) < 0) continue;
                sb.AppendLine(l.Length > 160 ? l.Substring(0, 160) + "…" : l);
                if (++n == 8) break;
            }
            return sb.ToString();
        }

        // ================================================================== запуск
        static int Launch()
        {
            if (!File.Exists(exePath)) return 1;
            string welcome = GetValue(InstallerKey, "Welcome") as string;
            DeleteValue(InstallerKey, "Welcome");
            if (welcome != "/firstrun") welcome = "/updated";
            StartDetached(exePath, "/tray " + welcome, appDir);
            return 0;
        }

        // Запустить программу так, чтобы она не закрылась вместе с установщиком (вне его группы процессов, если Windows позволит).
        static void StartDetached(string file, string arguments, string workDir)
        {
            const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;
            StartupInfo si = new StartupInfo();
            si.cb = Marshal.SizeOf(typeof(StartupInfo));
            ProcessInformation pi;
            StringBuilder cmd = new StringBuilder(Quote(file) + " " + arguments);
            try
            {
                if (CreateProcessW(file, cmd, IntPtr.Zero, IntPtr.Zero, false, CREATE_BREAKAWAY_FROM_JOB, IntPtr.Zero, workDir, ref si, out pi))
                {
                    CloseHandle(pi.hThread);
                    CloseHandle(pi.hProcess);
                    return;
                }
            }
            catch (Exception) { }
            ProcessStartInfo psi = new ProcessStartInfo(file, arguments);
            psi.UseShellExecute = false;
            psi.WorkingDirectory = workDir;
            Process.Start(psi);
        }

        // ================================================================== удаление
        static int Uninstall()
        {
            QuitApp();
            DeleteValue(RunKey, RunValue);
            DeleteValue(ApprovedKey, RunValue);
            TryDelete(exePath);
            foreach (string old in SafeFiles(appDir, "ConnectAirPods.old-*.exe")) TryDelete(old);
            TryDelete(Path.Combine(appDir, "log.txt"));
            TryDelete(buildLog);
            TryDelete(Path.Combine(appDir, "ConnectAirPods.cs"));
            TryDelete(Path.Combine(appDir, "AirPods.ico"));
            DeleteDirectory(Path.Combine(setupDir, "build"));
            DeleteLegacyStartup();
            DeleteKey(LegacyUninstallKey);
            DeleteKey(SettingsKey);
            return 0;
        }

        // ================================================================== закрыть программу
        // Программа 4.6+ ждёт сигнала и закрывается сама (значок исчезает из трея); более старую - завершить.
        static void QuitApp()
        {
            bool signaled = false;
            try
            {
                using (EventWaitHandle ev = EventWaitHandle.OpenExisting(QuitEventName))
                {
                    ev.Set();
                    signaled = true;
                }
            }
            catch (Exception) { }
            Process[] procs = Process.GetProcessesByName("ConnectAirPods");
            if (procs.Length == 0) return;
            DateTime until = DateTime.UtcNow.AddSeconds(signaled ? 5 : 0);
            foreach (Process p in procs)
            {
                try
                {
                    int left = (int)Math.Max(0, (until - DateTime.UtcNow).TotalMilliseconds);
                    if (!p.WaitForExit(left))
                    {
                        p.Kill();
                        p.WaitForExit(3000);
                    }
                }
                catch (Exception) { }
                finally { p.Dispose(); }
            }
            Note(signaled ? "Программа закрыта по сигналу" : "Старая версия программы завершена");
            Thread.Sleep(300);
        }

        // ================================================================== мелочи
        static void DeleteLegacyStartup()
        {
            try
            {
                string dir = Environment.GetFolderPath(Environment.SpecialFolder.Startup);
                if (string.IsNullOrEmpty(dir)) return;
                foreach (string name in LegacyStartupNames) TryDelete(Path.Combine(dir, name));
            }
            catch (Exception) { }
        }

        static string[] SafeFiles(string dir, string pattern)
        {
            try { return Directory.GetFiles(dir, pattern); } catch (Exception) { return new string[0]; }
        }

        static void TryDelete(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch (Exception) { }
        }

        static void DeleteDirectory(string dir)
        {
            try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch (Exception) { }
        }

        static bool KeyExists(string path)
        {
            try { using (RegistryKey k = Registry.CurrentUser.OpenSubKey(path)) return k != null; } catch (Exception) { return false; }
        }

        static object GetValue(string path, string name)
        {
            try { using (RegistryKey k = Registry.CurrentUser.OpenSubKey(path)) return k == null ? null : k.GetValue(name); } catch (Exception) { return null; }
        }

        static void SetValue(string path, string name, object value, RegistryValueKind kind)
        {
            try { using (RegistryKey k = Registry.CurrentUser.CreateSubKey(path)) k.SetValue(name, value, kind); }
            catch (Exception ex) { Note("Реестр " + path + "\\" + name + ": " + ex.Message); }
        }

        static void DeleteValue(string path, string name)
        {
            try { using (RegistryKey k = Registry.CurrentUser.OpenSubKey(path, true)) if (k != null) k.DeleteValue(name, false); } catch (Exception) { }
        }

        static void DeleteKey(string path)
        {
            try { Registry.CurrentUser.DeleteSubKeyTree(path, false); } catch (Exception) { }
        }

        static void Note(string text) { log.AppendLine(text); }

        static void SaveLog()
        {
            try { File.WriteAllText(buildLog, log.ToString(), new UTF8Encoding(true)); } catch (Exception) { }
        }

        const uint MB_ICONERROR = 0x10, MB_ICONINFORMATION = 0x40, MB_TOPMOST = 0x40000, MB_SETFOREGROUND = 0x10000;

        static void Show(string text, uint icon)
        {
            if (quiet) return;
            MessageBoxW(IntPtr.Zero, text, AppName, icon | MB_TOPMOST | MB_SETFOREGROUND);
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct StartupInfo
        {
            public int cb;
            public string lpReserved, lpDesktop, lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2;
            public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct ProcessInformation
        {
            public IntPtr hProcess, hThread;
            public int dwProcessId, dwThreadId;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool CreateProcessW(string applicationName, StringBuilder commandLine, IntPtr processAttributes, IntPtr threadAttributes,
                                          bool inheritHandles, uint creationFlags, IntPtr environment, string currentDirectory,
                                          ref StartupInfo startupInfo, out ProcessInformation processInformation);

        [DllImport("kernel32.dll")]
        static extern bool CloseHandle(IntPtr handle);
    }
}
