#!/usr/bin/env python3
"""
Home Disk Image & HouseFS v1.1 Formatter
Builds a 16 MB raw IDE hard disk image (32,768 sectors x 512 bytes) with:
  - Sector 0         : Stage 1 MBR + 4 Enforced Floor Partition Table Entries
  - Sectors 1..8     : Stage 2 LBA/CHS Loader (4 KB)
  - Sectors 9..392   : Kernel Binary (up to 192 KB)
  - Partition 1 (0x48): Basement Floor (LBA  2048,  2560 sectors = 1.25 MB)
  - Partition 2 (0x49): Living Floor   (LBA  4608, 20480 sectors = 10.0 MB)
  - Partition 3 (0x4A): Attic Floor    (LBA 25088,  5120 sectors =  2.5 MB)
  - Partition 4 (0x4B): External Floor (LBA 30208,  2560 sectors = 1.25 MB)
"""

import os
import struct
import sys

SECTOR_SIZE = 512
TOTAL_SECTORS = 32768  # 16 MB
MAX_HFS_FILE_BYTES = 4 * 1024 * 1024  # 4 MB (.HXP streaming payload window)
MAX_DRV_FILE_BYTES = 16384

# Room IDs (must match kernel/main.bas)
ROOM_UTILITY  = 0
ROOM_BASEMENT = 1
ROOM_SHELF    = 2
ROOM_DRAWER   = 3
ROOM_MEDIA    = 4
ROOM_ATTIC    = 5
ROOM_ENTRY    = 6
ROOM_GARAGE   = 7

# File Entry Flags (must match kernel/main.bas)
FLAG_IN_USE   = 0x01
FLAG_READONLY = 0x02
FLAG_NO_EXEC  = 0x04
FLAG_HIDDEN   = 0x08

# 4 Enforced Floor Partitions
FLOORS = [
    (0, 0x48,  2048,  2560, b"BASEMENT"),
    (1, 0x49,  4608, 20480, b"LIVING"),
    (2, 0x4A, 25088,  5120, b"ATTIC"),
    (3, 0x4B, 30208,  2560, b"EXTERNAL"),
]

# Auto-routing rules for discovered .HXP payloads
SKIP_ON_HDD = {"FORMAT.HXP", "INSTALL.HXP", "MON.HXP"}
SHELF_HXPS  = {"UPTIME.HXP", "NETTEST.HXP", "TCPTEST.HXP"}
ENTRY_HXPS  = {"UNTRUSTED.HXP"}


def fnv1a_32(data: bytes) -> int:
    h = 0x811C9DC5
    for b in data:
        h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
    return h


def calc_dir_sectors(total_sectors: int) -> int:
    if total_sectors >= 524288:  # >= 256 MB -> 256 entries
        return 32
    if total_sectors >= 65536:   # >= 32 MB  -> 128 entries
        return 16
    return 8                     # < 32 MB   -> 64 entries


def write_bytes(img: bytearray, lba: int, data: bytes):
    offset = lba * SECTOR_SIZE
    img[offset : offset + len(data)] = data


def make_mbr_entry(bootable: int, part_type: int, start_lba: int, length: int) -> bytes:
    return struct.pack(
        "<BBBBBBBBII",
        bootable,
        0xFE, 0xFF, 0xFF,
        part_type,
        0xFE, 0xFF, 0xFF,
        start_lba,
        length,
    )


