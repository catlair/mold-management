import { DialogPlugin, Input as TInput } from 'tdesign-vue-next'
import { h, ref } from 'vue'

export interface ConfirmDialogOptions {
  body: string
  header?: string
  theme?: 'warning' | 'info' | 'danger' | 'success'
  confirmText?: string
  cancelText?: string
}

export interface AlertDialogOptions {
  body: string
  header?: string
  theme?: 'warning' | 'info' | 'danger' | 'success'
}

export interface PromptDialogOptions {
  body: string
  header?: string
  placeholder?: string
  confirmText?: string
}

// 确认对话框：点击确认 resolve；关闭（取消按钮 / X / 蒙层 / ESC）reject 原始触发原因字符串。
// 调用方可用 isUserCancellation() 判断是否用户主动取消，或用 'cancel' 精确判断是否点了取消按钮。
export function confirmDialog(options: ConfirmDialogOptions): Promise<void> {
  return new Promise((resolve, reject) => {
    const dialog = DialogPlugin.confirm({
      header: options.header || '提示',
      body: options.body,
      theme: options.theme || 'warning',
      confirmBtn: options.confirmText || '确定',
      cancelBtn: options.cancelText || '取消',
      onConfirm: () => {
        dialog.destroy()
        resolve()
      },
      onClose: (ctx) => {
        dialog.destroy()
        reject(ctx?.trigger ?? 'cancel')
      },
    })
  })
}

// 提示对话框：仅一个确定按钮，任意关闭方式都 resolve。
export function alertDialog(options: AlertDialogOptions): Promise<void> {
  return new Promise((resolve) => {
    const dialog = DialogPlugin.alert({
      header: options.header || '提示',
      body: options.body,
      theme: options.theme || 'info',
      confirmBtn: '确定',
      onConfirm: () => {
        dialog.destroy()
        resolve()
      },
      onClose: () => {
        dialog.destroy()
        resolve()
      },
    })
  })
}

// 输入对话框：返回一个 Promise<string>，取消时 reject 触发原因字符串。
export function promptDialog(options: PromptDialogOptions): Promise<string> {
  return new Promise((resolve, reject) => {
    const inputValue = ref('')
    const dialog = DialogPlugin({
      header: options.header || '输入',
      body: () => h(TInput, {
        modelValue: inputValue.value,
        placeholder: options.placeholder || '',
        onUpdateModelValue: (v: string) => {
          inputValue.value = v
        },
      }),
      confirmBtn: options.confirmText || '确定',
      cancelBtn: '取消',
      onConfirm: () => {
        dialog.destroy()
        resolve(inputValue.value)
      },
      onClose: (ctx) => {
        dialog.destroy()
        reject(ctx?.trigger ?? 'cancel')
      },
    })
  })
}
