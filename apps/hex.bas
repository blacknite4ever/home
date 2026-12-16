' ============================================================================
' Home Ring 3 Full-Screen Hex Viewer / Editor (UTILITY:HEX.HXP) - Milestone 11
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' ============================================================================

#define VGA_COLS         80
#define VGA_ROWS         25
#define HEX_BYTES_PER_LN 16
#define HEX_VIEW_ROWS    20
#define HFS_MAX_BYTES    16384

' VGA 16-color helpers
#define COLOR_BLACK      0
#define COLOR_BLUE       1
#define COLOR_GREEN      2
#define COLOR_CYAN       3
#define COLOR_LGRAY      7
#define COLOR_DGRAY      8
#define COLOR_LCYAN      11
#define COLOR_YELLOW     14
#define COLOR_WHITE      15
#define MAKE_COLOR(fg, bg) (((bg) Shl 4) Or ((fg) And &h0F))

' INT 0x80 Syscall Numbers (hxp_dev_guide.md v1.3)
#define SYS_EXIT             0
#define SYS_PRINT            1
#define SYS_CLEAR            3
#define SYS_GET_KEY          5
#define SYS_YIELD            6
#define SYS_READ_FILE        7
#define SYS_WRITE_FILE       8
#define SYS_GET_FILE_INFO    10
#define SYS_GET_ARGS         12
#define SYS_SET_CURSOR       13
#define SYS_BLIT_SCREEN      16

' Room Policy Bits
#define RPOL_READONLY        &h01

' Extended Keyboard Tokens (kernel/main.bas)
#define KEY_ARROW_UP         &h83
#define KEY_ARROW_DOWN       &h84
#define KEY_ARROW_LEFT       &h85
#define KEY_ARROW_RIGHT      &h86
#define KEY_HOME             &h87
#define KEY_END              &h88
#define KEY_DELETE           &h89
#define KEY_PGUP             &h8A
#define KEY_PGDN             &h8B

Declare Function hxp_syscall3 cdecl Alias "hxp_syscall3" ( _
    ByVal num As UInteger, _
    ByVal a1 As UInteger, _
    ByVal a2 As UInteger, _
    ByVal a3 As UInteger _
) As Integer

Type HxpFileInfo Field = 1
    ByteSize As UInteger
    Flags    As UInteger
    RoomId   As UInteger
    Policy   As UInteger
End Type

Type BinHeaderInfo Field = 1
    Magic(0 To 3) As UByte
    Version       As UShort
    Flags         As UShort
    EntryOffset   As UInteger
    CodeSize      As UInteger
    DataSize      As UInteger
    BssSize       As UInteger
    PermOrApi     As UInteger
    Priority      As UInteger
End Type

' ============================================================================
' Ring 3 Static Buffers (.bss — 0 bytes on disk)
' ============================================================================
Dim Shared HexData(0 To HFS_MAX_BYTES - 1) As UByte
Dim Shared HexScreen(0 To (VGA_COLS * VGA_ROWS) - 1) As UShort
Dim Shared HexPathBuf(0 To 63) As UByte
Dim Shared HexRoomPrefix(0 To 15) As UByte
Dim Shared HexStatusMsg(0 To 79) As UByte

Dim Shared HexFileLen As Integer
Dim Shared HexCursorOff As Integer
Dim Shared HexTopRow As Integer
Dim Shared HexNibbleSel As Integer     ' 0 = high nibble, 1 = low nibble
Dim Shared HexEditPane As Integer      ' 0 = Hex bytes, 1 = ASCII pane
Dim Shared HexModified As UByte
Dim Shared HexReadOnly As UByte
Dim Shared HexBinKind As Integer       ' 0 = raw/text, 1 = .HXP ("HOME"), 2 = .DRV ("HDRV")

' ============================================================================
' INT 0x80 Convenience Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Sub SysPrint(ByVal s As ZString Ptr)
    hxp_syscall3(SYS_PRINT, Cast(UInteger, s), 0, 0)
End Sub

Sub SysClear()
    hxp_syscall3(SYS_CLEAR, 0, 0, 0)
