import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;
import Toybox.Communications;
import Toybox.Time;
import Toybox.System;
import Toybox.Timer;
import Toybox.Math;

// 画面: 上にタイマー、その下に CM の行を3つ、いちばん下に現場戻りの残り
class CmView extends WatchUi.View {

    // ===== 色(ウォッチは64色なので、近い色を使う) =====
    const C_TIMER = 0xFFFFFF;   // 上のタイマー(白)
    const C_RED = 0xFF5050;     // Q
    const C_BADGE = 0xFF3030;   // OAの札
    const C_TXT = 0xE2E8F0;     // ふつうの行の文字(ほぼ白)
    const C_WHITE = 0xFFFFFF;   // OA中の行の文字
    const C_BAND = 0x5B6472;    // OA中の行の帯
    const C_DIM = 0x64748B;     // 遅れている行、確定のOA中の時刻、つながりの表示
    const C_YEL = 0xFFF02A;     // 現場戻り
    const C_VER = 0x475569;     // いちばん上の版の番号(暗く)
    const C_BGRN = 0x5FAE6E;    // 電池 50%以上
    const C_BYEL = 0xC9A227;    // 電池 20〜49%
    const C_BRED = 0xD65A5A;    // 電池 20%未満

    // ===== 読んだデータ =====
    hidden var tOk = false;
    hidden var tRunning = false;
    hidden var tBase = 0.0d;
    hidden var tValue = 0.0d;
    hidden var rows = [];
    hidden var got = false;
    hidden var cue = null;
    hidden var cueq = null;
    hidden var everOk = false;
    hidden var lastOk = 0;

    // ===== 読みに行く順番 =====
    hidden var busy = false;
    hidden var queue = [];
    hidden var qi = 0;
    hidden var cycle = 0;
    hidden var lastFetch = -100000;

    // ===== 時計(ウォッチの時計を1秒より細かく数える) =====
    hidden var tick = null;
    hidden var lastSec = null;
    hidden var anchorMs = null;
    hidden var anchorTmr = 0;
    hidden var lastK1 = -1;
    hidden var lastK2 = -1;
    hidden var lastK3 = -1;
    var dirty = true;
    var backAt = null; // 「戻る」を1回押した時刻(2回で終了)

    // ===== サーバーとの時刻合わせ =====
    hidden var srvMs = null;
    hidden var srvTmr = 0;
    hidden var lastSync = -100000;
    hidden var best = null;
    hidden var reqT0 = 0;
    hidden var myId = null;
    hidden var pingRtt = 0;
    hidden var lastU = null;
    hidden var waiting = false;
    hidden var ignoreN = 0;
    hidden var pendU = null;
    hidden var lastCm = 0;
    hidden var syncRtt = 0; // 確認用: 時計を合わせたときの往復の時間
    hidden var pingT1 = 0;
    hidden var pingCode = null; // 確認用: 最後の ping の返事の番号

    function initialize() {
        View.initialize();
        if (Config.DEMO) {
            demo();
        }
    }

    function onShow() {
        if (tick == null) {
            tick = new Timer.Timer();
            tick.start(method(:onTick), 100, true);
        }
        lastFetch = -100000;
        dirty = true;
    }

    function onHide() {
        stop();
    }

    function stop() {
        if (tick != null) {
            tick.stop();
            tick = null;
        }
    }

