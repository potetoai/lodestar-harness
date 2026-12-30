// Errors with a fixed code. The code is all that leaves the keeper; a text of an error never does.
export class Known extends Error {
  // detail: only sqlstate, position and status get through (runner.mjs).
  // unsure: a write that may have reached production.
  constructor(code, detail = {}, unsure = false) { super(code); this.code = code; this.detail = detail; this.unsure = unsure }
}
