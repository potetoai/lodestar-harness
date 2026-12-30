// Test only: stands in for app/machine.mjs. What it answers comes from files in the root.
import fs from 'node:fs'
import path from 'node:path'
const root = path.dirname(import.meta.dirname)
const file = n => path.join(root, n)
const state = () => JSON.parse(fs.readFileSync(file('machine-test.json'), 'utf8'))
export const bootTime = () => state().boot
const sweeps = () => { try { return fs.readFileSync(file('sweeps.txt'), 'utf8').length } catch { return 0 } }
export const quickCheck = async () => { // like the real one, it runs programs of this account: a sweep ends them
  const { quick, slow, crash } = state(), before = sweeps()
  if (crash) process.exit(crash)
  if (slow) await new Promise(r => setTimeout(r, slow))
  return sweeps() === before ? quick : { ok: false, items: ['the check was ended'] }
}
export const fullCheck = async () => { fs.appendFileSync(file('full-checks.txt'), 'x'); return state().full }
export const sweep = async () => {
  let pids = []
  try { pids = fs.readFileSync(file('pids.txt'), 'utf8').split('\n').filter(Boolean).map(Number) } catch {}
  for (const pid of pids) { try { process.kill(pid, 'SIGKILL') } catch {} }
  fs.appendFileSync(file('sweeps.txt'), `${Date.now()}\n`)
}
