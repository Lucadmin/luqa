# App icon

The Luqa mark is an isometric stack of three layers: a solid base slab, a 3×3
field of week tiles (past weeks in paper, the current week raised in Luqa
Purple, the weeks ahead dark), and an open day ring floating above with three
logged blocks of time and a white dot marking "now".

## Regenerating

```sh
python3 assets/icon/generate.py   # SVG sources + 1024px PNGs
dart run flutter_launcher_icons   # every iOS slot and Android mipmap
```

`generate.py` rasterises through headless Chrome. ImageMagick's built-in SVG
renderer drops gradients and strokes, so don't substitute it. ImageMagick is
only used to derive the monochrome icon from the rendered foreground.

## Files

| File | Used for |
| --- | --- |
| `icon_master.*` | iOS AppIcon set and the legacy Android launcher icon. Opaque; iOS rejects alpha. |
| `icon_background.*` | Android adaptive background: ink field with the purple halo. |
| `icon_foreground.*` | Android adaptive foreground: the mark alone on transparent, scaled to 86%. |
| `icon_monochrome.*` | Android 13+ themed icons. White, alpha follows the mark's luminance. |

`flutter_launcher_icons` wraps the adaptive foreground in a 16% inset; together
with the 86% scale in `generate.py` that keeps the ring inside Android's
circular mask.
