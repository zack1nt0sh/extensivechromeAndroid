# Chromium更新手順

## 自動フロー（通常はこれだけ）

```
upstream-watch (6時間ごと, GitHubホスト型ランナー)
  1. VersionHistory API で Chrome安定版(Android)の最新版を取得
  2. 新しければ verify_patches.py でパッチ適用可否を確認（必要なファイルだけ取得、数秒）
  3a. 全パッチOK  -> config/chromium_version を更新するPRを自動作成
  3b. 失敗        -> 「Patches need rebase for <ver>」Issueを自動作成
PRをマージ -> build ワークフロー（GitHub標準ランナー、多段）がビルド・署名・GitHub Release公開
```

Chrome安定版は通常1〜2週間ごと（緊急のセキュリティ修正はそれ以上の頻度）で更新されます。PRをマージするだけで追従できます。

利用者側の自動更新には、GitHub Releasesを監視できる [Obtainium](https://github.com/ImranR98/Obtainium) などが使えます。

## 手動で確認する

```bash
python3 scripts/check_upstream.py
```

```bash
python3 scripts/verify_patches.py 161.0.8217.40
```

## パッチが当たらなくなったとき（3bの場合）

ビルドマシンで:

```bash
scripts/sync.sh && scripts/apply_patches.sh
```

```bash
scripts/refresh_patches.sh <新バージョン>
```

競合が出たら `chromium/src` で解消して `git rebase --continue` し、次を実行します。

```bash
scripts/export_patches.sh <新バージョン>
```

`patches/` と `config/chromium_version` が更新されるので、コミットしてPRにします。

## パッチを追加・変更する

1. `scripts/sync.sh && scripts/apply_patches.sh` でブランチ `extensive/<version>` を用意
2. `chromium/src` で変更し、**1目的1コミット**でコミット（コミットメッセージに理由を書く）
3. `scripts/export_patches.sh <version>` で `patches/` に書き出す
4. `python3 scripts/verify_patches.py` で確認してPR

パッチは前後1行の文脈で書き出します（`EC_PATCH_CONTEXT`）。上流の無関係な変更に強くなる反面、誤適用の可能性がわずかに増えるため、ビルド（コンパイル）とテストで必ず確認します。
