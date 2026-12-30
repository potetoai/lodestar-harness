// KK3, KK6, KK9, KK12: the parts that need no running keeper.
import test from 'node:test'
import assert from 'node:assert/strict'
import { readRequest } from '../app/request.mjs'
import { readSql } from '../app/sql.mjs'
import { checkImports } from '../app/bundle.mjs'
import { hider } from '../app/hide.mjs'
import { clean } from '../app/message.mjs'

const config = { projects: { shop: { jobs: {
  orders: { type: 'sql-read', key: 'reader', query: 'select 1', fields: ['n'], rows: 5, args: { day: { format: 'date' }, shop: { values: ['north', 'south'] } } },
  migrate: { type: 'sql-write', key: 'database', target: 'production', files: { folder: 'db/migrations', ext: ['.sql'], max: 1 } },
} } } }
const read = o => readRequest(typeof o === 'string' ? o : JSON.stringify(o), config)
const refused = (o, code) => assert.throws(() => read(o), e => e.code === code, `${JSON.stringify(o)} -> ${code}`)

test('KK3 a good request passes', () => {
  const r = read({ project: 'shop', job: 'orders', args: { day: '2026-12-29', shop: 'north' } })
  assert.equal(r.def.key, 'reader')
  read({ project: 'shop', job: 'migrate', files: { 'db/migrations/1_a.sql': 'select 1' } })
})

test('KK3 unknown names, also those every object has', () => {
  for (const project of ['x', 'toString', '__proto__', 'constructor']) refused({ project, job: 'orders' }, 'unknown-job')
  for (const job of ['x', 'toString', '__proto__', 5, null, ['orders']]) refused({ project: 'shop', job }, 'unknown-job')
})

test('KK3 arguments: list, format, none missing, none extra, no leading dash', () => {
  const ask = args => ({ project: 'shop', job: 'orders', args })
  refused(ask({ day: '2026-12-29', shop: 'west' }), 'bad-argument')
  refused(ask({ day: '2026-13-01', shop: 'north' }), 'bad-argument')
  refused(ask({ day: '2026-12-29\n', shop: 'north' }), 'bad-argument')
  refused(ask({ day: '--help', shop: 'north' }), 'bad-argument')
  refused(ask({ shop: 'north' }), 'bad-argument')
  refused(ask({ day: '2026-12-29', shop: 'north', more: '1' }), 'bad-argument')
  refused(ask({ day: ['2026-12-29'], shop: 'north' }), 'bad-argument')
  refused(ask('x'), 'bad-argument')
})

test('KK3 malformed and unexpected', () => {
  for (const bad of ['', '{', '[]', 'null', '5', '"x"']) refused(bad, 'malformed')
  refused({ project: 'shop', job: 'orders', query: 'drop table x' }, 'malformed')
})

test('KK4 file names stay in the folder of the job', () => {
  const ask = (...names) => ({ project: 'shop', job: 'migrate', files: Object.fromEntries(names.map(n => [n, 'select 1'])) })
  for (const n of ['../x.sql', 'db/migrations/../../x.sql', '/db/migrations/a.sql', 'C:/db/migrations/a.sql', 'db/migrations\\a.sql',
    'db/migrations/a.sql:x.sql', 'db/migrationsx/a.sql', 'db/migrations/-a.sql', 'db/migrations/.a.sql', 'db/migrations/a.txt', 'db/migrations//a.sql',
    'db/migrations/con.sql', 'db/migrations/a .sql/b.sql', 'db/migrations/a./b.sql']) refused(ask(n), 'bad-file')
  refused(ask('db/migrations/a.sql', 'db/migrations/b.sql'), 'bad-file')
  refused(ask(), 'bad-file')
  refused({ project: 'shop', job: 'migrate', files: { 'db/migrations/a.sql': 5 } }, 'bad-file')
  refused({ project: 'shop', job: 'orders', args: { day: '2026-12-29', shop: 'north' }, files: { 'a.sql': 'x' } }, 'bad-file')
})

const kinds = text => readSql(text).map(s => `${s.kind}${s.table ? ` ${s.table}` : ''}${s.danger ? ' !' : ''}`)

