' ============================================================================
' UTILITY:PACK.HXP - Home Attic Archiver & Compressor (HPAK v1)
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Usage:
'   PACK ADD <ROOM:|ROOM:FILE> <ATTIC:NAME.PAK>
'   PACK LIST <ATTIC:NAME.PAK>
'   PACK UNPACK <ATTIC:NAME.PAK> <DST_ROOM:>
' ============================================================================

#define HFS_MAX_BYTES    16384
#define MAX_PAK_FILES    48
#define NUM_ROOMS        8

' INT 0x80 Syscall Numbers
#define SYS_EXIT         0
#define SYS_PRINT        1
#define SYS_PRINT_UINT   2
#define SYS_GET_KEY      5
#define SYS_YIELD        6
#define SYS_READ_FILE    7
#define SYS_WRITE_FILE   8
#define SYS_LIST_ROOM    11
#define SYS_GET_ARGS     12

#define COMP_RAW         0
#define COMP_RLE         1

Declare Function hxp_syscall3 cdecl Alias "hxp_syscall3" ( _
    ByVal num As UInteger, _
    ByVal a1 As UInteger, _
    ByVal a2 As UInteger, _
    ByVal a3 As UInteger _
) As Integer

Type HxpDirEntry Field = 1
    NameBuf(0 To 31) As UByte
    ByteSize         As UInteger
    Flags            As UInteger
End Type

Type HpakHeader Field = 1
    Magic(0 To 3)  As UByte     ' "HPAK"
    Version        As UShort    ' 1
    Flags          As UShort    ' 0
    FileCount      As UInteger
    TotalOrigBytes As UInteger
End Type

Type HpakEntry Field = 1
    NameBuf(0 To 31) As UByte
    OrigSize         As UInteger
    PackedSize       As UInteger
    Checksum         As UInteger
    CompMethod       As UByte
    Pad(0 To 2)      As UByte
End Type

' ============================================================================
' Static Buffers (.bss — 0 bytes on disk)
' ============================================================================
Dim Shared ArgBuf(0 To 79) As UByte
Dim Shared Tok0(0 To 15) As UByte
Dim Shared Tok1(0 To 47) As UByte
Dim Shared Tok2(0 To 47) As UByte
Dim Shared PathBuf(0 To 63) As UByte
Dim Shared PakPath(0 To 63) As UByte

Dim Shared PakBuf(0 To HFS_MAX_BYTES - 1) As UByte
Dim Shared FileBuf(0 To HFS_MAX_BYTES - 1) As UByte
Dim Shared CompBuf(0 To HFS_MAX_BYTES - 1) As UByte
Dim Shared DirList(0 To MAX_PAK_FILES - 1) As HxpDirEntry

' ============================================================================
' INT 0x80 Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Sub SysPrint(ByVal s As ZString Ptr)
    hxp_syscall3(SYS_PRINT, Cast(UInteger, s), 0, 0)
End Sub

Sub SysPrintUInt(ByVal n As UInteger)
    hxp_syscall3(SYS_PRINT_UINT, n, 0, 0)
End Sub

Function SysGetKey() As UByte
    Return CUByte(hxp_syscall3(SYS_GET_KEY, 0, 0, 0) And &hFF)
End Function

Sub SysYield()
    hxp_syscall3(SYS_YIELD, 0, 0, 0)
End Sub

Function SysReadFile(ByVal p As UByte Ptr, ByVal dst As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_READ_FILE, Cast(UInteger, p), Cast(UInteger, dst), maxLen)
End Function

Function SysWriteFile(ByVal p As UByte Ptr, ByVal src As UByte Ptr, ByVal byteLen As UInteger) As Integer
    Return hxp_syscall3(SYS_WRITE_FILE, Cast(UInteger, p), Cast(UInteger, src), byteLen)
End Function

Function SysListRoom(ByVal rId As Integer, ByVal idx As UInteger, ByVal outPtr As HxpDirEntry Ptr) As Integer
    Return hxp_syscall3(SYS_LIST_ROOM, CUInt(rId), idx, Cast(UInteger, outPtr))
End Function

Function SysGetArgs(ByVal dst As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, dst), maxLen, 0)
End Function

' ============================================================================
' Freestanding Helpers
' ============================================================================
Function CharUpper(ByVal ch As UByte) As UByte
    If ch >= 97 And ch <= 122 Then Return ch - 32
    Return ch
