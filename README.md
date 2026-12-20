# Home

**Home** is a 32-bit x86 (`IA-32` / `i486DX2+`) personal operating system written from scratch in freestanding **FreeBASIC** and **NASM** assembly—with zero C runtime (`libc`), zero FreeBASIC runtime (`libfb`), and zero third-party kernel code.

Rather than treating the computer as an abstract Unix or DOS file tree, Home models the machine as a permanent, human-scale **digital dwelling**.

## Core Architecture

- **Semantic Rooms & `HouseFS` Floors:** Hierarchical directories are replaced with enforced MBR Floor partitions (`0x48`–`0x4B`) hosting policy-governed Rooms:
  - **Basement Floor:** `UTILITY:` (read-only `.HXP` system tools), `BASEMENT:` (hidden logs & diagnostics)
  - **Living Floor:** `SHELF:` (user documents & source code), `DRAWER:` (manuals, `BLUEPRNT.TXT`, loadable `.DRV` drivers), `MEDIA:` (no-exec media storage)
  - **Attic Floor:** `ATTIC:` (cold storage & archives)
  - **External Floor:** `ENTRY:` (strict no-exec download quarantine), `GARAGE:` (network workspaces & secondary/USB drives), `PATIO:` / `MAILBOX:` (Home-to-Home sharing)
- **Bottom-Up Teleprinter Console & `CONSOLE=HIRES`:** Boots into a resident **Main Shell (`Task 0`)** featuring a BASIC-style command and scripting environment (`LOOK`, `GO`, `RUN`, stored BASIC programs). Supports standard `80×25` VGA text mode as well as `1024×768` (`128×48`) high-resolution mode via real-mode VESA BIOS Extensions (`INT 10h`).
- **Preemptive Multitasking & Isolated `.HXP` Tasks:** Higher-half 4 KB paging (`0xC0000000+`), per-task virtual consoles (`Alt+H` / `Alt+Tab` switching, `Alt+T` Task Manager), and an `INT 0x80` syscall ABI with kernel-side user-pointer validation.
- **Standalone Ring 3 Utilities (`UTILITY:`):** Full-screen text editor (`EDIT.HXP`), Room browser (`BROWSE.HXP`), hex editor (`HEX.HXP`), archive packer (`PACK.HXP`), disk formatter/installer (`FORMAT.HXP` / `INSTALL.HXP`), `FTP.HXP`, a TrueColor ANSI/VT100 `TELNET.HXP` client, and the `PLAY.HXP` audio player (local WAV/MP3 playback and live HTTP **Icecast radio streaming** via `SB16.DRV`, with hardware mixer volume controls).
- **Self-Contained Network Stack:** Loadable `.DRV` NIC drivers (`RTL8139.DRV`, `NE2000.DRV`, `E1000.DRV`, `E1000E.DRV`) paired with a freestanding ARP, IPv4, ICMP, UDP, DNS, and TCP stack.
- **USB-Live / USB-Disk Mode:** Boots a 4 MB RAM-disk image (`build/home-usb.img`) on AHCI-only machines with automatic `DRAWER:BLUEPRNT.TXT` (`NET_MODE=DHCP`) provisioning and live in-RAM Floor 1 writes.

## Building & Running (Ubuntu / Linux)

Requires `nasm`, `fbc` (32-bit FreeBASIC), GNU `ld`, `gcc-multilib` (for freestanding 32-bit `minimp3_wrap.o`), `python3`, `make`, and `qemu-system-i386`:

```bash
make clean && make
make run          # Boot 80x25 VGA text mode in QEMU
make run-hires    # Boot with VBE adapter (run 'CONSOLE HIRES' inside Home)
make floppy       # Build 1.44 MB bootable installer/recovery floppy image
make usb          # Build 4 MB USB-disk image (build/home-usb.img)
make run-usb      # Boot the USB-disk image in QEMU
```

### Booting in an Emulator or on Real Hardware

`make` produces ready-to-use raw disk images in `build/`:

- **Hard Disk Image (`build/home.img` — 16 MB):** Mount directly as the Primary Master IDE drive (`C:`) in QEMU, PCem, or 86Box to boot straight into a pre-formatted 4-Floor `HouseFS` installation.
- **1.44 MB Floppy Image (`build/home-floppy.img` — 1,474,560 bytes):**
  - *In an Emulator (QEMU / PCem / 86Box):* Mount as Floppy Drive `A:` to boot Home's recovery/installer environment, or attach a blank hard disk image as `C:` and run `RUN UTILITY:INSTALL.HXP` to partition and install Home onto `C:`.
  - *On Real 486+ Hardware:* Write `build/home-floppy.img` directly to a physical 3.5" 1.44 MB floppy disk (`dd if=build/home-floppy.img of=/dev/fd0 bs=512 conv=sync` on Linux, or RawWrite/WinImage on Windows), boot your machine from `A:`, and run `RUN UTILITY:INSTALL.HXP` to install Home onto your IDE hard drive.
- **USB-Disk Image (`build/home-usb.img` — 4 MB):** Built with `make usb`. Flash to a USB drive to boot Home in USB-Live RAM-disk mode on newer machines without legacy IDE controllers.

## Third-Party Code

- `apps/minimp3.h` — [minimp3](https://github.com/lieff/minimp3) single-header MP3 decoder (CC0 1.0 Public Domain Dedication), compiled freestanding with zero `libc` linkage and linked into `UTILITY:PLAY.HXP`.

## License

Copyright (c) 2026 blacknite. Licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE).
