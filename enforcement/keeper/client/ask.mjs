// The agent's side of the key keeper. It never sees a key.
//   node ask.mjs check                                          the check of this session (KK2 c)
//   node ask.mjs <project> <job> [name=value ...] [file ...]    sends a request, prints the answer
//   after=folder   the version of the migration before the named file, read from its folder
//   +<file>        the entry of a function, with its map and all files its imports lead to
// Files are named from the current folder, with /. Exit code: 0 done, 1 any other end, 2 not sent.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { mapsBeside, reachedFrom } from '../app/bundle.mjs'

const root = path.join(process.env.ProgramFiles ?? 'C:\\Program Files', 'LodestarKeeper')
const at = (...p) => path.join(root, ...p)
const system = path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32')
const stop = text => { console.error(text); process.exit(2) }
const run = (exe, ...args) => {
  const r = spawnSync(path.join(system, exe), args, { encoding: 'utf8', windowsHide: true, timeout: 10e3 }) // two of these must fit into the 30 s of the hook
  return r.status === 0 && r.stdout ? r.stdout : null
}

// The words of cmdkey depend on the language of Windows; the values behind the colons do not.
export const savedLogins = (text, accounts) => {
  const found = new Set(), names = new Map(accounts.map(a => [a.toLowerCase(), a]))
  for (const entry of text.split(/\r?\n\s*\r?\n/)) {
    const values = entry.split(/\r?\n/).map(l => /^\s+[^:]+:\s*(.*?)\s*$/.exec(l)?.[1]).filter(Boolean)
    if (/interactive=/i.test(entry)) found.add('a login saved by "runas /savecred" (cmdkey /list)')
    for (const v of values) {
      const a = names.get(v.replace(/^.*\\/, '').toLowerCase())
      if (a) found.add(`a login of ${a} is saved on this account (cmdkey /list)`)
      // a login for Windows itself with the address of a Microsoft account: whose it is cannot be seen
      else if (/\bdomain:/i.test(entry) && !/^\w+:/.test(v) && /^MicrosoftAccount\\|^[^\\\s]+@[^\\\s]+$/i.test(v)) found.add('not checked: a saved login of a Microsoft account (cmdkey /list); remove it or say whose it is')
    }
  }
  return [...found]
}

// KK8: with the owner's Telegram open here, the agent's account could press the button itself.
export const telegram = (home = os.homedir()) => {
  const has = (...p) => fs.existsSync(path.join(home, 'AppData', ...p))
  let packages = []
  try { packages = fs.readdirSync(path.join(home, 'AppData', 'Local', 'Packages')) } catch {}
  return has('Roaming', 'Telegram Desktop') || packages.some(n => /telegram|unigram/i.test(n))
    ? ['Telegram for the desktop is, or was, on this account. Log it out, remove it and its folder "Telegram Desktop"'] : []
}

// A saved login of the keeper or an administrator, or rights of an administrator, would get around the keeper.
export const session = () => {
  const found = []
  const groups = run('whoami.exe', '/groups', '/fo', 'csv', '/nh')
  if (!groups || !groups.includes('S-1-16-')) found.push('not checked: the rights of this session')
  else if (/S-1-5-32-544"|S-1-16-(12288|16384)"/.test(groups)) found.push('this session has, or can get, administrator rights')
  let accounts
  try { ({ accounts } = JSON.parse(fs.readFileSync(at('about.json'), 'utf8'))) } catch {}
  const logins = run('cmd.exe', '/d', '/c', 'chcp 65001 >nul & cmdkey.exe /list')
  if (!accounts?.length || !logins) found.push('not checked: saved logins')
  else {
    found.push(...savedLogins(logins, accounts))
  }
  found.push(...telegram())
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

// KK19: the keeper compares this version with the newest one in the history.
export const versionBefore = (names, file) => {
  const all = names.filter(n => /^\d+_.*\.sql$/.test(n)).sort()
  const versions = all.map(n => n.split('_')[0])
  if (!all.includes(file)) throw new Error(`not a migration of its folder: ${file}`)
  if (versions.some(v => v.length !== 14) || new Set(versions).size !== versions.length) throw new Error('a version in this folder is there twice or has not 14 digits')
  return versions[all.indexOf(file) - 1] ?? 'none'
}
// read(name) gives the text of a file, or undefined when there is none
export const filesOf = (entry, read) => {
  const beside = mapsBeside(entry).filter(n => read(n) !== undefined)
  if (beside.length > 1) throw new Error(`two maps beside ${entry}`)
  return Object.fromEntries([...beside, ...reachedFrom(entry, read, beside[0])].map(n => [n, read(n)]))
}
const fileIfThere = name => fs.existsSync(path.join(process.cwd(), name)) ? readFile(name) : undefined
const gather = rest => {
  const args = {}, files = {}
  for (const r of rest) {
    const m = /^(\w+)=(.*)$/s.exec(r)
    if (m) args[m[1]] = m[2]
    else if (r.startsWith('+')) {
      try { Object.assign(files, filesOf(r.slice(1), fileIfThere)) } catch (e) { stop(`${r.slice(1)}: ${e.code === 'bad-import' ? 'an import is not pinned, or its file is not there' : e.message}`) }
    } else files[r] = readFile(r)
  }
  if (args.after === 'folder') {
    const [file, ...others] = Object.keys(files)
    if (!file || others.length) stop('after=folder needs one migration file.')
    try { args.after = versionBefore(fs.readdirSync(path.dirname(file)), path.basename(file)) } catch (e) { stop(e.message) }
  }
  return { args, files }
}

const main = async ([project, job, ...rest]) => {
  if (!fs.existsSync(root)) { if (project === 'check') return 0; stop('The key keeper is not installed on this machine.') }
  const found = session()
  if (found.length) { console.error(`Key keeper: this session is not safe, so no request is sent. Tell the owner:\n${found.map(f => `- ${f}`).join('\n')}`); return 2 }
  if (project === 'check') return 0
  if (!project || !job) stop('Say the project and the job.')
  const { args, files } = gather(rest)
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
