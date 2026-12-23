// Regression tests for the mobile page logic. No dependencies: node --test mobile/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const html = readFileSync(new URL('../android/assets/index.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*)<\/script>/)[1];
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
  querySelector() { return null; } querySelectorAll() { return []; } insertAdjacentHTML() {}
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
  vm.runInContext(script, context);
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
  assert.ok(boot().run('store.entries.length') > 0, 'a real first launch still shows samples');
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
