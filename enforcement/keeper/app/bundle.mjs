// KK6: every import of a function is a file of the bundle or has an exact version.
// The text is searched as it is, so an import inside a string or comment can be refused too.
import path from 'node:path'
import { Known } from './codes.mjs'

const bad = () => { throw new Known('bad-import') }
const gap = String.raw`(?:\s|/\*(?:[^*]|\*(?!/))*\*/|//[^\n\r\u2028\u2029]*[\n\r\u2028\u2029])*`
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
    if (/[\\\s]/.test(spec) || spec.includes('deps=')) return false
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
    const specs = [...text.matchAll(new RegExp(`\\b(?:from|import)${gap}(["'])([\\s\\S]*?)\\1`, 'g'))].map(m => m[2])
    for (const m of text.matchAll(new RegExp(`\\bimport${gap}\\(${gap}`, 'g'))) {
      const rest = /^(["'])([^"'\n]*)\1\s*[,)]/.exec(text.slice(m.index + m[0].length))
      if (!rest) bad()
      specs.push(rest[2])
    }
    // import.defer(...) and import.source(...) load code too
    for (const m of text.matchAll(new RegExp(`\\bimport${gap}\\.${gap}(\\w*)`, 'g'))) if (m[1] !== 'meta') bad()
    for (const m of text.matchAll(/["'`]((?:npm|jsr):[^"'`\n]*)/g)) specs.push(m[1])
    for (const s of specs) if (!good(s, name, map)) bad()
  }
}
