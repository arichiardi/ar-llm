# Marp syntax facts

Verified against Marp CLI v4.5.1, Marp Core v4, and Marpit. Edit only when
you re-verify.

## File shape

```markdown
---
marp: true
theme: default
size: 16:9
paginate: true
---

# First slide

---

## Second slide
```

- `---` at the start opens the front matter (YAML), and closes it.
- A lone `---` between slides starts a new page.
- `marp: true` marks the file as a Marp deck.

## Global directives

Set in front matter. The last value wins.

| Directive | Values |
| --------- | ------ |
| `theme` | `default`, `gaia`, `uncover`, or a theme registered by `--theme-set` |
| `size` | `16:9` (1280x720), `4:3` (960x720), or a `@size` preset from the theme |
| `paginate` | `true`, `false`, `hold`, `skip` |
| `headingDivider` | `1`–`6`, or an array such as `[1,2]`; splits pages at headings |
| `math` | `mathjax` (default) or `katex` |
| `style` | extra CSS, applied to the whole deck |
| `title`, `description`, `author`, `keywords`, `url`, `image` | deck metadata |

## Local directives

Applies to the current page and the following pages. Prefix with `_` to
apply to the current page only.

```markdown
<!-- paginate: true -->
<!-- _class: lead -->
<!-- _backgroundColor: #0b5f8a -->
<!-- _color: white -->
<!-- backgroundImage: url('assets/logo.png') -->
```

| Directive | Meaning |
| --------- | ------- |
| `class` | class attribute of the `<section>`, e.g. `lead` for a title slide |
| `paginate` | page number on this and later pages |
| `header`, `footer` | repeated content, formatted as Markdown |
| `backgroundColor`, `color` | background and text color |
| `backgroundImage`, `backgroundSize`, `backgroundPosition`, `backgroundRepeat` | background image controls |

## Images

```markdown
![w:400](assets/chart.png)              <!-- sized inline image -->
![bg](assets/photo.jpg)                 <!-- full-bleed background -->
![bg left](assets/photo.jpg)            <!-- split background, left half -->
![bg left:33%](assets/photo.jpg)        <!-- split with an explicit width -->
![bg fit](assets/photo.jpg)             <!-- contain, keeps the aspect -->
![bg contain], ![bg cover], ![bg auto], ![bg 150%]
![blur:10px](assets/photo.jpg)          <!-- CSS filter in the alt text -->
```

Use local files under `assets/`. Rendering them needs `--allow-local-files`.

## Text helpers

- `# <!-- fit --> A long title` shrinks the heading to the slide width.
- A line break inside a paragraph becomes `<br>` in Marp Core.
- Tables and strikethrough follow GitHub Flavored Markdown.
- Math is inline `$x^2$` or block `$$ ... $$`.
- HTML comments that are not directives become presenter notes for that
  page. `--notes` exports them to text; `--pdf-notes` adds them to the PDF.

## Motion

Motion renders only in the default (bespoke) HTML output, in a
browser. `bare` + weasyprint and all raster exports are static.

- `transition: <name> [duration]` in front matter sets the slide
  transition; `<!-- _transition: <name> -->` overrides one page.
  Built-ins (33): clockwise, counterclockwise, cover, coverflow,
  cube, cylinder, diamond, drop, explode, fade, fall, flip, glow,
  implode, in-out, iris-in, iris-out, melt, overlap, pivot, pull,
  push, reveal, rotate, slide, star, swap, swipe, swoosh, wipe,
  wiper, zoom.
- `style:` accepts `@keyframes` and `animation` on standard elements
  (no `--html` needed). `--html` additionally enables raw HTML and
  `<script>` in the Markdown.
- `--bespoke.transition false` disables transitions in the HTML.

## Themes

- Built-in: `default`, `gaia`, `uncover`.
- A custom CSS theme needs an `@theme` metadata comment in normal use.
  Passing the CSS file directly with `--theme custom.css` skips that.
- `--theme-set ./themes` registers every theme in the directory, then the
  `theme` directive selects one by name.
- The built-in themes define the `16:9` and `4:3` size presets. A custom
  theme needs `@size` metadata to add another preset.

## CLI surface

| Task | Command | Browser |
| ---- | ------- | ------- |
| HTML | `marp slides.md -o deck.html` | none |
| Static HTML (printable, no JS) | `marp slides.md --template bare -o qa/deck.html` | none |
| PDF | `marp slides.md --pdf -o deck.pdf` | yes |
| PPTX | `marp slides.md --pptx -o deck.pptx` | yes |
| One image per slide | `marp slides.md --images png -o qa/slide.png` | yes |
| Title image only | `marp slides.md --image png -o qa/title.png` | yes |
| Presenter notes | `marp slides.md --notes` | none |
| Keep local images resolvable in the output | `--allow-local-files` | - |

`--images` writes one file per slide, numbered from 001. Add
`--image-scale 2` for a sharper PNG. `--parallel N` sets concurrency.

Restrictions that matter:

- Only the raster modes (PDF, PPTX, images) launch a browser through
  puppeteer. HTML and notes never do.
- `--template bare` is Marp's static output, one page per slide, designed
  as the fallback for non-browser renderers. It embeds a small inline
  script for browser auto-scaling; paged-media engines such as weasyprint
  ignore it. Pair it with weasyprint for a browser-free PDF and
  ghostscript (`gs -sDEVICE=png16m -o qa/slide-%03d.png`) for per-page
  PNGs.
- `--html` is not an output mode; it enables raw HTML tags in the
  Markdown.
- A normal PPTX holds one pre-rendered image per slide, so the text is not
  editable in PowerPoint. `--pptx-editable` is experimental, needs
  LibreOffice Impress, and can break with complex themes.
