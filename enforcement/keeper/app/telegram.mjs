// The owner's bot. The token stays in this file: errors carry the method and a number only.
import { at, config, limits, load } from './store.mjs'

const api = async (method, body, signal, ms = 10e3) => {
  const { token } = load(at('keys', 'bot.json'), {})
  let answer
  try {
    const res = await fetch(`${config.telegram ?? 'https://api.telegram.org'}/bot${token}/${method}`, {
      method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body), redirect: 'error',
      signal: AbortSignal.any([AbortSignal.timeout(ms), ...(signal ? [signal] : [])]) })
    answer = await res.json()
  } catch { throw Object.assign(new Error(`telegram ${method}: no answer`), { code: 'no-network' }) }
  if (!answer.ok) throw Object.assign(new Error(`telegram ${method}: ${Number(answer.error_code)}`), { code: 'telegram' })
  return answer.result
}
const noPreview = { link_preview_options: { is_disabled: true } }

// Sends a message, tries again for limits.send. buttons: [[text, data], ...]
export const send = async (text, buttons) => {
  for (const end = Date.now() + limits.send; ;) {
    try {
      return (await api('sendMessage', { chat_id: config.owner, text, ...noPreview,
        ...(buttons && { reply_markup: { inline_keyboard: [buttons.map(([t, d]) => ({ text: t, callback_data: d }))] } }) })).message_id
    } catch (e) {
      if (Date.now() + 1000 > end) throw e
      await new Promise(r => setTimeout(r, 1000))
    }
  }
}
export const edit = (id, text) => api('editMessageText', { chat_id: config.owner, message_id: id, text, ...noPreview }) // no buttons: they go away
export const answer = (id, text) => api('answerCallbackQuery', { callback_query_id: id, text })
export const updates = (offset, signal) => api('getUpdates', { offset, timeout: 20, allowed_updates: ['callback_query'] }, signal, 30e3)
