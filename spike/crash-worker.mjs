// Spike only. argv: <name> [child|grandchild|watch]. First run: starts a child (which starts
// a grandchild) and waits to be killed. Every later run only notes its time and ends.
import fs from 'node:fs'
import net from 'node:net'
import { spawn, spawnSync } from 'node:child_process'
const [name, role] = process.argv.slice(2)
const dir = 'C:\\crash\\out\\'
const pipe = `\\\\.\\pipe\\crash-${name}`
const note = t => fs.appendFileSync(`${dir}${name}.log`, `${new Date().toISOString()} ${process.pid} ${t}\n`)
const start = task => spawnSync('schtasks.exe', ['/run', '/tn', task], { encoding: 'utf8' }).status
const self = import.meta.filename
if (role === 'watch') { // holds a pipe to the worker; when it breaks, starts the worker task again
  const s = net.connect(pipe)
  s.on('connect', () => note('watch connected'))
  s.on('error', e => note(`watch error ${e.code}`))
  s.on('close', () => { note('watch saw the end'); note(`watch restart: ${start(`crash-${name}`)}`) })
} else if (role) {
  note(role)
  if (role === 'child') spawn(process.execPath, [self, name, 'grandchild'], { stdio: 'ignore' })
  setInterval(() => fs.writeFileSync(`${dir}${name}.${role}`, String(Date.now())), 200)
} else if (fs.existsSync(`${dir}${name}.first`)) {
  note('AGAIN')
} else {
  fs.writeFileSync(`${dir}${name}.first`, String(process.pid))
  note('first')
  net.createServer(s => s.on('error', () => {})).listen(pipe, () => {
    if (name === 'watched') note(`watch start: ${start('crash-watch')}`)
  })
  if (name !== 'boot') spawn(process.execPath, [self, name, 'child'], { stdio: 'ignore' })
}
