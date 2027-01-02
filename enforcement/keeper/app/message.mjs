// KK9: the texts for the owner, built by the keeper from its own copy.
import { Known } from './codes.mjs'

const words = {
  en: {
    ask: 'Write to production?', project: 'Project', job: 'Job', target: 'Target', args: 'Arguments', does: 'It does', files: 'Files', more: n => `and ${n} more`,
    danger: '⚠️ marks what deletes, changes data or rights, or runs code', last: '⚠️ The last write of this project is unknown. Check production first.',
    yes: '✅ Run it', no: '❌ No', notAllowed: 'Not allowed', ended: 'This request has ended.', late: 'Too late, the request has ended.', taken: 'Received',
    cut: 'A write was cut off, its result is unknown. Check production.', check: 'The key keeper is locked: this machine failed its safety check. No production key is loaded. Open a session on the machine to see why.',
    states: { approved: 'Approved', running: 'Running', done: 'Done', failed: 'Failed', refused: 'Refused', rejected: 'You said no', expired: 'Ended without an answer', cancelled: 'Cancelled', unknown: 'Result unknown, check production' },
  },
  vi: {
    ask: 'Ghi vào hệ thống thật?', project: 'Dự án', job: 'Việc', target: 'Nơi ghi', args: 'Tham số', does: 'Nội dung', files: 'Tệp', more: n => `và ${n} mục nữa`,
    danger: '⚠️ là chỗ xóa, sửa dữ liệu, đổi quyền hoặc chạy mã', last: '⚠️ Lần ghi trước của dự án này chưa rõ kết quả. Hãy kiểm tra hệ thống thật trước.',
    yes: '✅ Cho chạy', no: '❌ Không', notAllowed: 'Không được phép', ended: 'Yêu cầu này đã kết thúc.', late: 'Trễ rồi, yêu cầu đã kết thúc.', taken: 'Đã nhận',
    cut: 'Một lần ghi bị cắt ngang, chưa rõ kết quả. Hãy kiểm tra hệ thống thật.', check: 'Két giữ khóa đang khóa lại: máy không qua kiểm tra an toàn. Không khóa nào được dùng. Mở một phiên trên máy để xem lý do.',
    states: { approved: 'Đã duyệt', running: 'Đang chạy', done: 'Xong', failed: 'Không thành công', refused: 'Bị từ chối', rejected: 'Bạn đã từ chối', expired: 'Hết hạn, không có trả lời', cancelled: 'Đã hủy', unknown: 'Chưa rõ kết quả, hãy kiểm tra hệ thống thật' },
  },
}
export const texts = config => words[config.language] ?? words.en

// A name that came from the agent: one line, no hidden characters, no links, short.
export const clean = (text, max = 80) => {
  const s = String(text).replace(/\s+/g, ' ').replace(/[\p{C}\p{Zl}\p{Zp}]/gu, '')
    .replaceAll('://', ': //').replace(/(\w\.\w+)\//g, '$1 /').replaceAll('@', '＠').trim()
  return s.length > max ? `${s.slice(0, max - 1)}…` : s
}

// lines: [{ text, danger, always }] from the job type; a text can be { en, vi }. All lines marked as
// dangerous or "always" are shown, or the request is refused.
export const question = (config, r, def, lines, lastUnknown) => {
  const w = texts(config)
  const head = [w.ask, '', `${w.project}: ${clean(r.project)}`, `${w.job}: ${clean(r.job)}`, `${w.target}: ${clean(def.target ?? '?')}`]
  const args = Object.entries(r.args).map(([k, v]) => `${clean(k)}=${clean(v)}`)
  if (args.length) head.push(`${w.args}: ${args.join(', ')}`)
  head.push(`#${r.hash.slice(0, 12)}`)
  if (lastUnknown) head.push('', w.last)
  if (lines.length) head.push('', `${w.does}:`)
  const counts = new Map(), must = new Set()
  const first = l => l.always ? 0 : l.danger ? 1 : 2
  for (const l of lines.toSorted((a, b) => first(a) - first(b))) {
    const said = typeof l.text === 'string' ? l.text : l.text[config.language] ?? l.text.en
    const line = `${l.danger ? '⚠️' : '•'} ${clean(said, l.danger || l.always ? 5000 : 80)}`
    if (first(l) < 2) must.add(line)
    counts.set(line, (counts.get(line) ?? 0) + 1)
  }
  const all = [...counts].map(([line, n]) => n > 1 ? `${line} (×${n})` : line)
  const marked = all.filter(l => l.startsWith('⚠️')).length
  const shown = all.slice(0, Math.max(must.size, 25))
  if (all.length > shown.length) shown.push(w.more(all.length - shown.length))
  if (marked) shown.push('', w.danger)
  const text = [...head, ...shown].join('\n')
  if (text.length > 3800) throw new Known('too-much-to-show') // Telegram takes 4096, and the state is added later
  return text
}
export const cutOff = (config, r) => `${texts(config).cut}\n${clean(r.project)} / ${clean(r.job)} #${r.hash.slice(0, 12)}\n(unknown)`
