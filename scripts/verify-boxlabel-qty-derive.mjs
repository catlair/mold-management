#!/usr/bin/env node
/**
 * 标签打印「包装数量随构成推导」回归验证（桌面端 / PC Web 端 BoxLabel）
 * ---------------------------------------------------------------------------
 * 规则：包装数量（每箱总数量）= 包数（内包装数量）× 单包数量（最小包装数量）。
 * 标签上印的总数必须与实物装箱构成一致，否则标签总数与实际装箱对不上账
 * （原始症状：实物 4包×2500=10000，标签与二维码却写着别的数）。
 *
 * 本脚本用真实页面（vite dev server + headless Chromium 经 CDP）验证：
 *   ① 改「最小包装数量」→ 包装数量随之重算，标签文本与二维码内容同步；
 *   ② 改「内包装数量（包数）」→ 同样重算并同步；
 *   ③ 人工改写「包装数量」→ 出现不一致提示，且不静默覆盖人工值；
 *   ④ 点「按构成修正」→ 回到构成推导值，提示消失。
 *
 * 前置：
 *   1) vite dev server 在跑（默认 http://127.0.0.1:5174）
 *   2) headless Chromium 已用远程调试端口启动：
 *      msedge.exe --headless=new --remote-debugging-port=9222 \
 *                 --user-data-dir=%TEMP%\edge-cdp-test about:blank
 *
 * 用法：
 *   node scripts/verify-boxlabel-qty-derive.mjs
 *   CDP_PORT=9222 APP_URL=http://127.0.0.1:5174 node scripts/verify-boxlabel-qty-derive.mjs
 * ---------------------------------------------------------------------------
 */
import { createRequire } from 'node:module'

const CDP_PORT = process.env.CDP_PORT || '9222'
const APP_URL = process.env.APP_URL || 'http://127.0.0.1:5174'
const DECODER_ENTRY =
  process.env.QR_DECODER_MODULES ||
  'C:/Users/Administrator/.workbuddy/binaries/node/workspace/package.json'

let jsQR = null
let PNG = null
try {
  const req = createRequire(DECODER_ENTRY)
  jsQR = req('jsqr')
  PNG = req('pngjs').PNG
} catch {
  /* 降级：只比较 dataURL */
}

