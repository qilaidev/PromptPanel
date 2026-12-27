// Line artwork used by the local design preview.
const icons = {
  'search': '<circle cx="7" cy="7" r="4.5"/><path d="M10.5 10.5L13.5 13.5"/>',
  'folder': '<path d="M1.5 4.5a1 1 0 0 1 1-1h3l1.5 1.5h6a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1h-10.5a1 1 0 0 1-1-1v-7.5z"/>',
  'plus': '<path d="M8 3v10M3 8h10"/>',
  'pin': '<path d="M9.5 1.5l5 5-2 1-3 3-1 4-4-4-3.5 3.5M6 6l4 4"/>',
  'sidebar': '<rect x="1.5" y="2.5" width="13" height="11" rx="1.5"/><path d="M6 2.5v11"/>',
  'sort': '<path d="M4 3v10M2 11l2 2 2-2M12 13V3M14 5l-2-2-2 2"/>',
  'tag': '<path d="M2 2h5l7 7-5 5-7-7V2z"/><circle cx="5" cy="5" r="0.8" fill="currentColor" stroke="none"/>',
  'clock': '<circle cx="8" cy="8" r="6"/><path d="M8 4.5V8l2.5 1.5"/>',
  'check': '<path d="M3 8.5L6.5 12l6.5-7"/>',
  'edit': '<path d="M10.5 2.5l3 3-8 8H2.5v-3l8-8z"/>',
  'copy': '<rect x="5" y="5" width="8" height="8" rx="1"/><path d="M3 10V3.5a1 1 0 0 1 1-1H10"/>',
  'close': '<path d="M3.5 3.5l9 9M12.5 3.5l-9 9"/>',
  'reply': '<path d="M6 4L2 8l4 4M2 8h8a4 4 0 0 1 4 4v1"/>',
  'chat': '<path d="M2.5 4.5a1 1 0 0 1 1-1h9a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1H8l-3 2.5v-2.5H3.5a1 1 0 0 1-1-1v-6z"/>',
  'doc': '<path d="M3.5 2.5h6l3 3v8a1 1 0 0 1-1 1h-8a1 1 0 0 1-1-1v-10a1 1 0 0 1 1-1zM9.5 2.5v3h3"/>',
  'keyboard': '<rect x="1.5" y="4" width="13" height="8" rx="1.5"/><path d="M4 7h0M7 7h0M10 7h0M4 10h6"/>',
  'database': '<ellipse cx="8" cy="3.5" rx="5.5" ry="1.8"/><path d="M2.5 3.5v9c0 1 2.5 1.8 5.5 1.8s5.5-.8 5.5-1.8v-9M2.5 8c0 1 2.5 1.8 5.5 1.8s5.5-.8 5.5-1.8"/>',
  cloud: '<path d="M4 12h8a3 3 0 0 0 0-6 4.5 4.5 0 0 0-8.6.5A2.8 2.8 0 0 0 4 12Z"/>',
  code: '<path d="M5 4 1 8l4 4m6-8 4 4-4 4m-2-10L7 14"/>',
  todo: '<circle cx="8" cy="8" r="6"/>',
  inbox: '<path d="M1.5 8 4 3h8l2.5 5v5H1.5zM2 8h4l1 2h2l1-2h4"/>',
  sun: '<circle cx="8" cy="8" r="3"/><path d="M8 1v1M8 14v1M1 8h1M14 8h1M3 3l1 1M12 12l1 1M12 4l1-1M3 13l1-1"/>',
  moon: '<path d="M8 2a6 6 0 1 0 6 6A5 5 0 0 1 8 2Z"/>',
  list: '<path d="M6 4h8M6 8h8M6 12h8M2 4h.5M2 8h.5M2 12h.5"/>',
  eye: '<path d="M1 8q7-10 14 0Q8 18 1 8Z"/><circle cx="8" cy="8" r="2"/>',
  sliders: '<path d="M2 5h3m3 0h6M2 11h6m3 0h3"/><circle cx="6.5" cy="5" r="1.5"/><circle cx="9.5" cy="11" r="1.5"/>'
};
const byId = id => document.getElementById(id);
const escape = value => String(value).replace(/[&<>"']/g, c => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
})[c]);
const icon = name => `<svg aria-hidden="true" viewBox="0 0 16 16">${icons[name]}</svg>`;
const tool = (action, name, label, active = false) =>
  `<button class="tool${active ? ' active' : ''}" data-action="${action}" title="${label}" aria-label="${label}">${icon(name)}</button>`;
