# Verge — Набор слоёв для Apple Icon Composer (macOS Liquid Glass)

## Слои (импортируй снизу вверх в Icon Composer)
1. `01-background.svg` — База (Background Layer, отключи Glass/Translucency, оставь чистый тёмный градиент).
2. `02-earth-arc.svg` — Атмосферный лимб (Middle Layer, `Opacity: 85%`, легкий `Blur / Glow` по вкусу).
3. `03-shield-glyph.svg` — Главный знак (Foreground Layer, включи **Liquid Glass** материал, `Specular: Medium-High`, `Shadow: Soft`, `Depth: +20`).
4. `04-specular-highlight.svg` — Опциональный верхний блик (если нужен дополнительный акцент поверх стандарта Liquid Glass).

## Палитра (HEX)
- **Фон (Obsidian):** `#050807` -> `#081E13` -> `#145832`
- **Изумруд (Primary Accent):** `#69F0A8` (свет) / `#29B368` (база) / `#177844` (тень)
- **Атмосферный лимб:** `#48E5B2` -> `#C6FFEA`
- **Кобольт (для альтернативной синей темы):** `#66D9FF` / `#2589F5` / `#134A9E`
- **Янтарь (для золотой темы):** `#FFD466` / `#E09B24` / `#8A560B`
- **Чистый блик стекла:** `#FFFFFF` (16%-34% opacity)
