// Test only: a keeper folder in a temp folder, a fake Telegram server, and ways to ask and press.
import fs from 'node:fs'
import http from 'node:http'
import os from 'node:os'
import path from 'node:path'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'

const app = path.join(import.meta.dirname, '..', 'app')
export const KEY = 'made-up/KEY+0123 "x"'
export const TOKEN = '123456:made-up-bot-token'
export const OWNER = 777
export const sleep = ms => new Promise(r => setTimeout(r, ms))
export const until = async (what, f, ms = 15000) => {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const r = await f(); if (r) return r }
  throw new Error(`waited in vain for: ${what}`)
}

export const fakeTelegram = async () => {
  const t = { calls: [], updates: [], down: false, messages: 0 }
  let next = 1
  const server = http.createServer(async (req, res) => {
    let raw = ''
    for await (const c of req) raw += c
    const method = req.url.split('/').pop()
    if (t.down || req.url !== `/bot${TOKEN}/${method}`) return req.socket.destroy()
    const body = raw ? JSON.parse(raw) : {}
    if (method !== 'getUpdates') t.calls.push({ method, ...body })
    let result = true
    if (method === 'sendMessage') result = { message_id: ++t.messages, chat: { id: body.chat_id } }
    if (method === 'getUpdates') {
      t.updates = t.updates.filter(u => u.update_id >= (body.offset ?? 0))
      for (let i = 0; i < 10 && !t.updates.length && !t.down; i++) await sleep(20)
      result = t.updates
    }
    res.end(JSON.stringify({ ok: true, result }))
  })
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  t.url = `http://127.0.0.1:${server.address().port}`
  t.sent = () => t.calls.filter(c => c.method === 'sendMessage')
  t.press = (message, data, { from = OWNER, chat = OWNER, type = 'private', id } = {}) => t.updates.push({
    update_id: next++, callback_query: { id: String(next), from: { id: from }, data, message: { message_id: id ?? message, chat: { id: chat, type } } } })
  t.close = () => { server.closeAllConnections(); server.close() }
  return t
}

export const keeper = async (t, { limits = {}, jobs = {}, shop = {} } = {}) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'keeper-'))
  const at = (...p) => path.join(root, ...p)
  for (const d of ['keys', 'inbox', 'outbox', 'work']) fs.mkdirSync(at(d))
  fs.cpSync(app, at('app'), { recursive: true })
  fs.renameSync(at('app', 'jobs.mjs'), at('app', 'jobs-real.mjs'))
  fs.copyFileSync(path.join(import.meta.dirname, 'stub-jobs.mjs'), at('app', 'jobs.mjs'))
  fs.copyFileSync(path.join(import.meta.dirname, 'stub-machine.mjs'), at('app', 'machine.mjs'))
  const tg = await fakeTelegram()
  const json = (f, o) => fs.writeFileSync(at(f), JSON.stringify(o))
  const args = { name: { format: 'name' }, ms: { format: 'number', optional: true }, end: { values: ['throw', 'known', 'print', 'leak'], optional: true } }
  const both = {
    look: { type: 'made-up-read', key: 'main', fields: ['n'], limit: 20, args },
    change: { type: 'made-up-write', key: 'main', target: 'production', fields: ['n'], limit: 20, args },
    migrate: { type: 'sql-write', key: 'main', target: 'production database', files: { folder: 'db', ext: ['.sql'], max: 1 } },
    ...jobs,
  }
  json('config.json', { language: 'en', owner: OWNER, telegram: tg.url, limits, projects: { shop: { jobs: { ...both, ...shop } }, blog: { jobs: both } } })
  json('keys/shop.json', { main: KEY }); json('keys/blog.json', { main: KEY }); json('keys/bot.json', { token: TOKEN })
  const k = { root, at, tg, KEY, runs: [] }
  k.machine = (o = {}) => json('machine-test.json', { boot: 1000, quick: { ok: true, items: [] }, full: { ok: true, items: [] }, ...o })
  k.machine()
  k.start = () => {
    const p = spawn(process.execPath, [at('app', 'main.mjs')], { stdio: ['ignore', 'pipe', 'pipe'] })
    const run = { p, out: '', code: undefined }
    p.stdout.on('data', d => { run.out += d }); p.stderr.on('data', d => { run.out += d })
    run.ended = new Promise(r => p.on('exit', c => { run.code = c; r(c) }))
    k.runs.push(run)
    return run
  }
  k.put = (id, text) => { fs.writeFileSync(at('inbox', `${id}.tmp`), text); fs.renameSync(at('inbox', `${id}.tmp`), at('inbox', `${id}.json`)) }
  k.ask = (job, a = {}, more = {}) => { const id = randomUUID(); k.put(id, JSON.stringify({ project: 'shop', job, args: a, ...more })); return id }
  k.status = id => { try { return JSON.parse(fs.readFileSync(at('outbox', `${id}.json`), 'utf8')) } catch { return {} } }
  k.reach = (id, ...states) => until(`${id} ${states}, is ${JSON.stringify(k.status(id))}`, () => states.includes(k.status(id).state) && k.status(id))
  k.calls = () => { try { return fs.readFileSync(at('calls.txt'), 'utf8').trim().split('\n') } catch { return [] } }
  // the message of a request, found by its made-up name in the text
  k.message = async word => {
    const find = () => tg.sent().findLast(c => c.text.includes(word) && c.reply_markup)
    const c = await until(`message about ${word}`, find)
    const [yes, no] = c.reply_markup.inline_keyboard.flat().map(b => b.callback_data)
    return { text: c.text, yes, no, id: tg.sent().indexOf(c) + 1 }
  }
  k.approve = async (word, o) => { const m = await k.message(word); tg.press(m.id, m.yes, o); return m }
  // every file the keeper wrote, but the key store, the settings and what the test itself writes
  k.written = () => {
    const all = []
    const walk = d => { for (const e of fs.readdirSync(at(d), { withFileTypes: true })) {
      if (e.isDirectory()) walk(path.join(d, e.name))
      else try { all.push(fs.readFileSync(at(d, e.name), 'utf8')) } catch (x) { if (x.code !== 'ENOENT' || !e.name.endsWith('.tmp')) throw x } // renamed meanwhile
    } }
    for (const d of ['inbox', 'outbox', 'work']) walk(d)
    return all.join('\n') + JSON.stringify(tg.calls) + k.runs.map(r => r.out).join('\n')
  }
  t.after(async () => {
    for (const r of k.runs) r.p.kill('SIGKILL')
    await Promise.all(k.runs.map(r => r.ended))
    tg.close()
    try { for (const pid of fs.readFileSync(at('pids.txt'), 'utf8').split('\n').filter(Boolean)) process.kill(Number(pid), 'SIGKILL') } catch {}
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 })
  })
  return k
}
