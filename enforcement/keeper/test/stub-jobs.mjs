// Test only: the real job types plus made-up ones. Every call "to production" is a line in calls.txt.
import fs from 'node:fs'
import path from 'node:path'
import { types as real } from './jobs-real.mjs'
import { Known } from './codes.mjs'
const root = path.dirname(import.meta.dirname)
const call = t => fs.appendFileSync(path.join(root, 'calls.txt'), `${t}\n`)
const wait = ms => new Promise(r => setTimeout(r, ms))
const body = asks => ({
  asks,
  describe: () => [],
  async run({ args, key, addSecret }) {
    fs.appendFileSync(path.join(root, 'pids.txt'), `${process.pid}\n`)
    call(`begin ${args.name}`)
    await wait(Number(args.ms ?? 0))
    const b64 = Buffer.from(key).toString('base64')
    if (args.end === 'throw') throw new Error(`cannot connect with ${key} ${encodeURIComponent(key)} ${b64}`)
    if (args.end === 'known') throw new Known('sql-error', { sqlstate: '42P01', position: 5, message: key })
    if (args.end === 'print') { console.log(key); console.error(key); process.stdout.write(b64); process.exit(3) }
    addSecret('fetched-secret-123456')
    call(`end ${args.name}`)
    return args.end === 'leak' ? { n: `${key} ${b64} fetched-secret-123456`, extra: 'not listed' } : { n: 1 }
  },
})
export const types = { ...real, 'made-up-read': body(false), 'made-up-write': body(true) }
