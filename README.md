# Slate OS
wget https://raw.githubusercontent.com/mixmoo2/Slateos/main/slate-install.lua slate-install.lua
slate-install
A small operating system for a CC: Tweaked **advanced computer** with a
speaker, printer, modem, monitor and a RAID of disk drives. Plain Lua, no
libraries needed.

The operating system itself lives on the computer in `/slate`. User accounts
and their files live in the RAID, so pulling the disks takes the users with
them and the system still boots to its check screen.

```
startup.lua                  boot script
store/index.lua              GitHub app catalogue (not installed)
store/apps/                  app packages offered by the Store
slate/boot.lua               boot check, sign in, desktop loop
slate/main.lua               the desktop after sign in
slate/lib/util.lua           formatting, serializer, checksums
slate/lib/ui.lua             menus, pager, scrollable report, masked input
slate/lib/sha256.lua         SHA-256 for password hashes
slate/lib/pool.lua           mirrored, expandable storage pool
slate/lib/accounts.lua       accounts stored as users/<name>.user in the pool
slate/lib/login.lua          first-run setup and the sign in screen
slate/lib/web.lua            the Slate Web network over modems
slate/lib/services.lua       board, mail and drop data on the host side
slate/lib/hosting.lua        "what this computer is hosting" marker
slate/lib/bases.lua          number bases and stack arithmetic
slate/lib/circle.lua         block circle plots for builders
slate/lib/checks.lua         the boot report
slate/lib/screen.lua         in-memory terminal used as a window buffer
slate/lib/gui.lua            desktop, taskbar, start menu, windows
slate/lib/userconfig.lua     per-user settings and desktop shortcuts
slate/lib/applist.lua        the apps both modes offer, in menu order
slate/lib/textedit.lua       the editor's line buffer
slate/lib/luasyntax.lua      Lua highlighting for the editor
slate/lib/spell.lua          spellchecker and suggestions for the editor
slate/lib/luacomplete.lua    Lua, CC and Slate words for Tab completion
slate/data/words.txt         English, Minecraft and Lua word bank
slate/apps/console.lua       the command console, for both modes
slate/apps/store.lua         app store window
slate/apps/settings.lua      per-user options and desktop shortcuts
slate/apps/files.lua         browse the computer, open files
slate/apps/editor.lua        text editor with a Lua coding mode
slate/lib/appstore.lua       GitHub catalogue, download and uninstall
slate/apps/paint.lua         draw character pictures and print them
slate/lib/paint.lua          the Paint canvas, .paint files and printing
slate/apps/animator.lua      play and build animations from paintings
slate/lib/paintanim.lua      the .paintanim frame-list format
slate/apps/disks.lua         format, add drive, balance, repair, verify, files
slate/apps/accounts.lua      administrators add and manage accounts
slate/apps/monitor.lua       status board for any monitor size
slate/apps/jukebox.lua       note block tunes and the song composer
slate/lib/song.lua           NBS song files and note block playback
slate/lib/nbt.lua            gzip and structure .nbt reader
slate/apps/printer.lua       print notes, files and paintings
slate/apps/browser.lua       the Webviewer and the Slate Web Directory
slate/apps/webhost.lua       serve your public folder on the web
slate/apps/server.lua        one window hosting the page and every service
slate/apps/board.lua         Slate Board message rooms
slate/apps/mail.lua          Slate Mail, with a chime on new mail
slate/apps/drop.lua          Slate Drop file host
slate/apps/calc.lua          the calculator, bases, stacks and circles
slate/sites/                 starter pages Webhost can copy into public/
tools/mp3-to-nbt.py          PC-side MP3/MP4/WAV to structure .nbt converter
tests/                       logic tests with a mock CC filesystem
```

## Install

The single-file installer is about 590 KB, which is too large to drag into the
computer. Download it on the computer instead:

```
wget https://raw.githubusercontent.com/mixmoo2/Slateos/main/slate-install.lua slate-install.lua
slate-install
```

Then reboot (`Ctrl+R`) or run `/slate/boot.lua`. The server must allow
`raw.githubusercontent.com` in its HTTP whitelist. The installer removes itself
before writing when a 1 MB computer needs the room.

Alternatively, copy the `slate` folder and `startup.lua` into the computer's
root through the world save folder
`saves/<world>/computercraft/computer/<id>/`, a floppy disk, or another file
method.

## Boot

Every boot starts with a report:

- **red** lines are warnings: missing system files, drives without a floppy,
  a missing or degraded pool, storage nearly full.
- **yellow** lines are the supported peripherals that are attached: drives,
  monitor, speaker and printer. Each line says what Slate uses it for. A modem
  is listed in yellow: Slate Web uses it to host and browse pages.
- grey lines are peripherals Slate does not use, or optional hardware that is
  not attached.

Scroll with the arrow keys or `PgUp`/`PgDn`, then press `Enter`. If no pool
exists yet, the boot check offers the Disks app so you can format the drives,
then shows the report again.

