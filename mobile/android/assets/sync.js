function resolveSyncUrl(rawEndpoint) {
  let u = normalizeEndpointInput(rawEndpoint);
  if (!u) return '';
  try {
    const parsed = new URL(u);
    if (!parsed.pathname || parsed.pathname === '/') {
      parsed.pathname = '/v1/sync';
    }
    return parsed.toString();
  } catch (e) {
    return u;
  }
}

function resolveHealthUrl(rawEndpoint) {
  let u = normalizeEndpointInput(rawEndpoint);
  if (!u) return '';
  try {
    const parsed = new URL(u);
    let path = parsed.pathname.replace(/\/+$/, '');
    if (!path || path === '/') {
      parsed.pathname = '/v1/health';
    } else if (path.endsWith('/v1/health') || path.endsWith('/health')) {
      parsed.pathname = path;
    } else {
      for (const suffix of ['/v1/sync', '/v1/promptpanel', '/sync']) {
        if (path.endsWith(suffix)) {
          parsed.pathname = path.slice(0, -suffix.length) + '/v1/health';
          return parsed.toString();
        }
      }
      parsed.pathname = path + '/v1/health';
    }
    return parsed.toString();
  } catch (e) {
    return u;
  }
}

function formatSyncHttpError(code, body) {
  let serverErr = '';
  if (body) {
    if (body.startsWith('{')) {
      try {
        const parsed = JSON.parse(body);
        if (parsed && parsed.error) serverErr = String(parsed.error);
      } catch (e) {}
    } else if (body.length <= 120 && !body.startsWith('<')) {
      serverErr = body;
    }
  }
  if (code === 0 || isNaN(code)) {
    return serverErr || '无法连接同步服务器，请检查网络或服务地址是否正确';
  }
  if (code === 401 || code === 403) {
    return '访问令牌鉴权未通过 (HTTP ' + code + ')，请确认不少于 12 位专属 Token';
  }
  if (code === 404) {
    return '同步接口路径不存在 (HTTP 404)，请检查同步服务地址是否正确';
  }
  if (code === 413) {
    return '词库数据体积超出服务端限制 (HTTP 413)';
  }
  if (code === 400) {
    return '请求数据格式有误 (HTTP 400)' + (serverErr ? '：' + serverErr : '');
  }
  if (code >= 500) {
    return '同步服务端繁忙或异常 (HTTP ' + code + ')，请稍后重试';
  }
  return 'HTTP ' + code + (serverErr ? '：' + serverErr : '');
}

const nativeHttpPending = new Map();
let nativeHttpSeq = 0;

window.__resolveNativeHttp = function(rawJson) {
  try {
    const res = typeof rawJson === 'string' ? JSON.parse(rawJson) : rawJson;
    if (!res || !res.reqId) return;
    const entry = nativeHttpPending.get(res.reqId);
    if (!entry) return;
    nativeHttpPending.delete(res.reqId);
    clearTimeout(entry.timer);
    entry.resolve({
      code: Number(res.status) || 0,
      body: String(res.body || '').trim()
    });
  } catch (e) {}
};

function nativeHttpAsync(method, url, bearerToken, body) {
  return new Promise((resolve, reject) => {
    if (window.AndroidBridge && AndroidBridge.httpRequestAsync) {
      const reqId = 'req-' + (++nativeHttpSeq) + '-' + Date.now();
      const timer = setTimeout(() => {
        if (nativeHttpPending.has(reqId)) {
          nativeHttpPending.delete(reqId);
          resolve({ code: 0, body: '请求超时，请检查网络连接' });
        }
      }, 30000);
      nativeHttpPending.set(reqId, { resolve, reject, timer });
      const headersJson = bearerToken ? JSON.stringify({ Authorization: 'Bearer ' + bearerToken }) : '{}';
      AndroidBridge.httpRequestAsync(reqId, method, url, headersJson, body || '');
      return;
    }
    if (window.AndroidBridge && AndroidBridge.httpRequest) {
      const res = AndroidBridge.httpRequest(method, url, bearerToken || '', body || '');
      const nl = res.indexOf('\n');
      resolve({
        code: parseInt(res.slice(0, nl), 10) || 0,
        body: res.slice(nl + 1).trim()
      });
      return;
    }
    reject(new Error('NO_NATIVE_BRIDGE'));
  });
}

let isTestingConnection = false;

