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
        return [view];
    }
}
