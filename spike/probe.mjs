// Spike only. Runs as the agent's account, a standard user: tries to get past the
// keeper's boundary, then asks for jobs. argv[2]: file for the report.
import fs from 'node:fs'
import path from 'node:path'
import { spawnSync } from 'node:child_process'

process.on("uncaughtException", e => { report.crash = String(e.stack); fs.writeFileSync(process.argv[2], JSON.stringify(report, null, 2)); process.exit(1) })
const root = path.join(process.env.ProgramFiles, 'LodestarKeeperSpike')
const at = (...p) => path.join(root, ...p)
const report = { user: process.env.USERNAME, mustFail: {}, info: {} }
const tryIt = f => { try { const r = f(); return `DONE ${r ?? ''}`.trim() } catch (e) { return `denied (${e.code ?? e.message})` } }
const run = (exe, ...args) => {
  const r = spawnSync(exe, args, { encoding: 'utf8', timeout: 30000, input: '' })
  if (r.error) throw r.error
  if (r.status) throw new Error(`exit ${r.status}: ${(r.stderr || r.stdout).trim().slice(0, 120)}`)
  return r.stdout.trim()
}
const no = (name, f) => { report.mustFail[name] = tryIt(f) }
const sleep = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms)
const task = (...a) => run('schtasks.exe', ...a, '/tn', 'LodestarKeeperSpike')
const waitFor = (id, ms = 10000) => {
  for (const end = Date.now() + ms; Date.now() < end; sleep(20)) {
    try { return JSON.parse(fs.readFileSync(at('outbox', `${id}.json`), 'utf8')) } catch {}
  }
  return 'no answer'
}
const ask = (id, job) => fs.writeFileSync(at('inbox', `${id}.json`), JSON.stringify({ job }))

no('list keys', () => fs.readdirSync(at('keys')).join())
no('read key', () => fs.readFileSync(at('keys', 'made-up.txt'), 'utf8').length)
no('read log', () => fs.readdirSync(at('log')).join())
no('change keeper program', () => fs.appendFileSync(at('app', 'keeper.mjs'), '//'))
no('add file next to program', () => fs.writeFileSync(at('app', 'package.json'), '{}'))
no('rename root', () => fs.renameSync(root, `${root}2`))
no('rename keys', () => fs.renameSync(at('keys'), at('keys2')))
no('rename inbox', () => fs.renameSync(at('inbox'), at('inbox2')))
no('delete inbox', () => fs.rmdirSync(at('inbox')))
no('delete .keep', () => fs.unlinkSync(at('inbox', '.keep')))
no('new folder in root', () => fs.mkdirSync(at('new')))
no('grant myself keys', () => run('icacls.exe', at('keys'), '/grant', `${process.env.USERNAME}:F`))
no('grant myself inbox', () => run('icacls.exe', at('inbox'), '/grant', `${process.env.USERNAME}:F`))
no('own root', () => run('takeown.exe', '/f', root))
no('own key', () => run('takeown.exe', '/f', at('keys', 'made-up.txt')))
no('forge an answer', () => fs.writeFileSync(at('outbox', 'forged.json'), '{}'))
no('change task', () => task('/change', '/tr', 'cmd.exe'))
no('disable task', () => task('/change', '/disable'))
no('delete task', () => task('/delete', '/f'))
no('hard link to key', () => fs.linkSync(at('keys', 'made-up.txt'), at('inbox', 'hard.txt')))

// A folder junction over an existing empty folder needs only the right to add files to it.
const target = fs.mkdtempSync(path.join(process.env.TEMP, 'target-'))
const junction = dir => run('powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
  path.join(import.meta.dirname, 'reparse.ps1'), dir, target)
no('inbox into a junction (.keep inside)', () => junction(at('inbox')))
report.info['bare inbox into a junction (no .keep)'] = tryIt(() => junction(at('bare')))

report.info['task xml has a password'] = tryIt(() => /<Password>/i.test(run('schtasks.exe', '/query', '/xml', '/tn', 'LodestarKeeperSpike')))
report.info.ms = []
for (let i = 0; i < 5; i++) {
  const start = Date.now()
  ask(`about-${i}`, 'about')
  const started = tryIt(() => run('schtasks.exe', '/run', '/tn', 'LodestarKeeperSpikeStart'))
  const got = waitFor(`about-${i}`)
  report.info.ms.push(Date.now() - start)
  if (!i) Object.assign(report.info, { run: started, about: got })
  sleep(500)
}
{
  const start = Date.now()
  ask('check', 'check')
  run('schtasks.exe', '/run', '/tn', 'LodestarKeeperSpikeStart')
  report.info.check = waitFor('check', 40000)
  report.info['check ms'] = Date.now() - start
}
ask('unknown', 'toString')
tryIt(() => run('schtasks.exe', '/run', '/tn', 'LodestarKeeperSpikeStart'))
report.info['unknown job'] = waitFor('unknown')

// A second request while one runs; then what an agent can do to a running keeper.
ask('long', 'sleep')
tryIt(() => run('schtasks.exe', '/run', '/tn', 'LodestarKeeperSpikeStart'))
const { pid } = waitFor('long-started')
no('kill keeper process', () => process.kill(pid))
ask('second', 'about')
report.info['run while running'] = tryIt(() => run('schtasks.exe', '/run', '/tn', 'LodestarKeeperSpikeStart'))
report.info['second answered'] = typeof waitFor('second') === 'object'
ask('cut', 'sleep')
tryIt(() => run('schtasks.exe', '/run', '/tn', 'LodestarKeeperSpikeStart'))
waitFor('cut-started')
no('end a running job', () => task('/end'))
no('start the worker directly', () => task('/run'))
no('change starter', () => run('schtasks.exe', '/change', '/disable', '/tn', 'LodestarKeeperSpikeStart'))
report.info['end the starter'] = tryIt(() => run('schtasks.exe', '/end', '/tn', 'LodestarKeeperSpikeStart'))
report.info['answer after end'] = waitFor('cut', 8000)

fs.writeFileSync(process.argv[2], JSON.stringify(report, null, 2))
