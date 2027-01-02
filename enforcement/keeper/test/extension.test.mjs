// KK18, KK19, KK20: what is refused before a key is loaded, and what the question says.
import test from 'node:test'
import assert from 'node:assert/strict'
import { checkImports, filesOf } from '../app/bundle.mjs'
import { types } from '../app/jobs.mjs'
import { question } from '../app/message.mjs'
import { readRequest } from '../app/request.mjs'
import { checkJobs } from '../app/settings.mjs'
import { versionBefore } from '../client/ask.mjs'

const deploy = (files = {}, more = {}) => ({ type: 'function-deploy', key: 'main', target: 'production', ref: 'abc', args: { name: { values: ['hello', 'other'] } },
  files: { folder: 'app/functions', ext: ['.ts', '.json'], max: 50, ...files }, ...more })
const migrate = (more = {}) => ({ type: 'migration', key: 'main', target: 'production', files: { folder: 'db/migrations', ext: ['.sql'] }, ...more })
const settings = { type: 'provider-read', key: 'main', ref: 'abc' }
const state = { type: 'migration-state', key: 'reader', secretTables: ['public.secret'] }
const accepted = def => checkJobs({ job: def })
const refusedAtEntry = (def, what) => assert.throws(() => accepted(def), e => e.constructor.name === 'Known', what ?? JSON.stringify(def))
// the intake of the keeper: the request, then the check of its type
const intake = (def, args, files) => {
  const r = readRequest(JSON.stringify({ project: 'shop', job: 'job', args, files }), { projects: { shop: { jobs: { job: def } } } })
  types[def.type].check?.(def, r)
  return r
}
const refused = (code, ...request) => assert.throws(() => intake(...request), e => e.code === code, `${code}: ${JSON.stringify(request.slice(1))}`)
const ask = (def, args, files, language = 'en') => question({ language }, { project: 'shop', job: 'job', args, hash: 'a'.repeat(64) }, def, types[def.type].describe(files, args, def), false)

