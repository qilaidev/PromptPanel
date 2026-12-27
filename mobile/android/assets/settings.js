/* Settings View & CloudSyncService v2 Parity */
function getSyncCredentials() {
  if (storageLocked) return { ep: '', tk: '' };
  let ep = '';
  let tk = '';
  if (window.AndroidBridge && AndroidBridge.getEndpoint) {
    ep = AndroidBridge.getEndpoint() || '';
    tk = AndroidBridge.getApiKey() || '';
  }
  return { ep: ep.trim(), tk: tk.trim() };
}

function isAutoSyncEnabled() {
  if (storageLocked) return false;
  if (window.AndroidBridge && AndroidBridge.getAutoSync) {
    return !!AndroidBridge.getAutoSync();
  }
  return localStorage.getItem('promptpanel_cloud_sync_enabled') === 'true';
}

function syncAutoSyncSwitchUI(checked) {
  const sw = document.getElementById('autoSyncSwitch');
  if (!sw) return;
  sw.classList.toggle('checked', !!checked);
  sw.setAttribute('aria-checked', checked ? 'true' : 'false');
}

function updateTopbarSyncIndicator(state) {
  const dot = document.getElementById('topbarSyncDot');
  if (!dot) return;
  const creds = getSyncCredentials();
  byId('topbarSyncBtn').hidden = !creds.ep && state !== 'err';
  dot.classList.remove('ok', 'err');
  if (state === 'err') {
    dot.classList.add('err');
    return;
  }
  if (state === 'ok' || (creds.ep && isAutoSyncEnabled())) {
    dot.classList.add('ok');
  }
}

function refreshSyncTelemetryBanner() {
  const modeEl = document.getElementById('syncModeSummary');
  const revEl = document.getElementById('syncRevisionSummary');
  const subEl = document.getElementById('syncTelemetrySubline');
  const statusEl = document.getElementById('syncStatusText');
  const autoOn = isAutoSyncEnabled();
  const hasPending = localMutationSeq > lastSyncedMutationSeq;
  if (modeEl) {
    modeEl.textContent = autoOn ? '自动双向同步' : '手动同步';
  }
  if (revEl) {
    const revPart = lastSyncedRevision !== null ? ('云端 r' + lastSyncedRevision) : '尚未同步';
    revEl.textContent = hasPending ? (revPart + ' · 有待上传的修改') : revPart;
  }
  if (subEl) {
    subEl.textContent = autoOn
      ? '仅拉取合并不会上传本机修改。'
      : '双向同步会先合并云端更新，再上传本机修改。';
  }
  if (statusEl && lastSyncReportText && statusEl.textContent === '尚未执行云端同步') {
    statusEl.textContent = lastSyncReportText;
  }
}

let syncConfigEditing = false;
let syncFormBaseline = { ep: '', tk: '' };
function hydrateSyncInputsFromStorage() {
  const creds = getSyncCredentials();
  const epEl = document.getElementById('syncEndpoint');
  const tkEl = document.getElementById('syncToken');
  // Never overwrite a field while the user is typing in it.
  const typing = syncConfigEditing || document.activeElement && (document.activeElement === epEl || document.activeElement === tkEl);
  if (!typing) {
    syncFormBaseline = creds;
    if (epEl) epEl.value = creds.ep;
    if (tkEl) tkEl.value = creds.tk;
  }
  syncAutoSyncSwitchUI(isAutoSyncEnabled());
  syncAutoUpdateSwitchUI(isAutoUpdateEnabled());
  refreshAppUpdateCardUI();
  resetSyncedCursorForCreds(creds);
  refreshSyncTelemetryBanner();
  updateTopbarSyncIndicator();
}

let appUpdatePhase = { state: 'idle', version: '', build: 0, message: '', progress: -1 };
let lastAutoUpdateCheckMs = 0;

function getInstalledAppVersionLabel() {
  if (window.AndroidBridge && AndroidBridge.getAppVersionInfo) {
    const raw = String(AndroidBridge.getAppVersionInfo() || '').trim();
    const parts = raw.split('+');
    if (parts.length === 2) {
      return `v${parts[0]} (${parts[1]})`;
    }
    if (raw) return 'v' + raw;
  }
  return '网页预览';
}

