# Romanesco website

One-page site (English at `/`, German at `/de/`), built with [Tola](https://github.com/tola-rs/tola-ssg) 0.7.1 and deployed to GitHub Pages by `.github/workflows/pages.yml`.

Legal pages are localized alongside the home page: `/privacy/`, `/imprint/`,
`/de/datenschutz/`, and `/de/impressum/`. Shared legal copy lives in
`lib/legal-copy.typ`; its layout lives in `lib/legal-page.typ`.

## Edit

- Text: `lib/copy.typ` (both languages side by side).
- Layout: `lib/page.typ`. Styles: `assets/style.css`.
- App Store button: set `store-url` at the top of `lib/page.typ`. Until then the button reads "Coming soon".
- Screenshots: keep raw simulator captures outside `assets/`. Store localized website captures under `assets/screenshots/<ui-language>/`; German captures live in `assets/screenshots/de/` and English captures in the sibling directory `assets/screenshots/en/`. Each website language uses its matching screenshot set.
  For each screenshot, export an 816 x 1770 PNG fallback plus 408 px and 816 px WebP variants as `<name>.png`, `<name>-408.webp`, and `<name>-816.webp`. Add `<name>` to `screenshot-names` in `lib/page.typ` only when all three exist. The 816 px variant stays crisp at the site's 272 CSS-pixel maximum on a 3x display; smaller displays can download the 408 px variant. The hero loads eagerly and the remaining screenshots load lazily.
  Names used by the page: `recipe` (hero) and `library` (shared collection). Missing ones show a placeholder frame.

## Keep claims true

Every statement on the page must match the app. Before adding or changing one, check the code. Facts already verified: a cup is 240 ml; the weight chart gives 120 g per cup for flour; unknown ingredients get an Apple Intelligence estimate to review; Paprika file import has no preview (it shows an imported/updated/skipped summary); URL and text imports have a review screen; there is no separate "cooking mode" to advertise.

## Preview

```sh
cd site
tola serve            # live preview at http://127.0.0.1:5277
tola build --clean    # output in public/<repo>/
```

After changing files in `lib/`, use `tola build --clean` (an incremental build does not notice them).

## Publish

Once: GitHub repo Settings, Pages, Source: "GitHub Actions". Then every push to `main` that touches `site/` redeploys.
Fonts (Fraunces, Inter) are self-hosted under SIL Open Font License.
