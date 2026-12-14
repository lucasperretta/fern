# Kobo menu redesign

## Entry points and controls

The narrow rail pairs each category icon with a small caption below it. The active category also has a visible selection mark, and the panel heading names the current screen. The icon and caption share one full-width tap target. **Exit** is a compact, labeled control at the foot of the attached rail on Home and in the reader, including subscreens. It invokes the existing native Exit action and preserves any configured confirmation. The × dismisses only the panel. The reader’s status-bar Home returns to the library through the normal book-close path.

**Home panel.** Either swipe edge on Fern Home opens the top panel. Its left rail stays attached to the status bar. Continue reading opens the book directly. Sort, Cloud and Sync stay in the footer.

**Reader panel.** Either edge (tap or swipe) and the Menu key open this top-attached panel; it replaces the stock top menu and bottom dialog gestures. The status-bar Home control closes the reader once and returns to Home. A panel Back changes one level.

**Home shortcuts.** Home footer and status actions retain their existing positions. Sort applies the chosen order and closes. Cloud toggles server books. Folder commands retain the current folder as their target.

**Context menus.** A long press acts on the touched passage or book. Floating sheets retain the selection, and reveal only actions supported by the current file, selection, account and plugins.

**Headphone picker.** A ready stereo route plays the double-tapped sentence directly. Otherwise one sheet offers saved headphones, Scan and Cancel. Retry uses the selected pair. Choosing another pair returns to the list. Manual Bluetooth management never starts narration.

## First screens

- **Home panel → Library.** Continue reading · Recently opened · Collections & favorites · Browse annotations · Reading statistics
- **Home panel → Settings.** Library · Screen · Connections · Audio · Theme & colors · Controls · Sleep & power · Language, time & units · Advanced
- **Home panel → More.** Reading tools · Libraries & services · Maintenance · Plugins (when present) · Help & about · Power options
- **Reader panel → Book.** Play or pause original narration · Chapters · Bookmarks & highlights · Find in book · Go to page · Navigation tools · Book details
- **Reader panel → Text.** EPUB: font, size, line spacing and margins. PDF: zoom, cropping, contrast and reflow. Advanced controls follow the active format.
- **Reader panel → Audio.** Speed · Surrounding text · Dim text · Sleep timer · Chapters · Page buttons control audio · Headphones · Narration settings
- **Reader panel → Settings.** Screen · Reading · Connections · Theme & colors · Controls · Sleep & power · Language, time & units · Advanced
- **Reader panel → More.** Library · Dictionaries & translation · Reading tools · Libraries & services · Maintenance · Plugins (when present) · Help & about · Power options · Storyteller

## Complete destination tree

Each path below is a screen or submenu. The bullets are its controls. Repeated destinations under Home and Reader show the two entry paths to the same setting. Values supplied by the device, book or account use live lists.

### Home panel → Library

- Continue reading
- Recently opened
- Collections & favorites
- Browse annotations
- Reading statistics

### Home panel → Library → Collections & favorites

- Favorites
- Collections

### Home panel → Library → Collections & favorites → Collections

- Manage collections
- Inside a collection
- Selected collection books
- Collection options
- Connected folder
- Sorting

### Home panel → Library → Collections & favorites → Collections → Collection options

- Connect folders
- Filter by type
- Filter by status

### Home panel → Library → Collections & favorites → Collections → Connected folder

- Disconnect folder
- Scan folder when showing collection
- Include subfolders

### Home panel → Library → Collections & favorites → Collections → Inside a collection

- Reset all filters
- Select
- Search
- Arrange books
- Add a book
- Add books from folder
- Add books from folder and subfolders

### Home panel → Library → Collections & favorites → Collections → Manage collections

- New collection
- Arrange collections
- Collections search
- Rename collection
- Remove collection…

### Home panel → Library → Collections & favorites → Collections → Selected collection books

- Remove from collection…
- Move to collection
- Copy to collection
- Select all
- Deselect all
- Exit select mode
- Select in file browser

### Home panel → Library → Collections & favorites → Collections → Sorting

- Reverse sorting
- Manual sorting

### Home panel → Library → Reading statistics

- Enabled
- Settings
- Reset statistics
- Sync now
- Current book
- Reading progress
- Time range
- Calendar view
- Today's timeline

### Home panel → Library → Reading statistics → Settings

- Read page duration limits
- Freeze statistics of finished books
- Calendar weeks start on
- Books per calendar day
- Show hourly histogram in calendar days
- Allow browsing coming months
- Daily timeline starts at
- Also use in calendar view
- Cloud sync

### Home panel → Library → Recently opened

- History options
- Book actions

### Home panel → Library → Recently opened → Book actions

- Remove from history
- Delete book…
- Add to collection
- Export highlights
- Browse bookmarks

### Home panel → Library → Recently opened → History options

- Filter by collection
- Search filename and book metadata
- Case-sensitive search
- Clear history of deleted files…

### Home panel → More

- Help
- Libraries & services
- Maintenance
- Power options
- Reading tools

### Home panel → More → Help

- Menu search
- Report bug
- About

### Home panel → More → Libraries & services

- Calibre
- Cloud storage
- Cloud storage plugin
- Wallabag
- News downloader
- Calibre metadata search
- OPDS catalog

### Home panel → More → Libraries & services → Calibre

- Disconnect
- Search settings
- Wireless settings

### Home panel → More → Libraries & services → Cloud storage plugin

- Server actions
- Remote folder
- Remote selection
- Download file

### Home panel → More → Libraries & services → Cloud storage plugin → Download file

- Choose folder
- Change filename
- Download
- Cancel
- Confirm overwrite when file exists

### Home panel → More → Libraries & services → Cloud storage plugin → Remote folder

- New folder
- Upload file
- Upload selected files
- Server information
- Return to server list

### Home panel → More → Libraries & services → Cloud storage plugin → Remote selection

- Select all files in folder
- Deselect all
- Download
- Delete…
- Exit select mode

### Home panel → More → Libraries & services → Cloud storage plugin → Server actions

- Server settings
- Sync now
- Sync settings
- Remove server…
- Arrange servers

### Home panel → More → Libraries & services → OPDS catalog

- Catalogs
- Catalog settings
- Title actions when offered

### Home panel → More → Libraries & services → OPDS catalog → Catalog settings

- Catalog name
- Catalog URL
- Username (optional)
- Password (optional)
- Use server filenames
- Sync catalog

### Home panel → More → Libraries & services → OPDS catalog → Catalogs

- Add catalog
- Browse catalog
- Search
- Downloads
- Sync all catalogs
- Force sync all catalogs
- Set maximum files to sync
- Set sync folder
- Set file types to sync

### Home panel → More → Libraries & services → OPDS catalog → Title actions when offered

- Choose download format
- Borrow
- Page stream
- Stream from page
- Resume stream

### Home panel → More → Libraries & services → Wallabag

- Synchronize articles with server
- Upload queue of locally added articles to server
- Upload article statuses to server
- Go to download folder
- Settings
- Info

### Home panel → More → Libraries & services → Wallabag → Settings

- Configure Wallabag server
- Download settings
- Remote mark-as-read settings
- Local file removal settings
- Network timeout settings
- History settings
- Tags to add to new articles
- Send review as tags
- Help

### Home panel → More → Libraries & services → Wallabag → Settings → Download settings

- Download folder
- Number of articles to keep locally
- Only download articles with tag
- Do not download articles with tags
- Only download starred articles
- Prefer original non-HTML document

### Home panel → More → Libraries & services → Wallabag → Settings → History settings

- Remove finished articles from history
- Remove 100% read articles from history
- Remove articles on hold from history

### Home panel → More → Libraries & services → Wallabag → Settings → Local file removal settings

- Delete remotely archived and deleted articles locally
- Move to archive folder instead of deleting
- Archive folder

### Home panel → More → Libraries & services → Wallabag → Settings → Network timeout settings

- Article download connection timeout
- Article download total timeout
- API request connection timeout
- API request total timeout

### Home panel → More → Libraries & services → Wallabag → Settings → Remote mark-as-read settings

- Mark finished articles as read
- Mark 100% read articles as read
- Mark articles on hold as read
- Auto-upload article statuses when downloading
- Delete instead of marking as read

### Home panel → More → Maintenance

- Plugin management
- Patch management
- KOReader update
- Disable external plugins and user-patches
- HTTP inspector

### Home panel → More → Maintenance → HTTP inspector

- Stop HTTP server
- Listening on port
- Auto start HTTP server
- Port

### Home panel → More → Power options

- Restart KOReader
- Sleep
- Poweroff
- Reboot

### Home panel → More → Reading tools

- Reading timer
- Book shortcuts
- Exporter
- Move to archive
- Text editor
- Profiles
- QR from clipboard
- More tools
- Dictionaries & translation
- Search

### Home panel → More → Reading tools → Dictionaries & translation

- Dictionary lookup
- Dictionary lookup history
- Vocabulary builder
- Wikipedia lookup
- Wikipedia history

### Home panel → More → Reading tools → Reading timer

- Set alarm
- Set interval
- Stop timer
- Show on timer expiry
- Expiry message text

### Home panel → More → Reading tools → Search

- File search
- Last file search results

### Home panel → Panel rail

- Exit KOReader

### Home panel → Settings

- Library
- Audio
- Screen
- Connections
- Controls
- Sleep & power
- Language, time & units
- Advanced

### Home panel → Settings → Advanced

- Documents
- Device & USB
- Optional features
- Developer tools

### Home panel → Settings → Advanced → Developer tools

- Edit KOReader defaults
- Developer options
- System statistics
- Terminal emulator

### Home panel → Settings → Advanced → Developer tools → Developer options

- Clear caches
- Enable debug logging
- Enable verbose debug logging

### Home panel → Settings → Advanced → Developer tools → Terminal emulator

- About terminal emulator
- Open terminal session
- End terminal session
- Font size
- Buffer size
- Shell executable

### Home panel → Settings → Advanced → Developer tools → Terminal emulator → Shell executable

- Default
- Save

### Home panel → Settings → Advanced → Device & USB

- USB mass storage
- Mass storage actions
- Device status alerts
- Turn on the power LED when charging
- Screenshot folder
- Device

