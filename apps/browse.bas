' ============================================================================
' Home Full-Screen Room & File Browser (UTILITY:BROWSE.HXP)
' Freestanding 32-bit FreeBASIC (Zero libc/libfb, Pure INT 0x80 ABI)
' Dynamically adapts to 80x25 (TEXT) and 128x48 (CONSOLE=HIRES)
' ============================================================================

#define MAX_CON_COLS     128
#define MAX_CON_ROWS     48
#define MAX_CON_CELLS    6144

#define BR_MAX_FILES     64
#define HFS_MAX_BYTES    16384
#define NUM_ROOMS        8

' VGA 16-color palette
#define COLOR_BLACK      0
#define COLOR_BLUE       1
#define COLOR_GREEN      2
#define COLOR_CYAN       3
#define COLOR_RED        4
#define COLOR_LGRAY      7
#define COLOR_DGRAY      8
#define COLOR_LGREEN     10
#define COLOR_LCYAN      11
#define COLOR_LRED       12
#define COLOR_YELLOW     14
#define COLOR_WHITE      15
#define MAKE_COLOR(fg, bg) (((bg) Shl 4) Or ((fg) And &h0F))

' INT 0x80 Syscall Numbers
#define SYS_EXIT             0
#define SYS_GET_KEY          5
#define SYS_YIELD            6
#define SYS_READ_FILE        7
#define SYS_WRITE_FILE       8
#define SYS_DELETE_FILE      9
#define SYS_GET_FILE_INFO    10
#define SYS_LIST_ROOM        11
#define SYS_GET_ARGS         12
#define SYS_SET_CURSOR       13
#define SYS_BLIT_SCREEN      16
#define SYS_GET_CONSOLE_INFO 17
#define SYS_GET_MOUSE        39

' Room IDs & Policies
#define ROOM_UTILITY         0
#define ROOM_BASEMENT        1
#define ROOM_SHELF           2
#define ROOM_DRAWER          3
#define ROOM_MEDIA           4
#define ROOM_ATTIC           5
#define ROOM_ENTRY           6
#define ROOM_GARAGE          7

#define RPOL_READONLY        &h01
#define RPOL_NO_EXEC         &h02
#define RPOL_HIDDEN          &h04
#define RPOL_QUARANTINE      &h08

#define HFS_FLAG_READONLY    &h02
#define HFS_FLAG_NO_EXEC     &h04
#define HFS_FLAG_HIDDEN      &h08

' Extended Keyboard Tokens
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

Type HxpDirEntry Field = 1
    NameBuf(0 To 31) As UByte
    ByteSize         As UInteger
    Flags            As UInteger
End Type

Type HxpMouseState Field = 1
    X       As Integer
    Y       As Integer
    DX      As Integer
    DY      As Integer
    Buttons As UInteger
    Wheel   As Integer
End Type

Type HxpBinHeader Field = 1
    Magic(0 To 3)   As UByte
    Version         As UShort
    Flags           As UShort
    EntryOffset     As UInteger
    CodeSize        As UInteger
    DataSize        As UInteger
    BssSize         As UInteger
    PermOrApi       As UInteger
    Priority        As UInteger
End Type

' ============================================================================
' Static Buffers (.bss — 0 bytes on disk)
' ============================================================================
Dim Shared BrScreen(0 To MAX_CON_CELLS - 1) As UShort
Dim Shared BrEntries(0 To BR_MAX_FILES - 1) As HxpDirEntry
Dim Shared BrIoBuf(0 To HFS_MAX_BYTES - 1) As UByte
Dim Shared BrStatusMsg(0 To 127) As UByte
Dim Shared BrPathA(0 To 63) As UByte
Dim Shared BrPathB(0 To 63) As UByte
Dim Shared BrArgs(0 To 63) As UByte

Dim Shared ConCols As Integer
Dim Shared ConRows As Integer
Dim Shared BrListRows As Integer
Dim Shared BrViewRows As Integer

Dim Shared BrCurRoom As Integer
Dim Shared BrRoomPolicy As UInteger
Dim Shared BrFileCount As Integer
Dim Shared BrSelFile As Integer
Dim Shared BrTopFile As Integer
Dim Shared BrFocusPane As Integer   ' 0 = File List, 1 = Room List
Dim Shared BrMouseX    As Integer
Dim Shared BrMouseY    As Integer
Dim Shared BrMouseBtns As UInteger

' ============================================================================
' INT 0x80 Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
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

Function SysDeleteFile(ByVal pathPtr As UByte Ptr) As Integer
    Return hxp_syscall3(SYS_DELETE_FILE, Cast(UInteger, pathPtr), 0, 0)
End Function

Function SysGetFileInfo(ByVal pathPtr As UByte Ptr, ByVal infoPtr As HxpFileInfo Ptr) As Integer
    Return hxp_syscall3(SYS_GET_FILE_INFO, Cast(UInteger, pathPtr), Cast(UInteger, infoPtr), 0)
