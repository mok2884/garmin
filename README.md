# CM進行(表示) ウォッチ版

cmview.html と同じ内容を、ガーミン vivoactive 4 で見るためのアプリ。読むだけで、Firebase には書かない。

- 上：タイマー
- 真ん中：CM の行（最大3つ）。名前は長ければ切る。時刻と長さは必ず全部入る幅を取ってある
- 下：現場戻りがあるときだけ、残り時間
- つながっていないときは、いちばん下に「切断」

## 作り方
GitHub に push すると、Actions が自動で `cmview.prg` を作る。実行のページの「Artifacts」からダウンロード。
`screenshots` には、シミュレーターの画面（見本データ版 demo.png と、本物のデータ版 live.png）が入る。

## ウォッチに入れる
1. ウォッチを USB で PC につなぐ
2. `cmview.prg` を、ウォッチの `GARMIN/APPS` フォルダにコピー
3. ウォッチを外すと、アプリの一覧に「CM進行」が出る

データは、ペアリングしているスマホ／iPad の Garmin Connect 経由で読む。
