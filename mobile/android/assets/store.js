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
let storageLocked = false;
let lastRenderContextKey = '';
let lastListScrollTimeMs = 0;
const SYNC_META_STORAGE_KEY = 'promptpanel_sync_runtime_v1';
let localMutationSeq = 0;
let lastSyncedMutationSeq = -1;
let lastSyncedRevision = null;
let lastSyncedTargetId = null;
let lastLocalCommit = null;
let sessionCredentials = null;
let pendingAllowMassDelete = false;
let pendingDeleteAt = null;
function authorizeDeletion(timestamp) {
  pendingDeleteAt = timestamp;
  pendingAllowMassDelete = !!timestamp;
}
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
    if (typeof obj.lastLocalCommit === 'string') lastLocalCommit = obj.lastLocalCommit;
    if (typeof obj.usageDirty === 'boolean') usageDirty = obj.usageDirty;
    pendingAllowMassDelete = obj.pendingAllowMassDelete === true;
    pendingDeleteAt = pendingAllowMassDelete ? obj.pendingDeleteAt || null : null;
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
      lastLocalCommit,
      usageDirty,
      pendingAllowMassDelete, pendingDeleteAt,
      lastSyncReportText
    }));
  } catch (e) {}
}

function resetSyncedCursorForCreds({ ep, tk }) {
  // Only the native opaque identifier may survive a restart. Older hosts
  // compare credentials in memory and start with a full pull on next launch.
  const targetId = window.AndroidBridge && AndroidBridge.getSyncTargetId && AndroidBridge.getSyncTargetId() || null;
  if (targetId ? targetId === lastSyncedTargetId :
    sessionCredentials && sessionCredentials.ep === ep && sessionCredentials.tk === tk) return;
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

// A WebView bridge call only accepts a snapshot. SQLite confirmation comes later.
// The native writer may skip intermediate snapshots, so a receipt covers all
// earlier tickets for this page. Never interpret a previous WebView's callback.
const writeSession = makeId('page-') + ':';
// Stored only inside the encrypted local snapshot. A later change (such as
// completing a to-do) can move updatedAt again before the first receipt arrives.
const pendingDraftCommits = new Set();
let diskDraftCommits = new Set();
let sentWrite = 0;
let committedWrite = 0;
let writeFailed = false;
let writeWaiters = [];
let receiptTimer;
let savingTimer;
let timedOutWrite = 0;
let storeTransfer = null;
const STORE_PART_CHARS = 128 * 1024;

function updateSaveStatus() {
  const status = byId('saveIndicator');
  clearTimeout(savingTimer);
  if (writeFailed) {
    status.textContent = '未保存 · 重试';
    status.disabled = false;
    status.hidden = byId('bannerStrip').classList.contains('visible');
  } else if (committedWrite < sentWrite) {
    status.disabled = true;
    status.textContent = '保存中…';
    savingTimer = setTimeout(() => { status.hidden = false; }, 300);
  } else {
    status.hidden = true;
  }
}

function afterStoreCommit(committed, failed) {
  if (committedWrite === sentWrite && !hasPendingStoreFlush) {
    committed();
  } else if (writeFailed && failed) {
    failed();
  } else {
    // A delayed mutation belongs to the next snapshot, not one already in flight.
    writeWaiters.push({ through: sentWrite + (hasPendingStoreFlush ? 1 : 0), committed, failed });
  }
}

function reportWriteFailure(message) {
  clearTimeout(receiptTimer);
  hasPendingStoreFlush = true;
  writeFailed = true;
  lastSyncedRevision = null;
  lastSyncedMutationSeq = -1;
  saveSyncRuntimeState();
  byId('toastEl').style.display = 'none';
  // Releases sync without allowing POST. Drafts and their success callbacks
  // are kept for a retry of this same in-memory library.
  const waiting = writeWaiters;
  writeWaiters = waiting.filter(item => !item.failed);
  for (const item of waiting) if (item.failed) item.failed();
  showBanner(message, false, false, 'retry');
  updateSaveStatus();
}

window.__onStoreWrite = function(ticket, ok) {
  if (typeof ticket !== 'string' || !ticket.startsWith(writeSession)) return;
  const n = Number(ticket.slice(writeSession.length));
  if (!Number.isInteger(n) || n <= committedWrite || n > sentWrite) return;
  if (!ok) {
    if (n === sentWrite) reportWriteFailure('本地写入失败，请重试或导出词库备份');
    return;
  }
  if (n === timedOutWrite) hasPendingStoreFlush = false;
  lastLocalCommit = ticket;
  saveSyncRuntimeState();
  confirmStoreWrite(n);
};

function confirmStoreWrite(n) {
  committedWrite = n;
  if (n === sentWrite) {
    clearTimeout(receiptTimer);
    if (writeFailed && !hasPendingStoreFlush) {
      writeFailed = false;
      dismissBanner();
    }
    updateSaveStatus();
  }
  const settled = writeWaiters.filter(item => item.through <= n);
  writeWaiters = writeWaiters.filter(item => item.through > n);
  for (const item of settled) item.committed();
}

function retryStoreWrite() {
  if (!hasPendingStoreFlush) return;
  const needsFeedback = !writeWaiters.length;
  if (flushPendingStoreSave() && needsFeedback) {
    afterStoreCommit(() => showToast('已保存到本机'));
  }
}

// A large synchronous WebView bridge call can block input for hundreds of
// milliseconds. Yield between parts. SQLite sees only the assembled snapshot.
function sendStorePart(job) {
  let end = Math.min(job.offset + STORE_PART_CHARS, job.raw.length);
  if (end < job.raw.length && (job.raw.charCodeAt(end - 1) & 0xfc00) === 0xd800) end--;
  const part = job.raw.slice(job.offset, end);
  if (AndroidBridge.saveStorePart(part, job.ticket, job.offset, job.raw.length) !== true) {
    throw new Error('词库传输中断');
  }
  job.offset = end;
}

function continueStoreTransfer(job, finishNow = false) {
  if (storeTransfer !== job) return true;
  clearTimeout(job.timer);
  try {
    do { sendStorePart(job); } while (finishNow && job.offset < job.raw.length);
  } catch (_) {
    storeTransfer = null;
    reportWriteFailure('本地词库传输中断，请重试或导出词库备份');
    return false;
  }
  if (job.offset === job.raw.length) storeTransfer = null;
  else job.timer = setTimeout(() => continueStoreTransfer(job), 0);
  return true;
}

function flushPendingStoreSave(reversible = false, finishNow = false) {
  if (storageLocked) return false;
  if (!hasPendingStoreFlush) {
    return !finishNow || !storeTransfer || continueStoreTransfer(storeTransfer, true);
  }
  const queued = !!(window.AndroidBridge && AndroidBridge.saveStoreWithAck);
  const ticket = writeSession + (sentWrite + 1);
  try {
    const raw = JSON.stringify(queued
      ? { ...store, _localCommit: { ticket, drafts: [...pendingDraftCommits] } } : store);
    if (queued && !reversible && !finishNow && !storeTransfer && document.visibilityState !== 'hidden' &&
        AndroidBridge.saveStorePart &&
        raw.length > 2 * STORE_PART_CHARS && raw.length <= 16 * 1024 * 1024) {
      const job = { raw, ticket, offset: 0 };
      sendStorePart(job);
      storeTransfer = job;
      job.timer = setTimeout(() => continueStoreTransfer(job), 0);
    } else if (queued) {
      // A newer complete snapshot covers the unfinished one. Cancel the old
      // transfer only after acceptance so a rejected operation is reversible.
      if (AndroidBridge.saveStoreWithAck(raw, ticket) !== true) throw new Error('无法写入加密词库');
      if (storeTransfer) {
        clearTimeout(storeTransfer.timer);
        storeTransfer = null;
      }
    } else if (window.AndroidBridge) {
      // Synchronous embedders only. Never fall back to a plaintext WebView library.
      if (!AndroidBridge.saveStore || AndroidBridge.saveStore(raw) === false) throw new Error('无法写入加密词库');
    } else {
      localStorage.setItem('promptpanel_mobile_store_v2', raw);
    }
  } catch (e) {
    if (reversible) {
      byId('toastEl').style.display = 'none';
      showBanner('本地保存失败，本次操作未生效，请检查存储空间后重新提交');
      if (!writeFailed) byId('bannerStrip').classList.add('rejected-save');
    } else {
      reportWriteFailure('本地保存失败，请重试或导出词库备份');
    }
    return false;
  }
  clearTimeout(window.__storeFlushTimer);
  window.__storeFlushTimer = null;
  sentWrite++;
  hasPendingStoreFlush = false;
  timedOutWrite = 0;
  if (writeFailed || (reversible && byId('bannerStrip').classList.contains('rejected-save'))) {
    writeFailed = false;
    dismissBanner();
  }
  if (queued) {
    updateSaveStatus();
    clearTimeout(receiptTimer);
    receiptTimer = setTimeout(() => {
      if (ticket === writeSession + sentWrite && committedWrite < sentWrite) {
        if (!hasPendingStoreFlush) timedOutWrite = sentWrite;
        reportWriteFailure('尚未确认本地保存，请重试或导出词库备份');
      }
    }, 30000);
  } else {
    confirmStoreWrite(sentWrite);
  }
  return true;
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
    if (bridge) {
      raw = bridge.loadStore();
      if (bridge.getStoreLoadStatus) status = bridge.getStoreLoadStatus();
      if (status === 'locked' || status === 'unreadable') throw new Error('Protected storage unavailable');
      if ((!raw || !raw.trim()) && status !== 'empty') throw new Error('Missing library');
    } else {
      raw = localStorage.getItem('promptpanel_mobile_store_v2') || '';
    }
    if (raw && raw.trim()) {
      const parsed = JSON.parse(raw);
      if (!parsed || !Array.isArray(parsed.projects)) throw new Error('词库结构无效');
      const receipt = parsed._localCommit;
      delete parsed._localCommit; // Never include local receipts in exports or sync.
      if (receipt && Array.isArray(receipt.drafts)) diskDraftCommits = new Set(receipt.drafts);
      const diskTicket = receipt && typeof receipt.ticket === 'string' ? receipt.ticket : null;
      if (lastLocalCommit !== diskTicket) {
        // SQLite and WebView preferences do not commit atomically. A stale
        // cursor must not make a new local edit invisible to fast polling.
        lastLocalCommit = diskTicket;
        lastSyncedRevision = null;
        lastSyncedMutationSeq = -1;
        saveSyncRuntimeState();
      }
      store = parsed;
      normalizeStore();
      // Sync metadata can reach disk before SQLite. An interrupted deletion
      // must not grant permission to bypass the server guard on a later run.
      if (pendingAllowMassDelete && !store.entries.some(e => e.deletedAt && (!pendingDeleteAt || e.deletedAt === pendingDeleteAt))) {
        authorizeDeletion(null);
        saveSyncRuntimeState();
      }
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
    // A locked library must not seed, push, clear drafts or advance the saved sync cursor.
    storageLocked = true;
    return;
  }
  authorizeDeletion(null);
  store = defaultSeedStore();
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
    afterStoreCommit(() => {
      bridge.clearQuarantinedStore();
      setTimeout(() => showBanner(`已找回之前无法读取的本地数据：新增 ${stats.eNew} 条，更新 ${stats.eUpd} 条`), 400);
    });
  } catch (e) {}
}

