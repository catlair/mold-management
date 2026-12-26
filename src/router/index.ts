import { createRouter, createWebHistory } from 'vue-router'

const router = createRouter({
  history: createWebHistory(),
  routes: [
    {
      path: '/',
      redirect: '/screw-spec'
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
    },
    {
      path: '/pack-label',
      name: 'PackLabel',
      component: () => import('../views/PackLabel.vue')
    }
  ]
})

// 纯本地应用：无登录门禁，所有页面直接可达。
export default router
