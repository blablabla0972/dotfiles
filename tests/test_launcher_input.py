"""Exercise the real launcher tap routing and keyboard handlers under native Qt."""
import json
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
                function enabled(kind) { return true; }
                function matches(apps) {
                    return calculation && !calculation.disabled ? apps.concat({item: calculation, score: -1}) : apps;
                }
            ''',
            "UniversalActions": '''
                property var launcher
                property var sources
                function captureOrigin() {}
                function canPreview(item) { return false; }
                function primaryLabel(item) { return "Open"; }
                function activate(item) {
                    if (item.kind === "calculator") launcher.copyResultRequested(item.value, item.expression);
                }
                function entries(app) {
                    return [{kind: "desktop-action", name: "Open " + app.name,
                             perform: () => launcher.launchApp(app)}];
                }
            ''',
            "UniversalPreview": '''
                property var result
                property var exclusions
                property bool reducedMotion
                signal closed()
            ''',
        }
        for name, properties in components.items():
            (base / f'launcher/{name}.qml').write_text(f'import QtQuick\nItem {{{properties}}}\n')
        (base / 'theme/qmldir').write_text('singleton Tokens 1.0 Tokens.qml\n')
        colors = ('background', 'surface_high', 'outline', 'accent', 'text_primary', 'text_secondary',
                  'panelFill', 'cardFill', 'panelLine', 'hoverFill', 'selectedFill', 'focus_ring')
        sizes = dict(cardRadius=14, controlRadius=9, panelRadius=20, spaceLg=16, spaceMd=12, spaceSm=8, fastMotion=120,
                     surfaceMotion=200, textBody=13, textSection=14, textSmall=12, textTitle=20)
        declarations = [f'property color {name}: "#888888"' for name in colors]
        declarations.extend(f'property int {name}: {value}' for name, value in sizes.items())
        declarations.extend(f'property string {name}: "sans-serif"' for name in ('fontFamily', 'iconFamily'))
        (base / 'theme/Tokens.qml').write_text('pragma Singleton\nimport QtQuick\nQtObject {\n'
                                                'property bool dark: true\nproperty string mode: "dark"\n'
                                                'function fixedColors(mode) { return {} }\n'
                                                + '\n'.join(declarations) + '\n}')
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
        source = source.replace("property bool reduceMotion: false", "property bool reduceMotion: true")
        source = source.replace('id: launcherWindow', '''id: launcherWindow
    width: 900; height: 760
    property int launches: 0
    property string terminalCommand: ""
    property int resultCount: filteredApps.length
    property alias testSourceLoading: sources.loading
    property int copies: 0
    property string copied: ""
    property int actions: 0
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
        source = source.replace('id: searchInput', 'id: searchInput\nobjectName: "launcherSearch"', 1)
        source = source.replace('id: card', 'id: card\nobjectName: "launcherCard"', 1)
        source = source.replace('id: appList', 'id: appList\nobjectName: "launcherList"', 1)
        source = source.replace('text: appDelegate.detail.replace',
                                'objectName: "resultSummary" + appDelegate.index\ntext: appDelegate.detail.replace', 1)
        source = source.replace('id: scopePicker', 'id: scopePicker\nobjectName: "launcherScope"', 1)
        source = source.replace('id: scopeOption', 'id: scopeOption\nobjectName: "scopeOption" + index', 1)
        source = source.replace('id: appDelegate', 'id: appDelegate\nobjectName: "appRow" + index', 1)
        source = source.replace('visible: appList.count === 0',
                                'objectName: "launcherEmpty"\nvisible: appList.count === 0', 1)
        (base / 'launcher/main.qml').write_text(source)
        cpp = r'''
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQmlEngine>
#include <memory>
#include <QQuickWindow>
#include <QQuickItem>
#include <QTest>
#include <QJsonObject>
#include <QJsonDocument>
#include <functional>
#include <cstdio>
int main(int argc, char **argv) {
 QGuiApplication app(argc, argv); QQmlEngine engine;
 QQmlComponent component(&engine, QUrl::fromLocalFile(argv[1]));
 std::unique_ptr<QObject> root(component.create());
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
 puts(QJsonDocument(rows).toJson(QJsonDocument::Compact).constData());
}
'''
        (base / 'probe.cpp').write_text(cpp)
        build = subprocess.run(['c++', '-std=c++17', '-fPIC', str(base / 'probe.cpp'),
                                '-o', str(base / 'probe'), *flags.stdout.split()],
                               capture_output=True, text=True)
        if build.returncode:
            raise AssertionError(build.stderr[-1800:])
        result = subprocess.run([str(base / 'probe'), str(base / 'launcher/main.qml')],
                                capture_output=True, text=True, env=environment(base), timeout=12)
        if result.returncode:
            raise AssertionError(f'exit={result.returncode}: {(result.stdout + result.stderr)[-2200:]}')
        cls.rows = json.loads(result.stdout)
        cls.stderr = result.stderr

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