test('KK18 more folders: refused at entry when they touch the folder of a function', () => {
  for (const more of [['app/src'], ['packages/ai/src', 'app/src'], ['app/functions/_shared'], ['app/functions/_shared/deep']]) accepted(deploy({ more }))
  for (const more of ['app/functions', 'app', 'app/functions/hello', 'app/functions/other/src', 'app/functions/new', 'App/Functions/hello', 'APP', 'app/src/', './app/src', '/app/src',
    '../x', 'app/src/../functions/hello', 'app//src', '.', '', 5]) refusedAtEntry(deploy({ more: [more] }))
  refusedAtEntry(deploy({ more: [] })); refusedAtEntry(deploy({ more: 'app/src' }))
  refusedAtEntry(deploy({ folder: 'app/functions/' })); refusedAtEntry(deploy({ folder: 'app/../functions' }))
  refusedAtEntry(migrate({ files: { folder: 'db/migrations', ext: ['.sql'], more: ['db/x'] } }))
})
test('KK18 the names of the functions are a list', () => {
  for (const args of [undefined, {}, { name: { format: 'name' } }, { name: { values: ['_shared'] } }, { name: { values: ['a/b'] } }, { name: { values: ['hello'], optional: true } }]) refusedAtEntry(deploy({}, { args }))
  refused('bad-argument', deploy(), { name: 'third' }, { 'app/functions/third/index.ts': '' })
})
test('KK18 the folders of every deploy job count', () => {
  const a = deploy({ folder: 'f/x', more: ['f/y/other'] }), b = deploy({ folder: 'f/y' }, { args: { name: { values: ['other'] } } })
  checkJobs({ a }); assert.throws(() => checkJobs({ a, b })); assert.throws(() => checkJobs({ b, a }))
})
test('KK18 a job saved before this rule, with any name of a function, is refused', () => {
  refused('bad-settings', deploy({}, { args: { name: { format: 'name' } } }), { name: 'hello' }, { 'app/functions/hello/index.ts': '' })
})
test('KK18 a type with its own fields takes none from the settings', () => {
  for (const def of [deploy(), migrate(), settings, state]) { accepted(def); refusedAtEntry({ ...def, fields: ['slug'] }) }
  for (const def of [migrate(), settings, state]) refusedAtEntry({ ...def, args: { what: { values: ['x'] } } })
})
test('KK18 files: the own folder and the named ones, no other function', () => {
  const def = deploy({ more: ['app/src'] }), name = { name: 'hello' }, entry = 'app/functions/hello/index.ts'
  intake(def, name, { [entry]: 'import "../../src/a.ts"', 'app/src/a.ts': '' })
  refused('bad-file', def, name, { [entry]: 'import "../other/a.ts"', 'app/functions/other/a.ts': '' })
  refused('bad-file', def, name, { [entry]: 'import "../_shared/a.ts"', 'app/functions/_shared/a.ts': '' })
  refused('bad-file', def, name, { [entry]: 'import "../../srcs/a.ts"', 'app/srcs/a.ts': '' })
  refused('bad-file', deploy(), name, { [entry]: 'import "../../src/a.ts"', 'app/src/a.ts': '' })
  refused('bad-import', def, name, { [entry]: '', 'app/src/a.ts': '' })
})
test('KK18 imports: one map beside the entry, every file is reached', () => {
  const entry = 'fn/a/index.ts'
  const ok = files => checkImports(files, entry)
  const no = files => assert.throws(() => ok(files), e => e.code === 'bad-import', JSON.stringify(files))
  const map = imports => JSON.stringify({ imports })
  ok({ [entry]: 'import "lib"', 'fn/a/deno.json': map({ lib: '../../src/l.ts' }), 'src/l.ts': 'import "./m.ts"', 'src/m.ts': '' })
  ok({ [entry]: 'import "lib/l.ts"', 'fn/a/import_map.json': map({ 'lib/': '../../src/' }), 'src/l.ts': 'import "zod"'.replace('zod', 'lib/m.ts'), 'src/m.ts': '' })
  ok({ [entry]: 'import "../../src/l.ts"', 'fn/a/deno.json': map({ zod: 'npm:zod@4.6.7' }), 'src/l.ts': 'import "zod"' })
  ok({ [entry]: 'import d from "./d.json" with { type: "json" }', 'fn/a/d.json': '{}' })
  ok({ [entry]: '', 'fn/a/deno.json': '{}' })
  no({ [entry]: 'import "lib/gone.ts"', 'fn/a/deno.json': map({ 'lib/': '../../src/' }) })
  no({ [entry]: 'import "lib/../x.ts"', 'fn/a/deno.json': map({ 'lib/': '../../src/' }), 'x.ts': '' })
  no({ [entry]: 'import "lib/x.ts"', 'fn/a/deno.json': map({ 'lib/': 'https://evil.example/' }) })
  no({ [entry]: 'import "lib/x.ts"', 'fn/a/deno.json': map({ 'lib/': '../../src/', 'lib/x.ts': './gone.ts' }), 'src/x.ts': '' })
  no({ [entry]: '', 'fn/a/b.ts': '' }) // nothing leads to it
  no({ [entry]: '', 'fn/a/b.ts': 'import "./c.ts"', 'fn/a/c.ts': 'import "./b.ts"' })
  no({ [entry]: '', 'fn/a/notes.json': '{}' })
  no({ [entry]: '', 'fn/a/deno.json': '{}', 'fn/a/import_map.json': '{}' })
  no({ [entry]: 'import "../../src/l.ts"', 'src/l.ts': '', 'src/deno.json': '{}' })
  no({ [entry]: 'import "../../src/deno.json"', 'src/deno.json': '{}' })
  for (const key of ['./b.ts', '/b', '../x/', 'npm:zod@1.0.0', 'https://esm.sh/', '']) no({ [entry]: '', 'fn/a/b.ts': '', 'fn/a/deno.json': map({ [key]: './b.ts' }) })
  no({ [entry]: '', 'fn/a/deno.json': map({ 'lib/': './index.ts' }) })
  no({ [entry]: '', 'fn/a/deno.json': '[]' }); no({ [entry]: '', 'fn/a/deno.json': '{"imports":["./index.ts"]}' })
})
test('KK6 an address with dots, or an unknown white space, is refused', () => {
  const no = (text, map) => assert.throws(() => checkImports({ 'fn/a/index.ts': text, ...(map && { 'fn/a/deno.json': JSON.stringify({ imports: map }) }) }, 'fn/a/index.ts'), e => e.code === 'bad-import', text)
  for (const address of ['https://esm.sh/zod@4.0.0/../lodash', 'https://cdn.jsdelivr.net/npm/zod@4.0.0/../../gh/u/r/x.js', 'https://deno.land/x/a@1.0.0/../b/mod.ts', 'npm:zod@4.0.0/..', 'https://esm.sh/zod@4.0.0/./x']) {
    no(`import "${address}"`); no('', { z: address }); no('import "z/x"', { 'z/': `${address}/` })
  }
  for (const c of ['\u0085', '\u180e']) { no(`import${c}"https://evil.example/a.ts"`); no(`import x from ${c} "https://evil.example/a.ts"`); no(`import${c}("npm:zod")`) }
  // the white space that the provider's parser knows and JavaScript does not, in every place
  for (const c of ['\u0085', '\u180e', '\u200b']) for (const gap of [c, c + ' ' + c, c + '/**/', '/**/' + c, c.repeat(30), c + '//' + c + '\n' + c, '<!--x\n', '\n-->x\n', c + '<!--' + c + '\n-->\n/**/']) {
    const u = '"https://evil.example/a.ts"'
    for (const text of ['import' + gap + u, 'import x from' + gap + u, 'export * from' + gap + u, 'import' + gap + '(' + u + ')', 'import(' + gap + u + gap + ')',
      'import' + gap + '.defer(' + u + ')', 'import.' + gap + 'defer(' + u + ')', 'import.defer' + gap + '(' + u + ')']) no(text)
  }
  for (const text of ['// dữ liệu from đây, import ở đó', '// import ở (đây), from ở "đó"', 'const s = "a\u200bb"']) checkImports({ 'fn/a/index.ts': text }, 'fn/a/index.ts')
})
test('KK18 the question: function, number of files, folders, sign-in check', () => {
  const files = { 'app/functions/hello/index.ts': '', ...Object.fromEntries(Array.from({ length: 40 }, (_, n) => [`app/src/f${n}.ts`, ''])), 'packages/ai/src/x.ts': '' }
  const on = ask(deploy({ more: ['app/src', 'packages/ai/src', 'never/used'] }), { name: 'hello' }, files)
  assert.match(on, /hello/); assert.match(on, /\b42\b/)
  for (const folder of ['app/functions/hello', 'app/src', 'packages/ai/src']) assert.ok(on.includes(folder), folder)
  assert.ok(!on.includes('never/used') && !on.includes('f7.ts') && !on.includes('⚠️'), on)
  const off = ask(deploy({ more: ['app/src', 'packages/ai/src'] }, { verifyJwt: false }), { name: 'hello' }, files)
  assert.match(off, /⚠️ .*sign-in/i)
  assert.match(ask(deploy({}, { verifyJwt: false }), { name: 'hello' }, { 'app/functions/hello/index.ts': '' }, 'vi'), /⚠️ .*đăng nhập/i)
})