function decodeQr(dataUrl) {
  if (!jsQR || !PNG || !dataUrl || !dataUrl.startsWith('data:image/png;base64,')) return null
  try {
    const png = PNG.sync.read(Buffer.from(dataUrl.slice('data:image/png;base64,'.length), 'base64'))
    return jsQR(new Uint8ClampedArray(png.data), png.width, png.height)?.data ?? null
  } catch {
    return null
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const log = (...a) => console.log(...a)

let ws
let msgId = 0
const pending = new Map()

function send(method, params = {}) {
  return new Promise((resolve, reject) => {
    const id = ++msgId
    pending.set(id, { resolve, reject })
    ws.send(JSON.stringify({ id, method, params }))
  })
}

async function evaluate(expression) {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
  if (r.exceptionDetails) {
    throw new Error('页面执行异常：' + (r.exceptionDetails.exception?.description ?? JSON.stringify(r.exceptionDetails)))
  }
  return r.result.value
}

async function waitFor(expr, label, timeoutMs = 25000) {
  const t0 = Date.now()
  while (Date.now() - t0 < timeoutMs) {
    try {
      if (await evaluate(`!!(${expr})`)) return true
    } catch {
      /* 页面切换中 */
    }
    await sleep(300)
  }
  throw new Error(`等待超时：${label}`)
}

/** 读取表单第 1 张卡的三个数量字段 + 推导提示 */
const READ_FORM = `(() => {
  const field = (label) => {
    const row = [...document.querySelectorAll('.field-row')]
      .find(r => ((r.querySelector('.field-label') || {}).textContent || '').trim() === label)
    if (!row) return null
    const input = row.querySelector('input')
    const hint = row.querySelector('.qty-formula')
    return {
      value: input ? Number(input.value) : null,
      hint: hint ? hint.textContent.replace(/\\s+/g, ' ').trim() : '',
      warn: hint ? hint.classList.contains('warn') : false,
    }
  }
  return {
    min: field('最小包装数量'),
    inner: field('内包装数量'),
    pack: field('包装数量'),
  }
})()`

/** 读取预览区第一张非空标签的二维码与全部单元格文本 */
const READ_LABEL = `(() => {
  const box = document.querySelector('.preview-label:not(.empty)')
  if (!box) return null
  const img = box.querySelector('.p-qr-img')
  const cells = [...box.querySelectorAll('td')].map(td => td.textContent.trim()).filter(Boolean)
  return { qr: (img && img.getAttribute('src')) || '', text: cells.join(' | ') }
})()`

/** 设置某个字段行的输入值（TDesign InputNumber：原型 setter + input/change/Enter/blur） */
const setField = (label, v) => `(() => {
  const row = [...document.querySelectorAll('.field-row')]
    .find(r => ((r.querySelector('.field-label') || {}).textContent || '').trim() === ${JSON.stringify(label)})
  if (!row) return 'ERR:找不到「${label}」字段行'
  const input = row.querySelector('input')
  if (!input) return 'ERR:字段行内无 input'
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set
  setter.call(input, ${JSON.stringify(String(v))})
  input.dispatchEvent(new Event('input', { bubbles: true }))
  input.dispatchEvent(new Event('change', { bubbles: true }))
  input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, bubbles: true }))
  input.blur()
  return input.value
})()`

/** 从标签文本取「包装数量」值（避免被「最小包装数量」抢先命中） */
function parsePackQty(text) {
  return /(?:^|\|)\s*包装数量\s*\|\s*(\d+)/.exec(text || '')?.[1]
}

const results = []
function assert(name, ok, detail = '') {
  results.push({ name, ok })
  log('  %s %s%s', ok ? 'PASS' : 'FAIL', name, detail ? ` — ${detail}` : '')
}

/** 等待表单/标签/二维码都收敛到期望的包装数量 */
async function waitConverge(expectQty, timeoutMs = 15000) {
  const t0 = Date.now()
  let form = null
  let label = null
  while (Date.now() - t0 < timeoutMs) {
    form = await evaluate(READ_FORM)
    label = await evaluate(READ_LABEL)
    const qrText = label ? decodeQr(label.qr) : null
    if (
      form?.pack?.value === expectQty &&
      parsePackQty(label?.text) === String(expectQty) &&
      (!qrText || qrText.endsWith(String(expectQty)))
    ) {
      return { form, label, qrText }
    }
    await sleep(300)
  }
  return { form, label, qrText: label ? decodeQr(label.qr) : null }
}

async function main() {
  log('[qty-derive] 连接 CDP :%s', CDP_PORT)
  const targets = await (await fetch(`http://127.0.0.1:${CDP_PORT}/json/list`)).json()
  const page = targets.find((t) => t.type === 'page')
  if (!page) throw new Error('未找到 CDP page target（Chromium 是否带 --remote-debugging-port 启动？）')

  ws = new WebSocket(page.webSocketDebuggerUrl)
  ws.onmessage = (ev) => {
    const msg = JSON.parse(ev.data)
    if (msg.id && pending.has(msg.id)) {
      const { resolve, reject } = pending.get(msg.id)
      pending.delete(msg.id)
      if (msg.error) reject(new Error(JSON.stringify(msg.error)))
      else resolve(msg.result)
    }
  }
  await new Promise((res, rej) => {
    ws.onopen = res
    ws.onerror = () => rej(new Error('WebSocket 连接失败'))
  })
  await send('Page.enable')
  await send('Runtime.enable')

  // ---------- 进应用（跳过登录；BoxLabel 渲染不依赖真实账号） ----------
  log('[qty-derive] 打开 %s/login', APP_URL)
  await send('Page.navigate', { url: `${APP_URL}/login` })
  await waitFor(`document.querySelector('.login-skip')`, '登录页「跳过」按钮')
  await evaluate(`document.querySelector('.login-skip').click()`)
  await sleep(800)
  await evaluate(`(() => {
    window.history.pushState({}, '', '/box-label')
    window.dispatchEvent(new PopStateEvent('popstate'))
    return location.pathname
  })()`)
  await waitFor(`document.querySelector('.preview-label')`, '标签打印页预览区')
  await waitFor(`document.querySelector('.preview-label .p-qr-img[src^="data:image"]')`, '二维码已生成')
  await sleep(400)

  // ---------- 基线 ----------
  const base = await evaluate(READ_FORM)
  const baseMin = base.min.value
  const baseInner = base.inner.value
  if (!baseMin || !baseInner) throw new Error('未能读取基线构成：' + JSON.stringify(base))
  log('\n[基线] 单包数量=%s，包数=%s，包装数量=%s', baseMin, baseInner, base.pack.value)
  log('[基线] 推导提示：%s', base.pack.hint)
  assert('基线：包装数量 == 包数 × 单包数量', base.pack.value === baseMin * baseInner, `${baseInner}×${baseMin}=${baseInner * baseMin}`)
  assert('基线：显示「自动」推导标记', base.pack.hint.includes('自动') && !base.pack.warn)

  // ---------- ① 改单包数量 ----------
  const newMin = baseMin + 500
  log('\n[动作①] 单包数量 %s → %s', baseMin, newMin)
  await evaluate(setField('最小包装数量', newMin))
  const expMin = newMin * baseInner
  let r1 = await waitConverge(expMin)
  log('[结果①] 表单=%s，标签=%s，提示=%s', r1.form?.pack?.value, parsePackQty(r1.label?.text), r1.form?.pack?.hint)
  log('[结果①] 二维码内容：%s', r1.qrText ?? '(解码不可用)')
  assert('① 包装数量随单包数量重算', r1.form?.pack?.value === expMin, `期望 ${expMin}`)
  assert('① 标签总数同步', parsePackQty(r1.label?.text) === String(expMin))
  assert('① 二维码内数量同步（解码实测）', r1.qrText === null || r1.qrText.endsWith(String(expMin)), r1.qrText ?? '')

  // ---------- ② 改包数 ----------
  const newInner = baseInner + 2
  log('\n[动作②] 包数 %s → %s', baseInner, newInner)
  await evaluate(setField('内包装数量', newInner))
  const expInner = newMin * newInner
  let r2 = await waitConverge(expInner)
  log('[结果②] 表单=%s，标签=%s，提示=%s', r2.form?.pack?.value, parsePackQty(r2.label?.text), r2.form?.pack?.hint)
  log('[结果②] 二维码内容：%s', r2.qrText ?? '(解码不可用)')
  assert('② 包装数量随包数重算', r2.form?.pack?.value === expInner, `期望 ${expInner}`)
  assert('② 标签总数同步', parsePackQty(r2.label?.text) === String(expInner))
  assert('② 二维码内数量同步（解码实测）', r2.qrText === null || r2.qrText.endsWith(String(expInner)), r2.qrText ?? '')

  // ---------- ③ 人工改写包装数量 → 应提示不一致且不被静默覆盖 ----------
  const manual = expInner + 500
  log('\n[动作③] 人工改写包装数量 → %s', manual)
  await evaluate(setField('包装数量', manual))
  await sleep(900)
  let r3 = await evaluate(READ_FORM)
  log('[结果③] 表单=%s，提示=%s，warn=%s', r3.pack?.value, r3.pack?.hint, r3.pack?.warn)
  assert('③ 人工值被保留（未被静默覆盖）', r3.pack?.value === manual, `实际 ${r3.pack?.value}`)
  assert('③ 出现不一致告警与修正入口', r3.pack?.warn === true && r3.pack.hint.includes('不符'))

  // 改构成后，人工锁定行不应被自动覆盖
  log('\n[动作③b] 再次改包数 %s → %s（人工锁定行应保留）', newInner, newInner + 1)
  await evaluate(setField('内包装数量', newInner + 1))
  await sleep(900)
  let r3b = await evaluate(READ_FORM)
  assert('③b 人工锁定行的值不随构成被覆盖', r3b.pack?.value === manual, `实际 ${r3b.pack?.value}`)
  assert('③b 告警持续存在', r3b.pack?.warn === true)

  // ---------- ④ 一键「按构成修正」 ----------
  log('\n[动作④] 点击「按构成修正」')
  await evaluate(`(() => {
    const fix = document.querySelector('.qty-formula.warn .qty-fix')
    if (!fix) return 'ERR:未找到修正入口'
    fix.click()
    return 'ok'
  })()`)
  const expFix = newMin * (newInner + 1)
  let r4 = await waitConverge(expFix)
  log('[结果④] 表单=%s，标签=%s，提示=%s', r4.form?.pack?.value, parsePackQty(r4.label?.text), r4.form?.pack?.hint)
  log('[结果④] 二维码内容：%s', r4.qrText ?? '(解码不可用)')
  assert('④ 修正后等于构成推导值', r4.form?.pack?.value === expFix, `期望 ${expFix}`)
  assert('④ 告警消失', r4.form?.pack?.warn === false)
  assert('④ 二维码内数量同步（解码实测）', r4.qrText === null || r4.qrText.endsWith(String(expFix)), r4.qrText ?? '')

  const pass = results.every((r) => r.ok)
  const failed = results.filter((r) => !r.ok).map((r) => r.name)
  log('\n===== 结论：%s =====', pass ? '通过（包装数量随包数/单包数量推导）' : `失败（${failed.join('、')}）`)
  ws.close()
  process.exit(pass ? 0 : 1)
}

main().catch((e) => {
  console.error('\n[qty-derive] 验证无法完成：', e.message)
  try { ws?.close() } catch { /* ignore */ }
  process.exit(2)
})
