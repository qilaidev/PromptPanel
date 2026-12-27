package com.promptpanel.mobile;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.os.Build;
import android.os.Bundle;
import android.util.Base64;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.util.UUID;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;

/** Synthetic fixtures in a disposable instrumentation-only application and Keystore namespace. */
public final class StorageTestRunner extends Instrumentation {
    private static final String HOST = "https://sync.example/v1/sync";
    private static final String SAMPLE = "{\"projects\":[],\"entries\":[],\"versions\":[],\"label\":\"原文🌐\"}";
    private String phase;
    private Context app;
    private LocalCipher.Keys platform;
    private LocalCipher.Keys localOnly;
    private int checks;
    private String stage;

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        phase = args.getString("phase");
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            app = getTargetContext();
            platform = new LocalCipher.AndroidKeys(app);
            localOnly = new UnavailableDevice(platform);
            if ("migrate".equals(phase)) {
                migration();
                rollback();
                fullDatabase();
                legacy();
                recordCompatibility();
                largeStore();
            } else {
                restart();
            }
            result.putString("stream", "PASS " + phase + " api=" + Build.VERSION.SDK_INT + " checks=" + checks + "\n");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            StringBuilder detail = new StringBuilder("FAIL " + stage + " " + error.getClass().getSimpleName());
            for (StackTraceElement frame : error.getStackTrace()) {
                if (frame.getClassName().startsWith("com.promptpanel.mobile")) detail.append("\n").append(frame);
            }
            result.putString("stream", detail.toString() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    static final class UnavailableDevice implements LocalCipher.Keys {
        final LocalCipher.Keys delegate;
        boolean denyFile;
        boolean attemptedCreation;

        UnavailableDevice(LocalCipher.Keys delegate) { this.delegate = delegate; }

        public SecretKey device(boolean create) throws Exception {
            attemptedCreation |= create;
            throw new GeneralSecurityException("Locked");
        }

        public SecretKey local(boolean create) throws Exception {
            if (denyFile) {
                attemptedCreation |= create;
                throw new GeneralSecurityException("Missing");
            }
            return delegate.local(create);
        }
    }

    private void check(boolean ok) {
        checks++;
        if (!ok) throw new AssertionError();
    }

    private SQLiteDatabase database(String name) {
        SQLiteDatabase db = app.openOrCreateDatabase(name + ".db", Context.MODE_PRIVATE, null);
        SecureStorage.prepare(db);
        return db;
    }

    private SharedPreferences prefs(String name) {
        return app.getSharedPreferences(name, Context.MODE_PRIVATE);
    }

    private static String base64(byte[] value) {
        return Base64.encodeToString(value, Base64.NO_WRAP);
    }

    private static String oldEncoding(String text) {
        return "fb:" + base64(text.getBytes(StandardCharsets.UTF_8));
    }

    private static String v1(SecretKey key, String value) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key);
        return "v1:" + base64(cipher.getIV()) + ":" + base64(cipher.doFinal(value.getBytes(StandardCharsets.UTF_8)));
    }

    private static String field(SQLiteDatabase db, String key) {
        try (Cursor c = db.rawQuery("SELECT v FROM kv_store WHERE k=?", new String[]{key})) {
            return c.moveToFirst() ? c.getString(0) : null;
        }
    }

    private static void seed(SQLiteDatabase db, String key, String value) {
        db.execSQL("INSERT INTO kv_store VALUES(?,?,7)", new Object[]{key, value});
    }

    private void blocked(SecureStorage storage) {
        boolean failed = false;
        try { storage.open(); } catch (Exception expected) { failed = true; }
        check(failed && storage.config() == null);
    }

    private void migration() throws Exception {
        stage = "Base64, plaintext, recovery, snapshot, conflict";
        SharedPreferences sp = prefs("upgrade");
        String token = UUID.randomUUID().toString();
        String older = UUID.randomUUID().toString();
        String previous = SAMPLE.replace("原文", "旧库");
        String recovered = SAMPLE.replace("原文", "待恢复");
        String backup = SAMPLE.replace("原文", "快照");
        try (SQLiteDatabase db = database("upgrade")) {
            seed(db, SecureStorage.STORE, oldEncoding(SAMPLE));
            seed(db, SecureStorage.RECOVERY, oldEncoding(recovered));
            db.execSQL("INSERT INTO store_snapshots VALUES(23,?,42)", new Object[]{backup});
            check(sp.edit().putString(SecureStorage.ENDPOINT, HOST).putString(SecureStorage.TARGET, "before")
                    .putString(SecureStorage.TOKEN, older).putString(SecureStorage.ENCODED, oldEncoding(token))
                    .putString(SecureStorage.LEGACY_STORE, previous).putBoolean("auto", true).commit());
            SecureStorage storage = new SecureStorage(db, sp, localOnly);
            check(SAMPLE.equals(storage.open()));
            check(storage.usesPrivateFile() && token.equals(storage.config().token));
            check(HOST.equals(storage.config().endpoint) && "before".equals(storage.config().target));
            check(recovered.equals(storage.recoveryCopy()));
            check(sp.getAll().size() == 1 && sp.getBoolean("auto", false));
            LocalCipher local = LocalCipher.open(localOnly, false, true);
            String raw = field(db, SecureStorage.STORE);
            check(raw.startsWith(LocalCipher.PRIVATE_FILE) && !raw.contains(oldEncoding(SAMPLE)));
            check(previous.equals(local.openValue("library", field(db, SecureStorage.PREVIOUS_STORE))));
            String other = local.openValue(SecureStorage.PREVIOUS_TOKEN, field(db, SecureStorage.PREVIOUS_TOKEN));
            check(older.equals(SecureStorage.Config.parse(other).token));
            try (Cursor c = db.rawQuery("SELECT payload FROM store_snapshots WHERE id=23 AND created_at=42", null)) {
                check(c.moveToFirst() && backup.equals(local.openValue("library", c.getString(0))));
            }
            boolean rejected = false;
            try { local.openValue(SecureStorage.CONFIG, raw); } catch (Exception expected) { rejected = true; }
            check(rejected);
            check(!raw.equals(local.seal("library", SAMPLE)));
            check(new File(app.getNoBackupFilesDir(), LocalCipher.KEY_FILE).length() == 32);

            stage = "retry after SQLite commit and before preference cleanup";
            check(sp.edit().putString(SecureStorage.ENDPOINT, HOST).putString(SecureStorage.TARGET, "before")
                    .putString(SecureStorage.ENCODED, oldEncoding(token)).commit());
            SecureStorage retry = new SecureStorage(db, sp, localOnly);
            check(SAMPLE.equals(retry.open()) && token.equals(retry.config().token));
            check(raw.equals(field(db, SecureStorage.STORE)) && !sp.contains(SecureStorage.ENCODED));

            stage = "key unavailable after opening the app";
            UnavailableDevice transientFailure = new UnavailableDevice(platform);
            SecureStorage writer = new SecureStorage(db, sp, transientFailure);
            check(SAMPLE.equals(writer.open()));
            transientFailure.denyFile = true;
            boolean refused = false;
            try { writer.saveLibrary(SAMPLE.replace("原文", "不可写"), 50, true); }
            catch (GeneralSecurityException expected) { refused = true; }
            check(refused && raw.equals(field(db, SecureStorage.STORE)));

            stage = "missing file cannot create a replacement or promote ciphertext";
            UnavailableDevice unavailable = new UnavailableDevice(platform);
            unavailable.denyFile = true;
            blocked(new SecureStorage(db, sp, unavailable));
            check(!unavailable.attemptedCreation && raw.equals(field(db, SecureStorage.STORE)));

            stage = "draft isolation, encryption and optimistic concurrency";
            String draft = "{\"text\":\"未发送的便签\"}";
            check(retry.readDraft(SecureStorage.JOT_DRAFT).isEmpty());
            retry.saveDraft(SecureStorage.JOT_DRAFT, draft, "");
            retry.saveDraft(SecureStorage.EDITOR_DRAFT, "{}", "");
            check(!field(db, SecureStorage.JOT_DRAFT).contains("未发送的便签"));
            check(draft.equals(retry.readDraft(SecureStorage.JOT_DRAFT)));
            boolean rejectedWrite = false;
            try { retry.saveDraft(SecureStorage.JOT_DRAFT, "{}", ""); }
            catch (java.io.IOException expected) { rejectedWrite = true; }
            check(rejectedWrite && draft.equals(retry.readDraft(SecureStorage.JOT_DRAFT)));
            rejectedWrite = false;
            try { retry.saveDraft(SecureStorage.CONFIG, "{}", ""); }
            catch (java.io.IOException expected) { rejectedWrite = true; }
            check(rejectedWrite && token.equals(retry.config().token));
            db.execSQL("CREATE TRIGGER fail_draft BEFORE INSERT ON kv_store WHEN NEW.k='promptpanel_jot_draft_v1' "
                    + "BEGIN SELECT RAISE(ABORT,'fixture'); END");
            rejectedWrite = false;
            try { retry.saveDraft(SecureStorage.JOT_DRAFT, "{}", draft); }
            catch (Exception expected) { rejectedWrite = true; }
            db.execSQL("DROP TRIGGER fail_draft");
            check(rejectedWrite && draft.equals(retry.readDraft(SecureStorage.JOT_DRAFT)));

            stage = "credential write rollback";
            String original = field(db, SecureStorage.CONFIG);
            db.execSQL("CREATE TRIGGER fail_config BEFORE INSERT ON kv_store WHEN NEW.k='sync_config_v2' "
                    + "BEGIN SELECT RAISE(ABORT,'fixture'); END");
            boolean failed = false;
            try { retry.saveConfig("https://other.example", UUID.randomUUID().toString()); }
            catch (Exception expected) { failed = true; }
            check(failed && original.equals(field(db, SecureStorage.CONFIG)));
            check(HOST.equals(retry.config().endpoint) && token.equals(retry.config().token));
            db.execSQL("DROP TRIGGER fail_config");
            retry.saveConfig(HOST, token);
            check(original.equals(field(db, SecureStorage.CONFIG)));
            // Persist only a digest of the random fixture for cross-process comparison.
            check(sp.edit().putString("expected", digest(token)).commit());
        }
    }

    private static String digest(String value) throws Exception {
        return base64(java.security.MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8)));
    }

    private void rollback() throws Exception {
        stage = "aborted migration leaves both source stores untouched";
        SharedPreferences sp = prefs("rollback");
        String token = UUID.randomUUID().toString();
        check(sp.edit().putString(SecureStorage.TOKEN, token).commit());
        try (SQLiteDatabase db = database("rollback")) {
            String before = oldEncoding(SAMPLE);
            seed(db, SecureStorage.STORE, before);
            db.execSQL("CREATE TRIGGER abort_migration BEFORE INSERT ON kv_store "
                    + "BEGIN SELECT RAISE(ABORT,'fixture'); END");
            blocked(new SecureStorage(db, sp, localOnly));
            check(before.equals(field(db, SecureStorage.STORE)));
            check(token.equals(sp.getString(SecureStorage.TOKEN, "")));
            db.execSQL("DROP TRIGGER abort_migration");
            SecureStorage retry = new SecureStorage(db, sp, localOnly);
            check(SAMPLE.equals(retry.open()) && token.equals(retry.config().token));
            check(!sp.contains(SecureStorage.TOKEN));
            String intact = field(db, SecureStorage.STORE);
            String broken = intact.substring(0, intact.length() - 6) + "AAAAAA";
            db.execSQL("UPDATE kv_store SET v=? WHERE k=?", new Object[]{broken, SecureStorage.STORE});
            blocked(new SecureStorage(db, sp, localOnly));
            check(broken.equals(field(db, SecureStorage.STORE)));
        }
        stage = "malformed legacy token";
        try (SQLiteDatabase db = database("malformed")) {
            SharedPreferences invalid = prefs("malformed");
            check(invalid.edit().putString(SecureStorage.ENCODED, "fb:***").putString(SecureStorage.TOKEN, token).commit());
            blocked(new SecureStorage(db, invalid, localOnly));
            check(token.equals(invalid.getString(SecureStorage.TOKEN, "")) && field(db, SecureStorage.CONFIG) == null);
        }
    }

    private void fullDatabase() throws Exception {
        stage = "SQLite page limit during migration";
        SharedPreferences sp = prefs("full");
        String legacyToken = UUID.randomUUID().toString();
        check(sp.edit().putString(SecureStorage.TOKEN, legacyToken).commit());
        try (SQLiteDatabase db = database("full")) {
            // max_page_count is connection-local. Force PRAGMA and writes onto the same handle.
            db.disableWriteAheadLogging();
            StringBuilder text = new StringBuilder();
            for (int i = 0; i < 200000; i++) text.append("a");
            String large = SAMPLE.replace("原文", text.toString());
            seed(db, SecureStorage.STORE, large);
            long oldLimit = db.getMaximumSize();
            try (Cursor c = db.rawQuery("PRAGMA page_count", null)) {
                c.moveToFirst();
                db.setMaximumSize(c.getLong(0) * db.getPageSize());
            }
            boolean full = false;
            try { new SecureStorage(db, sp, localOnly).open(); }
            catch (android.database.sqlite.SQLiteFullException expected) { full = true; }
            check(full);
            check(large.equals(field(db, SecureStorage.STORE)));
            check(legacyToken.equals(sp.getString(SecureStorage.TOKEN, "")));
            db.setMaximumSize(oldLimit);
            SecureStorage retry = new SecureStorage(db, sp, localOnly);
            check(large.equals(retry.open()) && legacyToken.equals(retry.config().token));
        }
    }

    private void legacy() throws Exception {
        stage = "sole recovery copy";
        try (SQLiteDatabase db = database("recovery")) {
            seed(db, SecureStorage.RECOVERY, oldEncoding(SAMPLE));
            SecureStorage only = new SecureStorage(db, prefs("recovery"), localOnly);
            check(SAMPLE.equals(only.open()) && only.recovered());
            check(SAMPLE.equals(only.recoveryCopy()));
        }
        stage = "preferences only";
        try (SQLiteDatabase db = database("prefs")) {
            SharedPreferences sp = prefs("prefs");
            String token = UUID.randomUUID().toString();
            check(sp.edit().putString(SecureStorage.LEGACY_STORE, SAMPLE).putString(SecureStorage.TOKEN, token).commit());
            SecureStorage storage = new SecureStorage(db, sp, platform);
            check(SAMPLE.equals(storage.open()) && token.equals(storage.config().token));
            check(sp.getAll().isEmpty());
            check(storage.usesPrivateFile() == (Build.VERSION.SDK_INT < 23));
        }
        if (Build.VERSION.SDK_INT < 23) return;
        stage = "v1 and unprefixed legacy token";
        try (SQLiteDatabase db = database("old")) {
            SecretKey key = platform.device(false);
            String token = UUID.randomUUID().toString();
            String raw = v1(key, SAMPLE);
            seed(db, SecureStorage.STORE, raw);
            SharedPreferences sp = prefs("old");
            check(sp.edit().putString(SecureStorage.ENCODED, v1(key, token).substring(3)).commit());
            UnavailableDevice unavailable = new UnavailableDevice(platform);
            blocked(new SecureStorage(db, sp, unavailable));
            check(!unavailable.attemptedCreation && raw.equals(field(db, SecureStorage.STORE)));
            SecureStorage storage = new SecureStorage(db, sp, platform);
            check(SAMPLE.equals(storage.open()) && token.equals(storage.config().token));
            check(field(db, SecureStorage.STORE).startsWith(LocalCipher.DEVICE));
        }
    }

    private void recordCompatibility() throws Exception {
        stage = "v2 record boundaries and legacy readers";
        LocalCipher local = LocalCipher.open(localOnly, false, true);
        // Includes the 16-byte GCM tag. Exercise padding on both sides of
        // the chunk boundary and compare with the original one-shot reader.
        StringBuilder plain = new StringBuilder("好🌐");
        for (int i = 7; i < 48 * 1024 - 17; i++) plain.append('a');
        for (int i = 0; i < 5; i++) {
            String value = plain.toString();
            String raw = local.seal("library", value);
            String body = raw.substring(raw.indexOf(':', LocalCipher.PRIVATE_FILE.length()) + 1);
            byte[] bytes = Base64.decode(body, Base64.NO_WRAP);
            check(bytes.length == 48 * 1024 - 1 + i && base64(bytes).equals(body));
            check(value.equals(local.openValue("library", raw)));
            plain.append('a');
        }
        stage = "malformed library remains untouched";
        int index = 0;
        for (String value : new String[]{"{\"entries\":[]}", "{\"projects\":[],\"entries\":{}}",
                SAMPLE.replace("\"versions\":[]", "\"versions\":null"), SAMPLE + "{}",
                "{\"projects\":[],\"entries\":[{\"id\":}]}"}) {
            String name = "malformed" + index++;
            try (SQLiteDatabase db = database(name)) {
                seed(db, SecureStorage.STORE, value);
                blocked(new SecureStorage(db, prefs(name), localOnly));
                check(value.equals(field(db, SecureStorage.STORE)));
            }
        }
    }

    private void largeStore() throws Exception {
        stage = "multi-window library and snapshot-only recovery";
        StringBuilder text = new StringBuilder();
        for (int i = 0; i < 420000; i++) text.append("好a");
        String large = SAMPLE.replace("原文", text.toString());
        try (SQLiteDatabase db = database("large")) {
            SharedPreferences sp = prefs("large");
            SecureStorage store = new SecureStorage(db, sp, localOnly);
            check(store.open().isEmpty());
            store.saveLibrary(large, 32, true);
            try (Cursor c = db.rawQuery("SELECT typeof(v),substr(v,1,5),typeof(payload),v=payload " +
                    "FROM kv_store CROSS JOIN store_snapshots WHERE k=?", new String[]{SecureStorage.STORE})) {
                check(c.moveToFirst() && "text".equals(c.getString(0)) && LocalCipher.PRIVATE_FILE.equals(c.getString(1)));
                check("text".equals(c.getString(2)) && c.getInt(3) == 1);
            }
            check(large.equals(new SecureStorage(db, sp, localOnly).open()));
            db.execSQL("DELETE FROM kv_store WHERE k=?", new Object[]{SecureStorage.STORE});
            SecureStorage restored = new SecureStorage(db, sp, localOnly);
            check(large.equals(restored.open()) && restored.recovered());
        }
    }

    private void restart() throws Exception {
        stage = "restart, promotion and downgrade protection";
        SharedPreferences sp = prefs("upgrade");
        try (SQLiteDatabase db = database("upgrade")) {
            SecureStorage earlier = new SecureStorage(db, sp, localOnly);
            check(SAMPLE.equals(earlier.open()));
            SecureStorage store = new SecureStorage(db, sp, platform);
            check(SAMPLE.equals(store.open()));
            check(digest(store.config().token).equals(sp.getString("expected", "")));
            check("before".equals(store.config().target));
            boolean legacy = Build.VERSION.SDK_INT < 23;
            check(store.usesPrivateFile() == legacy);
            String prefix = legacy ? LocalCipher.PRIVATE_FILE : LocalCipher.DEVICE;
            try (Cursor c = db.rawQuery("SELECT substr(v,1,5) FROM kv_store UNION ALL "
                    + "SELECT substr(payload,1,5) FROM store_snapshots", null)) {
                while (c.moveToNext()) check(prefix.equals(c.getString(0)));
            }
            check(store.readDraft(SecureStorage.JOT_DRAFT).contains("未发送的便签"));
            check("{}".equals(store.readDraft(SecureStorage.EDITOR_DRAFT)));
            String before = field(db, SecureStorage.CONFIG);
            if (!legacy) {
                boolean stale = false;
                try { earlier.saveLibrary(SAMPLE.replace("原文", "旧窗口"), 99, true); }
                catch (java.io.IOException expected) { stale = true; }
                check(stale && field(db, SecureStorage.STORE).startsWith(LocalCipher.DEVICE));
                stale = false;
                try { earlier.saveConfig(HOST, earlier.config().token); }
                catch (java.io.IOException expected) { stale = true; }
                check(stale && before.equals(field(db, SecureStorage.CONFIG)));
                UnavailableDevice unavailable = new UnavailableDevice(platform);
                blocked(new SecureStorage(db, sp, unavailable));
                check(!unavailable.attemptedCreation && before.equals(field(db, SecureStorage.CONFIG)));
            }
            String replacement = UUID.randomUUID().toString();
            store.saveConfig(HOST, replacement);
            check(!"before".equals(store.config().target));
            SecureStorage reopened = new SecureStorage(db, sp, platform);
            check(SAMPLE.equals(reopened.open()) && replacement.equals(reopened.config().token));
        }
    }
}
