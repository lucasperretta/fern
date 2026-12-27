# 📚 Kobo documentation

| Topic | Where to look |
|---|---|
| Shared terms and former names | [Fern glossary](../GLOSSARY.md) |
| Current device state, approvals and next check | The coordinator's state file (`STATE.md`, kept out of Git; see [AGENTS.md](../AGENTS.md#-state-file-and-records)) |
| The screens Fern has today: how to find, use and update them | [Design reference](agents/design-reference.md) |
| Shared window frames, questions, notices, number controls and KOReader's dialogs | [Windows](../patches/FernWindow.lua), [numbers](../patches/FernNumber.lua) and [dialogs and fields](../patches/FernFields.lua); [measurements](menu-redesign/theme-notes.md#-shared-windows-and-numbers) |
| File windows, the folder and file list, File search, Folder shortcuts, Folder defaults and arrangement lists | [Files on Home](library-sync.md#-files-and-lists), [FernFileActions.lua](../patches/FernFileActions.lua) |
| Export highlights: the page before an export, its forms and results | [Reader options](reader-options.md#-export-highlights), [the patch](../patches/2-fern-export-forms.lua) |
| Approved menu redesign, complete previews and the checklist for panel changes | [Menu redesign](menu-redesign/README.md) |
| Design polish proposal: review, scores, decisions and implementation plan | [Design polish review](design-polish/README.md) |
| Stock-looking KOReader screens still left in Fern, for a future redesign | [Leftover stock screens](leftover-stock-screens.md) |
| Reader and launcher options for existing Storyteller books | [Reader comparison and first trial](reader-options.md) |
| Chapters, Go to page, Skim, Book map, Page browser, Bookmarks & highlights, notes and Browse annotations | [Reading pages](reader-options.md#-reading-pages) |
| Dictionary, Wikipedia, translation, links and Vocabulary builder | [Looking things up](reader-options.md#-looking-things-up) |
| Book status, end of a book, Book information, Reading statistics and Calendar view | [Book information and statistics](reader-options.md#-book-information-and-statistics) |
| Wi-Fi radio power, EIO wedge and restart notice | [Wi-Fi radio](wifi-radio.md) |
| USB mount, device files and safe eject | [USB access](usb.md) |
| What Fern adds to a stock Kobo, component by component | [Fern customizations](../KOBO-CUSTOMIZATIONS.md) |
| Original narration, PulseAudio and playback timing | [Audio and Bluetooth](audio-bluetooth.md) |
| Storyteller catalog, book delivery, Storage and reading position | [Library sync](library-sync.md) |
| Whole narration cues, natural paragraphs and renderer experiments | [Sentence pagination](sentence-pagination.md) |
| Known bugs from the December 2026 bug hunt, ranked, with evidence and suggested fixes | [Bug hunt findings](bug-hunt/README.md) |
| Reading controls, font, spacing and narration focus | [Reading display](display.md) |
| Firmware, NickelMenu, Fern exit and sleep | [Firmware and launcher](firmware-launcher.md) |
| Fern tab: tap opens Fern, long press opens NickelMenu | [NickelMenu fork](nickelmenu-fork.md) |
| Local backups, patch verification, rollback and updates | [Recovery and upgrades](recovery-upgrade.md) |
| Mac alias, start and stop controls, and trial results | [Local root SSH](local-ssh.md) |
| Fern's icon, its files and where each is used | [Fern icon](brand/README.md) |

For the local audiobook code, upstream version, commit history, and upgrade procedure, see [Plugin maintenance](plugin-maintenance.md).
