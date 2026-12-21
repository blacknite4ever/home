#!/usr/bin/env python3
"""
Home 1.44 MB Complete Bootable Floppy Installer & Live Recovery Builder
Layout (2,880 sectors x 512 bytes = 1,474,560 bytes):
  - LBA 0        : Stage 1 Boot Sector (512 B)
  - LBA 1..8     : Stage 2 CHS Loader + 512 KB Floppy RAM-Disk Preloader (4 KB)
  - LBA 9..392   : Kernel Binary (up to 192 KB)
  - LBA 393..792 : Basement Floor (400 sectors = 200 KB: all UTILITY: apps + BOOT.LOG)
  - LBA 793..1023: Living Floor (231 sectors = 115.5 KB: all DRAWER: drivers/docs + SHELF: scripts)
"""

import os
import sys
from mkhousefs import (
    HouseFsFloorBuilder,
    ROOM_UTILITY,
    ROOM_BASEMENT,
    ROOM_SHELF,
    ROOM_DRAWER,
    ROOM_MEDIA,
    FLAG_READONLY,
    FLAG_NO_EXEC,
    FLAG_HIDDEN,
    SECTOR_SIZE,
    MAX_HFS_FILE_BYTES,
    SHELF_HXPS,
    ENTRY_HXPS,
    write_bytes,
)

FLOPPY_SECTORS = 2880
FLOPPY_F0_LBA  = 393
FLOPPY_F0_SECS = 400
FLOPPY_F1_LBA  = 793
FLOPPY_F1_SECS = 231


