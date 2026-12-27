#!/usr/bin/env python3
# run-host: {stock} {fork}
# scans: assets/home-backgrounds/* icons/lucide-fine/* nickelmenu/bluetooth.py nickelmenu/fern-tab/*
# scans: nickelmenu/koreader nickelmenu/wifi.py patches/** release/build-release.py settings/*.lua
# scans: forks/audiobook.koplugin/*.lua forks/audiobook.koplugin/l10n/** tests/installed-btmanager.sh
# tier: everyday
"""Check Fern's English UI literals and actual core and audiobook translations."""
import os
import re
import runpy
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BUILD = runpy.run_path(str(ROOT / "release/build-release.py"))
CREDIT = "Based on KOReader"
ABOUT = ("patches/KoboAbout.lua", "patches/2-fern-name.lua")

# Lua long brackets also delimit comments. Keep literal concatenations together
# so _("Restart " .. "KOReader") and "KO" .. "Reader" take different paths.
TOKEN = re.compile(r'''--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[(.*?)\]\2\]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*' ''', re.S | re.X)
TRANSLATE = re.compile(r'''\b(_|C_|N_|NC_|gettext|pgettext|ngettext|npgettext)\s*\(\s*
                           ((?: (?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*') \s*,\s*){0,2})$''', re.X)


def literals(source):
    start = end = None
    for token in TOKEN.finditer(source):
        raw = token[0]
        if raw.startswith("--"):
            continue
        if token[3] is not None:
            value = token[3].removeprefix("\n")
        else:
            value = re.sub(r'\\(x[\da-fA-F]{2}|\d{1,3}|.)', unescape, raw[1:-1], flags=re.S)
        if start is not None and source[end:token.start()].strip() == "..":
            text += value
        else:
            if start is not None:
                yield start, text
            start, text = token.start(), value
        end = token.end()
    if start is not None:
        yield start, text


def unescape(match):
    ch = match[1]
    if ch.isdigit():
        return chr(int(ch))
    if ch.startswith("x") and len(ch) == 3:
        return chr(int(ch[1:], 16))
    return {"n": "\n", "t": "\t", "r": "\r"}.get(ch, ch)


# These are the real targets found in help text. Remove just the target,
# never a whole word or line that might also contain a label.
TARGET = re.compile(r"https?://(?:github\.com/koreader/koreader|(?:build\.|ota\.)?koreader\.rocks)"
                    r"|koreader/(?:styletweaks/?|data/tessdata)|resources/koreader\.svg")
INTERNAL = re.compile(r"libs/libkoreader-[\w-]+|patches/storyteller/libkoreader-cre\.so"
                      r"|restart_koreader|lock_koreader_page_margins"
                      r"|(?:com\.github|com\.lab126|org)\.koreader\.[\w.]+"
                      r"|(?:/[\w.-]+)*/koreader(?:/|[-.]|$)|/tmp/dropbear_koreader\.pid"
                      r"|koreader-%s-latest-%s|koreader\.(?:installed|updated)\.tar"
                      r"|application/vnd\.koreader\.v1\+json|pluginName=KOReader-OPDS"
                      r"|<dc:publisher>KOReader %s</dc:publisher>|koreader/web"
                      r"|resources/koreader\.png|koreader\.sh|koreader\.app"
                      r"|KOReaderFootnoteFont|koreaderwiki(?:frontpage|tocstart|tocend)")


def internal(name, prefix, text):
    if re.search(r'(?:logger\.\w+|io\.write|print)\(\s*$', prefix):
        return True
    if name == "patches/1-fern-brand-text.lua" and prefix.endswith(("local credit = ", ":find(", ":gsub(")):
        return True  # exemption key, checked at each actual use below
    if name == "patches/FernExtensions.lua":
        if prefix.endswith("token:match(") and text == '''^[%("'%[]*KOReader[.,;:!?)"'%]]*$''':
            return True  # matches the stock name only as a standalone word
        if prefix.endswith("token:gsub(") and text == "KOReader":
            return True  # the input to the replacement, never its output
    if prefix.endswith(("keep_name[", "Brand.keep[")) and text == CREDIT:
        return True
    if name == "audiobook/bugreport.lua" and prefix.endswith("formatSection(") and text == "KOReader":
        return True  # exported diagnostic section, never shown by the save dialog
    if name == "audiobook/main.lua" and text == "KOReader" and prefix.endswith(
            ('tostring(cause or _("Try again.")):gsub(', "cause and tostring(cause):gsub(")):
        return True  # searched for in a cause, so that it reads "Fern"
    if name == "datastorage.lua" and text == "koreader" and "data_dir = string.format(" in prefix:
        return True
    if name == "frontend/device/pocketbook/device.lua" and text in (" - koreader", "koreader", "#koreader"):
        return "inkview.SetSubtaskInfo(" in prefix or prefix.endswith("local res = {")
    if prefix.endswith("socketutil.USER_AGENT = T("):
        return True
    if text == "KOReader" and prefix.endswith(('readSetting("reader_footer_custom_text", ', 'self.custom_text == ')):
        return True  # tests/panel/brand-text.lua exercises the patched default
    if text == "koreader" and prefix.endswith(("icon = ", "textdomain = ", "source_type = ", ":match(")):
        return True
    if text == "KOReader" and prefix.endswith(("id = ", "source = ", '_WMCLASS", ')):
        return True
    if name == "frontend/ui/wikipedia.lua" and prefix.endswith("koreader_version = "):
        return True  # EPUB publisher metadata
    if name == "plugins/httpinspector.koplugin/main.lua" and prefix.endswith(
            ("local HOME_CONTENT = ", "add_html(", "add_html(T(")):
        return True  # developer HTTP responses, separate from the on-device menus
    return "koreader" not in INTERNAL.sub("", text).lower()


