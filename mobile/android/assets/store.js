const BUILTIN_INBOX_ID = 'builtin-inbox';
const ALL_PROJECTS_ID = '__all_projects__';

let store = {
  schemaVersion: 2,
  deviceId: 'android-mobile',
  exportedAt: new Date().toISOString(),
  projects: [],
  entries: [],
  versions: []
};

// Built-in samples carry an ancient updatedAt so that they always lose against anything already in the cloud.
const SEED_UPDATED_AT = '2000-01-01T00:00:00.000Z';

function defaultSeedStore() {
  const now = new Date().toISOString();
  return {
    schemaVersion: 2,
    deviceId: 'android-mobile-' + Math.random().toString(36).slice(2, 8),
    exportedAt: now,
    projects: [
      {
        id: BUILTIN_INBOX_ID,
        name: '速记与待办',
        isDefault: false,
        groupKindRaw: 'inbox',
        isArchived: false,
        iconName: 'checklist',
        sortOrder: -10,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null
      },
      {
        id: 'default-general',
        name: '通用项目',
        isDefault: true,
        groupKindRaw: 'category',
        isArchived: false,
        iconName: 'square.grid.2x2',
        sortOrder: 0,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null
      },
      {
        id: 'cat-dev',
        name: '开发类',
        isDefault: false,
        groupKindRaw: 'category',
        isArchived: false,
        iconName: 'hammer',
        sortOrder: 1,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null
      },
      {
        id: 'proj-sample',
        name: 'PromptPanel 桌面协同',
        isDefault: false,
        groupKindRaw: 'project',
        isArchived: false,
        iconName: 'folder',
        sortOrder: 10,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null
      }
    ],
    entries: [
      {
        id: 'seed-todo-1',
        projectId: BUILTIN_INBOX_ID,
        title: '在手机上同步词库',
        content: '打开“设置”里的“云端同步”，扫描 Mac 上的配对码，或粘贴同步配置。',
        type: 'todo',
        isPinned: true,
        isCompleted: false,
        sortOrder: 0,
        useCount: 1,
        lastUsedAt: now,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null,
        sourceEntryId: null,
        tags: ['同步', '入门']
      },
      {
        id: 'seed-note-1',
        projectId: BUILTIN_INBOX_ID,
        title: 'Mac 快捷键速查',
        content: '默认按 ⌥2 打开快捷面板，输入关键词搜索，用方向键选择词条，回车粘贴。',
        type: 'note',
        isPinned: false,
        isCompleted: false,
        sortOrder: 1,
        useCount: 3,
        lastUsedAt: now,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null,
        sourceEntryId: null,
        tags: ['快捷键', '桌面协同']
      },
      {
        id: 'seed-prompt-1',
        projectId: 'default-general',
        title: '代码审查与边界检查',
        content: '请审查以下代码改动，重点检查：\n1. 并发安全与主线程阻塞风险\n2. 异常路径与数据回滚完整性\n3. 边界条件与空值处理\n4. 与既有架构约定的契合度',
        type: 'prompt',
        isPinned: true,
        isCompleted: false,
        sortOrder: 0,
        useCount: 18,
        lastUsedAt: now,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null,
        sourceEntryId: null,
        tags: ['代码审查', '开发']
      },
      {
        id: 'seed-reply-1',
        projectId: 'default-general',
        title: '版本发布说明与验证清单模板',
        content: '本次更新已完成构建与签名校验：\n- 变更摘要：统一桌面与移动端视觉规范及同步协议\n- 回归项：云端增量同步、冲突留存、JSON 导入导出',
        type: 'reply',
        isPinned: false,
        isCompleted: false,
        sortOrder: 1,
        useCount: 5,
        lastUsedAt: now,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null,
        sourceEntryId: null,
        tags: ['发布', '模板']
      },
      {
        id: 'seed-code-1',
        projectId: 'cat-dev',
        title: 'CloudSyncService 健康检查 cURL 命令',
        content: 'curl -sS -H "Authorization: Bearer YOUR_TOKEN_12_CHARS" https://sync.example.com/v1/health | jq .',
        type: 'code',
        isPinned: false,
        isCompleted: false,
        sortOrder: 0,
        useCount: 7,
        lastUsedAt: now,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null,
        sourceEntryId: null,
        tags: ['运维', 'API']
      },
      {
        id: 'seed-proj-1',
        projectId: 'proj-sample',
        title: '多设备同步规范',
        content: '桌面端与 Android 端统一采用 schemaVersion: 2 信封结构，包含 projects / entries / versions 三组全量与增量墓碑快照，冲突修改自动留存历史版本。',
        type: 'prompt',
        isPinned: true,
        isCompleted: false,
        sortOrder: 0,
        useCount: 11,
        lastUsedAt: now,
        createdAt: now,
        updatedAt: SEED_UPDATED_AT,
        deletedAt: null,
        sourceEntryId: 'seed-prompt-1',
        tags: ['协议', '跨端']
      }
    ],
    versions: [
      {
        id: 'seed-todo-1-v1',
        entryId: 'seed-todo-1',
        versionNumber: 1,
        title: '在手机上同步词库',
        content: '打开“设置”里的“云端同步”，扫描 Mac 上的配对码，或粘贴同步配置。',
        changeNote: '初始版本',
        createdAt: now
      },
      {
        id: 'seed-note-1-v1',
        entryId: 'seed-note-1',
        versionNumber: 1,
        title: 'Mac 快捷键速查',
        content: '默认按 ⌥2 打开快捷面板，输入关键词搜索，用方向键选择词条，回车粘贴。',
        changeNote: '初始版本',
        createdAt: now
      },
      {
        id: 'seed-prompt-1-v1',
        entryId: 'seed-prompt-1',
        versionNumber: 1,
        title: '代码审查与边界检查',
        content: '请审查以下代码改动，重点检查：\n1. 并发安全与主线程阻塞风险\n2. 异常路径与数据回滚完整性\n3. 边界条件与空值处理',
        changeNote: '初始版本',
        createdAt: now
      },
      {
        id: 'seed-prompt-1-v2',
        entryId: 'seed-prompt-1',
        versionNumber: 2,
        title: '代码审查与边界检查',
        content: '请审查以下代码改动，重点检查：\n1. 并发安全与主线程阻塞风险\n2. 异常路径与数据回滚完整性\n3. 边界条件与空值处理\n4. 与既有架构约定的契合度',
        changeNote: '补充架构契合度检查项',
        createdAt: now
      },
      {
        id: 'seed-reply-1-v1',
        entryId: 'seed-reply-1',
        versionNumber: 1,
        title: '版本发布说明与验证清单模板',
        content: '本次更新已完成构建与签名校验：\n- 变更摘要：统一桌面与移动端视觉规范及同步协议\n- 回归项：云端增量同步、冲突留存、JSON 导入导出',
        changeNote: '初始版本',
        createdAt: now
      },
      {
        id: 'seed-code-1-v1',
        entryId: 'seed-code-1',
        versionNumber: 1,
        title: 'CloudSyncService 健康检查 cURL 命令',
        content: 'curl -sS -H "Authorization: Bearer YOUR_TOKEN_12_CHARS" https://sync.example.com/v1/health | jq .',
        changeNote: '初始版本',
        createdAt: now
      },
      {
        id: 'seed-proj-1-v1',
        entryId: 'seed-proj-1',
        versionNumber: 1,
        title: '多设备同步规范',
        content: '桌面端与 Android 端统一采用 schemaVersion: 2 信封结构，包含 projects / entries / versions 三组全量与增量墓碑快照，冲突修改自动留存历史版本。',
        changeNote: '克隆自「通用项目」并定制',
        createdAt: now
      }
    ]
  };
}