def main():
    if len(sys.argv) < 5:
        print("Usage: mkfloppy.py <out.flp> <stage1.bin> <stage2.bin> <kernel.bin> [apps/*.hxp drivers/*.drv ...]")
        sys.exit(1)

    out_flp, s1_p, s2_p, kern_p = sys.argv[1:5]
    payload_paths = sorted(sys.argv[5:])

    with open(s1_p, "rb") as f:
        stage1 = f.read()
    with open(s2_p, "rb") as f:
        stage2 = f.read()
    with open(kern_p, "rb") as f:
        kernel = f.read()

    if len(kernel) > 384 * SECTOR_SIZE:
        raise RuntimeError(f"kernel.bin ({len(kernel)} B) exceeds 192 KB floppy kernel ceiling!")

    img = bytearray(FLOPPY_SECTORS * SECTOR_SIZE)
    write_bytes(img, 0, stage1)
    write_bytes(img, 1, stage2)
    write_bytes(img, 9, kernel)

    b0 = HouseFsFloorBuilder(0, FLOPPY_F0_LBA, FLOPPY_F0_SECS, b"BASEMENT")
    b1 = HouseFsFloorBuilder(1, FLOPPY_F1_LBA, FLOPPY_F1_SECS, b"LIVING")

    hxp_cnt = 0
    drv_cnt = 0
    d2_files = []
    for path in payload_paths:
        fname = os.path.basename(path).upper()
        with open(path, "rb") as f:
            data = f.read()
        if len(data) > MAX_HFS_FILE_BYTES:
            raise RuntimeError(f"{fname} exceeds {MAX_HFS_FILE_BYTES} B limit")

        if fname.endswith(".DRV"):
            b1.add_file(ROOM_DRAWER, fname, data, FLAG_NO_EXEC)
            drv_cnt += 1
        elif fname.endswith(".HXP"):
            if fname == "MON.HXP" or fname in ENTRY_HXPS or fname in SHELF_HXPS:
                continue
            if fname in {"CALC.HXP", "CANVAS.HXP", "DAVENPORT.HXP", "PLAY.HXP", "GFXTEST.HXP", "SNDTEST.HXP"}:
                d2_files.append((fname, data))
                continue
            b0.add_file(ROOM_UTILITY, fname, data, FLAG_READONLY)
            hxp_cnt += 1

    # Seed default docs, blueprint & TeleBASIC scripts
    b0.add_file(
        ROOM_BASEMENT,
        "BOOT.LOG",
        b"Home Floppy Live/Installer Log\nHouseFS: v1.1\n",
        FLAG_HIDDEN,
    )
    b1.add_file(
        ROOM_SHELF,
        "NOTES.TXT",
        b"Personal Shelf Notes:\n"
        b"- Inspect rooms & files: LOOK (or L), LOOK SHELF:, LOOK SHELF:NOTES.TXT\n"
        b"- Enter a room: GO SHELF  (return with GO MAIN)\n"
        b"- Open full-screen text editor: EDIT SHELF:NOTES.TXT\n"
        b"- Run TeleBASIC scripts: RUN SHELF:WELCOME.BAS or RUN SHELF:CALC.BAS\n"
        b"- Run utility programs: HELLO, BROWSE, HEX, PACK, TELNET, FTP\n",
        0,
    )
    b1.add_file(
        ROOM_SHELF,
        "WELCOME.BAS",
        b"10 REM Home TeleBASIC Demo\n"
        b"20 COLOR 11, 0\n"
        b"30 PRINT \"=== Welcome to Home TeleBASIC ===\"\n"
        b"40 COLOR 7, 0\n"
        b"50 PRINT \"Current Room: \"; ROOM$\n"
        b"60 PRINT \"Free RAM (KB): \"; MEMFREE; \" | Active Tasks: \"; TASKS\n"
        b"70 PRINT \"PIT Ticks: \"; TICKS\n"
        b"80 END\n",
        0,
    )
    b1.add_file(
        ROOM_SHELF,
        "CALC.BAS",
        b"10 REM Simple TeleBASIC Interactive Calculator\n"
        b"20 PRINT \"--- Home Integer Calculator (Esc to cancel) ---\"\n"
        b"30 INPUT \"First number: \"; A\n"
        b"40 INPUT \"Second number: \"; B\n"
        b"50 PRINT \"  A + B = \"; A + B\n"
        b"60 PRINT \"  A * B = \"; A * B\n"
        b"70 END\n",
        0,
    )
    b1.add_file(
        ROOM_DRAWER,
        "README.TXT",
        b"Welcome to Home!\n"
        b"Booted from Floppy: run INSTALL to install onto C:, or use tools live.\n"
        b"Type HELP, MEM, DISK, LOOK, DRIVERS, or EDIT SHELF:NOTES.TXT.\n",
        FLAG_NO_EXEC,
    )
    b1.add_file(
        ROOM_DRAWER,
        "BLUEPRNT.TXT",
        b"# Home System Blueprint & Device Driver Allow-List\n"
        b"HOUSE_NAME=HOME\n"
        b"PATIO=OFF\n"
        b"MAILBOX=OFF\n"
        b"DRIVER=RTL8139.DRV\n"
        b"DRIVER=NE2000.DRV\n",
        FLAG_NO_EXEC,
    )
    b1.add_file(
        ROOM_MEDIA,
        "INFO.TXT",
        b"Media Room (No-Exec enforced): graphics, audio, and video assets live here.\n",
        FLAG_NO_EXEC,
    )

    b0.flush(img)
    b1.flush(img)

    with open(out_flp, "wb") as f:
        f.write(img)

    print(
        f"Built {out_flp}: 1.44 MB ({FLOPPY_SECTORS} sectors), "
        f"kernel={len(kernel)} B, apps={hxp_cnt}, drivers={drv_cnt}, "
        f"used={b0.next_free}/{FLOPPY_F0_SECS} (F0) + {b1.next_free}/{FLOPPY_F1_SECS} (F1) sec"
    )



    # Build Disk 2: 1.44 MB Graphical & Media Apps Installation Floppy
    out_d2 = os.path.join(os.path.dirname(out_flp), "home-disk2-utility.img")
    d2_img = bytearray(FLOPPY_SECTORS * SECTOR_SIZE)
    d2 = HouseFsFloorBuilder(0, 0, FLOPPY_SECTORS, b"APPS_D2")
    for fname, data in d2_files:
        d2.add_file(ROOM_UTILITY, fname, data, FLAG_READONLY)
    d2.flush(d2_img)
    with open(out_d2, "wb") as f:
        f.write(d2_img)
    print(
        f"Built {out_d2}: 1.44 MB ({FLOPPY_SECTORS} sectors), "
        f"apps={len(d2_files)}, used={d2.next_free}/{FLOPPY_SECTORS} sec"
    )


if __name__ == "__main__":
    main()
