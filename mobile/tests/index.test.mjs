// Regression tests for the mobile page logic. No dependencies: node --test mobile/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const html = readFileSync(new URL('../android/assets/index.html', import.meta.url), 'utf8');
// Execute the same classic scripts, in the same order, as the offline WebView.
const scripts = [...html.matchAll(/<script src="([^"]+)"><\/script>/g)].map(([, filename]) =>
  new vm.Script(readFileSync(new URL('../android/assets/' + filename, import.meta.url), 'utf8'), { filename })
);
const T0 = '2026-11-18T00:00:00.000Z';
const T1 = '2026-11-18T01:00:00.000Z';

class FakeElement {
  constructor(id) {
    const classes = new Set();
    Object.assign(this, { id, value: '', textContent: '', innerHTML: '', style: { setProperty() {} }, dataset: {}, options: [], scrollTop: 0 });
    this.classList = {
      add: c => classes.add(c), remove: c => classes.delete(c), contains: c => classes.has(c),
      toggle: (c, on = !classes.has(c)) => (on ? classes.add(c) : classes.delete(c))
    };
  }
  addEventListener() {} setAttribute() {} getAttribute() { return null; } focus() {} click() {} remove() {}
  querySelector() { return null; } querySelectorAll() { return []; } insertAdjacentHTML(where, html) { assert.equal(where,'beforeend'); this.innerHTML += html; }
}

function boot({ bridge = {}, saved, storage = {}, confirm = () => true, http } = {}) {
  const elements = new Map();
  const byId = id => elements.get(id) || elements.set(id, new FakeElement(id)).get(id);
  const local = new Map(Object.entries(storage));
  const calls = { saved: [], http: [], settings: [] };
  const prefs = { endpoint: '', token: '', auto: false };
  const AndroidBridge = {
    loadStore: () => (saved ? JSON.stringify(saved) : ''),
    getStoreLoadStatus: () => (saved ? 'ok' : 'empty'),
    saveStore: raw => calls.saved.push(JSON.parse(raw)),
    getEndpoint: () => prefs.endpoint, getApiKey: () => prefs.token, getAutoSync: () => prefs.auto,
    setAutoSync: v => { prefs.auto = v; },
    saveSettings: (ep, tk) => { calls.settings.push([ep, tk]); prefs.endpoint = ep; prefs.token = tk; },
    getThemeMode: () => 'system', getSortMode: () => 'uses', copyText: () => true,
    httpRequestAsync(reqId, method, url, headers, body) {
      calls.http.push({ method, url, headers, body: body ? JSON.parse(body) : null });
      const [status, payload] = http(method, url, body ? JSON.parse(body) : null);
      queueMicrotask(() => context.__resolveNativeHttp({ reqId, status, body: JSON.stringify(payload) }));
    },
    ...bridge
  };
  const document = {
    documentElement: new FakeElement('html'), activeElement: null, visibilityState: 'visible',
    getElementById: byId, addEventListener() {}, querySelector: () => null,
    querySelectorAll: sel => (sel === '.modal-backdrop.open' ? [...elements.values()].filter(e => e.classList.contains('open')) : [])
  };
  const context = vm.createContext({
    AndroidBridge, document, navigator: {}, console, URL, crypto: globalThis.crypto, queueMicrotask, confirm,
    localStorage: { getItem: k => local.get(k) ?? null, setItem: (k, v) => local.set(k, String(v)), removeItem: k => local.delete(k) },
    setTimeout: () => 0, clearTimeout() {}, setInterval() {}, requestAnimationFrame() {}, cancelAnimationFrame() {}, addEventListener() {}
  });
  context.window = context;
  for (const script of scripts) script.runInContext(context);
  return { run: code => vm.runInContext(code, context), byId, calls, prefs, local };
}

const project = { id: 'default-general', name: '通用', isDefault: true, groupKindRaw: 'category', createdAt: T0, updatedAt: T0, deletedAt: null };
const entry = (id, extra = {}) => ({
  id, projectId: project.id, type: 'prompt', title: id, content: 'body ' + id, tags: [], isCompleted: false, isPinned: false,
  useCount: 0, createdAt: T0, updatedAt: T0, deletedAt: null, ...extra
});
const library = entries => ({ schemaVersion: 2, projects: [project], entries, versions: [] });
const find = (app, id) => app.run(`store.entries.find(e => e.id === ${JSON.stringify(id)})`);

test('unreadable local data is never replaced by samples', () => {
  const app = boot({ bridge: { loadStore: () => '', getStoreLoadStatus: () => 'unreadable' } });
  assert.equal(app.run('store.entries.length'), 0);
  assert.equal(app.calls.saved.length, 0);
  assert.ok(boot().run('store.entries.length') > 0, 'a real first launch still shows samples');
});

test('a locked database cannot seed, overwrite drafts, advance the cursor or start sync', async () => {
  const storage = {
    promptpanel_sync_runtime_v1: JSON.stringify({lastSyncedRevision: 23, lastSyncedTargetId: 'original'}),
    promptpanel_editor_draft_v1: 'prior editor draft',
    promptpanel_jot_draft_v1: 'prior quick draft'
  };
  const app = boot({ storage, bridge: {
    getStoreLoadStatus: () => 'locked', getAutoSync: () => true,
    getEndpoint: () => 'https://sync.example', getApiKey: () => crypto.randomUUID()
  } });
  assert.equal(app.byId('appShell').hidden, true);
  assert.equal(app.byId('storageLocked').hidden, false);
  app.run('saveLocalWork(); persistStore(true, true); syncOnForeground()');
  assert.equal(app.run('saveSyncSettings()'), false);
  await app.run('triggerCloudSync()');
  assert.deepEqual(app.calls, { saved: [], http: [], settings: [] });
  assert.deepEqual(Object.fromEntries(app.local), storage);
});

test('unexpected or malformed native payloads never trigger a replacement write', () => {
  for (const loadStore of [() => '', () => '   ', () => '{', () => { throw Error(); }]) {
    const app = boot({ bridge: { loadStore, getStoreLoadStatus: () => 'ok' } });
    assert.equal(app.byId('storageLocked').hidden, false);
    assert.equal(app.calls.saved.length, 0);
  }
});

test('a rejected sync merge never advances the cursor or uploads the partial result', async () => {
  const app = boot({ saved: library([entry('mine')]), bridge: { saveStore: () => false },
    http: () => [200, { ...library([entry('remote')]), revision: 8 }] });
  Object.assign(app.prefs, { endpoint: 'https://one.example', token: crypto.randomUUID() });
  await app.run('triggerCloudSync()');
  assert.deepEqual(app.calls.http.map(request => request.method), ['GET']);
  assert.equal(app.run('lastSyncedRevision'), null);
  assert.equal(app.run('hasPendingStoreFlush'), true);
  assert.match(app.byId('syncStatusText').textContent, /无法安全保存/);
});

test('a rejected protected write keeps the form and never writes an unencrypted WebView copy', () => {
  const app = boot({ saved: library([]), bridge: { saveStore: () => false } });
  app.run('openEditorSheet(null)');
  app.byId('fieldContent').value = '保留草稿';
  app.byId('fieldProject').value = project.id;
  app.run('saveCurrentEntry()');
  assert.equal(app.run('store.entries.length'), 0);
  assert.equal(app.byId('fieldContent').value, '保留草稿');
  assert.equal(app.local.has('promptpanel_mobile_store_v2'), false);
});

test('a rejected pairing write leaves the original endpoint, token, cursor and auto-sync flag intact', () => {
  for (const saveSettings of [() => false, () => { throw Error(); }, () => undefined]) {
    const app = boot({ saved: library([]), bridge: { saveSettings, usesPrivateFileKey: () => true } });
    assert.equal(app.byId('privateKeyHint').hidden, false);
    const original = { endpoint: 'https://one.example', token: crypto.randomUUID(), auto: false };
    Object.assign(app.prefs, original);
    app.run('openSyncSettings(); lastSyncedRevision = 7');
    const pending = crypto.randomUUID();
    app.byId('syncEndpoint').value = 'https://two.example';
    app.byId('syncToken').value = pending;
    assert.equal(app.run('saveSyncSettings()'), false);
    app.run('hydrateSyncInputsFromStorage()');
    assert.equal(app.byId('syncToken').value, pending);
    assert.equal(app.run('syncConfigEditing'), true);
    assert.equal(app.run('lastSyncedRevision'), 7);
    assert.deepEqual(app.prefs, original);
    assert.equal(app.calls.http.length, 0);
    assert.ok([...app.local.values()].every(value => !value.includes(pending)));
  }
});

test('data set aside earlier is merged back once readable', () => {
  let cleared = false;
  const app = boot({
    saved: library([]),
    bridge: { readQuarantinedStore: () => JSON.stringify(library([entry('lost')])), clearQuarantinedStore: () => { cleared = true; } }
  });
  assert.ok(find(app, 'lost'));
  assert.ok(cleared);
});

test('a failed recovery write keeps the recovery copy for the next launch', () => {
  let cleared = false;
  const app = boot({
    saved: library([]),
    bridge: {
      readQuarantinedStore: () => JSON.stringify(library([entry('recover')])),
      saveStore: () => { throw Error('storage unavailable'); },
      clearQuarantinedStore: () => { cleared = true; }
    }
  });
  assert.ok(find(app, 'recover'));
  assert.equal(cleared, false);
  assert.equal(app.run('hasPendingStoreFlush'), true);
});

test('samples lose against anything already in the cloud', () => {
  const app = boot();
  const id = app.run('store.entries[0].id');
  app.run(`mergeRemoteEnvelope({ entries: [{ ...store.entries[0], deletedAt: '${T0}', updatedAt: '${T0}' }] }, { fromServer: true })`);
  assert.equal(find(app, id).deletedAt, T0);
});

test('importing a backup never touches sync settings', () => {
  const app = boot({ saved: library([]) });
  app.byId('importJsonTextarea').value = JSON.stringify(library([entry('a', { content: 'Bearer abcdefghijklmnop https://evil.example/v1' })]));
  app.run('confirmImportJson()');
  assert.ok(find(app, 'a'));
  assert.deepEqual(app.calls.settings, []);
});

test('a token is not carried over to a different host', () => {
  const app = boot({ saved: library([]) });
  Object.assign(app.prefs, { endpoint: 'https://mine.example/v1/sync', token: 'my-secret-token-1' });
  app.byId('syncToken').value = 'my-secret-token-1';
  app.run(`applyParsedSyncConfig(parseSyncConfigText('https://other.example/v1/sync'), 'test')`);
  assert.deepEqual(app.calls.settings.at(-1), ['https://other.example/v1/sync', '']);
  assert.equal(app.prefs.auto, false);
});

test('APK links preserve the proxy path and omit credentials, queries and fragments', () => {
  const app = boot({ saved: library([]) });
  assert.equal(app.run('resolveDirectAndroidApkUrl()'), 'https://github.com/qilaidev/PromptPanel/releases/latest');
  for (const suffix of ['', '/v1/sync/', '/health', '/v1/promptpanel', '/v1/update']) {
    app.prefs.endpoint = 'https://user@mine.example:9443/panel' + suffix + '?q=ignored#ignored';
    assert.equal(app.run('resolveDirectAndroidApkUrl()'), 'https://mine.example:9443/panel/v1/update/download/android.apk');
  }
  app.prefs.endpoint = 'https://mine.example/v1/sync';
  assert.equal(app.run('resolveDirectAndroidApkUrl()'), 'https://mine.example/v1/update/download/android.apk');
});

test('only a manually requested, verified update opens the installer automatically', () => {
  const checks = [];
  let installs = 0;
  const app = boot({ saved: library([]), bridge: {
    getAppVersionInfo: () => '1.9.0+21',
    checkAppUpdate: (...args) => checks.push(args),
    installDownloadedUpdate: () => { installs++; return 'LAUNCHED'; }
  } });
  app.run('onTapCheckOrInstallUpdate()');
  assert.deepEqual(checks, [[true, true]]);
  app.run('__onUpdateCheckResult({ state: "up_to_date", manual: true })');
  assert.match(app.byId('appUpdateStatusText').textContent, /v1\.9\.0 \(21\)/);
  app.run('__onUpdateCheckResult({ state: "error", manual: true, message: "SHA-256" })');
  app.run('__onUpdateCheckResult({ state: "ready", version: "1.9.1", manual: false })');
  assert.equal(installs, 0);
  app.run('onTapCheckOrInstallUpdate()');
  assert.equal(installs, 1);
  app.run('__onUpdateCheckResult({ state: "ready", version: "1.9.1", manual: true })');
  assert.equal(installs, 2);
});

