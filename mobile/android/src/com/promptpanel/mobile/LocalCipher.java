package com.promptpanel.mobile;

import android.content.Context;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.system.Os;
import android.system.OsConstants;
import android.util.Base64;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.Arrays;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** One write key per session. Existing ciphertext selects its own key, never a fallback key. */
final class LocalCipher {
    static final String DEVICE = "v2:k:";
    static final String PRIVATE_FILE = "v2:s:";
    private static final int RAW_CHUNK = 48 * 1024;
    private static final int TEXT_CHUNK = RAW_CHUNK / 3 * 4;
    static final String ALIAS = "promptpanel_sync_token_master_key_v1";
    static final String KEY_FILE = "promptpanel-local-v2.key";
    private static final String PROVIDER = "AndroidKeyStore";

    interface Keys {
        SecretKey device(boolean create) throws Exception;
        SecretKey local(boolean create) throws Exception;
    }

    static final class AndroidKeys implements Keys {
        private final Context context;

        AndroidKeys(Context context) {
            this.context = context;
        }

        public SecretKey device(boolean create) throws Exception {
            if (Build.VERSION.SDK_INT < 23) throw new GeneralSecurityException("No AES Keystore");
            return Api23.deviceKey(create);
        }

        public SecretKey local(boolean create) throws Exception {
            File dir = context.getNoBackupFilesDir();
            if (dir == null || !dir.isDirectory()) throw new IOException("No private key directory");
            File file = new File(dir, KEY_FILE);
            byte[] material = new byte[32];
            try {
                if (create && !file.exists()) {
                    publish(dir, file, material);
                }
                try (DataInputStream input = new DataInputStream(new FileInputStream(file))) {
                    input.readFully(material);
                    if (input.read() != -1) throw new IOException("Invalid private key length");
                }
                return new SecretKeySpec(material, "AES");
            } finally {
                Arrays.fill(material, (byte) 0);
            }
        }

        private static void publish(File dir, File file, byte[] material) throws Exception {
            try (RandomAccessFile guard = new RandomAccessFile(new File(dir, KEY_FILE + ".lock"), "rw");
                 FileLock lock = guard.getChannel().lock()) {
                if (file.exists()) return;
                new SecureRandom().nextBytes(material);
                File staged = new File(dir, KEY_FILE + ".new");
                try {
                    try (FileOutputStream out = new FileOutputStream(staged)) {
                        Os.chmod(staged.getPath(), 0600);
                        out.write(material);
                        out.getFD().sync();
                    }
                    Os.rename(staged.getPath(), file.getPath());
                    FileDescriptor directory = Os.open(dir.getPath(), OsConstants.O_RDONLY, 0);
                    try {
                        Os.fsync(directory);
                    } finally {
                        Os.close(directory);
                    }
                } finally {
                    staged.delete();
                }
            }
        }
    }

