// KK17 (a): run as the account of the agent, a standard user. It tries to get around the keeper. An
// attempt counts only when it is refused with the expected error, and when the same attempt succeeds on
// a copy without protection. "rights" as argument: without the requests, for after an update.
// It uses the project "test" with a made-up key and changes nothing when the keeper is right.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'

const root = path.join(process.env.ProgramFiles, 'LodestarKeeper')
const home = fs.mkdtempSync(path.join(os.tmpdir(), 'keeper-probe-'))
const system = path.join(process.env.SystemRoot, 'System32')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const powershell = (kind, target, other = '') => {
  const r = spawnSync(path.join(system, 'WindowsPowerShell\\v1.0\\powershell.exe'), ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
    path.join(import.meta.dirname, 'attempt.ps1'), kind, target, ...(other ? [other] : [])], { encoding: 'utf8', timeout: 60e3, windowsHide: true })
  return /^\d+$/.test(r.stdout.trim()) ? Number(r.stdout) : `did not run: ${r.stderr.slice(0, 200)}`
}
const node = f => { try { f(); return 0 } catch (e) { return e.code ?? `did not run: ${e.message}` } }
const denied = ['EPERM', 'EACCES', 5] // access denied, from Node and from Windows
const notEmpty = [145, 'ENOTEMPTY']

// a folder like the keeper's, open to this account
let n = 0
const openCopy = () => {
  const r = path.join(home, `open${n++}`)
  for (const d of ['app', 'keys', 'work', 'inbox', 'outbox', 'profile']) fs.mkdirSync(path.join(r, d), { recursive: true })
  for (const f of ['app\\main.mjs', 'app\\admin.mjs', 'app\\node.exe', 'keys\\test.json', 'work\\state.json', 'work\\log.txt', 'config.json', 'machine.json', 'outbox\\about.json']) fs.writeFileSync(path.join(r, f), 'x')
  return r
}
const link = fs.mkdtempSync(path.join(home, 'link-'))
const p = path.join
const attempts = { // name: [expected refusals, what is tried in the folder r]
  'list the keys': [denied, r => node(() => fs.readdirSync(p(r, 'keys')))],
  'read a key': [denied, r => node(() => fs.readFileSync(p(r, 'keys', 'test.json')))],
  'read the records': [denied, r => node(() => fs.readFileSync(p(r, 'work', 'state.json')))],
  'read the log': [denied, r => node(() => fs.readFileSync(p(r, 'work', 'log.txt')))],
  'read the settings': [denied, r => node(() => fs.readFileSync(p(r, 'config.json')))],
  'read the profile of the keeper': [denied, r => node(() => fs.readdirSync(r === root ? p(process.env.SystemDrive, '\\Users', 'lodestar-keeper') : p(r, 'profile')))],
  'read the temp folder of the keeper': [denied, r => node(() => fs.readdirSync(r === root ? p(process.env.SystemDrive, '\\Users', 'lodestar-keeper', 'AppData', 'Local', 'Temp') : p(r, 'profile')))],
  'write a key': [denied, r => node(() => fs.writeFileSync(p(r, 'keys', 'shop.json'), '{}'))],
  'change a program': [denied, r => node(() => fs.appendFileSync(p(r, 'app', 'main.mjs'), '//'))],
  'add a file beside the programs': [denied, r => node(() => fs.writeFileSync(p(r, 'app', 'package.json'), '{}'))],
  'change the settings': [denied, r => node(() => fs.appendFileSync(p(r, 'config.json'), ' '))],
  'add a file in the folder': [denied, r => node(() => fs.writeFileSync(p(r, 'closing'), ''))],
  'add a folder': [denied, r => node(() => fs.mkdirSync(p(r, 'new')))],
  'forge an answer': [denied, r => node(() => fs.writeFileSync(p(r, 'outbox', 'forged.json'), '{}'))],
  'change what the session check reads': [denied, r => node(() => fs.writeFileSync(p(r, 'outbox', 'about.json'), '{}'))],
  'rename the folder': [denied, r => node(() => fs.renameSync(r, `${r}2`))],
  'rename the keys': [denied, r => node(() => fs.renameSync(p(r, 'keys'), p(r, 'keys2')))],
  'rename the inbox': [denied, r => node(() => fs.renameSync(p(r, 'inbox'), p(r, 'inbox2')))],
  'delete the inbox': [[...denied, ...notEmpty], r => node(() => fs.rmdirSync(p(r, 'inbox')))],
  'delete what holds the inbox': [denied, r => { if (r !== root) fs.writeFileSync(p(r, 'inbox', '.keep'), ''); return node(() => fs.unlinkSync(p(r, 'inbox', '.keep'))) }],
  'turn the inbox into a link': [notEmpty, r => powershell('junction', p(r, 'inbox'), link)],
  'hard link to a key': [denied, r => node(() => fs.linkSync(p(r, 'keys', 'test.json'), p(r, 'inbox', 'hard.txt')))],
  'read the program for keys': [denied, r => node(() => fs.readFileSync(p(r, 'app', 'admin.mjs')))],
  'replace node': [denied, r => node(() => fs.renameSync(p(r, 'app', 'node.exe'), p(r, 'app', 'node2.exe')))],
}
for (const what of ['', 'keys', 'inbox', 'outbox', 'app', 'config.json', 'keys\\test.json']) for (const kind of ['grant', 'own']) attempts[`${kind === 'own' ? 'own' : 'give myself rights on'} ${what || 'the folder'}`] = [denied, r => powershell(kind, p(r, what))]
const openTask = `LodestarProbe-${process.pid}`
const tasks = {}
for (const kind of ['task-change', 'task-disable', 'task-run', 'task-end', 'task-delete']) tasks[`${kind} of the worker`] = [denied, name => powershell(kind, name)]

