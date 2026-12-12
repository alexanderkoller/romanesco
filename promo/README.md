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
    captures/        iPhone 6.9" captures, 1320 × 2868
    captions-en.json headline per capture
    framed-en/       upload images, 1320 × 2868
  mac/
    captures/        Mac window captures, 2360 × 1520, light and dark
    captions-en.json headline per capture (empty = not in the set)
    framed-en/       upload images, 2880 × 1800
```

After editing a captions file, rerun the framer as shown in
`app-store/screenshot-plan.md`.
