// pdf.js 前端渲染胶水层（供 Flutter Web 经 dart:js 调用）。
// 依赖同目录的 pdf.min.js（UMD，全局 pdfjsLib）与 pdf.worker.min.js。
(function () {
  if (!window.pdfjsLib) {
    console.error('[pdfjs_helper] pdfjsLib 未加载');
    return;
  }
  // worker 同源加载，避免跨域问题。
  pdfjsLib.GlobalWorkerOptions.workerSrc = 'pdf.worker.min.js';

  function b64ToUint8(dataUrl) {
    var comma = dataUrl.indexOf(',');
    var b64 = comma >= 0 ? dataUrl.substring(comma + 1) : dataUrl;
    var bin = atob(b64);
    var len = bin.length;
    var arr = new Uint8Array(len);
    for (var i = 0; i < len; i++) arr[i] = bin.charCodeAt(i);
    return arr;
  }

  // 将 PDF 全部页面渲染为 canvas 追加到指定容器（按 divId 查找）。
  // scale 控制渲染清晰度/大小；容器 overflow:auto 时可滚动查看放大内容。
  window.pdfjsRenderInto = async function (divId, dataUrl, scale) {
    var container = document.getElementById(divId);
    if (!container) throw new Error('pdfjs: 容器不存在 ' + divId);
    container.innerHTML = ''; // 重渲染前清空
    if (!scale || scale <= 0) scale = 1.6;
    var bytes = b64ToUint8(dataUrl);
    var pdf = await pdfjsLib.getDocument({ data: bytes }).promise;
    for (var p = 1; p <= pdf.numPages; p++) {
      var page = await pdf.getPage(p);
      var viewport = page.getViewport({ scale: scale });
      var canvas = document.createElement('canvas');
      canvas.className = 'pdfjs-page';
      canvas.style.width = '100%';
      canvas.style.height = 'auto';
      canvas.style.display = 'block';
      canvas.style.margin = '0 auto 8px';
      canvas.width = viewport.width;
      canvas.height = viewport.height;
      var ctx = canvas.getContext('2d');
      await page.render({ canvasContext: ctx, viewport: viewport }).promise;
      container.appendChild(canvas);
    }
    return true;
  };

  // 渲染首页为 JPEG dataURL（用于列表缩略图），maxW 限制宽度。
  window.pdfjsThumb = async function (dataUrl, maxW) {
    var bytes = b64ToUint8(dataUrl);
    var pdf = await pdfjsLib.getDocument({ data: bytes }).promise;
    var page = await pdf.getPage(1);
    var orig = page.getViewport({ scale: 1 });
    var scale = maxW / orig.width;
    if (scale > 2) scale = 2;
    var vp = page.getViewport({ scale: scale });
    var canvas = document.createElement('canvas');
    canvas.width = vp.width;
    canvas.height = vp.height;
    var ctx = canvas.getContext('2d');
    ctx.fillStyle = '#FFFFFF';
    ctx.fillRect(0, 0, vp.width, vp.height);
    await page.render({ canvasContext: ctx, viewport: vp }).promise;
    return canvas.toDataURL('image/jpeg', 0.82);
  };
})();