// Used when existing data could not be read: only the two system groups, no samples.
function emptyBaseStore() {
  const seed = defaultSeedStore();
  seed.projects = seed.projects.filter(p => p.id === BUILTIN_INBOX_ID || p.isDefault);
  seed.entries = [];
  seed.versions = [];
  return seed;
}

function parseIsoEpochMs(iso) {
  if (!iso) return 0;
  const ms = Date.parse(String(iso));
  return Number.isFinite(ms) ? ms : 0;
}

// updatedAt must grow even when this device's clock is behind the one that wrote the record last,
// otherwise a later edit would lose the last-writer-wins comparison.
function nextUpdatedAt(record) {
  return new Date(Math.max(Date.now(), parseIsoEpochMs(record && record.updatedAt) + 1)).toISOString();
}

function makeId(prefix = 'mob-') {
  try {
    if (window.crypto && typeof window.crypto.randomUUID === 'function') {
      return prefix + window.crypto.randomUUID();
    }
  } catch (e) {}
  return prefix + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
}

function pickNewerSide(rec) {
  const cu = String(rec.updatedAt || '');
  const su = String(rec.updated_at || '');
  if (cu && su) return parseIsoEpochMs(cu) >= parseIsoEpochMs(su);
  return !!cu;
}

function pickPairField(rec, camelKey, snakeKey, preferCamel, fallback, allowNull = false) {
  const k1 = preferCamel ? camelKey : snakeKey;
  const k2 = preferCamel ? snakeKey : camelKey;
  if (k1 in rec && (rec[k1] !== undefined && (allowNull || rec[k1] !== null || !(k2 in rec)))) return rec[k1];
  if (k2 in rec && rec[k2] !== undefined) return rec[k2];
  return fallback;
}

