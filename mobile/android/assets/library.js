let mainSegment = 'library'; // 'library' | 'settings'
let settingsArea = 'preferences'; // 'preferences' | 'sync' | 'maintenance'
let currentTab = 1; // 0: 全部内容, 1: 速记与待办, 2: 常用类型, 3: 项目
let selectedGroupId = null;
let entryKindFilter = null;
let entryTagFilter = null;
let showArchived = false;
let sortMode = 'uses'; // 'uses' | 'by_level' | 'recent' | 'alpha'
let currentScopeProjectId = 'default-general';
let editingEntryId = null;
let editingGroupId = null;
let draftIsCompleted = false;
let draftIsPinned = false;
let lastCopiedEntryId = null;
let clipboardPreviewText = '';

const TYPE_META = {
  prompt: {
    name: '提示词',
    svg: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>'
  },
  code: {
    name: '代码',
    svg: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/></svg>'
  },
  todo: {
    name: '待办',
    svg: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><path d="m3 17 2 2 4-4"/><path d="m3 7 2 2 4-4"/><path d="M13 6h8"/><path d="M13 12h8"/><path d="M13 18h8"/></svg>'
  },
  note: {
    name: '便签',
    svg: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/></svg>'
  },
  reply: {
    name: '回复',
    svg: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><polyline points="9 17 4 12 9 7"/><path d="M20 18v-2a4 4 0 0 0-4-4H4"/></svg>'
  }
};

const usageThresholds = [1, 4, 10, 25, 60, 150];
function usageTier(useCount) {
  let index = 0;
  while (index < usageThresholds.length && useCount >= usageThresholds[index]) index++;
  return index;
}

