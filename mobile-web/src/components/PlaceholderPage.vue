<script setup lang="ts">
import AppNavBar from './AppNavBar.vue'
import AppEmpty from './AppEmpty.vue'

defineProps<{ title: string }>()
</script>

<template>
  <div class="m-page">
    <AppNavBar :title="title" show-back />
    <AppEmpty text="模块建设中，敬请期待" />
  </div>
</template>
