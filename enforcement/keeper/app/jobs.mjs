// The job types. Whether a job asks the owner stands here and not in the settings (KK7, KK8).
// check(def, request): refuses before a key is loaded. describe(files, args): lines for the question.
// run(): returns fields, or throws Known. Any other error of a write counts as "unknown".
import { checkImports } from './bundle.mjs'
import { Known } from './codes.mjs'
import { ownTransaction, readSql } from './sql.mjs'

const connect = async (key, options = {}) => {
  const { default: postgres } = await import('./postgres/src/index.js')
  return postgres(key, { max: 1, prepare: false, connect_timeout: 15, idle_timeout: 5, onnotice() {}, ...options })
}
const sqlError = (e, unsure) => /^[0-9A-Z]{5}$/.test(e?.code) && e?.severity
  ? new Known('sql-error', { sqlstate: e.code, position: Number(e.position) || undefined }, unsure) : e

const sqlRead = {
  asks: false,
  describe: () => [],
  async run({ def, args, key }) {
    const sql = await connect(key, { connection: { default_transaction_read_only: true, statement_timeout: (def.limit ?? 30) * 1000 } })
    try {
      return await sql.begin('read only', async tx => {
        // with every role that this login could take on with SET ROLE
        const [who] = await tx`select bool_or(r.rolsuper or r.rolbypassrls or r.rolcreaterole or r.rolcreatedb or r.rolreplication
            or r.rolname in ('pg_execute_server_program', 'pg_write_server_files', 'pg_write_all_data') or exists (
            select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where c.relkind in ('r', 'p', 'v', 'm', 'f') and n.nspname not in ('pg_catalog', 'information_schema')
              and n.nspname not like 'pg\\_%' and has_schema_privilege(r.oid, n.oid, 'usage')
              and (has_table_privilege(r.oid, c.oid, 'insert') or has_table_privilege(r.oid, c.oid, 'update')
                or has_table_privilege(r.oid, c.oid, 'delete') or has_table_privilege(r.oid, c.oid, 'truncate')))) as writes
          from pg_roles r where pg_has_role(current_user, r.oid, 'member')`
        if (who?.writes !== false) throw new Known('login-can-write')
        for (const table of def.secretTables ?? []) {
          const [t] = await tx`select bool_or(has_table_privilege(r.oid, c.oid, 'select') or has_any_column_privilege(r.oid, c.oid, 'select')) as reads
            from pg_class c join pg_namespace n on n.oid = c.relnamespace, pg_roles r
            where array[n.nspname::text, c.relname::text] = parse_ident(${table}) and pg_has_role(current_user, r.oid, 'member')`
          if (t?.reads !== false) throw new Known(t?.reads ? 'login-reads-secrets' : 'no-secret-table') // a misspelt name protects nothing
        }
        // one fetch of a cursor: the row limit holds on the server; leaving the loop closes the cursor
        for await (const rows of tx.unsafe(def.query, Object.keys(def.args ?? {}).map(k => args[k] ?? null)).cursor(def.rows ?? 100)) return [...rows]
        return []
      })
    } catch (e) { throw sqlError(e, false) } finally { await sql.end({ timeout: 2 }).catch(() => {}) }
  },
}

const sqlWrite = {
  asks: true,
  fields: ['statements'],
  check: (def, r) => { for (const text of Object.values(r.files)) readSql(text) },
  describe: files => Object.entries(files).flatMap(([name, text]) =>
    [{ text: name }, ...readSql(text).map(s => ({ text: `${s.kind} ${s.table}`, danger: s.danger }))]),
  async run({ def, files, key }) {
    const [text] = Object.values(files)
    const statements = readSql(text)
    // The server stops before the job reaches its limit: then the end is known. And it reads quotes as sql.mjs does.
    const ms = Math.max(1, (def.limit ?? 60) - 5) * 1000
    const sql = await connect(key, { connection: { statement_timeout: ms, standard_conforming_strings: 'on' } })
    let before = ''
    try {
      let server
      try { [server] = await sql`select current_setting('server_version_num')::int as version, current_setting('standard_conforming_strings') as strings` } catch { throw new Known('no-connection') } // nothing was sent yet
      if (server.strings !== 'on') throw new Known('no-connection')
      // many statements are one transaction, with one limit for all of them
      if (server.version >= 170000 && statements.length > 1 && !ownTransaction(statements)) before = `set local transaction_timeout = ${ms}; `
      await sql.unsafe(before + text).simple()
      return { statements: statements.length }
    } catch (e) {
      // the whole file is one transaction, unless it has its own commands for that
      if (Number(e?.position) > before.length) e.position = Number(e.position) - before.length
      throw e instanceof Known ? e : sqlError(e, ownTransaction(statements))
    } finally { await sql.end({ timeout: 2 }).catch(() => {}) }
  },
}

const entryOf = (def, args) => `${def.files.folder}/${args.name}/index.ts`
const functionDeploy = {
  asks: true,
  fields: ['slug', 'version', 'status'],
  check: (def, r) => checkImports(r.files, entryOf(def, r.args)),
  describe: files => Object.keys(files).map(text => ({ text })),
  async run({ def, args, files, key }) {
    const body = new FormData()
    const map = ['deno.json', 'import_map.json'].map(n => `${def.files.folder}/${args.name}/${n}`).find(n => Object.hasOwn(files, n))
    body.set('metadata', JSON.stringify({ name: args.name, entrypoint_path: entryOf(def, args), verify_jwt: def.verifyJwt !== false, ...(map && { import_map_path: map }) }))
    for (const [name, text] of Object.entries(files)) body.append('file', new Blob([text]), name)
    const res = await fetch(`${def.api ?? 'https://api.supabase.com'}/v1/projects/${encodeURIComponent(def.ref)}/functions/deploy?slug=${encodeURIComponent(args.name)}`,
      { method: 'POST', headers: { authorization: `Bearer ${key}` }, body, redirect: 'error' })
    if (res.status >= 400 && res.status < 500) throw new Known('provider-refused', { status: res.status })
    if (!res.ok) throw new Known('provider-error', { status: res.status }, true)
    return res.json()
  },
}

// For the probe and a first press: they need a key like every job, and touch nothing.
const test = asks => ({
  asks,
  describe: () => [],
  async run({ args }) {
    await new Promise(r => setTimeout(r, Math.min(Number(args.ms ?? 0), 20e3)))
    return { ok: true }
  },
})

export const types = { 'sql-read': sqlRead, 'sql-write': sqlWrite, 'function-deploy': functionDeploy, 'test-read': test(false), 'test-write': test(true) }
