package com.promptpanel.mobile;

import android.content.ContentValues;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;

import org.json.JSONObject;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/** The library, its recovery copies and sync credentials share one SQLite commit boundary. */
final class SecureStorage {
    static final String STORE = "envelope_v2";
    static final String RECOVERY = "envelope_v2_unreadable";
    static final String CONFIG = "sync_config_v2";
    static final String PREVIOUS_STORE = "previous_preferences_library";
    static final String PREVIOUS_CONFIG = "previous_preferences_config";
    static final String PREVIOUS_TOKEN = "previous_plaintext_config";
    static final String LEGACY_STORE = "promptpanel_mobile_store_v2";
    static final String ENDPOINT = "promptpanel_cloud_endpoint";
    static final String TOKEN = "promptpanel_cloud_api_key";
    static final String ENCODED = "promptpanel_cloud_api_key_enc_v1";
    static final String TARGET = "promptpanel_sync_target_id";
    private static final String LIBRARY = "library";
    private static final int CHUNK_CHARS = 128 * 1024;

    private final SQLiteDatabase db;
    private final SharedPreferences prefs;
    private final LocalCipher.Keys keys;
    private LocalCipher cipher;
    private volatile Config config;
    private boolean recovered;

    // SQLite may roll back automatically on disk-full. Preserve the first failure even if
    // endTransaction also reports that the transaction has already ended.
    private static final class Transaction implements AutoCloseable {
        private final SQLiteDatabase db;
        Transaction(SQLiteDatabase db) {
            this.db = db;
            db.beginTransactionNonExclusive();
        }
        void commit() { db.setTransactionSuccessful(); }
        @Override public void close() { db.endTransaction(); }
    }

    static final class Config {
        final String endpoint;
        final String token;
        final String target;

        Config(String endpoint, String token, String target) {
            this.endpoint = endpoint;
            this.token = token;
            this.target = target;
        }

        String json() throws Exception {
            return new JSONObject().put("endpoint", endpoint).put("apiKey", token).put("target", target).toString();
        }

        static Config parse(String text) throws Exception {
            JSONObject obj = new JSONObject(text);
            return new Config(obj.getString("endpoint"), obj.getString("apiKey"), obj.getString("target"));
        }
    }

    SecureStorage(SQLiteDatabase db, SharedPreferences prefs, LocalCipher.Keys keys) {
        this.db = db;
        this.prefs = prefs;
        this.keys = keys;
    }

    static void prepare(SQLiteDatabase db) {
        db.enableWriteAheadLogging();
        db.execSQL("PRAGMA synchronous=FULL");
        try (Cursor result = db.rawQuery("PRAGMA secure_delete=ON", null)) {
            result.moveToFirst();
        }
        db.execSQL("CREATE TABLE IF NOT EXISTS kv_store ("
                + "k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at INTEGER NOT NULL)");
        db.execSQL("CREATE TABLE IF NOT EXISTS store_snapshots ("
                + "id INTEGER PRIMARY KEY AUTOINCREMENT, payload TEXT NOT NULL, created_at INTEGER NOT NULL)");
    }

    Config config() { return config; }
    boolean recovered() { return recovered; }
    boolean usesPrivateFile() { return cipher.usesPrivateFile(); }

    // Serialize a second Activity starting during rotation with the preference cleanup step.
    String open() throws Exception {
        synchronized (SecureStorage.class) {
            return migrate();
        }
    }

