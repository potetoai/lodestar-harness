// KK6: every import of a function is a file of the bundle or has an exact version.
// The text is searched as it is, so an import inside a string or comment can be refused too.
import path from 'node:path'
import { Known } from './codes.mjs'

const bad = () => { throw new Known('bad-import') }
// The place behind the white space and comments at i. Each place is read once, however often it is asked.
const gaps = text => {
  const known = new Map(), ends = {}
  const find = (what, i) => { // the next line end or end of a comment, remembered
    const e = ends[what.source]
    if (e && e.from <= i && i <= e.at) return e
    what.lastIndex = i
    const m = what.exec(text)
    return ends[what.source] = { from: i, at: m ? m.index : Infinity, next: m ? what.lastIndex : -1 }
  }
  const line = /[\n\r\u2028\u2029]/g, block = /\*\//g
  return i => {
    const path = []
    while (!known.has(i)) {
      path.push(i)
      const two = text.slice(i, i + 2)
      const next = two === '//' ? find(line, i + 2).next : two === '/*' ? find(block, i + 2).next : i < text.length && /\s/.test(text[i]) ? i + 1 : -1
      if (next < 0) { known.set(i, i); break }
      i = next
    }
    const end = known.get(i)
    for (const p of path) known.set(p, end)
    return end
  }
}
const pack = String.raw`(?:@[\w.-]+/)?[\w.-]+@v?\d+\.\d+\.\d+(?:-[\w.-]+)?`
const pinned = [
  new RegExp(`^(?:npm|jsr):/?${pack}(?:/[\\w./-]*)?$`),
  new RegExp(`^https://(?:deno\\.land|esm\\.sh|cdn\\.jsdelivr\\.net|unpkg\\.com)/(?:v\\d+/)?(?:npm/|x/)?${pack}(?:/[\\w./@-]*)?(?:\\?[\\w=&,.-]*)?$`),
  /^node:[\w/]+$/,
]
const maps = /(^|\/)(deno|import_map)\.json$/

export const checkImports = (files, entry) => {
  const has = n => Object.hasOwn(files, n)
  if (!has(entry)) bad()
  const good = (spec, from, map) => {
    if (spec.length > 500 || /[\\\s]/.test(spec) || spec.includes('deps=')) return false
    if (/^\.\.?\//.test(spec)) return has(path.posix.join(path.posix.dirname(from), spec))
    if (pinned.some(p => p.test(spec))) return true
    return Boolean(map) && Object.keys(map).some(k => k === spec || (k.endsWith('/') && spec.startsWith(k)))
  }
  const map = {}
  for (const [name, text] of Object.entries(files)) {
    if (/(^|\/)(package\.json|deno\.jsonc)$/.test(name)) bad()
    if (!maps.test(name)) continue
    let o
    try { o = JSON.parse(text) } catch { bad() }
    if (['scopes', 'importMap', 'links', 'patch', 'workspace'].some(k => Object.hasOwn(o ?? {}, k))) bad()
    if (Object.keys(o?.compilerOptions ?? {}).some(k => /^jsx|^types$/.test(k))) bad()
    for (const [k, v] of Object.entries(o?.imports ?? {})) {
      if (typeof v !== 'string' || !(v.endsWith('/') && /^\.\.?\//.test(v) || good(v, name))) bad()
      map[k] = v
    }
  }
  for (const [name, text] of Object.entries(files)) {
    if (!/\.[cm]?[jt]sx?$/.test(name)) continue
    if (/@jsxImportSource|@deno-types|@ts-types|\/\/\/\s*<reference/i.test(text)) bad() // these load code too
    const specs = [], after = gaps(text)
    // each place by itself: a quote in a comment must not hide the import behind it
    for (const m of text.matchAll(/\b(from|import)/g)) {
      let i = after(m.index + m[0].length)
      if (text[i] === '"' || text[i] === "'") {
        const end = text.indexOf(text[i], i + 1)
        if (end >= 0) specs.push(text.slice(i + 1, end))
      } else if (m[1] === 'import' && text[i] === '(') {
        i = after(i + 1)
        const end = /["']/.test(text[i] ?? '') ? text.indexOf(text[i], i + 1) : -1
        if (end < 0 || !/[,)]/.test(text[after(end + 1)] ?? '')) bad()
        specs.push(text.slice(i + 1, end))
      } else if (m[1] === 'import' && text[i] === '.') { // import.defer(...) and import.source(...) load code too
        i = after(i + 1)
        const word = /^[\w$\\]*/.exec(text.slice(i, i + 50))[0]
        if (word && text[after(i + word.length)] === '(') bad()
      }
    }
    for (const m of text.matchAll(/["'`]((?:npm|jsr):[^"'`\n]*)/g)) specs.push(m[1])
    for (const s of specs) if (!good(s, name, map)) bad()
  }
}