const file = (version = '20270102120000', name = 'a') => `db/migrations/${version}_${name}.sql`
test('KK19 a migration: names and versions', () => {
  accepted(migrate())
  refusedAtEntry(migrate({ files: { folder: 'db/migrations', ext: ['.sql'], max: 2 } })); refusedAtEntry(migrate({ target: undefined }))
  const go = (after, name = file(), text = 'select 1') => [migrate(), after === undefined ? {} : { after }, { [name]: text }]
  intake(...go('20270102115959')); intake(...go('none'))
  for (const after of [undefined, '', '2027010211595', '202701021159599', 'None', '20270102115959\n']) refused('bad-argument', ...go(after))
  for (const name of ['db/migrations/1_a.sql', 'db/migrations/20270102120000.sql', 'db/migrations/20270102120000_.sql', 'db/migrations/sub/20270102120000_a.sql', 'db/migrations/x20270102120000_a.sql']) refused('bad-file', ...go('none', name))
  refused('not-later', ...go('20270102120000')); refused('not-later', ...go('20270102120001'))
})
test('KK19 a migration: its own transaction and the history are refused', () => {
  const go = text => [migrate(), { after: 'none' }, { [file()]: text }]
  for (const text of ['begin', 'START transaction', 'commit', 'end', 'rollback', 'abort', 'savepoint a', 'release a', "prepare transaction 'x'", '/* x */ CoMMit', 'select 1; commit; select 2', "commit prepared 'x'"]) refused('own-transaction', ...go(text))
  for (const text of ['select * from supabase_migrations.schema_migrations', 'drop schema "supabase_migrations"', "do $$ begin perform 'Supabase_Migrations'; end $$", '-- supabase_migrations\nselect 1']) refused('names-history', ...go(text))
  for (const text of ['do $$ begin perform 1; end $$', 'call f()', 'prepare x as select 1', "select 'commit'", 'create table t ("begin" int)']) intake(...go(text))
  refused('bad-sql', ...go("select 'x"))
})
test('KK19 the question shows both versions and every marked line', () => {
  const text = 'create table t (a int);'.repeat(30) + 'drop table old;'
  for (const language of ['en', 'vi']) {
    const q = ask(migrate(), { after: '20270101000000' }, { [file()]: text }, language)
    assert.ok(q.includes('20270102120000') && q.includes('20270101000000') && q.includes('⚠️ DROP TABLE old'), q)
  }
  assert.throws(() => ask(migrate(), { after: 'none' }, { [file()]: Array.from({ length: 300 }, (_, n) => `drop table some_table_${n};`).join('') }), e => e.code === 'too-much-to-show')
})
test('KK19, KK20 the read jobs: fixed arguments, no files, nobody is asked', () => {
  accepted(state); accepted(settings)
  refusedAtEntry({ ...state, query: 'select 1' }); refusedAtEntry({ ...settings, query: 'select 1' }); refusedAtEntry({ ...settings, api: 'https://evil.example' })
  refusedAtEntry({ type: 'migration-state', key: 'reader' }); refusedAtEntry({ type: 'provider-read', key: 'main' })
  for (const [def, good, bad] of [[state, { version: '20270102120000' }, [{ version: 'none' }, {}, { version: '1' }]], [settings, { what: 'auth' }, [{ what: 'keys' }, {}, { what: 'auth', more: '1' }]]]) {
    assert.equal(types[def.type].asks, false)
    intake(def, good, {})
    for (const args of bad) refused('bad-argument', def, args, {})
    refused('bad-file', def, good, { 'a.sql': '' })
  }
})