## Sign in

The first boot asks for the administrator account: a username (default
`admin`) and a password. Pressing `Enter` on an empty password makes an
account with no password. Later boots show the account list; pick one with the
arrows and enter its password (accounts without a password sign straight in).

Accounts are files in the RAID: `users/<name>.user`. Each file stores the
display name, an administrator flag, a random salt and a salted SHA-256 hash.
Every account also gets a folder of its own in the RAID, `users/<key>/`, so
each user has somewhere to put files; it is created with the account and
checked again at every sign in. Administrators get an **Accounts** app to
create users, reset passwords, grant administrator rights and remove accounts. The last administrator cannot be
removed or demoted. `q` on the desktop signs out.

## Two modes

At the end of every sign in Slate asks how to run the session:

- **Desktop (GUI)** - a desktop with a taskbar. Apps open as windows you can
drag by the title bar, stack, minimise and maximise. `F9` opens the Slate
menu, `F12` maximizes or restores the focused window, `F8` minimises it,
`F10` closes it, and `[x]` / `[-]` / `[+]` on the title bar close, minimise or
maximise it with the mouse. Taskbar buttons bring a window back. The taskbar never runs out: when
the windows do not all fit, the rest stay off screen and `<` / `>` buttons on
the bar (or the mouse wheel over it) scroll them into view. Every window is a
full terminal of its own, so apps do not know the difference.
- **Shell (text)** - the full screen menu Slate has always had. This is the
mode to use on a computer with no mouse or a very small screen.

Inside the desktop menu, **Shell mode** switches modes without signing out;
in the shell, **Desktop mode** does the same. Both keep the same account.

### Desktop and start menu

`F9` (or the **Slate** taskbar button) opens the start menu: a titled panel with
the apps on top, then **Shell mode**, **Sign out** and **Shut down**. Arrow keys
and `Enter` work, the mouse wheel scrolls the list, and every row is clickable
with the mouse. Menus reopen on the row you chose last, so going back into
Settings or Accounts does not jump to the top again. When a window is
focused the menu also offers **Add <app> shortcut** / **Remove <app> shortcut**.

Shortcuts appear on the desktop as tiles under the header. A tile takes the
desktop's own background colour, border included, so it sits on the wallpaper
instead of cutting a black box into it; clicking one opens that app. The same
list can be edited in **Settings**.

All desktop chrome is plain ASCII (`+`, `-`, `|`), so it looks the same with
the default CC font and with font packs that lack the box drawing characters.

## Settings (per user)

**Settings** is in both menus and stores everything in the RAID under your own
account (`users/<key>.config`), so each user has their own desktop:

| Setting | What it changes |
| ------- | --------------- |
| Desktop shortcuts | which apps have a tile on the desktop |
| Clock | 24 hour or 12 hour, taskbar and start menu |
| Desktop colour | black, navy or forest |
| Desktop help | show or hide the key-help lines under the header |
| Desktop wallpaper | a painting from your folder or the shared folder, shown behind the shortcuts and windows |
| Window colour | the title bar and border accent: blue, purple, green, orange |
| Redraw desktop | repaint the desktop now with the saved settings |

Changes apply as soon as they are made. **Redraw desktop** also clears
anything a crashed app left on the screen, without signing out.

Every settings file records the account it belongs to, and signing in creates
it if it is missing. A file that belongs to another account is never loaded,
so a new user always starts on their own defaults, never on somebody else's
desktop. A missing or damaged settings file falls back to the defaults, so a
bad save can never stop somebody signing in.

### Adding, moving and removing shortcuts

**Add** - focus an app and press `F9`, then choose **Add <app> shortcut**; or
open **Settings > Desktop shortcuts** and pick an app to tick it.

**Move** - open **Settings > Desktop shortcuts > Reorder shortcuts**, choose a
shortcut with the arrow keys and press `Up`/`Down` to swap it with its
neighbour. Every move is saved immediately. Tiles follow that order left to
right, top to bottom, so moving a shortcut also changes where it sits.

**Remove** - `F9` on the focused app gives **Remove <app> shortcut**, or untick
it in **Settings > Desktop shortcuts**.

## Files and Editor

**Files** shows one filesystem: the computer's own files, with the whole RAID
mounted at `/raid`. It opens in `/raid`, so every file in the pool is in one
tree, and `H` jumps to your own folder, `users/<key>/`, which is created for
every account - that is where each user keeps their things. `Q` goes up a
folder and `Esc` always leaves. The Editor's file prompt, the Printer's
"print a file by /raid path" option and the Disks "write a file" prompt all
accept the same `/raid/users/<you>/file.txt` locations.

Users only see their own folder under `users/`: other people's folders are
hidden, and the account records (`users/<key>.user`) are never shown or
deletable from the browser - the Accounts app owns them. Administrators see
every user's folder. The Editor, the console's `raid` commands and the Disks
file list obey the same rule.

