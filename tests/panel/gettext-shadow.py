#!/usr/bin/env python3
# run-host: {repo} {fork}
# scans: patches/**/*.lua ssh/** forks/audiobook.koplugin/**/*.lua
# tier: everyday
"""Static scan: no shipped Lua calls `_(...)` where a loop variable, parameter or
other local named `_` hides the gettext `_`.

`for _, x in ipairs(t) do ... _("text") ... end` calls the loop's number, not
gettext, and fails with "attempt to call local '_' (a number value)" when that
line is reached. The scan tokenizes Lua, tracks lexical scopes through
initializers and repeat conditions, and recognizes the catalog imports and
fallbacks used by Fern. Uninitialized locals count as shadows until assigned.

Usage: python3 tests/panel/gettext-shadow.py <repo root> [audiobook fork] [extra Lua files or folders...]
Scans the repo's patches/ (with storyteller-home/), ssh/, the fork's Lua outside
tests/ and dev/, and anything else named. A built-in self-test runs first.
"""
import re
import sys
from pathlib import Path

KEYWORDS = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
            "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
NUMBER = re.compile(r"0[xX][0-9a-fA-F.]+(?:[pP][+-]?\d+)?|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?")
LONG_OPEN = re.compile(r"\[(=*)\[")


def tokens(text):
    """(kind, value, line): kind is name, kw, str, num or op."""
    i, line, n = 0, 1, len(text)
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c in " \t\r\f\v":
            i += 1
        elif text.startswith("--", i):
            m = LONG_OPEN.match(text, i + 2)
            if m:
                end = text.find("]" + m.group(1) + "]", m.end())
                end = n if end < 0 else end + len(m.group(1)) + 2
            else:
                end = text.find("\n", i)
                end = n if end < 0 else end
            line += text.count("\n", i, end)
            i = end
        elif c in "\"'":
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if text[j] == "\\" else 1
            yield ("str", text[i:j + 1], line)
            line += text.count("\n", i, j + 1)
            i = j + 1
        elif c == "[" and LONG_OPEN.match(text, i):
            m = LONG_OPEN.match(text, i)
            end = text.find("]" + m.group(1) + "]", m.end())
            end = n if end < 0 else end + len(m.group(1)) + 2
            yield ("str", text[i:end], line)
            line += text.count("\n", i, end)
            i = end
        elif NAME.match(text, i):
            word = NAME.match(text, i).group(0)
            yield ("kw" if word in KEYWORDS else "name", word, line)
            i += len(word)
        elif c.isdigit() or (c == "." and i + 1 < n and text[i + 1].isdigit()):
            m = NUMBER.match(text, i)
            yield ("num", m.group(0), line)
            i = m.end()
        elif text.startswith("...", i):
            yield ("op", "...", line)
            i += 3
        elif text.startswith(("..", "::", "==", "~=", "<=", ">="), i):
            yield ("op", text[i:i + 2], line)
            i += 2
        else:
            yield ("op", c, line)
            i += 1


# The scanner only needs the extent of an expression and whether it supplies
# gettext. Keep Lua's expression and statement boundaries (newlines don't
# terminate either), without executing any of the shipped code.
BINARY = {"+", "-", "*", "/", "%", "^", "..", "==", "~=", "<", ">", "<=", ">=", "and", "or"}
CATALOGS = {"gettext", "audiobook_gettext"}


