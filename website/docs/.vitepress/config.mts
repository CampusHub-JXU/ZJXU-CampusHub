import { defineConfig } from 'vitepress'

const zhSidebar = [
  {
    text: '安装指南',
    items: [
      { text: 'Android 安装与保活', link: '/guide/android' },
      { text: 'iOS 自签与续签', link: '/guide/ios' }
    ]
  },
  {
    text: '常见问题',
    items: [
      { text: '校园网络与教务登录', link: '/faq/network' },
      { text: '功能说明与故障排查', link: '/faq/features' }
    ]
  }
]

const enSidebar = [
  {
    text: 'Installation',
    items: [
      { text: 'Android Guide', link: '/en/guide/android' },
      { text: 'iOS Sideloading', link: '/en/guide/ios' }
    ]
  },
  {
    text: 'FAQ',
    items: [
      { text: 'Network & Login', link: '/en/faq/network' },
      { text: 'Features & Troubleshooting', link: '/en/faq/features' }
    ]
  }
]

export default defineConfig({
  base: '/ZJXU-CampusHub/docs/',
  cleanUrls: true,
  title: 'CampusHub · 嘉兴大学',
  description: 'CampusHub · 嘉兴大学帮助与常见问题',
  locales: {
    root: {
      label: '简体中文',
      lang: 'zh-CN',
      title: 'CampusHub · 嘉兴大学',
      description: 'CampusHub · 嘉兴大学帮助与常见问题',
      themeConfig: {
        nav: [
          { text: '下载入口', link: '../' },
          {
            text: '安装指南',
            items: [
              { text: 'Android', link: '/guide/android' },
              { text: 'iOS', link: '/guide/ios' }
            ]
          },
          {
            text: '常见问题',
            items: [
              { text: '网络与登录', link: '/faq/network' },
              { text: '功能说明', link: '/faq/features' }
            ]
          },
          {
            text: 'GitHub',
            link: 'https://github.com/CampusHub-JXU/ZJXU-CampusHub'
          }
        ],
        sidebar: zhSidebar
      }
    },
    en: {
      label: 'English',
      lang: 'en-US',
      link: '/en/',
      title: 'CampusHub · Jiaxing University',
      description: 'CampusHub · Jiaxing University help and FAQ',
      themeConfig: {
        nav: [
          { text: 'Download Portal', link: '../' },
          {
            text: 'Installation',
            items: [
              { text: 'Android', link: '/en/guide/android' },
              { text: 'iOS', link: '/en/guide/ios' }
            ]
          },
          {
            text: 'FAQ',
            items: [
              { text: 'Network and login', link: '/en/faq/network' },
              { text: 'Features', link: '/en/faq/features' }
            ]
          },
          {
            text: 'GitHub',
            link: 'https://github.com/CampusHub-JXU/ZJXU-CampusHub'
          }
        ],
        sidebar: enSidebar
      }
    }
  },
  themeConfig: {
    logo: 'https://campushub-jxu.github.io/ZJXU-CampusHub/ios/icon.png',
    siteTitle: false,
    search: {
      provider: 'local',
      options: {
        locales: {
          root: {
            translations: {
              button: {
                buttonText: '搜索',
                buttonAriaLabel: '搜索'
              },
              modal: {
                displayDetails: '显示详细结果',
                resetButtonTitle: '清除搜索',
                backButtonTitle: '关闭搜索',
                noResultsText: '没有找到结果',
                footer: {
                  selectText: '选择',
                  selectKeyAriaLabel: '回车',
                  navigateText: '导航',
                  navigateUpKeyAriaLabel: '向上',
                  navigateDownKeyAriaLabel: '向下',
                  closeText: '关闭',
                  closeKeyAriaLabel: 'Esc'
                }
              }
            }
          }
        }
      }
    },
    socialLinks: [
      {
        icon: 'github',
        link: 'https://github.com/CampusHub-JXU/ZJXU-CampusHub'
      }
    ],
    outline: {
      label: '本页内容'
    },
    docFooter: {
      prev: '上一页',
      next: '下一页'
    },
    lastUpdated: {
      text: '最后更新'
    }
  }
})