### Home panel → Settings → Advanced → Device & USB → USB mass storage

- Disable confirmation popup
- Disable mass storage functionality
- Start USB storage

### Home panel → Settings → Advanced → Documents

- End of document action
- Document auto save
- Document metadata location
- Move book metadata
- Book metadata archive
- Document setting overrides
- Document preferences

### Home panel → Settings → Advanced → Documents → Book metadata archive

- About
- Archive location
- Save metadata to archive on book closing
- Archived book list

### Home panel → Settings → Advanced → Documents → Document auto save

- Important info about this auto-save option
- On close or suspend
- Every 5 minutes
- Every 15 minutes
- Every 30 minutes
- Every 60 minutes

### Home panel → Settings → Advanced → Documents → Document metadata location

- About book metadata location

### Home panel → Settings → Advanced → Documents → End of document action

- Always mark as finished
- Open next file
- Ask with popup dialog
- Do nothing
- Book status
- Delete file
- Go to beginning
- Return to file browser
- Mark book as finished
- Book status and return to file browser

### Home panel → Settings → Advanced → Optional features

- External keyboard
- Keyboard
- Type to search
- Hardware key shortcuts
- Keyboard shortcuts
- List settings
- Lookup and search preferences
- Dictionary settings
- Wikipedia settings

### Home panel → Settings → Advanced → Optional features → Dictionary settings

- Manage dictionaries
- Dictionary presets
- Download dictionaries
- Dictionary lookup history
- Large window
- Justify text
- Font size

### Home panel → Settings → Advanced → Optional features → Dictionary settings → Dictionary lookup history

- Enable dictionary lookup history
- Clean dictionary lookup history

### Home panel → Settings → Advanced → Optional features → Keyboard

- Layout-specific keyboard settings
- Remember last layout
- Keyboard appearance settings
- Show virtual keyboard
- Swipe to input additional characters

### Home panel → Settings → Advanced → Optional features → Keyboard → Keyboard appearance settings

- Apply

### Home panel → Settings → Advanced → Optional features → Keyboard shortcuts

- Cursor keys
- Page-turn buttons
- Function keys

### Home panel → Settings → Advanced → Optional features → Wikipedia settings

- Set Wikipedia languages
- Set Wikipedia 'Save as EPUB' folder
- Save Wikipedia EPUB in current book folder
- Include images in EPUB
- Images quality in EPUB
- Wikipedia lookup history
- Show image in search results
- Show more images in full article

### Home panel → Settings → Advanced → Optional features → Wikipedia settings → Set Wikipedia languages

- Save

### Home panel → Settings → Advanced → Optional features → Wikipedia settings → Wikipedia lookup history

- Enable Wikipedia history
- Clean Wikipedia history

### Home panel → Settings → Audio

- Bluetooth settings
- Audiobook

### Home panel → Settings → Audio → Audiobook

- Playback
- Playback behavior
- Narration focus
- Player layout
- Sleep timer
- Speech & voices
- Session recorder
- Maintenance
- Audiobookshelf

### Home panel → Settings → Audio → Audiobook → Audiobookshelf

- Server settings
- Sign in
- Browse libraries
- Search library
- Downloaded items
- Play downloaded item
- Remove download
- Manual position sync

### Home panel → Settings → Audio → Audiobook → Maintenance

- Generate bug report
- Run device benchmark
- Audiobook cache
- Check for updates
- About / Debug info

### Home panel → Settings → Audio → Audiobook → Narration focus

- Highlight style
- Surrounding text: N%
- Daytime narration refresh trial
- Auto-advance pages
- Highlight sentences
- Highlight words
- Group short cues
- Double tap a word to play its narration
- Follow narration page
- Overlay sync offset

### Home panel → Settings → Audio → Audiobook → Playback

- Play aligned/enriched audiobook
- Play unaligned audiobook
- Start music playlist
- Start text-to-speech from current page
- Audiobookshelf

### Home panel → Settings → Audio → Audiobook → Playback behavior

- Keep playing when lid is closed
- Pause reading when a menu opens

### Home panel → Settings → Audio → Audiobook → Player layout

- Hide control bar while playing
- Hide progress bar during read-along
- Corner player opacity
- Keep the audiobook bar
- Lock KOReader page margins
- Keep status bars during read-aloud
- Large player bar
- Arrange the bar’s buttons
- Line-by-line view in the full-screen player

### Home panel → Settings → Audio → Audiobook → Session recorder

- Start or stop recording
- Video FPS
- Video scale
- Video quality
- Include audio in video file
- Save separate audio files
- Maximum screenshot interval

### Home panel → Settings → Audio → Audiobook → Sleep timer

- Off
- 15 min
- 30 min
- 45 min
- 60 min
- 1 hour
- 2 hours
- 3 hours
- Custom duration
- Put device to sleep when timer ends

### Home panel → Settings → Audio → Audiobook → Speech & voices

- Engine
- Voice
- Language
- Speech rate
- Pitch
- Volume
- Word gap
- Clause pause
- Sentence pause
- Paragraph pause
- Download voices
- Engine-specific settings

### Home panel → Settings → Connections

- Wi-Fi networks
- Choose network…
- Headphones
- Restore Wi-Fi on startup or wake
- SSH access
- Wi-Fi & network
- Wi-Fi behavior

### Home panel → Settings → Connections → Headphones

- Turn Bluetooth on or off
- Automatically enable Bluetooth for read-along
- Scan for new devices
- Saved headphones
- Discover nearby devices
- Disconnect alert

### Home panel → Settings → Connections → Headphones → Disconnect alert

- Off
- 15 s
- 30 s
- 60 s

### Home panel → Settings → Connections → Headphones → Saved headphones

- Connect or disconnect
- Forget paired device…

### Home panel → Settings → Connections → SSH access

- Start SSH
- Stop SSH
- SSH status

### Home panel → Settings → Connections → Wi-Fi behavior

- Action when Wi-Fi is off
- Action after Wi-Fi use
- Wi-Fi power saving
- Dismiss scan after connection
- Network information
- Proxy

### Home panel → Settings → Connections → Wi-Fi behavior → Action after Wi-Fi use

- Action when done with Wi-Fi
- Leave on
- Turn off
- Prompt

### Home panel → Settings → Connections → Wi-Fi behavior → Action when Wi-Fi is off

- Turn on
- Prompt

### Home panel → Settings → Connections → Wi-Fi networks

- Wi-Fi

### Home panel → Settings → Connections → Wi-Fi networks → Wi-Fi

- Turn on or off
- Connect to saved network
- Cancel connecting
- Disconnect
- Retry after a failure
- Choose network…
- Network settings

### Home panel → Settings → Controls

- Physical buttons setup
- Gestures
- Navigation

### Home panel → Settings → Controls → Gestures

- Taps and gestures
- Gesture manager
- Gesture overview
- Gesture intervals
- Ignore long-press on corners
- Disable double tap
- Menu activation

### Home panel → Settings → Controls → Gestures → Gesture intervals

- Text selection rate
- Tap interval
- Tap interval on keyboard
- Double tap interval
- Two finger tap duration
- Long-press interval
- Swipe interval

### Home panel → Settings → Controls → Gestures → Gesture manager

- Turn on multiswipes

### Home panel → Settings → Controls → Gestures → Menu activation

- Activate menu

### Home panel → Settings → Controls → Gestures → Menu activation → Activate menu

- With a tap
- With a swipe
- Auto-show bottom menu

### Home panel → Settings → Controls → Navigation

- Back to exit
- Back in file browser
- Back in reader
- Backspace works as back button

### Home panel → Settings → Controls → Navigation → Back in file browser

- Back to exit
- Go to parent folder

### Home panel → Settings → Controls → Navigation → Back in reader

- Back to exit
- Go to file browser
- Go to previous location
- Go to previous read page

### Home panel → Settings → Controls → Navigation → Back to exit

- Prompt
- Always
- Disable

### Home panel → Settings → Controls → Physical buttons setup

- Physical buttons
- Invert left-side page-turn buttons
- Invert right-side page-turn buttons
- Use left and right keys for page turning
- Disable key repeat

### Home panel → Settings → Controls → Physical buttons setup → Physical buttons

- Invert page-turn buttons

### Home panel → Settings → Language, time & units

- Time and date
- Language
- Units
- Synchronize clock
- Language support
- Interface font fallbacks

### Home panel → Settings → Language, time & units → Interface font fallbacks

- About additional UI fallback fonts
- Additional UI fallback fonts

### Home panel → Settings → Language, time & units → Time and date

- 12-hour clock
- Modern
- Duration format
- Set time
- Set date

### Home panel → Settings → Language, time & units → Time and date → Duration format

- Classic
- Modern
- Letters

### Home panel → Settings → Language, time & units → Units

- Also show values in pixels
- Metric system
- Imperial system
- Pixels

### Home panel → Settings → Library

- Cover grid layout
- Home background
- Show shelves
- Shelf style
- Reading progress
- File browser settings

### Home panel → Settings → Library → Cover grid layout

- Portrait or Landscape
- Grid preview
- Columns
- Rows
- Cover spacing
- Side margins
- Crop tolerance
- Show current book
- Hardcover
- Swipe vertically to turn pages

### Home panel → Settings → Library → File browser settings

- Show filter
- Sort files by
- Reverse sorting
- Folders and files mixed
- Start with
- File browser preferences

### Home panel → Settings → Library → File browser settings → File browser preferences

- Show all files from subfolders
- Show hidden files
- Show unsupported files
- Classic mode settings
- History settings
- Home folder settings
- Ask to open files
- Show parent folder
- Show collection mark
- Info lists items per page

### Home panel → Settings → Library → File browser settings → File browser preferences → Classic mode settings

- Items per page
- Item font size
- Shrink item font size to fit more text
- Show opened files in bold
- Show new (not yet opened) files in bold

### Home panel → Settings → Library → File browser settings → File browser preferences → History settings

- Shorten date/time
- Freeze last read date of finished books
- Clear history of deleted files
- Auto-remove deleted or purged items from history
- Show filename in Open last/previous menu items

