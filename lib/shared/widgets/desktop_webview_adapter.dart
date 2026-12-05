import 'dart:convert';

/// 桌面模式 WebView 的排版适配模式。
enum DesktopWebViewLayoutMode {
  /// 客户端注入响应式 CSS 与抽屉菜单脚本，适配手机竖屏/窄屏阅读与操作。
  mobileAdapted,

  /// 还原 PC 原版固定宽视口并开启缩放概览，用于复杂表格或特殊页面兜底。
  desktopOverview,
}

/// 生成用于桌面模式 WebView 的客户端注入脚本（幂等）。
///
/// 针对学校二课平台等强制桌面 UA 才能进入、但原生只有 PC Layui 布局的站点，
/// 在不改桌面 UA 与 Cookie 会话的前提下，由客户端注入抽屉式侧边栏、可横向滑动顶部菜单、
/// 表格横向滚动容器、移动端表单堆叠与弹窗尺寸夹紧逻辑；同时递归适配同源 iframe。
String buildDesktopWebViewAdapterScript({
  required DesktopWebViewLayoutMode mode,
}) {
  final modeArg = jsonEncode(mode.name);
  return '''
(function() {
  var cssText = $_desktopWebViewMobileCssLiteral;

  function setViewport(doc, content) {
    if (!doc || !doc.head) return;
    var meta = doc.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = doc.createElement('meta');
      meta.setAttribute('name', 'viewport');
      doc.head.appendChild(meta);
    }
    if (meta.getAttribute('content') !== content) {
      meta.setAttribute('content', content);
    }
  }

  function safeContentDocument(iframe) {
    try {
      return iframe.contentDocument ||
          (iframe.contentWindow && iframe.contentWindow.document) ||
          null;
    } catch (_) {
      return null;
    }
  }

  function removeAdaptation(doc, isTop) {
    if (!doc || !doc.documentElement) return;
    doc.documentElement.classList.remove(
      'jxuc-mobile-adapt',
      'jxuc-layui-shell',
      'jxuc-drawer-open'
    );
    var style = doc.getElementById('jxuc-desktop-mobile-css');
    if (style && style.parentNode) {
      style.parentNode.removeChild(style);
    }
    if (isTop) {
      var toggleBtn = doc.getElementById('jxuc-menu-toggle');
      if (toggleBtn) toggleBtn.style.display = 'none';
      var backdrop = doc.getElementById('jxuc-drawer-backdrop');
      if (backdrop) backdrop.style.display = 'none';
      setViewport(
        doc,
        'width=1200, user-scalable=yes, minimum-scale=0.2, maximum-scale=3.0'
      );
    }
    var iframes = doc.querySelectorAll('iframe');
    for (var i = 0; i < iframes.length; i++) {
      var childDoc = safeContentDocument(iframes[i]);
      if (childDoc) removeAdaptation(childDoc, false);
    }
  }

  function ensureStyle(doc) {
    if (!doc || !doc.head) return;
    var style = doc.getElementById('jxuc-desktop-mobile-css');
    if (!style) {
      style = doc.createElement('style');
      style.id = 'jxuc-desktop-mobile-css';
      style.type = 'text/css';
      style.textContent = cssText;
      doc.head.appendChild(style);
    } else if (style.textContent !== cssText) {
      style.textContent = cssText;
    }
  }

  function markOriginalToggle(doc) {
    var topMenu = doc.getElementById('__topMenu');
    if (!topMenu) return;
    var items = topMenu.children;
    for (var i = 0; i < items.length; i++) {
      var li = items[i];
      if (
        li.querySelector('.layui-icon-shrink-right, .layui-icon-spread-left')
      ) {
        li.classList.add('jxuc-orig-toggle');
      }
    }
  }

  function wrapStandaloneTables(doc) {
    var tables = doc.querySelectorAll('table.layui-table');
    for (var i = 0; i < tables.length; i++) {
      var table = tables[i];
      if (
        !table.parentNode ||
        table.closest('.layui-table-box') ||
        table.closest('.jxuc-table-scroll')
      ) {
        continue;
      }
      var wrapper = doc.createElement('div');
      wrapper.className = 'jxuc-table-scroll';
      table.parentNode.insertBefore(wrapper, table);
      wrapper.appendChild(table);
    }
  }

  function clampLayers(doc) {
    var win = doc.defaultView || window;
    var vw = win.innerWidth || (doc.documentElement && doc.documentElement.clientWidth) || 0;
    var vh = win.innerHeight || (doc.documentElement && doc.documentElement.clientHeight) || 0;
    if (!vw || vw > 820) return;
    var layers = doc.querySelectorAll('.layui-layer:not(.layui-layer-tips)');
    for (var i = 0; i < layers.length; i++) {
      var el = layers[i];
      var rect = el.getBoundingClientRect();
      var maxW = Math.max(240, vw - 16);
      var currentW = rect.width || el.offsetWidth || maxW;
      var targetW = Math.min(currentW, maxW);
      if (currentW > maxW || rect.left < 4 || rect.right > vw - 4) {
        el.style.width = targetW + 'px';
        el.style.left = Math.max(8, Math.floor((vw - targetW) / 2)) + 'px';
      }

      if (vh > 0) {
        var maxH = Math.max(200, vh - 24);
        var currentH = rect.height || el.offsetHeight || maxH;
        var targetH = Math.min(currentH, maxH);
        if (currentH > maxH || rect.top < 4 || rect.bottom > vh - 4) {
          el.style.height = targetH + 'px';
          var top = Math.max(8, Math.floor((vh - targetH) / 2));
          el.style.top = top + 'px';
          var content = el.querySelector('.layui-layer-content');
          if (content) {
            var title = el.querySelector('.layui-layer-title');
            var btn = el.querySelector('.layui-layer-btn');
            var titleH = title ? title.offsetHeight : 0;
            var btnH = btn ? btn.offsetHeight : 0;
            content.style.height = Math.max(120, targetH - titleH - btnH) + 'px';
            content.style.overflow = 'auto';
          }
        }
      }
    }
  }

  function setupShell(doc) {
    var layout = doc.querySelector('.layui-layout-admin');
    var mainIframe = doc.getElementById('__mainContentIFrame');
    if (!layout || !mainIframe) return;

    doc.documentElement.classList.add('jxuc-layui-shell');

    var header = doc.querySelector('.layui-layout-admin .layui-header');
    if (header) {
      var toggleBtn = doc.getElementById('jxuc-menu-toggle');
      if (!toggleBtn) {
        toggleBtn = doc.createElement('button');
        toggleBtn.id = 'jxuc-menu-toggle';
        toggleBtn.type = 'button';
        toggleBtn.setAttribute('aria-label', '展开或收起菜单');
        toggleBtn.textContent = '\u2630';
        toggleBtn.addEventListener('click', function(e) {
          e.preventDefault();
          e.stopPropagation();
          doc.documentElement.classList.toggle('jxuc-drawer-open');
        });
        header.insertBefore(toggleBtn, header.firstChild);
      } else {
        toggleBtn.style.display = '';
      }
    }

    if (doc.body) {
      var backdrop = doc.getElementById('jxuc-drawer-backdrop');
      if (!backdrop) {
        backdrop = doc.createElement('div');
        backdrop.id = 'jxuc-drawer-backdrop';
        backdrop.addEventListener('click', function() {
          doc.documentElement.classList.remove('jxuc-drawer-open');
        });
        doc.body.appendChild(backdrop);
      } else {
        backdrop.style.display = '';
      }
    }

    markOriginalToggle(doc);

    var leftMenu = doc.getElementById('__leftMenu');
    if (leftMenu && !leftMenu.__jxucBound) {
      leftMenu.__jxucBound = true;
      var closeDrawerAndTips = function() {
        doc.documentElement.classList.remove('jxuc-drawer-open');
        var win = doc.defaultView || window;
        try {
          if (win.layer && typeof win.layer.closeAll === 'function') {
            win.layer.closeAll('tips');
          }
        } catch (_) {}
      };
      leftMenu.addEventListener('click', function(e) {
        var target = e.target;
        if (!target || !target.closest) return;
        var dd = target.closest('dd');
        var li = target.closest('li.layui-nav-item');
        if (dd) {
          closeDrawerAndTips();
          return;
        }
        if (li) {
          var isAllMenu =
            li === leftMenu.firstElementChild ||
            li.textContent.indexOf('全部菜单') !== -1;
          var hasChild = !!li.querySelector('dl.layui-nav-child');
          if (isAllMenu || !hasChild) {
            closeDrawerAndTips();
          }
        }
      });
    }

    var topMenu = doc.getElementById('__topMenu');
    if (topMenu && !topMenu.__jxucBound) {
      topMenu.__jxucBound = true;
      topMenu.addEventListener('click', function(e) {
        var win = doc.defaultView || window;
        if (win.innerWidth > 820) return;
        var target = e.target;
        if (!target || !target.closest) return;
        var li = target.closest('li.layui-nav-item');
        if (!li || li.classList.contains('jxuc-orig-toggle')) return;
        doc.documentElement.classList.add('jxuc-drawer-open');
      });
    }

    var win = doc.defaultView || window;
    if (win.menuUtils && !win.menuUtils.__jxucHooked) {
      win.menuUtils.__jxucHooked = true;
      if (typeof win.menuUtils.gotoMenu === 'function') {
        var origGotoMenu = win.menuUtils.gotoMenu;
        win.menuUtils.gotoMenu = function() {
          doc.documentElement.classList.remove('jxuc-drawer-open');
          return origGotoMenu.apply(this, arguments);
        };
      }
      if (typeof win.menuUtils._switchMenu === 'function') {
        var origSwitchMenu = win.menuUtils._switchMenu;
        win.menuUtils._switchMenu = function() {
          if (
            win.innerWidth <= 820 &&
            window.__jxucDesktopLayoutMode === 'mobileAdapted'
          ) {
            win.menuUtils._hideLeft = false;
            return;
          }
          return origSwitchMenu.apply(this, arguments);
        };
      }
    }
  }

  function setupObserver(doc, isTop) {
    if (!doc || !doc.body || doc.__jxucObserver) return;
    var scheduled = false;
    function flush() {
      scheduled = false;
      if (window.__jxucDesktopLayoutMode !== 'mobileAdapted') return;
      if (isTop) {
        setupShell(doc);
        markOriginalToggle(doc);
      }
      wrapStandaloneTables(doc);
      clampLayers(doc);
      bindIframes(doc);
    }
    var observer = new MutationObserver(function() {
      if (scheduled) return;
      scheduled = true;
      setTimeout(flush, 40);
    });
    observer.observe(doc.body, { childList: true, subtree: true });
    doc.__jxucObserver = observer;

    var win = doc.defaultView;
    if (win && !win.__jxucResizeBound) {
      win.__jxucResizeBound = true;
      win.addEventListener('resize', function() {
        if (window.__jxucDesktopLayoutMode === 'mobileAdapted') {
          clampLayers(doc);
        }
      });
    }
  }

  function bindIframes(doc) {
    if (!doc) return;
    var iframes = doc.querySelectorAll('iframe');
    for (var i = 0; i < iframes.length; i++) {
      (function(iframe) {
        if (!iframe.__jxucBound) {
          iframe.__jxucBound = true;
          iframe.addEventListener('load', function() {
            if (window.__jxucDesktopLayoutMode !== 'mobileAdapted') return;
            var childDoc = safeContentDocument(iframe);
            if (childDoc) adaptDocument(childDoc, false);
          });
        }
        var childDoc = safeContentDocument(iframe);
        if (
          childDoc &&
          (childDoc.readyState === 'interactive' ||
            childDoc.readyState === 'complete')
        ) {
          adaptDocument(childDoc, false);
        }
      })(iframes[i]);
    }
  }

  function adaptDocument(doc, isTop) {
    if (!doc || !doc.documentElement || !doc.head) return;
    doc.documentElement.classList.add('jxuc-mobile-adapt');
    setViewport(
      doc,
      'width=device-width, initial-scale=1.0, maximum-scale=3.0, user-scalable=yes'
    );
    ensureStyle(doc);
    if (isTop) {
      setupShell(doc);
    }
    wrapStandaloneTables(doc);
    clampLayers(doc);
    bindIframes(doc);
    setupObserver(doc, isTop);
  }

  window.__jxucApplyDesktopAdapter = function(mode) {
    window.__jxucDesktopLayoutMode = mode;
    if (mode === 'desktopOverview') {
      removeAdaptation(document, true);
      return;
    }
    adaptDocument(document, true);
  };

  window.__jxucApplyDesktopAdapter($modeArg);
})();
''';
}

