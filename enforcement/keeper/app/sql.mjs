// KK6, KK9: splits SQL into statements and names what each one does, for the question to the owner.
// It reads quotes and comments the way PostgreSQL does. What it does not know, it marks.
import { Known } from './codes.mjs'

const bad = () => { throw new Known('bad-sql') }
const statementsOf = text => {
  const all = [[]]
  let i = 0
  const push = (word, quoted) => all.at(-1).push({ word, quoted })
  const string = escapes => { // i stands behind the opening quote
    for (;; i++) {
      if (i >= text.length) bad()
      if (escapes && text[i] === '\\') { i++; continue }
      if (text[i] !== "'") continue
      if (text[i + 1] === "'") { i++; continue }
      i++
      // 'a' <newline> 'b' is one string, and the second half keeps the rules of the first
      const gap = /^(?:[ \t\f\v\r\n]|--[^\r\n]*)*/.exec(text.slice(i))[0]
      if (/[\r\n]/.test(gap) && text[i + gap.length] === "'") { i += gap.length; continue }
      return
    }
  }
  while (i < text.length) {
    const c = text[i], two = text.slice(i, i + 2)
    if (c === '\0' || c === '\\') bad()
    else if (/\s/.test(c)) i++
    else if (two === '--') { while (i < text.length && !/[\r\n]/.test(text[i])) i++ }
    else if (two === '/*') {
      let depth = 1
      for (i += 2; depth; ) {
        if (i >= text.length) bad()
        const t = text.slice(i, i + 2)
        if (t === '/*') { depth++; i += 2 } else if (t === '*/') { depth--; i += 2 } else i++
      }
    } else if (c === "'") { i++; string(false); push("'", true) }
    else if (c === '"') {
      const m = /^"((?:[^"]|"")*)"/.exec(text.slice(i))
      if (!m) bad()
      i += m[0].length; push(m[0], true)
    } else if (c === '$') {
      const tag = /^\$(?:[A-Za-z_\u0080-\uffff][\w\u0080-\uffff]*)?\$/.exec(text.slice(i))?.[0]
      if (tag) {
        const end = text.indexOf(tag, i + tag.length)
        if (end < 0) bad()
        i = end + tag.length; push('$$', true)
      } else i++
    } else if (/[A-Za-z_\u0080-\uffff]/.test(c)) {
      const word = /^[\w$\u0080-\uffff]+/.exec(text.slice(i))[0]
      i += word.length
      if (/^e$/i.test(word) && text[i] === "'") { i++; string(true); push("'", true) } else push(word.toLowerCase(), false)
    } else if (c === ';') { all.push([]); i++ }
    else { push(c, false); i++ }
  }
  return all.filter(s => s.length)
}

const quiet = new Set('select insert create alter comment begin commit start end set reset show values analyze explain with table'.split(' '))
const loud = new Set('drop delete truncate grant revoke update disable force owner rename role authorization execute call'.split(' '))
const plain = { create: new Set(['table', 'index', 'type', 'schema', 'sequence', 'domain']), alter: new Set(['table', 'index', 'sequence', 'type']) }
const filler = new Set('or replace temp temporary unique unlogged global local materialized recursive constraint default'.split(' '))
const small = new Set('if not exists only concurrently into from table'.split(' '))

const nameAt = (s, i) => {
  while (s[i] && !s[i].quoted && small.has(s[i].word)) i++
  let name = ''
  for (; s[i] && (s[i].quoted ? s[i].word[0] === '"' : /^[\w$\u0080-\uffff]+$/.test(s[i].word)); i += 2) {
    name += s[i].word
    if (s[i + 1]?.word !== '.') break
    name += '.'
  }
  return name
}

const describe = s => {
  const words = s.map(t => t.quoted ? '' : t.word)
  if (words.includes('copy') && words[0] === 'copy') bad()
  if (words.includes('standard_conforming_strings')) bad() // would change how the rest of the file reads
  const [first] = words
  let kind = first, table = '', object
  const on = () => { const i = words.indexOf('on'); return i < 0 ? '' : nameAt(s, i + 1) }
  if (['create', 'alter', 'drop'].includes(first)) {
    let i = 1
    while (filler.has(words[i])) i++
    object = words[i]
    kind = `${first} ${object}`
    table = ['policy', 'trigger', 'rule'].includes(object) || (object === 'index' && first === 'create') ? on() : nameAt(s, i + 1)
  } else if (['insert', 'update', 'delete', 'truncate'].includes(first)) table = nameAt(s, 1)
  else if (['grant', 'revoke'].includes(first)) table = on()
  const danger = !quiet.has(first) || (plain[first] ? !plain[first].has(object) : false)
    || words.some((w, i) => loud.has(w) && !(words[i - 1] === 'on' && ['delete', 'update'].includes(w)))
  return { kind: (kind || '?').toUpperCase(), table, danger }
}

export const readSql = text => {
  const all = statementsOf(text)
  if (!all.length) bad()
  return all.map(describe)
}
// A file with its own transaction commands may be half done after an error.
export const ownTransaction = list => list.some(s => /^(BEGIN|START|COMMIT|END|ROLLBACK|ABORT|SAVEPOINT|RELEASE|PREPARE|CALL|DO)$/.test(s.kind))