    // ===== 0.1秒ごと(cmview と同じ間隔) =====
    function onTick() as Void {
        // サーバーと合わせる前の間に合わせ: ウォッチの時計の秒の変わり目を覚えておく
        var s = Time.now().value();
        if (lastSec != null && s != lastSec && anchorMs == null) {
            anchorMs = s.toDouble() * 1000.0d;
            anchorTmr = System.getTimer();
        }
        lastSec = s;

        var tm = System.getTimer();
        if (!Config.DEMO) {
            if (busy && tm - lastFetch > 15000) {
                busy = false; // 返事が来ないまま止まったとき
                if (waiting) {
                    ignoreN += 1; // あきらめた確認の返事が、あとから届いたら捨てる
                    waiting = false;
                }
            }
            if (!busy && tm - lastFetch >= 2000) {
                lastFetch = tm;
                startFetch();
            }
        }

        if (backAt != null && tm - backAt >= 2000) {
            backAt = null;
            dirty = true;
        }
        // 表示の秒が変わったときだけ描き直す(電池のため)
        var t = tsec();
        var k1 = t == null ? -1 : t.toLong();
        var k2 = (nowMs() / 1000.0d).toLong();
        // OA中の残り秒が切り替わったときも描き直す(cmview と同じ)
        var k3 = -1;
        var n = rows.size() < 3 ? rows.size() : 3;
        for (var i = 0; i < n; i++) {
            if (str(rows[i]["st"]).equals("oa")) {
                k3 = Math.ceil(remainOf(rows[i], t)).toLong();
                break;
            }
        }
        // 電池の表示は、ほかの描き直しのついでに更新される(1秒に1回以上描き直しているので十分)
        if (dirty || k1 != lastK1 || k2 != lastK2 || k3 != lastK3) {
            lastK1 = k1;
            lastK2 = k2;
            lastK3 = k3;
            dirty = false;
            WatchUi.requestUpdate();
        }
    }

    // ===== 時間 =====
    // サーバーの時刻(ミリ秒)。サーバーと合わせたあとは、ウォッチの時計を使わない
    function nowMs() {
        if (srvMs != null) {
            return srvMs + (System.getTimer() - srvTmr).toDouble();
        }
        if (anchorMs != null) {
            return anchorMs + (System.getTimer() - anchorTmr).toDouble();
        }
        return Time.now().value().toDouble() * 1000.0d;
    }

    // タイマーの秒(cmview と同じ考え方)
    function tsec() {
        if (!tOk) {
            return null;
        }
        var t = tRunning ? (nowMs() - tBase) / 1000.0d : tValue;
        if (t < 0) {
            t = 0.0d;
        }
        if (t > 359999) {
            t = 359999.0d;
        }
        return t;
    }

    // ===== Firebase を読む(数秒おき) =====
    // 時刻合わせ(ping)は cmview と同じやり方: 最初と、その後1分ごとに3回。いちばん速く返ってきたものを使う
    function startFetch() as Void {
        busy = true;
        cycle += 1;
        var q = [];
        if (srvMs == null ? System.getTimer() - lastSync > 10000 : System.getTimer() - lastSync > 60000) {
            lastSync = System.getTimer();
            best = null;
            q = ["ping", "ping", "ping"];
        }
        // ふだんは「cm が書き換わった印(u)」とタイマーだけ見る。印が変わったときだけ、cm をまるごと読む
        q.addAll(["cmu", "timer"]);
        if (cycle % 3 == 1) {
            q.addAll(["cue", "cueq"]);
        }
        queue = q;
        qi = 0;
        next();
    }

    function did() {
        if (myId == null) {
            myId = Application.Storage.getValue("did");
            if (myId == null) {
                var a = "abcdefghijklmnopqrstuvwxyz0123456789".toCharArray();
                Math.srand(System.getTimer() + Time.now().value());
                var id = "w";
                for (var i = 0; i < 7; i++) {
                    id += a[(Math.rand() % 36).abs()].toString();
                }
                myId = id;
                Application.Storage.setValue("did", myId);
            }
        }
        return myId;
    }

    function next() as Void {
        if (qi >= queue.size()) {
            busy = false;
            return;
        }
        if (queue[qi].equals("ping")) {
            // cmview と同じ書き込み: ping の下の、このウォッチ専用の場所に「サーバーの今の時刻」を入れてもらう
            reqT0 = System.getTimer();
            var url = Config.DB_URL + "/" + Config.ROOM + "/ping/" + did() + ".json";
            waiting = true;
            Communications.makeWebRequest(url, {".sv" => "timestamp"}, {
                :method => Communications.HTTP_REQUEST_METHOD_PUT,
                :headers => {"Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON},
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResp));
            return;
        }
        if (queue[qi].equals("cmu")) {
            // cm の中の u だけ読む(数字だけの返事は受け取れないので、{"u": 数字} の形で読む)
            var url = Config.DB_URL + "/" + Config.ROOM + "/cm.json";
            waiting = true;
            Communications.makeWebRequest(url, {"orderBy" => "\"$key\"", "equalTo" => "\"u\""}, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResp));
            return;
        }
        if (queue[qi].equals("pingget")) {
            // 入った時刻を読み直す(数字だけの返事はウォッチが受け取れないので、{ID: 時刻} の形で読む)
            var url = Config.DB_URL + "/" + Config.ROOM + "/ping.json";
            waiting = true;
            Communications.makeWebRequest(url, {"orderBy" => "\"$key\"", "equalTo" => "\"" + did() + "\""}, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResp));
            return;
        }
        var url = Config.DB_URL + "/" + Config.ROOM + "/" + queue[qi] + ".json";
        waiting = true;
            Communications.makeWebRequest(url, null, {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, method(:onResp));
    }

