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
.github/workflows/        GitHub上ビルド(build) / 新版検知(upstream-watch) / 軽量チェック(checks)
test-extension/sidechat/  サイドチャット拡張と同じAPIを叩く動作確認用拡張機能
docs/                     設計・更新手順・セキュリティ・テスト手順
```

### パッチ一覧

| # | 内容 |
|---|---|
| 0001 | Androidサイドパネルをネイティブ側でも既定ON（2回目起動で消える問題を防止） |
| 0002 | 狭い画面（< 412dp + 280dp）ではサイドパネルを**全幅オーバーレイ**で表示。タブレット・横画面・折りたたみ端末は上流と同じ左右分割のまま。`--disable-compact-side-panel` で無効化可 |
| 0003 | ダイアログのボタン保護を「タップした位置が他のウィンドウに覆われている時だけ」に緩和。タブレットのタスクバーやマルチウィンドウ表示中に、拡張機能のインストール確認で「追加」「キャンセル」が反応しない問題を修正 |
| 0004 | 「設定 → ユーザー補助」に**ウェブページの文字サイズ**（フォントサイズ・最小フォントサイズ）を追加。PC版の chrome://settings/fonts と同じ設定で、ChatGPT・Claude などのサイドパネルにも効く |
| 0005 | **AIサイドパネルを内蔵**（Gemini in Chrome 相当）。サイドパネルで **Gemini・ChatGPT・Claude の Web版**（あなたのアカウント、各サービスの通常の利用枠・APIキー不要）を開き、「要約」などのボタンで表示中のページを渡す。画像は長押しメニュー「画像をAIに送る」かドラッグ＆ドロップで添付。文字サイズを大きくしても入力欄はコンパクトに保つ。Gemini API キー方式も選択可。中身は `extensions/page-assistant/`、パッチは `scripts/gen_assistant_patch.py` で生成 |

いずれも Chromium **160.0.8195.35（現行Chrome安定版）と上流main** の両方にクリーンに当たることを `scripts/verify_patches.py` で確認済みです。

## APKのダウンロード（GitHub Actionsでビルド）

ビルドはGitHub上で完結します。

1. GitHubのリポジトリで **Actions → build → Run workflow** を押す（`config/chromium_version` や `patches/` を更新してデフォルトブランチにpushしても自動で始まります）。
2. 完了すると **Releases** に `ExtensiveChrome-<version>-arm64.apk` が公開されます。Androidで開いてインストールしてください（「提供元不明のアプリ」の許可が必要）。
   実行中のビルドの成果物は、各実行ページの Artifacts からも取れます（7日間）。

### 所要時間と仕組み

Chromiumのビルドは、GitHub標準ランナーの1ジョブ上限（6時間）に収まりません。そこで **最大12段のジョブをつなぎ**、各段で約4〜5時間コンパイル → 途中結果をActionsキャッシュに保存 → 次の段が続きから再開、という方式にしています。APKが完成した段で公開し、残りの段はスキップします。

| リポジトリ | 標準ランナー | 目安 |
|---|---|---|
| **Public** | 4コア / 16GB、Actions無料・無制限 | 約3〜5段（半日〜1日） |
| **Private** | 2コア / 7GB、無料枠は月2,000分（Freeプラン） | 約6〜10段。**1回のビルドで無料枠をほぼ使い切るか超過** |

速くしたい場合は、リポジトリ変数 `EC_RUNNER` に大きいランナー（例: `ubuntu-latest-16-cores`、有料）を設定すると1〜2段で終わります。

### 2回目以降は差分ビルド

完成したビルドの途中データ（`out/`）はActionsキャッシュに保存されます。同じChromiumバージョンで次にビルドするときは、**パッチで変わったファイルとその影響を受ける部分だけ**をコンパイルし直します（パッチの修正なら数十分〜2時間程度）。Chromiumのバージョンが上がったときは全体のビルドになります。

### 署名鍵（推奨）

Secretが未設定の場合、APKはChromium公開のデバッグ鍵で署名されます（動作確認用）。日常利用の前に自分の鍵を作り、Secretに登録してください。鍵を変えると上書き更新できなくなるので、最初に一度だけ行うのがおすすめです。

```bash
keytool -genkeypair -v -keystore release.jks -alias release -keyalg RSA -keysize 4096 -validity 10000
```

```bash
base64 -w0 release.jks
```

Settings → Secrets and variables → Actions に次を登録:
`EC_KEYSTORE_B64`（上のbase64出力）、`EC_KEY_ALIAS`（`release`）、`EC_KEY_PASS`（鍵のパスワード）。

### 手元のマシンでビルドする場合

Ubuntu 22.04/24.04 x86_64、空きディスク150GB以上、メモリ32GB推奨。

```bash
scripts/bootstrap.sh
```

```bash
scripts/sync.sh && scripts/apply_patches.sh && scripts/build.sh release
```

## iPad版（実験的・シミュレーター専用）

`build-ios` ワークフロー（Actions → build-ios → Run workflow）で、Chromium上流の実験的な「Blink for iOS」の `content_shell` を、無料のmacOSランナーでiPad/iPhone**シミュレーター**向けにビルドします。

- 実機のiPadにはインストールできません（AppleはWebKit以外のエンジンを、審査を通った開発者にしか認めていないため）。
- Chrome拡張機能には対応していません（上流のiOS版Blinkに拡張機能の実装がないため）。
- 成果物はReleasesのプレリリース（`ios-sim-v...`）に出ます。Xcodeの入ったMacで `xcrun simctl install booted content_shell.app` を実行して試せます。
- **検証結果（2026-12-15）：ビルドは成功するが、ページは表示されない。** 描画・通信・GPU の子プロセスは Apple の BrowserEngineKit の権限（`com.apple.developer.web-browser-engine.*`）がないと起動できず、この権限はシミュレーターでも Apple の正式な許可（プロビジョニング）なしには付けられない（付けると「署名が不正」として強制終了される）。Apple に承認された開発者でない限り、Chromium エンジンの iPad 版は動かせない。iPad は WebKit 版（`ios-webkit/`）を使う。

## iPad版（WebKit試作・実機で動く版）

`ios-webkit/` は Safari と同じ WebKit エンジンで Chrome 拡張機能（サイドパネル含む）を動かす iPad 用ブラウザの試作です。iPadOS 18.4 以降、無料の Apple ID で実機に入れられます。協力者向けの手順は [docs/IPAD_TESTING.md](docs/IPAD_TESTING.md)。

## 拡張機能の入れ方

- **Chrome ウェブストア**: `chromewebstore.google.com` を開き「Chromeに追加」。
- **手動**: `chrome://extensions` → デベロッパーモード → 「パッケージ化されていない拡張機能を読み込む」。
- 動作確認: `test-extension/sidechat/` を読み込み、ツールバーのアイコンをタップ → サイドパネルが開き全項目が ✅ になればOK（[docs/TESTING.md](docs/TESTING.md)）。

## 現状と残課題（正直なステータス）

- ✅ パッチは実際のChromium 160ソースに対して作成し、160と上流mainへの適用を自動検証済み。
- ⚠️ **GitHub Actionsでのフルビルドはまだ一度も実行されていません。** 最初の実行で問題が出たら、失敗した段のログを確認してください。完成後は [docs/TESTING.md](docs/TESTING.md) のチェックリストで実機確認してください。
- ⚠️ 一部の拡張機能は `chrome.runtime.getPlatformInfo()` が `android` を返すと動作を拒否する可能性があります。必要なら対応パッチを追加します。
- ⚠️ Safe Browsing・同期はGoogle APIキーが必要です（[docs/SECURITY.md](docs/SECURITY.md)）。
- ⚠️ 上流の「デスクトップAndroid」は開発中の機能です。Chrome安定版に追従するたびに挙動が改善・変化します。
