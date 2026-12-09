#!/usr/bin/env python3
"""Сборка MSI «AirPods для Windows»: помощник (mcs) + wixl + русские строки через msibuild."""
import io, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)
VERSION = re.search(r"VERSION = '([\d.]+)'", io.open(os.path.join(ROOT, 'build.py'), encoding='utf-8').read()).group(1)
MSI_VERSION = VERSION + '.0'
OUT = os.path.join(ROOT, 'out', 'AirPods-Setup-%s.msi' % VERSION)
STAGE = os.path.join(HERE, 'stage')

APP = 'AirPods для Windows'
RU = {
    # таблица, ключевой столбец, ключ, столбец, значение
    'props': [
        ("Property", "Property", "ProductName", "Value", APP),
        ("Property", "Property", "Manufacturer", "Value", APP),
        ("Property", "Property", "ARPCOMMENTS", "Value", "Заряд, громкость и подключение наушников одним нажатием"),
        ("Shortcut", "Shortcut", "StartMenuLnk", "Name", "AIRPOD~1|" + APP),
        ("Shortcut", "Shortcut", "StartMenuLnk", "Description", "Заряд, громкость и подключение AirPods"),
        ("Shortcut", "Shortcut", "DesktopLnk", "Name", "PODKLY~1|Подключить AirPods"),
        ("Shortcut", "Shortcut", "DesktopLnk", "Description", "Подключить наушники к этому компьютеру"),
        ("LaunchCondition", "Condition", "NOT WIX_DOWNGRADE_DETECTED", "Description",
         "Уже установлена более новая версия «" + APP + "». Чтобы поставить эту, сначала удалите ту в «Параметры > Приложения»."),
    ],
}


def run(cmd, cwd=None):
    r = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    out = r.stdout.decode('utf-8', 'replace')
    if r.returncode != 0:
        raise SystemExit('FAILED %s\n%s' % (' '.join(cmd), out))
    return out


def export(table):
    raw = subprocess.run(['msiinfo', 'export', OUT, table], stdout=subprocess.PIPE, check=True).stdout
    return raw


def main():
    shutil.rmtree(STAGE, ignore_errors=True)
    os.makedirs(STAGE)
    # 1. помощник установщика
    run(['mcs', '-langversion:5', '-nologo', '-target:winexe', '-platform:anycpu', '-codepage:65001', '-optimize+',
         '-out:' + os.path.join(STAGE, 'AirPodsSetup.exe'), os.path.join(ROOT, 'setup', 'AirPodsSetup.cs')])
    # 2. исходник программы (UTF-8 с BOM, строки CRLF - как писал установщик PowerShell) и значок
    src = io.open(os.path.join(ROOT, 'src', 'ConnectAirPods.cs'), encoding='utf-8').read().replace('\r\n', '\n')
    assert 'public const string Version = "%s";' % VERSION in src, 'версия в исходнике не совпадает с build.py'
    with io.open(os.path.join(STAGE, 'ConnectAirPods.cs'), 'w', encoding='utf-8-sig', newline='\r\n') as f:
        f.write(src)
    shutil.copy(os.path.join(ROOT, 'icon', 'AirPods.ico'), os.path.join(STAGE, 'AirPods.ico'))
    # 3. wixl (латинские заглушки вместо русских строк)
    wxs = io.open(os.path.join(HERE, 'AirPods.wxs'), encoding='utf-8').read()
    wxs = (wxs.replace('__MSI_VERSION__', MSI_VERSION).replace('__VERSION__', VERSION)
              .replace('__DOWNGRADE__', 'A newer version is already installed.').replace('__ARPCOMMENTS__', 'Battery and volume'))
    gen = os.path.join(STAGE, 'AirPods.gen.wxs')
    io.open(gen, 'w', encoding='utf-8').write(wxs)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    if os.path.exists(OUT):
        os.remove(OUT)
    run(['wixl', '-o', OUT, gen], cwd=HERE)
    # 4. кодовая страница базы 1251, затем русские строки
    idt = os.path.join(STAGE, '_ForceCodepage.idt')
    io.open(idt, 'w', encoding='ascii', newline='').write('\r\n\r\n1251\t_ForceCodepage\r\n')
    run(['msibuild', OUT, '-i', idt])
    # порядок действий задаём явно: wixl умеет поставить «Before=» не туда (до InstallInitialize)
    for action, seq in (('BuildApp', 4001), ('CleanupApp', 3400), ('LaunchApp', 6601)):
        run(['msibuild', OUT, '-q', "UPDATE `InstallExecuteSequence` SET `Sequence` = %d WHERE `Action` = '%s'" % (seq, action)])
    for table, keycol, key, col, value in RU['props']:
        assert "'" not in value
        value.encode('cp1251')                      # всё должно быть в кодовой странице 1251
        run(['msibuild', OUT, '-q', "UPDATE `%s` SET `%s` = '%s' WHERE `%s` = '%s'" % (table, col, value, keycol, key)])
    # 5. проверка: строки в базе - в кодовой странице 1251, таблицы - как задумано
    check_string_pool()
    check()
    print('MSI: %s (%d байт)' % (OUT, os.path.getsize(OUT)))


def rows(table):
    text = export(table).decode('utf-8')          # msiinfo переводит строки базы (1251) в UTF-8
    lines = text.replace('\r\n', '\n').split('\n')
    return [l.split('\t') for l in lines[3:] if l]


