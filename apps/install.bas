' ============================================================================
' UTILITY:INSTALL.HXP - Complete Floppy-to-HDD System Installer
' Copies Stage 1 MBR, Stage 2, Kernel (LBA 0..392), and migrates all seeded
' Basement (UTILITY:/BASEMENT:) and Living (DRAWER:/SHELF:/MEDIA:) files from
' the Floppy RAM-Disk onto full-capacity HouseFS v1.1 Floors on C: (IDE 0).
' ============================================================================

#define SYS_EXIT           0
#define SYS_PRINT          1
#define SYS_PRINT_UINT     2
#define SYS_CLEAR          3
#define SYS_GET_KEY        5
#define SYS_YIELD          6
#define SYS_DISK_INFO      18
#define SYS_DISK_WRITE_SEC 19
#define SYS_DISK_READ_SEC  20
#define SYS_REMOUNT_HFS    21

#define FLOPPY_F0_LBA      393
#define FLOPPY_F1_LBA      793
#define HFS_FLAG_IN_USE    &h01

Declare Function hxp_syscall3 cdecl Alias "hxp_syscall3" (ByVal num As UInteger, ByVal a1 As UInteger, ByVal a2 As UInteger, ByVal a3 As UInteger) As UInteger

Type HxpDriveInfo Field = 1
    Present      As UInteger
    Letter       As UInteger
    TotalSectors As UInteger
    BootDrive    As UInteger
End Type

Type MbrPartEntry Field = 1
    BootFlag    As UByte
    ChsStart0   As UByte
    ChsStart1   As UByte
    ChsStart2   As UByte
    PartType    As UByte
    ChsEnd0     As UByte
    ChsEnd1     As UByte
    ChsEnd2     As UByte
    StartLba    As UInteger
    SectorCount As UInteger
End Type

Type HouseFsSuperblock Field = 1
    Magic(0 To 7)      As UByte
    Version            As UShort
    FloorId            As UByte
    FloorFlags         As UByte
    TotalSectors       As UInteger
    DirStartSector     As UInteger
    DirSectorCount     As UInteger
    DataStartSector    As UInteger
    NextFreeSector     As UInteger
    FloorName(0 To 15) As UByte
    BitmapStartSector  As UInteger
    BitmapSectorCount  As UInteger
    DirChecksum        As UInteger
    SbChecksum         As UInteger
End Type

Type HouseFsEntry Field = 1
    Flags            As UByte
    RoomId           As UByte
    Reserved         As UShort
    StartSector      As UInteger
    SectorCount      As UInteger
    ByteSize         As UInteger
    NameBuf(0 To 31) As UByte
    Pad(0 To 15)     As UByte
End Type

Dim Shared SecBuf(0 To 511) As UByte
Dim Shared ZeroBuf(0 To 511) As UByte
Dim Shared DirCopy(0 To 16383) As UByte
Dim Shared D2Dir(0 To 4095) As UByte

Sub PrintStr(ByVal s As ZString Ptr)
    hxp_syscall3(SYS_PRINT, Cast(UInteger, s), 0, 0)
End Sub

Sub PrintUInt(ByVal n As UInteger)
    hxp_syscall3(SYS_PRINT_UINT, n, 0, 0)
End Sub

Function WaitKey() As UByte
    Do
        Dim k As UInteger = hxp_syscall3(SYS_GET_KEY, 0, 0, 0)
        If k <> 0 Then Return CUByte(k And &hFF)
        hxp_syscall3(SYS_YIELD, 0, 0, 0)
    Loop
End Function

Function Fnv1a32(ByVal buf As UByte Ptr, ByVal length As UInteger) As UInteger
    Dim h As UInteger = &h811C9DC5
    For i As UInteger = 0 To length - 1
        h = (h Xor CUInt(buf[i])) * &h01000193
    Next
    Return h
End Function

Sub ZeroBufBytes(ByVal buf As UByte Ptr, ByVal count As UInteger)
    For i As UInteger = 0 To count - 1
        buf[i] = 0
    Next
End Sub

