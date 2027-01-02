// KK6, KK9: splits SQL into statements and names what each one does, for the question to the owner.
// It reads quotes and comments the way PostgreSQL does. What it does not know, it marks.
import { Known } from './codes.mjs'

const bad = () => { throw new Known('bad-sql') }
// PostgreSQL has capitals and white space in ASCII only; what JavaScript adds to them belongs to names there
const lower = s => s.replace(/[A-Z]/g, c => c.toLowerCase())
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
    else if (/[ \t\n\r\f\v]/.test(c)) i++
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
      if (/^u$/i.test(word) && /^&["']/.test(text.slice(i, i + 2))) bad() // U&"..." writes a name in codes: it would show another one
      if (/^e$/i.test(word) && text[i] === "'") { i++; string(true); push("'", true) } else push(lower(word), false)
    } else if (c === ';') { all.push([]); i++ }
    else { push(c, false); i++ }
  }
  return all.filter(s => s.length)
}

const set = text => new Set(text.split(/\s+/))
const quiet = set('select insert create alter comment begin commit start end set reset show values analyze explain with table')
const loud = set('drop delete truncate grant revoke update disable force owner rename role authorization execute call merge')
const plain = { create: set('table index type schema sequence domain'), alter: set('table index sequence type') }
const loudAlter = set('type using attach trigger rule inherit detach replica schema tablespace logged unlogged')
const plainSettings = set('lock_timeout statement_timeout idle_in_transaction_session_timeout client_min_messages')
const filler = set('or replace temp temporary unique unlogged global local materialized recursive constraint default')
const small = set('if not exists only concurrently into from table')
// What may stand before a "(": words of the language, types, and functions of PostgreSQL that only compute.
const harmless = set(`values in exists any some all as and or not on using from to where when then else case select distinct with
 row array lateral only having returning union except intersect like ilike between limit offset default unique check exclude cast
 varchar char character varying numeric decimal bit time timestamp timestamptz interval float vector
 count sum min max avg coalesce nullif greatest least now lower upper length char_length trim btrim ltrim rtrim replace substring substr left right
 concat concat_ws md5 round floor ceil ceiling abs extract overlay position date_trunc date_part to_char to_date to_timestamp to_number to_json to_jsonb
 json_build_object jsonb_build_object json_build_array jsonb_build_array json_agg jsonb_agg array_agg string_agg row_number rank dense_rank
 unnest generate_series gen_random_uuid current_timestamp current_time localtimestamp clock_timestamp`)
// These are words of the language only behind another one; alone they can be the name of a function.
const pairs = { key: set('primary foreign'), by: set('partition order group'), range: set('by as'), list: set('by'), hash: set('by using'), enum: set('as'), identity: set('as'),
  btree: set('using'), gin: set('using'), gist: set('using'), brin: set('using'), over: set(')'), filter: set(')'), group: set('within') }

