// KK19, KK22: migrations against a real PostgreSQL (KEEPER_TEST_PG, a superuser URL of a throwaway server; CI sets it).
import fs from 'node:fs'
import { describe, it, before, beforeEach, after } from 'node:test'
import assert from 'node:assert/strict'
import { types } from '../app/jobs.mjs'
import { keeper } from './harness.mjs'

const admin = process.env.KEEPER_TEST_PG
if (process.env.CI && process.platform === 'linux' && !admin) throw new Error('KEEPER_TEST_PG is not set: these tests must run here')
describe('migrations', { skip: !admin && 'KEEPER_TEST_PG is not set', timeout: 60000 }, () => {
  let sql, url
  const q = text => sql.unsafe(text).simple()
  const V = n => `2027010200000${n}`
  const run = (n, after, text, key = url) => types.migration.run({ def: { limit: 20 }, args: { after }, files: { [`db/migrations/${V(n)}_step_${n}.sql`]: text }, key })
  const code = (code, more = {}) => e => { assert.equal(e.code, code, e.stack); assert.equal(e.unsure, false); for (const [k, v] of Object.entries(more)) assert.equal(e.detail[k], v, k); return true }
  const history = async () => (await sql`select version, name, statements from supabase_migrations.schema_migrations order by version`).map(r => ({ ...r }))
  const tables = async () => (await sql`select tablename from pg_tables where schemaname = 'public' and tablename like 'mig%' order by 1`).map(r => r.tablename)
  const state = version => types['migration-state'].run({ def: { secretTables: [] }, args: { version }, key: Object.assign(new URL(url), { username: 'mig_reader', password: 'made-up' }).href })
  before(async () => {
    const { default: postgres } = await import('../app/postgres/src/index.js')
    const first = postgres(admin, { max: 1, onnotice() {} })
    await first.unsafe('drop database if exists keeper_migrations').simple()
    await first.unsafe('create database keeper_migrations').simple()
    await first.end()
    url = Object.assign(new URL(admin), { pathname: '/keeper_migrations' }).href
    sql = postgres(url, { max: 1, onnotice() {} })
  })
  beforeEach(async () => {
    // word for word what the provider's CLI runs (pkg/migration/history.go, v2.40.0)
    await q(`drop schema if exists supabase_migrations cascade; drop schema public cascade; create schema public;
      CREATE SCHEMA IF NOT EXISTS supabase_migrations;
      CREATE TABLE IF NOT EXISTS supabase_migrations.schema_migrations (version text NOT NULL PRIMARY KEY);
      ALTER TABLE supabase_migrations.schema_migrations ADD COLUMN IF NOT EXISTS statements text[];
      ALTER TABLE supabase_migrations.schema_migrations ADD COLUMN IF NOT EXISTS name text`)
  })
  after(async () => { await q('drop owned by mig_reader; drop role mig_reader').catch(() => {}); await sql.end() })

  it('runs on the version of the provider', { skip: !process.env.CI }, async () => {
    assert.equal(Math.floor((await sql`select current_setting('server_version_num')::int as v`)[0].v / 10000), 17)
  })
  it('applies the file and writes the history', async () => {
    const text = "create table mig1 (a int); insert into mig1 values (1); -- it's done"
    assert.deepEqual(await run(1, 'none', text), { version: V(1), statements: 2 })
    assert.deepEqual(await run(2, V(1), 'do $$ begin create table mig2 (a int); end $$'), { version: V(2), statements: 1 })
    assert.deepEqual(await history(), [{ version: V(1), name: 'step_1', statements: [text] }, { version: V(2), name: 'step_2', statements: ['do $$ begin create table mig2 (a int); end $$'] }])
    assert.deepEqual(await tables(), ['mig1', 'mig2'])
  })
  it('a file that changes names and roles for itself cannot move the history row', async () => {
    await run(1, 'none', "create table mig1 (a int); create type public.text as enum ('x'); set local search_path = public, pg_catalog")
    assert.equal((await history())[0].version, V(1))
  })
  it('fails half way: nothing is left, the place of the error is the place in the file', async () => {
    await assert.rejects(run(1, 'none', 'create table mig1 (a int); select nothing'), code('sql-error', { sqlstate: '42703', position: 35 }))
    for (const [text, sqlstate] of [['create table mig1 (a int); do $$ begin commit; end $$', '2D000'], ['create table mig1 (a int); create index concurrently i on mig1 (a)', '25001'],
      ['create table mig1 (a int primary key); create table mig2 (b int references mig1 deferrable initially deferred); insert into mig2 values (5)', '23503']]) {
      await assert.rejects(run(1, 'none', text), code('sql-error', { sqlstate }))
    }
    assert.deepEqual([await tables(), await history()], [[], []])
  })
  it('refuses another place in the history', async () => {
    const text = 'create table mig9 (a int)'
    await assert.rejects(run(2, V(1), text), code('not-next'))
    await run(1, 'none', 'select 1'); await run(3, V(1), 'select 1')
    await assert.rejects(run(3, V(1), text), code('already-applied'))
    await assert.rejects(run(4, V(1), text), code('not-next'))
    await assert.rejects(run(4, 'none', text), code('not-next'))
    await assert.rejects(run(2, V(1), text), code('not-next')) // skipped before: a newer one is there
    await sql`insert into supabase_migrations.schema_migrations (version) values ('5')`
    await assert.rejects(run(4, V(3), text), code('bad-history'))
    assert.deepEqual(await tables(), [])
    assert.equal((await history()).length, 3)
  })
  it('without the table or a column: refused, nothing is made', async () => {
    const text = 'create table mig9 (a int)'
    await q('alter table supabase_migrations.schema_migrations drop column name')
    await assert.rejects(run(1, 'none', text), code('no-history'))
    await q('drop schema supabase_migrations cascade')
    await assert.rejects(run(1, 'none', text), code('no-history'))
    assert.deepEqual(await tables(), [])
    assert.equal((await sql`select count(*)::int as n from pg_namespace where nspname = 'supabase_migrations'`)[0].n, 0)
  })
  it('two at once: one is applied', async () => {
    const both = await Promise.allSettled([1, 2].map(n => run(n, 'none', `create table mig${n} (a int); select pg_sleep(1)`)))
    assert.deepEqual(both.map(b => b.status).sort(), ['fulfilled', 'rejected'])
    assert.equal(both.find(b => b.reason).reason.code, 'not-next')
    assert.equal((await history()).length, 1); assert.equal((await tables()).length, 1)
  })
  it('another writer holds the table: refused after a short wait; the limit does not stay for the file', async () => {
    await sql.begin(async tx => {
      await tx`insert into supabase_migrations.schema_migrations (version) values (${V(1)})`
      await assert.rejects(run(2, 'none', 'create table mig2 (a int)'), code('history-locked'))
      throw new Error('back')
    }).catch(e => { if (e.message !== 'back') throw e })
    await run(1, 'none', `create table mig1 as select current_setting('lock_timeout') as t`)
    assert.equal((await sql`select t from mig1`)[0].t, '0')
  })
  it('no connection, or one cut before the commit: nothing happened', async () => {
    await assert.rejects(run(1, 'none', 'select 1', 'postgres://u:p@127.0.0.1:1/x'), code('no-connection'))
    await assert.rejects(run(1, 'none', 'create table mig1 (a int); select pg_terminate_backend(pg_backend_pid())'), e => e.unsure === false)
    assert.deepEqual([await tables(), await history()], [[], []])
  })
  it('cut during the commit: unsure, never a sure failure', async () => {
    await assert.rejects(run(1, 'none', `create table mig1 (a int); create function public.cut() returns trigger language plpgsql as $$ begin perform pg_terminate_backend(pg_backend_pid()); return null; end $$;
      create constraint trigger cut after insert on mig1 deferrable initially deferred for each row execute function public.cut(); insert into mig1 values (1)`), e => e.unsure !== false)
  })
  it('a pooler that lost the server: unsure during the commit, a sure failure before it', async () => {
    const lost = `create table mig1 (a int); create function public.cut() returns trigger language plpgsql as $$ begin raise exception 'made up' using errcode = '08006'; end $$;
      create constraint trigger cut after insert on mig1 deferrable initially DEFERRED for each row execute function public.cut(); insert into mig1 values (1)`
    await assert.rejects(run(1, 'none', lost), e => e.detail?.sqlstate === '08006' && e.unsure === true)
    await assert.rejects(run(1, 'none', lost.replace('DEFERRED', 'IMMEDIATE')), code('sql-error', { sqlstate: '08006' }))
  })
  it('through the keeper: question, press, run, answer', async t => {
    const k = await keeper(t, { shop: { schema: { type: 'migration', key: 'main', target: 'production', limit: 20, files: { folder: 'db/migrations', ext: ['.sql'] } } } })
    fs.writeFileSync(k.at('keys', 'shop.json'), JSON.stringify({ main: url }))
    const id = k.ask('schema', { after: 'none' }, { files: { [`db/migrations/${V(1)}_step_1.sql`]: 'create table mig1 (a int)' } })
    k.start()
    const m = await k.approve('schema')
    assert.ok(m.text.includes(V(1)) && m.text.includes('CREATE TABLE mig1'), m.text)
    assert.deepEqual((await k.reach(id, 'done', 'failed', 'unknown')).result, { version: V(1), statements: 1 })
    assert.equal((await history())[0].name, 'step_1')
  })
  it('the state does not hide behind row security or an older snapshot', async () => {
    await q(`do $$ begin create role mig_reader login password 'made-up'; exception when duplicate_object then null; end $$; grant usage on schema supabase_migrations to mig_reader;
      grant select on supabase_migrations.schema_migrations to mig_reader; insert into supabase_migrations.schema_migrations (version) values ('${V(1)}');
      alter role mig_reader set default_transaction_isolation = 'repeatable read'`)
    assert.deepEqual(await state(V(1)), { applied: true, writing: false })
    await q('alter table supabase_migrations.schema_migrations enable row level security')
    await assert.rejects(state(V(1)), code('sql-error', { sqlstate: '42501' }))
  })
  it('the state of a version: applied, and whether a writer is there', async () => {
    await q("do $$ begin create role mig_reader login password 'made-up'; exception when duplicate_object then null; end $$; grant usage on schema supabase_migrations to mig_reader; grant select on supabase_migrations.schema_migrations to mig_reader")
    assert.deepEqual(await state(V(1)), { applied: false, writing: false })
    const going = run(1, 'none', 'select pg_sleep(2)')
    await new Promise(r => setTimeout(r, 1000))
    assert.deepEqual(await state(V(1)), { applied: false, writing: true })
    await going
    assert.deepEqual(await state(V(1)), { applied: true, writing: false })
    await assert.rejects(types['migration-state'].run({ def: {}, args: { version: V(1) }, key: url }), code('login-can-write'))
  })
})
