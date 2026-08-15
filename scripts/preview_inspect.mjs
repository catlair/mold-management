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
  await send('Emulation.setDeviceMetricsOverride',{width:1280,height:800,deviceScaleFactor:1,mobile:false})
  await send('Page.navigate',{url:'http://127.0.0.1:5173/box-label'});await sleep(4500)

  // 增加多张卡片模拟用户填的标签
  await send('Runtime.evaluate',{expression:`(() => {
    const data = {
      companyCode: '02001',
      companyName: '重庆超艺贸易有限公司',
      rows: [
        { name_spec: '就暂时不做好看，当我要娘好看，当我要娘', repo_no: '12341', batch_no: '12313', min_pack_qty: 2500, inner_pack_qty: 4, inner_pack_unit: '袋', pack_qty: 10000, qty: 9 },
        { name_spec: '极限女神你', repo_no: '46484', batch_no: '202548', min_pack_qty: 999, inner_pack_qty: 5, inner_pack_unit: '箱', pack_qty: 5000, qty: 6 },
        { name_spec: '第三组标签数据', repo_no: 'AAAA', batch_no: '20260101', min_pack_qty: 100, inner_pack_qty: 1, inner_pack_unit: '袋', pack_qty: 500, qty: 1 }
      ]
    }
    localStorage.setItem('box-label-form-v2', JSON.stringify(data))
    location.reload()
  })()`, returnByValue: true })
  await sleep(4000)

  const expr = `(() => {
    const page = document.querySelector('.box-label-page')
    const cards = document.querySelectorAll('.label-card').length
    return JSON.stringify({
      cardCount: cards,
      pageSh: page.scrollHeight,
      pageCh: page.clientHeight,
      pageOvy: getComputedStyle(page).overflowY,
      scrollable: page.scrollHeight > page.clientHeight,
      docSh: document.documentElement.scrollHeight,
      docCh: document.documentElement.clientHeight,
      horizontalOverflow: document.documentElement.scrollWidth > document.documentElement.clientWidth
    })
  })()`
  const r = await send('Runtime.evaluate',{expression:expr,returnByValue:true})
  console.log(r.result.result.value)
  ws.close()
} finally { proc.kill(); try { fs.rmSync(userDataDir,{recursive:true,force:true}) } catch {} }
