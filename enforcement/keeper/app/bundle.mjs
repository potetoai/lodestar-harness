// KK6: every import of a function is a file of the bundle or has an exact version.
// The text is searched as it is, so an import inside a string or comment can be refused too.
import path from 'node:path'
import { Known } from './codes.mjs'

const bad = () => { throw new Known('bad-import') }
const white = /[\s\x85\u180e\u200b]/ // the last three: not for JavaScript, but for the parser of the provider (swc)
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
      const html = /^(?:<!--|-->)/.exec(text.slice(i, i + 4)) // a line comment too, in a file that is no module
      const next = html ? find(line, i + html[0].length).next : two === '//' ? find(line, i + 2).next : two === '/*' ? find(block, i + 2).next : i < text.length && white.test(text[i]) ? i + 1 : -1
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
const maps = /(^|\/)(deno|import_map)\.json$/i
const code = /\.[cm]?[jt]sx?$/
export const mapsBeside = entry => ['deno.json', 'import_map.json'].map(n => path.posix.join(path.posix.dirname(entry), n))

// What a text loads: the names as they stand in it.
const specsOf = text => {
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
  return specs
}
const isObject = o => o !== null && typeof o === 'object' && !Array.isArray(o)
const readMap = text => {
  let o
  try { o = JSON.parse(text) } catch { bad() }
  if (!isObject(o) || ['scopes', 'importMap', 'links', 'patch', 'workspace'].some(k => Object.hasOwn(o, k))) bad()
  if (Object.keys(o.compilerOptions ?? {}).some(k => /^jsx|^types$/.test(k))) bad()
  const imports = o.imports ?? {}
  if (!isObject(imports)) bad()
  for (const [k, v] of Object.entries(imports)) {
    // a key like a path or an address would send an import that looks like one thing to another
    if (!k || /^[./]|[:\\\s]/.test(k) || typeof v !== 'string' || k.endsWith('/') !== v.endsWith('/')) bad()
  }
  return imports
}
// The file that a name leads to, or null for a package with an exact version. Everything else is refused.
const targetOf = (spec, from, map, mapFile) => {
  if (spec.length > 500 || /[\\\s]/.test(spec) || spec.includes('deps=')) bad()
  if (/^\.\.?\//.test(spec)) return path.posix.join(path.posix.dirname(from), spec)
  if (spec.split(/[/?]/).some(p => /^\.+$/.test(p))) bad() // ".." in an address takes the version away
  if (pinned.some(p => p.test(spec))) return null
  const key = Object.hasOwn(map, spec) ? spec : Object.keys(map).filter(k => k.endsWith('/') && spec.startsWith(k)).sort((a, b) => b.length - a.length)[0]
  if (!key) bad()
  const rest = spec.slice(key.length)
  if (rest.split('/').some(p => /^\.+$/.test(p)) || /%/.test(rest)) bad()
  return targetOf(map[key] + rest, mapFile, {}, mapFile)
}

// The files that the entry leads to, itself included, each read with read(name).
export const reachedFrom = (entry, read, mapFile) => {
  const map = mapFile ? readMap(read(mapFile)) : {}
  // what the map names is checked also when nothing uses it
  for (const [k, v] of Object.entries(map)) if (!k.endsWith('/')) { const t = targetOf(v, mapFile, {}, mapFile); if (t && typeof read(t) !== 'string') bad() }
  const reached = new Set([entry])
  for (const name of reached) { // grows while it runs
    const text = read(name)
    if (typeof text !== 'string' || maps.test(name)) bad()
    if (code.test(name)) for (const spec of specsOf(text)) { const t = targetOf(spec, name, map, mapFile); if (t) reached.add(t) }
  }
  return reached
}

// KK18: one map directly beside the entry, and no file that no import leads to.
export const checkImports = (files, entry) => {
  const names = Object.keys(files)
  if (!Object.hasOwn(files, entry) || names.some(n => /(^|\/)(package\.json|deno\.jsonc)$/i.test(n))) bad()
  const given = names.filter(n => maps.test(n))
  if (given.length > 1 || !given.every(n => mapsBeside(entry).includes(n))) bad()
  const reached = reachedFrom(entry, n => Object.hasOwn(files, n) ? files[n] : undefined, given[0])
  if (!names.every(n => n === given[0] || reached.has(n))) bad()
}

// For the client: the entry, its map and every file they lead to. read(name) gives a text, or undefined when there is none.
export const filesOf = (entry, read) => {
  const beside = mapsBeside(entry).filter(n => read(n) !== undefined)
  if (beside.length > 1) throw new Error('two maps beside the entry')
  const reached = reachedFrom(entry, read, beside[0])
  if (beside.length) for (const [k, v] of Object.entries(readMap(read(beside[0])))) {
    const file = k.endsWith('/') ? null : targetOf(v, beside[0], {}, beside[0])
    if (file && !reached.has(file)) throw new Error(`the map names "${k}", a file that this function does not import`)
  }
  return Object.fromEntries([...beside, ...reached].map(n => [n, read(n)]))
}
