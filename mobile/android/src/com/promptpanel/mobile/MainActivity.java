package com.promptpanel.mobile;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.res.Configuration;
import android.database.sqlite.SQLiteDatabase;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.util.Base64;
import android.util.Log;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;

import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.net.ConnectException;
import java.net.HttpURLConnection;
import java.net.MalformedURLException;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Iterator;
import java.util.Locale;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.zip.GZIPInputStream;
import java.util.zip.GZIPOutputStream;

import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import javax.net.ssl.SSLException;

import org.json.JSONObject;

public class MainActivity extends Activity implements View.OnKeyListener, Runnable {
    private static final String PREFS_NAME = "promptpanel_mobile_prefs";
    private static final String KEY_THEME = "promptpanel_app_theme";
    private static final String KEY_SORT_MODE = "promptpanel_entry_sort_mode";
    private static final String KEY_AUTO_SYNC = "promptpanel_cloud_sync_enabled";
    private static final String KEY_AUTO_UPDATE = "promptpanel_auto_update_enabled";

    private static final String DB_NAME = "promptpanel_v2.db";
    private static final long SNAPSHOT_INTERVAL_MS = 5 * 60 * 1000L; // 5 minutes throttle for rolling snapshots

    private static final int REQUEST_SELECT_FILE = 1001;
    private static final int REQUEST_EXPORT_FILE = 1002;

    // Match the page canvas while the local assets load and behind system bars.
    private static final int LIGHT_SURFACE = 0xFFFFFFFF;
    private static final int DARK_SURFACE = 0xFF101010;

    private WebView webView;
    private SQLiteDatabase sqliteDb;
    private ValueCallback<Uri[]> filePathCallback;
    private volatile boolean hasOpenModal = false;
    private volatile String pendingThemeMode = "system";
    private volatile String lastPersistedStoreJson = null;
    private volatile SecureStorage storage;
    private volatile String cachedDerivedToken = null;
    private volatile byte[] cachedDerivedAeadKey = null;
    private volatile long lastSnapshotTimeMs = 0L;
    private volatile boolean isUpdateCheckRunning = false;
    private volatile boolean pendingInstallAfterUnknownSources = false;
    private volatile boolean isActivityDestroyed = false;

    private final ExecutorService httpExecutor = Executors.newFixedThreadPool(3);
    private final ConcurrentHashMap<String, String> httpResponses = new ConcurrentHashMap<>();
    private final ExecutorService dbWriteExecutor = Executors.newSingleThreadExecutor();
    private final Object storeWriteLock = new Object();
    private StringBuilder storeParts;
    private String partsTicket;
    private int partsLength;
    private String pendingStoreJson = null;
    private String pendingStoreTicket = null;
    private volatile String pendingExportText = null;
    private volatile String storeLoadStatus = "empty";
    private boolean isStoreWriteScheduled = false;

    private OnBackInvokedCallback backInvokedCallback = null;
    private boolean isBackCallbackRegistered = false;