def check_string_pool():
    import olefile, struct
    alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._"
    def name(n):
        out = ''
        for ch in n:
            c = ord(ch)
            if 0x3800 <= c < 0x4800: out += alphabet[(c - 0x3800) & 0x3f] + alphabet[(c - 0x3800) >> 6]
            elif 0x4800 <= c < 0x4840: out += alphabet[c - 0x4800]
            elif c == 0x4840: out += '!'
            else: out += ch
        return out
    ole = olefile.OleFileIO(OUT)
    streams = dict((name(e[0]), e) for e in ole.listdir())
    pool = ole.openstream(streams['!_StringPool']).read()
    data = ole.openstream(streams['!_StringData']).read()
    assert struct.unpack('<H', pool[:2])[0] == 1251, pool[:4]
    assert data.count(APP.encode('cp1251')) >= 2 and APP.encode('utf-8') not in data
    assert 'app.cab' in streams and 'Icon.AirPods.ico' in streams
    ole.close()


def check():
    props = dict((r[0], r[1]) for r in rows('Property'))
    assert props['ProductName'] == APP, props['ProductName']
    assert props['Manufacturer'] == APP
    assert props['ProductVersion'] == MSI_VERSION
    assert props['ARPPRODUCTICON'] == 'AirPods.ico' and props['ARPNOMODIFY'] == '1'
    sc = dict((r[0], r) for r in rows('Shortcut'))
    assert sc['StartMenuLnk'][2] == 'AIRPOD~1|' + APP, sc['StartMenuLnk']
    assert sc['DesktopLnk'][2] == 'PODKLY~1|Подключить AirPods' and sc['DesktopLnk'][5] == '/connect', sc['DesktopLnk']
    for r in sc.values():
        assert r[4] == '[INSTALLDIR]ConnectAirPods.exe' and r[8] == 'AirPods.ico' and r[11] == 'INSTALLDIR', r
    lc = rows('LaunchCondition')
    assert lc[0][0] == 'NOT WIX_DOWNGRADE_DETECTED' and lc[0][1].startswith('Уже установлена'), lc
    ca = dict((r[0], r) for r in rows('CustomAction'))
    assert ca['BuildApp'][1:4] == ['1042', 'HelperFile', '/build /ui:[UILevel]'], ca['BuildApp']
    assert ca['CleanupApp'][1:4] == ['1106', 'HelperFile', '/uninstall /ui:[UILevel]'], ca['CleanupApp']
    assert ca['LaunchApp'][1:4] == ['210', 'HelperFile', '/launch'], ca['LaunchApp']
    seq = dict((r[0], (r[1], int(r[2]))) for r in rows('InstallExecuteSequence'))
    assert seq['InstallFiles'][1] < seq['BuildApp'][1] < seq['CreateShortcuts'][1] < seq['WriteRegistryValues'][1]
    assert seq['InstallInitialize'][1] < seq['RemoveShortcuts'][1] < seq['CleanupApp'][1] < seq['RemoveFiles'][1]
    assert seq['InstallFinalize'][1] < seq['LaunchApp'][1]
    assert seq['RemoveExistingProducts'][1] < seq['InstallInitialize'][1]      # старая версия удаляется целиком до установки новой
    up = rows('Upgrade')
    # та же версия тоже обновляется (пересборка 4.6 поверх 4.6), более новая - отказ с сообщением
    assert any(r[1] == r[2] == MSI_VERSION and int(r[4]) & 0x302 == 0x300 for r in up), up
    assert any(r[1] == MSI_VERSION and r[2] == '' and int(r[4]) == 2 and r[6] == 'WIX_DOWNGRADE_DETECTED' for r in up), up
    assert any(r[2] == MSI_VERSION and int(r[4]) & 0x202 == 0 for r in up), up
    files = dict((r[0], r) for r in rows('File'))
    for fid, name in (('HelperFile', 'AirPodsSetup.exe'), ('SourceFile', 'ConnectAirPods.cs'), ('IconFile', 'AirPods.ico')):
        assert files[fid][2].split('|')[-1] == name, files[fid]
    dirs = dict((r[0], r) for r in rows('Directory'))
    assert dirs['SETUPDIR'][1] == 'INSTALLDIR' and dirs['SETUPDIR'][2].split('|')[-1] == 'setup'
    assert dirs['INSTALLDIR'][1] == 'LocalAppDataFolder' and dirs['INSTALLDIR'][2].split('|')[-1] == 'ConnectAirPods'
    rf = rows('RemoveFile')
    assert sorted(r[3] for r in rf) == ['INSTALLDIR', 'SETUPDIR'] and all(r[4] == '2' for r in rf), rf
    reg = rows('Registry')
    assert all(r[1] == '1' and r[2] == r'Software\ConnectAirPods\Installer' for r in reg), reg      # 1 = HKCU
    assert not any('Run' in r[2] for r in reg)                    # автозапуск пишет помощник (с учётом выбора пользователя)
    info = subprocess.run(['msiinfo', 'suminfo', OUT], stdout=subprocess.PIPE, check=True).stdout.decode('utf-8', 'replace')
    assert re.search(r'^Source: 10 ', info, re.M), info           # сжато + не нужны права администратора (без UAC)
    print(info.strip())


if __name__ == '__main__':
    main()
