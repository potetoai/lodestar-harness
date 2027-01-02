// The job types. Whether a job asks the owner stands here and not in the settings (KK7, KK8).
// check(def, request): refuses before a key is loaded. describe(files, args, def): lines for the question.
// fields, args: fixed here, the settings cannot give others.
// run(): returns fields, or throws Known. Any other error of a write counts as "unknown".
import { checkImports } from './bundle.mjs'
import { Known } from './codes.mjs'
import { hasTransaction, ownTransaction, readSql } from './sql.mjs'

const connect = async (key, options = {}) => {
  const { default: postgres } = await import('./postgres/src/index.js')
  return postgres(key, { max: 1, prepare: false, connect_timeout: 15, idle_timeout: 5, onnotice() {}, ...options })
}
const sqlError = (e, unsure) => /^[0-9A-Z]{5}$/.test(e?.code) && e?.severity
  ? new Known('sql-error', { sqlstate: e.code, position: Number(e.position) || undefined }, unsure) : e
// The server or the way to it is gone, so a commit under way may have happened. 08: a pooler lost the server. 25P04: the time limit, always before the commit.
const lost = e => /^08/.test(e?.code) || (e?.severity !== 'ERROR' && e?.code !== '25P04')

// Runs work(tx) in a read-only transaction, for a login that can neither write nor read a secret table.
const reading = async (def, key, work) => {
  const sql = await connect(key, { connection: { default_transaction_read_only: true, statement_timeout: (def.limit ?? 30) * 1000 } })
  try {
    return await sql.begin('isolation level read committed read only', async tx => {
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
      return work(tx)
    })
  } catch (e) { throw sqlError(e, false) } finally { await sql.end({ timeout: 2 }).catch(() => {}) }
}

const sqlRead = {
  asks: false,
  describe: () => [],
  run: ({ def, args, key }) => reading(def, key, async tx => {
    // one fetch of a cursor: the row limit holds on the server; leaving the loop closes the cursor
    for await (const rows of tx.unsafe(def.query, Object.keys(def.args ?? {}).map(k => args[k] ?? null)).cursor(def.rows ?? 100)) return [...rows]
    return []
  }),
}

const sqlLines = text => readSql(text).map(s => ({ text: `${s.kind} ${s.table}`, danger: s.danger }))
// The server stops before the job reaches its limit: then the end is known.
const serverLimit = def => Math.max(1, (def.limit ?? 60) - 5) * 1000
// A connection that reads quotes as sql.mjs does, and the version of the server. Nothing was sent before it.
const writing = async (def, key) => {
  const sql = await connect(key, { connection: { statement_timeout: serverLimit(def), standard_conforming_strings: 'on' } })
  try {
    const [server] = await sql`select current_setting('server_version_num')::int as version, current_setting('standard_conforming_strings') as strings`
    if (server.strings === 'on') return { sql, version: server.version }
  } catch {}
  await sql.end({ timeout: 2 }).catch(() => {})
  throw new Known('no-connection')
}

const sqlWrite = {
  asks: true,
  fields: ['statements'],
  check: (def, r) => { for (const text of Object.values(r.files)) readSql(text) },
  describe: files => Object.entries(files).flatMap(([name, text]) => [{ text: name }, ...sqlLines(text)]),
  async run({ def, files, key }) {
    const [text] = Object.values(files)
    const statements = readSql(text)
    const { sql, version } = await writing(def, key)
    let before = ''
    try {
      // many statements are one transaction, with one limit for all of them
      if (version >= 170000 && statements.length > 1 && !ownTransaction(statements)) before = `set local transaction_timeout = ${serverLimit(def)}; `
      await sql.unsafe(before + text).simple()
      return { statements: statements.length }
    } catch (e) {
      // the whole file is one transaction, unless it has its own commands for that
      if (Number(e?.position) > before.length) e.position = Number(e.position) - before.length
      throw sqlError(e, ownTransaction(statements) || lost(e))
    } finally { await sql.end({ timeout: 2 }).catch(() => {}) }
  },
}

