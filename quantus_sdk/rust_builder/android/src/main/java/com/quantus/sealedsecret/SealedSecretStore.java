package com.quantus.sealedsecret;

import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.security.keystore.KeyPermanentlyInvalidatedException;
import android.security.keystore.KeyProperties;
import android.security.keystore.KeyProtection;
import android.util.AtomicFile;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.biometric.BiometricManager;
import androidx.biometric.BiometricManager.Authenticators;
import androidx.biometric.BiometricPrompt;
import androidx.fragment.app.FragmentActivity;
import androidx.lifecycle.Lifecycle;
import androidx.lifecycle.LifecycleEventObserver;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.Key;
import java.security.KeyStore;
import java.security.KeyStoreException;
import java.security.ProviderException;
import java.security.SecureRandom;
import java.security.UnrecoverableKeyException;
import java.util.Arrays;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.BlockingQueue;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * The Android half of the Rust {@code sealed_secret} module.
 *
 * <p>A secret is encrypted under a fresh AES-256-GCM key, and that key is imported into the Android Keystore
 * (StrongBox where supported, with TEE fallback) for decryption only, requiring fresh OS user presence for every
 * operation (biometrics or screen lock on Android 11+; strong biometrics on Android 7–10). The ciphertext lives in a
 * no-backup file.
 */
@Keep
public final class SealedSecretStore {
    private static final String TAG = "SealedSecretStore";
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String TRANSFORMATION = "AES/GCM/NoPadding";
    private static final int IV_BYTES = 12;
    private static final int TAG_BITS = 128;

    private static final int AVAILABLE = 0, STORED = 1, STORE = 2, READ = 3, DELETE = 4;
    private static final int OK = 0, CANCELLED = 1, NOT_RECOGNISED = 2, MISSING = 3, UNAVAILABLE = 4, PLATFORM = 5;

    private static final SealedSecretStore INSTANCE = new SealedSecretStore();

    static {
        System.loadLibrary("rust_lib_quantus_wallet");
    }

    private static final class Refusal extends Exception {
        final int status;

        Refusal(int status, String detail) {
            super(detail);
            this.status = status;
        }
    }

    private static final class PendingPrompt {
        final FragmentActivity activity;
        final BlockingQueue<Object> answer;

        PendingPrompt(FragmentActivity activity, BlockingQueue<Object> answer) {
            this.activity = activity;
            this.answer = answer;
        }
    }

    private volatile Context context;
    private volatile FragmentActivity activity;
    private volatile PendingPrompt pending;

    private SealedSecretStore() {}

    /** Connects the Rust half and binds prompts to {@code activity}. Call before {@code super.onCreate}. */
    public static void bind(FragmentActivity activity) {
        INSTANCE.context = activity.getApplicationContext();
        INSTANCE.activity = activity;
        PendingPrompt waiting = INSTANCE.pending;
        if (waiting != null && waiting.activity != activity) {
            waiting.answer.offer(new Refusal(CANCELLED, "A new activity replaced the prompt"));
        }
        activity.getLifecycle().addObserver((LifecycleEventObserver) (owner, event) -> {
            if (event == Lifecycle.Event.ON_DESTROY) INSTANCE.unbind(activity);
        });
        INSTANCE.attach();
    }

    private native void attach();

    private void unbind(FragmentActivity closed) {
        if (activity == closed) activity = null;
        PendingPrompt waiting = pending;
        if (waiting != null && waiting.activity == closed) {
            waiting.answer.offer(new Refusal(CANCELLED, "An activity closed under the prompt"));
        }
    }

    private byte[] call(int operation, String slot, String prompt, byte[] secret) {
        try {
            return reply(OK, run(operation, slot, prompt, secret));
        } catch (Refusal refusal) {
            return failure(refusal.status, refusal.getMessage());
        } catch (Exception e) {
            Log.e(TAG, "Sealed secret operation " + operation + " failed", e);
            return failure(PLATFORM, e.toString());
        }
    }

    private byte[] run(int operation, String slot, String prompt, byte[] secret) throws Exception {
        switch (operation) {
            case AVAILABLE:
                return new byte[] {(byte) canAuthenticate()};
            case STORED:
                return new byte[] {(byte) (stored(slot) ? 1 : 0)};
            case STORE:
                store(slot, secret);
                return new byte[0];
            case READ:
                return read(slot, prompt);
            case DELETE:
                delete(slot);
                return new byte[0];
            default:
                throw new IllegalArgumentException("Unknown operation " + operation);
        }
    }

    private static byte[] reply(int status, byte[] payload) {
        byte[] reply = new byte[payload.length + 1];
        reply[0] = (byte) status;
        System.arraycopy(payload, 0, reply, 1, payload.length);
        Arrays.fill(payload, (byte) 0);
        return reply;
    }

    private static byte[] failure(int status, String detail) {
        return reply(status, detail.getBytes(StandardCharsets.UTF_8));
    }

