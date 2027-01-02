// One job in its own process: the only place that loads a production key. It hands back a state,
// a code and the listed fields through pipe 3; what a job prints goes nowhere.
import fs from 'node:fs'
import { Known } from './codes.mjs'
import { hider } from './hide.mjs'
import { types } from './jobs.mjs'
import { at, config, fileOf, hashOf, load } from './store.mjs'

const secrets = []
const addSecret = s => secrets.push(s)
const finish = out => {
  const text = JSON.stringify(hider(secrets)(out))
  const pipe = fs.createWriteStream(null, { fd: 3 })
  pipe.on('error', () => process.exit(1))
  pipe.end(text.length > 500e3 ? JSON.stringify({ state: out.state, code: 'too-much' }) : text, () => process.exit(0))
}
const pick = (row, fields) => Object.fromEntries(fields.filter(f => Object.hasOwn(row ?? {}, f)).map(f => [f, row[f]]))
const detail = d => ({
  ...(/^[0-9A-Z]{5}$/.test(d.sqlstate) && { sqlstate: d.sqlstate }),
  ...(Number.isInteger(d.position) && { position: d.position }),
  ...(Number.isInteger(d.status) && { status: d.status }),
})

let asks = true
try {
  const r = JSON.parse(fs.readFileSync(0, 'utf8'))
  const def = config.projects[r.project]?.jobs[r.job]
  // the settings can have changed since the owner said yes to them
  if (!def || !r.hash || hashOf(r) !== r.hash) { asks = false; throw new Known('changed') }
  const type = types[def.type]
  asks = type.asks
  const key = load(at('keys', `${r.project}.json`), {})[def.key]
  if (!key) throw new Known('no-key')
  addSecret(key)
  const files = Object.fromEntries(r.files.map((name, n) => [name, fs.readFileSync(fileOf(r.id, n), 'utf8')]))
  const out = await type.run({ def, args: r.args, files, key, addSecret })
  const fields = type.fields ?? def.fields ?? []
  finish({ state: 'done', result: Array.isArray(out) ? out.slice(0, def.rows ?? 100).map(row => pick(row, fields)) : pick(out, fields) })
} catch (e) {
  if (e instanceof Known && !e.unsure) finish({ state: 'failed', code: e.code, detail: detail(e.detail) })
  else finish(asks ? { state: 'unknown' } : { state: 'failed', code: e instanceof Known ? e.code : 'job-failed' })
}
