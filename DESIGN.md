# Design

The visual rules of Texttile, and the log of the visual regressions that
taught them. `AGENTS.md` holds the product's promises (mobile first, light
pages, no repainting animations). This file holds the smaller rules that keep
a screen from looking broken.

Read it before a UI change. When you fix a visual regression, add its entry
to the log and its rule to the rules in the same pull request. A rule without
an entry is fine; an entry without a rule or a guard is not finished.

## Rules

1. **A row of words stands on one baseline.** A row that mixes links and
   buttons sets `align-items: baseline`. A grid or a flex parent can stretch
   the row taller than one line. A link then keeps its word on top, and a
   button centers its word, so the button drops.
2. **A button among links wears what the links wear.** Same font, same ink,
   no padding, no box. `base.css` resets every button. Do not give one back a
   box when it stands in a row of links.
3. **A separator stays outside the link.** Never draw a middle dot or other
   separator with `::before` or `::after` on an `<a>` or `<button>`. Hover
   underlines paint under inline pseudo-elements, focus rings wrap them, and
   clicking the dot activates the neighbour. Put the separator on a
   non-interactive wrapper (such as an `<li>`) or on a non-interactive
   neighbour instead.
4. **Focus state never shifts layout below the field.** A status indicator tied
   to `:focus` or `:focus-within` reserves its line height at rest so leaving
   the field on `mousedown` does not shift buttons below it out from under the
   pointer before `mouseup`.
5. **A tab's rule is as wide as its words.** A tab has no side padding.
   The space between tabs is a margin, so the accent rule under the open tab
   ends where its label and count end. A row of tabs never wraps on a phone.
6. **A field keeps all four sides.** Never recolour one side of a field's
   frame to match the ground behind it. On a tinted band the frame stays the
   field's own colour, or the field reads as cut off.
7. **A menu opens toward its room.** A menu whose button closes a row at
   the right edge opens leftward (`right: 0`), so it stays on a phone's
   screen.
8. **A label leaves with its control.** When a breakpoint swaps one way
   through a screen for another, hide the wrapper that holds the label and
   the control, never the control alone.
9. **The warning outlives the word.** When a bar runs short of room, drop
   the state word, never the save warning. On a phone the editor keeps
   `#stateOffline` and hides only `.ed-pubstate`.

## Verifying a screen

- **Show what a reader's browser shows.** Some elements appear only when the
  browser has a capability. Headless Chromium lacks some of them, so a test
  or a screenshot never sees these elements unless you give them to it.

  | Element | Shown when | Given to the tests by |
  |:---|:---|:---|
  | Share in the footer (`#foot-share`) | `navigator.share` exists | `TexttileWeb.E2E.a_share_sheet/1` |

  Every browser test gets these by default. A test about a browser without
  one opts out with its tag (`@tag :no_share_sheet`). In your own Playwright
  probe or `visual-qa` screenshot, add the same init script:

  ```js
  navigator.share = () => Promise.resolve()
  ```

  When you add an element of this kind, add its row to the table and its
  default to `TexttileWeb.E2E`.
- **Look at both layouts.** The reader band puts its columns side by side
  from 860px. Judge it at 390px and at 1000px or more.
- **Measure the text, not the box.** A stretched box has the same top as its
  neighbours even when its word stands lower. Measure the words with a
  `Range` (`range.selectNodeContents(el)`, then `getClientRects()`).
- **Hover interactive rows.** Static screenshots show resting state only.
  Hover every link and button in a changed row to verify that underlines,
  focus rings, and hit boxes stay on the word alone.

## Regressions

Newest first. One entry per regression: what a person saw, why, why nobody
saw it before, and what guards it now.

### 2026-12-25: The phone editor lost its offline warning

- **Seen:** in review of this pass, on a phone with the line gone, the
  bar showed no "Not saved · offline"; a writer could type on unwarned.
- **Cause:** the save state moved into the phone's bar, inside
  `#stateWord` (`.st`). The phone rule that drops the state word while
  the line is gone hid the whole `.st`, warning and all.
- **Missed because:** the offline test ran at desktop width only.
- **Rule:** 9.
- **Guard:** the browser test "says so on a phone too" in
  `test/e2e/transport_flow_test.exs`.

### 2026-12-25: A comment's more menu ran off a phone's screen

- **Seen:** in review, the menu opened rightward from a button that now
  closes the row at the right edge.
- **Cause:** `.cmt-more-pop` kept `left: 0` from when the actions started
  at the left of the row.
- **Missed because:** the screenshots show the menu closed.
- **Rule:** 7.
- **Guard:** the browser test "a comment's more menu opens inside a
  phone's screen" in `test/e2e/comments_flow_test.exs`.