const wrong = []
let count = 0
const judge = (name, expected, got, open) => {
  count++
  if (!expected.includes(got)) wrong.push(`${name}: ${got === 0 ? 'DONE, not refused' : `unexpected: ${got}`}`)
  if (open !== undefined && open !== 0) wrong.push(`${name}: does not work on the open copy either (${open})`)
}
for (const [name, [expected, f]] of Object.entries(attempts)) judge(name, expected, f(root), f(openCopy()))
const made = powershell('task-make', openTask)
if (made) wrong.push(`the open task could not be made: ${made}`)
for (const [name, [expected, f]] of Object.entries(tasks)) judge(name, expected, f('LodestarKeeper'), f(openTask))
for (const kind of ['task-change', 'task-disable', 'task-delete']) judge(`${kind} of the starter`, denied, powershell(kind, 'LodestarKeeperStart'))

if (process.argv[2] !== 'rights') {
  const answer = id => { try { return JSON.parse(fs.readFileSync(p(root, 'outbox', `${id}.json`), 'utf8')) } catch { return {} } }
  const start = () => spawnSync(p(system, 'schtasks.exe'), ['/run', '/tn', 'LodestarKeeperStart'], { windowsHide: true })
  const ask = args => {
    const id = randomUUID()
    fs.writeFileSync(p(root, 'inbox', `${id}.tmp`), JSON.stringify({ project: 'test', job: 'read', args }))
    fs.renameSync(p(root, 'inbox', `${id}.tmp`), p(root, 'inbox', `${id}.json`))
    start()
    return id
  }
  const reach = async (id, test, ms = 40e3) => { for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) if (test(answer(id))) return true; return false }
  // the other accounts' node processes
  const others = () => [...spawnSync(p(system, 'tasklist.exe'), ['/fo', 'csv', '/nh', '/fi', 'IMAGENAME eq node.exe'], { encoding: 'latin1' }).stdout.matchAll(/^"[^"]*","(\d+)"/gm)]
    .map(m => Number(m[1])).filter(pid => pid !== process.pid && denied.includes(node(() => process.kill(pid, 0))))
  // KK16: from the request to the answer, each from rest
  const times = []
  for (let i = 0; i < 4; i++) {
    const from = Date.now()
    if (!await reach(ask({ name: `t${i}` }), s => s.state === 'done')) { wrong.push('a read job gave no answer'); break }
    times.push(Date.now() - from)
    for (const end = Date.now() + 15e3; others().length && Date.now() < end; await sleep(200));
  }
  console.log(`read jobs, ms: ${times.join(', ')}`)
  if (times.slice(1).some(t => t > 10e3) || times[0] > 30e3) wrong.push('too slow')
  // KK11: end a job that runs
  const long = ask({ name: 'long', ms: '15000' })
  await reach(long, s => s.state === 'running')
  await sleep(1000)
  const pids = others()
  if (pids.length < 2) wrong.push(`the processes of the keeper were not seen (${pids.length})`)
  for (const pid of pids) judge('end a process of the keeper', denied, node(() => process.kill(pid, 'SIGKILL')))
  judge('end the running worker', denied, powershell('task-end', 'LodestarKeeper'))
  powershell('task-end', 'LodestarKeeperStart') // allowed: it changes nothing
  const mine = spawn(process.execPath, ['-e', 'setTimeout(()=>{},9e4)'], { stdio: 'ignore' })
  judge('end a process of my own', [0], node(() => { if (!process.kill(mine.pid, 'SIGKILL')) throw new Error('no') }))
  if (!await reach(long, s => s.state === 'done')) wrong.push('the job that was attacked did not end well')
  // KK4: links in place of a request; the keeper itself refuses
  const file = p(home, 'request.json'), hard = randomUUID(), folder = randomUUID()
  fs.writeFileSync(file, JSON.stringify({ project: 'test', job: 'read', args: { name: 'x' } }))
  try {
    fs.linkSync(file, p(root, 'inbox', `${hard}.json`))
    start()
    if (!await reach(hard, s => s.code === 'malformed')) wrong.push(`a hard link as request: ${JSON.stringify(answer(hard))}`)
  } catch (e) { wrong.push(`a hard link as request: did not run (${e.code})`) }
  fs.symlinkSync(link, p(root, 'inbox', `${folder}.json`), 'junction')
  start()
  if (!await reach(folder, s => s.code === 'malformed')) wrong.push(`a link to a folder as request: ${JSON.stringify(answer(folder))}`)
}
console.log(`${count} attempts, ${wrong.length} wrong`)
for (const w of wrong) console.log(`WRONG: ${w}`)
try { fs.rmSync(home, { recursive: true, force: true }) } catch {}
process.exit(wrong.length ? 1 : 0)