function persistStore(triggerAuto = false, flushImmediate = false, { usageOnly = false, reversible = false } = {}) {
  if (storageLocked) return false;
  const wasPending = hasPendingStoreFlush;
  const exportedAt = store.exportedAt;
  store.exportedAt = new Date().toISOString();
  hasPendingStoreFlush = true;
  if (flushImmediate) {
    if (!flushPendingStoreSave(reversible) && reversible) {
      store.exportedAt = exportedAt;
      hasPendingStoreFlush = wasPending;
      return false;
    }
  } else if (window.__storeFlushTimer == null) {
    // One bounded batch. Continuous edits cannot keep extending the delay.
    window.__storeFlushTimer = setTimeout(() => {
      window.__storeFlushTimer = null;
      flushPendingStoreSave();
    }, 200);
  }
  timedOutWrite = 0;
  if (triggerAuto) {
    if (usageOnly) usageDirty = true;
    else localMutationSeq++;
    saveSyncRuntimeState();
  }
  if (triggerAuto && !usageOnly && isAutoSyncEnabled()) {
    clearTimeout(window.__autoSyncTimer);
    window.__autoSyncTimer = setTimeout(() => {
      triggerCloudSync(true);
    }, 1000);
  }
  return !hasPendingStoreFlush;
}

// Drafts are separate from the full library. Android verifies the encrypted
// draft synchronously before queuing a snapshot. A WebView storage update can
// still be in memory when the process dies, even after removeItem returned.
function draftSlot(key, validDraft) {
  const bridge = window.AndroidBridge;
  const protectedDraft = bridge && bridge.loadDraft && bridge.saveDraft;
  let active = null;
  let waiting = [];
  let recovered = [];
  let persisted = '';
  let blocked = false;
  let migrating = false;

  function write() {
    try {
      if (blocked) throw new Error();
      const value = JSON.stringify({
        ...active, pending: waiting.length ? waiting : undefined,
        recovered: recovered.length ? recovered : undefined
      });
      if (protectedDraft) {
        if (value === persisted || (!persisted && value === '{}' && !migrating)) return true;
        if (bridge.saveDraft(key, value, persisted) !== true) throw new Error();
        persisted = value;
        if (migrating) {
          migrating = false;
          try { localStorage.removeItem(key); } catch (_) {}
        }
      } else if (value === '{}') localStorage.removeItem(key);
      else localStorage.setItem(key, value);
      return true;
    } catch (_) {
      showToast('无法暂存草稿，请保留当前页面并检查存储空间');
      return false;
    }
  }

  function load() {
    let saved;
    try {
      if (protectedDraft) {
        persisted = bridge.loadDraft(key);
        if (typeof persisted !== 'string') throw new Error();
      }
      const raw = persisted || localStorage.getItem(key);
      if (!raw) return null;
      saved = JSON.parse(raw);
      if (!saved || typeof saved !== 'object' || Array.isArray(saved)) throw new Error();
      // Parseable data may still be from another schema. Do not migrate it
      // to an empty draft, or allow pagehide to replace the only copy.
      const { pending, recovered, ...draft } = saved;
      if (Object.keys(draft).length && !validDraft(draft)) throw new Error();
      if (pending !== undefined && (!Array.isArray(pending) ||
          !pending.every(item => item && item.id && validDraft(item.draft)))) throw new Error();
      if (recovered !== undefined && (!Array.isArray(recovered) || !recovered.every(validDraft))) throw new Error();
      migrating = !!protectedDraft && !persisted;
    } catch (_) {
      blocked = true;
      showBanner('无法读取本机草稿，已保留原数据。请检查设备后重试');
      return null;
    }
    const { pending, recovered: backlog, ...draft } = saved;
    active = Object.keys(draft).length ? draft : null;
    recovered = backlog || [];
    // A process can die after COMMIT but before the UI sees the receipt.
    // New row IDs are unique. Existing rows also need the submitted revision.
    const missing = new Map();
    for (const item of pending || []) {
      const row = store.entries.find(e => e.id === item.id);
      if (diskDraftCommits.has(item.token) || (row && (!item.draft.entryId || row.updatedAt === item.updatedAt))) {
        missing.delete(item.id);
        continue;
      }
      // If consecutive edits failed, the newest form must be compared against
      // the first uncommitted base. Otherwise a title from edit 1 is lost when
      // edit 2 changes only the body.
      const first = missing.get(item.id);
      if (first && first.base) item.draft.base = first.base;
      missing.set(item.id, item.draft);
    }
    for (const [id, value] of missing) {
      if (active && active.entryId === id) active.base = value.base;
      else recovered.push(value);
    }
    if (!active) active = recovered.shift() || null;
    if (pending || backlog || migrating) write();
    return active;
  }

  function prepare(entry, draft) {
    if (!(window.AndroidBridge && AndroidBridge.saveStoreWithAck)) return null;
    const receipt = { id: entry.id, updatedAt: entry.updatedAt, token: makeId('draft-'), through: sentWrite + 1, draft };
    waiting.push(receipt);
    active = null;
    if (!write()) {
      waiting.pop();
      active = draft;
      return false;
    }
    pendingDraftCommits.add(receipt.token);
    return accepted => {
      if (!accepted) {
        pendingDraftCommits.delete(receipt.token);
        waiting.pop();
        active = draft;
        write();
        return;
      }
      afterStoreCommit(() => {
        // A coalesced write needs just one encrypted cleanup per slot.
        if (!pendingDraftCommits.has(receipt.token)) return;
        waiting = waiting.filter(item => {
          if (item.through > committedWrite) return true;
          pendingDraftCommits.delete(item.token);
          return false;
        });
        write();
      });
    };
  }
  return {
    load, prepare, durable: !!protectedDraft,
    save(value) { active = value; write(); },
    count() { return recovered.length; },
    next() { if (!active) { active = recovered.shift() || null; write(); } return active; }
  };
}

// Register the draft before crossing the bridge. A rejected handoff leaves the
// form intact; an asynchronous failure retries the same ID, never a new row.
function persistEntry(entry, protection) {
  if (storageLocked) return false;
  const settle = protection && protection.slot.prepare(entry, protection.draft);
  if (settle === false) return false;
  // A verified native draft is already recoverable. Leave the expensive
  // library serialization outside the tap handler and batch adjacent edits.
  if (settle && protection.slot.durable) {
    persistStore(true);
    settle(true);
    return true;
  }
  const accepted = persistStore(true, true, { reversible: true });
  if (settle) settle(accepted);
  return accepted;
}

function createLocalEntry(fields, changeNote, prefix = 'mob-', protection = null) {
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
  if (persistEntry(entry, protection)) return entry;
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