End Function

Function StrEqualsI(ByVal a As UByte Ptr, ByVal b As ZString Ptr) As Integer
    Dim bp As UByte Ptr = Cast(UByte Ptr, b)
    Dim i As Integer = 0
    While True
        Dim ca As UByte = CharUpper(a[i])
        Dim cb As UByte = CharUpper(bp[i])
        If ca <> cb Then Return 0
        If ca = 0 Then Return 1
        i += 1
    Wend
    Return 0
End Function

Sub MemCopy(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal n As Integer)
    For i As Integer = 0 To n - 1
        dst[i] = src[i]
    Next
End Sub

Function Fnv1a32(ByVal buf As UByte Ptr, ByVal length As Integer) As UInteger
    Dim h As UInteger = &h811C9DC5
    For i As Integer = 0 To length - 1
        h = (h Xor CUInt(buf[i])) * &h01000193
    Next
    Return h
End Function

Function RoomName(ByVal rId As Integer) As ZString Ptr
    If rId = 0 Then Return @"UTILITY:"
    If rId = 1 Then Return @"BASEMENT:"
    If rId = 2 Then Return @"SHELF:"
    If rId = 3 Then Return @"DRAWER:"
    If rId = 4 Then Return @"MEDIA:"
    If rId = 5 Then Return @"ATTIC:"
    If rId = 6 Then Return @"ENTRY:"
    If rId = 7 Then Return @"GARAGE:"
    Return @"UNKNOWN:"
End Function

Function RoomNameToId(ByVal s As UByte Ptr) As Integer
    If StrEqualsI(s, @"UTILITY")  <> 0 Then Return 0
    If StrEqualsI(s, @"BASEMENT") <> 0 Then Return 1
    If StrEqualsI(s, @"SHELF")    <> 0 Then Return 2
    If StrEqualsI(s, @"DRAWER")   <> 0 Then Return 3
    If StrEqualsI(s, @"MEDIA")    <> 0 Then Return 4
    If StrEqualsI(s, @"ATTIC")    <> 0 Then Return 5
    If StrEqualsI(s, @"ENTRY")    <> 0 Then Return 6
    If StrEqualsI(s, @"GARAGE")   <> 0 Then Return 7
    Return -1
End Function

' Parse "ROOM:FILE", "ROOM:", or bare "ROOM"
Function ParseRoomSpec(ByVal s As UByte Ptr, ByRef outRoom As Integer, ByVal outFile As UByte Ptr) As Integer
    Dim rTok(0 To 15) As UByte
    Dim colonIdx As Integer = -1
    Dim i As Integer = 0
    While s[i] <> 0
        If s[i] = 58 Then
            colonIdx = i
            Exit While
        End If
        If i < 15 Then rTok(i) = CharUpper(s[i])
        i += 1
    Wend

    If colonIdx < 0 Then
        rTok(i) = 0
        outRoom = RoomNameToId(@rTok(0))
        outFile[0] = 0
        If outRoom >= 0 Then Return 1
        Return 0
    End If

    If colonIdx = 0 Or colonIdx > 15 Then Return 0
    rTok(colonIdx) = 0
    outRoom = RoomNameToId(@rTok(0))
    If outRoom < 0 Then Return 0

    Dim k As Integer = 0
    Dim src As Integer = colonIdx + 1
    While s[src] <> 0 And k < 31
        outFile[k] = CharUpper(s[src])
        k += 1
        src += 1
    Wend
    outFile[k] = 0
    Return 1
End Function

Sub BuildFullPath(ByVal dst As UByte Ptr, ByVal rId As Integer, ByVal fName As UByte Ptr)
    Dim rn As UByte Ptr = Cast(UByte Ptr, RoomName(rId))
    Dim idx As Integer = 0
    While rn[idx] <> 0 And idx < 15
        dst[idx] = rn[idx]
        idx += 1
    Wend
    Dim k As Integer = 0
    While fName[k] <> 0 And idx < 62
        dst[idx] = CharUpper(fName[k])
        idx += 1
        k += 1
    Wend
    dst[idx] = 0
End Sub

