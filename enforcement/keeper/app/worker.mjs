// The keeper. Started by the starter task, at boot, and by Windows after a crash. It answers every
// request in the inbox, asks the owner about writes, reports cut-off writes, and ends when nothing is open.
import fs from 'node:fs'
import path from 'node:path'
import { spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { Known } from './codes.mjs'
import { types } from './jobs.mjs'
import { bootTime, fullCheck, quickCheck, sweep } from './machine.mjs'
import { cutOff, question, texts } from './message.mjs'
import { readRequest } from './request.mjs'
import { at, config, fileOf, hashOf, limits, load, log, readOnce, save } from './store.mjs'
import * as telegram from './telegram.mjs'

const w = texts(config)
const day = 24 * 3600e3
const open = new Set(['accepted', 'asked', 'approved', 'running'])
const records = new Map()
const running = new Map() // id -> { child, ended }
const edits = new Map() // id -> the last edit of its message, so they arrive in order
const tried = new Map() // id -> when its report was last tried
const pending = new Set() // calls to Telegram that must end before the keeper does
const stuck = new Set() // inbox names that could not be removed
const state = load(at('work', 'state.json'), {})
const saveState = o => { Object.assign(state, o); save(at('work', 'state.json'), state) }
const all = f => [...records.values()].filter(f)
const asks = r => types[config.projects[r.project]?.jobs[r.job]?.type]?.asks !== false // unknown now: treat as a write
const closing = () => fs.existsSync(at('closing'))
const later = p => { const q = p.catch(e => log('telegram', e.code ?? 'error')).finally(() => pending.delete(q)); pending.add(q) }

// The agent can hold its answer open. That may not stop the keeper: the answer is written later.
const untold = new Map() // id -> { o, next, since }
const tell = (id, o) => {
  try { save(at('outbox', `${id}.json`), { id, ...o, at: new Date().toISOString() }, 4); untold.delete(id) } catch (e) {
    if (!untold.has(id)) log('answer not written yet', id, e.code)
    untold.set(id, { o, since: untold.get(id)?.since ?? Date.now(), next: Date.now() + 1000 })
  }
}
const statusOf = ({ state, code, detail, items, result }) => ({ state, code, detail, items, result })
const set = (r, o) => {
  Object.assign(r, o, { changed: Date.now() })
  save(at('work', 'records', `${r.id}.json`), r)
  const { state } = r
  tell(r.id, statusOf(r))
  log(r.id, r.project, r.job, state, r.code ?? '')
  if (r.messageId && state !== 'asked') {
    const next = (edits.get(r.id) ?? Promise.resolve()).catch(() => {}).then(() => telegram.edit(r.messageId, `${r.text}\n\n→ ${w.states[state] ?? state}`))
    edits.set(r.id, next)
    later(next)
  }
}
const final = (r, state, code, more) => set(r, { state, code, ...more })
const endOpen = (code, more, test = () => true) => {
  for (const r of all(r => open.has(r.state) && r.state !== 'running' && test(r))) final(r, code === 'machine-check' || code === 'keeper-off' ? 'failed' : 'cancelled', code, more)
}

// --- the machine (KK2 b)
let blocked = null // the items that failed
const judge = async full => {
  let result
  try { result = await (full ? fullCheck() : quickCheck()) } catch { result = { ok: false, items: ['not checked'] } }
  if (result?.ok !== true) blocked = result?.items ?? ['not checked']
  return !blocked
}
const checkMachine = async () => {
  const boot = bootTime(), last = state.check
  if (!last?.ok || Math.abs(last.boot - boot) > 10e3) {
    saveState({ check: { ok: false, boot } }) // a check that does not finish counts as failed
    if (await judge(true)) saveState({ check: { ok: true, boot } })
  }
  if (!blocked) await judge(false)
  if (!blocked) { if (state.warned) saveState({ warned: null }); return }
  await lock()
}
const lock = async () => {
  log('machine check failed:', blocked.join('; '))
  endOpen('machine-check', { items: blocked })
  const about = JSON.stringify(blocked)
  if (state.warned === about) return
  try { await telegram.send(w.check); saveState({ warned: about }) } catch (e) { log('warning not sent', e.code) }
}

// --- writes that were cut off (KK11)
// The waiting writes end first: whatever stops the keeper in between, none of them can run later.
const unknown = r => {
  const since = Date.now()
  endBehind({ project: r.project, since })
  final(r, 'unknown', 'check-production', { reported: false, since })
}
const endBehind = ({ project, since }) => endOpen('last-write-unknown', {}, o => o.project === project && asks(o) && o.received <= since)
const lastUnknown = project => all(r => r.project === project && asks(r) && ['done', 'unknown'].includes(r.state)).sort((a, b) => b.ended - a.ended)[0]?.state === 'unknown'
const report = async r => {
  tried.set(r.id, Date.now())
  await telegram.send(cutOff(config, r))
  set(r, { reported: true })
}
const reporting = new Set()
const unreported = () => all(r => r.state === 'unknown' && !r.reported)
const again = r => (r.tries ?? 1) >= 2 ? final(r, 'failed', 'cut-off') : set(r, { state: 'accepted' })
const recover = async () => {
  for (const r of all(r => r.state === 'unknown')) endBehind(r)
  const cut = all(r => r.state === 'running')
  if (!cut.length) return
  await sweep()
  for (const r of cut) if (asks(r)) { r.ended = Date.now(); unknown(r) } else again(r)
}

// --- the inbox (KK3, KK4)
const take = name => {
  const file = at('inbox', name), id = name.slice(0, -5)
  if (!records.has(id)) {
    try {
      let text
      try { text = readOnce(file, limits.bytes) } catch (e) {
        if (e.code === 'ENOENT') return
        throw e instanceof Known ? e : new Known('malformed') // whatever the agent put there
      }
      const { def, files, ...r } = readRequest(text, config)
      const type = types[def.type]
      if (!type) throw new Known('unknown-job')
      type.check?.(def, { ...r, files })
      if (closing()) throw new Known('keeper-closing')
      if (all(o => open.has(o.state)).length >= limits.waiting) throw new Known('too-many')
      const record = { ...r, id, asks: type.asks, files: Object.keys(files), received: Date.now() }
      fs.mkdirSync(at('work', 'files', id), { recursive: true })
      record.files.forEach((f, n) => save(fileOf(id, n), files[f]))
      record.hash = hashOf(record)
      records.set(id, record)
      set(record, { state: 'accepted' })
      if (blocked) final(record, 'failed', 'machine-check', { items: blocked })
    } catch (e) {
      if (!(e instanceof Known)) throw e
      tell(id, { state: 'refused', code: e.code })
      log('refused', id, e.code)
    }
  }
  try { fs.lstatSync(file).isDirectory() ? fs.rmdirSync(file) : fs.unlinkSync(file) } catch (e) { if (e.code !== 'ENOENT') stuck.add(name) }
}
const inbox = () => fs.readdirSync(at('inbox')).filter(n => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.json$/.test(n) && !stuck.has(n))

// --- the question to the owner (KK8 to KK10)
const asking = new Set()
const ask = async r => {
  const def = config.projects[r.project].jobs[r.job]
  const files = Object.fromEntries(r.files.map((name, n) => [name, fs.readFileSync(fileOf(r.id, n), 'utf8')]))
  let text
  try { text = question(config, r, def, types[def.type].describe(files, r.args, def), lastUnknown(r.project)) } catch (e) {
    if (!(e instanceof Known)) throw e
    return final(r, 'refused', e.code)
  }
  const nonce = randomBytes(16).toString('hex')
  let messageId
  try { messageId = await telegram.send(text, [[w.yes, `y:${nonce}`], [w.no, `n:${nonce}`]]) } catch {
    if (r.state === 'accepted') final(r, 'failed', 'no-network')
    return
  }
  if (r.state === 'accepted') set(r, { state: 'asked', text, nonce, messageId, sentAt: Date.now() })
  else later(telegram.edit(messageId, `${text}\n\n→ ${w.states[r.state] ?? r.state}`)) // it ended meanwhile
}
const press = q => {
  const reply = text => later(telegram.answer(q.id, text))
  const m = q.message
  if (q.from?.id !== config.owner || m?.chat?.id !== config.owner || m.chat.type !== 'private') { log('press by another'); return reply(w.notAllowed) }
  const [, yes, nonce] = /^([yn]):([0-9a-f]{32})$/.exec(q.data ?? '') ?? []
  const [r] = nonce ? all(o => o.nonce === nonce && o.messageId === m.message_id) : []
  if (!r) return reply(w.ended)
  if (r.state === 'asked' && Date.now() > r.sentAt + limits.approval) final(r, 'expired')
  if (r.state === 'expired') return reply(w.late)
  if (r.state !== 'asked') return reply(w.ended)
  reply(w.taken)
  if (yes === 'n') return final(r, 'rejected')
  if (hashOf(r) !== r.hash) return final(r, 'refused', 'changed')
  set(r, { state: 'approved', approvedAt: Date.now() })
}
const stop = new AbortController()
let listening = false
const listen = async () => {
  listening = true
  try {
    for (const u of await telegram.updates(state.offset ?? 0, stop.signal)) {
      if (u.callback_query) press(u.callback_query)
      saveState({ offset: u.update_id + 1 }) // after the press: a press that is read twice finds its request ended
    }
  } catch (e) {
    if (!['no-network', 'telegram'].includes(e.code)) throw e
    await new Promise(r => setTimeout(r, Math.min(3000, limits.retry)))
  } finally { listening = false }
}

// --- jobs
// Ending the processes of this account would also end those of a check or a start: one at a time.
let turn = Promise.resolve()
const alone = f => { const p = turn.then(f); turn = p.catch(() => {}); return p }
let failure
const start = r => alone(async () => {
  if (blocked || !await judge(false)) return lock()
  if (r.state !== 'accepted' && r.state !== 'approved') return
  if (hashOf(r) !== r.hash) return final(r, 'refused', 'changed')
  if (closing()) return
  if (asks(r)) {
    for (const u of all(o => o.state === 'unknown' && o.project === r.project)) endBehind(u)
    if (r.state !== 'approved') return
  }
  const def = config.projects[r.project].jobs[r.job]
  set(r, { state: 'running', startedAt: Date.now(), tries: (r.tries ?? 0) + 1 })
  const { SystemRoot, PATH } = process.env
  const temp = at('work', 'temp')
  const child = spawn(process.execPath, [path.join(import.meta.dirname, 'runner.mjs')], { cwd: import.meta.dirname, windowsHide: true,
    stdio: ['pipe', 'ignore', 'ignore', 'pipe'], env: SystemRoot ? { SystemRoot, PATH: `${SystemRoot}\\System32`, TEMP: temp, TMP: temp } : { PATH, TMPDIR: temp } })
  const run = { child, limit: false, swept: false }
  running.set(r.id, run)
  let out = ''
  child.stdio[3].on('data', d => { if (out.length < 1e6) out += d }).on('error', () => {})
  child.stdin.on('error', () => {})
  child.stdin.end(JSON.stringify({ id: r.id, project: r.project, job: r.job, args: r.args, files: r.files, hash: r.hash }))
  const timer = setTimeout(() => { run.limit = true; child.kill('SIGKILL') }, (def.limit ?? 60) * 1000)
  // after its limit a child of it could still hold the pipe, and "close" would not come
  run.ended = new Promise(done => child.once('error', done).once('close', done).once('exit', () => run.limit && done())).then(async () => {
    clearTimeout(timer)
    let o = {}
    try { o = JSON.parse(out) } catch {}
    r.ended = Date.now()
    if (o.state === 'done') final(r, 'done', o.code, { result: o.result })
    else if (o.state === 'failed') final(r, 'failed', o.code, { detail: o.detail })
    else if (asks(r)) { await sweepAll(r.id); unknown(r) }
    else if (run.limit) final(r, 'failed', 'time-limit')
    else if (run.swept) again(r)
    else final(r, 'failed', 'job-failed')
    running.delete(r.id)
  }).catch(e => { failure ??= e })
})
// Ends every other process of the keeper's account; read jobs that are hit start again.
const sweepAll = except => alone(async () => {
  for (const [id, run] of running) if (id !== except) run.swept = true
  await sweep()
  for (const [id, run] of running) if (id !== except && !asks(records.get(id))) run.child.kill('SIGKILL')
})

// --- the loop
const purge = () => {
  const old = (d, ms, f) => { for (const n of fs.readdirSync(at(d))) try { const p = at(d, n); if (Date.now() - fs.lstatSync(p).mtimeMs > ms) f(p, n) } catch {} }
  old('outbox', 7 * day, p => fs.unlinkSync(p))
  old('inbox', day, (p, n) => { if (n.endsWith('.tmp')) fs.unlinkSync(p) })
  old('work/temp', day, p => fs.rmSync(p, { recursive: true, force: true }))
  for (const r of all(r => !open.has(r.state) && (r.state !== 'unknown' || r.reported) && Date.now() - r.changed > 30 * day)) {
    if (r.state === 'unknown' && lastUnknown(r.project)) continue
    fs.rmSync(at('work', 'files', r.id), { recursive: true, force: true })
    fs.rmSync(at('work', 'records', `${r.id}.json`)); records.delete(r.id)
  }
}
const idle = () => !inbox().length && ![...untold.values()].some(u => Date.now() - u.since < limits.retry) && !running.size && !pending.size && !asking.size && !all(r => open.has(r.state)).length
  && (closing() || !unreported().some(r => Date.now() - r.since < limits.giveUp))

export const main = async off => {
  for (const d of ['records', 'files', 'temp']) fs.mkdirSync(at('work', d), { recursive: true })
  for (const n of fs.readdirSync(at('work', 'records'))) if (n.endsWith('.json')) { const r = load(at('work', 'records', n)); records.set(r.id, r) }
  if (off) { // main.mjs
    log('off: too many crashes')
    await recover().catch(() => log('off: cut-off jobs stay open'))
    endOpen('keeper-off')
    for (const n of inbox()) { tell(n.slice(0, -5), { state: 'failed', code: 'keeper-off' }); try { fs.unlinkSync(at('inbox', n)) } catch {} }
    for (const r of unreported()) await report(r).catch(() => {})
    return
  }
  await recover()
  for (const r of all(r => Date.now() - r.changed < 7 * day)) { // an answer that the last run could not write
    let told
    try { told = load(at('outbox', `${r.id}.json`), {}) } catch {}
    if (told?.state !== r.state) tell(r.id, statusOf(r))
  }
  await checkMachine()
  purge()
  const go = p => p.catch(e => { failure ??= e })
  while (!failure) {
    for (const n of inbox()) take(n)
    for (const [id, u] of untold) if (Date.now() > u.next) tell(id, u.o)
    if (closing()) endOpen('keeper-closing')
    for (const r of all(r => r.state === 'asked' && Date.now() > r.sentAt + limits.approval)) final(r, 'expired')
    // a yes does not wait for ever: a machine that slept must not write hours later
    for (const r of all(r => r.state === 'approved' && Date.now() > r.approvedAt + limits.approval)) final(r, 'expired')
    for (const r of all(r => r.state === 'accepted' && asks(r) && !asking.has(r.id))) { asking.add(r.id); go(ask(r).finally(() => asking.delete(r.id))) }
    for (const r of unreported()) if (!reporting.has(r.id) && Date.now() - (tried.get(r.id) ?? 0) > limits.retry) { reporting.add(r.id); later(report(r).finally(() => reporting.delete(r.id))) }
    if (!listening && all(r => r.state === 'asked').length) go(listen())
    if (!blocked) {
      for (const r of all(r => r.state === 'accepted' && !asks(r))) if (all(o => o.state === 'running' && !asks(o)).length < limits.reads) await start(r)
      for (const r of all(r => r.state === 'approved').sort((a, b) => a.approvedAt - b.approvedAt)) {
        if (r.state === 'approved' && !all(o => o.state === 'running' && asks(o)).length) await start(r) // one write at a time: ending a cut-off one ends all processes
      }
    }
    if (idle()) break
    await new Promise(r => setTimeout(r, 200))
  }
  if (failure) throw failure
  stop.abort()
}