// KK19: one migration and its row in the history of the provider, both or none.
const migrationName = name => /^(\d{14})_([^/]+)\.sql$/.exec(name.split('/').at(-1)) ?? []
const migration = {
  asks: true,
  args: { after: { format: 'after' } },
  fields: ['version', 'statements'],
  check: (def, r) => {
    const [[name, text]] = Object.entries(r.files)
    const [, version] = migrationName(name)
    if (!version || name.slice(def.files.folder.length + 1).includes('/')) throw new Known('bad-file')
    if (r.args.after !== 'none' && version <= r.args.after) throw new Known('not-later')
    if (/supabase_migrations/i.test(text)) throw new Known('names-history')
    readSql(text)
    if (hasTransaction(text)) throw new Known('own-transaction')
  },
  describe: (files, { after }) => {
    const [[name, text]] = Object.entries(files)
    const [, version] = migrationName(name)
    return [
      { always: true, text: { en: `New version: ${version}`, vi: `Phiên bản mới: ${version}` } },
      { always: true, text: after === 'none' ? { en: 'After: none, the first one', vi: 'Sau phiên bản: chưa có, đây là bản đầu tiên' } : { en: `After version: ${after}`, vi: `Sau phiên bản: ${after}` } },
      { text: name }, ...sqlLines(text),
    ]
  },
  async run({ def, args, files, key }) {
    const [[file, text]] = Object.entries(files)
    const [, version, name] = migrationName(file)
    const statements = readSql(text).length
    const { sql, version: server } = await writing(def, key)
    let ready = false // from here on the commit may have been sent
    try {
      return await sql.begin('isolation level read committed', async tx => {
        if (server >= 170000) await tx.unsafe(`set local transaction_timeout = ${serverLimit(def)}`).simple()
        const columns = await tx`select a.attname as name from pg_catalog.pg_attribute a join pg_catalog.pg_class c on c.oid = a.attrelid join pg_catalog.pg_namespace n on n.oid = c.relnamespace
          where n.nspname = 'supabase_migrations' and c.relname = 'schema_migrations' and c.relkind = 'r' and a.attnum > 0 and not a.attisdropped`
        if (!['version', 'name', 'statements'].every(w => columns.some(c => c.name === w))) throw new Known('no-history')
        // no other writer until the end of this transaction; each statement sees what was committed before it
        await tx.unsafe("set local lock_timeout = '5s'").simple()
        try { await tx.unsafe('lock table supabase_migrations.schema_migrations in share row exclusive mode').simple() } catch (e) { throw e?.code === '55P03' ? new Known('history-locked') : e }
        await tx.unsafe('set local lock_timeout to default').simple()
        const there = (await tx`select version from supabase_migrations.schema_migrations`).map(r => r.version)
        if (!there.every(v => /^\d{14}$/.test(v))) throw new Known('bad-history')
        if (there.includes(version)) throw new Known('already-applied')
        if ((there.sort().at(-1) ?? 'none') !== args.after) throw new Known('not-next')
        await tx.unsafe(text).simple()
        // full names: the file may have changed where names are looked up
        const row = await tx`insert into supabase_migrations.schema_migrations (version, name, statements)
          values (${version}::pg_catalog.text, ${name}::pg_catalog.text, array[${text}::pg_catalog.text]::pg_catalog.text[])`
        if (row.count !== 1) throw new Known('history-not-written')
        ready = true
        return { version, statements }
      })
    } catch (e) {
      if (e instanceof Known) throw e
      if (e?.code === 'TRANSACTION_ROLLED_BACK') throw new Known('rolled-back')
      const known = sqlError(e, ready && lost(e))
      // without the commit nothing stays, whatever cut the connection
      throw known instanceof Known || ready ? known : new Known('connection-lost')
    } finally { await sql.end({ timeout: 2 }).catch(() => {}) }
  },
}
// After an unknown result: "applied" means all of it was; not applied means none of it, once "writing" is false.
const migrationState = {
  asks: false,
  args: { version: { format: 'version' } },
  fields: ['applied', 'writing'],
  describe: () => [],
  run: ({ def, args, key }) => reading(def, key, async tx => {
    await tx.unsafe('set local row_security = off').simple() // a row that a policy hides is an error, not "not applied"
    // The locks first: a writer that ended before this look is seen by the next one. One that waits counts too.
    const [locks] = await tx`select exists (select 1 from pg_catalog.pg_locks l join pg_catalog.pg_class c on c.oid = l.relation join pg_catalog.pg_namespace n on n.oid = c.relnamespace
      where l.locktype = 'relation' and l.database = (select oid from pg_catalog.pg_database where datname = current_database())
        and n.nspname = 'supabase_migrations' and c.relname = 'schema_migrations' and l.mode not in ('AccessShareLock', 'RowShareLock')) as writing`
    const [row] = await tx`select exists (select 1 from supabase_migrations.schema_migrations where version = ${args.version}) as applied`
    return { applied: row.applied, writing: locks.writing }
  }),
}

