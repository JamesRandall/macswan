# MacSwan

A WonderSwan, WonderSwan Color and SwanCrystal emulator for the Mac and Linux: a Rust core with a native app for each (SwiftUI and Metal, or GTK 4 and libadwaita), a Game Library, a debugger that steps backwards, and an MCP server for AI agents.

![The welcome screen](docs/welcome.jpg)

It comes with three small programs of its own, so there's something to run. It doesn't come with games: use ones you own. It doesn't need the console's own boot ROM.

MacSwan is a sibling of the [Acorn Playground](https://acornplayground.org) emulators, and is built the way they are:

- **[MacBeeb](https://github.com/acorn-playground/macbeeb)**: the BBC Micro
- **[MacElk](https://github.com/acorn-playground/macelk)**: the Acorn Electron
- **[MacArch](https://github.com/acorn-playground/macarch)**: the Acorn Archimedes

You can try all three in your browser at [acornplayground.org](https://acornplayground.org).

## Build and run

You need macOS 26, Xcode 26 and Rust (`rustup`, with the `aarch64-apple-darwin` target, and `x86_64-apple-darwin` for universal builds).

```sh
scripts/build-app.sh && open build/MacSwan.app
DEV=1 scripts/build-app.sh      # while working on it: quicker
```

`scripts/release.sh` makes a signed and notarised release.

### On Linux

MacSwan is a GNOME app on Linux, with the same core, library, debugger and agent tools. Releases have a `.deb` for Ubuntu and Debian (26.04's libraries or later) and a `.tar.xz` with an installer for others, for Intel and Arm. To build it you need Swift 6.2, Rust, GTK 4 and libadwaita:

```sh
scripts/linux-deps.sh           # what it builds against
scripts/install-linux.sh        # builds it, and installs it in ~/.local
```

Shortcuts use Ctrl where this page has ⌘. [docs/linux.md](docs/linux.md) has the rest.

## The app

![Hello, one of the programs that come with it](docs/console.jpg)

- **Welcome screen**, with ways into the console, the library and the debugger. Choose what opens first at its foot.
- **Cartridges**: `.ws`, `.wsc`, and `.pc2` for Benesse's Pocket Challenge V2, zipped or not. **Source**: `.asm` files are assembled and run. Open one, drop it on the window, or double-click it in the Finder.
- **Game Library** (⌘L): drag in games or whole folders. They stay where they are. Covers are yours to choose. The WonderSwan Classics shelf is a Top 25 that lights up as you add your own.
- **States**: Quick Save ⌘S, Quick Load ⌥⌘S, four slots, or files. Games continue where you left them.
- **Saved games**: a cartridge's RAM or EEPROM is kept as a `.sav` file, with its clock, which you can copy in and out. What the console itself remembers (its owner's name, and what games leave there) is kept too, for each kind of console.
- **Rewind** (⌘Z, or ⌥⌘Z for the timeline) over the last minute.
- **Upright games** are turned as the cartridge says, or as you choose.
- **Controllers**: anything that works with your Mac. The D-pad or left stick steers, and the right stick is the second set of four buttons; in an upright game the face buttons are too, with A and B on the shoulders. On the keyboard: arrows, then W, A, S and D for the second set, X and Z for A and B, and Return for Start. Up is always up on the picture. Change the keys in Settings.
- The grey console, the Color or the SwanCrystal; sharp, smooth or LCD display, with the colours or greys its own screen had if you like, and its little icons beside the picture; screenshots, movies, full speed.

### The boot ROM

A WonderSwan starts with a small ROM of its own, which is Bandai's, so it isn't here. MacSwan has its own (`resources/boot/Boot.asm`), which leaves the registers, the ports and the memory as games expect to find them, and goes straight to the cartridge.

If you've copied your console's, add it in Settings ▸ Boot ROMs: 4 KB for the grey console, 8 KB for the Color or SwanCrystal. It brings the opening picture and jingle, and the console's own settings, where you type in your name and birthday (hold Start as it's switched on). (`--boot FILE` for `macswan-cli` and `macswan-mcp`.)

## The debugger (⌘D)

![The debugger, stopped at the interrupt at the end of the picture](docs/debugger.png)

Disassembly with your source lines; an editor for every kind of memory; registers, the call stack and the hardware. Breakpoints on code, reads, writes, ports, interrupts, crashes and lines of the picture, with conditions, counts, and messages instead of stopping. Step over F6, into F7, out F8, a frame F9, **back ⇧F7**, and run backwards to a breakpoint ⇧F5. Trace, profile, and change instructions as it runs.

**Pictures in Memory** (⇧⌘D) shows both screens with what's in sight outlined, the tiles, every sprite, and the palettes, and hides layers. **Hardware** shows each port written on the way down the picture, the four sound channels and Hyper Voice (click one to silence it), the copiers and the timers, and the rest.

![Hello, and what it writes on each line](docs/raster.png)

Expressions work wherever an address does: `x + 4`, `w[0FE00h]`, `ds*16+si`, `main`. Symbols come from the assembler, from the ELF files the [Wonderful toolchain](https://wonderful.asie.pl) makes (with source lines), or a plain list of names and addresses.

**VS Code**: `Tools/vscode` is an extension that debugs in the app's window. Any editor with DAP can use `macswan-mcp --dap --attach`.

## AI agents (MCP)

MCP ▸ Connect an AI Agent… has the command for Claude Code or Codex. With `--attach` agents use the console in the window as you watch, and the Activity Log shows what they did; without it, `macswan-mcp` has a hidden one of its own. There are tools to play, look, search memory, set breakpoints, step, patch, trace and profile.

## Layout

| | |
|---|---|
| `core/` | The console, in Rust: the V30MZ, the display, sound, the copiers, timers and ports, cartridges with their mappers, EEPROMs and clock; rewind, debugger, assembler, symbols. `session.rs` puts them behind named commands |
| `ffi/` | The C interface Swift uses |
| `cli/` | `macswan-cli`: runs, inspects and measures without a window |
| `resources/programs/` | Hello and Moths, in colour, and Cygnets, in grey and held upright: 80186 source in the manner of NASM. `Tools/programs/art.py` drew their pictures |
| `resources/boot/` | Our own boot ROM |
| `Apps/SwanKit` | Swift over the C interface |
| `Apps/MacSwan` | The app; its Linux interface is in `Linux/` |
| `Apps/System` | The libraries it uses on Linux |
| `Tools/SwanAgent`, `Tools/macswan-mcp` | MCP and DAP |

The core is deterministic: the same input gives the same machine to the cycle, which is what makes rewind and stepping backwards work. It runs the programs here at 43 to 63 times a real console's speed on an M-series Mac, and at 32 to 52 times in WebAssembly under Node.

## Tests

```sh
cargo test --profile quick                    # the core
swift test                                    # the agent tools (after scripts/build-core.sh)
Tests/scripts/agents.py mcp build/MacSwan.app/Contents/MacOS/macswan-mcp resources/programs/Moths.asm
Tests/scripts/agents.py dap build/MacSwan.app/Contents/MacOS/macswan-mcp resources/programs/Moths.asm
Tests/scripts/selftest.sh FOLDER              # the app
node Tests/scripts/wasm.mjs WEBSITE           # the WebAssembly build (after scripts/build-wasm.sh)
```

`selftest.sh` goes through the app's windows, and leaves pictures and `results.txt` in the folder. It keeps its settings and files apart from yours. Its F7 test needs the screen unlocked.

Other people's tests aren't kept here. `cargo run --profile quick -p swan-core --example suites` runs them:

- **The processor's sums**: of the main tests (`v1/full/core`) in [SingleStepTests' V30 suite](https://github.com/SingleStepTests/v30), 1,483,293 of 1,483,296 cases pass, for registers, memory and the flags that are defined. Two that don't divide 8000h by nothing, which a V30MZ gives an answer to; the third is a far call through an address its own stack is written over. The suite's other folders haven't been checked: about 747,000 tests of interrupts, traps and WAIT, and a few thousand of several instructions in a row, which our runner can't feed the signals or steps they need. 260,587 more are left out, as they're where a V30 isn't a V30MZ:
  | Left out | |
  |---|---|
  | 0F and what follows: the V30's own instructions | 125,036 |
  | Shifts by nothing, or by more than 31 | 76,573 |
  | Shifts' undocumented /6 | 30,000 |
  | F6 and F7's undocumented /1 | 10,000 |
  | REPC and REPNC | 8,690 |
  | D6 | 5,000 |
  | AAD by anything but 10 | 4,984 |
  | AAM by 0 | 180 |
  | DAA and DAS of 9Ah to 9Fh with half a carry | 124 |
- **[WSCpuTest](https://github.com/FluBBaOfWard/WSCpuTest)**, for the V30MZ's own ways, undocumented ones included: everything's Ok in 0.7.1 and 0.7.6.
- **[WSTimingTest](https://github.com/FluBBaOfWard/WSTimingTest) 0.4**: 333 of 334 instructions take as long as they should. AAS takes 89 where the test says 90.
- **[WSHWTest](https://github.com/FluBBaOfWard/WSHWTest) 0.2.3**, for interrupts, timers, ports, noise and sweep: all's Ok as a Color and a SwanCrystal. As a grey console, 5 of the sweep's timings aren't: the test counts on 159 lines to a frame, where the grey one starts with 157.
- **[KarnakTest](https://github.com/FluBBaOfWard/KarnakTest)**, for the Pocket Challenge V2's sound chip: 8 of 8.
- 144p Test Suite and the MiSTer core's tests of windows and sprites were looked at by eye.

## What it doesn't do yet

- Two consoles together: the serial port works, but there's no cable between two.
- Cartridges with more in them than ROM, RAM, EEPROM and a clock: WonderWitch's flash memory, for one, can't be written to.
- Breakpoints on memory see what the processor reads and writes, not what the copiers move.

## Thanks

To Fredrik Ahlström, for the tests above and for writing down what the V30MZ does; to asie, and everyone at the [WSdev wiki](https://ws.nesdev.org); to the authors of [SingleStepTests](https://github.com/SingleStepTests); to the authors of the 144p Test Suite and the MiSTer core. None of their code is here. Licences for what is are in `Licences/`.

MacSwan is free under the GPL, version 3 or later. WonderSwan and SwanCrystal are Bandai's trademarks, and it has nothing to do with this.

## Licensing

This project is publicly distributed under the GNU General Public License, version 3 or later.

James Randall, as copyright holder, retains the right to distribute and license his original code under alternative terms, including incorporation into proprietary commercial products published under the Playable Things brand.

Third-party components remain subject to their respective licences. This statement does not alter the rights granted to recipients under the GNU General Public License.
