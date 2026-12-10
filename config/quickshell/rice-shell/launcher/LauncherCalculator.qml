pragma ComponentBehavior: Bound

import QtQuick
import "QuickActions.js" as QuickActions

Item {
    id: calc
    visible: false
    property bool active: false
    property string expression: ""
    property bool available: true
    readonly property string prepared: {
        const input = expression.trim();
        const percent = /^([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*%\s+(?:of|của|cua)\s+([+-]?(?:\d+(?:\.\d*)?|\.\d+))$/i.exec(input);
        return percent ? "(" + percent[1] + "/100)*(" + percent[2] + ")" : input;
    }
    readonly property string invalid: {
        if (!active || !prepared) return "Enter an expression";
        if (prepared.length > 512) return "Expression is too long";
        if (/[\x00-\x1f\x7f"'\x60;]/.test(prepared) || /\b(?:command|plot|load|export|function)\b/i.test(prepared))
            return "Unsupported expression";
        return /[+*/^=,(\-]$/.test(prepared) ? "Keep typing..." : "";
    }
    readonly property var localResult: invalid ? ({error: invalid}) : QuickActions.calculate(prepared, true)
    readonly property var result: !job.request || job.result.fallback || job.result.error === "Search source unavailable"
        ? localResult
        : job.loading || Object.keys(job.result).length === 0 ? ({error: "Calculating..."}) : job.result

    UniversalJob {
        id: job
        request: !calc.invalid && calc.available && !calc.localResult.exact ? {calculate: calc.prepared} : null
        onResultChanged: if (result.fallback) calc.available = false
    }
}
