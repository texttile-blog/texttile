/* BodyEd · the body editor behind one door.

   Markdown IS the document: the editor holds a plain text buffer and
   everything it shows is a view-only decoration. It never rewrites the
   text - no normalizing, no reflowing, no cleanup - so the version
   diff only ever shows real edits.

   Live preview, the Obsidian way: on lines away from the cursor the
   syntax is hidden and the result is shown; the line with the cursor,
   and every line the selection touches, shows the raw text. That rule
   also protects mobile IME composition, because the line being
   composed on is always undecorated raw text.

   The interface, and nothing else crosses it:
   in:  the initial text (the server-rendered textarea), the posters of
        its videos (data-posters), sync_body {text}, sync_media
        {posters}, flush_body {}, set_readonly {readOnly}
   out: body_changed {text} (debounced), body_flushed {text},
        editor_activity (throttled), ask_takeover on a read-only
        pointer, and upload_state {files, news} - the one message the
        uploads speak through (see uploads.js)

   Three attributes on the host say which surface this is, and nothing
   more than that. The About field of Settings is the same editor with
   pictures and the soft lock taken out of it:
     data-event    the name the change travels under (body_changed)
     data-bar      the formatting bar this editor owns (#mdBar)
     data-files    "false" takes pictures and videos out entirely */

import {EditorState, EditorSelection, Compartment, Annotation} from "@codemirror/state"
import {EditorView, keymap, placeholder, Decoration, WidgetType, ViewPlugin} from "@codemirror/view"
import {syntaxTree, syntaxHighlighting, HighlightStyle} from "@codemirror/language"
import {defaultKeymap, history, historyKeymap} from "@codemirror/commands"
import {markdown, markdownLanguage, insertNewlineContinueMarkup, deleteMarkupBackward} from "@codemirror/lang-markdown"
import {tags} from "@lezer/highlight"
import {openLightbox} from "./lightbox.js"
import {tokensFrom, createUploads} from "./uploads.js"
import {t} from "./i18n"

/* character styling reads the theme tokens; order matters, because the
   marks' faint must win over the link's accent on shared tokens */
const mdHighlight = HighlightStyle.define([
  {tag: tags.strong, fontWeight: "700"},
  {tag: tags.emphasis, fontStyle: "italic"},
  {tag: tags.strikethrough, textDecoration: "line-through"},
  {tag: tags.heading, fontWeight: "600"},
  {tag: tags.quote, color: "var(--tt-dim)"},
  {tag: tags.monospace, fontFamily: "var(--tt-font-mono)", fontSize: "86%"},
  {tag: tags.link, color: "var(--tt-accent)", textDecoration: "underline", textUnderlineOffset: "2px"},
  {tag: tags.processingInstruction, color: "var(--tt-faint)"},
  {tag: tags.contentSeparator, color: "var(--tt-faint)"},
  {tag: tags.url, color: "var(--tt-faint)", textDecoration: "none"},
])

/* ---- the widgets the preview draws -------------------------------- */
class BulletW extends WidgetType {
  eq() { return true }
  toDOM() { const s = document.createElement("span"); s.className = "cm-mdbullet"; s.textContent = "•"; return s }
}
class HRW extends WidgetType {
  eq() { return true }
  toDOM() { const s = document.createElement("span"); s.className = "cm-mdhr"; return s }
}
class CheckW extends WidgetType {
  constructor(checked, ro) { super(); this.checked = checked; this.ro = ro }
  eq(o) { return o.checked === this.checked && o.ro === this.ro }
  ignoreEvent() { return true }
  toDOM(view) {
    const b = document.createElement("input")
    b.type = "checkbox"
    b.className = "cm-mdcheck"
    b.checked = this.checked
    b.disabled = this.ro
    b.setAttribute("aria-label", this.checked ? t("Done. Untick it.") : t("Open. Tick it off."))
    b.addEventListener("mousedown", e => e.preventDefault())   /* the caret stays where it is */
    b.addEventListener("click", e => {
      e.preventDefault()
      if (view.state.readOnly) return
      const pos = view.posAtDOM(b)
      if (!/^\[[ xX]\]$/.test(view.state.doc.sliceString(pos, pos + 3))) return
      view.dispatch({changes: {from: pos + 1, to: pos + 2, insert: this.checked ? " " : "x"}})
    })
    return b
  }
}
class ImgW extends WidgetType {
  constructor(css, title, video, url) {
    super()
    this.css = css
    this.title = title
    this.video = video
    this.url = url
  }
  eq(o) {
    return o.css === this.css && o.title === this.title &&
      o.video === this.video && o.url === this.url
  }
  toDOM() {
    const s = document.createElement("span")
    s.className = this.video ? "cm-mdimg cm-mdvid" : "cm-mdimg"
    if (this.css) s.style.backgroundImage = this.css
    s.title = this.title
    /* the url the words carry: the lightbox reads it off the widget
       that was clicked and finds its place in the row from there */
    s.dataset.url = this.url
    /* the same mark the tiles wear, so a film reads as a film here too */
    if (this.video) {
      const mark = document.createElement("span")
      mark.className = "play-badge"
      mark.setAttribute("aria-hidden", "true")
      s.appendChild(mark)
    }
    return s
  }
}