def scan(text):
    """Lines (call line, declaration line, how declared) where a local hides gettext."""
    toks = list(tokens(text)) + [("eof", "", 0)]
    words = [t[1] for t in toks]
    found = []
    i = 0

    def take(word):
        nonlocal i
        if words[i] != word:
            return False
        i += 1
        return True

    def expect(word):
        if not take(word):
            raise ValueError(f"line {toks[i][2]}: expected {word}, got {words[i]!r}")

    def names():
        nonlocal i
        result = []
        while toks[i][0] == "name" or words[i] == "...":
            result.append(toks[i])
            i += 1
            if take("<"):  # Lua local attributes
                i += 1
                expect(">")
            if not take(","):
                break
        return result

    def function_body(env):
        expect("(")
        params = names()
        expect(")")
        block(env.copy(), params, "function parameter")
        expect("end")

    def arguments(env):
        nonlocal i
        if take("("):
            args = [] if words[i] == ")" else expressions(env)
            expect(")")
            return args
        if take("{"):
            while words[i] != "}":
                if take("["):
                    expr(env)
                    expect("]")
                    expect("=")
                elif toks[i][0] == "name" and words[i + 1] == "=":
                    i += 2
                expr(env)
                if not take(",") and not take(";"):
                    break
            expect("}")
            return [None]
        return [atom(env)]

    def atom(env):
        nonlocal i
        # Only the catalog imports, their aliases and the fork's callable
        # fallback matter. Everything else has an unknown value.
        kind, word, line = toks[i]
        if take("function"):
            function_body(env)
            return "function"
        if word == "{":
            arguments(env)
            return None
        if word in ("not", "-", "#"):
            i += 1
            atom(env)
            return None
        if take("("):
            value = expr(env)
            expect(")")
        else:
            i += 1
            if kind == "str":
                bracket = LONG_OPEN.match(word)
                edge = bracket.end() if bracket else 1
                return "catalog" if word[edge:-edge] in CATALOGS else None
            if kind != "name":
                return None
            value = env[word][0] if word in env else None
            if word not in env and word in ("require", "pcall"):
                value = word
        while True:
            if take(".") or take(":"):
                i += 1
                value = None
            elif take("["):
                expr(env)
                expect("]")
                value = None
            elif words[i] in ("(", "{") or toks[i][0] == "str":
                if word == "_" and "_" in env and value != "gettext":
                    found.append((line, *env["_"][1:]))
                args = arguments(env)
                if value == "require" and args == ["catalog"]:
                    value = "gettext"
                elif value == "pcall" and args == ["require", "catalog"]:
                    value = "catalog-pcall"
                else:
                    value = None
            else:
                return value
            word = None

    def expr(env):
        nonlocal i
        value = atom(env)
        while words[i] in BINARY:
            op = words[i]
            i += 1
            rhs = atom(env)
            if op == "and" and value == "catalog-ok" and rhs == "gettext":
                value = "guarded"
            elif op == "or" and value == "guarded" and rhs == "function":
                value = "gettext"
            else:
                value = None
        return value

    def expressions(env):
        values = [expr(env)]
        while take(","):
            values.append(expr(env))
        if values[-1] == "catalog-pcall":
            values[-1:] = ["catalog-ok", "gettext"]
        return values

    def merge(env, branches):
        # Trust an assignment only if every path agrees, including the
        # implicit else or the possibility that a loop never runs.
        for name, binding in branches[0].items():
            if any(b[name] != binding for b in branches[1:]):
                binding = (None, *binding[1:])
            env[name] = binding

    def block(env, params=(), how="local", repeat=False):
        nonlocal i
        # Keep writes to existing bindings, restore locals at block exit.
        saved = {}

        def bind(targets, values, local, origin="local"):
            for index, (_, name, line) in enumerate(targets):
                value = values[index] if index < len(values) else None
                if local:
                    saved.setdefault(name, env.get(name))
                    env[name] = (value, line, origin)
                elif name in env:
                    env[name] = (value, *env[name][1:])

        bind(params, [], True, how)
        while words[i] not in ("", "end", "until", "else", "elseif"):
            if take("do"):
                block(env)
                expect("end")
            elif take("repeat"):
                block(env, repeat=True)
            elif take("if"):
                branches = []
                while True:
                    expr(env)
                    expect("then")
                    branch = env.copy()
                    block(branch)
                    branches.append(branch)
                    if not take("elseif"):
                        break
                branch = env.copy()
                if take("else"):
                    block(branch)
                expect("end")
                merge(env, [branch, *branches])
            elif words[i] in ("for", "while"):
                params = []
                if take("for"):
                    params = names()
                    if not take("="):
                        expect("in")
                else:
                    i += 1
                expressions(env)
                expect("do")
                body = env.copy()
                block(body, params, "for-loop variable")
                merge(env, [env, body])
                expect("end")
            elif take("local"):
                if take("function"):
                    bind([toks[i]], ["function"], True)
                    i += 1
                    function_body(env)
                else:
                    targets = names()
                    # The new locals are out of scope in their initializers.
                    bind(targets, expressions(env) if take("=") else [], True)
            elif take("function"):
                i += 1
                while take(".") or take(":"):
                    i += 1
                function_body(env)
            elif take("::"):
                i += 1
                expect("::")
            elif take("goto"):
                i += 1
            elif take("return"):
                if words[i] not in ("", ";", "else", "elseif", "end", "until"):
                    expressions(env)
            elif take(";") or take("break"):
                continue
            else:
                targets = []
                while True:
                    start = i
                    expr(env)
                    targets.append(toks[start] if i == start + 1 else ("", "", 0))
                    if not take(","):
                        break
                if take("="):
                    bind(targets, expressions(env), False)
        if repeat:
            expect("until")
            expr(env)
        for name, old in saved.items():
            if old is None:
                del env[name]
            else:
                env[name] = old

    block({})
    expect("")
    return found