' Normalize archive path: if no colon, default to ATTIC:<NAME>
Sub NormalizePakPath(ByVal rawTok As UByte Ptr, ByVal outBuf As UByte Ptr)
    Dim hasColon As Integer = 0
    Dim i As Integer = 0
    While rawTok[i] <> 0
        If rawTok[i] = 58 Then hasColon = 1
        i += 1
    Wend
    If hasColon <> 0 Then
        Dim k As Integer = 0
        While rawTok[k] <> 0 And k < 62
            outBuf[k] = CharUpper(rawTok[k])
            k += 1
        Wend
        outBuf[k] = 0
    Else
        BuildFullPath(outBuf, 5, rawTok) ' Room 5 = ATTIC:
    End If
End Sub

Sub ParseTokens()
    Tok0(0) = 0 : Tok1(0) = 0 : Tok2(0) = 0
    Dim i As Integer = 0
    Dim t As Integer = 0
    While ArgBuf(i) <> 0 And t < 3
        While ArgBuf(i) = 32 Or ArgBuf(i) = 9
            i += 1
        Wend
        If ArgBuf(i) = 0 Then Exit While
        Dim k As Integer = 0
        While ArgBuf(i) <> 0 And ArgBuf(i) <> 32 And ArgBuf(i) <> 9
            If t = 0 And k < 15 Then Tok0(k) = ArgBuf(i) : k += 1
            If t = 1 And k < 47 Then Tok1(k) = ArgBuf(i) : k += 1
            If t = 2 And k < 47 Then Tok2(k) = ArgBuf(i) : k += 1
            i += 1
        Wend
        If t = 0 Then Tok0(k) = 0
        If t = 1 Then Tok1(k) = 0
        If t = 2 Then Tok2(k) = 0
        t += 1
    Wend
End Sub

' ============================================================================
' PackBits-Style RLE Compressor & Decompressor
' Control byte b:
'   0..127   -> copy next (b + 1) literal bytes
'   128..255 -> repeat next 1 byte (257 - b) times (2..129 repeats)
' ============================================================================
Function RleCompress(ByVal src As UByte Ptr, ByVal srcLen As Integer, ByVal dst As UByte Ptr, ByVal dstMax As Integer) As Integer
    Dim inPos As Integer = 0
    Dim outPos As Integer = 0

    While inPos < srcLen
        ' Check for run of >= 3 identical bytes
        Dim runLen As Integer = 1
        While (inPos + runLen) < srcLen And runLen < 129
            If src[inPos + runLen] <> src[inPos] Then Exit While
            runLen += 1
        Wend

        If runLen >= 3 Then
            If outPos + 2 > dstMax Then Return -1
            dst[outPos] = CUByte(257 - runLen)
            dst[outPos + 1] = src[inPos]
            outPos += 2
            inPos += runLen
        Else
            ' Gather literal run up to 128 bytes, stopping before a run of >= 3
            Dim litStart As Integer = inPos
            Dim litLen As Integer = 0
            While inPos < srcLen And litLen < 128
                If (inPos + 2) < srcLen And src[inPos] = src[inPos + 1] And src[inPos] = src[inPos + 2] Then
                    Exit While
                End If
                inPos += 1
                litLen += 1
            Wend
            If outPos + 1 + litLen > dstMax Then Return -1
            dst[outPos] = CUByte(litLen - 1)
            outPos += 1
            For k As Integer = 0 To litLen - 1
                dst[outPos] = src[litStart + k]
                outPos += 1
            Next
        End If
    Wend
    Return outPos
End Function

Function RleDecompress(ByVal src As UByte Ptr, ByVal srcLen As Integer, ByVal dst As UByte Ptr, ByVal dstMax As Integer) As Integer
    Dim inPos As Integer = 0
    Dim outPos As Integer = 0

    While inPos < srcLen
        Dim ctrl As Integer = CInt(src[inPos])
        inPos += 1
        If ctrl <= 127 Then
            Dim count As Integer = ctrl + 1
            If inPos + count > srcLen Or outPos + count > dstMax Then Return -1
            For k As Integer = 0 To count - 1
                dst[outPos] = src[inPos]
                outPos += 1
                inPos += 1
            Next
        Else
            Dim count As Integer = 257 - ctrl
            If inPos >= srcLen Or outPos + count > dstMax Then Return -1
            Dim valByte As UByte = src[inPos]
            inPos += 1
            For k As Integer = 0 To count - 1
                dst[outPos] = valByte
                outPos += 1
            Next
        End If
    Wend
    Return outPos
End Function