End Function

Function SysListRoom(ByVal roomId As Integer, ByVal idx As UInteger, ByVal outPtr As HxpDirEntry Ptr) As Integer
    Return hxp_syscall3(SYS_LIST_ROOM, CUInt(roomId), idx, Cast(UInteger, outPtr))
End Function

Function SysGetArgs(ByVal dstPtr As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, dstPtr), maxLen, 0)
End Function

Sub SysSetCursor(ByVal row As Integer, ByVal col As Integer)
    hxp_syscall3(SYS_SET_CURSOR, CUInt(row), CUInt(col), 0)
End Sub

Function SysGetMouse(ByVal outPtr As HxpMouseState Ptr) As Integer
    Return hxp_syscall3(SYS_GET_MOUSE, Cast(UInteger, outPtr), 0, 0)
End Function

Sub SysBlitScreen(ByVal bufPtr As UShort Ptr)
    hxp_syscall3(SYS_BLIT_SCREEN, Cast(UInteger, bufPtr), CUInt(ConCols * ConRows), 0)
End Sub

Sub RefreshConsoleSize()
    Dim info As UInteger = CUInt(hxp_syscall3(SYS_GET_CONSOLE_INFO, 0, 0, 0))
    Dim c As Integer = CInt(info And &hFF)
    Dim r As Integer = CInt((info Shr 8) And &hFF)
    If c < 40 Or c > MAX_CON_COLS Then c = 80
    If r < 10 Or r > MAX_CON_ROWS Then r = 25
    ConCols    = c
    ConRows    = r
    BrListRows = ConRows - 5
    BrViewRows = ConRows - 2
End Sub

' ============================================================================
' Freestanding String, Room Name & Screen Helpers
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

Function RoomName(ByVal rId As Integer) As ZString Ptr
    If rId = ROOM_UTILITY  Then Return @"UTILITY:"
    If rId = ROOM_BASEMENT Then Return @"BASEMENT:"
    If rId = ROOM_SHELF    Then Return @"SHELF:"
    If rId = ROOM_DRAWER   Then Return @"DRAWER:"
    If rId = ROOM_MEDIA    Then Return @"MEDIA:"
    If rId = ROOM_ATTIC    Then Return @"ATTIC:"
    If rId = ROOM_ENTRY    Then Return @"ENTRY:"
    If rId = ROOM_GARAGE   Then Return @"GARAGE:"
    Return @"UNKNOWN:"
End Function

Function RoomFloorTag(ByVal rId As Integer) As ZString Ptr
    If rId = ROOM_UTILITY Or rId = ROOM_BASEMENT Then Return @"Basement"
    If rId = ROOM_SHELF Or rId = ROOM_DRAWER Or rId = ROOM_MEDIA Then Return @"Living"
    If rId = ROOM_ATTIC Then Return @"Attic"
    Return @"External"
End Function

Function RoomPolicyTag(ByVal pol As UInteger) As ZString Ptr
    If (pol And RPOL_QUARANTINE) <> 0 Then Return @"QUARANTINE"
    If (pol And RPOL_READONLY)   <> 0 Then Return @"READ-ONLY"
    If (pol And RPOL_HIDDEN)     <> 0 Then Return @"HIDDEN R/W"
    If (pol And RPOL_NO_EXEC)    <> 0 Then Return @"R/W NO-EXEC"
    Return @"R/W EXEC"
End Function

Sub BuildPath(ByVal outBuf As UByte Ptr, ByVal rId As Integer, ByVal fileName As UByte Ptr)
    Dim rn As UByte Ptr = Cast(UByte Ptr, RoomName(rId))
    Dim idx As Integer = 0
    While rn[idx] <> 0 And idx < 15
        outBuf[idx] = rn[idx]
        idx += 1
    Wend
    If fileName <> 0 Then
        Dim k As Integer = 0
        While fileName[k] <> 0 And idx < 62
            outBuf[idx] = CharUpper(fileName[k])
            idx += 1
            k += 1
        Wend
    End If
    outBuf[idx] = 0
End Sub

Sub SetStatus(ByVal msg As ZString Ptr)
    Dim src As UByte Ptr = Cast(UByte Ptr, msg)
    Dim i As Integer = 0
    While src[i] <> 0 And i < 126
        BrStatusMsg(i) = src[i]
        i += 1
    Wend
    BrStatusMsg(i) = 0
End Sub

Sub Scr_Clear(ByVal attr As UByte)
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or 32
    Dim total As Integer = ConCols * ConRows
    For i As Integer = 0 To total - 1
        BrScreen(i) = cell
    Next
End Sub