Sub WriteFloorMetadata(ByVal fid As UByte, ByVal startLba As UInteger, ByVal totalSecs As UInteger, ByVal dirSecs As UInteger, ByVal nextFree As UInteger, ByVal fName As ZString Ptr)
    Dim bmpStart As UInteger = 1 + dirSecs
    Dim bmpSecs  As UInteger = (totalSecs + 4095) \ 4096
    Dim dataStart As UInteger = bmpStart + bmpSecs

    ' Write directory sectors from DirCopy
    For s As UInteger = 0 To dirSecs - 1
        hxp_syscall3(SYS_DISK_WRITE_SEC, 0, startLba + 1 + s, Cast(UInteger, @DirCopy(s * 512)))
    Next
    Dim dirCrc As UInteger = Fnv1a32(@DirCopy(0), dirSecs * 512)

    ' Write free-sector bitmap (0..nextFree-1 and >= totalSecs marked allocated)
    For bs As UInteger = 0 To bmpSecs - 1
        ZeroBufBytes(@SecBuf(0), 512)
        Dim baseSec As UInteger = bs * 4096
        For bitIdx As UInteger = 0 To 4095
            Dim sNum As UInteger = baseSec + bitIdx
            If sNum < nextFree Or sNum >= totalSecs Then
                SecBuf(bitIdx Shr 3) = SecBuf(bitIdx Shr 3) Or (CUByte(1) Shl (bitIdx And 7))
            End If
        Next
        hxp_syscall3(SYS_DISK_WRITE_SEC, 0, startLba + bmpStart + bs, Cast(UInteger, @SecBuf(0)))
    Next

    ' Write HouseFS v1.1 Superblock
    ZeroBufBytes(@SecBuf(0), 512)
    Dim sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SecBuf(0))
    sb->Magic(0) = 72 : sb->Magic(1) = 79 : sb->Magic(2) = 85 : sb->Magic(3) = 83
    sb->Magic(4) = 69 : sb->Magic(5) = 70 : sb->Magic(6) = 83 : sb->Magic(7) = 49
    sb->Version           = 2
    sb->FloorId           = fid
    sb->TotalSectors      = totalSecs
    sb->DirStartSector    = 1
    sb->DirSectorCount    = dirSecs
    sb->DataStartSector   = dataStart
    sb->NextFreeSector    = nextFree
    sb->BitmapStartSector = bmpStart
    sb->BitmapSectorCount = bmpSecs
    sb->DirChecksum       = dirCrc

    Dim np As UByte Ptr = Cast(UByte Ptr, fName)
    Dim k As Integer = 0
    While k < 15 And np[k] <> 0
        sb->FloorName(k) = np[k]
        k += 1
    Wend
    sb->SbChecksum = Fnv1a32(@SecBuf(0), 60)
    hxp_syscall3(SYS_DISK_WRITE_SEC, 0, startLba, Cast(UInteger, @SecBuf(0)))
End Sub

Sub FormatEmptyFloor(ByVal fid As UByte, ByVal startLba As UInteger, ByVal totalSecs As UInteger, ByVal fName As ZString Ptr)
    Dim dirSecs As UInteger = 8
    If totalSecs >= 524288 Then
        dirSecs = 32
    ElseIf totalSecs >= 65536 Then
        dirSecs = 16
    End If
    Dim dataStart As UInteger = 1 + dirSecs + ((totalSecs + 4095) \ 4096)
    ZeroBufBytes(@DirCopy(0), dirSecs * 512)
    WriteFloorMetadata(fid, startLba, totalSecs, dirSecs, dataStart, fName)
End Sub

