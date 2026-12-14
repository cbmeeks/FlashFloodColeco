# ColecoVision Z80 projects

Assembler: **sjasmplus** (`/data/gdrive/bin/sjasmplus/`) · Emulator: **Gearcoleco** (`/data/gdrive/bin/gearcoleco/`)

Open **this folder** (`coleco/`) in VSCode. Each game is a subfolder.

## Keys / tasks

| Key / command | Does |
|---|---|
| **Ctrl+Shift+B** | `Coleco: Build & Run`: builds the project of the **file you have open**, then launches it in Gearcoleco |
| Tasks: Run Task → `Coleco: Build` | assemble only |
| Tasks: Run Task → `Coleco: Run in MAME` | assemble + launch in MAME |
| Tasks: Run Task → `Coleco: Dist` | build, then copy the ROM to the project's `dist/` folder for release |
| Tasks: Run Task → `Coleco: Clean` | delete that project's `build/` |

Assembler errors go to the Problems panel and stop the launch. To build from a terminal, go into a project folder and run `make`, `make run`, `make mame`, `make dist` or `make clean`.

Gearcoleco's default keys for controller 1: **arrow keys** = joystick, **A** = left fire button, **S** = right fire button (change them in its Input menu).

## Download and play

Ready-to-play ROMs are in each game's `dist/` folder, e.g. [`flash-flood/dist/flash_flood.col`](flash-flood/dist/flash_flood.col). Load the `.col` file as a cartridge in any ColecoVision emulator (Gearcoleco, MAME's `coleco` driver, BlueMSX, ColEm...); a ColecoVision BIOS is needed, as for any cartridge. Controls: joystick left/right runs, fire jumps (and starts the game).

`build/` is not committed; `dist/` is. After a change you want to release, run `Coleco: Dist` (or `make dist`) and commit the new ROM.

## Layout

```
common/coleco.inc      hardware ports, colors, OS7 BIOS entry points   (shared)
common/font.asm        8x8 font, ASCII $20-$5F                         (shared)
common/project.mk      build rules every project includes              (shared)
template/              starting point for new projects
tools/build.sh         finds the project of the open file and runs make (used by the tasks)
tools/new-project.sh   creates a new project from template/
tools/png2tms.py       256x192 PNG -> TMS9918 Graphics II data (2 colors per 8-pixel row)
tools/sprite2tms.py    multicolor sprite frames -> 16x16 hardware sprites (max 4 per scanline),
                       optional mirrored copies and a before/after preview PNG
tools/vshift2tms.py    small image -> 16 vertically shifted background tiles (for falling objects)
flash-flood/           Flash Flood -> flash-flood/build/flash_flood.col
```

Each project has a two-line `Makefile` (`NAME = flash_flood` + `include ../common/project.mk`) and a `src/` folder. Files in `src/` and `common/` can be included by name, e.g. `include "coleco.inc"`.

## Assets

Originals go in `<project>/assets/` (gfx/, levels/, music/). Converted data goes in `<project>/build/gen/`, built by rules in the project's Makefile. Both folders are searched by `include`/`incbin`, and editing an asset triggers a rebuild. See `flash-flood/Makefile` for the title-screen rule.

## New project

```
tools/new-project.sh space-dig            # ROM name defaults to space_dig
```

## Notes

- Header `$55,$AA` skips the BIOS title screen. Change it to `$AA,$55` to show the title screen.
- RAM is `$7000-$73B8` (the stack starts at `$73B9`). Declare variables with `equ` so they don't emit bytes into the ROM.
- Gearcoleco's debugger loads `build/<name>.sym`, so your labels show up in the disassembly.
- The `.asm` → Z80 file association lives in `.vscode/settings.json`, so it applies to this folder only. The C64 projects keep KickAssembler.
