# Подъём драйвера Intel Arc (DG2) на живой машине — порядок и проверка

Цель: реальная карта, не VirtualBox. Каждый шаг проверяется отдельно; при провале
PFDR уводит систему на CPU-путь рендера, экран не гаснет (держим VBE framebuffer).

## Предварительно: прошивка

- CSM / Legacy boot: on (наш ISO — BIOS).
- Above-4G decoding: on (BAR0/BAR2 у DG2 64-битные).
- Resizable BAR: on, если доступен. Без ReBAR BAR2 — окно 256 MB: драйвер должен
  работать через окно + GTT; полный VRAM виден только с ReBAR.
- Primary display: iGPU или другая карта, пока DE Arc не поднят.

## Шаги (каждый — отдельный запуск XeTest / ручная проверка)

1. **PCI discovery** (`XePciFind`, порт 0xCF8/0xCFC — стандарт, не PROVISIONAL).
   Ожидание: vendor 0x8086, device из списка DG2 (A770 0x56A0 и т.д.).
   Если не найдено: проверить CSM/Above-4G, слот, скан за мостами (расширить bus range).
2. **BAR decode + MEM/BUSMASTER** (`XePciEnable`). BAR0 — MMIO, BAR2 — VRAM.
   Проверить размеры (BAR0 обычно 16 MB, BAR2 = VRAM или 256 MB без ReBAR).
3. **MMIO map + forcewake** (`XeMmioInit`, `XeMmioSanity`).
   ⚠ `XE_REG_FORCEWAKE/ACK`, `GFX_MODE` — PROVISIONAL. Сверить с intel-gpu-tools
   (docs/registers) или исходниками драйвера xe/i915 для DG2. Признак ошибки:
   чтение 0xFFFFFFFF или зависание forcewake-поллинга.
   Карта MMIO: в ZealOS страницы 1:1 для RAM; для MMIO выше 4G может понадобиться
   явное отображение — подключить `xe_map_fn` к API страниц ZealOS.
4. **MSI-X** (`XePciCaps`, `XeIrqInit`). Capability walk — стандарт PCI.
   Подключить `xe_irq_install_fn` к IDT ZealOS и `xe_irq_eoi_fn` к LAPIC EOI.
   ⚠ Биты GT IIR/IER/IMR — PROVISIONAL. Проверить, что прерывание приходит
   (xe_irq_count растёт), иначе PFDR IRQ_HANDLE → mask+poll.
5. **GuC firmware + CTB** (`XeGuCInit`). DG2 сабмитит ТОЛЬКО через GuC.
   Нужен файл прошивки (например `i915/dg2_guc_70.bin` из linux-firmware) —
   подключить `xe_fw_read_fn` к VFS ZealOS.
   ⚠ WOPCM offsets, boot-регистры, ADS layout, action-коды — PROVISIONAL.
   Механика CTB-кольца (head/tail/descriptor) реализована; сверить layout по xe.
6. **Ring + compute** (`XeRingSubmit` через GuC hook). Первый батч — MI_NOOP +
   fence; затем простой compute (запись dword в буфер), затем MLP-кернел.
   ⚠ Кодировка MI_BATCH_BUFFER_START на DG2 — PROVISIONAL.
7. **Display engine** (`XeDisplayInit`). До проверки DE — VBE present.
   ⚠ Pipe/plane регистры — PROVISIONAL. Начать с чтения ID трубок, затем
   modeset на тестовом режиме, затем page flip (`XeDisplayFlip`).

## Правила безопасности на живом железе

- Не писать в неизвестные регистры: сначала чтение, сверка с документацией, потом запись.
- FLR (`XePciFLR`) перед инициализацией и после сбоя — стандартная PCIe-процедура.
- Все DMA-адреса — через `XeDmaPhys`/`xe_dma_alloc_fn`; кэш-флаш через `xe_cache_flush_fn`.
- Каждый этап обёрнут PFDR: провал этапа ≠ panic, а переход на CPU-путь + audit-запись.

## Что сверять в первую очередь (список PROVISIONAL)

XeRegs.HH: FORCEWAKE/ACK, GT_IIR/IMR/IER, GFX_MODE, RING_*, ENGINE bases,
SOFTWARE_FLAG, WOPCM/SOFT_SCRATCH, CTB descriptor offsets, GUC action codes,
MI_* encodings; XeDisplay.HC: PIPE_SRC/CONF, PLANE_*.
Источник истины: intel-gpu-tools (docs/registers), драйвер xe в Linux, PRM Intel.
