import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

// Use the preview's script order and sample data.
const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const scripts = [...html.matchAll(/<script src="([^"]+)"><\/script>/g)].map(([, filename]) => ({
  filename, script: new vm.Script(readFileSync(new URL('../' + filename, import.meta.url), 'utf8'), { filename })
}));

function preview(params) {
  const state = { screen: 'library', group: 'all', query: '', kind: '', tag: '', ...params };
  const prefs = { sort: 'uses', libraryDensity: 'compact', panelDensity: 'compact', showFooter: true };
  const context = vm.createContext({ state, prefs });
  for (const { filename, script } of scripts) {
    if (filename !== 'components/app.js') script.runInContext(context);
  }
  const run = code => vm.runInContext(code, context);
  return { state, run, rows: () => run('resultList(results(), state.screen === "panel")') };
}

test('searching after opening a row returns to the list even when the window narrows', () => {
  const classes = new Set(['reading']);
  const library = { classList: { remove: name => classes.delete(name) } };
  const stage = {
    querySelector: selector => selector === '.library' ? library : {},
    querySelectorAll: () => [], addEventListener() {}
  };
  const context = vm.createContext({
    document: {
      documentElement: { dataset: {} }, addEventListener() {}, querySelectorAll: () => [],
      getElementById: id => id === 'stage' ? stage : {}
    },
    matchMedia: () => ({ matches: false, addEventListener() {} })
  });
  for (const { script } of scripts) script.runInContext(context);
  vm.runInContext("state.reading = true; refreshSearch({ value: '代码' })", context);
  assert.equal(vm.runInContext('state.reading', context), false);
  assert.equal(classes.has('reading'), false);
});

test('compact rows explain a body match even if a tag word came first', () => {
  for (const screen of ['library', 'panel']) {
    const { rows, run, state } = preview({ screen, query: '工程 代码 修复' });
    assert.equal(run('results().length'), 1);
    assert.match(rows(), /<mark>代码<\/mark>/);
    assert.match(rows(), /<mark>修复<\/mark>/);
    state.query = '修复 ＃工程';
    assert.match(rows(), /<mark>修复<\/mark>/);
    state.query = '修复 #工';
    assert.equal(run('results().length'), 0);
    state.query = '';
    assert.doesNotMatch(rows(), /修复方案/);
  }
});

test('a zero-result search keeps the active filters and offers a narrower reset', () => {
  const { state, run, rows } = preview({ kind: 'prompt', tag: '工程', query: '移动端' });
  assert.match(run('libraryFilters()'), /value="工程" selected/);
  assert.match(rows(), /仅清除筛选/);
  state.tag = state.kind = '';
  assert.match(rows(), /<mark>移动端<\/mark>/);
  assert.equal(state.query, '移动端');
});

test('only the quick panel falls back to other groups', () => {
  const { state, run, rows } = preview({ group: 'studio', query: '每个问题' });
  assert.equal(run('results().length'), 0);
  assert.match(rows(), /在全部内容中搜索/);
  state.screen = 'panel';
  assert.match(rows(), /当前分组没有匹配/);
  assert.match(rows(), /<mark>每个问题<\/mark>/);
});

test('filter counts combine case variants and retain the label selected by the user', () => {
  const { run, state } = preview({ tag: 'Git' });
  run('entries[0].tags.push("git", "GIT")');
  assert.equal(run('results().length'), 2);
  const menu = run('libraryFilters()');
  assert.match(menu, /#Git/);
  assert.doesNotMatch(menu, /#git/);
  assert.match(menu, /提示词 \(1\)/);
  assert.match(menu, /代码 \(1\)/);
  state.tag = '';
  assert.match(run('libraryFilters()'), /#git \(2\)/);
});

test('long rows bound the displayed excerpt, escape text and retain the original content', () => {
  const { run, rows } = preview({ query: '下一步' });
  run('entries[0].content = "İ" + "文".repeat(3000) + "🙂<下一步>" + "长".repeat(3000)');
  const output = rows();
  assert.match(output, /🙂&lt;<mark>下一步<\/mark>&gt;/);
  assert.ok(!output.includes('长'.repeat(241)));
  assert.equal(run('entries[0].content.endsWith("长".repeat(3000))'), true);
  assert.doesNotMatch(run('mark("A" + "🙂".repeat(240), "")'), /[\uD800-\uDFFF]/u);
});

test('web panel executes the displayed result by physical digit and respects IME and dialog focus', () => {
  const copied = [];
  const events = {};
  const search = { type: 'search', focus() {}, classList: { contains: () => false } };
  const detail = { open: false };
  const stage = { querySelector: () => ({focus() {},scrollIntoView() {}}), querySelectorAll: () => [], addEventListener() {} };
  const context = vm.createContext({
    document: {
      activeElement: search, documentElement: { dataset: {} }, querySelectorAll: () => [],
      addEventListener: (type, listener) => { events[type] = listener; },
      getElementById: id => id === 'stage' ? stage : id === 'detail' ? detail : {}
    },
    navigator: { clipboard: { writeText: text => copied.push(text) } }, setTimeout() {}, clearTimeout() {},
    matchMedia: () => ({ matches: false, addEventListener() {} })
  });
  for (const { script } of scripts) script.runInContext(context);
  const run = code => vm.runInContext(code,context);
  const press = overrides => {
    let handled = false;
    events.keydown({key:'™', code:'Digit2', altKey:true, shiftKey:true, target:search, preventDefault(){ handled = true; }, ...overrides});
    return handled;
  };
  assert.equal(press({}), false);
  run("switchScreen('panel')");
  assert.match(stage.innerHTML, /⌥⇧2/);
  assert.equal(press({}), true);
  assert.equal(copied[0], run("results()[1].content"));
  assert.equal(run('state.selected'),run("results()[1].id"));
  assert.equal(press({key:'1',code:'Digit1',metaKey:true,altKey:false,shiftKey:false}),true);
  assert.equal(copied[1],run("results()[0].content"));
  for (const event of [{isComposing:true}, {keyCode:229}, {shiftKey:false}, {ctrlKey:true}, {repeat:true}]) press(event);
  detail.open = true;
  press({});
  detail.open = false;
  run("state.query='不存在的样例内容'");
  assert.equal(press({}),false);
  assert.equal(copied.length,2);
});
