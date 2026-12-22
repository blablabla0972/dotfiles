"""Exercise dashboard QML bindings in fresh Qt processes without touching host settings."""
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import unittest

DASH = Path(__file__).resolve().parents[1] / 'config/quickshell/rice-shell/dashboard'


def probe():
    from PySide6.QtCore import QCoreApplication, QTranslator, QUrl
    from PySide6.QtQml import QQmlComponent, QQmlEngine

    app = QCoreApplication([])
    engine = QQmlEngine()

    def evaluate(source, name):
        component = QQmlComponent(engine)
        component.setData(('import QtQml\nQtObject {\n' + source + '\n}').encode(), QUrl(name))
        if component.isError():
            raise ValueError(component.errorString())
        obj = component.create()
        return json.loads(obj.property('result'))

    calendar = (DASH / 'CalendarCard.qml').read_text()
    clock = (DASH / 'ClockCard.qml').read_text()
    power = (DASH / 'Power.qml').read_text()
    binding = lambda key: re.search(r'readonly property int ' + key + r': (.*)', calendar)[1]
    headers = re.search(r'model: (.*dayName.*)', calendar)[1]
    time, date = re.findall(r'text: (.*clock.date.*)', clock)
    watts = re.search(r'value: (.*changeRate.*) },', power)[1]
    result = evaluate(f'''
        id: root
        property var clock: ({{ date: new Date(2024, 1, 29, 13, 5) }})
        property var battery: ({{ changeRate: -12.5 }})
        property int currentYear: 2024
        property int currentMonth: 1
        property int firstDayWeekday: {binding("firstDayWeekday")}
        property int daysInMonth: {binding("daysInMonth")}
        property int totalCells: {binding("totalCells")}
        property string result
        Component.onCompleted: {{
            const values = [Qt.locale().name, {headers}, {time}, {date}, {watts},
                            firstDayWeekday, daysInMonth, totalCells];
            clock.date = new Date(2024, 8, 1, 0, 0);
            currentMonth = 8;
            result = JSON.stringify(values.concat([{time}, firstDayWeekday, daysInMonth, totalCells]));
        }}
    ''', 'ClockCard.qml')

    class Preview(QTranslator):
        def isEmpty(self):
            return False

        def translate(self, context, source, disambiguation=None, n=-1):
            return translations.get(source, source)

    translations = {
        'Connecting to %1…': 'Đang kết nối với %1…', 'Connected to %1': 'Đã kết nối với %1',
        'No network access': 'Không có kết nối mạng', 'Cancel connection to %1': 'Hủy kết nối với %1',
        'Waiting for data': 'Đang chờ dữ liệu', 'Stale · last sample': 'Dữ liệu cũ · mẫu gần nhất',
    }
    preview = Preview()
    app.installTranslator(preview)
    wifi = (DASH / 'WifiDrawer.qml').read_text()
    system = (DASH / 'System.qml').read_text()
    expressions = []
    for label in translations:
        source = system if label in ('Waiting for data', 'Stale · last sample') else wifi
        expr = re.search(r'qsTr\("' + re.escape(label) + r'"\)(?:\.arg\((?:name|(?:networkRow\.)?network.name \|\| qsTr\("network"\))\))?', source)
        expressions.append(expr[0])
    translated = evaluate('''
        property string name: "Café %2"
        property var network: ({ name: name })
        property var networkRow: ({ network: network })
        property string result: JSON.stringify([''' + ','.join(expressions) + '])', 'Preview.qml')
    assert translated == [s.replace('%1', 'Café %2') for s in translations.values()], translated
    print(json.dumps(result))


@unittest.skipUnless(importlib.util.find_spec('PySide6'), 'Qt for Python required')
class DashboardLocaleTests(unittest.TestCase):
    def test_dashboard_locales(self):
        for locale, days, date, power in [
            ('C', 'M T W T F S S', 'Thursday, 29 February 2024', '12.5 W'),
            ('en_US', 'M T W T F S S', 'Thursday, 29 February 2024', '12.5 W'),
            ('vi_VN', 'T2 T3 T4 T5 T6 T7 CN', 'Thứ Năm, 29 tháng 2 2024', '12,5 W'),
        ]:
            with self.subTest(locale=locale):
                run = subprocess.run([sys.executable, __file__, '--probe'],
                                     env=dict(os.environ, LC_ALL=locale + '.UTF-8', LANG=locale + '.UTF-8'),
                                     text=True, capture_output=True, timeout=8)
                self.assertEqual(run.returncode, 0, run.stderr[-800:])
                self.assertEqual(json.loads(run.stdout), [locale, days.split(), '13:05', date, power,
                                                          3, 29, 35, '00:00', 6, 30, 42])


if __name__ == '__main__':
    if '--probe' in sys.argv:
        probe()
    else:
        unittest.main()