' ============================================================================
' Commands: ADD, LIST, UNPACK
' ============================================================================
Sub CmdAdd()
    If Tok1(0) = 0 Or Tok2(0) = 0 Then
        SysPrint(@!"Usage: PACK ADD <ROOM:|ROOM:FILE> <ATTIC:NAME.PAK>\n")
        Exit Sub
    End If

    Dim srcRoom As Integer = -1
    Dim singleFile(0 To 31) As UByte
    If ParseRoomSpec(@Tok1(0), srcRoom, @singleFile(0)) = 0 Then
        SysPrint(@!"Error: Invalid source Room or file.\n")
        Exit Sub
    End If

    NormalizePakPath(@Tok2(0), @PakPath(0))

    ' Gather file list (either single file or entire Room)
    Dim fileCount As Integer = 0
    If singleFile(0) <> 0 Then
        MemCopy(@DirList(0).NameBuf(0), @singleFile(0), 32)
        fileCount = 1
    Else
        Dim idx As UInteger = 0
        While fileCount < MAX_PAK_FILES
            If SysListRoom(srcRoom, idx, @DirList(fileCount)) <= 0 Then Exit While
            fileCount += 1
            idx += 1
        Wend
    End If

    If fileCount = 0 Then
        SysPrint(@!"Nothing to archive (Room is empty).\n")
        Exit Sub
    End If

    Dim outPos As Integer = SizeOf(HpakHeader)
    Dim packedFiles As UInteger = 0
    Dim totalOrig As UInteger = 0

    SysPrint(@"Packing into ")
    SysPrint(Cast(ZString Ptr, @PakPath(0)))
    SysPrint(@!":\n")

    For i As Integer = 0 To fileCount - 1
        BuildFullPath(@PathBuf(0), srcRoom, @DirList(i).NameBuf(0))
        Dim nRead As Integer = SysReadFile(@PathBuf(0), @FileBuf(0), HFS_MAX_BYTES)
        If nRead < 0 Then
            SysPrint(@"  [SKIP] Could not read ")
            SysPrint(Cast(ZString Ptr, @PathBuf(0)))
            SysPrint(@!"\n")
            Continue For
        End If

        Dim crc As UInteger = Fnv1a32(@FileBuf(0), nRead)
        Dim compLen As Integer = RleCompress(@FileBuf(0), nRead, @CompBuf(0), HFS_MAX_BYTES)
        Dim method As UByte = COMP_RAW
        Dim useLen As Integer = nRead
        Dim srcPtr As UByte Ptr = @FileBuf(0)

        If compLen >= 0 And compLen < nRead Then
            method = COMP_RLE
            useLen = compLen
            srcPtr = @CompBuf(0)
        End If

        If outPos + SizeOf(HpakEntry) + useLen > HFS_MAX_BYTES Then
            SysPrint(@"  [STOP] Archive reached 16 KB HouseFS file limit.\n")
            Exit For
        End If

        Dim ent As HpakEntry Ptr = Cast(HpakEntry Ptr, @PakBuf(outPos))
        For z As Integer = 0 To 31 : ent->NameBuf(z) = 0 : Next
        MemCopy(@ent->NameBuf(0), @DirList(i).NameBuf(0), 31)
        ent->OrigSize   = CUInt(nRead)
        ent->PackedSize = CUInt(useLen)
        ent->Checksum   = crc
        ent->CompMethod = method
        ent->Pad(0) = 0 : ent->Pad(1) = 0 : ent->Pad(2) = 0
        outPos += SizeOf(HpakEntry)

        If useLen > 0 Then
            MemCopy(@PakBuf(outPos), srcPtr, useLen)
            outPos += useLen
        End If

        packedFiles += 1
        totalOrig += CUInt(nRead)

        SysPrint(@"  + ")
        SysPrint(Cast(ZString Ptr, @ent->NameBuf(0)))
        SysPrint(@"  (")
        SysPrintUInt(CUInt(nRead))
        SysPrint(@" B -> ")
        SysPrintUInt(CUInt(useLen))
        If method = COMP_RLE Then
            SysPrint(@!" B, RLE)\n")
        Else
            SysPrint(@!" B, RAW)\n")
        End If
    Next

    If packedFiles = 0 Then
        SysPrint(@!"No files were packed.\n")
        Exit Sub
    End If

    Dim hdr As HpakHeader Ptr = Cast(HpakHeader Ptr, @PakBuf(0))
    hdr->Magic(0) = 72 : hdr->Magic(1) = 80 : hdr->Magic(2) = 65 : hdr->Magic(3) = 75 ' "HPAK"
    hdr->Version        = 1
    hdr->Flags          = 0
    hdr->FileCount      = packedFiles
    hdr->TotalOrigBytes = totalOrig

    Dim written As Integer = SysWriteFile(@PakPath(0), @PakBuf(0), CUInt(outPos))
    If written < 0 Then
        SysPrint(@!"Error: Failed writing archive (Read-Only Room or Floor full).\n")
    Else
        SysPrint(@"Archived ")
        SysPrintUInt(packedFiles)
        SysPrint(@" file(s): ")
        SysPrintUInt(totalOrig)
        SysPrint(@" B -> ")
        SysPrintUInt(CUInt(outPos))
        SysPrint(@!" B.\n")
    End If
