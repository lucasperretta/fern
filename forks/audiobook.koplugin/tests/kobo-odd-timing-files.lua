-- run-host:
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua
-- tier: read-along
-- needs: zip unzip
-- Timing and chapter files written in unusual ways, each in a small made-up book. The plugin searches these files
-- with shortcuts, for speed: every oddity must still be read as it was before them, right or wrong.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
T.koreader()
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn, package.loaded.logger.err = function() end, function() end -- the plugin's log
local Book = T.use("book")
package.loaded["libs/libkoreader-lfs"] = Book.lfs()
T.module("ffi/util", dofile(T.stock() .. "/ffi/util.lua")) -- the library's stand-in has no pipe
local Overlay = dofile(T.plugin() .. "/epubmediaoverlay.lua")

-- The name of a case, its timing file, its chapter and what is read from them. @ is the chapter file, "%" the sound,
-- going in and coming out. What is read: element id, sentence, place in the page, seconds, sound file.
local function par(id, begin, stop)
    return ('<par><text src="@#%s"/><audio src="%%" clipBegin="%s" clipEnd="%s"/></par>'):format(id, begin or "1s", stop or "2s")
end
local function span(id, text) return ('<span id="%s">%s</span>'):format(id, text) end
local CASES = {
    {"attributes in another order, other quotes",
        [[<par id="p"><audio clipEnd="4s" src="%" clipBegin='3s'/><text id="t" src = "@#a"/></par>
          <par><text src='@#b'/><audio clipBegin = "4s" clipEnd="5s" src="%"/></par>
          <par><text src="@#c"/><audio src='../audio/x.mp4' clipBegin="5s" clipEnd="6s"/></par>]],
        [[<p><span class="k" id="a">One.</span> <span id='b'>Two.</span> <span id = "c">Three.</span></p>]],
        { "a | One. | body/p/span | 0 to 4 | %",
          "../audio/x.mp4 | ../audio/x.mp4 | - | 4 to 5 | %" }},
    {"comments",
        "<!-- " .. par("a") .. " -->" .. par("b", "2s", "3s") .. '<par><!-- <text src="@#x"/> --><text src="@#c"/><audio src="%" clipEnd="4s"/></par>',
        "<!-- " .. span("a", "Hidden.") .. " --><p><!-- <b> -->" .. span("b", "One<!-- not said -->.") .. "</p><p>" .. span("c", "Two.") .. "</p>",
        { "a | Hidden. | body/span | 1 to 2 | %",
          "b | One. | body/p/b/span | 2 to 3 | %",
          "x | @#x | - | 0 to 4 | %" }},
    {"empty elements",
        "<par/>" .. par("a") .. "<par></par>" .. '<par><text src="@#b"/><audio src="%" clipBegin="2s" clipEnd="3s"></audio></par>',
        '<p/><p><br/><span id="pg" /><span id="a">One <span id="mark"/>and<br/>more.</span><img/><span id="b">Two.</span><span id="c"></span></p>',
        { "a | One andmore. | body/p[2]/span[2] | 1 to 2 | %",
          "b | Two. | body/p[2]/span[3] | 2 to 3 | %" }},
    {"namespaces",
        '<smil:par><smil:text src="@#a"/><smil:audio src="%"/></smil:par>' .. par("b"),
        '<svg:g id="g"><svg:g><span xml:id="b">In a drawing.</span></svg:g></svg:g>' .. span("a", "One."),
        { "b | In a drawing. | body/svg:g/svg:g/span | 1 to 2 | %" }},
    {"a > inside a value",
        '<par title="a > b"><text src="@#a"/><audio src="%" clipEnd="1s"/></par>' .. par("b", "2s", "3s")
            .. '<par><text title="c>d" src="@#c"/><audio src="%" clipEnd="4s"/></par>'
            .. '<par><text src="@#d"/><audio title="e>f" src="%" clipEnd="5s"/></par>',
        '<p title="g > h"><span title="1 > 0" id="a">One.</span>' .. span("b", "Two > one.") .. span("c", "Three.") .. "</p>",
        { "a | @#a | - | 0 to 1 | %",
          "b | Two > one. | body/p/span[2] | 2 to 3 | %",
          "c | Three. | body/p/span[3] | 0 to 4 | %" }},
    {"whitespace between > and < inside a value",
        '<par><text src="@#a>\n  <b"/><audio src="../audio/x>  <y.mp4" clipBegin="1s" clipEnd="2s"></audio></par>',
        span("a><b", "One."),
        { "a><b | @#a><b | - | 1 to 2 | OEBPS/audio/x><y.mp4" }},
    {"escaped characters",
        par("a") .. '<par><text src="@#b"/><audio src="../audio/a%20&amp;b.mp4" clipEnd="1s"/></par>',
        "<p>" .. span("a", "A &amp; B &amp;lt; &lt;b&gt; &quot;c&quot;&nbsp;&#160; it&#39;s &apos;d&apos; &#8212; &unknown; &") .. "</p>" .. span("b", "&nbsp;"),
        { [[a | A & B < <b> "c" it's 'd' &#8212; &unknown; & | body/p/span | 1 to 2 | %]],
          "b | @#b | body/span | 0 to 1 | OEBPS/audio/a%20&amp;b.mp4" }},
    {"Windows line ends",
        '\r\n<par id="p">\r\n\t<text src="@#a"/>\r\n\t<audio\r\n src="%"\r\n clipBegin="1s"\r\n clipEnd="2s"/>\r\n</par>\r\n' .. par("b", "2s", "3s"),
        "<p>\r\n<span\r\n id=\"a\">\r\n One\r\n\ttwo. \r\n</span>\r\n" .. span("b", "Three.\r\n") .. "\r\n</p>",
        { "a | One two. | body/p/span | 1 to 2 | %",
          "b | Three. | body/p/span[2] | 2 to 3 | %" }},
    {"cues without audio, without text, and one in a longer name",
        '<par><text src="@#a"/></par><par><audio src="%" clipBegin="1s" clipEnd="2s"/></par><param name="x"/>' .. par("b", "2s", "3s")
            .. '<par><text src="@"/><audio src="%"/></par><par><text src="@#c"/><audio clipBegin="3s"/></par>' .. par("missing", "3s", "4s"),
        "<p>" .. span("a", "One.") .. span("b", "Two.") .. span("c", "Three.") .. "</p>",
        { "../audio/x.mp4 | ../audio/x.mp4 | - | 1 to 2 | %",
          "b | Two. | body/p/span[2] | 2 to 3 | %",
          "@ | @ | - | 0 to 0 | %",
          "missing | @#missing | - | 3 to 4 | %" }},
    {"times in every form",
        par("a", "0:00:01.5", "0:01:02.25") .. par("b", "01:03", "64.5") .. par("c", " 65000ms ", "1.5min") .. par("d", "0.5h", "soon"),
        span("a", "One.") .. span("b", "Two.") .. span("c", "Three.") .. span("d", "Four."),
        { "a | One. | body/span | 1.5 to 62.25 | %",
          "b | Two. | body/span[2] | 63 to 64.5 | %",
          "c | Three. | body/span[3] | 65 to 90 | %",
          "d | Four. | body/span[4] | 1800 to 0 | %" }},
    {"sounds in other folders",
        ('<par><text src="@#a"/><audio src="./../audio/../audio/x.mp4"/></par><par><text src="@#b"/><audio src="/OEBPS/audio/x.mp4"/></par>'
            .. '<par><text src="@#c"/><audio src="../../../audio/x.mp4"/></par>'),
        span("a", "One.") .. span("b", "Two.") .. span("c", "Three."),
        { "a | One. | body/span | 0 to 0 | OEBPS/smil/audio/x.mp4",
          "b | Two. | body/span[2] | 0 to 0 | /OEBPS/audio/x.mp4",
          "c | Three. | body/span[3] | 0 to 0 | ../audio/x.mp4" }},
    {"nested, unclosed and repeated elements",
        par("a") .. par("b") .. par("c") .. par("d") .. par("e") .. par("f") .. "<par><text src=\"@#g\"/>",
        '<DIV><p>x</p><P>y<br><i><span id="a">One <span id="b"><b>two</b></span> three.</span></i></p></span>'
            .. span("c", "First.") .. "<p>" .. span("c", "Again.") .. "</p></div></div></div>" .. span("d", "Out.") .. '</p></p><p><span id="e">In</p><p>two</span></p><span id="f">Never closed.',
        { "a | One two three. | body/div/p[2]/br/i/span | 1 to 2 | %",
          "b | two | body/div/p[2]/br/i/span/span | 1 to 2 | %",
          "c | First. | body/div/span | 1 to 2 | %",
          "d | Out. | - | 1 to 2 | %",
          "e | Intwo | p/span | 1 to 2 | %",
          "f | @#f | - | 1 to 2 | %" }},
    -- One narration cue written in a way that ends the quick reading of a file, and a plain one after it.
    -- Nothing of the second may be read into the first.
    {"an audio tag that is never closed",
        '<par><text src="@#a"/><audio src="%" clipBegin="1s" clipEnd="2s"></par>' .. par("b", "3s", "4s"), "",
        { "b | @#b | - | 3 to 4 | %" }},
    {"no text tag",
        '<par><audio src="../audio/y.mp4" clipBegin="1s" clipEnd="2s"/></par>' .. par("b", "3s", "4s"), "",
        { "../audio/y.mp4 | ../audio/y.mp4 | - | 1 to 2 | OEBPS/audio/y.mp4", "b | @#b | - | 3 to 4 | %" }},
    {"no audio tag",
        '<par><text src="@#a"/></par>' .. par("b", "3s", "4s"), "",
        { "b | @#b | - | 3 to 4 | %" }},
    {"a comment between the tags",
        '<par><text src="@#a"/><!-- <audio src="../audio/y.mp4"/> --><audio src="%" clipBegin="1s" clipEnd="2s"/></par>'
            .. par("b", "3s", "4s"), "",
        { "a | @#a | - | 0 to 0 | OEBPS/audio/y.mp4", "b | @#b | - | 3 to 4 | %" }},
    {"a comment inside the audio tag",
        '<par><text src="@#a"/><audio <!-- one --> src="%" clipBegin="1s" clipEnd="2s"/></par>' .. par("b", "3s", "4s"), "",
        { "b | @#b | - | 3 to 4 | %" }},
    {"a comment inside the text tag",
        '<par><text <!-- one --> title="@#a"/><audio src="../audio/y.mp4" clipBegin="1s" clipEnd="2s"/></par>' .. par("b", "3s", "4s"), "",
        { "../audio/y.mp4 | ../audio/y.mp4 | - | 1 to 2 | OEBPS/audio/y.mp4", "b | @#b | - | 3 to 4 | %" }},
    {"a sound in single quotes",
        [[<par><text src="@#a"/><audio src='../audio/y.mp4' clipBegin="1s" clipEnd="2s"/></par>]] .. par("b", "3s", "4s"), "",
        { "b | @#b | - | 3 to 4 | %" }},
    {"a time in single quotes",
        [[<par><text src="@#a"/><audio src="%" clipBegin='1s' clipEnd="2s"/></par>]] .. par("b", "3s", "4s"), "",
        { "a | @#a | - | 0 to 2 | %", "b | @#b | - | 3 to 4 | %" }},
    {"attributes in another order, one missing",
        '<par><audio clipEnd="2s" src="%"/><text id="t" src="@#a"/></par>' .. par("b", "3s", "4s"), "",
        { "a | @#a | - | 0 to 2 | %", "b | @#b | - | 3 to 4 | %" }},
    {"a value whose quote is never closed",
        '<par><text src="@#a"/><audio clipBegin="1s" clipEnd="2s" src="../audio/y.mp4/></par>' .. par("b", "3s", "4s"), "",
        { "b | @#b | - | 3 to 4 | %" }},
    {"a sound in single quotes, before the text tag",
        [[<par><audio src='../audio/y.mp4' clipBegin="1s" clipEnd="2s"/><text src="@#a"/></par>]] .. par("b", "3s", "4s"), "",
        { "b | @#b | - | 3 to 4 | %" }},
    {"a time in the text tag",
        '<par><text clipBegin="9s" src="@#a"/><audio src="%" clipBegin="1s" clipEnd="2s"/></par>' .. par("b", "3s", "4s"), "",
        { "a | @#a | - | 1 to 2 | %", "b | @#b | - | 3 to 4 | %" }},
    {"an audio tag on each side of the text tag",
        '<par><audio src="../audio/y.mp4" clipBegin="1s" clipEnd="2s"/><text src="@#a"/><audio src="%" clipBegin="5s" clipEnd="6s"/></par>'
            .. par("b", "3s", "4s"), "",
        { "a | @#a | - | 1 to 2 | OEBPS/audio/y.mp4", "b | @#b | - | 3 to 4 | %" }},
}

local home = T.folder()
local function readBook(n, smil, chapter)
    local parser = Overlay:new{}
    local timing = parser:loadFromEpub(Book.zip(home .. "/" .. n .. ".epub", {
        ["META-INF/container.xml"] = [[<rootfile full-path="OEBPS/package.opf"/>]],
        ["OEBPS/package.opf"] = [[<manifest><item id="c" href="text/one%20two.xhtml" media-overlay="o"/>
            <item id="o" href="smil/one.smil"/></manifest><spine><itemref idref="c"/></spine>]],
        ["OEBPS/smil/one.smil"] = '<smil><body><seq id="s">' .. smil:gsub('"%%"', '"../audio/x.mp4"')
            :gsub("@", "../text/one%%20two.xhtml") .. "</seq></body></smil>",
        ["OEBPS/text/one two.xhtml"] = "<html><head><title>x</title></head><body>" .. chapter .. "</body></html>",
        ["OEBPS/audio/x.mp4"] = "sound",
    }), home)
    local lines = {}
    for i, cue in ipairs(timing or {}) do
        lines[i] = table.concat({ cue.fragment_id or cue.text_ref, cue.text or "-", cue.elem_path or "-",
            cue.start_time .. " to " .. cue.end_time, cue.audio_src }, " | ")
            :gsub("%.%./text/one%%20two%.xhtml", "@"):gsub("| OEBPS/audio/x%.mp4$", "| %%")
    end
    return lines
end
for n, case in ipairs(CASES) do
    local name, smil, chapter, want = unpack(case)
    local got = readBook(n, smil, chapter)
    for i = 1, math.max(#got, #want) do T.eq(got[i], want[i], name .. ", narration cue " .. i) end
end
T.finish()
