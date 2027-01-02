// What the settings of a job may say (KK14). The texts are for the owner, who enters them.
import { Known } from './codes.mjs'
import { types } from './jobs.mjs'

const fail = text => { throw new Known(text) }
const isObject = o => o !== null && typeof o === 'object' && !Array.isArray(o)
const text = v => typeof v === 'string' && v.length > 0
const list = (v, test = text) => Array.isArray(v) && v.length > 0 && v.every(test)
const number = (v, max) => Number.isInteger(v) && v > 0 && v <= max
const folder = v => typeof v === 'string' && v.split('/').every(p => /^[\w.-]+$/.test(p) && !/^\.+$/.test(p))
export const isKeyName = v => /^[a-z][A-Za-z0-9_]{0,30}$/.test(v)
const rules = {
  type: v => Object.hasOwn(types, v), key: isKeyName, target: text, fields: v => list(v), rows: v => number(v, 1000), limit: v => number(v, 3600),
  query: text, secretTables: v => Array.isArray(v) && v.every(t => /^(\w+|"[^"]+")\.(\w+|"[^"]+")$/.test(t)), ref: v => /^[a-z0-9-]{1,40}$/.test(v), verifyJwt: v => typeof v === 'boolean',
  args: v => isObject(v) && Object.values(v).every(a => isObject(a) && (list(a.values) || ['date', 'month', 'number', 'name', 'uuid'].includes(a.format))),
  files: v => isObject(v) && folder(v.folder) && list(v.ext, e => /^\.\w+$/.test(e)) && (v.max === undefined || number(v.max, 200)) && (v.more === undefined || list(v.more, folder)),
}
const needs = {
  'sql-read': ['query', 'fields', 'secretTables'], 'sql-write': ['target', 'files'], 'function-deploy': ['target', 'files', 'ref', 'args'],
  migration: ['target', 'files'], 'migration-state': ['secretTables'], 'provider-read': ['ref'],
}
// KK18: a folder beside the functions, never one that holds a function or lies in one. Below the folder
// of the functions only a name that no function can have. Windows does not tell capitals apart.
const beside = (functions, more) => {
  const f = `${functions}/`.toLowerCase(), m = `${more}/`.toLowerCase()
  return !f.startsWith(m) && (!m.startsWith(f) || m[f.length] === '_')
}

export const checkJobs = jobs => {
  if (!isObject(jobs) || !Object.keys(jobs).length) fail('The file holds no jobs.')
  const functionFolders = Object.values(jobs).filter(d => d?.type === 'function-deploy' && folder(d.files?.folder)).map(d => d.files.folder)
  for (const [name, def] of Object.entries(jobs)) {
    if (!/^[a-z0-9][a-z0-9-]{0,30}$/.test(name) || !isObject(def)) fail(`Bad job: ${name}`)
    for (const [k, v] of Object.entries(def)) if (!Object.hasOwn(rules, k) || !rules[k](v)) fail(`Job ${name}: bad setting ${k}`)
    for (const k of ['type', 'key', ...(needs[def.type] ?? [])]) if (def[k] === undefined) fail(`Job ${name}: ${k} is missing`)
    for (const k of ['fields', 'args']) if (types[def.type][k] && def[k] !== undefined) fail(`Job ${name}: the type ${def.type} has its own ${k}`)
    if (['migration-state', 'provider-read'].includes(def.type)) for (const k of ['query', 'files']) if (def[k] !== undefined) fail(`Job ${name}: the type ${def.type} takes no ${k}`)
    if (['sql-write', 'migration'].includes(def.type) && (def.files.max ?? 1) !== 1) fail(`Job ${name}: one file at a time`)
    if (def.type !== 'function-deploy') { if (def.files?.more) fail(`Job ${name}: only a function-deploy takes more folders`); continue }
    const functions = def.args.name
    if (!functions || functions.optional || !list(functions.values, v => /^[A-Za-z0-9][\w-]{0,60}$/.test(v))) fail(`Job ${name}: name the functions it may deploy (args.name.values)`)
    for (const m of def.files.more ?? []) if (!functionFolders.every(f => beside(f, m))) fail(`Job ${name}: the folder ${m} holds functions or lies in one`)
  }
  return jobs
}