test('KK9 SQL: kinds, tables, marks', () => {
  assert.deepEqual(kinds('create table a.b (id int); insert into "Or;ders" values (1);'), ['CREATE TABLE a.b', 'INSERT "Or;ders"'])
  assert.deepEqual(kinds('drop table if exists x cascade'), ['DROP TABLE x CASCADE !'])
  assert.deepEqual(kinds('delete from only t where a = $1'), ['DELETE t !'])
  assert.deepEqual(kinds('truncate table t; grant all on table t to anon; revoke select on t from x'), ['TRUNCATE t !', 'GRANT t !', 'REVOKE t !'])
  assert.deepEqual(kinds('alter table t drop column c; alter table t add column drop_it int'), ['ALTER TABLE t !', 'ALTER TABLE t'])
  assert.deepEqual(kinds('alter table t disable row level security; create policy p on t using (true)'), ['ALTER TABLE t !', 'CREATE POLICY t !'])
  assert.deepEqual(kinds('update t set a = 1'), ['UPDATE t !'])
})

test('KK9 SQL: nothing hides behind quotes and comments', () => {
  assert.deepEqual(kinds("select ';drop table a' -- ; drop table b\n; /* ; /* x */ drop table c; */ drop table d"), ['SELECT', 'DROP TABLE d !'])
  assert.deepEqual(kinds("select E'\\'; drop table a; --'; drop table b"), ['SELECT', 'DROP TABLE b !'])
  assert.deepEqual(kinds("select '\\'; drop table a; --'"), ['SELECT', 'DROP TABLE a !'])
  assert.deepEqual(kinds('do $x$ begin drop table a; end $x$; select $$;$$'), ['DO !', 'SELECT'])
  assert.deepEqual(kinds('with d as (delete from t returning *) select * from d'), ['WITH t reads d !'])
  assert.deepEqual(kinds('explain analyze delete from t'), ['EXPLAIN t !'])
  assert.deepEqual(kinds('create function f() returns void language sql as $$ delete from t $$'), ['CREATE FUNCTION f !'])
  assert.deepEqual(kinds('frobnicate t'), ['FROBNICATE t !'])
})

test('KK9 SQL: white space and capitals are those of PostgreSQL', () => {
  for (const c of ['\u00a0', '\ufeff', '\u2028', '\u3000']) {
    assert.deepEqual(kinds(`select 1 as ${c}$$; drop table customers; select 1 as ${c}$$;`), ['SELECT', 'DROP TABLE customers !', 'SELECT'], c.charCodeAt(0).toString(16))
  }
  assert.deepEqual(kinds('select chec\u212a(1)'), ['SELECT chec\u212a() !'])
  assert.deepEqual(kinds('select\t1\r\n;\fselect\v2'), ['SELECT', 'SELECT'])
})

test('KK9 SQL: a call of an unknown function is marked and named', () => {
  assert.deepEqual(kinds("select cron.schedule('x', '* * * * *', 'delete from t')"), ['SELECT cron.schedule() !'])
  assert.deepEqual(kinds('select delete_all()'), ['SELECT delete_all() !'])
  assert.deepEqual(kinds('select "count"(1), public.now(), pg_catalog.now(), key()'), ['SELECT "count"(), public.now(), key() !'])
  assert.deepEqual(kinds('select * from a join b on wipe(1)'), ['SELECT wipe() reads a, b !'])
  assert.deepEqual(kinds('insert into t (a, b) values (now(), wipe())'), ['INSERT t wipe() !'])
  assert.deepEqual(kinds('create table t (a int default wipe())'), ['CREATE TABLE t wipe() !'])
  assert.deepEqual(kinds('create index i on t (wipe(a))'), ['CREATE INDEX t wipe() !'])
  for (const text of ['insert into t (a, b) values (coalesce(1, 0), 2)', 'select count(*), coalesce(max(b), 0) from x where a in (1, 2) group by (c)',
    'create table q partition of p for values from (1) to (2)', 'create table t (a text, check (trim(both from a) is distinct from b))',
    'create table if not exists a.t (id uuid primary key default gen_random_uuid(), n numeric(10, 2) not null check (n > 0), at timestamptz default now(), o int references b (id) on delete cascade, unique (n), foreign key (o) references c.b (id))',
    'create unique index concurrently if not exists i on only a.t using btree (lower(n)) where (n > 1)', "create type e as enum ('a')", 'create table p (a int) partition by range (a)',
    'select row_number() over (partition by a), sum(a) filter (where a > 1) from t', 'set local lock_timeout = 5']) {
    assert.ok(readSql(text).every(s => !s.danger), `${text}: ${kinds(text)}`)
  }
})