function formatShortDay(iso) {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return String(iso).slice(0, 10);
  // Local calendar day: slicing the UTC string shows yesterday every morning in UTC+8.
  const pad = n => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

function formatFullDateTime(iso) {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return formatShortDay(iso);
  return formatShortDay(iso) + ' ' + date.toTimeString().slice(0, 5);
}

function formatRelativeTime(iso) {
  if (!iso) return '未使用';
  const diffSec = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
  if (diffSec < 60) return '刚刚';
  if (diffSec < 3600) return Math.floor(diffSec / 60) + ' 分钟前';
  if (diffSec < 86400) return Math.floor(diffSec / 3600) + ' 小时前';
  const days = Math.floor(diffSec / 86400);
  if (days < 30) return days + ' 天前';
  return formatShortDay(iso);
}

const byId = id => document.getElementById(id);
const icon = name => `<svg aria-hidden="true"><use href="#${name}"/></svg>`;
const pageNames = ['全部', '速记', '分类', '项目', '设置'];
let jotKind = 'todo';
let searchOpen = false;
let completedExpanded = true;
let searchCompletedExpanded = true;
let filterDraft = null;
let filterSource = [];
let currentQuery = parseEntryQuery('');
const lastGroup = {};
const listPositions = new Map();
let rememberingList = false;

const PALETTE_KEY = 'promptpanel_color_palette';
function setColorPalette(value, persist = false) {
  const palette = ['mono', 'blue', 'pine', 'amber'].includes(value) ? value : 'mono';
  document.documentElement.dataset.palette = palette;
  byId('palette-' + palette).checked = true;
  if (persist) {
    try { localStorage.setItem(PALETTE_KEY, palette); }
    catch (_) { showToast('本次已切换，未能保存配色偏好'); }
  }
}

function loadColorPalette() {
  let saved = null;
  try { saved = localStorage.getItem(PALETTE_KEY); } catch (_) {}
  setColorPalette(saved);
}

const DENSITY_KEY = 'promptpanel_list_density';
function setListDensity(value, persist = false) {
  const mode = ['compact', 'standard', 'detailed'].includes(value) ? value : 'standard';
  document.documentElement.dataset.density = mode;
  byId('densitySelect').value = mode;
  if (persist) {
    try { localStorage.setItem(DENSITY_KEY, mode); }
    catch (_) { showToast('本次已切换，未能保存列表偏好'); }
  }
}

function loadListDensity() {
  let saved = null;
  try { saved = localStorage.getItem(DENSITY_KEY); } catch (_) {}
  setListDensity(saved);
}

function updateBottomNavActiveState() {
  const index = mainSegment === 'settings' ? 4 : currentTab;
  document.documentElement.classList.toggle('in-settings', index === 4);
  byId('pageTitle').textContent = pageNames[index];
  byId('libraryActions').hidden = index === 4;
  byId('settingsBack').hidden = index !== 4;
  byId('entryCountLabel').hidden = index === 4;
  byId('mainNav').hidden = index === 4;
  updateSearchLayout();
  for (let i = 0; i < pageNames.length; i++) {
    byId('nav-' + i).classList.toggle('active', i === index);
    byId('nav-' + i).setAttribute('aria-current', i === index ? 'page' : 'false');
  }
}

function switchMainSegment(seg) {
  mainSegment = seg;
  byId('librarySegment').hidden = seg !== 'library';
  byId('settingsSegment').style.display = seg === 'settings' ? 'flex' : 'none';
  updateBottomNavActiveState();
  syncModalOpenBridge();
  if (seg === 'settings') switchSettingsArea(settingsArea);
  else render();
}

function switchSettingsArea(area) {
  settingsArea = area;
  for (const [key, suffix] of [['preferences','Pref'], ['sync','Sync'], ['maintenance','Maint']]) {
    byId('areaBtn' + suffix).classList.toggle('active', area === key);
    byId('areaBtn' + suffix).setAttribute('aria-pressed', String(area === key));
    byId('settingsArea' + suffix).hidden = area !== key;
  }
  byId('settingsScroll').scrollTop = 0;
  renderSettingsView();
}

function openSyncSettings() {
  settingsArea = 'sync';
  switchMainSegment('settings');
}

function onChangeThemeMode(mode) {
  document.documentElement.setAttribute('data-theme', mode);
  if (window.AndroidBridge && AndroidBridge.setThemeMode) {
    AndroidBridge.setThemeMode(mode);
  }
  localStorage.setItem('promptpanel_app_theme', mode);
}

function syncSortSelectUI() {
  const labels = { uses: '使用次数', by_level: '使用等级', recent: '最近使用', alpha: '标题顺序' };
  document.getElementById('sortModeLabel').textContent = labels[sortMode] || labels.uses;
  document.getElementById('sortSelect').value = sortMode;
  const prefSort = document.getElementById('prefSortSelect');
  if (prefSort) prefSort.value = sortMode;
}

function onChangeSortMode(mode) {
  sortMode = mode;
  syncSortSelectUI();
  if (window.AndroidBridge && AndroidBridge.setSortMode) {
    AndroidBridge.setSortMode(mode);
  }
  localStorage.setItem('promptpanel_entry_sort_mode', mode);
  render();
}

function onChangeCurrentScope(projId) {
  currentScopeProjectId = projId;
  localStorage.setItem('promptpanel_current_project_id', projId);
  showToast('默认分组已设为“' + projectNameById(projId) + '”');
}

function updateSearchLayout() {
  const searching = mainSegment === 'library' && searchOpen;
  byId('librarySearch').hidden = !searching;
  const scope = ['全部', '速记', '本分类', '本项目'][currentTab];
  byId('searchInput').placeholder = '搜索' + scope + '或 #标签';
  byId('openSearch').setAttribute('aria-expanded', String(searching));
  byId('mobileQuickJotWrap').hidden = currentTab !== 1 || searching;
  document.documentElement.classList.toggle('searching', searching);
  updateInputLayout();
}

function openLibrarySearch() {
  if (searchOpen) return closeLibrarySearch();
  searchOpen = true;
  updateSearchLayout();
  syncModalOpenBridge();
  byId('searchInput').focus();
}

function closeLibrarySearch() {
  searchOpen = false;
  clearSearch();
  updateSearchLayout();
  if (currentTab === 1) resizeJot();
  byId('openSearch').focus({ preventScroll: true });
}

function onSearchInput(event) {
  searchCompletedExpanded = true;
  if (byId('searchInput').value) searchOpen = true;
  updateSearchLayout();
  syncModalOpenBridge();
  const val = byId('searchInput').value;
  byId('clearSearchBtn').style.display = val ? 'inline-flex' : 'none';
  clearTimeout(window.__searchDebounceTimer);
  if (event && event.isComposing) return;
  if (val) window.__searchDebounceTimer = setTimeout(render, 80);
  else render();
}

function clearSearch() {
  byId('searchInput').value = '';
  onSearchInput();
}

function onRefSearchInput(event) {
  clearTimeout(window.__refSearchDebounceTimer);
  if (event && event.isComposing) return;
  window.__refSearchDebounceTimer = setTimeout(renderReferenceWindow, 80);
}

function switchTab(idx) {
  if (idx !== currentTab) {
    if (searchOpen && !byId('searchInput').value) searchOpen = false;
    entryKindFilter = entryTagFilter = null;
    selectedGroupId = lastGroup[idx] || null;
    currentTab = idx;
  }
  switchMainSegment('library');
  if (idx === 1) resizeJot();
}

const JOT_DRAFT_KEY = 'promptpanel_jot_draft_v1';
const jotDrafts = draftSlot(JOT_DRAFT_KEY, draft => draft && typeof draft.text === 'string');
function saveJotDraft() {
  clearTimeout(window.__jotDraftTimer);
  const text = byId('mobileQuickJotInput').value;
  jotDrafts.save(text ? { text, kind: jotKind } : null);
}

function restoreJotDraft(draft = jotDrafts.load()) {
  if (!draft || typeof draft.text !== 'string' || !draft.text) return;
  byId('mobileQuickJotInput').value = draft.text;
  setJotKind(draft.kind === 'note' ? 'note' : 'todo', false);
}

function onJotInput() {
  resizeJot();
  clearTimeout(window.__jotDraftTimer);
  if (!byId('mobileQuickJotInput').value) saveJotDraft();
  else window.__jotDraftTimer = setTimeout(saveJotDraft, 180);
}

function setJotKind(kind, focus = true) {
  jotKind = kind;
  byId('mobileQuickJotInput').placeholder = kind === 'todo' ? '写待办…' : '写便签…';
  byId('jotTodo').setAttribute('aria-pressed', String(kind === 'todo'));
  byId('jotNote').setAttribute('aria-pressed', String(kind === 'note'));
  byId('submitJot').textContent = '存为' + TYPE_META[kind].name;
  if (focus) {
    byId('mobileQuickJotInput').focus();
    saveJotDraft();
  }
}

function selectQuickKind(kind) {
  entryKindFilter = kind;
  // Browsing a different type should never convert an existing draft.
  if ((kind === 'todo' || kind === 'note') && !byId('mobileQuickJotInput').value && !searchOpen) {
    setJotKind(kind, false);
  }
  render();
}

function insertJotTag() {
  const input = byId('mobileQuickJotInput');
  const start = input.selectionStart == null ? input.value.length : input.selectionStart;
  const end = input.selectionEnd == null ? start : input.selectionEnd;
  const prefix = start && !/\s/.test(input.value[start - 1]) ? ' #' : '#';
  input.value = input.value.slice(0, start) + prefix + input.value.slice(start);
  input.focus();
  input.setSelectionRange(start + prefix.length, end + prefix.length);
  onJotInput();
}

function resizeJot() {
  const input = byId('mobileQuickJotInput');
  byId('mobileQuickJotWrap').classList.toggle('has-text', !!input.value);
  byId('submitJot').disabled = !input.value.trim();
  input.style.height = '';
  if (input.value) input.style.height = input.scrollHeight + 'px';
}

function handleJotKey(event) {
  if (event.key !== 'Enter' || event.isComposing || event.keyCode === 229 ||
      event.shiftKey || event.altKey || event.ctrlKey || event.metaKey) return;
  event.preventDefault();
  submitMobileQuickJot(jotKind);
}

function extractQuickTagsAndContent(rawText) {
  const tags = [];
  const seen = new Set();
  const content = String(rawText).replace(/(^|[ \t]+|[\r\n])[#＃]([^\s#＃]+)/g, (match, before, value) => {
    const tag = value.replace(/[,，、;；]+$/g, '');
    if (!tag) return match;
    const key = tag.toLowerCase();
    if (!seen.has(key)) tags.push(tag);
    seen.add(key);
    return before;
  }).replace(/[ \t]+$/gm, '').trim();
  return { content: content || String(rawText).trim(), tags };
}

function submitMobileQuickJot(type) {
  const inputEl = document.getElementById('mobileQuickJotInput');
  const raw = (inputEl && inputEl.value ? inputEl.value : '').trim();
  if (!raw) {
    showToast('请先输入内容');
    if (inputEl) inputEl.focus();
    return;
  }
  const wasFocused = document.activeElement === inputEl;
  const parsed = extractQuickTagsAndContent(raw);
  const title = autoEntryTitle(parsed.content) || (type === 'todo' ? '待办事项' : '随手速记');
  const created = createLocalEntry({
    projectId: BUILTIN_INBOX_ID, title, content: parsed.content, type: type || 'todo', tags: parsed.tags
  }, '快速速记', 'mob-', { slot: jotDrafts, draft: { text: inputEl.value, kind: type } });
  if (!created) {
    saveJotDraft();
    return;
  }
  if (inputEl) {
    inputEl.value = '';
    saveJotDraft();
    resizeJot();
    if (wasFocused) inputEl.focus();
  }
  if (entryKindFilter && entryKindFilter !== type) entryKindFilter = null;
  if (!matchesFilters(created, null, entryTagFilter)) entryTagFilter = null;
  byId('searchInput').value = '';
  byId('clearSearchBtn').style.display = 'none';
  searchOpen = false;
  updateSearchLayout();
  syncModalOpenBridge();
  triggerHaptic(10);
  revealCreatedEntry(created.id);
  afterStoreCommit(() => showToast((type === 'todo' ? '已添加待办：' : '已记便签：') + title));
}

function revealCreatedEntry(newId) {
  lastCreatedEntryId = newId;
  const visible = render(newId);
  clearTimeout(window.__justCreatedTimer);
  window.__justCreatedTimer = setTimeout(() => {
    lastCreatedEntryId = null;
    const rowEl = document.querySelector(`.entry-swipe-wrap[data-entry-id="${newId}"] .entry-row`);
    if (rowEl) rowEl.classList.remove('just-created-row');
  }, 1100);
  return visible;
}

function showCreatedEntry(entry, visible) {
  const message = '已创建到「' + projectNameById(entry.projectId) + '」';
  if (visible) showToast(message);
  else showBanner(message, false, false, 'view', entry.id);
}

function selectGroup(id) {
  selectedGroupId = id;
  entryKindFilter = entryTagFilter = null;
  requestCloseTopModal();
  render();
}

function libraryKind(item) {
  return Object.prototype.hasOwnProperty.call(TYPE_META, item.type) ? item.type : 'prompt';
}

function matchesFilters(e, kind, tag) {
  return (!kind || libraryKind(e) === kind) &&
    (!tag || e.tags.some(t => String(t).toLowerCase() === tag.toLowerCase()));
}

function openFilterSheet() {
  clearTimeout(window.__searchDebounceTimer);
  render();
  filterDraft = { kind: entryKindFilter, tag: entryTagFilter };
  byId('tagQuery').value = '';
  renderFilterChoices();
  openSheet('filterModal');
}

// Each group shows the number of results if just that selection changes.
function filterCounts(items, selection) {
  const kinds = new Map();
  const tags = new Map();
  const selectedTag = (selection.tag || '').toLowerCase();
  let count = 0, allKinds = 0, allTags = 0;
  for (const item of items) {
    const kind = libraryKind(item);
    const matchesKind = !selection.kind || kind === selection.kind;
    const seen = new Set();
    if (matchesKind) allTags++;
    for (const tag of item.tags) {
      const key = String(tag).toLowerCase();
      if (seen.has(key)) continue;
      seen.add(key);
      if (!tags.has(key)) tags.set(key, [key === selectedTag ? selection.tag : tag, 0]);
      if (matchesKind) tags.get(key)[1]++;
    }
    const matchesTag = !selectedTag || seen.has(selectedTag);
    kinds.set(kind, (kinds.get(kind) || 0) + Number(matchesTag));
    if (matchesTag) allKinds++;
    if (matchesTag && matchesKind) count++;
  }
  if (selection.kind && !kinds.has(selection.kind)) kinds.set(selection.kind, 0);
  if (selectedTag && !tags.has(selectedTag)) tags.set(selectedTag, [selection.tag, 0]);
  return { kinds: [...kinds], tags: [...tags.values()].sort((a, b) => b[1] - a[1]), allKinds, allTags, count };
}

function renderFilterChoices() {
  const { kinds, tags, allKinds, allTags, count } = filterCounts(filterSource, filterDraft);
  function choices(key, options, total) {
    const choice = (value, name, n) => {
      const active = value === filterDraft[key];
      return `<button class="${active ? 'active' : ''}" aria-pressed="${active}"
        data-action="filter-${key}" data-value="${escapeHtml(value)}"><span>${escapeHtml(name)}</span><small>${n}</small></button>`;
    };
    return choice(null, '全部', total) + options.map(([value, n]) =>
      choice(value, key === 'kind' ? TYPE_META[value].name : '#' + value, n)).join('');
  }
  const top = byId('facetStrip').scrollTop;
  const focused = document.activeElement;
  byId('kindChoices').innerHTML = choices('kind', kinds, allKinds);
  byId('tagFacet').hidden = !tags.length;
  byId('tagLookup').hidden = tags.length < 12;
  byId('tagChoices').innerHTML = choices('tag', tags, allTags);
  filterTagChoices();
  byId('facetStrip').scrollTop = top;
  if (focused && focused.dataset && /^filter-(kind|tag)$/.test(focused.dataset.action)) {
    const replacement = [...byId('facetStrip').querySelectorAll('button')].find(el =>
      el.dataset.action === focused.dataset.action && el.dataset.value === focused.dataset.value);
    if (replacement) replacement.focus({ preventScroll: true });
  }
  byId('applyFilters').textContent = `查看 ${count} 条结果`;
}

function filterTagChoices() {
  const query = byId('tagQuery').value.trim().replace(/^[#＃]/, '').toLowerCase();
  let found = false;
  for (const button of byId('tagChoices').querySelectorAll('button')) {
    const tag = button.dataset.value;
    const matches = tag.toLowerCase().includes(query);
    // Always keep the current filter and its reset button in reach.
    button.hidden = !!tag && !matches && !button.classList.contains('active');
    if (matches) found = true;
  }
  byId('noMatchingTag').hidden = !query || found;
}

function applyFilters() {
  entryKindFilter = filterDraft.kind;
  entryTagFilter = filterDraft.tag;
  requestCloseTopModal();
  if (currentTab === 1) selectQuickKind(entryKindFilter);
  else render();
}

function resetFilters() {
  if (byId('filterModal').classList.contains('open')) requestCloseTopModal();
  entryKindFilter = entryTagFilter = null;
  render();
}

function toggleShowArchived() {
  showArchived = !showArchived;
  render();
}

const orderTimes = new WeakMap();
const titleOrder = new Intl.Collator('zh-CN');
function orderTime(item) {
  const iso = item.lastUsedAt || item.updatedAt;
  let cached = orderTimes.get(item);
  if (!cached || cached.iso !== iso) {
    cached = { iso, ms: parseIsoEpochMs(iso) };
    orderTimes.set(item, cached);
  }
  return cached.ms;
}

function compareEntriesByRecencyThenTitle(a, b) {
  const aTouchMs = orderTime(a);
  const bTouchMs = orderTime(b);
  if (aTouchMs !== bTouchMs) return bTouchMs - aTouchMs;
  return titleOrder.compare(a.title || '', b.title || '');
}

let scopeMarkup = null;
function renderScopeHeaderSelect(allProjects) {
  const projects = allProjects.filter(p => !(p.isArchived || p.is_archived));
  if (!projects.some(p => p.id === currentScopeProjectId)) {
    currentScopeProjectId = projects.length > 0 ? projects[0].id : BUILTIN_INBOX_ID;
  }
  const sel = document.getElementById('scopeBindSelect');
  const markup = projects.map(p =>
    `<option value="${escapeHtml(p.id)}" ${p.id === currentScopeProjectId ? 'selected' : ''}>${escapeHtml(p.name)}</option>`
  ).join('');
  if (markup !== scopeMarkup) {
    sel.innerHTML = markup;
    scopeMarkup = markup;
  }
}

const COPY_ICON_DEFAULT_SVG = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="13" height="13" rx="2" ry="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>';
const COPY_ICON_COPIED_SVG = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>';

function entryMeta(item, projectName) {
  const tags = item.tags.slice(0, 2).map((tag, i) => i
    ? `<span class="extra-tag">  #${escapeHtml(tag)}</span>`
    : '#' + escapeHtml(tag)).join('');
  const type = TYPE_META[libraryKind(item)];
  const usage = currentTab === 1 ? formatRelativeTime(item.lastUsedAt || item.createdAt) : (item.useCount ? item.useCount + ' 次' : '未使用');
  const context = currentTab === 0 ? projectName : currentTab === 1 ? '' : type.name;
  return `<span class="meta-fixed">${escapeHtml(usage)}</span>` +
    (context ? `<span class="meta-context">${escapeHtml(context)}</span>` : '') +
    (tags ? `<span class="tags">${tags}</span>` : '');
}

function buildEntryRowHtml(item, projectNameMap) {
  const id = escapeHtml(item.id);
  const done = !!item.isCompleted;
  const copied = lastCopiedEntryId === item.id;
  const type = TYPE_META[libraryKind(item)];
  const density = document.documentElement.dataset.density;
  const display = entryPresentation(item, currentQuery, density === 'compact');
  const title = excerpt(display.title, 0, 120);
  const group = projectNameMap.get(item.projectId);
  const context = !currentQuery.terms.length && !currentQuery.tag && currentTab === 0 && item.projectId !== BUILTIN_INBOX_ID ? group : '';
  const summary = (display.tag ? `<span class="snippet-tag">${display.tag}</span>` :
    context && display.preview ? `<span class="snippet-group">${escapeHtml(context)}</span>` : '') +
    (display.preview ? `<span class="entry-preview">${display.preview}</span>` : '');
  const showMeta = density === 'detailed' || (density === 'standard' && !summary);
  const leading = item.type === 'todo' || done
    ? `<button class="todo-check-btn ${done ? 'done' : ''}" data-action="toggle-todo" data-entry-id="${id}"
        aria-pressed="${done}" aria-label="${done ? '恢复未完成' : '标记完成'} ${escapeHtml(title)}">
        <span class="check-square">${done ? icon('tick') : ''}</span></button>`
    : `<span class="entry-leading" aria-label="${type.name}">${type.svg}</span>`;
  return `
    <div class="entry-swipe-wrap" data-entry-id="${id}" ontouchstart="onRowTouchStart(event,this)" ontouchmove="onRowTouchMove(event,this)" ontouchend="onRowTouchEnd(event,this)" ontouchcancel="onRowTouchCancel(this)">
      <div class="swipe-bg" aria-hidden="true"><span class="swipe-hint-text"></span></div>
      <div class="entry-row ${lastCreatedEntryId === item.id ? 'just-created-row' : ''}">
        ${leading}
        <button class="entry-main" data-action="open-editor" data-entry-id="${id}">
          <span class="entry-heading">
            <span class="entry-title ${done ? 'done' : ''}">${display.heading}</span>
            ${item.isPinned ? `<span class="row-pin" aria-label="已置顶">${icon('pin')}</span>` : ''}
          </span>
          ${summary ? `<span class="entry-summary${display.match ? ' match' : ''}${done ? ' done' : ''}">${summary}</span>` : ''}
          ${showMeta ? `<span class="entry-meta">${entryMeta(item, group)}</span>` : ''}
        </button>
        <button class="row-copy-btn ${copied ? 'copied' : ''}" data-action="copy-entry" data-entry-id="${id}" aria-label="复制 ${escapeHtml(title)}">
          ${copied ? COPY_ICON_COPIED_SVG : COPY_ICON_DEFAULT_SVG}
        </button>
      </div>
    </div>`;
}

function destinationGroup() {
  const selected = currentTab >= 2 && activeProjectsList().find(p => p.id === selectedGroupId && !p.isArchived);
  return selected ? selected.id : currentScopeProjectId;
}

function renderGroupPicker(projects, counts) {
  const strip = byId('groupStrip');
  strip.hidden = currentTab < 2;
  if (strip.hidden) return;
  const kind = currentTab === 2 ? 'category' : 'project';
  const groups = projects.filter(p => p.groupKindRaw === kind && (showArchived || !p.isArchived));
  const group = groups.find(p => p.id === selectedGroupId) || groups.find(p => p.id === currentScopeProjectId) || groups[0];
  selectedGroupId = group ? group.id : null;
  lastGroup[currentTab] = selectedGroupId;
  const archivedCount = projects.filter(p => p.groupKindRaw === kind && p.isArchived).length;
  byId('archiveToggle').hidden = !archivedCount && !showArchived;
  byId('archiveToggle').textContent = showArchived ? '隐藏已归档' : `显示已归档 (${archivedCount})`;
  byId('groupPickerTitle').textContent = '选择' + pageNames[currentTab];
  byId('groupOptions').innerHTML = groups.map(g =>
    `<button data-action="select-group" class="${g.id === selectedGroupId ? 'active' : ''}" data-group-id="${escapeHtml(g.id)}">
      ${escapeHtml(g.name)}${g.isArchived ? '（已归档）' : ''}<span>${counts.get(g.id) || 0} 条</span></button>`
  ).join('') || '<p class="hint">暂无可用分组</p>';
  const label = group ? group.name + (group.isArchived ? '（已归档）' : '') : '选择分组';
  byId('editGroupBtn').hidden = !group;
  strip.innerHTML = `<button onclick="openSheet('groupsModal')"><span>${escapeHtml(label)}</span>${icon('down')}</button>`;
}

function renderListBar(items) {
  const showTabs = currentTab === 1 && !entryTagFilter && (!entryKindFilter || ['todo','note'].includes(entryKindFilter));
  byId('quickTabs').hidden = !showTabs;
  // Small screens hide per-tab counts. Keep the total visible there.
  byId('entryCountLabel').hidden = mainSegment === 'settings';
  byId('entryCountLabel').classList.toggle('tab-counts', showTabs);
  byId('entryCountLabel').classList.toggle('large-counts', showTabs && filterSource.length >= 100);
  byId('searchResultCount').textContent = items.length + ' 条';
  byId('entryCountLabel').textContent = items.length + ' 条';
  if (showTabs) {
    byId('quickTabs').classList.toggle('large-counts', filterSource.length >= 100);
    byId('quickTabs').innerHTML = [null, 'todo', 'note'].map(key => {
      const n = key ? filterSource.filter(e => e.type === key).length : filterSource.length;
      const active = key === entryKindFilter;
      return `<button class="${active ? 'active' : ''}" data-action="quick-kind" data-value="${key || ''}" aria-pressed="${active}">
        ${key ? TYPE_META[key].name : '全部'}<small>${n}</small></button>`;
    }).join('');
  }
  const summary = [entryKindFilter && TYPE_META[entryKindFilter].name, entryTagFilter && '#' + entryTagFilter].filter(Boolean).join(' · ');
  byId('activeFilters').hidden = !summary || showTabs;
  byId('activeFilters').setAttribute('aria-label', '清除筛选 ' + summary);
  byId('activeFilters').innerHTML = `<span>${escapeHtml(summary)}</span>${icon('cross')}`;
  byId('filterBtn').classList.toggle('active', !!summary);
  byId('listBar').classList.toggle('all-entries', currentTab === 0 && !summary);
  const canWrite = currentTab < 2 || (selectedGroupId && destinationGroup() === selectedGroupId);
  byId('createBar').hidden = currentTab === 1 || !canWrite;
  byId('composeBtn').disabled = !canWrite;
  updateSearchLayout();
}

// Large lists keep a few blocks mounted. A visited block retains its measured
// height when recycled, so short notes, long matches and section headers can mix.
const ROWS_PER_BLOCK = 12;
let listWindow = null;
let listFrame = 0;

function listPosition(list) {
  const position = { top: list.scrollTop };
  if (!listWindow || !position.top || !list.clientHeight) return position;
  const top = list.getBoundingClientRect().top;
  for (const row of list.querySelectorAll('.entry-swipe-wrap')) {
    const rect = row.getBoundingClientRect();
    if (rect.bottom <= top) continue;
    if (rect.top < top + list.clientHeight) {
      position.id = row.dataset.entryId;
      position.offset = rect.top - top;
    }
    break;
  }
  return position;
}

function queueListUpdate() {
  if (!listWindow || listFrame) return;
  listFrame = requestAnimationFrame(() => {
    listFrame = 0;
    if (listWindow) listWindow();
  });
}

function mountEntryList(list, length, renderItem, position, target) {
  const rows = (first, end) => {
    let html = '';
    for (let i = first; i < end; i++) html += renderItem(i);
    return html;
  };
  if (length <= ROWS_PER_BLOCK * 3) {
    list.innerHTML = rows(0, length);
  } else {
    const size = ROWS_PER_BLOCK;
    const height = { compact: 50, detailed: 110 }[document.documentElement.dataset.density] || 71;
    const center = Math.floor((target >= 0 ? target : position.top / height) / size);
    const mounted = new Set();
    let html = '';
    for (let i = 0; i * size < length; i++) {
      const end = Math.min(length, (i + 1) * size);
      if (Math.abs(i - center) <= 1) {
        mounted.add(i);
        html += '<div>' + rows(i * size, end) + '</div>';
      } else {
        html += '<div style="height:' + ((end - i * size) * height) + 'px"></div>';
      }
    }
    list.innerHTML = html;
    const blocks = list.children;
    const blockAt = y => {
      let low = 0, high = blocks.length;
      while (high - low > 1) {
        const mid = (low + high) >> 1;
        if (blocks[mid].offsetTop <= y) low = mid;
        else high = mid;
      }
      return low;
    };
    listWindow = () => {
      if (!list.clientHeight) return;
      const top = list.scrollTop;
      const anchor = blockAt(top);
      const first = Math.max(0, anchor - 1);
      const last = Math.min(blocks.length - 1, blockAt(top + list.clientHeight) + 1);
      const recycle = [];
      for (const i of mounted) {
        if (i >= first && i <= last) continue;
        const block = blocks[i];
        if (block.contains(document.activeElement) || (swipeState && block.contains(swipeState.wrap))) continue;
        recycle.push([i, block.getBoundingClientRect().height]);
      }
      const offset = blocks[anchor].offsetTop;
      for (const [i, measured] of recycle) {
        blocks[i].style.height = measured + 'px';
        blocks[i].textContent = '';
        mounted.delete(i);
      }
      let changed = false;
      for (let i = first; i <= last; i++) {
        if (mounted.has(i)) continue;
        blocks[i].style.height = '';
        blocks[i].innerHTML = rows(i * size, Math.min(length, (i + 1) * size));
        mounted.add(i);
        changed = true;
      }
      if (changed) {
        const delta = blocks[anchor].offsetTop - offset;
        if (delta) list.scrollTop = top + delta;
        // A large jump into a block of shorter rows may expose the next block.
        queueListUpdate();
      }
    };
    queueListUpdate();
  }
  list.scrollTop = position.top;
  if (target < 0) return;
  for (const row of list.querySelectorAll('.entry-swipe-wrap')) {
    if (row.dataset.entryId !== position.id) continue;
    const dy = row.getBoundingClientRect().top - list.getBoundingClientRect().top;
    list.scrollTop += dy - (position.offset == null ? (list.clientHeight - row.offsetHeight) / 2 : position.offset);
    break;
  }
}

function render(revealId = null) {
  const listEl = byId('entryList');
  const previousPosition = listPosition(listEl);
  listWindow = null;
  const projects = activeProjectsList();
  renderScopeHeaderSelect(projects);
  const projectNameMap = new Map(projects.map(p => [p.id, p.name]));
  const archived = new Set(projects.filter(p => p.isArchived).map(p => p.id));
  const counts = new Map();
  const entries = activeEntriesList();
  if (currentTab >= 2) {
    for (const e of entries) counts.set(e.projectId, (counts.get(e.projectId) || 0) + 1);
  }
  renderGroupPicker(projects, counts);
  let scopedEntries = entries.filter(e => {
    if (currentTab >= 2) return e.projectId === selectedGroupId;
    return !archived.has(e.projectId) && (currentTab === 0 || isTodoLike(e));
  });

  // Search text & #tag query parsing
  const queryRaw = (document.getElementById('searchInput').value || '').trim();
  if (queryRaw && !searchOpen) {
    searchOpen = true;
    syncModalOpenBridge();
  }
  currentQuery = parseEntryQuery(queryRaw);
  if (queryRaw) scopedEntries = scopedEntries.filter(e => matchesEntryQuery(e, currentQuery));
  filterSource = scopedEntries;
  const items = entryKindFilter || entryTagFilter
    ? scopedEntries.filter(e => matchesFilters(e, entryKindFilter, entryTagFilter)) : scopedEntries;

  // Sort using macOS 4 Sort Modes (uses / by_level / recent / alpha) with unfinished-first priority
  items.sort((a, b) => {
    const doneA = a.isCompleted || a.is_completed ? 1 : 0;
    const doneB = b.isCompleted || b.is_completed ? 1 : 0;
    if (doneA !== doneB) return doneA - doneB;

    const pinA = a.isPinned || a.is_pinned ? 1 : 0;
    const pinB = b.isPinned || b.is_pinned ? 1 : 0;
    if (pinA !== pinB) return pinB - pinA;

    if (sortMode === 'uses') {
      const uA = a.useCount || 0;
      const uB = b.useCount || 0;
      if (uA !== uB) return uB - uA;
      return compareEntriesByRecencyThenTitle(a, b);
    }
    if (sortMode === 'by_level') {
      const lA = usageTier(a.useCount || 0);
      const lB = usageTier(b.useCount || 0);
      if (lA !== lB) return lB - lA;
      return compareEntriesByRecencyThenTitle(a, b);
    }
    if (sortMode === 'recent') {
      return compareEntriesByRecencyThenTitle(a, b);
    }
    if (sortMode === 'alpha') {
      const cmp = titleOrder.compare(a.title || '', b.title || '');
      if (cmp !== 0) return cmp;
      return compareEntriesByRecencyThenTitle(a, b);
    }
    return 0;
  });

  renderListBar(items);
  syncModalOpenBridge();

  const renderContextKey = JSON.stringify([currentTab, selectedGroupId, entryKindFilter, entryTagFilter, queryRaw, sortMode]);
  const sameList = renderContextKey === lastRenderContextKey;
  // Remember browsing positions only in memory. Search terms never enter the history.
  if (!sameList && rememberingList) {
    listPositions.delete(lastRenderContextKey);
    listPositions.set(lastRenderContextKey, previousPosition);
    if (listPositions.size > 24) listPositions.delete(listPositions.keys().next().value);
  }
  const position = sameList ? previousPosition : (listPositions.get(renderContextKey) || { top: 0 });
  rememberingList = !queryRaw;
  lastRenderContextKey = renderContextKey;

  if (items.length === 0) {
    const filtered = !!(queryRaw || entryKindFilter || entryTagFilter);
    const emptyGroup = currentTab >= 2 && !selectedGroupId;
    const title = filtered ? '没有匹配的词条' : currentTab === 1 ? '还没有速记' : emptyGroup ? '还没有分组' : '这里还没有词条';
    const hint = currentTab === 1 ? '在上方写下第一条待办或便签。' : '按下方加号新建，或从剪贴板导入。';
    const hasFilters = entryTagFilter || entryKindFilter;
    const actions = [];
    if (queryRaw && currentTab !== 0) actions.push('<button class="btn-primary" onclick="switchTab(0)">在全部内容中搜索</button>');
    if (hasFilters) actions.push('<button class="text-btn" onclick="resetFilters()">清除筛选</button>');
    else if (queryRaw) actions.push('<button class="text-btn" onclick="clearSearch();byId(\'searchInput\').focus()">清除搜索</button>');
    const action = filtered ? `<div class="empty-state-actions">${actions.join('')}</div>` :
      emptyGroup ? '<button class="text-btn" data-action="new-group">新建分组</button>' :
      `<span class="empty-state-sub">${byId('createBar').hidden && currentTab >= 2 ? '取消归档后可以添加词条。' : hint}</span>`;
    listEl.innerHTML = `<div class="empty-state">${icon(filtered ? 'search' : currentTab === 1 ? 'note' : 'stack')}<span>${title}</span>${action}</div>`;
    return;
  }

  const completedStart = currentTab === 1 ? items.findIndex(item => item.isCompleted) : -1;
  // A search should also show matches inside a collapsed completed section.
  const expanded = queryRaw ? searchCompletedExpanded : completedExpanded;
  const totalLen = !expanded && completedStart >= 0 ? completedStart + 1 : items.length;
  const renderItem = i => {
    if (i !== completedStart) return buildEntryRowHtml(items[i], projectNameMap);
    return `<button class="completed-toggle" data-action="toggle-completed" aria-expanded="${expanded}">
      ${icon('down')}已完成 ${items.length - i}</button>` + (expanded ? buildEntryRowHtml(items[i], projectNameMap) : '');
  };

  const visibleCount = !expanded && completedStart >= 0 ? completedStart : items.length;
  const locate = id => id ? items.findIndex((item, i) => i < visibleCount && item.id === id) : -1;
  const revealIndex = locate(revealId);
  const reveal = revealIndex >= 0;
  mountEntryList(listEl, totalLen, renderItem, reveal ? { id: revealId, top: 0 } : position,
    reveal ? revealIndex : locate(position.id));
  return reveal;
}

let swipeState = null;

function onRowTouchStart(ev, wrapEl) {
  if (swipeState) onRowTouchCancel(swipeState.wrap);
  if (!ev.touches || ev.touches.length !== 1) return;
  const t = ev.touches[0];
  const scrollingRecently = (Date.now() - lastListScrollTimeMs) < 110;
  swipeState = {
    wrap: wrapEl,
    row: wrapEl.querySelector('.entry-row'),
    bg: wrapEl.querySelector('.swipe-bg'),
    hint: wrapEl.querySelector('.swipe-hint-text'),
    id: wrapEl.getAttribute('data-entry-id'),
    startX: t.clientX,
    startY: t.clientY,
    dx: 0,
    crossedThreshold: false,
    locked: scrollingRecently ? 'y' : null
  };
  if (swipeState.row && !scrollingRecently) {
    swipeState.row.style.transition = 'none';
  }
}

function onRowTouchMove(ev, wrapEl) {
  if (!swipeState || swipeState.wrap !== wrapEl) return;
  if (!ev.touches || ev.touches.length !== 1) return onRowTouchCancel(wrapEl);
  if (swipeState.locked === 'y') return;
  const t = ev.touches[0];
  const dx = t.clientX - swipeState.startX;
  const dy = t.clientY - swipeState.startY;
  const absX = Math.abs(dx);
  const absY = Math.abs(dy);

  if (!swipeState.locked) {
    // Prioritize vertical scrolling whenever vertical movement is noticeable
    if (absY >= 9 && absY >= absX * 0.78) {
      swipeState.locked = 'y';
      if (swipeState.row) swipeState.row.style.transition = '';
      return;
    }
    // Lock horizontal only when horizontal movement is deliberate and angle is shallow (< ~28 deg)
    if (absX >= 14 && absX > absY * 1.85) {
      swipeState.locked = 'x';
    } else {
      return;
    }
  }

  if (swipeState.locked !== 'x') return;
  if (absY > 24 && absY >= absX * 0.78) return onRowTouchCancel(wrapEl);
  if (ev.cancelable) ev.preventDefault();

  // Apply 12px deadzone after lock and smooth resistance past 72px
  if (dx > 0 && swipeState.canComplete === undefined) {
    const entry = store.entries.find(e => e.id === swipeState.id);
    swipeState.canComplete = !!entry && entry.type === 'todo';
    swipeState.completionLabel = entry && entry.isCompleted ? '恢复' : '完成';
  }
  if (dx > 0 && !swipeState.canComplete) {
    swipeState.dx = 0;
    if (swipeState.bg) swipeState.bg.className = 'swipe-bg';
    if (swipeState.row) swipeState.row.style.transform = '';
    return;
  }
  const signedDeadzone = dx > 0 ? Math.max(0, dx - 12) : Math.min(0, dx + 12);
  let dampedDx = signedDeadzone;
  if (Math.abs(signedDeadzone) > 72) {
    const extra = Math.abs(signedDeadzone) - 72;
    const sign = signedDeadzone > 0 ? 1 : -1;
    dampedDx = sign * (72 + extra * 0.35);
  }
  swipeState.dx = Math.max(-112, Math.min(100, Math.round(dampedDx)));

  const nowPastThreshold = Math.abs(swipeState.dx) >= 68;
  if (nowPastThreshold && !swipeState.crossedThreshold) {
    swipeState.crossedThreshold = true;
    triggerHaptic(8);
  } else if (!nowPastThreshold && swipeState.crossedThreshold) {
    swipeState.crossedThreshold = false;
  }

  if (swipeState.row) {
    swipeState.row.style.transform = `translateX(${swipeState.dx}px)`;
  }
  if (swipeState.bg && swipeState.hint) {
    if (swipeState.dx < -14) {
      swipeState.bg.className = 'swipe-bg swiping-left';
      swipeState.hint.textContent = swipeState.dx <= -68 ? '松手删除' : '删除';
    } else if (swipeState.dx > 14) {
      swipeState.bg.className = 'swipe-bg swiping-right';
      swipeState.hint.textContent = (swipeState.dx >= 68 ? '松手' : '') + swipeState.completionLabel;
    } else {
      swipeState.bg.className = 'swipe-bg';
    }
  }
}

function onRowTouchCancel(wrapEl) {
  if (!swipeState || swipeState.wrap !== wrapEl) return;
  if (swipeState.row) {
    swipeState.row.style.transition = '';
    swipeState.row.style.transform = '';
  }
  if (swipeState.bg) swipeState.bg.className = 'swipe-bg';
  swipeState = null;
}

function onRowTouchEnd(ev, wrapEl) {
  if (!swipeState || swipeState.wrap !== wrapEl) return;
  if ((ev.touches && ev.touches.length) || wrapEl.isConnected === false) return onRowTouchCancel(wrapEl);
  const st = swipeState;
  swipeState = null;
  if (st.row) st.row.style.transition = '';
  if (st.locked === 'x' && Math.abs(st.dx) > 8) {
    window.__suppressNextRowTap = true;
    setTimeout(() => { window.__suppressNextRowTap = false; }, 260);
  }
  if (st.locked === 'x' && st.dx <= -68) {
    softDeleteEntryWithUndo(st.id);
    return;
  }
  if (st.locked === 'x' && st.canComplete && st.dx >= 68) {
    if (st.row) st.row.style.transform = '';
    if (st.bg) st.bg.className = 'swipe-bg';
    toggleTodoDone(st.id);
    return;
  }
  if (st.row) st.row.style.transform = '';
  if (st.bg) st.bg.className = 'swipe-bg';
}

let beforeLastSwipe = null;
function softDeleteEntryWithUndo(entryId) {
  const item = (store.entries || []).find(e => e.id === entryId);
  if (!item) return;
  const now = nextUpdatedAt(item);
  item.deletedAt = now;
  item.updatedAt = now;
  beforeLastSwipe = pendingDeleteAt;
  authorizeDeletion(now);
  lastDeletedEntryId = item.id;
  triggerHaptic(12);
  persistStore(true);
  render();
  showBanner('已移出列表 · ' + item.title, true);
}

function undoLastDeletedEntry() {
  if (!lastDeletedEntryId) return;
  const item = (store.entries || []).find(e => e.id === lastDeletedEntryId);
  lastDeletedEntryId = null;
  dismissBanner();
  if (!item) return;
  if (item.deletedAt === pendingDeleteAt) authorizeDeletion(beforeLastSwipe);
  item.deletedAt = null;
  item.updatedAt = nextUpdatedAt(item);
  persistStore(true);
  render();
  afterStoreCommit(() => showToast('已撤销删除：' + item.title));
}

function patchEntryRowInPlace(entryId) {
  const item = (store.entries || []).find(e => e.id === entryId);
  if (!item) return;
  const listEl = document.getElementById('entryList');
  if (!listEl) return;
  const wraps = listEl.querySelectorAll('.entry-swipe-wrap');
  let wrap = null;
  for (let i = 0; i < wraps.length; i++) {
    if (wraps[i].getAttribute('data-entry-id') === entryId) {
      wrap = wraps[i];
      break;
    }
  }
  if (!wrap) return;

  const meta = wrap.querySelector('.entry-meta');
  if (meta) meta.innerHTML = entryMeta(item, projectNameById(item.projectId));

  const copyBtn = wrap.querySelector('[data-action="copy-entry"]');
  if (copyBtn) {
    const isCopied = lastCopiedEntryId === entryId;
    copyBtn.classList.toggle('copied', isCopied);
    copyBtn.innerHTML = isCopied ? COPY_ICON_COPIED_SVG : COPY_ICON_DEFAULT_SVG;
  }
}

// List membership is broader than the right-swipe gesture and bulk todo cleanup.
function isTodoLike(entry) {
  return !!entry && (entry.projectId === BUILTIN_INBOX_ID || entry.type === 'todo' || entry.type === 'note');
}

function toggleTodoDone(entryId) {
  const item = (store.entries || []).find(e => e.id === entryId);
  if (!item || item.deletedAt) return;
  item.isCompleted = !item.isCompleted;
  item.updatedAt = nextUpdatedAt(item);
  triggerHaptic(10);
  persistStore(true);
  render();
  const done = item.isCompleted;
  afterStoreCommit(() => { if (item.isCompleted === done) showToast(done ? '已标记完成' : '已恢复未完成'); });
}

function writeSystemClipboard(label, text, onSuccess, onFailure = () => showToast('复制失败，请检查剪贴板权限或内容长度')) {
  let copied = false;
  try {
    if (window.AndroidBridge && AndroidBridge.copyText) {
      copied = AndroidBridge.copyText(label || 'PromptPanel', text) !== false;
    } else if (navigator.clipboard && navigator.clipboard.writeText) {
      return navigator.clipboard.writeText(text).then(onSuccess, onFailure);
    }
  } catch (_) { return onFailure(); }
  return copied ? onSuccess() : onFailure();
}

function readSystemClipboard() {
  if (window.AndroidBridge && AndroidBridge.readClipboardText) {
    return AndroidBridge.readClipboardText() || '';
  }
  return '';
}

function copyEntry(entryId, draft) {
  const item = (store.entries || []).find(e => e.id === entryId);
  if (!item) return;
  const text = draft || item;
  if (!String(text.content || '').trim()) return showToast('正文为空，无法复制');
  return writeSystemClipboard(text.title, text.content, () => confirmEntryCopy(entryId, text.title));
}

function confirmEntryCopy(entryId, title) {
  showToast('已复制：' + title);
  const item = store.entries.find(e => e.id === entryId && !e.deletedAt);
  if (!item) return;
  item.useCount = (item.useCount || 0) + 1;
  item.lastUsedAt = new Date().toISOString();
  const previous = lastCopiedEntryId;
  lastCopiedEntryId = entryId;
  if (previous && previous !== entryId) patchEntryRowInPlace(previous);
  triggerHaptic(10);
  persistStore(true, false, { usageOnly: true });
  const modalCopyBtn = document.getElementById('modalCopyBtn');
  if (modalCopyBtn && editingEntryId === entryId) {
    modalCopyBtn.textContent = '已复制';
  }
  patchEntryRowInPlace(entryId);
  clearTimeout(window.__copyFeedbackTimer);
  window.__copyFeedbackTimer = setTimeout(() => {
    lastCopiedEntryId = null;
    document.querySelectorAll('.row-copy-btn.copied').forEach(btn => {
      btn.classList.remove('copied');
      btn.innerHTML = COPY_ICON_DEFAULT_SVG;
    });
    if (modalCopyBtn) {
      modalCopyBtn.textContent = '复制';
    }
  }, 1200);
}

function copyEditingEntry() {
  if (!editingEntryId) return;
  return copyEntry(editingEntryId, readEditorFields());
}

function shareEntry(entryId, draft) {
  const item = draft || (store.entries || []).find(e => e.id === entryId);
  if (!item) return;
  const text = String(item.content || '');
  if (!text.trim()) {
    showToast('正文内容为空，无法分享');
    return;
  }
  if (window.AndroidBridge && AndroidBridge.shareText) {
    AndroidBridge.shareText(item.title || 'PromptPanel', text);
  } else if (navigator.share) {
    navigator.share({ title: item.title || 'PromptPanel', text }).catch(error => {
      if (error.name !== 'AbortError') showToast('暂时无法分享，请复制正文');
    });
  } else {
    return writeSystemClipboard(item.title, text, () => showToast('当前环境不支持系统分享，已复制到剪贴板'));
  }
}

function shareEditingEntry() {
  if (!editingEntryId) return;
  shareEntry(editingEntryId, readEditorFields());
}
