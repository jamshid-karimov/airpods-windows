import base64, io, os, re, sys
VERSION = '4.7'
NAME = 'AirPods-Setup-%s.ps1' % VERSION
src = io.open('src/ConnectAirPods.cs', encoding='utf-8').read().replace('\r\n', '\n')
tpl = io.open('template.ps1', encoding='utf-8').read().replace('\r\n', '\n')
ico = open('icon/AirPods.ico', 'rb').read()
b64 = base64.b64encode(ico).decode('ascii')
b64 = '\n'.join(b64[i:i + 100] for i in range(0, len(b64), 100))
# в here-string PowerShell строка не может начинаться с '@
bad = [i + 1 for i, l in enumerate(src.split('\n')) if l.startswith("'@")]
assert not bad, bad
assert 'AssemblyInformationalVersion("%s")' % VERSION in src
for ph in ('__CSHARP_SOURCE__', '__ICON_BASE64__', '__SCRIPT_NAME__', '__VERSION__'):
    assert ph in tpl, ph
out = (tpl.replace('__CSHARP_SOURCE__', src.rstrip('\n'))
          .replace('__ICON_BASE64__', b64)
          .replace('__SCRIPT_NAME__', NAME)
          .replace('__VERSION__', VERSION))
assert '__' + 'CSHARP' not in out and '__ICON' not in out
os.makedirs('out', exist_ok=True)
io.open('out/' + NAME, 'w', encoding='utf-8-sig', newline='\r\n').write(out)
print('out/' + NAME, len(out.encode('utf-8')), 'bytes')