Sub Scr_FillRow(ByVal row As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or ch
    Dim baseOff As Integer = row * ConCols
    For c As Integer = 0 To ConCols - 1
        BrScreen(baseOff + c) = cell
    Next
End Sub

Sub Scr_FillSpan(ByVal row As Integer, ByVal colStart As Integer, ByVal colEnd As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or ch
    Dim baseOff As Integer = row * ConCols
    For c As Integer = colStart To colEnd
        If c >= 0 And c < ConCols Then BrScreen(baseOff + c) = cell
    Next
End Sub

Sub Scr_PutCh(ByVal row As Integer, ByVal col As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Or col < 0 Or col >= ConCols Then Exit Sub
    BrScreen((row * ConCols) + col) = (Cast(UShort, attr) Shl 8) Or ch
End Sub

Sub Scr_WriteAt(ByVal row As Integer, ByVal col As Integer, ByVal text As ZString Ptr, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim baseOff As Integer = row * ConCols
    Dim i As Integer = 0
    While p[i] <> 0 And (col + i) < ConCols
        If (col + i) >= 0 Then
            BrScreen(baseOff + col + i) = (Cast(UShort, attr) Shl 8) Or p[i]
        End If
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
    Scr_WriteAt(row, col, @"0x", attr)
    Dim cPos As Integer = col + 2
    For shiftBits As Integer = 28 To 0 Step -4
        Dim nib As UByte = CUByte((num Shr shiftBits) And &h0F)
        Dim ch As UByte = 48 + nib
        If nib >= 10 Then ch = 55 + nib
        Scr_PutCh(row, cPos, ch, attr)
        cPos += 1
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
' Room Loading & Navigation
' ============================================================================
Sub LoadCurrentRoom()
    BrFileCount = 0
    BrRoomPolicy = 0

    Dim rInfo As HxpFileInfo
    BuildPath(@BrPathA(0), BrCurRoom, 0)
    If SysGetFileInfo(@BrPathA(0), @rInfo) = 0 Then
        BrRoomPolicy = rInfo.Policy
    End If

    Dim idx As UInteger = 0
    While BrFileCount < BR_MAX_FILES
        Dim res As Integer = SysListRoom(BrCurRoom, idx, @BrEntries(BrFileCount))
        If res <= 0 Then Exit While
        BrFileCount += 1
        idx += 1
    Wend

    If BrSelFile >= BrFileCount Then BrSelFile = BrFileCount - 1
    If BrSelFile < 0 Then BrSelFile = 0
    If BrSelFile < BrTopFile Then BrTopFile = BrSelFile
    If BrSelFile >= BrTopFile + BrListRows Then BrTopFile = BrSelFile - BrListRows + 1
    If BrTopFile < 0 Then BrTopFile = 0
End Sub

Sub RenderBrowser()
    RefreshConsoleSize()

    If BrSelFile < BrTopFile Then BrTopFile = BrSelFile
    If BrSelFile >= BrTopFile + BrListRows Then BrTopFile = BrSelFile - BrListRows + 1
    If BrTopFile < 0 Then BrTopFile = 0

    Dim bgAttr     As UByte = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    Dim barAttr    As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim hdrAttr    As UByte = MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK)
    Dim dimAttr    As UByte = MAKE_COLOR(COLOR_DGRAY, COLOR_BLACK)
    Dim selFileAt  As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim selRoomAt  As UByte = MAKE_COLOR(COLOR_BLACK, COLOR_LCYAN)
    Dim actRoomAt  As UByte = MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK)
    Dim infoAttr   As UByte = MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK)

    Dim sizeCol    As Integer = ConCols - 29
    Dim flagsCol   As Integer = ConCols - 17

    Scr_Clear(bgAttr)

    ' Row 0: Top Header Bar
    Scr_FillRow(0, 32, barAttr)
    Scr_WriteAt(0, 1, @"BROWSE | ", barAttr)
    Scr_WriteAt(0, 10, RoomName(BrCurRoom), barAttr)
    Scr_WriteAt(0, 21, @"[", barAttr)
    Scr_WriteAt(0, 22, RoomPolicyTag(BrRoomPolicy), barAttr)
    Scr_WriteAt(0, 22 + StrLen(Cast(UByte Ptr, RoomPolicyTag(BrRoomPolicy))), @"]", barAttr)
    Scr_WriteAt(0, ConCols - 28, @"Files: ", barAttr)
    Scr_WriteUIntAt(0, ConCols - 21, CUInt(BrFileCount), barAttr)
    Scr_WriteAt(0, ConCols - 13, @"Alt+H:Main", barAttr)

    ' Row 1: Pane Headers
    Scr_WriteAt(1, 1, @"ROOMS (1-8)", hdrAttr)
    Scr_PutCh(1, 15, 124, dimAttr)
    Scr_WriteAt(1, 17, @"FILENAME", hdrAttr)
    Scr_WriteAt(1, sizeCol, @"SIZE (B)", hdrAttr)
    Scr_WriteAt(1, flagsCol, @"FLAGS", hdrAttr)

    ' Row 2: Divider
    Scr_FillRow(2, 45, dimAttr)
    Scr_PutCh(2, 15, 43, dimAttr)

    ' Rows 3..(ConRows - 3): Left Pane (Rooms + Info) & Right Pane (Files)
    For r As Integer = 0 To BrListRows - 1
        Dim scrRow As Integer = 3 + r
        Scr_PutCh(scrRow, 15, 124, dimAttr)

        If r < NUM_ROOMS Then
            Dim rAttr As UByte = bgAttr
            If r = BrCurRoom Then
                If BrFocusPane = 1 Then
                    rAttr = selRoomAt
                    Scr_FillSpan(scrRow, 0, 14, 32, rAttr)
                Else
                    rAttr = actRoomAt
                End If
                Scr_PutCh(scrRow, 0, 62, rAttr)
            End If
            Scr_PutCh(scrRow, 1, CUByte(49 + r), rAttr)
            Scr_PutCh(scrRow, 2, 58, rAttr)
            Scr_WriteAt(scrRow, 3, RoomName(r), rAttr)
        ElseIf r = 9 Then
            Scr_WriteAt(scrRow, 1, @"Floor:", dimAttr)
        ElseIf r = 10 Then
            Scr_WriteAt(scrRow, 2, RoomFloorTag(BrCurRoom), infoAttr)
        ElseIf r = 12 Then
            Scr_WriteAt(scrRow, 1, @"Policy:", dimAttr)
        ElseIf r = 13 Then
            Scr_WriteAt(scrRow, 2, RoomPolicyTag(BrRoomPolicy), infoAttr)
        ElseIf r = 15 Then
            Scr_WriteAt(scrRow, 1, @"Focus:", dimAttr)
        ElseIf r = 16 Then
            If BrFocusPane = 1 Then
                Scr_WriteAt(scrRow, 2, @"ROOMS", MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK))
            Else
                Scr_WriteAt(scrRow, 2, @"FILES", MAKE_COLOR(COLOR_LGREEN, COLOR_BLACK))
            End If
        End If

        Dim fIdx As Integer = BrTopFile + r
        If fIdx < BrFileCount Then
            Dim fAttr As UByte = bgAttr
            If fIdx = BrSelFile And BrFocusPane = 0 Then
                fAttr = selFileAt
                Scr_FillSpan(scrRow, 16, ConCols - 1, 32, fAttr)
            End If
            Scr_WriteAt(scrRow, 17, Cast(ZString Ptr, @BrEntries(fIdx).NameBuf(0)), fAttr)
            Scr_WriteUIntAt(scrRow, sizeCol, BrEntries(fIdx).ByteSize, fAttr)

            Dim flg As UInteger = BrEntries(fIdx).Flags
            Dim fc As Integer = flagsCol
            If (flg And HFS_FLAG_READONLY) <> 0 Then
                Scr_WriteAt(scrRow, fc, @"[RO]", fAttr)
                fc += 5
            End If
            If (flg And HFS_FLAG_NO_EXEC) <> 0 Then
                Scr_WriteAt(scrRow, fc, @"[NOEX]", fAttr)
                fc += 7
            End If
            If (flg And HFS_FLAG_HIDDEN) <> 0 Then
                Scr_WriteAt(scrRow, fc, @"[HID]", fAttr)
            End If
        ElseIf r = 0 And BrFileCount = 0 Then
            Scr_WriteAt(scrRow, 17, @"(Room is empty)", dimAttr)
        End If
    Next

    ' Status / Selected File Bar (Row ConRows - 2)
    Dim stRow As Integer = ConRows - 2
    Scr_FillRow(stRow, 32, MAKE_COLOR(COLOR_BLACK, COLOR_BLACK))
    If BrStatusMsg(0) <> 0 Then
        Scr_WriteAt(stRow, 1, Cast(ZString Ptr, @BrStatusMsg(0)), MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK))
    ElseIf BrFileCount > 0 Then
        BuildPath(@BrPathA(0), BrCurRoom, @BrEntries(BrSelFile).NameBuf(0))
        Scr_WriteAt(stRow, 1, @"Selected: ", dimAttr)
        Scr_WriteAt(stRow, 11, Cast(ZString Ptr, @BrPathA(0)), infoAttr)
        Dim endCol As Integer = 11 + StrLen(@BrPathA(0))
        Scr_WriteAt(stRow, endCol + 2, @"(", dimAttr)
        Scr_WriteUIntAt(stRow, endCol + 3, BrEntries(BrSelFile).ByteSize, infoAttr)
        Scr_WriteAt(stRow, endCol + 10, @" B)", dimAttr)
    Else
        Scr_WriteAt(stRow, 1, @"Use 1-8 or Tab to switch Rooms.", dimAttr)
    End If

    ' Keybindings Bar (Row ConRows - 1)
    Dim botRow As Integer = ConRows - 1
    Scr_FillRow(botRow, 32, barAttr)
    Scr_WriteAt(botRow, 1, @"[1-8/Tab]Room [Enter]View [C]Copy [M]Move [D]Del [R]Ref [Q/Esc]Quit", barAttr)

    ' Draw simple inverted-color software mouse cursor cell
    If BrMouseX >= 0 And BrMouseX < ConCols And BrMouseY >= 0 And BrMouseY < ConRows Then
        Dim mOff As Integer = (BrMouseY * ConCols) + BrMouseX
        Dim mCell As UShort = BrScreen(mOff)
        Dim mCh As UByte = CUByte(mCell And &hFF)
        Dim mFg As UByte = CUByte((mCell Shr 8) And &h0F)
        Dim mBg As UByte = CUByte((mCell Shr 12) And &h07)
        BrScreen(mOff) = (Cast(UShort, MAKE_COLOR(mBg, mFg And &h07)) Shl 8) Or mCh
    End If

    SysSetCursor(botRow, ConCols - 1)
    SysBlitScreen(@BrScreen(0))
