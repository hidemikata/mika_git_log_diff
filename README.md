# MikaGitLogDiff

macOS 用の軽量・高速な Git ログビューア（閲覧専用）。Swift + AppKit のみで実装し、外部依存はありません。

## 機能

- 上部に現在のブランチを表示
- コミット一覧（最新が上）：コミットグラフ／メッセージ1行／作成者／日時／ハッシュ／マージ時の親コミット
- ブランチ・タグのバッジ表示、列幅の変更・並べ替え
- コミット選択で変更ファイル一覧とコミット詳細を表示（マージコミットは比較する親を切り替え可能）
- 変更ファイルをダブルクリック（または Enter）で、画面最大サイズの差分ウィンドウを表示
  - 左右並べての比較、行内の変更箇所ハイライト、右端に変更箇所のオーバービュー
  - 「ファイル全体」／「変更箇所のみ」の切り替え
  - ドラッグでテキスト選択して `⌘C` でコピー（ダブルクリックで単語、トリプルクリックで行、`⌘A` でその側全体）
  - `⌃F`（または `⌘F`）で、最後にクリックした側（左／右）を検索。左右それぞれ独立して検索でき、`Enter` / `⇧Enter` で次／前へ
  - `ESC` で閉じる（検索欄の入力中は検索を閉じる）、`N` / `P` で次／前の変更へ移動
- UTF-8 / Shift_JIS のファイルに対応
- `⌘R` で再読み込み（アプリに戻ったとき参照が変わっていれば自動で再読み込み）

## 必要環境

- macOS 13 以降（Apple Silicon / Intel）
- git コマンド
- ビルドには Xcode または Command Line Tools（`swiftc`）

## ビルド

```sh
./build.sh          # build/MikaGitLogDiff.app を生成
./dist.sh           # 配布用 build/MikaGitLogDiff.zip を生成
```

Developer ID で署名・公証する場合:

```sh
DEVELOPER_ID="Developer ID Application: NAME (TEAMID)" NOTARY_PROFILE=profile ./dist.sh
```

## テスト

`./scripts/test.sh` で Diff・Log・Git の純ロジックをテストします。macOS と `swiftc` が必要です。AppKit 部分の UI は対象外です。

## 使い方

```sh
./mikagitlogdiff [リポジトリのパス]   # 省略時はカレントディレクトリ
```

Dock アイコンへフォルダをドロップして開くこともできます。引数なしで起動した場合は前回開いたリポジトリを開きます。

## 署名なしビルドを他の Mac で開く場合

公証されていないため Gatekeeper の警告が出ます。次のどちらかで許可してください。

```sh
xattr -dr com.apple.quarantine /Applications/MikaGitLogDiff.app
```

または「システム設定 → プライバシーとセキュリティ」で「このまま開く」を押します。

## ライセンス

[MIT License](LICENSE)