End Sub

Function SysGetKey() As UByte
    Return CUByte(hxp_syscall3(SYS_GET_KEY, 0, 0, 0) And &hFF)
End Function

Sub SysYield()
    hxp_syscall3(SYS_YIELD, 0, 0, 0)
End Sub

Function SysReadFile(ByVal pathPtr As UByte Ptr, ByVal dstPtr As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_READ_FILE, Cast(UInteger, pathPtr), Cast(UInteger, dstPtr), maxLen)
End Function

Function SysWriteFile(ByVal pathPtr As UByte Ptr, ByVal srcPtr As UByte Ptr, ByVal byteLen As UInteger) As Integer
    Return hxp_syscall3(SYS_WRITE_FILE, Cast(UInteger, pathPtr), Cast(UInteger, srcPtr), byteLen)
End Function

Function SysGetFileInfo(ByVal pathPtr As UByte Ptr, ByVal infoPtr As HxpFileInfo Ptr) As Integer
    Return hxp_syscall3(SYS_GET_FILE_INFO, Cast(UInteger, pathPtr), Cast(UInteger, infoPtr), 0)
End Function

Function SysGetArgs(ByVal dstPtr As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, dstPtr), maxLen, 0)
End Function

Sub SysSetCursor(ByVal row As Integer, ByVal col As Integer)
    hxp_syscall3(SYS_SET_CURSOR, CUInt(row), CUInt(col), 0)
End Sub

Sub SysBlitScreen(ByVal bufPtr As UShort Ptr)
    hxp_syscall3(SYS_BLIT_SCREEN, Cast(UInteger, bufPtr), 0, 0)
End Sub

' ============================================================================
' Freestanding Formatting & Screen Helpers
' ============================================================================
Function CharUpper(ByVal ch As UByte) As UByte
    If ch >= 97 And ch <= 122 Then Return ch - 32
    Return ch
End Function

Function StrLen(ByVal s As UByte Ptr) As Integer
    Dim n As Integer = 0
    While s[n] <> 0
        n += 1
    Wend
    Return n
End Function

Function HexDigitVal(ByVal ch As UByte) As Integer
    If ch >= 48 And ch <= 57 Then Return CInt(ch - 48)
    Dim u As UByte = CharUpper(ch)
    If u >= 65 And u <= 70 Then Return CInt(u - 55)
    Return -1
End Function

Sub Hex_SetStatus(ByVal msg As ZString Ptr)
    Dim src As UByte Ptr = Cast(UByte Ptr, msg)
    Dim i As Integer = 0
    While src[i] <> 0 And i < 78
        HexStatusMsg(i) = src[i]
        i += 1
    Wend
    HexStatusMsg(i) = 0
End Sub