/* the containers Texttile.Videos takes */
export const VIDEO_FILE = /\.(mp4|mov|m4v|webm|avi|mkv)$/i

/* a picture or a film in the words: ![alt](url), the way the markdown
   parser reads it and the way the server writes it on an upload */
const MEDIA_REF = /!\[([^\]]*)\]\(\s*([^()\s]+)[^)]*\)/g

/* ---- the live preview --------------------------------------------- */
const HIDE = Decoration.replace({})
const remoteChange = Annotation.define()
/* the posters changed under the text: the preview redraws, and nothing
   else about the document has moved */
const mediaChanged = Annotation.define()

function buildDeco(view, resolveImage) {
  const {state} = view
  const doc = state.doc
  const ro = state.readOnly
  const deco = []
  /* every line the selection touches shows its raw syntax; the
     read-only view has no cursor, so it is a pure preview */
  const active = []
  if (!ro) for (const r of state.selection.ranges)
    active.push([doc.lineAt(r.from).from, doc.lineAt(r.to).to])
  const showRaw = (from, to) => active.some(a => from <= a[1] && to >= a[0])
  /* the line with the caret wears a class, and the stylesheet washes
     it while the body has the focus: "you are writing here" */
  if (!ro) deco.push(Decoration.line({class: "cm-caretline"}).range(doc.lineAt(state.selection.main.head).from))
  const lineCls = (pos, cls) => deco.push(Decoration.line({class: cls}).range(doc.lineAt(pos).from))
  const eachLine = (from, to, cls) => {
    for (let i = doc.lineAt(from).number, last = doc.lineAt(to).number; i <= last; i++)
      deco.push(Decoration.line({class: cls}).range(doc.line(i).from))
  }
  const hide = (from, to) => { if (to > from) deco.push(HIDE.range(from, to)) }

  for (const vr of view.visibleRanges) {
    syntaxTree(state).iterate({from: vr.from, to: vr.to, enter: n => {
      const name = n.name
      const h = /^ATXHeading([1-6])$/.exec(name)
      if (h) {
        lineCls(n.from, "cm-mdh cm-mdh" + h[1])
        if (!showRaw(n.from, n.to)) n.node.getChildren("HeaderMark").forEach((m, i) => {
          if (i === 0) {
            deco.push(Decoration.mark({class: "cm-mdhmark"}).range(m.from, Math.min(m.to + 1, n.to)))
          } else {
            hide(m.from, m.to)
          }
        })
        return   /* descend: a heading can hold emphasis */
      }
      if (name === "Emphasis" || name === "StrongEmphasis") {
        if (!showRaw(n.from, n.to)) n.node.getChildren("EmphasisMark").forEach(m => hide(m.from, m.to))
        return
      }
      if (name === "Strikethrough") {
        if (!showRaw(n.from, n.to)) n.node.getChildren("StrikethroughMark").forEach(m => hide(m.from, m.to))
        return
      }
      if (name === "InlineCode") {
        const ms = n.node.getChildren("CodeMark")
        if (ms.length === 2) {
          const raw = showRaw(n.from, n.to)
          if (!raw) ms.forEach(m => hide(m.from, m.to))
          const a = raw ? n.from : ms[0].to, b = raw ? n.to : ms[1].from
          if (b > a) deco.push(Decoration.mark({class: "cm-mdcodespan"}).range(a, b))
        }
        return false
      }
      if (name === "Image") {
        if (showRaw(n.from, n.to)) return false
        const urlN = n.node.getChild("URL")
        const url = urlN ? doc.sliceString(urlN.from, urlN.to).trim() : ""
        /* an empty target is an upload token: the raw text IS the
           placeholder, so it stays raw on every line */
        if (!url) return false
        const ms = n.node.getChildren("LinkMark")
        const alt = ms.length >= 2 ? doc.sliceString(ms[0].to, ms[1].from) : ""
        const css = resolveImage ? resolveImage(url) : null
        const widget = new ImgW(css, alt || url, VIDEO_FILE.test(url), url)
        deco.push(Decoration.replace({widget}).range(n.from, n.to))
        return false
      }
      if (name === "Link") {
        /* only a link with a written target collapses; a bare
           [reference] stays raw, brackets and all */
        if (!n.node.getChild("URL")) return
        const ms = n.node.getChildren("LinkMark")
        if (!showRaw(n.from, n.to) && ms.length >= 2) {
          hide(ms[0].from, ms[0].to)
          hide(ms[1].from, n.to)   /* "](url)", and a title if there is one */
        }
        return
      }
      if (name === "Blockquote") { eachLine(n.from, n.to, "cm-mdquote"); return }
      if (name === "QuoteMark") {
        if (!showRaw(n.from, n.to)) {
          const end = Math.min(n.to + 1, doc.lineAt(n.from).to)
          deco.push(Decoration.mark({class: "cm-mdqmark"}).range(n.from, end))
        }
        return
      }
      if (name === "ListMark") {
        /* a list line hangs: its wrapped lines start under the words,
           not under the marker. Show the honest dimmed Markdown marker
           just like headings and blockquotes. */
        lineCls(n.from, "cm-mdli")
        const txt = doc.sliceString(n.from, n.to)
        if (/^\d/.test(txt)) { deco.push(Decoration.mark({class: "cm-mdnum"}).range(n.from, n.to)); return }
        const item = n.node.parent
        if (item && item.getChild("Task")) {
          /* the checkbox line: the bullet goes with the marker */
          if (!showRaw(n.from, n.to)) hide(n.from, Math.min(n.to + 1, doc.lineAt(n.from).to))
          return
        }
        if (!showRaw(n.from, n.to)) {
          const end = doc.sliceString(n.to, n.to + 1) === " " ? n.to + 1 : n.to
          lineCls(n.from, "cm-mdul")
          deco.push(Decoration.mark({class: "cm-mdlmark"}).range(n.from, end))
        }
        return
      }
      if (name === "TaskMarker") {
        const checked = /x/i.test(doc.sliceString(n.from, n.to))
        if (checked) lineCls(n.from, "cm-mdtaskdone")
        if (!showRaw(n.from, n.to))
          deco.push(Decoration.replace({widget: new CheckW(checked, !!ro)})
            .range(n.from, Math.min(n.to + 1, doc.lineAt(n.from).to)))
        return
      }
      if (name === "FencedCode") {
        eachLine(n.from, n.to, "cm-mdcodeblock")
        lineCls(n.from, "cm-mdcbfirst")
        lineCls(n.to, "cm-mdcblast")
        return   /* descend: the fence marks take their faint from the highlighter */
      }
      if (name === "HorizontalRule") {
        if (!showRaw(n.from, n.to)) deco.push(Decoration.replace({widget: new HRW()}).range(n.from, n.to))
        return
      }
      if (name === "Table") { eachLine(n.from, n.to, "cm-mdtable"); return }
    }})
  }
  return Decoration.set(deco, true)
}

