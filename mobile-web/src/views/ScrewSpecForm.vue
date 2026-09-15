<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LoadingIcon, ChevronDownIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webGetById, webAdd, webUpdate, webDelete, webLogOperation } from '../api/crud'
import { loadIdMap } from '../api/outbox'
import { normalizeSearchText } from '../utils/searchNormalize'
import AppNavBar from '../components/AppNavBar.vue'
import AppField from '../components/AppField.vue'
import AppButton from '../components/AppButton.vue'
import SpecField from '../components/SpecField.vue'

const route = useRoute()
const router = useRouter()
let editId = route.query.id ? String(route.query.id) : ''
const isEdit = !!editId
// 编辑模式读取原记录失败（或记录已不存在）：禁止保存，避免全空表单覆盖/新建出脏行
const editLoadFailed = ref(false)

const form = ref({
  name: '',
  headType: '',
  threadType: '',
  headSize: '',
  headHeight: '',
  length: '',
  threadDiameter: '',
  shankLength: '',
  wireMaterial: '',
  plating: '',
  customer: '',
  externalId: '',
  customerInventoryCode: '',
  remark: '',
})

const rows = ref<any[]>([])
const submitting = ref(false)

// 关联冲头 / 牙板（多选）：保存时与 base 差量增删关联行（正向关联：螺丝 → 冲头/牙板）。
// 复用主表 punch/die 列的跨端语义：「无」= 无需冲头/牙板（与其他选中项互斥），空 = 未选择。
const NONE_OPTION = '无'
// 冲头/牙板同名很常见（如 4 个 JMP M40 坯料规格不同），选项补充 坯料规格/材质、机型/线径 用于区分，
// 搜索也覆盖这些辅助字段并走分隔符归一化（14*15 可命中 14×15）
const punchOptions = ref<{ label: string; value: string; spec: string; material: string; search: string }[]>([])
const dieOptions = ref<{ label: string; value: string; machineType: string; wireDiameter: string; search: string }[]>([])
const relPunchIds = ref<string[]>([])
const relDieIds = ref<string[]>([])
let basePunchRels: { id: string; punchId: string }[] = []
let baseDieRels: { id: string; dieId: string }[] = []

/** 「无」与具体冲头/牙板互斥：最后选中无则只保留无，选择具体项则自动移除无。 */
function handleNoneSelection(field: 'punch' | 'die', value: unknown) {
  const values = Array.isArray(value) ? value.map(String) : []
  const last = values[values.length - 1]
  const next = last === NONE_OPTION ? [NONE_OPTION] : values.filter((v) => v !== NONE_OPTION)
  if (field === 'punch') relPunchIds.value = next
  else relDieIds.value = next
}

const headTypeOptions = computed(() => collectOptions('headType'))
const threadTypeOptions = computed(() => collectOptions('threadType'))
const wireMaterialOptions = computed(() => collectOptions('wireMaterial'))
const platingOptions = computed(() => collectOptions('plating'))
const customerOptions = computed(() => collectOptions('customer'))

function collectOptions(field: string): string[] {
  const set = new Set<string>()
  for (const r of rows.value) {
    const v = r[field]
    if (v) set.add(String(v))
  }
  return [...set]
}

function auxSearch(fields: unknown[]): string {
  return normalizeSearchText(
    fields
      .filter((v) => v !== undefined && v !== null && String(v).trim() !== '')
      .map((v) => String(v))
      .join(' '),
  )
}

/** 关联下拉自定义过滤：搜索词与候选文本两侧归一化，覆盖名称与辅助字段。 */
function makeAuxFilter(options: () => { value: string; search: string }[]) {
  return (search: string, option: { value: unknown }): boolean => {
    const k = normalizeSearchText(search.trim())
    if (!k) return true
    const hit = options().find((o) => o.value === String(option.value))
    return !!hit?.search.includes(k)
  }
}

const filterPunch = makeAuxFilter(() => punchOptions.value)
const filterDie = makeAuxFilter(() => dieOptions.value)

// 触屏上 TDesign 的箭头图标无独立点击处理，点击箭头无法收起已展开的下拉。
// 改为受控弹出：箭头用自定义图标自行切换（click.stop 防止内部逻辑重复翻转），
// 点输入区展开 / 点外部收起仍由 TDesign 处理。
const punchOpen = ref(false)
const dieOpen = ref(false)

