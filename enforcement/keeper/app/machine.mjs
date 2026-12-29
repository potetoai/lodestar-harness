// KK2 (b): not built yet, so nothing is ever judged as safe.
export const bootTime = () => 0
export const quickCheck = async () => ({ ok: false, items: ['not checked'] })
export const fullCheck = quickCheck
export const sweep = async () => { throw new Error('not built') }
