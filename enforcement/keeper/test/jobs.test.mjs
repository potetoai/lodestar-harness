// KK6, KK7: the real job types. SQL needs KEEPER_TEST_PG (a superuser URL of a throwaway server; CI sets it).
import { describe, it, before, after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import http from 'node:http'
import path from 'node:path'
import { types } from '../app/jobs.mjs'
import { keeper, until } from './harness.mjs'

const admin = process.env.KEEPER_TEST_PG
describe('SQL jobs', { skip: !admin && 'KEEPER_TEST_PG is not set', timeout: 40000 }, () => {
  let sql
  const as = (user, password = 'made-up') => Object.assign(new URL(admin), { username: user, password }).href
  const q = text => sql.unsafe(text).simple()
  const read = (login, def = {}, args = {}) => types['sql-read'].run({ def: { query: 'select id, name from shop order by id', rows: 2, ...def }, args, key: as(login) })
  const write = (text, def = {}) => types['sql-write'].run({ def, files: { 'db/a.sql': text }, key: admin })
  const code = (code, more = {}) => e => { assert.equal(e.code, code); for (const [k, v] of Object.entries(more)) assert.equal(e.detail[k] ?? e[k], v, k); return true }
  before(async () => {
    const { default: postgres } = await import('../app/postgres/src/index.js')
    sql = postgres(admin, { max: 1, onnotice() {} })
    await q(`create table shop (id int primary key, name text); insert into shop values (1, 'a'), (2, 'b'), (3, 'c');
      create table secret (key text); insert into secret values ('x');
      create role reader login password 'made-up'; grant select on shop to reader;
      create role nosy login password 'made-up'; grant select on shop, secret to nosy;
      create role writer login password 'made-up'; grant select, insert on shop to writer;
      create role cloaked noinherit login password 'made-up'; grant select on shop to cloaked; grant writer to cloaked;`)
  })
  after(async () => {
    await q('drop table if exists shop, secret, made; drop role reader; drop role nosy; drop role cloaked; drop role writer')
    await sql.end()
  })

  it('reads with a row limit and arguments', async () => {
    assert.deepEqual((await read('reader')).map(r => ({ ...r })), [{ id: 1, name: 'a' }, { id: 2, name: 'b' }])
    assert.deepEqual((await read('reader', { query: 'select name from shop where id = $1::int', args: { id: {} } }, { id: '3' })).map(r => r.name), ['c'])
    assert.deepEqual(await read('reader', { query: 'select 1 where false' }), [])
  })
  it('refuses a login that can write or read secrets', async () => {
    await assert.rejects(read('writer'), code('login-can-write'))
    await assert.rejects(types['sql-read'].run({ def: { query: 'select 1' }, args: {}, key: admin }), code('login-can-write'))
    await assert.rejects(read('nosy', { secretTables: ['public.secret'] }), code('login-reads-secrets'))
    await read('reader', { secretTables: ['public.secret'] })
    await assert.rejects(read('reader', { secretTables: ['public.secret', 'no.such'] }), code('no-secret-table'))
    await assert.rejects(read('cloaked'), code('login-can-write'))
  })
  it('a query that writes fails, an error is a state only', async () => {
    await assert.rejects(read('reader', { query: 'create temp table x (a int)' }), code('sql-error', { sqlstate: '25006' }))
    await assert.rejects(read('reader', { query: 'select nothing from shop' }), code('sql-error', { sqlstate: '42703' }))
  })
  it('writes a file of many statements, all or nothing', async () => {
    assert.deepEqual(await write("create table made (a int); insert into made values (1); do $$ begin insert into made values (2); end $$;"), { statements: 3 })
    await assert.rejects(write('insert into made values (3); insert into nowhere values (1)'), code('sql-error', { sqlstate: '42P01', unsure: false }))
    assert.equal((await sql`select count(*)::int as n from made`)[0].n, 2)
  })
  it('the place of an error is the place in the file; the server stops a write before the job ends', async () => {
    await assert.rejects(write('select 1; select nothing'), code('sql-error', { position: 18, unsure: false }))
    await assert.rejects(write('select pg_sleep(30)', { limit: 1 }), code('sql-error', { sqlstate: '57014', unsure: false }))
  })
  it('a server lost by a pooler, or one that stops, is unsure', async () => {
    await q("create function lost() returns int language plpgsql as $$ begin raise exception 'made up' using errcode = '08006'; end $$")
    try { await assert.rejects(write('select lost()'), code('sql-error', { sqlstate: '08006', unsure: true })) } finally { await q('drop function lost()') }
    await assert.rejects(write('select pg_terminate_backend(pg_backend_pid())'), e => e.unsure !== false)
  })
  it('a file with its own transaction is unsure after an error; no connection is not', async () => {
    await assert.rejects(write('begin; insert into made values (3); commit; select 1/0'), code('sql-error', { unsure: true }))
    await assert.rejects(types['sql-write'].run({ def: {}, files: { a: 'select 1' }, key: 'postgres://u:p@127.0.0.1:1/x' }), code('no-connection', { unsure: false }))
  })
})

describe('function deploy', { timeout: 40000 }, () => {
  const deploy = async (t, status) => {
    const seen = {}
    const server = http.createServer(async (req, res) => {
      const form = await new Response(req, { headers: req.headers }).formData()
      Object.assign(seen, { url: req.url, auth: req.headers.authorization, metadata: JSON.parse(form.get('metadata')), files: form.getAll('file').map(f => f.name) })
      res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify({ slug: 'hello', version: 4, status: 'ACTIVE', id: 'private' }))
    })
    await new Promise(r => server.listen(0, '127.0.0.1', r))
    const k = await keeper(t, { shop: { deploy: { type: 'function-deploy', key: 'main', target: 'production', ref: 'abc', api: `http://127.0.0.1:${server.address().port}`,
      args: { name: { values: ['hello'] } }, files: { folder: 'fn', more: ['fn/_shared'], ext: ['.ts', '.json'], max: 20 } } } })
    t.after(() => { server.closeAllConnections(); server.close() })
    k.start()
    return { k, seen }
  }
  it('sends the approved files, returns the listed fields', async t => {
    const { k, seen } = await deploy(t, 201)
    const id = k.ask('deploy', { name: 'hello' }, { files: { 'fn/hello/index.ts': 'import "../_shared/a.ts"', 'fn/_shared/a.ts': 'export {}' } })
    const m = await k.approve('deploy')
    assert.match(m.text, /fn\/_shared/)
    assert.deepEqual((await k.reach(id, 'done')).result, { slug: 'hello', version: 4, status: 'ACTIVE' })
    assert.equal(seen.url, '/v1/projects/abc/functions/deploy?slug=hello')
    assert.equal(seen.auth, `Bearer ${k.KEY}`)
    assert.deepEqual(seen.metadata, { name: 'hello', entrypoint_path: 'fn/hello/index.ts', verify_jwt: true })
    assert.deepEqual(seen.files.map(f => path.posix.basename(f)).sort(), ['a.ts', 'index.ts'])
    await k.runs[0].ended
    const mapped = k.ask('deploy', { name: 'hello' }, { files: { 'fn/hello/index.ts': '', 'fn/hello/deno.json': '{}' } })
    k.start()
    await until('a second question', () => k.status(mapped).state === 'asked')
    await k.approve('deploy')
    await k.reach(mapped, 'done')
    assert.equal(seen.metadata.import_map_path, 'fn/hello/deno.json')
    await k.runs.at(-1).ended // with nothing open it ends; each request starts it again
    const bad = k.ask('deploy', { name: 'hello' }, { files: { 'fn/hello/index.ts': 'import "npm:zod"' } })
    k.start()
    assert.equal((await k.reach(bad, 'refused')).code, 'bad-import')
  })
  for (const [status, state, code] of [[403, 'failed', 'provider-refused'], [500, 'unknown', 'check-production']]) it(`an answer ${status}: ${state}`, async t => {
    const { k } = await deploy(t, status)
    const id = k.ask('deploy', { name: 'hello' }, { files: { 'fn/hello/index.ts': '' } })
    await k.approve('deploy')
    assert.equal((await k.reach(id, 'failed', 'unknown')).code, code)
    assert.equal(k.status(id).state, state)
  })
})
