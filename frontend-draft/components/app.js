const stage = byId('stage');
const detail = byId('detail');
const scheme = matchMedia('(prefers-color-scheme: dark)');
const narrow = matchMedia('(max-width: 936px)');
const prefs = {
  theme: 'light', palette: 'mono', libraryDensity: 'standard', panelDensity: 'standard',
  sort: 'uses', showFooter: true, pinPanel: false, defaultGroup: 'all'
};
const state = {
  screen: 'library', query: '', kind: '', tag: '', group: 'all', area: 'general',
  selected: null, reading: false, sidebar: !narrow.matches, jot: '', jotKind: 'note', copies: 0
};
try {
  const saved = JSON.parse(localStorage.getItem('pp-prefs')) || {};
  if (saved.compact) prefs.panelDensity = 'compact';
  for (const [key, allowed] of Object.entries({
    theme: themes, palette: palettes, libraryDensity: densities, panelDensity: densities, sort: sorts, defaultGroup: groups
  })) {
    if (Object.hasOwn(allowed, saved[key])) prefs[key] = saved[key];
  }
  for (const key of ['pinPanel', 'showFooter']) if (typeof saved[key] === 'boolean') prefs[key] = saved[key];
  const mode = localStorage.getItem('pp-mode');
  if (['library', 'panel', 'settings'].includes(mode)) state.screen = mode;
  if (state.screen === 'panel') state.group = prefs.defaultGroup;
} catch { /* Browsers may disable storage for local files. */ }

let timer;
function notify(message) {
  const el = byId('feedback');
  el.textContent = message;
  el.hidden = false;
  clearTimeout(timer);
  timer = setTimeout(() => { el.hidden = true; }, 2200);
}

function render({ focus, preserve = false } = {}) {
  const root = document.documentElement;
  const dark = prefs.theme === 'system' ? scheme.matches : prefs.theme === 'dark';
  root.dataset.theme = dark ? 'dark' : 'light';
  root.dataset.palette = prefs.palette;
  byId('appearance').innerHTML = icon(dark ? 'sun' : 'moon') + (dark ? '浅色' : '深色');
  document.querySelectorAll('[data-screen]').forEach(el => el.setAttribute('aria-pressed', el.dataset.screen === state.screen));
  const top = preserve ? stage.querySelector('.rows, .preferences')?.scrollTop : 0;
  if (state.screen === 'settings') {
    stage.innerHTML = settings();
  } else {
    const rows = results();
    const selected = rows.find(e => e.id === state.selected) || rows[0];
    state.selected = selected?.id;
    if (!selected) state.reading = false;
    stage.innerHTML = state.screen === 'panel' ? quickPanel(rows) : library(rows, selected);
  }
  const list = stage.querySelector('.rows, .preferences');
  if (list) list.scrollTop = top || 0;
  if (focus) stage.querySelector(focus)?.focus({ preventScroll: true });
}
function preference(key, value) {
  prefs[key] = value;
  if (key === 'defaultGroup' && contexts.panel) {
    Object.assign(contexts.panel, { group: value, query: '', kind: '', tag: '', selected: null });
  }
  try {
    const saved = JSON.parse(localStorage.getItem('pp-prefs')) || {};
    localStorage.setItem('pp-prefs', JSON.stringify({ ...saved, ...prefs }));
  } catch { notify('当前浏览器无法保留偏好'); }
  render({ preserve: true });
}
const contexts = {};
function switchScreen(screen) {
  if (state.screen === screen) return;
  const { query, group, kind, tag, selected } = state;
  contexts[state.screen] = { query, group, kind, tag, selected };
  Object.assign(state, { screen, reading: false }, contexts[screen] || {
    query: '', kind: '', tag: '', group: screen === 'panel' ? prefs.defaultGroup : 'all', selected: null
  });
  try { localStorage.setItem('pp-mode', screen); } catch {}
  render({ focus: screen === 'panel' ? '[type=search]' : null });
}
function setGroup(group) {
  Object.assign(state, { group, kind: '', tag: '', reading: false, selected: null });
  if (narrow.matches) state.sidebar = false;
  render();
}
// Keep the search field mounted so composition, caret position and undo work
// while the result count, selected item and keyboard controls update.
function refreshSearch(input) {
  if (state.query === input.value) return;
  state.query = input.value;
  const rows = results();
  state.selected = rows[0]?.id;
  state.reading = false;
  const panel = state.screen === 'panel';
  stage.querySelector('.search-end').innerHTML = searchEnd();
  stage.querySelector('[data-results]').outerHTML = resultList(rows, panel);
  const count = stage.querySelector('[data-count]');
  if (count) count.textContent = rows.length + ' 条';
  if (panel) stage.querySelectorAll('footer button').forEach(b => { b.disabled = !rows.length; });
  else {
    stage.querySelector('.library').classList.remove('reading');
    stage.querySelector('.filters').outerHTML = libraryFilters();
    stage.querySelector('[data-paper]').outerHTML = editor(rows[0]);
  }
}

