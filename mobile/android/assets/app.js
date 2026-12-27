function showBanner(msg, withUndo = false, withInstall = false, action = '', entryId = '') {
  if (writeFailed && action !== 'retry' && byId('bannerStrip').classList.contains('visible')) return;
  const strip = document.getElementById('bannerStrip');
  clearTimeout(window.__toastTimer);
  byId('toastEl').style.display = 'none';
  strip.classList.remove('rejected-save');
  const actionBtn = byId('bannerAction');
  actionBtn.hidden = !action;
  actionBtn.dataset.actionName = action;
  actionBtn.dataset.entryId = entryId;
  actionBtn.textContent = action === 'retry' ? '重试' : '查看';
  const undoBtn = document.getElementById('bannerUndoBtn');
  const installBtn = document.getElementById('bannerInstallBtn');
  document.getElementById('bannerText').textContent = msg;
  if (undoBtn) {
    undoBtn.style.display = withUndo ? 'inline-flex' : 'none';
  }
  if (installBtn) {
    installBtn.style.display = withInstall ? 'inline-flex' : 'none';
  }
  strip.classList.add('visible');
  clearTimeout(window.__bannerTimer);
  if (action === 'retry') return;
  const timeoutMs = withInstall ? 15000 : (withUndo || action ? 6500 : 5000);
  window.__bannerTimer = setTimeout(dismissBanner, timeoutMs);
}

function performBannerAction() {
  const { actionName, entryId } = byId('bannerAction').dataset;
  if (actionName === 'retry') return retryStoreWrite();
  if (actionName !== 'view') return;
  if (sheetStack.length) return showToast('请先关闭当前窗口');
  dismissBanner();
  if (!store.entries.some(e => e.id === entryId && !e.deletedAt)) return showToast('词条已删除');
  openEditorSheet(entryId);
}

function dismissBanner() {
  clearTimeout(window.__bannerTimer);
  byId('bannerAction').hidden = true;
  byId('bannerAction').dataset.actionName = '';
  byId('bannerStrip').classList.remove('visible');
  byId('bannerStrip').classList.remove('rejected-save');
  if (writeFailed) updateSaveStatus();
  const undoBtn = document.getElementById('bannerUndoBtn');
  const installBtn = document.getElementById('bannerInstallBtn');
  if (undoBtn) undoBtn.style.display = 'none';
  if (installBtn) installBtn.style.display = 'none';
}

function showToast(msg) {
  const el = document.getElementById('toastEl');
  el.textContent = msg;
  el.style.display = 'block';
  clearTimeout(window.__toastTimer);
  window.__toastTimer = setTimeout(() => { el.style.display = 'none'; }, 1800);
}

// Keep presentation order separate from DOM order. Reopening an editor after
// saving should not add another back step or replace its original trigger.
const sheetStack = [];
function openSheet(id) {
  const el = byId(id);
  if (!el.classList.contains('open')) {
    const body = el.querySelector('.sheet-body');
    if (body) body.scrollTop = 0;
    sheetStack.push({ el, trigger: document.activeElement });
    el.style.zIndex = 4 + sheetStack.length;
    el.classList.add('open');
    el.tabIndex = -1;
    el.focus({ preventScroll: true });
    updateSheetFocus();
  }
  syncModalOpenBridge();
}

function updateSheetFocus() {
  const top = sheetStack[sheetStack.length - 1];
  function setInactive(el, inactive) {
    el.inert = inactive;
    el.setAttribute('aria-hidden', String(inactive));
  }
  setInactive(byId('appShell'), !!top);
  for (const sheet of sheetStack) setInactive(sheet.el, sheet !== top);
}

function dismissSheets(all = false) {
  const closing = sheetStack.splice(all ? 0 : -1);
  if (!closing.length) return;
  for (const { el } of closing) {
    el.classList.remove('open');
    el.inert = false;
    el.setAttribute('aria-hidden', 'false');
  }
  updateSheetFocus();
  syncModalOpenBridge();
  const parent = sheetStack[sheetStack.length - 1];
  let trigger = closing[0].trigger;
  // An update can replace the library rows while an editor is open.
  if (trigger && !trigger.isConnected && trigger.dataset && trigger.dataset.entryId) {
    const id = trigger.dataset.entryId;
    trigger = [...byId('entryList').querySelectorAll('[data-action="open-editor"]')].find(row => row.dataset.entryId === id);
  }
  if (trigger && trigger.isConnected && (!parent || parent.el.contains(trigger))) {
    trigger.focus({ preventScroll: true });
  } else if (parent) {
    parent.el.focus({ preventScroll: true });
  }
}

