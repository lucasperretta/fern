#!/bin/sh
# run-host: {tmp}
# covers: tests/menu-render/run.sh tests/menu-render/build.py tests/menu-render/extract.py
# covers: tests/support/stock-plugin.lua
# covers: tests/menu-render/phase9/** tests/menu-render/labels.lua tests/menu-render/scene-theme.lua
# covers: release/public/tests/menu-render/assets/cover.jpg release/public/tests/menu-render/assets/shelf.jpg
# scans: patches/** icons/** assets/home-backgrounds/** tests/sentence-pagination/synthetic.py
# scans: forks/audiobook.koplugin/icons/** forks/audiobook.koplugin/audiobookplayer.lua
# scans: forks/audiobook.koplugin/playerbar.lua forks/audiobook.koplugin/miniicon.lua
# scans: forks/audiobook.koplugin/volumeindicator.lua forks/audiobook.koplugin/speedprefs.lua
# scans: forks/audiobook.koplugin/speeddial.lua forks/audiobook.koplugin/btui.lua
# scans: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/headphonedialog.lua
# scans: forks/audiobook.koplugin/headphonepicker.lua
# scans: forks/audiobook.koplugin/ferntimer.lua forks/audiobook.koplugin/absbrowse.lua
# tier: render
# needs: env:KOBO_ARM_BUILDER env:KOREADER_STOCK qemu-system-arm env:AUDIOBOOK_FORK
# limit: 7200
# Every scene of the new designs, each into its own folder. The narration cue scene draws with Fern's
# own renderer: set FERN_ARM_RENDERER to a built libkoreader-cre.so.
. tests/render/support/harness.sh
pictures=$KOBO_RENDER_OUT
scenes=tests/menu-render/phase9
modes="up-light up-night land-light land-night"

# scene NAME "PICTURES" "LINE THE SCENE ENDS WITH" [VARIABLE=VALUE...]
scene() {
    name=$1 states=$2 ending=$3
    shift 3
    KOBO_RENDER_OUT=$pictures/$name
    mkdir "$KOBO_RENDER_OUT"
    check "$name: the harness runs to its end" env KOBO_RENDER_SCRIPT="$PWD/$scenes/$name.lua" "$@" sh tests/menu-render/run.sh
    check "$name: no error" no_fault
    check "$name: the scene finished" logged "$ending"
    for state in $states; do
        check "$name: $state" drew "$state.png"
    done
    rm -f "$KOBO_RENDER_OUT/render.gz"
}
# each PREFIXES NAMES: every prefix with every name
each() {
    for prefix in $1; do for state in $2; do echo "$prefix-$state"; done; done
}
done_line="^KOBO_TEST_EXIT=0"

stage_set=$pictures/set-patches
mkdir "$stage_set"
cp -R patches/. "$stage_set/"
cp "$KOREADER_STOCK/fonts/nerdfonts/symbols.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSans.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSerif.ttf" "$stage_set/"
scene set "$(each "$modes" "$(each "home book" "gestures night-question recorder keep keep-on night-step coordinates date time schedule timeout long-time dpi cover stretch opacity footer interval dimmer altitude action levels list flashes place sleep exit name footer-text")")
    $(each "$modes" "$(each "book-bottom-cre" "1 2 3 4 5 6") $(each "book-bottom-kopt" "1 2 3 4 5 6 7")")" "$done_line" KOBO_RENDER_ICONS="$PWD/icons" KOBO_PATCHES="$stage_set"
rm -rf "$stage_set"

stage_dev=$pictures/dev-patches
mkdir "$stage_dev"
cp -R patches/. "$stage_dev/"
cp "$KOREADER_STOCK/plugins/terminal.koplugin/terminputtext.lua" "$KOREADER_STOCK/fonts/droid/DroidSansMono.ttf" "$KOREADER_STOCK/fonts/nerdfonts/symbols.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSans.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSerif.ttf" "$stage_dev/"
scene dev "$(each "$modes" "$(each "home book" "statistics empty aliases alias report ssh address restart shell invalid terminal editor qr defaults")")" "$done_line" KOBO_RENDER_ICONS="$PWD/icons" KOBO_PATCHES="$stage_dev"
rm -rf "$stage_dev"

scene s "$(each "$modes" "question status long notice pages cancel row min max disabled entry range reset pair palette")" "$done_line"
scene f "$(each "portrait landscape" "light night")" "$done_line"
scene b "$(each "$modes" "indicators use low little empty unknown charging full idle stats clear off zero zero-plug
    empty-table little-table unknown-table usb power reboot high memory updated retry charge restart failed detail
    none past long")" "$done_line" KOBO_RENDER_ICONS="$PWD/icons"
