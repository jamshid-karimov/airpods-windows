# AirPods для Windows

Значок в трее для AirPods на Windows 10 и 11: заряд наушников и футляра, громкость с памятью, подключение к ПК одной клавишей, что сейчас играет, пауза, когда вынули наушник. Работает без драйверов и без прав администратора.

<p align="center">
  <a href="https://github.com/jamshid-karimov/airpods-windows/raw/main/dist/AirPods-Setup-4.7.msi"><img src="docs/download-windows.svg" alt="Скачать для Windows: AirPods-Setup-4.7.msi" width="360"></a>
  <br>
  <sub>Windows 10 и 11 · версия 4.7 · <a href="https://github.com/jamshid-karimov/airpods-windows/raw/main/dist/AirPods-Setup-4.7.ps1">установщик PowerShell</a> · <a href="CHANGELOG.md">что нового</a></sub>
</p>

![Панель программы: подключены, пауза после того как вынули наушник, звук на колонках](docs/panel.png)

*English summary — [below](#english).*

## Возможности

- **Заряд** левого и правого наушника и футляра — в панели, в подсказке и цифрой на значке в трее. Уведомления при 20% и 10%.
- **Окно как на iPhone**, когда рядом с ПК открывают футляр.
- **Подключить к ПК / отдать телефону** — кнопкой в панели или сочетанием Ctrl+Alt+A. Если наушники заняты (идёт звонок на iPhone), программа повторяет попытку до 30 секунд.
- **Громкость с памятью**: при подключении возвращается ваша громкость, а не 100%. У каждых наушников своя.
- **Что играет**: обложка, название, ход трека с перемоткой, кнопки ⏮ ⏯ ⏭. Щелчок по обложке открывает плеер.
- **Датчик «в ухе»**: вынули наушник — пауза, вставили — музыка продолжается. Сняли оба — звук уходит на колонки ПК, надели — возвращается в наушники.
- **Звук без задержки**: пока наушники в ушах, Bluetooth-канал не засыпает и начало звука не обрезается.
- **Выбор наушников** в меню значка, «Добавить наушники…» открывает окно сопряжения Windows.
- **Наушники других марок** (Sony, Samsung и др.): подключение, громкость и заряд, если его сообщает Windows.

Каждая функция выключается в меню значка (правый щелчок).

## Установка

**MSI** — кнопка «Скачать для Windows» в начале страницы ([`AirPods-Setup-4.7.msi`](https://github.com/jamshid-karimov/airpods-windows/raw/main/dist/AirPods-Setup-4.7.msi)). Откройте скачанный файл двойным щелчком. Файл не подписан, поэтому Windows может показать «Windows защитил ваш компьютер» → «Подробнее» → «Выполнить в любом случае».

**PowerShell** — [`AirPods-Setup-4.7.ps1`](https://github.com/jamshid-karimov/airpods-windows/raw/main/dist/AirPods-Setup-4.7.ps1). В папке с файлом:

```powershell
powershell -ExecutionPolicy Bypass -File .\AirPods-Setup-4.7.ps1 -Install
```

Параметры: `-DeviceName "часть имени наушников"` (по умолчанию `AirPods`), `-Hotkey "CTRL+ALT+A"`.

Оба установщика ставят программу для текущего пользователя в `%LOCALAPPDATA%\ConnectAirPods`, добавляют её в меню «Пуск» и в автозапуск. Готового `.exe` в них нет: программа собирается во время установки компилятором C#, который входит в .NET Framework 4 в составе Windows. Так видно, что именно запускается, — весь код в [`src/ConnectAirPods.cs`](src/ConnectAirPods.cs).

**Удаление:** «Параметры → Приложения → Установленные приложения → AirPods для Windows → Удалить».

### Требования

- Windows 10 (1809 и новее) или Windows 11, .NET Framework 4.x (встроен в Windows).
- Bluetooth с поддержкой Bluetooth LE — для заряда и датчика «в ухе». Без него работают подключение, громкость и плеер.
- Наушники сопряжены с ПК в «Параметры → Bluetooth и устройства».

## Чего нет и почему

- **Шумоподавление, прозрачность, адаптивный режим, настройки нажатий, переименование.** Эти команды идут по закрытому каналу Apple, к которому Windows не пускает обычные программы. Приложения, которые это умеют (например, MagicPods), ставят собственный неподписанный драйвер и требуют тестового режима Windows. Мы этого сознательно не делаем.
- **Заряд с точностью до 1%.** AirPods сообщают заряд в открытой рекламе Bluetooth LE с шагом 10%.
- **Мгновенная реакция датчика «в ухе».** Пауза срабатывает через 1–3 секунды: столько нужно, чтобы дождаться двух одинаковых сообщений от наушников.

## Известные ограничения

- Если рядом такие же AirPods с таким же зарядом, программа может ненадолго принять их за ваши. Есть защита (выбранные наушники «закрепляются», чужая модель отсекается, учитывается правдоподобие заряда), но полностью исключить это нельзя.
- Переключение звука на колонки использует недокументированный интерфейс Windows `IPolicyConfig` (им пользуются все популярные переключатели звука).
- Проверялось на одном компьютере с AirPods Pro 3. Отчёты о других моделях и ПК — в [Issues](../../issues).

## Как это работает

| Что | Откуда |
|---|---|
| Заряд, «в ухе», крышка футляра | Реклама Apple в Bluetooth LE (`BluetoothLEAdvertisementWatcher`, данные производителя 0x004C) |
| Модель наушников, заряд других марок | Свойства устройства Windows (SetupAPI, `DEVPKEY_Bluetooth_Battery`) |
| Подключить / отключить | Те же команды, что у кнопки «Подключить» в параметрах Windows (свойство KS аудиодрайвера Bluetooth) |
| Громкость и её память | Core Audio (`IAudioEndpointVolume`), уведомления об устройствах (`IMMNotificationClient`) |
| Что играет, пауза, перемотка | `GlobalSystemMediaTransportControlsSessionManager` |
| Звук на колонки | `IPolicyConfig.SetDefaultEndpoint` |
| Звук без задержки | Поток тишины через WASAPI (`IAudioClient`) |

Программа не обращается к сети. Настройки — в реестре `HKCU\Software\ConnectAirPods`, журнал — `%LOCALAPPDATA%\ConnectAirPods\log.txt` (в меню значка: «Журнал»).

## Сборка из исходников

Код на C# 5, чтобы его мог собрать компилятор, встроенный в Windows. Разрабатывать и тестировать можно на Linux или macOS с Mono.

```bash
scripts/test.sh           # обе сборки программы (с Windows Runtime и без) и тесты: нужен mono-devel
python3 build.py          # out/AirPods-Setup-<версия>.ps1
python3 msi/build_msi.py  # out/AirPods-Setup-<версия>.msi: нужны msitools (wixl, msibuild, msiinfo) и python3-olefile
```

| Путь | Что там |
|---|---|
| `src/ConnectAirPods.cs` | Вся программа: трей, панель, Bluetooth LE, звук, плеер |
| `setup/AirPodsSetup.cs` | Помощник MSI: собирает программу на компьютере, закрывает старую версию, удаляет следы |
| `template.ps1`, `build.py` | Установщик PowerShell: шаблон и сборка (исходник и значок вставляются внутрь) |
| `msi/` | Описание MSI для wixl и сборка с русскими строками |
| `test/` | Тесты, имитация сценариев, заглушки Windows Runtime для сборки под Mono, картинки панели |
| `icon/` | Значок и скрипт, который его рисует (`python3 icon/make_icon.py 32 icon/AirPods.ico`) |

История версий — в [CHANGELOG.md](CHANGELOG.md).

## Благодарности

Идеи части функций подсмотрены у [AirPodsDesktop](https://github.com/SpriteOvO/AirPodsDesktop) и [MagicPods](https://magicpods.app); код написан заново, чужого кода в проекте нет.

AirPods и Beats — товарные знаки Apple Inc. Проект не связан с Apple.

## Лицензия

[MIT](LICENSE).

---

## English

A tray app for AirPods on Windows 10/11: battery for each bud and the case, per-device volume memory, one-key connect/disconnect (Ctrl+Alt+A), now playing with seek, auto-pause when a bud is removed and switching to PC speakers when both are taken off. No drivers, no admin rights, no network. The UI is in Russian.

**[Download for Windows (.msi)](https://github.com/jamshid-karimov/airpods-windows/raw/main/dist/AirPods-Setup-4.7.msi)** or use the [PowerShell installer](https://github.com/jamshid-karimov/airpods-windows/raw/main/dist/AirPods-Setup-4.7.ps1) with `-Install`. The installers contain no binaries: the app is compiled on your PC by the C# compiler that ships with .NET Framework 4, so what runs is exactly [`src/ConnectAirPods.cs`](src/ConnectAirPods.cs).

Not supported: noise control modes and other settings that need Apple's private channel — Windows blocks it for normal apps without a custom unsigned driver. Battery comes from public BLE advertisements in 10% steps.

Build and tests run under Mono: `scripts/test.sh`, `python3 build.py`, `python3 msi/build_msi.py`. MIT license. Not affiliated with Apple.