End Sub

' ============================================================================
' File Previewer (Safe Text & Binary .HXP/.DRV Header Inspector)
' ============================================================================
Sub PreviewSelectedFile()
    If BrFileCount <= 0 Then Exit Sub
    BuildPath(@BrPathA(0), BrCurRoom, @BrEntries(BrSelFile).NameBuf(0))
    Dim nRead As Integer = SysReadFile(@BrPathA(0), @BrIoBuf(0), HFS_MAX_BYTES)
    If nRead < 0 Then
        SetStatus(@"Error: Could not read file.")
        Exit Sub
    End If

    RefreshConsoleSize()

    Dim isHxp As Integer = 0
    Dim isDrv As Integer = 0
    If nRead >= 32 Then
        If BrIoBuf(0) = 72 And BrIoBuf(1) = 79 And BrIoBuf(2) = 77 And BrIoBuf(3) = 69 Then isHxp = 1
        If BrIoBuf(0) = 72 And BrIoBuf(1) = 68 And BrIoBuf(2) = 82 And BrIoBuf(3) = 86 Then isDrv = 1
    End If

    Dim barAttr As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim txtAttr As UByte = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    Dim hdrAttr As UByte = MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK)
    Dim dimAttr As UByte = MAKE_COLOR(COLOR_DGRAY, COLOR_BLACK)

    If isHxp <> 0 Or isDrv <> 0 Then
        Dim hdr As HxpBinHeader Ptr = Cast(HxpBinHeader Ptr, @BrIoBuf(0))
        Scr_Clear(txtAttr)
        Scr_FillRow(0, 32, barAttr)
        Scr_WriteAt(0, 1, @"BINARY PREVIEW | ", barAttr)
        Scr_WriteAt(0, 18, Cast(ZString Ptr, @BrPathA(0)), barAttr)
        Scr_WriteAt(0, ConCols - 18, @"Size: ", barAttr)
        Scr_WriteUIntAt(0, ConCols - 12, CUInt(nRead), barAttr)

        If isHxp <> 0 Then
            Scr_WriteAt(2, 2, @"Format:      Home Executable Program (.HXP / Magic: HOME)", hdrAttr)
        Else
            Scr_WriteAt(2, 2, @"Format:      Home Device Driver (.DRV / Magic: HDRV)", hdrAttr)
        End If
        Scr_WriteAt(3, 2, @"Version:     ", txtAttr) : Scr_WriteUIntAt(3, 15, CUInt(hdr->Version), txtAttr)
        Scr_WriteAt(4, 2, @"EntryOffset: ", txtAttr) : Scr_WriteHex32At(4, 15, hdr->EntryOffset, txtAttr)
        Scr_WriteAt(5, 2, @"CodeSize:    ", txtAttr) : Scr_WriteUIntAt(5, 15, hdr->CodeSize, txtAttr)
        Scr_WriteAt(6, 2, @"DataSize:    ", txtAttr) : Scr_WriteUIntAt(6, 15, hdr->DataSize, txtAttr)
        Scr_WriteAt(7, 2, @"BssSize:     ", txtAttr) : Scr_WriteUIntAt(7, 15, hdr->BssSize, txtAttr)
        If isHxp <> 0 Then
            Scr_WriteAt(8, 2, @"RoomPerms:   ", txtAttr) : Scr_WriteHex32At(8, 15, hdr->PermOrApi, txtAttr)
            Scr_WriteAt(9, 2, @"Priority:    ", txtAttr) : Scr_WriteUIntAt(9, 15, hdr->Priority, txtAttr)
        Else
            Scr_WriteAt(8, 2, @"ApiVersion:  ", txtAttr) : Scr_WriteUIntAt(8, 15, hdr->PermOrApi, txtAttr)
        End If

        Dim dumpRows As Integer = ConRows - 14
        If dumpRows > 24 Then dumpRows = 24
        If dumpRows < 8 Then dumpRows = 8
        Scr_WriteAt(11, 2, @"Leading bytes (Hex + ASCII):", hdrAttr)
        For rowIdx As Integer = 0 To dumpRows - 1
            Dim off As Integer = rowIdx * 16
            If off >= nRead Then Exit For
            Dim sRow As Integer = 12 + rowIdx
            Scr_WriteHex32At(sRow, 2, CUInt(off), dimAttr)
            For b As Integer = 0 To 15
                If off + b < nRead Then
                    Dim bv As UByte = BrIoBuf(off + b)
                    Scr_WriteHexByteAt(sRow, 14 + (b * 3), bv, txtAttr)
                    Dim ac As UByte = 46
                    If bv >= 32 And bv <= 126 Then ac = bv
                    Scr_PutCh(sRow, 63 + b, ac, txtAttr)
                End If
            Next
        Next

        Scr_FillRow(ConRows - 1, 32, barAttr)
        Scr_WriteAt(ConRows - 1, 1, @"Binary header preview | Press [Esc] or [Q] to return to Browser", barAttr)
        SysSetCursor(ConRows - 1, ConCols - 1)
        SysBlitScreen(@BrScreen(0))

        Do
            Dim k As UByte = SysGetKey()
            If k = 27 Or k = 113 Or k = 81 Or k = 10 Then Exit Do
            If k = 0 Then SysYield()
        Loop
        Exit Sub
    End If

    ' Text File Scrollable Preview
    Dim lineStarts(0 To 511) As Integer
    Dim lineCount As Integer = 1
    lineStarts(0) = 0
    For i As Integer = 0 To nRead - 1
        If BrIoBuf(i) = 10 And lineCount < 512 Then
            lineStarts(lineCount) = i + 1
            lineCount += 1
        End If
    Next

    Dim topLine As Integer = 0
    Do
        RefreshConsoleSize()
        Scr_Clear(txtAttr)
        Scr_FillRow(0, 32, barAttr)
        Scr_WriteAt(0, 1, @"VIEW | ", barAttr)
        Scr_WriteAt(0, 8, Cast(ZString Ptr, @BrPathA(0)), barAttr)
        Scr_WriteAt(0, ConCols - 24, @"Ln ", barAttr)
        Scr_WriteUIntAt(0, ConCols - 21, CUInt(topLine + 1), barAttr)
        Scr_WriteAt(0, ConCols - 16, @"/", barAttr)
        Scr_WriteUIntAt(0, ConCols - 15, CUInt(lineCount), barAttr)

        For vRow As Integer = 0 To BrViewRows - 1
            Dim lIdx As Integer = topLine + vRow
            If lIdx >= lineCount Then Exit For
            Dim pIdx As Integer = lineStarts(lIdx)
            Dim col As Integer = 0
            While pIdx < nRead And col < ConCols
                Dim ch As UByte = BrIoBuf(pIdx)
                If ch = 10 Then Exit While
                If ch = 13 Then
                    ' skip CR
                ElseIf ch = 9 Then
                    col += 4
                ElseIf ch >= 32 And ch <= 126 Then
                    Scr_PutCh(1 + vRow, col, ch, txtAttr)
                    col += 1
                Else
                    Scr_PutCh(1 + vRow, col, 46, dimAttr)
                    col += 1
                End If
                pIdx += 1
            Wend
        Next

        Scr_FillRow(ConRows - 1, 32, barAttr)
        Scr_WriteAt(ConRows - 1, 1, @"[Up/Dn/PgUp/PgDn] Scroll  [Home/End] Top/Bot  [Esc/Q] Back to Browser", barAttr)
        SysSetCursor(ConRows - 1, ConCols - 1)
        SysBlitScreen(@BrScreen(0))

        Dim k As UByte = 0
        While k = 0
            k = SysGetKey()
            If k = 0 Then SysYield()
        Wend

        If k = 27 Or k = 113 Or k = 81 Then
            Exit Do
        ElseIf k = KEY_ARROW_UP Then
            If topLine > 0 Then topLine -= 1
        ElseIf k = KEY_ARROW_DOWN Then
            If topLine + 1 < lineCount Then topLine += 1
        ElseIf k = KEY_PGUP Then
            topLine -= BrViewRows
            If topLine < 0 Then topLine = 0
        ElseIf k = KEY_PGDN Then
            topLine += BrViewRows
            If topLine >= lineCount Then topLine = lineCount - 1
        ElseIf k = KEY_HOME Then
            topLine = 0
        ElseIf k = KEY_END Then
            topLine = lineCount - BrViewRows
            If topLine < 0 Then topLine = 0
        End If
    Loop
