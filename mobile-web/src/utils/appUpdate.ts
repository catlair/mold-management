// 应用内检查更新（仅 Tauri 壳内使用）：读取 mold-updates 桶的 tauri-mobile.json 版本清单，
// 与构建期注入的 __APP_VERSION__ 比对；有新版则经 opener 插件拉起系统浏览器下载 APK。
// Android 侧载无法静默替换安装（系统限制），标准流程为「下载完成 → 用户点开安装」。
import { openUrl } from '@tauri-apps/plugin-opener'

// 版本清单经 CF Worker 反代（/updates/* 对 json 每次回源，保证发布立即可见）。
// 清单由 scripts/publish-mobile-tauri.ps1 随 APK 一并上传。
const UPDATE_MANIFEST_URL = 'https://cy.thefish.icu/updates/tauri-mobile.json'

export interface RemoteUpdate {
  version: string
  apkUrl: string
  notes?: string
}

/** 拉取远端版本清单；清单缺失/格式异常返回 null（无可用更新通道），网络失败抛错。 */
export async function fetchRemoteUpdate(): Promise<RemoteUpdate | null> {
  const resp = await fetch(UPDATE_MANIFEST_URL, { cache: 'no-store' })
  if (!resp.ok) throw new Error(`更新服务不可用（HTTP ${resp.status}）`)
  const j = (await resp.json()) as Partial<RemoteUpdate> | null
  if (!j || typeof j.version !== 'string' || typeof j.apkUrl !== 'string') return null
  return { version: j.version, apkUrl: j.apkUrl, notes: j.notes }
}

/** 三段数字版本比较：远端是否新于本地。 */
export function isNewerVersion(remote: string, local: string): boolean {
  const a = remote.split('.').map((n) => Number.parseInt(n, 10) || 0)
  const b = local.split('.').map((n) => Number.parseInt(n, 10) || 0)
  for (let i = 0; i < 3; i++) {
    if (a[i] !== b[i]) return (a[i] ?? 0) > (b[i] ?? 0)
  }
  return false
}

/** 拉起系统浏览器下载新 APK（返回后由用户在通知栏/下载管理中点开安装）。 */
export async function downloadUpdate(u: RemoteUpdate): Promise<void> {
  await openUrl(u.apkUrl)
}
