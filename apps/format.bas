' ============================================================================
' UTILITY:FORMAT.HXP - Ring 3 Tiered HouseFS v1.1 Disk Formatter (Milestone 7)
' Formats an IDE drive (C:/D:/E:/F:) into 4 Enforced HouseFS v1.1 Floors:
'   - Floor 1 (0x48 BASEMENT): ~8%  (capped at 4 GB)
'   - Floor 2 (0x49 LIVING)  : ~67% (remainder)
'   - Floor 3 (0x4A ATTIC)   : ~17%
'   - Floor 4 (0x4B EXTERNAL): ~8%  (capped at 256 MB)
' ============================================================================

#define SYS_EXIT           0
#define SYS_PRINT          1
#define SYS_PRINT_UINT     2
#define SYS_CLEAR          3
#define SYS_GET_KEY        5
#define SYS_YIELD          6
#define SYS_GET_ARGS       12
#define SYS_DISK_INFO      18
#define SYS_DISK_WRITE_SEC 19
#define SYS_DISK_READ_SEC  20
#define SYS_REMOUNT_HFS    21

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

Dim Shared SecBuf(0 To 511) As UByte
Dim Shared ZeroBuf(0 To 511) As UByte
Dim Shared ArgsBuf(0 To 79) As UByte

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

Function Fnv1a32Zeros(ByVal length As UInteger) As UInteger
    Dim h As UInteger = &h811C9DC5
    For i As UInteger = 0 To length - 1
        h = h * &h01000193
    Next
    Return h
End Function

Sub Zero512(ByVal buf As UByte Ptr)
    For i As Integer = 0 To 511
        buf[i] = 0
    Next
End Sub

Sub FormatFloor(ByVal slot As Integer, ByVal fid As UByte, ByVal startLba As UInteger, ByVal totalSecs As UInteger, ByVal fName As ZString Ptr)
    Dim dirSecs As UInteger = 8
    If totalSecs >= 524288 Then
        dirSecs = 32
    ElseIf totalSecs >= 65536 Then
        dirSecs = 16
    End If

    Dim bmpStart As UInteger = 1 + dirSecs
    Dim bmpSecs  As UInteger = (totalSecs + 4095) \ 4096
    Dim dataStart As UInteger = bmpStart + bmpSecs

    ' 1. Zero Directory Table
    For s As UInteger = 0 To dirSecs - 1
        hxp_syscall3(SYS_DISK_WRITE_SEC, CUInt(slot), startLba + 1 + s, Cast(UInteger, @ZeroBuf(0)))
    Next

    ' 2. Write Free-Sector Bitmap (mark metadata 0..dataStart-1 & trailing bits used)
    For bs As UInteger = 0 To bmpSecs - 1
        Zero512(@SecBuf(0))
        Dim baseSec As UInteger = bs * 4096
        For bitIdx As UInteger = 0 To 4095
            Dim sNum As UInteger = baseSec + bitIdx
            If sNum < dataStart Or sNum >= totalSecs Then
                SecBuf(bitIdx Shr 3) = SecBuf(bitIdx Shr 3) Or (CUByte(1) Shl (bitIdx And 7))
            End If
        Next
        hxp_syscall3(SYS_DISK_WRITE_SEC, CUInt(slot), startLba + bmpStart + bs, Cast(UInteger, @SecBuf(0)))
    Next

    ' 3. Write HouseFS v1.1 Superblock with FNV-1a CRCs
    Zero512(@SecBuf(0))
    Dim sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SecBuf(0))
    sb->Magic(0) = 72 : sb->Magic(1) = 79 : sb->Magic(2) = 85 : sb->Magic(3) = 83
    sb->Magic(4) = 69 : sb->Magic(5) = 70 : sb->Magic(6) = 83 : sb->Magic(7) = 49
    sb->Version           = 2
    sb->FloorId           = fid
    sb->FloorFlags        = 0
    sb->TotalSectors      = totalSecs
    sb->DirStartSector    = 1
    sb->DirSectorCount    = dirSecs
    sb->DataStartSector   = dataStart
    sb->NextFreeSector    = dataStart
    sb->BitmapStartSector = bmpStart
    sb->BitmapSectorCount = bmpSecs
    sb->DirChecksum       = Fnv1a32Zeros(dirSecs * 512)

    Dim np As UByte Ptr = Cast(UByte Ptr, fName)
    Dim k As Integer = 0
    While k < 15 And np[k] <> 0
        sb->FloorName(k) = np[k]
        k += 1
    Wend
    sb->SbChecksum = Fnv1a32(@SecBuf(0), 60)

    hxp_syscall3(SYS_DISK_WRITE_SEC, CUInt(slot), startLba, Cast(UInteger, @SecBuf(0)))
End Sub

