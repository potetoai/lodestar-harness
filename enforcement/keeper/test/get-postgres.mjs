// Test only: puts the pinned package into app/postgres (not in git), so that jobs.test.mjs can use it.
import fs from 'node:fs'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { spawnSync } from 'node:child_process'
const here = path.join(import.meta.dirname, '..')
const { url, sha512 } = JSON.parse(fs.readFileSync(path.join(here, 'programs.json'), 'utf8')).postgres
const file = Buffer.from(await (await fetch(url)).arrayBuffer())
if (createHash('sha512').update(file).digest('base64') !== sha512) throw new Error('wrong checksum')
const target = path.join(here, 'app', 'postgres')
fs.mkdirSync(target, { recursive: true })
const { status } = spawnSync('tar', ['-xzf', '-', '--strip-components=1'], { cwd: target, input: file, stdio: ['pipe', 'inherit', 'inherit'] })
process.exit(status ?? 1)