test('KK9 SQL: every table is named, CASCADE is shown', () => {
  assert.deepEqual(kinds('drop table a, b.c, "d" cascade'), ['DROP TABLE a, b.c, "d" CASCADE !'])
  assert.deepEqual(kinds('drop function f(int, text), g()'), ['DROP FUNCTION f, g !'])
  assert.deepEqual(kinds('truncate a, only b, c'), ['TRUNCATE a, b, c !'])
  assert.deepEqual(kinds('grant select on a, b.c to anon; grant all on all tables in schema public to anon; grant admin, boss to x'),
    ['GRANT a, b.c !', 'GRANT all tables in schema public !', 'GRANT admin, boss !'])
  assert.deepEqual(kinds('with a as (delete from x), b as (update y set z = 1), c as (insert into w values (1)) select 1'), ['WITH x, y, w !'])
  assert.deepEqual(kinds('merge into t using s on t.a = s.a when matched then delete'), ['MERGE t reads s !'])
  assert.deepEqual(kinds('create table x as with d as (delete from customers returning *) select 1'), ['CREATE TABLE x, customers !'])
  assert.deepEqual(kinds('drop table if exists customers, update cascade'), ['DROP TABLE customers, update CASCADE !'])
  assert.deepEqual(kinds('drop owned by app, b; refresh materialized view concurrently mv; reassign owned by a to b'), ['DROP OWNED app, b !', 'REFRESH mv !', 'REASSIGN a !'])
  assert.deepEqual(kinds('alter table t set unlogged'), ['ALTER TABLE t !'])
})

test('KK9 SQL: what is read is named, a copy of it is marked', () => {
  assert.deepEqual(kinds('insert into notes select s from vault.secrets'), ['INSERT notes reads vault.secrets !'])
  assert.deepEqual(kinds('insert into notes values ((select s from vault.secrets))'), ['INSERT notes reads vault.secrets !'])
  assert.deepEqual(kinds('insert into notes table vault.secrets'), ['INSERT notes reads vault.secrets !'])
  assert.deepEqual(kinds('insert into trim (select s from vault.secrets)'), ['INSERT trim reads vault.secrets !'])
  assert.deepEqual(kinds('create table pub as select * from vault.secrets'), ['CREATE TABLE pub reads vault.secrets !'])
  assert.deepEqual(kinds('create table pub as table vault.secrets'), ['CREATE TABLE pub reads vault.secrets !'])
  assert.deepEqual(kinds('select * into pub from vault.secrets'), ['SELECT pub reads vault.secrets !'])
  assert.deepEqual(kinds('create schema s create view v as select * from vault.secrets'), ['CREATE SCHEMA s reads vault.secrets !'])
  assert.deepEqual(kinds('create schema s create table t (a int)'), ['CREATE SCHEMA s !'])
  assert.deepEqual(kinds('select * from a x, only (b), lateral (select 1 from c) y, (d cross join "E") join f using (id), g where h in (1, 2)'), ['SELECT reads a, b, c, d, "E", f, g'])
  assert.deepEqual(kinds('select extract(day from at), substring(n from 2), a is not distinct from b from t'), ['SELECT reads t'])
  assert.deepEqual(kinds('select extract(day from (select at from vault.secrets))'), ['SELECT reads vault.secrets'])
  assert.deepEqual(kinds('select 1 as values from vault.secrets'), ['SELECT reads vault.secrets'])
  assert.deepEqual(kinds('alter table pub attach partition vault.secrets default'), ['ALTER TABLE pub reads vault.secrets !'])
  assert.deepEqual(kinds('create table pub as select c.s from o a join lateral (select 1) v on case when true then true end, vault.secrets c'), ['CREATE TABLE pub reads o, vault.secrets !'])
  assert.deepEqual(kinds('insert into notes select c.s from o a join p b on a.order = b.order, vault.secrets c'), ['INSERT notes reads o, p, vault.secrets !'])
  assert.deepEqual(kinds('create table pub as select 1; insert into t select 1'), ['CREATE TABLE pub !', 'INSERT t !'])
  assert.deepEqual(kinds('explain analyze create table pub as select s from vault.secrets'), ['EXPLAIN reads pub, vault.secrets !'])
  assert.deepEqual(kinds('create function f() returns table (a int) language sql as $$ select 1 $$'), ['CREATE FUNCTION f !'])
  assert.deepEqual(kinds('insert into notes select s, 1. from vault.secrets'), ['INSERT notes reads vault.secrets !'])
  assert.deepEqual(kinds('create table pub as select s, 1_0. from vault.secrets'), ['CREATE TABLE pub reads vault.secrets !'])
  assert.deepEqual(kinds('create table pub as select c.s from a join b on 1 = 1. join vault.secrets c on true'), ['CREATE TABLE pub reads a, b, vault.secrets !'])
  assert.deepEqual(kinds('update notes set n = 1. from vault.secrets x'), ['UPDATE notes reads vault.secrets !'])
  assert.deepEqual(kinds('explain table vault.secrets'), ['EXPLAIN reads vault.secrets'])
  assert.deepEqual(kinds('select a, b from x where c = 1 order by d, e union select f, g from y group by h, i'), ['SELECT reads x, y'])
  assert.deepEqual(kinds('delete from t using a, b where t.x = a.x'), ['DELETE t reads a, b !'])
  assert.deepEqual(kinds('update t set a = s.a from vault.secrets s'), ['UPDATE t reads vault.secrets !'])
})

