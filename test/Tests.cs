using System;
using System.Drawing;
namespace AirPodsConnect
{
    static class TestMain
    {
        static int fails = 0, total = 0;
        static void Eq(string what, object a, object b)
        {
            total++;
            bool ok = Equals(a, b); if (!ok) fails++;
            if (!ok) Console.WriteLine("FAIL " + what + ": got [" + a + "] expected [" + b + "]");
        }
        // 27 байт: 07 19 01 <model lo> <model hi> <status> <batt> <chg|case> <lid> <color> 00 + 16 байт
        static byte[] Pkt(ushort model, byte status, byte batt, byte chgCase, byte lid)
        {
            byte[] d = new byte[27];
            d[0] = 0x07; d[1] = 0x19; d[2] = 0x01; d[3] = (byte)(model & 0xFF); d[4] = (byte)(model >> 8);
            d[5] = status; d[6] = batt; d[7] = chgCase; d[8] = lid; d[9] = 0x00;
            return d;
        }
        static VolumeGuard G(int memory, int ceiling)
        {
            VolumeGuard g = new VolumeGuard(); g.Memory = memory; g.Ceiling = ceiling; return g;
        }

        static PointF Center(RectangleF r) { return new PointF(r.Left + r.Width / 2, r.Top + r.Height / 2); }

        static byte[] Png(int w, int h)
        {
            using (Bitmap b = new Bitmap(w, h))
            using (Graphics g = Graphics.FromImage(b))
            using (System.IO.MemoryStream ms = new System.IO.MemoryStream())
            {
                g.Clear(Color.OrangeRed);
                b.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
                return ms.ToArray();
            }
        }

        static Bitmap Solid(int w, int h, Color c)
        {
            Bitmap b = new Bitmap(w, h);
            using (Graphics g = Graphics.FromImage(b)) g.Clear(c);
            return b;
        }

        static byte[] PngOf(Bitmap b)
        {
            using (System.IO.MemoryStream ms = new System.IO.MemoryStream()) { b.Save(ms, System.Drawing.Imaging.ImageFormat.Png); return ms.ToArray(); }
        }

        static BtDeviceInfo Dev(string name, ulong addr, uint cod, bool connected)
        {
            BtDeviceInfo d = new BtDeviceInfo(); d.Name = name; d.Address = addr; d.ClassOfDevice = cod; d.Connected = connected; return d;
        }

        static void DeviceTests(PodsReport a)
        {
            // класс устройства: AirPods 0x240418, Sony 0x240404 - аудио; мышь 0x002580 - нет
            Eq("cod airpods audio", Dev("x", 1, 0x240418, false).IsAudio, true);
            Eq("cod sony audio", Dev("x", 1, 0x240404, false).IsAudio, true);
            Eq("cod mouse not audio", Dev("x", 1, 0x002580, false).IsAudio, false);
            Eq("address hex", Dev("x", 0xB8F12A3C4D5EUL, 0, false).AddressHex, "B8F12A3C4D5E");

            // какие наушники имеются в виду
            System.Collections.Generic.List<BtDeviceInfo> list = new System.Collections.Generic.List<BtDeviceInfo>();
            list.Add(Dev("AirPods (Work)", 1, 0x240418, false));
            list.Add(Dev("AirPods Pro (Alex)", 2, 0x240418, true));
            list.Add(Dev("WH-1000XM4", 3, 0x240404, false));
            Eq("match exact", BluetoothDevices.Match(list, "WH-1000XM4").Address, (ulong)3);
            Eq("match exact case-insensitive", BluetoothDevices.Match(list, "airpods pro (alex)").Address, (ulong)2);
            Eq("match partial prefers connected", BluetoothDevices.Match(list, "AirPods").Address, (ulong)2);
            Eq("match none", BluetoothDevices.Match(list, "Galaxy Buds") == null && BluetoothDevices.Match(null, "x") == null, true);
            Eq("only choice: several, one connected", BluetoothDevices.OnlyChoice(list).Address, (ulong)2);
            System.Collections.Generic.List<BtDeviceInfo> one = new System.Collections.Generic.List<BtDeviceInfo>();
            one.Add(Dev("WH-1000XM4", 3, 0x240404, false));
            Eq("only choice: single paired", BluetoothDevices.OnlyChoice(one).Address, (ulong)3);
            one.Add(Dev("JBL Flip", 4, 0x240414, false));
            Eq("only choice: two, none connected", BluetoothDevices.OnlyChoice(one) == null && BluetoothDevices.OnlyChoice(null) == null, true);

            // производитель и модель из ID устройства Windows
            BtDetails det = new BtDetails();
            BluetoothDevices.ParseIds(@"BTHENUM\{0000110B-0000-1000-8000-00805F9B34FB}_VID&0001004C_PID&2027\7&2A3B4C5D&0&B8F12A3C4D5E_C00000000", det);
            Eq("ids apple", det.IsApple && det.Vendor == 0x004C && det.Product == 0x2027, true);
            Eq("ids model name", ApplePacket.ModelName((ushort)det.Product), "AirPods Pro 3");
            Eq("filterable models", ApplePacket.FilterableModel(0x2027) && ApplePacket.FilterableModel(0x2014) &&
                                    !ApplePacket.FilterableModel(0x201F) && !ApplePacket.FilterableModel(0x200B), true);
            BtDetails sony = new BtDetails();
            BluetoothDevices.ParseIds(@"BTHENUM\{0000110B-0000-1000-8000-00805F9B34FB}_VID&0001054C_PID&0D58\7&1&0&AABBCCDDEEFF_C00000000", sony);
            Eq("ids sony not apple", !sony.IsApple && sony.Vendor == 0x054C, true);
            BtDetails dev = new BtDetails();
            BluetoothDevices.ParseIds(@"BTHENUM\DEV_B8F12A3C4D5E\7&1&BLUETOOTHDEVICE_B8F12A3C4D5E", dev);
            Eq("ids device node has no vid", dev.Vendor, -1);
            Eq("apple by ids", BluetoothDevices.LooksApple(det, "Наушники Алекса"), true);
            Eq("not apple by ids even if named AirPods", BluetoothDevices.LooksApple(sony, "AirPods-like"), false);
            Eq("apple by name fallback", BluetoothDevices.LooksApple(null, "AirPods Pro (Alex)") && BluetoothDevices.LooksApple(new BtDetails(), "Powerbeats Pro"), true);
            Eq("other by name fallback", BluetoothDevices.LooksApple(null, "WH-1000XM4"), false);

            // своя память громкости у каждых наушников, для новых - общая из 4.0-4.5
            Eq("volume key", AudioMonitor.VolumeKey("Volume", "WH-1000XM4"), "Volume:WH-1000XM4");

            // трекер: модель из Windows отсекает другие модели AirPods
            PodsTracker tr = new PodsTracker(); tr.LinkedToPc = true; tr.ExpectedModel = 0x2014;
            bool lid;
            PodsReport other = a.Clone(); other.Model = 0x2027; other.Rssi = -40;
            Eq("expected model rejects other", tr.Offer(other, new DateTime(2026, 12, 2, 12, 0, 0, DateTimeKind.Utc), out lid) || tr.RejectedModel != 1, false);

            // одно кольцо для наушников других марок
            ViewState v = new ViewState(); v.Title = "WH-1000XM4"; v.Link = PcLink.Connected; v.AppleDevice = false; v.SingleBattery = 15;
            v.Derive();
            Eq("single lowest", v.Lowest, 15);
            Eq("single status", v.Status, "Подключены к этому ПК");
            Eq("single tone low", v.StatusTone, Tone.Bad);
            Eq("single tooltip", v.Tooltip(), "WH-1000XM4\nна ПК · 15%");
            ViewState off = new ViewState(); off.Link = PcLink.Disconnected; off.AppleDevice = false; off.BleAvailable = false; off.Derive();
            Eq("single not connected", off.Status, "Не подключены к ПК");
            using (Bitmap bmp = new Bitmap(Painter.LogicalWidth, Painter.LogicalHeight))
            using (Graphics g = Graphics.FromImage(bmp))
            {
                TrayApp.FillVolume(v, new AudioState(), true, -1, -1);
                FlyoutHit h = Painter.DrawFlyout(g, bmp.Size, v, Theme.Create(true, Color.CornflowerBlue), 1f, 0, false, true);
                Eq("single panel draws", h.Primary.Width > 0, true);
            }
        }

        // Подать состояние столько раз, сколько нужно для подтверждения.
        static EarActions Ear(EarGuard g, bool l, bool r, bool playing, bool speakers, DateTime t)
        {
            EarActions a = EarActions.None;
            for (int i = 0; i < EarGuard.ConfirmReports; i++) a |= g.Offer(l, r, playing, speakers, t.AddMilliseconds(i * 500));
            return a;
        }

