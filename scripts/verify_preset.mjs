import { spawn } from 'child_process'
import http from 'http'
import fs from 'fs'
import os from 'os'
import path from 'path'

const edge = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'
const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'edge-cdp-'))
function getJson(url) { return new Promise((r,j)=>{http.get(url,res=>{let d='';res.on('data',c=>d+=c);res.on('end',()=>r(JSON.parse(d)))}).on('error',j)}); }
const proc = spawn(edge, ['--headless','--remote-debugging-port=9223',`--user-data-dir=${userDataDir}`,'--disable-gpu','about:blank'],{stdio:'ignore'})
const sleep = ms => new Promise(r=>setTimeout(r,ms))

try {
  let target
  for(let i=0;i<30;i++){await sleep(500);try{const l=await getJson('http://127.0.0.1:9223/json');target=l.find(t=>t.type==='page');if(target)break}catch{}}
  const ws = new WebSocket(target.webSocketDebuggerUrl)
  await new Promise((r,j)=>{ws.onopen=r;ws.onerror=j})
  let id=0;const p=new Map();ws.onmessage=ev=>{const m=JSON.parse(ev.data);if(m.id&&p.has(m.id)){p.get(m.id)(m);p.delete(m.id)}}
  const send=(m,pr={})=>new Promise(r=>{const i=++id;p.set(i,r);ws.send(JSON.stringify({id:i,method:m,params:pr}))})
  await send('Page.enable');await send('Runtime.enable')
  await send('Emulation.setDeviceMetricsOverride',{width:1280,height:900,deviceScaleFactor:1,mobile:false})
  await send('Page.navigate',{url:'http://127.0.0.1:5173/box-label'});await sleep(5000)

  // 1. 点击「从模板新增」按钮
  await send('Runtime.evaluate',{expression:`(() => {
    const btns = [...document.querySelectorAll('.toolbar-actions button')]
    const btn = btns.find(b => b.textContent.includes('从模板新增'))
    if (btn) { btn.click(); return 'clicked' }
    return 'notfound'
  })()`,returnByValue:true})
  await sleep(1200)

  // 2. 对话框状态
  const dlg = await send('Runtime.evaluate',{expression:`(() => {
    const dialog = document.querySelector('.el-dialog')
    const visible = dialog && getComputedStyle(dialog).display !== 'none'
    const items = dialog ? [...dialog.querySelectorAll('.preset-item')].length : 0
    return JSON.stringify({ visible, items, title: dialog ? (dialog.querySelector('.el-dialog__title')||{}).textContent : '' })
  })()`,returnByValue:true})
  console.log('DIALOG:', dlg.result.result.value)

  // 3. 点击第一个产品项
  await send('Runtime.evaluate',{expression:`(() => {
    const items = document.querySelectorAll('.preset-item')
    if (items.length) { items[0].click(); return 'clicked ' + items[0].textContent.slice(0,40) }
    return 'no items'
  })()`,returnByValue:true})
  await sleep(1200)

  // 4. 验证新卡片已填充
  const filled = await send('Runtime.evaluate',{expression:`(() => {
    const cards = [...document.querySelectorAll('.label-card')]
    const inputs = cards.map(c => [...c.querySelectorAll('input')].map(i=>i.value))
    return JSON.stringify({ cardCount: cards.length, inputs })
  })()`,returnByValue:true})
  console.log('FILLED:', filled.result.result.value)

  ws.close()
} finally { proc.kill(); try { fs.rmSync(userDataDir,{recursive:true,force:true}) } catch {} }
