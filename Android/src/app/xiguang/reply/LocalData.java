package app.xiguang.reply;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class LocalData {
    static final class Message {
        final boolean user;
        String text;

        Message(boolean user, String text) {
            this.user = user;
            this.text = text;
        }
    }

    static final class Conversation {
        final String id;
        final List<Message> messages = new ArrayList<>();

        Conversation() {
            this(UUID.randomUUID().toString());
        }

        Conversation(String id) {
            this.id = id;
        }

        String title() {
            for (Message message : messages) {
                if (message.user) {
                    String first = message.text.trim().split("\\n", 2)[0];
                    int end = first.offsetByCodePoints(0, Math.min(32, first.codePointCount(0, first.length())));
                    return first.substring(0, end) + (end < first.length() ? "…" : "");
                }
            }
            return "新对话";
        }
    }

    private static final String KEY_ALIAS = "xiguang-api-key-v1";
    private final AtomicFile file;
    final SharedPreferences settings;

    LocalData(Context context) {
        file = new AtomicFile(new File(context.getFilesDir(), "conversations.json"));
        settings = context.getSharedPreferences("settings", Context.MODE_PRIVATE);
    }

    List<Conversation> load() throws Exception {
        List<Conversation> result = new ArrayList<>();
        if (!file.getBaseFile().exists()) return result;
        JSONArray records = new JSONArray(new String(file.readFully(), StandardCharsets.UTF_8));
        for (int index = 0; index < records.length(); index++) {
            JSONObject item = records.getJSONObject(index);
            Conversation chat = new Conversation(item.getString("id"));
            JSONArray messages = item.getJSONArray("messages");
            for (int row = 0; row < messages.length(); row++) {
                JSONObject message = messages.getJSONObject(row);
                chat.messages.add(new Message(message.getBoolean("user"), message.getString("text")));
            }
            result.add(chat);
        }
        return result;
    }

    void save(List<Conversation> conversations) throws Exception {
        JSONArray records = new JSONArray();
        for (Conversation chat : conversations) {
            if (chat.messages.isEmpty()) continue;
            JSONArray rows = new JSONArray();
            for (Message message : chat.messages) {
                rows.put(new JSONObject().put("user", message.user).put("text", message.text));
            }
            records.put(new JSONObject().put("id", chat.id).put("messages", rows));
        }
        FileOutputStream output = file.startWrite();
        try {
            output.write(records.toString().getBytes(StandardCharsets.UTF_8));
            file.finishWrite(output);
        } catch (Exception error) {
            file.failWrite(output);
            throw error;
        }
    }

    String apiKey() throws Exception {
        String encrypted = settings.getString("encrypted_key", null);
        if (encrypted == null) return "";
        byte[] iv = Base64.decode(settings.getString("key_iv", ""), Base64.NO_WRAP);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, secret(false), new GCMParameterSpec(128, iv));
        return new String(cipher.doFinal(Base64.decode(encrypted, Base64.NO_WRAP)), StandardCharsets.UTF_8);
    }

    void saveKey(String value) throws Exception {
        SharedPreferences.Editor editor = settings.edit();
        if (value.isEmpty()) {
            editor.remove("encrypted_key").remove("key_iv");
        } else {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, secret(true));
            editor.putString("encrypted_key",
                    Base64.encodeToString(cipher.doFinal(value.getBytes(StandardCharsets.UTF_8)), Base64.NO_WRAP));
            editor.putString("key_iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP));
        }
        if (!editor.commit()) throw new IllegalStateException("无法保存 API Key。");
    }

    private SecretKey secret(boolean create) throws Exception {
        KeyStore keys = KeyStore.getInstance("AndroidKeyStore");
        keys.load(null);
        SecretKey existing = (SecretKey) keys.getKey(KEY_ALIAS, null);
        if (existing != null) return existing;
        if (!create) throw new IllegalStateException("请重新保存 API Key。");
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return generator.generateKey();
    }
}
