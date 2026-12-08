# NeuralZeal — нейросетевой рендеринг + драйвер Intel Arc + AI-персонажи для ZealOS

Первый полный черновик проекта. Цель: **реальная машина (bare-metal), legacy BIOS ISO**.
Языки: **HolyC + ассемблер** (внутри ОС), bash/make/xorriso (хостовая упаковка).
**Без Python, без C++, без VirtualBox в целевом пути.**

## Состав

```
NeuralZeal/
  README.md                  — этот файл
  docs/
    ARCHITECTURE.md          — слои А/Б/В, контракты, математика PFDR, бюджет FLOPs
    BUILD-REAL.md            — сборка legacy ISO на реальной машине (3 пути)
    XE-BRINGUP.md            — порядок подъёма драйвера Arc на живом железе
  src/
    Compat.HH                — TSC, математика, memcpy/memset без зависимостей от API ZealOS
    NeuralStart.HC           — точка входа: Load всех модулей, инициализация, демо
    Kernel/
      PFDR.HH / PFDR.HC      — Probabilistic Fault Detection & Recovery (ядро защиты)
      PFDRTest.HC            — юнит-тесты PFDR (инъекция сбоев, fallback, гистерезис)
    Driver/
      XeRegs.HH              — DG2/Alchemist: PCI IDs, BAR, регистры (помечены PROVISIONAL)
      XePCI.HC               —枚举 PCI через 0xCF8/0xCFC, BAR0/BAR2, MEM/BUSMASTER, FLR
      XeMMIO.HC              — map BAR, forcewake, read/write/posting
      XeIRQ.HC               — MSI-X: capability walk, таблица, вектор, handler, EOI
      XeDMA.HC               — bounce-буферы, BCS copy-engine (каркас) + CPU fallback
      XeRing.HC              — ring buffer команд: head/tail, MI_NOOP, batch start, fences
      XeGuC.HC               — GuC firmware load + CTB-кольцо (механика реальная, коды PROVISIONAL)
      XeDisplay.HC           — display engine: staged, до подъёма DE держим VBE framebuffer
      Xe.HC                  — XeInit(): оркестрация bring-up под PFDR, fallback в software
      XeTest.HC              — тест PCI-скана и MMIO на живой машине
    Neural/
      RenderBus.HH           — контракт RenderImpulse (слой В → слой А), GBuffer, FrameDesc
      Raster.HC              — софтверный растеризатор 960x540: Depth + Motion Vectors + MatID
      NeuralMat.HC           — int8 MLP 16→64→64→8: латентные материалы вместо текстур
      NMTrain.HC             — SGD-тренажёр MLP прямо на HolyC (без Python)
      Temporal.HC            — темпоральная реконструкция 540p→1080p: reprojection, AABB clamp,
                               disocclusion, history blend; черновой frame-gen по MV
      Pipeline.HC            — оркестрация кадра, PFDR-обёртки стадий, present-хук
      NeuralTest.HC          — тестовая сцена, проверки depth/MV/темпоральной стабильности
    Persona/
      Persona.HH / Persona.HC — психомодель: черты, драйвы, настроение, стресс, appraisal,
                               выбор действия по utility, детерминированный xorshift64
      Narrative.HC           — сценарный таймлайн (провокация → срыв → раскаяние)
      PersonaTest.HC         — replay-тест детерминизма по seed
  build/
    pack-legacy-iso.sh       — опциональная хостовая упаковка legacy-BIOS ISO (xorriso, без UEFI)
  patches/
    README.md                — куда врезать PFDrGuard в существующие пути ядра ZealOS
```

## Быстрый старт (реальная машина)

1. Собери legacy ISO по `docs/BUILD-REAL.md` (путь A — self-hosted на живом ПК, QEMU не нужен).
2. Загрузись с ISO/диска на машине с Intel Arc (в прошивке: CSM on, Above-4G decoding on).
3. В ZealOS:
   ```
   Load("NeuralStart.HC");
   ```
   Демо прогонит: PFDR-тест → PCI-скан Arc → софтверный кадр 540p → MLP-материалы →
   темпоральный апскейл 1080p → сценарий персонажа с деструктивным импульсом.
4. Правь модули по месту; регистры с пометкой `PROVISIONAL` сверяй с intel-gpu-tools / xe docs.

## Статус черновика

- **Полностью реализовано (софтверный путь):** PFDR, растеризатор G-buffer, int8 MLP + тренер,
  темпоральная реконструкция, психомодель персонажей, нарратив, тесты.
- **Реальный код против железа:** PCI-конфиг, BAR, MSI-X capability/table, ring-механика,
  CTB-механика, forcewake/read-write. Значения регистров DG2 помечены PROVISIONAL —
  это первое, что нужно сверить на живом Arc (см. docs/XE-BRINGUP.md).
- **Staged (каркас с PFDR и fallback):** GuC firmware load, BCS DMA, display engine modeset.
  До их подъёма система работает через VBE framebuffer + CPU — без panic.

## Принципы

- Каждая опасная операция обёрнута в `PFDrGuard(op, primary, arg)`; сбой → учёт → fallback, не panic.
- Слой В общается с рендером **только** через `RenderImpulse` (MV-импульс, деформация,
  латентный сдвиг, disocclusion, seed) — детерминизм и replay-тесты.
- Сжатие: PNG/FLAC/7z — только дисковый/RAM-кэш; в VRAM — BC7 + аппаратная render-compression (CCS).
- MVP-бюджет: 540p→1080p@60, int8 MLP ≤ 3×64; 4K/8K + FG — фаза 4 (на Alchemist нет OFA).