async function loadData() {
  try {
    const [rowsAll, punches, dies, punchRels, dieRels] = await Promise.all([
      webGetAll('螺丝规格表'),
      webGetAll('冲头信息表'),
      webGetAll('牙板信息表'),
      webGetAll('冲头-螺丝规格关联'),
      webGetAll('牙板-螺丝规格关联'),
    ])
    rows.value = rowsAll
    punchOptions.value = punches
      .filter((p) => p.name)
      .map((p) => ({
        label: String(p.name),
        value: String(p.id),
        spec: String(p.spec ?? ''),
        material: String(p.material ?? ''),
        search: auxSearch([p.name, p.spec, p.material]),
      }))
      .sort((a, b) => a.label.localeCompare(b.label, 'zh'))
    dieOptions.value = dies
      .filter((d) => d.name)
      .map((d) => ({
        label: String(d.name),
        value: String(d.id),
        machineType: String(d.machineType ?? ''),
        wireDiameter: String(d.wireDiameter ?? ''),
        search: auxSearch([d.name, d.machineType, d.wireDiameter]),
      }))
      .sort((a, b) => a.label.localeCompare(b.label, 'zh'))
    if (isEdit) {
      try {
        let r = await webGetById('螺丝规格表', editId)
        if (!r) {
          // 离线行可能在打开本页期间被同步换发正式 ID：按映射跟进，避免保存落成幽灵行
          const mapped = loadIdMap()[editId]
          if (mapped) {
            editId = mapped
            r = await webGetById('螺丝规格表', editId)
          }
        }
        if (r) {
          for (const key of Object.keys(form.value)) {
            if (r[key] !== undefined && r[key] !== null) (form.value as any)[key] = String(r[key])
          }
          basePunchRels = punchRels
            .filter((rel) => String(rel.screwSpecId) === editId)
            .map((rel) => ({ id: String(rel.id), punchId: String(rel.punchId) }))
          baseDieRels = dieRels
            .filter((rel) => String(rel.screwSpecId) === editId)
            .map((rel) => ({ id: String(rel.id), dieId: String(rel.dieId) }))
          // 回显：主表 punch/die = 「无」→ 只选无需；否则按关联表预填
          relPunchIds.value = String(r.punch ?? '').trim() === NONE_OPTION
            ? [NONE_OPTION]
            : basePunchRels.map((x) => x.punchId)
          relDieIds.value = String(r.die ?? '').trim() === NONE_OPTION
            ? [NONE_OPTION]
            : baseDieRels.map((x) => x.dieId)
        } else {
          editLoadFailed.value = true
          MessagePlugin.warning('未读取到原记录，已禁止保存')
        }
      } catch (e) {
        editLoadFailed.value = true
        console.error('[screw-form] 读取记录失败', e)
        MessagePlugin.warning('读取原记录失败，已禁止保存')
      }
    }
  } catch (e) {
    console.warn('[screw-form] 历史选项加载失败', e)
    if (isEdit) {
      editLoadFailed.value = true
      MessagePlugin.warning('读取原记录失败，已禁止保存')
    }
  }
}

/** 保存主记录后同步关联（与 base 差量增删）；失败不阻塞主记录保存，仅提示。 */
async function syncRelations(rowId: string) {
  if (!rowId) return
  const selPunch = relPunchIds.value.filter((v) => v !== NONE_OPTION)
  const selDie = relDieIds.value.filter((v) => v !== NONE_OPTION)
  let failed = 0
  // 冲头关联
  {
    const selected = new Set(selPunch)
    const base = new Set(basePunchRels.map((x) => x.punchId))
    for (const pid of [...selected].filter((x) => !base.has(x))) {
      try {
        await webAdd('冲头-螺丝规格关联', { punchId: pid, screwSpecId: rowId, isPrimary: 'false', remark: '' })
      } catch {
        failed++
      }
    }
    for (const rel of basePunchRels.filter((x) => !selected.has(x.punchId))) {
      const ok = await webDelete('冲头-螺丝规格关联', rel.id)
      if (!ok) failed++
    }
  }
  // 牙板关联
  {
    const selected = new Set(selDie)
    const base = new Set(baseDieRels.map((x) => x.dieId))
    for (const did of [...selected].filter((x) => !base.has(x))) {
      try {
        await webAdd('牙板-螺丝规格关联', { dieId: did, screwSpecId: rowId, isPrimary: 'false', remark: '' })
      } catch {
        failed++
      }
    }
    for (const rel of baseDieRels.filter((x) => !selected.has(x.dieId))) {
      const ok = await webDelete('牙板-螺丝规格关联', rel.id)
      if (!ok) failed++
    }
  }
  if (failed > 0) MessagePlugin.warning(`冲头/牙板关联有 ${failed} 处保存失败，请稍后重试`)
}