    private volatile int safeTopDp = 0;
    private volatile int safeBottomDp = 0;
    private volatile int safeLeftDp = 0;
    private volatile int safeRightDp = 0;
    private volatile int imeBottomDp = 0;
    private volatile boolean systemNight;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        // Protect legacy records even on a device whose WebView cannot run the current UI.
        dbWriteExecutor.execute(new PrepareStorageTask(this));
        if (Build.VERSION.SDK_INT >= 30) {
            // The page owns all insets in edge-to-edge mode. A second resize
            // here would shorten editors by the keyboard height twice.
            getWindow().setDecorFitsSystemWindows(false);
            getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);
        }

        final long currentVersionCode = getAppVersionCode();
        dbWriteExecutor.execute(new PruneUpdatesTask(this, currentVersionCode));

        webView = new WebView(this);
        WebSettings settings = webView.getSettings();
        if (Build.VERSION.SDK_INT >= 29 && Build.VERSION.SDK_INT < 33) {
            // The page provides both color schemes, including a manual override.
            settings.setForceDark(WebSettings.FORCE_DARK_OFF);
        }
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        // Keep asset/file loading compatible across all OEM ROMs while blocking cross-file URL access
        settings.setAllowFileAccess(true);
        settings.setAllowContentAccess(true);
        settings.setAllowFileAccessFromFileURLs(false);
        settings.setAllowUniversalAccessFromFileURLs(false);
        settings.setSaveFormData(false);
        settings.setGeolocationEnabled(false);
        settings.setSupportMultipleWindows(false);
        // Follow the system font size, bounded so that fixed-height rows still fit.
        float fontScale = getResources().getConfiguration().fontScale;
        settings.setTextZoom(Math.round(100f * Math.max(1f, Math.min(1.3f, fontScale))));
        settings.setCacheMode(WebSettings.LOAD_DEFAULT);

        webView.setWebChromeClient(new SafeWebChromeClient(this));
        webView.setWebViewClient(new SafeWebViewClient());
        webView.addJavascriptInterface(this, "AndroidBridge");
        webView.setOnKeyListener(this);

        if (Build.VERSION.SDK_INT >= 33) {
            backInvokedCallback = new BackInvokedHandler(this);
        }

        // Older devices already fit system bars and use manifest adjustResize.
        if (Build.VERSION.SDK_INT >= 30) {
            webView.setOnApplyWindowInsetsListener(new InsetsApplyListener(this));
        }

        setContentView(webView);
        applySystemBarAppearance(getThemeMode());
        webView.loadUrl("file:///android_asset/index.html");
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        if (webView == null || isActivityDestroyed) return;
        // uiMode is handled here to preserve the page and any unsaved input.
        applySystemBarAppearance(getThemeMode());
        webView.requestApplyInsets();
        injectSafeAreaInsetsToWebView();
    }

    private void injectSafeAreaInsetsToWebView() {
        if (webView == null || isActivityDestroyed) return;
        webView.post(new EvalJsTask(this, "if(window.hydrateSafeAreaInsets)window.hydrateSafeAreaInsets();"));
    }

    void evalJsOnUiThread(String js) {
        if (webView != null && !isActivityDestroyed && js != null) {
            webView.evaluateJavascript(js, null);
        }
    }

    void handleInsetsChanged(WindowInsets insets) {
        if (Build.VERSION.SDK_INT < 30) return;
        float density = getResources().getDisplayMetrics().density;
        if (density <= 0f) density = 1f;
        Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
        Insets ime = insets.getInsets(WindowInsets.Type.ime());
        safeTopDp = Math.round(safe.top / density);
        safeBottomDp = Math.round(safe.bottom / density);
        safeLeftDp = Math.round(safe.left / density);
        safeRightDp = Math.round(safe.right / density);
        imeBottomDp = Math.max(0, Math.round(ime.bottom / density) - safeBottomDp);
        injectSafeAreaInsetsToWebView();
    }

    boolean openQrImagePicker(ValueCallback<Uri[]> callback) {
        if (filePathCallback != null) {
            filePathCallback.onReceiveValue(null);
        }
        filePathCallback = callback;
        try {
            Intent pickIntent = new Intent(Intent.ACTION_GET_CONTENT);
            pickIntent.addCategory(Intent.CATEGORY_OPENABLE);
            pickIntent.setType("image/*");
            startActivityForResult(Intent.createChooser(pickIntent, "选择配对二维码图片"), REQUEST_SELECT_FILE);
            return true;
        } catch (Exception e) {
            filePathCallback = null;
            return false;
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == REQUEST_SELECT_FILE) {
            if (filePathCallback != null) {
                Uri[] results = null;
                if (resultCode == Activity.RESULT_OK && data != null && data.getData() != null) {
                    results = new Uri[]{data.getData()};
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                    results = WebChromeClient.FileChooserParams.parseResult(resultCode, data);
                }
                filePathCallback.onReceiveValue(results);
                filePathCallback = null;
            }
            return;
        }
        if (requestCode == REQUEST_EXPORT_FILE) {
            final String text = pendingExportText;
            pendingExportText = null;
            Uri target = resultCode == Activity.RESULT_OK && data != null ? data.getData() : null;
            if (target != null && text != null) {
                dbWriteExecutor.execute(new WriteExportTask(this, target, text));
            } else {
                reportExportResult("CANCELLED");
            }
            return;
        }
        super.onActivityResult(requestCode, resultCode, data);
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (pendingInstallAfterUnknownSources) {
            pendingInstallAfterUnknownSources = false;
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || getPackageManager().canRequestPackageInstalls()) {
                installDownloadedUpdate();
            } else if (webView != null && !isActivityDestroyed) {
                webView.evaluateJavascript("if(window.__onInstallPermissionDenied)window.__onInstallPermissionDenied();", null);
            }
        }
        injectSafeAreaInsetsToWebView();
        if (webView != null && !isActivityDestroyed) {
            webView.evaluateJavascript("if(window.__onAppResume)window.__onAppResume();", null);
        }
    }

    @Override
    protected void onPause() {
        flushPendingStoreSync();
        super.onPause();
    }

    @Override
    protected void onStop() {
        flushPendingStoreSync();
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        isActivityDestroyed = true;
        flushPendingStoreSync();
        if (Build.VERSION.SDK_INT >= 33 && isBackCallbackRegistered && backInvokedCallback != null) {
            try {
                getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(backInvokedCallback);
            } catch (Exception ignored) {
            }
            isBackCallbackRegistered = false;
        }
        httpExecutor.shutdownNow();
        httpResponses.clear();
        dbWriteExecutor.execute(new CloseStorageTask(this));
        dbWriteExecutor.shutdown();
        if (webView != null) {
            try {
                webView.stopLoading();
                webView.removeJavascriptInterface("AndroidBridge");
                webView.destroy();
            } catch (Exception ignored) {
            }
            webView = null;
        }
        super.onDestroy();
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (hasOpenModal && webView != null && !isActivityDestroyed) {
            webView.evaluateJavascript("if(window.__handleBackPress)window.__handleBackPress();", null);
            return;
        }
        super.onBackPressed();
    }

    private void syncBackInvokedCallback(boolean shouldIntercept) {
        if (Build.VERSION.SDK_INT < 33 || backInvokedCallback == null || isActivityDestroyed) {
            return;
        }
        try {
            if (shouldIntercept && !isBackCallbackRegistered) {
                getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                        OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                        backInvokedCallback
                );
                isBackCallbackRegistered = true;
            } else if (!shouldIntercept && isBackCallbackRegistered) {
                getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(backInvokedCallback);
                isBackCallbackRegistered = false;
            }
        } catch (Exception ignored) {
        }
    }

    @Override
    public boolean onKey(View v, int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BACK
                && event.getAction() == KeyEvent.ACTION_UP
                && !event.isCanceled()
                && hasOpenModal) {
            if (webView != null && !isActivityDestroyed) {
                webView.evaluateJavascript("if(window.__handleBackPress)window.__handleBackPress();", null);
            }
            return true;
        }
        return false;
    }

    @Override
    public void run() {
        applySystemBarAppearance(pendingThemeMode);
    }

    private static final class PreserveDatabase implements android.database.DatabaseErrorHandler {
        @Override public void onCorruption(SQLiteDatabase db) {
            // Android's default handler may delete the only copy of the library.
            throw new android.database.sqlite.SQLiteDatabaseCorruptException("Local database needs recovery");
        }
    }

    private synchronized SQLiteDatabase getDb() {
        if (sqliteDb == null || !sqliteDb.isOpen()) {
            sqliteDb = openOrCreateDatabase(DB_NAME, Context.MODE_PRIVATE, null, new PreserveDatabase());
            try {
                SecureStorage.prepare(sqliteDb);
            } catch (RuntimeException unavailable) {
                sqliteDb.close();
                throw unavailable;
            }
        }
        return sqliteDb;
    }

    private void writeSqliteStore(String safeJson) throws Exception {
        if (safeJson.equals(lastPersistedStoreJson)) return;
        long now = System.currentTimeMillis();
        boolean takeSnapshot = now - lastSnapshotTimeMs >= SNAPSHOT_INTERVAL_MS;
        storage.saveLibrary(safeJson, now, takeSnapshot);
        lastPersistedStoreJson = safeJson;
        if (takeSnapshot) lastSnapshotTimeMs = now;
    }

    @SuppressWarnings("deprecation")
    private void applySystemBarAppearance(String themeMode) {
        Window window = getWindow();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS
                    | WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION);
            window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
            systemNight = (getResources().getConfiguration().uiMode
                    & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
            boolean isNight = "dark".equals(themeMode) || (!"light".equals(themeMode) && systemNight);
            int surface = isNight ? DARK_SURFACE : LIGHT_SURFACE;
            window.setBackgroundDrawable(new ColorDrawable(surface));
            if (webView != null) webView.setBackgroundColor(surface);

            if (Build.VERSION.SDK_INT >= 30) {
                // The solid canvas and matching icon appearance provide contrast
                // even in three-button navigation, without a separate gray scrim.
                window.setStatusBarContrastEnforced(false);
                window.setNavigationBarContrastEnforced(false);
                window.setStatusBarColor(Color.TRANSPARENT);
                window.setNavigationBarColor(Color.TRANSPARENT);
                WindowInsetsController controller = window.getInsetsController();
                if (controller != null) {
                    int lightMask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                            | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                    controller.setSystemBarsAppearance(isNight ? 0 : lightMask, lightMask);
                }
            } else {
                // Dark icons arrived separately for status (23) and navigation (26).
                window.setStatusBarColor(Build.VERSION.SDK_INT < 23 ? DARK_SURFACE : surface);
                window.setNavigationBarColor(Build.VERSION.SDK_INT < 26 ? DARK_SURFACE : surface);
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    int flags = window.getDecorView().getSystemUiVisibility();
                    int lightMask = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        lightMask |= View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
                    }
                    window.getDecorView().setSystemUiVisibility(isNight ? flags & ~lightMask : flags | lightMask);
                }
            }
        }
    }

    private SharedPreferences prefs() {
        return getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    @JavascriptInterface
    public void setModalOpen(final boolean open) {
        this.hasOpenModal = open;
        runOnUiThread(new SyncBackCallbackTask(this, open));
    }

    @JavascriptInterface
    public String getSafeAreaInsets() {
        return "{\"top\":" + safeTopDp + ",\"bottom\":" + safeBottomDp
                + ",\"left\":" + safeLeftDp + ",\"right\":" + safeRightDp
                + ",\"ime\":" + imeBottomDp + ",\"night\":" + systemNight + "}";
    }

    @JavascriptInterface
    public synchronized String loadStore() {
        if (isActivityDestroyed) return "";
        // A reloaded WebView may only retire recovery drafts against committed data.
        if (storage != null) return lastPersistedStoreJson;
        try {
            SQLiteDatabase db = getDb();
            SecureStorage opened = new SecureStorage(db, prefs(), new LocalCipher.AndroidKeys(this));
            String data = opened.open();
            lastPersistedStoreJson = data;
            storeLoadStatus = data.isEmpty() ? "empty" : (opened.recovered() ? "recovered" : "ok");
            storage = opened;
            return data;
        } catch (Exception | OutOfMemoryError e) {
            // Do not expose a parse exception: its message can contain a complete token or library.
            Log.w("PromptPanel", "Protected storage unavailable: " + e.getClass().getSimpleName());
            storeLoadStatus = "locked";
            return "";
        }
    }

    @JavascriptInterface
    public String getStoreLoadStatus() {
        return storeLoadStatus;
    }

    @JavascriptInterface
    public boolean usesPrivateFileKey() {
        return storage != null && storage.usesPrivateFile();
    }

    @JavascriptInterface
    public synchronized String readQuarantinedStore() {
        if (storage == null) return "";
        try {
            String copy = storage.recoveryCopy();
            return copy == null ? "" : copy;
        } catch (Exception | OutOfMemoryError unavailable) {
            return "";
        }
    }

    @JavascriptInterface
    public void clearQuarantinedStore() {
        // The page requests this only after receiving the merge commit receipt.
        final String merged = lastPersistedStoreJson;
        if (storage == null || merged == null || merged.isEmpty() || isActivityDestroyed) return;
        dbWriteExecutor.execute(new ClearRecoveryCopyTask(this, merged));
    }

    @JavascriptInterface
    public String loadDraft(String key) {
        if (storage == null || isActivityDestroyed) return null;
        try {
            return storage.readDraft(key);
        } catch (Exception | OutOfMemoryError unavailable) {
            return null;
        }
    }

    @JavascriptInterface
    public boolean saveDraft(String key, String json, String expected) {
        if (storage == null || isActivityDestroyed) return false;
        try {
            storage.saveDraft(key, json, expected);
            return true;
        } catch (Exception | OutOfMemoryError unavailable) {
            return false;
        }
    }

    // One bounded in-memory transfer. Missing, repeated, or out-of-order
    // fragments never reach the database or generate a success receipt.
    @JavascriptInterface
    public boolean saveStorePart(String part, String ticket, int offset, int total) {
        if (storage == null || part == null || part.isEmpty() || ticket == null || ticket.isEmpty()
                || total <= 0 || total > 16 * 1024 * 1024 || offset < 0 || offset > total - part.length()) return false;
        synchronized (storeWriteLock) {
            if (isActivityDestroyed) return false;
            try {
                if (offset == 0) {
                    storeParts = new StringBuilder(total);
                    partsTicket = ticket;
                    partsLength = total;
                }
                if (storeParts == null || !ticket.equals(partsTicket)
                        || partsLength != total || storeParts.length() != offset) return false;
                storeParts.append(part);
                if (storeParts.length() < total) return true;
                String json = storeParts.toString();
                storeParts = null;
                return saveStoreWithAck(json, ticket);
            } catch (OutOfMemoryError unavailable) {
                storeParts = null;
                return false;
            }
        }
    }

    @JavascriptInterface
    public boolean saveStoreWithAck(String json, String ticket) {
        if (storage == null || json == null || json.isEmpty() || ticket == null || ticket.isEmpty()) return false;
        synchronized (storeWriteLock) {
            if (isActivityDestroyed) return false;
            storeParts = null;
            partsTicket = null;
            // Each snapshot contains all preceding changes. Coalesce the receipt
            // with its snapshot so the page never confirms a newer, unwritten edit.
            pendingStoreJson = json;
            pendingStoreTicket = ticket;
            if (!isStoreWriteScheduled) {
                isStoreWriteScheduled = true;
                dbWriteExecutor.execute(new DrainStoreWritesTask(this));
            }
        }
        return true;
    }

    void drainPendingStoreWrites() {
        while (true) {
            final String nextJson;
            final String ticket;
            synchronized (storeWriteLock) {
                if (pendingStoreJson == null) {
                    isStoreWriteScheduled = false;
                    return;
                }
                nextJson = pendingStoreJson;
                ticket = pendingStoreTicket;
                pendingStoreJson = null;
                pendingStoreTicket = null;
            }
            boolean committed = false;
            try {
                synchronized (MainActivity.this) {
                    writeSqliteStore(nextJson);
                }
                committed = true;
            } catch (Exception | OutOfMemoryError e) {
                // A large record can exceed the app heap on older phones.
                // Leave the last commit and draft intact and release the waiter.
                Log.w("PromptPanel", "Protected write failed: " + e.getClass().getSimpleName());
            }
            runOnUiThread(new EvalJsTask(this, "if(window.__onStoreWrite)window.__onStoreWrite("
                    + JSONObject.quote(ticket) + "," + committed + ");"));
        }
    }

    private void flushPendingStoreSync() {
        boolean hasPending;
        synchronized (storeWriteLock) {
            hasPending = pendingStoreJson != null || isStoreWriteScheduled;
        }
        if (!hasPending) {
            return;
        }
        final CountDownLatch latch = new CountDownLatch(1);
        try {
            dbWriteExecutor.execute(new FlushLatchTask(this, latch));
            latch.await(1500, TimeUnit.MILLISECONDS);
        } catch (Exception ignored) {
        }
    }

    @JavascriptInterface
    public String getEndpoint() {
        return storage == null ? "" : storage.config().endpoint;
    }

    @JavascriptInterface
    public String getApiKey() {
        return storage == null ? "" : storage.config().token;
    }

    @JavascriptInterface
    public boolean getAutoSync() {
        return storage != null && prefs().getBoolean(KEY_AUTO_SYNC, false);
    }

    @JavascriptInterface
    public String getSyncTargetId() {
        return storage == null ? "" : storage.config().target;
    }

    @JavascriptInterface
    public synchronized boolean saveSettings(String endpoint, String apiKey) {
        if (storage == null || isActivityDestroyed) return false;
        try {
            storage.saveConfig(endpoint == null ? "" : endpoint.trim(), apiKey == null ? "" : apiKey.trim());
            return true;
        } catch (Exception e) {
            Log.w("PromptPanel", "Protected settings write failed: " + e.getClass().getSimpleName());
            return false;
        }
    }

    @JavascriptInterface
    public void setAutoSync(boolean enabled) {
        if (storage == null) return;
        prefs().edit().putBoolean(KEY_AUTO_SYNC, enabled).apply();
    }

    @JavascriptInterface
    public boolean getAutoUpdate() {
        return prefs().getBoolean(KEY_AUTO_UPDATE, false);
    }

    @JavascriptInterface
    public void setAutoUpdate(boolean enabled) {
        prefs().edit().putBoolean(KEY_AUTO_UPDATE, enabled).apply();
    }

    private String getAppVersionName() {
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            if (pi.versionName != null && !pi.versionName.isEmpty()) {
                return pi.versionName;
            }
        } catch (Exception ignored) {
        }
        return "0.0.0";
    }

    private int getAppVersionCode() {
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            return Build.VERSION.SDK_INT >= 28 ? (int) pi.getLongVersionCode() : pi.versionCode;
        } catch (Exception ignored) {
            return 0;
        }
    }

    @JavascriptInterface
    public String getAppVersionInfo() {
        return getAppVersionName() + "+" + getAppVersionCode();
    }

    @JavascriptInterface
    public void checkAppUpdate(boolean manual, boolean autoDownload) {
        if (isUpdateCheckRunning) {
            return;
        }
        isUpdateCheckRunning = true;
        int code = getAppVersionCode();
        String name = getAppVersionName();
        Thread worker = new Thread(new UpdateDownloadTask(
                this,
                getEndpoint(),
                code,
                name,
                manual,
                autoDownload
        ));
        worker.setDaemon(true);
        worker.start();
    }

    void deliverUpdateResultToWebView(String payloadJson, boolean markFinished) {
        if (markFinished) {
            isUpdateCheckRunning = false;
        }
        if (webView != null && payloadJson != null) {
            String quoted = JSONObject.quote(payloadJson);
            webView.evaluateJavascript(
                    "if(window.__onUpdateCheckResult)window.__onUpdateCheckResult(" + quoted + ");",
                    null
            );
        }
    }

    @JavascriptInterface
    public String installDownloadedUpdate() {
        try {
            File stagedFile = UpdateApkProvider.getStagedApkFile(this);
            if (!stagedFile.exists() || stagedFile.length() < 100000L) {
                return "MISSING_APK";
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    && !getPackageManager().canRequestPackageInstalls()) {
                pendingInstallAfterUnknownSources = true;
                Intent permIntent = new Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:" + getPackageName())
                );
                permIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(permIntent);
                return "NEED_INSTALL_PERMISSION";
            }
            Intent installIntent = new Intent(Intent.ACTION_VIEW);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                Uri apkUri = Uri.parse("content://" + UpdateApkProvider.AUTHORITY + "/PromptPanel-latest.apk");
                installIntent.setDataAndType(apkUri, "application/vnd.android.package-archive");
                installIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            } else {
                installIntent.setDataAndType(Uri.fromFile(stagedFile), "application/vnd.android.package-archive");
            }
            installIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(installIntent);
            return "LAUNCHED";
        } catch (Exception e) {
            return "ERROR:" + (e.getMessage() != null ? e.getMessage() : e.toString());
        }
    }

    @JavascriptInterface
    public String getThemeMode() {
        return prefs().getString(KEY_THEME, "system");
    }

    @JavascriptInterface
    public void setThemeMode(String mode) {
        String resolved = (mode != null && !mode.isEmpty()) ? mode : "system";
        this.pendingThemeMode = resolved;
        prefs().edit().putString(KEY_THEME, resolved).apply();
        runOnUiThread(this);
    }

    @JavascriptInterface
    public String getSortMode() {
        return prefs().getString(KEY_SORT_MODE, "uses");
    }

    @JavascriptInterface
    public void setSortMode(String mode) {
        prefs().edit().putString(KEY_SORT_MODE, mode != null ? mode : "uses").apply();
    }

    @JavascriptInterface
    public boolean copyText(final String label, final String text) {
        AtomicBoolean copied = new AtomicBoolean(false);
        CountDownLatch done = new CountDownLatch(1);
        runOnUiThread(new CopyTextTask(this, label, text, copied, done));
        try {
            return done.await(2, TimeUnit.SECONDS) && copied.get();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    boolean performCopyTextOnUi(String label, String text) {
        try {
            ClipboardManager clipboard = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            if (clipboard == null) {
                return false;
            }
            ClipData clip = ClipData.newPlainText(label != null ? label : "PromptPanel", text != null ? text : "");
            clipboard.setPrimaryClip(clip);
            return true;
        } catch (Exception e) { // e.g. TransactionTooLargeException for text above roughly 1 MB
            Log.w("PromptPanel", "Copy failed", e);
            return false;
        }
    }

    /** Lets the user pick a destination and writes the text there; the outcome arrives in __onExportResult. */
    @JavascriptInterface
    public void exportTextFile(final String fileName, final String text) {
        pendingExportText = text != null ? text : "";
        runOnUiThread(new StartExportTask(this, fileName));
    }

    void startExportOnUi(String fileName) {
        try {
            Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType("application/json");
            intent.putExtra(Intent.EXTRA_TITLE, fileName);
            startActivityForResult(intent, REQUEST_EXPORT_FILE);
        } catch (Exception e) {
            pendingExportText = null;
            reportExportResult("ERROR:" + e.getMessage());
        }
    }

    void writeExport(Uri target, String text) {
        try (OutputStream os = getContentResolver().openOutputStream(target, "w")) {
            if (os == null) {
                throw new IOException("无法打开目标文件");
            }
            os.write(text.getBytes(StandardCharsets.UTF_8));
            os.flush();
        } catch (Exception e) {
            reportExportResult("ERROR:" + e.getMessage());
            return;
        }
        reportExportResult("OK");
    }

    private void reportExportResult(String result) {
        runOnUiThread(new EvalJsTask(
                this,
                "if(window.__onExportResult)window.__onExportResult(" + JSONObject.quote(result) + ");"
        ));
    }

    @JavascriptInterface
    public boolean shareText(final String title, final String text) {
        if (text == null || text.isEmpty()) {
            return false;
        }
        runOnUiThread(new ShareTextTask(this, title, text));
        return true;
    }

    void performShareTextOnUi(String title, String text) {
        try {
            Intent sendIntent = new Intent(Intent.ACTION_SEND);
            sendIntent.setType("text/plain");
            sendIntent.putExtra(Intent.EXTRA_TEXT, text);
            if (title != null && !title.trim().isEmpty()) {
                sendIntent.putExtra(Intent.EXTRA_SUBJECT, title.trim());
            }
            String chooserTitle = (title != null && !title.trim().isEmpty()) ? title.trim() : "分享内容";
            Intent chooser = Intent.createChooser(sendIntent, chooserTitle);
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(chooser);
        } catch (Exception e) {
            Log.w("PromptPanel", "Share failed", e);
            evalJsOnUiThread("if(window.showToast)window.showToast('分享失败：内容过大或没有可用的应用');");
        }
    }

    @JavascriptInterface
    public String readClipboardText() {
        try {
            ClipboardManager clipboard = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            if (clipboard != null && clipboard.hasPrimaryClip()) {
                ClipData clip = clipboard.getPrimaryClip();
                if (clip != null && clip.getItemCount() > 0) {
                    CharSequence cs = clip.getItemAt(0).coerceToText(this);
                    return cs != null ? cs.toString() : "";
                }
            }
        } catch (Exception ignored) {
        }
        return "";
    }

    private static final byte[] HKDF_SALT_V2 = "PromptPanel-HKDF-Salt-v2".getBytes(StandardCharsets.UTF_8);
    private static final byte[] HKDF_INFO_AEAD_V2 = "promptpanel-v2-aes256gcm-key\u0001".getBytes(StandardCharsets.UTF_8);
    private static final byte[] WIRE_AAD_V2 = "promptpanel-aead-v2".getBytes(StandardCharsets.UTF_8);
    private final SecureRandom secureRandom = new SecureRandom();

    private synchronized byte[] deriveSyncAeadKey(String token) throws Exception {
        String clean = token != null ? token.trim() : "";
        if (!clean.isEmpty() && clean.equals(cachedDerivedToken) && cachedDerivedAeadKey != null) {
            return cachedDerivedAeadKey;
        }
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(HKDF_SALT_V2, "HmacSHA256"));
        byte[] prk = mac.doFinal(clean.getBytes(StandardCharsets.UTF_8));
        mac.init(new SecretKeySpec(prk, "HmacSHA256"));
        byte[] derived = mac.doFinal(HKDF_INFO_AEAD_V2);
        cachedDerivedToken = clean;
        cachedDerivedAeadKey = derived;
        return derived;
    }

    static String translateNetworkException(Exception e) {
        if (e == null) {
            return "未知网络错误";
        }
        if (e instanceof MalformedURLException) {
            return "同步服务地址格式无效，请检查 http:// 或 https:// 地址";
        }
        if (e instanceof UnknownHostException) {
            return "无法解析服务器域名，请检查网络或同步地址是否正确";
        }
        if (e instanceof SocketTimeoutException) {
            return "连接同步服务器超时，请检查网络状况或服务是否在线";
        }
        if (e instanceof ConnectException) {
            return "连接被拒绝，请确认同步服务已启动且端口正确";
        }
        if (e instanceof SSLException) {
            return "HTTPS 安全连接校验失败，请检查证书或协议配置";
        }
        if (e instanceof IllegalArgumentException) {
            String msg = e.getMessage();
            if (msg != null && !msg.isEmpty()) {
                return msg;
            }
            return "请求参数或加密数据包格式无效";
        }
        if (e instanceof IOException) {
            String msg = e.getMessage();
            return "网络通信中断" + (msg != null && !msg.isEmpty() ? "：" + msg : "，请检查网络连接");
        }
        return e.getMessage() != null ? e.getMessage() : e.toString();
    }

    private String sealSyncEnvelope(String plainJson, String token) throws Exception {
        if (token == null || token.trim().length() < 12 || plainJson == null || plainJson.isEmpty()) {
            return plainJson;
        }
        byte[] aeadKey = deriveSyncAeadKey(token);
        ByteArrayOutputStream baos = new ByteArrayOutputStream();
        try (OutputStreamWriter writer = new OutputStreamWriter(new GZIPOutputStream(baos), StandardCharsets.UTF_8)) {
            writer.write(plainJson);
        }
        byte[] compressed = baos.toByteArray();

        byte[] nonce = new byte[12];
        secureRandom.nextBytes(nonce);

        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(aeadKey, "AES"), new GCMParameterSpec(128, nonce));
        cipher.updateAAD(WIRE_AAD_V2);
        byte[] ctAndTag = cipher.doFinal(compressed);

        byte[] combined = new byte[nonce.length + ctAndTag.length];
        System.arraycopy(nonce, 0, combined, 0, nonce.length);
        System.arraycopy(ctAndTag, 0, combined, nonce.length, ctAndTag.length);

        JSONObject wrapper = new JSONObject();
        wrapper.put("cipher", "aes-256-gcm+gzip");
        wrapper.put("v", 2);
        wrapper.put("data", Base64.encodeToString(combined, Base64.NO_WRAP));
        return wrapper.toString();
    }

    private String openSyncEnvelopeIfNeeded(String rawResponse, String token) throws Exception {
        if (rawResponse == null || rawResponse.isEmpty() || !rawResponse.contains("\"cipher\"")) {
            return rawResponse;
        }
        JSONObject obj = new JSONObject(rawResponse);
        String cipherName = obj.optString("cipher", "");
        if (!cipherName.startsWith("aes-256-gcm")) {
            return rawResponse;
        }
        String b64Data = obj.optString("data", "");
        if (b64Data.isEmpty() || token == null || token.trim().length() < 12) {
            throw new IllegalArgumentException("加密同步包缺少有效密钥或数据");
        }
        byte[] combined = Base64.decode(b64Data, Base64.DEFAULT);
        if (combined.length < 28) {
            throw new IllegalArgumentException("加密同步包密文长度异常");
        }
        byte[] aeadKey = deriveSyncAeadKey(token);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(aeadKey, "AES"), new GCMParameterSpec(128, combined, 0, 12));
        cipher.updateAAD(WIRE_AAD_V2);
        byte[] decrypted = cipher.doFinal(combined, 12, combined.length - 12);

        if ("aes-256-gcm+gzip".equals(cipherName)
                || (decrypted.length >= 2 && (decrypted[0] & 0xFF) == 0x1F && (decrypted[1] & 0xFF) == 0x8B)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            try (GZIPInputStream gzis = new GZIPInputStream(new ByteArrayInputStream(decrypted))) {
                byte[] buf = new byte[16384];
                int n;
                int total = 0;
                while ((n = gzis.read(buf)) > 0) {
                    total += n;
                    if (total > 16 * 1024 * 1024) {
                        throw new IllegalArgumentException("解压体积超出安全上限");
                    }
                    out.write(buf, 0, n);
                }
            }
            return out.toString("UTF-8");
        }
        return new String(decrypted, StandardCharsets.UTF_8);
    }

    static boolean isAllowedRemoteUrl(URL url) {
        if (url == null) return false;
        String proto = url.getProtocol() != null ? url.getProtocol().toLowerCase(Locale.US) : "";
        String host = url.getHost() != null ? url.getHost().toLowerCase(Locale.US) : "";
        if (host.startsWith("[") && host.endsWith("]")) {
            host = host.substring(1, host.length() - 1);
        }
        if (host.isEmpty()) return false;
        if ("https".equals(proto)) return true;
        if ("http".equals(proto)) {
            return "localhost".equals(host)
                    || "127.0.0.1".equals(host)
                    || "::1".equals(host)
                    || "10.0.2.2".equals(host);
        }
        return false;
    }

    @JavascriptInterface
    public void httpRequestAsync(
            final String reqId,
            final String method,
            final String url,
            final String headersJson,
            final String body
    ) {
        if (isActivityDestroyed) {
            return;
        }
        httpExecutor.execute(new HttpAsyncTask(this, reqId, method, url, headersJson, body));
    }

    void executeHttpAsync(String reqId, String method, String url, String headersJson, String body) {
        String bearerToken = "";
        JSONObject extraHeaders = null;
        if (headersJson != null && !headersJson.trim().isEmpty()) {
            String trimmed = headersJson.trim();
            if (trimmed.startsWith("{")) {
                try {
                    extraHeaders = new JSONObject(trimmed);
                    String auth = extraHeaders.optString("Authorization", "");
                    if (auth.isEmpty()) {
                        auth = extraHeaders.optString("authorization", "");
                    }
                    if (auth.regionMatches(true, 0, "Bearer ", 0, 7)) {
                        bearerToken = auth.substring(7).trim();
                    } else if (!auth.isEmpty()) {
                        bearerToken = auth.trim();
                    }
                } catch (Exception ignored) {
                }
            } else {
                bearerToken = trimmed;
            }
        }

        HttpAttemptResult response;
        try {
            response = executeHttpWithRetry(method, url, bearerToken, extraHeaders, body);
        } catch (OutOfMemoryError insufficientMemory) {
            // A POST may already have reached the server. Require reconciliation.
            response = new HttpAttemptResult(0, "本机内存不足，同步结果未确认，请稍后重试", false);
        }
        runOnUiThread(new DeliverHttpResult(this, reqId, response));
    }

    // Read a response exactly once, without copying the entire library into
    // both a quoted JSON string and another escaped JavaScript source string.
    @JavascriptInterface
    public String takeHttpResponse(String reqId) {
        return reqId == null ? null : httpResponses.remove(reqId);
    }

    @JavascriptInterface
    public String httpRequest(String method, String urlStr, String bearerToken, String bodyJson) {
        HttpAttemptResult result = executeHttpWithRetry(method, urlStr, bearerToken, null, bodyJson);
        return result.code + "\n" + result.body;
    }

    private static boolean isRetryableStatus(int code) {
        return code == 429 || code == 502 || code == 503 || code == 504;
    }

    private HttpAttemptResult executeHttpWithRetry(
            String method,
            String urlStr,
            String bearerToken,
            JSONObject extraHeaders,
            String bodyJson
    ) {
        for (int attempt = 0; attempt < 2; attempt++) {
            HttpAttemptResult res = executeHttpOnce(method, urlStr, bearerToken, extraHeaders, bodyJson);
            if (attempt == 0 && res.retryable) {
                try {
                    Thread.sleep(450L + secureRandom.nextInt(300));
                } catch (InterruptedException ie) {
                    Thread.currentThread().interrupt();
                    return res;
                }
                continue;
            }
            return res;
        }
        return new HttpAttemptResult(0, "未知网络错误", false);
    }

    private static final class HttpAttemptResult {
        final int code;
        final String body;
        final boolean retryable;

        HttpAttemptResult(int code, String body, boolean retryable) {
            this.code = code;
            this.body = body;
            this.retryable = retryable;
        }
    }

    private HttpAttemptResult executeHttpOnce(
            String method,
            String urlStr,
            String bearerToken,
            JSONObject extraHeaders,
            String bodyJson
    ) {
        if (urlStr == null || urlStr.trim().isEmpty()) {
            return new HttpAttemptResult(400, "请先填写同步服务地址", false);
        }
        HttpURLConnection conn = null;
        try {
            URL currentUrl = new URL(urlStr.trim());
            String initialProtocol = currentUrl.getProtocol() != null
                    ? currentUrl.getProtocol().toLowerCase(Locale.US)
                    : "";
            if (!"https".equals(initialProtocol) && !"http".equals(initialProtocol)) {
                return new HttpAttemptResult(400, "不支持的协议：" + initialProtocol, false);
            }
            if (!isAllowedRemoteUrl(currentUrl)) {
                return new HttpAttemptResult(400, "为保护同步数据与 Token 安全，远程同步仅允许 https:// 地址（仅本机调试允许 localhost / 127.0.0.1）", false);
            }

            String cleanToken = bearerToken != null ? bearerToken.trim() : "";
            boolean useWireCipher = cleanToken.length() >= 12
                    && !urlStr.endsWith("/health");
            String wireBody = (useWireCipher && "POST".equalsIgnoreCase(method) && bodyJson != null && !bodyJson.isEmpty())
                    ? sealSyncEnvelope(bodyJson, cleanToken)
                    : bodyJson;

            // Follow up to 2 safe redirects (never allow HTTPS -> HTTP protocol downgrade)
            int redirects = 0;
            while (redirects <= 2) {
                conn = (HttpURLConnection) currentUrl.openConnection();
                conn.setInstanceFollowRedirects(false);
                conn.setRequestMethod(method);
                conn.setConnectTimeout(8000);
                conn.setReadTimeout(15000);
                conn.setUseCaches(false);
                conn.setRequestProperty("Accept", "application/json");
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                conn.setRequestProperty("User-Agent", "PromptPanel-Android/" + getAppVersionName());
                if (extraHeaders != null) {
                    Iterator<String> keys = extraHeaders.keys();
                    while (keys.hasNext()) {
                        String k = keys.next();
                        if (k == null || k.equalsIgnoreCase("Authorization") || k.equalsIgnoreCase("Host")) {
                            continue;
                        }
                        String v = extraHeaders.optString(k, "");
                        if (!v.isEmpty()) {
                            conn.setRequestProperty(k, v);
                        }
                    }
                }
                if (!cleanToken.isEmpty()) {
                    conn.setRequestProperty("Authorization", "Bearer " + cleanToken);
                }
                if (useWireCipher) {
                    conn.setRequestProperty("X-PromptPanel-Cipher", "aes-256-gcm+gzip");
                }
                if ("POST".equalsIgnoreCase(method) && wireBody != null) {
                    conn.setDoOutput(true);
                    byte[] payload = wireBody.getBytes(StandardCharsets.UTF_8);
                    conn.setFixedLengthStreamingMode(payload.length);
                    try (OutputStream os = conn.getOutputStream()) {
                        os.write(payload);
                        os.flush();
                    }
                }

                int code = conn.getResponseCode();
                if (code == 301 || code == 302 || code == 307 || code == 308) {
                    String location = conn.getHeaderField("Location");
                    conn.disconnect();
                    conn = null;
                    if (location == null || location.isEmpty()) {
                        return new HttpAttemptResult(code, "重定向缺少目标地址", false);
                    }
                    URL nextUrl = new URL(currentUrl, location);
                    String nextProto = nextUrl.getProtocol() != null
                            ? nextUrl.getProtocol().toLowerCase(Locale.US)
                            : "";
                    if (!cleanToken.isEmpty() && !currentUrl.getHost().equalsIgnoreCase(nextUrl.getHost())) {
                        return new HttpAttemptResult(400, "已拦截跨域名重定向，避免把访问令牌发送给其他服务器", false);
                    }
                    if (("https".equals(initialProtocol) && !"https".equals(nextProto))
                            || !isAllowedRemoteUrl(nextUrl)) {
                        return new HttpAttemptResult(400, "已拦截不安全的协议降级或明文 HTTP 重定向", false);
                    }
                    currentUrl = nextUrl;
                    redirects++;
                    continue;
                }

                InputStream is = (code >= 200 && code < 400) ? conn.getInputStream() : conn.getErrorStream();
                StringBuilder sb = new StringBuilder();
                if (is != null) {
                    try (BufferedReader reader = new BufferedReader(new InputStreamReader(is, StandardCharsets.UTF_8))) {
                        char[] buf = new char[8192];
                        int n;
                        int totalChars = 0;
                        while ((n = reader.read(buf)) > 0) {
                            totalChars += n;
                            if (totalChars > 16 * 1024 * 1024) {
                                throw new IllegalArgumentException("响应数据体积超出安全上限");
                            }
                            sb.append(buf, 0, n);
                        }
                    }
                }
                String rawResp = sb.toString().trim();
                // 409 carries the encrypted server state that the client merges before retrying.
                if (((code >= 200 && code < 300) || code == 409) && useWireCipher && !rawResp.isEmpty()) {
                    rawResp = openSyncEnvelopeIfNeeded(rawResp, cleanToken);
                }
                return new HttpAttemptResult(code, rawResp, isRetryableStatus(code));
            }
            return new HttpAttemptResult(400, "重定向次数过多", false);
        } catch (SocketTimeoutException ste) {
            return new HttpAttemptResult(0, translateNetworkException(ste), true);
        } catch (Exception e) {
            return new HttpAttemptResult(0, translateNetworkException(e), false);
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    private static final class PruneUpdatesTask implements Runnable {
        private final MainActivity activity;
        private final long versionCode;

        PruneUpdatesTask(MainActivity activity, long versionCode) {
            this.activity = activity;
            this.versionCode = versionCode;
        }

        @Override
        public void run() {
            UpdateApkProvider.pruneStagedApks(activity, versionCode);
        }
    }

    private static final class BackInvokedHandler implements OnBackInvokedCallback {
        private final MainActivity activity;

        BackInvokedHandler(MainActivity activity) {
            this.activity = activity;
        }

        @Override
        public void onBackInvoked() {
            activity.evalJsOnUiThread("if(window.__handleBackPress)window.__handleBackPress();");
        }
    }

    private static final class InsetsApplyListener implements View.OnApplyWindowInsetsListener {
        private final MainActivity activity;

        InsetsApplyListener(MainActivity activity) {
            this.activity = activity;
        }

        @Override
        public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
            activity.handleInsetsChanged(insets);
            return WindowInsets.CONSUMED;
        }
    }

    private static final class EvalJsTask implements Runnable {
        private final MainActivity activity;
        private final String js;

        EvalJsTask(MainActivity activity, String js) {
            this.activity = activity;
            this.js = js;
        }

        @Override
        public void run() {
            activity.evalJsOnUiThread(js);
        }
    }

    private static final class SyncBackCallbackTask implements Runnable {
        private final MainActivity activity;
        private final boolean open;

        SyncBackCallbackTask(MainActivity activity, boolean open) {
            this.activity = activity;
            this.open = open;
        }

        @Override
        public void run() {
            activity.syncBackInvokedCallback(open);
        }
    }

    private static final class PrepareStorageTask implements Runnable {
        private final MainActivity activity;
        PrepareStorageTask(MainActivity activity) { this.activity = activity; }
        @Override public void run() { activity.loadStore(); }
    }

    private static final class CloseStorageTask implements Runnable {
        private final MainActivity activity;
        CloseStorageTask(MainActivity activity) { this.activity = activity; }
        @Override public void run() {
            synchronized (activity) {
                SQLiteDatabase db = activity.sqliteDb;
                if (db != null && db.isOpen()) db.close();
            }
        }
    }

    private static final class ClearRecoveryCopyTask implements Runnable {
        private final MainActivity activity;
        private final String merged;

        ClearRecoveryCopyTask(MainActivity activity, String merged) {
            this.activity = activity;
            this.merged = merged;
        }

        @Override
        public void run() {
            synchronized (activity) {
                if (activity.isActivityDestroyed || !merged.equals(activity.lastPersistedStoreJson)) return;
                try {
                    activity.getDb().delete("kv_store", "k = ?", new String[]{SecureStorage.RECOVERY});
                } catch (Exception e) {
                    Log.w("PromptPanel", "Recovery copy retained for next launch", e);
                }
            }
        }
    }

    private static final class DrainStoreWritesTask implements Runnable {
        private final MainActivity activity;

        DrainStoreWritesTask(MainActivity activity) {
            this.activity = activity;
        }

        @Override
        public void run() {
            activity.drainPendingStoreWrites();
        }
    }

    private static final class FlushLatchTask implements Runnable {
        private final MainActivity activity;
        private final CountDownLatch latch;

        FlushLatchTask(MainActivity activity, CountDownLatch latch) {
            this.activity = activity;
            this.latch = latch;
        }

        @Override
        public void run() {
            activity.drainPendingStoreWrites();
            latch.countDown();
        }
    }

    private static final class CopyTextTask implements Runnable {
        private final MainActivity activity;
        private final String label;
        private final String text;
        private final AtomicBoolean copied;
        private final CountDownLatch done;

        CopyTextTask(MainActivity activity, String label, String text, AtomicBoolean copied, CountDownLatch done) {
            this.activity = activity;
            this.label = label;
            this.text = text;
            this.copied = copied;
            this.done = done;
        }

        @Override
        public void run() {
            try {
                copied.set(activity.performCopyTextOnUi(label, text));
            } finally {
                done.countDown();
            }
        }
    }

    private static final class StartExportTask implements Runnable {
        private final MainActivity activity;
        private final String fileName;

        StartExportTask(MainActivity activity, String fileName) {
            this.activity = activity;
            this.fileName = fileName;
        }

        @Override
        public void run() {
            activity.startExportOnUi(fileName);
        }
    }

    private static final class WriteExportTask implements Runnable {
        private final MainActivity activity;
        private final Uri target;
        private final String text;

        WriteExportTask(MainActivity activity, Uri target, String text) {
            this.activity = activity;
            this.target = target;
            this.text = text;
        }

        @Override
        public void run() {
            activity.writeExport(target, text);
        }
    }

    private static final class ShareTextTask implements Runnable {
        private final MainActivity activity;
        private final String title;
        private final String text;

        ShareTextTask(MainActivity activity, String title, String text) {
            this.activity = activity;
            this.title = title;
            this.text = text;
        }

        @Override
        public void run() {
            activity.performShareTextOnUi(title, text);
        }
    }

    private static final class DeliverHttpResult implements Runnable, ValueCallback<String> {
        private final MainActivity activity;
        private final String reqId;
        private HttpAttemptResult response;

        DeliverHttpResult(MainActivity activity, String reqId, HttpAttemptResult response) {
            this.activity = activity;
            this.reqId = reqId;
            this.response = response;
        }

        @Override public void run() {
            if (activity.isActivityDestroyed || activity.webView == null || reqId == null) return;
            String id = JSONObject.quote(reqId);
            String script = "if(window.__resolveNativeHttp) window.__resolveNativeHttp({reqId:" + id
                    + ", status:" + response.code + ", body:AndroidBridge.takeHttpResponse(" + id + ")});";
            activity.httpResponses.put(reqId, response.body);
            response = null;
            activity.webView.evaluateJavascript(script, this);
        }

        @Override public void onReceiveValue(String unused) {
            // A page reload can drop a callback before the bridge reads it.
            activity.httpResponses.remove(reqId);
        }
    }

    private static final class HttpAsyncTask implements Runnable {
        private final MainActivity activity;
        private final String reqId;
        private final String method;
        private final String url;
        private final String headersJson;
        private final String body;

        HttpAsyncTask(MainActivity activity, String reqId, String method, String url, String headersJson, String body) {
            this.activity = activity;
            this.reqId = reqId;
            this.method = method;
            this.url = url;
            this.headersJson = headersJson;
            this.body = body;
        }

        @Override
        public void run() {
            activity.executeHttpAsync(reqId, method, url, headersJson, body);
        }
    }
}
