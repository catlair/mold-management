/**
 * 打印样品图：尽量铺满单元格（不超过格子），必要时旋转 90° 以用满空间。
 *
 * 打印单元格里的 <img class="print-sample-img"> 初始是 18mm 高的占位（probe 量高用）。
 * 分页渲染完成后调用本函数（usePrint.prepareState 里 nextTick 之后）：
 * - 不旋转：把图片高度调到单元格内容区高度（信息多、行更高时图片跟着放大）
 * - 旋转：图片横竖比与格子不匹配、旋转后能显示得更大时，img 绝对定位、宽高互换后旋转 90°；
 *   同时给 td 加 print-sample-rotated，用 .print-sample-min 占位块维持 18mm 最小行高。
 */
import { nextTick } from 'vue'

export async function fitPrintSampleImages(): Promise<void> {
  const area = document.querySelector('.print-area')
  if (!area) return
  const imgs = Array.from(area.querySelectorAll<HTMLImageElement>('img.print-sample-img'))
  if (!imgs.length) return

  // 1) 清掉上一次的内联样式 / 旋转标记，回到初始状态再量
  for (const img of imgs) {
    img.style.position = ''
    img.style.left = ''
    img.style.top = ''
    img.style.width = ''
    img.style.height = ''
    img.style.margin = ''
    img.style.transform = ''
    const td = img.closest('td')
    if (td) {
      td.classList.remove('print-sample-rotated')
      td.style.position = ''
    }
  }
  await nextTick()

  // 2) 等图片解码完成（naturalWidth/Height 要可用）
  await Promise.all(imgs.map(img => new Promise<void>((resolve) => {
    if (img.complete) return resolve()
    img.addEventListener('load', () => resolve(), { once: true })
    img.addEventListener('error', () => resolve(), { once: true })
  })))

  // 3) 逐张算：能放多大、要不要旋转
  for (const img of imgs) {
    const td = img.closest('td')
    if (!td) continue
    const nw = img.naturalWidth
    const nh = img.naturalHeight
    if (!nw || !nh) continue
    const cs = getComputedStyle(td)
    const padX = parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight)
    const padY = parseFloat(cs.paddingTop) + parseFloat(cs.paddingBottom)
    const boxW = td.clientWidth - padX
    const boxH = td.clientHeight - padY
    if (boxW <= 0 || boxH <= 0) continue

    const scaleNormal = Math.min(boxW / nw, boxH / nh)
    const scaleRotated = Math.min(boxW / nh, boxH / nw)
    // 四周留 0.3mm 内缩：图片不压到单元格边框（旋转后偶尔会把左边框盖没）
    const inset = 0.3 * (96 / 25.4)
    if (scaleRotated > scaleNormal * 1.05) {
      // 旋转 90°：img 盒宽高互换，视觉上正好占 boxW × boxH
      td.classList.add('print-sample-rotated')
      td.style.position = 'relative'
      img.style.position = 'absolute'
      img.style.left = '50%'
      img.style.top = '50%'
      img.style.width = `${boxH - inset}px`
      img.style.height = `${boxW - inset}px`
      img.style.margin = '0'
      img.style.transform = 'translate(-50%, -50%) rotate(90deg)'
    } else {
      img.style.width = `${boxW - inset}px`
      img.style.height = `${boxH - inset}px`
    }
  }
}

/** 螺丝规格列表的样品图缩略图：与打印同一套逻辑（铺满单元格 + 必要时旋转 90°）。 */
export async function fitScreenSampleImages(): Promise<void> {
  const imgs = Array.from(document.querySelectorAll<HTMLImageElement>('img.screw-sample-thumb'))
  if (!imgs.length) return

  for (const img of imgs) {
    img.style.position = ''
    img.style.left = ''
    img.style.top = ''
    img.style.width = ''
    img.style.height = ''
    img.style.margin = ''
    img.style.transform = ''
    const td = img.closest('td')
    if (td) {
      td.classList.remove('screw-sample-rotated')
      td.style.position = ''
      const min = td.querySelector<HTMLElement>('.screw-sample-min')
      if (min) min.style.display = ''
    }
  }
  await nextTick()

  await Promise.all(imgs.map(img => new Promise<void>((resolve) => {
    if (img.complete) return resolve()
    img.addEventListener('load', () => resolve(), { once: true })
    img.addEventListener('error', () => resolve(), { once: true })
  })))

  for (const img of imgs) {
    const td = img.closest('td')
    if (!td) continue
    const nw = img.naturalWidth
    const nh = img.naturalHeight
    if (!nw || !nh) continue
    const cs = getComputedStyle(td)
    const padX = parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight)
    const padY = parseFloat(cs.paddingTop) + parseFloat(cs.paddingBottom)
    const boxW = td.clientWidth - padX
    const boxH = td.clientHeight - padY
    if (boxW <= 0 || boxH <= 0) continue

    const scaleNormal = Math.min(boxW / nw, boxH / nh)
    const scaleRotated = Math.min(boxW / nh, boxH / nw)
    if (scaleRotated > scaleNormal * 1.05) {
      td.classList.add('screw-sample-rotated')
      td.style.position = 'relative'
      const min = td.querySelector<HTMLElement>('.screw-sample-min')
      if (min) min.style.display = 'block'
      img.style.position = 'absolute'
      img.style.left = '50%'
      img.style.top = '50%'
      img.style.width = `${boxH}px`
      img.style.height = `${boxW}px`
      img.style.margin = '0'
      img.style.transform = 'translate(-50%, -50%) rotate(90deg)'
    } else {
      img.style.height = `${boxH}px`
    }
  }
}