function normalizeProject(raw) {
  if (!raw || typeof raw !== 'object') return raw;
  const p = Object.assign({}, raw);
  const preferCamel = pickNewerSide(p);
  const cu = String(p.updatedAt || '');
  const su = String(p.updated_at || '');
  const resolvedUpdated = (cu && su) ? (parseIsoEpochMs(cu) >= parseIsoEpochMs(su) ? cu : su) : (cu || su || new Date().toISOString());
  const isDef = !!pickPairField(p, 'isDefault', 'is_default', preferCamel, false);
  p.isDefault = isDef;
  p.groupKindRaw = preferCamel
    ? (p.groupKindRaw || p.groupKind || p.group_kind || (isDef ? 'category' : 'project'))
    : (p.group_kind || p.groupKindRaw || p.groupKind || (isDef ? 'category' : 'project'));
  if (p.groupKindRaw === 'builtin-inbox') p.groupKindRaw = 'inbox'; // server and macOS spelling
  p.isArchived = !!pickPairField(p, 'isArchived', 'is_archived', preferCamel, false);
  p.iconName = pickPairField(p, 'iconName', 'icon_name', preferCamel, null, true);
  p.sortOrder = Number(pickPairField(p, 'sortOrder', 'sort_order', preferCamel, 0)) || 0;
  p.createdAt = String(pickPairField(p, 'createdAt', 'created_at', preferCamel, resolvedUpdated) || resolvedUpdated);
  p.updatedAt = resolvedUpdated;
  p.deletedAt = pickPairField(p, 'deletedAt', 'deleted_at', preferCamel, null, true);
  delete p.is_default;
  delete p.group_kind;
  delete p.groupKind;
  delete p.is_archived;
  delete p.icon_name;
  delete p.sort_order;
  delete p.created_at;
  delete p.updated_at;
  delete p.deleted_at;
  return p;
}