        static void EarTests(PodsReport a)
        {
            DateTime t = new DateTime(2026, 12, 2, 10, 0, 0, DateTimeKind.Utc);
            EarGuard g = new EarGuard();
            Eq("ear first packet waits", g.Offer(true, true, true, false, t) == EarActions.None && !g.Known, true);
            Eq("ear first observation: no action", g.Offer(true, true, true, false, t) == EarActions.None && g.Count == 2, true);
            // дребезг: один пакет «вынут» между «в ухе» ничего не делает
            Eq("ear glitch ignored", g.Offer(true, false, true, false, t) | g.Offer(true, true, true, false, t) | g.Offer(true, false, true, false, t), EarActions.None);
            Eq("ear glitch keeps state", g.Count, 2);
            // вынули правый - пауза; вернули - продолжить
            Eq("ear right out: pause", Ear(g, true, false, true, false, t), EarActions.Pause);
            Eq("ear paused sides", g.PausedByUs && g.OutSides == 2, true);
            Eq("ear right back: resume", Ear(g, true, true, false, false, t.AddSeconds(20)), EarActions.Resume);
            Eq("ear resumed clears", g.PausedByUs || g.OutSides != 0, false);
            // музыка не играла - ничего не делаем и потом сами не включаем
            Eq("ear out while silent", Ear(g, false, true, false, false, t), EarActions.None);
            Eq("ear back while silent", Ear(g, true, true, false, false, t), EarActions.None);
            // звук идёт не в наушники (playingHere = false) - тоже не трогаем
            // сняли оба сразу: пауза и колонки; надели - звук обратно, музыка сама не включается
            Eq("ear both out", Ear(g, false, false, true, false, t), EarActions.Pause | EarActions.ToSpeakers);
            Eq("ear both out sides", g.OutSides, 3);
            Eq("ear both back", Ear(g, true, true, false, true, t.AddSeconds(60)), EarActions.ToHeadphones);
            Eq("ear both back: no auto resume", g.PausedByUs, false);
            // по одному: правый (пауза), потом левый (колонки), потом вернули один (звук обратно, без музыки), потом второй
            Eq("ear step 1", Ear(g, true, false, true, false, t), EarActions.Pause);
            Eq("ear step 2", Ear(g, false, false, false, false, t), EarActions.ToSpeakers);
            Eq("ear step 2 sides", g.PausedByUs && g.OutSides == 3, true);
            Eq("ear step 3", Ear(g, true, false, false, true, t), EarActions.ToHeadphones);
            Eq("ear step 4", Ear(g, true, true, false, false, t), EarActions.None);
            // вынули, а музыку включили сами - датчик её больше не трогает
            Ear(g, true, false, true, false, t);
            g.NoteMedia(true, t.AddSeconds(1));
            Eq("ear grace: still ours", g.PausedByUs, true);
            g.NoteMedia(true, t.AddSeconds(5));
            Eq("ear manual play wins", g.PausedByUs, false);
            Eq("ear back after manual play", Ear(g, true, true, true, false, t), EarActions.None);
            // поменяли наушник на другой (счёт тот же)
            Ear(g, true, false, true, false, t);
            Eq("ear swap side", Ear(g, false, true, false, false, t) == EarActions.None && g.OutSides == 1, true);
            Eq("ear swap back both", Ear(g, true, true, false, false, t), EarActions.Resume);
            // выключатели в меню
            g.PauseEnabled = false;
            Eq("ear pause off: only speakers", Ear(g, false, false, true, false, t), EarActions.ToSpeakers);
            Eq("ear pause off: back", Ear(g, true, true, true, true, t), EarActions.ToHeadphones);
            g.PauseEnabled = true; g.SpeakersEnabled = false;
            Eq("ear speakers off: only pause", Ear(g, false, false, true, false, t), EarActions.Pause);
            Eq("ear speakers off: back, no resume", Ear(g, true, true, false, false, t), EarActions.None);
            // после перезапуска: звук остался на колонках, наушники надеты - вернуть
            g.Reset();
            Eq("ear reset unknown", g.Known, false);
            Eq("ear startup on speakers, in ears", Ear(g, true, true, false, true, t), EarActions.ToHeadphones);
            g.Reset();
            Eq("ear startup on speakers, out", Ear(g, false, false, false, true, t), EarActions.None);
            Eq("ear already on speakers: no repeat", Ear(g, false, false, false, true, t), EarActions.None);

            // чужие такие же наушники рядом: их пакеты (другой адрес) не считаются, пока наш адрес слышен
            EarGuard ga = new EarGuard();
            Eq("ear address first", ga.Accepts(0xA1, t), true);
            Eq("ear address same", ga.Accepts(0xA1, t.AddSeconds(1)), true);
            Eq("ear address stranger ignored", ga.Accepts(0xB2, t.AddSeconds(2)) || ga.Accepts(0xB2, t.AddSeconds(3)), false);
            Eq("ear address ours still heard", ga.Accepts(0xA1, t.AddSeconds(4)), true);
            Eq("ear address stranger again ignored", ga.Accepts(0xB2, t.AddSeconds(11)), false);     // 7 с после нашего
            Eq("ear address rotation after silence", ga.Accepts(0xC3, t.AddSeconds(13)), true);     // наш молчит 9 с - новый адрес
            Eq("ear address old one now foreign", ga.Accepts(0xA1, t.AddSeconds(14)), false);
            ga.Reset();
            Eq("ear address after reset", ga.Accepts(0xB2, t.AddSeconds(15)), true);
            // смена адреса сбрасывает неподтверждённое состояние: один пакет со старого адреса и один с нового не складываются
            EarGuard gb = new EarGuard();
            gb.Accepts(1, t); gb.Offer(true, true, true, false, t); gb.Offer(true, true, true, false, t);
            gb.Offer(false, true, true, false, t);
            gb.Accepts(2, t.AddSeconds(20));
            Eq("ear candidate not carried across addresses", gb.Offer(false, true, true, false, t.AddSeconds(20)), EarActions.None);
            Eq("ear confirmed on new address", gb.Offer(false, true, true, false, t.AddSeconds(21)), EarActions.Pause);

            // от пакета до решения: пакеты AirPods Pro 3 от левого и от правого наушника (биты «в ухе» читаются с учётом стороны)
            EarGuard gp = new EarGuard();
            EarActions seen = EarActions.None;
            byte[][] feed =
            {
                Pkt(0x2027, 0x2A, 0x78, 0x05, 0x08), Pkt(0x2027, 0x0A, 0x87, 0x05, 0x08),   // оба в ушах: от левого, от правого
                Pkt(0x2027, 0x22, 0x78, 0x05, 0x08), Pkt(0x2027, 0x08, 0x87, 0x05, 0x08),   // правый вынут: от левого, от правого
            };
            foreach (byte[] raw in feed)
            {
                PodsReport pr = ApplePacket.Parse(raw);
                seen |= gp.Offer(pr.LeftInEar, pr.RightInEar, true, false, t);
            }
            Eq("ear from packets: right out pauses", seen + "|" + gp.Left + "|" + gp.Right, "Pause|True|False");
            PodsReport none = ApplePacket.Parse(Pkt(0x2027, 0x20, 0x78, 0x05, 0x08));
            seen = gp.Offer(none.LeftInEar, none.RightInEar, false, false, t) | gp.Offer(none.LeftInEar, none.RightInEar, false, false, t);
            Eq("ear from packets: both out to speakers", seen + "|" + gp.Count, "ToSpeakers|0");

            // панель: строка состояния, подсказка, подписи под кольцами
            ViewState v = new ViewState(); v.Link = PcLink.Connected; v.Pods = a.Clone(); v.Fresh = true; v.AgeSeconds = 1; v.EarKnown = true;
            v.Derive();
            Eq("view normal", v.Status + "|" + v.EarHint(), "Подключены к этому ПК|");
            Eq("view tags in ear", v.EarTag(true) + "|" + v.EarTag(false), "1|1");
            v.Pods.RightInEar = false; v.EarPausedSides = 2; v.Derive();
            Eq("view paused right", v.Status, "Пауза — вынут правый наушник");
            Eq("view paused tone", v.StatusTone, Tone.Warn);
            Eq("view paused hint", v.EarHint(), "Вставьте наушник — музыка продолжится сама");
            Eq("view tag out", v.EarTag(false), 2);
            Eq("view paused tooltip", v.Tooltip().Contains("на ПК, пауза"), true);
            v.EarPausedSides = 1; v.Derive();
            Eq("view paused left", v.Status, "Пауза — вынут левый наушник");
            v.Pods.LeftInEar = false; v.EarPausedSides = 3; v.OnSpeakers = true; v.Derive();
            Eq("view speakers", v.Status + "|" + v.StatusTone, "Сняты — звук идёт на колонки ПК|Info");
            Eq("view speakers hint", v.EarHint(), "Наденьте наушники — звук вернётся в них");
            v.OnSpeakers = false; v.Derive();
            Eq("view both out, no speakers", v.Status + "|" + v.EarHint(), "Пауза — наушники сняты|Наденьте наушники и включите музыку кнопкой ▶");
            v.Pods.RightCharging = true; v.Pods.RightInCase = true;
            Eq("view tag in case", v.EarTag(false), 3);
            v.EarKnown = false;
            Eq("view no tags when stale", v.EarTag(true), 0);
            v.Link = PcLink.Disconnected; v.Derive();
            Eq("view no hint when not on pc", v.EarHint(), null);
            using (Bitmap bmp = new Bitmap(Painter.LogicalWidth, Painter.LogicalHeight))
            using (Graphics gr = Graphics.FromImage(bmp))
            {
                v.Link = PcLink.Connected; v.EarKnown = true; v.EarPausedSides = 2; v.Pods = a.Clone(); v.Pods.RightInEar = false; v.Derive();
                TrayApp.FillVolume(v, new AudioState(), true, -1, -1);
                FlyoutHit h = Painter.DrawFlyout(gr, bmp.Size, v, Theme.Create(true, Color.Orchid), 1f, 0, false, true);
                Eq("view panel with tags draws", h.Primary.Bottom < Painter.FooterY && Painter.FooterY + 18 <= Painter.LogicalHeight, true);
                Eq("view tags above media row", 66 + 60 + 21 + Painter.EarTagH + 2 <= Painter.MediaY, true);
            }

            // значок с процентом: помещается при любом масштабе, рисуется только когда подключены
            foreach (int size in new int[] { 16, 20, 24, 32, 40, 48 })
                foreach (int value in new int[] { 5, 70, 100 })
                {
                    int cell, gap, width;
                    Painter.PercentLayout(size, value, out cell, out gap, out width);
                    Eq("icon " + value + "% fits " + size, width <= size && cell * 7 <= size && cell >= 2, true);
                }
            Theme dark = Theme.Create(true, Color.Orchid);
            ViewState ic = new ViewState(); ic.Link = PcLink.Connected; ic.Pods = a.Clone(); ic.Fresh = true; ic.AgeSeconds = 1; ic.IconPercent = true; ic.Derive();
            ViewState ring = new ViewState(); ring.Link = PcLink.Connected; ring.Pods = a.Clone(); ring.Fresh = true; ring.AgeSeconds = 1; ring.Derive();
            Eq("icon key differs", Painter.IconKey(ic, dark, 16) != Painter.IconKey(ring, dark, 16), true);
            using (Bitmap b1 = Painter.TrayBitmap(16, ic, dark))
            using (Bitmap b2 = Painter.TrayBitmap(16, ring, dark))
            {
                int white = 0, differ = 0;
                for (int y = 0; y < 16; y++)
                    for (int x = 0; x < 16; x++)
                    {
                        Color c = b1.GetPixel(x, y);
                        if (c.A == 255 && c.R == 255 && c.G == 255 && c.B == 255) white++;
                        if (c.ToArgb() != b2.GetPixel(x, y).ToArgb()) differ++;
                    }
                Eq("icon digits are crisp white", white > 30, true);        // «70»: 7 и 0 из клеток 2x2
                Eq("icon percent differs from ring", differ > 40, true);
            }
            ic.Link = PcLink.Disconnected; ic.Derive();
            ring.Link = PcLink.Disconnected; ring.Derive();
            using (Bitmap b1 = Painter.TrayBitmap(16, ic, dark))
            using (Bitmap b2 = Painter.TrayBitmap(16, ring, dark))
            {
                bool same = true;
                for (int y = 0; y < 16; y++) for (int x = 0; x < 16; x++) if (b1.GetPixel(x, y).ToArgb() != b2.GetPixel(x, y).ToArgb()) same = false;
                Eq("icon not connected: as before", same, true);
            }

            // состояние звука: изменение новых полей публикуется
            AudioState s1 = new AudioState(), s2 = new AudioState();
            Eq("audio same", s1.SameAs(s2), true);
            s2.OnSpeakers = true;
            Eq("audio speakers differs", s1.SameAs(s2), false);
            s2.OnSpeakers = false; s2.OursDefault = true;
            Eq("audio default differs", s1.SameAs(s2), false);
            AudioSnapshot snap = new AudioSnapshot();
            EndpointVolume e1 = new EndpointVolume(); e1.Id = "a";
            snap.Endpoints.Add(e1);
            Eq("snapshot default not ours", snap.OursDefault, false);
            e1.IsDefault = true;
            Eq("snapshot default ours", snap.OursDefault, true);
        }

