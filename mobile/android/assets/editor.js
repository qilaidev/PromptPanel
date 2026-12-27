/* Editor state: `editorBase` is the record as it was when the sheet opened. Comparing against it (and not
   against the live record, which a sync may replace) tells which fields the user really changed. */
const EDITOR_DRAFT_KEY = 'promptpanel_editor_draft_v1';
const editorDrafts = draftSlot(EDITOR_DRAFT_KEY, draft => draft && [draft.base, draft.fields].every(
  fields => fields && typeof fields.title === 'string' && typeof fields.content === 'string'
));
let editorBase = null;
let editorHistory = null;

function editorSnapshot(item) {
  return {
    projectId: item.projectId || BUILTIN_INBOX_ID,
    type: item.type || 'prompt',
    title: item.title || '',
    content: item.content || '',
    tagsText: (item.tags || []).join('，'),
    isCompleted: !!item.isCompleted,
    isPinned: !!item.isPinned
  };
}

function readEditorFields() {
  return {
    // A missing destination must stay unselected across background saves and restarts.
    projectId: document.getElementById('fieldProject').value,
    type: document.getElementById('fieldType').value || 'prompt',
    title: document.getElementById('fieldTitle').value || '',
    content: document.getElementById('fieldContent').value || '',
    tagsText: (document.getElementById('fieldTags').value || '').trim(),
    isCompleted: draftIsCompleted,
    isPinned: draftIsPinned
  };
}

function writeEditorFields(f) {
  document.getElementById('fieldProject').value = f.projectId;
  document.getElementById('fieldType').value = f.type;
  document.getElementById('fieldTitle').value = f.title;
  document.getElementById('fieldContent').value = f.content;
  document.getElementById('fieldTags').value = f.tagsText;
  draftIsCompleted = f.isCompleted;
  draftIsPinned = f.isPinned;
}

function isEditorDirty(now = readEditorFields()) {
  if (!editorBase || !document.getElementById('editorModal').classList.contains('open')) return false;
  if (!editingEntryId) return !!(now.title.trim() || now.content.trim() || now.tagsText);
  return Object.keys(editorBase).some(k => now[k] !== editorBase[k]);
}

function clearEditorDraft() {
  clearTimeout(window.__draftTimer);
  editorDrafts.save(null);
}

function saveEditorDraftNow() {
  clearTimeout(window.__draftTimer);
  if (!isEditorDirty()) {
    if (editorBase) clearEditorDraft();
    return;
  }
  editorDrafts.save({ entryId: editingEntryId, base: editorBase, fields: readEditorFields() });
}

function restoreEditorDraft(draft = editorDrafts.load()) {
  try {
    if (!draft || !draft.fields || !draft.base) return;
    const exists = draft.entryId && (store.entries || []).some(e => e.id === draft.entryId && !e.deletedAt);
    openEditorSheet(exists ? draft.entryId : null);
    if (exists) editorBase = draft.base;
    writeEditorFields(draft.fields);
    resizeTitle();
    syncDraftSelectLabels();
    updateDraftPills();
    onInlineDraftMutated();
    showBanner('已恢复上次未保存的草稿');
  } catch (_) {
    showBanner('暂时无法恢复草稿，已保留草稿数据');
  }
}