    function onResp(code, data) as Void {
        waiting = false;
        // あきらめた確認の返事が遅れて届いたら、捨てる
        if (ignoreN > 0) {
            ignoreN -= 1;
            return;
        }
        if (!busy || qi >= queue.size()) {
            return;
        }
        try {
            onResp2(code, data);
        } catch (e) {
            // 何かおかしくても落ちずに、次の回にまた試す(画面は自走を続ける)
            busy = false;
            dirty = true;
        }
    }

    function onResp2(code, data) as Void {
        var p = queue[qi];
        qi += 1;
        if (p.equals("ping")) {
            pingCode = code;
            // 書き込めたら(返事の中身は受け取れなくてもよい)、往復の時間を覚えて、すぐ読み直す
            if (code == 200 || code == -400) {
                pingRtt = System.getTimer() - reqT0;
                pingT1 = System.getTimer();
                var nq = queue.slice(0, qi);
                nq.add("pingget");
                nq.addAll(queue.slice(qi, null));
                queue = nq;
            }
            next();
            return;
        }
        if (p.equals("cmu")) {
            if (code == 200 || code == -400) {
                everOk = true;
                lastOk = System.getTimer();
                var u = (code == 200 && data instanceof Dictionary) ? num(data["u"]) : null;
                // 印が変わった、まだ一度も読んでいない、または30秒たった(念のため)ときだけ cm を読む
                if (!got || u == null || lastU == null || u != lastU || System.getTimer() - lastCm > 30000) {
                    pendU = u;
                    var nq = queue.slice(0, qi);
                    nq.add("cm");
                    nq.addAll(queue.slice(qi, null));
                    queue = nq;
                }
                dirty = true;
                next();
            } else {
                busy = false;
                dirty = true;
            }
            return;
        }
        if (p.equals("pingget")) {
            onPing(code, data);
            next();
            return;
        }
        // 空の場所は Firebase が null を返すので、-400 になることがある。それも「空」として受け取る
        if (code == 200 || code == -400) {
            if (code != 200) {
                data = null;
            }
            everOk = true;
            lastOk = System.getTimer();
            apply(p, data);
            dirty = true;
            next();
        } else {
            busy = false; // つながらないときは、次の回にまた試す
            dirty = true;
        }
    }

    function onPing(code, data) {
        if (code != 200 || !(data instanceof Dictionary)) {
            pingCode = code;
            return;
        }
        var S = num(data[did()]);
        if (S == null) {
            return;
        }
        var rtt = pingRtt;
        if (best == null || rtt < best[0]) {
            best = [rtt, S + rtt / 2.0d, pingT1];
        }
        // いちばん速かった往復で時計を合わせる
        if (best[0] < 4000) { // ガーミンは通信の往復が長いので、4秒未満なら使う(cmview は 1.5秒)
            srvMs = best[1];
            srvTmr = best[2];
            syncRtt = best[0];
            dirty = true;
        }
    }