function normalizeEntry(raw) {
  if (!raw || typeof raw !== 'object') return raw;
  const e = Object.assign({}, raw);
  const preferCamel = pickNewerSide(e);
  const cu = String(e.updatedAt || '');
  const su = String(e.updated_at || '');
  const resolvedUpdated = (cu && su) ? (parseIsoEpochMs(cu) >= parseIsoEpochMs(su) ? cu : su) : (cu || su || new Date().toISOString());
  e.projectId = String(pickPairField(e, 'projectId', 'project_id', preferCamel, BUILTIN_INBOX_ID) || BUILTIN_INBOX_ID);
  e.isPinned = !!pickPairField(e, 'isPinned', 'is_pinned', preferCamel, false);
  e.isCompleted = !!pickPairField(e, 'isCompleted', 'is_completed', preferCamel, false);
  e.sortOrder = Number(pickPairField(e, 'sortOrder', 'sort_order', preferCamel, 0)) || 0;
  e.useCount = Math.max(Number(e.useCount || 0) || 0, Number(e.use_count || 0) || 0);
  const luc = e.lastUsedAt || null;
  const lus = e.last_used_at || null;
  e.lastUsedAt = (luc && lus) ? (parseIsoEpochMs(luc) >= parseIsoEpochMs(lus) ? luc : lus) : (luc || lus || null);
  e.createdAt = String(pickPairField(e, 'createdAt', 'created_at', preferCamel, resolvedUpdated) || resolvedUpdated);
  e.updatedAt = resolvedUpdated;
  e.deletedAt = pickPairField(e, 'deletedAt', 'deleted_at', preferCamel, null, true);
  e.sourceEntryId = pickPairField(e, 'sourceEntryId', 'source_entry_id', preferCamel, null, true);
  e.tags = Array.isArray(e.tags) ? e.tags : [];
  delete e.project_id;
  delete e.is_pinned;
  delete e.is_completed;
  delete e.sort_order;
  delete e.use_count;
  delete e.last_used_at;
  delete e.created_at;
  delete e.updated_at;
  delete e.deleted_at;
  delete e.source_entry_id;
  return e;
}

function normalizeVersion(raw) {
  if (!raw || typeof raw !== 'object') return raw;
  const v = Object.assign({}, raw);
  v.entryId = String(v.entryId || v.entry_id || '');
  v.versionNumber = Number(v.versionNumber || v.version_number || 1) || 1;
  v.changeNote = v.changeNote !== undefined ? v.changeNote : (v.change_note !== undefined ? v.change_note : null);
  v.createdAt = String(v.createdAt || v.created_at || new Date().toISOString());
  delete v.entry_id;
  delete v.version_number;
  delete v.change_note;
  delete v.created_at;
  return v;
}

function normalizeStore() {
  store.projects = (store.projects || []).map(normalizeProject);
  store.entries = (store.entries || []).map(normalizeEntry);
  store.versions = (store.versions || []).map(normalizeVersion);
}

let lastDeletedEntryId = null;
let lastCreatedEntryId = null;
let hasPendingStoreFlush = false;
let lastRenderContextKey = '';
let lastListScrollTimeMs = 0;
const SYNC_META_STORAGE_KEY = 'promptpanel_sync_runtime_v1';
let localMutationSeq = 0;
let lastSyncedMutationSeq = -1;
let lastSyncedRevision = null;
let lastSyncedTargetId = null;
let sessionCredentials = null;
let pendingAllowMassDelete = false;
let usageDirty = false;
let syncAuthPaused = false;
let lastSyncReportText = '';

function loadSyncRuntimeState() {
  try {
    const raw = localStorage.getItem(SYNC_META_STORAGE_KEY);
    if (!raw) return;
    const obj = JSON.parse(raw);
    if (!obj || typeof obj !== 'object') return;
    if (typeof obj.localMutationSeq === 'number') localMutationSeq = obj.localMutationSeq;
    if (typeof obj.lastSyncedMutationSeq === 'number') lastSyncedMutationSeq = obj.lastSyncedMutationSeq;
    if (typeof obj.lastSyncedRevision === 'number') lastSyncedRevision = obj.lastSyncedRevision;
    if (typeof obj.lastSyncedTargetId === 'string') lastSyncedTargetId = obj.lastSyncedTargetId;
    if (typeof obj.usageDirty === 'boolean') usageDirty = obj.usageDirty;
    pendingAllowMassDelete = obj.pendingAllowMassDelete === true;
    if (typeof obj.lastSyncReportText === 'string') lastSyncReportText = obj.lastSyncReportText;
  } catch (e) {}
}

