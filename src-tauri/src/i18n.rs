//! Native text (tray menu, window titles). The pages resolve "follow system" and report
//! the language with `set_ui_lang`; everything else is translated in the pages.

/// `lang`: "zh-TW", "zh-CN" or "en".
pub fn tr(lang: &str, key: &'static str) -> &'static str {
    let i = match lang {
        "en" => 0,
        "zh-CN" => 1,
        _ => return key,
    };
    let row: [&str; 2] = match key {
        "設定…" => ["Settings…", "设置…"],
        "立即更新用量" => ["Refresh usage now", "立即更新用量"],
        "重新定位膠囊" => ["Reposition capsule", "重新定位胶囊"],
        "結束 DW Bar" => ["Quit DW Bar", "退出 DW Bar"],
        "DW Bar 設定" => ["DW Bar Settings", "DW Bar 设置"],
        "登入" => ["Sign in to", "登录"],
        // DW Bar account sign-in: the browser tab once it is back, and the report window.
        "可以回到 DW Bar 了" => ["You can go back to DW Bar now.", "可以回到 DW Bar 了"],
        "登入沒有完成，可以關閉這個分頁，回到 DW Bar 再試一次。" => [
            "Sign-in didn't finish. You can close this tab and try again in DW Bar.",
            "登录没有完成，可以关闭这个标签页，回到 DW Bar 再试一次。",
        ],
        // Mac App Store version: the panel that asks for Antigravity's folder (sandbox.rs).
        "DW Bar 只讀這個「daemon」資料夾裡的用量連線資訊。已經幫你選好，直接按「允許」。" => [
            "DW Bar reads only this “daemon” folder, to ask Antigravity for your usage. It is already chosen: just press Allow.",
            "DW Bar 只读取这个“daemon”文件夹里的用量连接信息。已经帮你选好，直接点“允许”。",
        ],
        "允許" => ["Allow", "允许"],
        "回報問題" => ["Report a problem", "反馈问题"],
        _ => return key,
    };
    row[i]
}

/// The language to start with, before a page has reported one.
pub fn initial(setting: &str) -> String {
    match setting {
        "zh-TW" | "zh-CN" | "en" => setting.to_string(),
        _ => "zh-TW".to_string(),
    }
}