Sub InstallFloorFromRamdisk(ByVal fid As UByte, ByVal rdStartLba As UInteger, ByVal dstStartLba As UInteger, ByVal dstTotalSecs As UInteger, ByVal fName As ZString Ptr)
    Dim dstDirSecs As UInteger = 8
    If dstTotalSecs >= 524288 Then
        dstDirSecs = 32
    ElseIf dstTotalSecs >= 65536 Then
        dstDirSecs = 16
    End If
    Dim dstNextFree As UInteger = 1 + dstDirSecs + ((dstTotalSecs + 4095) \ 4096)
    ZeroBufBytes(@DirCopy(0), dstDirSecs * 512)

    ' Read source superblock from floppy RAM-disk
    If hxp_syscall3(SYS_DISK_READ_SEC, &hFF, rdStartLba, Cast(UInteger, @SecBuf(0))) <> 0 Then
        WriteFloorMetadata(fid, dstStartLba, dstTotalSecs, dstDirSecs, dstNextFree, fName)
        Exit Sub
    End If
    Dim sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SecBuf(0))
    Dim srcDirStart As UInteger = sb->DirStartSector
    Dim srcDirSecs  As UInteger = sb->DirSectorCount
    If srcDirSecs > dstDirSecs Then srcDirSecs = dstDirSecs

    ' Load source directory table into DirCopy
    For s As UInteger = 0 To srcDirSecs - 1
        hxp_syscall3(SYS_DISK_READ_SEC, &hFF, rdStartLba + srcDirStart + s, Cast(UInteger, @DirCopy(s * 512)))
    Next

    ' Relocate each file payload from RAM-disk to C:
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirCopy(0))
    Dim maxEnt As Integer = CInt(srcDirSecs) * 8
    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].SectorCount > 0 Then
            Dim srcRel As UInteger = entries[i].StartSector
            Dim cnt As UInteger = entries[i].SectorCount
            entries[i].StartSector = dstNextFree
            For k As UInteger = 0 To cnt - 1
                hxp_syscall3(SYS_DISK_READ_SEC, &hFF, rdStartLba + srcRel + k, Cast(UInteger, @SecBuf(0)))
                hxp_syscall3(SYS_DISK_WRITE_SEC, 0, dstStartLba + dstNextFree + k, Cast(UInteger, @SecBuf(0)))
            Next
            dstNextFree += cnt
        End If
    Next

    WriteFloorMetadata(fid, dstStartLba, dstTotalSecs, dstDirSecs, dstNextFree, fName)
End Sub


Function NamesEqual32(ByVal a As UByte Ptr, ByVal b As UByte Ptr) As Integer
    For i As Integer = 0 To 31
        If a[i] <> b[i] Then Return 0
        If a[i] = 0 Then Return 1
    Next
    Return 1
End Function

