-- One small made-up read-along book, zipped by the test. Not a test: nothing here checks the plugin.
--   local Book = T.use("book")
--   Book.zip(path, files)   an EPUB of files, { name = text }
--   Book.files()            the book's files, to change before zipping: two chapters, three spoken sentences and an
--                           empty one, one recording. It is written the way real tools write it: the manifest in
--                           another order than the spine, XML over several lines, a percent-encoded file name, "["
--                           in a name, ids that both chapters use, self-closing page marks.
--   Book.lfs()              the folder functions of KOReader's lfs on the real disk: attributes and dir
return function(T)
    local Book = {}
    function Book.files()
        return {
            ["META-INF/container.xml"] = [[<container><rootfiles>
                <rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>]],
            ["OEBPS/package.opf"] = [[<package>
              <manifest>
                <item id="c2" href="text/chapter%20two.xhtml" media-type="application/xhtml+xml" media-overlay="o2"/>
                <item id="o2" href="smil/a.smil" media-type="application/smil+xml"/>
                <item id="c1" href="text/one.xhtml" media-type="application/xhtml+xml" media-overlay="o1"/>
                <item id="o1" href="smil/b.smil" media-type="application/smil+xml"/>
                <item id="cover" href="text/cover.xhtml" media-type="application/xhtml+xml"/>
                <item id="sound" href="audio/part[1].mp4" media-type="audio/mp4"/>
                <item href="toc.ncx" id="ncx" media-type="application/x-dtbncx+xml"/>
              </manifest>
              <spine toc="ncx"><itemref idref="cover"/><itemref idref="c1"/><itemref idref="c2"/></spine>
            </package>]],
            ["OEBPS/toc.ncx"] = [[<ncx><navMap>
              <navPoint id="n1"><navLabel><text>The lamp</text></navLabel><content src="text/one.xhtml"/></navPoint>
              <navPoint id="n2"><navLabel><text>The tide</text></navLabel><content src="text/chapter%20two.xhtml#s1"/></navPoint>
            </navMap></ncx>]],
            ["OEBPS/text/cover.xhtml"] = "<html><body><p>A made-up book</p></body></html>",
            ["OEBPS/text/one.xhtml"] = [[<html><body><h1>One</h1>
<p><span id="s1">The <i><span class="it">green</span></i> lamp &amp; the bell<span epub:type="pagebreak" id="pg2"/> rang.</span> <span id="s2">“Look up”</span>. Nobody did.</p>
</body></html>]],
            ["OEBPS/text/chapter two.xhtml"] = [[<html><body>
<p>Before.</p>
<div><p><span id="s1">Then the tide came in.</span> <span id="s2"> </span></p></div>
</body></html>]],
            ["OEBPS/smil/b.smil"] = [[<smil><body><seq>
              <par id="p1">
                <text src="../text/one.xhtml#s1"/>
                <audio src="../audio/part[1].mp4" clipBegin="0:00:00.500" clipEnd="2.25s"/>
              </par>
              <par id="p2"><text src="../text/one.xhtml#s2"/>
                <audio clipBegin="2250ms" clipEnd="00:04.0" src="../audio/part[1].mp4"></audio></par>
            </seq></body></smil>]],
            ["OEBPS/smil/a.smil"] = [[<smil><body>
              <par><text src="../text/chapter%20two.xhtml#s1"/><audio src="../audio/part[1].mp4" clipBegin="1:01:00" clipEnd="3661.5"/></par>
              <par><text src="../text/chapter%20two.xhtml#s2"/><audio src="../audio/part[1].mp4" clipBegin="3661.5" clipEnd="1.02h"/></par>
            </body></smil>]],
            ["OEBPS/audio/part[1].mp4"] = "the recording",
        }
    end

    local function write(path, text)
        local file = assert(io.open(path, "wb"))
        file:write(text)
        file:close()
    end
    function Book.zip(path, files)
        local folder, names, folders = T.folder(), {}, {}
        for name in pairs(files) do
            names[#names + 1] = name
            folders[#folders + 1] = T.quote(folder .. "/" .. (name:match("^(.*)/") or ""))
        end
        table.sort(names)
        T.run("mkdir -p " .. table.concat(folders, " "))
        for name, text in pairs(files) do write(folder .. "/" .. name, text) end
        write(folder .. "/.names", table.concat(names, "\n") .. "\n")
        os.remove(path)
        local ok = T.run(("cd %s && zip -q -X -@ %s < .names"):format(T.quote(folder), T.quote(path)))
        assert(ok, "zip failed")
        return path
    end

    local function ask(command)
        local pipe = assert(io.popen(command .. " 2>/dev/null"))
        local text = pipe:read("*a")
        pipe:close()
        return text
    end
    local STAT = jit.os == "OSX" and "stat -f %m " or "stat -c %Y "
    function Book.lfs()
        local lfs = {}
        function lfs.attributes(path, field)
            local file = io.open(path, "rb")
            if not file then return nil end
            local _, _, code = file:read(1)
            local all = setmetatable({ mode = code == 21 and "directory" or "file", size = file:seek("end") }, { -- EISDIR
                __index = function(all, name) -- asked of the system only when the plugin looks
                    if name ~= "modification" then return nil end
                    all.modification = tonumber(ask(STAT .. T.quote(path)):match("%d+"))
                    return rawget(all, "modification")
                end })
            file:close()
            if field then return all[field] end
            return all
        end
        function lfs.dir(path) return ask("ls -a " .. T.quote(path)):gmatch("[^\n]+") end -- with . and .., as lfs
        return lfs
    end
    return Book
end