End Sub

Sub CmdList()
    If Tok1(0) = 0 Then
        SysPrint(@!"Usage: PACK LIST <ATTIC:NAME.PAK>\n")
        Exit Sub
    End If

    NormalizePakPath(@Tok1(0), @PakPath(0))
    Dim nRead As Integer = SysReadFile(@PakPath(0), @PakBuf(0), HFS_MAX_BYTES)
    If nRead < SizeOf(HpakHeader) Then
        SysPrint(@!"Error: Archive not found or unreadable.\n")
        Exit Sub
    End If

    Dim hdr As HpakHeader Ptr = Cast(HpakHeader Ptr, @PakBuf(0))
    If hdr->Magic(0) <> 72 Or hdr->Magic(1) <> 80 Or hdr->Magic(2) <> 65 Or hdr->Magic(3) <> 75 Or hdr->Version <> 1 Then
        SysPrint(@!"Error: Not a valid HPAK v1 archive.\n")
        Exit Sub
    End If

    SysPrint(@"Archive: ")
    SysPrint(Cast(ZString Ptr, @PakPath(0)))
    SysPrint(@" | Files: ")
    SysPrintUInt(hdr->FileCount)
    SysPrint(@" | Orig: ")
    SysPrintUInt(hdr->TotalOrigBytes)
    SysPrint(@" B | Packed: ")
    SysPrintUInt(CUInt(nRead))
    SysPrint(@!" B\n")

    Dim curPos As Integer = SizeOf(HpakHeader)
    For i As UInteger = 1 To hdr->FileCount
        If curPos + SizeOf(HpakEntry) > nRead Then Exit For
        Dim ent As HpakEntry Ptr = Cast(HpakEntry Ptr, @PakBuf(curPos))
        curPos += SizeOf(HpakEntry)
        If curPos + CInt(ent->PackedSize) > nRead Then Exit For

        SysPrint(@"  ")
        SysPrint(Cast(ZString Ptr, @ent->NameBuf(0)))
        SysPrint(@"  ")
        SysPrintUInt(ent->OrigSize)
        SysPrint(@" B -> ")
        SysPrintUInt(ent->PackedSize)
        If ent->CompMethod = COMP_RLE Then
            SysPrint(@!" B [RLE]\n")
        Else
            SysPrint(@!" B [RAW]\n")
        End If
        curPos += CInt(ent->PackedSize)
    Next
End Sub