Sub Scr_PutCh(ByVal row As Integer, ByVal col As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= VGA_ROWS Or col < 0 Or col >= VGA_COLS Then Exit Sub
    HexScreen((row * VGA_COLS) + col) = (Cast(UShort, attr) Shl 8) Or ch
End Sub

Sub Scr_FillRow(ByVal row As Integer, ByVal ch As UByte, ByVal attr As UByte)
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or ch
    Dim baseOff As Integer = row * VGA_COLS
    For c As Integer = 0 To VGA_COLS - 1
        HexScreen(baseOff + c) = cell
    Next
End Sub

Sub Scr_WriteAt(ByVal row As Integer, ByVal col As Integer, ByVal text As ZString Ptr, ByVal attr As UByte)
    If row < 0 Or row >= VGA_ROWS Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim i As Integer = 0
    While p[i] <> 0 And (col + i) < VGA_COLS
        Scr_PutCh(row, col + i, p[i], attr)
        i += 1
    Wend
End Sub

Sub Scr_WriteUIntAt(ByVal row As Integer, ByVal col As Integer, ByVal num As UInteger, ByVal attr As UByte)
    Dim digits(0 To 11) As UByte
    Dim count As Integer = 0
    If num = 0 Then
        digits(0) = 48 : count = 1
    Else
        While num > 0
            digits(count) = CUByte((num Mod 10) + 48)
            num = num \ 10
            count += 1
        Wend
    End If
    Dim cPos As Integer = col
    For i As Integer = count - 1 To 0 Step -1
        Scr_PutCh(row, cPos, digits(i), attr)
        cPos += 1
    Next
End Sub

Sub Scr_WriteHex32At(ByVal row As Integer, ByVal col As Integer, ByVal num As UInteger, ByVal attr As UByte)
    For shiftBits As Integer = 28 To 0 Step -4
        Dim nib As UByte = CUByte((num Shr shiftBits) And &h0F)
        Dim ch As UByte = 48 + nib
        If nib >= 10 Then ch = 55 + nib
        Scr_PutCh(row, col + ((28 - shiftBits) \ 4), ch, attr)
    Next
End Sub

Sub Scr_WriteHexByteAt(ByVal row As Integer, ByVal col As Integer, ByVal b As UByte, ByVal attr As UByte)
    Dim hi As UByte = (b Shr 4) And &h0F
    Dim lo As UByte = b And &h0F
    Dim c1 As UByte = 48 + hi : If hi >= 10 Then c1 = 55 + hi
    Dim c2 As UByte = 48 + lo : If lo >= 10 Then c2 = 55 + lo
    Scr_PutCh(row, col, c1, attr)
    Scr_PutCh(row, col + 1, c2, attr)
End Sub

' ============================================================================
' Binary Header Detection & File Save
' ============================================================================
Sub DetectHeaderKind()
    HexBinKind = 0
    If HexFileLen >= 32 Then
        If HexData(0) = 72 And HexData(1) = 79 And HexData(2) = 77 And HexData(3) = 69 Then
            HexBinKind = 1
        ElseIf HexData(0) = 72 And HexData(1) = 68 And HexData(2) = 82 And HexData(3) = 86 Then
            HexBinKind = 2
        End If
    End If
End Sub

Function Hex_SaveFile() As Integer
    If HexReadOnly <> 0 Then
        Hex_SetStatus(@"Denied: Room is Read-Only (view only).")
        Return 0
    End If
    If HexFileLen <= 0 Then
        Hex_SetStatus(@"Nothing to save (0-byte file).")
        Return 0
    End If
    Dim written As Integer = SysWriteFile(@HexPathBuf(0), @HexData(0), CUInt(HexFileLen))
    If written >= 0 Then
        HexModified = 0
        DetectHeaderKind()
        Hex_SetStatus(@"Saved hex changes cleanly to HouseFS!")
        Return 1
    Else
        Hex_SetStatus(@"ERROR: Failed saving file (disk error or Floor full).")
        Return 0
    End If
End Function

' ============================================================================
' Viewport & Full-Screen 80x25 Renderer
' ============================================================================
Sub Hex_EnsureVisible()
    If HexFileLen <= 0 Then
        HexCursorOff = 0
        HexTopRow = 0
        HexNibbleSel = 0
        Exit Sub
    End If
    If HexCursorOff < 0 Then HexCursorOff = 0
    If HexCursorOff >= HexFileLen Then HexCursorOff = HexFileLen - 1

    Dim curRow As Integer = HexCursorOff \ HEX_BYTES_PER_LN
    Dim totalRows As Integer = (HexFileLen + HEX_BYTES_PER_LN - 1) \ HEX_BYTES_PER_LN
    Dim maxTop As Integer = totalRows - HEX_VIEW_ROWS
    If maxTop < 0 Then maxTop = 0

    If curRow < HexTopRow Then
        HexTopRow = curRow
    ElseIf curRow >= HexTopRow + HEX_VIEW_ROWS Then
        HexTopRow = curRow - HEX_VIEW_ROWS + 1
    End If
    If HexTopRow > maxTop Then HexTopRow = maxTop
    If HexTopRow < 0 Then HexTopRow = 0
End Sub

Sub Hex_Render()
    Hex_EnsureVisible()

    Dim barAttr  As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim bgAttr   As UByte = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    Dim offAttr  As UByte = MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK)
    Dim dimAttr  As UByte = MAKE_COLOR(COLOR_DGRAY, COLOR_BLACK)
    Dim hdrAttr  As UByte = MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK)
    Dim curAttr  As UByte = MAKE_COLOR(COLOR_BLACK, COLOR_YELLOW)
    Dim paneAttr As UByte = MAKE_COLOR(COLOR_BLACK, COLOR_CYAN)

    For r As Integer = 0 To VGA_ROWS - 1
        Scr_FillRow(r, 32, bgAttr)
    Next

    ' Row 0: Top Header Bar
    Scr_FillRow(0, 32, barAttr)
    Scr_WriteAt(0, 1, @"HEX | ", barAttr)
    Scr_WriteAt(0, 7, Cast(ZString Ptr, @HexPathBuf(0)), barAttr)
    Dim pEnd As Integer = 7 + StrLen(@HexPathBuf(0))
    If HexReadOnly <> 0 Then
        Scr_WriteAt(0, pEnd + 1, @"[RO]", barAttr)
    ElseIf HexModified <> 0 Then
        Scr_WriteAt(0, pEnd + 1, @"[MOD]", barAttr)
    End If
    Scr_WriteAt(0, 54, @"Bytes: ", barAttr)
    Scr_WriteUIntAt(0, 61, CUInt(HexFileLen), barAttr)
    Scr_WriteAt(0, 69, @"Off: ", barAttr)
    Scr_WriteHex32At(0, 72, CUInt(HexCursorOff), barAttr)

    ' Row 1: Column / Header Info Strip
    Scr_WriteAt(1, 1, @"OFFSET", hdrAttr)
    Scr_WriteAt(1, 11, @"00 01 02 03 04 05 06 07  08 09 0A 0B 0C 0D 0E 0F", hdrAttr)
    Scr_WriteAt(1, 61, @"ASCII", hdrAttr)
    If HexBinKind = 1 Then
        Dim hxpHdr As BinHeaderInfo Ptr = Cast(BinHeaderInfo Ptr, @HexData(0))
        Scr_WriteAt(1, 68, @"[HOME v", MAKE_COLOR(COLOR_GREEN, COLOR_BLACK))
        Scr_WriteUIntAt(1, 75, CUInt(hxpHdr->Version), MAKE_COLOR(COLOR_GREEN, COLOR_BLACK))
        Scr_PutCh(1, 76, 93, MAKE_COLOR(COLOR_GREEN, COLOR_BLACK))
    ElseIf HexBinKind = 2 Then
        Scr_WriteAt(1, 68, @"[HDRV v1]", MAKE_COLOR(COLOR_GREEN, COLOR_BLACK))
    End If

    ' Rows 2..21: 20 Hex Rows x 16 Bytes
    Dim totalRows As Integer = (HexFileLen + HEX_BYTES_PER_LN - 1) \ HEX_BYTES_PER_LN
    For vRow As Integer = 0 To HEX_VIEW_ROWS - 1
        Dim fRow As Integer = HexTopRow + vRow
        Dim sRow As Integer = 2 + vRow
        If fRow >= totalRows Or HexFileLen <= 0 Then
            Scr_PutCh(sRow, 1, 126, dimAttr)
            Continue For
        End If

        Dim rowBase As Integer = fRow * HEX_BYTES_PER_LN
        Scr_WriteHex32At(sRow, 1, CUInt(rowBase), offAttr)

        For b As Integer = 0 To HEX_BYTES_PER_LN - 1
            Dim absOff As Integer = rowBase + b
            If absOff >= HexFileLen Then Exit For

            Dim hexCol As Integer = 11 + (b * 3)
            If b >= 8 Then hexCol += 1

            Dim ascCol As Integer = 61 + b
            Dim bv As UByte = HexData(absOff)
            Dim bAttr As UByte = bgAttr
            Dim aAttr As UByte = bgAttr
            If bv = 0 Then bAttr = dimAttr

            If absOff = HexCursorOff Then
                If HexEditPane = 0 Then
                    bAttr = curAttr
                    aAttr = paneAttr
                Else
                    aAttr = curAttr
                    bAttr = paneAttr
                End If
            End If

            Scr_WriteHexByteAt(sRow, hexCol, bv, bAttr)
            Dim ac As UByte = 46
            If bv >= 32 And bv <= 126 Then ac = bv
            Scr_PutCh(sRow, ascCol, ac, aAttr)
        Next
    Next

    ' Row 22: Header / Byte Details Strip
    Scr_FillRow(22, 45, dimAttr)
    If HexFileLen > 0 Then
        Dim curByte As UByte = HexData(HexCursorOff)
        Scr_WriteAt(22, 1, @"Val=", hdrAttr)
        Scr_WriteHexByteAt(22, 5, curByte, bgAttr)
        Scr_WriteAt(22, 8, @" (", dimAttr)
        Scr_WriteUIntAt(22, 9, CUInt(curByte), bgAttr)
        Scr_WriteAt(22, 13, @")", dimAttr)
        If HexEditPane = 0 Then
            Scr_WriteAt(22, 16, @"Pane:HEX", MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK))
        Else
            Scr_WriteAt(22, 16, @"Pane:ASCII", MAKE_COLOR(COLOR_GREEN, COLOR_BLACK))
        End If
        If HexBinKind = 1 Then
            Dim h As BinHeaderInfo Ptr = Cast(BinHeaderInfo Ptr, @HexData(0))
            Scr_WriteAt(22, 28, @"Entry:+", dimAttr)
            Scr_WriteHex32At(22, 35, h->EntryOffset, bgAttr)
            Scr_WriteAt(22, 44, @"Code:", dimAttr)
            Scr_WriteUIntAt(22, 49, h->CodeSize, bgAttr)
            Scr_WriteAt(22, 57, @"Data:", dimAttr)
            Scr_WriteUIntAt(22, 62, h->DataSize, bgAttr)
            Scr_WriteAt(22, 70, @"Bss:", dimAttr)
            Scr_WriteUIntAt(22, 74, h->BssSize, bgAttr)
        End If
    End If

    ' Row 23: Status Message Line
    Scr_FillRow(23, 32, MAKE_COLOR(COLOR_BLACK, COLOR_BLACK))
    If HexStatusMsg(0) <> 0 Then
        Scr_WriteAt(23, 1, Cast(ZString Ptr, @HexStatusMsg(0)), MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK))
    Else
        Scr_WriteAt(23, 1, @"0-9/A-F edits hex nibble in HEX pane; printable keys edit byte in ASCII pane.", dimAttr)
    End If

    ' Row 24: Bottom Keybinding Bar
    Scr_FillRow(24, 32, barAttr)
    Scr_WriteAt(24, 1, @"[Tab]Pane [Arrows/PgUp/Dn]Move [0-9/A-F]Edit [Ctrl+S]Save [Ctrl+Q/Esc]Quit", barAttr)

    ' Hardware cursor placement
    Dim curRow As Integer = HexCursorOff \ HEX_BYTES_PER_LN
    Dim curCol As Integer = HexCursorOff Mod HEX_BYTES_PER_LN
    Dim scrY As Integer = 2 + (curRow - HexTopRow)
    If scrY < 2 Then scrY = 2
    If scrY > 21 Then scrY = 21
    Dim scrX As Integer = 61 + curCol
    If HexEditPane = 0 Then
        scrX = 11 + (curCol * 3) + HexNibbleSel
        If curCol >= 8 Then scrX += 1
    End If

    SysSetCursor(scrY, scrX)
    SysBlitScreen(@HexScreen(0))
