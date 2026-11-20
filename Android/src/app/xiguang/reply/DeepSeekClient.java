package app.xiguang.reply;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

final class DeepSeekClient {
    private static final String ROOT = "https://api.deepseek.com";
    private final String key;

    DeepSeekClient(String key) {
        this.key = key;
    }

    static final class Request {
        private final Set<HttpURLConnection> connections = new HashSet<>();
        private boolean cancelled;

        synchronized void add(HttpURLConnection connection) throws IOException {
            check();
            connections.add(connection);
        }

        synchronized void remove(HttpURLConnection connection) {
            connections.remove(connection);
        }

        synchronized void check() throws IOException {
            if (cancelled) throw new IOException("已停止生成。");
        }

        void cancel() {
            Set<HttpURLConnection> pending;
            synchronized (this) {
                cancelled = true;
                pending = new HashSet<>(connections);
            }
            for (HttpURLConnection connection : pending) connection.disconnect();
        }

        synchronized boolean isCancelled() {
            return cancelled;
        }
    }

    interface Reply {
        void answer(String text);
        void reasoning(String text);
    }

    void stream(String model, String effort, JSONArray history, Request request, Reply listener) throws Exception {
        JSONObject payload = new JSONObject()
                .put("model", model)
                .put("messages", history)
                .put("stream", true)
                .put("thinking", new JSONObject().put("type", effort.equals("off") ? "disabled" : "enabled"));
        if (!effort.equals("off")) payload.put("reasoning_effort", effort);
        fetch("/chat/completions", payload, request, input -> {
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(input, StandardCharsets.UTF_8))) {
                readEvents(reader, request, listener);
            }
            return null;
        });
    }

    String balance(Request request) throws Exception {
        return fetch("/user/balance", null, request, input -> {
            JSONObject data = new JSONObject(readText(input));
            JSONArray rows = data.getJSONArray("balance_infos");
            StringBuilder result = new StringBuilder();
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.getJSONObject(i);
                if (i > 0) result.append("\n\n");
                result.append(row.getString("currency"))
                        .append("\n可用余额  ").append(row.getString("total_balance"))
                        .append("\n充值余额  ").append(row.getString("topped_up_balance"))
                        .append("\n赠金余额  ").append(row.getString("granted_balance"));
            }
            if (rows.length() == 0) result.append("DeepSeek 暂未返回余额明细。");
            if (!data.getBoolean("is_available")) result.append("\n当前余额不足以调用 API。");
            return result.toString();
        });
    }

    private static void readEvents(BufferedReader reader, Request request, Reply listener) throws Exception {
        boolean finished = false;
        String line;
        while ((line = reader.readLine()) != null) {
            request.check();
            if (!line.startsWith("data:")) continue;
            String event = line.substring(5).trim();
            if (event.equals("[DONE]")) {
                if (!finished) throw new IOException("回复结束时缺少完整的结果。");
                return;
            }
            if (event.isEmpty()) continue;
            JSONObject json = new JSONObject(event);
            if (json.has("error")) throw new IOException("DeepSeek 返回了生成错误。");
            JSONArray choices = json.optJSONArray("choices");
            if (choices == null || choices.length() == 0) continue;
            JSONObject choice = choices.getJSONObject(0);
            JSONObject delta = choice.optJSONObject("delta");
            if (delta != null) {
                if (!delta.isNull("reasoning_content")) listener.reasoning(delta.getString("reasoning_content"));
                if (!delta.isNull("content")) listener.answer(delta.getString("content"));
            }
            if (!choice.isNull("finish_reason")) {
                switch (choice.getString("finish_reason")) {
                    case "stop": finished = true; break;
                    case "length": throw new IOException("回复已达到模型输出上限。");
                    default: throw new IOException("DeepSeek 提前结束了回复。");
                }
            }
        }
        if (!finished) throw new IOException("连接中断，已收到的文字会保留。");
    }

    private interface BodyReader<T> {
        T read(InputStream input) throws Exception;
    }

    private <T> T fetch(String path, JSONObject payload, Request request, BodyReader<T> reader) throws Exception {
        HttpURLConnection connection = (HttpURLConnection) new URL(ROOT + path).openConnection();
        try {
            request.add(connection);
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(15000);
            connection.setReadTimeout(payload == null ? 20000 : 180000);
            connection.setRequestProperty("Authorization", "Bearer " + key);
            connection.setRequestProperty("Accept", payload == null ? "application/json" : "text/event-stream");
            if (payload != null) {
                connection.setRequestMethod("POST");
                connection.setDoOutput(true);
                connection.setRequestProperty("Content-Type", "application/json");
                byte[] body = payload.toString().getBytes(StandardCharsets.UTF_8);
                connection.setFixedLengthStreamingMode(body.length);
                try (OutputStream output = connection.getOutputStream()) {
                    output.write(body);
                }
            }
            int status = connection.getResponseCode();
            if (status < 200 || status >= 300) throw new IOException(errorMessage(status));
            try (InputStream input = connection.getInputStream()) {
                return reader.read(input);
            }
        } finally {
            request.remove(connection);
            connection.disconnect();
        }
    }

    private static String readText(InputStream input) throws IOException {
        StringBuilder result = new StringBuilder();
        char[] chars = new char[2048];
        try (InputStreamReader reader = new InputStreamReader(input, StandardCharsets.UTF_8)) {
            int count;
            while ((count = reader.read(chars)) >= 0) {
                if (result.length() + count > 65536) throw new IOException("DeepSeek 返回的余额数据过长。");
                result.append(chars, 0, count);
            }
        }
        return result.toString();
    }

    private static String errorMessage(int status) {
        switch (status) {
            case 400: return "DeepSeek 拒绝了当前模型或请求参数（400）。";
            case 401: return "API Key 无效或已失效，请在设置中检查。";
            case 402: return "DeepSeek API 余额不足。";
            case 429: return "请求过于频繁，请稍后再试。";
            default: return "DeepSeek 返回 HTTP " + status + "。";
        }
    }
}