    function apply(p, data) {
        if (p.equals("timer")) {
            tOk = true;
            if (data instanceof Dictionary) {
                tRunning = data["running"] == true;
                var b = num(data["base"]);
                var v = num(data["value"]);
                tBase = b == null ? 0.0d : b;
                tValue = v == null ? 0.0d : v;
            } else {
                tRunning = false;
                tBase = 0.0d;
                tValue = 0.0d;
            }
        } else if (p.equals("cm")) {
            got = true;
            lastU = pendU;
            lastCm = System.getTimer();
            var out = [];
            if (data instanceof Dictionary) {
                var rs = data["rows"];
                if (rs instanceof Array) {
                    for (var i = 0; i < rs.size(); i++) {
                        if (rs[i] instanceof Dictionary) {
                            out.add(rs[i]);
                        }
                    }
                } else if (rs instanceof Dictionary) {
                    for (var i = 0; i < 20; i++) {
                        var r = rs[i.toString()];
                        if (r == null) {
                            r = rs[i];
                        }
                        if (r instanceof Dictionary) {
                            out.add(r);
                        }
                    }
                }
            }
            rows = out;
        } else if (p.equals("cue")) {
            cue = (data instanceof Dictionary) ? data : null;
        } else if (p.equals("cueq")) {
            cueq = (data instanceof Dictionary) ? data : null;
        }
    }

    // 数字なら Double にする。数字でなければ null
    function num(v) {
        if (v instanceof Number || v instanceof Long || v instanceof Float || v instanceof Double) {
            return v.toDouble();
        }
        return null;
    }

    function str(v) {
        if (v == null) {
            return "";
        }
        return v.toString();
    }

    // ===== 書き方(cmview と同じ) =====
    function p2(n) {
        return n.format("%02d");
    }

    function fmt(t) {
        var n = t.toLong().toNumber();
        return p2(n / 3600) + ":" + p2((n % 3600) / 60) + ":" + p2(n % 60);
    }

    function fD(s) {
        if (s == null) {
            return "--";
        }
        var n = Math.round(s).toNumber();
        if (n < 0) {
            n = 0;
        }
        if (n < 60) {
            return n.toString() + "\"";
        }
        return (n / 60).toString() + "'" + p2(n % 60) + "\"";
    }

    function remainOf(r, t) {
        var d = num(r["dur"]);
        if (d == null) {
            d = 0.0d;
        }
        var how = str(r["how"]);
        if (how.equals("T")) {
            var at = num(r["at"]);
            if (t == null || at == null) {
                return d;
            }
            return at + d - t;
        }
        var w0 = num(r["w0"]);
        if (how.equals("W") && w0 != null) {
            return d - (nowMs() - w0) / 1000.0d;
        }
        return d;
    }

    function isLate(r, t) {
        if (!str(r["k"]).equals("F") || !str(r["st"]).equals("wait")) {
            return false;
        }
        var at = num(r["at"]);
        return at == null || (t != null && tRunning && at < t - 1);
    }

    // ===== 丸い画面で、その高さで使える左右の幅(半分) =====
    function halfW(dc, y) {
        var r = dc.getWidth() / 2.0;
        var dy = y - dc.getHeight() / 2.0;
        var v = r * r - dy * dy;
        return v > 0 ? Math.sqrt(v) : 0;
    }

    function tw(dc, s, f) {
        return dc.getTextWidthInPixels(s, f);
    }

    // 幅に入るまで後ろを切る
    function cut(dc, s, f, w) {
        while (s.length() > 0 && tw(dc, s, f) > w) {
            s = s.substring(0, s.length() - 1);
        }
        return s;
    }