    private static int allowedAuthenticators() {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
                ? Authenticators.BIOMETRIC_STRONG | Authenticators.DEVICE_CREDENTIAL
                : Authenticators.BIOMETRIC_STRONG;
    }

    private int canAuthenticate() {
        return BiometricManager.from(context).canAuthenticate(allowedAuthenticators());
    }

    private static String alias(String slot) {
        return "sealed_secret." + slot;
    }

    private AtomicFile file(String slot) {
        if (!slot.matches("[a-z0-9_]+")) throw new IllegalArgumentException("Not a slot name: " + slot);
        return new AtomicFile(new File(new File(context.getNoBackupFilesDir(), "sealed_secret"), slot));
    }

    private byte[] sealed(String slot) throws IOException {
        try {
            return file(slot).readFully();
        } catch (FileNotFoundException e) {
            return null;
        }
    }

    private static KeyStore keyStore() throws Exception {
        KeyStore keyStore = KeyStore.getInstance(KEYSTORE);
        keyStore.load(null);
        return keyStore;
    }

    private Cipher opener(String slot, byte[] sealed) throws Exception {
        try {
            Key key = keyStore().getKey(alias(slot), null);
            if (key != null && sealed.length > IV_BYTES) {
                Cipher cipher = Cipher.getInstance(TRANSFORMATION);
                cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(TAG_BITS, sealed, 0, IV_BYTES));
                return cipher;
            }
        } catch (KeyPermanentlyInvalidatedException | UnrecoverableKeyException e) {
            Log.w(TAG, "The key of slot " + slot + " was invalidated", e);
        }
        delete(slot);
        throw new Refusal(MISSING, "The Keystore no longer holds the key of this slot");
    }

    private boolean stored(String slot) throws Exception {
        byte[] sealed = sealed(slot);
        if (sealed == null) return false;
        try {
            opener(slot, sealed);
            return true;
        } catch (Refusal emptied) {
            return false;
        }
    }

    /** Raw AES key that exposes its backing array so {@code Arrays.fill} wipes what the cipher and Keystore saw. */
    private static final class SealingKey implements SecretKey {
        private final byte[] key;

        SealingKey(byte[] key) {
            this.key = key;
        }

        @Override
        public String getAlgorithm() {
            return KeyProperties.KEY_ALGORITHM_AES;
        }

        @Override
        public String getFormat() {
            return "RAW";
        }

        @Override
        public byte[] getEncoded() {
            return key;
        }
    }

    private void store(String slot, byte[] secret) throws Exception {
        delete(slot);
        byte[] key = new byte[32];
        byte[] sealed = new byte[IV_BYTES + secret.length + TAG_BITS / 8];
        SecureRandom random = new SecureRandom();
        random.nextBytes(key);
        random.nextBytes(sealed);
        try {
            SecretKey aes = new SealingKey(key);
            Cipher cipher = Cipher.getInstance(TRANSFORMATION);
            cipher.init(Cipher.ENCRYPT_MODE, aes, new GCMParameterSpec(TAG_BITS, sealed, 0, IV_BYTES));
            cipher.doFinal(secret, 0, secret.length, sealed, IV_BYTES);
            importKey(alias(slot), aes);
        } finally {
            Arrays.fill(key, (byte) 0);
        }
        AtomicFile file = file(slot);
        FileOutputStream stream = file.startWrite();
        try {
            stream.write(sealed);
            file.finishWrite(stream);
        } catch (IOException e) {
            file.failWrite(stream);
            throw e;
        }
    }

    private void importKey(String alias, SecretKey aes) throws Exception {
        KeyStore store = keyStore();
        KeyStore.SecretKeyEntry entry = new KeyStore.SecretKeyEntry(aes);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                && context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)) {
            try {
                store.setEntry(alias, entry, protection(true));
                return;
            } catch (ProviderException | KeyStoreException e) {
                Log.w(TAG, "StrongBox rejected sealing key; falling back to TEE Keystore", e);
            }
        }
        store.setEntry(alias, entry, protection(false));
    }

    private KeyProtection protection(boolean strongBox) {
        KeyProtection.Builder builder = new KeyProtection.Builder(KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setUserAuthenticationRequired(true);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                    0, KeyProperties.AUTH_BIOMETRIC_STRONG | KeyProperties.AUTH_DEVICE_CREDENTIAL);
        }
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setIsStrongBoxBacked(true);
        }
        return builder.build();
    }

    private byte[] read(String slot, String prompt) throws Exception {
        byte[] sealed = sealed(slot);
        if (sealed == null) throw new Refusal(MISSING, "Nothing is sealed in this slot");
        Cipher cipher = opener(slot, sealed);
        Cipher authed = authenticate(cipher, prompt);
        return authed.doFinal(sealed, IV_BYTES, sealed.length - IV_BYTES);
    }

    private synchronized Cipher authenticate(Cipher cipher, String title) throws Exception {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            throw new IllegalStateException("The main thread cannot wait for the prompt it draws");
        }
        FragmentActivity activity = this.activity;
        if (activity == null) throw new Refusal(UNAVAILABLE, "No activity to prompt over");
        int authenticators = allowedAuthenticators();
        BiometricPrompt.PromptInfo.Builder info = new BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setAllowedAuthenticators(authenticators);
        if ((authenticators & Authenticators.DEVICE_CREDENTIAL) == 0) {
            info.setNegativeButtonText(activity.getString(android.R.string.cancel));
        }
        BiometricPrompt.PromptInfo promptInfo = info.build();
        BlockingQueue<Object> answer = new ArrayBlockingQueue<>(1);
        PendingPrompt prompt = new PendingPrompt(activity, answer);
        this.pending = prompt;
        Handler mainHandler = new Handler(Looper.getMainLooper());
        try {
            mainHandler.post(() -> showWhenResumed(mainHandler, activity, cipher, promptInfo, answer));
            Object given = answer.take();
            if (given instanceof Exception) throw (Exception) given;
            return (Cipher) given;
        } finally {
            if (this.pending == prompt) this.pending = null;
        }
    }

    /**
     * Defers {@link BiometricPrompt} until {@code activity} is resumed with unsaved state so a preceding system
     * credential activity (such as legacy vault migration) cannot cause AndroidX to drop the prompt silently. The
     * observer removes itself before showing the prompt so the prompt's own pause/resume cycle can never loop.
     */
    private void showWhenResumed(
            Handler mainHandler,
            FragmentActivity activity,
            Cipher cipher,
            BiometricPrompt.PromptInfo promptInfo,
            BlockingQueue<Object> answer) {
        if (activity.isFinishing() || activity.isDestroyed() || this.activity != activity) {
            answer.offer(new Refusal(UNAVAILABLE, "No active activity to prompt over"));
            return;
        }
        if (activity.getLifecycle().getCurrentState().isAtLeast(Lifecycle.State.RESUMED)
                && !activity.getSupportFragmentManager().isStateSaved()) {
            showPrompt(activity, cipher, promptInfo, answer);
            return;
        }
        boolean[] dispatched = {false};
        Lifecycle lifecycle = activity.getLifecycle();
        lifecycle.addObserver(new LifecycleEventObserver() {
            @Override
            public void onStateChanged(androidx.lifecycle.LifecycleOwner owner, Lifecycle.Event event) {
                if (dispatched[0]) return;
                if (event == Lifecycle.Event.ON_RESUME) {
                    dispatched[0] = true;
                    lifecycle.removeObserver(this);
                    mainHandler.post(() -> {
                        if (activity.isFinishing()
                                || activity.isDestroyed()
                                || SealedSecretStore.this.activity != activity
                                || activity.getSupportFragmentManager().isStateSaved()) {
                            answer.offer(new Refusal(CANCELLED, "Activity was not ready for the prompt"));
                            return;
                        }
                        showPrompt(activity, cipher, promptInfo, answer);
                    });
                } else if (event == Lifecycle.Event.ON_DESTROY) {
                    dispatched[0] = true;
                    lifecycle.removeObserver(this);
                    answer.offer(new Refusal(CANCELLED, "An activity closed before the prompt could appear"));
                }
            }
        });
    }

    private static void showPrompt(
            FragmentActivity activity,
            Cipher cipher,
            BiometricPrompt.PromptInfo promptInfo,
            BlockingQueue<Object> answer) {
        try {
            new BiometricPrompt(activity, Runnable::run, new BiometricPrompt.AuthenticationCallback() {
                @Override
                public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult result) {
                    BiometricPrompt.CryptoObject authed = result.getCryptoObject();
                    Cipher unlocked = authed != null && authed.getCipher() != null ? authed.getCipher() : cipher;
                    answer.offer(unlocked);
                }

                @Override
                public void onAuthenticationError(int code, CharSequence message) {
                    answer.offer(new Refusal(status(code), "Prompt error " + code + ": " + message));
                }
            }).authenticate(promptInfo, new BiometricPrompt.CryptoObject(cipher));
        } catch (RuntimeException e) {
            answer.offer(e);
        }
    }

    private static int status(int promptError) {
        switch (promptError) {
            case BiometricPrompt.ERROR_USER_CANCELED:
            case BiometricPrompt.ERROR_NEGATIVE_BUTTON:
            case BiometricPrompt.ERROR_CANCELED:
            case BiometricPrompt.ERROR_TIMEOUT:
                return CANCELLED;
            case BiometricPrompt.ERROR_LOCKOUT:
            case BiometricPrompt.ERROR_LOCKOUT_PERMANENT:
                return NOT_RECOGNISED;
            case BiometricPrompt.ERROR_NO_BIOMETRICS:
            case BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL:
            case BiometricPrompt.ERROR_HW_NOT_PRESENT:
            case BiometricPrompt.ERROR_HW_UNAVAILABLE:
                return UNAVAILABLE;
            default:
                return PLATFORM;
        }
    }

    private void delete(String slot) throws Exception {
        keyStore().deleteEntry(alias(slot));
        file(slot).delete();
    }
}