function isAutoUpdateEnabled() {
  if (window.AndroidBridge && AndroidBridge.getAutoUpdate) {
    return !!AndroidBridge.getAutoUpdate();
  }
  const v = localStorage.getItem('promptpanel_auto_update_enabled');
  return v === 'true';
}

function syncAutoUpdateSwitchUI(checked) {
  const sw = document.getElementById('autoUpdateSwitch');
  if (!sw) return;
  sw.classList.toggle('checked', !!checked);
  sw.setAttribute('aria-checked', checked ? 'true' : 'false');
}

function toggleAutoUpdateSwitch() {
  const next = !isAutoUpdateEnabled();
  if (window.AndroidBridge && AndroidBridge.setAutoUpdate) {
    AndroidBridge.setAutoUpdate(next);
  }
  localStorage.setItem('promptpanel_auto_update_enabled', next ? 'true' : 'false');
  syncAutoUpdateSwitchUI(next);
  refreshAppUpdateCardUI();
  if (next) {
    showToast('已开启自动检查并预下载更新');
    triggerSilentUpdateCheckIfNeeded(true);
  } else {
    showToast('已关闭自动更新，仍可点击一键更新');
  }
}

function refreshAppUpdateCardUI() {
  const verLabel = getInstalledAppVersionLabel();
  const badgeEl = document.getElementById('updateVersionBadge');
  const btnEl = document.getElementById('checkUpdatePrimaryBtn');
  const statusEl = document.getElementById('appUpdateStatusText');
  if (!btnEl || !statusEl) return;

  const st = appUpdatePhase.state;
  if (st === 'checking') {
    if (badgeEl) badgeEl.textContent = '检查中';
    btnEl.textContent = '正在检查更新…';
    btnEl.disabled = true;
    statusEl.textContent = '正在连接更新源查询最新版本…';
  } else if (st === 'downloading') {
    const pct = typeof appUpdatePhase.progress === 'number' && appUpdatePhase.progress >= 0 ? appUpdatePhase.progress : -1;
    if (badgeEl) badgeEl.textContent = pct >= 0 ? `下载中 ${pct}%` : '下载中';
    btnEl.textContent = pct >= 0 ? `正在下载 v${appUpdatePhase.version} (${pct}%)` : `正在下载校验 v${appUpdatePhase.version}…`;
    btnEl.disabled = true;
    statusEl.textContent = pct >= 0
      ? `正在下载新版本 v${appUpdatePhase.version}（${pct}%）并核对 SHA-256 校验值…`
      : `正在下载新版本 v${appUpdatePhase.version} 并核对 SHA-256 校验值…`;
  } else if (st === 'ready') {
    if (badgeEl) badgeEl.textContent = `新版 v${appUpdatePhase.version}`;
    btnEl.textContent = `立即安装 v${appUpdatePhase.version}`;
    btnEl.disabled = false;
    statusEl.textContent = `新版本 v${appUpdatePhase.version} 已下载并校验通过，点击即可原位覆盖升级（数据完整保留）`;
  } else if (st === 'available') {
    if (badgeEl) badgeEl.textContent = `有新版 v${appUpdatePhase.version}`;
    btnEl.textContent = `一键下载安装 v${appUpdatePhase.version}`;
    btnEl.disabled = false;
    statusEl.textContent = `发现新版本 v${appUpdatePhase.version}，点击即可自动下载并调起安装`;
  } else if (st === 'up_to_date') {
    if (badgeEl) badgeEl.textContent = verLabel;
    btnEl.textContent = '检查更新';
    btnEl.disabled = false;
    statusEl.textContent = `已是最新版本 ${verLabel}`;
  } else if (st === 'error') {
    if (badgeEl) badgeEl.textContent = verLabel;
    btnEl.textContent = '重试';
    btnEl.disabled = false;
    statusEl.textContent = `上次检查未完成：${appUpdatePhase.message || '请检查网络'}`;
  } else {
    if (badgeEl) badgeEl.textContent = verLabel;
    btnEl.textContent = '检查更新';
    btnEl.disabled = false;
    statusEl.textContent = `当前版本 ${verLabel} · ${isAutoUpdateEnabled() ? '已启用后台自动预下载' : '手动检查模式'}`;
  }
}

