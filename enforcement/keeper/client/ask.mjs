// The agent's side of the key keeper. It never sees a key.
//   node ask.mjs check                                          the check of this session (KK2 c)
//   node ask.mjs <project> <job> [name=value ...] [file ...]    sends a request, prints the answer
// Files are named from the current folder, with /. Exit code: 0 done, 1 any other end, 2 not sent.
import fs from 'node:fs'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'

const root = path.join(process.env.ProgramFiles ?? 'C:\\Program Files', 'LodestarKeeper')
const at = (...p) => path.join(root, ...p)
const system = path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32')
const stop = text => { console.error(text); process.exit(2) }
const run = (exe, ...args) => {
  const r = spawnSync(path.join(system, exe), args, { encoding: 'utf8', windowsHide: true, timeout: 20e3 })
  return r.status === 0 && r.stdout ? r.stdout : null
}

// A saved login of the keeper or an administrator, or rights of an administrator, would get around the keeper.
export const session = () => {
  const found = []
  const groups = run('whoami.exe', '/groups', '/fo', 'csv', '/nh')
  if (!groups || !groups.includes('S-1-16-')) found.push('not checked: the rights of this session')
  else if (/S-1-5-32-544"|S-1-16-(12288|16384)"/.test(groups)) found.push('this session has, or can get, administrator rights')
  let accounts
  try { ({ accounts } = JSON.parse(fs.readFileSync(at('outbox', 'about.json'), 'utf8'))) } catch {}
  const logins = run('cmd.exe', '/d', '/c', 'chcp 65001 >nul & cmdkey.exe /list')
  if (!accounts?.length || !logins) found.push('not checked: saved logins')
  else {
    const words = logins.toLowerCase().split(/[\s\\/=:@]+/)
    for (const a of accounts) if (words.includes(a.toLowerCase())) found.push(`a login of ${a} is saved on this account (cmdkey /list)`)
    if (/interactive=/i.test(logins)) found.push('a login saved by "runas /savecred" (cmdkey /list)')
  }
  return found
}

const readFile = name => {
  if (path.isAbsolute(name) || name.includes('\\') || name.split('/').includes('..')) stop(`Name the file from this folder, with /: ${name}`)
  let p = process.cwd()
  for (const part of name.split('/')) {
    p = path.join(p, part)
    if (fs.lstatSync(p, { throwIfNoEntry: false })?.isSymbolicLink()) stop(`A link is not sent: ${name}`)
  }
  try { return new TextDecoder('utf-8', { fatal: true }).decode(fs.readFileSync(p)) } catch { return stop(`Cannot read as text: ${name}`) }
}

const main = async ([project, job, ...rest]) => {
  if (!fs.existsSync(root)) { if (project === 'check') return 0; stop('The key keeper is not installed on this machine.') }
  const found = session()
  if (found.length) { console.error(`Key keeper: this session is not safe, so no request is sent. Tell the owner:\n${found.map(f => `- ${f}`).join('\n')}`); return 2 }
  if (project === 'check') return 0
  if (!project || !job) stop('Say the project and the job.')
  const args = {}, files = {}
  for (const r of rest) { const m = /^(\w+)=(.*)$/s.exec(r); if (m) args[m[1]] = m[2]; else files[r] = readFile(r) }
  const id = randomUUID()
  fs.writeFileSync(at('inbox', `${id}.tmp`), JSON.stringify({ project, job, args, files }))
  fs.renameSync(at('inbox', `${id}.tmp`), at('inbox', `${id}.json`))
  if (run('schtasks.exe', '/run', '/tn', 'LodestarKeeperStart') === null) console.error('The keeper could not be started; the request waits.')
  let last = ''
  for (const end = Date.now() + 100 * 60e3; Date.now() < end; await new Promise(r => setTimeout(r, 200))) {
    let s
    try { s = JSON.parse(fs.readFileSync(at('outbox', `${id}.json`), 'utf8')) } catch { continue }
    if (s.state !== last) { last = s.state; console.log(JSON.stringify(s)) }
    if (!['accepted', 'asked', 'approved', 'running'].includes(s.state)) return s.state === 'done' ? 0 : 1
  }
  console.error(`No final answer yet. It will be in ${at('outbox', `${id}.json`)}`)
  return 1
}
if (path.resolve(process.argv[1] ?? '') === import.meta.filename) process.exitCode = await main(process.argv.slice(2))
