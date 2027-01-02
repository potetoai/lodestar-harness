// KK17 on a throwaway Windows machine, elevated: the real install, tasks and accounts, with made-up
// keys, a fake Telegram server and a fake provider. The tests build on each other, in this order.
import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import http from 'node:http'
import path from 'node:path'
import { execFile, spawnSync } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { OWNER, TOKEN, fakeTelegram, sleep, until } from '../harness.mjs'

const here = import.meta.dirname
const root = path.join(process.env.ProgramFiles, 'LodestarKeeper')
const at = (...p) => path.join(root, ...p)
const KEY = `made-up-${randomBytes(12).toString('hex')}`
process.env.AGENT_PW = `${randomBytes(12).toString('hex')}aA1!`
const json = f => JSON.parse(fs.readFileSync(f, 'utf8'))
const shell = (...args) => new Promise(done => execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(here, 'ci.ps1'), ...args],
  { maxBuffer: 1e7 }, (e, out, err) => done({ code: e ? e.code ?? 1 : 0, out: out + err })))
const ps = async (...args) => { const r = await shell(...args); assert.equal(r.code, 0, `${args}: ${r.out}`); return r.out.trim() }
const asAgent = command => shell('-Do', 'as-agent', '-Command', command)
const admin = (args, input) => spawnSync(at('app', 'node.exe'), [at('app', 'admin.mjs'), ...args], { input, encoding: 'utf8' })
const pidsOf = user => [...spawnSync('tasklist.exe', ['/fo', 'csv', '/nh', '/fi', `USERNAME eq ${user}`], { encoding: 'latin1' }).stdout.matchAll(/^"([^"]*)","(\d+)"/gm)]
  .filter(m => m[1].toLowerCase() === 'node.exe').map(m => Number(m[2]))
const start = () => spawnSync('schtasks.exe', ['/run', '/tn', 'LodestarKeeperStart'])
const status = id => { try { return json(at('outbox', `${id}.json`)) } catch { return {} } }
const put = (job, args = {}, more = {}) => {
  const id = randomUUID()
  fs.writeFileSync(at('inbox', `${id}.tmp`), JSON.stringify({ project: 'shop', job, args, ...more }))
  fs.renameSync(at('inbox', `${id}.tmp`), at('inbox', `${id}.json`))
  start()
  return id
}
const reach = (id, state, ms = 40000) => until(`${id} ${state}, is ${JSON.stringify(status(id))}`, () => status(id).state === state && status(id), ms)
const quiet = () => until('keeper at rest', () => !pidsOf('lodestar-keeper').length, 40000)
const deploy = name => put('deploy', { name }, { files: { [`functions/${name}/index.ts`]: `// ${name}\n` } })

// a step that needs the installed keeper is left out when there is none; the failed install is red already
const test = (name, f) => it(name, t => /install refuses|KK13 install$/.test(name) || fs.existsSync(at('machine.json')) ? f(t) : t.skip('not installed'))

let tg
const provider = { calls: [], hold: false, open: [] }
const server = http.createServer(async (req, res) => {
  for await (const _ of req);
  provider.calls.push({ name: new URL(req.url, 'http://x').searchParams.get('slug'), key: req.headers.authorization })
  const end = () => res.end(JSON.stringify({ slug: 'x', version: 1, status: 'ACTIVE' }))
  if (provider.hold) provider.open.push(end); else end()
})
const called = name => provider.calls.filter(c => c.name === name).length
const release = () => { provider.hold = false; for (const end of provider.open.splice(0)) end() }
const message = name => until(`question about ${name}`, () => {
  const c = tg.sent().findLast(c => c.text.includes(`name=${name}`) && c.reply_markup)
  return c && { id: tg.sent().indexOf(c) + 1, yes: c.reply_markup.inline_keyboard[0][0].callback_data }
}, 40000)
const approve = async name => { const m = await message(name); tg.press(m.id, m.yes) }
const reports = () => tg.sent().filter(m => /unknown/i.test(m.text) && !m.reply_markup).length

