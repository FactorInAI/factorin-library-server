# Composite glyphs

Drawn for the library engine from Phosphor's glyphs (`@phosphor-icons/core` 2.1.1, MIT, `../LICENSE`), so the same license and credit apply. `bin/vendor-phosphor` leaves this directory alone.

- `file-check.svg` and `file-x.svg`: Phosphor's `file` (fill) with its `check-circle` or `x-circle` (fill) as a badge in the bottom right, set inside a ring knocked out of the page so the two never touch. The badge is the glyph's 208-wide circle scaled by 0.5385 to 112 wide and centered at (196, 196); the knockout is 12 units wider all round.
- `spinner.svg`: Phosphor's `circle-notch` (regular) over the full ring it is cut from, so the spinner is a two-tone ring.

Each part carries a class, `icon-primary` (the badge, the notch) or `icon-secondary` (the page, the ring), whose inline style colors it through `--icon-primary` or `--icon-secondary`, falling back to the text color; `--icon-secondary-opacity` sets how strongly the secondary part shows (the page at 1, the ring at 0.25 unless told otherwise).
