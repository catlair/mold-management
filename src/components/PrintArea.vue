<template>
  <Teleport to="body">
    <div
      v-if="paginatedPages.length && currentPageKey === pageKey"
      class="print-area"
      :class="[
        settings.portrait ? 'is-portrait' : 'is-landscape',
        `print-style-${settings.styleId}`,
        { 'has-striped-rows': settings.striped },
      ]"
      :style="{
        '--print-font-family': settings.fontFamily,
        '--print-font-size': `${settings.fontSize}pt`,
        '--print-stripe-color': settings.stripeColor,
      }"
      aria-hidden="true"
    >
      <div v-for="(page, index) in paginatedPages" :key="index" class="print-page">
        <table class="print-table">
          <colgroup>
            <col v-for="column in enabledColumns" :key="column.field" :style="{ width: column.width || 'auto' }" />
          </colgroup>
          <thead>
            <tr>
              <th v-for="column in enabledColumns" :key="column.field">{{ column.shortLabel }}</th>
            </tr>
          </thead>
          <tbody>
            <template v-if="page.groups && page.groups.length">
              <template v-for="(group, gIndex) in page.groups" :key="`group-${index}-${gIndex}`">
                <tr class="print-group-header">
                  <td :colspan="enabledColumns.length" class="align-center">
                    <span class="pg-customer">客户：{{ group.customer }}</span>
                    <span class="pg-count">共 {{ group.rows.length }} 条</span>
                  </td>
                </tr>
                <template
                  v-for="(row, rowIndex) in group.rows"
                  :key="row.id ? `${row.id}-${rowIndex}` : `${index}-${gIndex}-${rowIndex}`"
                >
                  <tr v-if="row._printSubRow" class="print-data-row print-sub-row">
                    <td :colspan="enabledColumns.length" class="align-left" v-html="printCustomerSubRowHtml(row)"></td>
                  </tr>
                  <tr
                    v-else
                    class="print-data-row"
                    :class="{ 'is-stripe-row': (page.startRowIndex + groupOffsets(page)[gIndex] + rowIndex) % 2 === 1 }"
                  >
                    <td
                      v-for="column in enabledColumns"
                      :key="column.field"
                      :class="[`align-${column.align || 'center'}`, { 'is-numeric': column.numeric }]"
                      v-html="printCellHtml(row, column)"
                    ></td>
                  </tr>
                </template>
              </template>
            </template>
            <template v-else>
              <template
                v-for="(row, rowIndex) in page.rows"
                :key="row.id ? `${row.id}-${rowIndex}` : `${index}-${rowIndex}`"
              >
                <tr v-if="row._printSubRow" class="print-sub-row">
                  <td :colspan="enabledColumns.length" class="align-left" v-html="printCustomerSubRowHtml(row)"></td>
                </tr>
                <tr
                  v-else
                  class="print-data-row"
                  :class="{ 'is-stripe-row': (page.startRowIndex + rowIndex) % 2 === 1 }"
                >
                  <td
                    v-for="column in enabledColumns"
                    :key="column.field"
                    :class="[`align-${column.align || 'center'}`, { 'is-numeric': column.numeric }]"
                    v-html="printCellHtml(row, column)"
                  ></td>
                </tr>
              </template>
            </template>
            <tr
              v-for="fillerIndex in page.fillerRows"
              :key="`filler-${index}-${fillerIndex}`"
              class="print-filler-row"
              :class="{ 'is-stripe-row': (page.startRowIndex + page.rows.length + fillerIndex - 1) % 2 === 1 }"
              :style="{ height: `${page.fillerRowHeightMm}mm` }"
              aria-hidden="true"
            >
              <td
                v-for="column in enabledColumns"
                :key="column.field"
                :style="{ height: `${page.fillerRowHeightMm}mm` }"
              ><span class="print-filler-cell">&nbsp;</span></td>
            </tr>
          </tbody>
        </table>
        <footer class="print-footer">
          <span>第 {{ index + 1 }} 页 / 共 {{ paginatedPages.length }} 页</span>
          <span>{{ printTime }}</span>
        </footer>
      </div>
    </div>
  </Teleport>
</template>

<script setup lang="ts">
import type { PrintColumn } from '../config/printColumns'
import type { PrintPageData } from '../composables/usePrint'
import type { PrintPageSettings } from '../composables/usePrintSettings'
import { printCellHtml, printCustomerSubRowHtml } from '../utils/printCellHtml'

defineProps<{
  pageKey: string
  currentPageKey: string
  rows: any[]
  title: string
  printTime: string
  settings: PrintPageSettings
  enabledColumns: PrintColumn[]
  paginatedPages: PrintPageData[]
}>()

/** 每页各组的数据行起始偏移（用于斑马纹跨组连续着色） */
function groupOffsets(page: PrintPageData): number[] {
  const offsets: number[] = []
  let acc = 0
  for (const group of page.groups ?? []) {
    offsets.push(acc)
    acc += group.rows.length
  }
  return offsets
}
</script>
