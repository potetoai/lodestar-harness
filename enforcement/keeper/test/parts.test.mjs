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
  assert.deepEqual(kinds('drop table if exists x cascade'), ['DROP TABLE x !'])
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
  assert.deepEqual(kinds('with d as (delete from t returning *) select * from d'), ['WITH !'])
  assert.deepEqual(kinds('explain analyze delete from t'), ['EXPLAIN !'])
  assert.deepEqual(kinds('create function f() returns void language sql as $$ delete from t $$'), ['CREATE FUNCTION f !'])
  assert.deepEqual(kinds('select drop_all()'), ['SELECT'])
  assert.deepEqual(kinds('frobnicate t'), ['FROBNICATE !'])
})

test('KK6 SQL: client commands and unclosed text are refused', () => {
  for (const bad of ['\\! calc', 'select 1;\n\\copy t to x', 'select 1 \\gexec', '\\getenv a B', "select 'x", 'select $$x', 'select "x', 'select /* x',
    'copy t from stdin', "copy t to program 'x'", "copy t from '/etc/x'", 'select 1\0', '', ' -- nothing']) {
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
  no('import x from "zod"')
  no('import x from "\\u006epm:zod"')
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
})

test('KK9 names from the agent are cleaned and shortened', () => {
  assert.equal(clean('a\nProject: other'), 'a Project: other')
  assert.ok(!/[\u202e\u200b\0]/.test(clean('a\u202eb\u200bc\0')))
  assert.ok(clean('x'.repeat(500)).length <= 80)
  assert.ok(!clean('see https://evil.example t.me/x @name').match(/https:\/\/|t\.me\/|@name/))
})