function saveSyncRuntimeState() {
  try {
    localStorage.setItem(SYNC_META_STORAGE_KEY, JSON.stringify({
      localMutationSeq,
      lastSyncedMutationSeq,
      lastSyncedRevision,
      lastSyncedTargetId,
      usageDirty,
      pendingAllowMassDelete,
      lastSyncReportText
    }));
  } catch (e) {}
}

function resetSyncedCursorForCreds({ ep, tk }) {
  // Only the native opaque identifier may survive a restart. Older hosts
  // compare credentials in memory and start with a full pull on next launch.
  const targetId = window.AndroidBridge?.getSyncTargetId?.() || null;
  if (targetId ? targetId === lastSyncedTargetId :
    sessionCredentials?.ep === ep && sessionCredentials.tk === tk) return;
  sessionCredentials = targetId ? null : { ep, tk };
  lastSyncedTargetId = targetId;
  lastSyncedRevision = null;
  lastSyncedMutationSeq = -1;
  syncAuthPaused = false;
  saveSyncRuntimeState();
}

function triggerHaptic(ms = 10) {
  try {
    if (navigator.vibrate) navigator.vibrate(ms);
  } catch (e) {}
}

function flushPendingStoreSave() {
  if (!hasPendingStoreFlush) return;
  hasPendingStoreFlush = false;
  clearTimeout(window.__storeFlushTimer);
  try {
    const raw = JSON.stringify(store);
    if (window.AndroidBridge && AndroidBridge.saveStore) {
      AndroidBridge.saveStore(raw);
    } else {
      localStorage.setItem('promptpanel_mobile_store_v2', raw);
    }
  } catch (e) {
    hasPendingStoreFlush = true;
    showBanner('本地保存失败：' + (e.message || '存储空间不足') + '，请先导出词库备份');
  }
}

function loadPreferencesAndStore() {
  try {
    currentScopeProjectId = localStorage.getItem('promptpanel_current_project_id') || currentScopeProjectId;
    let savedTheme = 'system';
    let savedSort = 'uses';
    if (window.AndroidBridge && AndroidBridge.getThemeMode) {
      savedTheme = AndroidBridge.getThemeMode() || 'system';
      savedSort = AndroidBridge.getSortMode() || 'uses';
    } else {
      savedTheme = localStorage.getItem('promptpanel_app_theme') || 'system';
      savedSort = localStorage.getItem('promptpanel_entry_sort_mode') || 'uses';
    }
    document.documentElement.setAttribute('data-theme', savedTheme);
    document.getElementById('themeSelect').value = savedTheme;
    sortMode = ['uses', 'by_level', 'recent', 'alpha'].includes(savedSort) ? savedSort : 'uses';
    syncSortSelectUI();
  } catch (e) {}

  loadSyncRuntimeState();
  const bridge = window.AndroidBridge;
  let raw = '';
  let status = 'ok';
  try {
    if (bridge && bridge.loadStore) {
      raw = bridge.loadStore();
      if (bridge.getStoreLoadStatus) status = bridge.getStoreLoadStatus();
    } else {
      raw = localStorage.getItem('promptpanel_mobile_store_v2') || '';
    }
    if (raw && raw.trim()) {
      const parsed = JSON.parse(raw);
      if (!parsed || !Array.isArray(parsed.projects)) throw new Error('词库结构无效');
      store = parsed;
      normalizeStore();
      if (status === 'recovered') {
        lastSyncedRevision = null;
        setTimeout(() => showBanner('主数据读取异常，已从最近的自动快照恢复'), 400);
      }
      restoreQuarantinedStore();
      return;
    }
  } catch (e) {
    status = 'unreadable';
    if (!bridge && raw) {
      try { localStorage.setItem('promptpanel_mobile_store_v2_unreadable', raw); } catch (ignored) {}
    }
  }

  if (status === 'unreadable') {
    // Existing data is set aside, never replaced by samples; a full pull restores whatever the cloud has.
    store = emptyBaseStore();
    lastSyncedRevision = null;
    setTimeout(() => showBanner('本地词库暂时无法读取，原数据已单独保留，将从云端重新拉取'), 400);
  } else {
    store = defaultSeedStore();
  }
  normalizeStore();
  persistStore(false, true);
}