test('KK9 SQL: a changed column type and settings are marked', () => {
  assert.deepEqual(kinds('alter table t alter column c type int using 0'), ['ALTER TABLE t !'])
  assert.deepEqual(kinds('alter table t alter c set data type int'), ['ALTER TABLE t !'])
  assert.deepEqual(kinds("alter type e add value 'x'; alter table t add column type text"), ['ALTER TYPE e', 'ALTER TABLE t'])
  assert.ok(readSql('set search_path = x; set "search_path" = x; set session_replication_role = replica').every(s => s.danger))
})

test('KK11 a long text does not hold up the keeper', () => {
  const quick = (name, f) => { const start = Date.now(); try { f() } catch (e) { if (!e.code) throw e } assert.ok(Date.now() - start < 3000, `${name}: ${Date.now() - start} ms`) }
  quick('from', () => readSql(`select 1 from ${'a, '.repeat(200000)} b`))
  quick('from from', () => readSql('select 1 ' + 'from a, '.repeat(100000)))
  quick('names', () => readSql('select 1 from ' + Array.from({ length: 100000 }, (_, i) => `a${i}`).join(', ')))
  quick('union', () => readSql('insert into t ' + 'select a from b union all '.repeat(60000) + 'select 1'))
  for (const w of ['from ', 'into ', 'table ', 'only ', 'join ', 'if exists ']) quick(w, () => readSql('select ' + w.repeat(200000)))
  quick('brackets', () => readSql('select 1 from ' + '('.repeat(500000)))
  for (const part of ['import//', 'import/*', 'import/**/', 'import//\n', 'from ', 'import"', "import('", 'import.', '/**/', '///  ']) {
    quick(part, () => checkImports({ 'a.ts': part.repeat(200000) }, 'a.ts'))
  }
})

test('KK6 SQL: client commands and unclosed text are refused', () => {
  for (const bad of ['drop table U&"customers" cascade', `select u&"delete!005fall" uescape '!' ()`, "select U&'a'", '\\! calc', 'select 1;\n\\copy t to x', 'select 1 \\gexec', '\\getenv a B', "select 'x", 'select $$x', 'select "x', 'select /* x',
    'set "standard_conforming_strings" = off', 'copy t from stdin', "copy t to program 'x'", "copy t from '/etc/x'", 'select 1\0', '', ' -- nothing']) {
    assert.throws(() => readSql(bad), e => e.code === 'bad-sql', JSON.stringify(bad))
  }
})