        static void TimelineTests()
        {
            DateTime now = new DateTime(2026, 12, 2, 12, 0, 0, DateTimeKind.Utc);
            MediaInfo m = new MediaInfo(); m.HasSession = m.HasTimeline = true;
            m.Duration = TimeSpan.FromSeconds(225); m.Position = TimeSpan.FromSeconds(83); m.PositionUtc = now;
            m.Playing = true;
            Eq("tl now", MediaInfo.FormatTime(m.PositionAt(now)), "1:23");
            Eq("tl +10 s playing", MediaInfo.FormatTime(m.PositionAt(now.AddSeconds(10))), "1:33");
            m.Rate = 2;
            Eq("tl x2", MediaInfo.FormatTime(m.PositionAt(now.AddSeconds(10))), "1:43");
            m.Rate = 1; m.Playing = false;
            Eq("tl paused stays", MediaInfo.FormatTime(m.PositionAt(now.AddMinutes(5))), "1:23");
            m.Playing = true;
            Eq("tl clamp at end", MediaInfo.FormatTime(m.PositionAt(now.AddHours(1))), "3:45");
            Eq("tl fraction", Math.Abs(m.FractionAt(now) - 83.0 / 225) < 1e-9, true);
            Eq("tl format", MediaInfo.FormatTime(TimeSpan.FromSeconds(7)) + "|" + MediaInfo.FormatTime(TimeSpan.FromSeconds(3723)) + "|" + MediaInfo.FormatTime(TimeSpan.FromSeconds(-5)), "0:07|1:02:03|0:00");
            MediaInfo none = new MediaInfo();
            Eq("tl none", none.FractionAt(now) == 0 && none.PositionAt(now) == TimeSpan.Zero, true);

            // плеер (заглушка): Chrome сначала даёт свой значок, потом настоящую обложку того же трека
            Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager mgr = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager.Instance;
            Windows.Media.Control.GlobalSystemMediaTransportControlsSession yandex = new Windows.Media.Control.GlobalSystemMediaTransportControlsSession();
            yandex.SourceAppUserModelId = "Chrome";
            yandex.Props.Title = "Looks Rich"; yandex.Props.Artist = "Trap House Mafia";
            WinRtFakes.FakeStreamRef chromeIcon = new WinRtFakes.FakeStreamRef(); chromeIcon.Stream.Bytes = PngOf(Solid(64, 64, Color.Blue));
            yandex.Props.Thumbnail = chromeIcon;
            yandex.Info.PlaybackStatus = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            yandex.Info.Controls = new Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackControls();
            yandex.Info.Controls.IsPlayPauseToggleEnabled = yandex.Info.Controls.IsPlaybackPositionEnabled = true;
            yandex.Timeline.EndTime = TimeSpan.FromSeconds(200); yandex.Timeline.Position = TimeSpan.FromSeconds(50);
            yandex.Timeline.LastUpdatedTime = DateTimeOffset.UtcNow;
            mgr.Current = yandex;
            System.Collections.Generic.List<MediaInfo> got = new System.Collections.Generic.List<MediaInfo>();
            MediaController mc = new MediaController();
            mc.Changed += delegate(MediaInfo i) { got.Add(i); };
            mc.Start();
            MediaInfo last = got[got.Count - 1];
            Eq("cv first = chrome icon", last.Artwork != null && last.Artwork.GetPixel(10, 10).ToArgb() == Color.Blue.ToArgb(), true);
            Eq("tl read", last.HasTimeline && last.Duration == TimeSpan.FromSeconds(200) && last.CanSeek, true);
            Eq("tl position", Math.Abs((last.PositionAt(DateTime.UtcNow) - TimeSpan.FromSeconds(50)).TotalSeconds) < 2, true);
            WinRtFakes.FakeStreamRef album = new WinRtFakes.FakeStreamRef(); album.Stream.Bytes = PngOf(Solid(300, 300, Color.Red));
            yandex.Props.Thumbnail = album;
            yandex.RaiseProps();                                    // тот же трек, новая обложка
            last = got[got.Count - 1];
            Eq("cv real cover replaces icon", last.Artwork != null && last.Artwork.GetPixel(10, 10).ToArgb() == Color.Red.ToArgb(), true);
            yandex.RaisePlayback();                                 // пауза/игра: обложку не перезагружаем
            last = got[got.Count - 1];
            Eq("cv kept on playback change", last.Artwork != null && last.Artwork.GetPixel(10, 10).ToArgb() == Color.Red.ToArgb(), true);

            // перемотка и событие позиции
            yandex.Timeline.Position = TimeSpan.FromSeconds(120); yandex.Timeline.LastUpdatedTime = DateTimeOffset.UtcNow;
            yandex.RaiseTimeline();
            last = got[got.Count - 1];
            Eq("tl event updates", Math.Abs((last.PositionAt(DateTime.UtcNow) - TimeSpan.FromSeconds(120)).TotalSeconds) < 2 && last.Title == "Looks Rich", true);
            mc.Seek(TimeSpan.FromSeconds(30));
            Eq("tl seek ticks", yandex.LastSeek, TimeSpan.FromSeconds(30).Ticks);
            yandex.Timeline.EndTime = TimeSpan.Zero; yandex.RaiseTimeline();      // поток без длительности (радио)
            last = got[got.Count - 1];
            Eq("tl live stream no timeline", !last.HasTimeline && !last.CanSeek, true);
            mc.Dispose();
            mgr.Current = null;

            // панель: строка хода трека
            ViewState v = new ViewState(); v.Link = PcLink.Connected;
            MediaInfo pm = new MediaInfo(); pm.Available = pm.HasSession = pm.HasTimeline = pm.CanSeek = true; pm.AppId = "Chrome";
            pm.Duration = TimeSpan.FromSeconds(200); pm.Position = TimeSpan.FromSeconds(50); pm.PositionUtc = DateTime.UtcNow;
            v.Media = pm;
            TrayApp.FillVolume(v, new AudioState(), true, -1, -1);
            foreach (float k in new float[] { 1f, 1.5f })
            {
                Size size = new Size((int)Math.Round(Painter.LogicalWidth * k), (int)Math.Round(Painter.LogicalHeight * k));
                using (Bitmap bmp = new Bitmap(size.Width, size.Height))
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    FlyoutHit h = Painter.DrawFlyout(g, size, v, Theme.Create(true, Color.CornflowerBlue), k, 0, false, true, -1);
                    string sk = " @" + k;
                    Eq("pr below media row" + sk, h.Progress.Top >= h.MediaOpen.Bottom && h.Progress.Top >= h.MediaPlay.Bottom, true);
                    Eq("pr above volume" + sk, h.Progress.Bottom <= h.Slider.Top - 18 * k, true);
                    Eq("pr hit" + sk, h.Test(Center(h.ProgressTrack)), FlyoutHit.MediaSeek);
                    Eq("pr middle = 0.5" + sk, Math.Abs(h.ProgressAt(h.ProgressTrack.Left + h.ProgressTrack.Width / 2) - 0.5) < 1e-6, true);
                    Eq("pr clamp" + sk, h.ProgressAt(h.ProgressTrack.Left - 50) == 0 && h.ProgressAt(h.ProgressTrack.Right + 50) == 1, true);
                    Eq("pr inside" + sk, new RectangleF(0, 0, size.Width, size.Height).Contains(h.Progress), true);
                }
            }
            pm.CanSeek = false;
            using (Bitmap bmp = new Bitmap(Painter.LogicalWidth, Painter.LogicalHeight))
            using (Graphics g = Graphics.FromImage(bmp))
            {
                FlyoutHit h = Painter.DrawFlyout(g, bmp.Size, v, Theme.Create(false, Color.Purple), 1f, 0, false, false);
                Eq("pr no seek -> not clickable", h.Test(Center(h.ProgressTrack)), FlyoutHit.None);
            }
        }