/* ---- the commands the bar and the keys share ---------------------- */
const findAbove = (state, pos, name) => {
  for (let n = syntaxTree(state).resolveInner(pos, -1); n; n = n.parent)
    if (n.name === name) return n
  return null
}
const inline = (marker, nodeName, markName) => view => {
  const {state} = view
  const r = state.selection.main
  const n = findAbove(state, r.from, nodeName) || findAbove(state, r.to, nodeName)
  if (n) {
    const ms = n.getChildren(markName)
    if (ms.length) {
      view.dispatch({changes: ms.map(m => ({from: m.from, to: m.to}))})
      view.focus()
      return true
    }
  }
  view.dispatch(state.changeByRange(rr => ({
    changes: [{from: rr.from, insert: marker}, {from: rr.to, insert: marker}],
    range: EditorSelection.range(rr.from + marker.length, rr.to + marker.length),
  })))
  view.focus()
  return true
}
const heading = view => {
  const {state} = view
  const r = state.selection.main
  const first = state.doc.lineAt(r.from)
  const cur = /^(#{1,6})\s/.exec(first.text)
  /* the title above the editor is the H1, so the cycle starts at ## */
  const next = !cur ? "## " : cur[1].length === 2 ? "### " : cur[1].length === 3 ? "#### " : ""
  const a = first.number, b = state.doc.lineAt(r.to).number
  const changes = []
  for (let i = a; i <= b; i++) {
    const l = state.doc.line(i)
    if (!l.text.trim() && a !== b) continue
    const m = /^(#{1,6})\s/.exec(l.text)
    changes.push({from: l.from, to: l.from + (m ? m[0].length : 0), insert: next})
  }
  if (changes.length) view.dispatch({changes})
  view.focus()
  return true
}
const STRIP = /^(?:>\s?|[-*+]\s\[[ xX]\]\s|[-*+]\s|\d+[.)]\s)/
const linePrefix = (test, make) => view => {
  const {state} = view
  const r = state.selection.main
  const a = state.doc.lineAt(r.from).number, b = state.doc.lineAt(r.to).number
  const lines = []
  for (let i = a; i <= b; i++) lines.push(state.doc.line(i))
  const used = lines.filter(l => l.text.trim())
  const on = used.length > 0 && used.every(l => test.test(l.text))
  const changes = []
  let k = 0
  lines.forEach(l => {
    if (!l.text.trim() && lines.length > 1) return
    if (on) {
      const m = test.exec(l.text)
      if (m) changes.push({from: l.from, to: l.from + m[0].length})
    } else {
      /* whatever block prefix is there makes way for the new one */
      const m = STRIP.exec(l.text)
      changes.push({from: l.from, to: l.from + (m ? m[0].length : 0), insert: make(k++)})
    }
  })
  if (changes.length) view.dispatch({changes})
  view.focus()
  return true
}
const link = view => {
  view.dispatch(view.state.changeByRange(r => r.empty
    ? {changes: {from: r.from, insert: "[]()"}, range: EditorSelection.cursor(r.from + 1)}
    : {changes: [{from: r.from, insert: "["}, {from: r.to, insert: "]()"}],
       range: EditorSelection.cursor(r.to + 3)}))
  view.focus()
  return true
}
const cmds = {
  bold: inline("**", "StrongEmphasis", "EmphasisMark"),
  italic: inline("*", "Emphasis", "EmphasisMark"),
  code: inline("`", "InlineCode", "CodeMark"),
  link,
  heading,
  quote: linePrefix(/^>\s?/, () => "> "),
  bullet: linePrefix(/^[-*+]\s(?!\[[ xX]\]\s)/, () => "- "),
  ordered: linePrefix(/^\d+[.)]\s/, i => (i + 1) + ". "),
  task: linePrefix(/^[-*+]\s\[[ xX]\]\s/, () => "- [ ] "),
}