const isName = t => Boolean(t) && (t.quoted ? t.word[0] === '"' : /^[\w$\u0080-\uffff]+$/.test(t.word))
const nameFrom = (s, i) => { // [name, the place behind it]
  for (const most = i + 5; i < most && s[i] && !s[i].quoted && small.has(s[i].word); ) i++
  let name = ''
  while (isName(s[i])) {
    name += s[i++].word
    if (s[i]?.word !== '.') break
    name += '.'; i++
  }
  return [name, i]
}
const nameAt = (s, i) => nameFrom(s, i)[0]
const namesFrom = (s, i) => { // a, b(int, text), c
  const names = []
  for (;;) {
    const [name, next] = nameFrom(s, i)
    if (name) names.push(name)
    let depth = 0
    for (i = next; s[i] && (depth || s[i].word !== ','); i++) depth += { '(': 1, ')': -1 }[s[i].word] ?? 0
    if (!s[i]) return names
    i++
  }
}
// The tables a statement reads. Too many names are harmless here (a WITH part is named too), a missing one is not.
const special = set('extract substring trim overlay') // extract(day from x) reads no table
const query = set('select with table values (')
// Reserved words, so behind a "." alone they can be a name. None of them can stand in a join condition.
const listEnd = set('where group having window order limit offset fetch for union intersect except returning do')
const readsOf = (s, words, from) => {
  const names = new Set()
  const add = i => {
    while (words[i] === '(' || words[i] === 'only' || words[i] === 'lateral') i++
    if (!isName(s[i]) || (!s[i].quoted && /^(\d|select$|with$|values$)/.test(words[i]))) return
    const [name, next] = nameFrom(s, i)
    if (name && words[next] !== '(') names.add(name)
  }
  const deletes = words.includes('delete') || words.includes('merge')
  const open = [] // the brackets around this place
  let list = false // between "from" and its end: each comma has a table behind it
  for (let i = 1; i < s.length; i++) {
    const w = words[i], before = words[i - 1]
    if (w === '(') { open.push({ at: i, list }); list = false }
    else if (w === ')') list = open.pop()?.list ?? false
    else if (w === ',') { if (list) add(i + 1) }
    else if (listEnd.has(w)) { if (before !== '.') list = false }
    else if (w === 'join' || (w === 'table' && i > from && before !== 'returns') || (w === 'partition' && words[0] === 'alter')) add(i + 1)
    else if (w === 'using' && deletes) { list = true; add(i + 1) }
    else if (w === 'from') {
      const at = open.at(-1)?.at
      if (at && special.has(words[at - 1]) && words[at - 2] !== 'into' && !query.has(words[at + 1])) continue
      if (before === 'distinct' && (words[i - 2] === 'is' || (words[i - 2] === 'not' && words[i - 3] === 'is'))) continue
      if (before === 'values' && words[i - 2] === 'for') continue // the bounds of a partition
      list = true; add(i + 1)
    }
  }
  return [...names]
}
// The functions a statement calls, but the harmless ones.
const callsOf = (s, index) => {
  const names = new Set()
  for (let i = 1; i < s.length; i++) {
    if (s[i].word !== '(' || !isName(s[i - 1])) continue
    let from = i - 1
    while (s[from - 1]?.word === '.' && isName(s[from - 2])) from -= 2
    const name = s.slice(from, i).map(t => t.word).join(''), before = s[from - 1]?.word ?? ''
    if (['into', 'table', 'references', 'exists'].includes(before)) continue // a table and its columns
    if (index && (before === 'on' || (before === 'only' && s[from - 2]?.word === 'on'))) continue
    if (harmless.has(name.replace(/^pg_catalog\./, '')) || (Object.hasOwn(pairs, name) && pairs[name].has(before))) continue
    names.add(name)
  }
  return [...names]
}

