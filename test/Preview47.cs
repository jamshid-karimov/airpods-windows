// Картинки версии 4.7: три состояния панели (как в прототипе) и значок с процентом.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

namespace AirPodsConnect
{
    static class Preview47Main
    {
        static PodsReport Pods(int l, int r, bool lin, bool rin)
        {
            PodsReport p = new PodsReport(); p.Model = 0x2027; p.Left = l; p.Right = r; p.Case = 50; p.LeftInEar = lin; p.RightInEar = rin; return p;
        }
        static ViewState State(PodsReport p, int paused, bool speakers, bool playing)
        {
            ViewState s = new ViewState();
            s.Title = "AirPods Pro (Alex)"; s.Link = PcLink.Connected; s.Pods = p; s.Fresh = true; s.AgeSeconds = 2; s.CaseAgeSeconds = 2;
            s.EarKnown = true; s.EarPausedSides = paused; s.OnSpeakers = speakers; s.IconPercent = true;
            AudioState a = new AudioState(); a.Link = PcLink.Connected; a.Volume = 35;
            TrayApp.FillVolume(s, a, true, -1, -1);
            MediaInfo m = new MediaInfo(); m.Available = true; m.HasSession = true; m.App = "Spotify"; m.AppId = "Spotify"; m.Title = "Название трека"; m.Artist = "Исполнитель";
            m.Playing = playing; m.HasTimeline = m.CanSeek = true; m.Duration = TimeSpan.FromSeconds(221); m.Position = TimeSpan.FromSeconds(84); m.PositionUtc = DateTime.UtcNow;
            s.Media = m;
            s.Derive(); return s;
        }
        static int Main()
        {
            Theme dark = Theme.Create(true, Color.FromArgb(0xE3, 0xA6, 0xE8));
            Theme light = Theme.Create(false, Color.FromArgb(0x8E, 0x3A, 0x9C));
            ViewState[] states = {
                State(Pods(80, 70, true, true), 0, false, true),
                State(Pods(80, 70, true, false), 2, false, false),
                State(Pods(80, 70, false, false), 3, true, false),
            };
            float k = 1.25f;
            int w = (int)(Painter.LogicalWidth * k), h = (int)(Painter.LogicalHeight * k), gap = 20;
            using (Bitmap sheet = new Bitmap((w + gap) * 3 + gap, (h + gap) * 2 + gap))
            using (Graphics sg = Graphics.FromImage(sheet))
            {
                sg.Clear(Color.FromArgb(0x60, 0x60, 0x68));
                for (int row = 0; row < 2; row++)
                    for (int i = 0; i < 3; i++)
                        using (Bitmap bmp = new Bitmap(w, h))
                        {
                            using (Graphics g = Graphics.FromImage(bmp)) Painter.DrawFlyout(g, bmp.Size, states[i], row == 0 ? dark : light, k, 0, false, false);
                            sg.DrawImage(bmp, gap + i * (w + gap), gap + row * (h + gap));
                        }
                sheet.Save("/tmp/v47_panels.png", ImageFormat.Png);
            }
            int[] values = { 70, 15, 100, 5, 45 };
            int[] sizes = { 16, 20, 24, 32 };
            int zoom = 6, cell = 32 * zoom + 12;
            using (Bitmap sheet = new Bitmap(cell * values.Length + 12, (cell + 6) * sizes.Length * 2 + 12))
            using (Graphics sg = Graphics.FromImage(sheet))
            {
                sg.Clear(Color.Gray);
                sg.InterpolationMode = InterpolationMode.NearestNeighbor;
                sg.PixelOffsetMode = PixelOffsetMode.Half;
                for (int th = 0; th < 2; th++)
                    for (int r = 0; r < sizes.Length; r++)
                        for (int c = 0; c < values.Length; c++)
                        {
                            Theme t = th == 0 ? dark : light;
                            ViewState s = State(Pods(values[c], 100, true, true), 0, false, true);
                            int x = 6 + c * cell, y = 6 + (th * sizes.Length + r) * (cell + 6);
                            using (Brush bg = new SolidBrush(t.Dark ? Color.FromArgb(0x20, 0x20, 0x20) : Color.FromArgb(0xEE, 0xEE, 0xEE))) sg.FillRectangle(bg, x, y, cell - 6, cell);
                            using (Bitmap ic = Painter.TrayBitmap(sizes[r], s, t))
                                sg.DrawImage(ic, new Rectangle(x + 6, y + 6, sizes[r] * zoom, sizes[r] * zoom));
                        }
                sheet.Save("/tmp/v47_icons.png", ImageFormat.Png);
            }
            // значки в настоящем размере на полоске панели задач
            using (Bitmap bar = new Bitmap(260, 48))
            using (Graphics g = Graphics.FromImage(bar))
            {
                g.Clear(Color.FromArgb(0x20, 0x20, 0x20));
                int x = 16;
                foreach (int v in values)
                {
                    using (Bitmap ic = Painter.TrayBitmap(16, State(Pods(v, 100, true, true), 0, false, true), dark)) g.DrawImageUnscaled(ic, x, 16);
                    x += 30;
                    using (Bitmap ic = Painter.TrayBitmap(20, State(Pods(v, 100, true, true), 0, false, true), dark)) g.DrawImageUnscaled(ic, x, 14);
                    x += 18;
                }
                using (Bitmap big = new Bitmap(bar.Width * 3, bar.Height * 3))
                {
                    using (Graphics bg = Graphics.FromImage(big)) { bg.InterpolationMode = InterpolationMode.NearestNeighbor; bg.PixelOffsetMode = PixelOffsetMode.Half; bg.DrawImage(bar, 0, 0, big.Width, big.Height); }
                    big.Save("/tmp/v47_taskbar.png", ImageFormat.Png);
                }
            }
            Console.WriteLine("ok");
            return 0;
        }
    }
}