    private String migrate() throws Exception {
        String previous = prefs.getString(LEGACY_STORE, "");
        String encoded = prefs.getString(ENCODED, "");
        String plain = prefs.getString(TOKEN, "");
        String endpoint = prefs.getString(ENDPOINT, "");
        String target = prefs.getString(TARGET, "initial");
        boolean hasPrefs = prefs.contains(ENCODED) || prefs.contains(TOKEN)
                || prefs.contains(ENDPOINT) || prefs.contains(TARGET);
        boolean cleanup = hasPrefs || prefs.contains(LEGACY_STORE);
        String primary;
        Config active;
        boolean rewrite;
        try (Transaction tx = new Transaction(db)) {
            boolean needsDevice = (!encoded.isEmpty() && !encoded.startsWith("fb:"))
                    || previous.startsWith("v1:");
            boolean needsLocal = false;
            boolean hasLegacy = false;
            try (Cursor c = db.rawQuery("SELECT substr(v,1,5) FROM kv_store UNION ALL "
                    + "SELECT substr(payload,1,5) FROM store_snapshots", null)) {
                while (c.moveToNext()) {
                    String header = c.getString(0);
                    needsDevice |= header.startsWith("v1:") || header.equals(LocalCipher.DEVICE);
                    needsLocal |= header.equals(LocalCipher.PRIVATE_FILE);
                    hasLegacy |= !header.equals(LocalCipher.DEVICE) && !header.equals(LocalCipher.PRIVATE_FILE);
                }
            }
            cipher = LocalCipher.open(keys, needsDevice, needsLocal);
            rewrite = hasLegacy || (needsLocal && !cipher.usesPrivateFile());
            primary = upgrade(STORE, null);
            if (rewrite) {
                upgrade(RECOVERY, null);
                upgrade(PREVIOUS_STORE, null);
                upgrade(PREVIOUS_CONFIG, null);
                upgrade(PREVIOUS_TOKEN, null);
            }
            String storedConfig = upgrade(CONFIG, null);

            // Do not decrypt five complete libraries on every launch or rotate backups during migration.
            if (rewrite || primary == null) {
                List<String> ids = new ArrayList<>();
                try (Cursor rows = db.rawQuery("SELECT id FROM store_snapshots ORDER BY id DESC", null)) {
                    while (rows.moveToNext()) ids.add(rows.getString(0));
                }
                for (String id : ids) {
                    String snapshot = upgrade(STORE, id);
                    if (primary == null && snapshot != null) {
                        primary = snapshot;
                        recovered = true;
                        putVerified(STORE, primary);
                        if (!rewrite) break;
                    }
                }
            }

            if (!previous.isEmpty()) {
                String library = cipher.decodeLegacy(previous, false);
                checkLibrary(library);
                if (primary == null) {
                    putVerified(STORE, library);
                    primary = library;
                } else if (!primary.equals(library)) {
                    preserve(PREVIOUS_STORE, library);
                }
            }
            if (primary == null) {
                String copy = recoveryCopy();
                if (copy != null) {
                    checkLibrary(copy);
                    putVerified(STORE, copy);
                    primary = copy;
                    recovered = true;
                }
            }
            String token = encoded.isEmpty() ? plain : cipher.decodeLegacy(encoded, true);
            Config old = new Config(endpoint, token, target);
            if (storedConfig == null) {
                active = old;
                putVerified(CONFIG, active.json());
            } else {
                active = Config.parse(storedConfig);
                if (hasPrefs && !active.json().equals(old.json())) preserve(PREVIOUS_CONFIG, old.json());
            }
            if (!plain.isEmpty() && !token.equals(plain)) {
                preserve(PREVIOUS_TOKEN, new Config(endpoint, plain, target).json());
            }
            cipher.verifyPrivateKey(keys);
            tx.commit();
        }

        if (rewrite && db.isWriteAheadLoggingEnabled()) {
            // Best effort on older SQLite versions. A busy reader can defer WAL truncation.
            try (Cursor checkpoint = db.rawQuery("PRAGMA wal_checkpoint(TRUNCATE)", null)) {
                checkpoint.moveToFirst();
            } catch (android.database.sqlite.SQLiteException ignored) {
                // The verified transaction is already committed.
            }
        }
        if (cleanup) {
            // SQLite commits before any old preference is retired. A crash in this gap is idempotent.
            if (!active.json().equals(read(CONFIG)) || (primary != null && !primary.equals(read(STORE)))) {
                throw new IOException("Migration verification failed");
            }
            if (!prefs.edit().remove(LEGACY_STORE).remove(ENDPOINT).remove(TOKEN)
                    .remove(ENCODED).remove(TARGET).commit()) {
                throw new IOException("Preference migration pending");
            }
        }
        config = active;
        return primary == null ? "" : primary;
    }

    private static String purpose(String key) {
        return STORE.equals(key) || RECOVERY.equals(key) || PREVIOUS_STORE.equals(key) ? LIBRARY : key;
    }

    private static void checkLibrary(String text) throws Exception {
        JSONObject root = new JSONObject(text);
        root.getJSONArray("projects");
        root.getJSONArray("entries");
        if (root.has("versions")) root.getJSONArray("versions");
    }

    private String upgrade(String key, String snapshotId) throws Exception {
        String raw = readRaw(key, snapshotId);
        if (raw == null) return null;
        String purpose = purpose(key);
        boolean library = LIBRARY.equals(purpose);
        String value;
        if (raw.startsWith("v2:")) {
            value = cipher.openValue(purpose, raw);
        } else if (library) {
            value = cipher.decodeLegacy(raw, false);
        } else {
            throw new IOException("Unknown protected setting");
        }
        if (library) checkLibrary(value);
        else Config.parse(value);
        if (!cipher.isCurrent(raw)) {
            ContentValues change = new ContentValues();
            change.put(snapshotId == null ? "v" : "payload", cipher.seal(purpose, value));
            int rows = snapshotId == null
                    ? db.update("kv_store", change, "k=?", new String[]{key})
                    : db.update("store_snapshots", change, "id=?", new String[]{snapshotId});
            if (rows != 1 || !value.equals(cipher.openValue(purpose, readRaw(key, snapshotId)))) {
                throw new IOException("Encrypted row verification failed");
            }
        }
        return value;
    }