const entryOf = (def, args) => `${def.files.folder}/${args.name}/index.ts`
const foldersOf = (def, args) => [`${def.files.folder}/${args.name}`, ...(def.files.more ?? [])]
const functionDeploy = {
  asks: true,
  fields: ['slug', 'version', 'status'],
  check: (def, r) => {
    if (!def.args?.name?.values) throw new Known('bad-settings') // saved before the names had to be a list
    const own = foldersOf(def, r.args)
    if (!Object.keys(r.files).every(n => own.some(f => n.startsWith(`${f}/`)))) throw new Known('bad-file') // of another function
    checkImports(r.files, entryOf(def, r.args))
  },
  describe: (files, args, def) => {
    const names = Object.keys(files), open = def.verifyJwt === false
    return [
      { text: { en: `Function: ${args.name}`, vi: `Hàm: ${args.name}` } },
      { text: { en: `Files: ${names.length}`, vi: `Số tệp: ${names.length}` } },
      ...foldersOf(def, args).filter(f => names.some(n => n.startsWith(`${f}/`))).map(f => ({ text: { en: `From folder: ${f}`, vi: `Từ thư mục: ${f}` } })),
      { danger: open, text: open ? { en: 'Does NOT check the sign-in of the caller', vi: 'KHÔNG kiểm tra đăng nhập của người gọi' } : { en: 'Checks the sign-in of the caller', vi: 'Có kiểm tra đăng nhập của người gọi' } },
    ].map(l => ({ ...l, always: true }))
  },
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

// KK20: fixed addresses and fields. A field of another form ends the job; nothing else of an answer gets out.
const isText = v => typeof v === 'string', isNumber = v => typeof v === 'number', isSwitch = v => typeof v === 'boolean', isTextOrNull = v => v === null || isText(v)
const badAnswer = () => { throw new Known('bad-answer') }
const take = (o, wanted) => {
  if (o === null || typeof o !== 'object' || Array.isArray(o)) badAnswer()
  return Object.fromEntries(Object.entries(wanted).map(([name, test]) => Object.hasOwn(o, name) && test(o[name]) ? [name, o[name]] : badAnswer()))
}
const takeAll = (a, wanted) => Array.isArray(a) ? a.map(o => take(o, wanted)) : badAnswer()
const secretState = (o, name) => !Object.hasOwn(o, name) ? 'missing' : o[name] === null || o[name] === '' ? 'not set' : isText(o[name]) ? 'set' : badAnswer()
const authFields = {
  site_url: isText, uri_allow_list: isTextOrNull, external_google_client_id: isTextOrNull, external_google_additional_client_ids: isTextOrNull,
  ...Object.fromEntries(['external_google_enabled', 'external_google_skip_nonce_check', 'external_google_email_optional', 'external_email_enabled', 'mailer_autoconfirm',
    'disable_signup', 'saml_enabled', 'oauth_server_enabled', 'refresh_token_rotation_enabled'].map(name => [name, isSwitch])),
  security_refresh_token_reuse_interval: isNumber,
}
const settings = {
  functions: ['functions', a => takeAll(a, { slug: isText, version: isNumber, status: isText, verify_jwt: isSwitch })],
  auth: ['config/auth', o => {
    const fixed = take(o, authFields)
    const switches = Object.keys(o).filter(name => /^(external|hook)_[a-z0-9_]{1,60}_enabled$/.test(name))
    return { ...fixed, ...take(o, Object.fromEntries(switches.map(name => [name, isSwitch]))), external_google_secret: secretState(o, 'external_google_secret') }
  }],
  'third-party-auth': ['config/auth/third-party-auth', a => takeAll(a, { id: isText })],
  api: ['postgrest', o => take(o, { max_rows: isNumber, db_schema: isText })],
}
const providerRead = {
  asks: false,
  args: { what: { values: Object.keys(settings) } },
  fields: ['answer'],
  describe: () => [],
  async run({ def, args, key }) {
    const [address, read] = settings[args.what]
    const res = await fetch(`${def.api ?? 'https://api.supabase.com'}/v1/projects/${encodeURIComponent(def.ref)}/${address}`, { headers: { authorization: `Bearer ${key}` }, redirect: 'error' })
    if (!res.ok) throw new Known(res.status >= 500 ? 'provider-error' : 'provider-refused', { status: res.status })
    let answer
    try { answer = await res.json() } catch { badAnswer() }
    return { answer: read(answer) }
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

export const types = { 'sql-read': sqlRead, 'sql-write': sqlWrite, migration, 'migration-state': migrationState, 'function-deploy': functionDeploy, 'provider-read': providerRead,
  'test-read': test(false), 'test-write': test(true) }
