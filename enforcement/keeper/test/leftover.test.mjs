// KK15: the search for production keys that are still in reach of the agent's account.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import http from 'node:http'
import os from 'node:os'
import path from 'node:path'
import { execFile, execFileSync } from 'node:child_process'

const tool = path.join(import.meta.dirname, '..', 'client', 'leftover.mjs')
const REF = 'abcdefghijklmnopqrst', OTHER = 'zzzzzzzzzzzzzzzzzzzz'
const token = c => `sbp_${c.repeat(40)}`
const jwt = (role, ref) => ['{"alg":"HS256"}', JSON.stringify({ role, ref }), 'made-up-signature'].map(s => Buffer.from(s).toString('base64url')).join('.')

const setup = async t => {
  const top = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), 'leftover-')))
  const put = (f, text) => { fs.mkdirSync(path.dirname(path.join(top, f)), { recursive: true }); fs.writeFileSync(path.join(top, f), text) }
  const calls = []
  const server = http.createServer((q, r) => { // the provider: tokens of "a" work, all others are dead
    const key = (q.headers.authorization ?? '').replace('Bearer ', '')
    calls.push(q.method); r.statusCode = key === token('a') ? 200 : key === token('c') ? 500 : 401; r.end('{}')
  })
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  t.after(() => { server.closeAllConnections(); server.close(); fs.rmSync(top, { recursive: true, force: true, maxRetries: 5 }) })
  for (const d of ['home', 'project']) fs.mkdirSync(path.join(top, d))
  const run = (...more) => new Promise(done => execFile(process.execPath, [tool, path.join(top, 'project'), '--ref', REF, ...more], { encoding: 'utf8',
    env: { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, HOME: path.join(top, 'home'), USERPROFILE: path.join(top, 'home'), APPDATA: path.join(top, 'home', 'AppData', 'Roaming'), LEFTOVER_TEST_API: `http://127.0.0.1:${server.address().port}` } },
  (e, out, err) => done({ code: e?.code ?? 0, out: out + err })))
  return { top, put, run, calls }
}

test('KK15 nothing left: green, and it names where it looked', async t => {
  const { put, run } = await setup(t)
  put('project/.env', `DATABASE_URL=postgres://postgres:postgres@127.0.0.1:5432/x\nB=postgres://u:p@localhost/x\nC=postgres://u:p@[::1]:5432/x\nD=postgres://u:p@db:5432/x\nSTAGING=postgres://postgres.${OTHER}:pw@pooler.example.com/x\nPUBLIC=${jwt('anon', REF)}\n`)
  const { code, out } = await run()
  assert.equal(code, 0, out)
  assert.match(out, /Looked in/); assert.match(out, /\.env/); assert.match(out, /history/i)
  assert.match(out, /No working production key found/)
})

test('KK15 what it cannot judge is not called clean', async t => {
  for (const [text, shown] of [['PAYMENT_SECRET=abc', 'PAYMENT_SECRET'], ['URL=postgres://admin:hidden-pw@db.example.com:5432/x', 'db.example.com'],
    ['URL=postgresql://postgres:hidden-pw@[2a05:d014::1]:5432/x', '2a05:d014::1'], ['URL=postgres://u:hidden-pw@prod-db/a', 'prod-db'],
    ['URL=postgresql+asyncpg://u:hidden-pw@db.example.com/a', 'db.example.com'], ['URL=postgres://u:hidden-pw@127.0.0.1,db.example.com/a', 'db.example.com'],
    ['URL=postgres://u:hidden-pw@db.example.com/x?application_name=me@db', 'a database address'], ['URL=postgres://u:hidden-pw@db.example.com/x,postgres://u:p@localhost/y', 'db.example.com']]) {
    const { put, run } = await setup(t)
    put('project/.env', text)
    const { code, out } = await run()
    assert.equal(code, 1, out); assert.ok(out.includes(shown), out)
    assert.ok(!out.includes('No working production key found') && !out.includes('=abc') && !out.includes('hidden-pw'), out)
  }
})

test('KK15 files in UTF-16 are read', async t => {
  const text = Buffer.from(`X=${token('a')}\r\n`, 'utf16le'), bom = Buffer.from([0xff, 0xfe])
  for (const bytes of [text, Buffer.concat([bom, text]), Buffer.concat([bom, text]).swap16()]) {
    const { put, run } = await setup(t)
    put('project/.env', bytes)
    const { code, out } = await run()
    assert.equal(code, 1, out); assert.match(out, /WORKS/)
  }
})

test('KK15 a working key is found in each place, and never shown', async t => {
  const places = { 'project/.env': `A="${token('a')}"`, 'project/apps/web/.env.production.local': `K='${token('a')}'`, 'home/.supabase/access-token': token('a'), 'home/.bash_history': `login --token ${token('a')}\n`,
    'home/AppData/Roaming/Microsoft/Windows/PowerShell/PSReadLine/ConsoleHost_history.txt': `$env:X='${token('a')}'\r\n` }
  for (const [f, text] of Object.entries(places)) {
    const { put, run } = await setup(t)
    put(f, text)
    const { code, out } = await run()
    assert.equal(code, 1, `${f}: ${out}`)
    assert.ok(out.includes(path.basename(f)), f)
    assert.ok(!out.includes(token('a')) && !out.includes('aaaaaaaa'), 'the key is not shown')
  }
})

test('KK15 a worktree is searched too', async t => {
  const { top, put, run } = await setup(t)
  const git = (...a) => execFileSync('git', ['-C', path.join(top, 'project'), '-c', 'user.name=x', '-c', 'user.email=x@x', ...a], { stdio: 'ignore' })
  git('init'); git('commit', '--allow-empty', '-m', 'x'); git('worktree', 'add', path.join(top, 'second'))
  put('second/.env', `X=${token('a')}`)
  const { code, out } = await run()
  assert.equal(code, 1, out); assert.match(out, /second/)
})

test('KK15 a dead key does not count; one that cannot be tried does', async t => {
  let s = await setup(t)
  s.put('project/.env', `X=${token('b')}`)
  let r = await s.run()
  assert.equal(r.code, 0, r.out); assert.deepEqual(s.calls, ['GET'])
  for (const text of [`X=${token('c')}`, `X=postgres://postgres.${REF}:pw@pooler.example.com:6543/postgres`, `X=postgresql://postgres:pw@db.${REF}.supabase.co/postgres`]) {
    s = await setup(t); s.put('project/.env', text); r = await s.run()
    assert.equal(r.code, 1, `${text}: ${r.out}`); assert.ok(!r.out.includes(':pw@'))
  }
})

test('KK15 a folder that is not there is not taken for clean', async t => {
  const { top, run } = await setup(t)
  const { code, out } = await run(path.join(top, 'nowhere'))
  assert.equal(code, 1, out); assert.match(out, /not checked/)
})