async function testCloudConnection() {
  if (storageLocked || isTestingConnection) return;
  const draft = readSyncForm();
  if (!draft) return;
  const { ep, tk } = draft;
  if (!ep) {
    showToast('请先填写云端同步地址');
    return;
  }
  if (!(window.AndroidBridge && (AndroidBridge.httpRequestAsync || AndroidBridge.httpRequest))) {
    showToast('请在 Android 客户端内测试连接');
    return;
  }
  const healthUrl = resolveHealthUrl(ep);
  isTestingConnection = true;
  document.getElementById('syncBadgeText').textContent = '检测中…';
  const t0 = Date.now();
  try {
    const { code, body } = await nativeHttpAsync('GET', healthUrl, tk, '');
    const latency = Math.max(1, Date.now() - t0);
    if (code >= 200 && code < 300) {
      let info;
      try { info = JSON.parse(body); } catch (e) {}
      if (!info || typeof info.authenticated !== 'boolean') {
        throw new Error('服务未返回有效的健康检查结果，请检查同步服务地址');
      }
      if (!info.authenticated) {
        const reason = tk ? '访问令牌未通过鉴权' : '未提供访问令牌';
        byId('syncBadgeText').textContent = '未鉴权';
        byId('syncStatusText').textContent = '服务可达 · ' + reason;
        if (!syncConfigEditing) updateTopbarSyncIndicator('err');
        showToast(reason);
        return;
      }
      const pCnt = info.projectCount || 0;
      const eCnt = info.entryCount || 0;
      const vCnt = info.versionCount || 0;
      const ns = info.namespace ? `空间 ${info.namespace}` : '已鉴权';
      document.getElementById('syncBadgeText').textContent = '连接正常';
      document.getElementById('syncStatusText').textContent = `连接正常 · ${latency} ms · ${ns}（云端 ${pCnt} 组 / ${eCnt} 条 / ${vCnt} 版）`;
      if (!syncConfigEditing) updateTopbarSyncIndicator('ok');
      showToast('连接正常 (' + latency + ' ms)');
    } else {
      const friendlyErr = formatSyncHttpError(code, body);
      document.getElementById('syncBadgeText').textContent = code > 0 ? ('HTTP ' + code) : '连接失败';
      document.getElementById('syncStatusText').textContent = '连接失败：' + friendlyErr;
      if (!syncConfigEditing) updateTopbarSyncIndicator('err');
      showToast(friendlyErr);
    }
  } catch (e) {
    document.getElementById('syncBadgeText').textContent = '连接异常';
    byId('syncStatusText').textContent = '检测异常：' + e.message;
    if (!syncConfigEditing) updateTopbarSyncIndicator('err');
    showToast('检测异常: ' + e.message);
  } finally {
    isTestingConnection = false;
  }
}