// Tags may contain spaces when they come from other devices: known tags are kept verbatim.
function parseTagsText(text, knownTags) {
  const known = new Set(knownTags || []);
  const seen = new Set();
  const result = [];
  for (const part of text.split(/[,，、\n]+/).map(s => s.trim()).filter(Boolean)) {
    const pieces = known.has(part) ? [part] : part.split(/\s+/).map(s => s.replace(/^[#＃]/, ''));
    for (const tag of pieces) {
      const key = tag.toLowerCase();
      if (!tag || seen.has(key)) continue;
      seen.add(key);
      result.push(tag);
    }
  }
  return result;
}

// Merge tag membership relative to the opened editor. Preserve concurrent
// additions and respect explicit removals from either side.
function mergeEditedTags(text, baseText, remote) {
  const before = baseText ? baseText.split('，') : [];
  const local = parseTagsText(text, before.concat(remote));
  const names = tags => new Set(tags.map(tag => tag.toLowerCase()));
  const original = names(before), current = names(remote), edited = names(local);
  return local.filter(tag => !original.has(tag.toLowerCase()) || current.has(tag.toLowerCase()))
    .concat(remote.filter(tag => !original.has(tag.toLowerCase()) && !edited.has(tag.toLowerCase())));
}

function pushVersion(entryId, title, content, note, createdAt) {
  const vers = versionsForEntry(entryId);
  store.versions.push({
    id: makeId(entryId + '-v'), // unique: two offline phones must not produce the same version id
    entryId: entryId,
    versionNumber: (vers.length ? vers[0].versionNumber : 0) + 1,
    title: title,
    content: content,
    changeNote: note,
    createdAt: createdAt
  });
}

/* PreviewPane Inline Draft & Dirty Detection */
function syncDraftSelectLabels() {
  const projSel = document.getElementById('fieldProject');
  const typeSel = document.getElementById('fieldType');
  byId('fieldContent').classList.toggle('code', typeSel.value === 'code');
  const projOpt = projSel && projSel.options[projSel.selectedIndex];
  const typeOpt = typeSel && typeSel.options[typeSel.selectedIndex];
  document.getElementById('fieldProjectLabel').textContent = projOpt ? projOpt.textContent : '选择分组';
  document.getElementById('fieldTypeLabel').textContent = typeOpt ? typeOpt.textContent : '提示词';
}

function updateDraftPills() {
  byId('draftDonePill').setAttribute('aria-pressed', String(draftIsCompleted));
  byId('draftDonePill').setAttribute('aria-label', draftIsCompleted ? '恢复未完成' : '标记完成');
  byId('draftPinPill').setAttribute('aria-pressed', String(draftIsPinned));
  byId('draftPinPill').setAttribute('aria-label', draftIsPinned ? '取消置顶' : '置顶');
}

function toggleDraftDone() {
  draftIsCompleted = !draftIsCompleted;
  updateDraftPills();
  onInlineDraftMutated();
}

function toggleDraftPin() {
  draftIsPinned = !draftIsPinned;
  updateDraftPills();
  onInlineDraftMutated();
}

function onInlineDraftMutated() {
  const content = document.getElementById('fieldContent').value || '';
  document.getElementById('charCountLabel').textContent = content.length + ' 字';

  clearTimeout(window.__draftTimer);
  window.__draftTimer = setTimeout(saveEditorDraftNow, 400);

  const dirtyBar = byId('dirtySaveBar');
  const now = readEditorFields();
  const dirty = !!editingEntryId && isEditorDirty(now);
  if (dirty !== dirtyBar.classList.contains('visible')) queueFieldReveal();
  byId('editorModal').classList.toggle('dirty', dirty);
  if (dirty) {
    const contentChanged = now.title !== editorBase.title || now.content !== editorBase.content;
    const latestVer = editorHistory ? editorHistory.latest : 1;
    document.getElementById('dirtySaveText').textContent = contentChanged
      ? `将保存为 v${latestVer + 1}`
      : '未保存修改';
    dirtyBar.classList.add('visible');
  } else {
    dirtyBar.classList.remove('visible');
  }
}

function discardInlineDraft() {
  if (editingEntryId) {
    if (isEditorDirty() && !window.confirm('放弃这次修改，恢复已保存的内容？')) return;
    clearEditorDraft();
    openEditorSheet(editingEntryId);
  }
}

function openEditorSheet(entryId) {
  editingEntryId = entryId;
  const projSelect = document.getElementById('fieldProject');
  const item = entryId && store.entries.find(e => e.id === entryId);
  const activeProjects = activeProjectsList().filter(p => !p.isArchived || (item && item.projectId === p.id));
  projSelect.innerHTML = activeProjects.map(p =>
    `<option value="${escapeHtml(p.id)}">${escapeHtml(p.name)}</option>`
  ).join('');

  document.getElementById('editorTitle').textContent = item ? '词条详情' : '新建词条';
  byId('modalCopyBtn').hidden = !item;
  byId('modalCopyBtn').textContent = '复制';
  byId('moreEditorBtn').hidden = !item;
  byId('versionBox').open = false;
  document.getElementById('newEntryActionRow').style.display = item ? 'none' : 'flex';
  document.getElementById('dirtySaveBar').classList.remove('visible');

  if (item) {
    writeEditorFields(editorSnapshot(item));

    const createdStr = formatShortDay(item.createdAt || item.created_at);
    const updatedStr = formatShortDay(item.updatedAt > item.createdAt ? item.updatedAt : item.createdAt);
    const usedStr = item.lastUsedAt
      ? `使用 ${formatRelativeTime(item.lastUsedAt)} (${item.useCount || 0}次)`
      : '未使用';
    const srcHint = item.sourceEntryId ? ' · 来自常用类型' : '';
    const dates = createdStr === updatedStr ? `创建于 ${createdStr}` : `创建于 ${createdStr} · 修改于 ${updatedStr}`;
    document.getElementById('detailMetaLine').textContent = `${dates} · ${usedStr}${srcHint}`;

    renderVersionHistory(item);
  } else {
    editorHistory = null;
    byId('versionList').innerHTML = '';
    const defaultProj = currentTab === 1
      ? BUILTIN_INBOX_ID
      : destinationGroup();
    projSelect.value = defaultProj;
    document.getElementById('fieldType').value = currentTab === 1 ? (entryKindFilter || jotKind) : (entryKindFilter || 'prompt');
    document.getElementById('fieldTitle').value = '';
    document.getElementById('fieldContent').value = '';
    document.getElementById('fieldTags').value = '';
    draftIsCompleted = false;
    draftIsPinned = false;
    document.getElementById('versionPillBadge').textContent = 'v1';
    document.getElementById('detailMetaLine').textContent = '创建后自动保留初始版本';
    document.getElementById('versionBox').style.display = 'none';
  }
  editorBase = readEditorFields(); // after the inputs normalized the values
  syncDraftSelectLabels();
  updateDraftPills();
  onInlineDraftMutated();
  openSheet('editorModal');
  resizeTitle();
}

function renderVersionHistory(item) {
  const versions = versionsForEntry(item.id);
  const latest = versions.length ? versions[0].versionNumber || 1 : 1;
  editorHistory = { item, versions, latest, shown: 0 };
  byId('versionPillBadge').textContent = 'v' + latest;
  byId('versionBox').style.display = versions.length ? 'block' : 'none';
  byId('versionCountLabel').textContent = versions.length + ' 个版本';
  byId('versionList').innerHTML = '';
  showMoreVersions();
}

function showMoreVersions() {
  if (!editorHistory) return;
  const { item, versions, shown } = editorHistory;
  const batch = versions.slice(shown, shown + 10);
  editorHistory.shown += batch.length;
  byId('moreVersions').hidden = editorHistory.shown >= versions.length;
  byId('versionList').insertAdjacentHTML('beforeend', batch.map(v => {
    const vNum = v.versionNumber || v.version_number || 1;
    const note = v.changeNote || v.change_note || '历史快照';
    const time = formatFullDateTime(v.createdAt || v.created_at);
    const content = String(v.content || '');
    const isSame = content === item.content && v.title === item.title;
    const preview = excerpt(content, 0, 360);
    return `
      <div class="version-card">
        <div class="version-card-top">
          <span class="version-num">v${vNum}</span>
          <span class="version-time">${escapeHtml(time)}</span>
          <span class="version-note">${escapeHtml(note)}</span>
          <span class="version-chars">${content.length} 字</span>
        </div>
        <strong class="version-title">${escapeHtml(v.title)}</strong>
        <div class="version-snippet">${escapeHtml(preview)}</div>
        <div class="version-actions">
          ${content.length > preview.length ? `<button class="mini-pill-btn" data-action="expand-version" aria-expanded="false" data-version-id="${escapeHtml(v.id)}">展开全文</button>` : ''}
          <button class="mini-pill-btn" data-action="copy-version" data-version-id="${escapeHtml(v.id)}">复制</button>
          ${isSame
            ? `<span style="font-size:12px;color:var(--text-muted);">当前版本</span>`
            : `<button class="mini-pill-btn primary" data-action="rollback-version" data-entry-id="${escapeHtml(item.id)}" data-version-id="${escapeHtml(v.id)}">恢复此版本</button>`
          }
        </div>
      </div>
    `;
  }).join(''));
}

function toggleVersionText(button) {
  const version = editorHistory && editorHistory.versions.find(v => v.id === button.dataset.versionId);
  if (!version) return;
  const open = button.getAttribute('aria-expanded') !== 'true';
  const body = button.closest('.version-card').querySelector('.version-snippet');
  body.textContent = open ? version.content : excerpt(version.content, 0, 360);
  body.scrollTop = 0;
  button.setAttribute('aria-expanded', String(open));
  button.textContent = open ? '收起' : '展开全文';
}

function copyVersionContent(versionId) {
  const targetVer = (store.versions || []).find(v => v.id === versionId);
  if (!targetVer) return;
  return writeSystemClipboard(targetVer.title, targetVer.content,
    () => showToast('已复制 v' + (targetVer.versionNumber || 1) + ' 内容'));
}

function rollbackToVersion(entryId, versionId) {
  const item = (store.entries || []).find(e => e.id === entryId);
  const targetVer = (store.versions || []).find(v => v.id === versionId);
  if (!item || !targetVer) return;

  if (isEditorDirty() && !window.confirm('恢复历史版本会放弃当前未保存的修改，是否继续？')) return;

  const now = nextUpdatedAt(item);
  const latest = versionsForEntry(entryId)[0];
  if (!latest || latest.content !== item.content || latest.title !== item.title) {
    pushVersion(entryId, item.title, item.content, '恢复前自动留存当前版本', now);
  }
  item.title = targetVer.title;
  item.content = targetVer.content;
  item.updatedAt = now;
  pushVersion(entryId, item.title, item.content, '恢复至 v' + (targetVer.versionNumber || 1), now);

  clearEditorDraft();
  persistStore(true);
  openEditorSheet(entryId);
  render();
  afterStoreCommit(() => showToast('已恢复至 v' + (targetVer.versionNumber || 1)));
}

function saveCurrentEntry() {
  const draft = readEditorFields();
  if (!draft.projectId) {
    showToast('原分组已不可用，请重新选择分组');
    byId('fieldProject').focus();
    return;
  }
  if (!draft.content.trim()) {
    showToast('请输入正文内容');
    byId('fieldContent').focus();
    return;
  }
  // Only blank edges are dropped; leading indentation of the first line belongs to the content.
  const content = draft.content.replace(/^(?:[ \t]*\r?\n)+/, '').trimEnd();
  const title = draft.title.trim() || autoEntryTitle(content);
  const projectId = draft.projectId;
  const type = draft.type;
  const item = editingEntryId ? (store.entries || []).find(e => e.id === editingEntryId) : null;
  if ((!item || projectId !== editorBase.projectId) && !canSaveToGroup(projectId)) return;
  const protect = { slot: editorDrafts, draft: { entryId: editingEntryId, base: editorBase, fields: draft } };

  if (item) {
    const base = editorBase;
    const previous = { ...item };
    const versionCount = store.versions.length;
    const wasDeleted = !!item.deletedAt;
    const remoteText = { title: item.title || '', content: item.content || '' };
    // Textareas normalize CRLF. Compare normalized values, but preserve the exact
    // bytes from the other device when a field wasn't edited on this phone.
    const edited = { title: draft.title !== base.title, content: draft.content !== base.content };
    const merged = { ...remoteText };
    const conflicts = [];
    for (const key of ['title', 'content']) {
      if (!edited[key]) continue;
      const local = key === 'title' ? title : content;
      const remote = remoteText[key].replace(/\r\n?/g, '\n');
      if (remote === local) continue;
      if (remote !== base[key].replace(/\r\n?/g, '\n')) {
        conflicts.push(key === 'title' ? '标题' : '正文');
      }
      merged[key] = local;
    }
    const moved = draft.projectId !== base.projectId && item.projectId !== base.projectId && item.projectId !== draft.projectId;
    const retyped = draft.type !== base.type && item.type !== base.type && item.type !== draft.type;
    if ((moved || retyped) && !window.confirm(
      '其他设备也修改了' + [moved && '分组', retyped && '类型'].filter(Boolean).join('和') + '。要使用手机上的选择吗？取消可继续编辑。'
    )) {
      saveEditorDraftNow();
      return;
    }
    if (conflicts.length && !window.confirm(
      '其他设备也修改了' + conflicts.join('和') + '。保存手机上的修改并把另一版留在历史中？取消可继续编辑。'
    )) {
      saveEditorDraftNow();
      return;
    }
    const now = nextUpdatedAt(item);

    // Fields the user did not touch keep whatever a sync brought in while the sheet was open.
    if (draft.projectId !== base.projectId) item.projectId = projectId;
    if (draft.type !== base.type) item.type = type;
    if (draft.tagsText !== base.tagsText) item.tags = mergeEditedTags(draft.tagsText, base.tagsText, item.tags);
    if (draft.isCompleted !== base.isCompleted) item.isCompleted = draft.isCompleted;
    if (draft.isPinned !== base.isPinned) item.isPinned = draft.isPinned;
    if (merged.title !== remoteText.title || merged.content !== remoteText.content) {
      const known = versionsForEntry(item.id)
        .some(v => v.title === remoteText.title && v.content === remoteText.content);
      if (!known) pushVersion(item.id, remoteText.title, remoteText.content, '保存前自动留存', item.updatedAt);
      item.title = merged.title;
      item.content = merged.content;
      pushVersion(item.id, merged.title, merged.content, '编辑保存', now);
    }
    item.deletedAt = null;
    item.updatedAt = now;

    if (!persistEntry(item, protect)) {
      Object.assign(item, previous);
      store.versions.length = versionCount;
      saveEditorDraftNow();
      return;
    }
    clearEditorDraft();
    openEditorSheet(item.id);
    render();
    afterStoreCommit(() => {
      if (wasDeleted) showBanner('该词条已在其他设备删除，已恢复并保存你的修改');
      else if (conflicts.length) showBanner('已保存修改，其他设备的版本可在历史中查看');
      else showToast('已保存修改');
    });
  } else {
    const created = createLocalEntry({
      projectId, title, content, type, tags: parseTagsText(draft.tagsText), isPinned: draft.isPinned, isCompleted: draft.isCompleted
    }, '新建词条', 'mob-', protect);
    if (!created) {
      saveEditorDraftNow();
      return;
    }
    clearEditorDraft();
    closeModals();
    const visible = revealCreatedEntry(created.id);
    afterStoreCommit(() => showCreatedEntry(created, visible));
  }
}

function deleteCurrentEntry() {
  if (!editingEntryId) return;
  const targetId = editingEntryId;
  if (isEditorDirty() && !confirm('删除会丢弃未保存的修改，确定删除这条内容吗？')) return;
  clearEditorDraft();
  closeModals();
  softDeleteEntryWithUndo(targetId);
}

/* Clone Entry to Another Project */
function openCloneCurrentEntryModal() {
  if (!editingEntryId) return;
  if (isEditorDirty()) {
    showToast('请先保存修改再克隆');
    return;
  }
  const item = (store.entries || []).find(e => e.id === editingEntryId);
  if (!item) return;
  const targets = activeProjectsList().filter(p => !(p.isArchived || p.is_archived) && p.id !== (item.projectId || item.project_id));
  const listEl = document.getElementById('cloneTargetList');
  if (targets.length === 0) {
    listEl.innerHTML = `<div style="color:var(--text-muted);padding:12px 0;">暂无其他可用分组</div>`;
  } else {
    listEl.innerHTML = targets.map(t => `
      <button data-action="clone-entry" data-entry-id="${escapeHtml(item.id)}" data-project-id="${escapeHtml(t.id)}">
        ${escapeHtml(t.name)}<span>克隆</span>
      </button>
    `).join('');
  }
  openSheet('cloneModal');
}

function cloneEntryToProject(entryId, targetProjectId) {
  const src = (store.entries || []).find(e => e.id === entryId);
  if (!src || src.deletedAt) return showToast('原词条已删除');
  if (!canSaveToGroup(targetProjectId)) return;
  const clone = createLocalEntry({
    projectId: targetProjectId, title: src.title, content: src.content,
    type: src.type || 'prompt', sourceEntryId: src.id, tags: (src.tags || []).slice()
  }, '克隆自「' + projectNameById(src.projectId) + '」', 'clone-');
  if (!clone) return;
  if (byId('cloneModal').classList.contains('open')) requestCloseTopModal();
  render();
  afterStoreCommit(() => showToast('已克隆到「' + projectNameById(targetProjectId) + '」'));
}

/* Clipboard Quick Create & Reference Assembly Window */
function canSaveToGroup(id) {
  if (id === BUILTIN_INBOX_ID || activeProjectsList().some(p => p.id === id && !p.isArchived)) return true;
  showToast('目标分组已归档或删除，请重新选择');
  return false;
}

let clipboardTargetId = null;
function refreshClipboardPreview() {
  const native = !!(window.AndroidBridge && AndroidBridge.readClipboardText);
  clipboardPreviewText = native ? readSystemClipboard() : '';
  for (const id of ['refClipboardPreview', 'quickClipPreview']) {
    const box = byId(id);
    box.readOnly = native;
    box.placeholder = native ? '剪贴板为空' : '在这里粘贴内容';
    box.value = clipboardPreviewText;
    box.scrollTop = 0;
  }
  byId('refClipRefresh').hidden = !native;
  byId('quickClipRefresh').hidden = !native;
}

function openClipboardMenuSheet() {
  clipboardTargetId = destinationGroup();
  byId('clipTarget').textContent = projectNameById(clipboardTargetId);
  refreshClipboardPreview();
  openSheet('clipboardMenuModal');
}

function createEntryFromText(text, targetProjectId, type) {
  const trimmed = (text || '').trim();
  if (!trimmed) {
    showToast('剪贴板内容为空');
    return false;
  }
  if (!canSaveToGroup(targetProjectId)) return false;
  const title = autoEntryTitle(trimmed);
  const created = createLocalEntry({
    projectId: targetProjectId, title, content: text, type
  }, '从剪贴板导入', 'clip-');
  if (!created) return false;
  if (!byId('clipboardMenuModal').classList.contains('open')) render();
  return created;
}

function quickCreateFromClipboard(targetMode, type) {
  const targetId = targetMode === 'inbox'
    ? BUILTIN_INBOX_ID
    : clipboardTargetId;
  const created = createEntryFromText(clipboardPreviewText, targetId, type);
  if (!created) return;
  closeModals();
  const visible = revealCreatedEntry(created.id);
  afterStoreCommit(() => showCreatedEntry(created, visible));
}

function openReferenceModal() {
  byId('refClipboard').open = false;
  const projs = activeProjectsList().filter(p => !(p.isArchived || p.is_archived));
  const srcSel = document.getElementById('refSourceSelect');
  srcSel.innerHTML = `<option value="${ALL_PROJECTS_ID}">全部来源</option>` +
    projs.map(p => `<option value="${escapeHtml(p.id)}">${escapeHtml(p.name)}</option>`).join('');

  const tgtSel = document.getElementById('refTargetSelect');
  const defaultTgt = destinationGroup();
  tgtSel.innerHTML = projs.map(p =>
    `<option value="${escapeHtml(p.id)}" ${p.id === defaultTgt ? 'selected' : ''}>${escapeHtml(p.name)}</option>`
  ).join('');

  renderReferenceWindow();
  openSheet('referenceModal');
}

// Avoid putting up to 100 complete bodies in the DOM for a collapsed list.
function toggleReferenceText(details) {
  const body = details.querySelector('.ref-full');
  const entry = details.open && store.entries.find(item =>
    item.id === details.dataset.entryId && !item.deletedAt && !item.deleted_at);
  body.textContent = entry ? entry.content : '';
}

function renderReferenceWindow() {
  const srcId = document.getElementById('refSourceSelect').value || ALL_PROJECTS_ID;
  const tgtId = document.getElementById('refTargetSelect').value || 'default-general';
  const query = parseEntryQuery(byId('refSearchInput').value);

  const visible = new Map(activeProjectsList().filter(p => !p.isArchived).map(p => [p.id, p.name]));
  let items = activeEntriesList().filter(e => visible.has(e.projectId));
  if (srcId !== ALL_PROJECTS_ID) {
    items = items.filter(e => (e.projectId || e.project_id) === srcId);
  }
  items = items.filter(e => matchesEntryQuery(e, query));

  const listEl = document.getElementById('refEntryList');
  if (items.length === 0) {
    listEl.innerHTML = `<div class="empty-state"><span>没有匹配的参考词条</span></div>`;
    return;
  }

  const REF_LIMIT = 100;
  const hiddenCount = items.length - REF_LIMIT;
  listEl.innerHTML = items.slice(0, REF_LIMIT).map(item => {
    const sName = visible.get(item.projectId || item.project_id);
    const inTarget = (item.projectId || item.project_id) === tgtId;
    const display = entryPresentation(item, query);
    const summary = (display.tag ? display.tag + ' ' : '') + display.preview;
    return `
      <div class="ref-row">
        <details class="reference-text" data-entry-id="${escapeHtml(item.id)}" ontoggle="toggleReferenceText(this)">
          <summary>
            <span class="entry-title">${display.heading}</span>${icon('down')}
            ${summary ? `<span class="ref-content${display.match ? ' match' : ''}">${summary}</span>` : ''}
          </summary>
          <div class="ref-full"></div>
        </details>
        <div class="ref-actions">
          <span class="ref-source">${escapeHtml(sName)}</span>
          <button class="mini-pill-btn" data-action="copy-entry" data-entry-id="${escapeHtml(item.id)}">复制</button>
          <button class="mini-pill-btn primary" data-action="ref-clone-entry" data-entry-id="${escapeHtml(item.id)}" data-project-id="${escapeHtml(tgtId)}">${inTarget ? '再次克隆' : '克隆'}</button>
        </div>
      </div>
    `;
  }).join('') + (hiddenCount > 0
    ? `<div class="empty-state"><span>还有 ${hiddenCount} 条未显示，请用搜索或来源缩小范围</span></div>`
    : '');
}

function importClipboardToInboxTodo() {
  if (createEntryFromText(clipboardPreviewText, BUILTIN_INBOX_ID, 'todo')) {
    renderReferenceWindow();
    afterStoreCommit(() => showToast('已记入「速记与待办」'));
  }
}

function importClipboardToRefTarget() {
  const tgtId = document.getElementById('refTargetSelect').value || 'default-general';
  if (createEntryFromText(clipboardPreviewText, tgtId, 'prompt')) {
    renderReferenceWindow();
    afterStoreCommit(() => showToast('已存入「' + projectNameById(tgtId) + '」'));
  }
}

/* Group Management (Create / Rename / Switch Kind / Archive / Delete) */
let groupBase = null;
function confirmDiscardGroupChanges() {
  if (!groupBase) return true;
  const name = byId('groupModalName').value.trim();
  const kind = byId('groupModalKind').value;
  const dirty = name !== groupBase.name || (editingGroupId && kind !== groupBase.kind);
  return !dirty || window.confirm('放弃未保存的分组修改？');
}

function openGroupManagerModal(groupId) {
  editingGroupId = groupId;
  const grp = groupId ? activeProjectsList().find(p => p.id === groupId) : null;
  document.getElementById('groupModalTitle').textContent = grp ? '编辑分组' : '新建分组';
  document.getElementById('groupModalName').value = grp ? grp.name : '';
  document.getElementById('groupModalKind').value = grp
    ? (grp.groupKindRaw || grp.group_kind || 'project')
    : (currentTab === 2 ? 'category' : 'project');

  const isProtected = grp && (grp.id === BUILTIN_INBOX_ID || grp.isDefault);
  groupBase = { name: byId('groupModalName').value.trim(), kind: byId('groupModalKind').value };
  byId('groupModalKind').disabled = !!isProtected;
  document.getElementById('groupDeleteBtn').style.display = (grp && !isProtected) ? 'inline-flex' : 'none';
  document.getElementById('groupArchiveBtn').style.display = (grp && !isProtected) ? 'inline-flex' : 'none';
  if (grp && !isProtected) {
    document.getElementById('groupArchiveBtn').textContent = (grp.isArchived || grp.is_archived) ? '取消归档' : '归档';
  }
  openSheet('groupModal');
  if (!grp) byId('groupModalName').focus();
}

function saveEditingGroup() {
  const name = (document.getElementById('groupModalName').value || '').trim();
  const kind = document.getElementById('groupModalKind').value || 'project';
  if (!name) {
    showToast('请输入分组名称');
    return;
  }
  const now = new Date().toISOString();
  let savedId = editingGroupId;
  if (editingGroupId) {
    const grp = activeProjectsList().find(p => p.id === editingGroupId);
    if (!grp) return showToast('该分组已删除，请重新选择');
    grp.name = name;
    if (grp.id !== BUILTIN_INBOX_ID && !grp.isDefault) grp.groupKindRaw = kind;
    grp.updatedAt = nextUpdatedAt(grp);
  } else {
    const newProj = {
      id: makeId('grp-'),
      name: name,
      isDefault: false,
      groupKindRaw: kind,
      isArchived: false,
      iconName: kind === 'category' ? 'square.grid.2x2' : 'folder',
      sortOrder: store.projects.length,
      createdAt: now,
      updatedAt: now,
      deletedAt: null
    };
    store.projects.push(newProj);
    savedId = newProj.id;
  }
  persistStore(true);
  closeModals();
  if (mainSegment === 'library' && currentTab >= 2 && (savedId !== selectedGroupId || kind !== groupBase.kind)) {
    const targetTab = kind === 'category' ? 2 : 3;
    lastGroup[targetTab] = savedId;
    selectedGroupId = savedId;
    entryKindFilter = entryTagFilter = null;
    switchTab(targetTab);
  } else {
    if (mainSegment === 'settings') renderSettingsView();
    render();
  }
  afterStoreCommit(() => showToast('已保存分组：' + name));
}

function archiveEditingGroup() {
  if (!editingGroupId) return;
  const grp = (store.projects || []).find(p => p.id === editingGroupId);
  if (!grp || grp.isDefault || grp.id === BUILTIN_INBOX_ID || !confirmDiscardGroupChanges()) return;
  grp.isArchived = !(grp.isArchived || grp.is_archived);
  grp.updatedAt = nextUpdatedAt(grp);
  persistStore(true);
  closeModals();
  if (mainSegment === 'settings') renderSettingsView();
  render();
  afterStoreCommit(() => showToast(grp.isArchived ? '已归档：' + grp.name : '已恢复：' + grp.name));
}

function deleteEditingGroup() {
  if (!editingGroupId) return;
  const grp = (store.projects || []).find(p => p.id === editingGroupId);
  if (!grp || grp.id === BUILTIN_INBOX_ID || grp.isDefault) return;
  const now = new Date().toISOString();
  if (!confirm(`删除“${grp.name}”并把其中的词条移到默认分组？`)) return;
  grp.deletedAt = now;
  grp.updatedAt = nextUpdatedAt(grp);
  // Migrate active entries to active default project
  const fallbackDefaultId = ((store.projects || []).find(p => p.isDefault && !p.deletedAt) || {}).id || 'default-general';
  for (const e of (store.entries || [])) {
    if (!e.deletedAt && (e.projectId || e.project_id) === grp.id) {
      e.projectId = fallbackDefaultId;
      e.updatedAt = nextUpdatedAt(e);
    }
  }
  selectedGroupId = null;
  persistStore(true);
  closeModals();
  if (mainSegment === 'settings') renderSettingsView();
  render();
  afterStoreCommit(() => showBanner('已删除分组「' + grp.name + '」，所属词条已迁移至通用项目'));
}

function clearCompletedTodos() {
  const groups = new Set(activeProjectsList().filter(p => !p.isArchived).map(p => p.id));
  const completed = activeEntriesList().filter(e => e.isCompleted && e.type === 'todo' && groups.has(e.projectId));
  if (completed.length === 0) {
    showToast('当前没有已完成的待办');
    return;
  }
  if (!window.confirm(`清理未归档分组中的 ${completed.length} 条已完成待办？同步时会删除云端对应记录。`)) {
    return;
  }
  const now = new Date().toISOString();
  const previousTimes = completed.map(e => e.updatedAt);
  const previousPermission = pendingAllowMassDelete;
  const previousDeleteAt = pendingDeleteAt;
  for (const e of completed) {
    e.deletedAt = now;
    e.updatedAt = nextUpdatedAt(e);
  }
  authorizeDeletion(now);
  if (!persistStore(true, true, { reversible: true })) {
    completed.forEach((e, i) => { e.deletedAt = null; e.updatedAt = previousTimes[i]; });
    pendingAllowMassDelete = previousPermission;
    pendingDeleteAt = previousDeleteAt;
    saveSyncRuntimeState();
    return;
  }
  if (mainSegment === 'settings') renderSettingsView();
  render();
  afterStoreCommit(() => showBanner(`已清理 ${completed.length} 条已完成待办`));
}

function resizeTitle() {
  const input = byId('fieldTitle');
  if (/[\r\n]/.test(input.value)) input.value = input.value.replace(/[\r\n]+/g, ' ');
  input.style.height = 'auto';
  input.style.height = input.scrollHeight + 'px';
}
