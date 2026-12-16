import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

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
        return [view, new CmDelegate()];
    }
}

// 操作: 右スワイプの「戻る」は無視する(袖が触れて閉じないように)。閉じるのはボタンだけ
class CmDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onSwipe(evt) {
        if (evt.getDirection() == WatchUi.SWIPE_RIGHT) {
            return true; // ここで受け止めて、何もしない
        }
        return false;
    }
}