String get _desktopWebViewMobileCssLiteral =>
    jsonEncode(_desktopWebViewMobileCss);

const String _desktopWebViewMobileCss = r'''
#jxuc-menu-toggle, #jxuc-drawer-backdrop {
  display: none;
}

@media (max-width: 820px) {
  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-admin .layui-header {
    display: flex !important;
    align-items: center !important;
    height: 50px !important;
    padding: 0 4px !important;
    overflow: hidden !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-admin .layui-logo {
    display: none !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #jxuc-menu-toggle {
    display: inline-flex !important;
    align-items: center;
    justify-content: center;
    width: 40px;
    height: 40px;
    flex-shrink: 0;
    border: 0;
    background: transparent;
    color: #ffffff;
    font-size: 20px;
    border-radius: 8px;
    cursor: pointer;
    -webkit-tap-highlight-color: transparent;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #__topMenu {
    position: static !important;
    left: auto !important;
    flex: 1 1 auto !important;
    min-width: 0 !important;
    display: flex !important;
    flex-wrap: nowrap !important;
    overflow-x: auto !important;
    overflow-y: hidden !important;
    -webkit-overflow-scrolling: touch;
    scrollbar-width: none;
    height: 50px !important;
    padding: 0 !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #__topMenu::-webkit-scrollbar {
    display: none;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #__topMenu > .jxuc-orig-toggle {
    display: none !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #__topMenu > .layui-nav-item {
    flex: 0 0 auto !important;
    line-height: 50px !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #__topMenu > .layui-nav-item > a {
    padding: 0 10px !important;
    font-size: 14px !important;
    white-space: nowrap !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-admin .layui-layout-right {
    position: static !important;
    right: auto !important;
    flex-shrink: 0 !important;
    padding: 0 !important;
    height: 50px !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-right > .layui-nav-item {
    line-height: 50px !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-right > .layui-nav-item > a {
    padding: 0 10px !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-admin .layui-side {
    position: fixed !important;
    top: 50px !important;
    bottom: 0 !important;
    left: 0 !important;
    width: 248px !important;
    max-width: 82vw !important;
    z-index: 10002 !important;
    transform: translateX(-105%) !important;
    transition: transform 0.22s ease !important;
    box-shadow: 4px 0 24px rgba(0, 0, 0, 0.35) !important;
    overflow-x: hidden !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell.jxuc-drawer-open .layui-layout-admin .layui-side {
    transform: translateX(0) !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-side .layui-side-scroll {
    width: 100% !important;
    overflow-y: auto !important;
    overflow-x: hidden !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-side .layui-nav-tree {
    width: 100% !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-side .menu-span {
    display: inline !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-side #__leftMenu .layui-nav-more {
    display: inline-block !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-admin .layui-body {
    position: fixed !important;
    left: 0 !important;
    right: 0 !important;
    top: 50px !important;
    bottom: 0 !important;
    width: 100% !important;
    z-index: 1 !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-admin .layui-body > div {
    padding: 0 !important;
    height: 100% !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .win-act-area {
    display: none !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layer-tips {
    display: none !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell #jxuc-drawer-backdrop {
    display: none;
    position: fixed;
    top: 50px;
    left: 0;
    right: 0;
    bottom: 0;
    background: rgba(0, 0, 0, 0.42);
    z-index: 10001;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell.jxuc-drawer-open #jxuc-drawer-backdrop {
    display: block !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .all-menu-panel {
    width: auto !important;
    max-width: 92vw !important;
    padding: 12px !important;
    box-sizing: border-box !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .all-menu-item {
    float: none !important;
    width: 100% !important;
    padding: 12px 0 0 0 !important;
  }

  html.jxuc-mobile-adapt.jxuc-layui-shell .all-menu-sub-item {
    width: 100% !important;
    height: auto !important;
    line-height: 28px !important;
  }

  html.jxuc-mobile-adapt,
  html.jxuc-mobile-adapt body {
    max-width: 100vw;
    overflow-x: auto;
    -webkit-text-size-adjust: 100%;
  }

  html.jxuc-mobile-adapt .layui-fluid {
    padding: 10px !important;
  }

  html.jxuc-mobile-adapt .layui-card-header {
    height: auto !important;
    min-height: 42px;
    line-height: 1.5 !important;
    padding: 10px 12px !important;
  }

  html.jxuc-mobile-adapt .layui-card-body {
    padding: 10px 12px !important;
    overflow-x: auto;
  }

  html.jxuc-mobile-adapt .layui-table-view {
    max-width: 100% !important;
    overflow-x: auto !important;
    -webkit-overflow-scrolling: touch;
  }

  html.jxuc-mobile-adapt .layui-table-box,
  html.jxuc-mobile-adapt .layui-table-body {
    overflow-x: auto !important;
    -webkit-overflow-scrolling: touch;
  }

  html.jxuc-mobile-adapt .layui-table-tool {
    padding: 8px 10px !important;
    min-height: 44px !important;
  }

  html.jxuc-mobile-adapt .layui-table-tool-temp {
    padding-right: 0 !important;
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  html.jxuc-mobile-adapt .layui-table-tool-self {
    position: static !important;
    margin-top: 6px;
  }

  html.jxuc-mobile-adapt .layui-table-page {
    height: auto !important;
    padding: 6px 8px !important;
    overflow-x: auto !important;
  }

  html.jxuc-mobile-adapt .layui-laypage {
    white-space: nowrap;
  }

  html.jxuc-mobile-adapt .jxuc-table-scroll {
    width: 100%;
    overflow-x: auto;
    -webkit-overflow-scrolling: touch;
  }

  html.jxuc-mobile-adapt .layui-btn-container {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  html.jxuc-mobile-adapt .layui-fixed-bottom-right {
    right: 12px !important;
    bottom: 12px !important;
    width: auto !important;
  }

  html.jxuc-mobile-adapt .layui-layer:not(.layui-layer-tips) {
    max-width: 96vw !important;
    max-height: 92vh !important;
    box-sizing: border-box !important;
  }
}

@media (max-width: 480px) {
  html.jxuc-mobile-adapt.jxuc-layui-shell .layui-layout-right > .layui-nav-item > a > span {
    display: none !important;
  }
}

@media (max-width: 680px) {
  html.jxuc-mobile-adapt .layui-form-item {
    margin-bottom: 12px !important;
  }

  html.jxuc-mobile-adapt .layui-form-label {
    float: none !important;
    display: block !important;
    width: auto !important;
    text-align: left !important;
    padding: 4px 0 !important;
    line-height: 22px !important;
  }

  html.jxuc-mobile-adapt .layui-input-block {
    margin-left: 0 !important;
    min-height: 36px !important;
  }

  html.jxuc-mobile-adapt .layui-form-item .layui-inline {
    display: block !important;
    width: 100% !important;
    margin: 0 0 8px 0 !important;
  }

  html.jxuc-mobile-adapt .layui-form-item .layui-input-inline {
    float: none !important;
    display: block !important;
    width: 100% !important;
    margin: 0 0 8px 0 !important;
  }

  html.jxuc-mobile-adapt .layui-form-pane .layui-form-label {
    width: 100% !important;
    border-radius: 2px 2px 0 0 !important;
  }

  html.jxuc-mobile-adapt .layui-form-pane .layui-input-block {
    margin-left: 0 !important;
  }

  html.jxuc-mobile-adapt .layui-input,
  html.jxuc-mobile-adapt .layui-select,
  html.jxuc-mobile-adapt .layui-textarea,
  html.jxuc-mobile-adapt .layui-form-select {
    max-width: 100% !important;
    box-sizing: border-box !important;
  }

  html.jxuc-mobile-adapt .layui-required {
    position: static !important;
    margin-left: 4px !important;
  }

  html.jxuc-mobile-adapt .layui-form-mid,
  html.jxuc-mobile-adapt .layui-word-aux {
    float: none !important;
    display: block !important;
    margin-left: 0 !important;
    padding: 4px 0 !important;
    line-height: 1.5 !important;
  }
}
''';
