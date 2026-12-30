// What the owner enters, in a window opened as administrator (KK14). A key goes from the hidden prompt
// straight into the key store: never into an argument, another file or the screen.
//   node admin.mjs bot                    the token of the Telegram bot and the owner's user id
//   node admin.mjs key <project> <name>   one key
//   node admin.mjs jobs <project> <file>  the jobs of a project; shows them and asks
import { Known } from './codes.mjs'
import { types } from './jobs.mjs'
import { at, load, readOnce, save, sha } from './store.mjs'

const fail = text => { throw new Known(text) }
let rest = ''
// one line; what is typed into a hidden prompt is not shown
const line = (question, hidden) => new Promise((done, failed) => {
  const { stdin, stdout } = process
  stdout.write(question)
  const raw = hidden && stdin.isTTY
  if (raw) stdin.setRawMode(true)
  stdin.setEncoding('utf8')
  const end = (f, v) => { stdin.off('data', more); stdin.off('end', over); stdin.pause(); if (raw) { stdin.setRawMode(false); stdout.write('\n') } f(v) }
  const over = () => end(failed, new Known('Nothing was entered.'))
  const more = d => {
    for (const c of d) {
      if (raw && c === '\u0003') return end(failed, new Known('Stopped.'))
      if (raw && (c === '\b' || c === '\u007f')) rest = rest.slice(0, -1)
      else rest += c
    }
    const m = /^([^\r\n]*)\r?[\r\n]/.exec(rest)
    if (m) { rest = rest.slice(m[0].length); end(done, m[1].replace(/^\ufeff/, '').trim()) }
  }
  stdin.on('data', more).on('end', over).resume()
  more('')
})

const project = name => /^[a-z0-9][a-z0-9-]{0,30}$/.test(name ?? '') && name !== 'bot' ? name : fail('A project name has small letters, digits and dashes, and is not "bot".')
const isObject = o => o !== null && typeof o === 'object' && !Array.isArray(o)
const text = v => typeof v === 'string' && v.length > 0
const list = (v, test = text) => Array.isArray(v) && v.length > 0 && v.every(test)
const number = (v, max) => Number.isInteger(v) && v > 0 && v <= max
const rules = {
  type: v => Object.hasOwn(types, v), key: v => /^[a-z][A-Za-z0-9_]{0,30}$/.test(v), target: text, fields: v => list(v), rows: v => number(v, 1000), limit: v => number(v, 3600),
  query: text, secretTables: v => Array.isArray(v) && v.every(t => /^(\w+|"[^"]+")\.(\w+|"[^"]+")$/.test(t)), ref: v => /^[a-z0-9-]{1,40}$/.test(v), verifyJwt: v => typeof v === 'boolean',
  args: v => isObject(v) && Object.values(v).every(a => isObject(a) && (list(a.values) || ['date', 'month', 'number', 'name', 'uuid'].includes(a.format))),
  files: v => isObject(v) && /^[\w./-]+$/.test(v.folder ?? '') && list(v.ext, e => /^\.\w+$/.test(e)) && (v.max === undefined || number(v.max, 200)),
}
const needs = { 'sql-read': ['query', 'fields', 'secretTables'], 'sql-write': ['target', 'files'], 'function-deploy': ['target', 'files', 'ref'] }
const checkJobs = jobs => {
  if (!isObject(jobs) || !Object.keys(jobs).length) fail('The file holds no jobs.')
  for (const [name, def] of Object.entries(jobs)) {
    if (!/^[a-z0-9][a-z0-9-]{0,30}$/.test(name) || !isObject(def)) fail(`Bad job: ${name}`)
    for (const [k, v] of Object.entries(def)) if (!Object.hasOwn(rules, k) || !rules[k](v)) fail(`Job ${name}: bad setting ${k}`)
    for (const k of ['type', 'key', ...(needs[def.type] ?? [])]) if (def[k] === undefined) fail(`Job ${name}: ${k} is missing`)
    if (def.type === 'sql-write' && (def.files.max ?? 1) !== 1) fail(`Job ${name}: one file at a time`)
  }
  return jobs
}

const actions = {
  async bot() {
    const token = await line('Token of the bot (not shown): ', true)
    if (!/^\d+:[\w-]{10,}$/.test(token)) fail('This is not a bot token.')
    const owner = Number(await line('Your Telegram user id: '))
    if (!Number.isSafeInteger(owner) || owner <= 0) fail('A user id is a number.')
    save(at('keys', 'bot.json'), { token })
    save(at('config.json'), { ...load(at('config.json')), owner })
    return 'Saved the bot and the owner.'
  },
  async key(name, key) {
    const file = at('keys', `${project(name)}.json`)
    if (!rules.key(key ?? '')) fail('Give the name of the key.')
    const value = await line(`Key ${key} of ${name} (not shown): `, true)
    if (value.length < 8) fail('Too short for a key. Nothing was saved.')
    save(file, { ...load(file, {}), [key]: value })
    return `Saved the key ${key} of ${name}, ${value.length} characters.`
  },
  async jobs(name, file) {
    project(name)
    const given = readOnce(file ?? fail('Give the file with the jobs.'), 1e6) // read once: what is shown is what is saved
    let jobs
    try { jobs = checkJobs(JSON.parse(given.replace(/^\ufeff/, ''))) } catch (e) { throw e instanceof Known ? e : new Known('The file is not valid JSON.') }
    for (const [job, def] of Object.entries(jobs)) console.log(`\n${job}: ${types[def.type].asks ? 'ASKS you each time' : 'reads, runs without asking'}\n${JSON.stringify(def, null, 2)}`)
    console.log(`\nChecksum of the file: ${sha(given).slice(0, 12)}`)
    if (await line(`These replace all jobs of ${name}. Type yes: `) !== 'yes') fail('Nothing was changed.')
    const config = load(at('config.json'))
    save(at('config.json'), { ...config, projects: { ...config.projects, [name]: { jobs } } })
    return `Saved the jobs of ${name}.`
  },
}

try {
  const [action, ...args] = process.argv.slice(2)
  if (!Object.hasOwn(actions, action ?? '')) fail('Say what to enter: bot, key <project> <name>, jobs <project> <file>.')
  console.log(await actions[action](...args))
  process.exit(0)
} catch (e) {
  console.error(e instanceof Known ? e.code : ['EPERM', 'EACCES'].includes(e.code) ? 'No access. Open the window as administrator.' : `Failed: ${e.code ?? e.name}`)
  process.exit(1)
}