Sub InstallDisk2Apps(ByVal dstStartLba As UInteger, ByVal dstTotalSecs As UInteger)
    PrintStr(@!"\nOptional: Disk 2 contains graphical & media apps (CALC, CANVAS, DAVENPORT, PLAY).\n")
    PrintStr(@"Insert Disk 2 (home-disk2-utility.img) into A: and press [Y] to install, or [N] to finish: ")
    Dim k As UByte = WaitKey()
    PrintStr(@!"\n")
    If k <> 89 And k <> 121 Then Exit Sub

    ' Verify Disk 2 (HOUSEFS1 + APPS_D2) with retry loop if Disk 1 is still in A:
    Do
        PrintStr(@!"Reading Disk 2 from A:...\n")
        If hxp_syscall3(SYS_DISK_READ_SEC, &hFE, 0, Cast(UInteger, @SecBuf(0))) = 0 Then
            Dim d2sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SecBuf(0))
            If d2sb->Magic(0) = 72 And d2sb->Magic(1) = 79 And d2sb->Magic(2) = 85 And d2sb->Magic(3) = 83 _
               And d2sb->FloorName(0) = 65 And d2sb->FloorName(1) = 80 And d2sb->FloorName(2) = 80 And d2sb->FloorName(3) = 83 Then
                Exit Do
            End If
        End If
        PrintStr(@"Disk 2 (APPS_D2) not detected in A:. Swap floppies and press [Y] to retry, or [N] to skip: ")
        k = WaitKey()
        PrintStr(@!"\n")
        If k <> 89 And k <> 121 Then Exit Sub
    Loop

    Dim d2sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SecBuf(0))
    Dim d2DirStart As UInteger = d2sb->DirStartSector
    Dim d2DirSecs  As UInteger = d2sb->DirSectorCount
    If d2DirSecs > 8 Then d2DirSecs = 8

    ' Read Disk 2 directory into D2Dir
    ZeroBufBytes(@D2Dir(0), 4096)
    For s As UInteger = 0 To d2DirSecs - 1
        If hxp_syscall3(SYS_DISK_READ_SEC, &hFE, d2DirStart + s, Cast(UInteger, @D2Dir(s * 512))) <> 0 Then
            PrintStr(@!"Error reading Disk 2 directory. Skipping Disk 2.\n")
            Exit Sub
        End If
    Next

    ' Reload C: Basement Floor superblock & directory so we can append Disk 2 apps
    If hxp_syscall3(SYS_DISK_READ_SEC, 0, dstStartLba, Cast(UInteger, @SecBuf(0))) <> 0 Then
        PrintStr(@!"Error reading C: Basement superblock.\n")
        Exit Sub
    End If
    Dim csb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SecBuf(0))
    Dim dstDirSecs  As UInteger = csb->DirSectorCount
    Dim dstNextFree As UInteger = csb->NextFreeSector
    If dstDirSecs > 32 Then dstDirSecs = 32

    ZeroBufBytes(@DirCopy(0), dstDirSecs * 512)
    For s As UInteger = 0 To dstDirSecs - 1
        hxp_syscall3(SYS_DISK_READ_SEC, 0, dstStartLba + 1 + s, Cast(UInteger, @DirCopy(s * 512)))
    Next

    Dim srcEnt As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @D2Dir(0))
    Dim dstEnt As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirCopy(0))
    Dim maxSrc As Integer = CInt(d2DirSecs) * 8
    Dim maxDst As Integer = CInt(dstDirSecs) * 8
    Dim installedCnt As UInteger = 0

    For i As Integer = 0 To maxSrc - 1
        If (srcEnt[i].Flags And HFS_FLAG_IN_USE) <> 0 And srcEnt[i].SectorCount > 0 Then
            ' Find matching name or first free slot in C: Basement directory
            Dim slotIdx As Integer = -1
            For j As Integer = 0 To maxDst - 1
                If (dstEnt[j].Flags And HFS_FLAG_IN_USE) <> 0 Then
                    If dstEnt[j].RoomId = srcEnt[i].RoomId And NamesEqual32(@dstEnt[j].NameBuf(0), @srcEnt[i].NameBuf(0)) <> 0 Then
                        slotIdx = j
                        Exit For
                    End If
                ElseIf slotIdx < 0 Then
                    slotIdx = j
                End If
            Next
            If slotIdx < 0 Or (dstNextFree + srcEnt[i].SectorCount) > dstTotalSecs Then
                PrintStr(@!"Warning: Basement full, stopping Disk 2 install.\n")
                Exit For
            End If

            PrintStr(@"  Installing UTILITY:")
            PrintStr(Cast(ZString Ptr, @srcEnt[i].NameBuf(0)))
            PrintStr(@!"...\n")

            Dim srcRel As UInteger = srcEnt[i].StartSector
            Dim cnt    As UInteger = srcEnt[i].SectorCount
            Dim okRead As Integer = 1
            For secIdx As UInteger = 0 To cnt - 1
                If hxp_syscall3(SYS_DISK_READ_SEC, &hFE, srcRel + secIdx, Cast(UInteger, @SecBuf(0))) <> 0 Then
                    okRead = 0
                    Exit For
                End If
                hxp_syscall3(SYS_DISK_WRITE_SEC, 0, dstStartLba + dstNextFree + secIdx, Cast(UInteger, @SecBuf(0)))
            Next

            If okRead <> 0 Then
                dstEnt[slotIdx] = srcEnt[i]
                dstEnt[slotIdx].StartSector = dstNextFree
                dstNextFree += cnt
                installedCnt += 1
            Else
                PrintStr(@!"  [ERROR] Read error on A:, skipped file.\n")
            End If
        End If
    Next

    WriteFloorMetadata(0, dstStartLba, dstTotalSecs, dstDirSecs, dstNextFree, @"BASEMENT")
    PrintStr(@"Disk 2 complete! Installed ")
    PrintUInt(installedCnt)
    PrintStr(@!" graphical/media apps to UTILITY:.\n")
End Sub