Folders in the RAID follow the file names (`notes/today.txt` lives in
`notes/`), so they need no separate bookkeeping. An empty folder is kept with
a hidden `.keep` marker that the listing hides. Reads, writes, renames and
deletes go through the pool's own mirroring; if the pool is full or a copy is
missing, the app says so instead of losing the file. Enter opens a folder or a
file; on the desktop a file opens in a new Editor window. The Disks app and
the console's `raid` commands still show the drives and the pool itself.

| Key | Action |
| --- | ------ |
| `Enter` | open the folder, or edit the file |
| `V` | quick view without editing |
| `N` / `D` | new file / new folder |
| `R` / `X` | rename / delete (asks first, folders must be empty) |
| `H` | jump to your own folder in the RAID |
| `Up`/`Down`, `PgUp`/`PgDn` | move through the list |
| `Q` / `Esc` | up one folder / leave the browser |

Clicking a row selects and opens it.

**Editor** opens with its own file prompt from the menu, or takes the file
picked in Files. Opened from Files in the desktop it gets its own window.

| Key | Action |
| --- | ------ |
| `F4` | spellcheck, with suggestions and a jump-to-word list |
| `F6` | toggle the Lua coding mode |
| `F7` | save (asks for a path on a new file) |
| `Esc` | leave; unsaved work offers save / discard / keep editing |
| arrows, `Home`, `End`, `PgUp`/`PgDn` | move the cursor |
| `Enter` | new line, auto-indented in Lua mode |
| `Tab` | complete the Lua word, or insert two spaces (Lua) / four (text) |
| `Backspace`/`Delete` | delete backwards or under the cursor |

Function keys Minecraft keeps for itself never reach the computer, so Slate
avoids them: `F2` (screenshot), `F3` (debug), `F5` (third person) and `F11`
(fullscreen). The editor toggles Lua mode with `F6`, saves with `F7` and
spellchecks with `F4`; the desktop minimises with `F8`.

`F4` checks the whole file when you ask; it never runs while typing. The word
bank has the 10,000 most common English words, every item, block, entity and
biome name in Minecraft Java 26.1, the mechanics and structures around them,
and Lua, ComputerCraft and Slate words. Lua code is checked by splitting
`getItemCount` and `get_item_count` into words, so keywords and API names are
accepted instead of being flagged. URLs and e-mail addresses are skipped.
Pick a word to jump to it, choose one of three suggestions, add it to the
dictionary, or ignore it for the session. Added words go in
`/slate/data/spell-ignore.txt`.

`Tab` completes the Lua word under the cursor: keywords, Lua and
ComputerCraft functions, Slate names, and identifiers already used in the
file. If several words match, the first Tab extends the shared part and the
next opens a short menu. A word shorter than three characters, or Tab with no
word in front of it, keeps the normal two-space indent.

The Lua coding mode gives line numbers, syntax colouring for keywords,
strings, numbers, comments and operators (including `--[[ ]]` comments and
`[[ ]]` strings that span lines), automatic indentation after `then`, `do`,
`function`, `repeat` and `{`, and stepping out before `end`, `else`,
`elseif`, `until` and closing brackets. The mode badge in the header shows
`LUA` or `TEXT`; saving checks the file size so a bad write is reported.
Clicking in the text moves the cursor there.

## App Store

**Store** is a normal app in both modes. It reads a catalogue hosted on GitHub,
lists every app with its installed state, and installs, updates or removes it
in one step. Installed apps get an **Update** action, and **Update installed
apps** refreshes every installed app at once. The main OS is the repository root; the catalogue is the separate
`store/` folder beside it, so adding an app does not rebuild the OS.

Downloaded apps are written to `/raid/users/<you>/apps/<id>.lua`. The app list
reads that folder through the virtual filesystem, so an installed app appears
in the Shell menu and the desktop start menu like any built-in app. Removing
it deletes only your copy; built-in apps such as Store, Editor and Paint
cannot be removed or replaced.

Set the catalogue address in `/slate/data/store.txt` after publishing:

```
https://raw.githubusercontent.com/<owner>/<repo>/main/store/index.lua
```

The ComputerCraft server must allow `raw.githubusercontent.com` in its HTTP
whitelist. The catalogue is `store/index.lua`; each entry points at a file in
`store/apps/`, optionally with a byte size and checksum. Example apps Clock,
Dice, Blackjack, Roulette, Poker, Battleship, Chess and Print Shop are included. See
[`store/README.md`](store/README.md) for the entry format and how to add one.

Blackjack supports one player on the computer or a local table of up to four.
Attach a monitor (a 3x3 monitor makes a good floor/table screen), choose the
player count, and seat players around it. The seats are the Minecraft cardinal
sides: north, east, south and west, and the cards sit on the side nearest each
player. Right-click the **monitor itself** for HIT and STAND; the monitor is
the touch surface, not the seat panels. After a hand, NEXT and QUIT appear in
the centre. Each seat puts 10 diamonds in the pot and starts with 100.

