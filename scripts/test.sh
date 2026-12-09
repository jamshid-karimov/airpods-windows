#!/bin/bash
# Сборка обоих вариантов программы (с Windows Runtime и без) и тесты под Mono.
# Нужны: mono-devel (mcs, mono). Запуск из корня репозитория: scripts/test.sh
set -o pipefail
cd "$(dirname "$0")/.."
R="-r:System.dll -r:System.Drawing.dll -r:System.Windows.Forms.dll"
T=$(mktemp -d)
fail=0
mcs -langversion:5 -nologo -target:winexe -codepage:65001 -out:$T/app_full.exe $R src/ConnectAirPods.cs test/WinRtStub.cs || fail=1
mcs -langversion:5 -nologo -target:winexe -codepage:65001 -define:NO_WINRT -out:$T/app_nowinrt.exe $R src/ConnectAirPods.cs || fail=1
mcs -langversion:5 -nologo -target:winexe -codepage:65001 -out:$T/AirPodsSetup.exe setup/AirPodsSetup.cs || fail=1
mcs -langversion:5 -nologo -codepage:65001 -out:$T/tests.exe $R -main:AirPodsConnect.TestMain src/ConnectAirPods.cs test/WinRtStub.cs test/Tests.cs && mono $T/tests.exe || fail=1
mcs -langversion:5 -nologo -codepage:65001 -out:$T/sim.exe $R -main:AirPodsConnect.SimMain src/ConnectAirPods.cs test/WinRtStub.cs test/Sim.cs && mono $T/sim.exe | tail -1 || fail=1
rm -rf $T
[ $fail = 0 ] && echo "OK" || { echo "FAILED"; exit 1; }
