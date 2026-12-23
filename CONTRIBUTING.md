# Contributing to Plano

Bug reports, ideas and pull requests are welcome, in English or Portuguese.

## Reporting a bug

Open an issue with your macOS version, how many displays you use, and whether Stage Manager is on. The last lines of `~/Library/Logs/Plano/rooms.log` help a lot. They can contain window titles, so remove anything private first.

## Working on the code

```sh
make test     # layouts, matching and storage (needs Xcode)
make build    # compile only
make app      # build/Plano-macOS.zip, universal
make dmg      # the same app in build/Plano.dmg
```

- Logic that doesn't need AppKit goes in `Sources/RoomsCore`, with a test in `Tests/RoomsCoreTests`.
- Text the user sees goes through `L("português", "English")`, so both languages stay complete.
- A window Plano moves must always have a way back. Anything that parks or hides windows records where they were before moving them.
- Try window changes with Stage Manager on and off, and with one and two displays if you can.

Keep pull requests to one change each, and say how you tested it.
