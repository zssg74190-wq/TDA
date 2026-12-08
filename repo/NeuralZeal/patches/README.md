# Интеграция NeuralZeal в дерево ZealOS (D:\ZealOS-master)

Наш код — оверлей, а не форк ядра. Два режима:

## 1. Runtime-режим (без пересборки ядра, рекомендуется для старта)

Скопировать `NeuralZeal/src/*` в файловую систему ZealOS (например `C:/NeuralZeal/`).
В стартовый файл ZealOS добавить одну строку:

```
Cd("C:/NeuralZeal"); Load("NeuralStart.HC");
```

HolyC JIT скомпилирует все модули при загрузке. PFDR защищает наши подсистемы;
существующие пути ядра остаются нетронутыми.

## 2. Полная встройка (пересборка ОС/ядра)

Положить модули в дерево `src/` ZealOS и запустить штатную пересборку
(механизм `Tmp/OSBuild/`, как в build-iso.sh). Тогда PFDR можно врезать
непосредственно в существующие опасные пути ядра:

| Путь ядра ZealOS | Куда врезать PFDrGuard |
|---|---|
| VFS read/write | PFDR_OP_VFS_IO, fallback = journal replay / redundant copy |
| IRQ dispatch | PFDR_OP_IRQ_HANDLE, fallback = mask + poll |
| MAlloc/CAlloc горячие пути | PFDR_OP_MEM_ALLOC, fallback = статический резерв |
| JIT-компиляция модулей | PFDR_OP_JIT_COMPILE, fallback = предкомпилированный кэш |
| AHCI blk I/O | PFDR_OP_BLK_IO, fallback = PIO |
| IPC/сообщения | PFDR_OP_IPC_MSG, fallback = синхронный вызов |

Точные имена функций/файлов зависят от снапшота ZealOS — сверить по месту
(принцип: одна обёртка на тип операции, один владелец fallback на тип).

## Хуки, которые нужно подключить к API ZealOS

| Хук | Назначение | Куда подключить |
|---|---|---|
| `xe_map_fn` | отображение MMIO/BAR в адресное пространство | API страниц/маппинга ZealOS |
| `xe_irq_install_fn` | вектор → обработчик | IDT ZealOS |
| `xe_irq_eoi_fn` | EOI | LAPIC |
| `xe_fw_read_fn` | чтение прошивки GuC | VFS ZealOS |
| `xe_dma_alloc_fn` | непрерывный DMA-буфер | аллокатор ядра |
| `xe_cache_flush_fn` | флаш кэша перед DMA | cache-операции ядра |
| `nz_present_fn` | software present 1080p | VBE framebuffer ZealOS (blit) |
| `pfdr_tsc_hz` | реальная частота TSC | калибровка при старте |

## Замечания по совместимости

- Код избегает спорных имён API ZealOS: TSC/port-IO через asm, математика своя
  (Compat.HH), используются только Print/StrCpy/Sqrt/Sin/Cos/Pow/Load/Cd.
- Если в вашем снапшоте эти символы переименованы — правка точечная, в одном месте.
- Compat.HH грузится ПЕРВЫМ (тела функций), остальные файлы его не include'ят,
  чтобы не было повторных определений при JIT-загрузке.
- Порядок Load в NeuralStart.HC значим: зависимости компилируются раньше потребителей.
