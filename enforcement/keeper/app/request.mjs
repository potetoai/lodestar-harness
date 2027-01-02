// KK3, KK4: reads one request. Everything that is not expected is refused, before any key is loaded.
import { Known } from './codes.mjs'
import { types } from './jobs.mjs'

const own = (o, k) => typeof k === 'string' && o && Object.hasOwn(o, k) ? o[k] : undefined
const isObject = o => o !== null && typeof o === 'object' && !Array.isArray(o)
const formats = {
  date: s => /^\d{4}-\d\d-\d\d$/.test(s) && !Number.isNaN(Date.parse(s)) && new Date(s).toISOString().startsWith(s),
  month: s => /^\d{4}-(0[1-9]|1[0-2])$/.test(s),
  number: s => /^\d{1,9}$/.test(s),
  name: s => /^[A-Za-z0-9][A-Za-z0-9_.-]{0,60}$/.test(s),
  version: s => /^\d{14}$/.test(s),
  after: s => s === 'none' || /^\d{14}$/.test(s),
  uuid: s => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(s),
}

const checkArgs = (given, wanted) => {
  if (!isObject(given)) throw new Known('bad-argument')
  for (const name of Object.keys(given)) if (!own(wanted, name)) throw new Known('bad-argument')
  for (const [name, rule] of Object.entries(wanted)) {
    const value = own(given, name)
    if (value === undefined && rule.optional) continue
    const good = typeof value === 'string' && !value.startsWith('-') && (rule.values ? rule.values.includes(value) : own(formats, rule.format)?.(value))
    if (!good) throw new Known('bad-argument')
  }
}

const part = /^[A-Za-z0-9_][A-Za-z0-9_.@+-]*$/
const device = /^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i
const checkFiles = (given, rule) => {
  if (!isObject(given)) throw new Known('bad-file')
  const names = Object.keys(given)
  if (!rule ? names.length : !names.length || names.length > (rule.max ?? 1)) throw new Known('bad-file')
  if (new Set(names.map(n => n.toLowerCase())).size !== names.length) throw new Known('bad-file')
  for (const name of names) {
    const good = typeof given[name] === 'string' && name.length <= 200 && [rule.folder, ...(rule.more ?? [])].some(f => name.startsWith(`${f}/`)) && rule.ext.some(e => name.endsWith(e))
      && name.split('/').every(p => part.test(p) && !p.endsWith('.') && !device.test(p))
    if (!good) throw new Known('bad-file')
  }
}

export const readRequest = (text, config) => {
  let r
  try { r = JSON.parse(text) } catch { throw new Known('malformed') }
  if (!isObject(r) || Object.keys(r).some(k => !['project', 'job', 'args', 'files'].includes(k))) throw new Known('malformed')
  const def = own(own(config.projects, r.project)?.jobs, r.job)
  if (!def) throw new Known('unknown-job')
  const { project, job, args = {}, files = {} } = r
  checkArgs(args, own(types, def.type)?.args ?? def.args ?? {})
  checkFiles(files, def.files)
  return { project, job, args, files, def }
}