End Sub

' ============================================================================
' File Operations: Copy, Move (including ENTRY: quarantine promotion), Delete
' ============================================================================
Sub DoDeleteSelected()
    If BrFileCount <= 0 Then Exit Sub
    If (BrRoomPolicy And RPOL_READONLY) <> 0 Then
        SetStatus(@"Denied: Room is Read-Only (cannot delete).")
        Exit Sub
    End If

    BuildPath(@BrPathA(0), BrCurRoom, @BrEntries(BrSelFile).NameBuf(0))
    SetStatus(@"Delete selected file? Press [Y] to confirm or any key to cancel.")
    RenderBrowser()

    Dim k As UByte = 0
    While k = 0
        k = SysGetKey()
        If k = 0 Then SysYield()
    Wend

    If k = 89 Or k = 121 Then
        If SysDeleteFile(@BrPathA(0)) = 0 Then
            SetStatus(@"Deleted file from HouseFS.")
            LoadCurrentRoom()
        Else
            SetStatus(@"Error: Delete failed (permission or disk error).")
        End If
    Else
        SetStatus(@"Delete cancelled.")
    End If
End Sub

Sub DoCopyOrMove(ByVal isMove As Integer)
    If BrFileCount <= 0 Then Exit Sub
    If isMove <> 0 And (BrRoomPolicy And RPOL_READONLY) <> 0 Then
        SetStatus(@"Denied: Cannot move out of a Read-Only Room (use Copy instead).")
        Exit Sub
    End If

    If isMove <> 0 Then
        SetStatus(@"MOVE to Room [2=BSMT 3=SHELF 4=DRAW 5=MEDIA 6=ATTIC 7=ENTRY 8=GAR, Esc]")
    Else
        SetStatus(@"COPY to Room [2=BSMT 3=SHELF 4=DRAW 5=MEDIA 6=ATTIC 7=ENTRY 8=GAR, Esc]")
    End If
    RenderBrowser()

    Dim k As UByte = 0
    While k = 0
        k = SysGetKey()
        If k = 0 Then SysYield()
    Wend

    If k = 27 Or k < 49 Or k > 56 Then
        SetStatus(@"Operation cancelled.")
        Exit Sub
    End If

    Dim dstRoom As Integer = CInt(k - 49)
    If dstRoom = ROOM_UTILITY Then
        SetStatus(@"Denied: UTILITY: is Read-Only.")
        Exit Sub
    End If
    If dstRoom = BrCurRoom Then
        SetStatus(@"Source and destination Room are identical.")
        Exit Sub
    End If

    BuildPath(@BrPathA(0), BrCurRoom, @BrEntries(BrSelFile).NameBuf(0))
    BuildPath(@BrPathB(0), dstRoom,   @BrEntries(BrSelFile).NameBuf(0))

    Dim nRead As Integer = SysReadFile(@BrPathA(0), @BrIoBuf(0), HFS_MAX_BYTES)
    If nRead < 0 Then
        SetStatus(@"Error: Failed reading source file.")
        Exit Sub
    End If

    Dim nWritten As Integer = SysWriteFile(@BrPathB(0), @BrIoBuf(0), CUInt(nRead))
    If nWritten < 0 Then
        SetStatus(@"Error: Failed writing destination file (Floor full or denied).")
        Exit Sub
    End If

    If isMove <> 0 Then
        SysDeleteFile(@BrPathA(0))
        LoadCurrentRoom()
        If BrCurRoom = ROOM_ENTRY Then
            SetStatus(@"Promoted file out of ENTRY: quarantine!")
        Else
            SetStatus(@"Moved file cleanly to destination Room.")
        End If
    Else
        SetStatus(@"Copied file cleanly to destination Room.")
    End If
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub ParseInitialRoom()
    BrCurRoom = ROOM_SHELF
    Dim aLen As Integer = SysGetArgs(@BrArgs(0), 63)
    If aLen <= 0 Then Exit Sub

    Dim endIdx As Integer = aLen - 1
    While endIdx >= 0 And (BrArgs(endIdx) = 32 Or BrArgs(endIdx) = 58)
        BrArgs(endIdx) = 0
        endIdx -= 1
    Wend

    If StrEqualsI(@BrArgs(0), @"UTILITY")  <> 0 Then BrCurRoom = ROOM_UTILITY
    If StrEqualsI(@BrArgs(0), @"BASEMENT") <> 0 Then BrCurRoom = ROOM_BASEMENT
    If StrEqualsI(@BrArgs(0), @"SHELF")    <> 0 Then BrCurRoom = ROOM_SHELF
    If StrEqualsI(@BrArgs(0), @"DRAWER")   <> 0 Then BrCurRoom = ROOM_DRAWER
    If StrEqualsI(@BrArgs(0), @"MEDIA")    <> 0 Then BrCurRoom = ROOM_MEDIA
    If StrEqualsI(@BrArgs(0), @"ATTIC")    <> 0 Then BrCurRoom = ROOM_ATTIC
    If StrEqualsI(@BrArgs(0), @"ENTRY")    <> 0 Then BrCurRoom = ROOM_ENTRY
    If StrEqualsI(@BrArgs(0), @"GARAGE")   <> 0 Then BrCurRoom = ROOM_GARAGE