Roulette uses the same cardinal seats. Each player starts with 100 diamonds and
can touch RED, BLACK, ODD, EVEN, LOW or HIGH for a 10-diamond bet. The number
strip turns during the spin and stops on the result; the keyboard shortcuts
are R/B/O/E/L/H.

Poker is online over the in-game Slate Web, not the real internet. Attach a
modem, open Poker on the host computer and choose **Host a table**; the host
keeps the table running. Other computers with modems open Poker, choose **Join
a table**, and pick the host. The host can start with 2-4 players. Both 5-card
draw and 7-card stud use hidden hands, antes, fixed 5-diamond raises and a
shared pot. Players need a Slate account on each computer and a modem; nothing
goes out to the internet.

Battleship also runs over the in-game Slate Web. One computer hosts and the
other joins; the host keeps the fleets secret and resolves each shot. Aim with
the arrow keys, press Enter to fire, and press R for a rematch.

Chess is hosted the same way over the in-game Slate Web. The host plays White
and the joining computer plays Black; the host validates every move, including
castling, en passant, promotion to a queen, check and checkmate. Use the arrow
keys to move the cursor and Enter to pick up or move a piece.

## Console

The **Console** app is a command line that runs in either mode, full screen
in shell mode and in a 44x17 window in the desktop.

| Command | What it does |
| ------- | ------------ |
| `help [cmd]` | list every command, or explain one |
| `ls [dir]` | list a directory with sizes |
| `cd [dir]`, `pwd` | move around and show where you are |
| `cat <file>` | print a file |
| `echo <text>` | print text; `echo <text> > f` and `>> f` write a file |
| `touch`, `mkdir`, `rm [-r]`, `cp`, `mv` | the usual file work |
| `tree [dir]` | draw a directory tree |
| `df` | free space on the computer and in the RAID |
| `raid ls / cat <f> / put <f> <text> / rm <f>` | work with the RAID files you may see |
| `users`, `whoami`, `date`, `mode` | accounts, session, time |
| `history`, `clear`, `exit` | history, screen, leave |

Every path works the way the Files app shows it, so `/raid/users/bob/notes.md`
can be used with `ls`, `cat`, `cd`, `echo >`, `touch`, `mkdir`, `rm`, `cp`,
`mv`, `tree` and the `raid` commands. Command names in the `help` list are
printed in yellow over a grey summary.

`Tab` completes command and file names, `Up`/`Down` walk the history, the
arrow keys, `Home` and `End` edit the line, the mouse wheel or `PgUp`/`PgDn`
scrolls the output (a `^N` marker shows how far back you are), and `Esc` clears
the line (or leaves when the line is empty). Output is rewrapped as the window
is resized or maximised, so long lines are never cut off. The prompt is colour
coded and shows the account and directory.

## The Slate Web

Every computer with a modem can host a page, and every computer with a modem
can browse. It runs on one modem channel (4242) over wireless or wired modems,
with no central server.

**A page is your public folder**: `users/<key>/public/` in the RAID.

- **Webhost** creates that folder if it is missing, then asks **which files in
  it to host**: tick each page with `Enter`, and only ticked files go out, so
  notes in the same folder stay private. **Add the starter pages** copies the
  three pages that ship with Slate OS (`slate/sites/`) into the folder and
  ticks them. Minimising the Webhost window pauses hosting until it is back.
- **Webviewer** opens on the **Slate Web Directory**: every page that answered,
  with the server holding it and how many files it offers. Pick a page to see
  its files; pick a file to view it or download it. Downloads go to
  `users/<key>/downloads/<server>/` in the RAID, so they show up in Files and
  the Editor. Downloaded `.lua` files are programs and can be run from the
  Console.
- **Cookies** are kept per account in `users/<key>/cookies/`, one small file
  per server (`<server>.cookie`) holding the page name, the last file opened
  and how many visits. The directory's **Cookies** entry lists them, and can
  forget one or clear them all.

This computer's own page is always in the directory (marked `(here)`), so you
can try it on a single computer: put a file in `users/<you>/public/`, open
Webhost, then Webviewer. Without a modem the Webviewer lists only that page
and says so in the footer.

Hosts only ever hand out files inside their own public folder, never the rest
of the RAID. Files are capped at 8 KiB so a page stays a page and modems never
refuse a message.

A `.paint` file on a page is not shown as hex: the Webviewer draws it as
coloured art, scaled to the window, and the file menu labels it **painting**.
That makes Paint plus Webhost a simple picture gallery for the server; the
painting still fits the 8 KiB page limit at paper, compact and poster sizes.

Every account gets its home folder plus `cookies/` and `downloads/` when it is
created and at each sign in, so both are always there to browse in Files.

### Slate Server: every site in one window

One host app per website does not work well on one computer: each needs its own
window before it can answer. **Slate Server** hosts everything at once from a
single window: your public page (it asks which files to put on it), plus
**Slate Board**, **Slate Mail** and **Slate Drop**, switched on or off with
`B`, `M` and `D`. `F` re-picks the page files and `K` sets the board admin
password.