scene t "$(each "$modes" "grid fonts own long scope rows undo more settings empty zoom columns pdf-scope")" "$done_line"
scene li "$(each "$modes" "on off min max schedule english spanish brightness warmth")" "$done_line"
scene m "$(each "cre-upright cre-wide kopt-upright kopt-wide" "$(each "light night" "book-1 text-1 audio-1 accounts-1 settings-1 more-1")")
    $(each "cre-upright cre-wide" "$(each "light night" "stopped-1 playing-1 loading-1")")
    $(each "home-upright home-wide folder-upright folder-wide" "$(each "light night" "home-1 audio-1 accounts-1 settings-1 more-1")")
    $(each "home-upright home-wide" "$(each "light night" "long-1 long-2")")" "$done_line" KOBO_RENDER_ICONS="$PWD/icons"
scene l "$(each "$modes" "quiet mark again long-en long-es prepare p0 p40 p80
    $(each "find findslow dict wiki trans abslib abssearch absdown absprog opdsdown opdssync opdslists cloudmany wikisave
        dictdown wificon wifisign bton btcon btscan covers clock task" "waiting count failed")
    task-paused covers-paused wikisave-paused cloudmany-paused failure parser audio audio-reconnect audio-on
    complete resume wake plugin unavailable stripped word book offset dim")" "$done_line"

scene dl "$(each "$modes up-spanish land-spanish" "not-downloaded no-space not-saved not-started incomplete checksum-failed checksum-invalid
    unsupported-format multi-track no-epub edition-unavailable too-large server-refused http another-copy alternative
    sync-failed bad-data access unreachable could-not-start signed-out sign-in-required how-to-sign-in offline connecting
    wifi-failed syncing idle status-unknown") up-light-endless-title land-light-endless-title" "$done_line"
scene u "$(each "$modes" "row usual last full measuring unreadable empty none long ask ask-long busy open failed removed
    spanish-row spanish-usual spanish-full spanish-busy spanish-ask")" "$done_line" KOBO_RENDER_ICONS="$PWD/icons"

scene z "$(each "$modes" "cover-choose cover-ask folder-defaults folder-defaults-changed folder-defaults-save folder-defaults-invalid
    choose-folder choose-nested choose-file choose-audio choose-file-ask choose-book arrange arrange-checks arrange-sort
    delete delete-many exists move failed-move gone open-file open-random reset status home archived folders-above
    no-results results shortcuts shortcuts-none open-with open-with-defaults convert shortcut-held shortcut-options
    folder-setting script notebook archive field-search field-folder field-folder-taken field-password spanish")" "$done_line"
mkdir "$pictures/export-plugins"
cp tests/support/stock-plugin.lua "$pictures/export-plugins/"
cp "$KOREADER_STOCK/fonts/nerdfonts/symbols.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSans.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSerif.ttf" "$pictures/export-plugins/"
cp -R "$KOREADER_STOCK/plugins/exporter.koplugin" "$pictures/export-plugins/"
scene e "$(each "$modes" "page page-none formats service style color filename running done failed nothing spanish")" "$done_line" KOBO_RENDER_ICONS="$pictures/export-plugins"
rm -rf "$pictures/export-plugins"

# Shared dialogs and fields, reading navigation and marks.
dialog_states=$(sed -n 's/^    { "\([a-z-]*\)", function.*/\1/p' "$scenes/d.lua")
check "shared dialogs name their states" [ "$(echo "$dialog_states" | wc -l)" -ge 64 ]
scene d "$(each "$modes" "$dialog_states")" "$done_line"
scene n "$(each "$modes" "chapters chapters-long chapters-none chapters-search chapters-found chapters-nothing goto goto-typed
                goto-range goto-percent skim skim-marked skim-back skim-bar skim-bar-back page-numbers map map-long map-flat map-flat-numbers
                map-menu map-gestures map-about browser browser-menu browser-empty browser-first image image-buttons image-caption
                image-scroll image-window image-pages crop number autoturn chapter-title chapter-edit
                clear-locations exit clear-contents use-numbers help-contents help-hidden zoom-set")" "$done_line"
scene k "$(each "$modes" "marks marks-start marks-one marks-none marks-long marks-notes marks-nothing details-note details-bookmark
                details-highlight details-long more menu menu-none filter filter-on search select remove remove-one remove-pdf
                undo undo-note note-new note note-added note-long text translate-fail translate full-note full-note-signs
                full-note-long extend change-all spin-gray-highlight-opacity spin-highlight-line-height color note-marker
                browse browse-long browse-none browse-filter browse-books browse-type browse-color browse-source
                browse-search browse-details browse-remove browse-book browse-list")" "$done_line"

# The lookup and statistics scenes open the stock plugins from the image's icons folder.
lookup_plugins="$pictures/lookup-plugins"
mkdir "$lookup_plugins"
cp tests/support/stock-plugin.lua "$lookup_plugins/"
cp -R "$KOREADER_STOCK/plugins/vocabbuilder.koplugin" "$KOREADER_STOCK/plugins/statistics.koplugin" "$lookup_plugins/"
scene o "$(each "$modes" "entry results entry-similar entry-html entry-not-listed entry-long entry-long-2 nested none wikipedia language article
                article-languages wikipedia-none wikipedia-failed offline translation translation-long translation-long-2 translation-find
                translation-parts translation-offline translation-failed wait field-empty field-typed field-in-window download download-bilingual download-ask download-size dictionaries-book
                wikipedia-language history link link-wikipedia
                link-document link-broken words-none words word word-remove word-review word-book words-menu words-menu-turned words-reset words-cloud words-edit
                words-filter words-filter-book words-search word-exists") $(each "up-light-long land-light-long" "entry words word")" "$done_line" KOBO_RENDER_ICONS="$lookup_plugins"
scene r "$(each "$modes" "status status-finished status-no-cover end end-finished end-more info info-field info-description info-no-cover
                statistics-book statistics-all statistics-books statistics-periods statistics-by-month statistics-days statistics-reset status-turned end-turned
                calendar calendar-empty day day-reset day-six day-hidden end-no-next hash-list ask-last ask-reset ask-new-books ask-cache help-metadata
                ask-restore ask-move hash-notice archive-empty archive archive-book calendar-go-to calendar-full calendar-none status-review") $(each "up-light-long land-light-long" "status end archive-read info info-field info-description")" "$done_line" KOBO_RENDER_ICONS="$lookup_plugins"
rm -rf "$lookup_plugins"

# Cloud storage and catalog scenes use the pinned providers.
mkdir -p "$pictures/service-patches/plugins"
service_stage="$pictures/service-patches"
cp -R patches/. "$service_stage/"
cp tests/support/stock-plugin.lua "$service_stage/"
cp "$KOREADER_STOCK/fonts/nerdfonts/symbols.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSans.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSerif.ttf" "$service_stage/"
cp -R "$KOREADER_STOCK/plugins/calibre.koplugin" "$KOREADER_STOCK/plugins/kosync.koplugin" "$service_stage/plugins/"
cp -R "$KOREADER_STOCK/plugins/cloudstorage.koplugin" "$KOREADER_STOCK/plugins/opds.koplugin" "$service_stage/plugins/"
scene c "$(each "$modes" "account actions arrange canceled complete download downloading dropbox empty failed files legacy offline
    paused remove replace servers several sort stopped sync synced unknown")" "$done_line" \
    KOBO_PATCHES="$service_stage" KOBO_RENDER_ICONS="$PWD/icons"
scene op "$(each "$modes" "account books calibre calibre-hold catalog choices downloads duplicates edit empty failed feeds filters full-value list-error
    menu multiple offline partial position question redirect register search single sync-lists wallabag")" "$done_line" \
    KOBO_PATCHES="$service_stage" KOBO_RENDER_ICONS="$PWD/icons"
rm -rf "$service_stage"

# Theme & colors is drawn with the helpers of scene-theme.lua, in place of that file's own pictures.
{
    echo 'KOBO_THEME_PARTS = {}'
    sed '/^if part("bars") then/,$d' tests/menu-render/scene-theme.lua
    cat $scenes/y.lua
    tail -3 tests/menu-render/scene-theme.lua
} > "$pictures/y.lua"
scene y "$(each "portrait-light portrait-night wide-light wide-night" "fresh separate shared gray apply intensity
    battery contrast custom marks shelves wood")" "$done_line" KOBO_RENDER_SCRIPT="$pictures/y.lua" \
    KOBO_RENDER_ICONS="$PWD/icons" KOBO_RENDER_SHELVES="$PWD/assets/home-backgrounds"
rm -f "$pictures/y.lua"

# Collections & favorites and Recently opened use KOReader's cover grid, beside the patches the image packs.
stage=$pictures/stage
mkdir -p "$stage/plugins"
cp -R patches/. "$stage/"
cp $scenes/shelves.lua "$stage/"
cp -R "$KOREADER_STOCK/plugins/coverbrowser.koplugin" "$stage/plugins/"
scene h "$(each "$modes" "overview overview-held overview-new overview-remove overview-sort many many-arrange many-choose
    long long-filtered long-held long-select long-value favorites-held book-overview
    $(each "collection book-collection" "files held more") book-collection
    collection $(each collection "actions actions-none add choose empty filter filter-on marks pick search search-closed
        select sort")")" "$done_line" \
    KOBO_PATCHES="$stage" KOBO_RENDER_ICONS="$PWD/icons" KOBO_RENDER_SHELVES="$PWD/assets/home-backgrounds"
scene i "$(each "$modes" "recent book-recent book-recent-held $(each recent "actions actions-none clear downloads filter
    filter-collection filtered gone held held-more none one page2 search search-filtered select undo")")" "$done_line" \
    KOBO_PATCHES="$stage" KOBO_RENDER_ICONS="$PWD/icons" KOBO_RENDER_SHELVES="$PWD/assets/home-backgrounds"
rm -rf "$stage"

# The plugin's player, beside the patches the image packs.
mkdir -p "$stage/audiobook/icons"
cp -R patches/. "$stage/"
for file in audiobookplayer playerbar miniicon volumeindicator speedprefs speeddial; do
    cp "$AUDIOBOOK_FORK/$file.lua" "$stage/audiobook/"
done
cp -R "$AUDIOBOOK_FORK/icons/lucide-fine" "$AUDIOBOOK_FORK/icons/player-bar" "$stage/audiobook/icons/"
cp $scenes/v.lua "$stage/phase9-v.lua"
scene v "$(each "$modes" "$(each "minified none bottom classic" "0 50 100")")" "$done_line" KOBO_PATCHES="$stage"
scene g "$(each "$modes" "minified-volume-22 none-volume-161")" "$done_line" KOBO_PATCHES="$stage"
rm -rf "$stage"

# The Sleep timer and Playlist windows, KOReader's Reading timer and Audiobookshelf.
mkdir -p "$stage/audiobook" "$stage/plugins"
cp -R patches/. "$stage/"
cp "$AUDIOBOOK_FORK/ferntimer.lua" "$AUDIOBOOK_FORK/absbrowse.lua" "$stage/audiobook/"
cp tests/support/stock-plugin.lua "$stage/"
cp -R "$KOREADER_STOCK/plugins/readtimer.koplugin" "$stage/plugins/"
scene a "$(each "$modes" "$(for state in off longest running full playlist interval alarm end; do echo "$state $state-long"; done)")" \
    "$done_line" KOBO_PATCHES="$stage"
abs="libraries not-connected items items-many items-empty search results results-empty detail
    detail-saved local local-empty missing delete login login-failed address wait-items wait-search wait-download
    wait-sync failed-download failed-space failed-items downloaded synced deleted"
scene ab "$(each "$modes" "$abs") $(for state in $(each "up-light land-light" "$abs"); do echo "$state-long"; done)" \
    "$done_line" KOBO_PATCHES="$stage"
rm -rf "$stage"

# Both radio popups and Menu search name stock fonts that the harness leaves out; the Bluetooth one also uses the plugin's lists.
mkdir -p "$stage/a" "$stage/fern-render-fonts"
cp -R patches/. "$stage/"
for file in btui btnames headphonedialog headphonepicker; do
    cp "$AUDIOBOOK_FORK/$file.lua" "$stage/a/"
done
cp -R "$AUDIOBOOK_FORK/icons" "$stage/a/"
cp "$KOREADER_STOCK/fonts/droid/DroidSansMono.ttf" "$KOREADER_STOCK/fonts/nerdfonts/symbols.ttf" "$stage/fern-render-fonts/"
cp "$KOREADER_STOCK/fonts/freefont/FreeSans.ttf" "$KOREADER_STOCK/fonts/freefont/FreeSerif.ttf" "$stage/fern-render-fonts/"
cp "$stage"/fern-render-fonts/*.ttf "$stage/a/"
scene j "$(each "$modes" "playing ready unconfirmed no-audio disconnected pairing connecting reconnecting waiting
    pair-failed connect-failed searching nearby none-found scan-failed disconnect-failed off-failed long many one empty
    off on-failed power unavailable which actions question forget-failed forgotten rename save-failed
    held held-connect held-question held-forgotten
    $(each picker "choose scanning connecting pairing power failed refused empty")")" "$done_line" KOBO_PATCHES="$stage"
# Each connected window as it opens from its real place, over Home and over a book.
{
    echo 'KOBO_THEME_PARTS = {}'
    sed '/^if part("bars") then/,$d' tests/menu-render/scene-theme.lua
    cat $scenes/wiring.lua
    tail -3 tests/menu-render/scene-theme.lua
} > "$pictures/wiring.lua"
scene wiring "$(each "$modes" "bluetooth frontlight settings-frontlight layout fonts font-settings more-text wait failed
    theme apply color")" "$done_line" KOBO_RENDER_SCRIPT="$pictures/wiring.lua" KOBO_PATCHES="$stage" \
    KOBO_RENDER_ICONS="$PWD/icons" KOBO_RENDER_SHELVES="$PWD/assets/home-backgrounds"
rm -f "$pictures/wiring.lua"
scene w "$(each "$modes" "main nearby no-saved open-namesake long many choice which more more-saved forget forget-error-error
    off off-error off-question idle turn-on Turning Searching Connecting Reconnecting Signing Getting Disconnecting wait
    password blank wrong edit long-edit rotated disconnect-error failed-error fault-error address-error power-error
    wep-error empty-error scan-empty scan-error scan-failure info info-partial info-none")" "$done_line" KOBO_PATCHES="$stage"
# Menu search has KOReader's keyboard under it.
scene ms "$(each "home-up-light home-up-night home-land-light home-land-night" "blank letter bluetooth none duplicate off long
    long-es none-es letter-es all hidden target")
    $(each "epub-up-light epub-up-night epub-land-light epub-land-night" "blank letter margin none all")
    $(each "pdf-up-light pdf-up-night pdf-land-light pdf-land-night" "margin")" "$done_line" KOBO_PATCHES="$stage" \
    KOBO_RENDER_ICONS="$PWD/icons"
# Find in book also reads, searches and compares invented books with the renderer's own places and pages.
scene fi "up-light-typing-end up-night-typing-end land-light-height land-night-height" "$done_line" KOBO_PATCHES="$stage"
scene st "$(each "$modes" "home-out home-empty home-in home-signed-in home-signed-out home-long home-off book-out book-in
    book-rest book-signed-in book-not-linked book-fetching book-wrong book-copy book-long address
    address-empty address-first address-invalid address-query address-fragment address-http
    address-password address-other address-long request request-long approval approval-long
    unreachable offline denied expired sign-out sign-out-long list list-linked list-twins list-alike
    list-wrong list-copy list-long list-short unlink unlink-long list-failed list-denied list-none
    list-offline sync-waiting sync-checking sync-moved sync-same sync-saving sync-failed sync-denied
    sync-not-linked push-pushed push-failed interval-off interval-zero reopen interval-set home-interval interval-draft position-question
    notice-failed notice-denied notice-not-linked notice-signed-out") $(each "up-spanish land-spanish" "home-out home-signed-in book-in book-rest book-wrong address-other approval approval-long unreachable sign-out list-twins unlink sync-waiting sync-failed push-failed notice-failed") $(each "up-large land-large" "home-long book-in book-long book-wrong address-long approval-long unreachable sign-out-long list-twins list-long sync-waiting sync-failed")" \
    "$done_line" KOBO_PATCHES="$stage" KOBO_RENDER_ICONS="$PWD/icons"
rm -rf "$stage"

if [ -f "${FERN_ARM_RENDERER:-}" ]; then
    mkdir -p "$stage/storyteller"
    cp -R patches/. "$stage/"
    cp "$FERN_ARM_RENDERER" "$stage/storyteller/libkoreader-cre.so"
    # Stored, not compressed: CREngine keeps a layout only for a file over 30 KB.
    check "the narration cue fixture" "${PYTHON:-python3}" -B - "$stage/q.epub" <<'PYTHON'
import sys, zipfile
sys.path.insert(0, "tests/sentence-pagination")
import synthetic
synthetic.create(sys.argv[1] + ".new")
with zipfile.ZipFile(sys.argv[1] + ".new") as made, zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_STORED) as stored:
    for item in made.infolist():
        stored.writestr(item.filename, made.read(item))
PYTHON
    rm -f "$stage/q.epub.new"
    scene q "$(each "$(each "portrait landscape" "light night")" "$(each "before playing" "previous cue")")" \
        "^KOBO_STEP all cue checks passed" KOBO_PATCHES="$stage"
    rm -rf "$stage"
else
    echo "SKIP the narration cue scene: needs Fern's ARM renderer (set FERN_ARM_RENDERER)"
fi
finish
