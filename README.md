# ExtensiveChrome for Android

**Chrome拡張機能（特に ChatGPT / Claude などのサイドチャット型拡張）がAndroidで実際に動く**ことを目的にした、Chromiumベースのブラウザです。

| 要件 | 本プロジェクトでの実現方法 |
|---|---|
| Chromiumベース | Google公式のChromiumソースをそのまま使い、差分は `patches/` の小さなパッチだけ |
| 最新Chromeと同等のセキュリティ | **Chrome安定版(Android)と同じタグ**をビルド。6時間ごとに新版を自動検知 → PR → ビルド（[docs/SECURITY.md](docs/SECURITY.md)） |
| Chromium更新への追従が容易 | パッチ数最小・git am形式・フルチェックアウト不要の自動適用チェック（[docs/UPDATING.md](docs/UPDATING.md)） |
| Androidで拡張機能が動く | 上流Chromiumの「デスクトップAndroid」構成（`is_desktop_android = true`）で拡張機能プラットフォーム全体を有効化 |
| サイドチャット拡張が動く | `chrome.sidePanel` のAndroid実装を既定で有効化し、**スマホ縦画面でも表示できるようにするパッチ**を追加 |

## なぜ既存ブラウザでは動かないのか

調査の結果（Chromium 160 / 2026-12時点のソース）:

1. **Android版Chrome** は通常の `is_desktop_android = false` でビルドされており、拡張機能のコード自体がバイナリに含まれていません。
2. 上流Chromiumには既に「デスクトップAndroid」向けに拡張機能と `chrome.sidePanel` のAndroid実装が入っています。しかし
   - サイドパネル機能 `EnableAndroidSidePanel` はネイティブ側で **既定OFF**。
   - サイドUIの幅計算でページ用に **最低412dpを確保**するため、幅360〜430dpのスマホ縦画面では利用可能幅が常に0になり、**`sidePanel.open()` は成功を返すのに何も表示されません**。
     「対応しているように見えて動かない」という症状の正体はこれです。

## このリポジトリの中身

```
config/chromium_version   ビルドするChromiumのバージョン（= Chrome安定版）
config/args.gn            リリース用GN引数（is_desktop_android, 公式ビルド設定, 独自パッケージ名）
patches/                  Chromiumへのパッチ（git am形式）と適用順 series
scripts/                  取得・同期・パッチ適用・ビルド・署名・更新の各スクリプト
.github/workflows/        新版検知(upstream-watch) / 軽量チェック(checks) / フルビルド(build)
test-extension/sidechat/  サイドチャット拡張と同じAPIを叩く動作確認用拡張機能
docs/                     設計・更新手順・セキュリティ・テスト手順
```

### パッチ一覧

| # | 内容 |
|---|---|
| 0001 | Androidサイドパネルをネイティブ側でも既定ON（2回目起動で消える問題を防止） |
| 0002 | 狭い画面（< 412dp + 280dp）ではサイドパネルを**全幅オーバーレイ**で表示。タブレット・横画面・折りたたみ端末は上流と同じ左右分割のまま。`--disable-compact-side-panel` で無効化可 |

どちらも Chromium **160.0.8195.35（現行Chrome安定版）と上流main** の両方にクリーンに当たることを `scripts/verify_patches.py` で確認済みです。

## ビルド方法

必要環境: Ubuntu 22.04/24.04 x86_64、空きディスク **150GB以上**、メモリ32GB以上推奨（16GBでも可だが遅い）。初回は取得に数時間、ビルドは8コアで約4〜6時間。

```bash
scripts/bootstrap.sh
```

```bash
scripts/sync.sh
```

```bash
scripts/apply_patches.sh
```

```bash
scripts/build.sh release
```

```bash
EC_KEYSTORE=keystore/release.jks EC_KEY_ALIAS=release scripts/sign.sh
```

成果物は `dist/ExtensiveChrome-<version>-arm64.apk`。Google Chromeとは別パッケージ名（`io.github.extensivechrome.browser`）なので並行インストールできます。

自動化する場合は、ビルド用マシンをラベル `chromium-builder` のセルフホストランナーとして登録してください（GitHubのホスト型ランナーはディスク・時間が足りません）。

## 拡張機能の入れ方

- **Chrome ウェブストア**: `chromewebstore.google.com` を開き「Chromeに追加」。
- **手動**: `chrome://extensions` → デベロッパーモード → 「パッケージ化されていない拡張機能を読み込む」。
- 動作確認: `test-extension/sidechat/` を読み込み、ツールバーのアイコンをタップ → サイドパネルが開き全項目が ✅ になればOK（[docs/TESTING.md](docs/TESTING.md)）。

## 現状と残課題（正直なステータス）

- ✅ パッチは実際のChromium 160ソースに対して作成し、160と上流mainへの適用を自動検証済み。
- ⚠️ **フルビルドと実機テストはまだ行っていません**（このリポジトリを作成した環境はディスク60GB・4コアで、Chromiumのビルドに足りないため）。最初のビルド後に [docs/TESTING.md](docs/TESTING.md) のチェックリストで確認してください。
- ⚠️ 一部の拡張機能は `chrome.runtime.getPlatformInfo()` が `android` を返すと動作を拒否する可能性があります。必要なら対応パッチを追加します。
- ⚠️ Safe Browsing・同期はGoogle APIキーが必要です（[docs/SECURITY.md](docs/SECURITY.md)）。
- ⚠️ 上流の「デスクトップAndroid」は開発中の機能です。Chrome安定版に追従するたびに挙動が改善・変化します。