### Home panel → Settings → Library → File browser settings → File browser preferences → Home folder settings

- Set home folder
- Shorten home folder
- Lock home folder

### Home panel → Settings → Screen

- Frontlight
- Light / Dark
- Rotation
- Color rendering
- Automatic lighting
- Fine display settings

### Home panel → Settings → Screen → Automatic lighting

- Autodim
- Autowarmth

### Home panel → Settings → Screen → Fine display settings

- E-ink refresh
- Screen DPI
- Notifications
- Screen

### Home panel → Settings → Screen → Fine display settings → E-ink refresh

- E-ink settings
- Refresh speed/fidelity
- Full refresh rate

### Home panel → Settings → Screen → Fine display settings → E-ink refresh → E-ink settings

- Use smaller panning rate
- Avoid mandatory black flashes in UI
- Sleep screen anti-ghosting redraws: off

### Home panel → Settings → Screen → Fine display settings → E-ink refresh → Full refresh rate

- Never
- Every page
- Every 6 pages
- Custom 1
- Custom 2
- Custom 3
- Every chapter
- Always flash on chapter boundaries
- Except on the second page of a new chapter — refines Always flash on chapter boundaries
- Always flash on pages with images

### Home panel → Settings → Screen → Fine display settings → Notifications

- Show past notifications

### Home panel → Settings → Screen → Fine display settings → Screen DPI

- Small
- Medium
- Large
- Extra large
- Extra-Extra Large
- Extra-Extra-Extra Large
- Custom DPI

### Home panel → Settings → Screen → Frontlight

- Screen settings

### Home panel → Settings → Screen → Frontlight → Screen settings

- Frontlight on or off
- Appearance: Light or Dark
- Brightness, with Min and Max
- Warmth, with Cool and Warm
- Advanced Screen settings

### Home panel → Settings → Screen → Rotation

- Ignore accelerometer rotation events
- Lock auto rotation to current orientation
- Keep current rotation across views
- Image viewer rotation

### Home panel → Settings → Screen → Rotation → Image viewer rotation

- Invert default rotation in portrait mode
- Invert default rotation in landscape mode
- Auto-rotate for best fit

### Home panel → Settings → Sleep & power

- Sleep screen
- Autosuspend
- Autoshutdown
- Keep device awake
- Auto-standby settings
- Battery statistics
- Sleep cover & wake

### Home panel → Settings → Sleep & power → Auto-standby settings

- Allow auto-standby

### Home panel → Settings → Sleep & power → Sleep cover & wake

- Wake up on page-turn button press
- Ignore all sleepcover events
- Ignore sleepcover wakeup events
- Disable cover events

### Home panel → Settings → Sleep & power → Sleep screen

- Wallpaper
- Sleep screen message
- Do not show this book cover on sleep screen
- Book cover cropping
- Match Home
- Always crop
- Never crop

### Home panel → Settings → Sleep & power → Sleep screen → Sleep screen message

- Add custom message to sleep screen
- Edit sleep screen message
- Container and position
- Background fill
- Hide reboot/poweroff message

### Home panel → Settings → Sleep & power → Sleep screen → Sleep screen message → Container and position

- Vertical position
- Message opacity

### Home panel → Settings → Sleep & power → Sleep screen → Wallpaper

- Ignore book cover
- Border fill, rotation, and fit
- Postpone screen update after wake-up
- Custom images

### Home panel → Settings → Sleep & power → Sleep screen → Wallpaper → Border fill, rotation, and fit

- Stretch to fit screen (with limit: N %)
- Rotate cover for best fit

### Home panel → Settings → Sleep & power → Sleep screen → Wallpaper → Custom images

- Choose image or document cover
- Choose random image folder
- Cycle through images in order

### Home panel → Settings → Sleep & power → Sleep screen → Wallpaper → Ignore book cover

- For books on hold
- For finished books
- When in file browser

### Home panel → Settings → Sleep & power → Sleep screen → Wallpaper → Postpone screen update after wake-up

- Show 'Exit sleep screen' message
- Edit 'Exit sleep screen' message

### Reader panel → Audio

- Speed — Inline − / + by 0.05×; usable while narration is stopped. The name opens the Playback speed page.
- Surrounding text — Inline − / + by 10 %: how visible the text around the narrated sentence is.
- Dim text — All around (default) or Only ahead. Both use the visibility set by Surrounding text.
- Sleep timer
- Chapters
- Page buttons control audio — On by default: while the player is in front, page buttons change the volume; hold for play/pause and the next quick speed.
- Audiobook
- Devices

### Reader panel → Audio → Audiobook

- Playback
- Playback behavior
- Narration focus
- Player layout
- Sleep timer
- Speech & voices
- Session recorder
- Maintenance
- Audiobookshelf

### Reader panel → Audio → Audiobook → Audiobookshelf

- Server settings
- Sign in
- Browse libraries
- Search library
- Downloaded items
- Play downloaded item
- Remove download
- Manual position sync

### Reader panel → Audio → Audiobook → Maintenance

- Generate bug report
- Run device benchmark
- Audiobook cache
- Check for updates
- About / Debug info

### Reader panel → Audio → Audiobook → Narration focus

- Highlight style
- Surrounding text: N%
- Daytime narration refresh trial
- Auto-advance pages
- Highlight sentences
- Highlight words
- Group short cues
- Double tap a word to play its narration
- Follow narration page
- Overlay sync offset

### Reader panel → Audio → Audiobook → Playback

- Play aligned/enriched audiobook
- Play unaligned audiobook
- Start music playlist
- Start text-to-speech from current page
- Audiobookshelf

### Reader panel → Audio → Audiobook → Playback behavior

- Keep playing when lid is closed
- Pause reading when a menu opens

### Reader panel → Audio → Audiobook → Player layout

- Hide control bar while playing
- Hide progress bar during read-along
- Corner player opacity
- Keep the audiobook bar
- Lock KOReader page margins
- Keep status bars during read-aloud
- Large player bar
- Arrange the bar’s buttons
- Line-by-line view in the full-screen player

### Reader panel → Audio → Audiobook → Session recorder

- Start or stop recording
- Video FPS
- Video scale
- Video quality
- Include audio in video file
- Save separate audio files
- Maximum screenshot interval

### Reader panel → Audio → Audiobook → Sleep timer

- Off
- 15 min
- 30 min
- 45 min
- 60 min
- 1 hour
- 2 hours
- 3 hours
- Custom duration
- Put device to sleep when timer ends

### Reader panel → Audio → Audiobook → Speech & voices

- Engine
- Voice
- Language
- Speech rate
- Pitch
- Volume
- Word gap
- Clause pause
- Sentence pause
- Paragraph pause
- Download voices
- Engine-specific settings

### Reader panel → Audio → Chapters

- Current track
- Tracks or chapters from the active audiobook
- Select a track to seek

### Reader panel → Audio → Devices

- Headphones

### Reader panel → Audio → Devices → Headphones

- Turn Bluetooth on or off
- Automatically enable Bluetooth for read-along
- Scan for new devices
- Saved headphones
- Discover nearby devices
- Disconnect alert

### Reader panel → Audio → Devices → Headphones → Disconnect alert

- Off
- 15 s
- 30 s
- 60 s

### Reader panel → Audio → Devices → Headphones → Saved headphones

- Connect or disconnect
- Forget paired device…

### Reader panel → Audio → Sleep timer

- Hours
- Minutes
- Start timer
- Cancel active timer

### Reader panel → Audio → Speed

- Current speed, − and + by 0.05× (hold: 0.1×)
- Scale from 0.5× to 3× in 0.05× steps
- Quick speeds (tap to set; the page stays open)
- Save the current speed as a quick speed
- Edit quick speeds (two to eight; reset to defaults)
- Time left at this speed (when the book length is known)
- Show on the corner player

### Reader panel → Book

- Play or pause original narration — Visible for a linked, playable audiobook. Resume the current passage or select headphones if required.
- Chapters
- Bookmarks & highlights
- Find in book
- Go to page
- Navigate
- Book details

### Reader panel → Book → Book details

- Book status
- Book info

### Reader panel → Book → Bookmarks & highlights

- Annotation options
- Selection
- Bookmark search

### Reader panel → Book → Bookmarks & highlights → Annotation options

- Filter by edited highlighted text
- Filter by highlight style
- Filter by highlight color
- Export annotations
- Select bookmarks

### Reader panel → Book → Bookmarks & highlights → Selection

- Select all
- Select page
- Delete notes…

### Reader panel → Book → Chapters

- Current chapter marker
- Chapter list from the open book
- Select a chapter to jump
- No table of contents available

### Reader panel → Book → Find in book

- Fulltext search
- Last fulltext search results

### Reader panel → Book → Go to page

- Go to page or location

### Reader panel → Book → Navigate

- Bookmark browsing mode
- Hide non-linear flows
- Book map
- Page browser
- Skim book
- Autoturn
- Go back to previous location
- Go forward to next location

### Reader panel → More

- Help
- Libraries & services
- Library
- Maintenance
- Power options
- Reading tools
- Storyteller

### Reader panel → More → Help

- Menu search
- Report bug
- About

### Reader panel → More → Libraries & services

- Calibre
- Progress sync
- Cloud storage plugin
- Wallabag
- News downloader
- Calibre metadata search
- OPDS catalog

### Reader panel → More → Libraries & services → Calibre

- Disconnect
- Search settings
- Wireless settings

### Reader panel → More → Libraries & services → Cloud storage plugin

- Server actions
- Remote folder
- Remote selection
- Download file

### Reader panel → More → Libraries & services → Cloud storage plugin → Download file

- Choose folder
- Change filename
- Download
- Cancel
- Confirm overwrite when file exists

### Reader panel → More → Libraries & services → Cloud storage plugin → Remote folder

- New folder
- Upload file
- Upload selected files
- Server information
- Return to server list

### Reader panel → More → Libraries & services → Cloud storage plugin → Remote selection

- Select all files in folder
- Deselect all
- Download
- Delete…
- Exit select mode

### Reader panel → More → Libraries & services → Cloud storage plugin → Server actions

- Server settings
- Sync now
- Sync settings
- Remove server…
- Arrange servers