function onTapCheckOrInstallUpdate() {
  if (appUpdatePhase.state === 'ready') {
    triggerInstallReadyUpdate();
    return;
  }
  if (window.AndroidBridge && AndroidBridge.checkAppUpdate) {
    showToast('正在检查并获取最新安装包…');
    AndroidBridge.checkAppUpdate(true, true);
  } else {
    copyDirectAndroidDownloadLink();
  }
}

function triggerInstallReadyUpdate() {
  dismissBanner();
  if (window.AndroidBridge && AndroidBridge.installDownloadedUpdate) {
    const res = String(AndroidBridge.installDownloadedUpdate() || '');
    if (res === 'NEED_INSTALL_PERMISSION') {
      showBanner('首次应用内升级请开启「允许安装未知应用」，开启后将自动弹出安装界面');
    } else if (res === 'MISSING_APK') {
      appUpdatePhase.state = 'idle';
      refreshAppUpdateCardUI();
      if (AndroidBridge.checkAppUpdate) {
        AndroidBridge.checkAppUpdate(true, true);
      }
    } else if (res.startsWith('ERROR:')) {
      showBanner('调起系统安装器失败：' + res.slice(6));
    }
  }
}

function resolveDirectAndroidApkUrl() {
  const { ep } = getSyncCredentials();
  if (ep) {
    try {
      const u = new URL(ep);
      if (u.protocol === 'http:' || u.protocol === 'https:') {
        const prefix = u.pathname.replace(/\/+$/, '').replace(/\/(?:v1\/(?:sync|promptpanel|update|health)|sync|health)$/, '');
        u.pathname = prefix + '/v1/update/download/android.apk';
        u.username = '';
        u.password = '';
        u.search = '';
        u.hash = '';
        return u.toString();
      }
    } catch (e) {}
  }
  return 'https://github.com/qilaidev/PromptPanel/releases/latest';
}

function copyDirectAndroidDownloadLink() {
  const url = resolveDirectAndroidApkUrl();
  return writeSystemClipboard('PromptPanel Android Download URL', url, () => showBanner('已复制安装包直链：' + url));
}

function triggerSilentUpdateCheckIfNeeded(forceNow = false) {
  if (!(window.AndroidBridge && AndroidBridge.checkAppUpdate)) return;
  if (!isAutoUpdateEnabled() && !forceNow) return;
  if (appUpdatePhase.state === 'ready' || appUpdatePhase.state === 'downloading' || appUpdatePhase.state === 'checking') {
    return;
  }
  const now = Date.now();
  if (!forceNow && now - lastAutoUpdateCheckMs < 4 * 3600 * 1000) {
    return;
  }
  lastAutoUpdateCheckMs = now;
  AndroidBridge.checkAppUpdate(false, true);
}

window.__onUpdateCheckResult = function(rawJson) {
  try {
    const data = typeof rawJson === 'string' ? JSON.parse(rawJson) : rawJson;
    if (!data || !data.state) return;
    appUpdatePhase = {
      state: data.state,
      version: data.version || '',
      build: data.build || 0,
      message: data.message || '',
      progress: typeof data.progress === 'number' ? data.progress : -1
    };
    refreshAppUpdateCardUI();
    if (data.state === 'up_to_date' && data.manual) {
      showBanner('当前已是最新版本 ' + getInstalledAppVersionLabel());
    } else if (data.state === 'ready') {
      if (data.manual) {
        triggerInstallReadyUpdate();
      } else {
        showBanner('新版本 v' + data.version + ' 已在后台下载校验就绪', false, true);
      }
    } else if (data.state === 'error' && data.manual) {
      showBanner('检查更新失败：' + (data.message || '网络不可达'));
    }
  } catch (e) {}
};

