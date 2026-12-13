# Reconnecting the 5K display after `displayplacer enabled:false`

| Field | Value |
| --- | --- |
| Date | 2026-12-13 |
| Context | All-displays validation (ADR-0002 P4) |
| Affected hardware | 5K display, 5120×2880 panel, 2560×1440 UI points |
| Symptom | Display disappeared from every enumeration after a software disable |

## What happened

During the P4 unplug check I simulated a disconnect with:

```sh
displayplacer "id:5EF165BA-AE17-468C-A7B9-22F2B93B8A3F ... enabled:true ..." \
             "id:25310C94-1BAC-404E-A4B0-19FBDFA973BF enabled:false"
```

The 5K vanished from `displayplacer list`, `system_profiler SPDisplaysDataType`
and `CGGetOnlineDisplayList`. Re-enabling it by its persistent ID failed:

```text
Unable to find screen 25310C94-1BAC-404E-A4B0-19FBDFA973BF - skipping changes for that screen
```

Docky handled the loss correctly (`screens=1 owner=5 extras=[]`, extra panel
closed), but the display did not come back on its own. Sleep/wake
(`pmset displaysleepnow`, `caffeinate -u`) and a main-display mode toggle did
not immediately re-enumerate it.

## Distinguish asleep from disabled

`displayplacer list` can print `Enabled: false` merely because the display is
asleep. Check CoreGraphics before treating it as disabled:

```sh
uv run --with pyobjc-framework-Quartz python - <<'PY'
import Quartz
err, ids, count = Quartz.CGGetOnlineDisplayList(16, None, None)
print("online", count)
for did in ids:
    b = Quartz.CGDisplayBounds(did)
    print(did, "active", bool(Quartz.CGDisplayIsActive(did)),
          "asleep", bool(Quartz.CGDisplayIsAsleep(did)),
          "main", bool(Quartz.CGDisplayIsMain(did)),
          "bounds", (b.origin.x, b.origin.y, b.size.width, b.size.height))
PY
```

- Asleep: listed with `asleep=True`; wake with `caffeinate -u -t 15`.
- Disabled/disconnected: absent from the list entirely. `displayplacer`
  cannot re-enable it by ID because the ID is no longer enumerated.

## Recovery sequence that worked

The exact trigger is ambiguous; these steps ran in order and the display was
present afterwards. Treat the sequence as a recipe, not a proven single cause.

1. Keep the remaining display awake:

   ```sh
   caffeinate -d -t 180 &
   ```

2. Toggle the remaining display's mode away and back (forces a display
   reconfiguration):

   ```sh
   displayplacer "id:<MAIN_ID> res:1920x1080 hz:60 color_depth:8 enabled:true scaling:off origin:(0,0) degree:0"
   displayplacer "id:<MAIN_ID> res:3840x2160 hz:60 color_depth:8 enabled:true scaling:off origin:(0,0) degree:0"
   ```

   Replace `<MAIN_ID>` with the persistent ID from `displayplacer list` and use
   a mode the display supports.

3. Start BetterDisplay so it re-enumerates managed displays, wait, then quit it:

   ```sh
   open -a BetterDisplay
   sleep 5
   osascript -e 'tell application "BetterDisplay" to quit'
   ```

4. Re-check the topology:

   ```sh
   displayplacer list | grep -c "Persistent screen id"   # expect 2
   system_profiler SPDisplaysDataType | grep -E "Resolution|Main Display"
   ```

On this machine the 5K returned with its original arrangement:

```text
4K   5EF165BA-AE17-468C-A7B9-22F2B93B8A3F  3840x2160  origin (0,0)      main
5K   25310C94-1BAC-404E-A4B0-19FBDFA973BF  2560x1440  origin (-2560,720)
```

Persistent IDs can change after a reconnect; always re-read them instead of
copying the values above.

5. If the display is still absent: **physically replug the Thunderbolt or
   DisplayPort cable, or power-cycle the monitor.** When the link is down, no
   software step replaces a hotplug.

## What not to do

- Do **not** use `displayplacer "id:… enabled:false"` to simulate an unplug.
  Unplug the cable or use the Displays pane. The software disable drops the
  display from enumeration and cannot be undone by ID.
- Do not restart WindowServer to force a re-scan; it ends the GUI session.
- Do not conclude "disabled" from `Enabled: false` alone; check `asleep`
  first.

## Related

- `docs/adrs/0002-all-displays-dock/README.md` (P4 validation matrix)
- `project-todos.yaml`: `alldisplays-dual-display-validation`
- Manual checks page: `~/Library/Logs/Docky/manual-checks.html` (P4 section)