### Reader panel → More → Libraries & services → OPDS catalog

- Catalogs
- Catalog settings
- Title actions when offered

### Reader panel → More → Libraries & services → OPDS catalog → Catalog settings

- Catalog name
- Catalog URL
- Username (optional)
- Password (optional)
- Use server filenames
- Sync catalog

### Reader panel → More → Libraries & services → OPDS catalog → Catalogs

- Add catalog
- Browse catalog
- Search
- Downloads
- Sync all catalogs
- Force sync all catalogs
- Set maximum files to sync
- Set sync folder
- Set file types to sync

### Reader panel → More → Libraries & services → OPDS catalog → Title actions when offered

- Choose download format
- Borrow
- Page stream
- Stream from page
- Resume stream

### Reader panel → More → Libraries & services → Progress sync

- Device hostname
- Automatically keep documents in sync
- Periodically sync every # pages
- Sync behavior
- Push progress from this device now
- Pull progress from other devices now
- Document matching method
- Send document metadata

### Reader panel → More → Libraries & services → Progress sync → Document matching method

- Binary. Only identical files will be kept in sync.
- Filename. Files with matching names will be kept in sync.

### Reader panel → More → Libraries & services → Progress sync → Sync behavior

- Sync to a newer state
- Sync to an older state

### Reader panel → More → Libraries & services → Progress sync → Sync behavior → Sync to a newer state

- Silently
- Prompt
- Never

### Reader panel → More → Libraries & services → Progress sync → Sync behavior → Sync to an older state

- Silently
- Prompt
- Never

### Reader panel → More → Libraries & services → Wallabag

- Synchronize articles with server
- Upload queue of locally added articles to server
- Upload article statuses to server
- Go to download folder
- Settings
- Info

### Reader panel → More → Libraries & services → Wallabag → Settings

- Configure Wallabag server
- Download settings
- Remote mark-as-read settings
- Local file removal settings
- Network timeout settings
- History settings
- Tags to add to new articles
- Send review as tags
- Help

### Reader panel → More → Libraries & services → Wallabag → Settings → Download settings

- Download folder
- Number of articles to keep locally
- Only download articles with tag
- Do not download articles with tags
- Only download starred articles
- Prefer original non-HTML document

### Reader panel → More → Libraries & services → Wallabag → Settings → History settings

- Remove finished articles from history
- Remove 100% read articles from history
- Remove articles on hold from history

### Reader panel → More → Libraries & services → Wallabag → Settings → Local file removal settings

- Delete remotely archived and deleted articles locally
- Move to archive folder instead of deleting
- Archive folder

### Reader panel → More → Libraries & services → Wallabag → Settings → Network timeout settings

- Article download connection timeout
- Article download total timeout
- API request connection timeout
- API request total timeout

### Reader panel → More → Libraries & services → Wallabag → Settings → Remote mark-as-read settings

- Mark finished articles as read
- Mark 100% read articles as read
- Mark articles on hold as read
- Auto-upload article statuses when downloading
- Delete instead of marking as read

### Reader panel → More → Library

- Recently opened
- Open previous book
- Favorites
- Collections
- Browse annotations

### Reader panel → More → Library → Collections

- Manage collections
- Inside a collection
- Selected collection books
- Collection options
- Connected folder
- Sorting

### Reader panel → More → Library → Collections → Collection options

- Connect folders
- Filter by type
- Filter by status

### Reader panel → More → Library → Collections → Connected folder

- Disconnect folder
- Scan folder when showing collection
- Include subfolders

### Reader panel → More → Library → Collections → Inside a collection

- Reset all filters
- Select
- Search
- Arrange books
- Add a book
- Add books from folder
- Add books from folder and subfolders

### Reader panel → More → Library → Collections → Manage collections

- New collection
- Arrange collections
- Collections search
- Rename collection
- Remove collection…

### Reader panel → More → Library → Collections → Selected collection books

- Remove from collection…
- Move to collection
- Copy to collection
- Select all
- Deselect all
- Exit select mode
- Select in file browser

### Reader panel → More → Library → Collections → Sorting

- Reverse sorting
- Manual sorting

### Reader panel → More → Library → Recently opened

- History options
- Book actions

### Reader panel → More → Library → Recently opened → Book actions

- Remove from history
- Delete book…
- Add to collection
- Export highlights
- Browse bookmarks

### Reader panel → More → Library → Recently opened → History options

- Filter by collection
- Search filename and book metadata
- Case-sensitive search
- Clear history of deleted files…

### Reader panel → More → Maintenance

- Plugin management
- Patch management
- KOReader update
- Disable external plugins and user-patches
- HTTP inspector

### Reader panel → More → Maintenance → HTTP inspector

- Stop HTTP server
- Listening on port
- Auto start HTTP server
- Port

### Reader panel → More → Power options

- Restart KOReader
- Sleep
- Poweroff
- Reboot

### Reader panel → More → Reading tools

- Reading timer
- Reading statistics
- Book shortcuts
- Exporter
- Move to archive
- Text editor
- Profiles
- QR from clipboard
- More tools
- Dictionaries & translation

### Reader panel → More → Reading tools → Dictionaries & translation

- Dictionary lookup
- Dictionary lookup history
- Vocabulary builder
- Wikipedia lookup
- Wikipedia history
- Translate current page

### Reader panel → More → Reading tools → Reading statistics

- Enabled
- Settings
- Reset statistics
- Sync now
- Current book
- Reading progress
- Time range
- Calendar view
- Today's timeline

### Reader panel → More → Reading tools → Reading statistics → Settings

- Read page duration limits
- Freeze statistics of finished books
- Calendar weeks start on
- Books per calendar day
- Show hourly histogram in calendar days
- Allow browsing coming months
- Daily timeline starts at
- Also use in calendar view
- Cloud sync

### Reader panel → More → Reading tools → Reading timer

- Set alarm
- Set interval
- Stop timer
- Show on timer expiry
- Expiry message text

### Reader panel → More → Storyteller

- Storyteller sync
- Account
- Book link
- Reading position

### Reader panel → More → Storyteller → Account

- Server URL
- Sign in / sign out

### Reader panel → More → Storyteller → Book link

- Link / change linked book

### Reader panel → More → Storyteller → Reading position

- Sync on open and close
- Automatically sync
- Pages before sync
- Sync now
- Push progress now
- Pull progress now

### Reader panel → Panel rail

- Exit KOReader

### Reader panel → Settings

- Screen
- Reading
- Connections
- Controls
- Sleep & power
- Language, time & units
- Advanced

### Reader panel → Settings → Advanced

- Documents
- Device & USB
- Optional features
- Developer tools

### Reader panel → Settings → Advanced → Developer tools

- System statistics
- Terminal emulator

### Reader panel → Settings → Advanced → Developer tools → Terminal emulator

- About terminal emulator
- Open terminal session
- End terminal session
- Font size
- Buffer size
- Shell executable

### Reader panel → Settings → Advanced → Developer tools → Terminal emulator → Shell executable

- Default
- Save

### Reader panel → Settings → Advanced → Device & USB

- USB mass storage
- Mass storage actions
- Device status alerts
- Turn on the power LED when charging
- Screenshot folder
- Device

### Reader panel → Settings → Advanced → Device & USB → USB mass storage

- Disable confirmation popup
- Disable mass storage functionality
- Start USB storage

### Reader panel → Settings → Advanced → Documents

- End of document action
- Document auto save
- Document metadata location
- Book metadata archive
- Partial re-rendering
- Document preferences

### Reader panel → Settings → Advanced → Documents → Book metadata archive

- About
- Archive location
- Save metadata to archive on book closing
- Archived book list

### Reader panel → Settings → Advanced → Documents → Document auto save

- Important info about this auto-save option
- On close or suspend
- Every 5 minutes
- Every 15 minutes
- Every 30 minutes
- Every 60 minutes

### Reader panel → Settings → Advanced → Documents → Document metadata location

- About book metadata location

### Reader panel → Settings → Advanced → Documents → End of document action

- Always mark as finished
- Open next file
- Ask with popup dialog
- Do nothing
- Book status
- Delete file
- Go to beginning
- Return to file browser
- Mark book as finished
- Book status and return to file browser

### Reader panel → Settings → Advanced → Optional features

- External keyboard
- Keyboard
- Type to search
- Hardware key shortcuts
- Keyboard shortcuts

### Reader panel → Settings → Advanced → Optional features → Keyboard

- Layout-specific keyboard settings
- Remember last layout
- Keyboard appearance settings
- Show virtual keyboard
- Swipe to input additional characters

### Reader panel → Settings → Advanced → Optional features → Keyboard → Keyboard appearance settings

- Apply

### Reader panel → Settings → Advanced → Optional features → Keyboard shortcuts

- Cursor keys
- Page-turn buttons
- Function keys

### Reader panel → Settings → Connections

- Wi-Fi networks
- Choose network…
- Headphones
- Restore Wi-Fi on startup or wake
- SSH access
- Wi-Fi & network
- Wi-Fi behavior

### Reader panel → Settings → Connections → Headphones

- Turn Bluetooth on or off
- Automatically enable Bluetooth for read-along
- Scan for new devices
- Saved headphones
- Discover nearby devices
- Disconnect alert

### Reader panel → Settings → Connections → Headphones → Disconnect alert

- Off
- 15 s
- 30 s
- 60 s

### Reader panel → Settings → Connections → Headphones → Saved headphones

- Connect or disconnect
- Forget paired device…

### Reader panel → Settings → Connections → SSH access

- Start SSH
- Stop SSH
- SSH status

### Reader panel → Settings → Connections → Wi-Fi behavior

- Action when Wi-Fi is off
- Action after Wi-Fi use
- Wi-Fi power saving
- Dismiss scan after connection
- Network information
- Proxy

### Reader panel → Settings → Connections → Wi-Fi behavior → Action after Wi-Fi use

- Action when done with Wi-Fi
- Leave on
- Turn off
- Prompt

### Reader panel → Settings → Connections → Wi-Fi behavior → Action when Wi-Fi is off

- Turn on
- Prompt

### Reader panel → Settings → Connections → Wi-Fi networks

