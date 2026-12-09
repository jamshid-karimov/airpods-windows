using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
namespace AirPodsConnect
{
    static class PreviewMain
    {
        static PodsReport Pods(int l, int r, int c, bool inEar, bool inCase, bool lidOpen, bool charging)
        {
            PodsReport p = new PodsReport();
            p.Model = 0x2014; p.Left = l; p.Right = r; p.Case = c;
            p.LeftInEar = p.RightInEar = inEar; p.BothInCase = p.LeftInCase = p.RightInCase = inCase; p.LidOpen = lidOpen;
            p.LeftCharging = p.RightCharging = charging; p.CaseCharging = false;
            return p;
        }
        static ViewState State(PcLink link, PodsReport p, bool fresh, int age, int volume, bool muted, bool headset)
        {
            ViewState s = new ViewState();
            s.Title = "AirPods Pro (Alex)"; s.Link = link; s.Pods = p; s.Fresh = fresh; s.AgeSeconds = age; s.CaseAgeSeconds = age;
            AudioState a = new AudioState(); a.Link = link; a.Volume = volume; a.Muted = muted; a.Headset = headset; a.MemoryStereo = link == PcLink.Connected ? -1 : volume;
            TrayApp.FillVolume(s, a, true, -1, -1);
            s.Derive(); return s;
        }
        static Bitmap Cover()
        {
            Bitmap b = new Bitmap(96, 96);
            using (Graphics g = Graphics.FromImage(b))
            using (LinearGradientBrush br = new LinearGradientBrush(new Rectangle(0, 0, 96, 96), Color.FromArgb(0xF5, 0x8B, 0x3C), Color.FromArgb(0x8E, 0x2D, 0xE2), 45f))
            {
                g.FillRectangle(br, 0, 0, 96, 96);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (Brush w = new SolidBrush(Color.FromArgb(200, 255, 255, 255))) g.FillEllipse(w, 30, 30, 36, 36);
                using (Brush d = new SolidBrush(Color.FromArgb(0x30, 0x10, 0x40))) g.FillEllipse(d, 44, 44, 8, 8);
            }
            return b;
        }
        static MediaInfo Media(string app, string title, string artist, bool playing, bool cover)
        {
            MediaInfo m = new MediaInfo(); m.Available = true; m.HasSession = app != null;
            m.App = app; m.AppId = app; m.Title = title; m.Artist = artist; m.Playing = playing; m.Artwork = cover ? Cover() : null;
            if (app != null) { m.HasTimeline = m.CanSeek = true; m.Duration = TimeSpan.FromSeconds(cover ? 225 : 754); m.Position = TimeSpan.FromSeconds(cover ? 83 : 120); m.PositionUtc = DateTime.UtcNow; }
            return m;
        }
        static int Main()
        {
            Color lilac = Color.FromArgb(0xE3, 0xA6, 0xE8);   // как кнопка на скриншоте пользователя
            Theme dark = Theme.Create(true, lilac);
            Theme light = Theme.Create(false, Color.FromArgb(0x8E, 0x3A, 0x9C));
            ViewState[] states = {
                State(PcLink.Connected, Pods(80, 70, 50, true, false, false, false), true, 5, 35, false, false),
                State(PcLink.Disconnected, Pods(60, 60, -1, true, false, false, false), true, 4, 30, false, false),
                State(PcLink.Disconnected, Pods(100, 90, 40, false, true, true, true), true, 2, 25, false, false),
                State(PcLink.Connected, Pods(10, 20, 50, true, false, false, false), true, 3, 72, true, true),
                State(PcLink.Connected, null, false, -1, 40, false, false),
            };
            states[4].Title = "WH-1000XM4"; states[4].AppleDevice = false; states[4].SingleBattery = 65; states[4].BleAvailable = false; states[4].Derive();
            states[0].Media = Media("Spotify", "Название трека, которое не помещается целиком", "Исполнитель", true, true);
            states[1].Media = Media("Chrome", "Видео на YouTube", null, false, false);
            states[2].Media = Media(null, null, null, false, false);
            states[3].Media = new MediaInfo();
            states[4].Media = Media("Яндекс Музыка", "Трек", "Исполнитель", false, true);
            string[] names = { "pc", "phone", "case", "low", "sony" };
            float k = 1.25f;
            int w = (int)(Painter.LogicalWidth * k), h = (int)(Painter.LogicalHeight * k), gap = 24;
            using (Bitmap sheet = new Bitmap(w * 2 + gap * 3, (h + gap) * states.Length + gap, PixelFormat.Format32bppArgb))
            using (Graphics sg = Graphics.FromImage(sheet))
            {
                sg.Clear(Color.FromArgb(0x60, 0x60, 0x68));
                for (int i = 0; i < states.Length; i++)
                {
                    Theme[] themes = { dark, light };
                    for (int j = 0; j < 2; j++)
                    {
                        using (Bitmap bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb))
                        using (Graphics g = Graphics.FromImage(bmp))
                        {
                            int hover = i == 0 && j == 0 ? FlyoutHit.MediaSeek : i == 1 && j == 1 ? FlyoutHit.MediaOpenApp : 0;
                            Painter.DrawFlyout(g, new Size(w, h), states[i], themes[j], k, hover, false, false);
                            sg.DrawImage(bmp, gap + j * (w + gap), gap + i * (h + gap));
                        }
                    }
                }
                sheet.Save("/tmp/flyout_sheet.png", ImageFormat.Png);
            }
            // иконки в трее: 16/20/24/32 px, увеличены в 6 раз, на тёмной и светлой панели задач
            int[] sizes = { 16, 20, 24, 32 };
            int zoom = 6, cell = 32 * zoom + 16;
            using (Bitmap sheet = new Bitmap(cell * sizes.Length + 16, (cell + 8) * 8 + 16, PixelFormat.Format32bppArgb))
            using (Graphics sg = Graphics.FromImage(sheet))
            {
                sg.Clear(Color.Gray);
                sg.InterpolationMode = InterpolationMode.NearestNeighbor;
                sg.PixelOffsetMode = PixelOffsetMode.Half;
                for (int row = 0; row < 8; row++)
                {
                    Theme t = row < 4 ? dark : light;
                    ViewState s = states[row % 4];
                    for (int c = 0; c < sizes.Length; c++)
                    {
                        int x = 8 + c * cell, y = 8 + row * (cell + 8);
                        using (Brush bg = new SolidBrush(t.Dark ? Color.FromArgb(0x20, 0x20, 0x20) : Color.FromArgb(0xEE, 0xEE, 0xEE))) sg.FillRectangle(bg, x, y, cell - 8, cell);
                        using (Bitmap ic = Painter.TrayBitmap(sizes[c], s, t))
                            sg.DrawImage(ic, new Rectangle(x + 8, y + 8, sizes[c] * zoom, sizes[c] * zoom));
                    }
                }
                sheet.Save("/tmp/tray_sheet.png", ImageFormat.Png);
            }
            Console.WriteLine("ok");
            return 0;
        }
    }
}