async function onSubmit() {
  if (submitting.value) return
  if (isEdit && editLoadFailed.value) {
    MessagePlugin.error('未读取到原记录，无法保存修改，请返回列表后重试')
    return
  }
  if (!form.value.name.trim()) {
    MessagePlugin.warning('请输入螺丝名称')
    return
  }
  const payload = {
    ...form.value,
    name: form.value.name.trim(),
    // 主表 punch/die 列跨端语义：无=无需冲头/牙板；空=未选择（真源在关联表）
    punch: relPunchIds.value.includes(NONE_OPTION) ? NONE_OPTION : '',
    die: relDieIds.value.includes(NONE_OPTION)
      ? NONE_OPTION
      : (dieOptions.value.find((o) => o.value === relDieIds.value[0])?.label ?? ''),
  }
  submitting.value = true
  try {
    let rowId = editId
    if (isEdit) {
      const upd = await webUpdate('螺丝规格表', editId, payload)
      webLogOperation({ table_name: '螺丝规格表', operation: 'update', record_id: editId, summary: `修改螺丝规格：${payload.name}` }).catch(() => {})
      // 入队(离线/网络故障)时由 crud 统一提示 + 底部横幅告知，不再弹「已保存」以免误导已上云
      if (!(upd as any)?._queued) MessagePlugin.success('已保存')
    } else {
      const created = await webAdd('螺丝规格表', payload)
      rowId = String(created?.id ?? '')
      webLogOperation({ table_name: '螺丝规格表', operation: 'add', record_id: rowId, summary: `新增螺丝规格：${payload.name}` }).catch(() => {})
      if (!(created as any)?._queued) MessagePlugin.success('已创建')
    }
    try {
      await syncRelations(rowId)
    } catch (e) {
      console.warn('[screw-form] 关联同步失败', e)
    }
    router.back()
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '保存失败')
  } finally {
    submitting.value = false
  }
}

onMounted(loadData)
</script>

