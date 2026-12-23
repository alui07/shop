# ADR 0016: Storefront pictures

Status: accepted (shopper UI redesign, 2026-12-22)

## Context

The redesigned store needs pictures for the 60 seeded products and a banner. The API has no image field, and the web app's Content Security Policy allows images only from its own origin (ADR 0004). The repository is meant to be public, so every picture must be free to redistribute.

## Decisions

**Pictures are web assets, matched by slug.** `apps/web/src/assets/products/<slug>-400.webp` and `<slug>-800.webp` are found at build time with `import.meta.glob`. Vite gives them hashed names under `/assets/`, which nginx caches as immutable. The browser picks a size through `srcset`. The API contract and database do not change.

**A missing picture is normal.** A slug without both files shows a neutral placeholder. This covers every product an admin creates.

**No inlined assets.** `assetsInlineLimit` is 0, because the CSP blocks `data:` images and fonts.

**CC0 photos, and drawings where none fit.** Photos are CC0 as listed by Openverse. Nine products had no usable photo and have drawings made for this project. `SOURCES.md` beside the files records title, author and source page. Brand marks on objects are cropped out or blurred, and no face is identifiable. A book title page is readable behind the herb scissors.

**Size budget.** At most 40 KB at 400px, 95 KB at 800px and 7 MB in total. The first set is 3.6 MB.

## Alternatives rejected

- An image column with object storage and admin upload: needs storage, upload validation and a wider CSP for a fixed demo catalog. It is the right step if admins must add pictures.
- Hotlinking photo sites: needs a wider CSP, leaks visitor addresses to third parties and breaks when a file moves.

## Consequences

- Adding or changing a picture needs a web build and release.
- Changing a seeded slug drops its picture until the files are renamed.
- The pictures add 3.6 MB to the repository and the web image.
- Some photos are approximate, for example a leather bag for the laptop sleeve.