    function txt(dc, x, y, f, s, col, just) {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, f, s, just | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // 太く見せる: 同じ文字を少しずらして重ねて描く(ガーミンの文字は太字を選べないため)
    function btxt(dc, x, y, f, s, col, just) {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        var j = just | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.drawText(x, y, f, s, j);
        dc.drawText(x + 1, y, f, s, j);
        if (dc.getWidth() >= 360) {
            dc.drawText(x, y + 1, f, s, j);
            dc.drawText(x + 1, y + 1, f, s, j);
        }
    }

    // 長さ(1'05" など)を、数字は数字用の文字(nf)、' と " はふつうの文字(mf)で組み立てる
    function durParts(sec) {
        var n = Math.round(sec).toNumber();
        if (n < 0) {
            n = 0;
        }
        if (n < 60) {
            return [n.toString(), "\""];
        }
        return [(n / 60).toString(), "'", p2(n % 60), "\""];
    }

    function durW(dc, parts, nf, mf) {
        var w = 0;
        for (var i = 0; i < parts.size(); i++) {
            w += tw(dc, parts[i], (i % 2 == 0) ? nf : mf) + 1;
        }
        return w;
    }

    // 右端 xR にそろえて描く
    function drawDur(dc, xR, y, parts, nf, mf, col) {
        var x = xR - durW(dc, parts, nf, mf);
        var lift = dc.getFontHeight(nf) / 5; // ' と " は少し上に
        for (var i = 0; i < parts.size(); i++) {
            var num = (i % 2 == 0);
            var f = num ? nf : mf;
            btxt(dc, x, num ? y : y - (nf == mf ? 0 : lift), f, parts[i], col, Graphics.TEXT_JUSTIFY_LEFT);
            x += tw(dc, parts[i], f) + 1;
        }
    }

    // ===== 描く =====
    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        var W = dc.getWidth();
        var H = dc.getHeight();
        var cx = W / 2;
        var sy = H / 260.0; // 260x260 を基準にした高さの倍率
        var t = tsec();

        // --- タイマー(白、太く、なるべく大きく) ---
        var ty = (52 * sy).toNumber();
        var cands = [Graphics.FONT_NUMBER_HOT, Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE];
        var tf = cands[cands.size() - 1];
        var maxW = 2 * halfW(dc, ty) - 6; // 少しでも大きい文字が入るように、幅はタイマーの真ん中の高さで測る
        for (var i = 0; i < cands.size(); i++) {
            if (tw(dc, "88:88:88", cands[i]) <= maxW) {
                tf = cands[i];
                break;
            }
        }
        if (t == null) {
            txt(dc, cx, ty, tf, "--:--:--", C_DIM, Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            btxt(dc, cx, ty, tf, fmt(t), C_TIMER, Graphics.TEXT_JUSTIFY_CENTER);
        }

        // --- CM の行(最大3) ---
        var ys = [104, 146, 173];
        var hs = [46, 26, 26];
        var n = rows.size() < 3 ? rows.size() : 3;
        if (got && n == 0) {
            txt(dc, cx, (120 * sy).toNumber(), Graphics.FONT_SMALL, "--", C_DIM, Graphics.TEXT_JUSTIFY_CENTER);
        }
        // 文字の左端と右端は、いちばん下の行(いちばん狭い)に合わせて、縦にそろえる
        var lastBot = (ys[2] + hs[2] / 2) * sy;
        var hwMin = halfW(dc, lastBot);
        var tx0 = cx - hwMin + 8;
        var tx1 = cx + hwMin - 8;
        // 2行目以降の文字の大きさは1つに決める(時刻8文字+名前+長さが入る大きさ)
        var rf = Graphics.FONT_SMALL;
        if (tw(dc, "88:88:88", rf) + tw(dc, "88'88\"", rf) + tw(dc, "PT 88", rf) + 24 > tx1 - tx0) {
            rf = Graphics.FONT_TINY;
        }
        for (var i = 0; i < n; i++) {
            drawRow(dc, rows[i], t, (ys[i] * sy).toNumber(), (hs[i] * sy).toNumber(), i == 0, tf, [tx0, tx1, rf]);
        }

        // --- 現場戻り(いちばん近いもの) ---
        drawBack(dc, t, cx, (212 * sy).toNumber(), (191 * sy).toNumber());

        // --- いちばん上: 版の番号(暗く小さく) ---
        txt(dc, cx, (16 * sy).toNumber(), Graphics.FONT_XTINY, Config.VER, C_VER, Graphics.TEXT_JUSTIFY_CENTER);

        // --- いちばん下: 時刻合わせ(またはつながりの状態) と 電池の残量 ---
        var msg = "";
        var mcol = C_DIM;
        if (!Config.DEMO) {
            var off = !everOk || System.getTimer() - lastOk > 7000;
            if (off) {
                msg = everOk ? "切断" : "接続中…";
                mcol = everOk ? C_RED : C_DIM;
            } else if (srvMs != null) {
                msg = syncRtt.toString() + "ms";
            } else {
                msg = "未同期" + (pingCode == null ? "" : " " + pingCode.toString());
            }
        }
        if (backAt != null) {
            txt(dc, cx, (238 * sy).toNumber(), Graphics.FONT_XTINY, "もう一度で終了", C_YEL, Graphics.TEXT_JUSTIFY_CENTER);
            return;
        }
        var bat = System.getSystemStats().battery;
        var bs = bat.toNumber().toString() + "%";
        var bcol = bat >= 50 ? C_BGRN : (bat >= 20 ? C_BYEL : C_BRED);
        var by = (238 * sy).toNumber();
        var fx = Graphics.FONT_XTINY;
        var fb = Graphics.FONT_TINY;
        if (tw(dc, msg, fx) + 10 + tw(dc, bs, fb) > 2 * halfW(dc, by + 8) - 10) {
            fb = fx;
        }
        var gap = msg.length() > 0 ? 10 : 0;
        var total = tw(dc, msg, fx) + gap + tw(dc, bs, fb);
        var bx = cx - total / 2;
        if (msg.length() > 0) {
            txt(dc, bx, by, fx, msg, mcol, Graphics.TEXT_JUSTIFY_LEFT);
        }
        txt(dc, bx + total, by, fb, bs, bcol, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    function drawRow(dc, r, t, yc, h, big, tf, lay) {
        var x0 = lay[0];
        var x1 = lay[1];
        var f = lay[2];
        var k = str(r["k"]);
        var st = str(r["st"]);
        var oa = st.equals("oa");
        var qoa = oa && !k.equals("F");
        var foa = oa && k.equals("F");
        var late = isLate(r, t);

        var top = yc - h / 2;
        var bot = yc + h / 2;

        // OA中は帯(帯だけは、その行で使える幅いっぱい)
        if (oa) {
            var hw = halfW(dc, yc < dc.getHeight() / 2 ? top : bot);
            var bx0 = dc.getWidth() / 2 - hw + 4;
            var bx1 = dc.getWidth() / 2 + hw - 4;
            dc.setColor(C_BAND, C_BAND);
            dc.fillRoundedRectangle(bx0, top, bx1 - bx0, h, 8);
        }
        if (qoa) {
            var bw = tw(dc, "OA", Graphics.FONT_XTINY) + 8;
            var bh = dc.getFontHeight(Graphics.FONT_XTINY) - 2;
            dc.setColor(C_BADGE, C_BADGE);
            dc.fillRoundedRectangle(x0, top - bh / 2 - 2, bw, bh, 4);
            txt(dc, x0 + bw / 2, top - 2, Graphics.FONT_XTINY, "OA", C_WHITE, Graphics.TEXT_JUSTIFY_CENTER);
        }

        var base = oa ? C_WHITE : (late ? C_DIM : C_TXT);

        // 左: Q の行は「Q」だけ。時刻つきの行は時刻(8文字ぶんの幅を最初から取っておく)
        var wL;
        if (k.equals("Q")) {
            wL = tw(dc, "Q", f);
            txt(dc, x0, yc, f, "Q", late ? C_DIM : C_RED, Graphics.TEXT_JUSTIFY_LEFT);
        } else {
            var lf = f;
            wL = tw(dc, "88:88:88", lf);
            var at = num(r["at"]);
            txt(dc, x0, yc, lf, at == null ? "--:--:--" : fmt(Math.round(at)), foa ? C_DIM : base, Graphics.TEXT_JUSTIFY_LEFT);
        }

        // 右: 長さ(OA中は残り)。入る幅を最初から取っておく
        var d = num(r["dur"]);
        var wR;
        if (oa && big) {
            // OA中の残り: タイマーとほぼ同じ大きさの太い数字。入らなければ一段小さく
            var nfs = [tf, Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE, Graphics.FONT_MEDIUM];
            var lim = (x1 - x0) * 0.55;
            var nf = nfs[nfs.size() - 1];
            for (var i = 0; i < nfs.size(); i++) {
                if (durW(dc, ["88", "'", "88", "\""], nfs[i], Graphics.FONT_LARGE) <= lim) {
                    nf = nfs[i];
                    break;
                }
            }
            var mf = (nf == Graphics.FONT_LARGE || nf == Graphics.FONT_MEDIUM) ? nf : Graphics.FONT_LARGE;
            wR = durW(dc, ["88", "'", "88", "\""], nf, mf);
            if (d != null && !(d == 0 && k.equals("F"))) {
                var rem = remainOf(r, t);
                drawDur(dc, x1, yc, durParts(rem > 0 ? Math.ceil(rem) : 0), nf, mf, C_WHITE);
            }
        } else {
            var right;
            if (d == null) {
                right = "--";
            } else if (d == 0 && k.equals("F")) {
                right = "";
            } else if (oa) {
                var rem = remainOf(r, t);
                right = fD(rem > 0 ? Math.ceil(rem) : 0);
            } else {
                right = fD(d);
            }
            wR = tw(dc, "88'88\"", f);
            txt(dc, x1, yc, f, right, base, Graphics.TEXT_JUSTIFY_RIGHT);
        }

        // 名前: 左の欄のすぐ右から。入らなければ後ろを切る
        var nx0 = x0 + wL + (k.equals("Q") ? 10 : 12);
        var nx1 = x1 - wR - 6;
        var name = str(r["name"]);
        if (name.length() == 0) {
            name = "(名前なし)";
        }
        // 確定の行は、名前だけ小さい文字にして、5文字くらい見えるようにする
        var nf = f;
        if (!k.equals("Q")) {
            var nfs = [f, Graphics.FONT_TINY, Graphics.FONT_XTINY];
            nf = nfs[nfs.size() - 1];
            for (var i = 0; i < nfs.size(); i++) {
                if (tw(dc, "編成枠とて", nfs[i]) <= nx1 - nx0) {
                    nf = nfs[i];
                    break;
                }
            }
        }
        name = cut(dc, name, nf, nx1 - nx0);
        txt(dc, nx0, yc, nf, name, base, Graphics.TEXT_JUSTIFY_LEFT);
    }

    function drawBack(dc, t, cx, yc, lineY) {
        if (t == null) {
            return;
        }
        var now = t.toLong();
        var nx = null;
        var list = [];
        if (cue instanceof Dictionary) {
            list.add(cue);
        }
        if (cueq instanceof Dictionary) {
            var vs = cueq.values();
            for (var i = 0; i < vs.size(); i++) {
                list.add(vs[i]);
            }
        }
        for (var i = 0; i < list.size(); i++) {
            var c = list[i];
            if (!(c instanceof Dictionary)) {
                continue;
            }
            var tg = num(c["target"]);
            if (str(c["label"]).equals("現場戻り") && tg != null && tg > now && (nx == null || tg < nx)) {
                nx = tg;
            }
        }
        if (nx == null) {
            return;
        }
        // 分:秒 の4桁(60分以上なら分がそのまま増える)
        var r = (nx - now).toLong().toNumber();
        var v = p2(r / 60) + ":" + p2(r % 60);

        dc.setColor(C_BAND, C_BAND);
        var hw = halfW(dc, lineY) - 30;
        dc.drawLine(cx - hw, lineY, cx + hw, lineY);

        var lf = Graphics.FONT_XTINY;
        var maxW = 2 * halfW(dc, yc + 14) - 20;
        var wl = tw(dc, "現場戻り", lf);
        var vfs = [Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE, Graphics.FONT_MEDIUM];
        var vf = vfs[vfs.size() - 1];
        for (var i = 0; i < vfs.size(); i++) {
            if (wl + 8 + tw(dc, v, vfs[i]) <= maxW) {
                vf = vfs[i];
                break;
            }
        }
        var wv = tw(dc, v, vf);
        var x = cx - (wl + 8 + wv) / 2;
        txt(dc, x, yc, lf, "現場戻り", C_YEL, Graphics.TEXT_JUSTIFY_LEFT);
        btxt(dc, x + wl + 8, yc, vf, v, C_YEL, Graphics.TEXT_JUSTIFY_LEFT);
    }

    // ===== 見本のデータ(DEMO のときだけ。はみ出しの確認用) =====
    function demo() {
        tOk = true;
        tRunning = false;
        tValue = 23.0d * 3600 + 58 * 60 + 2;
        got = true;
        everOk = true;
        rows = [
            {"k" => "Q", "st" => "oa", "name" => "PT 2", "dur" => 600, "how" => "T", "at" => tValue - 5},
            {"k" => "F", "st" => "wait", "name" => "S2 とても長い名前の確定がここに入ったとき", "at" => 86311, "dur" => 0},
            {"k" => "Q", "st" => "wait", "name" => "PT 3", "dur" => 61}
        ];
        cue = {"label" => "現場戻り", "target" => tValue + 145};
    }
}
