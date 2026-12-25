# Texttile

Follow [WORKFLOW.md](WORKFLOW.md) in this repository. This file adds Texttile
product rules, domain language, traps and local overrides.

Texttile is a self-hosted blog CMS for two people who write together. Phoenix,
LiveView and SQLite in one Docker image. One `/data` volume holds the database
and every uploaded file.

See `PHOENIX.md`, `DESIGN.md` (visual rules and regression log) and `IMPORT.md`
(bundle zip contract).

## Workflow overrides

- **Visual QA:** Phone first, desktop second, following `DESIGN.md`. When fixing
  a visual regression, record the entry and rule in `DESIGN.md` in the same PR.
- **Flakes:** Reproduce suspected test-order contamination with `--seed 0`.

## What makes Texttile special?

These are the promises the product is built on. Keep them intact.

### 1. Nothing is loaded from outside

A reader's browser talks only to this server: no CDN, no third-party script, no
tracker, no captcha, no hosted font, no external video player. Stats, spam
filter and mail run here. Any external browser call breaks the product.

### 2. Light enough for a slow line

Written for a phone far from a data center. Keep pages and JS small, serve
images sized to the screen, weigh every kilobyte, and ban continuously
repainting animations.

### 3. Written together

Two people edit the same entry live. Title and body have a soft GenServer lock
(not a DB column): the holder writes, the other watches live and can take over
in one click. Tiles, tags, settings and publish controls stay last-write-wins
per field.

### 4. The writer's Markdown, byte for byte

The body is plain text, never a document tree. Store exact user characters so
diffs show real edits. Never normalize/reflow Markdown or introduce ProseMirror,
TipTap or Milkdown.

### 5. Minimal, and everybody is an admin

No roles or permission matrix. Every account is an admin, invited via mailed
link (`ADMIN_USERS` on boot or Settings without deploy). Deleting an account
soft-deletes it (`deleted_at`) so bylines remain while freeing the email; to
revoke an `ADMIN_USERS` address, delete the account **and** remove it from
`ADMIN_USERS`. Settings save immediately with no Save button (except changing
your email, which requires your password).

### 6. Mobile first

Reading and writing are laid out for a phone. Wide screens add room, never a
different product. Judge UI changes on phone screenshots first.

## A small glossary

Use this language in code, UI and discussion:

- **admin** / **reader**: signed-in account (email + password, no username) /
  signed-out visitor.
- **invitation**: mailed link for first password (same flow as password reset).
- **deleted account**: row with `deleted_at` (filtered out by `Accounts.here/0`).
- **entry**: one blog post or page. Always say "entry" in UI, never "text"
  (code keeps `/admin/texts`, `TextsLive`, `Texttile.Articles`).
- **text** / **working copy** / **live version**: title + body / editor text /
  version pointed to by `live_version_id` (every reader path uses
  `Articles.as_read/1`).
- **version**: stored title + body snapshot (created on deliberate save,
  publish, handover or pre-restore; never on autosave or byte-identical text).
- **tile** / **gallery**: one photo or video / ordered set of tiles (order
  lives in `gallery_date` only).
- **rendition**: scaled image or converted video (regenerable, never backed up).
- **the lock**: soft GenServer document lock on title and body.
- **admin area**: signed-in area behind `/admin` (never "the desk").
- **installation** / **bundle**: everything under `/data` / one entry folder in
  an import/export zip (`IMPORT.md`).

## Ways to hurt yourself

1. **Corrupting SQLite copies:** Copy SQLite only via `VACUUM INTO`, `.backup`
   or `make db-pull` (with `TEXTTILE_TOKEN`), never plain `cp` on a live DB.
2. **Test mail:** Never mail personal addresses; use the local preview mailbox
   or `delivered@resend.dev` / `bounced@resend.dev`.
3. **Production / staging:** `texttile-staging` and `texttile-demo` are real
   sites. Never deploy or touch live data without approval.

## Hit every surface

Walk this list before finishing a change and state which entries applied:

- **Two texts of an entry:** Readers, list, tag archive, search, feed and
  subscriber mail read live version (`Articles.as_read/1`); signed-in admin sees
  working copy with a banner.
- **Signed in vs signed out:** Drafts answer at future URL for admin and 404
  for readers; blog password gate and feed must agree.
- **Both people:** Lock holder, read-only watcher, takeover and PubSub.
- **Reverse states:** Publish/unpublish, protect/unprotect, delete/restore,
  subscribe/unsubscribe, import/export.
- **Language:** Every user string goes through `gettext` (`mix gettext.extract
  --merge`, translate German; `mix precommit` fails if stale). Browser strings
  live in `TexttileWeb.JsStrings` -> `assets/js/i18n.js` (`data-words`).
- **Phone and desktop:** Judge together, phone first (`DESIGN.md`).
- **Settings:** Every new switch has a sensible fresh-install default and
  auto-saves without a Save button.
- **Docs:** Keep `README.md`, `IMPORT.md`, `DESIGN.md` and ADRs in sync.

## Project invariants

- **One machine, never two:** SQLite takes one writer and `/data` mounts on one
  container.
- **Isolated editor hook:** Body editor is one CodeMirror LiveView hook
  (`assets/js/body_ed.js`) taking text, remote updates and read-only flag;
  nothing else reaches into it.
- **E2E wait discipline:** Enter screens via `TexttileWeb.E2E` helpers and wait
  for live page and gallery `data-ready` before acting.
- **Squares on the reader side:** A cover on the front page and tag archive
  and every tile of an entry's gallery is a square (1:1), on a phone and on a
  desk. A layout may make one tile a larger square, never a rectangle. A lone
  picture under an entry keeps its own shape.
