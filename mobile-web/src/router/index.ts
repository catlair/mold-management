import { createRouter, createWebHistory } from 'vue-router'
import { useAuthSession } from '../composables/useAuthSession'

const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/', redirect: (to) => ({ path: '/home', query: to.query }) },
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
    { path: '/orders', name: 'Orders', component: () => import('../views/Orders.vue') },
    { path: '/order/new', name: 'OrderForm', component: () => import('../views/OrderForm.vue') },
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

// 登录守卫：首次导航时等待会话恢复（init 内部有 5s 超时兜底，不会无限阻塞）。
// - 未登录且未选择“先不登录”→ 引导到 /login（离线也可用，Login 页有跳过入口）；
// - 已登录访问 /login → 回首页；
// - init 网络失败 → 无法确认登录状态，放行按离线模式浏览。
router.beforeEach(async (to) => {
  const auth = useAuthSession()
  await auth.init()
  if (to.path === '/login') {
    // 已登录访问 /login：丢弃 query（可能含 ?u=&p= 明文凭据）回首页
    return auth.loggedIn.value ? { path: '/home' } : true
  }
  if (auth.loggedIn.value || auth.skipped.value) {
    // 已登录（或已跳过）时清掉地址栏里的 ?u=&p= 明文凭据残留
    if (to.query.u !== undefined || to.query.p !== undefined) {
      const { u: _u, p: _p, ...rest } = to.query
      return { path: to.path, query: rest }
    }
    return true
  }
  // 未登录 → 引导登录；保留 query（支持 ?u=&p= 自动登录）
  return auth.isConfirmedLoggedOut() ? { path: '/login', query: to.query } : true
})

export default router