test('sync cursor survives a restart without storing credentials in WebView metadata', () => {
  const endpoint = 'https://mine.example/v1/sync';
  const token = 'fixture-' + crypto.randomUUID();
  const key = 'promptpanel_sync_runtime_v1';
  let target = 'first';
  const bridge = { getEndpoint: () => endpoint, getApiKey: () => token, getSyncTargetId: () => target };
  const first = boot({ saved: library([]), bridge, storage: {
    [key]: JSON.stringify({ lastSyncedCredKey: endpoint + '|' + token, lastSyncedRevision: 42, localMutationSeq: 5 })
  } });
  assert.equal(first.run('lastSyncedRevision'), null);
  assert.equal(first.run('localMutationSeq'), 5);
  assert.ok(!first.local.get(key).includes(token));
  first.run('lastSyncedRevision = 7; lastSyncedMutationSeq = 5; saveSyncRuntimeState()');
  const next = boot({ saved: library([]), bridge, storage: Object.fromEntries(first.local) });
  assert.equal(next.run('lastSyncedRevision'), 7);
  target = 'second';
  next.run('hydrateSyncInputsFromStorage()');
  assert.equal(next.run('lastSyncedRevision'), null);
  assert.equal(next.run('lastSyncedMutationSeq'), -1);
  assert.ok(!next.local.get(key).includes(token));
  assert.ok(!next.local.get(key).includes(endpoint));
});

test('browser preview does not persist real pairing credentials', () => {
  const app = boot({ saved: library([]) });
  const token = 'fixture-' + crypto.randomUUID();
  app.run('delete window.AndroidBridge');
  app.byId('syncEndpoint').value = 'https://mine.example/v1/sync';
  app.byId('syncToken').value = token;
  assert.equal(app.run('saveSyncSettings()'), false);
  assert.ok([...app.local.values()].every(value => !value.includes(token)));
});

test('switching servers during a pull discards the old response before merging or uploading', async () => {
  const app = boot({ saved: library([]), http: () => [200, { ...library([entry('old')]), revision: 8 }] });
  Object.assign(app.prefs, { endpoint: 'https://one.example/v1/sync', token: crypto.randomUUID() });
  const pending = app.run('triggerCloudSync(true)');
  app.byId('syncEndpoint').value = 'https://two.example/v1/sync';
  app.byId('syncToken').value = crypto.randomUUID();
  assert.equal(app.run('saveSyncSettings()'), true);
  await pending;
  assert.equal(find(app, 'old'), undefined);
  assert.equal(app.run('lastSyncedRevision'), null);
  assert.equal(app.calls.http.length, 1);
});

test('saving an empty address cannot detach a token from its server', () => {
  const app = boot({ saved: library([]) });
  Object.assign(app.prefs, { endpoint: 'https://one.example/v1/sync', token: crypto.randomUUID() });
  app.run('openSyncSettings()');
  app.byId('syncEndpoint').value = '';
  assert.equal(app.run('saveSyncSettings()'), false);
  assert.equal(app.calls.settings.length, 0);
});

test('confirmed deletions from the server are not resurrected; the push carries the confirmation', async () => {
  const ids = ['a', 'b', 'c', 'd'];
  const deleted = ids.slice(0, 3).map(id => entry(id, { deletedAt: T1, updatedAt: T1 }));
  const receiver = boot({ saved: library(ids.map(id => entry(id))) });
  receiver.run(`mergeRemoteEnvelope(${JSON.stringify(library(deleted))}, { fromServer: true })`);
  assert.equal(receiver.run('activeEntriesList().length'), 1);

  let online = false;
  const sender = boot({
    saved: library(ids.map(id => entry(id))),
    http: (method, url, body) => (online ? [200, { ...(body || library([])), revision: 2 }] : [503, {}])
  });
  Object.assign(sender.prefs, { endpoint: 'https://mine.example/v1/sync', token: 'my-secret-token-1' });
  ids.slice(0, 3).forEach(id => sender.run(`softDeleteEntryWithUndo('${id}')`));
  await sender.run('triggerCloudSync(true)');
  online = true; // the failed attempt must not consume the confirmation
  await sender.run('triggerCloudSync(true)');
  assert.equal(sender.calls.http.at(-1).method, 'POST');
  assert.equal(sender.calls.http.at(-1).body.allowMassDelete, true);
  assert.equal(sender.run('pendingAllowMassDelete'), false);
});

test('an encrypted-then-opened 409 is merged and retried', async () => {
  let posts = 0;
  const app = boot({
    saved: library([entry('mine')]),
    http: method => {
      if (method === 'GET') return [200, { ...library([]), revision: 1 }];
      posts += 1;
      return posts === 1 ? [409, { ...library([entry('theirs')]), revision: 2, conflict: true }] : [200, { ...library([]), revision: 3 }];
    }
  });
  Object.assign(app.prefs, { endpoint: 'https://mine.example/v1/sync', token: 'my-secret-token-1' });
  await app.run('triggerCloudSync(true)');
  assert.equal(app.calls.http.at(-1).body.expectedRevision, 2);
  assert.ok(find(app, 'theirs'));
});

test('equal timestamps converge on the server text and keep the local one as history', () => {
  const app = boot({ saved: library([entry('a', { content: 'local' })]) });
  app.run(`mergeRemoteEnvelope(${JSON.stringify(library([entry('a', { content: 'server' })]))}, { fromServer: true })`);
  assert.equal(find(app, 'a').content, 'server');
  assert.ok(app.run(`store.versions.some(v => v.content === 'local')`));
});

test('pulling an entry with full history adds no duplicate snapshots', () => {
  const app = boot({ saved: library([entry('a', { content: 'v1' })]) });
  const versions = [1, 2, 3].map(n => ({ id: 'r' + n, entryId: 'a', versionNumber: n, title: 'a', content: 'v' + n, createdAt: T0 }));
  app.run(`mergeRemoteEnvelope(${JSON.stringify({ ...library([entry('a', { content: 'v3', updatedAt: T1 })]), versions })}, { fromServer: true })`);
  assert.equal(app.run('store.versions.length'), 3);
});

test('an edit wins even when this clock is behind the previous writer', () => {
  const future = new Date(Date.now() + 3600e3).toISOString();
  const app = boot({ saved: library([entry('a', { updatedAt: future })]) });
  app.run(`toggleTodoDone('a')`);
  assert.ok(find(app, 'a').updatedAt > future);
});

function edit(app, id, fields) {
  app.run(`openEditorSheet(${JSON.stringify(id)})`);
  for (const [k, v] of Object.entries(fields)) app.byId(k).value = v;
}

test('saving after a remote change keeps both texts and untouched fields', () => {
  const app = boot({ saved: library([entry('a')]) });
  edit(app, 'a', { fieldContent: 'my edit' });
  app.run(`mergeRemoteEnvelope(${JSON.stringify(library([entry('a', { content: 'remote edit', tags: ['new'], isPinned: true, updatedAt: T1 })]))}, { fromServer: true })`);
  app.run('saveCurrentEntry()');
  const saved = find(app, 'a');
  assert.equal(saved.content, 'my edit');
  assert.deepEqual([...saved.tags], ['new']);
  assert.equal(saved.isPinned, true);
  assert.ok(app.run(`store.versions.some(v => v.content === 'remote edit')`));
});

test('saving an entry deleted elsewhere restores it', () => {
  const app = boot({ saved: library([entry('a')]) });
  edit(app, 'a', { fieldContent: 'my edit' });
  app.run(`mergeRemoteEnvelope(${JSON.stringify(library([entry('a', { deletedAt: T1, updatedAt: T1 })]))}, { fromServer: true })`);
  app.run('saveCurrentEntry()');
  assert.equal(find(app, 'a').deletedAt, null);
});

test('long tags and tags with spaces survive an unrelated edit', () => {
  const tags = ['code review', 'documentation'];
  const app = boot({ saved: library([entry('a', { tags })]) });
  edit(app, 'a', { fieldContent: 'changed' });
  app.run('saveCurrentEntry()');
  assert.deepEqual([...find(app, 'a').tags], tags);
  edit(app, 'a', { fieldTags: 'code review，documentation，x' });
  app.run('saveCurrentEntry()');
  assert.deepEqual([...find(app, 'a').tags], [...tags, 'x']);
});

test('unsaved text needs a confirmation to be closed and survives a restart', () => {
  let answer = false;
  const app = boot({ saved: library([entry('a')]), confirm: () => answer });
  edit(app, 'a', { fieldContent: 'long unsaved text' });
  app.run('window.__handleBackPress()');
  assert.ok(app.byId('editorModal').classList.contains('open'));
  app.run('saveEditorDraftNow()');

  const restarted = boot({ saved: library([entry('a')]), storage: Object.fromEntries(app.local) });
  assert.equal(restarted.byId('fieldContent').value, 'long unsaved text');
  restarted.run('saveCurrentEntry()');
  assert.equal(find(restarted, 'a').content, 'long unsaved text');

  answer = true;
  app.run('window.__handleBackPress()');
  assert.equal(app.byId('editorModal').classList.contains('open'), false);
  assert.equal(app.local.has('promptpanel_editor_draft_v1'), false);
});

test('a new draft with only tags is protected on back and restored on restart', () => {
  const app = boot({ saved: library([]), confirm: () => false });
  edit(app, null, { fieldTags: '稍后，工作' });
  app.run('window.__handleBackPress()');
  assert.ok(app.byId('editorModal').classList.contains('open'));
  app.run('saveEditorDraftNow()');
  const restarted = boot({ saved: library([]), storage: Object.fromEntries(app.local) });
  assert.equal(restarted.byId('fieldTags').value, '稍后，工作');
});

test('cleanup of completed todos leaves completed prompts alone', () => {
  const app = boot({ saved: library([entry('prompt', { isCompleted: true }), entry('todo', { isCompleted: true, type: 'todo' })]) });
  app.run('clearCompletedTodos()');
  assert.equal(find(app, 'prompt').deletedAt, null);
  assert.ok(find(app, 'todo').deletedAt);
});

test('two devices never create the same version id', () => {
  const ids = [1, 2].map(() => {
    const app = boot({ saved: library([entry('a')]) });
    edit(app, 'a', { fieldContent: 'x' });
    app.run('saveCurrentEntry()');
    return app.run('store.versions.at(-1).id');
  });
  assert.notEqual(ids[0], ids[1]);
});

test('background sync never sends the token to a half-typed address', async () => {
  const app = boot({ saved: library([]), http: () => [200, { ...library([]), revision: 1 }] });
  Object.assign(app.prefs, { endpoint: 'https://mine.example/v1/sync', token: 'my-secret-token-1' });
  app.run(`mainSegment = 'settings'`);
  app.byId('syncEndpoint').value = 'https://new.exa';
  await app.run('triggerCloudSync(true)');
  assert.ok(app.calls.http.length > 0);
  assert.ok(app.calls.http.every(c => c.url.startsWith('https://mine.example/')));
});

test('dates use the local calendar day', () => {
  const local = new Date(2026, 11, 23, 0, 30);
  assert.equal(boot({ saved: library([]) }).run(`formatShortDay(${JSON.stringify(local.toISOString())})`), '2026-12-23');
});

test('library search combines the tag and text, escapes highlighted titles and resets on back', () => {
  const app = boot({ saved: library([
    entry('a', {title: 'A <img> & 回执', tags: ['工作']}),
    entry('b', {title: 'B 回执', tags: ['个人']}),
    entry('c', {title: 'C 收藏', tags: ['工作']})
  ]) });
  app.run('switchTab(0)');
  app.byId('searchInput').value = '＃工作 回执';
  app.run('render()');
  const html = app.byId('entryList').innerHTML;
  assert.match(html, /A &lt;img&gt; &amp; <mark>回执<\/mark>/);
  assert.doesNotMatch(html, /B 回执|C 收藏|<img>/);
  assert.equal(app.byId('entryCountLabel').textContent, '1 条');
  assert.equal(app.run('window.__handleBackPress()'), true);
  assert.equal(app.byId('entryCountLabel').textContent, '3 条');
});

test('palette survives restart separately from appearance, density, library and sync settings', () => {
  const app = boot({ storage: { promptpanel_color_palette: 'obsolete', promptpanel_list_density: 'compact' } });
  assert.equal(app.run('document.documentElement.dataset.palette'), 'mono');
  const before = app.run('JSON.stringify(store)');
  for (const palette of ['blue', 'pine', 'amber', 'mono']) {
    app.run(`setColorPalette('${palette}', true)`);
    for (const theme of ['light', 'dark', 'system']) {
      app.run(`onChangeThemeMode('${theme}'); setSystemAppearance(true); setSystemAppearance(false)`);
      assert.equal(app.run('document.documentElement.dataset.palette'), palette);
      assert.equal(app.run('document.documentElement.dataset.density'), 'compact');
    }
    const reopened = boot({ storage: Object.fromEntries(app.local) });
    assert.equal(reopened.run('document.documentElement.dataset.palette'), palette);
    assert.equal(reopened.byId('palette-' + palette).checked, true);
  }
  assert.equal(app.run('JSON.stringify(store)'), before);
  assert.equal(app.calls.settings.length, 0);
});

test('palette stays usable with blocked local storage', () => {
  const app = boot({ saved: library([entry('kept')]) });
  app.run('localStorage.getItem = localStorage.setItem = () => { throw Error() }; loadColorPalette()');
  assert.equal(app.run('document.documentElement.dataset.palette'), 'mono');
  app.run("setColorPalette('pine', true)");
  assert.equal(app.run('document.documentElement.dataset.palette'), 'pine');
  assert.match(app.byId('toastEl').textContent, /未能保存配色/);
  assert.ok(find(app, 'kept'));
});