    // A conflicting legacy value must not be allowed to displace either an active or archived value.
    private void preserve(String key, String value) throws Exception {
        String existing = read(key);
        if (existing == null) putVerified(key, value);
        else if (!existing.equals(value)) throw new IOException("Conflicting legacy copies retained");
    }

    private void putVerified(String key, String value) throws Exception {
        ContentValues row = new ContentValues();
        row.put("k", key);
        row.put("v", cipher.seal(purpose(key), value));
        row.put("updated_at", System.currentTimeMillis());
        if (db.insertWithOnConflict("kv_store", null, row, SQLiteDatabase.CONFLICT_REPLACE) == -1
                || !value.equals(read(key))) {
            throw new IOException("Encrypted write verification failed");
        }
    }

    private String read(String key) throws Exception {
        String raw = readRaw(key, null);
        return raw == null ? null : cipher.openValue(purpose(key), raw);
    }

    String recoveryCopy() throws Exception {
        return read(RECOVERY);
    }

    private void checkWriter() throws Exception {
        // An older Activity may outlive promotion to the device key. It cannot downgrade the store.
        try (Cursor row = db.rawQuery("SELECT substr(v,1,5) FROM kv_store WHERE k=?", new String[]{CONFIG})) {
            if (!row.moveToFirst() || !cipher.isCurrent(row.getString(0))) throw new IOException("Stale writer");
        }
        cipher.verifyPrivateKey(keys);
    }

    void saveLibrary(String safeJson, long now, boolean takeSnapshot) throws Exception {
        String toPersist = sealLibrary(safeJson);

        try (Transaction tx = new Transaction(db)) {
            checkWriter();
            ContentValues values = new ContentValues();
            values.put("k", STORE);
            values.put("v", toPersist);
            values.put("updated_at", now);
            if (db.insertWithOnConflict("kv_store", null, values, SQLiteDatabase.CONFLICT_REPLACE) == -1) {
                throw new IllegalStateException("Unable to save the local library");
            }

            if (takeSnapshot) {
                ContentValues snap = new ContentValues();
                snap.put("payload", toPersist);
                snap.put("created_at", now);
                db.insertOrThrow("store_snapshots", null, snap);
                db.execSQL(
                        "DELETE FROM store_snapshots WHERE id NOT IN ("
                                + "SELECT id FROM store_snapshots ORDER BY id DESC LIMIT 5)"
                );
            }
            tx.commit();
        }
    }

    private String sealLibrary(String value) throws Exception {
        if (value == null || value.isEmpty()) throw new IOException("Empty library");
        return cipher.seal(LIBRARY, value);
    }

    void saveConfig(String endpoint, String token) throws Exception {
        Config old = config;
        Config next = old.endpoint.equals(endpoint) && old.token.equals(token)
                ? old : new Config(endpoint, token, UUID.randomUUID().toString());
        try (Transaction tx = new Transaction(db)) {
            checkWriter();
            if (!old.json().equals(read(CONFIG))) throw new IOException("Stale configuration");
            if (next != old) putVerified(CONFIG, next.json());
            tx.commit();
        }
        config = next;
    }

    // Read slices instead of pulling an entire library through one CursorWindow.
    private String readRaw(String key, String snapshotId) throws IOException {
        String col = snapshotId == null ? "v" : "payload";
        String from = snapshotId == null ? " FROM kv_store WHERE k=?" : " FROM store_snapshots WHERE id=?";
        String[] args = {snapshotId == null ? key : snapshotId};
        long length;
        try (Cursor c = db.rawQuery("SELECT length(" + col + ")" + from, args)) {
            if (!c.moveToFirst()) return null;
            length = c.getLong(0);
        }
        StringBuilder result = new StringBuilder((int) Math.min(length, CHUNK_CHARS));
        for (long start = 1; start <= length; start += CHUNK_CHARS) {
            String query = "SELECT substr(" + col + "," + start + "," + CHUNK_CHARS + ")" + from;
            try (Cursor c = db.rawQuery(query, args)) {
                if (!c.moveToFirst()) throw new IOException("Record disappeared during read");
                result.append(c.getString(0));
            }
        }
        return result.toString();
    }
}