test('KK6 imports: pinned or in the bundle', () => {
  const ok = (text, more = {}) => checkImports({ 'fn/a/index.ts': text, ...more }, 'fn/a/index.ts')
  const no = (text, more) => assert.throws(() => ok(text, more), e => e.code === 'bad-import', text)
  ok('import x from "npm:zod@3.22.4"; import y from "jsr:@std/assert@1.0.0/equals"; import "https://deno.land/std@0.224.0/a.ts"; import "node:fs"')
  ok('import x from "../_shared/b.ts"', { 'fn/_shared/b.ts': 'export {}' })
  ok('import x from "https://esm.sh/@a/b@2.0.1?target=deno"')
  no('import x from "npm:zod"')
  no('import x from "npm:zod@3"')
  no('import x from "npm:zod@^3.22.4"')
  no('import x from "jsr:@std/assert"')
  no('import x from "https://deno.land/std/a.ts"')
  no('import x from "https://evil.example/a.ts"')
  no('import x from "http://deno.land/std@0.224.0/a.ts"')
  no('import x from "../_shared/b.ts"')
  no('export * from "npm:zod"')
  no('import\n"npm:zod"')
  no('const x = await import("npm:zod")')
  no('const x = await import(name)')
  no('const x = await import(/* a */ `npm:${n}`)')
  for (const end of ['\r', '\u2028', '\u2029']) {
    no(`import x from//c${end}"https://evil.example/a.ts"`); no(`import//c${end}"npm:zod"`); no(`import//c${end}("npm:zod")`)
  }
  no('/*from"*/import"https://evil.example/a.ts"', { 'fn/a/deno.json': '{"imports":{"*/import":"./index.ts"}}' })
  no('import.defer("https://evil.example/a.ts")'); no('import /* a */ . source("https://evil.example/a.ts")')
  ok('const u = import.meta.url, v = import. /**/ meta')
  ok('/** Nothing else changes the import. */ const a = 1 // an import. Then more (text)')
  const start = Date.now()
  ok(`import ${'/**/'.repeat(5000)} x`)
  assert.ok(Date.now() - start < 5000, 'comments do not stop the keeper')
  no('import x from "zod"')
  no('import x from "\\u006epm:zod"')
  no('import x from "npm:\\\nzod"')
  no('import x from "https://evil.example\\\n/a.ts"')
  no('/** @jsxImportSource npm:preact */')
  no('// @deno-types="npm:@types/x"\nimport x from "npm:x@1.0.0"')
  no('/// <reference types="https://evil.example/a.d.ts" />')
  no('', { 'fn/a/deno.json': '{"compilerOptions":{"jsxImportSource":"npm:preact"}}' })
  ok('import x from "zod"', { 'fn/a/deno.json': '{"imports":{"zod":"npm:zod@3.22.4"}}' })
  no('import x from "zod"', { 'fn/a/deno.json': '{"imports":{"zod":"npm:zod@latest"}}' })
  no('import "./b.ts"', { 'fn/a/b.ts': 'import "npm:zod"' })
})

test('KK12 a secret is hidden in each form', () => {
  const key = 'pa"ss/w\\ö rd+123'
  const url = `postgres://u:${encodeURIComponent(key)}@db.example:5432/x`
  const hide = hider([url])
  const b64 = s => Buffer.from(s).toString('base64')
  for (const text of [key, url, encodeURIComponent(key), JSON.stringify(key).slice(1, -1), b64(key), b64(`a${key}`), b64(`ab${key}z`),
    b64(key).replaceAll('+', '-').replaceAll('/', '_'), Buffer.from(key).toString('hex'), encodeURIComponent(key).toLowerCase(), JSON.stringify(JSON.stringify(key))]) {
    const out = hide({ a: [`<${text}>`], [text]: 1 })
    const s = JSON.stringify(out)
    assert.ok(s.includes('[hidden]'), text)
    assert.ok(!s.includes(text) && !s.includes(JSON.stringify(text).slice(1, -1)), text)
  }
  assert.deepEqual(hide({ a: 'fine', n: 5, x: null, t: true }), { a: 'fine', n: 5, x: null, t: true })
  assert.deepEqual(hide({ at: new Date(0) }), { at: '1970-01-01T00:00:00.000Z' })
  for (const bytes of [Buffer.from(`x ${url}`), new Uint8Array(Buffer.from(`x ${url}`))]) assert.deepEqual(hide([bytes]), ['x [hidden]'])
})

test('KK9 names from the agent are cleaned and shortened', () => {
  assert.equal(clean('a\nProject: other'), 'a Project: other')
  assert.ok(!/[\u202e\u200b\0]/.test(clean('a\u202eb\u200bc\0')))
  assert.ok(clean('x'.repeat(500)).length <= 80)
  assert.ok(!clean('see https://evil.example t.me/x @name').match(/https:\/\/|t\.me\/|@name/))
})
