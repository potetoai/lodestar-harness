// KK15: is a production key still in reach of this account? Run as the account of the agent, after the switch.
//   node leftover.mjs <project folder> ... [--ref <id of a production project>] ...
// With --ref, keys that name another project (staging) are left out. Each key that is found is tried with
// one reading call to the service that issued it; a dead one does not count. No value is ever shown.
// Exit code: 0 nothing left, 1 something found, not checked, or left for the owner to judge.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'

const folders = [], refs = []
for (let i = 2; i < process.argv.length; i++) if (process.argv[i] === '--ref') refs.push(process.argv[++i]); else folders.push(path.resolve(process.argv[i]))
if (!folders.length || refs.some(r => !/^[a-z0-9]{20}$/.test(r ?? ''))) { console.error('Say the project folders, and --ref with the id of each production project.'); process.exit(2) }

const test = process.env.LEFTOVER_TEST_API // only the tests set it
const call = async (url, headers = {}) => { // true: it works, false: it is dead, null: not known
  try {
    const u = new URL(url)
    const r = await fetch(test ? test + u.pathname : url, { headers, redirect: 'error', signal: AbortSignal.timeout(15e3) })
    return r.ok ? true : r.status === 401 ? false : null
  } catch { return null }
}
const first = async (list, f) => { let last = list.length ? false : null; for (const x of list) { const r = await f(x); if (r) return true; if (r === null) last = null } return last }
const rest = (ref, key) => call(`https://${ref}.supabase.co/rest/v1/`, { apikey: key, authorization: `Bearer ${key}` })
const payload = jwt => { try { return JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url').toString()) } catch { return {} } }
const kinds = [
  { name: 'Supabase access token', find: /\bsbp_\w{20,}/g, works: k => call('https://api.supabase.com/v1/projects', { authorization: `Bearer ${k}` }) },
  { name: 'Supabase secret key', find: /\bsb_secret_[\w-]{16,}/g, works: k => first(refs, r => rest(r, k)) },
  { name: 'Supabase service key', find: /\beyJ[\w-]+\.eyJ[\w-]+\.[\w-]+/g, counts: k => { const p = payload(k); return p.role === 'service_role' && (!refs.length || !p.ref || refs.includes(p.ref)) },
    works: k => { const { ref } = payload(k); return /^[a-z0-9]{20}$/.test(ref ?? '') ? rest(ref, k) : null } },
  { name: 'database address with a password', find: /\bpostgres(?:ql)?(?:\+\w+)?:\/\/[^\s:@/"'`]+:(?:(?!postgres(?:ql)?(?:\+\w+)?:\/\/)[^\s"'`])+@(?:(?!postgres(?:ql)?(?:\+\w+)?:\/\/)[^\s"'`])+/g,
    counts: (k, where) => {
      const parts = k.split('@') // more than two: which one stands before the server cannot be told
      const host = parts.length === 2 ? /^(?:\[[^\]]*\]|[^:/?])*/.exec(parts[1])[0] : 'not clear'
      // this machine, and the usual names inside Docker
      if (/^(localhost|127(\.\d+){3}|\[::1\]|0\.0\.0\.0|host\.docker\.internal|db|postgres)$/i.test(host) && !/[?&]host/i.test(k)) return false
      if (!refs.length || refs.some(r => k.includes(r))) return true
      if (!/postgres\.[a-z0-9]{20}:|@db\.[a-z0-9]{20}\.supabase\./.test(k)) unjudged.add(`a database address with a password, server ${host}, in ${where}`)
      return false // it names another project
    }, works: () => null },
  { name: 'Telegram bot token', find: /\b\d{8,12}:[\w-]{35}(?![\w-])/g, works: k => call(`https://api.telegram.org/bot${k}/getMe`) },
]

const unjudged = new Set(), looked = [], found = new Map(), names = new Map(), missed = []
const search = (where, text) => {
  for (const kind of kinds) for (const [k] of text.matchAll(kind.find)) {
    if (kind.counts && !kind.counts(k, where)) continue
    const f = found.get(k) ?? { kind, places: new Set() }
    f.places.add(where); found.set(k, f)
  }
}
// Windows PowerShell writes UTF-16 with ">"
const decode = b => {
  if (b[0] === 0xfe && b[1] === 0xff) return Buffer.from(b.subarray(0, b.length & ~1)).swap16().toString('utf16le')
  const zeros = b.subarray(0, 400).filter((x, i) => i % 2 && x === 0).length
  return (b[0] === 0xff && b[1] === 0xfe) || zeros > Math.min(b.length, 400) / 4 ? b.toString('utf16le') : b.toString('utf8')
}
const read = (file, listNames) => {
  let text
  try { text = decode(fs.readFileSync(file)) } catch (e) { if (e.code !== 'ENOENT') missed.push(`${file} (${e.code})`); return }
  looked.push(file)
  search(file, text)
  if (listNames) for (const [, n] of text.matchAll(/^\s*(?:export\s+)?(\w*(?:SECRET|PRIVATE|TOKEN|PASSWORD|KEY)\w*)\s*=\s*['"]?[^\s'"]/gim)) (names.get(file) ?? names.set(file, new Set()).get(file)).add(n)
}

// --- the projects and their worktrees
const secretFile = /^\.env|\.env$|^\.dev\.vars|\.(pem|key)$|credentials|service[-_]?account.*\.json$|secrets?\.(json|ya?ml|toml)$/i
const walk = dir => {
  let list
  try { list = fs.readdirSync(dir, { withFileTypes: true }) } catch (e) { missed.push(`${dir} (${e.code})`); return }
  for (const e of list) {
    const p = path.join(dir, e.name)
    if (e.isDirectory()) { if (!['node_modules', '.git', '.venv', '.next'].includes(e.name)) walk(p) } // a link is not followed
    else if (secretFile.test(e.name)) read(p, true)
  }
}
const all = new Set(folders)
for (const f of folders) {
  if (!fs.existsSync(path.join(f, '.git'))) continue
  const r = spawnSync('git', ['-C', f, 'worktree', 'list', '--porcelain'], { encoding: 'utf8', windowsHide: true })
  if (r.status !== 0) missed.push(`the worktrees of ${f}`)
  else for (const [, w] of r.stdout.matchAll(/^worktree (.+?)\r?$/gm)) if (fs.existsSync(w)) all.add(path.resolve(w))
}
for (const f of all) { looked.push(`${f} (files with keys by their name)`); walk(f) }

// --- logins of command line tools, history of the shells, variables
const home = os.homedir(), data = process.env.APPDATA ?? path.join(home, '.config')
const history = [path.join(home, '.bash_history'), path.join(home, '.zsh_history'), path.join(home, '.psql_history'), path.join(home, '.node_repl_history')]
try { const d = path.join(data, 'Microsoft', 'Windows', 'PowerShell', 'PSReadLine'); for (const n of fs.readdirSync(d)) history.push(path.join(d, n)) } catch {}
for (const f of [...history, path.join(home, '.supabase', 'access-token'), path.join(home, '.pgpass'), path.join(data, 'postgresql', 'pgpass.conf'), path.join(home, '.netrc'), path.join(home, '.npmrc')]) read(f)
looked.push('history of the shells', 'logins of command line tools', 'environment variables')
search('environment variables', Object.values(process.env).join('\n'))
if (process.platform === 'win32') {
  const r = spawnSync(path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32', 'cmdkey.exe'), ['/list'], { encoding: 'latin1', windowsHide: true })
  if (r.status !== 0) missed.push('logins saved in Windows')
  else { looked.push('logins saved in Windows'); for (const [, n] of r.stdout.matchAll(/target=(\S*supabase\S*)/gi)) missed.push(`the login "${n}" saved in Windows: its key cannot be read here, remove it`) }
}

let bad = 0
for (const [f, n] of names) unjudged.add(`${[...n].join(', ')} in ${f}`)
for (const [k, { kind, places }] of found) {
  const works = await kind.works(k)
  if (works !== false) bad++
  console.log(`${works ? 'WORKS' : works === false ? 'dead' : 'FOUND, not tried'}: ${kind.name} in ${[...places].join(', ')}`)
}
for (const m of missed) console.log(`not checked: ${m}`)
for (const u of unjudged) console.log(`not judged, is it for production? ${u}`)
console.log(`Looked in:\n  ${looked.join('\n  ')}`)
console.log('Not looked in: transcripts of agents, browsers, other accounts.')
console.log(bad || missed.length ? `${bad} key(s) left, ${missed.length} not checked, ${unjudged.size} to judge.` : unjudged.size ? `No key found by its form, but ${unjudged.size} to judge: see above.` : 'No working production key found.')
process.exitCode = bad || missed.length || unjudged.size ? 1 : 0