While it runs it writes a small `users/<key>/hosted` marker. The Webviewer and
the service apps read that marker, so on the same computer they reach the
server directly - no modem round trip, which matters because a computer cannot
hear its own transmissions. With a modem, every site it hosts appears on other
computers as its own directory entry, all on that one server.

Minimising the window does **not** stop it: the desktop keeps handing the
server its network events and timers while it is out of the way. Closing the
window does stop it.

### Slate Board

A message board that one computer hosts; its rooms live in
`users/<key>/board/` on that host. Turn it on in **Slate Server**, or use the
app's own **Host a board on this computer** for a board-only server. From the
client: pick a board, open a room,
read the posts, write one, or **New room**. A new room can be given a password
(asked once per visit, stored only as a salted SHA-256 hash); leave it blank
for an open room. Posts can carry a **painting**: answer yes to "Attach a
painting?" and pick one from your paintings folder. The room lists it as
`[painting: name]`, and after the posts it offers a menu to view each one.
The painting is fetched separately from the post list, so a room full of art
still loads in one small message at a time.

The admin is whoever runs the host: press `K` in the host screen to set or
change the admin password. With that password the menu can **delete a post** or
**delete a whole room** from any computer, which is the only moderation the
board has.

### Slate Mail

A mail server holds one mailbox per account name, in `users/<key>/mail/`. Run
**Slate Mail** and choose **Host a mail server**, or turn Mail on in
**Slate Server**; clients
choose **Read my mail**, pick the server, and get an inbox with `C` to write,
`X` to delete and `Enter` to read. The message format is from, subject and a
single-line body. Mail can carry a **painting attachment**: when composing,
answer yes to "Attach a painting?" and pick one from your paintings folder.
Attached mail is marked `[art]` in the inbox, and reading it offers to show the
painting. The message and painting together must fit the modem limit, so a
very large canvas is refused with a clear message.

While the inbox is open it checks for new mail every few seconds. When the
unread count grows it plays a bell on every attached speaker, so mail arriving
**chimes** even mid-session. No speaker simply means no sound.

### Slate Drop

A file host for shipping files. Host it with **Slate Server**, or Slate Drop's
own Host option, then from a client list the shared files, **download** one into
`users/<you>/downloads/<server>/`, or **upload** a file from your own RAID by
typing its path. Uploads are capped at 8 KiB (a modem-friendly size), and
uploading a name that already exists replaces it.

### Several players and several computers

Everything above is meant to be shared: three or four players with a computer
each, or two computers each, all just add more directory entries. Each
computer is listed by its name, so two people with the same account name on
different machines are still two different servers.

Things that were made boring on purpose for a group:

- **One shared modem channel per app was fragile.** Closing a Webviewer used
  to close channel 4242 on the modem, which silently cut off a server running
  in another window. Closing the web now only takes that app offline.
- **One server window per computer**: a second Slate Server asks first,
  because two would fight over the same hosting marker.
- **Stale markers are cleared at sign in**, so a server that was powered off
  does not keep advertising itself. The marker is a hidden `.hosted` file, so
  it never shows up in Files.
- **The local page shows only ticked files**, exactly like the network copy.
- **Board room names are unique** (case and spaces ignored), so a menu can
  never show two identical rooms. The admin menu only appears when the host
  has set an admin password.
- **Slate Drop asks before replacing a file**, lists the RAID instead of
  making you type a path, and says "Replaced" when it overwrote one.
- **Slate Mail says "offline: ..."** in its header when the server stops
  answering, instead of showing an inbox that is quietly out of date.

### Web services from the directory

The Webviewer labels service pages with their app: `[Slate Board]`,
`[Slate Mail]`, `[Slate Drop]`. Opening one starts that app on **your**
computer, pointed at the server that answered, so the whole web feels like
one set of apps.

Services are only reachable while their host app is open (Slate Server keeps
serving while minimised, and closes when you close it). The first time a host
starts with a modem, Slate makes a **service PIN** and shows it on the host
screen. Visitors are asked for it once per service; `L` on the host changes it
(blank removes it and leaves the service open). The PIN is a shared secret for
the whole computer, not a per-account password, and it travels as plain text
over the modem channel, so keep the channel to people you trust.

## Jukebox and music

**Jukebox** plays note block songs on every attached speaker. It has four
short built-in tunes and reads song files from:

```
/raid/users/<you>/music/*.nbs     your songs
/raid/shared/music/*.nbs          songs everyone can play
```

`.nbt` files are accepted too. Slate reads both Note Block Studio `.nbs`
songs and gzipped Minecraft **structure** `.nbt` files made by note block
exporters (one note block per tick, `x` = tick, `y` = pitch, `z` =
instrument row; 10 ticks per second). A broken or unsupported file is listed
with the reason instead of being silently skipped.

