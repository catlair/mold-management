import { createRouter, createWebHistory } from 'vue-router'
import { useAuthSession } from '../composables/useAuthSession'

const router = createRouter({
  history: createWebHistory(),
  routes: [
    {
      path: '/',
      redirect: '/screw-spec'
    },
    {
      path: '/login',
      name: 'Login',
      component: () => import('../views/Login.vue')
    },
    {
      path: '/screw-spec',
      name: 'ScrewSpec',
      component: () => import('../views/ScrewSpec.vue')
    },
    {
      path: '/punch',
      name: 'Punch',
      component: () => import('../views/Punch.vue')
    },
    {
      path: '/die',
      name: 'Die',
      component: () => import('../views/Die.vue')
    },
    {
      path: '/belt',
      name: 'Belt',
      component: () => import('../views/Belt.vue')
    },
    {
      path: '/main-mold',
      name: 'MainMold',
      component: () => import('../views/MainMold.vue')
    },
    {
      path: '/scissor',
      name: 'Scissor',
      component: () => import('../views/Scissor.vue')
    },
    {
      path: '/upper-punch',
      name: 'UpperPunch',
      component: () => import('../views/UpperPunch.vue')
    },
    {
      path: '/agent',
      name: 'Agent',
      component: () => import('../views/Agent.vue')
    },
    {
      path: '/configuration-management',
      name: 'ConfigurationManagement',
      component: () => import('../views/PageManagement.vue')
    },
    {
      path: '/page-management',
      redirect: '/configuration-management'
    },
    {
      path: '/profile',
      name: 'Profile',
      component: () => import('../views/Profile.vue')
    },
    {
      path: '/settings',
      name: 'DataBackup',
      component: () => import('../views/DataBackup.vue')
    },
    {
      path: '/operation-log',
      name: 'OperationLog',
      component: () => import('../views/OperationLog.vue')
    },
    {
      path: '/box-label',
      name: 'BoxLabel',
      component: () => import('../views/BoxLabel.vue')
    }
  ]
})

// 路由权限（最轻量方案）：
// 未登录时默认进入登录页；用户可点“先不登录”进入本地模式（本次会话放行）；
// 已登录用户访问 /login 时直接回到首页，避免重复登录。
router.beforeEach(async (to) => {
  const { loggedIn, init, isConfirmedLoggedOut, skipped } = useAuthSession()
  await init()
  if (to.path === '/login') {
    // 已登录还访问登录页 → 回首页
    if (loggedIn.value) return { path: '/' }
    return true
  }
  // 已确认未登录 → 强制进入登录页；若用户已选择跳过则放行
  if (isConfirmedLoggedOut()) {
    if (skipped.value) return true
    return { path: '/login' }
  }
  return true
})

export default router
