# Home

**Home** is a 32-bit x86 (`IA-32` / `i486DX2+`) personal operating system written from scratch in freestanding **FreeBASIC** and **NASM** assembly—with zero C runtime (`libc`), zero FreeBASIC runtime (`libfb`), and zero third-party kernel code.

Rather than treating the computer as an abstract Unix or DOS file tree, Home models the machine as a permanent, human-scale **digital dwelling**.

## Core Architecture

- **Semantic Rooms & `HouseFS` Floors:** Hierarchical directories are replaced with enforced MBR Floor partitions (`0x48`–`0x4B`) hosting policy-governed Rooms:
  - **Basement Floor:** `UTILITY:` (read-only `.HXP` system tools), `BASEMENT:` (hidden logs & diagnostics)
  - **Living Floor:** `SHELF:` (user documents & source code), `DRAWER:` (manuals, `BLUEPRNT.TXT`, loadable `.DRV` drivers), `MEDIA:` (no-exec media storage)
  - **Attic Floor:** `ATTIC:` (cold storage & archives)
  - **External Floor:** `ENTRY:` (strict no-exec download quarantine), `GARAGE:` (network workspaces & secondary drives), `PATIO:` / `MAILBOX:` (Home-to-Home sharing)
- **Bottom-Up Teleprinter Console & `CONSOLE=HIRES`:** Boots into a resident **Main Shell (`Task 0`)** featuring a TeleBASIC-style command and scripting environment (`LOOK`, `GO`, `RUN`, stored BASIC programs). Supports standard `80×25` VGA text mode as well as `1024×768` (`128×48`) high-resolution mode via real-mode VESA BIOS Extensions (`INT 10h`).
- **Preemptive Multitasking & Isolated `.HXP` Tasks:** Higher-half 4 KB paging (`0xC0000000+`), per-task virtual consoles (`Alt+H` / `Alt+Tab` switching, `Alt+T` Task Manager), and an `INT 0x80` syscall ABI with kernel-side user-pointer validation.
- **Standalone Ring 3 Utilities (`UTILITY:`):** Full-screen text editor (`EDIT.HXP`), Room browser (`BROWSE.HXP`), hex editor (`HEX.HXP`), archive packer (`PACK.HXP`), disk formatter/installer (`FORMAT.HXP` / `INSTALL.HXP`), `FTP.HXP`, and a TrueColor ANSI/VT100 `TELNET.HXP` client.
- **Self-Contained Network Stack:** Loadable `.DRV` NIC drivers (`RTL8139.DRV`, `NE2000.DRV`, `E1000.DRV`) paired with a freestanding ARP, IPv4, ICMP, UDP, DNS, and TCP stack.

## Building & Running (Ubuntu / Linux)

Requires `nasm`, `fbc` (32-bit FreeBASIC), GNU `ld`, `python3`, and `qemu-system-i386`:

```bash
make clean && make
make run          # Boot 80x25 VGA text mode in QEMU
make run-hires    # Boot with VBE adapter (run 'CONSOLE HIRES' inside Home)
make floppy       # Build 1.44 MB bootable installer/recovery floppy image