Sub hxp_main cdecl Alias "hxp_main" ()
    hxp_syscall3(SYS_CLEAR, 0, 0, 0)
    PrintStr(@!"=== HOME UTILITY:INSTALL.HXP (Complete Floppy-to-HDD Installer) ===\n")

    Dim dInfo As HxpDriveInfo
    If hxp_syscall3(SYS_DISK_INFO, 0, Cast(UInteger, @dInfo), 0) <> 0 Or dInfo.Present = 0 Then
        PrintStr(@!"Error: Primary IDE Master (C:) not detected. Press any key.\n")
        WaitKey()
        hxp_syscall3(SYS_EXIT, 0, 0, 0)
    End If

    If hxp_syscall3(SYS_DISK_READ_SEC, &hFF, 0, Cast(UInteger, @SecBuf(0))) <> 0 Then
        PrintStr(@!"Error: INSTALL must be run after booting from the 1.44 MB Floppy.\n")
        PrintStr(@!"Press any key to exit.\n")
        WaitKey()
        hxp_syscall3(SYS_EXIT, 0, 0, 0)
    End If

    PrintStr(@"Target Drive C: ")
    PrintUInt(dInfo.TotalSectors \ 2)
    PrintStr(@!" KB | Ready to install Home bootloader, kernel & all 4 Floors.\n")
    PrintStr(@"Press [Y] to erase C: and install Home, or any other key to cancel: ")
    Dim k As UByte = WaitKey()
    PrintStr(@!"\n")
    If k <> 89 And k <> 121 Then
        PrintStr(@!"Installation cancelled.\n")
        hxp_syscall3(SYS_EXIT, 0, 0, 0)
    End If

    Dim usable As UInteger = dInfo.TotalSectors - 2048
    Dim f0Secs As UInteger = usable \ 12
    If f0Secs > 8388608 Then f0Secs = 8388608
    Dim f3Secs As UInteger = usable \ 12
    If f3Secs > 524288 Then f3Secs = 524288
    Dim f2Secs As UInteger = usable \ 6
    Dim f1Secs As UInteger = usable - f0Secs - f2Secs - f3Secs

    Dim lba0 As UInteger = 2048
    Dim lba1 As UInteger = lba0 + f0Secs
    Dim lba2 As UInteger = lba1 + f1Secs
    Dim lba3 As UInteger = lba2 + f2Secs

    PrintStr(@!"[1/5] Writing Stage 1 MBR & Partition Table...\n")
    hxp_syscall3(SYS_DISK_READ_SEC, &hFF, 0, Cast(UInteger, @SecBuf(0)))
    Dim parts As MbrPartEntry Ptr = Cast(MbrPartEntry Ptr, @SecBuf(446))
    Dim pLbas(0 To 3)  As UInteger = { lba0, lba1, lba2, lba3 }
    Dim pSecs(0 To 3)  As UInteger = { f0Secs, f1Secs, f2Secs, f3Secs }
    Dim pTypes(0 To 3) As UByte    = { &h48, &h49, &h4A, &h4B }
    For p As Integer = 0 To 3
        parts[p].BootFlag    = IIf(p = 0, &h80, &h00)
        parts[p].ChsStart0   = &hFE : parts[p].ChsStart1 = &hFF : parts[p].ChsStart2 = &hFF
        parts[p].PartType    = pTypes(p)
        parts[p].ChsEnd0     = &hFE : parts[p].ChsEnd1 = &hFF : parts[p].ChsEnd2 = &hFF
        parts[p].StartLba    = pLbas(p)
        parts[p].SectorCount = pSecs(p)
    Next
    SecBuf(510) = &h55
    SecBuf(511) = &hAA
    If hxp_syscall3(SYS_DISK_WRITE_SEC, 0, 0, Cast(UInteger, @SecBuf(0))) <> 0 Then
        PrintStr(@!"ERROR: Disk write failed on Sector 0! Press any key.\n")
        WaitKey()
        hxp_syscall3(SYS_EXIT, 1, 0, 0)
    End If

    PrintStr(@!"[2/5] Copying Stage 2 & Kernel (LBA 1..392)...\n")
    For lba As UInteger = 1 To 392
        hxp_syscall3(SYS_DISK_READ_SEC, &hFF, lba, Cast(UInteger, @SecBuf(0)))
        hxp_syscall3(SYS_DISK_WRITE_SEC, 0, lba, Cast(UInteger, @SecBuf(0)))
    Next

    PrintStr(@!"[3/5] Installing Basement Floor (UTILITY: apps)...\n")
    InstallFloorFromRamdisk(0, FLOPPY_F0_LBA, lba0, f0Secs, @"BASEMENT")

    PrintStr(@!"[4/5] Installing Living Floor (DRAWER: drivers/docs & SHELF: scripts)...\n")
    InstallFloorFromRamdisk(1, FLOPPY_F1_LBA, lba1, f1Secs, @"LIVING")

    PrintStr(@!"[5/5] Formatting Attic & External Floors...\n")
    FormatEmptyFloor(2, lba2, f2Secs, @"ATTIC")
    FormatEmptyFloor(3, lba3, f3Secs, @"EXTERNAL")

    InstallDisk2Apps(lba0, f0Secs)

    Dim mounted As UInteger = hxp_syscall3(SYS_REMOUNT_HFS, 0, 0, 0)
    PrintStr(@"Installation complete! Mounted ")
    PrintUInt(mounted)
    PrintStr(@!"/4 HouseFS v1.1 Floors on C:.\n")
    PrintStr(@!"You can now eject the floppy and boot directly from C:. Press any key.\n")
    WaitKey()
    hxp_syscall3(SYS_EXIT, 0, 0, 0)
End Sub
