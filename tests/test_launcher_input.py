"""Exercise the real launcher tap routing and keyboard handlers under native Qt."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

from test_qml_input import environment

ROOT = Path(__file__).resolve().parents[1]
LAUNCHER = ROOT / 'config/quickshell/rice-shell/launcher'


@unittest.skipUnless(shutil.which('c++') and shutil.which('pkg-config'), 'Qt development tools required')
class LauncherInputTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        flags = subprocess.run(['pkg-config', '--cflags', '--libs', 'Qt6Quick', 'Qt6Qml', 'Qt6Test'],
                               capture_output=True, text=True)
        if flags.returncode:
            raise unittest.SkipTest('Qt development packages unavailable')
        cls.temp = tempfile.TemporaryDirectory(prefix='launcher-input-')
        cls.addClassCleanup(cls.temp.cleanup)
        base = Path(cls.temp.name)
        (base / 'launcher').mkdir()
        (base / 'theme').mkdir()
        (base / 'settings').symlink_to(LAUNCHER.parent / 'settings', target_is_directory=True)
        for script in LAUNCHER.glob('*.js'):
            shutil.copy2(script, base / 'launcher')
        (base / 'launcher/LauncherCalculator.qml').write_text('''
            import QtQuick
            import "QuickActions.js" as QuickActions
            Item {
                property bool active
                property bool preferArithmetic
                property string expression
                readonly property var result: QuickActions.calculate(expression)
            }
        ''')
        components = {
            "UniversalSources": '''
                property bool active
                property bool warm
                property var search
                property var store
                property var statuses
                property var availability
                property var calculation
                property bool clipboardAvailable
                property var clipboardIndex
                property var emojiIndex
                property bool loading
                property string error
                property var lateRows: []
                property bool systemEnabled: true
                function enabled(kind) { return kind !== "system" || systemEnabled; }
                function matches(apps) {
                    return (calculation && !calculation.disabled
                        ? apps.concat({item: calculation, score: -1}) : apps).concat(lateRows);
                }
            ''',
            "UniversalActions": '''
                property var launcher
                property var sources
                function captureOrigin() {}
                function startApplication(context, id) {
                    launcher.launches++;
                    if (!id) launcher.terminalCommand = context.command[context.command.length - 1];
                    launcher.dismiss();
                }
                function canPreview(item) { return !!item && launcher.allowPreview; }
                function primaryLabel(item) { return "Open"; }
                function activate(item) {
                    if (item.kind === "calculator") launcher.copyResultRequested(item.value, item.expression);
                }
                function entries(app) {
                    return [{kind: "desktop-action", id: "app-open", name: "Open " + app.name + " Tiếng Việt, đường đi",
                             perform: () => launcher.launchApp(app)},
                            {kind: "desktop-action", id: "app-review", name: "Review item",
                             aliases: "Kiểm tra mục", confirm: true, perform: () => launcher.reviews++},
                            {kind: "desktop-action", id: "app-move", name: "Move to workspace",
                             perform: () => launcher.enterActionPage("workspaces")}];
                }
                function workspaceActions(app) {
                    return [{kind: "desktop-action", id: "workspace:2", name: "Workspace 2", perform: () => {}}];
                }
            ''',
            "UniversalPreview": '''
                property var result
                property var exclusions
                property bool reducedMotion
                property bool canOpen
                property int lastPreviewKey
                function setSelection(rows, index) { result = rows[index]; }
                function navigateKey(key) {
                    if (![Qt.Key_PageUp, Qt.Key_PageDown, Qt.Key_Left, Qt.Key_Right].includes(key)) return false;
                    lastPreviewKey = key;
                    return true;
                }
                signal closed()
                signal fileChanged(var row)
                signal openRequested(var row)
            ''',
        }
        for name, properties in components.items():
            (base / f'launcher/{name}.qml').write_text(f'import QtQuick\nItem {{{properties}}}\n')
        (base / 'theme/qmldir').write_text('singleton Tokens 1.0 Tokens.qml\n')
        colors = ('background', 'surface_high', 'outline', 'accent', 'text_primary', 'text_secondary',
                  'panelFill', 'cardFill', 'panelLine', 'hoverFill', 'selectedFill', 'focus_ring')
        sizes = dict(cardRadius=14, controlRadius=9, panelRadius=20, spaceLg=16, spaceMd=12, spaceSm=8, fastMotion=120,
                     popupEnterMotion=165, surfaceMotion=200, pressMotion=70, textBody=13, textSection=14, textSmall=12, textTitle=20)
        declarations = [f'property color {name}: "#888888"' for name in colors]
        declarations.extend(f'property int {name}: {value}' for name, value in sizes.items())
        declarations += ['property string fontFamily: "Noto Sans"',
                         'property string iconFamily: "JetBrainsMono Nerd Font"']
        schemes = json.loads((ROOT / 'config/rice/theme/neutral.json').read_text())
        (base / 'theme/Tokens.qml').write_text('pragma Singleton\nimport QtQuick\nQtObject {\n'
                                                'property string mode: "dark"\nreadonly property bool dark: mode === "dark"\n'
                                                'property color accent_focus: dark ? "#b9a9f0" : "#584278"\n'
                                                'readonly property var schemes: (' + json.dumps(schemes) + ')\n'
                                                'function fixedColors(mode) { return schemes[mode].neutral }\n'
                                                + '\n'.join(declarations) + '\n}')
        (base / 'launcher/icons').mkdir()
        # Synthetic icons have unique sources and colors; never read the host icon theme.
        for i, hue in enumerate(('#e5b071', '#8daaf6', '#9cccb8', '#bb9ff0', '#86b9df',
                                 '#f0c68b', '#e4a0ba', '#c8c8c8', '#a4cfbf')):
            (base / f'launcher/icons/fixture-{i}.svg').write_text(
                f'<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">'
                f'<rect x="2" y="2" width="36" height="36" rx="9" fill="{hue}" fill-opacity=".25"/>'
                f'<path d="M12 20h16M20 12v16" fill="none" stroke="{hue}" stroke-width="2.5" '
                f'stroke-linecap="round"/><circle cx="20" cy="20" r="13" fill="none" stroke="{hue}"/></svg>')
        source = (LAUNCHER / 'Launcher.qml').read_text()
        source = source.replace('import Quickshell\n', 'import QtQuick.Window\n')
        source = source.replace('import Quickshell.Wayland\n', '')
        source = source.replace('PanelWindow {', 'Window {', 1)
        source = re.sub(r'^    (?:required property ShellScreen targetScreen|screen: targetScreen|'
                        r'exclusiveZone:.*|WlrLayershell\..*)\n', '', source, flags=re.M)
        source = re.sub(r'    anchors \{.*?\n    \}\n', '', source, count=1, flags=re.S)
        source = re.sub(r'    mask: Region \{.*?\n    \}\n', '', source, count=1, flags=re.S)
        source = re.sub(r'    readonly property var allApps:.*\n',
                        '    readonly property var allApps: testEntries\n', source)
        source = source.replace('Quickshell.', 'fakeShell.')
        source = source.replace("ScriptModel { values: Array.from({length: appList.rowCount}, (_, i) => i) }", "appList.rowCount")
        source = source.replace('id: launcherWindow', '''id: launcherWindow
    width: 900; height: 760
    property int launches: 0
    property bool allowPreview: false
    property bool lightMode: false
    onLightModeChanged: Tokens.mode = lightMode ? "light" : "dark"
    property alias testSystemEnabled: sources.systemEnabled
    readonly property color testAccent: Tokens.accent_focus
    function populateIconApps() {
        testEntries = ["Archive", "Browser", "Calculator", "Editor", "Files", "Notes", "Photos", "Terminal", "Video"]
            .map((name, i) => ({id: "fixture-" + i, name: name,
                    icon: Qt.resolvedUrl("icons/fixture-" + i + ".svg").toString()}));
    }
    property string nextMotionPose: ""
    function motionPose() {
        const highlight = appList.highlightItem;
        const row = appList.currentItem;
        return JSON.stringify({
            bodyHeight: card.bodyHeight,
            bodyTarget: Math.min(card.availableBodyHeight, card.listHeight),
            openProgress: card.openProgress,
            highlightY: highlight?.y,
            highlightTarget: row ? row.y + row.topInset : 0,
            visible: visible,
            closing: closing,
            revealing: reveal.running,
            cardEnabled: card.enabled
        });
    }
    function reduceAtNextUpdate() {
        nextMotionPose = "";
        reduceMotion = true;
        Qt.callLater(() => { nextMotionPose = motionPose(); });
    }
    property string terminalCommand: ""
    property int resultCount: filteredApps.length
    property alias testSourceLoading: sources.loading
    property int copies: 0
    property string copied: ""
    property int actions: 0
    property int reviews: 0
    property string firedAction: ""
    onCopyResultRequested: (result) => { copies++; copied = result; }
    onQuickActionRequested: (action) => { actions++; firedAction = action; }
    readonly property var initialApps: [
        {id:"Alacritty", name:"Alacritty", command:["alacritty"], execute:function(){}},
        {id:"kitty", name:"kitty", command:["kitty"], execute:function(){},
         comment:"Fast, feature-rich terminal emulator with a sufficiently long description ".repeat(3)}
    ]
    property var testEntries: initialApps
    function removeLastApp() { testEntries = testEntries.slice(0, -1); }
    function restoreApps() { testEntries = initialApps; }
    function showLateResult() {
        sources.lateRows = [{item: {id: "files:late", kind: "files", universal: true,
                                   name: "kitty"}, score: -2}];
    }
    function clearLateResult() { sources.lateRows = []; }
    function populateApps() {
        testEntries = initialApps.concat(Array.from({length: 16}, (_, i) => ({id:"app" + i, name:"App " + i})));
    }
    function replaceFirstApp() {
        testEntries = [{id:"firefox", name:"Another App", command:["another"], execute:function(){}}, testEntries[1]];
    }
    QtObject { id: fakeShell
        function env(name) { return name === "HOME" ? "/tmp" : "kitty"; }
        function execDetached(context) {
            launcherWindow.launches++;
            if (Array.isArray(context) && context[context.length - 2] === "-c")
                launcherWindow.terminalCommand = context[context.length - 1];
        }
        function iconPath(name) { return ""; }
    }
''', 1)
        source = source.replace('color: "transparent"', 'color: "#151821"', 1)
        for name in ('headerSurface', 'selectionHighlight', 'homeTiles'):
            source = source.replace(f'id: {name}', f'id: {name}\nobjectName: "{name}"', 1)
        source = source.replace('id: tile', 'id: tile\nobjectName: "appTile" + index', 1)
        source = source.replace('anchors.horizontalCenter: parent.horizontalCenter\n                                        width: 30',
                                'objectName: "tileIcon" + tile.index\nanchors.horizontalCenter: parent.horizontalCenter'
                                '\n                                        width: 30', 1)
        source = source.replace('text: tile.modelData.name', 'objectName: "tileLabel" + tile.index\ntext: tile.modelData.name', 1)
        source = source.replace('id: resultIcon', 'id: resultIcon\nobjectName: "resultIcon" + appDelegate.index', 1)
        source = source.replace('keys: "↵"', 'objectName: "primaryHint"\nkeys: "↵"', 1)
        source = source.replace("id: previewLoader", 'id: previewLoader\nobjectName: "previewPane"', 1)
        source = source.replace('id: searchInput', 'id: searchInput\nobjectName: "launcherSearch"', 1)
        source = source.replace('id: card', 'id: card\nobjectName: "launcherCard"', 1)
        source = source.replace('id: appList', 'id: appList\nobjectName: "launcherList"', 1)
        source = source.replace('text: appDelegate.detail.replace',
                                'objectName: "resultSummary" + appDelegate.index\ntext: appDelegate.detail.replace', 1)
        source = source.replace('id: scopePicker', 'id: scopePicker\nobjectName: "launcherScope"', 1)
        source = source.replace('id: scopeOption', 'id: scopeOption\nobjectName: "scopeOption" + index', 1)
        source = source.replace('id: appDelegate', 'id: appDelegate\nobjectName: "appRow" + index', 1)
        source = source.replace('id: emptyState', 'id: emptyState\nobjectName: "launcherEmpty"', 1)
        (base / 'launcher/main.qml').write_text(source)
        cpp = r'''
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQmlEngine>
#include <memory>
#include <QQuickWindow>
#include <QInputMethodEvent>
#include <QQuickItem>
#include <QTest>
#include <QJsonObject>
#include <QJsonDocument>
#include <functional>
#include <cstdio>
#include <cmath>
int main(int argc, char **argv) {
 QGuiApplication app(argc, argv); QQmlEngine engine;
 QQmlComponent component(&engine, QUrl::fromLocalFile(argv[1]));
 std::unique_ptr<QObject> root(component.createWithInitialProperties({{"reduceMotion", true}}));
 auto w=qobject_cast<QQuickWindow*>(root.get());
 if(!w) {
    fprintf(stderr, "%s", qPrintable(component.errorString()));
    return 2;
 }
 std::function<QQuickItem*(QQuickItem*,QString)> findItem = [&](QQuickItem* item, QString name)->QQuickItem* {
   if(item->objectName()==name) return item;
   for(auto child:item->childItems()) if(auto found=findItem(child,name)) return found;
   return nullptr;
 };
 auto open=[&](){QMetaObject::invokeMethod(w,"toggle"); QTest::qWait(220);};
 QJsonObject rows;
 open(); auto row=findItem(w->contentItem(),"appRow0"); if(!row) return 3;
 auto center=row->mapToScene(QPointF(row->width()/2, row->height()/2));
 QTest::mousePress(w,Qt::LeftButton,Qt::NoModifier,center.toPoint());
 QMetaObject::invokeMethod(w,"replaceFirstApp"); QTest::qWait(40);
 QTest::mouseRelease(w,Qt::LeftButton,Qt::NoModifier,center.toPoint()); QTest::qWait(20);
 rows["changedRowDoesNotLaunch"]=row->property("text").toString()=="Another App"
    && w->isVisible() && w->property("launches").toInt()==0;
 QMetaObject::invokeMethod(w,"restoreApps"); QTest::qWait(40);
 QTest::mouseClick(w,Qt::RightButton,Qt::NoModifier,center.toPoint()); QTest::qWait(40);
 rows["rightClickOpensActions"]=!w->property("contextApp").isNull();
 QTest::keyClick(w,Qt::Key_Escape);
 QTest::mouseClick(w,Qt::LeftButton,Qt::NoModifier,center.toPoint()); QTest::qWait(140);
 rows["mouseLaunches"]=w->property("launches").toInt(); rows["closedAfterLaunch"]=!w->isVisible();
 if(w->isVisible()) {QMetaObject::invokeMethod(w,"dismiss");QTest::qWait(140);}
 open(); auto search=findItem(w->contentItem(),"launcherSearch"); if(!search) return 4;
 center=search->mapToScene(QPointF(search->width()/2,search->height()/2));
 QTest::mouseClick(w,Qt::LeftButton,Qt::NoModifier,center.toPoint());QTest::qWait(140);
 rows["searchClickStaysOpen"]=w->isVisible();
 if(!w->isVisible()) open();
 auto card=findItem(w->contentItem(),"launcherCard");
 auto list=findItem(w->contentItem(),"launcherList");
 auto scope=findItem(w->contentItem(),"launcherScope");
 if(!card || !list || !scope) return 7;
 QTest::mouseClick(w,Qt::LeftButton,Qt::NoModifier,scope->mapToScene(QPointF(scope->width()/2,scope->height()/2)).toPoint());
 QTest::qWait(35);
 auto browse=findItem(w->contentItem(),"scopeOption1");
 if(!browse) return 8;
 QTest::mouseClick(w,Qt::LeftButton,Qt::NoModifier,browse->mapToScene(QPointF(browse->width()/2,browse->height()/2)).toPoint());
 QTest::qWait(35);
 rows["allAppsInScopeMenu"]=w->property("browseAll").toBool() && search->hasActiveFocus();
 w->setProperty("browseAll",false);
 auto nativeKey=[&](QEvent::Type type, quint32 scan, Qt::Key key=Qt::Key_Return, bool repeat=false) {
    auto mods = key==Qt::Key_Enter ? Qt::KeypadModifier : Qt::NoModifier;
    QKeyEvent event(type,key,mods,scan,0,0,QString(),repeat);
    QCoreApplication::sendEvent(w,&event);
 };
 auto verifyIme=[&](QQuickItem* field) {
    QInputMethodEvent preedit(QString::fromUtf8("Tiế"), {});
    int beforeIme = w->property("launches").toInt();
    const auto category = w->property("selectedCategory");
    const auto selected = w->property("selectedIndex");
    for (auto key : {Qt::Key_Return, Qt::Key_Down, Qt::Key_Tab, Qt::Key_Escape}) {
       QCoreApplication::sendEvent(field, &preedit);
       if (!field->property("inputMethodComposing").toBool()) return false;
       QTest::keyClick(w,key);
       if (w->property("launches").toInt()!=beforeIme || w->property("closing").toBool()
           || !w->isVisible() || !field->hasActiveFocus() || w->property("selectedCategory")!=category
           || w->property("selectedIndex")!=selected) return false;
    }
    // Fcitx5 Preedit delivers a composing letter release, then commits just
    // before forwarding the shortcut that ended the word.
    QInputMethodEvent commit;
    const QString prefix=field==search ? "kit" : "Open";
    commit.setCommitString(prefix);
    for (auto key : {Qt::Key_Return, Qt::Key_Escape, Qt::Key_Down, Qt::Key_Tab}) {
       QCoreApplication::sendEvent(field, &preedit);
       QTest::keyRelease(w, Qt::Key_I);
       QCoreApplication::sendEvent(field, &commit);
       if (key==Qt::Key_Return) QTest::qWait(550); // delayed Fcitx forwarding
       QTest::keyClick(w,key);
       if (field->property("text").toString()!=prefix || w->property("launches").toInt()!=beforeIme
           || w->property("closing").toBool() || !field->hasActiveFocus()
           || w->property("selectedCategory")!=category || w->property("selectedIndex")!=selected) return false;
       field->setProperty("text",QString());
    }
    // The last letter can be released after Fcitx has committed the word.
    // Repeats of the same held key must not escape into the launcher.
    for (auto key : {Qt::Key_Tab, Qt::Key_Down, Qt::Key_Return}) {
       QCoreApplication::sendEvent(field, &preedit);
       QCoreApplication::sendEvent(field, &commit);
       QTest::keyRelease(w,Qt::Key_I);
       QTest::keyPress(w,key);
       QKeyEvent repeatRelease(QEvent::KeyRelease,key,Qt::NoModifier,QString(),true);
       QKeyEvent repeatPress(QEvent::KeyPress,key,Qt::NoModifier,QString(),true);
       QCoreApplication::sendEvent(w,&repeatRelease);
       QCoreApplication::sendEvent(w,&repeatPress);
       QTest::keyRelease(w,key);
       if (field->property("text").toString()!=prefix || w->property("launches").toInt()!=beforeIme
           || w->property("closing").toBool() || !field->hasActiveFocus()
           || w->property("selectedCategory")!=category || w->property("selectedIndex")!=selected) return false;
       field->setProperty("text",QString());
    }
    // A separate commit key already ended the word. No guard on the next Tab.
    QCoreApplication::sendEvent(field, &preedit);
    QTest::keyRelease(w,Qt::Key_I);
    QCoreApplication::sendEvent(field, &commit);
    QTest::keyRelease(w,Qt::Key_Space);
    if (field==search) {
       QTest::keyClick(w,Qt::Key_Tab);
       if (w->property("selectedCategory")==category) return false;
       QTest::keyClick(w,Qt::Key_Backtab);
    }
    field->setProperty("text",QString());

    // A forwarded Return can precede the release of the very first letter.
    // A native pair during commit, mismatched release or stale selection
    // must never activate a result.
    for (int scenario=0;scenario<4;++scenario) {
       QCoreApplication::sendEvent(field, &preedit);
       QCoreApplication::sendEvent(field, &commit);
       if (scenario>=2) QTest::qWait(25);
       nativeKey(QEvent::KeyPress, scenario ? 36 : 0);
       if (scenario==3) QMetaObject::invokeMethod(w,"cancelConfirmation");
       nativeKey(QEvent::KeyRelease, scenario==2 ? 0 : 36);
       if (w->property("launches").toInt()!=beforeIme || w->property("closing").toBool()) return false;
       field->setProperty("text",QString());
    }

    // Losing focus must clear the guard even if it returns immediately.
    QCoreApplication::sendEvent(field, &preedit);
    QTest::keyRelease(w, Qt::Key_Backspace);
    QCoreApplication::sendEvent(field, &commit);
    card->forceActiveFocus();
    if (field->hasActiveFocus()) return false;
    field->forceActiveFocus();
    if (field==search) {
       QTest::keyClick(w,Qt::Key_Tab);
       if (w->property("selectedCategory")==category) return false;
       QTest::keyClick(w,Qt::Key_Backtab);
    }
    field->setProperty("text",QString());

    // A candidate can also be committed without a forwarded key or release.
    // The next independent Tab (search) or Return (actions) must still work.
    QCoreApplication::sendEvent(field, &preedit);
    QTest::keyRelease(w, Qt::Key_I);
    const QString text=QString::fromUtf8("Tiếng Việt, đường đi");
    commit.setCommitString(text);
    QCoreApplication::sendEvent(field, &commit);
    QTest::qWait(1100);
    const bool ok=field->property("text").toString()==text && !field->property("inputMethodComposing").toBool();
    if (field == search) {
        QTest::keyClick(w,Qt::Key_Tab);
        const bool changed=w->property("selectedCategory")!=category;
        if (changed) QTest::keyClick(w,Qt::Key_Backtab);
        field->setProperty("text",QString());
        if (!changed) return false;
    }
    return ok;
 };
 rows["imeSearch"]=verifyIme(search);
 auto homeSearchY=search->mapToScene(QPointF()).y();
 auto homeHeight=card->height();
 for(auto key : {Qt::Key_K,Qt::Key_I,Qt::Key_T,Qt::Key_T,Qt::Key_Y}) QTest::keyClick(w,key);
 QTest::qWait(25);
 rows["queryShrinksCard"]=card->height()<homeHeight
    && qFuzzyCompare(search->mapToScene(QPointF()).y(),homeSearchY);
 auto resultHeight=card->height();
 w->setProperty("testSourceLoading",true); QTest::qWait(170);
 rows["loadingKeepsSearchAnchored"]=qFuzzyCompare(search->mapToScene(QPointF()).y(),homeSearchY);
 w->setProperty("testSourceLoading",false); QTest::qWait(25);
 auto summary=findItem(w->contentItem(),"resultSummary0");
 rows["settledKeepsResultHeight"]=qFuzzyCompare(card->height(),resultHeight);
 rows["appDescriptionHidden"]=summary && !summary->isVisible();
 rows["searchResults"]=w->property("resultCount").toInt();
 QTest::keyClick(w,Qt::Key_Tab);
 rows["tabChangesCategory"]=w->property("selectedCategory").toString()=="apps";
 QTest::keyClick(w,Qt::Key_Backtab);
 rows["backtabReturnsToAll"]=w->property("selectedCategory").toString()=="All";
 QTest::keyClick(w,Qt::Key_Return);QTest::keyClick(w,Qt::Key_Return);QTest::qWait(140);
 rows["totalLaunches"]=w->property("launches").toInt();
 open(); QTest::keyClick(w,Qt::Key_K,Qt::ControlModifier); QTest::qWait(25);
 rows["controlKOpensActions"]=!w->property("contextApp").isNull();
 auto actionField = w->activeFocusItem();
 rows["imeAction"]=actionField && actionField!=search && verifyIme(actionField);
 QTest::keyClick(w,Qt::Key_Return); QTest::qWait(140);
 rows["contextLaunches"]=w->property("launches").toInt();
 open();QTest::mouseClick(w,Qt::LeftButton,Qt::NoModifier,QPoint(4,4));QTest::qWait(140);
 rows["outsideCloses"]=!w->isVisible();
 open();QTest::keyClick(w,Qt::Key_Escape);QTest::qWait(140);
 rows["escapeCloses"]=!w->isVisible();
 QMetaObject::invokeMethod(w,"populateApps");
 open();
 rows["sevenRowsFit"]=w->property("resultCount").toInt()>7
    && qFuzzyCompare(list->height(),7*card->property("rowHeight").toReal()+card->property("headingHeight").toReal());
 QMetaObject::invokeMethod(w,"restoreApps");
 QTest::keyClick(w,Qt::Key_Escape);QTest::qWait(30);
 open();
 search->setProperty("text", "= 1/0");
 QTest::keyClick(w,Qt::Key_Return);
 rows["invalidCopies"]=w->property("copies").toInt();
 search->setProperty("text", "= (1+2)*-3");
 rows["copiesBeforeEnter"]=w->property("copies").toInt();
 QTest::keyClick(w,Qt::Key_Enter);QTest::keyClick(w,Qt::Key_Return);
 rows["copies"]=w->property("copies").toInt();
 rows["copied"]=w->property("copied").toString();
 QTest::qWait(525);
 search->setProperty("text", "calc: 2-11");
 rows["scopedCopiesBeforeEnter"]=w->property("copies").toInt();
 QTest::keyClick(w,Qt::Key_Return);QTest::keyClick(w,Qt::Key_Return);
 rows["scopedCopies"]=w->property("copies").toInt();
 rows["scopedCopied"]=w->property("copied").toString();
 QTest::qWait(525);
 search->setProperty("text", ":volume");
 rows["actionsBeforeEnter"]=w->property("actions").toInt();
 QTest::keyClick(w,Qt::Key_Down);
 QTest::keyClick(w,Qt::Key_Return);QTest::keyClick(w,Qt::Key_Return);
 rows["actions"]=w->property("actions").toInt();
 rows["action"]=w->property("firedAction").toString();
 QTest::keyClick(w,Qt::Key_Escape);QTest::qWait(140);
 rows["quickEscapeCloses"]=!w->isVisible();
 w->resize(360,640);
 open();
 search=findItem(w->contentItem(),"launcherSearch");
 w->setProperty("allowPreview",true);
 QMetaObject::invokeMethod(w,"populateApps");
 w->setProperty("browseAll",true);
 w->setProperty("previewOpen",true);
 QTest::qWait(220);
 auto pane=findItem(w->contentItem(),"previewPane");
 rows["portraitPreview"]=pane && pane->height()>=120 && pane->y() >= list->height()
     && pane->y()+pane->height() <= pane->parentItem()->height();
 QTest::keyClick(w,Qt::Key_PageDown);
 rows["previewPageKey"]=pane && pane->property("item").value<QObject *>()
     && pane->property("item").value<QObject *>()->property("lastPreviewKey").toInt()==Qt::Key_PageDown;
 QTest::keyClick(w,Qt::Key_Space);
 rows["previewSpace"]=!w->property("previewOpen").toBool() && w->isVisible();
 w->setProperty("previewOpen",true);
 QTest::qWait(30);
 QTest::keyClick(w,Qt::Key_Escape);
 rows["previewEscape"]=!w->property("previewOpen").toBool() && w->isVisible();
 w->setProperty("allowPreview",false);
 w->setProperty("browseAll",false);
 w->setProperty("testEntries",w->property("initialApps"));
 search->setProperty("text", "doesnotexistasanapp"); QTest::qWait(30);
 auto empty=findItem(w->contentItem(),"launcherEmpty"); if(!empty) return 5;
 rows["emptyStatusFits"]=empty->isVisible() && empty->y() >= 0
    && empty->y()+empty->height() <= empty->parentItem()->height()+1;
 w->setProperty("testSourceLoading",true); QTest::qWait(30);
 rows["quietForFastSearch"]=!empty->isVisible();
 QTest::qWait(130);
 rows["showsSlowLoading"]=empty->isVisible();
 w->setProperty("testSourceLoading",false); QTest::qWait(20);
 auto picker=findItem(w->contentItem(),"launcherScope"); if(!picker) return 6;
 rows["scopeFits"]=picker->isVisible() && picker->width()>0
    && picker->mapToScene(QPointF(picker->width(), 0)).x()<=w->width();
 QString firstScope;
 rows["scopeLabel"]=QMetaObject::invokeMethod(picker,"textAt",Q_RETURN_ARG(QString,firstScope),Q_ARG(int,0))
    ? firstScope : QString();
 search->setProperty("text", ""); QTest::qWait(25);
 QTest::keyClick(w,Qt::Key_Down);
 rows["selectedSecond"]=w->property("selectedIndex").toInt()==1;
 QMetaObject::invokeMethod(w,"removeLastApp"); QTest::qWait(25);
 rows["selectionClamped"]=w->property("selectedIndex").toInt()==0;
 QMetaObject::invokeMethod(w,"removeLastApp"); QTest::qWait(25);
 QTest::keyClick(w,Qt::Key_Return);
 rows["emptySelection"]=w->property("selectedIndex").toInt()==-1 && w->isVisible()
    && w->property("launches").toInt()==3;
 QTest::keyClick(w,Qt::Key_Escape); QTest::qWait(30);
 w->setProperty("selectedCategory","System");
 search->setProperty("text","stale");
 open();
 rows["reopenResetsFocus"]=w->isVisible() && search->hasActiveFocus()
    && search->property("text").toString().isEmpty()
    && w->property("selectedCategory").toString()=="All"
    && w->property("selectedIndex").toInt()==-1;
 search->setProperty("text"," >  >fixture-file "); QTest::qWait(25);
 QTest::keyClick(w,Qt::Key_Return);
 rows["commandWaitsForConfirmation"]=w->property("launches").toInt()==3;
 QTest::keyClick(w,Qt::Key_Return);
 rows["commandExecutesOnce"]=w->property("launches").toInt()==4;
 rows["terminalCommand"]=w->property("terminalCommand").toString();
 QTest::qWait(35);
 QMetaObject::invokeMethod(w,"restoreApps");
 open();
 search->setProperty("text","kitty"); QTest::qWait(30);
 QMetaObject::invokeMethod(w,"showLateResult"); QTest::qWait(35);
 rows["asyncKeepsFirstSelection"]=w->property("selectedIndex").toInt()==1;
 QTest::keyClick(w,Qt::Key_Enter,Qt::AltModifier); QTest::qWait(35);
 auto actionInput=w->activeFocusItem();
 if (actionInput) actionInput->setProperty("text",QString::fromUtf8("kiểm tra"));
 QTest::qWait(35);
 rows["actionFilterUsesOwnInput"]=actionInput && actionInput!=search
    && search->property("text").toString()=="kitty"
    && w->property("resultCount").toInt()==1 && !w->property("contextApp").isNull();
 if (rows["actionFilterUsesOwnInput"].toBool()) {
    QTest::keyClick(w,Qt::Key_Return);
    actionInput->setProperty("text","kiem tra");
    QTest::keyClick(w,Qt::Key_Return);
    rows["confirmationCanceledByActionQuery"]=w->property("reviews").toInt()==0;
    QTest::keyClick(w,Qt::Key_Return);
    rows["confirmedActionExecutesOnce"]=w->property("reviews").toInt()==1;
    QTest::keyClick(w,Qt::Key_Escape); QTest::qWait(35);
    rows["restoresResultAndFocus"]=search->hasActiveFocus() && search->property("text").toString()=="kitty"
        && w->property("selectedIndex").toInt()==1 && w->property("contextApp").isNull();
 }
 QTest::keyClick(w,Qt::Key_Escape); QTest::qWait(35);
 QMetaObject::invokeMethod(w,"clearLateResult");
 QMetaObject::invokeMethod(w,"populateApps");
 w->resize(900,760);
 open();
 QTest::keyClick(w,Qt::Key_A,Qt::AltModifier);
 for (int i=0; i<11; ++i) QTest::keyClick(w,Qt::Key_Down);
 QTest::qWait(35);
 auto scrollOffset=[&](){ return list->property("contentY").toReal()-list->property("originY").toReal(); };
 const auto scroll=scrollOffset();
 const auto index=w->property("selectedIndex").toInt();
 rows["scrollBefore"]=scroll;
 rows["indexBefore"]=index;
 QTest::keyClick(w,Qt::Key_K,Qt::ControlModifier); QTest::qWait(35);
 actionInput=w->activeFocusItem();
 if (actionInput && actionInput!=search) {
    for (auto key : {Qt::Key_M,Qt::Key_O,Qt::Key_V,Qt::Key_E}) QTest::keyClick(w,key);
    QTest::qWait(35);
    QTest::keyClick(w,Qt::Key_Return); QTest::qWait(35);
    auto workspace=findItem(w->contentItem(),"appRow0");
    if (workspace) rows["workspaceRow"]=workspace->property("text").toString();
    const bool submenu=workspace && workspace->property("text").toString()=="Workspace 2";
    QTest::keyClick(w,Qt::Key_Escape); QTest::qWait(35);
    rows["queryAfterSubmenu"]=actionInput->property("text").toString();
    rows["escapeReturnsToPriorActionQuery"]=submenu && actionInput->hasActiveFocus()
        && actionInput->property("text").toString()=="move";
    QTest::keyClick(w,Qt::Key_Escape); QTest::qWait(35);
    rows["scrollAfter"]=scrollOffset();
    rows["indexAfter"]=w->property("selectedIndex").toInt();
    rows["restoresScrollFromActions"]=index==11 && scroll>0 && search->hasActiveFocus()
        && w->property("selectedIndex").toInt()==index && qAbs(scrollOffset()-scroll)<2;
 }
 auto motionPose=[&]() {
    QVariant pose;
    QMetaObject::invokeMethod(w,"motionPose",Q_RETURN_ARG(QVariant,pose));
    return QJsonDocument::fromJson(pose.toString().toUtf8()).object();
 };
 auto value=[](const QJsonObject &pose, const char *key) { return pose[key].toDouble(); };
 auto sampleReduced=[&](const char *before, const char *next, const char *settled,
                        const std::function<bool()> &ready) {
    rows[before]=motionPose();
    QMetaObject::invokeMethod(w,"reduceAtNextUpdate");
    if (!QTest::qWaitFor([&] { return !w->property("nextMotionPose").toString().isEmpty(); }, 500))
       return false;
    rows[next]=QJsonDocument::fromJson(w->property("nextMotionPose").toString().toUtf8()).object();
    if (!QTest::qWaitFor(ready, 750)) return false;
    rows[settled]=motionPose();
    return true;
 };
 QMetaObject::invokeMethod(w,"dismiss");
 if (!QTest::qWaitFor([&] { return !w->isVisible(); }, 500)) return 20;
 QMetaObject::invokeMethod(w,"restoreApps");
 w->setProperty("reduceMotion",false);
 QMetaObject::invokeMethod(w,"toggle");
 if (!QTest::qWaitFor([&] {
    const auto progress=value(motionPose(),"openProgress");
    return progress>0 && progress<0.98;
 }, 500)) return 21;
 if (!sampleReduced("normalOpening", "nextOpening", "settledOpening", [&] {
    return value(motionPose(),"openProgress")==1;
 })) return 22;
 w->setProperty("browseAll", true);
 if (!QTest::qWaitFor([&] { return motionPose().contains("highlightY"); }, 500)) return 23;
 const auto small=motionPose();
 w->setProperty("reduceMotion",false);
 QMetaObject::invokeMethod(w,"populateApps");
 QTest::keyClick(w,Qt::Key_Down);
 if (!QTest::qWaitFor([&] {
    const auto pose=motionPose();
    return value(pose,"bodyHeight")>value(small,"bodyHeight")+1
        && qAbs(value(pose,"bodyHeight")-value(pose,"bodyTarget"))>1
        && value(pose,"highlightY")>value(small,"highlightY")+1
        && qAbs(value(pose,"highlightY")-value(pose,"highlightTarget"))>1;
 }, 500)) return 24;
 if (!sampleReduced("normalResults", "nextResults", "settledResults", [&] {
    const auto pose=motionPose();
    return qAbs(value(pose,"bodyHeight")-value(pose,"bodyTarget"))<0.01
        && qAbs(value(pose,"highlightY")-value(pose,"highlightTarget"))<0.01;
 })) return 25;
 w->setProperty("reduceMotion",false);
 QMetaObject::invokeMethod(w,"dismiss");
 if (!QTest::qWaitFor([&] {
    const auto progress=value(motionPose(),"openProgress");
    return w->isVisible() && progress>0 && progress<0.98;
 }, 500)) return 26;
 if (!sampleReduced("normalClosing", "nextClosing", "settledClosing", [&] {
    return !w->isVisible();
 })) return 27;
 // A mouse candidate commit has no key release. Both Enter keys should
 // activate once on physical release, including after native repeats.
 bool waitsForRelease=true,activatedOnce=true;
 for (auto key : {Qt::Key_Return,Qt::Key_Enter}) {
    const int beforeCandidate=w->property("launches").toInt();
    open();
    QTest::keyClick(w,Qt::Key_K,Qt::ControlModifier);
    QTest::qWait(25);
    QInputMethodEvent candidate("rice",{}), accepted;
    accepted.setCommitString("Open");
    actionField=w->activeFocusItem();
    if (!actionField || actionField==search) return 28;
    QCoreApplication::sendEvent(actionField,&candidate);
    QTest::keyRelease(w,Qt::Key_E);
    QCoreApplication::sendEvent(actionField,&accepted);
    QTest::qWait(30);
    const quint32 scan=key==Qt::Key_Return ? 36 : 104;
    nativeKey(QEvent::KeyPress,scan,key);
    nativeKey(QEvent::KeyRelease,scan,key,true);
    nativeKey(QEvent::KeyPress,scan,key,true);
    waitsForRelease &= w->property("launches").toInt()==beforeCandidate;
    nativeKey(QEvent::KeyRelease,scan,key);
    QTest::qWait(140);
    activatedOnce &= w->property("launches").toInt()==beforeCandidate+1;
 }
 rows["candidateWaitsForRelease"]=waitsForRelease;
 rows["candidateActivatedOnce"]=activatedOnce;

 // Exercise the real visual items, not screenshots of the user's desktop.
 w->resize(900,760);
 w->setProperty("testSystemEnabled",false);
 QMetaObject::invokeMethod(w,"populateIconApps");
 open();
 auto header=findItem(w->contentItem(),"headerSurface");
 auto home=findItem(w->contentItem(),"homeTiles");
 auto tile=findItem(w->contentItem(),"appTile0");
 auto primary=findItem(w->contentItem(),"primaryHint");
 auto bg=[](QQuickItem *item){return item ? item->property("background").value<QQuickItem*>() : nullptr;};
 auto color=[](QQuickItem *item){return item ? item->property("color").value<QColor>() : QColor();};
 auto selectionRail=[](QQuickItem *item)->QQuickItem* {
    if (item) for (auto child : item->childItems())
        if (child->isVisible() && ((child->width()==3 && child->height()==18)
            || (child->width()==18 && child->height()==3))) return child;
    return nullptr;
 };
 auto railColor=[&](QQuickItem *item) {return color(selectionRail(item));};
 auto contrast=[](QColor a,QColor b) {
    auto luminance=[](QColor c) {
        auto linear=[](double v){return v<=.04045 ? v/12.92 : std::pow((v+.055)/1.055,2.4);};
        return .2126*linear(c.redF())+.7152*linear(c.greenF())+.0722*linear(c.blueF());
    };
    auto x=luminance(a), y=luminance(b);
    return (qMax(x,y)+.05)/(qMin(x,y)+.05);
 };
 auto shot=[&](const QString &name) {
    if (argc > 2) {
       QTest::qWait(35);
       if (!w->grabWindow().save(QString::fromLocal8Bit(argv[2])+"/"+name+".png"))
          fprintf(stderr,"Could not save fixture shot %s\n",qPrintable(name));
    }
 };
 rows["integratedHeader"]=header && header->height()==1
    && header->y()+header->height()==card->property("headerHeight").toReal()
    && search->hasActiveFocus();
 rows["sixHomeTiles"]=home && home->isVisible()
    && w->property("homeTileCount").toInt()==6 && w->property("homeListOffset").toInt()==6;
 rows["tileSelectionAccent"]=railColor(bg(tile))==w->property("testAccent").value<QColor>();
 rows["enabledPrimaryEmphasis"]=primary && primary->isEnabled() && color(bg(primary)).alpha()>0;
 for (int i=0;i<6;++i) QTest::keyClick(w,Qt::Key_Down);
 QTest::qWait(40);
 auto firstResult=findItem(w->contentItem(),"resultIcon0");
 rows["homeListSelection"]=w->property("selectedIndex").toInt()==6
    && list->property("currentIndex").toInt()==0;
 rows["homeListIcon"]=firstResult && firstResult->property("source").toUrl().fileName()=="fixture-6.svg";
 rows["homeListHeight"]=qFuzzyCompare(list->height(),3*card->property("rowHeight").toReal());
 auto highlight=findItem(w->contentItem(),"selectionHighlight");
 auto verifySelection=[&]() {
    const auto accent=w->property("testAccent").value<QColor>(), fill=color(highlight);
    return highlight && highlight->isVisible() && railColor(highlight)==accent
       && fill.alpha()==255 && contrast(accent,fill)>=3
       && contrast(card->property("foreground").value<QColor>(),fill)>=4.5
       && contrast(card->property("muted").value<QColor>(),fill)>=4.5;
 };
 rows["darkSelectionAccent"]=verifySelection();
 shot("dark-home");
 w->setProperty("lightMode",true); QTest::qWait(40);
 rows["lightSelectionAccent"]=verifySelection();
 shot("light-home");
 w->setProperty("lightMode",false);
 w->resize(360,640); QTest::qWait(40);
 rows["smallTileLayout"]=home->isVisible() && search->width()>0 && scope->isVisible()
    && card->width()==328 && card->y()+card->height()<=w->height();
 shot("narrow-home");
 for (int i=0;i<6;++i) QTest::keyClick(w,Qt::Key_Up);
 QTest::qWait(40);
 auto tileIcon=findItem(w->contentItem(),"tileIcon0");
 auto tileLabel=findItem(w->contentItem(),"tileLabel0");
 auto tileRail=selectionRail(bg(tile));
 auto sceneRect=[](QQuickItem *item) {
    return item->mapRectToScene(QRectF(0,0,item->width(),item->height()));
 };
 rows["narrowTileRailClear"]=w->property("selectedIndex").toInt()==0 && tileRail && tileIcon
    && color(tileRail)==w->property("testAccent").value<QColor>()
    && tileLabel && !sceneRect(tileRail).intersects(sceneRect(tileIcon))
    && !sceneRect(tileRail).intersects(sceneRect(tileLabel));
 shot("narrow-tile");
 search->setProperty("text", "terminal"); QTest::qWait(40);
 shot("narrow-search");
 search->setProperty("text", "= 1/0"); QTest::qWait(40);
 // The existing footer hides invalid results, except when there is feedback.
 w->setProperty("feedback","Unavailable result"); QTest::qWait(30);
 rows["disabledPrimaryNeutral"]=primary && primary->isVisible() && !primary->isEnabled()
    && color(bg(primary)).alpha()==0;
 const int beforeInvalid=w->property("copies").toInt();
 QTest::keyClick(w,Qt::Key_Return);
 rows["disabledPrimaryDoesNotActivate"]=w->property("copies").toInt()==beforeInvalid;
 puts(QJsonDocument(rows).toJson(QJsonDocument::Compact).constData());
}
'''
        (base / 'probe.cpp').write_text(cpp)
        build = subprocess.run(['c++', '-std=c++17', '-fPIC', str(base / 'probe.cpp'),
                                '-o', str(base / 'probe'), *flags.stdout.split()],
                               capture_output=True, text=True)
        if build.returncode:
            raise AssertionError(build.stderr[-1800:])
        args = [str(base / 'probe'), str(base / 'launcher/main.qml')]
        if shots := os.environ.get('RICE_LAUNCHER_FIXTURE_SHOTS'):
            Path(shots).mkdir(parents=True, exist_ok=True)
            args.append(shots)
        result = subprocess.run(args, capture_output=True, text=True, env=environment(base), timeout=20)
        if result.returncode:
            raise AssertionError(f'exit={result.returncode}: {(result.stdout + result.stderr)[-2200:]}')
        cls.rows = json.loads(result.stdout)
        cls.stderr = result.stderr

    def test_launcher_visual_hierarchy_and_theme_contrast(self):
        for key in ('integratedHeader', 'tileSelectionAccent', 'darkSelectionAccent',
                    'lightSelectionAccent', 'enabledPrimaryEmphasis'):
            self.assertTrue(self.rows[key], (key, self.rows))

    def test_home_tiles_keep_list_icons_height_and_navigation(self):
        for key in ('sixHomeTiles', 'homeListSelection', 'homeListIcon', 'homeListHeight',
                    'smallTileLayout', 'narrowTileRailClear'):
            self.assertTrue(self.rows[key], (key, self.rows))

    def test_disabled_primary_action_is_neutral_and_never_activates(self):
        self.assertTrue(self.rows['disabledPrimaryNeutral'], self.rows)
        self.assertTrue(self.rows['disabledPrimaryDoesNotActivate'], self.rows)

    def test_preedit_return_does_not_launch_and_vietnamese_commit_survives(self):
        self.assertTrue(self.rows['imeSearch'])
        self.assertTrue(self.rows['imeAction'])
        self.assertTrue(self.rows['candidateWaitsForRelease'])
        self.assertTrue(self.rows['candidateActivatedOnce'])
        self.assertEqual(self.rows['totalLaunches'], 2)
        self.assertEqual(self.rows['contextLaunches'], 3)

    def test_portrait_preview_keeps_both_panes_reachable(self):
        self.assertTrue(self.rows["portraitPreview"])
        self.assertTrue(self.rows["previewEscape"])
        self.assertTrue(self.rows["previewPageKey"])
        self.assertTrue(self.rows["previewSpace"])

    def test_mouse_launch_is_not_swallowed_by_the_scrim(self):
        self.assertTrue(self.rows['changedRowDoesNotLaunch'], self.rows)
        self.assertTrue(self.rows['rightClickOpensActions'], self.rows)
        self.assertEqual(self.rows['mouseLaunches'], 1, self.rows)
        self.assertTrue(self.rows['closedAfterLaunch'])

    def test_clicking_search_keeps_it_open_and_keyboard_launch_is_once(self):
        self.assertTrue(self.rows['searchClickStaysOpen'], self.rows)
        for stable in ('allAppsInScopeMenu', 'queryShrinksCard', 'loadingKeepsSearchAnchored', 'settledKeepsResultHeight',
                       'appDescriptionHidden', 'sevenRowsFit'):
            self.assertTrue(self.rows[stable], self.rows)
        self.assertEqual(self.rows['searchResults'], 1)
        self.assertTrue(self.rows['tabChangesCategory'], self.rows)
        self.assertTrue(self.rows['backtabReturnsToAll'], self.rows)
        self.assertEqual(self.rows['totalLaunches'], 2)
        self.assertTrue(self.rows['controlKOpensActions'], self.rows)
        self.assertEqual(self.rows['contextLaunches'], 3)

    def test_outside_click_and_escape_dismiss(self):
        self.assertTrue(self.rows['outsideCloses'])
        self.assertTrue(self.rows['escapeCloses'])
        self.assertTrue(self.rows['emptyStatusFits'], self.rows)
        self.assertTrue(self.rows['quietForFastSearch'], self.rows)
        self.assertTrue(self.rows['showsSlowLoading'], self.rows)
        self.assertTrue(self.rows['scopeFits'], self.rows)
        self.assertEqual(self.rows['scopeLabel'], 'All sources')
        for error in ('ReferenceError', 'TypeError', 'Binding loop'):
            self.assertNotIn(error, self.stderr)

    def test_quick_modes_require_explicit_activation(self):
        self.assertEqual(self.rows['invalidCopies'], 0)
        self.assertEqual(self.rows['copiesBeforeEnter'], 0)
        self.assertEqual(self.rows['copies'], 1)
        self.assertEqual(self.rows['copied'], '-9')
        self.assertEqual(self.rows['scopedCopiesBeforeEnter'], 1)
        self.assertEqual(self.rows['scopedCopies'], 2)
        self.assertEqual(self.rows['scopedCopied'], '-9')
        self.assertEqual(self.rows['actionsBeforeEnter'], 0)
        self.assertEqual(self.rows['actions'], 1)
        self.assertEqual(self.rows['action'], 'volume-down')
        self.assertTrue(self.rows['quickEscapeCloses'])

    def test_selection_clamps_and_reopening_restores_search_focus(self):
        for key in ('selectedSecond', 'selectionClamped', 'emptySelection', 'reopenResetsFocus'):
            self.assertTrue(self.rows[key], (key, self.rows))

    def test_terminal_requires_confirmation_and_preserves_shell_redirection(self):
        self.assertTrue(self.rows['commandWaitsForConfirmation'])
        self.assertTrue(self.rows['commandExecutesOnce'], self.rows)
        self.assertEqual(self.rows['terminalCommand'], '>fixture-file')

    def test_late_results_keep_the_initially_selected_result(self):
        self.assertTrue(self.rows['asyncKeepsFirstSelection'], self.rows)

    def test_action_query_confirmation_and_escape_preserve_the_search_context(self):
        for key in ('actionFilterUsesOwnInput', 'confirmationCanceledByActionQuery',
                    'confirmedActionExecutesOnce', 'restoresResultAndFocus'):
            self.assertTrue(self.rows.get(key), (key, self.rows))

    def test_escape_restores_submenu_query_and_scrolled_main_selection(self):
        self.assertTrue(self.rows.get('escapeReturnsToPriorActionQuery'), self.rows)
        self.assertTrue(self.rows.get('restoresScrollFromActions'), self.rows)

    def test_reduced_motion_settles_in_flight_reveal_on_next_update(self):
        self.assertTrue(0 < self.rows['normalOpening']['openProgress'] < 1, self.rows)
        for name in ('nextOpening', 'settledOpening'):
            pose = self.rows[name]
            self.assertEqual(pose['openProgress'], 1, (name, pose))
            self.assertTrue(pose['visible'] and pose['cardEnabled'], (name, pose))

    def test_reduced_motion_settles_in_flight_results_on_next_update(self):
        normal = self.rows['normalResults']
        for prop, target in (('bodyHeight', 'bodyTarget'), ('highlightY', 'highlightTarget')):
            self.assertNotAlmostEqual(normal[prop], normal[target], delta=1, msg=str(normal))
            for name in ('nextResults', 'settledResults'):
                with self.subTest(property=prop, phase=name):
                    pose = self.rows[name]
                    self.assertAlmostEqual(pose[prop], pose[target], delta=0.01, msg=str(pose))

    def test_reduced_motion_finishes_in_flight_close_on_next_update(self):
        normal = self.rows['normalClosing']
        self.assertTrue(normal['revealing'] and normal['closing'], normal)
        self.assertFalse(normal['cardEnabled'], normal)
        for name in ('nextClosing', 'settledClosing'):
            pose = self.rows[name]
            self.assertEqual(pose['openProgress'], 0, (name, pose))
            self.assertFalse(pose['revealing'] or pose['visible'], (name, pose))
