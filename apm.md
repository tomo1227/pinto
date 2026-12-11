# Pinto の Copilot スキル

Pinto の開発で使える Copilot スキルを、依頼の入力例とともに紹介します。

## スキルの使い方

VS Code で Pinto のリポジトリを開きます。

1. Copilot Chat の入力欄に `/` を入力します。
2. 候補からスキルを選びます。
3. コマンド名に続けて依頼を書き、送信します。

スキルのファイルは [`.agents/skills/`](./.agents/skills/) にあります。APM（Agent Package Manager）で依存関係を復元するには、APM をインストールした環境で、リポジトリのルートから次のコマンドを実行します。

```sh
apm install
```

依存関係の定義は [`apm.yml`](./apm.yml)、解決済みのバージョンやコミットは [`apm.lock.yaml`](./apm.lock.yaml) を参照してください。

## APM・Git

依存関係を管理するときや、コミットを作成するときに使います。

| コマンド | 説明 | 入力例 |
| --- | --- | --- |
| `/apm-usage` | APM の設定や依存関係の復元、エラーの調査 | `/apm-usage ロックファイルに記録された依存関係を復元する手順を教えて` |
| `/git-commit` | 指定した変更をコミット | `/git-commit 今回のドキュメント変更だけコミットして。push はしないで` |

## 文書・図解

日本語の文章や開発者向けの手順書を整えるとき、Markdown に図を加えるときに使います。

| コマンド | 説明 | 入力例 |
| --- | --- | --- |
| `/natural-japanese` | 日本語の技術文書や記事を執筆・推敲 | `/natural-japanese この案内の内容を変えず、読みやすい日本語に直して` |
| `/technical-documentation` | 開発者向け文書の構成や手順を確認・改善 | `/technical-documentation README の手順を初めて参加する開発者向けに見直して` |
| `/documd-visuals` | Markdown に図やグラフを作成 | `/documd-visuals 画像を書き出す処理の流れを Markdown で図にして` |

## Swift・SwiftUI

Swift のコード設計や SwiftUI のビューのレビューに使います。

| コマンド | 説明 | 入力例 |
| --- | --- | --- |
| `/write-swift` | Swift の型設計・並行処理・テスト | `/write-swift この非同期処理のデータ競合を確認して` |
| `/swiftui-pro` | SwiftUI の API やアクセシビリティをレビュー | `/swiftui-pro LibraryWallCard.swift の VoiceOver 対応をレビューして` |
| `/swiftui-performance-audit` | SwiftUI の描画やスクロールが遅い原因を調査 | `/swiftui-performance-audit ライブラリのスクロールがカクつく原因を調べて` |
| `/swiftui-view-refactor` | SwiftUI のビューを整理 | `/swiftui-view-refactor EditorView.swift を挙動を変えずに分割して` |
| `/swiftui-iphone-duo` | iPhone Duo の画面サイズとレイアウトに対応 | `/swiftui-iphone-duo 外側・内側の画面に編集画面が収まるか確認して` |
| `/swiftui-liquid-glass` | Liquid Glass を実装・レビュー | `/swiftui-liquid-glass ツールバーのガラス表現をレビューして` |

## Axiom