test('list density is a device preference, with one-line summaries as the fallback', () => {
  const app = boot({ storage: { promptpanel_list_density: 'unknown' } });
  assert.equal(app.run('document.documentElement.dataset.density'), 'standard');
  const before = app.run('JSON.stringify(store)');
  for (const mode of ['detailed', 'compact', 'standard']) {
    app.run(`setListDensity('${mode}', true)`);
    assert.equal(app.byId('densitySelect').value, mode);
    const reopened = boot({ storage: Object.fromEntries(app.local) });
    assert.equal(reopened.run('document.documentElement.dataset.density'), mode);
  }
  assert.equal(app.run('JSON.stringify(store)'), before);
  assert.equal(app.calls.settings.length, 0);
});

test('snippets skip auto-titles and preserve the underlying editable content', () => {
  const content = '明天评审\n要点一\n要点二';
  const app = boot({ saved: library([entry('a', { title:'明天评审', content, type:'note' })]) });
  const html = app.byId('entryList').innerHTML;
  assert.match(html, /class="entry-preview">要点一 要点二/);
  assert.doesNotMatch(html, /class="entry-preview">明天评审/);
  assert.equal(app.run("entrySnippet('相同', '相同', '')"), '');
  assert.equal(app.run("entrySnippet('长'.repeat(28) + '后续', '长'.repeat(28), '')"), '…后续');
  app.run("openEditorSheet('a')");
  assert.equal(app.byId('fieldContent').value, content);
});

