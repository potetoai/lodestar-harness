// KK2 (b): what the keeper itself can see of the machine. The elevated install checked everything
// (check.ps1) and saved what it found; here any difference from that counts as a failure.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFile } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const system = path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32')
const run = (exe, args, timeout = 20e3) => new Promise((done, failed) => {
  const p = execFile(path.join(system, exe), args, { windowsHide: true, timeout, maxBuffer: 5e7, encoding: 'latin1' }, (e, out) => {
    if (e && typeof e.code !== 'number') failed(e); else done({ code: e?.code ?? 0, out })
  })
  p.stdin?.on('error', () => {}).end()
})

const policy = 'HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\System'
const settings = [[policy, 'EnableLUA'], [policy, 'ConsentPromptBehaviorUser'],
  ['HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\Installer', 'AlwaysInstallElevated'],
  ['HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon', 'DefaultPassword']]
const setting = async ([key, name]) => {
  const { out } = await run('reg.exe', ['query', key, '/v', name])
  const value = new RegExp(`^\\s+${name}\\s+REG_\\w+\\s+(.*?)\\s*$`, 'm').exec(out)?.[1]
  return [name, value === undefined ? 'none' : name === 'DefaultPassword' ? 'set' : value]
}
// The names stand between a line of dashes and the closing line; the other lines depend on the language.
const members = async group => {
  const { code, out } = await run('net.exe', ['localgroup', group])
  const lines = out.split(/\r?\n/).filter(l => l.trim())
  const from = lines.findIndex(l => /^-{5,}$/.test(l.trim()))
  const names = lines.slice(from + 1, -1).map(l => l.trimEnd()).sort()
  if (code || from < 0 || !names.length) throw new Error('no list of administrators')
  return names
}
export const snapshot = async group => {
  const [administrators, ...values] = await Promise.all([members(group), ...settings.map(setting)])
  return { administrators, settings: Object.fromEntries(values) }
}

const ascii = o => JSON.stringify(o).replace(/[^ -~]/g, c => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`)
const saved = () => JSON.parse(fs.readFileSync(path.join(import.meta.dirname, '..', 'machine.json'), 'utf8'))

// moves a little with the clock; worker.mjs allows for that
export const bootTime = () => Math.round(Date.now() - os.uptime() * 1000)

export const quickCheck = async () => {
  const { adminGroup, quick } = saved(), now = await snapshot(adminGroup), items = []
  if (JSON.stringify(now.administrators) !== JSON.stringify(quick.administrators)) items.push('The administrators of this machine changed.')
  for (const [, name] of settings) if (now.settings[name] !== quick.settings[name]) items.push(`The setting ${name} changed.`)
  return { ok: !items.length, items }
}

export const fullCheck = async () => {
  const { agent, services } = saved()
  const { code, out } = await run('WindowsPowerShell\\v1.0\\powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
    '-File', path.join(import.meta.dirname, 'check.ps1'), '-AgentSid', agent, '-Boot'], 90e3)
  if (code) throw new Error('check.ps1')
  const now = JSON.parse(Buffer.from(out, 'latin1').toString('utf8'))
  // What only an administrator can read was read at the install. That holds as long as the command is the same.
  const known = i => {
    const name = i.about.replace(/^service /, ''), before = services[name], seen = now.services[name]
    if (i.kind !== 'not-checked' || !Object.hasOwn(services, name) || !seen) return false
    return seen === before || (seen.endsWith('|?') && before.startsWith(seen.slice(0, -1))) // |? its library cannot be read
  }
  const items = now.items.filter(i => !known(i)).map(i => i.text)
  return { ok: !items.length && Object.keys(now.services).length > 0, items }
}

// KK11: ends every other process of this account. conhost is the console Windows gave to this
// process; ending it could end the keeper.
export const sweep = async () => {
  for (const end = Date.now() + 15e3; ;) {
    const { code, out } = await run('tasklist.exe', ['/fo', 'csv', '/nh', '/fi', `USERNAME eq ${os.userInfo().username}`])
    if (code) throw new Error('tasklist')
    const rest = [...out.matchAll(/^"([^"]*)","(\d+)"/gm)].map(m => ({ name: m[1].toLowerCase(), pid: Number(m[2]) }))
      .filter(p => p.pid !== process.pid && !['conhost.exe', 'tasklist.exe'].includes(p.name))
    if (!rest.length) return
    if (Date.now() > end) throw new Error('processes are left')
    for (const p of rest) { try { process.kill(p.pid, 'SIGKILL') } catch {} }
    await new Promise(r => setTimeout(r, 100))
  }
}

// for the install: node machine.mjs <group of administrators>
if (process.argv[1] === fileURLToPath(import.meta.url)) console.log(ascii(await snapshot(process.argv[2])))