[Axiom](https://github.com/CharlesWiltgen/axiom) の Codex 向けスキルから、Pinto では次の7個を個別に導入しています。

| コマンド | 説明 | 入力例 |
| --- | --- | --- |
| `/axiom-swift` | Swift の言語機能や標準 API の使い方を確認 | `/axiom-swift このデータ型のコピーを減らす方法を調べて` |
| `/axiom-swiftui` | SwiftUI の状態管理やレイアウトを見直す | `/axiom-swiftui 画像プレビューの状態管理を見直して` |
| `/axiom-concurrency` | Swift の並行処理を設計・診断 | `/axiom-concurrency 画像処理タスクで出る Sendable の警告を調べて` |
| `/axiom-graphics` | Metal やシェーダーの実装と診断 | `/axiom-graphics 画像合成を Metal で処理する場合の設計を比較して` |
| `/axiom-performance` | CPU やメモリのボトルネックを調査 | `/axiom-performance 画像の書き出し中のメモリ使用量を調べて` |
| `/axiom-testing` | Swift Testing や XCTest でテストを設計 | `/axiom-testing 画像比較結果の回帰テストを設計して` |
| `/axiom-build` | Xcode のビルドや Swift Package Manager の問題を診断 | `/axiom-build Xcode のビルドエラーの原因を調べて` |

## ASO・アプリマーケティング

ASO とモバイルアプリの成長施策を検討するときに使います。用途が分からない場合は `/aso-router` に依頼すると、適切な専門スキルへ案内します。

| コマンド | 説明 | 入力例 |
| --- | --- | --- |
| `/aso-router` | 自然な依頼を ASO 専門スキルへ振り分ける | `/aso-router メインスキルのASOスコアを改善したい。どのスキルを使えばいい？` |
| `/aso-audit` | App Store の掲載品質を10項目で診査 | `/aso-audit App ID 1617391485 のHealth & Fitnessアプリを監査して` |
| `/keyword-research` | 検索ボリュームと難易度からキーワード候補を調査 | `/keyword-research 瞑想アプリの主要キーワードを調べて` |
| `/metadata-optimization` | タイトル、サブタイトル、キーワード欄、説明文を改善 | `/metadata-optimization 現在のメタデータを3案にして` |
| `/competitor-analysis` | 競合のキーワード、画像、ポジショニングを比較 | `/competitor-analysis 上位5アプリとキーワード差分を比較して` |
| `/seasonal-aso` | 季節イベントに合わせたキーワードと掲載更新を計画 | `/seasonal-aso クリスマス前に向けたASO計画を作って` |

## UI・アニメーション

Web サイトのデザインや操作、アニメーションの実装・レビューなどに使います。

| コマンド | 説明 | 入力例 |
| --- | --- | --- |
| `/frontend-design` | Web ページの見た目や導線を設計 | `/frontend-design サポートサイトのトップページで、使い方ガイドを見つけやすくして` |
| `/ask-emil` | UI の課題に合うスキルを選ぶ | `/ask-emil メニューの開閉を自然にしたい。どのスキルが合う？` |
| `/emil-design-eng` | ボタンやメニューの操作感を磨く | `/emil-design-eng モバイルメニューの押下時の反応を見直して` |
| `/apple-design` | Apple の UI 設計原則を Web に応用 | `/apple-design Web のパネルに奥行きと一貫した動きを持たせて` |
| `/mobile-native` | スマホでの Web の使い勝手を改善 | `/mobile-native iPhone でサイトのメニューが操作しづらい原因を調べて` |
| `/break-ui` | 長文や空データで UI の崩れを検証 | `/break-ui 空の一覧と長いタイトルでレイアウトを確認して` |
| `/prototype` | UI の複数案を試作して比較 | `/prototype サイトのトップ見出しを3案試作して` |
| `/pick-ui-library` | Web UI ライブラリを選定 | `/pick-ui-library キーボード操作に対応したメニュー用ライブラリを比較して` |
| `/ask-sonner` | React の Sonner トーストを実装・調査 | `/ask-sonner 保存に失敗したときだけトーストを出したい` |
| `/learn-taste` | デザイン修正で得た判断をルール化 | `/learn-taste 今回のボタン修正から再利用できるルールをまとめて` |
| `/animate` | Web のアニメーションを実装 | `/animate Web のメニューを自然に開閉させて` |
| `/animate-expo` | React Native / Expo のアニメーションを実装 | `/animate-expo Expo のシートをスワイプで閉じられるようにして` |
| `/choreograph` | 複数の要素の動きを調整 | `/choreograph 見出しとカードが順に現れるようにして` |
| `/gestures` | ドラッグやスワイプを実装・改善 | `/gestures Web のドロワーを指に追従させて` |
| `/animation-performance` | Web アニメーションのフレーム落ちを調査 | `/animation-performance メニューを開くときのカクつきを調べて` |
| `/animation-vocabulary` | 動きの用語を調べる | `/animation-vocabulary スクロールの端で伸びて戻る動きの名前は？` |
| `/review-animations` | 既存のアニメーションをレビュー | `/review-animations モバイルメニューの開閉をレビューして。変更はしないで` |
| `/improve-animations` | 画面全体の動きを監査し、改善計画を作る | `/improve-animations サイト全体の動きを監査し、改善点を優先順にまとめて` |
| `/find-animation-opportunities` | 動きを追加すると役立つ箇所を提案 | `/find-animation-opportunities サイトで動きを足すと操作が分かりやすくなる箇所を探して` |
| `/remove-animations` | 不要なアニメーションを削除 | `/remove-animations 繰り返し操作の邪魔になるアニメーションを削除して` |
