#!/usr/bin/env node
/**
 * 标签打印「二维码与标签内容同步」回归验证（桌面端 / PC Web 端 BoxLabel）
 * ---------------------------------------------------------------------------
 * 背景：BoxLabel 曾用 `Map<BoxLabelRow, string>` 做二维码缓存 + `if (qrOf(row)) return`，
 * 行对象引用在编辑过程中恒定不变 ⇒ 该行二维码只在首次生成，之后改数量/品号/送货时间
 * 都永久复用旧图，表现为「标签打印数量 4包×2500=10000，二维码却还是旧值」。
 *
 * 本脚本用真实页面（vite dev server + headless Chromium 经 CDP）验证不变量：
 *   ① 改「包装数量」→ 标签文本更新 **且** 二维码 dataURL 随之改变；
 *   ② 改回原值 → 二维码回到与初始完全相同的 dataURL（内容寻址的确定性）。
 *
 * 前置：
 *   1) vite dev server 在跑（默认 http://127.0.0.1:5174）
 *   2) headless Chromium 已用远程调试端口启动，例如：
 *      msedge.exe --headless=new --remote-debugging-port=9222 \
 *                 --user-data-dir=%TEMP%\edge-cdp-test about:blank
 *
 * 用法：
 *   node scripts/verify-boxlabel-qr-sync.mjs
 *   CDP_PORT=9222 APP_URL=http://127.0.0.1:5174 node scripts/verify-boxlabel-qr-sync.mjs
 * ---------------------------------------------------------------------------
 */
import { createRequire } from 'node:module'
const CDP_PORT = process.env.CDP_PORT || '9222'
const APP_URL = process.env.APP_URL || 'http://127.0.0.1:5174'
// 二维码解码依赖（jsqr + pngjs）放在隔离的 node 工作区，不污染项目依赖；
// 缺失时自动降级为「只比较 dataURL 是否变化」，不阻断验证。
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
  /* 降级 */
}

/** 把 dataURL 二维码解码成实际文本（铁证：二维码里到底写了什么） */
function decodeQr(dataUrl) {
  if (!jsQR || !PNG || !dataUrl.startsWith('data:image/png;base64,')) return null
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
      /* 页面切换中，忽略 */
    }
    await sleep(300)
  }
  throw new Error(`等待超时：${label}`)
}

/** 读取预览区第一张非空标签的二维码 src 与全部单元格文本 */
const READ_LABEL = `(() => {
  const box = document.querySelector('.preview-label:not(.empty)')
  if (!box) return null
  const img = box.querySelector('.p-qr-img')
  const cells = [...box.querySelectorAll('td')].map(td => td.textContent.trim()).filter(Boolean)
  return { qr: (img && img.getAttribute('src')) || '', text: cells.join(' | ') }
})()`

