# テスト手順（初回ビルド後のチェックリスト）

## 1. 基本

- [ ] `chrome://version` が `config/chromium_version` と一致する
- [ ] `chrome://extensions` が開き、デベロッパーモードを切り替えられる
- [ ] `chrome://flags` で `Enable Android Side Panel` が Default(=Enabled) になっている

## 2. プローブ拡張（test-extension/sidechat）

1. `test-extension/sidechat` を端末にコピー（例: `adb push test-extension/sidechat /sdcard/Download/sidechat`）
2. `chrome://extensions` → 「パッケージ化されていない拡張機能を読み込む」
3. ツールバー（拡張機能メニュー）から **Side Chat Probe** をタップ

| 確認項目 | 縦画面(スマホ) | 横画面 / タブレット |
|---|---|---|
| サイドパネルが開く | 全幅で表示 | ページの右に表示 |
| 全チェックが ✅ | | |
| 「このページを読み取る」でタイトルと本文が出る | | |
| テキスト選択 → 長押しメニュー「Ask side chat…」でパネルが開き選択文字が出る | | |
| 2回目の起動後もサイドパネルが開く（パッチ0001） | | |
| `--disable-compact-side-panel` 付き起動で縦画面では開かない（上流挙動） | | |

## 3. 実際のサイドチャット拡張

ChatGPT・Claude の公式／主要サードパーティのサイドバー拡張をウェブストアからインストールし、

- [ ] ログインできる
- [ ] サイドパネルでチャットを送受信できる
- [ ] 「このページを要約」等、ページ内容の取得機能が動く

拡張が動かない場合は `chrome://extensions` → 該当拡張 → 「Service Worker」/「エラー」を確認し、IssueにAPI名とエラーを記録してください（例: `getPlatformInfo` による拒否なら対応パッチを検討）。

## 4. 回帰

- [ ] 拡張なしで通常のブラウジング・動画再生・ダウンロード
- [ ] シークレットタブ
