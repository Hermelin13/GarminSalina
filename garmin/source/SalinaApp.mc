import Toybox.Application;
import Toybox.WatchUi;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Time;

class SalinaApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }
    function getInitialView() {
        var view = new SalinaView();
        return [view, new SalinaDelegate(view)];
    }
    function getGlanceView() { return [new SalinaGlance()]; }
}

(:glance)
class SalinaGlance extends WatchUi.GlanceView {
    function initialize() { GlanceView.initialize(); }
    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE,Graphics.COLOR_BLACK);dc.clear();
        dc.setColor(Graphics.COLOR_RED,Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(0,0,4,dc.getHeight());
        dc.setColor(Graphics.COLOR_WHITE,Graphics.COLOR_TRANSPARENT);
        dc.drawText(12,1,Graphics.FONT_SMALL,"ŠALINA BRNO",Graphics.TEXT_JUSTIFY_LEFT);
        var label="Otevři pro odjezdy";
        var saved=Application.Storage.getValue("lastGlance");
        if(saved != null && saved instanceof Dictionary) {
            var age=Time.now().value()-saved["generated"];
            var dep=saved["departure"]-Time.now().value();
            if(age>=0 && age<=120 && dep>=0 && (saved["observed"]==null || Time.now().value()-saved["observed"]<=120)) {
                label=saved["line"]+" · "+((dep+59)/60).toString()+" min · "+saved["source"];
            } else {label="Otevři pro aktualizaci";}
        }
        dc.drawText(12,dc.getHeight()/2,Graphics.FONT_TINY,label,Graphics.TEXT_JUSTIFY_LEFT);
    }
}