Sub CmdUnpack()
    If Tok1(0) = 0 Or Tok2(0) = 0 Then
        SysPrint(@!"Usage: PACK UNPACK <ATTIC:NAME.PAK> <DST_ROOM:>\n")
        Exit Sub
    End If

    Dim dstRoom As Integer = -1
    Dim dummyFile(0 To 31) As UByte
    If ParseRoomSpec(@Tok2(0), dstRoom, @dummyFile(0)) = 0 Then
        SysPrint(@!"Error: Invalid destination Room.\n")
        Exit Sub
    End If

    NormalizePakPath(@Tok1(0), @PakPath(0))
    Dim nRead As Integer = SysReadFile(@PakPath(0), @PakBuf(0), HFS_MAX_BYTES)
    If nRead < SizeOf(HpakHeader) Then
        SysPrint(@!"Error: Archive not found or unreadable.\n")
        Exit Sub
    End If

    Dim hdr As HpakHeader Ptr = Cast(HpakHeader Ptr, @PakBuf(0))
    If hdr->Magic(0) <> 72 Or hdr->Magic(1) <> 80 Or hdr->Magic(2) <> 65 Or hdr->Magic(3) <> 75 Or hdr->Version <> 1 Then
        SysPrint(@!"Error: Not a valid HPAK v1 archive.\n")
        Exit Sub
    End If

    Dim curPos As Integer = SizeOf(HpakHeader)
    Dim okCount As UInteger = 0

    SysPrint(@"Unpacking ")
    SysPrint(Cast(ZString Ptr, @PakPath(0)))
    SysPrint(@" -> ")
    SysPrint(RoomName(dstRoom))
    SysPrint(@!"\n")

    For i As UInteger = 1 To hdr->FileCount
        If curPos + SizeOf(HpakEntry) > nRead Then Exit For
        Dim ent As HpakEntry Ptr = Cast(HpakEntry Ptr, @PakBuf(curPos))
        curPos += SizeOf(HpakEntry)
        If curPos + CInt(ent->PackedSize) > nRead Then
            SysPrint(@!"  [ERR] Truncated archive entry.\n")
            Exit For
        End If

        Dim outLen As Integer = -1
        If ent->CompMethod = COMP_RLE Then
            outLen = RleDecompress(@PakBuf(curPos), CInt(ent->PackedSize), @FileBuf(0), HFS_MAX_BYTES)
        Else
            If CInt(ent->PackedSize) <= HFS_MAX_BYTES Then
                MemCopy(@FileBuf(0), @PakBuf(curPos), CInt(ent->PackedSize))
                outLen = CInt(ent->PackedSize)
            End If
        End If
        curPos += CInt(ent->PackedSize)

        If outLen <> CInt(ent->OrigSize) Then
            SysPrint(@"  [ERR] Size mismatch on ")
            SysPrint(Cast(ZString Ptr, @ent->NameBuf(0)))
            SysPrint(@!"\n")
            Continue For
        End If

        If Fnv1a32(@FileBuf(0), outLen) <> ent->Checksum Then
            SysPrint(@"  [ERR] Checksum mismatch on ")
            SysPrint(Cast(ZString Ptr, @ent->NameBuf(0)))
            SysPrint(@!"\n")
            Continue For
        End If

        BuildFullPath(@PathBuf(0), dstRoom, @ent->NameBuf(0))
        If SysWriteFile(@PathBuf(0), @FileBuf(0), CUInt(outLen)) < 0 Then
            SysPrint(@"  [ERR] Write failed (Read-Only or Floor full): ")
            SysPrint(Cast(ZString Ptr, @PathBuf(0)))
            SysPrint(@!"\n")
        Else
            SysPrint(@"  -> ")
            SysPrint(Cast(ZString Ptr, @PathBuf(0)))
            SysPrint(@" (")
            SysPrintUInt(CUInt(outLen))
            SysPrint(@!" B, OK)\n")
            okCount += 1
        End If
    Next

    SysPrint(@"Unpacked ")
    SysPrintUInt(okCount)
    SysPrint(@!" file(s) cleanly.\n")
End Sub

Sub PrintUsage()
    SysPrint(@!"Home Attic Archiver (UTILITY:PACK.HXP)\n")
    SysPrint(@!"  PACK ADD <ROOM:|ROOM:FILE> <ARCHIVE.PAK>  Archive into ATTIC:\n")
    SysPrint(@!"  PACK LIST <ARCHIVE.PAK>                   List archive contents\n")
    SysPrint(@!"  PACK UNPACK <ARCHIVE.PAK> <DST_ROOM:>     Extract & verify files\n")
End Sub

Sub WaitKeyAndExit(ByVal code As Integer)
    SysPrint(@!"Press any key to close...\n")
    Do
        If SysGetKey() <> 0 Then Exit Do
        SysYield()
    Loop
    SysExit(code)
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    Dim n As Integer = SysGetArgs(@ArgBuf(0), 79)
    If n <= 0 Then
        PrintUsage()
        WaitKeyAndExit(0)
    End If

    ParseTokens()

    If StrEqualsI(@Tok0(0), @"ADD") <> 0 Then
        CmdAdd()
    ElseIf StrEqualsI(@Tok0(0), @"LIST") <> 0 Then
        CmdList()
    ElseIf StrEqualsI(@Tok0(0), @"UNPACK") <> 0 Then
        CmdUnpack()
    Else
        PrintUsage()
    End If

    WaitKeyAndExit(0)
End Sub