<template>
  <div class="m-page form-page">
    <AppNavBar :title="isEdit ? '编辑规格' : '新增规格'" show-back />

    <div class="form-page__body">
      <AppField label="螺丝名称" required>
        <SpecField v-model="form.name" placeholder="如 4.2 X 13" />
      </AppField>

      <AppField label="螺丝头型">
        <t-select v-model="form.headType" size="large" filterable creatable clearable placeholder="选择历史头型或输入新头型">
          <t-option v-for="o in headTypeOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="牙型">
        <t-select v-model="form.threadType" size="large" filterable creatable clearable placeholder="选择历史牙型或输入新牙型">
          <t-option v-for="o in threadTypeOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="头/垫片大小" tip="如 9.1~9.3、5.3±0.1">
        <SpecField v-model="form.headSize" placeholder="公差或范围" />
      </AppField>

      <AppField label="头高" tip="如 2.3~2.4、2.3±0.1">
        <SpecField v-model="form.headHeight" placeholder="公差或范围" />
      </AppField>

      <AppField label="长度" tip="如 8±0.5、8-0.5、7.7~8.1">
        <SpecField v-model="form.length" placeholder="公差或范围" />
      </AppField>

      <AppField label="牙径" tip="如 2.5~2.6、4.22-0.18">
        <SpecField v-model="form.threadDiameter" placeholder="公差或范围" />
      </AppField>

      <AppField label="光钉长度" tip="如 11、11±0.1">
        <SpecField v-model="form.shankLength" placeholder="公差或范围" />
      </AppField>

      <AppField label="线材">
        <t-select v-model="form.wireMaterial" size="large" filterable creatable clearable placeholder="选择历史线材或输入新线材">
          <t-option v-for="o in wireMaterialOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="电镀">
        <t-select v-model="form.plating" size="large" filterable creatable clearable placeholder="选择常用电镀或输入新值">
          <t-option v-for="o in platingOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="客户名">
        <t-select v-model="form.customer" size="large" filterable creatable clearable placeholder="选择历史客户或输入新客户">
          <t-option v-for="o in customerOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="外部ID">
        <!-- 外部ID是原文编码（如 123-45），不走规格格式化，普通输入即可 -->
        <t-input v-model="form.externalId" size="large" placeholder="如 A-001" clearable />
      </AppField>

      <AppField label="客户库存码">
        <!-- 客户库存码是原文编码（如 12-34、10x20），不走规格格式化，普通输入即可 -->
        <t-input v-model="form.customerInventoryCode" size="large" placeholder="客户方物料码（选填）" clearable />
      </AppField>

      <AppField label="关联冲头" tip="可多选；同名冲头靠坯料规格区分，支持按规格/材质搜索">
        <t-select
          :model-value="relPunchIds"
          size="large"
          multiple
          filterable
          :filter="filterPunch"
          :popup-visible="punchOpen"
          @popup-visible-change="(v: boolean) => (punchOpen = v)"
          placeholder="选择关联的冲头，或标记无需"
          @change="(v: unknown) => handleNoneSelection('punch', v)"
        >
          <template #suffixIcon>
            <!-- 事件绑在外层 span（HTMLElement）上：tdesign-icons 组件不透传监听，直接绑图标上会失效 -->
            <span class="rel-arrow-wrap" @click.stop="punchOpen = !punchOpen">
              <ChevronDownIcon class="rel-arrow" :class="{ 'rel-arrow--open': punchOpen }" />
            </span>
          </template>
          <t-option label="无需冲头" :value="NONE_OPTION" />
          <t-option v-for="o in punchOptions" :key="o.value" :label="o.label" :value="o.value">
            <div class="rel-opt">
              <span class="rel-opt__name">{{ o.label }}</span>
              <span v-if="o.spec" class="rel-opt__tag rel-opt__tag--brand">{{ o.spec }}</span>
              <span v-if="o.material" class="rel-opt__tag">{{ o.material }}</span>
            </div>
          </t-option>
        </t-select>
      </AppField>

      <AppField label="关联牙板" tip="可多选；同名牙板靠机型/线径区分，支持按机型/线径搜索">
        <t-select
          :model-value="relDieIds"
          size="large"
          multiple
          filterable
          :filter="filterDie"
          :popup-visible="dieOpen"
          @popup-visible-change="(v: boolean) => (dieOpen = v)"
          placeholder="选择关联的牙板，或标记无需"
          @change="(v: unknown) => handleNoneSelection('die', v)"
        >
          <template #suffixIcon>
            <span class="rel-arrow-wrap" @click.stop="dieOpen = !dieOpen">
              <ChevronDownIcon class="rel-arrow" :class="{ 'rel-arrow--open': dieOpen }" />
            </span>
          </template>
          <t-option label="无需牙板" :value="NONE_OPTION" />
          <t-option v-for="o in dieOptions" :key="o.value" :label="o.label" :value="o.value">
            <div class="rel-opt">
              <span class="rel-opt__name">{{ o.label }}</span>
              <span v-if="o.machineType" class="rel-opt__tag rel-opt__tag--brand">{{ o.machineType }}</span>
              <span v-if="o.wireDiameter" class="rel-opt__tag">线径 {{ o.wireDiameter }}</span>
            </div>
          </t-option>
        </t-select>
      </AppField>

      <AppField label="备注">
        <t-textarea v-model="form.remark" :autosize="{ minRows: 2, maxRows: 4 }" placeholder="选填" />
      </AppField>

      <div class="form-page__actions">
        <AppButton variant="outline" @click="router.back()">取消</AppButton>
        <AppButton variant="primary" :disabled="submitting" @click="onSubmit">
          <LoadingIcon v-if="submitting" class="spin" />
          {{ submitting ? '保存中…' : isEdit ? '保存修改' : '创建规格' }}
        </AppButton>
      </div>
    </div>
  </div>
</template>

<style scoped>
/* 关联冲头/牙板下拉选项：名称 + 区分信息标签（坯料规格/材质、机型/线径），帮助分辨同名条目 */
.rel-opt {
  display: flex;
  align-items: center;
  gap: 0.4rem;
  flex-wrap: wrap;
}

.rel-opt__name {
  font-weight: 600;
  color: var(--text-primary);
}

.rel-opt__tag {
  padding: 0.06rem 0.45rem;
  border-radius: 5px;
  font-size: 0.74rem;
  color: var(--text-secondary);
  background: var(--bg);
}

.rel-opt__tag--brand {
  color: var(--brand);
  background: var(--brand-lighter);
  font-weight: 600;
}

/* 可点击的自定义下拉箭头：事件绑在 wrap 上，展开时图标翻转 */
.rel-arrow-wrap {
  display: inline-flex;
  align-items: center;
  padding: 0.3rem;
  cursor: pointer;
}

.rel-arrow {
  font-size: 1.4rem;
  color: var(--text-muted);
  transition: transform 0.15s;
}

.rel-arrow--open {
  transform: rotate(180deg);
}

.form-page__body {
  display: flex;
  flex-direction: column;
  gap: 1.1rem;
  padding: 1.1rem 1rem 2rem;
}

.form-page__actions {
  display: flex;
  gap: 0.8rem;
  margin-top: 0.5rem;
}

.form-page__actions .app-btn {
  flex: 1;
}
</style>
