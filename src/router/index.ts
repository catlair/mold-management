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

// 路由权限（暂不做页面级拦截，采用最轻量方案）：
// 未登录时可访问所有业务页面（本地数据为主），仅在触达云端同步功能时提示登录。
// 这里仅处理一个特例：已登录用户访问 /login 时直接回到首页，避免重复登录。
router.beforeEach(async (to) => {
  const { loggedIn, init } = useAuthSession()
  await init()
  if (to.path === '/login' && loggedIn.value) {
    return { path: '/' }
  }
  return true
})

export default router