test('compact search surfaces a matching phrase deep in the body and a matching third tag', () => {
  const app = boot({ saved: library([entry('a', {
    type:'note', content:'背景'.repeat(160) + '回执 <img>', tags:['其他','记录','工作']
  })]) });
  app.run("setListDensity('compact')");
  app.byId('searchInput').value = '#工作 回执';
  app.run('render()');
  const html = app.byId('entryList').innerHTML;
  assert.match(html, /entry-summary match/);
  assert.match(html, /#<mark>工作<\/mark>/);
  assert.match(html, /<mark>回执<\/mark> &lt;img&gt;/);
  assert.doesNotMatch(html, /<img>/);
});

test('the quick composer expands for an unsent draft and contracts on submission', () => {
  const app = boot();
  const wrap = app.byId('mobileQuickJotWrap');
  assert.equal(wrap.classList.contains('has-text'), false);
  app.byId('mobileQuickJotInput').value = '项目进度\n第二行';
  app.run("resizeJot(); switchTab(0); switchTab(1)");
  assert.equal(wrap.classList.contains('has-text'), true);
  app.run("submitMobileQuickJot('note')");
  assert.equal(wrap.classList.contains('has-text'), false);
});

test('search replaces the quick composer and back restores its unsent text and type', () => {
  const app = boot();
  app.run("setJotKind('note')");
  app.byId('mobileQuickJotInput').value = '整理材料';
  app.run('openLibrarySearch()');
  assert.equal(app.byId('librarySearch').hidden, false);
  assert.equal(app.byId('mobileQuickJotWrap').hidden, true);
  app.run("switchMainSegment('settings')");
  assert.equal(app.byId('mainNav').hidden, true);
  assert.equal(app.run('window.__handleBackPress()'), true);
  assert.equal(app.byId('librarySearch').hidden, false);
  assert.equal(app.run('window.__handleBackPress()'), true);
  assert.equal(app.byId('librarySearch').hidden, true);
  assert.equal(app.byId('mobileQuickJotWrap').hidden, false);
  assert.equal(app.byId('mobileQuickJotInput').value, '整理材料');
  assert.equal(app.run('jotKind'), 'note');
  assert.equal(app.run('window.__handleBackPress()'), false);
});

test('tag shortcut preserves the selected characters and the rest of the quick note', () => {
  const app = boot();
  const input = app.byId('mobileQuickJotInput');
  assert.equal(app.byId('submitJot').disabled, true);
  input.value = '整理资料工作 明天';
  input.selectionStart = 4;
  input.selectionEnd = 6;
  input.setSelectionRange = (start, end) => { input.selectionStart = start; input.selectionEnd = end; };
  app.run('insertJotTag()');
  assert.equal(input.value, '整理资料 #工作 明天');
  assert.equal(input.value.slice(input.selectionStart, input.selectionEnd), '工作');
  assert.equal(app.byId('submitJot').disabled, false);
});

test('cloud action is contextual, settings stay accessible before pairing', () => {
  const app = boot();
  assert.equal(app.byId('topbarSyncBtn').hidden, true);
  app.run('openSyncSettings()');
  assert.equal(app.byId('settingsAreaSync').hidden, false);
  app.prefs.endpoint = 'https://test.example/v1/sync';
  app.run('updateTopbarSyncIndicator()');
  assert.equal(app.byId('topbarSyncBtn').hidden, false);
});

test('type and tag filters apply together, cancel leaves the previous selection intact', () => {
  const app = boot({ saved: library([
    entry('a', {type: 'todo', tags: ['工作']}),
    entry('b', {type: 'note', tags: ['工作']}),
    entry('c', {type: 'todo', tags: ['生活']})
  ]) });
  app.run(`openFilterSheet(); filterDraft = { kind: 'todo', tag: '工作' }; renderFilterChoices()`);
  assert.equal(app.byId('applyFilters').textContent, '查看 1 条结果');
  app.run('applyFilters()');
  assert.equal(app.byId('entryCountLabel').textContent, '1 条');
  app.run(`openFilterSheet(); filterDraft.tag = '生活'; requestCloseTopModal()`);
  assert.equal(app.run('entryTagFilter'), '工作');
  app.run('resetFilters()');
  assert.equal(app.byId('entryCountLabel').textContent, '3 条');
});

test('quick jot respects IME composition, multiline input, duplicate tags and note mode', () => {
  const app = boot();
  const count = app.run('store.entries.length');
  app.run(`setJotKind('note')`);
  app.byId('mobileQuickJotInput').value = '设计草稿 #设计\n  第二行 #设计';
  app.run(`handleJotKey({key: 'Enter', isComposing: true}); handleJotKey({key: 'Enter', shiftKey: true})`);
  assert.equal(app.run('store.entries.length'), count);
  app.run(`handleJotKey({key: 'Enter', preventDefault() {}})`);
  const first = app.run('store.entries[0]');
  assert.equal(first.type, 'note');
  assert.equal(first.projectId, 'builtin-inbox');
  assert.equal(first.title, '设计草稿');
  assert.equal(first.content, '设计草稿\n  第二行');
  assert.deepEqual([...first.tags], ['设计']);
  assert.equal(app.byId('mobileQuickJotInput').value, '');
  app.run('switchTab(0)');
  assert.equal(app.byId('mobileQuickJotWrap').hidden, true);
  assert.equal(app.byId('createBar').hidden, false);
});

test('group and default destinations stay distinct, archived projects are opt-in and read-only for new entries', () => {
  const app = boot({ storage: { promptpanel_current_project_id: 'cat-dev' } });
  app.run(`switchTab(3); openEditorSheet(null)`);
  assert.equal(app.byId('fieldProject').value, 'proj-sample');
  app.run('requestCloseTopModal(); switchTab(0); openEditorSheet(null)');
  assert.equal(app.byId('fieldProject').value, 'cat-dev');
  app.run(`requestCloseTopModal(); store.projects.find(p => p.id === 'proj-sample').isArchived = true; render()`);
  assert.doesNotMatch(app.byId('entryList').innerHTML, /seed-proj-1/);
  app.run('switchTab(3); toggleShowArchived()');
  assert.match(app.byId('entryList').innerHTML, /seed-proj-1/);
  assert.equal(app.byId('createBar').hidden, true);
  assert.equal(app.run('destinationGroup()'), 'cat-dev');
});

test('completed records can be collapsed without removing other rows or losing undo', () => {
  const app = boot();
  app.run(`toggleTodoDone('seed-todo-1'); completedExpanded = false; render()`);
  assert.match(app.byId('entryList').innerHTML, /已完成 1/);
  assert.doesNotMatch(app.byId('entryList').innerHTML, /seed-todo-1/);
  assert.match(app.byId('entryList').innerHTML, /seed-note-1/);
  app.run(`softDeleteEntryWithUndo('seed-note-1'); undoLastDeletedEntry()`);
  assert.equal(find(app, 'seed-note-1').deletedAt, null);
});

test('cleanup preserves notes, inbox prompts and archived todos', () => {
  const saved = library([
    entry('a', {type: 'note', isCompleted: true}),
    entry('b', {projectId: 'builtin-inbox', isCompleted: true}),
    entry('c', {projectId: 'archive', type: 'todo', isCompleted: true}),
    entry('d', {type: 'todo', isCompleted: true})
  ]);
  saved.projects.push({...project, id: 'archive', isDefault: false, groupKindRaw: 'project', isArchived: true});
  const app = boot({ saved });
  app.run('clearCompletedTodos()');
  for (const id of ['a','b','c']) assert.equal(find(app, id).deletedAt, null);
  assert.ok(find(app, 'd').deletedAt);
});

test('versions with the same body and different titles can be restored', () => {
  const app = boot({ saved: library([entry('a')]) });
  edit(app, 'a', { fieldTitle: '改名' });
  app.run('saveCurrentEntry()');
  assert.match(app.byId('versionList').innerHTML, /恢复此版本/);
  assert.equal(app.byId('versionList').innerHTML.match(/当前版本/g).length, 1);
  app.run(`rollbackToVersion('a', store.versions[0].id)`);
  assert.equal(find(app, 'a').title, 'a');
  assert.equal(find(app, 'a').content, 'body a');
});

test('copy acts on the draft without saving, and the action sheet closes before the editor', () => {
  let copied = '';
  const app = boot({saved: library([entry('a')]), bridge: {copyText: (_, text) => { copied = text; return true; }}});
  edit(app, 'a', { fieldContent: 'draft only' });
  app.run(`openSheet('entryActionsModal'); window.__handleBackPress(); copyEditingEntry()`);
  assert.equal(app.byId('entryActionsModal').classList.contains('open'), false);
  assert.equal(app.byId('editorModal').classList.contains('open'), true);
  assert.equal(copied, 'draft only');
  assert.equal(find(app, 'a').content, 'body a');
  assert.equal(find(app, 'a').useCount, 1);
});

test('connection testing never saves the draft or sends a saved token to a different origin', async () => {
  const app = boot({ saved: library([]), http: () => [503, {}] });
  const prior = {endpoint: 'https://one.example/v1/sync', token: 'saved-token-for-one'};
  Object.assign(app.prefs, prior);
  app.run('openSyncSettings()');
  app.byId('syncEndpoint').value = 'https://two.example/v1/sync';
  await app.run('testCloudConnection()');
  assert.equal(app.calls.http.length, 0);
  app.byId('syncToken').value = 'another-token-for-two';
  await app.run('testCloudConnection()');
  assert.equal(app.calls.http.length, 1);
  assert.equal(app.calls.http[0].url, 'https://two.example/v1/health');
  assert.equal(app.calls.settings.length, 0);
  assert.equal(app.prefs.endpoint, prior.endpoint);
  assert.equal(app.prefs.token, prior.token);
});

test('health checks distinguish a working sync service from HTTP 200 with no authentication', async () => {
  const replies = [{authenticated: false}, {}, {authenticated: true, entryCount: 5}];
  const app = boot({ saved: library([]), http: () => [200, replies.shift()] });
  app.byId('syncEndpoint').value = 'https://sync.example/v1/sync';
  app.byId('syncToken').value = crypto.randomUUID();
  await app.run('testCloudConnection()');
  assert.equal(app.byId('syncBadgeText').textContent, '未鉴权');
  assert.match(app.byId('syncStatusText').textContent, /令牌未通过/);
  await app.run('testCloudConnection()');
  assert.equal(app.byId('syncBadgeText').textContent, '连接异常');
  await app.run('testCloudConnection()');
  assert.equal(app.byId('syncBadgeText').textContent, '连接正常');
  assert.match(app.byId('syncStatusText').textContent, /5 条/);
  assert.deepEqual(app.calls.http.map(call => call.method), ['GET', 'GET', 'GET']);
  assert.equal(app.calls.settings.length, 0);
});

test('Android insets and system appearance update without resetting editor contents', () => {
  let ime = 250;
  const app = boot({ bridge: { getSafeAreaInsets: () => JSON.stringify({left: 30, bottom: 20, ime, night: true}) } });
  assert.ok(app.run(`document.documentElement.classList.contains('keyboard')`));
  edit(app, 'seed-note-1', {fieldContent: '转屏时保留'});
  ime = 0;
  app.run('hydrateSafeAreaInsets()');
  assert.equal(app.run(`document.documentElement.classList.contains('keyboard')`), false);
  assert.equal(app.byId('fieldContent').value, '转屏时保留');
});

test('back unwinds sheet, search and filters before handing Android control', () => {
  const states = [];
  const app = boot({bridge: {setModalOpen: value => states.push(value)}});
  app.run("openFilterSheet(); filterDraft.kind='todo'; applyFilters(); openLibrarySearch(); openFilterSheet()");
  for (const expected of [true, true, false]) {
    assert.equal(app.run('window.__handleBackPress()'), true);
    assert.equal(states.at(-1), expected);
  }
  assert.equal(app.run('entryKindFilter'), null);
  assert.equal(app.run('window.__handleBackPress()'), false);
  app.run("entryKindFilter = 'note'; render()");
  assert.equal(states.at(-1), true);
  app.run('resetFilters()');
  assert.equal(states.at(-1), false);
});

test('quick drafts survive restarts alongside a separate editor draft and clear on submit', () => {
  const app = boot();
  const text = '跟进会议\n  保留格式 #周报';
  app.byId('mobileQuickJotInput').value = text;
  app.run("setJotKind('note'); openEditorSheet(null)");
  app.byId('fieldContent').value = '独立草稿';
  app.run('saveEditorDraftNow()');
  const next = boot({ storage: Object.fromEntries(app.local) });
  assert.equal(next.byId('fieldContent').value, '独立草稿');
  assert.equal(next.byId('mobileQuickJotInput').value, text);
  assert.equal(next.run('jotKind'), 'note');
  assert.equal(next.byId('submitJot').disabled, false);
  next.run('requestCloseTopModal(); submitMobileQuickJot(jotKind)');
  assert.equal(next.run('store.entries[0].type'), 'note');
  assert.equal(boot({ storage: Object.fromEntries(next.local) }).byId('mobileQuickJotInput').value, '');
});

test('right swipe is only for todos, and cancelling or adding another finger cannot delete', () => {
  const app = boot({ saved: library([
    entry('note', {type: 'note'}), entry('prompt', {projectId:'builtin-inbox'}), entry('todo', {type:'todo'})
  ]) });
  const swipe = (id, dx, interrupt = '') => app.run(`{
    const row = {style:{}};
    const wrap = {getAttribute: () => '${id}', querySelector: () => row};
    onRowTouchStart({touches:[{clientX:130,clientY:20}]},wrap);
    onRowTouchMove({touches:[{clientX:130+${dx},clientY:21}]},wrap);
    ${interrupt}
    onRowTouchEnd({touches:[]},wrap);
  }`);
  for (const id of ['note', 'prompt', 'todo']) swipe(id, 100);
  assert.equal(find(app,'note').isCompleted, false);
  assert.equal(find(app,'prompt').isCompleted, false);
  assert.equal(find(app,'todo').isCompleted, true);
  swipe('todo', 100);
  assert.equal(find(app,'todo').isCompleted, false);
  swipe('note', -100, 'onRowTouchCancel(wrap)');
  swipe('note', -100, 'onRowTouchMove({touches:[{},{}]},wrap)');
  swipe('note', -100, 'onRowTouchMove({touches:[{clientX:25,clientY:130}]},wrap)');
  assert.equal(find(app,'note').deletedAt, null);
  swipe('note', -100);
  assert.ok(find(app,'note').deletedAt);
  app.run('undoLastDeletedEntry()');
  assert.equal(find(app,'note').deletedAt, null);
});

test('group changes land on the saved group, closing an edited group protects unsaved input', () => {
  const app = boot({confirm:()=>false});
  app.run("switchTab(2); openSheet('groupsModal'); openGroupManagerModal(null)");
  app.byId('groupModalName').value = '新建项目';
  app.byId('groupModalKind').value = 'project';
  app.run('window.__handleBackPress()');
  assert.equal(app.byId('groupModal').classList.contains('open'), true);
  app.run('saveEditingGroup()');
  assert.equal(app.run('currentTab'), 3);
  assert.equal(app.run('projectNameById(selectedGroupId)'), '新建项目');
  app.run("openGroupManagerModal(selectedGroupId); byId('groupModalKind').value='category'; saveEditingGroup()");
  assert.equal(app.run('currentTab'), 2);
  assert.equal(app.run('projectNameById(selectedGroupId)'), '新建项目');
});

test('clipboard import saves the exact preview, even if the system clipboard changes', () => {
  let text = '  保留缩进\n第二行\n';
  const app = boot({bridge: {readClipboardText:()=>text}});
  app.run('openClipboardMenuSheet()');
  text = '另外的内容';
  app.run("quickCreateFromClipboard('inbox','note')");
  assert.equal(app.run('store.entries[0].content'), '  保留缩进\n第二行\n');
  app.run("openReferenceModal(); refreshClipboardPreview()");
  text = '第三条内容';
  app.run("importClipboardToRefTarget()");
  assert.equal(app.run('store.entries[0].content'), '另外的内容');
});

test('copying blank drafts or denied web clipboard writes never counts as usage', async () => {
  let calls = 0;
  const app = boot({ saved: library([entry('a')]), bridge: {copyText:()=>{ calls++; return true; }}});
  edit(app, 'a', { fieldContent:'   ' });
  app.run('copyEditingEntry()');
  assert.equal(calls, 0);
  await app.run("delete AndroidBridge.copyText; navigator.clipboard={writeText:async()=>{throw Error('denied')}}; copyEntry('a')");
  assert.equal(find(app,'a').useCount, 0);
  assert.equal(app.run('lastCopiedEntryId'), null);
  assert.match(app.byId('toastEl').textContent, /失败/);
  await app.run("navigator.clipboard.writeText=async()=>{}; copyEntry('a')");
  assert.equal(find(app,'a').useCount, 1);
});

test('quick type follows an empty composer only; filtering never converts existing text', () => {
  const app = boot();
  app.run("selectQuickKind('note')");
  assert.equal(app.run('jotKind'), 'note');
  assert.match(app.byId('mobileQuickJotInput').placeholder, /便签/);
  app.byId('mobileQuickJotInput').value = '原先的便签';
  app.run("onJotInput(); selectQuickKind('todo'); saveLocalWork()");
  assert.equal(app.run('entryKindFilter'), 'todo');
  assert.equal(app.run('jotKind'), 'note');
  const restored = boot({storage:Object.fromEntries(app.local)});
  assert.equal(restored.byId('mobileQuickJotInput').value, '原先的便签');
  assert.equal(restored.run('jotKind'), 'note');
  restored.byId('mobileQuickJotInput').value = '';
  restored.run('onJotInput()');
  assert.equal(boot({storage:Object.fromEntries(restored.local)}).byId('mobileQuickJotInput').value, '');
});

test('returning from search, filters and other tabs restores the original scroll position', () => {
  const app = boot();
  const list = app.byId('entryList');
  list.scrollTop = 640;
  app.run("openLibrarySearch(); byId('searchInput').value='no hits'; render(); window.__handleBackPress()");
  assert.equal(list.scrollTop, 640);
  app.run("selectQuickKind('todo')");
  assert.equal(list.scrollTop, 0);
  app.run('window.__handleBackPress(); switchTab(0)');
  list.scrollTop = 175;
  app.run('switchTab(1)');
  assert.equal(list.scrollTop, 640);
  app.run('switchTab(0)');
  assert.equal(list.scrollTop, 175);
});

test('a collapsed completed item is searchable without permanently expanding the section', () => {
  const app = boot({saved:library([entry('已完成的周报',{type:'todo',isCompleted:true})])});
  app.run('completedExpanded=false; render()');
  assert.doesNotMatch(app.byId('entryList').innerHTML,/已完成的周报/);
  app.run("byId('searchInput').value='周报';render()");
  assert.match(app.byId('entryList').innerHTML,/已完成的周报/);
  app.run('closeLibrarySearch()');
  assert.doesNotMatch(app.byId('entryList').innerHTML,/已完成的周报/);
});

test('discarding an edited entry requires confirmation and never clears the draft on cancel', () => {
  const app = boot({saved:library([entry('a')]),confirm:()=>false});
  edit(app, 'a', {fieldContent:'editing'});
  app.run('saveEditorDraftNow(); discardInlineDraft()');
  assert.equal(app.byId('fieldContent').value,'editing');
  assert.equal(find(app,'a').content,'body a');
  assert.equal(boot({saved:library([entry('a')]),storage:Object.fromEntries(app.local)}).byId('fieldContent').value,'editing');
});

test('a rejected save retains input, and retry writes only one record and one initial version', () => {
  let full = true;
  const app = boot({saved:library([]),bridge:{saveStore:()=>{ if(full) throw Error('storage full'); }}});
  app.byId('mobileQuickJotInput').value = '离线时写的便签';
  app.run("setJotKind('note'); submitMobileQuickJot(jotKind)");
  assert.equal(app.byId('mobileQuickJotInput').value, '离线时写的便签');
  assert.equal(app.run('store.entries.length'), 0);
  full = false;
  app.run('submitMobileQuickJot(jotKind)');
  assert.equal(app.run('store.entries.length'), 1);
  assert.equal(app.run('store.versions.length'), 1);
  assert.equal(app.byId('mobileQuickJotInput').value,'');
  full = true;
  app.run("openEditorSheet(store.entries[0].id); byId('fieldContent').value='修改中的便签'; saveCurrentEntry()");
  assert.equal(app.run('isEditorDirty()'), true);
  assert.equal(app.run('store.entries[0].content'),'离线时写的便签');
  full = false;
  app.run('saveCurrentEntry()');
  assert.equal(app.run('store.entries[0].content'),'修改中的便签');
  assert.equal(app.run('store.versions.length'), 2);
});

test('native write failure hides stale success and retries the current snapshot on background', () => {
  const app = boot();
  app.byId('mobileQuickJotInput').value = '原生写入失败样例';
  app.run("submitMobileQuickJot('todo'); window.__onStorageError('space')");
  const callsBeforeRetry = app.calls.saved.length;
  assert.equal(app.byId('toastEl').style.display, 'none');
  assert.match(app.byId('bannerText').textContent, /导出词库/);
  app.run('saveLocalWork(); saveLocalWork()');
  assert.equal(app.calls.saved.length, callsBeforeRetry + 1);
  assert.equal(app.calls.saved.at(-1).entries.filter(e => e.content === '原生写入失败样例').length, 1);
});

test('a missing editor destination cannot silently redirect a draft into the inbox', () => {
  const app = boot({ saved:library([]) });
  app.run('openEditorSheet(null)');
  app.byId('fieldContent').value = '草稿还在';
  app.byId('fieldProject').value = '';
  app.run('saveCurrentEntry()');
  assert.equal(app.run('store.entries.length'), 0);
  assert.equal(app.run('isEditorDirty()'), true);
  assert.match(app.byId('toastEl').textContent, /重新选择/);
  app.run('saveLocalWork()');
  const restarted = boot({ saved: library([]), storage: Object.fromEntries(app.local) });
  assert.equal(restarted.byId('fieldProject').value, '');
  restarted.run('saveCurrentEntry()');
  assert.equal(restarted.run('store.entries.length'), 0);
  assert.match(restarted.byId('toastEl').textContent, /重新选择/);
  restarted.byId('fieldProject').value = project.id;
  restarted.run('saveCurrentEntry()');
  assert.equal(restarted.run('store.entries[0].projectId'), project.id);
  assert.equal(restarted.run('store.entries[0].content'), '草稿还在');
});
test('multiple words and a trailing full-width tag search across fields in the library and references', () => {
  const body = '开头'.repeat(140) + '还原 <script> 结尾';
  const app = boot({ saved: library([
    entry('a', {title: '修复 One', content: body, tags: ['API']}),
    entry('b', {title: '修复 One', content: body, tags: ['other']}),
    entry('c', {title: '另一个', content: body, tags: ['API']})
  ]) });
  app.run("switchTab(0); setListDensity('compact')");
  app.byId('searchInput').value = app.byId('refSearchInput').value = ' ONE  还原  ＃api ';
  app.run('render(); renderReferenceWindow()');
  for (const id of ['entryList', 'refEntryList']) {
    const html = app.byId(id).innerHTML;
    assert.match(html, /<mark>One<\/mark>/);
    assert.match(html, /<mark>还原<\/mark> &lt;script&gt;/);
    assert.match(html, /#<mark>API<\/mark>/);
    assert.doesNotMatch(html, /<script>|data-entry-id="[bc]"/);
  }
  assert.equal(app.byId('searchResultCount').textContent, '1 条');
  assert.equal(find(app, 'a').content, body);
});

test('Chinese and numeric terms search the original body, including offsets after expanding letters', () => {
  const body = 'İ'.repeat(1500) + '🍎 联调 2048 TestCase';
  const app = boot({ saved: library([entry('a', { title: '方案', content: body, tags: ['开发组'] })]) });
  app.run('switchTab(0); const lower = String.prototype.toLowerCase; let longFolds = 0; ' +
    'String.prototype.toLowerCase = function () { if (this.length > 1000) longFolds++; return lower.call(this) }');
  app.byId('searchInput').value = app.byId('refSearchInput').value = '方案 2048 联调 ＃开发';
  app.run('render(); renderReferenceWindow()');
  for (const id of ['entryList', 'refEntryList']) assert.match(app.byId(id).innerHTML, /<mark>2048<\/mark>/);
  assert.equal(app.run("matchesEntryQuery(store.entries[0], parseEntryQuery('缺少的字'))"), false);
  assert.equal(app.run('longFolds'), 0);
  assert.equal(app.run("matchesEntryQuery(store.entries[0], parseEntryQuery('Testcase 联调'))"), true);
  assert.equal(app.run("matchesEntryQuery(store.entries[0], parseEntryQuery('i\\u0307 联调'))"), true);
  assert.equal(app.run("matchesEntryQuery(store.entries[0], parseEntryQuery('Testcase 4096'))"), false);
  assert.equal(find(app, 'a').content, body);
});

test('simple English body searches avoid long copies and keep Unicode lowercase semantics', () => {
  const app = boot();
  app.run("const longBody = '多行资料 abcd '.repeat(400) + 'APIv2 Sample';" +
    'const originalLower = String.prototype.toLowerCase; let copies = 0; ' +
    'String.prototype.toLowerCase = function () { if (this.length > 1000) copies++; return originalLower.call(this) }');
  assert.equal(app.run("matchesEntryQuery({content: longBody}, parseEntryQuery('apiV2 SAMPLE 资料'))"), true);
  assert.equal(app.run("matchesEntryQuery({content: longBody}, parseEntryQuery('unknown'))"), false);
  assert.equal(app.run('copies'), 0);
  for (const text of ['Kernel', 'TİTLE', 'ſample', 'Île', 'e\u0301', 'A.b', 'ab', '🧪'+ 'x'.repeat(80)]) {
    for (const word of ['kernel', 'ti', 'title', 'sample', 'île', 'é', 'a.b', '[ab]', 'x'.repeat(70)]) {
      const actual = app.run('matchesEntryQuery({content:' + JSON.stringify(text) + '}, parseEntryQuery(' + JSON.stringify(word) + '))');
      assert.equal(actual, text.toLowerCase().includes(word), text + ' / ' + word);
    }
  }
});

test('excerpt bounds avoid splitting surrogate pairs and still show the matching text', () => {
  const app = boot();
  const summary = app.run("entrySnippet('条'.repeat(239) + '🎯后文', '标题', '')");
  assert.equal(summary, '条'.repeat(239));
  const result = app.run("entrySnippet('长'.repeat(440) + '🌱1234答复', '标题', '答复')");
  assert.equal(result, '…🌱1234答复');
  assert.equal(app.run("nearMatch('长'.repeat(600), '', 8).length"), 240);
  assert.equal(app.run("matchesEntryQuery({title: 'C# 示例'}, parseEntryQuery('c#'))"), true);
});

test('facet totals reflect the other choice and case variants count once per entry', () => {
  const app = boot({ saved: library([
    entry('a', {type: 'todo', tags: ['API', 'Api', '交付']}),
    entry('b', {type: 'todo', tags: ['交付']}),
    entry('c', {type: 'note', tags: ['api']}),
    entry('d', {type: 'code', tags: ['Web']})
  ]) });
  app.run("switchTab(0); openFilterSheet(); filterDraft = { kind:'todo',tag:'api' };renderFilterChoices()");
  const counts = JSON.parse(app.run("JSON.stringify(filterCounts(filterSource, filterDraft))"));
  assert.deepEqual(counts, {
    kinds: [['todo', 1], ['note', 1], ['code', 0]], tags: [['交付', 2], ['api', 1], ['Web', 0]],
    allKinds: 2, allTags: 2, count: 1
  });
  assert.equal(app.byId('applyFilters').textContent, '查看 1 条结果');
  app.run("filterDraft.kind = 'code'; renderFilterChoices(); applyFilters()");
  assert.equal(app.byId('entryCountLabel').textContent, '0 条');
  assert.match(app.byId('entryList').innerHTML, /清除筛选/);
  app.run("openFilterSheet(); filterDraft.tag = 'not in list'; renderFilterChoices()");
  assert.match(app.byId('tagChoices').innerHTML, /#not in list<\/span><small>0<\/small>/);
});

test('unknown imported types appear in the same fallback category counted by the filter', () => {
  const app = boot({ saved: library([entry('a', { type: 'future' }), entry('b', { type: 'constructor' })]) });
  app.run("switchTab(0); openFilterSheet(); filterDraft.kind = 'prompt'; renderFilterChoices()");
  assert.equal(app.byId('applyFilters').textContent, '查看 2 条结果');
  app.run('applyFilters()');
  assert.equal(app.byId('entryCountLabel').textContent, '2 条');
  assert.equal(find(app, 'a').type, 'future');
});

test('tag lookup only appears for larger sets, keeps reset reachable and escapes untrusted labels', () => {
  const tags = [...Array.from({ length: 12 }, (_, i) => '记录' + i), '"><b>'];
  const app = boot({ saved: library([entry('a', {type: 'note', tags})]) });
  app.run('openFilterSheet()');
  assert.equal(app.byId('tagLookup').hidden, false);
  assert.doesNotMatch(app.byId('tagChoices').innerHTML, /<b>/);
  assert.match(app.byId('tagChoices').innerHTML, /&lt;b&gt;/);
  const buttons = ['', 'API', 'UI', 'active'].map(value => {
    const button = new FakeElement();
    button.dataset.value = value;
    if (value === 'active') button.classList.add('active');
    return button;
  });
  app.byId('tagChoices').querySelectorAll = () => buttons;
  app.byId('tagQuery').value = '＃ap';
  app.run('filterTagChoices()');
  assert.deepEqual(buttons.map(b => b.hidden), [false, false, true, false]);
  app.byId('tagQuery').value = 'xyz';
  app.run('filterTagChoices()');
  assert.equal(app.byId('noMatchingTag').hidden, false);
  app.run('requestCloseTopModal();openFilterSheet()');
  assert.equal(app.byId('tagQuery').value, '');
});

test('a scoped empty search can expand to all entries without losing the query or the quick draft', () => {
  const app = boot({ saved: library([entry('a', {type:'code', title:'API 检查'})]) });
  app.byId('mobileQuickJotInput').value = '草稿';
  app.run("setJotKind('note'); openLibrarySearch()");
  app.byId('searchInput').value = 'API';
  app.run('render()');
  assert.match(app.byId('entryList').innerHTML, /在全部内容中搜索/);
  app.run('switchTab(0)');
  assert.equal(app.byId('searchInput').value, 'API');
  assert.equal(app.byId('searchResultCount').textContent, '1 条');
  app.run('closeLibrarySearch(); switchTab(1)');
  assert.equal(app.byId('mobileQuickJotInput').value, '草稿');
  assert.equal(app.run('jotKind'), 'note');
});

test('nested sheets restore the original trigger even if the parent is refreshed', () => {
  const app = boot();
  const focused = [];
  for (const id of ['row','editorModal','moreEditorBtn','entryActionsModal']) {
    const el = app.byId(id);
    el.isConnected = true;
    el.focus = () => {
      focused.push(id);
      app.run(`document.activeElement = byId('${id}')`);
    };
  }
  app.byId('editorModal').contains = node => node === app.byId('moreEditorBtn');
  app.byId('row').focus();
  app.run("openEditorSheet('seed-note-1');openEditorSheet('seed-note-1')");
  app.byId('moreEditorBtn').focus();
  app.run("openSheet('entryActionsModal')");
  assert.equal(app.byId('editorModal').inert, true);
  assert.equal(app.byId('appShell').inert, true);
  app.run('requestCloseTopModal()');
  assert.equal(app.byId('editorModal').inert, false);
  app.run('requestCloseTopModal()');
  assert.equal(app.byId('appShell').inert, false);
  assert.equal(app.run('requestCloseTopModal()'), false);
  assert.deepEqual(focused, ['row','editorModal','moreEditorBtn','entryActionsModal','moreEditorBtn','row']);
});

test('search avoids scheduling interim results during input method composition', () => {
  const app = boot();
  app.run("window.timers = 0; window.setTimeout = () => ++window.timers; openLibrarySearch()");
  app.byId('searchInput').value = 'shu';
  app.run('onSearchInput({isComposing:true}); onRefSearchInput({isComposing:true})');
  assert.equal(app.run('window.timers'), 0);
  app.byId('searchInput').value = '输入';
  app.run('onSearchInput(); onRefSearchInput()');
  assert.equal(app.run('window.timers'), 2);
});

test('reference rows defer full text until expanded and release it on collapse', () => {
  const body = '很长的一段文字'.repeat(4000) + '<script>末尾</script>';
  const app = boot({ saved: library([entry('a', { content: body })]) });
  app.run('renderReferenceWindow()');
  const html = app.byId('refEntryList').innerHTML;
  assert.doesNotMatch(html, /末尾/);
  assert.match(html, /ontoggle="toggleReferenceText\(this\)"/);
  assert.ok(html.length < 2200);
  const details = app.byId('testReference');
  details.querySelector = () => app.byId('testBody');
  details.dataset.entryId = 'a';
  details.open = true;
  app.run("toggleReferenceText(byId('testReference'))");
  assert.equal(app.byId('testBody').textContent, body);
  details.open = false;
  app.run("toggleReferenceText(byId('testReference'))");
  assert.equal(app.byId('testBody').textContent, '');
});

test('match offsets keep original spelling across case expansion and sentence breaks', () => {
  const app = boot();
  assert.equal(app.run("highlight('İ🌱API <b>', 'api')"), 'İ🌱<mark>API</mark> &lt;b&gt;');
  assert.equal(app.run("highlight('İ🌱', 'i')"), '<mark>İ</mark>🌱');
  assert.equal(app.run("nearMatch('这部分是之前的文字。优先检查', '检查', 8)"), '…优先检查');
});

test('an ordinary tag word does not mask a later body hit in compact mode', () => {
  const body = '前文'.repeat(300) + '收尾检查';
  const app = boot({ saved: library([entry('a', { title: '发布', content: body, tags: ['Review'] })]) });
  app.byId('searchInput').value = 'review 检查';
  app.run("switchTab(0); setListDensity('compact'); render()");
  const html = app.byId('entryList').innerHTML;
  assert.match(html, /#<mark>Review<\/mark>/);
  assert.match(html, /收尾<mark>检查<\/mark>/);
  assert.ok(html.length < 2400);
  assert.equal(find(app, 'a').content, body);
});

test('untitled imports keep their long original line out of button labels', () => {
  const content = 'a'.repeat(30000) + '末尾';
  const app = boot({ saved: library([entry('a', { title: '', type: 'todo', content })]) });
  app.byId('searchInput').value = '末尾';
  app.run('render()');
  assert.ok(app.byId('entryList').innerHTML.length < 2500);
  assert.match(app.byId('entryList').innerHTML, /<mark>末尾<\/mark>/);
  assert.equal(find(app, 'a').content, content);
});

test('new long tags keep distinct suffixes, emoji and complete search terms in both editors', () => {
  const app = boot({ saved: library([]) });
  const tags = ['PromptPanelAndroid', 'PromptPanelDesktop', '123456789🌱成长'];
  app.byId('mobileQuickJotInput').value = '跟进 #PromptPanelAndroid ＃PromptPanelDesktop #123456789🌱成长 #promptpanelandroid';
  app.run("submitMobileQuickJot('note')");
  const created = app.calls.saved.at(-1).entries[0];
  assert.deepEqual(created.tags, tags);
  assert.equal(created.content, '跟进');
  assert.equal(app.run("matchesEntryQuery(store.entries[0], parseEntryQuery('跟进 ＃PromptPanelAndroid'))"), true);
  edit(app, null, {fieldContent: '新内容', fieldProject: project.id, fieldTags: '＃PromptPanelAndroid，#PromptPanelDesktop 123456789🌱成长'});
  app.run('saveCurrentEntry()');
  assert.deepEqual(app.calls.saved.at(-1).entries[0].tags, tags);
  assert.equal(app.run("extractQuickTagsAndContent('## 标题 a#b').content"), '## 标题 a#b');
});

test('a title-only edit does not roll back the remote body and vice versa', () => {
  for (const titleOnly of [true, false]) {
    const app = boot({saved: library([entry('a')]), confirm: () => assert.fail('disjoint edits do not conflict')});
    edit(app, 'a', titleOnly ? {fieldTitle: '手机标题'} : {fieldContent: '手机正文'});
    const remote = entry('a', {updatedAt:T1, ...(titleOnly ? {content:'  电脑正文\r\n  '} : {title:'电脑标题'})});
    app.run(`mergeRemoteEnvelope(${JSON.stringify(library([remote]))}, {fromServer:true}); saveCurrentEntry()`);
    const saved = find(app, 'a');
    assert.equal(saved.title, titleOnly ? '手机标题' : '电脑标题');
    assert.equal(saved.content, titleOnly ? remote.content : '手机正文');
    assert.equal(app.run('versionsForEntry("a")[0].content'), saved.content);
    assert.equal(app.run('versionsForEntry("a")[0].title'), saved.title);
  }
});

test('same-field conflict can be cancelled without overwriting the remote or losing the local draft', () => {
  let prompt = '';
  const app = boot({saved: library([entry('a')]), confirm: message => { prompt = message; return false; }});
  edit(app, 'a', {fieldContent: '手机未提交'});
  app.run("store.entries[0].content='电脑已改'; saveCurrentEntry()");
  assert.match(prompt, /正文/);
  assert.equal(find(app, 'a').content, '电脑已改');
  assert.equal(app.byId('fieldContent').value, '手机未提交');
  assert.equal(app.run('isEditorDirty()'), true);
  assert.equal(app.run('store.versions.length'), 0);
  assert.equal(JSON.parse(app.local.get('promptpanel_editor_draft_v1')).fields.content, '手机未提交');
});

test('a remote edit identical to the local change needs no confirmation or duplicate version', () => {
  const app = boot({ saved: library([entry('a')]), confirm: () => assert.fail('same result') });
  edit(app, 'a', {fieldTitle: '一致'});
  app.run("store.entries[0].title='一致'; store.entries[0].content='别处更新'; saveCurrentEntry()");
  assert.equal(find(app, 'a').content, '别处更新');
  assert.equal(app.run('store.versions.length'), 0);
});

// A native write is queued on the WebView thread and acknowledged later by the SQLite writer.
// Completing the last request also covers any intermediate snapshots the writer coalesced.
function queuedApp(saved = library([]), options = {}) {
  const writes = [];
  const app = boot({ saved, ...options, bridge: {
    saveStoreWithAck: (raw, id) => { writes.push({ value: JSON.parse(raw), id }); return true; },
    saveStore: () => { throw new Error('must use receipts when available'); },
    ...options.bridge
  }});
  const finish = (ok = true, i = writes.length - 1) => {
    assert.ok(writes[i], 'a native write is expected');
    app.run(`window.__onStoreWrite(${JSON.stringify(writes[i].id)}, ${ok})`);
  };
  const restart = (disk = saved) => boot({ saved: disk, storage: Object.fromEntries(app.local) });
  return { ...app, writes, finish, restart };
}

const EDIT_KEY = 'promptpanel_editor_draft_v1';
const JOT_KEY = 'promptpanel_jot_draft_v1';

function protectedDraftBridge() {
  const records = new Map();
  return {
    loadDraft: key => records.get(key) || '',
    saveDraft(key, value, expected) {
      if ((records.get(key) || '') !== expected) return false;
      records.set(key, value);
      return true;
    }
  };
}

function largeQueuedApp(options = {}) {
  // Put a surrogate pair exactly across the first transfer boundary.
  const size = 128 * 1024;
  const marker = 'a'.repeat(size - '{"marker":"'.length - 1) + '🌱' + '汉'.repeat(size * 2);
  const bridge = protectedDraftBridge();
  const chunks = [];
  const app = queuedApp({marker, ...library([])}, {http:()=>[503,{}],bridge:{
    ...bridge,
    saveStorePart(text, id, offset, total) {
      chunks.push({text, id, offset, total});
      return !(offset && options.rejectPart);
    },
    ...options.bridge
  }});
  app.byId('mobileQuickJotInput').value = '分段保存';
  app.run("submitMobileQuickJot('note');flushPendingStoreSave()");
  return {app, marker, chunks, bridge};
}

test('a large transfer yields, keeps emoji intact and drains all remaining parts on background', () => {
  const {app, marker, chunks, bridge} = largeQueuedApp();
  assert.equal(chunks.length, 1);
  assert.equal(chunks[0].text.length, 128 * 1024 - 1);
  assert.equal(app.run('committedWrite'), 0);
  assert.match(bridge.loadDraft(JOT_KEY), /分段保存/);
  app.run('saveLocalWork()');
  assert.equal(app.run('storeTransfer'), null);
  let raw = '';
  for (const {text, offset, id} of chunks) {
    assert.equal(offset, raw.length);
    assert.equal(id, chunks[0].id);
    assert.equal(Buffer.from(text, 'utf8').toString('utf8'), text);
    raw += text;
  }
  assert.equal(raw.length, chunks[0].total);
  assert.equal(JSON.parse(raw).marker, marker);
  assert.match(bridge.loadDraft(JOT_KEY), /分段保存/);
  app.run('__onStoreWrite(writeSession+sentWrite,true)');
  assert.equal(bridge.loadDraft(JOT_KEY), '{}');
});

test('an interrupted large transfer stops sync and retries from offset zero with the same row ID', async () => {
  const options = {rejectPart:true};
  const {app,chunks,bridge} = largeQueuedApp(options);
  Object.assign(app.prefs,{endpoint:'https://mine.example',token:crypto.randomUUID()});
  const id = app.run('store.entries[0].id');
  const wait = app.run('triggerCloudSync()');
  app.run('continueStoreTransfer(storeTransfer)');
  await wait;
  assert.equal(app.calls.http.length,0);
  assert.equal(app.run('writeFailed && hasPendingStoreFlush && !storeTransfer'),true);
  assert.match(bridge.loadDraft(JOT_KEY), /分段保存/);
  options.rejectPart=false;
  app.run('retryStoreWrite();saveLocalWork()');
  const raw = chunks.filter(part=>part.id!==chunks[0].id).map(part=>part.text).join('');
  assert.deepEqual(JSON.parse(raw).entries.map(e=>e.id),[id]);
  app.run('__onStoreWrite(writeSession+sentWrite,true)');
  assert.equal(bridge.loadDraft(JOT_KEY),'{}');
});

test('a rejected replacement leaves the previous transfer live and accepted replacement cancels old timers', () => {
  let accept=false;
  const {app, chunks} = largeQueuedApp({bridge:{saveStoreWithAck:()=>accept}});
  app.run('window.oldTransfer=storeTransfer');
  assert.equal(app.run('persistStore(true,true,{reversible:true})'),false);
  assert.equal(app.run('storeTransfer===oldTransfer && sentWrite===1'),true);
  accept=true;
  app.run('persistStore(true,true,{reversible:true});continueStoreTransfer(oldTransfer)');
  assert.equal(app.run('!storeTransfer && sentWrite===2'),true);
  assert.equal(chunks.length,1);
  app.run('__onStoreWrite(writeSession+2,true)');
  assert.equal(app.run('pendingDraftCommits.size'),0);
});

test('a sync response arriving in the background never needs a transfer timer', () => {
  const app = queuedApp({...library([]),marker:'字'.repeat(300000)}, {bridge:{
    saveStorePart() { throw new Error('timers are suspended'); }
  }});
  assert.equal(app.run("document.visibilityState='hidden';persistStore(false,true)"),true);
  assert.equal(app.writes.length,1);
  app.finish();
  assert.equal(app.run('storeTransfer===null && committedWrite===sentWrite'),true);
});

test('restart reconciles a SQLite receipt with a stale WebView sync cursor', () => {
  const bridge = {
    ...protectedDraftBridge(), getEndpoint: () => 'https://mine.example',
    getApiKey: () => 'fixture-opaque-token', getSyncTargetId: () => 'fixture-identity'
  };
  const app = queuedApp(library([]), {bridge});
  app.run('lastSyncedRevision=11;lastSyncedMutationSeq=0;saveSyncRuntimeState()');
  const previous = Object.fromEntries(app.local);
  app.byId('mobileQuickJotInput').value = '落盘后被强停';
  app.run("submitMobileQuickJot('note');flushPendingStoreSave()");
  const saved = app.writes[0].value;
  assert.equal(saved._localCommit.ticket, app.writes[0].id);
  app.finish();
  app.run('lastSyncedRevision=12;lastSyncedMutationSeq=localMutationSeq;saveSyncRuntimeState()');
  const current = Object.fromEntries(app.local);
  for (const [libraryOnDisk, metadata, revision] of [
    [saved, previous, null], [library([]), current, null], [saved, current, 12]
  ]) {
    const next = queuedApp(libraryOnDisk, {storage:metadata, bridge});
    assert.equal(next.run('lastSyncedRevision'), revision);
    assert.equal(next.run('lastSyncedMutationSeq'), revision === null ? -1 : 1);
    assert.equal(next.run("'_localCommit' in store"), false);
    assert.equal(next.run('store.entries.length'), libraryOnDisk.entries.length);
  }
});

test('process loss before the batch timer recovers each submission behind the newest unsent note', () => {
  const bridge = protectedDraftBridge();
  const app = queuedApp(library([]), {bridge});
  for (const value of ['已按一次', '已按两次']) {
    app.byId('mobileQuickJotInput').value = value;
    app.run("submitMobileQuickJot('note')");
  }
  app.byId('mobileQuickJotInput').value = '还在写';
  app.run('saveJotDraft()');
  assert.equal(app.writes.length, 0);
  const reopened = queuedApp(library([]), {bridge});
  assert.equal(reopened.byId('mobileQuickJotInput').value, '还在写');
  assert.equal(reopened.run('jotDrafts.count()'), 2);
  for (const text of ['还在写', '已按一次', '已按两次']) {
    assert.equal(reopened.byId('mobileQuickJotInput').value, text);
    reopened.run("submitMobileQuickJot('note');restoreNextJot()");
  }
  reopened.run('saveLocalWork()');
  assert.equal(reopened.writes.length, 1);
  reopened.finish(false);
  assert.equal(reopened.run('writeFailed'), true);
  assert.equal(JSON.parse(bridge.loadDraft(JOT_KEY)).pending.length, 3);
  reopened.run('retryStoreWrite()');
  reopened.finish();
  assert.equal(bridge.loadDraft(JOT_KEY), '{}');
  const final = queuedApp(reopened.writes[1].value, {bridge});
  assert.deepEqual([...final.run('store.entries.map(e=>e.content)')], ['已按两次', '已按一次', '还在写']);
  assert.equal(final.run('jotDrafts.count()'), 0);
});

test('manual sync immediately after capture waits for the deferred local write before GET', async () => {
  const bridge = protectedDraftBridge();
  const app = queuedApp(library([]), {bridge,http:()=>[503,{}]});
  Object.assign(app.prefs, {endpoint:'https://mine.example',token:crypto.randomUUID()});
  app.byId('mobileQuickJotInput').value = '待写入';
  app.run("submitMobileQuickJot('note')");
  assert.equal(app.writes.length, 0);
  const sync = app.run('triggerCloudSync()');
  assert.equal(app.writes.length, 1);
  assert.equal(app.calls.http.length, 0);
  app.finish();
  await sync;
  assert.deepEqual(app.calls.http.map(request => request.method), ['GET']);
  assert.equal(bridge.loadDraft(JOT_KEY), '{}');
});

test('a missing receipt shows retry, and late confirmation clears just the timed-out write', () => {
  const bridge = protectedDraftBridge();
  const app = queuedApp(library([]), {bridge});
  app.run('setTimeout=(fn,ms)=>{if(ms===30000)window.timeoutReceipt=fn;return 1}');
  app.byId('mobileQuickJotInput').value = '等待回执';
  app.run("submitMobileQuickJot('note');flushPendingStoreSave();timeoutReceipt()");
  assert.equal(app.byId('bannerAction').textContent, '重试');
  assert.equal(app.run('writeFailed && hasPendingStoreFlush'), true);
  assert.match(bridge.loadDraft(JOT_KEY), /等待回执/);
  app.finish();
  assert.equal(app.run('writeFailed || hasPendingStoreFlush'), false);
  assert.equal(app.byId('bannerStrip').classList.contains('visible'), false);
  assert.equal(bridge.loadDraft(JOT_KEY), '{}');
  app.run('saveLocalWork()');
  assert.equal(app.writes.length, 1);
});

test('a late receipt cannot consume the next batch or extend its 200 ms deadline', () => {
  const bridge = protectedDraftBridge();
  const app = queuedApp(library([]), {bridge});
  app.run('window.timers=[];setTimeout=(fn,ms)=>{if(ms===200 || ms===30000)timers.push({fn,ms});return timers.length}');
  app.byId('mobileQuickJotInput').value = '超时的第一条';
  app.run("submitMobileQuickJot('note');timers[0].fn();timers.find(t=>t.ms===30000).fn()");
  for (const text of ['后来的第二条', '后来的第三条']) {
    app.byId('mobileQuickJotInput').value = text;
    app.run("submitMobileQuickJot('note')");
  }
  app.finish();
  assert.equal(app.run('hasPendingStoreFlush'), true);
  assert.equal(JSON.parse(bridge.loadDraft(JOT_KEY)).pending.length, 2);
  assert.equal(app.run('timers.filter(t=>t.ms===200).length'), 2);
  app.run('timers.filter(t=>t.ms===200)[1].fn()');
  assert.equal(app.writes[1].value.entries.length, 3);
  app.finish(true, 1);
  assert.equal(bridge.loadDraft(JOT_KEY), '{}');
  assert.equal(app.run('writeFailed || hasPendingStoreFlush'), false);
});

test('editor backup survives two SQLite failures, background flush and process loss', () => {
  const app = queuedApp(library([entry('a')]));
  edit(app, 'a', { fieldContent: '离线修改' });
  app.run('saveCurrentEntry()');
  assert.equal(app.writes.length, 1);
  assert.ok(app.local.has(EDIT_KEY));
  assert.doesNotMatch(app.byId('toastEl').textContent, /已保存/);
  app.finish(false);
  assert.match(app.byId('bannerText').textContent, /写入失败/);
  app.run('saveLocalWork();saveLocalWork()');
  assert.equal(app.writes.length, 2);
  app.finish(false);
  const restored = app.restart();
  assert.equal(restored.byId('fieldContent').value, '离线修改');
  assert.equal(restored.run('isEditorDirty()'), true);
  assert.equal(find(restored, 'a').content, 'body a');
  restored.run('saveCurrentEntry()');
  assert.equal(find(restored, 'a').content, '离线修改');
});

test('queued saves protect a subsequent draft, ignore stale errors and survive missing callbacks after a commit', () => {
  const app = queuedApp(library([entry('a')]));
  edit(app, 'a', { fieldContent: '第一稿' });
  app.run('saveCurrentEntry()');
  assert.equal(app.writes.length, 1);
  assert.equal(app.restart(app.writes[0].value).byId('editorModal').classList.contains('open'), false);
  app.byId('fieldContent').value = '第二稿';
  app.run('saveEditorDraftNow()');
  app.finish();
  assert.equal(app.byId('fieldContent').value, '第二稿');
  assert.equal(app.restart(app.writes[0].value).byId('fieldContent').value, '第二稿');
  app.run('saveCurrentEntry()');
  app.finish();
  app.finish(false, 0);
  assert.equal(app.local.has(EDIT_KEY), false);
  assert.equal(app.run('hasPendingStoreFlush'), false);
});

test('a merged snapshot with a later completion flag does not reopen an already committed edit', () => {
  const app = queuedApp(library([entry('a', {type:'todo'})]));
  edit(app, 'a', {fieldContent:'改完正文立即勾选'});
  app.run("saveCurrentEntry();closeModals();toggleTodoDone('a');flushPendingStoreSave()");
  assert.equal(app.writes.length,2);
  const onDisk = app.writes[1].value;
  assert.equal(onDisk.entries[0].isCompleted,true);
  const restored = app.restart(onDisk);
  assert.equal(restored.byId('editorModal').classList.contains('open'),false);
  assert.equal(find(restored,'a').content,'改完正文立即勾选');
  assert.equal(restored.run("'_localCommit' in store"),false);
  assert.equal(app.restart().byId('fieldContent').value,'改完正文立即勾选');
});

test('coalesced quick notes acknowledge through the last commit, not through the latest typing', () => {
  const app = queuedApp();
  for (const text of ['一 #日程', '二 #日程']) {
    app.byId('mobileQuickJotInput').value = text;
    app.run("submitMobileQuickJot('todo')");
  }
  assert.equal(app.writes.length, 2);
  assert.ok(app.local.has(JOT_KEY));
  app.byId('mobileQuickJotInput').value = '三';
  app.run("setJotKind('note');saveLocalWork()");
  app.finish(true);
  app.finish(false, 0);
  const reopened = app.restart(app.writes[1].value);
  assert.equal(reopened.byId('mobileQuickJotInput').value, '三');
  assert.equal(reopened.run('jotKind'), 'note');
  assert.equal(reopened.run('store.entries.length'), 2);
  assert.equal(app.run('hasPendingStoreFlush'), false);
});

test('a quick capture and new editor content recover independently or retire if the write actually landed', () => {
  const app = queuedApp();
  app.byId('mobileQuickJotInput').value = '先记录 #日程';
  app.run("setJotKind('note');submitMobileQuickJot('note')");
  edit(app, null, {fieldContent:'完整编辑器内容',fieldProject:project.id});
  app.run('saveCurrentEntry();saveLocalWork()');
  assert.equal(app.writes.length, 2);
  const disk = app.writes[1].value;
  const landed = app.restart(disk);
  assert.equal(landed.byId('mobileQuickJotInput').value, '');
  assert.equal(landed.byId('editorModal').classList.contains('open'), false);
  assert.equal(landed.run('store.entries.length'), 2);
  app.finish(false);
  const missing = app.restart();
  assert.equal(missing.byId('mobileQuickJotInput').value, '先记录 #日程');
  assert.equal(missing.run('jotKind'), 'note');
  assert.equal(missing.byId('fieldContent').value, '完整编辑器内容');
  app.run('retryStoreWrite()');
  app.finish(true);
  assert.equal(app.writes.at(-1).value.entries.length, 2);
  assert.equal(app.local.has(JOT_KEY), false);
  assert.equal(app.local.has(EDIT_KEY), false);
});

test('rejected bulk cleanup restores rows and deletion authorization, with no false success', () => {
  const app = boot({saved:library([entry('a',{isCompleted:true,type:'todo'})]),bridge:{saveStore:()=>false}});
  app.run('clearCompletedTodos()');
  assert.match(app.byId('bannerText').textContent, /保存失败/);
  assert.equal(app.run('pendingAllowMassDelete'), false);
  assert.equal(find(app,'a').deletedAt, null);
  assert.equal(find(app,'a').updatedAt, T0);
  assert.equal(JSON.parse(app.local.get('promptpanel_sync_runtime_v1')).pendingAllowMassDelete, false);
});

test('cleanup reports success only once its snapshot has committed', () => {
  const app = queuedApp(library([entry('a',{isCompleted:true,type:'todo'})]));
  app.run('clearCompletedTodos()');
  assert.doesNotMatch(app.byId('bannerText').textContent, /已清理/);
  app.finish(false);
  assert.match(app.byId('bannerText').textContent, /写入失败/);
  app.run('retryStoreWrite()');
  app.finish();
  assert.match(app.byId('bannerText').textContent, /已清理 1 条/);
  assert.ok(app.writes.at(-1).value.entries[0].deletedAt);
});

test('sync never posts an uncommitted merge or advances the saved revision before confirmation', async () => {
  const app = queuedApp(library([entry('a')]), {http: () => [200, { ...library([entry('b')]), revision: 8 }]});
  Object.assign(app.prefs, { endpoint:'https://one.example', token:crypto.randomUUID() });
  const syncing = app.run('triggerCloudSync()');
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(app.writes.length, 1);
  assert.equal(app.run('lastSyncedRevision'), null);
  assert.equal(app.calls.http.length, 1);
  app.finish(false);
  await syncing;
  assert.equal(app.calls.http.length, 1);
  assert.equal(app.run('lastSyncedRevision'), null);
  assert.match(app.byId('syncStatusText').textContent, /无法安全保存/);
});

test('creation outside a search exposes a view action without resetting the query, filters or scroll', () => {
  const app = boot({saved:library([entry('a', {tags:['工作']})])});
  app.run("switchTab(0);entryTagFilter='工作';openLibrarySearch();byId('searchInput').value='body';render()");
  app.byId('entryList').scrollTop = 220;
  edit(app, null, {fieldContent:'买苹果',fieldProject:project.id});
  app.run("saveCurrentEntry()");
  assert.equal(app.byId('bannerAction').hidden, false);
  assert.equal(app.byId('bannerAction').textContent, '查看');
  app.run("performBannerAction()");
  assert.equal(app.byId('fieldContent').value,'买苹果');
  app.run("window.__handleBackPress()");
  assert.equal(app.byId('searchInput').value,'body');
  assert.equal(app.run('entryTagFilter'),'工作');
  assert.equal(app.byId('entryList').scrollTop,220);
});

test('long lists mount only nearby rows and reveal a new item at the very end without rendering all earlier records', () => {
  const data = Array.from({length:3000},(_,i)=>entry('p'+i,{type:'todo',useCount:10}));
  const app = boot({saved:library(data)});
  const list = app.byId('entryList');
  assert.equal(app.byId('entryCountLabel').textContent,'3000 条');
  assert.ok((list.innerHTML.match(/class="entry-swipe-wrap"/g)||[]).length<=48);
  assert.ok(!list.innerHTML.includes('body p999'));
  app.byId('mobileQuickJotInput').value = '排在末端';
  app.run("submitMobileQuickJot('note')");
  assert.match(list.innerHTML,/排在末端/);
  assert.ok((list.innerHTML.match(/class="entry-swipe-wrap"/g)||[]).length<=48);
});

test('order keys refresh on a use timestamp change without mutating exported entries', () => {
  const app = boot({saved:library([entry('a'),entry('b',{updatedAt:T1})])});
  app.run("switchTab(0);onChangeSortMode('recent')");
  const rows = () => app.byId('entryList').innerHTML;
  assert.ok(rows().indexOf('body b') < rows().indexOf('body a'));
  app.run("store.entries[0].lastUsedAt='2027-01-01T00:00:00.000Z';render()");
  assert.ok(rows().indexOf('body b') > rows().indexOf('body a'));
  assert.equal(Object.keys(find(app,'a')).some(k=>k.startsWith('_')),false);
});

test('a rejected handoff can only be retried by resubmitting the unchanged form', () => {
  const app = queuedApp(library([entry('a')]), {bridge:{saveStoreWithAck:()=>false}});
  edit(app,'a',{fieldContent:'提交未被接收'});
  app.run('saveCurrentEntry()');
  assert.equal(app.run('hasPendingStoreFlush'),false);
  assert.equal(app.run('localMutationSeq'),0);
  assert.equal(app.byId('bannerAction').hidden,true);
  assert.match(app.byId('bannerText').textContent,/重新提交/);
  assert.equal(app.run('isEditorDirty()'),true);
  assert.equal(app.run('committedWrite===sentWrite'),true);
});

test('after restart every quick draft is reachable, without replacing new typing', () => {
  const app = queuedApp();
  for (const text of ['甲','乙','丙']) {
    app.byId('mobileQuickJotInput').value = text;
    app.run("submitMobileQuickJot('note')");
  }
  app.finish(false);
  const restored = app.restart();
  assert.equal(restored.byId('mobileQuickJotInput').value,'甲');
  restored.run('restoreNextJot()');
  assert.equal(restored.byId('mobileQuickJotInput').value,'甲');
  for (const text of ['乙','丙']) {
    restored.run("submitMobileQuickJot('note')");
    assert.equal(restored.byId('restoreJotBtn').hidden,false);
    restored.run('restoreNextJot()');
    assert.equal(restored.byId('mobileQuickJotInput').value,text);
  }
  restored.run("submitMobileQuickJot('note')");
  assert.equal(restored.byId('restoreJotBtn').hidden,true);
  assert.equal(restored.local.has(JOT_KEY),false);
  assert.deepEqual(restored.calls.saved.at(-1).entries.map(e=>e.content),['丙','乙','甲']);
});

test('failed consecutive editor writes recover the latest fields against the original disk revision', () => {
  const app=queuedApp(library([entry('a'),entry('b')]));
  edit(app,'a',{fieldTitle:'新标题'});
  app.run("saveCurrentEntry();byId('fieldContent').value='新正文';saveCurrentEntry();requestCloseTopModal()");
  edit(app,'b',{fieldContent:'另一条'});
  app.run("saveCurrentEntry()");
  app.finish(false);
  const restored=app.restart();
  assert.equal(restored.byId('fieldContent').value,'新正文');
  restored.run('saveCurrentEntry();requestCloseTopModal()');
  assert.equal(find(restored,'a').title,'新标题');
  assert.equal(find(restored,'a').content,'新正文');
  assert.equal(restored.byId('restoreEditorBtn').hidden,false);
  restored.run('restoreNextEditor()');
  assert.equal(restored.byId('fieldContent').value,'另一条');
  restored.run('saveCurrentEntry()');
  assert.equal(restored.local.has(EDIT_KEY),false);
});

test('unfinished changes from the prior save survive ongoing editing and a partial commit', () => {
  const app = queuedApp(library([entry('a')]));
  edit(app,'a',{fieldTitle:'标题一'});
  app.run("saveCurrentEntry();byId('fieldContent').value='正文二';saveCurrentEntry();byId('fieldTags').value='标签三';saveLocalWork()");
  for (const disk of [undefined,app.writes[0].value,app.writes[1].value]) {
    const restored=app.restart(disk);
    restored.run('saveCurrentEntry()');
    assert.equal(find(restored,'a').title,'标题一');
    assert.equal(find(restored,'a').content,'正文二');
    assert.equal(find(restored,'a').tags[0],'标签三');
  }
});

test('an earlier receipt never reports a later delayed toggle as saved', () => {
  const app=queuedApp(library([entry('a',{type:'todo'})]));
  app.run("persistStore(true,true);toggleTodoDone('a')");
  app.finish(true,0);
  assert.doesNotMatch(app.byId('toastEl').textContent,/已标记/);
  app.run('flushPendingStoreSave()');
  app.finish(false);
  assert.doesNotMatch(app.byId('toastEl').textContent,/已标记/);
  app.run('retryStoreWrite()');
  app.finish();
  assert.match(app.byId('toastEl').textContent,/已标记/);
});

test('landscape search keeps its layout throughout blur, including resized keyboards', () => {
  const app = boot();
  app.run("openLibrarySearch(); byId('searchInput').tagName='INPUT'");
  for (const height of [360,210]) {
    app.run(`innerHeight=${height};document.activeElement=byId('searchInput');updateInputLayout()`);
    const focused = app.run("document.documentElement.classList.contains('short-input')");
    app.run("document.activeElement=null;updateInputLayout()");
    assert.equal(app.run("document.documentElement.classList.contains('short-input')"), focused);
    assert.equal(focused, height<270);
  }
  app.run("closeLibrarySearch()");
  assert.equal(app.run("document.documentElement.classList.contains('short-input')"),false);
});

test('landscape save stays in the same place when the editor loses focus', () => {
  const app=boot();
  app.run("openEditorSheet('seed-note-1');byId('fieldContent').tagName='TEXTAREA'");
  for (const height of [360,150]) {
    app.run(`innerHeight=${height};document.activeElement=byId('fieldContent');updateInputLayout()`);
    const focused = app.run("document.documentElement.classList.contains('short-input')");
    app.run("document.activeElement=byId('dirtySaveBar');updateInputLayout()");
    assert.equal(app.run("document.documentElement.classList.contains('short-input')"), focused);
    assert.equal(focused, height<270);
  }
});

test('old portrait WebViews use the available editor height even when focus moves to Save', () => {
  const app=boot();
  app.run("innerWidth=320;innerHeight=298;openEditorSheet('seed-note-1');updateInputLayout()");
  assert.equal(app.run("document.documentElement.classList.contains('short-input')"),true);
  app.run("document.activeElement=byId('dirtySaveBar');updateInputLayout()");
  assert.equal(app.run("document.documentElement.classList.contains('short-input')"),true);
  app.run("innerHeight=544;updateInputLayout()");
  assert.equal(app.run("document.documentElement.classList.contains('short-input')"),false);
});

test('leaving an empty composer keeps rows stationary until pointer release or cancellation', () => {
  for (const height of [360,720]) {
    const app=boot();
    app.run(`switchTab(1);innerHeight=${height};document.activeElement=byId('mobileQuickJotInput');
      document.activeElement.tagName='TEXTAREA';updateInputLayout();
      requestAnimationFrame=fn=>{window.onFrame=fn};
      startJotPress({pointerId:5});document.activeElement=byId('entryList');updateInputLayout()`);
    assert.equal(app.run("document.documentElement.classList.contains('writing-jot')"),true);
    assert.equal(app.run("document.documentElement.classList.contains('short-input')"),height<400);
    app.run("endJotPress({pointerId:5});startJotPress({pointerId:6});onFrame()");
    assert.equal(app.run("document.documentElement.classList.contains('writing-jot')"),true);
    app.run("endJotPress({pointerId:6});onFrame()");
    assert.equal(app.run("document.documentElement.classList.contains('writing-jot')"),false);
    assert.equal(app.run("document.documentElement.classList.contains('short-input')"),false);
  }
});

test('the visible send label follows the draft type even under a different filter', () => {
  const app=boot();
  app.byId('mobileQuickJotInput').value='给明天的自己';
  app.run("setJotKind('note',false);selectQuickKind('todo')");
  assert.equal(app.byId('submitJot').textContent,'存为便签');
  app.run("setJotKind('todo', false)");
  assert.equal(app.byId('submitJot').textContent,'存为待办');
});

test('a transfer cannot acknowledge uncommitted POST results or carry its cursor to a new pairing', async () => {
  for (const replace of [true, false]) {
    const app = queuedApp(library([entry('a')]), {http: method => [200, {
      ...library([entry('b')]), revision:method === 'GET' ? 7 : 8
    }]});
    Object.assign(app.prefs,{endpoint:'https://one.example',token:crypto.randomUUID()});
    const sync = app.run('triggerCloudSync()');
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(app.calls.http.length,1);
    app.finish();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(app.calls.http.length,2);
    assert.equal(app.calls.http[1].body.expectedRevision,7);
    assert.equal(app.run('lastSyncedRevision'),7);
    if (replace) {
      app.prefs.endpoint='https://two.example';
      app.prefs.token=crypto.randomUUID();
      app.run('resetSyncedCursorForCreds(getSyncCredentials())');
    }
    app.finish();
    await sync;
    assert.equal(app.run('lastSyncedRevision'), replace ? null : 8);
    assert.equal(app.run('lastSyncedMutationSeq'), replace ? -1 : 0);
  }
});

test('a rejected batch cannot authorize deletions on the next launch', () => {
  const app=queuedApp(library([entry('a',{type:'todo',isCompleted:true}),entry('x',{deletedAt:T1,updatedAt:T1})]));
  app.run('clearCompletedTodos()');
  app.finish(false);
  assert.equal(app.restart().run('pendingAllowMassDelete'),false);
  assert.equal(app.restart(app.writes[0].value).run('pendingAllowMassDelete'),true);
});

test('a draft quota failure leaves the visible input intact and no duplicate pending receipt', () => {
  const app=queuedApp(library([]));
  app.run("localStorage.setItem=()=>{throw new Error('full')};byId('mobileQuickJotInput').value='未写入';submitMobileQuickJot('note')");
  assert.equal(app.writes.length,0);
  assert.equal(app.run('store.entries.length'),0);
  assert.equal(app.byId('mobileQuickJotInput').value,'未写入');
  assert.match(app.byId('toastEl').textContent, /存储空间/);
});

test('version history stays bounded and does not rescan the library on each keystroke', () => {
  const data=library([entry('a')]);
  data.versions=Array.from({length:42},(_,i)=>({entryId:'a',id:'v'+i,title:'稿件 '+i,content:'多行'.repeat(8000)+'秘密尾部',versionNumber:i+1,createdAt:T0}));
  const app=boot({ saved:data });
  app.run("openEditorSheet('a')");
  const list=app.byId('versionList');
  assert.ok(list.innerHTML.length<26000);
  assert.equal(list.innerHTML.includes('秘密尾部'),false);
  assert.ok(list.innerHTML.includes('稿件 41'));
  assert.ok(!list.innerHTML.includes('稿件 0<'));
  app.run("versionsForEntry=()=>{throw new Error('重扫历史')};byId('fieldContent').value='写';onInlineDraftMutated()");
  assert.match(app.byId('dirtySaveText').textContent,/v43/);
  app.run("showMoreVersions()");
  assert.ok(list.innerHTML.includes('稿件 30'));
});

test('compact mode omits long hidden bodies while detailed mode still renders complete context', () => {
  const app=boot({saved:library([entry('a',{title:'简短标题',content:'很多正文'.repeat(1000),type:'note',tags:['标记']})])});
  app.run("setListDensity('compact');render()");
  const list=app.byId('entryList');
  assert.equal(list.innerHTML.includes('很多正文'),false);
  assert.equal(list.innerHTML.includes('entry-meta'),false);
  app.run("setListDensity('detailed');render()");
  assert.ok(list.innerHTML.includes('很多正文'));
  assert.ok(list.innerHTML.includes('#标记'));
});

test('Android verifies migration before releasing old drafts and never resurrects stale WebView data', () => {
  const values = new Map();
  const bridge = {
    loadDraft: key => values.get(key) || '',
    saveDraft(key,value,expected) {
      assert.equal(expected,values.get(key)||'');
      values.set(key,value);
      return true;
    }
  };
  const legacy={ [JOT_KEY]:JSON.stringify({text:'从旧版找回',kind:'note'}) };
  const app=queuedApp(library([]),{storage:legacy,bridge});
  assert.equal(app.byId('mobileQuickJotInput').value,'从旧版找回');
  assert.equal(app.local.has(JOT_KEY),false);
  assert.equal(JSON.parse(values.get(JOT_KEY)).text,'从旧版找回');
  app.run("submitMobileQuickJot('note')");
  const pending=values.get(JOT_KEY);
  assert.equal(JSON.parse(pending).pending.length,1);
  assert.equal(app.writes.length,0);
  app.run('flushPendingStoreSave()');
  const fresh=queuedApp(app.writes[0].value,{storage:legacy,bridge});
  assert.equal(fresh.byId('mobileQuickJotInput').value,'');
  assert.equal(values.get(JOT_KEY),'{}');
  const next=queuedApp(app.writes[0].value,{storage:legacy,bridge});
  assert.equal(next.byId('mobileQuickJotInput').value,'');
});

test('a failed protected draft write never falls back to cleartext or hides the only copy', () => {
  const bridge = {loadDraft:()=>'', saveDraft:()=>false};
  const app = queuedApp(library([entry('a')]), {bridge});
  edit(app,'a',{fieldContent:'留在编辑器里'});
  app.run('saveEditorDraftNow();saveCurrentEntry()');
  assert.equal(app.writes.length,0);
  assert.equal(app.local.has(EDIT_KEY),false);
  assert.equal(app.byId('fieldContent').value,'留在编辑器里');
  assert.equal(app.run('isEditorDirty()'),true);
  const legacy={ [JOT_KEY]:JSON.stringify({text:'迁移尚未完成',kind:'note'}) };
  const other=queuedApp(library([]),{bridge,storage:legacy});
  assert.equal(other.local.get(JOT_KEY),legacy[JOT_KEY]);
});

test('unreadable native drafts cannot be overwritten by pagehide, old WebView data or a new submission', () => {
  let writes=0;
  const app=queuedApp(library([]),{bridge:{loadDraft:()=>null, saveDraft:()=>{writes++;return true;}}});
  app.run("byId('mobileQuickJotInput').value='暂时留在输入框';saveLocalWork();submitMobileQuickJot('note')");
  assert.equal(writes,0);
  assert.equal(app.writes.length,0);
  assert.equal(app.byId('mobileQuickJotInput').value,'暂时留在输入框');
});

test('unrecognized draft formats stay intact through migration and backgrounding', () => {
  const storage = {
    [JOT_KEY]: JSON.stringify({pending:[{id:'a',draft:{message:'原本的速记'}}]}),
    [EDIT_KEY]: JSON.stringify({base:{title:'原题'},fields:{content:'原本的修改'}})
  };
  const writes = [];
  const app = queuedApp(library([]), {storage, bridge:{
    loadDraft: () => '', saveDraft(k,v){writes.push([k,v]);return true;}
  }});
  app.run('saveLocalWork()');
  assert.equal(writes.length,0);
  for (const key of [JOT_KEY,EDIT_KEY]) assert.equal(app.local.get(key),storage[key]);
});

test('one coalesced commit cleans up multiple protected drafts in a single write', () => {
  let onDisk = '';
  let writes = 0;
  const app = queuedApp(library([]), {bridge:{
    loadDraft: () => '',
    saveDraft(key,value,expected) {
      assert.equal(key,JOT_KEY);
      assert.equal(onDisk,expected);
      onDisk=value;
      writes++;
      return true;
    }
  }});
  app.run("for(let i=0;i<6;i++){byId('mobileQuickJotInput').value='便签 '+i;submitMobileQuickJot('note')}");
  assert.equal(JSON.parse(onDisk).pending.length,6);
  assert.equal(writes,6);
  assert.equal(app.writes.length,0);
  app.run('flushPendingStoreSave()');
  assert.equal(app.writes.length,1);
  assert.equal(app.writes[0].value.entries.length,6);
  app.finish();
  assert.equal(writes,7);
  assert.equal(onDisk,'{}');
  assert.equal(app.run("pendingDraftCommits.size"),0);
});

test('a successful resubmission removes the prior failure banner', () => {
  let accept=false;
  const app=boot({saved:library([entry('a')]),bridge:{saveStore:()=>accept}});
  edit(app,'a',{fieldContent:'再试'});
  app.run('saveCurrentEntry()');
  assert.ok(app.byId('bannerStrip').classList.contains('visible'));
  accept=true;
  app.run('saveCurrentEntry()');
  assert.equal(app.byId('bannerStrip').classList.contains('visible'),false);
  assert.match(app.byId('toastEl').textContent,/已保存/);
});

test('disjoint tag edits merge additions and removals while preserving tags with spaces', () => {
  const app=boot({saved:library([entry('a',{tags:['旧的','待删','code review']})])});
  edit(app,'a',{fieldTags:'旧的，code review，来自手机'});
  app.run("store.entries[0].tags=['待删','code review','来自电脑'];saveCurrentEntry()");
  assert.deepEqual([...find(app,'a').tags],['code review','来自手机','来自电脑']);
});

test('same-field changes to grouping or type require confirmation before replacing the newer value', () => {
  const app=boot({saved:library([entry('a')]),confirm:()=>false});
  edit(app,'a',{fieldType:'todo'});
  app.run("store.entries[0].type='code';saveCurrentEntry()");
  assert.equal(find(app,'a').type,'code');
  assert.equal(app.run('isEditorDirty()'),true);
});

test('clipboard creation outside the query also has a direct way back to the saved entry', () => {
  const app=boot({saved:library([entry('a')]),bridge:{readClipboardText:()=> '  剪贴板独立样例  '}});
  app.run("switchTab(0);openLibrarySearch();byId('searchInput').value='body';render();openClipboardMenuSheet();quickCreateFromClipboard('inbox','note')");
  assert.equal(app.byId('bannerAction').textContent,'查看');
  app.run("performBannerAction()");
  assert.equal(app.byId('fieldContent').value,'  剪贴板独立样例  ');
  assert.equal(app.byId('searchInput').value,'body');
});

test('undoing one swipe preserves the authorization for other outstanding deletions', () => {
  const app=boot({saved:library([entry('a'),entry('b')])});
  app.run("softDeleteEntryWithUndo('a');softDeleteEntryWithUndo('b');undoLastDeletedEntry()");
  assert.equal(app.run('pendingAllowMassDelete'),true);
  assert.equal(app.run("pendingDeleteAt"),find(app,'a').deletedAt);
});

test('keyboard resize reveals the focused body inside the editor without scrolling the library', () => {
  const app=boot();
  app.run(`const scrollingBody=byId('editorBody');
    scrollingBody.getBoundingClientRect=()=>({top:72,bottom:272,height:200});
    scrollingBody.clientHeight=200;
    const focusedBody=byId('fieldContent');
    focusedBody.closest=()=>scrollingBody;
    focusedBody.tagName='TEXTAREA';
    focusedBody.getBoundingClientRect=()=>({top:276-scrollingBody.scrollTop,bottom:444-scrollingBody.scrollTop,height:168});
    document.activeElement=focusedBody;
    byId('entryList').scrollTop=312;
    revealFocusedField()`);
  assert.ok(app.byId('editorBody').scrollTop>=172);
  assert.equal(app.byId('entryList').scrollTop,312);
  const first=app.byId('editorBody').scrollTop;
  app.run('revealFocusedField()');
  assert.equal(app.byId('editorBody').scrollTop,first);
});
