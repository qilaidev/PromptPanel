const areas = { general: '通用', keys: '快捷键', sync: '云端同步', backup: '备份与维护', logs: '运行与记录' };
function settingsRow(label, content) {
  return `<div class="setting"><span>${label}</span>${content}</div>`;
}
function choice(label, key, choices) {
  return settingsRow(label, `<div class="choices ${key}" role="group" aria-label="${label}">` +
    Object.entries(choices).map(([value, name]) => `<button data-pref="${key}" data-value="${value}"
      aria-pressed="${prefs[key] === value}">${key === 'palette' ? `<i data-palette="${value}">${icon('check')}</i>` : ''}${name}</button>`).join('') + '</div>');
}

function settings() {
  const areaButton = (key, name) => `<button data-area="${key}" aria-pressed="${key === state.area}">${icon(name)}${areas[key]}</button>`;
  const toggle = (key, label) => settingsRow(label, `<button class="toggle" data-toggle="${key}" role="switch"
      aria-checked="${prefs[key]}" aria-label="${label}"></button>`);
  const sections = {
    general: `${choice('主题', 'theme', themes)}
      ${choice('界面配色', 'palette', palettes)}
      ${choice('内容库密度', 'libraryDensity', densities)}
      ${choice('快捷面板密度', 'panelDensity', densities)}
      ${choice('默认排序', 'sort', sorts)}
      <h2>快捷面板</h2>
      ${toggle('pinPanel', '固定面板')}
      ${toggle('showFooter', '显示底栏键位')}
      ${settingsRow('默认分组', `<select id="defaultGroup" aria-label="快捷面板默认分组">${options(groups, prefs.defaultGroup)}</select>`)}`,
    keys: `<h3>网页预览</h3><p>在快捷面板的搜索框或结果列表中，按 Option / Alt + Shift + 1–9 复制对应结果，按 Option / Alt + Shift + Y 预览正文。</p><h3>Mac 快捷面板</h3>${[
      ['选择上一条或下一条', '↑ ↓'], ['预览选中词条', '⌘Y'], ['仅复制', '⌘C'],
      ['执行词条', '↩'], ['直接执行前九条', '⌘1–9'], ['切换面板固定', '⌘P'], ['关闭面板', 'Esc']
    ].map(([label, key]) => settingsRow(label, `<kbd>${key}</kbd>`)).join('')}`,
    sync: `${settingsRow('同步方式', '仅本机')}<p>在 Mac 应用中配置同步地址并配对手机。预览页不连接同步服务。</p>`,
    backup: `${settingsRow('样例内容', entries.length + ' 条')}<p>样例保存在页面内存中。请在 Mac 应用中管理本地备份、导入导出和回收站。</p>`,
    logs: `${settingsRow('本次预览复制', state.copies + ' 次')}<p>浏览器中执行词条只复制正文，不会向其他窗口粘贴。</p>`
  };
  return `<section class="window settings">
    <aside>
      <header>${lights}<button data-action="library">返回内容库</button></header>
      <h3>偏好</h3>${areaButton('general', 'sliders')}${areaButton('keys', 'keyboard')}${areaButton('sync', 'cloud')}
      <h3>数据</h3>${areaButton('backup', 'database')}${areaButton('logs', 'clock')}
    </aside>
    <header><strong>设置</strong><select id="area" aria-label="设置分区">${options(areas, state.area)}</select></header>
    <div class="preferences"><h2>${areas[state.area]}</h2>${sections[state.area]}</div>
  </section>`;
}
