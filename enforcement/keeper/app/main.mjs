// What the task starts. Windows starts it again after a crash, so 5 crashes in 10 minutes switch the
// keeper off until the next request: it ends all requests and leaves with 0, whatever goes wrong.
import fs from 'node:fs'
import path from 'node:path'
const work = path.join(path.dirname(import.meta.dirname), 'work')
const file = path.join(work, 'starts.txt')
let recent = []
try { recent = fs.readFileSync(file, 'utf8').split('\n').filter(t => t && Date.now() - Number(t) < 600e3) } catch {}
const off = recent.length >= 5
const leave = e => {
  // the place of the error, not its text
  const place = String(e?.stack ?? '').split('\n').filter(l => /^\s+at /.test(l)).slice(0, 4).join(' ')
  try { fs.appendFileSync(path.join(work, 'log.txt'), `${new Date().toISOString()} crash ${e?.code ?? e?.name ?? ''} ${place}\n`) } catch {}
  process.exit(off ? 0 : 1)
}
process.on('uncaughtException', leave)
process.on('unhandledRejection', leave)
try {
  fs.writeFileSync(file, off ? '' : [...recent, Date.now()].join('\n'))
  const { main } = await import('./worker.mjs')
  await main(off)
  fs.writeFileSync(file, '')
  process.exit(0)
} catch (e) { leave(e) }
