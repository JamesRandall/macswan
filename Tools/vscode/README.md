# MacSwan: WonderSwan debugger

Debug WonderSwan programs from VS Code, running in [MacSwan](../../README.md)'s window.

Press F5 in some 80186 source, or with a configuration like this in `launch.json`:

```json
{ "type": "macswan", "request": "launch", "name": "Run", "program": "${workspaceFolder}/main.asm" }
```

MacSwan assembles `.asm` files itself. If you build with something else, make `program` the `.ws` or `.wsc` and `symbols` the ELF file that the Wonderful toolchain makes on the way to it, which has your source lines too; or a list of names and addresses. `"request": "attach"` joins whatever's running in the window.

There are breakpoints on lines, functions, instructions and data, with conditions, counts and log messages; stepping back and running backwards, over the last minute; registers and flags (which you can change), memory and disassembly.

To install it from here: `npx @vscode/vsce package` in this folder, then *Install from VSIX…* in VS Code.