class HouseFsFloorBuilder:
    def __init__(self, floor_id: int, start_lba: int, total_sectors: int, name: bytes):
        self.floor_id = floor_id
        self.start_lba = start_lba
        self.total_sectors = total_sectors
        self.name = name

        self.dir_start = 1
        self.dir_sectors = calc_dir_sectors(total_sectors)
        self.bmp_start = self.dir_start + self.dir_sectors
        self.bmp_sectors = (total_sectors + 4095) // 4096
        self.data_start = self.bmp_start + self.bmp_sectors

        self.bitmap = bytearray(self.bmp_sectors * SECTOR_SIZE)
        for s in range(self.data_start):
            self._set_bit(s)
        for s in range(self.total_sectors, self.bmp_sectors * 4096):
            self._set_bit(s)

        self.next_free = self.data_start
        self.entries = []
        self.file_blobs = []

    def _set_bit(self, sec: int):
        self.bitmap[sec >> 3] |= (1 << (sec & 7))

    def add_file(self, room_id: int, filename: str, data: bytes, flags: int):
        if len(self.entries) >= (self.dir_sectors * 8):
            raise RuntimeError("Floor directory full")
        sector_count = max(1, (len(data) + SECTOR_SIZE - 1) // SECTOR_SIZE)
        if self.next_free + sector_count > self.total_sectors:
            raise RuntimeError(f"Floor {self.name.decode()} out of space")

        rel_sec = self.next_free
        self.next_free += sector_count
        for s in range(rel_sec, rel_sec + sector_count):
            self._set_bit(s)

        padded = data + bytes((sector_count * SECTOR_SIZE) - len(data))
        self.file_blobs.append((rel_sec, padded))

        name_bytes = filename.upper().encode("ascii")[:31]
        name_padded = name_bytes + bytes(32 - len(name_bytes))
        entry = struct.pack(
            "<BBHIII32s16s",
            flags | FLAG_IN_USE,
            room_id,
            0,
            rel_sec,
            sector_count,
            len(data),
            name_padded,
            bytes(16),
        )
        assert len(entry) == 64
        self.entries.append(entry)

    def flush(self, img: bytearray):
        dir_buf = bytearray(self.dir_sectors * SECTOR_SIZE)
        for idx, entry in enumerate(self.entries):
            dir_buf[idx * 64 : (idx + 1) * 64] = entry
        dir_crc = fnv1a_32(bytes(dir_buf))
        write_bytes(img, self.start_lba + self.dir_start, bytes(dir_buf))
        write_bytes(img, self.start_lba + self.bmp_start, bytes(self.bitmap))

        for rel_sec, blob in self.file_blobs:
            write_bytes(img, self.start_lba + rel_sec, blob)

        name_padded = self.name[:15] + bytes(16 - min(15, len(self.name)))
        sb_body = struct.pack(
            "<8sHBBIIIII16sIII",
            b"HOUSEFS1",
            2,
            self.floor_id,
            0,
            self.total_sectors,
            self.dir_start,
            self.dir_sectors,
            self.data_start,
            self.next_free,
            name_padded,
            self.bmp_start,
            self.bmp_sectors,
            dir_crc,
        )
        assert len(sb_body) == 60
        sb_crc = fnv1a_32(sb_body)
        sb = sb_body + struct.pack("<I", sb_crc)
        write_bytes(img, self.start_lba, sb + bytes(SECTOR_SIZE - len(sb)))


def main():
    if len(sys.argv) < 5:
        print("Usage: mkhousefs.py <out.img> <stage1.bin> <stage2.bin> <kernel.bin> [apps/*.hxp drivers/*.drv ...]")
        sys.exit(1)

    out_img, stage1_p, stage2_p, kernel_p = sys.argv[1:5]
    payload_paths = sorted(sys.argv[5:])

    with open(stage1_p, "rb") as f:
        stage1 = f.read()
    with open(stage2_p, "rb") as f:
        stage2 = f.read()
    with open(kernel_p, "rb") as f:
        kernel = f.read()

    if len(stage1) != 512:
        raise RuntimeError(f"stage1.bin must be 512 bytes, got {len(stage1)}")
    if len(stage2) != 4096:
        raise RuntimeError(f"stage2.bin must be 4096 bytes, got {len(stage2)}")
    if len(kernel) > 384 * SECTOR_SIZE:
        raise RuntimeError(f"kernel.bin ({len(kernel)} B) exceeds 192 KB Stage 2 load limit!")

    img = bytearray(TOTAL_SECTORS * SECTOR_SIZE)

    mbr = bytearray(stage1)
    for i, (fid, ptype, start_lba, length, _name) in enumerate(FLOORS):
        bootable = 0x80 if i == 0 else 0x00
        mbr[446 + i * 16 : 446 + (i + 1) * 16] = make_mbr_entry(bootable, ptype, start_lba, length)
    mbr[510] = 0x55
    mbr[511] = 0xAA
    write_bytes(img, 0, bytes(mbr))

    write_bytes(img, 1, stage2)
    write_bytes(img, 9, kernel)

    builders = [HouseFsFloorBuilder(fid, slba, cnt, nm) for (fid, _pt, slba, cnt, nm) in FLOORS]

    hxp_count = 0
    drv_count = 0
    for path in payload_paths:
        fname = os.path.basename(path).upper()
        with open(path, "rb") as f:
            data = f.read()
        limit = MAX_DRV_FILE_BYTES if fname.endswith(".DRV") else MAX_HFS_FILE_BYTES
        if len(data) > limit:
            raise RuntimeError(f"{fname} ({len(data)} B) exceeds {limit} B HouseFS file limit!")

        if fname.endswith(".DRV"):
            builders[1].add_file(ROOM_DRAWER, fname, data, FLAG_NO_EXEC)
            drv_count += 1
        elif fname.endswith(".HXP"):
            if fname in SKIP_ON_HDD:
                continue
            if fname in ENTRY_HXPS:
                builders[3].add_file(ROOM_ENTRY, fname, data, FLAG_NO_EXEC)
            elif fname in SHELF_HXPS:
                builders[1].add_file(ROOM_SHELF, fname, data, 0)
            else:
                builders[0].add_file(ROOM_UTILITY, fname, data, FLAG_READONLY)
            hxp_count += 1

    # Seed default House documents & scripts
    builders[0].add_file(
        ROOM_BASEMENT,
        "BOOT.LOG",
        b"Home Basement Diagnostic Log\nHouseFS: v1.1 (Bitmap + Checksums + Atomic Swap)\nStorage: IDE/ATA PIO LBA28\n",
        FLAG_HIDDEN,
    )
    builders[1].add_file(
        ROOM_SHELF,
        "NOTES.TXT",
        b"Personal Shelf Notes:\n"
        b"- Inspect rooms & files: LOOK (or L), LOOK SHELF:, LOOK SHELF:NOTES.TXT\n"
        b"- Enter a room: GO SHELF  (return with GO MAIN)\n"
        b"- Open full-screen text editor: EDIT SHELF:NOTES.TXT\n"
        b"- Run TeleBASIC scripts: RUN SHELF:WELCOME.BAS or RUN SHELF:CALC.BAS\n"
        b"- Run utility programs: HELLO, BROWSE, HEX, TELNET, FTP\n"
        b"- Network tools: PING, ARP, DNS example.com, RUN SHELF:TCPTEST.HXP\n",
        0,
    )
    builders[1].add_file(
        ROOM_SHELF,
        "WELCOME.BAS",
        b"10 REM Home TeleBASIC Demo\n"
        b"20 COLOR 11, 0\n"
        b"30 PRINT \"=== Welcome to Home TeleBASIC ===\"\n"
        b"40 COLOR 7, 0\n"
        b"50 PRINT \"Current Room: \"; ROOM$\n"
        b"60 PRINT \"Free RAM (KB): \"; MEMFREE; \" | Active Tasks: \"; TASKS\n"
        b"70 PRINT \"PIT Ticks: \"; TICKS\n"
        b"80 FOR I = 1 TO 3\n"
        b"90 PRINT \"  Step \"; I; \" squared = \"; I * I\n"
        b"100 SLEEP 25\n"
        b"110 NEXT I\n"
        b"120 COLOR 10, 0\n"
        b"130 PRINT \"Done! Type LIST to inspect or EDIT SHELF:WELCOME.BAS to modify.\"\n"
        b"140 COLOR 7, 0\n"
        b"150 END\n",
        0,
    )
    builders[1].add_file(
        ROOM_SHELF,
        "CALC.BAS",
        b"10 REM Simple TeleBASIC Interactive Calculator\n"
        b"20 PRINT \"--- Home Integer Calculator (Esc to cancel) ---\"\n"
        b"30 INPUT \"First number: \"; A\n"
        b"40 INPUT \"Second number: \"; B\n"
        b"50 GOSUB 200\n"
        b"60 PRINT \"Done.\"\n"
        b"70 END\n"
        b"200 PRINT \"  A + B = \"; A + B\n"
        b"210 PRINT \"  A - B = \"; A - B\n"
        b"220 PRINT \"  A * B = \"; A * B\n"
        b"230 IF B <> 0 THEN PRINT \"  A / B = \"; A / B; \" rem \"; A MOD B\n"
        b"240 RETURN\n",
        0,
    )
    builders[1].add_file(
        ROOM_DRAWER,
        "README.TXT",
        b"Welcome to Home!\n"
        b"RAM: Dynamic BIOS E820 / INT 15h AH=0x88 (4 MB..4 GB).\n"
        b"Storage: HouseFS v1.1 (Free-Sector Bitmap, Checksums, Atomic Write-and-Swap).\n"
        b"Type HELP, MEM, DISK, LOOK GARAGE:, DRIVERS, or EDIT SHELF:NOTES.TXT.\n",
        FLAG_NO_EXEC,
    )
    builders[1].add_file(
        ROOM_DRAWER,
        "BLUEPRNT.TXT",
        b"# Home System Blueprint & Device Driver Allow-List\n"
        b"# Only .DRV modules explicitly listed here are loaded by Home.\n"
        b"HOUSE_NAME=HOME\n"
        b"PATIO=OFF\n"
        b"MAILBOX=OFF\n"
        b"DRIVER=RTL8139.DRV\n"
        b"DRIVER=NE2000.DRV\n"
        b"DRIVER=SERMOUSE.DRV\n"
        b"DRIVER=SB16.DRV\n"
        b"DRIVER=UHCI.DRV\n",
        FLAG_NO_EXEC,
    )
    builders[1].add_file(
        ROOM_MEDIA,
        "INFO.TXT",
        b"Media Room (No-Exec enforced): graphics, audio, and video assets live here.\n",
        FLAG_NO_EXEC,
    )
    builders[2].add_file(
        ROOM_ATTIC,
        "ARCHIVE.TXT",
        b"Attic Floor Cold Storage: Long-term snapshots and archives.\n",
        FLAG_NO_EXEC,
    )
    builders[3].add_file(
        ROOM_GARAGE,
        "README.TXT",
        b"Garage Room (No-Exec): Workspaces, caches, and IPC bridges.\n",
        FLAG_NO_EXEC,
    )

    for b in builders:
        b.flush(img)

    with open(out_img, "wb") as f:
        f.write(img)

    print(
        f"Built {out_img} (HouseFS v1.1): {len(img) // (1024 * 1024)} MB "
        f"({TOTAL_SECTORS} sectors), kernel={len(kernel)} B, "
        f"apps={hxp_count}, drivers={drv_count}"
    )


if __name__ == "__main__":
    main()
