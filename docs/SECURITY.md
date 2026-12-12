# セキュリティ

## 「最新Chromeと同等」を担保する仕組み

| 項目 | 対応 |
|---|---|
| エンジン・脆弱性修正 | Chrome安定版(Android)と**同一のChromiumタグ**をビルド。6時間ごとに新版を検知して自動でPR |
| サンドボックス・サイト分離・V8ハードニング | 上流の既定値をそのまま使用（GN引数で弱める設定はしない） |
| ビルド設定 | `is_official_build=true`（公式Chromeと同じ最適化・CFI等の既定） |
| 独自差分 | UIの幅判定とフラグ既定値のみ。権限・サンドボックス・ネットワーク周りには触れない |
| 署名 | 自前の鍵で署名。鍵はリポジトリに置かず、CIではSecretsから一時ファイルに展開して即削除 |

## Google Chromeとの差（重要）

Chromium単体ビルドでは、次の機能に **Google APIキー** が必要です。

- **Safe Browsing**（フィッシング・マルウェアサイト警告）
- 同期、翻訳など

キーがない場合、Safe Browsingのサイト警告は機能しません。これは公式Chromeとの最大の差です。対策:

1. 個人利用であれば Chromium の [API Keys の手順](https://www.chromium.org/developers/how-tos/api-keys/) でキーを取得し、`config/args.local.gn`（git管理外）またはCIのSecret `EC_ARGS_LOCAL` に設定する。ただしGoogleのキーは個人の開発用途に限られ、Safe Browsingの再配布には別途Googleとの契約が必要です。
2. 配布する場合は、DNSベースのフィルタ（例: Android の「プライベートDNS」）を併用する。

## 拡張機能に関する注意

サイドチャット型拡張は、閲覧中ページの内容を読み取る強い権限（`<all_urls>`, `scripting`, `debugger` など）を要求します。信頼できる提供元のものだけをインストールしてください。

## 脆弱性の報告

このリポジトリのパッチに関する問題はIssueで報告してください。Chromium本体の脆弱性は https://issues.chromium.org/ へ。
