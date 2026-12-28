// Spike only. Runs as the keeper: answers every request in the inbox, then ends.
import fs from 'node:fs'
import net from 'node:net'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

const root = path.dirname(import.meta.dirname)
const at = (...p) => path.join(root, ...p)
const attempt = f => { try { return f() } catch (e) { return `no: ${e.code ?? e.message}` } }
const connect = (target) => new Promise(done => {
  const s = net.connect(target)
  s.setTimeout(5000, () => { s.destroy(); done('timeout') })
  s.on('connect', () => { s.destroy(); done('yes') })
  s.on('error', e => done(`no: ${e.code}`))
})
const answer = (id, data) => {
  fs.writeFileSync(at('outbox', `${id}.tmp`), JSON.stringify(data))
  fs.renameSync(at('outbox', `${id}.tmp`), at('outbox', `${id}.json`))
}

const jobs = {
  about: async () => ({
    user: os.userInfo().username,
    keyLength: attempt(() => fs.readFileSync(at('keys', 'made-up.txt')).length),
    writeKeys: attempt(() => { fs.writeFileSync(at('keys', 'x'), ''); return 'yes' }),
    writeApp: attempt(() => { fs.writeFileSync(at('app', 'x'), ''); return 'yes' }),
    admin: attempt(() => execFileSync('whoami.exe', ['/groups'], { encoding: 'utf8' }).includes('S-1-5-32-544')),
    temp: os.tmpdir(),
    home: os.homedir(),
    nodeOptions: process.env.NODE_OPTIONS ?? null,
    network: await connect({ host: 'api.telegram.org', port: 443 }),
    docker: await connect({ path: '\\\\.\\pipe\\docker_engine' }),
    rssMB: Math.round(process.memoryUsage().rss / 1e6),
  }),
  sleep: async id => {
    answer(`${id}-started`, { pid: process.pid })
    await new Promise(r => setTimeout(r, 8000))
    return { slept: true }
  },
}

for (let found = true; found;) {
  found = false
  for (const e of fs.readdirSync(at('inbox'), { withFileTypes: true })) {
    if (!/^[a-z0-9-]{1,40}\.json$/.test(e.name)) continue
    found = true
    const id = e.name.slice(0, -5)
    let request
    try {
      const file = at('inbox', e.name)
      const stat = fs.lstatSync(file)
      if (stat.isFile() && stat.size < 4096) request = JSON.parse(fs.readFileSync(file, 'utf8'))
    } catch {}
    fs.rmSync(at('inbox', e.name), { recursive: true, force: true })
    const job = Object.hasOwn(jobs, request?.job ?? '') && jobs[request.job]
    answer(id, job ? await job(id) : { refused: true })
  }
}
fs.appendFileSync(at('log', 'runs.txt'), `${new Date().toISOString()} ${process.pid}\n`)