function mergeRemoteEnvelope(remote, options = {}) {
  const stats = { pNew: 0, pUpd: 0, eNew: 0, eUpd: 0, eDel: 0, conflicts: 0, protectedCount: 0, orphansMigrated: 0 };
  if (!remote || typeof remote !== 'object') return stats;

  // The server applies the mass-delete breaker when a deletion is pushed. Tombstones it hands out are
  // therefore confirmed; judging them again here would resurrect entries on every device.
  const fromServer = options.fromServer === true;
  const allowMassDelete = fromServer || !!(remote.allowMassDelete || remote.allow_mass_delete);
  normalizeStore();
  const remoteProjects = (remote.projects || []).filter(p => p && p.id).map(normalizeProject);
  const remoteEntries = (remote.entries || []).filter(e => e && e.id).map(normalizeEntry);
  const remoteVersions = (remote.versions || []).filter(v => v && v.id).map(normalizeVersion);

  // Build O(1) lookup maps once before iterating remote records
  const projectById = new Map();
  for (let i = 0; i < store.projects.length; i++) {
    projectById.set(store.projects[i].id, store.projects[i]);
  }
  const entryById = new Map();
  const localActiveEntries = [];
  for (let i = 0; i < store.entries.length; i++) {
    const e = store.entries[i];
    entryById.set(e.id, e);
    if (!e.deletedAt && !(e.isCompleted || e.is_completed)) localActiveEntries.push(e);
  }
  const versionsByEntryId = new Map();
  const versionIdSet = new Set();
  const versionKeySet = new Set();
  const maxVerByEntryId = new Map();
  for (let i = 0; i < store.versions.length; i++) {
    const v = store.versions[i];
    versionIdSet.add(v.id);
    const vNum = Number(v.versionNumber || 1) || 1;
    versionKeySet.add(v.entryId + ':' + vNum);
    const prevMax = maxVerByEntryId.get(v.entryId) || 0;
    if (vNum > prevMax) maxVerByEntryId.set(v.entryId, vNum);
    let arr = versionsByEntryId.get(v.entryId);
    if (!arr) {
      arr = [];
      versionsByEntryId.set(v.entryId, arr);
    }
    arr.push(v);
  }

  const remappedProjectIds = {};
  const localDefault = (store.projects || []).find(p => p.isDefault && !p.deletedAt) || (store.projects || []).find(p => p.isDefault);
  const isSystemProtected = p => !!(p && (p.id === BUILTIN_INBOX_ID || p.isDefault));

  // Anti-data-loss circuit breaker: detect abnormal mass-tombstone deletes (excluding completed todos)
  let remoteDeletingCount = 0;
  for (const re of remoteEntries) {
    const local = entryById.get(re.id);
    if (local && !local.deletedAt && !(local.isCompleted || local.is_completed) && !!re.deletedAt && !(re.isCompleted || re.is_completed)) {
      const rTime = parseIsoEpochMs(re.updatedAt);
      const lTime = parseIsoEpochMs(local.updatedAt);
      if (rTime > lTime) remoteDeletingCount++;
    }
  }
  const localActiveCount = localActiveEntries.length;
  const shouldBlockMassDeletions = !allowMassDelete && (
    (remoteDeletingCount >= 3 && (remoteDeletingCount / Math.max(1, localActiveCount)) >= 0.25) ||
    (localActiveCount >= 2 && remoteDeletingCount === localActiveCount)
  );

  for (const rp of remoteProjects) {
    if (rp.groupKindRaw === 'inbox' && rp.id !== BUILTIN_INBOX_ID) {
      remappedProjectIds[rp.id] = BUILTIN_INBOX_ID;
      continue;
    }
    const isRemoteDefault = !!rp.isDefault;
    const lp = projectById.get(rp.id);
    if (lp) {
      const rTime = parseIsoEpochMs(rp.updatedAt);
      const lTime = parseIsoEpochMs(lp.updatedAt);
      if (rTime > lTime) {
        const lDeleted = !!lp.deletedAt;
        const rDeleted = !!rp.deletedAt;
        if (rDeleted && (isSystemProtected(lp) || (!lDeleted && shouldBlockMassDeletions))) {
          const healedTime = new Date(Math.max(Date.now(), rTime + 2000)).toISOString();
          lp.updatedAt = healedTime;
          lp.deletedAt = null;
          stats.protectedCount++;
        } else {
          Object.assign(lp, rp);
          stats.pUpd++;
        }
      }
    } else if (isRemoteDefault && localDefault && localDefault.id !== rp.id) {
      remappedProjectIds[rp.id] = localDefault.id;
    } else {
      if (isSystemProtected(rp) && rp.deletedAt) {
        rp.deletedAt = null;
      }
      store.projects.push(rp);
      projectById.set(rp.id, rp);
      if (!rp.deletedAt) stats.pNew++;
    }
  }

  const activeDefaultProj = (store.projects || []).find(p => p.isDefault && !p.deletedAt)
    || (store.projects || []).find(p => !p.deletedAt);
  const fallbackProjectId = activeDefaultProj ? activeDefaultProj.id : 'default-general';

  // Import real history first, so that text already stored there is not snapshotted a second time.
  for (const rv of remoteVersions) {
    if (versionIdSet.has(rv.id)) continue;
    let vNum = Number(rv.versionNumber || 1) || 1;
    if (versionKeySet.has(rv.entryId + ':' + vNum)) {
      vNum = (maxVerByEntryId.get(rv.entryId) || 0) + 1;
      rv.versionNumber = vNum;
    }
    store.versions.push(rv);
    const known = versionsByEntryId.get(rv.entryId);
    if (known) known.push(rv);
    else versionsByEntryId.set(rv.entryId, [rv]);
    versionIdSet.add(rv.id);
    versionKeySet.add(rv.entryId + ':' + vNum);
    if (vNum > (maxVerByEntryId.get(rv.entryId) || 0)) {
      maxVerByEntryId.set(rv.entryId, vNum);
    }
  }

  for (const rawRe of remoteEntries) {
    const re = Object.assign({}, rawRe);
    if (re.projectId && remappedProjectIds[re.projectId]) {
      re.projectId = remappedProjectIds[re.projectId];
    }
    if (!re.projectId || !projectById.has(re.projectId)) {
      re.projectId = fallbackProjectId;
      re.updatedAt = new Date(Math.max(Date.now(), parseIsoEpochMs(re.updatedAt) + 1)).toISOString();
    }
    const local = entryById.get(re.id);
    if (local) {
      const remoteTime = parseIsoEpochMs(re.updatedAt);
      const localTime = parseIsoEpochMs(local.updatedAt);
      const hasTextDiff = (local.content || '') !== (re.content || '') || (local.title || '') !== (re.title || '');
      const isRemoteDeletion = !local.deletedAt && !!re.deletedAt;
      // On an exact tie the server copy wins, so that all devices converge on the same text.
      if (remoteTime > localTime || (fromServer && remoteTime === localTime && hasTextDiff)) {
        const vers = versionsByEntryId.get(local.id) || [];
        let maxVer = maxVerByEntryId.get(local.id) || 0;
        if (hasTextDiff || isRemoteDeletion) {
          const alreadySaved = vers.some(v => (v.content || '') === (local.content || '') && (v.title || '') === (local.title || ''));
          if (!alreadySaved) {
            maxVer += 1;
            const conflictVer = {
              id: makeId(local.id + '-conflict-'),
              entryId: local.id,
              versionNumber: maxVer,
              title: local.title,
              content: local.content,
              changeNote: isRemoteDeletion ? '云端同步删除前手机本地版本自动留存' : '云端同步前本地版本自动留存',
              createdAt: local.updatedAt || new Date().toISOString()
            };
            store.versions.push(conflictVer);
            vers.push(conflictVer);
            versionsByEntryId.set(local.id, vers);
            versionIdSet.add(conflictVer.id);
            versionKeySet.add(local.id + ':' + maxVer);
            maxVerByEntryId.set(local.id, maxVer);
            stats.conflicts++;
          }
        }
        re.useCount = Math.max(local.useCount || 0, re.useCount || 0);
        const lUsed = local.lastUsedAt;
        const rUsed = re.lastUsedAt;
        const mergedUsed = (lUsed && rUsed)
          ? (parseIsoEpochMs(lUsed) > parseIsoEpochMs(rUsed) ? lUsed : rUsed)
          : (lUsed || rUsed || null);
        if (isRemoteDeletion && shouldBlockMassDeletions && !(local.isCompleted || local.is_completed || re.isCompleted || re.is_completed)) {
          const healedTime = new Date(Math.max(Date.now(), remoteTime + 2000)).toISOString();
          local.useCount = re.useCount;
          local.lastUsedAt = mergedUsed;
          local.updatedAt = healedTime;
          local.deletedAt = null;
          stats.protectedCount++;
          continue;
        }
        re.lastUsedAt = mergedUsed;
        Object.assign(local, re);
        if (isRemoteDeletion) {
          stats.eDel++;
        } else {
          stats.eUpd++;
        }
      } else {
        if (remoteTime < localTime && hasTextDiff) {
          const vers = versionsByEntryId.get(local.id) || [];
          const alreadySaved = vers.some(v => (v.content || '') === (re.content || '') && (v.title || '') === (re.title || ''));
          if (!alreadySaved) {
            const maxVer = (maxVerByEntryId.get(local.id) || 0) + 1;
            const conflictVer = {
              id: makeId(local.id + '-remote-conflict-'),
              entryId: local.id,
              versionNumber: maxVer,
              title: re.title,
              content: re.content,
              changeNote: '远端并发历史版本自动留存',
              createdAt: re.updatedAt || new Date().toISOString()
            };
            store.versions.push(conflictVer);
            vers.push(conflictVer);
            versionsByEntryId.set(local.id, vers);
            versionIdSet.add(conflictVer.id);
            versionKeySet.add(local.id + ':' + maxVer);
            maxVerByEntryId.set(local.id, maxVer);
            stats.conflicts++;
          }
        }
        local.useCount = Math.max(local.useCount || 0, re.useCount || 0);
        const lUsed = local.lastUsedAt;
        const rUsed = re.lastUsedAt;
        if (lUsed && rUsed) {
          local.lastUsedAt = parseIsoEpochMs(lUsed) > parseIsoEpochMs(rUsed) ? lUsed : rUsed;
        } else if (rUsed && !lUsed) {
          local.lastUsedAt = rUsed;
        }
      }
    } else {
      store.entries.push(re);
      entryById.set(re.id, re);
      if (!re.deletedAt) stats.eNew++;
    }
  }

  // Reconcile active entries whose parent project is soft-deleted:
  // Only system-protected groups revive; non-builtin soft-deleted groups stay deleted and orphan entries migrate to default.
  for (const e of (store.entries || [])) {
    if (e.deletedAt) continue;
    const p = e.projectId ? projectById.get(e.projectId) : null;
    if (p && p.deletedAt) {
      if (isSystemProtected(p)) {
        const revivedTime = new Date(Math.max(Date.now(), parseIsoEpochMs(p.updatedAt) + 2000)).toISOString();
        p.deletedAt = null;
        p.updatedAt = revivedTime;
        stats.protectedCount++;
      } else if (fallbackProjectId && fallbackProjectId !== e.projectId) {
        e.projectId = fallbackProjectId;
        e.updatedAt = new Date(Math.max(Date.now(), parseIsoEpochMs(e.updatedAt) + 1)).toISOString();
        stats.orphansMigrated++;
      }
    }
  }

  return stats;
}

