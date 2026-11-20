package app.xiguang.reply;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import app.xiguang.reply.LocalData.Conversation;
import app.xiguang.reply.LocalData.Message;

public final class MainActivity extends Activity {
    private static final int PAPER = Color.rgb(248, 248, 243);
    private static final int INK = Color.rgb(26, 46, 40);
    private static final int SUBTLE = Color.rgb(78, 98, 90);
    private static final int ACCENT = Color.rgb(55, 95, 87);
    private static final int TINT = Color.rgb(226, 237, 230);
    private static final int WHITE = Color.WHITE;
    private static final String[] MODELS = {"deepseek-flash", "deepseek-v4-pro"};
    private static final String[] MODEL_NAMES = {"V4.1 Flash", "V4 Pro"};
    private static final String[] EFFORTS = {"off", "low", "high", "max"};
    private static final String[] EFFORT_NAMES = {"关闭", "低", "高", "最高"};
    private static final int READABLE_TEXT = View.IMPORTANT_FOR_ACCESSIBILITY_YES;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newCachedThreadPool();
    private final List<Conversation> conversations = new ArrayList<>();
    private final Map<String, Job> jobs = new HashMap<>();
    private final Map<String, String> drafts = new HashMap<>();
    private final Map<String, String> errors = new HashMap<>();
    private LocalData data;
    private Conversation active;
    private String key = "";
    private int model;
    private int effort;
    private boolean historyReadable = true;
    private ScrollView scroll;
    private LinearLayout transcript;
    private TextView title;
    private TextView status;
    private TextView pending;
    private EditText input;
    private Button send;
    private Button modelButton;
    private Button effortButton;
    private DeepSeekClient.Request balanceRequest;

    private static final class Job {
        final DeepSeekClient.Request request = new DeepSeekClient.Request();
        final StringBuilder reply = new StringBuilder();
        boolean updateScheduled;
        volatile boolean thinking;

        synchronized void append(String text) {
            reply.append(text);
        }

        synchronized String output() {
            return reply.toString();
        }
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        data = new LocalData(this);
        try {
            conversations.addAll(data.load());
        } catch (Exception exception) {
            historyReadable = false;
        }
        try {
            key = data.apiKey();
        } catch (Exception exception) {
            notifyUser("无法读取已保存的 API Key，请重新保存。");
        }
        model = Math.max(0, Math.min(MODELS.length - 1, data.settings.getInt("model", 0)));
        effort = Math.max(0, Math.min(EFFORTS.length - 1, data.settings.getInt("effort", 2)));
        active = conversations.isEmpty() ? new Conversation() : conversations.get(0);
        if (state != null) {
            String selected = state.getString("conversation");
            for (Conversation conversation : conversations) {
                if (conversation.id.equals(selected)) { active = conversation; break; }
            }
            drafts.put(active.id, state.getString("draft", ""));
        }
        makeLayout();
        showConversation(active, false);
        if (!historyReadable) status.setText("旧对话文件无法读取，本次对话不会覆盖它。");
    }