window.__onInstallPermissionDenied = function() {
  showBanner('尚未授予「允许安装未知应用」权限，请在系统设置开启后再次点击「立即安装」');
};

window.__onStorageError = function(msg) {
  // The native writer reports errors after accepting a snapshot. Keep the latest
  // in-memory library pending for the next lifecycle flush, without a retry loop.
  hasPendingStoreFlush = true;
  lastSyncedRevision = null;
  lastSyncedMutationSeq = -1;
  saveSyncRuntimeState();
  byId('toastEl').style.display = 'none';
  showBanner('本地数据库写入失败，请先导出词库备份。' + (msg || '请检查存储空间'));
};

function onTapTopbarSync() {
  const creds = getSyncCredentials();
  if (!creds.ep || syncConfigEditing) {
    openSyncSettings();
    return;
  }
  triggerCloudSync(false);
}

function normalizeEndpointInput(rawEp) {
  let clean = String(rawEp || '')
    .replace(/[\u200B-\u200D\uFEFF]/g, '')
    .trim()
    .replace(/[,，。;；]+$/, '');
  if (!clean) return '';
  if (!/^https?:\/\//i.test(clean)) {
    if (/^(localhost|127\.\d+\.\d+\.\d+|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[0-1])\.\d+\.\d+)(:\d+)?(\/.*)?$/i.test(clean)) {
      clean = 'http://' + clean;
    } else if (/^[a-z0-9.-]+\.[a-z]{2,}(:\d+)?(\/.*)?$/i.test(clean)) {
      clean = 'https://' + clean;
    }
  }
  return clean;
}

