import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;
import Toybox.System;

// CM進行(表示)をウォッチで見るためのアプリ。読むだけ。時刻合わせの ping だけ書く(cmview と同じ)
class CmApp extends Application.AppBase {
    var view = null;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
    }

    function onStop(state) {
        if (view != null) {
            view.stop();
        }
    }

    function getInitialView() {
        view = new CmView();
        return [view, new CmDelegate(view)];
    }
}

// 操作: 「戻る」は2回で終了(右スワイプも「戻る」になるので、袖が1回こすれただけでは閉じない)
class CmDelegate extends WatchUi.BehaviorDelegate {
    var view;

    function initialize(v) {
        BehaviorDelegate.initialize();
        view = v;
    }

    function onBack() {
        var now = System.getTimer();
        if (view.backAt != null && now - view.backAt < 2000) {
            return false; // 2秒以内の2回目: いつもどおり閉じる
        }
        view.backAt = now; // 1回目: 閉じずに「もう一度で終了」と出す
        view.dirty = true;
        WatchUi.requestUpdate();
        return true;
    }
}