        static void MediaTests()
        {
            // названия программ
            Eq("app spotify", MediaInfo.AppName("Spotify.exe"), "Spotify");
            Eq("app edge", MediaInfo.AppName("MSEdge"), "Edge");
            Eq("app chrome", MediaInfo.AppName("Chrome"), "Chrome");
            Eq("app media player", MediaInfo.AppName("Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic"), "Медиаплеер");
            Eq("app firefox hash", MediaInfo.AppName("308046B0AF4A39CB"), "Браузер");
            Eq("app yandex music", MediaInfo.AppName("Yandex.Music_vfvw9svesycw6!App"), "Яндекс Музыка");
            Eq("app unknown exe", MediaInfo.AppName(@"C:\Program Files\foobar2000\foobar2000.exe"), "Foobar2000");
            Eq("app store app", MediaInfo.AppName("Contoso.Player_abc123!App"), "Player");
            Eq("app empty", MediaInfo.AppName(null) == null && MediaInfo.AppName("") == null, true);

            // строки панели
            MediaInfo m = new MediaInfo();
            Eq("line no api", m.Line1() + " / " + m.Line2(), "Музыка и видео / Как медиаклавиши");
            m.Available = true;
            Eq("line nothing", m.Line1() + " / " + m.Line2(), "Ничего не играет / Включите музыку");
            m.HasSession = true; m.App = "Spotify"; m.Title = "Song"; m.Artist = "Artist";
            Eq("line full", m.Line1() + " / " + m.Line2(), "Song / Artist · Spotify");
            m.Artist = null;
            Eq("line no artist", m.Line1() + " / " + m.Line2(), "Song / Spotify");
            m.Title = null; m.Artist = "Artist";
            Eq("line no title", m.Line1() + " / " + m.Line2(), "Spotify / Artist");

            // обложка
            Bitmap art = MediaInfo.DecodeArtwork(Png(300, 300));
            Eq("art decoded 96", art != null && art.Width == 96 && art.Height == 96, true);
            Bitmap wide = MediaInfo.DecodeArtwork(Png(320, 180));
            Eq("art 16:9 short side 96", wide != null && wide.Height == 96 && wide.Width == 171, true);
            Eq("art garbage", MediaInfo.DecodeArtwork(new byte[] { 1, 2, 3 }) == null && MediaInfo.DecodeArtwork(null) == null, true);
            RectangleF cr = Painter.CoverRect(new RectangleF(0, 0, 40, 40), 171, 96);
            Eq("cover crop fills", cr.Height == 40 && cr.Width > 40 && Math.Abs(cr.X + cr.Width / 2 - 20) < 0.01, true);

            // плеер Windows (заглушка API): подписка, смена плеера, команды, обложка
            Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager mgr = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager.Instance;
            Windows.Media.Control.GlobalSystemMediaTransportControlsSession spotify = new Windows.Media.Control.GlobalSystemMediaTransportControlsSession();
            spotify.SourceAppUserModelId = "Spotify.exe";
            spotify.Props.Title = "Song"; spotify.Props.Artist = "Artist";
            WinRtFakes.FakeStreamRef cover = new WinRtFakes.FakeStreamRef(); cover.Stream.Bytes = Png(300, 300);
            spotify.Props.Thumbnail = cover;
            spotify.Info.PlaybackStatus = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            spotify.Info.Controls = new Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackControls();
            spotify.Info.Controls.IsPlayPauseToggleEnabled = spotify.Info.Controls.IsNextEnabled = spotify.Info.Controls.IsPreviousEnabled = true;
            mgr.Current = spotify;
            System.Collections.Generic.List<MediaInfo> got = new System.Collections.Generic.List<MediaInfo>();
            MediaController mc = new MediaController();
            mc.Changed += delegate(MediaInfo i) { got.Add(i); };
            mc.Start();
            MediaInfo last = got[got.Count - 1];
            Eq("mc published", last.Available && last.HasSession && last.App == "Spotify" && last.Title == "Song" && last.Artist == "Artist" && last.Playing, true);
            Eq("mc app id kept", last.AppId, "Spotify.exe");
            Eq("mc artwork loaded", last.Artwork != null && last.Artwork.Width == 96, true);
            Eq("mc stream closed", cover.Stream.Disposed, true);
            Eq("mc subscribed to session", spotify.Subscribers, 3);
            Eq("mc subscribed to manager", mgr.Subscribers, 2);
            Bitmap firstArt = last.Artwork;
            spotify.Info.PlaybackStatus = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused;
            spotify.RaisePlayback();
            last = got[got.Count - 1];
            Eq("mc paused", last.Playing, false);
            Eq("mc artwork reused", ReferenceEquals(last.Artwork, firstArt), true);
            bool ordered = true;
            for (int i = 1; i < got.Count; i++) if (got[i].Seq <= got[i - 1].Seq) ordered = false;
            Eq("mc seq increases", ordered, true);
            mc.TogglePlayPause(); mc.Next(); mc.Previous();
            Eq("mc commands to session", spotify.Toggles + "|" + spotify.Nexts + "|" + spotify.Prevs, "1|1|1");
            mc.Pause(); mc.Play(); mc.Pause();
            Eq("mc exact pause and play (no toggle)", spotify.Pauses + "|" + spotify.Plays + "|" + spotify.Toggles, "2|1|1");

            Windows.Media.Control.GlobalSystemMediaTransportControlsSession chrome = new Windows.Media.Control.GlobalSystemMediaTransportControlsSession();
            chrome.SourceAppUserModelId = "Chrome"; chrome.Props.Title = "Video";
            chrome.Info.PlaybackStatus = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            chrome.Info.Controls = new Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackControls();
            chrome.Info.Controls.IsPlayPauseToggleEnabled = true; chrome.Info.Controls.IsNextEnabled = false; chrome.Info.Controls.IsPreviousEnabled = false;
            mgr.Current = chrome; mgr.RaiseCurrent();
            last = got[got.Count - 1];
            Eq("mc switched player", last.App == "Chrome" && last.Title == "Video" && last.Artwork == null, true);
            Eq("mc next disabled by player", last.CanNext || last.CanPrevious, false);
            Eq("mc old session unsubscribed", spotify.Subscribers, 0);
            Eq("mc new session subscribed", chrome.Subscribers, 3);
            chrome.Accept = false; mc.Next();           // плеер отказал - уйдёт мультимедийная клавиша (здесь без Windows - просто без падения)
            Eq("mc refused command tried", chrome.Nexts, 1);

            mgr.Current = null; mgr.RaiseCurrent();
            last = got[got.Count - 1];
            Eq("mc nothing playing", last.Available && !last.HasSession && last.Line1() == "Ничего не играет", true);
            Eq("mc chrome unsubscribed", chrome.Subscribers, 0);
            mc.Dispose();
            Eq("mc manager unsubscribed", mgr.Subscribers, 0);
            int before = got.Count;
            mgr.RaiseCurrent();
            Eq("mc silent after dispose", got.Count, before);

            // открыть программу: какие процессы искать
            Eq("sw chrome", string.Join(",", AppSwitcher.ProcessNamesFor("Chrome")), "chrome");
            Eq("sw chrome pwa", string.Join(",", AppSwitcher.ProcessNamesFor("Chrome._crx_cinhimbnkkaeohfgghhklpknlkffjgod")), "chrome");
            Eq("sw edge", string.Join(",", AppSwitcher.ProcessNamesFor("MSEdge")), "msedge");
            Eq("sw firefox", string.Join(",", AppSwitcher.ProcessNamesFor("308046B0AF4A39CB")), "firefox");
            Eq("sw spotify", string.Join(",", AppSwitcher.ProcessNamesFor("Spotify.exe")), "Spotify");
            Eq("sw spotify store", string.Join(",", AppSwitcher.ProcessNamesFor("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify")), "Spotify");
            Eq("sw yandex browser", string.Join(",", AppSwitcher.ProcessNamesFor("Yandex")), "browser");
            Eq("sw exe path", string.Join(",", AppSwitcher.ProcessNamesFor(@"C:\Program Files\foobar2000\foobar2000.exe")), "foobar2000");
            Eq("sw store app", string.Join(",", AppSwitcher.ProcessNamesFor("Contoso.Player_abc123!App")), "Contoso.Player,Player");
            Eq("sw empty", AppSwitcher.ProcessNamesFor(null).Length, 0);

            // какое окно: с названием трека в заголовке, иначе самое верхнее
            System.Collections.Generic.List<AppSwitcher.Candidate> ws = new System.Collections.Generic.List<AppSwitcher.Candidate>();
            foreach (string wt in new string[] { "GitHub - Google Chrome", "Say Yeah - YouTube - Google Chrome", "Почта - Google Chrome" })
            {
                AppSwitcher.Candidate cw = new AppSwitcher.Candidate(); cw.Title = wt; ws.Add(cw);
            }
            Eq("sw window with track", AppSwitcher.Choose(ws, "Say Yeah", "Troyboi"), 1);
            Eq("sw case-insensitive", AppSwitcher.Choose(ws, "say yeah", null), 1);
            Eq("sw no match -> topmost", AppSwitcher.Choose(ws, "Другая песня", "Кто-то"), 0);
            ws[1].Cloaked = true;
            Eq("sw match beats other desktop", AppSwitcher.Choose(ws, "Say Yeah", null), 1);
            Eq("sw artist match", AppSwitcher.Choose(ws, null, "GitHub"), 0);
            Eq("sw none", AppSwitcher.Choose(new System.Collections.Generic.List<AppSwitcher.Candidate>(), "x", "y"), -1);

            // панель: кнопки плеера
            ViewState v = new ViewState(); v.Link = PcLink.Connected;
            MediaInfo playing = new MediaInfo(); playing.Available = playing.HasSession = true; playing.Title = "Song"; playing.CanNext = false;
            v.Media = playing;
            TrayApp.FillVolume(v, new AudioState(), true, -1, -1);
            using (Bitmap bmp = new Bitmap(Painter.LogicalWidth, Painter.LogicalHeight))
            using (Graphics g = Graphics.FromImage(bmp))
            {
                FlyoutHit h = Painter.DrawFlyout(g, bmp.Size, v, Theme.Create(true, Color.CornflowerBlue), 1f, 0, false, true);
                Eq("p next disabled", h.Test(Center(h.MediaNext)), FlyoutHit.None);
                Eq("p play enabled", h.Test(Center(h.MediaPlay)), FlyoutHit.MediaPlayPause);
                Eq("p open needs app id", h.MediaOpenEnabled, false);
                playing.AppId = "Chrome";
                h = Painter.DrawFlyout(g, bmp.Size, v, Theme.Create(true, Color.CornflowerBlue), 1f, FlyoutHit.MediaOpenApp, false, true);
                Eq("p open cover", h.Test(new PointF(h.MediaOpen.Left + 20, h.MediaOpen.Top + 20)), FlyoutHit.MediaOpenApp);
                Eq("p open title", h.Test(new PointF(h.MediaOpen.Right - 10, h.MediaOpen.Top + 10)), FlyoutHit.MediaOpenApp);
                Eq("p open does not cover buttons", h.MediaOpen.Right <= h.MediaPrev.Left, true);
                Eq("p open above volume", h.MediaOpen.Bottom <= h.Slider.Top, true);
                v.Media = new MediaInfo();             // без плеера кнопки работают как клавиши
                h = Painter.DrawFlyout(g, bmp.Size, v, Theme.Create(true, Color.CornflowerBlue), 1f, 0, false, true);
                Eq("p keys mode all enabled", h.MediaPrevEnabled && h.MediaPlayEnabled && h.MediaNextEnabled, true);
                Eq("p nothing to open", h.MediaOpenEnabled, false);
                v.Media = null;
                h = Painter.DrawFlyout(g, bmp.Size, v, Theme.Create(true, Color.CornflowerBlue), 1f, 0, false, true);
                Eq("p null media ok", h.MediaPlayEnabled, true);
            }
        }