let backIntercepted = null;
function syncModalOpenBridge() {
  const intercept = sheetStack.length > 0 || mainSegment === 'settings' || searchOpen || !!(entryKindFilter || entryTagFilter);
  if (backIntercepted !== intercept && window.AndroidBridge && AndroidBridge.setModalOpen) {
    AndroidBridge.setModalOpen(intercept);
    backIntercepted = intercept;
  }
}

document.addEventListener('keydown', event => {
  if (event.isComposing || event.keyCode === 229) return;
  if (event.key === 'Escape' && window.__handleBackPress()) event.preventDefault();
  if (event.key !== 'Tab' || !sheetStack.length) return;
  // Older Android WebViews do not implement inert.
  const dialog = sheetStack[sheetStack.length - 1].el;
  const items = [...dialog.querySelectorAll('button, input, select, textarea, summary, [tabindex]')]
    .filter(el => !el.disabled && el.tabIndex >= 0 && el.getClientRects().length);
  const index = items.indexOf(document.activeElement);
  if (index === -1 || (event.shiftKey ? index === 0 : index === items.length - 1)) {
    event.preventDefault();
    const next = event.shiftKey ? items[items.length - 1] : items[0];
    (next || dialog).focus();
  }
});

function closeModals() {
  dismissSheets(true);
}

// User-initiated close: only the top sheet closes, and unsaved edits are never dropped silently.
function requestCloseTopModal() {
  if (!sheetStack.length) return false;
  const top = sheetStack[sheetStack.length - 1].el;
  if (top.id === 'groupModal' && !confirmDiscardGroupChanges()) return true;
  if (top.id === 'editorModal') {
    if (isEditorDirty() && !window.confirm('有未保存的修改，确定放弃吗？')) return true;
    clearEditorDraft();
  }
  dismissSheets();
  return true;
}

window.__handleBackPress = function() {
  if (requestCloseTopModal()) return true;
  if (mainSegment === 'settings') {
    switchMainSegment('library');
    return true;
  }
  if (searchOpen) {
    closeLibrarySearch();
    return true;
  }
  if (entryKindFilter || entryTagFilter) {
    resetFilters();
    return true;
  }
  return false;
};

// Both the activity and the page report a return to the foreground; one sync is enough.
let lastForegroundSyncMs = 0;
function syncOnForeground() {
  if (Date.now() - lastForegroundSyncMs < 3000) return;
  if (!isAutoSyncEnabled() || !getSyncCredentials().ep) return;
  lastForegroundSyncMs = Date.now();
  triggerCloudSync(true);
}

window.__onAppResume = function() {
  if (storageLocked) return;
  syncOnForeground();
  triggerSilentUpdateCheckIfNeeded(false);
};

// Never replace work in progress when recovering a queue of interrupted saves.
function updateDraftActions() {
  for (const [id, slot, kind] of [['restoreJotBtn', jotDrafts, '速记'], ['restoreEditorBtn', editorDrafts, '词条']]) {
    const button = byId(id);
    button.hidden = !slot.count();
    button.textContent = '恢复' + kind + '草稿 (' + slot.count() + ')';
  }
}

function restoreNextJot() {
  if (!jotDrafts.count() || sheetStack.length) return;
  if (searchOpen) closeLibrarySearch();
  if (currentTab !== 1) switchTab(1);
  if (byId('mobileQuickJotInput').value) return showToast('请先处理当前速记');
  restoreJotDraft(jotDrafts.next());
  resizeJot();
  updateDraftActions();
}

function restoreNextEditor() {
  if (!editorDrafts.count() || sheetStack.length) return;
  restoreEditorDraft(editorDrafts.next());
  updateDraftActions();
}

function saveLocalWork() {
  if (storageLocked) return;
  saveJotDraft();
  saveEditorDraftNow();
  // Background WebViews can suspend timers before the remaining parts run.
  flushPendingStoreSave(false, true);
}

document.addEventListener('visibilitychange', function() {
  if (document.visibilityState === 'hidden') {
    saveLocalWork();
  } else {
    syncOnForeground();
  }
});

window.addEventListener('pagehide', saveLocalWork);

const entryListScrollEl = document.getElementById('entryList');
if (entryListScrollEl) {
  entryListScrollEl.addEventListener('scroll', function() {
    lastListScrollTimeMs = Date.now();
    queueListUpdate();
  }, { passive: true });
}