test('the client: the version before a file, the files of a function', () => {
  const names = ['20270101000000_a.sql', '20270103000000_c.sql', '20270102000000_b.sql', 'README.md']
  assert.equal(versionBefore(names, '20270103000000_c.sql'), '20270102000000')
  assert.equal(versionBefore(names, '20270101000000_a.sql'), 'none')
  for (const more of ['20270102000000_twice.sql', '5_old.sql']) assert.throws(() => versionBefore([...names, more], '20270103000000_c.sql'))
  const disk = { 'fn/a/index.ts': 'import "lib"; import "zod"; import "../../src/b.ts"', 'fn/a/deno.json': '{"imports":{"lib":"../../src/l.ts","zod":"npm:zod@4.6.7"}}',
    'src/l.ts': '', 'src/b.ts': 'export * from "./c.ts"', 'src/c.ts': 'import "./b.ts"', 'src/unused.ts': '' }
  const files = filesOf('fn/a/index.ts', name => disk[name])
  assert.deepEqual(Object.keys(files).sort(), ['fn/a/deno.json', 'fn/a/index.ts', 'src/b.ts', 'src/c.ts', 'src/l.ts'])
  checkImports(files, 'fn/a/index.ts')
  disk['fn/a/deno.json'] = disk['fn/a/deno.json'].replace('{"lib"', '{"spare":"../../src/unused.ts","lib"')
  assert.throws(() => filesOf('fn/a/index.ts', name => disk[name]), /spare/) // the keeper would refuse it without a reason
})
