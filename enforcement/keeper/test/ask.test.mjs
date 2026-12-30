// KK2 (c), KK8: what the check of the session makes of the saved logins and of Telegram.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { savedLogins, telegram } from '../client/ask.mjs'

const entry = (target, user, words = ['Target', 'Type', 'User']) => `\r\n    ${words[0]}: ${target}\r\n    ${words[1]}: Generic \r\n    ${words[2]}: ${user}\r\n    Local machine persistence\r\n`
const list = (...entries) => `\r\nCurrently stored credentials:\r\n${entries.join('')}`
const accounts = ['lodestar-keeper', 'Anna Admin', 'admin']

test('KK2 a saved login is found by its whole name', () => {
  assert.match(savedLogins(list(entry('Domain:target=server', 'PC\\Anna Admin')), accounts).join(), /Anna Admin/)
  assert.match(savedLogins(list(entry('LegacyGeneric:target=x', 'LODESTAR-KEEPER', ['Ziel', 'Typ', 'Benutzer'])), accounts).join(), /lodestar-keeper/)
  assert.match(savedLogins(list(entry('Domain:interactive=PC\\bob', 'PC\\bob')), accounts).join(), /savecred/)
  assert.deepEqual(savedLogins(list(entry('LegacyGeneric:target=git:https://github.com', 'admin-of-something'), entry('LegacyGeneric:target=mail', 'me@example.com')), accounts), [])
})
test('KK2 a Microsoft account cannot be matched: not checked', () => {
  for (const user of ['MicrosoftAccount\\me@example.com', 'me@example.com']) assert.match(savedLogins(list(entry('Domain:target=server', user)), accounts).join(), /not checked/)
})
test('KK8 Telegram for the desktop is seen', t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'ask-'))
  t.after(() => fs.rmSync(home, { recursive: true, force: true }))
  assert.deepEqual(telegram(home), [])
  fs.mkdirSync(path.join(home, 'AppData', 'Local', 'Packages', 'TelegramMessengerLLP.TelegramDesktop_x'), { recursive: true })
  assert.equal(telegram(home).length, 1)
  fs.rmSync(path.join(home, 'AppData', 'Local'), { recursive: true })
  fs.mkdirSync(path.join(home, 'AppData', 'Roaming', 'Telegram Desktop', 'tdata'), { recursive: true })
  assert.equal(telegram(home).length, 1)
})