/** 设置「包装数量」输入框的值，并派发 Vue/TDesign 能识别的事件 */
const setPackQty = (v) => `(() => {
  const rows = [...document.querySelectorAll('.field-row')]
  const row = rows.find(r => ((r.querySelector('.field-label') || {}).textContent || '').trim() === '包装数量')
  if (!row) return 'ERR:找不到「包装数量」字段行'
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

const short = (s, n = 64) => (s ? s.slice(0, n) + (s.length > n ? '…' : '') : '(空)')

/** 从标签文本中取「包装数量」（注意别被前缀「最小包装数量」抢先命中） */
function parsePackQty(text) {
  return /(?:^|\|)\s*包装数量\s*\|\s*(\d+)/.exec(text || '')?.[1]
}

async function main() {
  log('[qr-sync] 连接 CDP :%s', CDP_PORT)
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

  // ---------- 1. 进应用：跳过登录（BoxLabel 依赖预览渲染，不依赖真实账号） ----------
  log('[qr-sync] 打开 %s/login', APP_URL)
  await send('Page.navigate', { url: `${APP_URL}/login` })
  await waitFor(`document.querySelector('.login-skip')`, '登录页「跳过」按钮')
  await evaluate(`document.querySelector('.login-skip').click()`)
  await sleep(800)

  // SPA 内部导航到标签打印页（history 模式，pushState + popstate 触发 vue-router）
  await evaluate(`(() => {
    window.history.pushState({}, '', '/box-label')
    window.dispatchEvent(new PopStateEvent('popstate'))
    return location.pathname
  })()`)
  await waitFor(`document.querySelector('.preview-label')`, '标签打印页预览区')
  await waitFor(`document.querySelector('.preview-label .p-qr-img[src^="data:image"]')`, '二维码已生成')
  await sleep(400)

  // ---------- 2. 基线快照 ----------
  const base = await evaluate(READ_LABEL)
  if (!base) throw new Error('未能读取标签快照')
  const baseQty = parsePackQty(base.text)
  const baseQrText = decodeQr(base.qr)
  log('\n[基线] 标签文本：%s', base.text)
  log('[基线] 二维码图：%s', short(base.qr))
  log('[基线] 二维码内容：%s', baseQrText ?? '(解码不可用)')
  if (!baseQty) throw new Error('未能从标签文本解析出包装数量：' + base.text)

  const NEW_QTY = String(Number(baseQty) + 111) // 与原值必然不同，且不改变位数语义
  log('\n[动作] 包装数量 %s → %s', baseQty, NEW_QTY)
  const setRet = await evaluate(setPackQty(NEW_QTY))
  if (String(setRet).startsWith('ERR')) throw new Error(String(setRet))

  // 等待标签文本与二维码都反映新值
  let after = null
  const t0 = Date.now()
  while (Date.now() - t0 < 12000) {
    after = await evaluate(READ_LABEL)
    if (after && parsePackQty(after.text) === NEW_QTY && after.qr && after.qr !== base.qr) break
    await sleep(300)
  }
  log('[结果] 标签文本：%s', after?.text)
  log('[结果] 二维码图：%s', short(after?.qr))

  const textSynced = !!after && parsePackQty(after.text) === NEW_QTY
  const qrSynced = !!after && !!after.qr && after.qr !== base.qr
  const afterQrText = after ? decodeQr(after.qr) : null
  log('[结果] 二维码内容：%s', afterQrText ?? '(解码不可用)')

  // 铁证断言：二维码文本里的数量必须等于标签上的数量
  const qrTextSynced = baseQrText && afterQrText
    ? baseQrText.endsWith(baseQty) && afterQrText.endsWith(NEW_QTY)
    : null
  log('\n① 标签文本已更新为 %s：%s', NEW_QTY, textSynced ? 'PASS' : 'FAIL')
  log('② 二维码随内容重新生成：%s', qrSynced ? 'PASS' : 'FAIL')
  log(
    '④ 二维码内数量 == 标签数量（解码实测）：%s',
    qrTextSynced === null ? 'SKIP（解码依赖不可用）' : qrTextSynced ? 'PASS' : 'FAIL',
  )

  // ---------- 3. 改回原值 → 二维码应精确回到基线图（内容寻址） ----------
  log('\n[动作] 包装数量还原为 %s', baseQty)
  await evaluate(setPackQty(baseQty))
  let restored = null
  const t1 = Date.now()
  while (Date.now() - t1 < 12000) {
    restored = await evaluate(READ_LABEL)
    if (restored && parsePackQty(restored.text) === baseQty && restored.qr === base.qr) break
    await sleep(300)
  }
  const restoredOk = !!restored && restored.qr === base.qr
  log('[结果] 标签文本：%s', restored?.text)
  log('[结果] 二维码内容：%s', restored ? decodeQr(restored.qr) ?? '(解码不可用)' : '(空)')
  log('[结果] 二维码与基线一致：%s', restoredOk ? 'PASS' : 'FAIL')
  log('③ 内容寻址可复现同一张图：%s', restoredOk ? 'PASS' : 'FAIL')

  const pass = textSynced && qrSynced && restoredOk && qrTextSynced !== false
  log('\n===== 结论：%s =====', pass ? '通过（二维码与标签内容同步）' : '失败（复现了二维码与标签不同步）')
  ws.close()
  process.exit(pass ? 0 : 1)
}

main().catch((e) => {
  console.error('\n[qr-sync] 验证无法完成：', e.message)
  try { ws?.close() } catch { /* ignore */ }
  process.exit(2)
})
