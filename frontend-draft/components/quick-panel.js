function quickPanel(rows) {
  const tabs = { '': '全部', quick: '便签·待办', prompt: '提示词', code: '代码', reply: '回复' };
  return `<section class="window panel" aria-label="快捷面板">
    <header>${searchBox()}
      <button data-action="jot">${icon('edit')}速记</button>
      ${tool('pin-panel', 'pin', prefs.pinPanel ? '取消固定' : '固定面板', prefs.pinPanel)}
      ${tool('settings', 'sliders', '设置')}
    </header>
    <div class="scope"><label>${icon('folder')}<select aria-label="搜索分组" id="group">${options(groups, state.group)}</select></label>
      <div class="kind-tabs">${Object.entries(tabs).map(([key, name]) =>
        `<button data-kind="${key}" aria-pressed="${key === state.kind}">${name}</button>`).join('')}</div>
    </div>
    ${resultList(rows, true)}
    ${prefs.showFooter ? `<footer><small data-count role="status">${rows.length} 条</small>
      <button data-action="preview" ${!rows.length ? 'disabled' : ''}>预览 <kbd title="网页为 Option/Alt + Shift + Y，Mac 应用为 ⌘Y">⌥⇧Y</kbd></button>
      <button data-action="copy" ${!rows.length ? 'disabled' : ''}>复制 <kbd>⌘C</kbd></button>
      <button class="primary" data-action="execute" ${!rows.length ? 'disabled' : ''}>执行 <kbd>↩</kbd></button>
    </footer>` : ''}
  </section>`;
}
