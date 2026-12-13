# Promotional material

Everything Romanesco shows to the public outside the app itself. Everything
here is committed. Only chosen pictures go here, copied in by hand: scripts and
fresh captures write elsewhere (`Scripts/showcase-mac.sh` writes to
`screenshots/mac`, which is private).

All screenshots are real captures of the app running on the showcase library
(`Showcase/`, photos under the Unsplash License, credits in
`Showcase/Photos/CREDITS.md`). The rules for App Store material are in
`~/Documents/workspace/app-store-style/`.

```
readme/              images in the repository README (816 px wide)
app-store/
  listing.md         App Store text, English and German, iPhone and Mac
  screenshot-plan.md order, captions and the commands that frame them
  ios/
    captures/        iPhone 6.9" captures, English UI, 1320 × 2868
    captures-de/     iPhone 6.3" captures, German UI, 1206 × 2622
    captions-en.json headline per capture (captions-de.json: German)
    framed-en/       upload images, 1206 × 2622 (captures scaled to the
                     medium iPhone size App Store Connect requires)
    framed-de/       German upload images, 1206 × 2622
  mac/
    captures/        Mac window captures, English UI, 2880 × 1800, light
    captures-de/     Mac window captures, German UI, 2880 × 1800, light
    captions-en.json headline per capture (captions-de.json: German)
    framed-en/       upload images, 2880 × 1800 (framed-de/: German)
```

After editing a captions file, rerun the framer as shown in
`app-store/screenshot-plan.md`.
