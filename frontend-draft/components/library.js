function librarySidebar() {
  const groupButton = (group, name) =>
    `<button data-group="${group}" aria-pressed="${group === state.group}">
      ${icon(name)}${groups[group]}<small>${group === 'all' ? entries.length : entries.filter(e => e.group === group).length}</small>
    </button>`;
  return `<aside>
    <header>${lights}${tool('sidebar', 'sidebar', '收起侧栏')}</header>
    <h2>内容库</h2>
    ${groupButton('all', 'inbox')}${groupButton('inbox', 'list')}
    <h3>常用类型</h3>
    ${groupButton('general', 'database')}${groupButton('dev', 'code')}${groupButton('writing', 'edit')}
    <h3>项目</h3>
    ${groupButton('panel', 'folder')}${groupButton('studio', 'folder')}
    <footer><small>快捷面板默认分组</small><select id="defaultGroup" aria-label="快捷面板默认分组">${options(groups, prefs.defaultGroup)}</select></footer>
  </aside>`;
}

function libraryFilters() {
  const source = queryRows();
  const inTag = source.filter(hasTag);
  const typeChoices = { '': `全部类型 (${inTag.length})` };
  const tagChoices = Object.create(null);
  for (const [key, label] of Object.entries(kinds)) {
    typeChoices[key] = `${label} (${inTag.filter(e => e.kind === key).length})`;
  }
  const tags = new Map();
  if (state.tag) tags.set(state.tag.toLowerCase(), { label: state.tag, count: 0 });
  let allTags = 0;
  for (const entry of source) {
    const included = hasKind(entry);
    if (included) allTags++;
    const seen = new Set();
    for (const tag of entry.tags) {
      const key = tag.toLowerCase();
      if (seen.has(key)) continue;
      seen.add(key);
      if (!tags.has(key)) tags.set(key, { label: tag, count: 0 });
      if (included) tags.get(key).count++;
    }
  }
  tagChoices[''] = `全部标签 (${allTags})`;
  for (const { label, count } of tags.values()) {
    tagChoices[label] = `#${label} (${count})`;
  }
  // The header already displays the selected count. Keep the menu labels short.
  typeChoices[state.kind] = kinds[state.kind] || '全部类型';
  tagChoices[state.tag] = state.tag ? '#' + state.tag : '标签';
  return `<div class="filters">
    <select id="kind" aria-label="类型筛选" class="${state.kind ? 'chosen' : ''}">${options(typeChoices, state.kind)}</select>
    <select id="tag" aria-label="标签筛选" class="${state.tag ? 'chosen' : ''}">${options(tagChoices, state.tag)}</select>
    ${state.tag || state.kind ? tool('clear-facets', 'close', '清除筛选') : ''}
    <label>${icon('sort')}<select id="sort" aria-label="排序方式">${options(sorts, prefs.sort)}</select></label>
  </div>`;
}
function library(rows, selected) {
  return `<section class="window library ${state.sidebar ? '' : 'collapsed'} ${state.reading ? 'reading' : ''}" aria-label="内容库">
    ${librarySidebar()}
    <header>${tool('sidebar', 'sidebar', '展开侧栏')}
      <select id="group" aria-label="当前分组">${options(groups, state.group)}</select>
      <small data-count role="status">${rows.length} 条</small>
      <button class="reference" data-action="reference">${icon('sidebar')}参考词库</button>
      ${tool('settings', 'sliders', '设置')}
    </header>
    <section class="index">
      <div class="tools">${searchBox()}${tool('new', 'plus', '新建词条')}</div>
      ${libraryFilters()}
      ${resultList(rows)}
      <form id="jot" class="tools">
        <label><select aria-label="速记类型" id="jot-kind">${options({ note: '便签', todo: '待办' }, state.jotKind)}</select>
        <input placeholder="随手记，回车保存，支持 #标签" aria-label="速记内容" value="${escape(state.jot)}"></label>
      </form>
    </section>
    ${editor(selected)}
  </section>`;
}

function editor(entry) {
  if (!entry) return '<div class="empty" data-paper>选择词条查看详情</div>';
  const { title, content, group, kind, tags, pinned, uses, done } = entry;
  const { all, ...targets } = groups;
  return `<section class="editor" data-paper>
    <header>
      <button data-action="list">返回列表</button>
      <label>${icon('folder')}<select id="move" aria-label="分组">${options(targets, group)}</select></label>
      <label>${icon(symbols[kind])}<select id="type" aria-label="词条类型">${options(kinds, kind)}</select></label>
      ${kind === 'todo' || done ? tool('done', done ? 'check' : 'todo', done ? '标为未完成' : '标记完成') : ''}
      ${tool('pin', 'pin', pinned ? '取消置顶' : '置顶', pinned)}
      <button class="primary" data-action="copy">${icon('copy')}复制</button>
    </header>
    <div class="editor-paper">
      <textarea id="title" rows="1" aria-label="标题" placeholder="标题">${escape(title)}</textarea>
      <label>${icon('tag')}<input id="tags" placeholder="添加标签，用逗号分隔" aria-label="标签" value="${escape(tags.join('，'))}"></label>
      <textarea id="content" class="${kind === 'code' ? 'code' : ''}" aria-label="正文" placeholder="输入正文">${escape(content)}</textarea>
    </div>
    <footer><small id="length">${[...content].length} 字</small><small>使用 ${uses} 次</small>
      <button data-action="preview">${icon('eye')}预览</button>
    </footer>
  </section>`;
}
