# 設計

## 基本方針: 「上流に寄せて、差分を最小に」

Android向けに拡張機能を実装したフォーク（例: 旧Kiwi Browser）は、数万行規模の独自差分を抱えた結果、Chromium本体の更新に追従できなくなりました。本プロジェクトはその反省から次の方針をとります。

1. **拡張機能の実装は上流Chromiumのものを使う。** Chromium は `is_desktop_android` ビルドで拡張機能プラットフォーム（`enable_extensions_core`）、`chrome://extensions`、ウェブストアからのインストール、`chrome.sidePanel` / `tabs` / `scripting` / `debugger` などのAPIを既にAndroidへ移植しています（`extensions/buildflags/buildflags.gni`、`chrome/common/extensions/api/api_sources.gni`）。
2. **独自コードは「上流が意図的に制限している部分」を外すだけ** にとどめる。
3. **パッチは git am 形式・1パッチ1目的**。上流で同等の変更が入ったら削除する。

## ビルド構成

```
Chromium (tag = Chrome stable for Android)
  + GN: is_desktop_android=true      -> 拡張機能・サイドパネルを含むバイナリ
  + GN: is_official_build=true       -> 公式Chromeと同じ最適化・ハードニング
  + patches/0001                     -> サイドパネル機能を既定ON
  + patches/0002                     -> スマホ縦画面でのサイドパネル表示
  = chrome_public_apk (io.github.extensivechrome.browser)
```

## サイドパネルの仕組みとパッチ0002

上流のAndroidサイドUI（`chrome/browser/ui/side_ui/`）は、ウィンドウを「ページ」と「サイドUI（縦タブ・サイドパネル）」に左右分割します。

```
availableWidth = windowWidth - MIN_WEB_CONTENTS_WIDTH_DP(412dp)
```

スマホ縦画面（360〜430dp）では `availableWidth ≒ 0` となり、サイドパネルの最小幅を満たせないため **表示不可** と判定されます。拡張機能側の `chrome.sidePanel.open()` はエラーにならないので、利用者からは「対応しているのに動かない」ように見えます。

パッチ0002は、`windowWidth < 412dp + 280dp` の「コンパクトウィンドウ」でのみ:

- ページ用の確保幅を0にする（`SideUiCoordinator.getMinWebContentsWidthDp()`）
- サイドパネルの幅を利用可能幅いっぱいにする（`SidePanelContainerCoordinatorImpl.determineShowableWidthDp()`）

という変更を行います。結果として、スマホ縦画面ではサイドパネルが全幅で表示され、閉じるとページに戻ります。横画面・タブレット・折りたたみ端末・外部ディスプレイでは上流と同じ左右分割（ページを見ながらチャット）になります。

変更は既存の判定関数への分岐追加だけなので、上流のリファクタリングに強く、上流がスマホ対応を実装したら削除できます。

## なぜ Chromium の main ではなく安定版タグか

セキュリティ修正はまず安定版タグに反映されて配布されます。main は不安定で、セキュリティ修正のバックポートもありません。Chrome安定版と同じタグを使うことで「最新Chromeと同等のセキュリティ」を担保します。
