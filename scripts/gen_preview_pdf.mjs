import fs from 'fs'
import os from 'os'
import path from 'path'
import QRCode from 'qrcode'
import { execSync } from 'child_process'

const companyCode = '02001'
const companyName = '重庆超艺贸易有限公司'
const row = {
  name_spec: '十字槽自攻螺钉Screw st4.2X13(白色)',
  repo_no: 'CHCQP00264',
  batch_no: '20260702',
  min_pack_qty: 2500,
  inner_pack_qty: 4,
  inner_pack_unit: '袋',
  pack_qty: 10000,
}

const qrContent = `${companyCode}-${row.repo_no}-${row.batch_no.replace(/[-/]/g, '')}-${row.pack_qty}`
const qr = await QRCode.toDataURL(qrContent, { width: 300, margin: 1, errorCorrectionLevel: 'M' })

function esc(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

// 与 BoxLabel.vue buildPrintHtml 完全一致的 CSS
const css = `
* { box-sizing: border-box; margin: 0; padding: 0; }
@page { size: A4 portrait; margin: 4mm; }
body { font-family: '微软雅黑', 'SimSun', sans-serif; color: #000; background: #fff; }
.page {
  width: 210mm; height: 297mm;
  padding: 0;
  display: grid;
  grid-template-columns: 1fr 1fr;
  grid-template-rows: repeat(5, 1fr);
  gap: 8mm;
  page-break-after: always;
}
.page:last-child { page-break-after: auto; }
.label {
  position: relative;
  border: 0.6pt solid #000;
  background: #fff;
  overflow: hidden;
}
.label.empty {
  border: none;
  background: transparent;
}
.label table {
  width: 100%; height: 100%;
  border-collapse: collapse; table-layout: fixed;
}
.label td {
  border: 0.6pt solid #000;
  padding: 0.8mm 1.2mm;
  vertical-align: middle;
  font-size: 9pt;
  overflow: hidden;
  height: 6mm;
}
.label td.a { width: 22%; font-size: 8.5pt; white-space: nowrap; text-align: left; }
.label td.bc { text-align: center; }
.label td.qr-cell { width: 45%; padding: 1mm; vertical-align: middle; text-align: center; }
.label td.pack { text-align: center; font-size: 10pt; }
.label td.company { text-align: center; font-size: 9.5pt; height: 6mm; white-space: nowrap; }
.label td.name-val { font-size: 8.5pt; text-align: center; word-break: break-all; }
.label .qr-img {
  position: absolute;
  top: 0.8mm; right: 0.8mm;
  width: calc(45% - 1.6mm);
  max-height: calc(100% - 1.6mm);
  object-fit: contain;
}
`

function labelHtml(r) {
  return `<div class="label">
  <img class="qr-img" src="${qr}" alt="" />
  <table>
    <tr>
      <td class="a">名称及规格</td>
      <td class="bc name-val" colspan="2">${esc(r.name_spec)}</td>
      <td class="qr-cell" rowspan="5"></td>
    </tr>
    <tr><td class="a">品　号</td><td class="bc" colspan="2">${esc(r.repo_no)}</td></tr>
    <tr><td class="a">生产批号</td><td class="bc" colspan="2">${esc(r.batch_no)}</td></tr>
    <tr><td class="a">最小包装数量</td><td class="bc" colspan="2">${r.min_pack_qty}PCS</td></tr>
    <tr><td class="a">内包装数量</td><td class="bc" colspan="2">${r.inner_pack_qty}（${esc(r.inner_pack_unit || '袋')}）</td></tr>
    <tr><td class="a">包装数量</td><td class="pack" colspan="3">${r.pack_qty}PCS</td></tr>
    <tr><td class="company" colspan="4">${esc(companyName)}</td></tr>
  </table>
</div>`
}

// qty = 10，铺满 5×2
const qty = 10
const expanded = []
for (let i = 0; i < qty; i++) expanded.push(row)

const pages = []
for (let i = 0; i < expanded.length; i += 10) {
  const page = expanded.slice(i, i + 10)
  const cells = []
  for (let row2 = 0; row2 < 5; row2++) {
    for (let col = 0; col < 2; col++) {
      const k = row2 * 2 + col
      const idx = (k % 2 === 0) ? k / 2 : 5 + (k - 1) / 2
      const r = idx < page.length ? page[idx] : null
      if (r) cells.push(labelHtml(r))
      else cells.push(`<div class="label empty"></div>`)
    }
  }
  pages.push(`<div class="page">${cells.join('')}</div>`)
}

const html = `<html><head><meta charset="utf-8"><style>${css}</style></head><body>${pages.join('')}</body></html>`

const tmpHtml = path.join(os.tmpdir(), 'box_label_preview.html')
fs.writeFileSync(tmpHtml, html, 'utf8')

const outPdf = path.join(os.homedir(), 'Desktop', '打印预览2.pdf')
const edge = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'
execSync(`"${edge}" --headless --disable-gpu --print-to-pdf="${outPdf}" --no-pdf-header-footer "file:///${tmpHtml.replace(/\\/g, '/')}"`, { stdio: 'inherit' })
console.log('saved:', outPdf)