- Wi-Fi

### Reader panel → Settings → Connections → Wi-Fi networks → Wi-Fi

- Turn on or off
- Connect to saved network
- Cancel connecting
- Disconnect
- Retry after a failure
- Choose network…
- Network settings

### Reader panel → Settings → Controls

- Physical buttons setup
- Gestures
- Navigation

### Reader panel → Settings → Controls → Gestures

- Taps and gestures
- Gesture manager
- Gesture overview
- Gesture intervals
- Ignore long-press on corners
- Disable double tap
- Links
- Menu activation
- Page turns
- Scrolling

### Reader panel → Settings → Controls → Gestures → Gesture intervals

- Text selection rate
- Tap interval
- Tap interval on keyboard
- Double tap interval
- Two finger tap duration
- Long-press interval
- Swipe interval

### Reader panel → Settings → Controls → Gestures → Gesture manager

- Turn on multiswipes

### Reader panel → Settings → Controls → Gestures → Links

- Tap to follow links
- Ignore external links on tap
- Swipe to go back
- Swipe to follow nearest link
- Ignore external links on swipe
- Swipe to jump to latest bookmark

### Reader panel → Settings → Controls → Gestures → Menu activation

- Activate menu

### Reader panel → Settings → Controls → Gestures → Menu activation → Activate menu

- With a tap
- With a swipe
- Auto-show bottom menu

### Reader panel → Settings → Controls → Gestures → Page turns

- Backward / forward tap zone size
- With taps
- With swipes
- Swipes always active
- Tap zones
- Page turn animations

### Reader panel → Settings → Controls → Gestures → Scrolling

- Classic scrolling
- Turbo scrolling
- On-release scrolling
- Activation delay

### Reader panel → Settings → Controls → Navigation

- Back to exit
- Back in file browser
- Back in reader
- Backspace works as back button

### Reader panel → Settings → Controls → Navigation → Back in file browser

- Back to exit
- Go to parent folder

### Reader panel → Settings → Controls → Navigation → Back in reader

- Back to exit
- Go to file browser
- Go to previous location
- Go to previous read page

### Reader panel → Settings → Controls → Navigation → Back to exit

- Prompt
- Always
- Disable

### Reader panel → Settings → Controls → Physical buttons setup

- Physical buttons
- Invert left-side page-turn buttons
- Invert right-side page-turn buttons
- Use left and right keys for page turning
- Disable key repeat

### Reader panel → Settings → Controls → Physical buttons setup → Physical buttons

- Invert page-turn buttons

### Reader panel → Settings → Language, time & units

- Time and date
- Language
- Units
- Synchronize clock
- Language support
- Interface font fallbacks

### Reader panel → Settings → Language, time & units → Interface font fallbacks

- About additional UI fallback fonts
- Additional UI fallback fonts

### Reader panel → Settings → Language, time & units → Time and date

- 12-hour clock
- Modern
- Duration format
- Set time
- Set date

### Reader panel → Settings → Language, time & units → Time and date → Duration format

- Classic
- Modern
- Letters

### Reader panel → Settings → Language, time & units → Units

- Also show values in pixels
- Metric system
- Imperial system
- Pixels

### Reader panel → Settings → Reading

- Highlights
- Long-press on text
- Reading footer & indicators
- Dictionary settings
- Chapters and bookmarks
- Lookup & search

### Reader panel → Settings → Reading → Chapters and bookmarks

- Chapters and bookmarks settings
- Chapter tick depth
- ToC entries per page
- ToC entry font size
- Show chapter length
- Dot leaders
- Alternative table of contents
- Custom table of contents
- Custom hidden flows
- Custom layout features
- Page map
- Bookmarks
- Custom page numbers
- Add opening page to location history
- Skim dialog position

### Reader panel → Settings → Reading → Chapters and bookmarks → Bookmarks

- Max lines per bookmark
- Bookmarks per page
- Bookmark font size
- Shrink bookmark font size to fit more text
- Show in items
- Show separator between items
- Show highlight colors
- Also show default highlight color
- Sort by
- Export annotations on book closing
- Keep all annotations on import
- Export / import folder

### Reader panel → Settings → Reading → Chapters and bookmarks → Bookmarks → Sort by

- Reverse sorting

### Reader panel → Settings → Reading → Chapters and bookmarks → Chapter tick depth

- Bind chapter navigation to ticks
- Chapter titles from ticks only

### Reader panel → Settings → Reading → Chapters and bookmarks → Custom layout features

- About custom table of contents
- Edit mode
- Clear custom table of contents
- About custom hidden flows
- Clear inactive marked pages
- Clear all marked pages

### Reader panel → Settings → Reading → Chapters and bookmarks → Page map

- About stable page numbers
- Characters per page
- Use stable page numbers
- Show stable page numbers in margin
- Stable page number list
- Publisher page numbers source info
- Default settings for new books

### Reader panel → Settings → Reading → Chapters and bookmarks → Page map → Default settings for new books

- Characters per page
- Override publisher page numbers
- Prompt when publisher page numbers available
- Use stable page numbers
- Show stable page numbers in margin
- Page numbers font size

### Reader panel → Settings → Reading → Chapters and bookmarks → Skim dialog position

- Top
- Center
- Bottom

### Reader panel → Settings → Reading → Dictionary settings

- Manage dictionaries
- Dictionary presets
- Download dictionaries
- Dictionary lookup history
- Large window
- Justify text
- Font size

### Reader panel → Settings → Reading → Dictionary settings → Dictionary lookup history

- Enable dictionary lookup history
- Clean dictionary lookup history

### Reader panel → Settings → Reading → Highlights

- Style
- Highlight color
- Gray highlight opacity
- Use highlight color for selection
- Gray selection opacity
- Highlight line height
- Apply current style and color to all highlights
- Note marker
- Write highlights into PDF

### Reader panel → Settings → Reading → Highlights → Note marker

- None
- Underline
- Side line
- Side mark

### Reader panel → Settings → Reading → Highlights → Style

- Lighten
- Underline
- Strikethrough
- Invert

### Reader panel → Settings → Reading → Highlights → Write highlights into PDF

- On
- Off
- Show reminder on book opening
- Write all highlights into PDF file…
- Delete all highlights from PDF file…

### Reader panel → Settings → Reading → Long-press on text

- Dictionary on single word selection
- Default long-press action
- Highlight dialog position
- Highlight prompt
- Highlight very-long-press interval
- Auto-scroll when selection reaches a corner

### Reader panel → Settings → Reading → Long-press on text → Default long-press action

- Ask with popup dialog
- Do nothing
- Highlight
- Select and highlight
- Add note
- Translate
- Wikipedia
- Dictionary
- Fulltext search

### Reader panel → Settings → Reading → Long-press on text → Highlight dialog position

- Top
- Center
- Bottom
- Highlight position

### Reader panel → Settings → Reading → Long-press on text → Highlight prompt

- None
- Style
- Color
- Style and color

### Reader panel → Settings → Reading → Lookup & search

- Lookup and search preferences
- Wikipedia settings
- Translate current page
- Fulltext search settings

### Reader panel → Settings → Reading → Lookup & search → Fulltext search settings

- Show all results on text selection
- Words in context
- Max lines per result
- Results per page
- Zoom fixed layout documents to full page

### Reader panel → Settings → Reading → Lookup & search → Translate current page

- Translation settings

### Reader panel → Settings → Reading → Lookup & search → Translate current page → Translation settings

- Translate from book language
- Auto-detect source language
- Show romanizations
- Translate from
- Translate to

### Reader panel → Settings → Reading → Lookup & search → Wikipedia settings

- Set Wikipedia languages
- Set Wikipedia 'Save as EPUB' folder
- Save Wikipedia EPUB in current book folder
- Include images in EPUB
- Images quality in EPUB
- Wikipedia lookup history
- Show image in search results
- Show more images in full article

### Reader panel → Settings → Reading → Lookup & search → Wikipedia settings → Set Wikipedia languages

- Save

### Reader panel → Settings → Reading → Lookup & search → Wikipedia settings → Wikipedia lookup history

- Enable Wikipedia history
- Clean Wikipedia history

### Reader panel → Settings → Reading → Reading footer & indicators

- Toggle mode
- Progress bar
- Status bar items
- Configure items
- Hide battery item when higher than
- Status bar presets
- Show status bar separator
- Lock status bar
- Long-press on status bar to skim
- Show all selected items at once
- Overlap status bar

### Reader panel → Settings → Reading → Reading footer & indicators → Configure items

- Arrange items in status bar
- Auto refresh items
- Hide inactive items
- Include current page in pages left
- Progress percentage format
- Item font
- Item symbols
- Item separator
- Item max width
- Alignment
- Height
- Bottom margin

### Reader panel → Settings → Reading → Reading footer & indicators → Configure items → Item font

- Item font size
- Item font
- Items in bold

### Reader panel → Settings → Reading → Reading footer & indicators → Progress bar

- Show progress bar
- Show chapter-progress bar instead
- Position
- Thickness and height: thin
- Margins
- Minimum progress bar width
- Lock width at minimum
- Show initial-position marker
- Show chapter markers
- Chapter marker width

### Reader panel → Settings → Reading → Reading footer & indicators → Progress bar → Minimum progress bar width

- Minimum percentage of screen width assigned to progress bar

### Reader panel → Settings → Reading → Reading footer & indicators → Progress bar → Thickness and height: thin

- Thick
- Thin
- Height

### Reader panel → Settings → Reading → Reading footer & indicators → Status bar items

- Bookmark count
- Current page
- Pages left in book
- Current page in chapter
- Pages left in chapter
- Battery percentage
- Time left to finish chapter
- Brightness level
- Warmth level
- KOReader memory usage
- Wi-Fi status
- Page turning inverted
- Book author
- Book title
- Chapter title
- Custom text (hold to edit)
- Dynamic filler
- External content
- Time
- Percentage read
- Time left to finish book

### Reader panel → Settings → Screen

- Frontlight
- Light / Dark
- Rotation
- Color rendering
- Automatic lighting
- Fine display settings

### Reader panel → Settings → Screen → Automatic lighting

- Autodim
- Autowarmth

