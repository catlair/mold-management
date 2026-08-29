// 老内核（Chrome < 119）缺 Promise.withResolvers，pdf.js v4 依赖它；
// 必须在 import pdfjs 之前执行，故独立成模块按 import 顺序加载。
if (typeof (Promise as unknown as { withResolvers?: unknown }).withResolvers !== 'function') {
  ;(Promise as unknown as { withResolvers: () => unknown }).withResolvers = function withResolvers() {
    let resolve!: (value: unknown) => void
    let reject!: (reason?: unknown) => void
    const promise = new Promise((res, rej) => {
      resolve = res
      reject = rej
    })
    return { promise, resolve, reject }
  }
}

export {}
