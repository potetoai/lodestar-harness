// The real worker against a fake Telegram server and made-up jobs.
import { describe, it as test } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { randomUUID } from 'node:crypto'
import { KEY, TOKEN, keeper, sleep, until } from './harness.mjs'

const opts = { timeout: 60000 }
const alive = pid => { try { process.kill(pid, 0); return true } catch { return false } }
const noSecret = k => {
  const all = k.written()
  const b64 = s => Buffer.from(s).toString('base64')
  for (const s of [KEY, TOKEN, 'fetched-secret-123456']) {
    for (const form of [s, encodeURIComponent(s), b64(s), JSON.stringify(s).slice(1, -1), JSON.stringify(JSON.stringify(s)).slice(3, -3)]) assert.ok(!all.includes(form), `found ${form}`)
  }
}

describe('worker', { concurrency: 4 }, () => {
test('KK7 KK16 a read job runs without a question; the keeper ends when idle', opts, async t => {
  const k = await keeper(t)
  const run = k.start(), id = k.ask('look', { name: 'a' })
  assert.deepEqual((await k.reach(id, 'done')).result, { n: 1 })
  assert.equal(await run.ended, 0)
  assert.equal(k.tg.calls.length, 0)
  assert.deepEqual(fs.readdirSync(k.at('inbox')), [])
})

test('KK3 refused requests load no key and run nothing', opts, async t => {
  const k = await keeper(t)
  fs.rmSync(k.at('keys', 'shop.json'))
  const bad = [k.ask('nope'), k.ask('look', { name: '--x' }), k.ask('look', { name: 'a' }, { query: 'x' })]
  const [big, broken, folder] = [randomUUID(), randomUUID(), randomUUID()]
  k.put(big, JSON.stringify({ project: 'shop', job: 'look', args: { name: 'a'.repeat(5e6) } }))
  k.put(broken, '{')
  fs.mkdirSync(k.at('inbox', `${folder}.json`))
  assert.equal(await k.start().ended, 0)
  assert.deepEqual(bad.map(i => k.status(i).code), ['unknown-job', 'bad-argument', 'malformed'])
  assert.equal(k.status(big).code, 'too-big')
  assert.equal(k.status(broken).code, 'malformed')
  assert.equal(k.status(folder).code, 'malformed')
  assert.deepEqual(k.calls(), [])
})

test('KK4 a link in the inbox is refused', opts, async t => {
  const k = await keeper(t)
  fs.writeFileSync(k.at('other.txt'), JSON.stringify({ project: 'shop', job: 'look', args: { name: 'a' } }))
  const link = randomUUID(), hard = randomUUID()
  try { fs.symlinkSync(k.at('other.txt'), k.at('inbox', `${link}.json`)) } catch { return t.skip('no right to make links') }
  fs.linkSync(k.at('other.txt'), k.at('inbox', `${hard}.json`))
  assert.equal(await k.start().ended, 0)
  assert.equal(k.status(link).code, 'malformed')
  assert.equal(k.status(hard).code, 'malformed')
  assert.ok(fs.existsSync(k.at('other.txt')))
})

test('KK8 KK9 a write waits for the press of the owner', opts, async t => {
  const k = await keeper(t)
  const run = k.start(), id = k.ask('change', { name: 'w1' })
  const m = await k.message('w1')
  for (const part of ['shop', 'change', 'production', 'w1']) assert.ok(m.text.includes(part), part)
  assert.match(m.text, /\b[0-9a-f]{12}\b/)
  assert.equal(k.tg.sent()[0].chat_id, 777)
  await sleep(500)
  assert.equal(k.status(id).state, 'asked')
  assert.deepEqual(k.calls(), [])
  k.tg.press(m.id, m.yes)
  await k.reach(id, 'done')
  assert.equal(await run.ended, 0)
  assert.deepEqual(k.calls(), ['begin w1', 'end w1'])
})

test('KK8 presses that do not count', opts, async t => {
  const k = await keeper(t)
  k.start()
  const id = k.ask('change', { name: 'w1' }), m = await k.message('w1')
  k.tg.press(m.id, m.yes, { from: 778 })
  k.tg.press(m.id, m.yes, { chat: -5, type: 'group' })
  k.tg.press(m.id, m.yes, { type: 'group' })
  k.tg.press(m.id + 5, m.yes)
  k.tg.press(m.id, 'y:0000')
  k.tg.press(m.id, null)
  k.tg.updates.push({ update_id: 1e6, message: { from: { id: 777 }, chat: { id: 777, type: 'private' }, text: 'yes' } })
  await until('all read', () => !k.tg.updates.length)
  await sleep(500)
  assert.equal(k.status(id).state, 'asked')
  assert.deepEqual(k.calls(), [])
})

test('KK8 a button works once, and no means no', opts, async t => {
  const k = await keeper(t)
  k.start()
  const a = k.ask('change', { name: 'w1', ms: '300' }), b = k.ask('change', { name: 'w2' })
  const m1 = await k.message('w1'), m2 = await k.message('w2')
  k.tg.press(m2.id, m2.no); k.tg.press(m2.id, m2.yes)
  k.tg.press(m1.id, m1.yes); k.tg.press(m1.id, m1.yes); k.tg.press(m1.id, m1.no)
  assert.equal((await k.reach(b, 'rejected')).state, 'rejected')
  await k.reach(a, 'done')
  await sleep(300)
  assert.deepEqual(k.calls(), ['begin w1', 'end w1'])
})

test('KK8 a changed copy does not run', opts, async t => {
  const k = await keeper(t)
  k.start()
  const id = k.ask('migrate', {}, { files: { 'db/1_a.sql': 'select 1;' } })
  const m = await k.message('migrate')
  const copy = fs.readdirSync(k.at('work'), { recursive: true }).find(f => /files/.test(f) && fs.statSync(k.at('work', f)).isFile() && fs.readFileSync(k.at('work', f), 'utf8').includes('select 1'))
  fs.writeFileSync(k.at('work', copy), fs.readFileSync(k.at('work', copy), 'utf8').replace('select 1', 'select 2'))
  k.tg.press(m.id, m.yes)
  assert.equal((await k.reach(id, 'refused')).code, 'changed')
})

test('KK9 the message shows what SQL does', opts, async t => {
  const k = await keeper(t)
  k.start()
  k.ask('migrate', {}, { files: { 'db/1_a.sql': 'create table a (x int); drop table orders;' } })
  const { text } = await k.message('migrate')
  assert.match(text, /CREATE TABLE a/)
  assert.match(text, /⚠️ DROP TABLE orders/)
  assert.ok(text.indexOf('DROP') < text.indexOf('CREATE'), 'the marked ones come first')
  const bad = k.ask('migrate', {}, { files: { 'db/1_a.sql': '\\! calc' } })
  assert.equal((await k.reach(bad, 'refused')).code, 'bad-sql')
})

test('KK10 a request ends, a late press is refused and the owner is told', opts, async t => {
  const k = await keeper(t, { limits: { approval: 1500 } })
  const run = k.start(), id = k.ask('change', { name: 'w1' }), m = await k.message('w1')
  assert.equal((await k.reach(id, 'expired')).state, 'expired')
  k.tg.press(m.id, m.yes)
  assert.equal(await run.ended, 0)
  assert.ok(k.tg.calls.some(c => c.method === 'editMessageText' && c.message_id === m.id && !c.reply_markup?.inline_keyboard?.length))
  const other = k.ask('change', { name: 'w2' })
  k.start()
  await until('answer to the late press', () => k.tg.calls.some(c => c.method === 'answerCallbackQuery' && /late|ended/i.test(c.text)))
  await k.reach(other, 'expired')
  assert.deepEqual(k.calls(), [])
})

test('KK11 no network means no', opts, async t => {
  const k = await keeper(t, { limits: { send: 800 } })
  k.tg.down = true
  const run = k.start(), id = k.ask('change', { name: 'w1' }), look = k.ask('look', { name: 'r1' })
  await k.reach(look, 'done')
  assert.equal((await k.reach(id, 'failed')).code, 'no-network')
  assert.equal(await run.ended, 0)
  assert.deepEqual(k.calls(), ['begin r1', 'end r1'])
})

test('KK11 one write at a time, over all projects; reads go on', opts, async t => {
  const k = await keeper(t)
  k.start()
  const a = k.ask('change', { name: 'w1', ms: '2500' }), b = k.ask('change', { name: 'w2' }), c = k.ask('change', { name: 'w3' }, { project: 'blog' })
  await k.approve('w1')
  await k.reach(a, 'running')
  await k.approve('w2'); await k.approve('w3')
  const r = k.ask('look', { name: 'r1' })
  await k.reach(r, 'done'); await k.reach(c, 'approved')
  assert.equal(k.status(a).state, 'running')
  assert.equal(k.status(b).state, 'approved')
  await k.reach(b, 'done'); await k.reach(c, 'done')
  assert.deepEqual(k.calls().filter(x => /w\d/.test(x)).map(x => x.split(' ')[0]), ['begin', 'end', 'begin', 'end', 'begin', 'end'])
})

test('KK11 a killed keeper: the write runs once, is reported, the approved one behind it ends', opts, async t => {
  const k = await keeper(t)
  const run = k.start()
  const a = k.ask('change', { name: 'w1', ms: '20000' }), b = k.ask('change', { name: 'w2' }), c = k.ask('change', { name: 'w3' }), d = k.ask('change', { name: 'w4' }, { project: 'blog' })
  await k.approve('w1')
  await until('w1 began', () => k.calls().includes('begin w1'))
  await k.approve('w2'); await k.reach(b, 'approved'); await k.message('w3'); await k.message('w4')
  const child = Number(fs.readFileSync(k.at('pids.txt'), 'utf8').trim())
  run.p.kill('SIGKILL'); await run.ended
  k.start()
  assert.equal((await k.reach(a, 'unknown')).code, 'check-production')
  assert.ok(!alive(child), 'the child is gone')
  assert.equal((await k.reach(b, 'cancelled')).code, 'last-write-unknown')
  await k.reach(c, 'cancelled')
  const report = await until('report', () => k.tg.sent().find(m => /unknown/i.test(m.text) && !m.reply_markup))
  for (const part of ['shop', 'change']) assert.ok(report.text.includes(part))
  assert.match(report.text, /\b[0-9a-f]{12}\b/)
  assert.equal(k.status(d).state, 'asked')
  k.ask('change', { name: 'w5' })
  const m = await k.message('w5')
  assert.match(m.text, /last write.*unknown/i)
  k.tg.press(m.id, m.yes)
  await until('w5 ran', () => k.calls().includes('end w5'))
  assert.deepEqual(k.calls().filter(x => /w[1234]/.test(x)), ['begin w1'])
  assert.equal(k.tg.sent().filter(x => /unknown/i.test(x.text) && !x.reply_markup).length, 1, 'reported once')
})

test('KK11 a waiting question outlives a kill, its button still works', opts, async t => {
  const k = await keeper(t)
  const run = k.start(), id = k.ask('change', { name: 'w1' }), m = await k.message('w1')
  await k.reach(id, 'asked')
  run.p.kill('SIGKILL'); await run.ended
  k.start(); k.tg.press(m.id, m.yes)
  await k.reach(id, 'done')
  assert.equal(k.tg.sent().filter(c => c.reply_markup).length, 1)
})

test('KK11 the report of a cut-off write waits for the network', opts, async t => {
  const k = await keeper(t, { limits: { retry: 200 } })
  const run = k.start(), id = k.ask('change', { name: 'w1', ms: '20000' })
  await k.approve('w1')
  await until('w1 began', () => k.calls().length)
  run.p.kill('SIGKILL'); await run.ended
  k.tg.down = true
  const again = k.start()
  await k.reach(id, 'unknown')
  await sleep(600)
  assert.equal(again.code, undefined, 'still trying')
  k.tg.down = false
  await until('report', () => k.tg.sent().some(m => /unknown/i.test(m.text) && !m.reply_markup))
  assert.equal(await again.ended, 0)
})

test('KK11 time limits', opts, async t => {
  const args = { name: { format: 'name' }, ms: { format: 'number', optional: true } }
  const k = await keeper(t, { jobs: {
    slowlook: { type: 'made-up-read', key: 'main', fields: ['n'], limit: 1, args }, slowchange: { type: 'made-up-write', key: 'main', target: 'production', fields: ['n'], limit: 1, args } } })
  const run = k.start(), a = k.ask('slowlook', { name: 'r1', ms: '20000' }), b = k.ask('slowchange', { name: 'w1', ms: '20000' })
  await k.approve('w1')
  assert.equal((await k.reach(a, 'failed')).code, 'time-limit')
  assert.equal((await k.reach(b, 'unknown')).code, 'check-production')
  await until('report', () => k.tg.sent().some(m => /unknown/i.test(m.text) && !m.reply_markup))
  for (const pid of fs.readFileSync(k.at('pids.txt'), 'utf8').trim().split('\n')) await until('child gone', () => !alive(Number(pid)), 3000)
  assert.equal(await run.ended, 0)
})

test('KK11 a read job that was cut off runs again, once', opts, async t => {
  const k = await keeper(t)
  const id = k.ask('look', { name: 'r1', ms: '3000' })
  for (let i = 1; i <= 2; i++) {
    const run = k.start()
    await until(`start ${i}`, () => k.calls().filter(c => c === 'begin r1').length === i)
    run.p.kill('SIGKILL'); await run.ended
  }
  k.start()
  assert.equal((await k.reach(id, 'failed')).code, 'cut-off')
  assert.equal(k.calls().filter(c => c === 'begin r1').length, 2)
})

test('KK11 the cap: more requests get a final status, none is lost', opts, async t => {
  const k = await keeper(t, { limits: { waiting: 2 } })
  const ids = ['w1', 'w2', 'w3', 'w4'].map(name => k.ask('change', { name }))
  k.start()
  await until('all answered', () => ids.every(i => ['asked', 'refused'].includes(k.status(i).state)))
  assert.deepEqual(ids.map(i => k.status(i).code).filter(Boolean), ['too-many', 'too-many'])
})

test('KK11 a keeper that crashes again and again stops and says so', opts, async t => {
  const k = await keeper(t)
  const id = k.ask('look', { name: 'r1' })
  k.machine({ crash: 9 })
  const codes = []
  for (let i = 0; i < 6; i++) codes.push(await k.start().ended)
  assert.equal(codes[0], 9)
  assert.equal(codes.at(-1), 0)
  assert.equal(k.status(id).code, 'keeper-off')
})

test('KK2 a failed check: no production key, a status, one warning', opts, async t => {
  for (const part of ['quick', 'full']) {
    const k = await keeper(t)
    fs.rmSync(k.at('keys', 'shop.json'))
    k.machine({ [part]: { ok: false, items: ['administrators changed'] } })
    const id = k.ask('look', { name: 'r1' }), w = k.ask('change', { name: 'w1' })
    assert.equal(await k.start().ended, 0)
    assert.equal(k.status(id).code, 'machine-check')
    assert.deepEqual(k.status(id).items, ['administrators changed'])
    assert.equal(k.status(w).code, 'machine-check')
    assert.equal(k.tg.sent().length, 1)
    assert.ok(!k.tg.sent()[0].reply_markup)
    k.ask('look', { name: 'r2' })
    await k.start().ended
    assert.equal(k.tg.sent().length, 1, 'told once')
    assert.deepEqual(k.calls(), [])
  }
})

test('KK2 a failure at boot holds until the services pass; a check per boot', opts, async t => {
  const k = await keeper(t, { limits: { send: 300 } })
  const checks = () => { try { return fs.readFileSync(k.at('full-checks.txt'), 'utf8').length } catch { return 0 } }
  k.machine({ full: { ok: false, items: ['service x'] } })
  k.tg.down = true
  await k.start().ended
  k.tg.down = false
  const id = k.ask('look', { name: 'r1' })
  await k.start().ended
  assert.equal(k.status(id).code, 'machine-check')
  assert.equal(k.tg.sent().length, 1, 'the warning that could not be sent is sent now')
  k.machine()
  const ok = k.ask('look', { name: 'r2' })
  await k.start().ended
  assert.equal(k.status(ok).state, 'done')
  const before = checks()
  await k.start().ended
  assert.equal(checks(), before, 'not again in the same boot')
  k.machine({ boot: 9e7 })
  await k.start().ended
  assert.equal(checks(), before + 1)
})

test('KK2 the check comes again before a key is loaded', opts, async t => {
  const k = await keeper(t)
  k.start()
  const id = k.ask('change', { name: 'w1' }), m = await k.message('w1')
  k.machine({ quick: { ok: false, items: ['administrators changed'] } })
  k.tg.press(m.id, m.yes)
  assert.equal((await k.reach(id, 'failed')).code, 'machine-check')
  assert.deepEqual(k.calls(), [])
})

test('KK12 no secret in any result, log or message', opts, async t => {
  const k = await keeper(t)
  k.start()
  const ids = {}
  for (const end of ['throw', 'known', 'print', 'leak']) {
    ids[`look ${end}`] = k.ask('look', { name: `r-${end}`, end })
    ids[`change ${end}`] = k.ask('change', { name: `w-${end}`, end }, { project: end === 'leak' || end === 'known' ? 'shop' : 'blog' })
  }
  await k.reach(ids['look throw'], 'failed'); await k.reach(ids['look print'], 'failed')
  const known = await k.reach(ids['look known'], 'failed')
  assert.equal(known.code, 'sql-error')
  assert.deepEqual(known.detail, { sqlstate: '42P01', position: 5 })
  const leak = await k.reach(ids['look leak'], 'done')
  assert.deepEqual(Object.keys(leak.result), ['n'])
  assert.match(leak.result.n, /\[hidden\]/)
  await k.approve('w-known'); await k.reach(ids['change known'], 'failed')
  await k.approve('w-leak'); await k.reach(ids['change leak'], 'done')
  await k.approve('w-throw'); await k.reach(ids['change throw'], 'unknown')
  noSecret(k)
})

test('KK13 closing: waiting requests end, no new ones, a running write goes on', opts, async t => {
  const k = await keeper(t)
  const run = k.start()
  const a = k.ask('change', { name: 'w1', ms: '1500' }), b = k.ask('change', { name: 'w2' })
  await k.approve('w1'); await k.message('w2'); await k.reach(a, 'running')
  fs.writeFileSync(k.at('closing'), '')
  const c = k.ask('look', { name: 'r1' })
  assert.equal((await k.reach(b, 'cancelled')).code, 'keeper-closing')
  assert.equal((await k.reach(c, 'refused')).code, 'keeper-closing')
  assert.equal((await k.reach(a, 'done')).state, 'done')
  assert.equal(await run.ended, 0)
  const d = k.ask('look', { name: 'r2' })
  await k.start().ended
  assert.equal(k.status(d).code, 'keeper-closing')
})

test('KK11 a stop between the report and the end of the waiting writes runs none of them', opts, async t => {
  const k = await keeper(t)
  const run = k.start(), a = k.ask('change', { name: 'w1' }), b = k.ask('change', { name: 'w2' })
  await k.message('w1'); await k.message('w2'); await k.reach(a, 'asked'); await k.reach(b, 'asked')
  run.p.kill('SIGKILL'); await run.ended
  const change = (id, o) => { const f = k.at('work', 'records', `${id}.json`); fs.writeFileSync(f, JSON.stringify({ ...JSON.parse(fs.readFileSync(f, 'utf8')), ...o })) }
  change(a, { state: 'unknown', reported: false, since: Date.now(), ended: Date.now() })
  change(b, { state: 'approved', approvedAt: Date.now() })
  await k.start().ended
  assert.equal(k.status(b).code, 'last-write-unknown')
  assert.equal(k.status(a).state, 'unknown', 'the answer that was not written comes at the next start')
  assert.deepEqual(k.calls(), [])
})

test('KK11 an answer that the agent holds does not stop the keeper', opts, async t => {
  const k = await keeper(t)
  const a = randomUUID(), b = k.ask('look', { name: 'r2' })
  fs.mkdirSync(k.at('outbox', `${a}.json`)) // cannot be replaced
  k.put(a, JSON.stringify({ project: 'shop', job: 'look', args: { name: 'r1' } }))
  const run = k.start()
  await k.reach(b, 'done')
  await until('r1 ran', () => k.calls().includes('end r1'))
  fs.rmdirSync(k.at('outbox', `${a}.json`))
  await k.reach(a, 'done')
  assert.equal(await run.ended, 0)
})

test('KK3 only a request with a proper name is read', opts, async t => {
  const k = await keeper(t)
  for (const name of ['about', 'big', '..', 'a'.repeat(36)]) k.put(name, '{')
  assert.equal(await k.start().ended, 0)
  assert.deepEqual(fs.readdirSync(k.at('outbox')), [])
})

test('KK11 KK2 ending a write neither ends a check nor makes it fail', opts, async t => {
  const k = await keeper(t, { shop: { slowchange: { type: 'made-up-write', key: 'main', target: 'production', limit: 1, args: { name: { format: 'name' }, ms: { format: 'number' } } } } })
  k.machine({ slow: 700 })
  k.start()
  const w = k.ask('slowchange', { name: 'w1', ms: '20000' })
  await k.approve('w1'); await k.reach(w, 'running')
  const reads = []
  for (let i = 0; i < 6; i++) { reads.push(k.ask('look', { name: `r${i}` })); await sleep(300) }
  await k.reach(w, 'unknown')
  for (const r of reads) await k.reach(r, 'done')
})

test('KK8 settings that changed while the question was open: the job does not run', opts, async t => {
  const k = await keeper(t)
  k.start()
  const id = k.ask('change', { name: 'w1' }), m = await k.message('w1')
  const c = JSON.parse(fs.readFileSync(k.at('config.json'), 'utf8'))
  c.projects.shop.jobs.change.target = 'another'
  fs.writeFileSync(k.at('config.json'), JSON.stringify(c))
  k.tg.press(m.id, m.yes)
  assert.equal((await k.reach(id, 'failed')).code, 'changed')
  assert.deepEqual(k.calls(), [])
})

test('KK9 what does not fit into the message is refused; equal lines are one', opts, async t => {
  const k = await keeper(t)
  k.start()
  const sql = f => ({ files: { 'db/1_a.sql': Array.from({ length: 300 }, (_, i) => f(i)).join('\n') } })
  const id = k.ask('migrate', {}, sql(i => `drop table some_long_name_${i};`))
  assert.equal((await k.reach(id, 'refused')).code, 'too-much-to-show')
  assert.equal(k.tg.sent().length, 0)
  k.ask('migrate', {}, sql(() => 'delete from t;'))
  assert.match((await k.message('migrate')).text, /⚠️ DELETE t \(×300\)/)
  k.ask('migrate', {}, sql(i => i < 30 ? `drop table t${i};` : 'select 1;'))
  assert.match((await k.message('DROP TABLE t29')).text, /DROP TABLE t0\n/)
})

test('KK11 a yes that waited too long does not run', opts, async t => {
  const k = await keeper(t)
  const run = k.start(), id = k.ask('change', { name: 'w1' })
  await k.message('w1'); await k.reach(id, 'asked')
  run.p.kill('SIGKILL'); await run.ended
  const file = k.at('work', 'records', `${id}.json`)
  fs.writeFileSync(file, JSON.stringify({ ...JSON.parse(fs.readFileSync(file, 'utf8')), state: 'approved', approvedAt: Date.now() - 3600e3 }))
  await k.start().ended
  assert.equal(k.status(id).state, 'expired')
  assert.deepEqual(k.calls(), [])
})

test('KK11 broken settings do not make an endless loop', opts, async t => {
  const k = await keeper(t)
  fs.writeFileSync(k.at('config.json'), '{')
  const codes = []
  for (let i = 0; i < 6; i++) codes.push(await k.start().ended)
  assert.deepEqual(codes, [1, 1, 1, 1, 1, 0])
})
})