- **Add a song from a file** copies any `.nbs`/`.nbt` on the computer into your
  music folder, so you can download one with Webviewer first and then import
  it.
- **Create a song** is a small composer: `A` adds a note, `D` deletes the
  selected note, `T` sets ticks per second, `P` plays, `S` saves an `.nbs` into
  your music folder, arrows move, `Q` returns.
- Playback runs on a timer and can be stopped with any key or Ctrl+T; it does
  not lock the computer up after the first note.

### MP3/MP4 to .nbt

`tools/mp3-to-nbt.py` is a PC-side converter (Python 3.8+). It uses `ffmpeg`
for MP3/MP4/M4A and reads 16-bit WAV with the standard library:

```
python3 tools/mp3-to-nbt.py song.mp3 song.nbt
python3 tools/mp3-to-nbt.py clip.mp4 clip.nbt --max-seconds 45
```

It writes a gzipped structure `.nbt` at 10 ticks per second. Copy the result
into `/raid/users/<you>/music/` (or `/raid/shared/music/`) and open Jukebox;
use **Rescan** if it was already open. This is pitch transcription, not a
recording: monophonic melodies work best, and dense mixes become an
approximation. Without `ffmpeg`, WAV input still works.

## Paint and printing

**Paint** draws character pictures in all sixteen colours. The default
**Paper** canvas is 25x21, exactly one printer page, so what you draw is what
comes out of the printer; **More > Canvas size** also offers a 13x6 compact
canvas, a 50x42 four-page poster, the current window/screen size, and any
custom size up to 200x200. Paintings are ordinary text files: `.paint` in
`/raid/users/<you>/paintings/`, readable in the Editor and carried by the pool
like any other document.

| Key | Action |
| --- | ------ |
| arrows, `Home`/`End`, `PgUp`/`PgDn` | move the cursor |
| `Space`/`Enter` | draw at the cursor; a second press ends a line or rectangle |
| mouse | click a cell to draw, drag to draw freehand, click a palette or brush cell |
| `T` | tool: pen, line, rectangle, filled rectangle, fill bucket, text, erase, select |
| `M` or right click | More: selection, stamps, canvas size, fill pattern, grid, mirror, templates, export, monitor |
| `C` / `B` | ink colour / brush character |
| `U` | undo (the last twenty steps) |
| `N` / `O` | new painting / open a painting |
| `S` or `F7` | save (a new painting asks for a name; a plain name goes in your paintings folder, a full `/raid/...` path is used as typed) |
| `G` | share a copy with everybody in `/raid/shared/paintings/` |
| `P` | print, or preview the printed page |
| `Esc` / `Q` | leave; unsaved work offers save / discard / keep painting |

Every action also has a button under the canvas - **TOOL**, **INK**,
**BRUSH**, **FILL**, **TEXT**, **UNDO**, **SAVE**, **OPEN**, **SHARE** and
**PRINT** - so nothing depends on remembering a key, and the palette and brush
rows are clickable too. The brush row ends with ComputerCraft's block glyphs:
a **full block** for solid cells and **dark / medium / light shade** for greys.
Those four are labelled `B`, `D`, `M` and `L` in the toolbar (the terminal font
has no ASCII block), but they paint, save and print as the real full-cell
glyphs — pick **full block** in the **BRUSH** menu if you want the name. **Filled rectangle** paints a solid block between two
corners, and **FILL** (or the fill bucket in the tool menu) floods a closed
area. **TEXT** asks for a line and stamps it at the cursor in the current ink,
wrapping onto the next row, so signs and labels can be drawn straight onto a
graphic. The canvas scrolls with the cursor, so Paint works in a small window
too.

A fill stays inside an outline, because the bucket only spreads across cells
with the same character and colour. The **Fill pattern** in the More menu can
make the bucket and the filled rectangle lay checkerboard, brick, dot or
stripe patterns instead of one solid character.

**Selection, stamps and templates.** The Select tool marks a box (press space
at two corners, or click two corners). **More > Selection** copies, cuts,
pastes at the cursor, erases it, or selects the whole canvas. **More > Stamps**
saves the selection as a `.stamp` in your folder or in
`/raid/shared/paintings/`, and pastes stamps from either folder, so the server
builds a shared sprite library. **More > Templates** replaces the drawing with
a border, banner, checkerboard or shade gradient at the current size.

**Sizes and modes.** **More > Canvas size** keeps the drawing and switches
between **Compact 13x6** for signs, **Paper 25x21** for one printed page,
**Poster 50x42** for four pages, a **Screen** size that fills the current
window (the full screen in shell mode or a maximised desktop window), and any
custom size up to 200x200. A painting bigger than a page is tiled when
printed. **More > Monitor preview** shows the painting live on an attached
monitor, scaled to it; minimising or closing Paint leaves the art on the
monitor.