        static void VolumeTests(DateTime t0)
        {
            // 1. Запомнено 30%, наушники приходят со 100% и ещё раз «синхронизируют» 100% через секунду и через 5 с.
            VolumeGuard g = G(30, 30);
            Eq("v1 connect 100 -> set 30", g.Step(t0, 100, false), 30);
            Eq("v1 window active", g.InWindow(t0.AddSeconds(1)), true);
            Eq("v1 holds", g.Step(t0.AddSeconds(0.5), 30, false), -1);
            Eq("v1 sync jump in 3 s -> back to 30", g.Step(t0.AddSeconds(1.2), 100, false), 30);
            Eq("v1 quantized 33 ok", g.Step(t0.AddSeconds(2.0), 33, false), -1);
            Eq("v1 late sync jump at 5 s -> 30", g.Step(t0.AddSeconds(5), 100, false), 30);
            Eq("v1 user +2 at 6 s kept", g.Step(t0.AddSeconds(6), 32, false), -1);
            Eq("v1 user +2 at 7 s kept", g.Step(t0.AddSeconds(7), 34, false), -1);
            Eq("v1 memory untouched inside window", g.Memory, 30);
            Eq("v1 after window no set", g.Step(t0.AddSeconds(11), 40, false), -1);
            Eq("v1 user level remembered", g.Memory, 40); Eq("v1 memory flagged", g.MemoryChanged, true);
            g.MemoryChanged = false;
            Eq("v1 window over", g.InWindow(t0.AddSeconds(11)), false);
            Eq("v1 sudden jump to 100 later: no set", g.Step(t0.AddSeconds(30), 100, false), -1);
            Eq("v1 sudden jump not remembered", g.Memory, 40);
            g.Step(t0.AddSeconds(32), 100, false);
            Eq("v1 steady 100 still not remembered", g.Memory, 40);
            g.Step(t0.AddSeconds(34), 96, false);
            Eq("v1 user moved it -> remembered", g.Memory, 96);
            g.Step(t0.AddSeconds(36), 50, false);
            Eq("v1 lowering remembered", g.Memory, 50);
            Eq("v1 disconnect", g.Step(t0.AddSeconds(40), -1, false), -1);
            Eq("v1 not present", g.Present, false);
            Eq("v1 reconnect at 100 -> 50", g.Step(t0.AddSeconds(100), 100, false), 50);

            // 2. Памяти нет: при подключении не громче 30%, потом запоминается.
            VolumeGuard n = G(-1, 30);
            Eq("v2 no memory, 80 -> ceiling 30", n.Step(t0, 80, false), 30);
            n.Step(t0.AddSeconds(11), 30, false);
            Eq("v2 remembered 30", n.Memory, 30);
            VolumeGuard q = G(-1, 30);
            Eq("v2 quiet 20 untouched", q.Step(t0, 20, false), -1);

            // 3. Запуск программы, когда наушники уже подключены и памяти нет: обычную громкость не трогаем.
            VolumeGuard st = G(-1, 30);
            Eq("v3 startup 45 untouched", st.Step(t0, 45, true), -1);
            st.Step(t0.AddSeconds(11), 45, true);
            Eq("v3 startup remembered 45", st.Memory, 45);
            Eq("v3 startup at 100 -> 30", G(-1, 30).Step(t0, 100, true), 30);
            Eq("v3 startup with memory -> memory", G(35, 30).Step(t0, 60, true), 35);

            // 4. Запомнено 50%, а наушники пришли тише - возвращаем 50.
            Eq("v4 raise to memory", G(50, 30).Step(t0, 20, false), 50);
            Eq("v4 equal -> nothing", G(50, 30).Step(t0, 51, false), -1);

            // 5. Восстановление выключено в меню.
            VolumeGuard off = G(30, 30); off.Enabled = false;
            Eq("v5 disabled: no set", off.Step(t0, 100, false), -1);
            Eq("v5 disabled: no hold", off.Step(t0.AddSeconds(1), 100, false), -1);

            // 6. Пользователь двигает ползунок панели в первые секунды - не мешаем.
            VolumeGuard u = G(30, 30);
            u.Step(t0, 100, false);
            u.UserSet(70);
            Eq("v6 user memory", u.Memory, 70);
            Eq("v6 user level kept", u.Step(t0.AddSeconds(1), 70, false), -1);
            Eq("v6 no fight with user", u.Step(t0.AddSeconds(2), 70, false), -1);

            // 7. Ползунок без подключения меняет память.
            VolumeGuard m = G(30, 30); m.SetMemory(25);
            Eq("v7 memory set offline", m.Memory, 25);
            Eq("v7 next connect uses it", m.Step(t0, 100, false), 25);

            Eq("clamp", VolumeGuard.Clamp(150) + "|" + VolumeGuard.Clamp(-5) + "|" + VolumeGuard.Clamp(42), "100|-1|42");
            Eq("percent", Audio.ToPercent(0.306f) + "|" + Audio.ToPercent(1.2f) + "|" + Audio.ToPercent(-0.1f), "31|100|0");
        }