SELF_TEST = [
    ('local _; if x then _ = require "gettext" end\n_("not always set")', [(2, 1)]),
    ('local _ = require "gettext"\n_ = 3\n_("gettext")', [(3, 1)]),
    ('local _; local ok, gt = pcall(require, "audiobook_gettext")\n'
     'if ok then _ = gt else _ = require "gettext" end\n_("ok")', []),
    ('local _; local ok, gt = pcall(require, "gettext")\n'
     '_ = ok and gt or function(s) return s end\n_("ok")', []),
    ('local _ = require "gettext"\nrepeat local _ = 3 until done\n_("ok")', []),
    ('for _, x in ipairs{1} do local y\n_("x") end', [(2, 1)]),
    ('repeat local _, y = 1, 2\nuntil _("x")', [(2, 1)]),
    ('local _ = require("gettext")\nrepeat local _ = 1 until done and (ok or _("x"))\n_("ok")', [(2, 2)]),
    ('do local _; print(_("Hello")) end', [(1, 1)]),
    ('do local _ = 3; print(_("gettext")) end', [(1, 1)]),
    ('local _\n_("before")\n_ = require "gettext"\n_("after")', [(2, 1)]),
    ('local _ = require("gettext")\nlocal _ = _("ok")\n_("bad")', [(3, 2)]),
    ('local _ = require("gettext")\nfor _, s in ipairs{1} do\n  print(_("%1 seconds"))\nend\n', [(3, 2)]),
    ('local _ = require("gettext")\nfor _, s in ipairs{1} do print(s) end\nprint(_("ok"))\n', []),
    ('local _ = require("audiobook_gettext")\nlocal f = function(_, x) return _("x") end\n', [(2, 2)]),
    ('local _ = require("gettext")\nlocal function f(_, x) return x end\nreturn _("x")\n', []),
    ('local _ = require("gettext")\ndo local a, _ = 1, 2\n  if a then t(_"x") end\nend\nt(_("y"))\n', [(3, 2)]),
    ('local _ = require("gettext")\nlocal s = "for _, x in pairs(t) do _(x) end" -- for _ in x do _("y") end\n'
     '--[[ for _ in x do _("z") end ]]\nprint(_("ok"), t._("x"))\n', []),
    ('local _ = require("gettext")\nfor i = 1, 2 do\n  for _ in pairs(t) do end\n  print(_("ok"))\nend\n', []),
    ('local _ = require("gettext")\nif x then\n  local _ = 5\nelse\n  print(_("ok"))\nend\n', []),
    ('local _\ndo _ = require("gettext") end\nfor i, x in ipairs(t) do print(_("ok")) end\n', []),
    ('local _ = require("gettext")\nfor _, v in ipairs(t) do\n  local _ = require("gettext")\n  print(_("ok"))\nend\n', []),
]


def self_test():
    for source, expected in SELF_TEST:
        got = [(call, decl) for call, decl, _ in scan(source)]
        if got != expected:
            sys.exit(f"FAIL: scanner self-test: expected {expected}, got {got} for:\n{source}")


def shipped_lua(repo, fork, extra):
    files = sorted((repo / "patches").rglob("*.lua")) + sorted((repo / "ssh").rglob("*.lua"))
    if fork and fork.is_dir():
        files += sorted(p for p in fork.rglob("*.lua")
                        if not {"tests", "dev", ".git"} & set(p.relative_to(fork).parts))
    for item in extra:
        files += sorted(item.rglob("*.lua")) if item.is_dir() else [item]
    return files


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    self_test()
    repo = Path(sys.argv[1])
    fork = Path(sys.argv[2]) if len(sys.argv) > 2 else repo / "forks/audiobook.koplugin"
    files = shipped_lua(repo, fork, [Path(p) for p in sys.argv[3:]])
    problems, failed = [], set()
    for path in files:
        text = path.read_text(encoding="utf-8", errors="replace")
        try:
            findings = scan(text)
        except (ValueError, IndexError) as exc:
            sys.exit(f"FAIL: {path}: cannot scan Lua: {exc}")
        for call, decl, how in findings:
            failed.add(path)
            problems.append(f"{path}:{call}: _(...) calls the {how} `_` from line {decl}, not gettext")
    for problem in problems:
        print("FAIL: " + problem)
    # One check for every file and every sample of the self-test, which stops the run when it fails. A file fails
    # once, however many findings it has.
    print(f"{len(files) + len(SELF_TEST)} checks, {len(failed)} failures")
    if problems:
        sys.exit(1)


if __name__ == "__main__":
    main()
