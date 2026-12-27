package com.promptpanel.mobile;

import android.app.Activity;
import android.app.Instrumentation;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.database.sqlite.SQLiteDatabase;
import android.os.Bundle;
import android.os.Build;
import android.os.Handler;
import android.os.SystemClock;
import android.view.KeyEvent;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.webkit.ValueCallback;
import android.webkit.WebView;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Callable;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

/** Only built into the randomly named test package. All content is synthetic. */
public final class MobileUITestRunner extends Instrumentation implements Runnable, ValueCallback<String> {
    private Activity activity;
    private WebView view;
    private InputConnection connection;
    private String phase, statement;
    private String runID;
    private int loopbackPort;
    private final Bundle result = new Bundle();
    private final ArrayBlockingQueue<String> answers = new ArrayBlockingQueue<>(1);

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        phase = args.getString("phase");
        runID = args.getString("runID", "");
        loopbackPort = Integer.parseInt(args.getString("loopbackPort", "0"));
        start();
    }

    @Override public void onReceiveValue(String value) { answers.offer(value); }

    @Override public void run() {
        if (statement.equals("focus-webview")) {
            view.requestFocus();
            return;
        }
        if (statement.equals("input-connection")) {
            connection = view.onCreateInputConnection(new EditorInfo());
            return;
        }
        view.evaluateJavascript("(function(){try{" + statement +
                ";return true}catch(e){return 'error: '+String(e)}})()", this);
    }

    private String js(String code) throws Exception {
        statement = code;
        runOnMainSync(this);
        String value = answers.poll(20, TimeUnit.SECONDS);
        if (value == null || value.startsWith("\"error:")) throw new AssertionError(value + " in " + code);
        return value;
    }

    private void check(String code) throws Exception {
        String value = js(code);
        if (!"true".equals(value)) throw new AssertionError(code + " returned " + value);
    }

    private void until(String condition) throws Exception {
        long deadline = SystemClock.elapsedRealtime() + 15000;
        while (!"true".equals(js("return !!(" + condition + ")"))) {
            if (SystemClock.elapsedRealtime() >= deadline) throw new AssertionError("Timed out: " + condition);
            SystemClock.sleep(60);
        }
    }

    private static final String LARGE_LIBRARY =
            "const row=store.entries.find(e=>e.type==='todo');" +
            "store.entries=Array.from({length:3000},(_,i)=>({...row,id:'perf-'+i,isPinned:false," +
            "title:'项目进度 '+i,content:'交付里程碑与进度记录 '.repeat(24)+(i%4?'需求':'联调')," +
            "useCount:i%7,updatedAt:new Date(1700000000000+i*1000).toISOString(),lastUsedAt:null}));";

    private void performance() throws Exception {
        // Include layout cost, not just string generation. Fixed data and queries for A/B runs.
        check("window.samples=[];" + LARGE_LIBRARY +
                "const start=performance.now();window.readyMs=null;switchTab(0);" +
                "requestAnimationFrame(function measure(){if(!listFrame) {" +
                "void byId('entryList').scrollHeight;window.readyMs=Math.round(performance.now()-start)" +
                "} else requestAnimationFrame(measure)})");
        until("window.readyMs!==null");
        result.putString("settled-ms", js("return window.readyMs"));
        result.putString("mounted", js("return document.querySelectorAll('.entry-row').length"));
        result.putString("count", js("return byId('entryCountLabel').textContent"));
        for (int i = 0; i < 12; i++) {
            String query = i % 3 == 0 ? "联调" : (i % 3 == 1 ? "项目" : "");
            check("byId('searchInput').value='" + query + "';const start=performance.now();" +
                    "render();void byId('entryList').scrollHeight;window.samples.push(Math.round(performance.now()-start))");
        }
        result.putString("render-ms", js("return window.samples"));
        until("!listFrame");
        result.putString("mounted-final", js("return document.querySelectorAll('.entry-row').length"));
        check("return document.querySelectorAll('.entry-row').length<=64 && byId('entryCountLabel').textContent==='3000 条'");
        check("closeLibrarySearch();window.list=byId('entryList');list.scrollTop=list.scrollHeight");
        until("!listFrame && list.querySelector('.entry-swipe-wrap[data-entry-id=\"perf-0\"]')");
        check("return list.scrollWidth===list.clientWidth && list.querySelectorAll('.entry-row').length<=64");
        for (String mode : new String[]{"detailed", "standard", "compact"}) {
            check("setListDensity('" + mode + "');render();list.scrollTop=list.scrollHeight*.71");
            until("!listFrame && listPosition(list).id");
            check("window.anchorRow=listPosition(list);openLibrarySearch();byId('searchInput').value='联调';render();" +
                    "return byId('searchResultCount').textContent==='750 条'");
            check("closeLibrarySearch()");
            until("!listFrame && listPosition(list).id===anchorRow.id");
            check("return Math.abs(listPosition(list).offset-anchorRow.offset)<2 && list.scrollWidth===list.clientWidth");
        }
        check("list.scrollTop=0");
        until("!listFrame && listPosition(list).top===0 && list.firstElementChild.querySelector('.entry-row')");
        check("return list.querySelectorAll('.entry-row').length<=64");
        result.putString("navigation", "tail, restore x3, head");
    }

    private void volume() throws Exception {
        until("committedWrite===sentWrite && !hasPendingStoreFlush");
        // Simulate death after COMMIT but before either UI callback has run.
        // Editing and immediately checking off the same row changes its timestamp twice.
        check(LARGE_LIBRARY +
                "store.versions=store.entries.map(e=>({id:e.id+'-v1',entryId:e.id,title:e.title," +
                "content:e.content,versionNumber:1,createdAt:e.updatedAt}));" +
                "window.__onStoreWrite=(ticket,ok)=>{window.doneTicket=ticket;window.ok=ok;window.doneAt=performance.now()};" +
                "const send=sendStorePart;window.times=[];sendStorePart=job=>{const t=performance.now();" +
                "send(job);times.push(Math.round(performance.now()-t))};" +
                "openEditorSheet('perf-1999');byId('fieldContent').value+=' 强停前的编辑';" +
                "window.begin=performance.now();saveCurrentEntry();window.editorDone=performance.now();closeModals();" +
                "toggleTodoDone('perf-1999');flushPendingStoreSave();window.dispatched=performance.now();" +
                "return !!storeTransfer");
        until("window.doneTicket===writeSession+sentWrite");
        check("return window.ok && AndroidBridge.loadDraft(EDITOR_DRAFT_KEY).includes('强停前的编辑')");
        result.putString("dispatch-ms", js("return Math.round(dispatched-begin)"));
        result.putString("through-commit-ms", js("return Math.round(doneAt-begin)"));
        result.putString("parts-ms", js("return times"));
        result.putString("editor-ms", js("return Math.round(editorDone-begin)"));
        result.putString("characters", js("return JSON.stringify(store).length"));
    }

    private void reload() throws Exception {
        check("return sheetStack.length===0 && store.entries.length===3000 && store.versions.length===3001 " +
                "&& store.entries.every((e,i)=>e.id==='perf-'+i && e.title==='项目进度 '+i && " +
                "e.content==='交付里程碑与进度记录 '.repeat(24)+(i%4?'需求':'联调')+(i===1999?' 强停前的编辑':''))");
        check("const versions=versionsForEntry('perf-1999');return store.entries[1999].isCompleted && " +
                "versions.length===2 && versions[0].content===store.entries[1999].content " +
                "&& AndroidBridge.loadDraft(EDITOR_DRAFT_KEY)==='{}' && !('_localCommit' in store)");
        result.putString("large-restart", "3000 entries, 3001 versions, withheld UI receipts");
        // Exercise a warm library with the previous committed snapshot still in memory.
        check("window.startTicket=sentWrite;window.timing=[];for(let i=0;i<4;i++){" +
                "byId('mobileQuickJotInput').value='追加便签'+i; const t=performance.now();" +
                "submitMobileQuickJot('note');timing.push(Math.round(performance.now()-t))}");
        until("writeFailed || (!hasPendingStoreFlush && committedWrite===sentWrite && sentWrite>startTicket)");
        result.putString("jot-ms", js("return timing"));
        result.putString("snapshots", js("return sentWrite-startTicket"));
        check("return !writeFailed && sentWrite-startTicket===1 && store.entries.length===3004 " +
                "&& AndroidBridge.loadDraft(JOT_DRAFT_KEY)==='{}'");
    }

    private void verifyVolume() throws Exception {
        check("return !sheetStack.length && !byId('mobileQuickJotInput').value && store.entries.length===3004 && " +
                "store.versions.length===3005 && [0,1,2,3].every(i=>store.entries[3-i].content==='追加便签'+i)");
        result.putString("restart-after-burst", "3004 entries, 3005 versions, no duplicate draft");
    }

    private void partial() throws Exception {
        until("!hasPendingStoreFlush && committedWrite===sentWrite");
        check("window.oldDisk=AndroidBridge.loadStore();return AndroidBridge.saveStorePart('ab','test',0,8) " +
                "&& !AndroidBridge.saveStorePart('cd','test',3,8) && !AndroidBridge.saveStorePart('ef','test',2,7) " +
                "&& !AndroidBridge.saveStorePart('ef','other',2,8) && !AndroidBridge.saveStorePart('gh','test',2,3)");
        // Simulate interruption between two parts, then background the retry
        // before its next timer so that the remaining parts must drain now.
        check(LARGE_LIBRARY + "byId('mobileQuickJotInput').value='分段重试🌱';submitMobileQuickJot('note');" +
                "flushPendingStoreSave();return !!storeTransfer && AndroidBridge.saveStorePart('x','interrupt',0,3)");
        until("writeFailed && hasPendingStoreFlush && !storeTransfer");
        check("return AndroidBridge.loadStore()===oldDisk && byId('bannerAction').textContent==='重试' " +
                "&& AndroidBridge.loadDraft(JOT_DRAFT_KEY).includes('分段重试🌱')");
        check("retryStoreWrite();if(!storeTransfer)return false;saveLocalWork();return !storeTransfer");
        until("!hasPendingStoreFlush && committedWrite===sentWrite");
        check("return AndroidBridge.loadDraft(JOT_DRAFT_KEY)==='{}' && " +
                "JSON.parse(AndroidBridge.loadStore()).entries.filter(e=>e.content==='分段重试🌱').length===1");
        check("byId('mobileQuickJotInput').value='更晚提交';submitMobileQuickJot('note');flushPendingStoreSave();" +
                "if(!storeTransfer)return false;toggleTodoDone('perf-19');flushPendingStoreSave();return !storeTransfer");
        until("!hasPendingStoreFlush && committedWrite===sentWrite");
        check("const disk=JSON.parse(AndroidBridge.loadStore());return disk.entries.length===3002 " +
                "&& disk.entries[0].content==='更晚提交' && disk.entries.find(e=>e.id==='perf-19').isCompleted " +
                "&& AndroidBridge.loadDraft(JOT_DRAFT_KEY)==='{}' && disk._localCommit.ticket===writeSession+sentWrite");
        result.putString("fragmented", "invalid offsets, interrupted transfer, background drain, newer snapshot");
    }

    private void stage() throws Exception {
        until("committedWrite===sentWrite && !hasPendingStoreFlush");
        // Freeze the batch timer and lifecycle flush at the pre-COMMIT boundary.
        // Drafts go through the actual AndroidBridge and encrypted database.
        check("const start=sentWrite;setJotKind('note',false);" +
                "for (const text of ['暂存第一条','暂存第二条']) {" +
                "byId('mobileQuickJotInput').value=text;submitMobileQuickJot('note')}" +
                "clearTimeout(window.__storeFlushTimer);flushPendingStoreSave=()=>false;" +
                "byId('mobileQuickJotInput').value='继续输入中';saveJotDraft();" +
                "const draft=JSON.parse(AndroidBridge.loadDraft(JOT_DRAFT_KEY));" +
                "return draft.pending.length===2 && draft.text==='继续输入中' && sentWrite===start " +
                "&& hasPendingStoreFlush && !AndroidBridge.loadStore().includes('暂存第一条')");
    }

    private void resumeStaged() throws Exception {
        check("return byId('mobileQuickJotInput').value==='继续输入中' && jotDrafts.count()===2");
        check("for (const text of ['继续输入中','暂存第一条','暂存第二条']) {" +
                "if(byId('mobileQuickJotInput').value!==text) return false;" +
                "submitMobileQuickJot('note');restoreNextJot()}" +
                "return jotDrafts.count()===0");
        until("!hasPendingStoreFlush && committedWrite===sentWrite && AndroidBridge.loadDraft(JOT_DRAFT_KEY)==='{}'");
        check("const disk=JSON.parse(AndroidBridge.loadStore());" +
                "return ['继续输入中','暂存第一条','暂存第二条'].every(text=>" +
                "disk.entries.filter(e=>e.content===text && e.type==='note').length===1)");
        result.putString("staged-restart", "two pending, one unsent, three recovered once");
    }

    private void interactions() throws Exception {
        until("committedWrite===sentWrite && !hasPendingStoreFlush");
        // Submit multiple changes in one WebView turn to exercise the coalescing writer.
        check("setJotKind('note',false); for (let i=0;i<5;i++) {" +
                "byId('mobileQuickJotInput').value='快记'+i+' #PromptPanelAndroid #PromptPanelDesktop';" +
                "submitMobileQuickJot('note') }");
        until("committedWrite===sentWrite && AndroidBridge.loadDraft(JOT_DRAFT_KEY)==='{}' && !localStorage.getItem(JOT_DRAFT_KEY)");
        check("const saved=JSON.parse(AndroidBridge.loadStore());return saved.entries.filter(" +
                "e=>e.content.startsWith('快记')&&e.tags.length===2&&e.tags[1]==='PromptPanelDesktop').length===5");
        check("openEditorSheet('seed-code-1'); byId('moreEditorBtn').focus();openSheet('entryActionsModal')");
        sendKeyDownUpSync(KeyEvent.KEYCODE_BACK);
        until("sheetStack.length===1 && document.activeElement.id==='moreEditorBtn'");
        sendKeyDownUpSync(KeyEvent.KEYCODE_BACK);
        until("!sheetStack.length");
        check("switchTab(0);openLibrarySearch();byId('searchInput').value='#PromptPanelAndroid';onSearchInput()");
        until("byId('searchResultCount').textContent==='5 条'");
        check("openEditorSheet(null);byId('fieldContent').value='新建内容';saveCurrentEntry()");
        until("!byId('bannerAction').hidden && byId('bannerAction').textContent==='查看'");
        check("byId('bannerAction').click(); return byId('fieldContent').value==='新建内容'");
        check("requestCloseTopModal();return byId('searchInput').value==='#PromptPanelAndroid'");
        check("closeLibrarySearch(); openEditorSheet('seed-note-1')");

        // Fail real transactions in this synthetic package, including a lifecycle retry.
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(
                activity.getDatabasePath("promptpanel_v2.db").getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.execSQL("CREATE TRIGGER reject_test_write BEFORE INSERT ON kv_store " +
                    "WHEN NEW.k='envelope_v2' BEGIN SELECT RAISE(ABORT,'simulated storage failure'); END");
            check("byId('fieldContent').value='离线恢复测试';onInlineDraftMutated();saveCurrentEntry()");
            until("writeFailed && hasPendingStoreFlush");
            check("saveLocalWork()");
            until("writeFailed && hasPendingStoreFlush");
            check("return AndroidBridge.loadDraft(EDITOR_DRAFT_KEY).includes('离线恢复测试') && !localStorage.getItem(EDITOR_DRAFT_KEY)" +
                    " && !AndroidBridge.loadStore().includes('离线恢复测试')");
            db.execSQL("DROP TRIGGER reject_test_write");
        }
        // Force-stop immediately. No delay for the WebView storage queue.
    }

    private void recover() throws Exception {
        check("return byId('fieldContent').value==='离线恢复测试' && isEditorDirty()");
        check("saveCurrentEntry()");
        until("committedWrite===sentWrite && AndroidBridge.loadDraft(EDITOR_DRAFT_KEY)==='{}' && !localStorage.getItem(EDITOR_DRAFT_KEY)");
        check("const saved=JSON.parse(AndroidBridge.loadStore());" +
                "return saved.entries.filter(e=>e.content==='离线恢复测试').length===1" +
                "&& saved.entries.filter(e=>e.content.startsWith('快记')).length===5");
    }

    private void tap(String element) throws Exception {
        // Translate a visible point in the WebView to window coordinates.
        check("const e=" + element + ";const rect=e.getBoundingClientRect();" +
                "window.pointX=(rect.left+rect.width/2)*devicePixelRatio;" +
                "window.pointY=(rect.top+Math.min(22,rect.height/2))*devicePixelRatio;" +
                "return rect.width>0 && rect.height>0 && e.contains(document.elementFromPoint(pointX/devicePixelRatio,pointY/devicePixelRatio))");
        int[] origin = new int[2];
        view.getLocationOnScreen(origin);
        float x = origin[0] + Float.parseFloat(js("return pointX"));
        float y = origin[1] + Float.parseFloat(js("return pointY"));
        long start = SystemClock.uptimeMillis();
        for (int action : new int[]{ MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP }) {
            MotionEvent ev = MotionEvent.obtain(start, SystemClock.uptimeMillis(), action, x, y, 0);
            ev.setSource(InputDevice.SOURCE_TOUCHSCREEN);
            sendPointerSync(ev);
            ev.recycle();
            SystemClock.sleep(130);
        }
    }

    private void imeText(String text, boolean commit) throws Exception {
        if (connection == null) throw new AssertionError("Expected WebView input connection");
        Handler handler = Build.VERSION.SDK_INT >= 24 ? connection.getHandler() : null;
        FutureTask<Boolean> write = new FutureTask<>(new Callable<Boolean>() {
            @Override public Boolean call() {
                return commit ? connection.commitText(text, 1) : connection.setComposingText(text, 1);
            }
        });
        if (handler == null) runOnMainSync(write);
        else handler.post(write);
        if (!write.get(5, TimeUnit.SECONDS)) throw new AssertionError("Input connection rejected text");
    }

    private void swipe(String id, int direction) throws Exception {
        check("const r=document.querySelector('.entry-main[data-entry-id=\"" + id + "\"]').getBoundingClientRect();" +
                "window.swipeY=(r.top+r.height/2)*devicePixelRatio;return r.width>130 && r.bottom<=innerHeight");
        int[] origin = new int[2];
        view.getLocationOnScreen(origin);
        float y = origin[1] + Float.parseFloat(js("return swipeY"));
        long start = SystemClock.uptimeMillis();
        for (int i = 0; i <= 12; i++) {
            float x = origin[0] + view.getWidth() * (.5f + direction * (i - 6) * .035f);
            int action = i == 0 ? MotionEvent.ACTION_DOWN : i == 12 ? MotionEvent.ACTION_UP : MotionEvent.ACTION_MOVE;
            MotionEvent ev = MotionEvent.obtain(start, SystemClock.uptimeMillis(), action, x, y, 0);
            ev.setSource(InputDevice.SOURCE_TOUCHSCREEN);
            sendPointerSync(ev);
            ev.recycle();
            SystemClock.sleep(20);
        }
        SystemClock.sleep(350);
    }

    private void confirmDialog(String action, boolean accept) throws Exception {
        AccessibilityServiceInfo info = getUiAutomation().getServiceInfo();
        info.flags |= AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS;
        getUiAutomation().setServiceInfo(info);
        check("setTimeout(()=>" + action + ",100)");
        String button = accept ? "android:id/button1" : "android:id/button2";
        long deadline = SystemClock.elapsedRealtime() + 5000;
        while (SystemClock.elapsedRealtime() < deadline) {
            SystemClock.sleep(100);
            AccessibilityNodeInfo root = getUiAutomation().getRootInActiveWindow();
            if (root == null || !getTargetContext().getPackageName().equals(root.getPackageName())) continue;
            for (AccessibilityNodeInfo node : root.findAccessibilityNodeInfosByViewId(button)) {
                if (node.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
                    SystemClock.sleep(300);
                    return;
                }
            }
        }
        throw new AssertionError("Missing native confirmation for " + action);
    }

    private void decisions() throws Exception {
        until("!hasPendingStoreFlush && committedWrite===sentWrite");
        check("switchTab(1);window.note=store.entries.find(e=>e.id==='seed-note-1');" +
                "window.todo=store.entries.find(e=>e.id==='seed-todo-1')");
        SystemClock.sleep(500);
        swipe("seed-note-1", 1);
        check("return !note.isCompleted && !sheetStack.length");
        swipe("seed-todo-1", 1);
        until("todo.isCompleted && !hasPendingStoreFlush && committedWrite===sentWrite");
        swipe("seed-note-1", -1);
        until("!!note.deletedAt && byId('bannerUndoBtn').offsetWidth>0");
        tap("byId('bannerUndoBtn')");
        until("!note.deletedAt && !hasPendingStoreFlush && committedWrite===sentWrite");
        check("openEditorSheet(note.id);byId('fieldContent').value='手机修改同一段';onInlineDraftMutated();" +
                "note.content='电脑修改同一段';note.updatedAt=nextUpdatedAt(note)");
        confirmDialog("saveCurrentEntry()", false);
        check("return note.content==='电脑修改同一段' && isEditorDirty()");
        confirmDialog("saveCurrentEntry()", true);
        until("!hasPendingStoreFlush && committedWrite===sentWrite && !isEditorDirty()");
        check("return note.content==='手机修改同一段' && ['电脑修改同一段','手机修改同一段'].every(text=>" +
                "versionsForEntry(note.id).some(v=>v.content===text))");
        check("closeModals();dismissBanner()");
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(
                activity.getDatabasePath("promptpanel_v2.db").getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.execSQL("CREATE TRIGGER reject_cleanup BEFORE INSERT ON kv_store " +
                    "WHEN NEW.k='envelope_v2' BEGIN SELECT RAISE(ABORT,'test cleanup'); END");
            confirmDialog("clearCompletedTodos()", true);
            until("writeFailed && hasPendingStoreFlush");
            check("return byId('bannerAction').textContent==='重试' && !byId('bannerText').textContent.includes('已清理')" +
                    "&& !JSON.parse(AndroidBridge.loadStore()).entries.find(e=>e.id===todo.id).deletedAt");
            db.execSQL("DROP TRIGGER reject_cleanup");
        }
        tap("byId('bannerAction')");
        until("!writeFailed && committedWrite===sentWrite && byId('bannerText').textContent.includes('已清理 1 条')");
        check("const saved=JSON.parse(AndroidBridge.loadStore());return !!saved.entries.find(e=>e.id===todo.id).deletedAt" +
                "&& !saved.entries.find(e=>e.id===note.id).deletedAt");
        result.putString("decisions", "swipes, undo, native conflict cancel and accept, failed cleanup and retry");
    }

    // Feed the WebView's real InputConnection. The fixture supplies the candidate,
    // so this is independent of the language packs installed in the emulator.
    private void composition() throws Exception {
        statement = "focus-webview";
        runOnMainSync(this);
        until("!hasPendingStoreFlush && committedWrite===sentWrite");
        check("switchTab(1);setJotKind('note',false);window.events=[];window.countBefore=store.entries.length;" +
                "for(const event of ['compositionstart','compositionend']) " +
                "document.addEventListener(event,()=>events.push(event))");
        SystemClock.sleep(450);
        tap("byId('mobileQuickJotInput')");
        until("document.activeElement===byId('mobileQuickJotInput')");
        SystemClock.sleep(500);
        statement = "input-connection";
        runOnMainSync(this);
        imeText("shouji", false);
        until("byId('mobileQuickJotInput').value==='shouji' && events[0]==='compositionstart'");
        imeText("手机记录 #移动端验证", true);
        until("byId('mobileQuickJotInput').value==='手机记录 #移动端验证' && events.includes('compositionend')");
        check("return store.entries.length===countBefore");
        tap("byId('submitJot')");
        until("!hasPendingStoreFlush && committedWrite===sentWrite && store.entries.length===countBefore+1");
        check("const saved=JSON.parse(AndroidBridge.loadStore());return saved.entries[0].content==='手机记录' " +
                "&& saved.entries[0].type==='note' && saved.entries[0].tags[0]==='移动端验证'");
        check("document.activeElement.blur();switchTab(0)");
        SystemClock.sleep(500);
        tap("byId('openSearch')");
        until("document.activeElement===byId('searchInput')");
        SystemClock.sleep(500);
        check("window.countText=byId('searchResultCount').textContent;window.events=[]");
        statement = "input-connection";
        runOnMainSync(this);
        imeText("shouji", false);
        until("byId('searchInput').value==='shouji' && events[0]==='compositionstart'");
        SystemClock.sleep(250);
        check("return countText===byId('searchResultCount').textContent");
        imeText("手机记录", true);
        until("byId('searchResultCount').textContent==='1 条' && events.includes('compositionend')");
        check("return document.querySelector('.entry-main').dataset.entryId===store.entries[0].id");
        result.putString("composition", "committed Chinese note and tag, no intermediate search");
    }

    private void touch() throws Exception {
        statement = "focus-webview";
        runOnMainSync(this);
        waitForIdleSync();
        result.putString("web-focus", js("return [document.hasFocus(),document.visibilityState]"));
        result.putString("start-ui", js("return [sheetStack.length,document.activeElement.id,!!localStorage.getItem(EDITOR_DRAFT_KEY)]"));
        check("return sheetStack.length===0");
        check("switchTab(1);setJotKind('note',false)");
        // Wait for the app's first compositor frame, including safe area insets.
        check("window.uiReady=false;requestAnimationFrame(()=>requestAnimationFrame(()=>window.uiReady=true))");
        until("window.uiReady");
        SystemClock.sleep(350);
        tap("byId('mobileQuickJotInput')");
        until("document.activeElement===byId('mobileQuickJotInput')");
        SystemClock.sleep(500);
        check("window.firstEntry=document.querySelector('.entry-main').dataset.entryId");
        tap("document.querySelector('.entry-main')");
        until("byId('editorModal').classList.contains('open') && editingEntryId===window.firstEntry");
        check("requestCloseTopModal()");
        until("!sheetStack.length && !document.documentElement.classList.contains('keyboard')");
        SystemClock.sleep(350);
        tap("byId('mobileQuickJotInput')");
        until("document.activeElement===byId('mobileQuickJotInput')");
        check("byId('mobileQuickJotInput').value='原生剪贴板验证';onJotInput()");
        SystemClock.sleep(450);
        tap("byId('submitJot')");
        until("!hasPendingStoreFlush && committedWrite===sentWrite && store.entries[0].content==='原生剪贴板验证'");
        check("copyEntry(store.entries[0].id)");
        until("lastCopiedEntryId===store.entries[0].id && AndroidBridge.readClipboardText()==='原生剪贴板验证'");
        check("document.activeElement.blur();setListDensity('detailed');switchTab(0)");
        long rotateStart = SystemClock.elapsedRealtime();
        activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE);
        until("innerWidth>=520 && innerWidth>innerHeight && innerHeight>=250 && document.hasFocus() " +
                "&& !document.documentElement.classList.contains('keyboard')");
        // A WebView resize can precede the WindowManager unfreeze. Wait for
        // window events to settle before injecting the one and only press.
        waitForIdleSync();
        getUiAutomation().waitForIdle(1000, 8000);
        check("window.searchPresses=[];for(const key of ['pointerdown','click']) " +
                "byId('openSearch').addEventListener(key,e=>{if(e.isTrusted)searchPresses.push(key)});" +
                "return document.hasFocus() && document.visibilityState==='visible'");
        result.putString("rotation-ms", Long.toString(SystemClock.elapsedRealtime() - rotateStart));
        tap("byId('openSearch')");
        result.putString("search-press", js("return [pointX,pointY,searchPresses]"));
        until("document.activeElement===byId('searchInput')");
        check("return searchPresses.join(',')==='pointerdown,click'");
        check("byId('searchInput').value='快捷键';onSearchInput()");
        until("byId('searchResultCount').textContent==='1 条'");
        SystemClock.sleep(500);
        result.putString("landscape-viewport", js("return [innerWidth,innerHeight,byId('entryList').clientHeight,document.documentElement.className]"));
        check("return byId('entryList').clientHeight>=44");
        tap("document.querySelector('.entry-main')");
        until("byId('editorModal').classList.contains('open')");
        check("return byId('fieldTitle').value.includes('快捷键')");
        until("innerHeight>=250 && !document.documentElement.classList.contains('keyboard')");
        check("byId('fieldContent').scrollIntoView({block:'center'})");
        SystemClock.sleep(300);
        tap("byId('fieldContent')");
        until("document.activeElement===byId('fieldContent')");
        check("byId('fieldContent').value+=' 横屏录入';onInlineDraftMutated()");
        SystemClock.sleep(550);
        result.putString("landscape-editor", js("return [innerWidth,innerHeight,byId('editorBody').clientHeight," +
                "byId('fieldContent').clientHeight,document.documentElement.className]"));
        check("const r=byId('fieldContent').getBoundingClientRect();const b=byId('editorBody').getBoundingClientRect();" +
                "return Math.min(r.bottom,b.bottom)-Math.max(r.top,b.top)>=42 && document.activeElement===byId('fieldContent')");
        tap("document.querySelector('#dirtySaveBar .btn-primary')");
        until("!hasPendingStoreFlush && committedWrite===sentWrite && !isEditorDirty() && AndroidBridge.loadStore().includes('横屏录入')");
        result.putString("gestures", "first tap from composer, quick note, clipboard, landscape search and edit");
    }

    // The shell runs a fresh Swift/GRDB peer between these process restarts.
    private void pairWithMac() throws Exception {
        if (!runID.matches("[0-9a-f]{32}") || loopbackPort < 1 || loopbackPort > 65535) {
            throw new AssertionError("Isolated namespace required");
        }
        if ("pairStart".equals(phase)) {
            until("!hasPendingStoreFlush && committedWrite===sentWrite");
            if (!((MainActivity)activity).saveSettings("http://127.0.0.1:" + loopbackPort + "/v1/sync", "interop-" + runID)) {
                throw new AssertionError("Pairing unavailable");
            }
            check("hydrateSyncInputsFromStorage();byId('mobileQuickJotInput').value=" +
                    "'跨端原文 #PromptPanelAndroid ＃PromptPanelDesktop ＃123456789🌱成长';" +
                    "submitMobileQuickJot('note');window.noteID=store.entries[0].id;triggerCloudSync()");
            until("!isSyncInFlight");
            check("return lastSyncedRevision>0 && committedWrite===sentWrite && !writeFailed");
            check("openEditorSheet(noteID);byId('fieldTitle').value='手机先改标题';" +
                    "onInlineDraftMutated();saveLocalWork();return AndroidBridge.loadDraft(EDITOR_DRAFT_KEY).includes('手机先改标题')");
            return;
        }
        if ("pairVerify".equals(phase)) {
            check("const notes=store.entries.filter(e=>e.tags.includes('PromptPanelAndroid'));" +
                    "return !sheetStack.length && notes.length===1 && notes[0].title==='电脑再改标题' " +
                    "&& notes[0].content==='手机再改正文' && notes[0].tags.length===3 && " +
                    "['跨端原文','电脑先改正文','手机再改正文'].every(text=>versionsForEntry(notes[0].id).some(v=>v.content===text))");
            return;
        }
        boolean first = "pairBody".equals(phase);
        check("return !!editingEntryId && isEditorDirty()");
        check("window.noteID=editingEntryId;triggerCloudSync(false,'pull_only')");
        until("!isSyncInFlight");
        check("const row=store.entries.find(e=>e.id===noteID);return isEditorDirty() && " +
                (first ? "row.content==='电脑先改正文'" : "row.title==='电脑再改标题'"));
        check("saveCurrentEntry();triggerCloudSync()");
        until("!isSyncInFlight");
        check("const row=JSON.parse(AndroidBridge.loadStore()).entries.find(e=>e.id===noteID);" +
                "return !writeFailed && AndroidBridge.loadDraft(EDITOR_DRAFT_KEY)==='{}' && " +
                (first ? "row.title==='手机先改标题' && row.content==='电脑先改正文'"
                       : "row.title==='电脑再改标题' && row.content==='手机再改正文'"));
        if (first) {
            check("byId('fieldContent').value='手机再改正文';onInlineDraftMutated();saveLocalWork();" +
                    "return AndroidBridge.loadDraft(EDITOR_DRAFT_KEY).includes('手机再改正文')");
        }
    }

    // Optional, for an isolated repository server reached through adb reverse.
    // Each run creates its own namespace. No pairing details are supplied or logged.
    private void sync() throws Exception {
        if (loopbackPort < 1 || loopbackPort > 65535) throw new AssertionError("Local test port required");
        check("window.beforeSync=JSON.parse(JSON.stringify(store))");
        check("byId('syncEndpoint').value='http://127.0.0.1:" + loopbackPort + "/v1/sync';" +
                "byId('syncToken').value=makeId('test-sync-');return saveSyncSettings(true)");
        check("byId('mobileQuickJotInput').value='跨端原文 #PromptPanelAndroid #PromptPanelDesktop';" +
                "submitMobileQuickJot('note');window.syncId=store.entries[0].id;triggerCloudSync()");
        until("!isSyncInFlight");
        check("return lastSyncedRevision>0 && committedWrite===sentWrite && !writeFailed");
        // Simulate the second client with a real encrypted conditional POST.
        check("openEditorSheet(syncId);byId('fieldTitle').value='手机标题';onInlineDraftMutated();" +
                "const row=store.entries.find(e=>e.id===syncId);" +
                "const other={...store,deviceId:'another-device',expectedRevision:lastSyncedRevision,strictConflict:true," +
                "entries:[{...row,content:'电脑提交的正文',updatedAt:nextUpdatedAt(row)}]};" +
                "const {ep,tk}=getSyncCredentials();window.remoteStatus=null;" +
                "nativeHttpAsync('POST',ep,tk,JSON.stringify(other)).then(r=>window.remoteStatus=r.code)");
        until("window.remoteStatus!==null");
        check("return remoteStatus===200");
        check("triggerCloudSync(false,'pull_only')");
        until("!isSyncInFlight");
        check("return store.entries.find(e=>e.id===syncId).content==='电脑提交的正文' && isEditorDirty()");
        check("saveCurrentEntry();triggerCloudSync()");
        until("!isSyncInFlight");
        check("const {ep,tk}=getSyncCredentials();window.verified=null;" +
                "nativeHttpAsync('GET',ep,tk,'').then(r=>{const copy=JSON.parse(r.body);" +
                "const onDisk=JSON.parse(AndroidBridge.loadStore());" +
                "const preserved=data=>{for(const key of ['entries','versions']){" +
                "const rows=new Map(data[key].map(e=>[e.id,e]));" +
                "if(rows.size!==data[key].length || !beforeSync[key].every(old=>{const e=rows.get(old.id);" +
                "return e && old.title===e.title && old.content===e.content && !!old.isCompleted===!!e.isCompleted" +
                "}))return false}return true};" +
                "window.verified=!('_localCommit' in copy) && [copy,onDisk].every(data=>preserved(data) && " +
                "data.entries.filter(e=>e.id===syncId && " +
                "e.content==='电脑提交的正文' && e.title==='手机标题' && e.tags.length===2).length===1) " +
                "&& copy.revision===lastSyncedRevision && committedWrite===sentWrite})");
        until("window.verified!==null");
        check("return verified===true");
        result.putString("preserved", js("return [beforeSync.entries.length,beforeSync.versions.length]"));
        result.putString("loopback", "paired, merged separate fields, compared server and SQLite");
    }

    @Override public void onStart() {
        try {
            Intent launch = new Intent(getTargetContext(), MainActivity.class);
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            activity = startActivitySync(launch);
            view = (WebView)((ViewGroup)activity.findViewById(android.R.id.content)).getChildAt(0);
            until("window.promptPanelPageReady===true");
            check("return !storageLocked");
            if ("performance".equals(phase)) performance();
            else if ("volume".equals(phase)) volume();
            else if ("reload".equals(phase)) reload();
            else if ("verifyVolume".equals(phase)) verifyVolume();
            else if ("partial".equals(phase)) partial();
            else if ("stage".equals(phase)) stage();
            else if ("resumeStaged".equals(phase)) resumeStaged();
            else if ("interactions".equals(phase)) interactions();
            else if ("recover".equals(phase)) recover();
            else if ("sync".equals(phase)) sync();
            else if ("touch".equals(phase)) touch();
            else if ("composition".equals(phase)) composition();
            else if ("decisions".equals(phase)) decisions();
            else if (phase.startsWith("pair")) pairWithMac();
            else throw new AssertionError("Unknown phase");
            result.putString("result", "PASS " + phase);
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            result.putString("failure", android.util.Log.getStackTraceString(error));
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
