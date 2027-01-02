// KK20: the provider's settings. Every field that is not listed holds its own made-up secret; none may come out.
import test from 'node:test'
import assert from 'node:assert/strict'
import http from 'node:http'
import { keeper } from './harness.mjs'

let n = 0
const secret = () => `made-up-secret-${++n}-x`
const auth = (more = {}) => ({
  site_url: 'https://shop.example', uri_allow_list: 'shop://back', external_google_client_id: '1-a.apps', external_google_additional_client_ids: null, external_google_secret: secret(),
  external_google_enabled: true, external_google_skip_nonce_check: false, external_google_email_optional: false, external_email_enabled: false, mailer_autoconfirm: false, disable_signup: false,
  saml_enabled: false, oauth_server_enabled: false, refresh_token_rotation_enabled: true, security_refresh_token_reuse_interval: 10, external_apple_enabled: false, hook_send_sms_enabled: false,
  external_apple_secret: secret(), hook_send_sms_secrets: secret(), smtp_pass: secret(), jwt_secret: secret(), nested: { external_x_enabled: secret(), deep: [secret()] }, brand_new: secret(), ...more })
const good = {
  '/functions': [{ slug: 'hello', version: 4, status: 'ACTIVE', verify_jwt: true, id: secret(), name: secret(), entrypoint_path: secret(), nested: { slug: secret() } }],
  '/config/auth': auth(),
  '/config/auth/third-party-auth': [{ id: 'tp-1', type: secret(), oidc_issuer_url: secret(), resolved_jwks: { keys: [secret()] } }],
  '/postgrest': { max_rows: 1000, db_schema: 'public', jwt_secret: secret(), db_pool: null, db_extra_search_path: secret() },
}
const setup = async t => {
  const answers = { ...good }, seen = []
  const server = http.createServer((req, res) => {
    seen.push(`${req.method} ${req.url} ${req.headers.authorization}`)
    const a = answers[req.url.replace('/v1/projects/abc', '')]
    if (typeof a === 'function') return a(res)
    res.writeHead(a ? 200 : 404).end(JSON.stringify(a ?? { message: secret() }))
  })
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  t.after(() => { server.closeAllConnections(); server.close() })
  const k = await keeper(t, { shop: { settings: { type: 'provider-read', key: 'main', ref: 'abc', api: `http://127.0.0.1:${server.address().port}` } } })
  const read = async what => { const id = k.ask('settings', { what }); k.start(); return k.reach(id, 'done', 'failed', 'unknown', 'refused') }
  return { k, answers, seen, read }
}
const opts = { timeout: 50000 }

test('KK20 the listed fields come back, nothing else', opts, async t => {
  const { k, seen } = await setup(t)
  const ids = ['functions', 'auth', 'third-party-auth', 'api'].map(what => k.ask('settings', { what }))
  k.start() // one keeper for all, as on a machine
  const all = await Promise.all(ids.map(id => k.reach(id, 'done', 'failed', 'unknown', 'refused')))
  for (const s of all) assert.equal(s.state, 'done', JSON.stringify(s))
  const [functions, settings, third, api] = all.map(s => s.result.answer)
  assert.deepEqual(functions, [{ slug: 'hello', version: 4, status: 'ACTIVE', verify_jwt: true }])
  assert.deepEqual(third, [{ id: 'tp-1' }])
  assert.deepEqual(api, { max_rows: 1000, db_schema: 'public' })
  const { external_apple_secret, hook_send_sms_secrets, smtp_pass, jwt_secret, nested, brand_new, ...listed } = good['/config/auth']
  assert.deepEqual(settings, { ...listed, external_google_secret: 'set' })
  assert.deepEqual(seen.sort(), ['/config/auth', '/config/auth/third-party-auth', '/functions', '/postgrest'].map(p => `GET /v1/projects/abc${p} Bearer ${k.KEY}`))
  assert.ok(!k.written().includes('made-up-secret'))
  assert.equal(k.tg.sent().length, 0)
})
test('KK20 a secret is set, not set or missing', opts, async t => {
  const { k, answers, read } = await setup(t)
  for (const [value, word] of [['', 'not set'], [null, 'not set'], [undefined, 'missing']]) {
    answers['/config/auth'] = auth({ external_google_secret: value })
    assert.equal((await read('auth')).result.answer.external_google_secret, word)
  }
  assert.ok(!k.written().includes('made-up-secret'))
})
test('KK20 an answer of another form is a failed job', opts, async t => {
  const { k, answers, read } = await setup(t)
  const raw = (status, text, headers = {}) => res => res.writeHead(status, headers).end(text)
  const cases = [
    ['auth', '/config/auth', auth({ external_new_enabled: secret() })], ['auth', '/config/auth', auth({ external_google_secret: { a: secret() } })],
    ['auth', '/config/auth', auth({ site_url: undefined })], ['auth', '/config/auth', auth({ site_url: [secret()] })], ['auth', '/config/auth', auth({ disable_signup: null })],
    ['auth', '/config/auth', [auth()]], ['functions', '/functions', { slug: secret() }], ['functions', '/functions', [{ slug: 'a', version: 1, status: 'ACTIVE' }]], ['functions', '/functions', [null]],
    ['third-party-auth', '/config/auth/third-party-auth', [{ id: { x: secret() } }]], ['api', '/postgrest', { max_rows: secret(), db_schema: 'public' }],
    ['api', '/postgrest', raw(200, `{"max_rows":1000,"db_schema":"public","jwt_secret":"${secret()}`)], ['api', '/postgrest', raw(200, '')], ['api', '/postgrest', raw(200, 'null')],
    ['api', '/postgrest', raw(200, '{"max_rows":1', { 'content-length': '500' })], ['api', '/postgrest', raw(403, JSON.stringify({ message: secret() })), 'provider-refused'],
    ['api', '/postgrest', raw(500, secret()), 'provider-error'], ['api', '/postgrest', raw(302, secret(), { location: 'http://127.0.0.1:1/' })],
  ]
  for (const [what, url, answer, code] of cases) {
    answers[url] = answer
    const s = await read(what), about = `${url} ${n}: ${JSON.stringify(s)}`
    assert.equal(s.state, 'failed', about)
    assert.equal(s.result, undefined, about)
    if (code) assert.equal(s.code, code, about)
    answers[url] = good[url]
  }
  assert.ok(!k.written().includes('made-up-secret'))
})