**Grid and mirror.** Grid shows a faint five-cell guide on blank cells without
changing the picture. Mirror repeats each pen, line, rectangle or fill on the
opposite side of the canvas, which makes faces, banners and symmetrical signs
much quicker. Both are toggles in the More menu, so the toolbar stays small.

**Export.** **More > Export** writes a plain `.txt` copy (readable in the
Editor) or a small `.lua` table with each row's characters and palette digits
for other programs to draw.

**Sharing on the server.** `G` (or **SHARE**) copies the painting into
`/raid/shared/paintings/`, and **OPEN** lists both your own folder and the
shared one. Every account can open a shared graphic in Paint and print it from
the Printer app on any computer with a printer, which is the quickest way to
make one poster for the whole base.

**Printing.** Paper takes black ink only, so Paint offers two versions:
**Print as drawn** puts the characters on the page (a space stays blank), and
**Print colours as shades** turns each cell's colour into a shade from light
to dark. **Preview** shows the same page on screen before any paper is used.
The Printer app prints paintings too, with copies, posters, queues and
booklets, and it can print a painting in full colour one ink at a time - see
**Printer** below. Its painting list shows every `.paint` in the RAID and any
saved on the computer itself (older paintings saved a typed name in the root
instead of the folder). A canvas larger than one page is tiled across pages,
left to right and top to bottom. The Printer says so when paper or ink runs
out.

## Animator

**Animator** plays and builds `.paintanim` files. A film is just a list of
ordinary Paint frames, so Paint remains the frame editor.

- **Play here** loops the frames on the computer; left/right step a frame and
  `Q` stops.
- **Play on a monitor** fills an attached monitor with the animation until a
  key or click on the computer stops it - good for a lobby screen.
- **New animation from paintings** picks frames from your paintings folder or
  the shared one, then asks for a name and a speed (1-20 frames per second).
- **Add a painting as a frame** appends to the open film, **Open an animation**
  loads one from `/raid/users/<you>/animations/` or
  `/raid/shared/animations/`, and **Speed** changes the playback rate.
- **Share a copy** writes the film into the shared animations folder, so every
  computer can play it.

All frames must be the same size; Animator refuses mixed sizes and damaged
frames instead of showing a broken film. **More > Canvas size** in Paint is
where you choose a size before drawing frames.

## Monitor art

**Monitor board** normally shows the storage status. Press `A` (on the
computer, not the monitor) to switch it to **art mode**: it cycles through
every painting in the RAID and the shared folder, one every six seconds,
scaled to fill the monitor. `N` skips to the next painting and `A` returns to
the status board. `Q` or `Esc` stops the app. Nothing is written back, so the
art mode is safe to leave running on a lobby screen.

## Printer

The Printer app can print more than one sheet at a time:

- **Print a note**, **Print a file** and **Print a painting** ask how many
  copies (1-9) before printing.
- **Print a poster** prints a painting with page numbers, tiling a large
  canvas across as many pages as it needs.
- **Print several (queue)** builds a list of paintings, files and notes with
  their own copy counts, shows the queue, and prints it in order.
- **Print a booklet** asks for a title and a list of paintings, prints a title
  page, then each painting as a section.

### Full-colour printing (multi-pass)

Paper takes one ink colour at a time, but the same sheet can go through the
printer again and again. **Print in colour (multi-pass)** uses that:

1. Pick a painting. Cells drawn as a space are left blank, so the background
   does not become a solid colour. A poster is split into one sheet per tile.
2. Choose **solid colour cells** (a `#` in each cell, recommended) or
   **characters as drawn**. Printed pages are text, so solid cells use a plain
   ASCII block; the screen's full-block glyph would print as formatting junk.
3. The ready screen shows how many sheets and colour passes the job needs.
   Press `Enter` (or click) to start; `Q` cancels.
4. Each colour gets its own pass, light ink first and dark ink last. For every
   pass the Printer names the colour, then waits while you put the right dye in
   the ink slot. The first pass of a sheet needs a fresh sheet; every later
   pass needs that same sheet back in the paper tray. Press `Enter` to print.
5. Finish all the passes for a sheet, take it out, then the next poster tile
   starts on a fresh sheet. If the printer reports no paper or ink, load it and
   retry that same pass; `Q` stops the whole job.

Each pass writes only the cells of its own colour. It does not write spaces
over the rest of the page, so every earlier pass stays on the sheet; only the
cells for the current dye are touched. Reinserting the printed page is what
lets the colours build up - do not use a fresh sheet for pass 2 onwards.

The printer cannot read the dye colour, so the pass prompt is the check: use
the named dye. Give each sheet a moment to dry. A painting with no drawn cells
has no passes to print, and a blank poster tile is skipped rather than wasting
a sheet. A 50x42 poster is four sheets; each tile gets only the colours that
appear on it, not every colour in the whole poster, so a sky-and-grass poster
might need two passes on the top sheets and three on the bottom ones.

### Print Shop

**Print Shop** is the Store app for the chest-fed build in the screenshots.
It shows the layout and then saves which wired chest is which:

