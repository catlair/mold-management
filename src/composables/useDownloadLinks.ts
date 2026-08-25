// 手动下载直链：拉取发布脚本生成的两份清单（经 CF Worker 反代 cy.thefish.icu/updates/*），
// 供 Web 端「个人中心」在登录后展示「获取最新安装包」下载区。
// - update.json（桌面）：platforms.windows-x86_64.url 为 exe 直链；顶层 apkUrl 为移动 apk 直链
// - mobile.json（移动）：apkUrl 为 apk 直链
// 清单与安装包均走 CF 边缘代理（JSON 每次回源、exe/apk 边缘缓存 immutable），避免直连 Supabase。
import { ref } from 'vue'

// CF Worker（cymy-lsgl）的 /updates 反代前缀，代理 Supabase Storage 公开 bucket mold-updates。
const BASE = 'https://cy.thefish.icu/updates/'

export interface DownloadLinks {
  exeUrl: string | null
  apkUrl: string | null
  desktopVersion: string | null
  mobileVersion: string | null
}

/** 拉取最新安装包直链。网络/解析失败返回全 null（不抛异常，UI 降级隐藏）。 */
export async function fetchDownloadLinks(): Promise<DownloadLinks> {
  const result: DownloadLinks = {
    exeUrl: null,
    apkUrl: null,
    desktopVersion: null,
    mobileVersion: null,
  }
  try {
    // 优先桌面清单（已带顶层 apkUrl，一次请求拿齐 exe + apk）。
    const desktop = await fetch(`${BASE}update.json`)
      .then((r) => (r.ok ? r.json() : null))
      .catch(() => null)
    if (desktop && desktop.platforms && desktop.platforms['windows-x86_64']) {
      result.exeUrl = desktop.platforms['windows-x86_64'].url ?? null
      result.desktopVersion = desktop.version ?? null
    }
    if (desktop && desktop.apkUrl) {
      result.apkUrl = desktop.apkUrl
      result.mobileVersion = desktop.version ?? null
    }
    // 兜底：桌面清单无 apkUrl 时（旧版 update.json）再拉移动清单。
    if (!result.apkUrl) {
      const mobile = await fetch(`${BASE}mobile.json`)
        .then((r) => (r.ok ? r.json() : null))
        .catch(() => null)
      if (mobile && mobile.apkUrl) {
        result.apkUrl = mobile.apkUrl
        result.mobileVersion = mobile.version ?? null
      }
    }
  } catch {
    // 静默降级：下载区不展示
  }
  return result
}

export function useDownloadLinks() {
  const links = ref<DownloadLinks>({
    exeUrl: null,
    apkUrl: null,
    desktopVersion: null,
    mobileVersion: null,
  })
  const loading = ref(false)

  async function load() {
    loading.value = true
    try {
      links.value = await fetchDownloadLinks()
    } finally {
      loading.value = false
    }
  }

  return { links, loading, load }
}
