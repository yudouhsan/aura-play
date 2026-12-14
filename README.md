# AuraPlay

macOS メニューバーに常駐し、YouTube / YouTube Music を単体完結の `WKWebView` バックグラウンドエンジンで再生する、**Liquid Glass & Ambient Glow**（案A）デザイン採用の洗練されたオーディオプレーヤーです。

## 主な機能

- **純正 macOS Liquid Glass ＆ 流体モーション（案A）**
  - macOS 標準 `NSGlassEffectView`（旧 OS は `NSVisualEffectView` へ自動フォールバック）＋ 1px スペキュラハイライト枠によるフローティングカード。
  - 再生中のジャケット画像からドミナントカラー2色を抽出し、アンビエント発光・クロスフェード・流体スプリングアニメーションで滑らかに演出します。
  - 上部歯車アイコン（または `⌘,`）から **Liquid Glass 設定パネル** を開き、発光強さ・メニューバー曲名・最前面ピン・ブラウザ拡大率・ランチャー呼出ホットキーを一元管理できます。
- **YouTube Music アルバム名 ＆ 1:1 トップジャケット表示**
  - `navigator.mediaSession.metadata` および YouTube Music DOM から曲名・アーティスト名に加えて**アルバム名**を抽出し、カード内および macOS コントロールセンターへ反映します。
  - Googleusercontent アートワークを `=w544-h544` の高解像度へ自動アップグレードし、通常 YouTube の 16:9 サムネイルは黒帯レターボックスを自動検出して **1:1 正方形** へ美しくセンタークロップします。
- **インタラクティブ波形シークバー（52本バー）**
  - クリックやドラッグで直感的に任意の位置へシークでき、`MM:SS` で経過・総再生時間を表示します。
- **ゼロ容量・独立 Liquid Glass Spotlight ランチャー（`⌥Space` / `⌘F`）＆ 一気通貫再生**
  - 他アプリ作業中でも **`⌥Space`**（設定で `⌥Space` / `⌥⌘M` / `⌃Space` へ切替可能）または `⌘F`／虫眼鏡アイコンで画面中央に幅 `600pt` の Spotlight 検索バーが浮かびます。
  - 曲名・アーティスト・アルバム名を入力するとリアルタイムで角丸サムネイル付き候補が表示され、`Enter` またはクリック一発で即座に AuraPlay からストリーミング再生されます（ローカルへの曲・画像ファイル保存は行わず **容量消費ゼロ**）。
  - URL スキーム `auraplay://play?q=<曲名>` にも対応しており、macOS「ショートカット」アプリ等からも検索即再生を実行できます。
  - 気に入った曲は `⌘Enter` または `♡` ボタンで 4列アルバムアート棚へ保存できます。
- **YouTube / YouTube Music 内蔵ブラウザ拡大率調整**
  - デフォルト拡大率を **65%** に最適化し、展開時の表示サイズを拡大（`440pt` 幅 × `360pt` 高さ）しました。
  - ブラウザ上部の `−` / `65%` / `＋` カプセルまたは `⌘-` / `⌘+` / `⌘0` で拡大率（45%〜110%）を変更・自動保存できます。
- **ミニ・アートウィジェット ＆ Live Pill メニューバー**
  - メニューバー上では小枠 1:1 アートワーク＋5本波形＋曲名（右クリックで表示切替可能）を表示。
  - `172×172pt` のデスクトップ浮遊「ミニ・アートウィジェット」モードへワンクリック切替、および Mac 物理メディアキー（`MPRemoteCommandCenter`）にも対応しています。

## ビルドと起動 / `/Applications` への導入

Release ビルドして `/Applications/AuraPlay.app` へインストール・起動する手順：

```bash
./build.sh --install
open /Applications/AuraPlay.app
```

ローカルビルドのみ行う場合（`--debug` で Debug ビルドも可能）：

```bash
./build.sh
open ./build/AuraPlay.app
```

ヘッドレスでの見た目確認用プレビューPNG生成：

```bash
./build/AuraPlay.app/Contents/MacOS/AuraPlay --dump-preview ./build/previews
```