```
        [ stock ][ stock ]   <- double chest with paper + dye
              |
        [ paper in ] [ printer ] [ dye in ]
                         |
                   [ results ]
                         |
                 [ computer + wired modem ]
```

- **Stock** is the double chest with plain paper, every dye and spares.
- **Paper input** has a hopper under it aimed into the printer's paper tray
  (the top side). **Dye input** has a hopper aimed into the printer's ink slot
  (the back or a side). **Results** catches pages from the printer's output
  tray (the front or bottom). The output hopper must only be able to take
  printed pages; filter it if the printer exposes its paper or ink slots to it.
- Put a wired modem on every chest and connect them to the computer. A double
  chest can appear as one 54-slot inventory or as two chest peripherals; the
  setup accepts both halves.
- **Set up chests** scans the inventories and remembers the names. If the
  names change after a reboot, run setup again. Results is required now.
- **Stock check / refill** counts paper, dyes and printed pages, and can move
  one paper or one chosen dye from Stock into its input chest.
- **Print a painting** and **Print a poster** do the whole job: for each pass
  the app takes one paper (or the returned printed page) and one dye from
  Stock, puts them into the input chests, waits for the hoppers to feed the
  printer, prints, then takes the new page out of Results. A later colour pass
  goes back to Paper input; the final sheet stays in Results.

The app tracks the page it just printed, so other finished pages already in
Results are left alone. The chest setup is saved in your RAID folder, so the
next visit can go straight to printing.

## Calculator

**Calculator** is built for Minecraft maths, not just sums:

- `F2` (or the `B` keypad button) cycles the base: **DEC**, **HEX**, **BIN**
  and **B64**.
  Type digits in the current base (hex takes `A`-`F` in either case), and the
  same number stays in the display when you switch. `B64` is 64 items per
  stack, so `10` in base 64 is one stack.
- Under the number it shows **stacks + leftovers**, **shulker boxes + stacks**,
  **double chests + stacks**, and the **redstone signal** (0-15) that many
  items makes in a container.
- `F3` (or the `P` button) opens a **circle screen**. The plot is drawn as
  blocks at its real size, never re-wrapped like text: `#` is the outline and
  `.` the inside, with the diameter, outline count and fill count in the
  footer. `Left`/`Right` change the diameter by 1, `Up`/`Down` by 2, `Enter`
  types a size, `Esc` goes back. It starts from the number on the display when
  that is between 3 and 64, otherwise 15. Circles wider or taller than the
  window say so - maximise the window to see all of it. Odd diameters get one
  centre block, even ones a 2x2 centre.
  The size is capped at 64 blocks, and 0 or a negative becomes 1.
- Type an expression or click the keypad: `+ - * / %`, `Enter` or `=` for the
  result, `<` to rub out a digit, `C` to clear, `Esc` to leave. The letter
  shortcuts moved to F2 and F3 because `B`, `P`, `Q` and the rest are digits
  in hex and base 64.

## The storage pool

Every file is split into 32 KiB chunks and each chunk is written to **two**
different drives, with a checksum. A pulled drive or a damaged copy does not
lose the file: reads try the other copy, and repair deletes the bad one.

Keys in **Disks & RAID**:

| Key | Action |
| --- | ------ |
| `F` | format all drives that hold a floppy into the pool |
| `A` | add another drive to the pool |
| `B` | balance: move copies onto the emptiest drives |
| `R` | repair: restore missing copies, drop damaged ones |
| `V` | verify every copy without changing anything |
| `L` | browse, view and delete pool files |
| `W` | write a short text file into the pool |
| `?` | show the key list in game |

Every action is also mouse reachable: click anywhere on the screen and the
same actions appear as a menu, with clickable rows.

### When storage fills up

Insert a floppy into another drive, press `A` to add it, then `B` to balance.
New writes use every member immediately; balancing moves existing copies from
the fullest drives onto the new one so its space is actually usable. A write
that does not fit is refused with a message telling you how much is needed and
how much is free, and no partial data is left behind.

## Controls

Launcher: arrow keys / `W` `S`, `Enter` to open, `Q` to exit. `Esc` also
leaves.

Desktop: mouse drag moves a window, clicking one focuses it, `F9` menu,
`F10` close, `F8` minimise, `F12` maximise or restore. Menus, messages and
help pages take clicks, and the mouse wheel scrolls the start menu, the
taskbar, the boot report, the Files list, the Editor and the console. Apps in
windows no longer repeat their name inside the window: the title bar is it.

## Tests

The pool, accounts, hashing and boot report logic run outside Minecraft
against a mock of the CC filesystem (`tests/mock.lua`):

```
lua tests/run.lua
```

Covers: mirroring, corrupt chunks, ejected drives, growing a pool, balancing a
full pool, SHA-256 test vectors, accounts with and without passwords,
administrator rules, the boot report tones, and the window terminal buffer
(wrapping, scrolling, colours, resize).