setInterval(function() {
  if (document.visibilityState === 'visible' && isAutoSyncEnabled() && getSyncCredentials().ep) {
    triggerCloudSync(true);
  }
}, 45000);

function escapeHtml(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
    .replace(/`/g, '&#96;');
}

function hydrateSafeAreaInsets() {
  try {
    if (window.AndroidBridge && AndroidBridge.getSafeAreaInsets) {
      const insets = JSON.parse(AndroidBridge.getSafeAreaInsets());
      const st = document.documentElement.style;
      if (typeof insets.left === 'number') st.setProperty('--safe-left', insets.left + 'px');
      if (typeof insets.right === 'number') st.setProperty('--safe-right', insets.right + 'px');
      if (typeof insets.night === 'boolean') setSystemAppearance(insets.night);
      document.documentElement.classList.toggle('keyboard', insets.ime > 0);
      if (typeof insets.top === 'number') st.setProperty('--safe-top', insets.top + 'px');
      if (typeof insets.bottom === 'number') st.setProperty('--safe-bottom', insets.bottom + 'px');
      if (typeof insets.ime === 'number') st.setProperty('--ime-bottom', insets.ime + 'px');
      queueFieldReveal();
    }
  } catch (e) {}
}

document.addEventListener('click', function(event) {
  const el = event.target && event.target.closest ? event.target.closest('[data-action]') : null;
  if (!el) {
    if (event.target.classList && event.target.classList.contains('modal-backdrop')) requestCloseTopModal();
    return;
  }
  if (window.__suppressNextRowTap && el.closest('.entry-swipe-wrap')) return;
  const action = el.dataset.action;
  if (!action) return;

  if (action === 'toggle-todo') {
    event.stopPropagation();
    toggleTodoDone(el.dataset.entryId);
  } else if (action === 'copy-entry') {
    event.stopPropagation();
    copyEntry(el.dataset.entryId);
  } else if (action === 'open-editor') {
    openEditorSheet(el.dataset.entryId);
  } else if (action === 'select-group') {
    selectGroup(el.dataset.groupId);
  } else if (action === 'toggle-archived') {
    toggleShowArchived();
  } else if (action === 'new-group') {
    openGroupManagerModal(null);
  } else if (action === 'edit-group') {
    openGroupManagerModal(el.dataset.groupId);
  } else if (action === 'quick-kind') {
    selectQuickKind(el.dataset.value || null);
  } else if (action === 'filter-kind' || action === 'filter-tag') {
    const key = action === 'filter-kind' ? 'kind' : 'tag';
    filterDraft[key] = el.dataset.value === filterDraft[key] ? null : (el.dataset.value || null);
    renderFilterChoices();
  } else if (action === 'toggle-completed') {
    if (byId('searchInput').value.trim()) searchCompletedExpanded = !searchCompletedExpanded;
    else completedExpanded = !completedExpanded;
    render();
  } else if (action === 'expand-version') {
    toggleVersionText(el);
  } else if (action === 'copy-version') {
    copyVersionContent(el.dataset.versionId);
  } else if (action === 'rollback-version') {
    rollbackToVersion(el.dataset.entryId, el.dataset.versionId);
  } else if (action === 'clone-entry') {
    cloneEntryToProject(el.dataset.entryId, el.dataset.projectId);
  } else if (action === 'ref-clone-entry') {
    cloneEntryToProject(el.dataset.entryId, el.dataset.projectId);
    renderReferenceWindow();
  }
});

function setSystemAppearance(dark) {
  document.documentElement.setAttribute('data-system-theme', dark ? 'dark' : 'light');
}

// Android may focus the textarea before the keyboard or the save bar has
// resized the sheet. Scroll only its own container, never the library behind it.
let revealFrame = 0;
function queueFieldReveal() {
  if (revealFrame) return;
  revealFrame = requestAnimationFrame(() => {
    revealFrame = 0;
    revealFocusedField();
  });
}

function revealFocusedField() {
  const active = document.activeElement;
  if (!active || !active.closest || !['TEXTAREA', 'INPUT'].includes(active.tagName)) return;
  const scroller = active.closest('.sheet-body, .settings-body');
  if (!scroller || !scroller.clientHeight) return;
  if (scroller.id === 'editorBody') {
    scroller.style.setProperty('--field-room', Math.max(44, scroller.clientHeight - 16) + 'px');
  }
  const view = scroller.getBoundingClientRect();
  const field = active.getBoundingClientRect();
  if (field.top < view.top + 6 || field.height > view.height - 12) {
    scroller.scrollTop += field.top - view.top - 6;
  } else if (field.bottom > view.bottom - 6) {
    scroller.scrollTop += field.bottom - view.bottom + 6;
  }
}

// An empty quick composer collapses on blur. Do not move the list between
// pointerdown and the click that follows pointerup. No default gestures are
// intercepted, so scrolling and keyboard navigation keep their normal focus.
let jotPress = null;
function startJotPress(event) {
  if (event.isPrimary === false) return;
  jotPress = document.documentElement.classList.contains('writing-jot') ? event : null;
}
function endJotPress(event) {
  const press = jotPress;
  if (!press || press.pointerId !== event.pointerId) return;
  requestAnimationFrame(() => {
    if (jotPress !== press) return;
    jotPress = null;
    updateInputLayout();
  });
}
document.addEventListener('pointerdown', startJotPress, true);
document.addEventListener('pointerup', endJotPress, true);
document.addEventListener('pointercancel', endJotPress, true);
window.addEventListener('blur', () => { jotPress = null; updateInputLayout(); });

// Modern hosts send IME insets. Older ones resize the WebView itself.
function updateInputLayout() {
  if (jotPress && !sheetStack.length && currentTab === 1 && !searchOpen) return;
  const active = document.activeElement;
  const root = document.documentElement;
  const editing = active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA');
  // A press can blur an input before the click. Keep results and sheet
  // controls stationary throughout the press, even with a hardware keyboard.
  const withinTools = active && active.closest && active.closest('.composer-tools');
  const writing = active === byId('mobileQuickJotInput') ||
    (!!withinTools && root.classList.contains('writing-jot'));
  const fixedLayout = sheetStack.length || (searchOpen && mainSegment === 'library');
  // On older WebViews a portrait phone can shrink to 320 × 298 with the IME.
  const constrained = window.innerHeight < 270 || (window.innerWidth < 520 && window.innerHeight < 400);
  root.classList.toggle('short-input', fixedLayout ? constrained : !!(editing || writing) && window.innerHeight < 400);
  root.classList.toggle('writing-jot', writing);
}
byId('searchInput').addEventListener('compositionend', () => onSearchInput());
byId('refSearchInput').addEventListener('compositionend', () => onRefSearchInput());
document.addEventListener('focusin', () => { updateInputLayout(); queueFieldReveal(); });
document.addEventListener('focusout', () => requestAnimationFrame(updateInputLayout));

if (window.matchMedia) {
  const scheme = window.matchMedia('(prefers-color-scheme: dark)');
  setSystemAppearance(scheme.matches);
  scheme.addListener(event => {
    setSystemAppearance(event.matches);
    hydrateSafeAreaInsets();
  });
}
for (const id of ['syncEndpoint', 'syncToken']) {
  byId(id).addEventListener('input', () => {
    syncConfigEditing = byId('syncEndpoint').value !== syncFormBaseline.ep || byId('syncToken').value !== syncFormBaseline.tk;
    byId('syncDraftHint').hidden = !syncConfigEditing;
  });
}
window.addEventListener('resize', () => {
  queueListUpdate();
  queueFieldReveal();
  updateInputLayout();
  if (currentTab === 1) resizeJot();
  if (byId('editorModal').classList.contains('open')) resizeTitle();
});
hydrateSafeAreaInsets();
loadPreferencesAndStore();
if (storageLocked) {
  byId('appShell').hidden = true;
  byId('storageLocked').hidden = false;
} else {
  byId('privateKeyHint').hidden = !(window.AndroidBridge && AndroidBridge.usesPrivateFileKey && AndroidBridge.usesPrivateFileKey());
  loadColorPalette();
  loadListDensity();
  restoreJotDraft();
  updateBottomNavActiveState();
  hydrateSyncInputsFromStorage();
  refreshAppUpdateCardUI();
  render();
  resizeJot();
  restoreEditorDraft();
  updateDraftActions();
  if (isAutoSyncEnabled() && getSyncCredentials().ep) {
    setTimeout(function() { triggerCloudSync(true); }, 900);
  }
  if (isAutoUpdateEnabled()) {
    setTimeout(function() { triggerSilentUpdateCheckIfNeeded(true); }, 2500);
  }
}
window.promptPanelPageReady = true;
