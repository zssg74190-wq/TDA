# Сборка legacy BIOS ISO для реальной машины (без Python, без C++, без QEMU на Windows)

Факты о пайплайне ZealOS (из репозитория):
- `build/build-iso.sh` собирает два ISO: нативный **legacy BIOS** (`ZealOS-PublicDomain-BIOS-*.iso`,
  он же `MyDistro.ISO.C`, собирается **внутри самой ZealOS**) и Limine-гибрид (UEFI+BIOS).
- QEMU в этом скрипте — только headless-«компилятор»: загрузить AUTO.ISO, скопировать `src/`
  в `Tmp/OSBuild/`, дать ОС пересобрать себя. На реальной машине этот шаг не нужен.
- `build-iso.ps1` (Windows) опирается на QEMU — именно там возникают DLL-проблемы. Мы его не используем.

## Путь A (основной): self-hosted на живом ПК — QEMU не нужен вообще

1. Загрузи существующий `D:\ZealOS-master\build\AUTO.ISO` на реальной машине (запись на USB/CD).
2. Установи ZealOS на диск (штатный auto-install).
3. Скопируй дерево `NeuralZeal/src/*` в файловую систему ZealOS (например, `C:/NeuralZeal/`).
   Перенос с Windows-хоста: через FAT-раздел/USB, который видит ZealOS, либо через `sync`-механизм репо.
4. Встрой модули в сборку ОС (два варианта):
   - **Runtime (без пересборки ядра):** добавь в стартовый файл ZealOS одну строку
     `Load("C:/NeuralZeal/NeuralStart.HC");` —HolyC JIT скомпилирует всё при загрузке.
   - **Полная пересборка:** положи наши `src/` поверх дерева ZealOS и запусти штатную
     пересборку ОС (тот же механизм, что использует `Tmp/OSBuild/` в build-iso.sh).
5. Нативная сборка дистрибутива внутри ZealOS порождает `MyDistro.ISO.C` — это и есть
   **legacy BIOS ISO** с нашим кодом. Запиши его на носитель, загрузись на целевой машине с Arc.

Плюс: весь код — HolyC/asm; компилятор — родной JIT ZealOS; никаких хостовых языков.

## Путь B: Linux-хост (или WSL2) — штатный build-iso.sh

DLL-проблемы QEMU специфичны для Windows-сборки; на Linux/WSL2 штатный скрипт работает:

```sh
sudo apt-get install build-essential curl xorriso qemu-system-x86
# скопировать NeuralZeal/src/* в ZealOS-master/src/ (наш оверлей)
cd ZealOS-master/build
./build-iso.sh --headless
# результат: ZealOS-PublicDomain-BIOS-*.iso  ← legacy, берём его
```

`build-essential` (gcc) нужен только для zealbooter/Limine-ветки; нативный legacy ISO
собирается самой ОС. C — допустим (запрещены только Python и C++).

## Путь C: хостовая упаковка уже собранного дерева (без QEMU)

Если дерево диска с пересобранным ядром уже получено (путём A),legacy ISO можно
упаковать на хосте одним xorriso — см. `build/pack-legacy-iso.sh`.
Скрипт использует только bash + xorriso (+ curl за бинарником Limine BIOS, если выбран
Limine-BIOS-вариант; нативный вариант обходится файлами Boot/ самого ZealOS).

## Носитель и требования реальной машины (важно: НЕ USB-флешка)

Официальные требования ZealOS (wiki, Installing (Bare-metal)):
- 64-bit CPU, >= 512 MB RAM, SATA-диск >= 512 MB, **SATA CD/DVD-привод**.
  Нет оптического привода — машина официально не поддерживается.
- **USB-флешка не годится**: у ZealOS нет USB-драйвера. BIOS может начать
  загрузчик с флешки, но ядро ищет загрузочный носитель среди SATA/AHCI-устройств
  (по GUID диска) и флешку не увидит. USB-DVD-привод — та же проблема.
- Клавиатура/мышь: PS/2, либо BIOS должен эмулировать PS/2 из USB (legacy/CSM).
  Признак несовместимости: сплэш-экран не закрывается по клавише.
- Некоторые чипсеты с watchdog-таймерами перезагружают машину — не поддерживается.

Рабочие варианты носителя:
1. **CD/DVD** (официальный путь): записать ISO на диск, грузиться с SATA-привода.
2. **Запасной SATA-диск** (экспериментальный, без оптики): записать isohybrid-образ
   (Limine-вариант, наш pack-legacy-iso.sh с --protective-msdos-label) напрямую
   на SATA HDD/SSD (Rufus в режиме DD / HDD Raw Copy / dd). Ядро найдёт этот диск
   среди SATA-устройств. Диск будет полностью перезаписан.

Обмен файлами с Windows: при установке выбрать **FAT32** (инсталлятор предлагает
FAT32 или RedSea). FAT32 читают обе ОС — копируем NeuralZeal прямо из Windows.

Разрешение: по умолчанию ZealOS даёт 1024x768. Список режимов: `VideoRep;`.
Для нашего 1080p-выхода в нативном legacy-загрузчике задать
`REQUESTED_SCREEN_WIDTH=1920`, `REQUESTED_SCREEN_HEIGHT=1080` в `/Kernel/KStart16.ZC`
и пересобрать ядро `BootHDIns;` (wiki: Changing Screen Resolution / Kernel Recompiling).

## Прошивка целевой машины (Arc + legacy)

- CSM / Legacy boot: **on** (ISO — BIOS El Torito, не UEFI).
- Above-4G decoding: **on** (BAR0 DG2 — 64-битный, часто выше 4G).
- Resizable BAR: **on**, если есть; без него драйвер работает через малое BAR-окно + GTT.
- Primary display: iGPU или Arc — на этапе display-only драйвер держит VBE framebuffer,
  так что картинка не пропадёт при инициализации Arc.
