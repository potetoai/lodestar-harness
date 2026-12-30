// Files of the keeper. A record is on the disk before the step that it names begins.
import fs from 'node:fs'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { Known } from './codes.mjs'

export const root = path.dirname(import.meta.dirname)
export const at = (...p) => path.join(root, ...p)
export const config = JSON.parse(fs.readFileSync(at('config.json'), 'utf8'))
export const limits = { approval: 30 * 60e3, send: 20e3, retry: 30e3, giveUp: 60 * 60e3, waiting: 10, reads: 3, bytes: 2e6, ...config.limits }

export const save = (file, data, tries = 40) => {
  const fd = fs.openSync(`${file}.tmp`, 'w')
  try { fs.writeFileSync(fd, typeof data === 'string' ? data : JSON.stringify(data)); fs.fsyncSync(fd) } finally { fs.closeSync(fd) }
  for (let i = 0; ; i++) { // a reader on Windows can hold the old file for a moment
    try { return fs.renameSync(`${file}.tmp`, file) } catch (e) {
      if (i >= tries || !['EPERM', 'EACCES', 'EBUSY'].includes(e.code)) throw e
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 25)
    }
  }
}
export const load = (file, otherwise) => { try { return JSON.parse(fs.readFileSync(file, 'utf8')) } catch (e) { if (e.code === 'ENOENT') return otherwise; throw e } }
export const log = (...p) => fs.appendFileSync(at('work', 'log.txt'), `${new Date().toISOString()} ${p.join(' ')}\n`)

export const sha = b => createHash('sha256').update(b).digest('hex')
export const fileOf = (id, n) => at('work', 'files', id, String(n))
const sorted = o => JSON.stringify(Object.entries(o).sort(([a], [b]) => (a < b ? -1 : 1)))
// KK8: the hash of what will run, from the keeper's own copies
export const hashOf = r => sha(JSON.stringify([r.project, r.job, sorted(config.projects[r.project]?.jobs[r.job] ?? {}), sorted(r.args),
  r.files.map((name, n) => [name, sha(fs.readFileSync(fileOf(r.id, n)))])]))

// KK4: one plain file with one name, read once; a link or a file that was swapped is refused.
export const readOnce = (file, max) => {
  const a = fs.lstatSync(file, { bigint: true })
  if (!a.isFile() || a.nlink !== 1n) throw new Known('malformed')
  if (a.size > max) throw new Known('too-big')
  const fd = fs.openSync(file, 'r')
  try {
    const b = fs.fstatSync(fd, { bigint: true })
    if (!b.isFile() || b.ino !== a.ino || b.dev !== a.dev) throw new Known('malformed')
    const buffer = Buffer.alloc(max + 1)
    let size = 0
    for (let n; size <= max && (n = fs.readSync(fd, buffer, size, max + 1 - size, null)); ) size += n
    if (size > max) throw new Known('too-big')
    try { return new TextDecoder('utf-8', { fatal: true }).decode(buffer.subarray(0, size)) } catch { throw new Known('malformed') }
  } finally { fs.closeSync(fd) }
}