End Sub

Sub hxp_main cdecl Alias "hxp_main" ()
    RefreshConsoleSize()
    BrFocusPane = 0
    BrSelFile = 0
    BrTopFile = 0
    BrStatusMsg(0) = 0

    ParseInitialRoom()
    LoadCurrentRoom()
    RenderBrowser()

    Dim ms As HxpMouseState
    Dim prevBtns As UInteger = 0
    Do
        Dim needRedraw As Integer = 0
        If SysGetMouse(@ms) > 0 Then
            If ms.X <> BrMouseX Or ms.Y <> BrMouseY Then
                BrMouseX = ms.X
                BrMouseY = ms.Y
                needRedraw = 1
            End If
            Dim newClick As UInteger = ms.Buttons And (Not prevBtns)
            prevBtns = ms.Buttons
            If (newClick And 2) <> 0 Then
                Exit Do ' Right-click exits browser
            ElseIf (newClick And 1) <> 0 Then
                If BrMouseY >= 3 And BrMouseY < 3 + BrListRows Then
                    Dim relRow As Integer = BrMouseY - 3
                    If BrMouseX < 15 And relRow < NUM_ROOMS Then
                        BrCurRoom = relRow
                        BrSelFile = 0
                        BrTopFile = 0
                        BrFocusPane = 1
                        LoadCurrentRoom()
                        needRedraw = 1
                    ElseIf BrMouseX >= 16 Then
                        Dim clickedFile As Integer = BrTopFile + relRow
                        If clickedFile < BrFileCount Then
                            If BrFocusPane = 0 And clickedFile = BrSelFile Then
                                PreviewSelectedFile()
                            Else
                                BrFocusPane = 0
                                BrSelFile = clickedFile
                            End If
                            needRedraw = 1
                        End If
                    End If
                End If
            End If
        End If

        Dim k As UByte = SysGetKey()
        If k = 0 Then
            If needRedraw <> 0 Then RenderBrowser()
            SysYield()
            Continue Do
        End If

        BrStatusMsg(0) = 0

        If k = 27 Or k = 17 Or k = 113 Or k = 81 Then
            Exit Do
        ElseIf k = 9 Then
            BrFocusPane = BrFocusPane Xor 1
        ElseIf k >= 49 And k <= 56 Then
            BrCurRoom = CInt(k - 49)
            BrSelFile = 0
            BrTopFile = 0
            BrFocusPane = 0
            LoadCurrentRoom()
        ElseIf k = KEY_ARROW_LEFT Then
            BrFocusPane = 1
        ElseIf k = KEY_ARROW_RIGHT Then
            BrFocusPane = 0
        ElseIf k = KEY_ARROW_UP Then
            If BrFocusPane = 1 Then
                BrCurRoom = (BrCurRoom + NUM_ROOMS - 1) Mod NUM_ROOMS
                BrSelFile = 0
                BrTopFile = 0
                LoadCurrentRoom()
            ElseIf BrSelFile > 0 Then
                BrSelFile -= 1
                If BrSelFile < BrTopFile Then BrTopFile = BrSelFile
            End If
        ElseIf k = KEY_ARROW_DOWN Then
            If BrFocusPane = 1 Then
                BrCurRoom = (BrCurRoom + 1) Mod NUM_ROOMS
                BrSelFile = 0
                BrTopFile = 0
                LoadCurrentRoom()
            ElseIf BrSelFile + 1 < BrFileCount Then
                BrSelFile += 1
                If BrSelFile >= BrTopFile + BrListRows Then BrTopFile = BrSelFile - BrListRows + 1
            End If
        ElseIf k = KEY_PGUP Then
            If BrFocusPane = 0 Then
                BrSelFile -= BrListRows
                If BrSelFile < 0 Then BrSelFile = 0
                If BrSelFile < BrTopFile Then BrTopFile = BrSelFile
            End If
        ElseIf k = KEY_PGDN Then
            If BrFocusPane = 0 And BrFileCount > 0 Then
                BrSelFile += BrListRows
                If BrSelFile >= BrFileCount Then BrSelFile = BrFileCount - 1
                If BrSelFile >= BrTopFile + BrListRows Then BrTopFile = BrSelFile - BrListRows + 1
            End If
        ElseIf k = 10 Or k = 118 Or k = 86 Then
            If BrFocusPane = 1 Then
                BrFocusPane = 0
            Else
                PreviewSelectedFile()
            End If
        ElseIf k = 99 Or k = 67 Then
            DoCopyOrMove(0)
        ElseIf k = 109 Or k = 77 Then
            DoCopyOrMove(1)
        ElseIf k = 100 Or k = 68 Or k = KEY_DELETE Then
            DoDeleteSelected()
        ElseIf k = 114 Or k = 82 Then
            LoadCurrentRoom()
            SetStatus(@"Refreshed Room directory.")
        End If

        RenderBrowser()
    Loop

    SysExit(0)
End Sub