describe('keeper on Windows', { timeout: 600e3 }, () => {
before(async () => {
  tg = await fakeTelegram()
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  await ps('-Do', 'prepare')
})
after(() => { tg.close(); server.closeAllConnections(); server.close() })

test('KK13 install refuses a commit that is not the merge of a pull request', async () => {
  assert.deepEqual((await ps('-Do', 'merge')).split(/\r?\n/), ['pull request 5, "fix"', 'refused', 'refused', 'refused', 'refused'])
})

test('KK2 (a) the elevated check names each failure, and the install refuses', async () => {
  await asAgent('echo profile') // makes the profile of the account
  await ps('-Do', 'bad-on')
  const { code, out } = await shell('-Do', 'install', '-Answers', 'yes')
  await ps('-Do', 'bad-off')
  assert.notEqual(code, 0)
  for (const part of ['Administrators', 'User Account Control is off', 'does not ask a standard user', 'AlwaysInstallElevated', 'service ldst-writable',
    'service ldst-spaces', 'task \\ldst-script', 'service ldst-hidden: not checked', 'service ldst-nssm: ordinary users can change C:\\ldst-bad', 'service ldst-rights: ordinary users can change its settings',
    'service ldst-key: ordinary users can change its settings', 'task \\ldst-slash: ordinary', 'task \\ldst-relative: ordinary', 'machine variable Path: ordinary users can change C:\\ldst-bad', 'Telegram for the desktop']) assert.ok(out.replace(/\s+/g, ' ').includes(part), `${part} in ${out}`)
  assert.ok(!out.includes('ldst-good'))
  assert.equal(await ps('-Do', 'left'), '')
  assert.match(await ps('-Do', 'check'), /nothing found/i)
})

test('KK13 check and install refuses nothing under the default policy of Windows for scripts', async () => {
  const code = path.join(here, '..', '..')
  const text = `. ([scriptblock]::Create([IO.File]::ReadAllText('${code}\\app\\setup.ps1'))) check agent-user; function Get-Source { '${code}' }; $Action = 'check'; Main`
  const r = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Restricted', '-Command', text], { encoding: 'utf8' })
  assert.equal(r.status, 0, r.stdout + r.stderr); assert.match(r.stdout, /nothing found/i)
})

test('KK13 the install refuses what it did not make, and a no', async () => {
  fs.mkdirSync(root)
  assert.match((await shell('-Do', 'install', '-Answers', 'yes')).out, /exists/)
  fs.rmdirSync(root)
  await ps('-Do', 'foreign-task')
  assert.match((await shell('-Do', 'install', '-Answers', 'yes')).out, /exists/)
  await ps('-Do', 'foreign-task-off')
  assert.notEqual((await shell('-Do', 'install', '-Answers', 'no')).code, 0)
  assert.notEqual((await shell('-Do', 'install', '-Answers', 'yes', '-Break', 'Register-Tasks')).code, 0)
  assert.equal(await ps('-Do', 'left'), '', 'an install that fails leaves nothing')
})

test('KK13 install', async t => {
  const out = await ps('-Do', 'install', '-Answers', 'yes')
  t.diagnostic(out)
  assert.match(out, /c0ffee/)
  process.env.KEEPER_SID = json(at('machine.json')).keeper
  const task = JSON.parse(await ps('-Do', 'task'))
  assert.deepEqual([task.boot, task.event, task.limit], [1, 1, 'PT0S'])
})

test('KK14 a key typed by an administrator is in the key store only', async () => {
  let r = admin(['bot'], `${TOKEN}\n${OWNER}\n`)
  assert.equal(r.status, 0, r.stderr)
  const jobs = path.join(here, 'jobs.json')
  fs.writeFileSync(jobs, JSON.stringify({ deploy: { type: 'function-deploy', key: 'main', ref: 'made-up', target: 'production', limit: 15, args: { name: { values: ['w1', 'w2', 'w3', 'w4', 'w5', 'w6', 'w7', 'w8'] } }, files: { folder: 'functions', ext: ['.ts'], max: 5 } } }))
  r = admin(['jobs', 'shop', jobs], 'yes\n')
  assert.equal(r.status, 0, r.stderr)
  r = admin(['key', 'shop', 'main'], `${KEY}\n`)
  assert.equal(r.status, 0, r.stderr)
  assert.ok(!(r.stdout + r.stderr).includes(KEY))
  const found = []
  const walk = d => { for (const e of fs.readdirSync(d, { withFileTypes: true })) {
    const p = path.join(d, e.name)
    if (e.isSymbolicLink()) continue
    if (e.isDirectory()) { try { walk(p) } catch {} } else try { if (fs.statSync(p).size < 5e6 && fs.readFileSync(p).includes(KEY)) found.push(p) } catch {}
  } }
  for (const d of [root, 'C:\\agent', 'C:\\Users\\lodestar-keeper', process.env.TEMP]) walk(d)
  assert.deepEqual(found, [at('keys', 'shop.json')])
  assert.notEqual(admin(['key', 'bot', 'token'], 'x\n').status, 0, 'a project may not be named bot')
  fs.writeFileSync(jobs, JSON.stringify({ x: { type: 'function-deploy', key: 'main', ref: 'a', api: 'https://example.com', files: { folder: 'f', ext: ['.ts'] } } }))
  assert.notEqual(admin(['jobs', 'other', jobs], 'yes\n').status, 0, 'a job may not name its own server')
  // only here: the fake servers
  const config = json(at('config.json'))
  config.telegram = tg.url; config.language = 'en'
  config.projects.shop.jobs.deploy.api = `http://127.0.0.1:${server.address().port}`
  fs.writeFileSync(at('config.json'), JSON.stringify(config))
})

test('KK17 (a) the probe from the account of the agent', async t => {
  for (const f of ['probe.mjs', 'attempt.ps1', 'ask.mjs']) fs.copyFileSync(path.join(here, '..', '..', 'client', f), path.join('C:\\agent', f))
  fs.copyFileSync(process.execPath, 'C:\\agent\\node.exe')
  const { code, out } = await asAgent('C:\\agent\\node.exe C:\\agent\\probe.mjs')
  t.diagnostic(out)
  assert.equal(code, 0, out)
})

test('KK2 (c) the check in the session', async () => {
  const ask = 'C:\\agent\\node.exe C:\\agent\\ask.mjs'
  let r = await asAgent(`${ask} check`)
  assert.equal(r.code, 0, r.out)
  r = await asAgent(`${ask} test read name=client`)
  assert.equal(r.code, 0, r.out)
  await asAgent('cmdkey.exe /add:made-up-server /user:lodestar-keeper /pass:made-up')
  assert.notEqual((await asAgent(`${ask} check`)).code, 0)
  const before = fs.readdirSync(at('outbox')).length
  assert.notEqual((await asAgent(`${ask} test read name=client`)).code, 0)
  assert.equal(fs.readdirSync(at('outbox')).length, before, 'no request was sent')
  await asAgent('cmdkey.exe /delete:made-up-server')
  const elevated = spawnSync('C:\\agent\\node.exe', ['C:\\agent\\ask.mjs', 'check'], { encoding: 'utf8' })
  assert.equal(elevated.status, 2, 'an elevated session')
  assert.match(elevated.stderr, /administrator rights/)
})

test('KK17 (e) killed before, during and after a write', async t => {
  const kill = async () => { const pids = pidsOf('lodestar-keeper'); assert.ok(pids.length); for (const p of pids.slice(0, 1)) process.kill(p, 'SIGKILL'); return pids }
  const worker = () => pidsOf('lodestar-keeper').length === 1
  // before: the question waits; the keeper comes back by itself and the press still counts
  const sent = Date.now()
  const w1 = deploy('w1'); await message('w1'); await reach(w1, 'asked')
  t.diagnostic(`message after ${Date.now() - sent} ms`)
  await until('only the worker', worker)
  await kill()
  provider.hold = true
  await approve('w1')
  await reach(w1, 'running'); await until('w1 at the provider', () => called('w1'))
  // during: one more write is approved, one waits, a read job runs
  const w2 = deploy('w2'), w3 = deploy('w3')
  await approve('w2'); await reach(w2, 'approved'); await message('w3')
  const read = put('read', { name: 'r1' }, { project: 'test' }); await reach(read, 'done')
  assert.equal(called('w2'), 0)
  const pids = pidsOf('lodestar-keeper'), at0 = Date.now()
  for (const p of pids) { const parent = spawnSync('powershell.exe', ['-NoProfile', '-Command', `(Get-CimInstance Win32_Process -Filter 'ProcessId=${p}').CommandLine`], { encoding: 'utf8' }).stdout; if (/main\.mjs/.test(parent)) process.kill(p, 'SIGKILL') }
  await reach(w1, 'unknown')
  t.diagnostic(`reported ${Date.now() - at0} ms after the kill`)
  await until('the report', () => reports() === 1)
  assert.equal(status(w2).code, 'last-write-unknown'); await reach(w3, 'cancelled')
  await quiet()
  assert.deepEqual(['w1', 'w2', 'w3'].map(called), [1, 0, 0])
  // after: the write is done, nothing runs again
  release()
  const w4 = deploy('w4'); await approve('w4'); await reach(w4, 'done')
  for (const p of pidsOf('lodestar-keeper')) try { process.kill(p, 'SIGKILL') } catch {}
  await sleep(4000); await quiet()
  assert.equal(called('w4'), 1); assert.equal(reports(), 1)
  assert.equal(provider.calls.at(-1).key, `Bearer ${KEY}`)
})

test('KK17 (e) a write past its time limit', async () => {
  provider.hold = true
  const id = deploy('w5'); await approve('w5')
  assert.equal((await reach(id, 'unknown')).code, 'check-production')
  await until('the report', () => reports() === 2)
  await quiet()
  release()
  assert.equal(called('w5'), 1)
})

test('KK2 (b) administrators changed; a service that fails at boot', async t => {
  const refused = async () => { const r = put('read', { name: 'r2' }, { project: 'test' }), w = deploy('w6'); assert.equal((await reach(r, 'failed')).code, 'machine-check'); await reach(w, 'failed'); await quiet(); return status(r).items.join() }
  const boot = () => { const s = json(at('work', 'state.json')); s.check.boot = 0; fs.writeFileSync(at('work', 'state.json'), JSON.stringify(s)) }
  const warnings = () => tg.sent().filter(m => /safety check/.test(m.text)).length
  await quiet()
  await ps('-Do', 'admin-on')
  assert.match(await refused(), /administrators/)
  assert.equal(warnings(), 1)
  await ps('-Do', 'admin-off'); await ps('-Do', 'service-on')
  boot()
  assert.match(await refused(), /ldst-writable/)
  assert.match(await refused(), /ldst-writable/, 'it holds for the next start')
  await ps('-Do', 'service-off')
  boot()
  const from = Date.now()
  await reach(put('read', { name: 'r3' }, { project: 'test' }), 'done')
  t.diagnostic(`first read after a boot, with the check of the services: ${Date.now() - from} ms`)
  assert.equal(called('w6'), 0)
  await quiet()
})

test('KK13 update: refused during a write, broken halfway, then done', async () => {
  provider.hold = true
  const w7 = deploy('w7'); await approve('w7'); await until('w7 at the provider', () => called('w7'))
  assert.match((await shell('-Do', 'update', '-Answers', 'yes')).out, /write.*run/is)
  assert.match((await shell('-Do', 'uninstall', '-Answers', 'DELETE')).out, /write.*run/is)
  release(); await reach(w7, 'done'); await quiet()
  const keep = () => [fs.readFileSync(at('keys', 'shop.json'), 'utf8'), fs.readFileSync(at('config.json'), 'utf8'), json(at('work', 'records', `${w7}.json`)).state]
  const kept = keep(), works = async () => { await reach(put('read', { name: 'r4' }, { project: 'test' }), 'done'); await quiet() }
  const waiting = deploy('w8'); await message('w8')
  const stopped = await shell('-Do', 'update', '-Answers', 'yes', '-Break', 'Stop-Rest')
  assert.notEqual(stopped.code, 0)
  assert.ok(!fs.existsSync(at('closing')), 'a stop before anything changed does not leave the keeper closed')
  await works()
  for (const step of ['Switch-App', 'Register-Tasks', 'Test-Keeper']) {
    const { code, out } = await shell('-Do', 'update', '-Answers', 'yes', '-Break', step)
    assert.notEqual(code, 0)
    assert.match(out, /old version works/, step)
    assert.deepEqual(keep(), kept)
    await works()
  }
  assert.equal(status(waiting).code, 'keeper-closing')
  const off = await shell('-Do', 'update', '-Answers', 'yes', '-Break', 'Register-Tasks', '-Always')
  assert.match(off.out, /keeper is off/)
  assert.deepEqual(keep(), kept)
  const id = put('read', { name: 'r5' }, { project: 'test' })
  await sleep(3000)
  assert.notEqual(status(id).state, 'done')
  await ps('-Do', 'update', '-Answers', 'yes')
  assert.deepEqual(keep(), kept)
  await works()
  assert.ok(!fs.existsSync(at('app.old')) && !fs.existsSync(at('closing')))
})

test('KK17 the boundary still stands after an update', async () => {
  const { code, out } = await asAgent('C:\\agent\\node.exe C:\\agent\\probe.mjs rights')
  assert.equal(code, 0, out)
})

test('KK13 uninstall', async () => {
  assert.notEqual((await shell('-Do', 'uninstall', '-Answers', 'no')).code, 0)
  assert.ok(fs.existsSync(at('keys', 'shop.json')), 'a no keeps the keys')
  await reach(put('read', { name: 'r6' }, { project: 'test' }), 'done'); await quiet()
  // a write whose keeper could not even report it
  const record = { id: randomUUID(), project: 'shop', job: 'deploy', args: {}, files: [], hash: 'feedfacecafe'.repeat(5), asks: true, state: 'running', received: Date.now(), changed: Date.now() }
  fs.writeFileSync(at('work', 'records', `${record.id}.json`), JSON.stringify(record))
  await ps('-Do', 'off')
  const { code, out } = await shell('-Do', 'uninstall', '-Answers', 'DELETE')
  assert.match(out, /cut off.*shop \/ deploy #feedfacecafe/)
  assert.equal(code, 0, code && `${out}\n${(await shell('-Do', 'locks')).out}`)
  assert.equal(await ps('-Do', 'left'), '')
})
})