let isSyncInFlight = false;
let pendingFollowUpSync = false;
let pendingFollowUpSilent = true;
let pendingFollowUpMode = 'smart';

async function waitForLocalCommit() {
  // A user may keep typing while a native write is pending. Never POST a
  // newer in-memory snapshot against a receipt for an earlier one.
  while (hasPendingStoreFlush || committedWrite < sentWrite) {
    if (writeFailed || !flushPendingStoreSave() ||
        !await new Promise(resolve => afterStoreCommit(() => resolve(true), () => resolve(false)))) {
      throw new Error('无法安全保存合并结果，请检查本机存储后重试');
    }
  }
}

async function triggerCloudSync(silent = false, actionMode = 'smart') {
  if (storageLocked) return;
  // Background runs use the saved settings only; a half-typed address must never receive the token.
  if (!silent && mainSegment === 'settings' && syncConfigEditing) {
    showToast('请先保存同步配置');
    return;
  }
  const { ep, tk } = getSyncCredentials();
  if (!ep) {
    if (!silent) {
      openSyncSettings();
      showToast('请先填写云端同步地址');
    }
    return;
  }
  if (tk.length < 12) {
    document.getElementById('syncBadgeText').textContent = '待填令牌';
    if (!silent) {
      openSyncSettings();
      showBanner('请填写不少于 12 位的访问令牌 (Bearer Token)');
    }
    return;
  }
  if (silent && syncAuthPaused) {
    return;
  }
  if (!silent) {
    syncAuthPaused = false;
  }

  resetSyncedCursorForCreds({ ep, tk });
  const targetUnchanged = () => {
    const saved = getSyncCredentials();
    return saved.ep === ep && saved.tk === tk;
  };

  if (isSyncInFlight) {
    pendingFollowUpSync = true;
    if (!silent) {
      pendingFollowUpSilent = false;
      pendingFollowUpMode = actionMode;
      showToast('同步正在进行中，将在当前批次完成后立即刷新…');
    }
    return;
  }
  if (!(window.AndroidBridge && (AndroidBridge.httpRequestAsync || AndroidBridge.httpRequest))) {
    if (!silent) showToast('请在 Android 客户端内执行同步');
    return;
  }

  if (silent && writeFailed) return;
  if (!flushPendingStoreSave()) return;
  isSyncInFlight = true;
  const allowMassDelete = pendingAllowMassDelete;

  const syncUrl = resolveSyncUrl(ep);
  const isPullOnly = actionMode === 'pull_only';
  const seqBeforeSync = localMutationSeq;
  const hasPendingLocalMutations = (seqBeforeSync !== lastSyncedMutationSeq);
  // Background runs only ask what changed since the last known revision; manual runs do a full compare.
  const canFastPoll = silent && !isPullOnly && lastSyncedRevision !== null;
  const getUrl = canFastPoll
    ? syncUrl + (syncUrl.includes('?') ? '&' : '?') + 'since_revision=' + encodeURIComponent(lastSyncedRevision)
    : syncUrl;

  document.getElementById('syncBadgeText').textContent = isPullOnly ? '拉取中…' : '同步中…';
  if (!silent) showToast(isPullOnly ? '正在仅拉取云端更新…' : '正在双向同步…');

  try {
    if (committedWrite < sentWrite) {
      await waitForLocalCommit();
      if (!targetUnchanged()) return;
    }
    const getRes = await nativeHttpAsync('GET', getUrl, tk, '');
    if (!targetUnchanged()) return;
    const getCode = getRes.code;
    const getBody = getRes.body;
    if (getCode === 401 || getCode === 403) {
      syncAuthPaused = true;
      const authMsg = formatSyncHttpError(getCode, getBody);
      lastSyncReportText = authMsg;
      saveSyncRuntimeState();
      document.getElementById('syncStatusText').textContent = authMsg;
      document.getElementById('syncBadgeText').textContent = '鉴权失败';
      updateTopbarSyncIndicator('err');
      if (!silent) showBanner(authMsg);
      return;
    }
    if ((getCode < 200 || getCode >= 300) && getCode !== 404) {
      const getErrMsg = formatSyncHttpError(getCode, getBody);
      lastSyncReportText = '同步失败：' + getErrMsg;
      saveSyncRuntimeState();
      document.getElementById('syncStatusText').textContent = lastSyncReportText;
      document.getElementById('syncBadgeText').textContent = getCode > 0 ? ('HTTP ' + getCode) : '连接失败';
      updateTopbarSyncIndicator('err');
      if (!silent) showToast(getErrMsg);
      return;
    }

    let getEnvelope = null;
    if (getCode >= 200 && getCode < 300 && getBody) {
      getEnvelope = JSON.parse(getBody);
      if (canFastPoll && getEnvelope && getEnvelope.unchanged === true) {
        getEnvelope = null;
      }
      if (canFastPoll && !getEnvelope && !hasPendingLocalMutations && !allowMassDelete && seqBeforeSync === localMutationSeq && !writeFailed) {
        const modeText = isAutoSyncEnabled() ? '自动双向' : '手动模式';
        const revLabel = lastSyncedRevision != null ? ('r' + lastSyncedRevision) : '--';
        lastSyncReportText = `${new Date().toLocaleTimeString()} · ${modeText} · 已对齐 (${revLabel}) · 云端无变更，无需上传`;
        saveSyncRuntimeState();
        document.getElementById('syncStatusText').textContent = lastSyncReportText;
        document.getElementById('syncBadgeText').textContent = `已同步 ${revLabel}`;
        refreshSyncTelemetryBanner();
        updateTopbarSyncIndicator('ok');
        return;
      }
    }

    const s1 = { pNew: 0, pUpd: 0, eNew: 0, eUpd: 0, eDel: 0, conflicts: 0, protectedCount: 0, orphansMigrated: 0 };
    // GET, conflicts and successful POST responses all cross the same durability
    // boundary. Edits made during the request must be safe before another merge.
    async function applyResponse(envelope) {
      if (hasPendingStoreFlush || committedWrite < sentWrite) await waitForLocalCommit();
      if (!targetUnchanged()) return false;
      const stats = mergeRemoteEnvelope(envelope, { fromServer: true });
      for (const key of Object.keys(s1)) s1[key] += stats[key] || 0;
      if (!persistStore(false, true)) throw new Error('无法安全保存合并结果，请检查本机存储后重试');
      await waitForLocalCommit();
      if (!targetUnchanged()) return false;
      if (envelope.revision != null) lastSyncedRevision = envelope.revision;
      return true;
    }
    if (getEnvelope && !await applyResponse(getEnvelope)) return;

    const needsHealOrMigrate = (s1.protectedCount > 0 || s1.orphansMigrated > 0);
    const shouldPush = !isPullOnly && (
      hasPendingLocalMutations ||
      (localMutationSeq !== seqBeforeSync) ||
      needsHealOrMigrate ||
      allowMassDelete ||
      (!silent && usageDirty) ||
      lastSyncedRevision === null ||
      getCode === 404
    );

    let pushedFlag = false;
    if (shouldPush) {
      for (let attempt = 0; attempt < 2; attempt++) {
        if (hasPendingStoreFlush || committedWrite < sentWrite) {
          await waitForLocalCommit();
          if (!targetUnchanged()) return;
        }
        const seqBeforePost = localMutationSeq;
        const usageWasDirty = usageDirty;
        usageDirty = false; // a copy made while the request is running sets it again
        const postPayload = Object.assign({}, store);
        if (allowMassDelete) {
          postPayload.allowMassDelete = true;
        }
        if (lastSyncedRevision !== null) {
          postPayload.expectedRevision = lastSyncedRevision;
          postPayload.strictConflict = true;
        }
        let postRes;
        try {
          postRes = await nativeHttpAsync('POST', syncUrl, tk, JSON.stringify(postPayload));
        } finally {
          if (!postRes || !targetUnchanged()) usageDirty = usageDirty || usageWasDirty;
        }
        if (!targetUnchanged()) return;
        const postCode = postRes.code;
        const postBody = postRes.body;
        if (postCode === 409 && postBody && attempt === 0) {
          usageDirty = usageDirty || usageWasDirty;
          if (!await applyResponse(JSON.parse(postBody))) return;
          continue;
        }
        if (postCode >= 200 && postCode < 300) {
          pushedFlag = true;
          if (postBody && !await applyResponse(JSON.parse(postBody))) return;
          if (localMutationSeq === seqBeforePost) {
            lastSyncedMutationSeq = seqBeforePost;
            authorizeDeletion(null);
          }
          break;
        } else {
          usageDirty = usageDirty || usageWasDirty;
          if (postCode === 401 || postCode === 403) {
            syncAuthPaused = true;
          }
          const postErrMsg = formatSyncHttpError(postCode, postBody);
          lastSyncReportText = '同步失败：' + postErrMsg;
          saveSyncRuntimeState();
          document.getElementById('syncStatusText').textContent = lastSyncReportText;
          document.getElementById('syncBadgeText').textContent = postCode > 0 ? ('HTTP ' + postCode) : '同步失败';
          updateTopbarSyncIndicator('err');
          if (!silent) showToast(postErrMsg);
          return;
        }
      }
    }

    const modeText = isAutoSyncEnabled() ? '自动双向' : '手动模式';
    const revLabel = lastSyncedRevision != null ? ('r' + lastSyncedRevision) : '--';
    const dirLabel = isPullOnly
      ? '仅拉取云端'
      : (pushedFlag ? '双向合并（已推送）' : '仅拉取对齐（本地无变更）');
    const delSuffix = s1.eDel > 0 ? `/删${s1.eDel}` : '';
    const protSuffix = s1.protectedCount > 0 ? `，防丢保护 ${s1.protectedCount}` : '';
    const orphanSuffix = s1.orphansMigrated > 0 ? `，孤儿迁移 ${s1.orphansMigrated}` : '';
    const summary = `${new Date().toLocaleTimeString()} · ${modeText} · ${dirLabel} (${revLabel})\n拉取：项目 +${s1.pNew}/更${s1.pUpd} · 词条 +${s1.eNew}/更${s1.eUpd}${delSuffix} · 冲突留存 ${s1.conflicts}${protSuffix}${orphanSuffix}`;
    lastSyncReportText = summary;
    saveSyncRuntimeState();
    document.getElementById('syncStatusText').textContent = summary;
    document.getElementById('syncBadgeText').textContent = `已同步 ${revLabel}`;
    refreshSyncTelemetryBanner();
    updateTopbarSyncIndicator('ok');
    if (!silent) showBanner(summary.replace('\n', ' · '));
    render();
    if (editingEntryId && byId('editorModal').classList.contains('open')) {
      const current = store.entries.find(e => e.id === editingEntryId);
      if (current) renderVersionHistory(current);
    }
    if (mainSegment === 'settings') renderSettingsView();
  } catch (e) {
    if (!targetUnchanged()) return;
    lastSyncReportText = '同步失败：' + e.message;
    saveSyncRuntimeState();
    document.getElementById('syncStatusText').textContent = lastSyncReportText;
    document.getElementById('syncBadgeText').textContent = '同步失败';
    updateTopbarSyncIndicator('err');
    if (!silent && !writeFailed) showToast(lastSyncReportText);
  } finally {
    isSyncInFlight = false;
    if (pendingFollowUpSync) {
      const nextSilent = pendingFollowUpSilent;
      const nextMode = pendingFollowUpMode;
      pendingFollowUpSync = false;
      pendingFollowUpSilent = true;
      pendingFollowUpMode = 'smart';
      setTimeout(() => { triggerCloudSync(nextSilent, nextMode); }, 150);
    }
  }
}