### Reader panel → Settings → Screen → Fine display settings

- E-ink refresh
- Screen DPI
- Notifications
- Screen

### Reader panel → Settings → Screen → Fine display settings → E-ink refresh

- E-ink settings
- Refresh speed/fidelity
- Full refresh rate

### Reader panel → Settings → Screen → Fine display settings → E-ink refresh → E-ink settings

- Use smaller panning rate
- Avoid mandatory black flashes in UI
- Sleep screen anti-ghosting redraws: off

### Reader panel → Settings → Screen → Fine display settings → E-ink refresh → Full refresh rate

- Never
- Every page
- Every 6 pages
- Custom 1
- Custom 2
- Custom 3
- Every chapter
- Always flash on chapter boundaries
- Except on the second page of a new chapter — refines Always flash on chapter boundaries
- Always flash on pages with images

### Reader panel → Settings → Screen → Fine display settings → Notifications

- Show past notifications

### Reader panel → Settings → Screen → Fine display settings → Screen DPI

- Small
- Medium
- Large
- Extra large
- Extra-Extra Large
- Extra-Extra-Extra Large
- Custom DPI

### Reader panel → Settings → Screen → Frontlight

- Screen settings

### Reader panel → Settings → Screen → Frontlight → Screen settings

- Frontlight on or off
- Appearance: Light or Dark
- Brightness, with Min and Max
- Warmth, with Cool and Warm
- Advanced Screen settings

### Reader panel → Settings → Screen → Rotation

- Ignore accelerometer rotation events
- Lock auto rotation to current orientation
- Keep current rotation across views
- Image viewer rotation

### Reader panel → Settings → Screen → Rotation → Image viewer rotation

- Invert default rotation in portrait mode
- Invert default rotation in landscape mode
- Auto-rotate for best fit

### Reader panel → Settings → Sleep & power

- Sleep screen
- Autosuspend
- Autoshutdown
- Keep device awake
- Auto-standby settings
- Battery statistics
- Sleep cover & wake

### Reader panel → Settings → Sleep & power → Auto-standby settings

- Allow auto-standby

### Reader panel → Settings → Sleep & power → Sleep cover & wake

- Wake up on page-turn button press
- Ignore all sleepcover events
- Ignore sleepcover wakeup events
- Disable cover events

### Reader panel → Settings → Sleep & power → Sleep screen

- Wallpaper
- Sleep screen message
- Do not show this book cover on sleep screen
- Book cover cropping
- Match Home
- Always crop
- Never crop
- Always crop this book

### Reader panel → Settings → Sleep & power → Sleep screen → Sleep screen message

- Add custom message to sleep screen
- Edit sleep screen message
- Container and position
- Background fill
- Hide reboot/poweroff message

### Reader panel → Settings → Sleep & power → Sleep screen → Sleep screen message → Container and position

- Vertical position
- Message opacity

### Reader panel → Settings → Sleep & power → Sleep screen → Wallpaper

- Ignore book cover
- Border fill, rotation, and fit
- Postpone screen update after wake-up
- Custom images

### Reader panel → Settings → Sleep & power → Sleep screen → Wallpaper → Border fill, rotation, and fit

- Stretch to fit screen (with limit: N %)
- Rotate cover for best fit

### Reader panel → Settings → Sleep & power → Sleep screen → Wallpaper → Custom images

- Choose image or document cover
- Choose random image folder
- Cycle through images in order

### Reader panel → Settings → Sleep & power → Sleep screen → Wallpaper → Ignore book cover

- For books on hold
- For finished books
- When in file browser

### Reader panel → Settings → Sleep & power → Sleep screen → Wallpaper → Postpone screen update after wake-up

- Show 'Exit sleep screen' message
- Edit 'Exit sleep screen' message

### Reader panel → Text

- EPUB & reflowable
- PDF & fixed-layout
- Fixed-layout documents
- Font
- Formatting
- Margins · EPUB & reflowable
- Page fit & reflow · PDF & fixed-layout
- Page layout · EPUB & reflowable
- Reflow & OCR · PDF & fixed-layout
- Rendering & images · EPUB & reflowable
- Rendering & images · PDF & fixed-layout
- Typography & styles
- Typography & styles · EPUB & reflowable
- Typography & styles · PDF & fixed-layout

### Reader panel → Text → EPUB & reflowable

- Line Spacing — Presets follow the device defaults. Custom 50–200, step 1, hold step 5. Hold the setting label for its native value details.
- Font size — Size presets follow the configured defaults.
- Fine font size — Custom 12–255, step 0.5, hold step 4. Hold the setting label for its native value details. Adjust by 0.5 per tap.

### Reader panel → Text → EPUB & reflowable → Fine font size

- Decrease
- Increase

### Reader panel → Text → EPUB & reflowable → Font size

- 12
- 16
- 20
- 22
- 24
- 26
- 28
- 30
- 34
- 38
- 44

### Reader panel → Text → EPUB & reflowable → Line Spacing

- 70%
- 75%
- 80%
- 85%
- 90%
- 95%
- 100%
- 105%
- 110%
- 115%
- 120%
- 125%
- 130%

### Reader panel → Text → Fixed-layout documents

- Switch zoom mode
- Page overlap
- Panel zoom (manga/comic)
- Djvu render mode

### Reader panel → Text → Fixed-layout documents → Page overlap

- Number of overlapped lines

### Reader panel → Text → Fixed-layout documents → Panel zoom (manga/comic)

- Allow panel zoom
- Fall back to text selection

### Reader panel → Text → Font

- Change font

### Reader panel → Text → Font → Change font

- Enable system fonts
- Open fonts folder
- Font settings
- Font-family fonts
- Display font names with their own font
- Sort fonts by recently selected
- Use additional fallback fonts
- Adjust fallback font sizes
- Monospace fonts scaling
- Generate font test document

### Reader panel → Text → Formatting

- Document settings
- Perception expander

### Reader panel → Text → Formatting → Document settings

- Reset document settings to default
- Save document settings as default

### Reader panel → Text → Formatting → Perception expander

- Enable
- Settings
- About

### Reader panel → Text → Margins · EPUB & reflowable

- L/R Margins — Presets follow the device defaults. Left 0–140, step 1, hold step 5. Right 0–140, step 1, hold step 5. Hold the setting label for its native value details.
- Sync T/B Margins — Hold the setting label for its native value details.
- Top Margin — Presets follow the device defaults. Top 0–140, step 1, hold step 5. Bottom 0–140, step 1, hold step 5. Hold the setting label for its native value details.
- Bottom Margin — Presets follow the device defaults. Top 0–140, step 1, hold step 5. Bottom 0–140, step 1, hold step 5. Hold the setting label for its native value details.

### Reader panel → Text → Margins · EPUB & reflowable → Bottom Margin

- 5
- 10
- 15
- 20
- 30
- 50
- 70
- 100
- 140

### Reader panel → Text → Margins · EPUB & reflowable → L/R Margins

- 5 / 5
- 10 / 10
- 15 / 15
- 20 / 20
- 30 / 30
- 50 / 50
- 70 / 70
- 100 / 100
- 140 / 140

### Reader panel → Text → Margins · EPUB & reflowable → Sync T/B Margins

- off
- on

### Reader panel → Text → Margins · EPUB & reflowable → Top Margin

- 5
- 10
- 15
- 20
- 30
- 50
- 70
- 100
- 140

### Reader panel → Text → PDF & fixed-layout

- Line Spacing — Hold the setting label for its native value details. Available with reflow on.
- Font size — Font scaling factors apply in reflow mode. Available with reflow on.
- Fine font size — Hold the setting label for its native value details. Adjust by 0.05 per tap. Available with reflow on.

### Reader panel → Text → PDF & fixed-layout → Fine font size

- Decrease
- Increase

### Reader panel → Text → PDF & fixed-layout → Font size

- 0.2
- 0.4
- 0.5
- 0.6
- 0.7
- 0.8
- 0.9
- 1.0
- 1.1
- 1.3
- 1.6
- 2.0

### Reader panel → Text → PDF & fixed-layout → Line Spacing

- small
- medium
- large

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout

- Rotation — Hold the setting label for its native value details.
- Page Crop — Hold the setting label for its native value details.
- Margin — Custom 0–1.50, step 0.01, hold step 0.10. Hold the setting label for its native value details.
- Auto Straighten — Custom value editor available. Hold the setting label for its native value details.
- Horizontal overlap — Custom value editor available. Hold the setting label for its native value details. Available with reflow off.
- Vertical overlap — Custom value editor available. Hold the setting label for its native value details. Available with reflow off.
- Fit — Hold the setting label for its native value details. Available with reflow off.
- Zoom range — Custom 0.1–8, step 0.1, hold step 1. Hold the setting label for its native value details. Available with reflow off.
- Zoom factor — Custom 0.1–20, step 0.1, hold step 1. Hold the setting label for its native value details. Available with reflow off.
- Zoom to — Hold the setting label for its native value details. Available with reflow off.
- Direction — Hold the setting label for its native value details. Available with reflow off.
- View Mode — Hold the setting label for its native value details.
- Page Gap — Custom 0–256, step 1, hold step 10. Hold the setting label for its native value details.
- Alignment — Hold the setting label for its native value details. Available with reflow on.
- Reflow — Hold the setting label for its native value details.

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Alignment

- auto
- left
- center
- right
- justify

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Auto Straighten

- 0°
- 5°
- 10°
- 15°
- 25°

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Direction

- Left to Right, Top to Bottom
- Top to Bottom, Left to Right
- Left to Right, Bottom to Top
- Bottom to Top, Left to Right
- Bottom to Top, Right to Left
- Right to Left, Bottom to Top
- Top to Bottom, Right to Left
- Right to Left, Top to Bottom

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Fit

- full
- width
- height

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Horizontal overlap

- 0
- 12
- 24
- 36
- 48
- 60
- 72
- 84

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Margin

- 0.05
- 0.10
- 0.25
- 0.40
- 0.55
- 0.70
- 0.85
- 1.00

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Page Crop

- none
- auto
- semi-auto
- manual

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Page Gap

- 0
- 2
- 4
- 8
- 16
- 32
- 64

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Reflow