/* the bar's buttons light up where the caret stands */
function activeStates(state) {
  const r = state.selection.main
  const s = {}
  for (let n = syntaxTree(state).resolveInner(r.from, -1); n; n = n.parent) {
    if (n.name === "StrongEmphasis") s.bold = true
    else if (n.name === "Emphasis") s.italic = true
    else if (n.name === "InlineCode") s.code = true
    else if (n.name === "Link") s.link = true
    else if (n.name === "Blockquote") s.quote = true
    else if (/^ATXHeading/.test(n.name)) s.heading = true
  }
  const lt = state.doc.lineAt(r.from).text
  if (/^[-*+]\s\[[ xX]\]\s/.test(lt)) s.task = true
  else if (/^[-*+]\s/.test(lt)) s.bullet = true
  else if (/^\d+[.)]\s/.test(lt)) s.ordered = true
  return s
}

/* ---- the hook ----------------------------------------------------- */
const impl = {
  mounted_core() {
    const seed = this.el.querySelector("textarea")
    const initial = seed ? seed.value : ""
    const readOnly = this.el.dataset.readonly === "true"
    /* which surface this is: see the note at the top of the file */
    this.event = this.el.dataset.event || "body_changed"
    this.barId = this.el.dataset.bar || "#mdBar"
    this.files = this.el.dataset.files !== "false"
    /* where a pasted file goes: the entry is in the address, because
       an entry takes each picture once */
    this.uploadUrl = this.el.dataset.uploadUrl
    /* the marker shapes the server reads back out of the words */
    this.tokens = tokensFrom(JSON.parse(this.el.dataset.tokens || "null"))
    /* the poster of every converted video of this text, by the url the
       body carries; the server keeps it fresh through sync_media */
    this.posters = JSON.parse(this.el.dataset.posters || "{}")
    this.el.replaceChildren()

    let debounce = null
    let lastPing = 0

    const pushText = text => {
      const now = Date.now()
      /* the ping keeps the soft lock alive, and only an editor that
         holds one has anything to say about it */
      if (this.files && now - lastPing > 2000) {
        lastPing = now
        this.pushEvent("editor_activity", {})
      }
      clearTimeout(debounce)
      debounce = setTimeout(() => { debounce = null; this.pushEvent(this.event, {text}) }, 300)
    }

    /* leaving the editor settles the debounce at once, so a click on
       Save version can never miss the last keystrokes. CodeMirror
       reports focus changes asynchronously, so the blur alone is not
       enough: the Save button's mousedown flushes synchronously,
       before the click's round trip. */
    const flushNow = () => {
      if (!debounce) return
      clearTimeout(debounce)
      debounce = null
      this.pushEvent(this.event, {text: this.view.state.doc.toString()})
    }
    /* a control that carries data-flush-body settles the debounce on
       its mousedown, before the click's round trip: a Save version or
       a Publish can never miss the last keystrokes. The attribute is
       the whole contract; the server events behind those buttons stay
       the server's own business. */
    this.onDocMousedown = e => {
      if (e.target.closest("[data-flush-body]")) flushNow()
    }
    document.addEventListener("mousedown", this.onDocMousedown, true)

    /* an inline thumbnail's backdrop: same-origin upload paths load a
       scaled rendition, never the full original; remote addresses are
       drawn as they are */
    const resolveImage = url => {
      if (!/^(https?:|data:|blob:|\/)/.test(url)) return null
      /* a video is drawn by its poster; while ffmpeg has none the
         widget is the play mark alone, and the panel below the text
         says where the conversion stands */
      if (VIDEO_FILE.test(url)) {
        const film = this.posters[url]
        return film ? `url('${film.poster.replace(/'/g, "%27")}')` : null
      }
      const scaled = url.startsWith("/uploads/")
        ? "/renditions/320/" + url.slice("/uploads/".length)
        : url
      return `url('${scaled.replace(/'/g, "%27")}')`
    }

    /* ---- the thumbnails open full size ---------------------------- */

    /* One reference of the words as the lightbox wants it: the reader
       size to show, the film to play, the file as it came. A film the
       server has not converted yet has neither, and the lightbox says
       that instead of fetching nothing. */
    const itemFor = (url, alt) => {
      if (VIDEO_FILE.test(url)) {
        const film = this.posters[url]
        return {
          video: true, alt, original: url,
          full: film ? film.full : null,
          film: film ? film.film : null,
        }
      }

      const full = url.startsWith("/uploads/")
        ? "/renditions/max/" + url.slice("/uploads/".length)
        : url
      return {video: false, alt, original: url, full}
    }

    /* every picture and film in the words, in the order they stand
       there. Read off the document and not off the screen: the widgets
       only exist for the part of the text that is in view. */
    const mediaRow = () => {
      const row = []
      for (const m of this.view.state.doc.toString().matchAll(MEDIA_REF)) {
        if (/^(https?:|\/)/.test(m[2])) row.push(itemFor(m[2], m[1]))
      }
      return row
    }

    /* A click on a thumbnail opens it instead of moving the caret. The
       line keeps its way back to the raw markdown: a click beside the
       thumbnail, or the caret arriving from either side, still shows
       the reference as it is written. */
    const thumbOf = e => {
      const thumb = e.target.closest && e.target.closest(".cm-mdimg")
      return thumb && this.el.contains(thumb) ? thumb : null
    }

    this.onThumbDown = e => { if (thumbOf(e)) e.preventDefault() }

    this.onThumbClick = e => {
      const thumb = thumbOf(e)
      if (!thumb) return
      e.preventDefault()
      const row = mediaRow()
      const at = row.findIndex(item => item.original === thumb.dataset.url)
      /* held, so the editor takes it with it: the dialog lives on the
         body, outside everything LiveView tears down */
      this.lightbox = openLightbox(row, at < 0 ? 0 : at)
    }

    this.el.addEventListener("mousedown", this.onThumbDown)
    this.el.addEventListener("click", this.onThumbClick)

    const livePreview = ViewPlugin.fromClass(class {
      constructor(view) { this.deco = buildDeco(view, resolveImage) }
      update(u) {
        if (u.docChanged || u.selectionSet || u.viewportChanged ||
            u.startState.readOnly !== u.state.readOnly ||
            u.transactions.some(t => t.annotation(mediaChanged)))
          this.deco = buildDeco(u.view, resolveImage)
      }
    }, {decorations: v => v.deco})

    const roComp = new Compartment()
    const roExt = ro => [EditorState.readOnly.of(ro), EditorView.editable.of(!ro)]
    const fixed = [
      EditorView.lineWrapping,
      syntaxHighlighting(mdHighlight),
      livePreview,
      placeholder(this.el.dataset.placeholder || "Write with Markdown."),
      EditorView.contentAttributes.of({"aria-label": this.el.dataset.label || t("Body, Markdown")}),
      keymap.of([
        {key: "Mod-b", run: cmds.bold},
        {key: "Mod-i", run: cmds.italic},
        {key: "Mod-k", run: cmds.link},
        /* Escape is the way out of the words. The writing surface takes
           Tab as a character, so without this the body is a room with
           only a mouse for a door. Leaving flushes what is unsaved,
           through the focus listener below. */
        {key: "Escape", run: v => { v.contentDOM.blur(); return true }},
        {key: "Enter", run: insertNewlineContinueMarkup},
        {key: "Backspace", run: deleteMarkupBackward},
        ...historyKeymap,
        ...defaultKeymap,
      ]),
      EditorView.updateListener.of(u => {
        if (u.docChanged && !u.transactions.some(t => t.annotation(remoteChange)))
          pushText(u.state.doc.toString())
        if (u.focusChanged && !u.view.hasFocus) flushNow()
        if (u.docChanged || u.selectionSet) this.paintBar(activeStates(u.state))
      }),
      /* a surface without pictures lets the browser have the file: it
         has nowhere to put one, and swallowing the drop would be a
         promise it cannot keep */
      EditorView.domEventHandlers({
        paste: e => {
          if (!this.files) return false
          const fs = [...((e.clipboardData && e.clipboardData.files) || [])].filter(f => /^(image|video)\//.test(f.type))
          if (!fs.length) return false
          e.preventDefault()
          this.uploadFiles(fs)
          return true
        },
        drop: (e, v) => {
          if (!this.files) return false
          const fs = [...((e.dataTransfer && e.dataTransfer.files) || [])].filter(f => /^(image|video)\//.test(f.type))
          if (!fs.length) return false
          e.preventDefault()   /* the outer dropzone sees this and stands down */
          if (v.state.readOnly) { this.pushEvent("ask_takeover", {}); return true }
          const pos = v.posAtCoords({x: e.clientX, y: e.clientY})
          if (pos != null) v.dispatch({selection: {anchor: pos}})
          v.focus()
          this.uploadFiles(fs)
          return true
        },
      }),
    ]
    const mkState = (text, ro) => EditorState.create({
      doc: text,
      extensions: [history(), roComp.of(roExt(ro)), markdown({base: markdownLanguage}), fixed],
    })
    this.view = new EditorView({parent: this.el, state: mkState(initial, readOnly)})

    /* the read-only body is not focusable, so the takeover ask hangs
       on the pointer. On click, not mousedown: a dialog opened during
       mousedown would catch the very click that opened it on its own
       scrim and close again before the hand leaves the mouse. */
    this.el.addEventListener("click", () => {
      if (this.files && this.view.state.readOnly) this.pushEvent("ask_takeover", {})
    })

    /* the formatting bar: mousedown is swallowed so the caret never
       leaves the text, and the click runs the same command the
       keyboard would. In the read-only state the command asks for the
       takeover instead. */
    const bar = document.querySelector(this.barId)
    if (bar) {
      bar.addEventListener("mousedown", e => { if (e.target.closest(".mdb")) e.preventDefault() })
      bar.addEventListener("click", e => {
        const b = e.target.closest(".mdb")
        if (b) {
          const det = b.closest("details")
          if (det) det.open = false
          this.cmd(b.dataset.cmd)
        }
      })
    }

    this.handleEvent("sync_body", ({text}) => this.sync(text))
    /* the takeover's flush: whatever still sits in the debounce goes
       to the server right now */
    this.handleEvent("flush_body", () => {
      clearTimeout(debounce)
      debounce = null
      this.pushEvent("body_flushed", {text: this.view.state.doc.toString()})
    })
    /* a conversion finished somewhere: the posters come along, and the
       preview draws them. No change to the document, so nothing saves. */
    this.handleEvent("sync_media", ({posters}) => {
      this.posters = posters || {}
      this.view.dispatch({annotations: mediaChanged.of(true)})
    })
    this.handleEvent("set_readonly", ({readOnly: ro}) => {
      this.view.dispatch({effects: roComp.reconfigure(roExt(ro))})
      if (ro && this.view.hasFocus) this.view.contentDOM.blur()
    })

    if (this.files) this.mountUploads()
  },

  /* ---- images into the body ----------------------------------------
     The queue, the requests and the token rewriting live in uploads.js;
     what stands here is only the wiring to this page. The panel under
     the text is server-rendered from the body; its Retry / Remove /
     Cancel buttons, Resume all and Remove all land here, because the file
     and the running request live only in this browser. */
  mountUploads() {
    this.uploader = createUploads({
      tokens: this.tokens,
      uploadUrl: this.uploadUrl,
      csrf: () => {
        const meta = document.querySelector("meta[name='csrf-token']")
        return meta && meta.getAttribute("content")
      },
      maxMb: () => parseInt(this.el.dataset.maxUploadMb, 10) || 512,
      editor: {
        readOnly: () => this.view.state.readOnly,
        refuse: () => this.pushEvent("ask_takeover", {}),
        doc: () => this.view.state.doc.toString(),
        insert: text => this.insertText(text),
        swap: (from, to) => this.swap(from, to),
      },
      notify: state => this.pushEvent("upload_state", state),
    })

    /* the parts of the page this editor may touch, named on the host
       the way data-bar already is: the reach and the interface are the
       same list of attributes */
    const wrap = this.el.dataset.dropzone && document.querySelector(this.el.dataset.dropzone)
    const flag = this.el.dataset.dropFlag && document.querySelector(this.el.dataset.dropFlag)
    const carriesFiles = dt => !!dt && [...(dt.types || [])].indexOf("Files") >= 0
    const show = on => {
      if (wrap) wrap.classList.toggle("body-drop", on)
      if (flag) flag.hidden = !on
    }
    if (wrap) {
      ;["dragenter", "dragover"].forEach(ev => wrap.addEventListener(ev, e => {
        if (!carriesFiles(e.dataTransfer)) return
        e.preventDefault()
        e.dataTransfer.dropEffect = "copy"
        show(true)
      }))
      wrap.addEventListener("dragleave", e => {
        if (!e.relatedTarget || !wrap.contains(e.relatedTarget)) show(false)
      })
      wrap.addEventListener("drop", e => {
        show(false)
        if (e.defaultPrevented) return   /* the editor already took it */
        if (!carriesFiles(e.dataTransfer)) return
        e.preventDefault()
        const files = [...e.dataTransfer.files].filter(f => /^(image|video)\//.test(f.type))
        if (!files.length) return
        this.view.focus()
        this.uploadFiles(files)
      })
    }

    const picker = this.picker()
    if (picker) {
      picker.addEventListener("change", () => {
        const files = [...picker.files].filter(f => /^(image|video)\//.test(f.type))
        picker.value = ""
        if (!files.length) return
        this.view.focus()
        this.uploadFiles(files)
      })
    }

    this.onPanelClick = e => {
      const b = e.target.closest("[data-img-action]")
      if (!b) return
      const name = b.dataset.imgFile
      const action = b.dataset.imgAction
      if (action === "retry") this.uploader.retry(name)
      /* every file the panel offers a Retry for */
      else if (action === "retry-all")
        document.querySelectorAll("#inlineImgs [data-img-action=retry]").forEach(r => this.uploader.retry(r.dataset.imgFile))
      /* every failed file, its marker out of the text */
      else if (action === "remove-all")
        document.querySelectorAll("#inlineImgs [data-img-action=remove]").forEach(r => this.uploader.remove(r.dataset.imgFile, "remove"))
      else this.uploader.remove(name, action)
    }
    document.addEventListener("click", this.onPanelClick)
  },

  uploadFiles(files) {
    this.uploader.add(files)
  },

  /* writing into the body without losing the caret: the token lands at
     the caret with clean blank lines around it */
  insertText(text) {
    const view = this.view
    const r = view.state.selection.main
    const doc = view.state.doc.toString()
    const before = doc.slice(0, r.from)
    const after = doc.slice(r.to)
    const lead = !before ? "" : /\n\n$/.test(before) ? "" : /\n$/.test(before) ? "\n" : "\n\n"
    const tail = !after ? "" : /^\n\n/.test(after) ? "" : /^\n/.test(after) ? "\n" : "\n\n"
    const ins = lead + text + tail
    view.dispatch({
      changes: {from: r.from, to: r.to, insert: ins},
      selection: {anchor: r.from + ins.length},
    })
  },

  swap(from, to) {
    const doc = this.view.state.doc.toString()
    const at = doc.indexOf(from)
    if (at < 0) return false
    this.view.dispatch({changes: {from: at, to: at + from.length, insert: to}})
    return true
  },

  destroyed_core() {
    if (this.view) this.view.destroy()
    if (this.onDocMousedown) document.removeEventListener("mousedown", this.onDocMousedown, true)
    if (this.onPanelClick) document.removeEventListener("click", this.onPanelClick)
    if (this.onThumbDown) this.el.removeEventListener("mousedown", this.onThumbDown)
    if (this.onThumbClick) this.el.removeEventListener("click", this.onThumbClick)
    if (this.lightbox) this.lightbox.close()
    if (this.uploader) this.uploader.abortAll()
  },

  /* the model changed around the editor: the smallest change that gets
     there, so everything around it, the caret included, maps through
     instead of resetting */
  sync(text) {
    const view = this.view
    const cur = view.state.doc.toString()
    if (cur === text) return
    let a = 0, b = cur.length, b2 = text.length
    while (a < b && a < b2 && cur.charCodeAt(a) === text.charCodeAt(a)) a++
    while (b > a && b2 > a && cur.charCodeAt(b - 1) === text.charCodeAt(b2 - 1)) { b--; b2-- }
    view.dispatch({
      changes: {from: a, to: b, insert: text.slice(a, b2)},
      annotations: remoteChange.of(true),
    })
  },

  cmd(name) {
    if (this.view.state.readOnly) {
      if (this.files) this.pushEvent("ask_takeover", {})
      return
    }
    if (name === "image") {
      if (!this.files) return
      const picker = this.picker()
      if (picker) picker.click()
      return
    }
    const c = cmds[name]
    if (c) c(this.view)
  },

  /* the file picker this editor owns, named on the host */
  picker() {
    return this.el.dataset.picker ? document.querySelector(this.el.dataset.picker) : null
  },

  paintBar(states) {
    document.querySelectorAll(`${this.barId} .mdb`).forEach(b =>
      b.classList.toggle("on", !!states[b.dataset.cmd]))
  },
}

export function mount(hook) {
  Object.assign(hook, impl)
  hook.mounted_core()
}