function parseSyncConfigText(rawText) {
  let trimmed = String(rawText || '')
    .replace(/[\u200B-\u200D\uFEFF]/g, '')
    .trim();
  if (!trimmed) return null;

  // Strip surrounding markdown code fences if present
  trimmed = trimmed.replace(/^```(?:json|text|yaml)?\s*/i, '').replace(/\s*```$/i, '').trim();

  // A library backup is data, not a configuration: links inside prompts must not become the sync server.
  if (/^\{/.test(trimmed) && /"(?:projects|entries)"\s*:\s*\[/.test(trimmed)) return null;

  // 1. Try direct JSON or embedded JSON object extraction
  const firstBrace = trimmed.indexOf('{');
  const lastBrace = trimmed.lastIndexOf('}');
  if (firstBrace >= 0 && lastBrace > firstBrace) {
    const jsonCandidate = trimmed.slice(firstBrace, lastBrace + 1);
    try {
      const obj = JSON.parse(jsonCandidate);
      if (obj && typeof obj === 'object' && !Array.isArray(obj.projects) && !Array.isArray(obj.entries)) {
        const ep = normalizeEndpointInput(obj.endpoint || obj.syncEndpoint || obj.cloudSyncEndpoint || obj.url || obj.server || '');
        const tk = String(obj.apiKey || obj.token || obj.bearerToken || obj.cloudSyncApiKey || obj.key || '').trim();
        const autoVal = obj.autoSync !== undefined ? !!obj.autoSync : (obj.cloudSyncEnabled !== undefined ? !!obj.cloudSyncEnabled : true);
        if (ep || tk) {
          return { endpoint: ep, apiKey: tk, autoSync: autoVal };
        }
      }
    } catch (e) {}
  }

  // 2. Match promptpanel://sync URI anywhere in text
  const uriMatch = trimmed.match(/promptpanel:\/\/sync[^\s"'<>]*/i);
  if (uriMatch) {
    try {
      const u = new URL(uriMatch[0]);
      const ep = normalizeEndpointInput(u.searchParams.get('endpoint') || u.searchParams.get('url') || '');
      const tk = (u.searchParams.get('apiKey') || u.searchParams.get('token') || '').trim();
      const autoParam = u.searchParams.get('autoSync');
      const autoVal = autoParam === null ? true : (autoParam !== '0' && autoParam !== 'false');
      if (ep || tk) {
        return { endpoint: ep, apiKey: tk, autoSync: autoVal };
      }
    } catch (e) {}
  }

  // 3. Match multi-line or chat message containing URL + optional Bearer/Token
  const urlMatch = trimmed.match(/https?:\/\/[^\s"'<>，。；,;]+/i);
  const tokenMatch = trimmed.match(/(?:Bearer\s+|(?:token|apiKey|api_key|令牌|密钥)\s*[:=：]\s*)([A-Za-z0-9._~+/-]{12,128})/i);
  if (urlMatch) {
    const ep = normalizeEndpointInput(urlMatch[0]);
    const tk = tokenMatch ? tokenMatch[1].trim() : '';
    return { endpoint: ep, apiKey: tk, autoSync: tk ? true : null };
  }

  // 4. Bare LAN IP:port or domain:port
  const normalizedBare = normalizeEndpointInput(trimmed);
  if (/^https?:\/\/\S+$/i.test(normalizedBare) && !trimmed.includes(' ') && !trimmed.includes('\n')) {
    return { endpoint: normalizedBare, apiKey: '', autoSync: null };
  }

  return null;
}

function applyParsedSyncConfig(cfg, sourceLabel) {
  if (!cfg) return false;
  const epEl = document.getElementById('syncEndpoint');
  const tkEl = document.getElementById('syncToken');
  // A token belongs to one server: it is not carried over to a different host.
  const hostOf = (url) => { try { return new URL(url).host; } catch (e) { return ''; } };
  const previousHost = hostOf(getSyncCredentials().ep);
  if (cfg.endpoint && epEl) epEl.value = cfg.endpoint;
  if (cfg.apiKey && tkEl) tkEl.value = cfg.apiKey;
  else if (cfg.endpoint && tkEl && previousHost && hostOf(cfg.endpoint) !== previousHost) tkEl.value = '';
  if (!saveSyncSettings(true)) return false;

  if (cfg.endpoint) {
    const auto = cfg.autoSync !== false && getSyncCredentials().tk.length >= 12;
    onToggleAutoSync(auto);
    syncAutoSyncSwitchUI(auto);
  }
  syncAuthPaused = false;
  refreshSyncTelemetryBanner();
  updateTopbarSyncIndicator();

  if (cfg.endpoint) {
    showBanner(`已从${sourceLabel}导入同步配置，正在拉取云端词库…`);
    triggerCloudSync(false);
  } else {
    showToast(`已从${sourceLabel}填入访问令牌`);
  }
  return true;
}

function pasteSyncConfigFromClipboard() {
  const applyRaw = (raw) => {
    const cfg = parseSyncConfigText(raw);
    if (!cfg) {
      showToast('剪贴板未识别到电脑端同步配置 JSON 或 URL');
      return;
    }
    applyParsedSyncConfig(cfg, '剪贴板');
  };

  const syncClip = readSystemClipboard();
  if (syncClip && syncClip.trim()) {
    applyRaw(syncClip);
    return;
  }
  if (navigator.clipboard && navigator.clipboard.readText) {
    navigator.clipboard.readText()
      .then(txt => applyRaw(txt || ''))
      .catch(() => showToast('剪贴板为空或无读取权限'));
    return;
  }
  showToast('剪贴板为空，请先在电脑端点击「复制手机配置」');
}

function handleSyncInputPaste(event) {
  const clipData = event && (event.clipboardData || window.clipboardData);
  if (!clipData) return;
  const pasted = (clipData.getData('text') || '').trim();
  if (!pasted) return;
  if (pasted.includes('{') || /promptpanel:\/\/sync/i.test(pasted) || /Bearer\s+/i.test(pasted) || pasted.includes('\n')) {
    const cfg = parseSyncConfigText(pasted);
    if (cfg && (cfg.endpoint || cfg.apiKey)) {
      event.preventDefault();
      applyParsedSyncConfig(cfg, '粘贴配置');
    }
  }
}

function triggerQrScanInput() {
  const input = document.getElementById('qrFileInput');
  if (input) input.click();
}

async function onSelectQrImage(inputEl) {
  const file = inputEl && inputEl.files && inputEl.files[0];
  if (!file) return;
  try {
    if (typeof window.BarcodeDetector === 'function') {
      const detector = new BarcodeDetector({ formats: ['qr_code'] });
      const bitmap = await createImageBitmap(file);
      const codes = await detector.detect(bitmap);
      if (bitmap && bitmap.close) bitmap.close();
      if (codes && codes.length > 0 && codes[0].rawValue) {
        const cfg = parseSyncConfigText(codes[0].rawValue);
        if (cfg) {
          applyParsedSyncConfig(cfg, '配对二维码');
          return;
        }
      }
      showToast('未在图片中识别到有效的 PromptPanel 配对二维码');
    } else {
      showBanner('当前系统 WebView 不支持图片二维码直读，请用系统相机扫码复制文本后点「粘贴配置」');
    }
  } catch (e) {
    showBanner('二维码解析失败，请用系统相机扫码复制文本后点「粘贴配置」');
  } finally {
    inputEl.value = '';
  }
}

function toggleAutoSyncSwitch() {
  const next = !isAutoSyncEnabled();
  if (next && syncConfigEditing) {
    showToast('请先保存同步配置');
    return;
  }
  if (next && !getSyncCredentials().ep) {
    syncAutoSyncSwitchUI(false);
    showToast('请先填写或粘贴云端同步服务地址');
    return;
  }
  onToggleAutoSync(next);
  syncAutoSyncSwitchUI(next);
  resetSyncedCursorForCreds(getSyncCredentials());
  syncAuthPaused = false;
  refreshSyncTelemetryBanner();
  updateTopbarSyncIndicator();
  if (next) {
    showToast('已开启自动同步，正在执行首次双向同步…');
    triggerCloudSync(false, 'smart');
  } else {
    showToast('已关闭自动同步，已切换为手动同步模式');
  }
}

function onToggleAutoSync(checked) {
  if (window.AndroidBridge && AndroidBridge.setAutoSync) {
    AndroidBridge.setAutoSync(checked);
  }
  localStorage.setItem('promptpanel_cloud_sync_enabled', checked ? 'true' : 'false');
}

function renderSettingsView() {
  hydrateSyncInputsFromStorage();
  syncSortSelectUI();

  const activeProjects = activeProjectsList();
  const activeEntries = activeEntriesList();
  const pCount = activeProjects.length;
  const eCount = activeEntries.length;
  const vCount = (store.versions || []).length;
  document.getElementById('storageStatsLine').textContent = `${pCount} 个分组 · ${eCount} 条内容 · ${vCount} 个版本`;

  const countsByProj = new Map();
  for (const e of activeEntries) {
    const pid = e.projectId || e.project_id;
    countsByProj.set(pid, (countsByProj.get(pid) || 0) + 1);
  }

  const groupListEl = document.getElementById('settingsGroupList');
  groupListEl.innerHTML = activeProjects.map(p => {
    const kind = p.groupKindRaw || p.group_kind || (p.isDefault ? 'category' : 'project');
    const kindLabel = kind === 'inbox' ? '系统内置' : (kind === 'category' ? '分类' : '项目');
    const cnt = countsByProj.get(p.id) || 0;
    const arch = (p.isArchived || p.is_archived) ? ' · 已归档' : '';
    return `
      <div class="settings-row">
        <div>
          <div class="settings-row-label">${escapeHtml(p.name)}</div>
          <div class="settings-row-desc">${kindLabel} · ${cnt} 条词条${arch}</div>
        </div>
        <button class="mini-pill-btn" data-action="edit-group" data-group-id="${escapeHtml(p.id)}">编辑</button>
      </div>
    `;
  }).join('');
}

function readSyncForm() {
  const ep = normalizeEndpointInput(byId('syncEndpoint').value);
  const tk = byId('syncToken').value.trim().replace(/^Bearer\s+/i, '');
  const saved = getSyncCredentials();
  if (!ep && tk) {
    showBanner('请填写服务地址，或同时清空地址和访问令牌。');
    return null;
  }
  if (ep && saved.ep && tk && tk === saved.tk) {
    let sameServer = false;
    try { sameServer = new URL(ep).origin === new URL(saved.ep).origin; } catch (e) {}
    if (!sameServer) {
      showBanner('服务地址已更换，请填写新服务器的访问令牌。');
      return null;
    }
  }
  return { ep, tk };
}

function saveSyncSettings(silent = false) {
  if (storageLocked) return false;
  if (!window.AndroidBridge || !AndroidBridge.saveSettings) {
    showToast('网页预览不保存同步配置，请在 Android 客户端配对');
    return false;
  }
  const draft = readSyncForm();
  if (!draft) return false;
  const { ep, tk } = draft;
  byId('syncEndpoint').value = ep;
  byId('syncToken').value = tk;
  try {
    const accepted = AndroidBridge.saveSettings(ep, tk);
    const saved = getSyncCredentials();
    if (accepted === false || saved.ep !== ep || saved.tk !== tk) throw new Error();
  } catch (_) {
    syncConfigEditing = true;
    byId('syncDraftHint').hidden = false;
    showBanner('未能安全保存同步配置。请检查设备解锁状态和剩余空间后重试。');
    return false;
  }
  syncFormBaseline = { ep, tk };
  syncConfigEditing = false;
  byId('syncDraftHint').hidden = true;
  byId('syncBadgeText').textContent = ep ? '已保存' : '未配置';
  resetSyncedCursorForCreds({ ep, tk });
  syncAuthPaused = false;
  refreshSyncTelemetryBanner();
  updateTopbarSyncIndicator();
  if (!silent) {
    showToast('已保存同步配置');
    if (isAutoSyncEnabled() && ep) {
      triggerCloudSync(true);
    }
  }
  return true;
}

/* JSON Export & Import */
function copyExportedJson() {
  flushPendingStoreSave();
  const json = JSON.stringify(store, null, 2);
  return writeSystemClipboard('PromptPanel Backup JSON', json,
    () => showBanner('已将完整词库 JSON 复制到系统剪贴板'),
    () => showBanner('复制失败，请改用「导出文件」'));
}

function exportLibraryFile() {
  flushPendingStoreSave();
  if (!(window.AndroidBridge && AndroidBridge.exportTextFile)) {
    copyExportedJson();
    return;
  }
  const day = formatShortDay(new Date().toISOString());
  AndroidBridge.exportTextFile(`PromptPanel-${day}.json`, JSON.stringify(store, null, 2));
}

window.__onExportResult = function(result) {
  if (result === 'OK') showBanner('词库已导出到所选文件');
  else if (result === 'CANCELLED') showToast('已取消导出');
  else showBanner('导出失败：' + String(result).replace(/^ERROR:/, ''));
};

function openImportJsonModal() {
  document.getElementById('importJsonTextarea').value = '';
  openSheet('importJsonModal');
}

function confirmImportJson() {
  const raw = (document.getElementById('importJsonTextarea').value || '').trim();
  if (!raw) {
    showToast('请粘贴 JSON 内容');
    return;
  }
  let parsed = null;
  try {
    parsed = JSON.parse(raw);
  } catch (e) {}
  const isLibrary = parsed && (Array.isArray(parsed.projects) || Array.isArray(parsed.entries));
  if (!isLibrary) {
    const syncCfg = parseSyncConfigText(raw);
    if (syncCfg) {
      closeModals();
      openSyncSettings();
      applyParsedSyncConfig(syncCfg, 'JSON 粘贴框');
    } else {
      showToast(parsed ? 'JSON 中没有分组或词条数据' : 'JSON 格式无效，请检查是否复制完整');
    }
    return;
  }
  try {
    const s = mergeRemoteEnvelope(parsed);
    persistStore(true);
    closeModals();
    renderSettingsView();
    render();
    showBanner(`导入完成：新增分组 ${s.pNew}，新增词条 ${s.eNew}，更新 ${s.eUpd}`);
  } catch (e) {
    showToast('导入失败：' + e.message);
  }
}