    private void makeLayout() {
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setBackgroundColor(PAPER);

        LinearLayout header = new LinearLayout(this);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(dp(12), dp(10), dp(12), dp(8));
        header.addView(button("记录", false, this::showHistory));
        LinearLayout heading = new LinearLayout(this);
        heading.setOrientation(LinearLayout.VERTICAL);
        heading.setPadding(dp(12), 0, dp(8), 0);
        TextView brand = text("汐光回信", 19, INK);
        brand.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        heading.addView(brand);
        title = text("", 12, SUBTLE);
        title.setSingleLine();
        title.setEllipsize(TextUtils.TruncateAt.END);
        heading.addView(title);
        header.addView(heading, new LinearLayout.LayoutParams(0, -2, 1));
        header.addView(button("新对话", false, () -> showConversation(new Conversation(), true)));
        page.addView(header);

        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        transcript = new LinearLayout(this);
        transcript.setOrientation(LinearLayout.VERTICAL);
        transcript.setPadding(dp(17), dp(8), dp(17), dp(20));
        scroll.addView(transcript, new ScrollView.LayoutParams(-1, -2));
        page.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));

        LinearLayout composer = new LinearLayout(this);
        composer.setOrientation(LinearLayout.VERTICAL);
        composer.setPadding(dp(12), dp(6), dp(12), dp(10));

        status = text("", 13, SUBTLE);
        status.setPadding(dp(4), 0, dp(4), dp(4));
        status.setVisibility(View.GONE);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        composer.addView(status);

        LinearLayout capsule = new LinearLayout(this);
        capsule.setGravity(Gravity.BOTTOM);
        capsule.setPadding(dp(10), dp(6), dp(7), dp(6));
        capsule.setBackground(round(WHITE, 18));
        input = new EditText(this);
        input.setHint("输入消息…");
        input.setHintTextColor(SUBTLE);
        input.setTextColor(INK);
        input.setTextSize(16);
        input.setMinHeight(dp(44));
        input.setMaxLines(6);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        input.setBackgroundColor(Color.TRANSPARENT);
        input.setPadding(dp(4), dp(7), dp(4), dp(7));
        capsule.addView(input, new LinearLayout.LayoutParams(0, -2, 1));
        send = button("发送", true, this::sendOrStop);
        capsule.addView(send);
        composer.addView(capsule);

        LinearLayout controls = new LinearLayout(this);
        controls.setGravity(Gravity.CENTER_VERTICAL);
        controls.setPadding(0, dp(5), 0, 0);
        modelButton = button(MODEL_NAMES[model], false, this::selectModel);
        effortButton = button("思考 · " + EFFORT_NAMES[effort], false, this::selectEffort);
        controls.addView(modelButton);
        controls.addView(effortButton);
        controls.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1));
        controls.addView(button("设置", false, this::settings));
        composer.addView(controls);
        page.addView(composer);
        setContentView(page);
        page.setFocusableInTouchMode(true);
        page.requestFocus();
    }

    private void showConversation(Conversation conversation, boolean rememberDraft) {
        if (rememberDraft) drafts.put(active.id, input.getText().toString());
        active = conversation;
        input.setText(drafts.getOrDefault(active.id, ""));
        input.setSelection(input.length());
        drawMessages(true);
    }

    private void drawMessages(boolean bottom) {
        title.setText(active.title());
        transcript.removeAllViews();
        pending = null;
        if (active.messages.isEmpty()) {
            TextView welcome = text("今天想聊些什么？", 26, INK);
            welcome.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
            welcome.setPadding(dp(4), dp(34), dp(4), dp(10));
            transcript.addView(welcome);
            if (key.isEmpty()) {
                TextView hint = text("在设置中添加你的 DeepSeek API Key，即可开始。", 15, SUBTLE);
                hint.setPadding(dp(4), 0, dp(4), 0);
                transcript.addView(hint);
            }
        }
        for (int index = 0; index < active.messages.size(); index++) {
            Message message = active.messages.get(index);
            renderMessage(message.user, message.text, index);
        }
        Job job = jobs.get(active.id);
        if (job != null) {
            pending = renderMessage(false, job.output(), -1);
            if (pending.length() == 0) pending.setVisibility(View.GONE);
        }
        updateStatus();
        if (bottom) scrollBottom();
    }

    private TextView renderMessage(boolean user, String content, int index) {
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams panelParams = new LinearLayout.LayoutParams(-1, -2);
        panelParams.bottomMargin = dp(14);
        if (user) panelParams.leftMargin = dp(38);
        panel.setPadding(dp(14), dp(10), dp(14), dp(12));
        panel.setBackground(round(user ? TINT : WHITE, 15));

        LinearLayout meta = new LinearLayout(this);
        meta.setGravity(Gravity.CENTER_VERTICAL);
        TextView speaker = text(user ? "你" : "DeepSeek", 12, SUBTLE);
        speaker.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        meta.addView(speaker, new LinearLayout.LayoutParams(0, -2, 1));
        if (user && index >= 0) meta.addView(button("编辑", false, () -> edit(index)));
        panel.addView(meta);
        TextView value = text(content, 16, INK);
        value.setTextIsSelectable(index >= 0);
        value.setImportantForAccessibility(READABLE_TEXT);
        value.setLineSpacing(dp(3), 1);
        value.setBreakStrategy(android.text.Layout.BREAK_STRATEGY_HIGH_QUALITY);
        value.setHyphenationFrequency(android.text.Layout.HYPHENATION_FREQUENCY_NORMAL);
        value.setPadding(0, dp(4), 0, 0);
        panel.addView(value, new LinearLayout.LayoutParams(-1, -2));
        transcript.addView(panel, panelParams);
        return value;
    }

    private void updateStatus() {
        Job job = jobs.get(active.id);
        send.setText(job == null ? "发送" : "停止");
        String label = errors.getOrDefault(active.id, "");
        if (job != null) label = job.thinking && job.output().isEmpty() ? "DeepSeek 正在思考…" : "正在生成…";
        status.setText(label);
        status.setVisibility(label.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private void sendOrStop() {
        Job job = jobs.get(active.id);
        if (job != null) {
            worker.execute(job.request::cancel);
            return;
        }
        String prompt = input.getText().toString().trim();
        if (prompt.isEmpty()) return;
        if (key.isEmpty()) { editKey(); return; }
        if (!conversations.contains(active)) conversations.add(0, active);
        active.messages.add(new Message(true, prompt));
        input.setText("");
        drafts.remove(active.id);
        beginReply(active);
    }

    private void edit(int index) {
        Conversation chat = active;
        if (jobs.containsKey(chat.id)) { notifyUser("请先停止生成。"); return; }
        if (key.isEmpty()) { editKey(); return; }
        EditText edit = new EditText(this);
        edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        edit.setMaxLines(9);
        edit.setText(chat.messages.get(index).text);
        new AlertDialog.Builder(this)
                .setTitle("编辑并重新发送")
                .setMessage("此条之后的对话会由新回复接续。")
                .setView(dialogField(edit))
                .setNegativeButton("取消", null)
                .setPositiveButton("重新发送", (dialog, which) -> {
                    String revised = edit.getText().toString().trim();
                    if (revised.isEmpty()) return;
                    chat.messages.get(index).text = revised;
                    chat.messages.subList(index + 1, chat.messages.size()).clear();
                    beginReply(chat);
                }).show();
    }

    private void beginReply(Conversation chat) {
        errors.remove(chat.id);
        Job job = new Job();
        jobs.put(chat.id, job);
        final JSONArray history;
        try {
            history = new JSONArray();
            for (Message message : chat.messages) {
                history.put(new JSONObject().put("role", message.user ? "user" : "assistant").put("content", message.text));
            }
        } catch (Exception failure) {
            jobs.remove(chat.id);
            errors.put(chat.id, "无法整理对话内容。");
            persist();
            drawMessages(true);
            return;
        }
        String chosenModel = MODELS[model];
        String chosenEffort = EFFORTS[effort];
        DeepSeekClient client = new DeepSeekClient(key);
        persist();
        drawMessages(true);
        worker.execute(() -> {
            String failure = null;
            try {
                client.stream(chosenModel, chosenEffort, history, job.request, new DeepSeekClient.Reply() {
                    @Override public void answer(String text) {
                        job.append(text);
                        scheduleRefresh(chat, job);
                    }

                    @Override public void reasoning(String text) {
                        job.thinking = true;
                        scheduleRefresh(chat, job);
                    }
                });
            } catch (Exception error) {
                failure = humanError(error);
            }
            String finalError = job.request.isCancelled() ? "已停止生成。" : failure;
            main.post(() -> finishReply(chat, job, finalError));
        });
    }

    private void scheduleRefresh(Conversation chat, Job job) {
        synchronized (job) {
            if (job.updateScheduled) return;
            job.updateScheduled = true;
        }
        main.postDelayed(() -> {
            synchronized (job) { job.updateScheduled = false; }
            if (jobs.get(chat.id) != job || active != chat || pending == null) return;
            boolean atBottom = !scroll.canScrollVertically(1);
            String reply = job.output();
            if (!reply.isEmpty()) {
                pending.setVisibility(View.VISIBLE);
                pending.setText(reply);
            }
            updateStatus();
            if (atBottom) scrollBottom();
        }, 55);
    }

    private void finishReply(Conversation chat, Job job, String failure) {
        if (jobs.get(chat.id) != job) return;
        jobs.remove(chat.id);
        String output = job.output();
        if (!output.trim().isEmpty()) chat.messages.add(new Message(false, output));
        if (failure != null) errors.put(chat.id, failure);
        else if (output.trim().isEmpty()) errors.put(chat.id, "DeepSeek 未返回回复正文。");
        persist();
        if (chat == active) drawMessages(!scroll.canScrollVertically(1));
    }

    private void showHistory() {
        if (conversations.isEmpty()) { notifyUser("还没有历史对话。"); return; }
        List<Conversation> choices = new ArrayList<>(conversations);
        String[] titles = new String[choices.size()];
        for (int index = 0; index < choices.size(); index++) titles[index] = choices.get(index).title();
        new AlertDialog.Builder(this).setTitle("历史对话").setItems(titles, (dialog, index) ->
                showConversation(choices.get(index), true)).setNegativeButton("关闭", null).show();
    }

    private void selectModel() {
        new AlertDialog.Builder(this).setTitle("DeepSeek 模型").setSingleChoiceItems(MODEL_NAMES, model, (dialog, index) -> {
            model = index;
            modelButton.setText(MODEL_NAMES[index]);
            data.settings.edit().putInt("model", index).apply();
            dialog.dismiss();
        }).setNegativeButton("取消", null).show();
    }

    private void selectEffort() {
        new AlertDialog.Builder(this).setTitle("深度思考").setSingleChoiceItems(EFFORT_NAMES, effort, (dialog, index) -> {
            effort = index;
            effortButton.setText("思考 · " + EFFORT_NAMES[index]);
            data.settings.edit().putInt("effort", index).apply();
            dialog.dismiss();
        }).setNegativeButton("取消", null).show();
    }

    private void settings() {
        new AlertDialog.Builder(this).setTitle("API 设置").setItems(
                new String[]{key.isEmpty() ? "添加 DeepSeek API Key" : "更换 DeepSeek API Key", "查看 API 余额"},
                (dialog, index) -> { if (index == 0) editKey(); else showBalance(); })
                .setNegativeButton("关闭", null).show();
    }

    private void editKey() {
        EditText field = new EditText(this);
        field.setHint("sk-…");
        field.setSingleLine();
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("DeepSeek API Key")
                .setView(dialogField(field))
                .setNegativeButton("取消", null)
                .setPositiveButton("保存", null)
                .create();
        dialog.setOnShowListener(ignored -> dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String newKey = field.getText().toString().trim();
            if (newKey.isEmpty() || newKey.chars().anyMatch(Character::isWhitespace)) {
                field.setError("请输入完整的 API Key。");
                return;
            }
            try {
                data.saveKey(newKey);
                key = newKey;
                dialog.dismiss();
                if (active.messages.isEmpty()) drawMessages(false);
            } catch (Exception error) {
                field.setError("无法加密并保存 API Key。");
            }
        }));
        dialog.show();
    }

    private void showBalance() {
        if (key.isEmpty()) { editKey(); return; }
        DeepSeekClient.Request request = new DeepSeekClient.Request();
        balanceRequest = request;
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("DeepSeek API 余额")
                .setMessage("正在查询…").setNegativeButton("关闭", null).create();
        dialog.setOnDismissListener(ignored -> {
            if (balanceRequest == request) balanceRequest = null;
            if (!worker.isShutdown()) worker.execute(request::cancel);
        });
        dialog.show();
        DeepSeekClient client = new DeepSeekClient(key);
        worker.execute(() -> {
            String result;
            try { result = client.balance(request); }
            catch (Exception error) { result = humanError(error); }
            String message = result;
            main.post(() -> { if (balanceRequest == request && dialog.isShowing()) dialog.setMessage(message); });
        });
    }

    private void persist() {
        if (!historyReadable) return;
        try { data.save(conversations); }
        catch (Exception error) { notifyUser("对话暂时无法保存到本机。"); }
    }

    @Override
    protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putString("conversation", active.id);
        state.putString("draft", input.getText().toString());
    }

    @Override
    protected void onDestroy() {
        Map<String, Job> remaining = new HashMap<>(jobs);
        jobs.clear();
        for (Map.Entry<String, Job> entry : remaining.entrySet()) {
            Job job = entry.getValue();
            worker.execute(job.request::cancel);
            String partial = job.output();
            if (!partial.trim().isEmpty()) {
                for (Conversation conversation : conversations) {
                    if (conversation.id.equals(entry.getKey())) {
                        conversation.messages.add(new Message(false, partial));
                        break;
                    }
                }
            }
        }
        if (!remaining.isEmpty()) persist();
        if (balanceRequest != null) worker.execute(balanceRequest::cancel);
        balanceRequest = null;
        worker.shutdown();
        main.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    private static String humanError(Exception error) {
        if (error instanceof UnknownHostException) return "无法连接 DeepSeek，请检查网络。";
        if (error instanceof SocketTimeoutException) return "连接超时，可以重试。";
        String message = error.getMessage();
        if (message == null || !message.matches(".*[\\p{IsHan}].*")) return "请求失败，请检查网络后重试。";
        return message;
    }

    private LinearLayout dialogField(EditText field) {
        LinearLayout wrapper = new LinearLayout(this);
        wrapper.setPadding(dp(20), 0, dp(20), 0);
        wrapper.addView(field, new LinearLayout.LayoutParams(-1, -2));
        return wrapper;
    }

    private Button button(String label, boolean primary, Runnable action) {
        Button button = new Button(this);
        button.setAllCaps(false);
        button.setGravity(Gravity.CENTER);
        button.setText(label);
        button.setTextSize(13);
        button.setTextColor(primary ? WHITE : INK);
        button.setMinWidth(0);
        button.setMinimumWidth(0);
        button.setMinHeight(dp(42));
        button.setMinimumHeight(dp(42));
        button.setPadding(dp(10), 0, dp(10), 0);
        GradientDrawable body = round(primary ? ACCENT : PAPER, 12);
        button.setBackground(new android.graphics.drawable.RippleDrawable(
                ColorStateList.valueOf(primary ? 0x44FFFFFF : 0x222A584E), body, null));
        button.setOnClickListener(ignored -> action.run());
        return button;
    }

    private TextView text(String value, int size, int color) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        return view;
    }

    private GradientDrawable round(int color, int radius) {
        GradientDrawable result = new GradientDrawable();
        result.setColor(color);
        result.setCornerRadius(dp(radius));
        return result;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private void notifyUser(String message) {
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show();
    }

    private void scrollBottom() {
        scroll.post(() -> scroll.scrollTo(0, Math.max(0, transcript.getHeight() - scroll.getHeight())));
    }
}