function revealSelected() {
  stage.querySelector('.row[aria-pressed=true]')?.scrollIntoView({ block: 'nearest' });
}
function selectEntry(id, reading = true) {
  state.selected = id;
  state.reading = reading;
  stage.querySelectorAll('.row').forEach(row => row.setAttribute('aria-pressed', +row.dataset.entry === id));
  if (state.screen === 'library') {
    stage.querySelector('.library').classList.toggle('reading', reading);
    stage.querySelector('[data-paper]').outerHTML = editor(selectedEntry());
  }
  if (document.activeElement.type !== 'search') stage.querySelector('.row[aria-pressed=true]')?.focus({ preventScroll: true });
  revealSelected();
}
function createEntry(content, kind, group) {
  const tags = [...content.matchAll(/(?:^|\s)[#＃]([^\s#＃]+)/g)].map(match => match[1]);
  const id = entries.length + 1;
  entries.unshift({ title: bounded(content.split('\n', 1)[0], 36), group, kind, uses: 0, done: false, pinned: false, tags, id, content });
  Object.assign(state, { selected: id, tag: '', kind: '', query: '', reading: true });
  if (state.group !== 'all') state.group = group;
  const focus = state.screen === 'panel' ? '[type=search]' : content ? '#jot input' : '#content';
  render({ focus });
  revealSelected();
  notify(content ? '已添加到样例库' : '请填写样例内容');
}
const selectedEntry = () => entries.find(entry => entry.id === state.selected);
async function copySelected() {
  const entry = selectedEntry();
  if (!entry?.content) return;
  try {
    await navigator.clipboard.writeText(entry.content);
    state.copies++;
    notify('已复制正文');
  } catch { notify('无法写入剪贴板，请选择正文手动复制'); }
}
function showDetail(title, content) {
  detail.innerHTML = `<header><h2 id="detail-title">${escape(title)}</h2>${tool('close', 'close', '关闭')}</header>${content}`;
  detail.showModal();
}
document.addEventListener('click', event => {
  const button = event.target.closest('button');
  if (!button) return;
  const d = button.dataset;
  if (button.id === 'appearance') return preference('theme', document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark');
  if (d.screen) return switchScreen(d.screen);
  if (d.group) return setGroup(d.group);
  if (d.entry) return selectEntry(+d.entry);
  if (d.pref) {
    preference(d.pref, d.value);
    stage.querySelector(`[data-pref="${d.pref}"][aria-pressed=true]`)?.focus({ preventScroll: true });
    return;
  }
  if (d.toggle) {
    preference(d.toggle, !prefs[d.toggle]);
    return stage.querySelector(`[data-toggle="${d.toggle}"]`).focus({ preventScroll: true });
  }
  if (d.area) { state.area = d.area; return render(); }
  if ('kind' in d) {
    state.kind = d.kind;
    state.selected = null;
    return render({ focus: '[type=search]' });
  }
  const entry = selectedEntry();
  switch (d.action) {
    case 'library': case 'settings': return switchScreen(d.action);
    case 'pin-panel':
      preference('pinPanel', !prefs.pinPanel);
      return stage.querySelector('[data-action=pin-panel]').focus();
    case 'sidebar': state.sidebar = !state.sidebar; break;
    case 'list':
      state.reading = false;
      render({ preserve: true, focus: '.row[aria-pressed=true]' });
      return revealSelected();
    case 'copy': case 'execute': return copySelected();
    case 'done': entry.done = !entry.done; break;
    case 'pin': entry.pinned = !entry.pinned; break;
    case 'reset': case 'clear-facets':
      state.kind = state.tag = '';
      if (d.action === 'reset') state.query = '';
      return render({ focus: '[type=search]' });
    case 'all-groups': return setGroup('all');
    case 'clear': state.query = ''; return render({ focus: '[type=search]' });
    case 'new': return createEntry('', 'prompt', state.group === 'all' ? 'general' : state.group);
    case 'jot': return showDetail('速记', `<form id="capture"><textarea required aria-label="速记内容" placeholder="写便签，支持 #标签" autofocus></textarea><button class="primary">存为便签</button></form>`);
    case 'close': return detail.close();
    case 'preview': return showDetail(entry.title, `<p>${escape(entry.content)}</p>`);
    case 'reference': return showDetail('参考词库', entries.map(e => `<details><summary>${escape(e.title)}</summary><p>${escape(e.content)}</p></details>`).join(''));
    default: return;
  }
  render({ preserve: true });
});
document.addEventListener('submit', event => {
  event.preventDefault();
  const capture = event.target.id === 'capture';
  const content = (capture ? detail.querySelector('textarea').value : state.jot).trim();
  if (!content) return;
  if (capture) detail.close();
  else state.jot = '';
  createEntry(content, capture ? 'note' : state.jotKind, capture || state.group === 'all' ? 'inbox' : state.group);
});
stage.addEventListener('input', event => {
  const input = event.target;
  if (input.type === 'search' && !event.isComposing) {
    refreshSearch(input);
  } else if (input.closest('#jot') && input.tagName === 'INPUT') state.jot = input.value;
  else if (['title', 'content', 'tags'].includes(input.id)) {
    selectedEntry()[input.id] = input.id === 'tags' ? input.value.split(/[,，]/).map(s => s.trim()).filter(Boolean) : input.value;
    const edit = selectedEntry();
    byId('length').textContent = [...edit.content].length + ' 字';
    const row = stage.querySelector('.row[aria-pressed=true]');
    if (row) row.outerHTML = resultRow(edit, 0, false, prefs.libraryDensity, queryParts());
  }
});
stage.addEventListener('compositionend', event => {
  if (event.target.type === 'search') refreshSearch(event.target);
});
stage.addEventListener('change', event => {
  const { id, value } = event.target;
  if (event.target.tagName !== 'SELECT') return;
  if (id === 'group') return setGroup(value);
  if (id === 'defaultGroup' || id === 'sort') {
    preference(id, value);
    if (id === 'sort') revealSelected();
    return;
  }
  if (id === 'jot-kind') state.jotKind = value;
  else if (id === 'move' || id === 'type') selectedEntry()[id === 'move' ? 'group' : 'kind'] = value;
  else state[id] = value;
  render();
});
document.addEventListener('keydown', event => {
  if (detail.open || event.isComposing || event.keyCode === 229) return;
  const panel = state.screen === 'panel';
  // Chrome owns Cmd+digits and the Mac app uses Option+2 globally.
  // Option can produce symbols, so match the physical digit, not event.key.
  const webShortcut = event.altKey && event.shiftKey && !event.metaKey;
  const macShortcut = event.metaKey && !event.shiftKey && !event.altKey;
  if (panel && !event.ctrlKey && (webShortcut || macShortcut) &&
      (event.target.type === 'search' || event.target.classList.contains('row'))) {
    const digit = /^Digit([1-9])$/.exec(event.code);
    if (digit) {
      const row = results()[Number(digit[1]) - 1];
      if (!row) return;
      event.preventDefault();
      if (!event.repeat) {
        selectEntry(row.id, false);
        copySelected();
      }
      return;
    }
    if (webShortcut && event.code === 'KeyY' && selectedEntry()) {
      event.preventDefault();
      return showDetail(selectedEntry().title, `<p>${escape(selectedEntry().content)}</p>`);
    }
  }
  if (event.altKey || event.shiftKey) return;
  const key = event.key.toLowerCase();
  if (event.metaKey || event.ctrlKey) {
    if (key === 'f' && state.screen !== 'settings') {
      event.preventDefault();
      if (state.reading && matchMedia('(max-width: 720px)').matches) {
        state.reading = false;
        render({ preserve: true });
      }
      stage.querySelector('[type=search]').focus();
    } else if (key === 'y' && panel && selectedEntry()) {
      event.preventDefault();
      showDetail(selectedEntry().title, `<p>${escape(selectedEntry().content)}</p>`);
    } else if (key === 'c' && panel && selectedEntry() &&
        (event.target.classList.contains('row') || (event.target.type === 'search' && event.target.selectionStart === event.target.selectionEnd))) {
      event.preventDefault();
      copySelected();
    }
    return;
  }
  if (key === 'enter' && event.target.id === 'title') {
    event.preventDefault();
    return byId('content').focus();
  }
  if (key === 'escape' && state.screen === 'library' && narrow.matches && state.sidebar) {
    state.sidebar = false;
    return render({ preserve: true, focus: '.library > header [data-action=sidebar]' });
  }
  if (event.target.type !== 'search' && !event.target.classList.contains('row')) return;
  if (key === 'escape') {
    event.preventDefault();
    const input = stage.querySelector('[type=search]');
    input.value = '';
    refreshSearch(input);
    input.focus();
  }
  if (key === 'enter' && panel) { event.preventDefault(); copySelected(); }
  if (key === 'enter' && !panel && event.target.type === 'search' && selectedEntry()) {
    event.preventDefault();
    selectEntry(state.selected);
    byId('content').focus();
  }
  if (key === 'arrowup' || key === 'arrowdown') {
    event.preventDefault();
    const rows = results();
    const index = rows.findIndex(e => e.id === state.selected) + (key === 'arrowdown' ? 1 : -1);
    if (rows[index]) selectEntry(rows[index].id, false);
  }
});
narrow.addEventListener('change', () => {
  state.sidebar = !narrow.matches;
  render({ preserve: true });
});
scheme.addEventListener('change', () => { if (prefs.theme === 'system') render({ preserve: true }); });
render({ focus: state.screen === 'panel' ? '[type=search]' : null });
