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
  // scale 仅控制初始渲染清晰度（固定 1.6 已足够清晰）；之后的缩放/平移
  // 由 CSS transform 完成（见 pdfjsEnablePanZoom），不再重渲染，保证手势丝滑。
  window.pdfjsRenderInto = async function (divId, dataUrl, scale) {
    var container = document.getElementById(divId);
    if (!container) throw new Error('pdfjs: 容器不存在 ' + divId);
    container.innerHTML = ''; // 重渲染前清空
    if (!scale || scale <= 0) scale = 1.6;
    var bytes = b64ToUint8(dataUrl);
    var pdf = await pdfjsLib.getDocument({ data: bytes }).promise;
    // 包一层 transform 容器：手势缩放/平移作用在它身上，canvas 本身不变。
    var wrap = document.createElement('div');
    wrap.className = 'pdfjs-transform-wrap';
    wrap.style.transformOrigin = '0 0';
    wrap.style.willChange = 'transform';
    wrap.style.width = '100%';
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
      wrap.appendChild(canvas);
    }
    container.appendChild(wrap);
    var controller = pdfjsEnablePanZoom(divId);
    if (controller) controller.reset();
    return true;
  };

  // 双指捏合缩放 + 单指拖动平移（与移动端 InteractiveViewer 行为一致）。
  // 关键：Flutter Web 的 HtmlElementView（platform view）会独占 DOM 指针事件，
  // Flutter 侧的 GestureDetector 收不到触摸，因此手势必须在 JS 侧直接处理。
  var _panZoomControllers = {};
  window.pdfjsEnablePanZoom = function (divId) {
    var container = document.getElementById(divId);
    if (!container) return null;
    if (_panZoomControllers[divId]) return _panZoomControllers[divId];
    // 阻止浏览器默认手势（双指会触发页面缩放/滚动）。
    container.style.touchAction = 'none';
    var pointers = new Map();
    var state = { scale: 1, tx: 0, ty: 0 };

    function wrapEl() {
      return container.querySelector('.pdfjs-transform-wrap');
    }
    function clamp() {
      var wrap = wrapEl();
      if (!wrap) return;
      var scaledWidth = wrap.offsetWidth * state.scale;
      var scaledHeight = wrap.offsetHeight * state.scale;
      var minX = Math.min(0, container.clientWidth - scaledWidth);
      var minY = Math.min(0, container.clientHeight - scaledHeight);
      state.tx = Math.max(minX, Math.min(0, state.tx));
      state.ty = Math.max(minY, Math.min(0, state.ty));
    }
    function apply() {
      var wrap = wrapEl();
      if (!wrap) return;
      clamp();
      // translate 在 scale 之前（CSS 从右向左应用）：先缩放内容再平移。
      wrap.style.transform =
        'translate(' + state.tx + 'px,' + state.ty + 'px) scale(' + state.scale + ')';
    }
    function midPoint() {
      var pts = Array.from(pointers.values());
      if (pts.length === 0) return null;
      var x = 0, y = 0;
      for (var i = 0; i < pts.length; i++) { x += pts[i].x; y += pts[i].y; }
      return { x: x / pts.length, y: y / pts.length };
    }
    function distance() {
      var pts = Array.from(pointers.values());
      if (pts.length < 2) return 0;
      var dx = pts[0].x - pts[1].x, dy = pts[0].y - pts[1].y;
      return Math.sqrt(dx * dx + dy * dy);
    }
    function toLocal(cx, cy) {
      var r = container.getBoundingClientRect();
      return { x: cx - r.left, y: cy - r.top };
    }

    var lastMid = null;
    var lastDist = 0;

    container.addEventListener('pointerdown', function (e) {
      e.preventDefault();
      try { container.setPointerCapture(e.pointerId); } catch (_) {}
      pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      lastMid = midPoint();
      lastDist = distance();
    });
    container.addEventListener('pointermove', function (e) {
      if (!pointers.has(e.pointerId)) return;
      pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      var mid = midPoint();
      var dist = distance();
      if (!mid || !lastMid) return;
      if (pointers.size >= 2 && lastDist > 0 && dist > 0) {
        // 双指：围绕「上次手指中点」下的内容点缩放，并跟随中点移动（缩放+平移）。
        var lm = toLocal(lastMid.x, lastMid.y);
        var cm = toLocal(mid.x, mid.y);
        var px = (lm.x - state.tx) / state.scale;
        var py = (lm.y - state.ty) / state.scale;
        var ns = Math.max(1, Math.min(4, state.scale * (dist / lastDist)));
        state.scale = ns;
        state.tx = cm.x - px * ns;
        state.ty = cm.y - py * ns;
      } else if (pointers.size === 1) {
        // 单指始终允许拖动：倍率 1 时用于浏览多页，放大后用于全向平移。
        state.tx += mid.x - lastMid.x;
        state.ty += mid.y - lastMid.y;
      }
      lastMid = mid;
      lastDist = dist;
      apply();
    });
    function release(e) {
      pointers.delete(e.pointerId);
      lastMid = midPoint();
      lastDist = distance();
    }
    container.addEventListener('pointerup', release);
    container.addEventListener('pointercancel', release);
    // 普通滚轮纵向浏览；Ctrl/Cmd + 滚轮围绕指针缩放。
    container.addEventListener('wheel', function (e) {
      e.preventDefault();
      if (!e.ctrlKey && !e.metaKey) {
        state.tx -= e.deltaX;
        state.ty -= e.deltaY;
        apply();
        return;
      }
      var lm = toLocal(e.clientX, e.clientY);
      var ratio = e.deltaY < 0 ? 1.15 : 1 / 1.15;
      var ns = Math.max(1, Math.min(4, state.scale * ratio));
      var px = (lm.x - state.tx) / state.scale;
      var py = (lm.y - state.ty) / state.scale;
      state.scale = ns;
      state.tx = lm.x - px * ns;
      state.ty = lm.y - py * ns;
      apply();
    }, { passive: false });

    var controller = {
      reset: function () {
        pointers.clear();
        state.scale = 1;
        state.tx = 0;
        state.ty = 0;
        lastMid = null;
        lastDist = 0;
        apply();
      }
    };
    _panZoomControllers[divId] = controller;
    return controller;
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