# Use the same two gettext objects as the reader. Inspect every catalog entry,
# including translations introducing the name where the English msgid did not.
# Force each plural index in turn, so rare forms are covered too.
RENDER = r"""
local stock, patches, fork, input = ...
package.path = stock.."/frontend/?.lua;"..stock.."/?.lua;"..package.path
package.loaded.logger = { warn=function() end, dbg=function() end, err=error }
local core = require("gettext")
core.changeLang("C")
core.dirname = stock.."/l10n"
dofile(patches.."/1-fern-brand-text.lua")
package.loaded["ui/widget/container/inputcontainer"] = {}
package.loaded["ui/widget/textboxwidget"] = {}
dofile(patches.."/KoboAbout.lua")
local audio = dofile(fork.."/audiobook_gettext.lua")
local function report(where, value, original)
    if not original:lower():find("koreader", 1, true) and not value:lower():find("koreader", 1, true) then return end
    -- A rename must not silently break a working help link or directory.
    for token in original:gmatch("[a-zA-Z0-9:./_-]+") do
        local project = "https://github.com/koreader/koreader"
        local target = token:gsub("%.$", "")
        if target == project or target == project.."/issues" then
            local expected = "https://github.com/lucasperretta/fern"..target:sub(#project+1)
            assert(value:find(expected, 1, true), where..": missing Fern destination")
        elseif (token:match("^https?://") or token:match("^koreader/") or token == "resources/koreader.svg")
            and token:find("koreader", 1, true) and not value:find(token, 1, true) then
            error(where..": altered technical reference "..token)
        end
    end
    if value:lower():find("koreader", 1, true) then
        print(where, (value:gsub("\n", "\\n"):gsub("[\r\t]", " ")))
    end
end
for line in io.lines(input) do
    local where, kind, hex = line:match("^(.-)\t(.-)\t(.*)$")
    local msg = hex:gsub("..", function(s) return string.char(tonumber(s,16)) end)
    local g = where:match("^audiobook/") and audio or core
    local value
    if kind == "C_" or kind == "pgettext" then value = g.pgettext("", msg)
    elseif kind == "N_" or kind == "ngettext" then value = g.ngettext(msg, msg, 1)
    elseif kind == "NC_" or kind == "npgettext" then value = g.npgettext("", msg, msg, 1)
    else value = g(msg) end
    report(where, value, msg)
end
local function scan(g, where, catalog, ctx)
    for id, value in pairs(catalog) do
        if type(value) == "table" then
            for i in pairs(value) do
                g.getPlural = function() return i end
                report(where, ctx and g.npgettext(ctx, id, id, 1) or g.ngettext(id, id, 1), value[i])
            end
        else
            report(where, ctx and g.pgettext(ctx, id) or g(id), value)
        end
    end
end
for i=5,#arg do
    local domain, lang = arg[i]:match("^(.-)/(.+)$")
    local g = domain == "audiobook" and audio or core
    g.changeLang(lang)
    assert(g.current_lang == lang, "could not load "..arg[i])
    scan(g, arg[i], g.translation)
    for ctx, catalog in pairs(g.context) do scan(g, arg[i], catalog, ctx) end
end
"""


