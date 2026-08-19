<template>
  <div>
    <div class="tab-header">
      <t-button theme="primary" size="small" @click="$emit('add')">{{ addLabel }}</t-button>
    </div>
    <t-table :data="paginatedData" bordered style="width: 100%">
      <slot />
    </t-table>
    <t-pagination
      v-model:current="currentPage"
      v-model:page-size="pageSize"
      :page-size-options="[10, 20, 50]"
      :total="data.length"
      size="small"
      style="margin-top: 12px; justify-content: flex-end;"
    />
  </div>
</template>

<script setup lang="ts">
import { ref, computed, watch } from 'vue'

const props = defineProps<{
  data: any[]
  addLabel?: string
}>()

defineEmits<{ add: [] }>()

const currentPage = ref(1)
const pageSize = ref(10)

const paginatedData = computed(() => {
  const start = (currentPage.value - 1) * pageSize.value
  return props.data.slice(start, start + pageSize.value)
})

watch(() => props.data, () => { currentPage.value = 1 })
</script>
