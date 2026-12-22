<script setup lang="ts">
import { computed } from 'vue'
import { buildToleranceDisplay } from '../utils/toleranceDisplay'

// 公差渲染：非对称公差（如 99+0.05/-0.02）渲染为「前缀+名义值+右上上偏差/右下下偏差+后缀」上下结构；
// 对称公差（99±0.5）、单边、范围、普通文本原样显示。
const props = defineProps<{ value: unknown }>()

const view = computed(() => buildToleranceDisplay(props.value))
</script>

<template>
  <span v-if="view.isAsymmetric" class="tol">
    <span v-if="view.prefix" class="tol__affix">{{ view.prefix }}</span>
    <span class="tol__nominal">{{ view.nominal }}</span>
    <span class="tol__devs">
      <span class="tol__dev tol__dev--up">{{ view.upper }}</span>
      <span class="tol__dev tol__dev--down">{{ view.lower }}</span>
    </span>
    <span v-if="view.suffix" class="tol__affix">{{ view.suffix }}</span>
  </span>
  <span v-else>{{ view.fullText }}</span>
</template>

<style scoped>
.tol {
  display: inline-flex;
  align-items: center;
  gap: 0.15rem;
  line-height: 1.15;
  white-space: nowrap;
}

.tol__affix {
  color: var(--text-secondary);
}

.tol__nominal {
  font-weight: 600;
  color: var(--text-primary);
}

.tol__devs {
  display: inline-flex;
  flex-direction: column;
  align-items: flex-start;
  font-size: 0.7em;
  line-height: 1.05;
}

.tol__dev {
  font-weight: 500;
}

.tol__dev--up {
  color: var(--danger);
}

.tol__dev--down {
  color: var(--success);
}
</style>