def sources(stock, fork, work):
    # Apply the release's actual patch stack to a temporary copy. Overlay it
    # on stock so replaced strings are never counted a second time.
    package = BUILD["Package"](work / "package")
    BUILD["add_core"](package, ROOT, stock, work)
    BUILD["add_fern"](package, ROOT, "0.0.0")
    BUILD["add_launcher"](package, ROOT)
    sync = os.environ.get("STORYTELLERSYNC_SRC")
    if sync:
        BUILD["add_storytellersync"](package, ROOT, sync, work)
    staged = package.root / BUILD["KOREADER"]
    files = {str(p.relative_to(stock)): p for folder in ("frontend", "plugins")
             for p in (stock / folder).rglob("*.lua")}
    files.update({p.name: p for p in stock.glob("*.lua")})
    files.update({str(p.relative_to(staged)): p for p in staged.rglob("*.lua")})
    loader = BUILD["RENDERER_LOADER"]
    files["patches/" + loader] = ROOT / "patches" / loader
    subprocess.run(["bash", "tests/installed-btmanager.sh", str(work)], cwd=ROOT, check=True,
                   env=dict(os.environ, AUDIOBOOK_FORK=str(fork)), stdout=subprocess.DEVNULL)
    for p in fork.glob("*.lua"):
        files["audiobook/" + p.name] = work / p.name if p.name == "btmanager.lua" else p
    for name, path in sorted(files.items()):
        yield name, path.read_text()
    # Without the optional plugin source, check additions in the shipped diffs.
    for patch in ([] if sync else BUILD["SYNC_PATCHES"]):
        yield patch, "\n".join(line[1:] if line.startswith("+") and not line.startswith("+++") else ""
                               for line in (ROOT / patch).read_text().splitlines())
    for p in staged.glob("*.sh"):
        for n, line in enumerate(p.read_text().splitlines(), 1):
            if "./fbink " in line and not line.lstrip().startswith("#"):
                yield f"{p.name}:{n}", line.replace("%KOREADER%", "")
    for p in (package.root / ".adds/nm").glob("*"):
        if p.suffix != ".png":
            for n, line in enumerate(p.read_text().splitlines(), 1):
                m = re.search(r"menu_item:\w+:([^:]+)|dbg_toast:(.+)|menu_main_15505_(?:tap_item|label):(.+)", line)
                if m:
                    yield f"nickelmenu/{p.name}:{n}", repr(m[1] or m[2] or m[3])


def main(stock, fork, work):
    messages, errors, credits, targets, failed = [], [], Counter(), Counter(), set()

    def check(where, text, source):
        name = where.split(":")[0]
        for target in TARGET.findall(text):
            targets[target] += 1
        text = TARGET.sub("", text)
        if name in ABOUT:
            # Only a credit line qualifies. A second one still fails the count.
            text, count = re.subn(r"^Based on KOReader\.?$", "", text, flags=re.M)
            credits[name] += count
        hit = text.lower().find("koreader")
        if hit >= 0:
            failed.add(source)
            errors.append(f"{where}: {text[max(0,hit-30):hit+45]!r}")

    count, inputs = 0, {}
    for name, source in sources(stock, fork, work):
        count += 1
        for pos, text in literals(source):
            if "koreader" not in text.lower():
                continue
            prefix = source[max(0, pos-140):pos]
            where = f"{name}:{source.count(chr(10), 0, pos)+1}"
            call = TRANSLATE.search(prefix)
            if call and (not call[2] or call[1] not in ("_", "gettext")):
                messages.append("\t".join((where, call[1], text.encode().hex())))
                inputs[where] = name
            elif not internal(name, prefix, text):
                check(where, text, name)

    data = work / "messages"
    data.write_text("\n".join(messages) + "\n")
    catalogs = [domain + "/" + p.parent.name for domain, directory, ext in
                (("stock", stock, "mo"), ("audiobook", fork, "po"))
                for p in sorted(directory.glob("l10n/*/koreader." + ext))]
    if not all(any(c.startswith(d + "/") for c in catalogs) for d in ("stock", "audiobook")):
        raise SystemExit("Missing stock or audiobook translation catalogs")
    result = subprocess.run([os.environ["LUAJIT"], "-", stock, ROOT / "patches", fork, data, *catalogs],
                            input=RENDER, stdout=subprocess.PIPE, text=True, check=True)
    for line in result.stdout.split("\n"):
        if line:
            where, value = line.split("\t", 1)
            check(where, value.replace("\\n", "\n"), inputs.get(where, where))
    for name in ABOUT:
        if credits[name] != 1:
            failed.add(name + " credit")
            errors.append(f"{name}: expected one {CREDIT!r}, found {credits[name]}")
    print(f"Scanned {count} inputs, {len(messages)} branded msgids, {len(catalogs)} catalogs")
    print("About credits:", ", ".join(f"{name} ({credits[name]})" for name in ABOUT))
    print("Technical references preserved:", ", ".join(f"{t} ({n})" for t, n in sorted(targets.items())))
    if errors:
        print("Visible KOReader references or missing credits:\n" + "\n".join(sorted(errors)))
    # One check for every input, every translation catalog and every page that owes the credit. One of them fails
    # once, however many findings it has.
    print(f"{count + len(catalogs) + len(ABOUT)} checks, {len(failed)} failures")
    if errors:
        raise SystemExit(1)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(tmp))