End Sub

' ============================================================================
' Byte Editing & Cursor Movement
' ============================================================================
Sub Hex_ApplyNibble(ByVal nibVal As Integer)
    If HexReadOnly <> 0 Then
        Hex_SetStatus(@"Read-Only Room: cannot modify bytes.")
        Exit Sub
    End If
    If HexFileLen <= 0 Then Exit Sub

    Dim cur As UByte = HexData(HexCursorOff)
    If HexNibbleSel = 0 Then
        HexData(HexCursorOff) = CUByte((nibVal Shl 4) Or (cur And &h0F))
        HexNibbleSel = 1
    Else
        HexData(HexCursorOff) = CUByte((cur And &hF0) Or nibVal)
        HexNibbleSel = 0
        If HexCursorOff + 1 < HexFileLen Then HexCursorOff += 1
    End If
    HexModified = 1
End Sub

Sub Hex_ApplyAscii(ByVal ch As UByte)
    If HexReadOnly <> 0 Then
        Hex_SetStatus(@"Read-Only Room: cannot modify bytes.")
        Exit Sub
    End If
    If HexFileLen <= 0 Then Exit Sub

    HexData(HexCursorOff) = ch
    HexNibbleSel = 0
    If HexCursorOff + 1 < HexFileLen Then HexCursorOff += 1
    HexModified = 1