const describe = s => {
  const words = s.map(t => t.quoted ? '' : t.word)
  const [first] = words
  if (first === 'copy') bad()
  if (s.some(t => t.word.replaceAll('"', '') === 'standard_conforming_strings')) bad() // would change how SQL reads
  const isObject = ['create', 'alter', 'drop'].includes(first)
  let kind = first, from = 1, object, tables
  const on = () => { const i = words.indexOf('on'); return i < 0 ? [] : [nameAt(s, i + 1)] }
  if (isObject) {
    while (filler.has(words[from])) from++
    object = words[from]
    kind = `${first} ${object}`
    if (object === 'owned') from++ // drop owned by
    tables = ['policy', 'trigger', 'rule'].includes(object) || (object === 'index' && first === 'create') ? on()
      : first === 'drop' ? namesFrom(s, from + 1) : [nameAt(s, from + 1)]
  } else if (first === 'refresh') tables = [nameAt(s, words.indexOf('view') + 1)]
  else if (first === 'reassign') tables = namesFrom(s, 3).slice(0, 1)
  else if (first === 'truncate') tables = namesFrom(s, 1)
  else if (['grant', 'revoke'].includes(first)) { // on what, or which roles
    const to = words.indexOf(first === 'grant' ? 'to' : 'from'), at = words.indexOf('on')
    const what = s.slice(at < 0 ? 1 : at + 1, to < 0 ? s.length : to)
    if (at >= 0 && what[0]?.word === 'table') what.shift()
    tables = [what.map(t => t.word).join(' ').replace(/ ?([.()]) ?/g, '$1').replaceAll(' ,', ',')]
  } else if (['select', 'values', 'with', 'explain', 'do'].includes(first)) tables = []
  else tables = [nameAt(s, 1)]

  let danger = !quiet.has(first) || (plain[first] ? !plain[first].has(object) : false)
  const holdsQuery = first === 'create' && ['table', 'schema'].includes(object)
  const nested = (!isObject || holdsQuery) && !['grant', 'revoke', 'comment'].includes(first)
  for (let i = 1; i < s.length; i++) {
    const before = words[i - 1]
    if (['delete', 'update'].includes(words[i]) && before === 'on') continue
    if (loud.has(words[i])) danger = true
    if (nested && ['delete', 'update', 'insert', 'merge'].includes(words[i]) && !['do', 'for', 'key', 'then'].includes(before)) tables.push(nameAt(s, i + 1))
    if (words[i] === 'into' && !['insert', 'merge'].includes(before)) { // select ... into makes a table
      danger = true
      let at = i + 1
      while (filler.has(words[at])) at++
      tables.push(nameAt(s, at))
    }
  }
  const known = new Set(tables)
  const reads = ['grant', 'revoke', 'comment'].includes(first) ? [] : readsOf(s, words, isObject ? from : 0).filter(n => !known.has(n))
  // a copy of a table can open to many what only few may read
  if ((reads.length || words.includes('select')) && (first === 'create' || words.includes('insert'))) danger = true
  if (first === 'explain' && (words.includes('create') || words.includes('refresh'))) danger = true // with ANALYZE it runs
  if (first === 'create' && object === 'schema' && words.indexOf('create', from) > 0) danger = true
  if (first === 'alter' && words.some((w, i) => i > from && loudAlter.has(w) && words[i - 1] !== 'column')) danger = true
  if (['set', 'reset'].includes(first) && !plainSettings.has(words[['local', 'session'].includes(words[1]) ? 2 : 1])) danger = true
  const calls = callsOf(s, first === 'create' && object === 'index')
  if (calls.length) danger = true
  const cascade = words.some((w, i) => w === 'cascade' && !(['delete', 'update'].includes(words[i - 1]) && words[i - 2] === 'on'))
  const showCalls = nested || plain[first]?.has(object)
  const table = [[...new Set(tables.filter(Boolean))].join(', '), cascade ? 'CASCADE' : '', showCalls ? calls.map(c => `${c}()`).join(', ') : '',
    reads.length ? `reads ${reads.join(', ')}` : ''].filter(Boolean).join(' ')
  return { kind: (kind || '?').toUpperCase(), table, danger }
}

export const readSql = text => {
  const all = statementsOf(text)
  if (!all.length) bad()
  return all.map(describe)
}
// KK19: a migration runs in the keeper's transaction, so it has no commands for one. The END of a function
// body written as BEGIN ATOMIC is taken for one too; such a function is written with $$.
export const hasTransaction = text => statementsOf(text).some(([a, b]) => !a.quoted
  && (/^(begin|start|commit|end|rollback|abort|savepoint|release)$/.test(a.word) || (a.word === 'prepare' && !b?.quoted && b?.word === 'transaction')))
// A file with its own transaction commands may be half done after an error.
export const ownTransaction = list => list.some(s => /^(BEGIN|START|COMMIT|END|ROLLBACK|ABORT|SAVEPOINT|RELEASE|PREPARE|CALL|DO)$/.test(s.kind))
