# nel brand and style guide

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/nel-wordmark.svg">
  <img src="brand/nel-wordmark-ink.svg" alt="nel" width="280">
</picture>

"Nel" is informal Mexican Spanish for "no". That is what the app does: it says no to the endless feed and leaves the rest alone. The brand works the same way: one wide word, said once.

The whole guide on one page, in Spanish. The rest of this document has the same rules in English, with more detail.

[![nel brand guide on one page: logo, misuse, colour, type, interface and voice](brand/brand-guide-es.png)](brand/brand-guide-es.png)

## Logo

The word is the logo. There is no separate symbol. It is always lowercase, in text too: "nel", even at the start of a sentence. (`Nel` is only for code: target, scheme and Swift names.)

| File | Use |
|---|---|
| [`nel-wordmark.svg`](brand/nel-wordmark.svg) | Tangerine, on dark backgrounds. The default. |
| [`nel-wordmark-ink.svg`](brand/nel-wordmark-ink.svg) | Ink, on white or Tangerine |
| [`nel-wordmark-white.svg`](brand/nel-wordmark-white.svg) | White, on black, when only one colour is possible |
| [`nel-icon.svg`](brand/nel-icon.svg) | The app icon, square. iOS rounds the corners. |

![Clear space around the wordmark](brand/clear-space.svg)

- **Clear space:** the width of the letter "l" on every side.
- **Minimum width:** 16 px for the wordmark and for the icon.

**Approved versions**, left to right: official, inverted, on white, one colour.

![Approved versions](brand/versions.svg)

**Not like this**, left to right: white on Tangerine, Tangerine on white, stretched, with a full stop.

![Misuse](brand/misuse.svg)

Also no gradients, shadows or outlines, and do not retype the word: use the files.

### App icon

The shipped files are in `App/Assets.xcassets/AppIcon.appiconset`. Light and dark use the same image, Tangerine on Ink. The tinted one is white on black, and iOS adds the colour.

## Colour

| Name | Hex | RGB | Use |
|---|---|---|---|
| Ink | `#141416` | 20, 20, 22 | Background of the icon and of brand material |
| Tangerine | `#FFA063` | 255, 160, 99 | Logo, accent, main action |
| White | `#FFFFFF` | 255, 255, 255 | Text on Ink |

| Pair | Contrast | |
|---|---|---|
| White on Ink | 18.4:1 | Yes |
| Tangerine on black | 10.5:1 | Yes |
| Tangerine on Ink, or Ink on Tangerine | 9.2:1 | Yes |
| Tangerine and white, either way round | 2.0:1 | Never |

Use Tangerine sparingly. In the app it is the accent colour (`AccentColor`); every other colour is the system's own, including red for destructive actions. Do not use colour as the only signal.

## Type

- **Unbounded ExtraBold** is for the logo and for short headlines outside the app, at 24 px or larger. It is [on Google Fonts](https://fonts.google.com/specimen/Unbounded). The app does not bundle it, and the logo files are outlines, so they do not need it.
- **San Francisco**, the system font, is for everything inside the app. Always use text styles (`.footnote`, `.subheadline`, `.title3`), never fixed sizes, so Dynamic Type works. Rule names in Diagnostics are monospaced.
- Outside the app, body text uses the reader's system font.

## Interface

The interface is always dark. The sites follow the iPhone's light or dark setting. nel is the frame, so it stays small and quiet.

- **System controls first.** Do not redraw what iOS already has.
- **One main action per screen**, Tangerine with dark text: `.foregroundStyle(Color(.systemBackground))`, never white.
- **Touch targets** are at least 44 × 44 pt.
- **Bars** use the system bar material. Loading is a 2 pt Tangerine line under the bar.
- **Shapes:** capsules for compact buttons, 22 pt corners for toasts.
- **Icons** are SF Symbols, in the same weight as the text next to them. An icon with no visible label needs an accessibility label.
- **Motion** is short and explains a change: `.snappy`. Toasts slide in from the top and leave after 2 seconds. With Reduce Motion on, they fade.

## Voice

Short sentences that say what happens. nel does not celebrate, scold or promise a better life. The name is the only joke.

| Yes | No |
|---|---|
| Removes ads from Home. | Enjoy an ad-free experience. |
| Can’t open Instagram | Oops! Something went wrong |
| A single reel still opens, for example from a message. | Take back control of your time. |

- Say what a filter leaves alone, not only what it hides.
- When something fails, say what failed and what to do next.
- Write every string in English and Spanish. In Spanish, use "tú".
- Buttons name the action: "Try again", "Sign out and clear".

## Instagram and X

Write their names as plain text to say what nel opens. Do not use their logos, colours or lettering, and do not suggest that nel is theirs or approved by them.