- off
- on

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Rotation

- 90° counterclockwise
- Upright (0°)
- 90° clockwise
- Upside down (180°)

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Vertical overlap

- 0
- 12
- 24
- 36
- 48
- 60
- 72
- 84

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → View Mode

- page
- continuous

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Zoom factor

- 0.7
- 1
- 1.5
- 2
- 3
- 5
- 10
- 20

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Zoom range

- 1
- 2
- 3
- 4
- 5
- 6
- 7
- 8

### Reader panel → Text → Page fit & reflow · PDF & fixed-layout → Zoom to

- page
- content
- columns
- rows
- manual

### Reader panel → Text → Page layout · EPUB & reflowable

- Rotation — Hold the setting label for its native value details.
- Two Columns — Hold the setting label for its native value details. Available in page mode.
- View Mode — Hold the setting label for its native value details.
- Alt Status Bar — Hold the setting label for its native value details.

### Reader panel → Text → Page layout · EPUB & reflowable → Alt Status Bar

- off
- on

### Reader panel → Text → Page layout · EPUB & reflowable → Rotation

- 90° counterclockwise
- Upright (0°)
- 90° clockwise
- Upside down (180°)

### Reader panel → Text → Page layout · EPUB & reflowable → Two Columns

- off
- on

### Reader panel → Text → Page layout · EPUB & reflowable → View Mode

- page
- continuous

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout

- Document Language — Hold the setting label for its native value details. No OCR languages appears when training data is absent.
- Forced OCR — Hold the setting label for its native value details.
- Writing Direction — Hold the setting label for its native value details. Available with reflow on.
- Reflow Speckle Ignore Size — Hold the setting label for its native value details. Available with reflow on.
- Indentation — Hold the setting label for its native value details. Available with reflow on.
- Document Columns — Hold the setting label for its native value details. Available with reflow on.

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout → Document Columns

- 1
- 2
- 3

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout → Document Language

- Installed OCR languages

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout → Forced OCR

- off
- on

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout → Indentation

- off
- on

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout → Reflow Speckle Ignore Size

- small
- medium
- large

### Reader panel → Text → Reflow & OCR · PDF & fixed-layout → Writing Direction

- LTR
- RTL
- TBRTL

### Reader panel → Text → Rendering & images · EPUB & reflowable

- Render Mode — Hold the setting label for its native value details.
- Zoom (dpi) — Custom, hold step 20. Hold the setting label for its native value details.
- Image Scaling — Hold the setting label for its native value details.
- Invert Images — Hold the setting label for its native value details.

### Reader panel → Text → Rendering & images · EPUB & reflowable → Image Scaling

- fast
- best

### Reader panel → Text → Rendering & images · EPUB & reflowable → Invert Images

- off
- on

### Reader panel → Text → Rendering & images · EPUB & reflowable → Render Mode

- legacy
- flat
- book
- web

### Reader panel → Text → Rendering & images · EPUB & reflowable → Zoom (dpi)

- Off
- 48 dpi
- 96 dpi (1:1)
- 167 dpi
- 212 dpi
- 300 dpi

### Reader panel → Text → Rendering & images · PDF & fixed-layout

- Contrast — Custom 0.8–50, step 0.1, hold step 1. Hold the setting label for its native value details.
- Saturation — Custom 0.2–2.0, step 0.1, hold step 0.2. Hold the setting label for its native value details.
- White Threshold — Custom 0–255, step 1, hold step 5. Hold the setting label for its native value details.
- Dewatermark — Hold the setting label for its native value details.
- Background cleanup — Hold the setting label for its native value details.
- Hardware dithering — Hold the setting label for its native value details.
- Software dithering — Hold the setting label for its native value details.
- Quality — Hold the setting label for its native value details. Available with reflow on.
- Invert Document — Hold the setting label for its native value details.

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Background cleanup

- off
- on

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Contrast

- 0.8
- 1.0
- 1.5
- 2.0
- 4.0
- 6.0
- 10.0
- 50.0

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Dewatermark

- off
- on

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Hardware dithering

- off
- on

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Invert Document

- off
- on

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Quality

- Low
- Default
- High

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Saturation

- 0.2
- 0.5
- 1.0
- 1.2
- 1.4
- 1.6
- 1.8
- 2.0

### Reader panel → Text → Rendering & images · PDF & fixed-layout → Software dithering

- off
- on

### Reader panel → Text → Rendering & images · PDF & fixed-layout → White Threshold

- 255
- 224
- 192
- 160
- 128
- 96
- 64
- 32

### Reader panel → Text → Typography & styles

- Render style
- Style tweaks
- Typography
- Document setting overrides
- Footnotes

### Reader panel → Text → Typography & styles → Typography

- About typography rules
- Typography rules
- Respect embedded lang tags
- Enable hyphenation
- Left/right minimal sizes
- Trust soft hyphens
- Hyphenation dictionary
- Algorithmic hyphenation
- Soft hyphens only
- Hyphenation
- Hanging punctuation

### Reader panel → Text → Typography & styles · EPUB & reflowable

- Word Spacing — Scaling 10–500, step 1, hold step 10. Reduction 25–100, step 1, hold step 10. Hold the setting label for its native value details.
- Word Expansion — Custom 0–20, step 1, hold step 4. Hold the setting label for its native value details.
- CJK width scaling — Custom 100–150, step 1, hold step 5. Reached through Word expansion → CJK scaling.
- Contrast — Custom contrast uses the native nonlinear gamma table from 0.3 to 15. Hold the setting label for its native value details.
- Font Weight — Custom -3–5.5, step 0.25, hold step 1. Hold the setting label for its native value details.
- Font Hinting — Hold the setting label for its native value details.
- Font Kerning — Hold the setting label for its native value details.
- Embedded Style — Hold the setting label for its native value details.
- Embedded Fonts — Hold the setting label for its native value details.

### Reader panel → Text → Typography & styles · EPUB & reflowable → CJK width scaling

- Custom CJK width scaling

### Reader panel → Text → Typography & styles · EPUB & reflowable → Contrast

- 0.8
- 1.0
- 1.45
- 1.90
- 2.50
- 4.0
- 8.0
- 15.0

### Reader panel → Text → Typography & styles · EPUB & reflowable → Embedded Fonts

- off
- on

### Reader panel → Text → Typography & styles · EPUB & reflowable → Embedded Style

- off
- on

### Reader panel → Text → Typography & styles · EPUB & reflowable → Font Hinting

- off
- native
- auto

### Reader panel → Text → Typography & styles · EPUB & reflowable → Font Kerning

- off
- fast
- good
- best

### Reader panel → Text → Typography & styles · EPUB & reflowable → Font Weight

- -1
- -½
- 0
- +½
- +1
- +1½
- +3

### Reader panel → Text → Typography & styles · EPUB & reflowable → Word Expansion

- none
- some
- more

### Reader panel → Text → Typography & styles · EPUB & reflowable → Word Spacing

- small
- medium
- large

### Reader panel → Text → Typography & styles · PDF & fixed-layout

- Word Gap — Hold the setting label for its native value details. Available with reflow on.

### Reader panel → Text → Typography & styles · PDF & fixed-layout → Word Gap

- small
- auto
- large

### Home shortcuts → Home footer

- More
- Sort books
- Cloud
- Sync

### Home shortcuts → Home footer → Cloud

- Show server books
- Hide server books

### Home shortcuts → Home footer → More

- Screen settings
- Select books
- Network settings
- Folder actions

### Home shortcuts → Home footer → More → Folder actions

- Select files
- New folder
- Paste when clipboard contains a file
- Set this folder as Home
- Go to Home folder
- Open random document
- Registered folder actions and book shortcuts when available

### Home shortcuts → Home footer → Sort books

- Last read
- Recently added
- Title A–Z
- Title Z–A
- Author A–Z
- Series order

### Home shortcuts → Home footer → Sync

- Refresh catalog
- Retry catalog refresh after failure
- View catalog status
- How to sign in from a local EPUB

### Home shortcuts → Home status bar

- Search

### Home shortcuts → Home status bar → Search

- Filter by title, author or series
- Close keyboard
- Clear search and return to full library

### Context menus → Library

- N books selected (several books)
- Add to collection (several books)
- Reading status (several books)
- Selected books (several books)
- Selection & file options (several books)
- Highlights & bookmarks (several books)
- Files & folders (several books)
- Example book (local book)
- Book details (local book)
- Book actions (local book)
- File actions (local book)
- Cover & metadata (local book)
- Example server book (server book)
- Example server book (downloading)
- Cancel this download? (downloading)
- Book details (server book)
- More (Home footer)
- Folder actions (Home footer)
- Storyteller sync (signed in)
- Example server book (transfer list)
- Storyteller sync (signed out)
- Sign in to Storyteller (signed out)
- Storyteller sync (offline)
- Sort books (Home footer)
- File actions (file on the clipboard)
- Storyteller sync (server unreachable)
- Storyteller sync (saved catalog available)
- Storyteller sync (refreshing)
- Storyteller sync (up to date)

### Context menus → Library → Add to collection (several books)

- Favorites
- New collection…
- Add items to collections (bulk)
- Remove from collection (single)
- Favorites membership

### Context menus → Library → Book actions (local book)

- Reading status
- Highlights & bookmarks
- Files & folders
- Cover & metadata

### Context menus → Library → Book details (local book)

- Book information
- Cover
- Description

### Context menus → Library → Book details (server book)

- Book or account details — Information view. Back returns to the originating popup.

### Context menus → Library → Cancel this download? (downloading)

- Keep downloading
- Cancel download

### Context menus → Library → Cover & metadata (local book)

- Ignore cover
- Ignore metadata
- Refresh cached book information
- Unignore cover
- Unignore metadata

### Context menus → Library → Example book (local book)

- Open book
- Add to collection
- Book details
- Select books
- More actions

### Context menus → Library → Example server book (downloading)

- Cancel download…
- Book details

### Context menus → Library → Example server book (server book)

- Download book
- Book details

### Context menus → Library → Example server book (transfer list)

- Cancel download…
- Book details

### Context menus → Library → File actions (file on the clipboard)

