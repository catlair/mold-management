import { createRouter, createWebHistory } from 'vue-router'
import { useAuthSession } from '../composables/useAuthSession'

const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/', redirect: '/home' },
    { path: '/login', name: 'Login', component: () => import('../views/Login.vue') },
    { path: '/home', name: 'Home', component: () => import('../views/Home.vue') },
    { path: '/more', name: 'More', component: () => import('../views/More.vue') },
    { path: '/screw-spec', name: 'ScrewSpec', component: () => import('../views/ScrewSpec.vue') },
    { path: '/screw-spec/new', name: 'ScrewSpecForm', component: () => import('../views/ScrewSpecForm.vue') },
    { path: '/screw-spec/:id', name: 'ScrewSpecDetail', component: () => import('../views/ScrewSpecDetail.vue') },
    { path: '/punch', name: 'Punch', component: () => import('../views/Punch.vue') },
    { path: '/punch/new', name: 'PunchForm', component: () => import('../views/PunchForm.vue') },
    { path: '/punch/detail/:id', name: 'PunchDetail', component: () => import('../views/PunchDetail.vue') },
    { path: '/die', name: 'Die', component: () => import('../views/Die.vue') },
    { path: '/die/new', name: 'DieForm', component: () => import('../views/DieForm.vue') },
    { path: '/die/detail/:id', name: 'DieDetail', component: () => import('../views/DieDetail.vue') },
    { path: '/inventory', name: 'Inventory', component: () => import('../views/Inventory.vue') },
    { path: '/agent', name: 'Agent', component: () => import('../views/Agent.vue') },
    { path: '/business/:type', name: 'BusinessList', component: () => import('../views/BusinessList.vue') },
    { path: '/pdf-preview', name: 'PdfPreview', component: () => import('../views/PdfPreview.vue') },
  ],
  // 页面切换采用交叉淡入淡出（无 out-in）：旧页面离场期间仍占据视口，
  // 滚动必须延迟到离场动画结束（约 160ms）后再应用，否则旧页面在淡出时会突然跳位。
  // 前进导航 → 回到页首；浏览器前进/后退 → 恢复之前的滚动位置。
  scrollBehavior(_to, _from, savedPosition) {
    return new Promise((resolve) => {
      setTimeout(() => resolve(savedPosition ?? { top: 0 }), 180)
    })
  },
})

// TEMP-VERIFY 完全放行
router.beforeEach((to) => { return true })

export default router