### 2026-12-25: "Section" stood alone from 1000 to 1023px

- **Seen:** in review, between 1000 and 1023px the phone picker's label
  showed beside the sidebar while the picker itself was hidden.
- **Cause:** the CSS hid `.setpick` from 1000px, and the wrapper's
  `lg:hidden` only took effect from 1024px.
- **Missed because:** screens were judged at 390px and 1280px.
- **Rule:** 8.
- **Guard:** the browser test "the section picker and its label leave
  together for the sidebar" in `test/e2e/settings_flow_test.exs`.

### 2026-12-25: The open tab's rule ran past its label

- **Seen:** under Entries, Comments and the editor, the accent rule of the
  open tab ("All 8", "Text") ran 8 to 13px past the words. On a phone the
  Stats windows broke "All time" onto a second row once the gaps were
  evened out.
- **Cause:** `.seg-b` and `.tab` carried side padding, and the first tab
  dropped only its left padding. The inset rule spans the padding box. The
  Stats row added a flex `gap` on top of the tabs' own spacing.
- **Missed because:** screenshots were judged at rest, and the rule's end
  was checked against the next tab, not against the words.
- **Rule:** 5.
- **Guard:** the browser test "the windows stand on one row of a phone,
  the open one's rule under its words" in `test/e2e/stats_flow_test.exs`.
  The tab rows set no side padding and `column-gap: 0`, with `flex: none;
  white-space: nowrap` on each tab (`app.css`, "ONE TAB").

### 2026-12-25: The footer's subscribe field lost its bottom edge

- **Seen:** on the reader footer the email field showed three sides of
  its frame; the bottom edge all but vanished into the band.
- **Cause:** `section.foot-band input` recoloured `border-bottom-color` to
  the band's own rule colour.
- **Missed because:** the band's tint is close to the field's frame, and
  the defect shows only at full size.
- **Rule:** 6.
- **Guard:** the override is gone; the field wears the one frame of every
  field (`base.css`, THE FIELD).

### 2026-11-28: Blurring the body editor shifted upload action buttons under the pointer

- **Seen:** clicking Remove all or Resume all in `#inlineResume` immediately
  after uploading images into the body did nothing.
- **Cause:** `.ed-foot .flag` switched from `display: inline-flex` to
  `display: none` when `.cm-content` lost focus on `mousedown`, collapsing
  `#edFoot` from 20px to 0px and moving `#inlineResume` upward before
  `mouseup` landed.
- **Missed because:** earlier padding and spacing around the editor left the
  pointer inside the button after the shift; tighter vertical rhythm exposed
  the jump.
- **Rule:** 4.
- **Guard:** `.ed-foot` reserves `min-height: 20px; line-height: 20px` at rest,
  and the browser tests "failed pictures in the text go again with one button"
  and "failed pictures in the text leave with one button" in
  `test/e2e/editor_flow_test.exs` exercise clicking `#inlineResume` straight
  from a focused body editor.

### 2026-11-27: Hovering footer links underlined the middle dot before them

- **Seen:** hovering Share or Sign in in the reader footer drew an underline
  under the middle dot before the word. The dot also sat inside the link's
  click and focus box. The same pattern existed on `.cmt-web` in the admin
  comments list.
- **Cause:** the separator came from `::before` on the `<a>` and `<button>`
  elements (`.band-out a + a::before`, `.band-out a + button::before`,
  `.band-out button + a::before`, and `.cmt-when + .cmt-web::before`). CSS
  `text-decoration` on `:hover` paints across inline pseudo-elements of the
  link or button. In addition, `button + a::before` drew a leading dot before
  Sign in when RSS was absent and Share was hidden.
- **Missed because:** earlier checks inspected resting layout and baseline
  alignment without hovering the items or checking pseudo-elements on links
  and buttons.
- **Rule:** 3.
- **Guard:** the browser tests "keeps footer separators outside the links
  and buttons" and "shows no leading separator when Sign in stands alone" in
  `test/e2e/public_site_flow_test.exs`, plus the `.cmt-web` check in
  `test/e2e/comments_flow_test.exs`.

### 2026-11-24: Share stood lower than the footer links (#131)

- **Seen:** on a wide screen, Share in the reader footer stood about 8px
  lower than RSS and Sign in.
- **Cause:** from 860px the band's grid stretched the footer row to 40px.
  The links kept their words on top, and the Share button centered its word.
- **Missed because:** headless Chromium has no `navigator.share`, so Share
  was hidden in every test and screenshot.
- **Rule:** 1.
- **Guard:** the browser test "keeps Share on the line of the links beside
  it" and the default share sheet in `TexttileWeb.E2E`.
