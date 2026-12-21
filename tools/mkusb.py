#!/usr/bin/env python3
"""
Home 4 MB Bootable USB-Live RAM-Disk Image Builder
Layout (8,192 sectors x 512 bytes = 4,194,304 bytes):
  - LBA 0         : Stage 1 MBR + Active Partition Table + 0x55AA
  - LBA 1..8      : Stage 2 LBA/CHS Loader + Auto-Sizing RAM-Disk Preloader
  - LBA 9..392    : Kernel Binary (up to 192 KB)
  - LBA 393..2440 : Floor 0 BASEMENT (2,048 sectors = 1.0 MB: all UTILITY: apps)
  - LBA 2441..8191: Floor 1 LIVING   (5,751 sectors = 2.8 MB: all DRAWER: drivers, SHELF:, MEDIA:)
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
    SHELF_HXPS,
    ENTRY_HXPS,
    make_mbr_entry,
    write_bytes,
)

USB_SECTORS = 65536  # 32 MB
USB_F0_LBA  = 393
USB_F0_SECS = 4096   # 2.0 MB
USB_F1_LBA  = USB_F0_LBA + USB_F0_SECS
USB_F1_SECS = USB_SECTORS - USB_F1_LBA  # 61,047 sectors (~29.8 MB)


def main():
    if len(sys.argv) < 5:
        print("Usage: mkusb.py <out.img> <stage1.bin> <stage2.bin> <kernel.bin> [apps/*.hxp drivers/*.drv ...]")
        sys.exit(1)

    out_img, s1_p, s2_p, kern_p = sys.argv[1:5]
    payload_paths = sorted(sys.argv[5:])

    with open(s1_p, "rb") as f:
        stage1 = f.read()
    with open(s2_p, "rb") as f:
        stage2 = f.read()
    with open(kern_p, "rb") as f:
        kernel = f.read()

    if len(kernel) > 384 * SECTOR_SIZE:
        raise RuntimeError(f"kernel.bin ({len(kernel)} B) exceeds 192 KB kernel ceiling!")

    img = bytearray(USB_SECTORS * SECTOR_SIZE)

    # Write Stage 1 MBR with valid active HouseFS partition entries for USB-HDD BIOSes
    mbr = bytearray(stage1)
    mbr[446:462] = make_mbr_entry(0x80, 0x48, USB_F0_LBA, USB_F0_SECS)
    mbr[462:478] = make_mbr_entry(0x00, 0x49, USB_F1_LBA, USB_F1_SECS)
    mbr[510] = 0x55
    mbr[511] = 0xAA
    write_bytes(img, 0, bytes(mbr))
    write_bytes(img, 1, stage2)
    write_bytes(img, 9, kernel)

    b0 = HouseFsFloorBuilder(0, USB_F0_LBA, USB_F0_SECS, b"BASEMENT")
    b1 = HouseFsFloorBuilder(1, USB_F1_LBA, USB_F1_SECS, b"LIVING")

    hxp_cnt = 0
    drv_cnt = 0
    drv_names = []
    for path in payload_paths:
        fname = os.path.basename(path).upper()
        with open(path, "rb") as f:
            data = f.read()

        if fname.endswith(".DRV"):
            b1.add_file(ROOM_DRAWER, fname, data, FLAG_NO_EXEC)
            drv_names.append(fname)
            drv_cnt += 1
        elif fname.endswith(".HXP"):
            if fname == "MON.HXP" or fname in ENTRY_HXPS:
                continue
            if fname in SHELF_HXPS:
                b1.add_file(ROOM_SHELF, fname, data, 0)
            else:
                b0.add_file(ROOM_UTILITY, fname, data, FLAG_READONLY)
            hxp_cnt += 1

    # Seed default docs, scripts & auto-populated BLUEPRNT.TXT with DHCP enabled
    b0.add_file(
        ROOM_BASEMENT,
        "BOOT.LOG",
        b"Home USB-Live RAM-Disk Log\nHouseFS: v1.1\n",
        FLAG_HIDDEN,
    )
    b1.add_file(
        ROOM_SHELF,
        "NOTES.TXT",
        b"Home USB-Live Session:\n"
        b"- Inspect PCI hardware: PCI\n"
        b"- Check loaded drivers: DRIVERS\n"
        b"- Check network / DHCP: NET, NET DHCP, PING <ip>\n"
        b"- Play audio stream:    PLAY http://<host>:<port>/<stream>\n",
        0,
    )
    b1.add_file(
        ROOM_DRAWER,
        "README.TXT",
        b"Welcome to Home USB-Live!\n"
        b"All UTILITY: apps and DRAWER: drivers are loaded into a 32 MB RAM-disk.\n"
        b"Edits to SHELF:/DRAWER: work in RAM during this session.\n",
        FLAG_NO_EXEC,
    )

    bp_lines = [
        "# Home USB-Live Blueprint",
        "HOUSE_NAME=HOME",
        "PATIO=OFF",
        "MAILBOX=OFF",
        "NET_MODE=DHCP",
    ]
    for dn in drv_names:
        bp_lines.append(f"DRIVER={dn}")
    b1.add_file(
        ROOM_DRAWER,
        "BLUEPRNT.TXT",
        ("\n".join(bp_lines) + "\n").encode("ascii"),
        FLAG_NO_EXEC,
    )
    b1.add_file(
        ROOM_MEDIA,
        "INFO.TXT",
        b"Media Room (No-Exec enforced): graphics, audio, and video assets live here.\n",
        FLAG_NO_EXEC,
    )

    # Optionally seed any local test audio/media files placed in ./media/
    if os.path.isdir("media"):
        for fname in sorted(os.listdir("media")):
            fpath = os.path.join("media", fname)
            if os.path.isfile(fpath):
                with open(fpath, "rb") as f:
                    b1.add_file(ROOM_MEDIA, fname.upper(), f.read(), FLAG_NO_EXEC)

    b0.flush(img)
    b1.flush(img)

    with open(out_img, "wb") as f:
        f.write(img)

    print(
        f"Built {out_img}: 32 MB ({USB_SECTORS} sectors), "
        f"kernel={len(kernel)} B, apps={hxp_cnt}, drivers={drv_cnt}, "
        f"used={b0.next_free}/{USB_F0_SECS} (F0) + {b1.next_free}/{USB_F1_SECS} (F1) sec"
    )


if __name__ == "__main__":
    main()
