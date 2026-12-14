# AuraPlay

macOS のメニューバーに常駐する、YouTube / YouTube Music 対応のオーディオプレーヤーです。作業を邪魔せず、ショートカット一つで検索から再生・ミニウィジェット表示までシームレスに操作できます。

> A sleek macOS menu bar audio player for YouTube and YouTube Music.

![AuraPlay Main](docs/images/main.png)

<details>
<summary>スクリーンショット（Spotlight 検索・ミニウィジェット・設定・メニューバー）</summary>

| Spotlight 検索 (`⌥Space`) | ミニウィジェット |
| --- | --- |
| ![Search](docs/images/search.png) | ![Mini Player](docs/images/mini.png) |

| 設定画面 (`⌘,`) | メニューバー表示 |
| --- | --- |
| ![Settings](docs/images/settings.png) | ![Menu Bar](docs/images/menubar.png) |

</details>

## 主な機能

- **メニューバー常駐 & 波形シークバー**: 再生中のアートワーク・曲名・アルバム名を表示し、52 本の波形バーをドラッグして直感的にシークできます。
- **Spotlight ランチャー (`⌥Space`)**: 他アプリで作業中でも、画面中央の検索バーから曲名・アーティスト名を検索してそのまま再生できます（URL スキーム `auraplay://play?q=<曲名>` にも対応）。
- **お気に入りアルバム棚**: `♡` ボタンまたは `⌘↩` でお気に入りの曲を保存し、いつでもワンクリックで再生できます。
- **ミニウィジェット & メディアキー対応**: 172×172pt の小型フローティングプレイヤーへの切り替えや、Mac 本体の再生／曲送りキーに対応しています。
- **内蔵ブラウザ & ズーム調整**: YouTube / YouTube Music にログインしてプレイリストを再生でき、`⌘-` / `⌘+` で見やすい倍率に調整できます。

## ショートカット

| 操作 | ショートカット |
| --- | --- |
| Spotlight ランチャーを開く | `⌥Space`（設定で変更可） |
| プレーヤー内で検索 | `⌘F` |
| お気に入りに保存して再生 | `⌘↩` |
| 設定を開く | `⌘,` |
| 内蔵ブラウザの拡大率変更 | `⌘-` / `⌘+` / `⌘0` |

## ビルド・起動方法

macOS 14 以降と Swift 6 以降の環境（Xcode または Command Line Tools）でビルドできます。

```sh
./build.sh
open build/AuraPlay.app
```

`/Applications` へインストールして起動する場合：

```sh
./build.sh --install
open /Applications/AuraPlay.app
```

## ライセンス

[MIT License](LICENSE)
