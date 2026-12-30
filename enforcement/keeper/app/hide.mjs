// KK12: replaces every form of the secrets in a value: plain, URL-encoded, base64 (at any offset,
// also the URL alphabet), hex, JSON-escaped once or twice.
const forms = secret => {
  const out = new Set([secret, encodeURIComponent(secret), encodeURI(secret), Buffer.from(secret).toString('hex')])
  const once = JSON.stringify(secret)
  out.add(once.slice(1, -1)).add(JSON.stringify(once).slice(3, -3))
  for (const pad of [0, 1, 2]) {
    const bytes = Buffer.concat([Buffer.alloc(pad), Buffer.from(secret)])
    let text = bytes.toString('base64').replaceAll('=', '')
    if (bytes.length % 3) text = text.slice(0, -1) // the last character also holds bits of what follows
    text = text.slice([0, 2, 3][pad])
    out.add(text).add(text.replaceAll('+', '-').replaceAll('/', '_')).add(encodeURIComponent(text))
  }
  return out
}

export const hider = given => {
  const secrets = new Set()
  for (const s of given) {
    if (typeof s !== 'string' || !s) continue
    secrets.add(s)
    try {
      const { password } = new URL(s)
      if (password) { secrets.add(password); secrets.add(decodeURIComponent(password)) }
    } catch {}
  }
  const all = [...secrets].flatMap(s => [...forms(s)]).filter(s => s.length > 3).sort((a, b) => b.length - a.length)
  if (!all.length) return v => v
  const any = new RegExp(all.map(RegExp.escape).join('|'), 'gi')
  const hide = v => typeof v === 'string' ? v.replace(any, '[hidden]')
    : Array.isArray(v) ? v.map(hide)
    : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [hide(k), hide(x)]))
    : v
  return v => hide(v === undefined ? v : JSON.parse(JSON.stringify(v, bytes))) // as it will be written: a date is a text
}
// bytes as text, so that a secret in them is seen
const bytes = (k, v) => v?.type === 'Buffer' && Array.isArray(v.data) ? Buffer.from(v.data).toString('utf8')
  : ArrayBuffer.isView(v) ? Buffer.from(v.buffer, v.byteOffset, v.byteLength).toString('utf8') : v