End Sub

Sub WaitKeyAndExit(ByVal msg As ZString Ptr)
    SysClear()
    SysPrint(msg)
    SysPrint(@!"\nPress any key to close...\n")
    Do
        Dim k As UByte = SysGetKey()
        If k <> 0 Then Exit Do
        SysYield()
    Loop
    SysExit(1)
End Sub

' ============================================================================
' Ring 3 Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    Dim argLen As Integer = SysGetArgs(@HexPathBuf(0), 63)
    If argLen <= 0 Then
        WaitKeyAndExit(@"Usage: HEX <ROOM:FILE>  (e.g. HEX SHELF:NOTES.TXT or HEX ENTRY:UNTRUSTED.HXP)")
    End If

    ' Trim trailing spaces if any
    While argLen > 0 And HexPathBuf(argLen - 1) = 32
        argLen -= 1
        HexPathBuf(argLen) = 0
    Wend

    Dim colonIdx As Integer = -1
    For i As Integer = 0 To argLen - 1
        HexPathBuf(i) = CharUpper(HexPathBuf(i))
        If HexPathBuf(i) = 58 And colonIdx < 0 Then
            colonIdx = i
        End If
    Next
    If colonIdx <= 0 Or colonIdx > 14 Or HexPathBuf(colonIdx + 1) = 0 Then
        WaitKeyAndExit(@"Invalid path. Use <ROOM:FILE> (e.g. ENTRY:UNTRUSTED.HXP).")
    End If

    For i As Integer = 0 To colonIdx
        HexRoomPrefix(i) = HexPathBuf(i)
    Next
    HexRoomPrefix(colonIdx + 1) = 0

    Dim rInfo As HxpFileInfo
    If SysGetFileInfo(@HexRoomPrefix(0), @rInfo) < 0 Then
        WaitKeyAndExit(@"Denied: Invalid Room or permission denied.")
    End If

    HexReadOnly = 0
    If (rInfo.Policy And RPOL_READONLY) <> 0 Then HexReadOnly = 1

    Dim nRead As Integer = SysReadFile(@HexPathBuf(0), @HexData(0), HFS_MAX_BYTES)
    If nRead < 0 Then
        WaitKeyAndExit(@"File not found or Room access denied.")
    End If

    HexFileLen = nRead
    HexCursorOff = 0
    HexTopRow = 0
    HexNibbleSel = 0
    HexEditPane = 0
    HexModified = 0
    HexStatusMsg(0) = 0
    DetectHeaderKind()

    If HexReadOnly <> 0 Then
        Hex_SetStatus(@"Opened Read-Only. Tab: Hex/ASCII | Arrows/PgUp/Dn: Scroll | Q/Esc: Quit")
    Else
        Hex_SetStatus(@"Loaded byte-by-byte. Tab: Hex/ASCII | Ctrl+S: Save | Ctrl+Q/Esc: Quit")
    End If

    Hex_Render()

    Do
        Dim k As UByte = SysGetKey()
        If k = 0 Then
            SysYield()
            Continue Do
        End If

        HexStatusMsg(0) = 0

        If k = 19 Then ' Ctrl+S
            Hex_SaveFile()
        ElseIf k = 17 Or k = 27 Then ' Ctrl+Q or Esc
            If HexModified <> 0 And HexReadOnly = 0 Then
                Hex_SetStatus(@"Unsaved hex edits! [Y] Save & Exit | [N] Discard | [Esc] Cancel")
                Hex_Render()
                Dim doneChoice As Integer = 0
                While doneChoice = 0
                    Dim ck As UByte = SysGetKey()
                    If ck = 0 Then
                        SysYield()
                    ElseIf ck = 89 Or ck = 121 Then ' Y/y
                        If Hex_SaveFile() <> 0 Then
                            doneChoice = 2
                        Else
                            doneChoice = 1
                        End If
                    ElseIf ck = 78 Or ck = 110 Then ' N/n
                        doneChoice = 2
                    ElseIf ck = 27 Or ck = 67 Or ck = 99 Then ' Esc/C
                        HexStatusMsg(0) = 0
                        doneChoice = 1
                    End If
                Wend
                If doneChoice = 2 Then Exit Do
            Else
                Exit Do
            End If
        ElseIf k = 9 Then ' Tab: toggle Hex / ASCII pane
            HexEditPane = HexEditPane Xor 1
            HexNibbleSel = 0
        ElseIf k = KEY_ARROW_LEFT Then
            If HexEditPane = 0 And HexNibbleSel = 1 Then
                HexNibbleSel = 0
            ElseIf HexCursorOff > 0 Then
                HexCursorOff -= 1
                HexNibbleSel = 0
            End If
        ElseIf k = KEY_ARROW_RIGHT Then
            If HexEditPane = 0 And HexNibbleSel = 0 Then
                HexNibbleSel = 1
            ElseIf HexCursorOff + 1 < HexFileLen Then
                HexCursorOff += 1
                HexNibbleSel = 0
            End If
        ElseIf k = KEY_ARROW_UP Then
            If HexCursorOff >= HEX_BYTES_PER_LN Then
                HexCursorOff -= HEX_BYTES_PER_LN
                HexNibbleSel = 0
            End If
        ElseIf k = KEY_ARROW_DOWN Then
            If HexCursorOff + HEX_BYTES_PER_LN < HexFileLen Then
                HexCursorOff += HEX_BYTES_PER_LN
                HexNibbleSel = 0
            End If
        ElseIf k = KEY_PGUP Then
            HexCursorOff -= (HEX_VIEW_ROWS * HEX_BYTES_PER_LN)
            If HexCursorOff < 0 Then HexCursorOff = 0
            HexNibbleSel = 0
        ElseIf k = KEY_PGDN Then
            HexCursorOff += (HEX_VIEW_ROWS * HEX_BYTES_PER_LN)
            If HexCursorOff >= HexFileLen Then HexCursorOff = HexFileLen - 1
            If HexCursorOff < 0 Then HexCursorOff = 0
            HexNibbleSel = 0
        ElseIf k = KEY_HOME Then
            Dim curRow As Integer = HexCursorOff \ HEX_BYTES_PER_LN
            HexCursorOff = curRow * HEX_BYTES_PER_LN
            HexNibbleSel = 0
        ElseIf k = KEY_END Then
            Dim curRow As Integer = HexCursorOff \ HEX_BYTES_PER_LN
            Dim endOff As Integer = (curRow * HEX_BYTES_PER_LN) + (HEX_BYTES_PER_LN - 1)
            If endOff >= HexFileLen Then endOff = HexFileLen - 1
            If endOff >= 0 Then HexCursorOff = endOff
            HexNibbleSel = 0
        ElseIf k >= 32 And k <= 126 Then
            If HexEditPane = 0 Then
                Dim nv As Integer = HexDigitVal(k)
                If nv >= 0 Then
                    Hex_ApplyNibble(nv)
                Else
                    Hex_SetStatus(@"Hex pane expects 0-9 or A-F (press Tab for ASCII pane).")
                End If
            Else
                Hex_ApplyAscii(k)
            End If
        End If

        Hex_Render()
    Loop

    SysExit(0)
End Sub
