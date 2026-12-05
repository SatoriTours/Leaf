# Gallery media fixtures

- `translucent.png`: synthetic 8×4 RGBA strip, half red-orange at alpha 128 and half fully transparent.
- `landscape.jpg`: the Gallery's synthetic mountain scene, bilinearly enlarged to 1440×960; no EXIF metadata. It exceeds the former 384-pixel BMP ceiling.

Both are generated assets with no external data. They exercise local WIC decoding, resampling and alpha composition; the shared suite tests only container and protocol boundaries.