    // Keep API 23 types out of the verifier's path on Android 5.x.
    private static final class Api23 {
        static SecretKey deviceKey(boolean create) throws Exception {
            KeyStore store = KeyStore.getInstance(PROVIDER);
            store.load(null);
            if (store.containsAlias(ALIAS)) {
                KeyStore.Entry entry = store.getEntry(ALIAS, null);
                if (entry instanceof KeyStore.SecretKeyEntry) {
                    return ((KeyStore.SecretKeyEntry) entry).getSecretKey();
                }
                throw new GeneralSecurityException("Unexpected Keystore entry");
            }
            if (!create) throw new GeneralSecurityException("Existing device key unavailable");
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
            generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).build());
            return generator.generateKey();
        }
    }

    private final SecretKey device;
    private final SecretKey local;
    private final String prefix;

    private LocalCipher(SecretKey device, SecretKey local) {
        this.device = device;
        this.local = local;
        this.prefix = device == null ? PRIVATE_FILE : DEVICE;
    }

    static LocalCipher open(Keys keys, boolean needsDevice, boolean needsLocal) throws Exception {
        // Missing/inaccessible keys for existing records are errors. Never recreate them on read.
        SecretKey local = needsLocal ? keys.local(false) : null;
        if (needsLocal && local == null) throw new GeneralSecurityException("Private key unavailable");
        try {
            LocalCipher hardware = new LocalCipher(keys.device(!needsDevice), local);
            if (hardware.device == null) throw new GeneralSecurityException("Device key unavailable");
            hardware.probe();
            return hardware;
        } catch (Exception unavailable) {
            if (needsDevice) throw unavailable;
        }
        LocalCipher software = new LocalCipher(null, needsLocal ? local : keys.local(true));
        software.probe();
        return software;
    }

    private void probe() throws Exception {
        if (!"ready".equals(openValue("probe", seal("probe", "ready")))) {
            throw new GeneralSecurityException("Local encryption unavailable");
        }
    }

    boolean isCurrent(String value) {
        return value.startsWith(prefix);
    }

    boolean usesPrivateFile() {
        return device == null;
    }

    void verifyPrivateKey(Keys keys) throws Exception {
        if (usesPrivateFile() && !local.equals(keys.local(false))) {
            throw new GeneralSecurityException("Private storage key changed");
        }
    }

    private static byte[] aad(String prefix, String purpose) {
        return ("PromptPanel:" + prefix + purpose).getBytes(StandardCharsets.UTF_8);
    }

    String seal(String purpose, String plain) throws Exception {
        return new String(sealBytes(purpose, plain), StandardCharsets.US_ASCII);
    }

    // Preserve the v2 TEXT representation byte-for-byte. Android's
    // Base64.encodeToString followed by concatenation creates several full
    // copies of a library. Encode straight into the final ASCII record.
    byte[] sealBytes(String purpose, String plain) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        if (device != null) {
            cipher.init(Cipher.ENCRYPT_MODE, device);
        } else {
            // Some API 21 providers otherwise generate a 16-byte IV by default.
            byte[] nonce = new byte[12];
            new SecureRandom().nextBytes(nonce);
            cipher.init(Cipher.ENCRYPT_MODE, local, new GCMParameterSpec(128, nonce));
        }
        cipher.updateAAD(aad(prefix, purpose));
        byte[] iv = cipher.getIV();
        if (iv == null || iv.length != 12) throw new GeneralSecurityException("Invalid GCM nonce");
        byte[] body = cipher.doFinal(plain.getBytes(StandardCharsets.UTF_8));
        byte[] header = (prefix + encode(iv) + ":").getBytes(StandardCharsets.US_ASCII);
        byte[] record = Arrays.copyOf(header, header.length + 4 * ((body.length + 2) / 3));
        // All non-final chunks end on a three-byte boundary. There is one
        // GCM operation and one authentication tag for the entire record.
        for (int i = 0; i < body.length; i += RAW_CHUNK) {
            int size = Math.min(RAW_CHUNK, body.length - i);
            byte[] part = Base64.encode(body, i, size, Base64.NO_WRAP);
            System.arraycopy(part, 0, record, header.length + i / 3 * 4, part.length);
        }
        return record;
    }

    String openValue(String purpose, String value) throws Exception {
        boolean software = value.startsWith(PRIVATE_FILE);
        String scheme = software ? PRIVATE_FILE : value.startsWith(DEVICE) ? DEVICE : null;
        if (scheme == null) throw new GeneralSecurityException("Unknown ciphertext version");
        return decrypt(software ? local : device, value, scheme.length(), aad(scheme, purpose));
    }

    /** Historical formats are read-only. An unprefixed IV:ciphertext was valid only in the token field. */
    String decodeLegacy(String value, boolean token) throws Exception {
        if (value.startsWith("fb:")) return utf8(decode(value.substring(3)));
        if (value.startsWith("v1:")) return decrypt(device, value, 3, null);
        if (token) return decrypt(device, value, 0, null);
        if (value.trim().startsWith("{")) return value;
        throw new GeneralSecurityException("Unknown legacy format");
    }

    private static String decrypt(SecretKey key, String payload, int offset, byte[] aad) throws Exception {
        int split = payload.indexOf(':', offset);
        if (key == null || split <= offset) throw new GeneralSecurityException("Missing key or ciphertext");
        byte[] iv = decode(payload.substring(offset, split));
        byte[] body = decodeBody(payload, split + 1);
        if (iv.length != 12 || body.length < 16) throw new GeneralSecurityException("Invalid GCM record");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, iv));
        if (aad != null) cipher.updateAAD(aad);
        return utf8(cipher.doFinal(body));
    }

    private static String encode(byte[] bytes) {
        return Base64.encodeToString(bytes, Base64.NO_WRAP);
    }

    private static byte[] decodeBody(String record, int start) throws GeneralSecurityException {
        int length = record.length() - start;
        if (length <= TEXT_CHUNK) return decode(record.substring(start));
        if (length % 4 != 0) throw new GeneralSecurityException("Invalid stored encoding");
        int padding = record.endsWith("==") ? 2 : record.endsWith("=") ? 1 : 0;
        byte[] bytes = new byte[length / 4 * 3 - padding];
        for (int i = 0; i < length; i += TEXT_CHUNK) {
            int end = Math.min(i + TEXT_CHUNK, length);
            byte[] part = decode(record.substring(start + i, start + end));
            int expected = (end - i) / 4 * 3 - (end == length ? padding : 0);
            if (part.length != expected) throw new GeneralSecurityException("Invalid stored encoding");
            System.arraycopy(part, 0, bytes, i / 4 * 3, part.length);
        }
        return bytes;
    }

    private static byte[] decode(String text) throws GeneralSecurityException {
        byte[] bytes = Base64.decode(text, Base64.NO_WRAP);
        if (bytes.length == 0 || !encode(bytes).equals(text)) {
            throw new GeneralSecurityException("Invalid stored encoding");
        }
        return bytes;
    }

    private static String utf8(byte[] bytes) throws Exception {
        return StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
    }
}