- Open with…
- Rename…
- Cut
- Copy
- Paste
- Reset document settings…
- Delete local book…

### Context menus → Library → File actions (local book)

- Open with…
- Rename…
- Cut
- Copy
- Reset document settings…
- Delete local book…
- Paste (clipboard available)
- Convert (supported file)
- Execute script (eligible file)

### Context menus → Library → Files & folders (several books)

- Move…
- Copy…
- Folder shortcuts
- New folder
- Delete selected files…

### Context menus → Library → Folder actions (Home footer)

- New folder
- Folder shortcuts
- Add or remove shortcut
- Set as Home folder
- Go to Home folder
- Open random document
- Extract book information
- Select files
- Paste (clipboard available)
- Import files (platform-dependent)
- Switch to SD card or internal storage (supported devices)

### Context menus → Library → Highlights & bookmarks (several books)

- Browse bookmarks
- Export highlights

### Context menus → Library → More (Home footer)

- Select books
- Folder actions
- Screen settings
- Network settings
- Advanced screen settings

### Context menus → Library → N books selected (several books)

- Add to collection
- Reading status
- View selected books
- Selection & file options

### Context menus → Library → Reading status (several books)

- Reading
- On hold
- Finished

### Context menus → Library → Selected books (several books)

- Example book
- Example book 2

### Context menus → Library → Selection & file options (several books)

- Select all files in folder
- Deselect all
- Highlights & bookmarks
- Files & folders
- Refresh book information
- Reset document settings…
- Exit selection

### Context menus → Library → Sign in to Storyteller (signed out)

- Book or account details — Information view. Back returns to the originating popup.

### Context menus → Library → Sort books (Home footer)

- Last read
- Recently added
- Title A–Z
- Title Z–A
- Author A–Z
- Series order

### Context menus → Library → Storyteller sync (offline)

- Sync now

### Context menus → Library → Storyteller sync (refreshing)

- Refreshing catalog…

### Context menus → Library → Storyteller sync (saved catalog available)

- Catalog refresh failed. The saved catalog is available.
- Retry catalog sync

### Context menus → Library → Storyteller sync (server unreachable)

- Catalog refresh failed. The server could not be reached.
- Retry catalog sync

### Context menus → Library → Storyteller sync (signed in)

- Sync again
- Current account sign-in required
- Retry failed catalog refresh
- Permission denied
- Catalog refreshing
- Offline cached catalog

### Context menus → Library → Storyteller sync (signed out)

- How to sign in

### Context menus → Library → Storyteller sync (up to date)

- Catalog up to date.

### Context menus → Reader

- Selected passage (passage)
- Selection actions (passage)
- Text tools (passage)
- Selected word (single word)
- Word actions (single word)
- Selected link (link)
- Selection actions (Handmade TOC editing)
- Saved note (saved note)
- Saved highlight (saved highlight)
- Highlight actions (saved highlight)
- Selection actions (saved highlight)
- Adjust selection (saved highlight)
- Example word (dictionary lookup)
- Dictionary actions (dictionary lookup)
- Wikipedia (lookup)
- Translation (lookup)
- Extended selection (select mode)
- Text tools (plugin actions)
- Selected passage (narration ready)

### Context menus → Reader → Adjust selection (saved highlight)

- Start earlier
- Start later
- End earlier
- End later
- Move by character (hold)

### Context menus → Reader → Dictionary actions (dictionary lookup)

- Translate
- Wikipedia
- Text selection
- Read aloud with text-to-speech
- Results & dictionaries
- Find in definition
- First and last dictionaries (hold navigation arrows)
- Follow link (selected link)
- Registered dictionary actions
- Search dictionary
- Search with preset
- Vocabulary builder action when registered

### Context menus → Reader → Example word (dictionary lookup)

- Highlight
- Find in book
- Play narration from here
- More actions

### Context menus → Reader → Extended selection (select mode)

- Highlight selected range
- Add note
- Exit select mode

### Context menus → Reader → Highlight actions (saved highlight)

- Details
- Text selection actions
- Extend
- Delete highlight

### Context menus → Reader → Saved highlight (saved highlight)

- Edit note
- Style
- Color
- Adjust selection
- More actions

### Context menus → Reader → Saved note (saved note)

- Edit note
- Highlight actions
- Delete note
- Delete highlight

### Context menus → Reader → Selected link (link)

- Follow link
- Play narration from here
- Highlight
- Add note
- Dictionary
- More actions

### Context menus → Reader → Selected passage (narration ready)

- Play narration from here
- Highlight
- Add note
- Dictionary
- More actions

### Context menus → Reader → Selected passage (passage)

- Play narration from here
- Highlight
- Add note
- Dictionary
- More actions

### Context menus → Reader → Selected word (single word)

- Dictionary
- Highlight
- Add note
- Play narration from here
- More actions

### Context menus → Reader → Selection actions (Handmade TOC editing)

- Start or edit TOC chapter
- Copy
- Translate
- Find in book
- Extend selection
- Read aloud with text-to-speech
- Wikipedia
- Text tools

### Context menus → Reader → Selection actions (passage)

- Copy
- Translate
- Find in book
- Extend selection
- Read aloud with text-to-speech
- Wikipedia
- Text tools

### Context menus → Reader → Selection actions (saved highlight)

- Play narration from here
- Highlight
- Add note
- Dictionary
- More actions
- Extend

### Context menus → Reader → Text tools (passage)

- Generate QR code
- View HTML
- Hyphenate (eligible single word)
- Follow link (selected link)
- Share Text (supported platforms)
- Registered plugin actions

### Context menus → Reader → Text tools (plugin actions)

- Generate QR code
- View HTML
- Start TOC chapter
- Hyphenate

### Context menus → Reader → Translation (lookup)

- Source language
- Target language
- Translate

### Context menus → Reader → Wikipedia (lookup)

- Full article
- Language
- Save as EPUB
- Search dictionary

### Context menus → Reader → Word actions (single word)

- Copy
- Translate
- Find in book
- Extend selection
- Read aloud with text-to-speech
- Wikipedia
- Hyphenate
- Text tools

### Headphone picker → Choose headphones

- Play this sentence
- Connection in progress
- Stereo unavailable
- No known devices
- Manual playback entry
- Bluetooth unavailable

### Headphone picker → Choose headphones → Bluetooth unavailable

- Close and return to reader

### Headphone picker → Choose headphones → Connection in progress

- Wait for selected stereo route
- Cancel request and queued playback

### Headphone picker → Choose headphones → Manual playback entry

- Connect selected headphones
- Return to reader and press Play

### Headphone picker → Choose headphones → No known devices

- Scan for headphones
- Close picker

### Headphone picker → Choose headphones → Play this sentence

- Select paired headphones
- Select discovered device and pair
- Scan for headphones
- Close and cancel queued sentence

### Headphone picker → Choose headphones → Stereo unavailable

- Retry the selected headphones
- Choose another pair
- Cancel queued playback

## How the plan is wired

1. The panel binds this hierarchy to the registered KOReader actions (`patches/KoboMenuPanel.lua` with the generated `patches/kobo-menu-plan.lua`) and keeps their enabled, visible, hold and per-book default behavior. Registered actions the plan does not place, such as a newly installed plugin's, appear under More → Plugins with their native children.
2. Panel branches render in place, attached to the existing status bar. The panel replaces the stock top menu at Home and in a book; the direct footer controls stay.
3. The contextual sheets keep their originating selection, book, download job or headset, and each row keeps the native callback, enabled state, hold action and confirmation.
4. Before installing a panel change, run the checks and install steps in *Before installing a panel change* in the [menu redesign README](README.md#-changing-the-panel).

## Availability

The installed book, dictionaries, voices, networks, devices and plugins supply live lists. Those entries vary. Native value editors retain their range, custom values and long-press defaults. The catalog records source-backed screens; it is not a physical-device test.

## Outside the Libra Colour menu

These upstream controls were excluded or are conditional in the source audit:

- both · filemanager_display_mode · Fern always uses the cover grid
- home · quickstart_guide · Guide disabled in Fern
- home · version · Fern shows its own version in About
- reader · quickstart_guide · Guide disabled in Fern
- reader · version · Fern shows its own version in About
- home · ignore_battery_optimizations · Non-Kobo platform, D-pad, or non-touch control
- home · android_volume_keys · Non-Kobo platform, D-pad, or non-touch control
- home · android_haptic_feedback · Non-Kobo platform, D-pad, or non-touch control
- home · android_back_button · Non-Kobo platform, D-pad, or non-touch control
- home · start_bq · Non-Kobo platform, D-pad, or non-touch control
- reader · toggle_bookmark · Non-Kobo platform, D-pad, or non-touch control
- reader · selection_text · Non-Kobo platform, D-pad, or non-touch control
- reader · start_content_selection · Non-Kobo platform, D-pad, or non-touch control
- reader · ignore_battery_optimizations · Non-Kobo platform, D-pad, or non-touch control
- reader · android_volume_keys · Non-Kobo platform, D-pad, or non-touch control
- reader · android_haptic_feedback · Non-Kobo platform, D-pad, or non-touch control
- reader · android_back_button · Non-Kobo platform, D-pad, or non-touch control
- reader · start_bq · Non-Kobo platform, D-pad, or non-touch control
- home · progress_sync · This stock plugin registers only for an open document
- home · hello_world · Upstream sample plugin disabled in its source
- home · autoturn · This stock plugin registers only for an open document
- home · speed_reading_module_perception_expander · This stock plugin registers only for an open document
- home · auto_frontlight · No provider for this legacy stock order key in pinned package
- home · file_ext_assoc · OS file association capability absent on Kobo
- home · screen_timeout · Android screen timeout only
- home · fullscreen · Native Kobo always uses full screen
- both · coverimage · Fern removes the standalone cover export plugin. Sleep screen covers are handled separately.
- reader · hello_world · Upstream sample plugin disabled in its source
- reader · auto_frontlight · No provider for this legacy stock order key in pinned package
- reader · file_ext_assoc · OS file association capability absent on Kobo
- reader · screen_timeout · Android screen timeout only
- reader · fullscreen · Native Kobo always uses full screen