const options = (items, selected) => Object.entries(items).map(([id, label]) =>
  `<option value="${escape(id)}" ${id === selected ? 'selected' : ''}>${escape(label)}</option>`).join('');
const lights = '<div class="lights" aria-hidden="true"><i></i><i></i><i></i></div>';
const densities = { compact: '紧凑', standard: '标准', detailed: '详细' };
const palettes = { mono: '黑白', blue: '海蓝', pine: '松绿', amber: '琥珀' };
const themes = { system: '跟随系统', light: '浅色', dark: '深色' };
const sorts = { uses: '按使用', by_level: '按等级', recent: '按最近', alpha: '按字母' };

function searchEnd() {
  return state.query ? tool('clear', 'close', '清除搜索') : '<kbd>⌘F</kbd>';
}
function searchBox() {
  return `<div class="search">${icon('search')}
    <input type="search" aria-label="搜索词条" placeholder="搜索内容或 #标签" value="${escape(state.query)}">
    <span class="search-end">${searchEnd()}</span>
  </div>`;
}
// Limit only what goes into a row. Keep the editor and clipboard untouched.
function bounded(text, limit = 240) {
  if (text.length <= limit) return text;
  return text.slice(0, text.codePointAt(limit - 1) > 0xffff ? limit - 1 : limit);
}
function mark(text, query) {
  const folded = query && text.toLowerCase();
  const hit = query ? folded.indexOf(query) : -1;
  if (hit < 0) return escape(bounded(text));
  let from = hit, to = hit + query.length;
  if (folded.length !== text.length) {
    // Lowercasing can add a code point to a character such as İ.
    from = to = 0;
    let offset = 0;
    for (const point of text) {
      if (offset <= hit) from = to;
      offset += point.toLowerCase().length;
      to += point.length;
      if (offset >= hit + query.length) break;
    }
  }
  const left = from > 12 ? '…' + text.slice(from - 6, from)
    .replace(/^[\uDC00-\uDFFF]/, '').replace(/^[\s\S]*[。！？\r\n]/, '').replace(/^[\s、，；]+/, '') : text.slice(0, from);
  const excerpt = bounded(text.slice(from), 240 - left.length);
  return escape(left) + '<mark>' + escape(excerpt.slice(0, to - from)) + '</mark>' + escape(excerpt.slice(to - from));
}
function queryParts() {
  const terms = state.query.toLowerCase().trim().split(/\s+/).filter(Boolean);
  const i = terms.findIndex(term => /^[#＃]./.test(term));
  const tag = i < 0 ? '' : terms.splice(i, 1)[0].slice(1);
  return { terms, tag };
}
function inScope(entry) {
  return state.group === 'all' || entry.group === state.group || (state.screen === 'panel' && entry.group === 'general');
}
function queryRows() {
  const { terms, tag } = queryParts();
  const matches = entries.filter(e =>
    (!tag || e.tags.some(t => t.toLowerCase() === tag)) &&
    terms.every(word => [e.title, e.content, ...e.tags].some(t => t.toLowerCase().includes(word))));
  const local = matches.filter(inScope);
  if (state.screen === 'panel' && !local.length && (terms.length || tag)) return matches;
  return local;
}
function hasKind(e) {
  return !state.kind || (state.kind === 'quick' ? ['note', 'todo'].includes(e.kind) : state.kind === e.kind);
}
function hasTag(e) {
  return !state.tag || e.tags.some(t => t.toLowerCase() === state.tag.toLowerCase());
}
function results() {
  const rows = queryRows().filter(e => hasKind(e) && hasTag(e));
  const rank = entry => [1, 4, 10, 25, 60, 150].filter(n => entry.uses >= n).length;
  function compare(a, b) {
    if (state.screen === 'panel') return Number(b.group === state.group) - Number(a.group === state.group) || b.uses - a.uses;
    if (prefs.sort === 'recent') return b.id - a.id;
    if (prefs.sort === 'alpha') return a.title.localeCompare(b.title, 'zh-CN');
    return prefs.sort === 'by_level' ? rank(b) - rank(a) || b.id - a.id : b.uses - a.uses;
  }
  return rows.sort((a, b) => a.done - b.done || b.pinned - a.pinned || compare(a, b));
}
function resultList(rows, panel = false) {
  const density = panel ? prefs.panelDensity : prefs.libraryDensity;
  const query = queryParts();
  if (!rows.length) {
    const filtered = state.kind || state.tag;
    const across = state.group !== 'all' && state.query.trim();
    const expand = filtered
      ? `<button data-action="clear-facets">${panel ? '查看全部类型' : '仅清除筛选'}</button>`
      : across ? '<button data-action="all-groups">在全部内容中搜索</button>' : '';
    const clear = state.query ? '<button data-action="reset">清空搜索和筛选</button>' : '';
    return `<div class="empty" data-results>${icon('search')}没有匹配的词条${expand}${clear}</div>`;
  }
  const fallback = panel && !inScope(rows[0]) ? '<small class="fallback">当前分组没有匹配，以下是全部分组的结果</small>' : '';
  return `<div class="rows ${density}" data-results>${fallback}${rows.map((entry, i) =>
    resultRow(entry, i, panel, density, query)).join('')}</div>`;
}

function resultRow(entry, i, panel, density, { tag, terms }) {
  const { content, tags, kind, group, done, pinned, id } = entry;
  const title = entry.title.trim() || bounded(content.split('\n', 1)[0], 36) || '未命名词条';
  const snippet = content === title ? '' : content.startsWith(title + '\n') ? content.slice(title.length + 1).trimStart() : content;
  const heading = terms.length ? title.toLowerCase() : '';
  const titleHit = terms.find(word => heading.includes(word));
  const rest = terms.filter(word => !heading.includes(word));
  const body = rest.length ? snippet.toLowerCase() : '';
  const detailHit = rest.find(word => body.includes(word));
  const tagHit = tag || (!detailHit && rest[0]);
  const matchTag = tagHit && tags.find(t => tag ? t.toLowerCase() === tag : t.toLowerCase().includes(tagHit));
  const matched = matchTag || detailHit;
  const sub = [matchTag ? '#' + mark(matchTag, tagHit) : '', mark(snippet, detailHit)].filter(Boolean).join('　');
  const context = state.group === 'all' || group !== state.group ? escape(groups[group]) : '';
  const selected = state.selected === id;
  const groupInSummary = context && density === 'standard' && !matched;
  const summary = groupInSummary ? [context, sub].filter(Boolean).join(' · ') : sub;
  return `<button class="row" data-entry="${id}" aria-pressed="${selected}">
    ${icon(done ? 'check' : symbols[kind])}
    <span class="row-body">
      <span class="row-heading"><span class="row-title${done ? ' done' : ''}">${mark(title, titleHit)}</span>
      ${pinned ? icon('pin') : ''}${!panel && context && density === 'compact' ? `<small>${context}</small>` : ''}</span>
      ${(density !== 'compact' || matched) && summary ? `<small>${summary}</small>` : ''}
      ${density === 'detailed' ? `<small>${escape(groups[group])} · ${entry.uses} 次　${escape(tags.map(t => '#' + t).join('  '))}</small>` : ''}
    </span>
    ${panel && i < 9 ? `<kbd title="网页按 Option/Alt + Shift + ${i + 1} 复制，Mac 应用按 ⌘${i + 1} 执行">⌥⇧${i + 1}</kbd>` : ''}
  </button>`;
}
