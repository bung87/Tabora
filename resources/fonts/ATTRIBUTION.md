# Bundled font

**Source Sans 3 Regular + Bold** (`SourceSans3-Regular.ttf`, `SourceSans3-Bold.ttf`)

- Source: Adobe Fonts, https://github.com/adobe-fonts/source-sans
- License: SIL Open Font License 1.1; full text in `OFL.txt`.
- Used as the desktop UI face because NimUI's native Pixie backend needs a
  concrete TTF and does not provide a system-font picker. NimUI loads the
  `-Bold.ttf` sibling automatically for bold styles (table headers etc.).

NimUI also embeds its own Roboto Regular/Bold fallback assets under its
package `assets/` directory; Tabora overrides the UI face with Source Sans 3.