Sub hxp_main cdecl Alias "hxp_main" ()
    hxp_syscall3(SYS_CLEAR, 0, 0, 0)
    PrintStr(@!"=== HOME UTILITY:FORMAT.HXP (HouseFS v1.1 Tiered Formatter) ===\n")

    Dim targetSlot As Integer = 0
    Dim aLen As UInteger = hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, @ArgsBuf(0)), 80, 0)
    If aLen > 0 And aLen <> &hFFFFFFFF Then
        Dim ch As UByte = ArgsBuf(0)
        If ch >= 97 And ch <= 122 Then ch -= 32
        If ch >= 67 And ch <= 70 Then targetSlot = CInt(ch - 67)
    End If

    Dim dInfo As HxpDriveInfo
    If hxp_syscall3(SYS_DISK_INFO, CUInt(targetSlot), Cast(UInteger, @dInfo), 0) <> 0 Or dInfo.Present = 0 Then
        PrintStr(@!"Target IDE drive not detected. Press any key to exit.\n")
        WaitKey()
        hxp_syscall3(SYS_EXIT, 0, 0, 0)
    End If

    PrintStr(@"Target Drive: ")
    Dim lStr(0 To 2) As UByte
    lStr(0) = CUByte(dInfo.Letter) : lStr(1) = 58 : lStr(2) = 0
    PrintStr(Cast(ZString Ptr, @lStr(0)))
    PrintStr(@" | Capacity: ")
    PrintUInt(dInfo.TotalSectors \ 2)
    PrintStr(@" KB (" )
    PrintUInt(dInfo.TotalSectors)
    PrintStr(@!" sectors)\n")

    If dInfo.TotalSectors < 4096 Then
        PrintStr(@!"Drive too small (< 2 MB). Press any key to exit.\n")
        WaitKey()
        hxp_syscall3(SYS_EXIT, 0, 0, 0)
    End If

    ' Tiered 4-Floor sizing (start at LBA 2048; cap Basement at 4 GB, External at 256 MB)
    Dim usable As UInteger = dInfo.TotalSectors - 2048
    Dim f0Secs As UInteger = usable \ 12
    If f0Secs > 8388608 Then f0Secs = 8388608
    Dim f3Secs As UInteger = usable \ 12
    If f3Secs > 524288 Then f3Secs = 524288
    Dim f2Secs As UInteger = usable \ 6
    Dim f1Secs As UInteger = usable - f0Secs - f2Secs - f3Secs

    PrintStr(@!"WARNING: All data on this drive will be ERASED!\n")
    PrintStr(@"Press [Y] to format 4 HouseFS v1.1 Floors, or any other key to cancel: ")
    Dim k As UByte = WaitKey()
    PrintStr(@!"\n")
    If k <> 89 And k <> 121 Then
        PrintStr(@!"Cancelled.\n")
        hxp_syscall3(SYS_EXIT, 0, 0, 0)
    End If

    ' Preserve existing MBR boot code (bytes 0..445) if present, write 4 Floor entries
    Zero512(@SecBuf(0))
    hxp_syscall3(SYS_DISK_READ_SEC, CUInt(targetSlot), 0, Cast(UInteger, @SecBuf(0)))

    Dim lba0 As UInteger = 2048
    Dim lba1 As UInteger = lba0 + f0Secs
    Dim lba2 As UInteger = lba1 + f1Secs
    Dim lba3 As UInteger = lba2 + f2Secs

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
    If hxp_syscall3(SYS_DISK_WRITE_SEC, CUInt(targetSlot), 0, Cast(UInteger, @SecBuf(0))) <> 0 Then
        PrintStr(@!"ERROR: Disk write failed on Sector 0! Press any key.\n")
        WaitKey()
        hxp_syscall3(SYS_EXIT, 1, 0, 0)
    End If

    PrintStr(@!"Formatting Floor 1 (BASEMENT)...\n")
    FormatFloor(targetSlot, 0, lba0, f0Secs, @"BASEMENT")
    PrintStr(@!"Formatting Floor 2 (LIVING)...\n")
    FormatFloor(targetSlot, 1, lba1, f1Secs, @"LIVING")
    PrintStr(@!"Formatting Floor 3 (ATTIC)...\n")
    FormatFloor(targetSlot, 2, lba2, f2Secs, @"ATTIC")
    PrintStr(@!"Formatting Floor 4 (EXTERNAL)...\n")
    FormatFloor(targetSlot, 3, lba3, f3Secs, @"EXTERNAL")

    If targetSlot = 0 Then hxp_syscall3(SYS_REMOUNT_HFS, 0, 0, 0)

    PrintStr(@!"Format complete! Press any key to return to Main>.\n")
    WaitKey()
    hxp_syscall3(SYS_EXIT, 0, 0, 0)
End Sub