// Data set aside by an earlier failed load is merged back as soon as it becomes readable.
function restoreQuarantinedStore() {
  const bridge = window.AndroidBridge;
  if (!(bridge && bridge.readQuarantinedStore)) return;
  try {
    const raw = bridge.readQuarantinedStore();
    if (!raw) return;
    const stats = mergeRemoteEnvelope(JSON.parse(raw));
    persistStore(true, true);
    if (hasPendingStoreFlush) return;
    bridge.clearQuarantinedStore();
    setTimeout(() => showBanner(`已找回之前无法读取的本地数据：新增 ${stats.eNew} 条，更新 ${stats.eUpd} 条`), 400);
  } catch (e) {}
}

function persistStore(triggerAuto = false, flushImmediate = false, usageOnly = false) {
  store.exportedAt = new Date().toISOString();
  if (triggerAuto) {
    if (usageOnly) {
      usageDirty = true;
    } else {
      localMutationSeq++;
    }
    saveSyncRuntimeState();
  }
  hasPendingStoreFlush = true;
  clearTimeout(window.__storeFlushTimer);
  if (flushImmediate) {
    flushPendingStoreSave();
  } else {
    window.__storeFlushTimer = setTimeout(flushPendingStoreSave, 200);
  }

  if (triggerAuto && !usageOnly && isAutoSyncEnabled()) {
    clearTimeout(window.__autoSyncTimer);
    window.__autoSyncTimer = setTimeout(() => {
      triggerCloudSync(true);
    }, 1000);
  }
}

// Keep creation and its first version together. If the storage handoff throws,
// leave the source form intact so retrying cannot insert a second copy.
function createLocalEntry(fields, changeNote, prefix = 'mob-') {
  const now = new Date().toISOString();
  const id = makeId(prefix);
  const entry = {
    isPinned: false, isCompleted: false, sortOrder: 0, useCount: 0, lastUsedAt: null,
    deletedAt: null, sourceEntryId: null, tags: [], ...fields, id, createdAt: now, updatedAt: now
  };
  store.entries.unshift(entry);
  store.versions.push({
    id: id + '-v1', entryId: id, versionNumber: 1, title: entry.title,
    content: entry.content, changeNote, createdAt: now
  });
  persistStore(true, true);
  if (!hasPendingStoreFlush) return entry;
  store.entries.shift();
  store.versions.pop();
  return null;
}

function activeProjectsList() {
  return (store.projects || []).filter(p => !p.deletedAt && !p.deleted_at);
}

function activeEntriesList() {
  return (store.entries || []).filter(e => !e.deletedAt && !e.deleted_at);
}

function projectNameById(id) {
  const p = activeProjectsList().find(x => x.id === id);
  return p ? p.name : '通用项目';
}

function versionsForEntry(entryId) {
  return (store.versions || [])
    .filter(v => (v.entryId || v.entry_id) === entryId)
    .sort((a, b) => (b.versionNumber || b.version_number || 1) - (a.versionNumber || a.version_number || 1));
}