        static void PanelTests(PodsReport a)
        {
            // что показывает ползунок
            ViewState on = new ViewState(); on.Link = PcLink.Connected;
            AudioState au = new AudioState(); au.Link = PcLink.Connected; au.Volume = 35; au.MemoryStereo = 35;
            TrayApp.FillVolume(on, au, true, -1, -1);
            Eq("p live", on.VolumeLive && on.VolumeEnabled && on.Volume == 35, true);
            Eq("p caption live", Painter.VolumeCaption(on), "Громкость"); Eq("p text live", Painter.VolumeText(on), "35%");
            au.Muted = true; TrayApp.FillVolume(on, au, true, -1, -1);
            Eq("p muted text", Painter.VolumeText(on), "Без звука");
            TrayApp.FillVolume(on, au, true, -1, 0);
            Eq("p pending unmute", on.Muted, false);
            au.Muted = false; au.Headset = true; TrayApp.FillVolume(on, au, true, 60, -1);
            Eq("p headset caption", Painter.VolumeCaption(on), "Громкость гарнитуры (звонок)"); Eq("p pending value", on.Volume, 60);

            ViewState offline = new ViewState(); offline.Link = PcLink.Disconnected;
            AudioState mem = new AudioState(); mem.MemoryStereo = 25;
            TrayApp.FillVolume(offline, mem, true, -1, -1);
            Eq("p offline memory", offline.Volume == 25 && !offline.VolumeLive && offline.VolumeEnabled, true);
            Eq("p offline caption", Painter.VolumeCaption(offline), "Громкость при подключении");
            TrayApp.FillVolume(offline, new AudioState(), true, -1, -1);
            Eq("p offline default 30", offline.Volume, 30);
            TrayApp.FillVolume(offline, mem, false, 40, -1);
            Eq("p restore off: disabled, pending ignored", !offline.VolumeEnabled && offline.Volume == 25, true);
            Eq("p restore off caption", Painter.VolumeCaption(offline), "Громкость (память выключена в меню)");
            ViewState unknown = new ViewState(); unknown.Link = PcLink.Connected;
            TrayApp.FillVolume(unknown, new AudioState(), true, -1, -1);
            Eq("p connected but unknown", !unknown.VolumeEnabled && Painter.VolumeText(unknown) == "—", true);

            // области панели: ползунок, кнопки и подписи не пересекаются, всё внутри окна (масштаб 100% и 150%)
            float[] scales = { 1f, 1.5f };
            foreach (float k in scales)
            {
                Size size = new Size((int)Math.Round(Painter.LogicalWidth * k), (int)Math.Round(Painter.LogicalHeight * k));
                using (Bitmap bmp = new Bitmap(size.Width, size.Height))
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    on.Link = PcLink.Connected; on.Pods = a; on.Fresh = true; on.AgeSeconds = 3; on.Derive();
                    FlyoutHit h = Painter.DrawFlyout(g, size, on, Theme.Create(true, Color.CornflowerBlue), k, 0, false, true);
                    RectangleF win = new RectangleF(0, 0, size.Width, size.Height);
                    string sk = " @" + k;
                    Eq("h slider inside" + sk, win.Contains(h.Slider), true);
                    Eq("h buttons inside" + sk, win.Contains(h.Primary) && win.Contains(h.Secondary), true);
                    Eq("h slider above buttons" + sk, h.Slider.Bottom <= h.Primary.Top, true);
                    Eq("h speaker left of track" + sk, h.Speaker.Right <= h.Track.Left, true);
                    Eq("h ring labels above media row" + sk, (66 + 60 + 5 + 16 + Painter.EarTagH) * k <= Painter.MediaY * k, true);
                    Eq("h media buttons above slider" + sk, h.MediaPlay.Bottom <= h.Slider.Top, true);
                    Eq("h media buttons inside" + sk, win.Contains(h.MediaPrev) && win.Contains(h.MediaNext), true);
                    Eq("h media buttons in a row" + sk, h.MediaPrev.Right <= h.MediaPlay.Left && h.MediaPlay.Right <= h.MediaNext.Left, true);
                    Eq("h test prev" + sk, h.Test(Center(h.MediaPrev)), FlyoutHit.MediaPrevious);
                    Eq("h test play" + sk, h.Test(Center(h.MediaPlay)), FlyoutHit.MediaPlayPause);
                    Eq("h test next" + sk, h.Test(Center(h.MediaNext)), FlyoutHit.MediaNextTrack);
                    Eq("h track middle = 50" + sk, h.LevelAt(h.Track.Left + h.Track.Width / 2), 50);
                    Eq("h left of track = 0" + sk, h.LevelAt(h.Track.Left - 30), 0);
                    Eq("h right of track = 100" + sk, h.LevelAt(h.Track.Right + 30), 100);
                    Eq("h test slider" + sk, h.Test(new PointF(h.Track.Left + 5, h.Track.Top + 1)), FlyoutHit.VolumeSlider);
                    Eq("h test speaker" + sk, h.Test(new PointF(h.Speaker.Left + h.Speaker.Width / 2, h.Speaker.Top + h.Speaker.Height / 2)), FlyoutHit.SpeakerIcon);
                    Eq("h test primary" + sk, h.Test(new PointF(h.Primary.Left + 4, h.Primary.Top + 4)), FlyoutHit.PrimaryButton);
                }
            }
            ViewState dis = new ViewState(); dis.Link = PcLink.Disconnected;
            TrayApp.FillVolume(dis, new AudioState(), false, -1, -1);
            using (Bitmap bmp = new Bitmap(400, 400))
            using (Graphics g = Graphics.FromImage(bmp))
            {
                FlyoutHit h = Painter.DrawFlyout(g, new Size(Painter.LogicalWidth, Painter.LogicalHeight), dis, Theme.Create(false, Color.Purple), 1f, 0, false, false);
                Eq("h disabled slider not clickable", h.Test(new PointF(h.Track.Left + 5, h.Track.Top + 1)), FlyoutHit.None);
                Eq("h speaker offline not clickable", h.SpeakerEnabled, false);
            }
        }

        // Пакеты как в журнале пользователя: AirPods Pro 3, наши в ушах, чужие лежат на столе (не в ушах и не в футляре).
        static PodsReport P(int l, int r, bool inEar, bool inCase, bool lid, int rssi, ulong addr)
        {
            PodsReport p = new PodsReport();
            p.Model = 0x2027; p.Left = l; p.Right = r; p.Case = -1; p.Rssi = rssi; p.Address = addr;
            p.LeftInEar = p.RightInEar = inEar; p.BothInCase = p.LeftInCase = p.RightInCase = inCase; p.LidOpen = lid;
            return p;
        }

        static void TrackerTests(DateTime t0)
        {
            bool lid;
            // 1. Случай пользователя: наши Л70 П60 в ушах, чужие Л80 П30 лежат рядом и бывают на 16 dB сильнее.
            PodsTracker u = new PodsTracker(); u.LinkedToPc = true;
            u.Offer(P(70, 60, true, false, false, -55, 0x3344), t0, out lid);
            u.Offer(P(70, 60, true, false, false, -55, 0x3344), t0.AddSeconds(3), out lid);
            Eq("u locked ours", u.Current != null && u.Current.Right == 60, true);
            bool taken = false;
            for (int i = 0; i < 480; i++)                                        // 2 минуты, пакет каждые 0,25 с
            {
                DateTime now = t0.AddSeconds(4 + i * 0.25);
                if (i % 2 == 0) u.Offer(P(70, 60, true, false, false, -66, 0x3344), now, out lid);
                else taken |= u.Offer(P(80, 30, false, false, false, -50, 0xBB92), now, out lid);
            }
            Eq("u lying stranger never taken", taken, false);
            Eq("u no switches", u.Switches, 0); Eq("u still R60", u.Current.Right, 60);
            Eq("u anchor = ours", u.Anchor != null && u.Anchor.Left == 70 && u.Anchor.Right == 60 && u.Anchor.Model == 0x2027, true);
            Eq("u anchor to save", u.AnchorChanged, true);

            // 2. Выбор при подключении: лежащие чужие сильнее, наши в ушах - выбираются наши.
            PodsTracker e = new PodsTracker(); e.LinkedToPc = true;
            e.Offer(P(80, 30, false, false, false, -50, 0xBB92), t0, out lid);
            e.Offer(P(70, 60, true, false, false, -62, 0x3344), t0.AddSeconds(1), out lid);
            e.Offer(P(80, 30, false, false, false, -50, 0xBB92), t0.AddSeconds(2), out lid);
            Eq("e election -> ours in ears", e.Offer(P(70, 60, true, false, false, -62, 0x3344), t0.AddSeconds(3), out lid) && e.Current.Right == 60, true);
            Eq("e last accepted is the elected one", e.LastAccepted.Address, (ulong)0x3344);

            // 3. Ошибка выбора исправляется: сначала слышны только чужие (лежат), потом наши - в ушах и намного ближе.
            PodsTracker w = new PodsTracker(); w.LinkedToPc = true;
            for (int i = 0; i <= 12; i++) w.Offer(P(80, 30, false, false, false, -70, 0xBB92), t0.AddSeconds(i * 0.25), out lid);
            Eq("w wrong lock first", w.Current != null && w.Current.Right == 30, true);
            DateTime fixedAt = DateTime.MinValue;
            for (int i = 0; i < 400 && fixedAt == DateTime.MinValue; i++)
            {
                DateTime now = t0.AddSeconds(4 + i * 0.25);
                w.Offer(P(80, 30, false, false, false, -70, 0xBB92), now, out lid);
                if (w.Offer(P(70, 60, true, false, false, -45, 0x3344), now.AddMilliseconds(100), out lid) && w.Current.Right == 60) fixedAt = now;
            }
            Eq("w switched to ours", fixedAt != DateTime.MinValue, true);
            Eq("w after ~45 s", fixedAt != DateTime.MinValue && (fixedAt - t0).TotalSeconds >= 45 + 4 && (fixedAt - t0).TotalSeconds < 60, true);
            Eq("w switch reason logged", w.LastSwitchReason != null && w.LastSwitchReason.Contains("в ушах"), true);
            Eq("w anchor follows ours", w.Anchor.Right, 60);

            // 4. Наши в ушах: чужие в ушах, даже на 15 dB ближе минуту подряд, не перехватывают.
            PodsTracker c = new PodsTracker(); c.LinkedToPc = true;
            c.Offer(P(70, 60, true, false, false, -60, 1), t0, out lid); c.Offer(P(70, 60, true, false, false, -60, 1), t0.AddSeconds(3), out lid);
            bool stolen = false;
            for (int i = 0; i < 300; i++)
            {
                DateTime now = t0.AddSeconds(4 + i * 0.25);
                c.Offer(P(70, 60, true, false, false, -60, 1), now, out lid);
                stolen |= c.Offer(P(90, 30, true, false, false, -45, 2), now.AddMilliseconds(100), out lid);
            }
            Eq("c worn ours never stolen", stolen, false);

            // 5. Без подключения: чужой футляр с невозможным для наших зарядом не принимается и окно не показывается.
            PodsAnchor anchor = new PodsAnchor(); anchor.Model = 0x2027; anchor.Left = 70; anchor.Right = 60; anchor.Utc = t0;
            PodsTracker n = new PodsTracker(); n.Anchor = anchor;
            bool popup = false, acc = false;
            for (int i = 0; i < 20; i++)
            {
                acc |= n.Offer(P(100, 100, false, true, true, -45, 9), t0.AddMinutes(5).AddSeconds(i * 0.5), out lid);
                popup |= lid;
            }
            Eq("n colleague case rejected", acc || popup, false);
            Eq("n counted implausible", n.RejectedImplausible > 0, true);
            n.Offer(P(80, 70, false, true, true, -45, 10), t0.AddMinutes(5).AddSeconds(20), out lid);
            Eq("n our case accepted", n.Offer(P(80, 70, false, true, true, -45, 10), t0.AddMinutes(5).AddSeconds(23), out lid), true);
            Eq("n our case popup", lid, true);
            Eq("n anchor not changed without link", n.Anchor.Left == 70 && !n.AnchorChanged, true);

            // 6. Правдоподобие заряда.
            Eq("pl drop 30 in 1 min - no", anchor.Allows(P(80, 30, false, false, false, -50, 1), t0.AddMinutes(1)), false);
            Eq("pl drop 30 in 2 h - yes", anchor.Allows(P(80, 30, false, false, false, -50, 1), t0.AddHours(2)), true);
            Eq("pl one step - yes", anchor.Allows(P(60, 60, true, false, false, -50, 1), t0.AddSeconds(5)), true);
            Eq("pl +40 charge in 5 min - no", anchor.Allows(P(70, 100, false, true, true, -50, 1), t0.AddMinutes(5)), false);
            Eq("pl +40 charge in 10 min - yes", anchor.Allows(P(70, 100, false, true, true, -50, 1), t0.AddMinutes(10)), true);
            Eq("pl unknown bud - yes", anchor.Allows(P(-1, 60, true, false, false, -50, 1), t0.AddSeconds(5)), true);
            PodsReport other = P(70, 60, true, false, false, -50, 1); other.Model = 0x201B;
            Eq("pl other model in 10 min - no", anchor.Allows(other, t0.AddMinutes(10)), false);
            Eq("pl other model after 31 min - yes", anchor.Allows(other, t0.AddMinutes(31)), true);

            // 7. Сохранение между запусками.
            PodsAnchor back = PodsAnchor.Parse(anchor.Serialize());
            Eq("anchor roundtrip", back != null && back.Model == 0x2027 && back.Left == 70 && back.Right == 60 && back.Utc == t0, true);
            Eq("anchor bad strings", PodsAnchor.Parse(null) == null && PodsAnchor.Parse("") == null && PodsAnchor.Parse("1;2") == null &&
                                     PodsAnchor.Parse("x;1;2;3") == null && PodsAnchor.Parse("8231;70;60;-5") == null, true);

            // 8. Подключены к ПК: наушники в закрытом футляре выбрать нельзя.
            PodsTracker z = new PodsTracker(); z.LinkedToPc = true;
            Eq("z closed case rejected", z.Offer(P(100, 100, false, true, false, -40, 5), t0, out lid), false);
            Eq("z counted", z.RejectedStranger, 1);
        }

        static int Main()
        {
            // --- разбор пакета
            PodsReport a = ApplePacket.Parse(Pkt(0x2014, 0x2A, 0x78, 0x05, 0x08));   // от левого, оба в ушах, Л8 П7, футляр 5, крышка закрыта
            Eq("A model", a.Model, (ushort)0x2014);
            Eq("A left", a.Left, 80); Eq("A right", a.Right, 70); Eq("A case", a.Case, 50);
            Eq("A L in ear", a.LeftInEar, true); Eq("A R in ear", a.RightInEar, true);
            Eq("A both in case", a.BothInCase, false); Eq("A lid open", a.LidOpen, false);
            Eq("A L in case", a.LeftInCase, false);
            Eq("A model name", ApplePacket.ModelName(a.Model), "AirPods Pro 2");

            PodsReport b = ApplePacket.Parse(Pkt(0x200E, 0x06, 0xA9, 0x74, 0x01));   // от правого, оба в футляре, заряжаются, крышка открыта
            Eq("B left (other nibble)", b.Left, 100); Eq("B right (curr nibble)", b.Right, 90); Eq("B case", b.Case, 40);
            Eq("B L charging", b.LeftCharging, true); Eq("B R charging", b.RightCharging, true); Eq("B case charging", b.CaseCharging, true);
            Eq("B both in case", b.BothInCase, true); Eq("B lid open", b.LidOpen, true);
            Eq("B L in ear (charging -> no)", b.LeftInEar, false); Eq("B L in case", b.LeftInCase, true);

            PodsReport c = ApplePacket.Parse(Pkt(0x2014, 0x22, 0xF6, 0x0F, 0x08));   // от левого, левый в ухе, правый неизвестен, футляр неизвестен
            Eq("C left", c.Left, 60); Eq("C right unknown", c.Right, -1); Eq("C case unknown", c.Case, -1);
            Eq("C L in ear", c.LeftInEar, true); Eq("C R in ear", c.RightInEar, false);

            PodsReport e = ApplePacket.Parse(Pkt(0x2014, 0x02, 0x37, 0x10, 0x08));   // от правого: curr=R=7, other=L=3; правый заряжается
            Eq("E left", e.Left, 30); Eq("E right", e.Right, 70); Eq("E R charging", e.RightCharging, true); Eq("E L charging", e.LeftCharging, false);
            Eq("E R in ear (charging)", e.RightInEar, false); Eq("E R in case", e.RightInCase, true);

            PodsReport max = ApplePacket.Parse(Pkt(0x200A, 0x22, 0xF5, 0x0F, 0x08));  // AirPods Max: одна батарея
            Eq("Max single L", max.Left, 50); Eq("Max single R", max.Right, 50); Eq("Max no case", max.Case, -1);

            Eq("short packet", ApplePacket.Parse(new byte[10]) == null, true);
            byte[] wrongType = Pkt(0x2014, 0, 0, 0, 0); wrongType[0] = 0x10;
            Eq("wrong type", ApplePacket.Parse(wrongType) == null, true);
            byte[] wrongLen = Pkt(0x2014, 0, 0, 0, 0); wrongLen[1] = 0x18;
            Eq("wrong length byte", ApplePacket.Parse(wrongLen) == null, true);

            // --- выбор своих AirPods
            DateTime t0 = new DateTime(2026, 12, 2, 9, 40, 0, DateTimeKind.Utc);
            bool lid;
            PodsReport mine = a.Clone(); mine.Rssi = -55; mine.Address = 0xAAAA;                    // Л80 П70 Ф50, в ушах
            PodsReport stranger = a.Clone(); stranger.Left = 90; stranger.Right = 30; stranger.Case = -1; stranger.Rssi = -62; stranger.Address = 0xDDDD;

            PodsTracker tr = new PodsTracker(); tr.LinkedToPc = true;
            Eq("first report starts election", tr.Offer(mine, t0, out lid), false);
            Eq("election done after 2.5 s", tr.Offer(mine, t0.AddSeconds(3), out lid), true);
            PodsReport far = a.Clone(); far.Rssi = -90; far.Address = 0xBBBB;
            Eq("reject far unknown", tr.Offer(far, t0.AddSeconds(4), out lid), false);
            PodsReport otherModel = a.Clone(); otherModel.Model = 0x200F; otherModel.Rssi = -50; otherModel.Address = 0xCCCC;
            Eq("reject other model while fresh", tr.Offer(otherModel, t0.AddSeconds(5), out lid), false);
            // ситуация пользователя: чужие AirPods (Л90 П30) шлют пакеты постоянно вперемешку с нашими
            bool anyAccepted = false;
            for (int i = 0; i < 30; i++)
            {
                anyAccepted |= tr.Offer(stranger, t0.AddSeconds(6 + i), out lid);
                tr.Offer(mine, t0.AddSeconds(6 + i), out lid);
            }
            Eq("stranger never accepted", anyAccepted, false);
            Eq("still mine L", tr.Current.Left, 80); Eq("still mine R", tr.Current.Right, 70); Eq("still mine case", tr.Current.Case, 50);
            PodsReport similarFar = a.Clone(); similarFar.Left = 90; similarFar.Rssi = -75; similarFar.Address = 0xEEEE;
            Eq("reject similar but much weaker new source", tr.Offer(similarFar, t0.AddSeconds(40), out lid), false);
            PodsReport mineOtherBud = a.Clone(); mineOtherBud.Rssi = -58; mineOtherBud.Address = 0xAAAB;
            Eq("accept our other bud", tr.Offer(mineOtherBud, t0.AddSeconds(41), out lid), true);
            PodsReport partialNew = c.Clone(); partialNew.Left = 80; partialNew.Rssi = -56; partialNew.Address = 0x1234;
            Eq("reject partial from new source", tr.Offer(partialNew, t0.AddSeconds(42), out lid), false);
            PodsReport closeOne = stranger.Clone(); closeOne.Rssi = -40; closeOne.Address = 0x7777;
            Eq("linked: much stronger stranger does not take over", tr.Offer(closeOne, t0.AddSeconds(43), out lid), false);
            Eq("still ours R", tr.Current.Right, 70); Eq("no switch", tr.Switches, 0); Eq("case kept", tr.Current.Case, 50);
            TrackerTests(t0);

            // голосование: чужие пришли первыми, наши ближе - выбраны наши
            PodsTracker el = new PodsTracker(); el.LinkedToPc = true;
            PodsReport s66 = stranger.Clone(); s66.Rssi = -66;
            el.Offer(s66, t0, out lid); el.Offer(mine, t0.AddSeconds(1), out lid); el.Offer(s66, t0.AddSeconds(2), out lid);
            Eq("election result accepted", el.Offer(mine, t0.AddSeconds(3), out lid), true);
            Eq("election picked ours L", el.Current.Left, 80); Eq("election picked ours R", el.Current.Right, 70);

            // не подключены к ПК: чужие в ушах не захватываются, свой футляр, открытый рядом, - захватывается
            PodsTracker nl = new PodsTracker();
            PodsReport nearStranger = stranger.Clone(); nearStranger.Rssi = -55;
            bool strangerLocked = false;
            for (int i = 0; i < 20; i++) strangerLocked |= nl.Offer(nearStranger, t0.AddSeconds(i), out lid);
            Eq("not linked: stranger in ears never locked", strangerLocked, false);
            Eq("not linked: counted as stranger", nl.RejectedStranger > 0, true);
            PodsReport myCase = b.Clone(); myCase.Rssi = -45; myCase.Address = 0x9999;           // оба в футляре, крышка открыта
            nl.Offer(myCase, t0.AddSeconds(30), out lid);
            Eq("case opened near PC -> locked", nl.Offer(myCase, t0.AddSeconds(33), out lid), true);
            Eq("case opened -> popup", lid, true);
            Eq("stranger still rejected after lock", nl.Offer(nearStranger, t0.AddSeconds(34), out lid), false);
            PodsReport far72 = a.Clone(); far72.Rssi = -72; far72.Address = 5;
            Eq("not linked: -72 too far", new PodsTracker().Offer(far72, t0, out lid), false);

            // подключение к ПК вызывает перевыбор: ранее выбранный чужой футляр заменяется нашими
            PodsTracker rl = new PodsTracker();
            PodsReport wrongCase = b.Clone(); wrongCase.Left = 30; wrongCase.Right = 30; wrongCase.Rssi = -60; wrongCase.Address = 0x4444;
            rl.Offer(wrongCase, t0, out lid); rl.Offer(wrongCase, t0.AddSeconds(3), out lid);
            Eq("wrong device locked first", rl.Current.Left, 30);
            rl.LinkedToPc = true;
            rl.Offer(mine, t0.AddSeconds(4), out lid); rl.Offer(wrongCase, t0.AddSeconds(5), out lid); rl.Offer(mine, t0.AddSeconds(6), out lid);
            Eq("re-election after link picked ours", rl.Offer(mine, t0.AddSeconds(7), out lid) && rl.Current.Left == 80, true);

            // сглаживание: одиночный выброс не меняет показание, подтверждённое изменение - меняет
            PodsTracker sm = new PodsTracker(); sm.LinkedToPc = true;
            PodsReport p1 = a.Clone(); p1.Rssi = -55; p1.Address = 1;
            sm.Offer(p1, t0, out lid); sm.Offer(p1, t0.AddSeconds(3), out lid); sm.Offer(p1, t0.AddSeconds(4), out lid); sm.Offer(p1, t0.AddSeconds(5), out lid);
            PodsReport glitch = p1.Clone(); glitch.Left = 90;
            sm.Offer(glitch, t0.AddSeconds(6), out lid); Eq("single glitch ignored", sm.Current.Left, 80);
            sm.Offer(glitch, t0.AddSeconds(7), out lid); Eq("confirmed change shown", sm.Current.Left, 90);

            // слияние и свежесть
            PodsTracker tr2 = new PodsTracker(); tr2.LinkedToPc = true;
            tr2.Offer(mine, t0, out lid); tr2.Offer(mine, t0.AddSeconds(3), out lid);
            PodsReport partial = c.Clone(); partial.Left = 70; partial.Rssi = -56; partial.Address = 0xAAAA;
            Eq("same source partial accepted", tr2.Offer(partial, t0.AddSeconds(5), out lid), true);
            Eq("merge keeps right", tr2.Current.Right, 70); Eq("merge keeps case", tr2.Current.Case, 50);
            Eq("fresh at +29s", tr2.IsFresh(t0.AddSeconds(34)), true);
            Eq("stale at +31s", tr2.IsFresh(t0.AddSeconds(36)), false);

            // крышка футляра
            PodsTracker tr3 = new PodsTracker();
            PodsReport open1 = b.Clone(); open1.Rssi = -50; open1.Address = 1;
            tr3.Offer(open1, t0, out lid);
            tr3.Offer(open1, t0.AddSeconds(3), out lid); Eq("lid opened -> popup", lid, true);
            tr3.Offer(open1, t0.AddSeconds(4), out lid); Eq("still open -> no popup", lid, false);
            PodsReport closed = b.Clone(); closed.LidOpen = false; closed.Rssi = -50; closed.Address = 1;
            tr3.Offer(closed, t0.AddSeconds(5), out lid); Eq("closed -> no popup", lid, false);
            tr3.Offer(open1, t0.AddSeconds(6), out lid); Eq("opened again -> popup", lid, true);

            // --- статусы
            ViewState s = new ViewState(); s.Title = "AirPods Pro (Alex)"; s.Link = PcLink.Connected; s.Pods = a; s.Fresh = true; s.AgeSeconds = 5; s.Derive();
            Eq("status connected", s.Status, "Подключены к этому ПК"); Eq("tone good", s.StatusTone, Tone.Good); Eq("lowest", s.Lowest, 70);
            ViewState low = new ViewState(); low.Link = PcLink.Connected; low.Pods = a.Clone(); low.Pods.Left = 10; low.Fresh = true; low.AgeSeconds = 5; low.Derive();
            Eq("low tone bad", low.StatusTone, Tone.Bad); Eq("low lowest", low.Lowest, 10);
            ViewState phone = new ViewState(); phone.Link = PcLink.Disconnected; phone.Pods = a; phone.Fresh = true; phone.Derive();
            Eq("status phone", phone.Status, "На другом устройстве (вероятно, iPhone)"); Eq("tone info", phone.StatusTone, Tone.Info);
            ViewState inCase = new ViewState(); inCase.Link = PcLink.Disconnected; inCase.Pods = b; inCase.Fresh = true; inCase.AgeSeconds = 5; inCase.Derive();
            Eq("status case open", inCase.Status, "В футляре, крышка открыта"); Eq("in case lowest excluded", inCase.Lowest, -1);
            ViewState stale = new ViewState(); stale.Link = PcLink.Disconnected; stale.Pods = a; stale.Fresh = false; stale.Derive();
            Eq("status stale", stale.Status, "Не подключены (в футляре или далеко)"); Eq("stale lowest", stale.Lowest, -1);
            ViewState old = new ViewState(); old.Link = PcLink.Connected; old.Pods = a; old.Fresh = false; old.AgeSeconds = 90; old.Derive();
            Eq("ring kept for 90s-old data", old.Lowest, 70);
            old.AgeSeconds = 200; old.Derive(); Eq("ring hidden for 200s-old data", old.Lowest, -1);
            ViewState np = new ViewState(); np.Link = PcLink.NotPaired; np.Derive();
            Eq("status not paired", np.Status, "Не сопряжены с этим ПК");
            ViewState busy = new ViewState(); busy.Busy = true; busy.BusyText = "Подключаю…"; busy.Derive();
            Eq("status busy", busy.Status, "Подключаю…");

            // --- подсказка у значка (лимит Windows 63 символа)
            Eq("tooltip", s.Tooltip(), "AirPods Pro (Alex)\nна ПК · Л 80% П 70% Ф 50%");
            ViewState longT = new ViewState(); longT.Title = new string('x', 80); longT.Link = PcLink.Connected; longT.Pods = a; longT.Fresh = true; longT.Derive();
            Eq("tooltip <= 63", longT.Tooltip().Length <= 63, true);

            // --- имя устройства, аргументы, сочетание клавиш
            Eq("title ru", Audio.CleanTitle("Наушники (AirPods Pro (Alex))"), "AirPods Pro (Alex)");
            Eq("title stereo", Audio.CleanTitle("Headphones (AirPods Pro Stereo)"), "AirPods Pro");
            Eq("title hf", Audio.CleanTitle("Головной телефон (AirPods Pro (Alex) Hands-Free AG Audio)"), "AirPods Pro (Alex)");
            Options o = Options.Parse(new string[] { "AirPods", "/tray", "/hotkey:CTRL+ALT+P", "/firstrun" }, false);
            Eq("opt name", o.Name, "AirPods"); Eq("opt tray", o.Tray, true); Eq("opt hotkey", o.Hotkey, "CTRL+ALT+P"); Eq("opt firstrun", o.FirstRun, true);
            Eq("opt v3 autostart is not connect", o.Connect, false); Eq("opt v3 autostart no panel", o.ShowPanel, false);
            Eq("opt listen alias", Options.Parse(new string[] { "/listen" }, false).Tray, true);
            Options oldDesk = Options.Parse(new string[] { "AirPods" }, false);
            Eq("opt v1-3 desktop shortcut = connect", oldDesk.Connect && !oldDesk.Tray && !oldDesk.ShowPanel, true);
            Options none = Options.Parse(new string[0], false);
            Eq("opt no args = open panel", none.ShowPanel && !none.Tray && !none.Connect, true);
            Eq("opt defaults", none.Name + "|" + none.Hotkey, "AirPods|CTRL+ALT+A");
            Options t4 = Options.Parse(new string[] { "/tray", "/updated" }, false);
            Eq("opt v4 autostart", t4.Tray && t4.Updated && !t4.ShowPanel && !t4.Connect, true);
            Eq("opt connect", Options.Parse(new string[] { "/connect" }, false).Connect, true);
            Options dis = Options.Parse(new string[] { "-disconnect", "AirPods Pro" }, false);
            Eq("opt disconnect", dis.Disconnect && !dis.Connect && dis.Name == "AirPods Pro", true);
            Options un = Options.Parse(new string[] { "/UNINSTALL" }, false);
            Eq("opt uninstall", un.Uninstall && !un.ShowPanel && !un.Connect, true);
            Eq("opt show", Options.Parse(new string[] { "/show" }, false).ShowPanel, true);

            // --- автозапуск
            Eq("run command", Autostart.Command(@"C:\Users\J\AppData\Local\ConnectAirPods\ConnectAirPods.exe"),
               "\"C:\\Users\\J\\AppData\\Local\\ConnectAirPods\\ConnectAirPods.exe\" /tray");
            Eq("approved 02 = on", Autostart.IsDisabledByUser(new byte[] { 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }), false);
            Eq("approved 03 = off", Autostart.IsDisabledByUser(new byte[] { 3, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8 }), true);
            Eq("approved 06 = on", Autostart.IsDisabledByUser(new byte[] { 6 }), false);
            Eq("approved 07 = off", Autostart.IsDisabledByUser(new byte[] { 7 }), true);
            Eq("approved none = on", Autostart.IsDisabledByUser(null), false);

            // --- память громкости
            VolumeTests(t0);
            MediaTests();
            TimelineTests();
            DeviceTests(a);
            EarTests(a);

            // --- повтор команды «подключить»: через 6, 12, 18, 24 с; всего 5 попыток за 30 с
            int sends = 1;
            string times = "";
            for (int ms = 0; ms < Audio.ConnectTimeoutSeconds * 1000; ms += 100)
                if (Audio.ShouldRetry(ms, sends)) { sends++; times += (times.Length > 0 ? "," : "") + (ms / 1000); }
            Eq("retry schedule", times, "6,12,18,24");
            Eq("retry total sends", sends, 5);
            Eq("no retry before 6 s", Audio.ShouldRetry(5900, 1), false);
            PanelTests(a);
            Eq("pretty", Hotkeys.Pretty("CTRL+ALT+A"), "Ctrl+Alt+A");
            uint mods, vk; Eq("parse hotkey", Hotkeys.Parse("CTRL+ALT+A", out mods, out vk) && mods == 3 && vk == 0x41, true);

            // --- цвета: текст на акценте
            Eq("lilac accent -> black text", Theme.Create(true, Color.FromArgb(0xE3, 0xA6, 0xE8)).OnAccent.ToArgb(), Color.Black.ToArgb());
            Eq("dark accent -> white text", Theme.Create(false, Color.FromArgb(0x5B, 0x1F, 0x6B)).OnAccent.ToArgb(), Color.White.ToArgb());
            Eq("level colors", Painter.LevelColor(80, Theme.Create(true, Color.Red)).ToArgb() == Theme.Create(true, Color.Red).Good.ToArgb(), true);

            Console.WriteLine(fails == 0 ? "ALL " + total + " CHECKS PASSED" : fails + " OF " + total + " FAILED");
            return fails;
        }
    }
}
