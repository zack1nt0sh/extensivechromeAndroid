# iPad版（WebKit試作）を実機で試す手順 — 協力者向け

ExtensiveBrowser は、Safari と同じエンジン（WebKit）で Chrome 拡張機能を動かす iPad 用ブラウザの試作です。
iPad の実機で動くかどうかの確認にご協力ください。

## 必要なもの

| もの | 条件 |
|---|---|
| iPad | **iPadOS 18.4 以降**（設定 → 一般 → 情報 で確認） |
| Mac | Apple シリコン or Intel。方法Bでは Xcode が入る空き容量（約 40GB）が必要 |
| Apple ID | **無料のもので OK**（有料の開発者登録は不要） |
| USB ケーブル | iPad と Mac をつなぐもの |

> 無料の Apple ID で入れたアプリは **7 日で起動できなくなります**。そのときは同じ手順で入れ直してください（データは残ります）。

---

## 方法A：ビルド済みのアプリを入れる（かんたん・おすすめ）

ビルドは GitHub 上で自動で行われているので、ダウンロードして入れるだけです。

1. **アプリを入手**
   [Releases](https://github.com/zack1nt0sh/extensivechromeAndroid/releases) で、名前が `webkit-v` で始まる一番新しいものを開き、
   `ExtensiveBrowser-<バージョン>-unsigned.ipa` をダウンロードします。
2. **Sideloadly をインストール**（無料）： https://sideloadly.io/ から Mac 版を入れます。
3. **iPad を Mac に USB でつなぎ**、iPad 側で「このコンピュータを信頼」をタップします。
4. Sideloadly に `.ipa` をドラッグし、**Apple ID** を入力して **Start** を押します。
   （2 ファクタ認証のコードを聞かれたら入力します）
5. iPad で次の 2 つを設定します。
   - **設定 → プライバシーとセキュリティ → デベロッパモード** をオン（再起動を求められます）
   - **設定 → 一般 → VPN とデバイス管理** で、自分の Apple ID を選んで「信頼」
6. ホーム画面の **ExtensiveBrowser** を起動します。

---

## 方法B：ソースコードから自分でビルドする（開発に参加する場合）

1. **Xcode をインストール**：Mac の App Store から（無料・数十 GB）。一度起動して、追加コンポーネントのインストールを済ませます。
2. **Homebrew と XcodeGen をインストール**（ターミナルで）：

   ```bash
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   ```

   ```bash
   brew install xcodegen
   ```

3. **ソースを取得して Xcode プロジェクトを作る**：

   ```bash
   git clone https://github.com/zack1nt0sh/extensivechromeAndroid.git
   ```

   ```bash
   cd extensivechromeAndroid/ios-webkit && xcodegen generate && open ExtensiveBrowser.xcodeproj
   ```

4. **署名の設定**（Xcode）：
   - Xcode → Settings → Accounts で、自分の Apple ID を追加
   - 左のプロジェクト → ターゲット **ExtensiveBrowser** → **Signing & Capabilities**
     - **Team**：自分の名前（Personal Team）を選ぶ
     - **Bundle Identifier**：他人と重ならないよう、例えば `com.自分の名前.extensivebrowser` に変更
5. **iPad を USB でつなぎ**、Xcode 上部の実行先で自分の iPad を選んで **▶（Run）**。
6. 初回は方法Aの手順5（デベロッパモード・信頼）を iPad で行い、もう一度 ▶ を押します。

> `xcodegen generate` をやり直すと、手順4の署名設定がリセットされるので再設定してください。

---

## 試してほしいこと（チェックリスト）

1. **普通に使えるか**：アドレスバーで検索・URL 入力、タブの追加（右上の ⧉）、戻る/進む。
2. **拡張機能のインストール**：右上のパズルアイコン → **ウェブストアから追加…** → Chrome ウェブストアの拡張機能ページの URL を貼り付け
   - 例：ChatGPT 拡張機能
     `https://chromewebstore.google.com/detail/chatgpt/hehggadaopoacecdllhhajmbjkdcmajg`
3. **サイドパネル**：ツールバーに出た拡張機能のアイコンをタップ → 画面右にパネルが開くか
4. **ログインとチャット**：パネルの **Open ChatGPT** でタブにログインし、パネルに戻って **Try again** → サイドパネルでチャットできるか
   - Google アカウントでのログインがアプリ内で拒否される場合は、**メールアドレスでのログイン**を試してください
5. **縦向き・横向き**、**Split View / Slide Over** で表示が崩れないか
6. 余裕があれば、ほかの拡張機能（Claude など）も同じように

## 結果の送り方

[Issues](https://github.com/zack1nt0sh/extensivechromeAndroid/issues) に新しい Issue を作り、次を書いてください（GitHub アカウントが必要です）。

- iPad の機種と iPadOS のバージョン
- 試した拡張機能
- うまくいったこと / いかなかったこと（**スクリーンショット**があると助かります）
- エラーメッセージ（アプリに表示された文言そのまま）

**注意**：スクリーンショットにチャットの内容やメールアドレスなどの個人情報が写っていたら、隠してから貼ってください（Issue は誰でも見られます）。

## 補足

- このアプリは試作です。普段使いのブラウザやパスワード管理には使わないでください。
- エンジンは iPad の WebKit（Safari と同じ）なので、セキュリティ更新は iPadOS のアップデートで適用されます。
- Chrome 専用の機能（ページデバッガなど）を使う拡張機能の一部の機能は動きません。
