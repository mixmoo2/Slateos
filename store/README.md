# Slate OS Store

This folder is the catalogue the in-computer Store app reads. It lives beside
the main OS in the same repository, so updating the catalogue does not require
rebuilding `slate-install.lua`.

## Publish it

After the repository is on GitHub, set the catalogue address in
`slate/data/store.txt`:

```
https://raw.githubusercontent.com/<owner>/<repo>/<branch>/store/index.lua
```

Use `main` or `master`, whichever the repository uses. The Store fetches this
file with ComputerCraft's `http` API, so the ComputerCraft server must allow
`raw.githubusercontent.com` in its HTTP whitelist (or have the HTTP API
enabled for that host).

## Catalogue format

`index.lua` returns a Lua table:

```lua
return {
  format = 1,
  apps = {
    {
      id = "clock",                    -- safe file name: a-z, 0-9, _ and -
      name = "Clock",                  -- shown in the Store
      version = "1.0.0",
      description = "A large clock.",
      file = "apps/clock.lua",         -- relative to this folder, or a full URL
      size = 1041,                     -- optional byte check
      checksum = "2cecd852f9b57bbc",   -- optional util.checksum check
    },
  },
}
```

Adding an app:

1. Put its `.lua` file in `store/apps/`.
2. Add an entry to `index.lua`.
3. Set `size` and `checksum` (use `util.checksum(source)`), or omit both.
4. Commit and push the `store/` folder.

The current entries use full commit-pinned URLs. That keeps a GitHub raw CDN
cache from serving an older app file under a newer catalogue size/checksum.
When an app changes, update the commit in its URL along with its size and
checksum.

Downloaded apps are written to `/raid/users/<account>/apps/<id>.lua`. The app
list reads that folder through the virtual filesystem, so an installed app
appears in Shell mode and on the desktop like a built-in app. Uninstalling
deletes only the user copy; built-in apps cannot be removed.

Example app files are included so the Store has something to show on its first
run.
