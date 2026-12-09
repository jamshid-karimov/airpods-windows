using System;
namespace AirPodsConnect
{
    static class SimMain
    {
        static PodsReport Pods(int l, int r, int c, bool inEar, bool inCase, bool lid, int rssi, ulong addr)
        {
            PodsReport p = new PodsReport();
            p.Model = 0x2014; p.Left = l; p.Right = r; p.Case = c;
            p.LeftInEar = p.RightInEar = inEar; p.BothInCase = p.LeftInCase = p.RightInCase = inCase; p.LidOpen = lid;
            p.Rssi = rssi; p.Address = addr; return p;
        }
        static PodsReport M(ushort model, int l, int r, bool inEar, bool inCase, int rssi, ulong addr)
        {
            PodsReport p = Pods(l, r, -1, inEar, inCase, false, rssi, addr);
            p.Model = model;
            return p;
        }

        static int Main()
        {
            Random rnd = new Random(42);
            DateTime t0 = new DateTime(2026, 12, 2, 9, 0, 0, DateTimeKind.Utc);
            bool lid;
            int wrong = 0, shown = 0, steps = 0;

            // Сценарий 1: наушники подключены к ПК, 10 минут, рядом двое коллег с AirPods той же модели.
            PodsTracker tr = new PodsTracker(); tr.LinkedToPc = true;
            for (int ms = 0; ms < 600000; ms += 250)
            {
                DateTime now = t0.AddMilliseconds(ms);
                int myL = ms < 300000 ? 80 : 70, myR = 70;                                      // на 5-й минуте левый разрядился до 70
                ulong myAddr = ms < 420000 ? 0xA1UL : 0xA2UL;                                   // на 7-й минуте наши сменили адрес
                if (rnd.Next(4) == 0) tr.Offer(Pods(myL, myR, -1, true, false, false, -58 + rnd.Next(-6, 7), myAddr + (ulong)rnd.Next(2) * 0x100), now, out lid);
                if (rnd.Next(3) == 0) tr.Offer(Pods(90, 30, -1, true, false, false, -64 + rnd.Next(-7, 8), 0xD1), now, out lid);
                if (rnd.Next(3) == 0) tr.Offer(Pods(50, 50, -1, true, false, false, -70 + rnd.Next(-6, 7), 0xE1), now, out lid);
                if (tr.Current != null && tr.IsFresh(now))
                {
                    shown++;
                    bool ok = (tr.Current.Left == myL || tr.Current.Left == 80) && tr.Current.Right == myR;  // 80->70 переходит через сглаживание
                    if (!ok) wrong++;
                }
                steps++;
            }
            Console.WriteLine("Сценарий 1 (подключены, 2 соседа): показов " + shown + ", с чужим зарядом " + wrong + ", смен устройства " + tr.Switches);
            int fails = wrong == 0 && tr.Current.Left == 70 ? 0 : 1;

            // Сценарий 2: не подключены к ПК, наши 2 минуты в закрытом футляре (молчат), коллега рядом в ушах;
            // потом футляр открывают у ПК.
            PodsTracker nl = new PodsTracker();
            int lockedOnStranger = 0;
            for (int ms = 0; ms < 120000; ms += 250)
            {
                DateTime now = t0.AddMilliseconds(ms);
                if (rnd.Next(3) == 0 && nl.Offer(Pods(90, 30, -1, true, false, false, -56 + rnd.Next(-6, 7), 0xD1), now, out lid)) lockedOnStranger++;
            }
            bool popup = false;
            for (int ms = 120000; ms < 130000; ms += 250)
            {
                DateTime now = t0.AddMilliseconds(ms);
                if (rnd.Next(2) == 0) { nl.Offer(Pods(100, 100, 60, false, true, true, -45 + rnd.Next(-4, 5), 0xA1), now, out lid); popup |= lid; }
                if (rnd.Next(3) == 0) nl.Offer(Pods(90, 30, -1, true, false, false, -56 + rnd.Next(-6, 7), 0xD1), now, out lid);
            }
            Console.WriteLine("Сценарий 2 (не подключены, наши в футляре): захватов чужих " + lockedOnStranger +
                              "; после открытия футляра показано Л " + nl.Current.Left + " П " + nl.Current.Right + " Ф " + nl.Current.Case + ", окно " + (popup ? "показано" : "нет"));
            if (lockedOnStranger != 0 || nl.Current.Left != 100 || nl.Current.Case != 60 || !popup) fails++;
            // Сценарий 3 (журнал пользователя): подключены, наши AirPods Pro 3 Л70 П60 в ушах (сигнал -50...-66),
            // рядом чужие той же модели Л80 П30 лежат на столе (-51...-63), ещё AirPods 4 в ушах у коллеги. 20 минут.
            PodsTracker real = new PodsTracker(); real.LinkedToPc = true;
            int wrong3 = 0, shown3 = 0;
            for (int ms = 0; ms < 1200000; ms += 250)
            {
                DateTime now = t0.AddHours(1).AddMilliseconds(ms);
                ulong my = 0x3344UL + (ulong)(ms / 300000) * 0x1111UL + (ulong)rnd.Next(2);          // два наушника, адреса меняются
                if (rnd.Next(4) != 0) real.Offer(M(0x2027, 70, 60, true, false, -58 + rnd.Next(-8, 9), my), now, out lid);
                if (rnd.Next(3) != 0) real.Offer(M(0x2027, 80, 30, false, false, -57 + rnd.Next(-6, 7), 0xBB92UL + (ulong)(ms / 240000)), now, out lid);
                if (rnd.Next(4) == 0) real.Offer(M(0x201B, 90, 70, true, false, -75 + rnd.Next(-3, 4), 0xB82D), now, out lid);
                if (real.Current != null && real.IsFresh(now)) { shown3++; if (real.Current.Right != 60) wrong3++; }
            }
            Console.WriteLine("Сценарий 3 (журнал: чужие Л80 П30 лежат рядом): показов " + shown3 + ", с чужим зарядом " + wrong3 + ", смен устройства " + real.Switches);
            if (wrong3 != 0 || real.Switches != 0) fails++;

            // Сценарий 4: программа запустилась, пока были слышны только чужие (лежат), потом наши - в ушах и ближе.
            PodsTracker rec = new PodsTracker(); rec.LinkedToPc = true;
            for (int ms = 0; ms < 5000; ms += 250) rec.Offer(M(0x2027, 80, 30, false, false, -68 + rnd.Next(-3, 4), 0xBB92), t0.AddMilliseconds(ms), out lid);
            bool wrongFirst = rec.Current != null && rec.Current.Right == 30;
            double fixedAfter = -1;
            for (int ms = 5000; ms < 300000; ms += 250)
            {
                DateTime now = t0.AddMilliseconds(ms);
                if (rnd.Next(3) != 0) rec.Offer(M(0x2027, 80, 30, false, false, -68 + rnd.Next(-4, 5), 0xBB92), now, out lid);
                if (rnd.Next(3) != 0) rec.Offer(M(0x2027, 70, 60, true, false, -50 + rnd.Next(-6, 7), 0x3344), now, out lid);
                if (fixedAfter < 0 && rec.Current.Right == 60) fixedAfter = (ms - 5000) / 1000.0;
            }
            Console.WriteLine("Сценарий 4 (сначала выбраны чужие): " + (wrongFirst ? "ошибка выбора исправлена через " + fixedAfter + " с" : "сразу выбраны наши") +
                              ", в конце П " + rec.Current.Right);
            if (rec.Current.Right != 60 || fixedAfter > 90) fails++;

            Console.WriteLine(fails == 0 ? "SIMULATION PASSED" : "SIMULATION FAILED");
            return fails;
        }
    }
}
