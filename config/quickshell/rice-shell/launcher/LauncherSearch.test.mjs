import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";

const source = fs.readFileSync(new URL("./LauncherSearch.js", import.meta.url), "utf8")
    + "\nthis.api = {indexApps, searchRankedApps};";
const context = {console};
vm.createContext(context);
vm.runInContext(source, context);

const apps = context.api.indexApps([
    {id: "org.example.Editor", name: "Text Editor", genericName: "Editor", keywords: []},
    {id: "org.example.Terminal", name: "Terminal", genericName: "Console", keywords: []},
    {id: "org.example.Email", name: "Email", genericName: "Mail", keywords: []}
]);

const exact = context.api.searchRankedApps(apps, "terminal")[0].item.id;
assert.equal(exact, "org.example.Terminal");

const recent = context.api.searchRankedApps(apps, "e", [], ["org.example.Email"], {"org.example.Email": 4})[0].item.id;
assert.equal(recent, "org.example.Email");

const launcher = fs.readFileSync(new URL("./Launcher.qml", import.meta.url), "utf8");
assert.doesNotMatch(launcher, /\.sort\(\(a, b\) => \(store\?\.frequency/);
console.log("launcher search self-check: ok");
