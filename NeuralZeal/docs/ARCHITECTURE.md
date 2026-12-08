# Архитектура NeuralZeal

## Слои и поток данных

```
[Слой В: Persona/Narrative]
   психомодель → appraisal → utility-выбор действия
        │  RenderImpulse { mv_impulse, deform_amp, latent_delta[8],
        │                  disocclusion_hint, seed }
        ▼
[Слой А1: Raster]  960x540 G-buffer: Depth(U32), MV(I16x2), MatID(U8), base color
        │  + латентные векторы материалов (вместо растровых текстур)
        ▼
[Слой А2: NeuralMat]  int8 MLP 16→64→64→8 на пиксель:
        │  albedo.rgb, roughness, metal, normal.dx/dy, emissive
        ▼
[Слой А3: Temporal]  reprojection по MV, AABB-clamp, disocclusion по depth,
        │  history blend → 1920x1080; черновой frame-gen (half-MV интерполяция)
        ▼
[Present]  VBE framebuffer (пока) → display engine Arc (после подъёма DE)

[Слой Б: Xe driver]  PCI → MMIO/forcewake → MSI-X → DMA/BCS → ring → GuC/CTB → compute
   каждый шаг под PFDR; при отказе — fallback на CPU-путь слоя А
```

## Контракт RenderImpulse (В → А)

Деструктивное поведение персонажа — это **импульс**, а не прямой доступ к буферам:

- `mv_impulse` — амплитуда хаотичного сдвига Motion Vectors (clamp/dilate обязателен,
  иначе темпоральная реконструкция «мажет»);
- `deform_amp` — амплитуда вершинного смещения геометрии;
- `latent_delta[8]` — сдвиг латентного вектора материала (разрывы, грязь, мимика);
- `disocclusion_hint` — подсказка маске открытия/закрытия фона;
- `seed` — детерминизм: один seed → один и тот же кадр, replay-тесты.

## PFDR: математика

Исходная формула `P = (f/n)·M_mem·M_load·M_rec` не является вероятностью
(множители >1 уводят за 1, малые n дают шум). Ревизия — **в пространстве шансов (odds)**:

```
p_hat   = (f + 1) / (n + 2)                  # сглаживание Лапласа
odds    = (f + 1) / (n - f + 1)              = p_hat / (1 - p_hat)
odds   *= M_mem * M_load * M_recency         # множители — просто умножение
P       = odds / (1 + odds)                  # только для логов, строго (0,1)
```

Блокировка сравнивается **в odds-пространстве**: `odds >= odds_hi` ⟺ `P >= T_hi`.
Никаких exp/log — только умножение и деление, пригодно для ring-0 JIT.

- `f, n` — EWMA с полураспадом по TSC (рациональный decay `1/(1+dt/half_life)`);
- `M_recency = 1 + boost / (1 + dt_since_fail/tau)` — недавние сбои весят больше;
- гистерезис: `odds_hi` (блок) / `odds_lo` (разблок) против дребезга;
- состояния CLOSED → OPEN → HALF_OPEN (пробы с бюджетом) — вероятностный circuit breaker;
- бюджет ретраев на операцию; при исчерпании — fallback-цепочка;
- audit-ring (256 записей) в зарезервированной памяти — «чёрный ящик» вместо kernel panic.

8 типов: `GPU_COMMIT, DMA_XFER, VFS_IO, IRQ_HANDLE, MEM_ALLOC, JIT_COMPILE, IPC_MSG, BLK_IO`.

Fallback-цепочки:
| Операция | Primary | Fallback |
|---|---|---|
| GPU_COMMIT | Xe ring submit | CPU-растеризатор |
| DMA_XFER | BCS copy-engine | bounce-copy CPU |
| VFS_IO | прямой путь | journal replay / redundant copy |
| IRQ_HANDLE | MSI-X handler | mask + poll |
| MEM_ALLOC | пул фреймбуферов | статический резерв |
| JIT_COMPILE | компиляция модуля | предкомпилированный кэш |
| IPC_MSG | очередь сообщений | синхронный вызов |
| BLK_IO | AHCI DMA | PIO |

## Бюджет нейросинтеза

MLP 16→64→64→8 ≈ 5632 MAC ≈ 11.3 kFLOP/пиксель.
- 540p (960×540 = 0.52 Mpx) ≈ 5.9 GFLOP/кадр — реально на CPU/SIMD и тем более на XMX.
- 4K@60 ≈ 5.6 TFLOPS только на материалы — фаза 4, int8/XMX, зрелый compute-драйвер.
- На Alchemist нет аппаратного OFA → optical flow для FG считается в шейдерах (дорого).

MVP: 540p→1080p@60, int8, тайловый inference. История кадров: 2×1080p×4B ≈ 16.6 MB.

## Сжатие

- Диск/RAM-кэш: PNG (графика), FLAC (аудио), 7z/ZIP (ассеты) — lossless.
- VRAM: GPU не сэмплирует PNG. Текстуры → BC7; render targets → аппаратная
  render-compression Arc (CCS). Латенты слоя А2 уже заменяют растровые текстуры.

## Реальная машина, legacy BIOS

- Прошивка: CSM on, Above-4G decoding on; ReBAR желателен (DG2 без него — малый BAR 256 MB,
  драйвер поддерживает оба режима: VRAM-окно + системная память через GTT).
- Загрузка: нативный legacy ISO ZealOS (MyDistro) — без Limine/UEFI; см. BUILD-REAL.md.
- Сеть: в ZealOS стек в разработке → MVP всё локально через PCIe; стриминг — отдельная фаза.
