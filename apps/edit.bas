' ============================================================================
' Home Full-Screen Text Editor (UTILITY:EDIT.HXP)
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Dynamically adapts to 80x25 (TEXT) and 128x48 (CONSOLE=HIRES)
' ============================================================================

#define MAX_CON_COLS     128
#define MAX_CON_ROWS     48
#define MAX_CON_CELLS    6144

#define ED_MAX_LINES     144
#define ED_MAX_COLS      126
#define ED_LINE_STRIDE   128
#define HFS_MAX_BYTES    16384

' VGA 16-color helpers
#define COLOR_BLACK      0
#define COLOR_BLUE       1
#define COLOR_LGRAY      7
#define COLOR_DGRAY      8
#define COLOR_YELLOW     14
#define COLOR_WHITE      15
#define MAKE_COLOR(fg, bg) (((bg) Shl 4) Or ((fg) And &h0F))

' INT 0x80 Syscall Numbers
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
#define SYS_GET_CONSOLE_INFO 17

' Room Policy Bits
#define RPOL_READONLY        &h01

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

' ============================================================================
' Static Buffers (.bss — 0 bytes on disk, isolated per-task RAM)
' ============================================================================
Dim Shared EdLines(0 To ED_MAX_LINES - 1, 0 To ED_LINE_STRIDE - 1) As UByte
Dim Shared EdScreen(0 To MAX_CON_CELLS - 1) As UShort
Dim Shared EdIoBuf(0 To HFS_MAX_BYTES - 1) As UByte
Dim Shared EdPathBuf(0 To 63) As UByte
Dim Shared EdRoomPrefix(0 To 15) As UByte
Dim Shared EdStatusMsg(0 To 127) As UByte

Dim Shared ConCols As Integer
Dim Shared ConRows As Integer
Dim Shared EdViewRows As Integer
Dim Shared EdMaxLineCols As Integer

Dim Shared EdLineCount As Integer
Dim Shared EdCurLine As Integer
Dim Shared EdCurCol As Integer
Dim Shared EdTopLine As Integer
Dim Shared EdModified As UByte
Dim Shared EdReadOnly As UByte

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
    hxp_syscall3(SYS_BLIT_SCREEN, Cast(UInteger, bufPtr), CUInt(ConCols * ConRows), 0)
End Sub

Sub RefreshConsoleSize()
    Dim info As UInteger = CUInt(hxp_syscall3(SYS_GET_CONSOLE_INFO, 0, 0, 0))
    Dim c As Integer = CInt(info And &hFF)
    Dim r As Integer = CInt((info Shr 8) And &hFF)
    If c < 40 Or c > MAX_CON_COLS Then c = 80
    If r < 10 Or r > MAX_CON_ROWS Then r = 25
    ConCols = c
    ConRows = r
    EdViewRows = ConRows - 2
    EdMaxLineCols = ConCols - 2
    If EdMaxLineCols > ED_MAX_COLS Then EdMaxLineCols = ED_MAX_COLS
End Sub

' ============================================================================
' Freestanding String, Buffer & Screen Helpers
' ============================================================================
Sub MemCopy(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal count As Integer)
    For i As Integer = 0 To count - 1
        dst[i] = src[i]
    Next
End Sub

Function StrLen(ByVal s As UByte Ptr) As Integer
    Dim n As Integer = 0
    While s[n] <> 0
        n += 1
    Wend
    Return n
End Function

Sub Ed_SetStatus(ByVal msg As ZString Ptr)
    Dim src As UByte Ptr = Cast(UByte Ptr, msg)
    Dim i As Integer = 0
    While src[i] <> 0 And i < 126
        EdStatusMsg(i) = src[i]
        i += 1
    Wend
    EdStatusMsg(i) = 0
End Sub

Sub Scr_FillRow(ByVal row As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or ch
    Dim baseOff As Integer = row * ConCols
    For c As Integer = 0 To ConCols - 1
        EdScreen(baseOff + c) = cell
    Next
End Sub

Sub Scr_WriteAt(ByVal row As Integer, ByVal col As Integer, ByVal text As ZString Ptr, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim baseOff As Integer = row * ConCols
    Dim i As Integer = 0
    While p[i] <> 0 And (col + i) < ConCols
        If (col + i) >= 0 Then
            EdScreen(baseOff + col + i) = (Cast(UShort, attr) Shl 8) Or p[i]
        End If
        i += 1
    Wend
End Sub

Sub Scr_WriteUIntAt(ByVal row As Integer, ByVal col As Integer, ByVal num As UInteger, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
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
    Dim baseOff As Integer = row * ConCols
    Dim cPos As Integer = col
    For i As Integer = count - 1 To 0 Step -1
        If cPos >= 0 And cPos < ConCols Then
            EdScreen(baseOff + cPos) = (Cast(UShort, attr) Shl 8) Or digits(i)
        End If
        cPos += 1
    Next
End Sub

' ============================================================================
' Document Buffer & File I/O Helpers
' ============================================================================
Function Ed_LineLen(ByVal lineIdx As Integer) As Integer
    If lineIdx < 0 Or lineIdx >= EdLineCount Then Return 0
    Dim n As Integer = 0
    While n < ED_MAX_COLS And EdLines(lineIdx, n) <> 0
        n += 1
    Wend
    Return n
End Function

Sub Ed_ClearBuffer()
    For r As Integer = 0 To ED_MAX_LINES - 1
        EdLines(r, 0) = 0
    Next
    EdLineCount = 1
    EdCurLine = 0
    EdCurCol = 0
    EdTopLine = 0
    EdModified = 0
    EdStatusMsg(0) = 0
End Sub

Sub Ed_LoadFromBuf(ByVal byteLen As Integer)
    Ed_ClearBuffer()
    If byteLen <= 0 Then Exit Sub

    Dim r As Integer = 0
    Dim c As Integer = 0

    For i As Integer = 0 To byteLen - 1
        Dim ch As UByte = EdIoBuf(i)
        If ch = 13 Then
            ' skip CR
        ElseIf ch = 10 Then
            EdLines(r, c) = 0
            If r + 1 >= ED_MAX_LINES Then Exit For
            r += 1
            c = 0
        ElseIf ch = 9 Then
            For sp As Integer = 0 To 3
                If c < ED_MAX_COLS Then
                    EdLines(r, c) = 32
                    c += 1
                End If
            Next
        ElseIf ch >= 32 And ch <= 126 Then
            If c < ED_MAX_COLS Then
                EdLines(r, c) = ch
                c += 1
            End If
        End If
    Next
    EdLines(r, c) = 0
    EdLineCount = r + 1
    If EdLineCount < 1 Then EdLineCount = 1
End Sub

Function Ed_SaveFile() As Integer
    If EdReadOnly <> 0 Then
        Ed_SetStatus(@"Denied: Room is Read-Only (view only).")
        Return 0
    End If

    Dim outPos As Integer = 0
    For r As Integer = 0 To EdLineCount - 1
        Dim lLen As Integer = Ed_LineLen(r)
        For c As Integer = 0 To lLen - 1
            If outPos < HFS_MAX_BYTES - 2 Then
                EdIoBuf(outPos) = EdLines(r, c)
                outPos += 1
            End If
        Next
        If r < EdLineCount - 1 Or lLen > 0 Then
            If outPos < HFS_MAX_BYTES - 1 Then
                EdIoBuf(outPos) = 10
                outPos += 1
            End If
        End If
    Next

    Dim written As Integer = SysWriteFile(@EdPathBuf(0), @EdIoBuf(0), CUInt(outPos))
    If written >= 0 Then
        EdModified = 0
        Ed_SetStatus(@"Saved cleanly to HouseFS!")
        Return 1
    Else
        Ed_SetStatus(@"ERROR: Failed saving file (disk error or Floor full).")
        Return 0
    End If
End Function

Sub Ed_EnsureCursorVisible()
    If EdCurLine < 0 Then EdCurLine = 0
    If EdCurLine >= EdLineCount Then EdCurLine = EdLineCount - 1
    Dim lLen As Integer = Ed_LineLen(EdCurLine)
    If EdCurCol < 0 Then EdCurCol = 0
    If EdCurCol > lLen Then EdCurCol = lLen

    If EdCurLine < EdTopLine Then
        EdTopLine = EdCurLine
    ElseIf EdCurLine >= EdTopLine + EdViewRows Then
        EdTopLine = EdCurLine - EdViewRows + 1
    End If
End Sub

Sub Ed_Render()
    RefreshConsoleSize()
    Ed_EnsureCursorVisible()

    Dim barAttr   As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim textAttr  As UByte = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    Dim tildeAttr As UByte = MAKE_COLOR(COLOR_DGRAY, COLOR_BLACK)

    ' Row 0: Top Header Bar
    Scr_FillRow(0, 32, barAttr)
    Scr_WriteAt(0, 1, @"EDIT | ", barAttr)
    Scr_WriteAt(0, 8, Cast(ZString Ptr, @EdPathBuf(0)), barAttr)
    Dim colPos As Integer = 8 + StrLen(@EdPathBuf(0))
    If EdReadOnly <> 0 Then
        Scr_WriteAt(0, colPos + 1, @"[RO]", barAttr)
    ElseIf EdModified <> 0 Then
        Scr_WriteAt(0, colPos + 1, @"[MOD]", barAttr)
    End If

    Dim rightBase As Integer = ConCols - 24
    Scr_WriteAt(0, rightBase,      @"Ln ", barAttr)
    Scr_WriteUIntAt(0, rightBase + 3,  CUInt(EdCurLine + 1), barAttr)
    Scr_WriteAt(0, rightBase + 7,  @"/", barAttr)
    Scr_WriteUIntAt(0, rightBase + 8,  CUInt(EdLineCount), barAttr)
    Scr_WriteAt(0, rightBase + 14, @"Col ", barAttr)
    Scr_WriteUIntAt(0, rightBase + 18, CUInt(EdCurCol + 1), barAttr)

    ' Rows 1..(ConRows - 2): Document Viewport
    Dim blankCell As UShort = (Cast(UShort, textAttr) Shl 8) Or 32
    For viewRow As Integer = 0 To EdViewRows - 1
        Dim scrRow As Integer = viewRow + 1
        Dim rowOff As Integer = scrRow * ConCols
        Dim fileLine As Integer = EdTopLine + viewRow

        If fileLine < EdLineCount Then
            Dim lLen As Integer = Ed_LineLen(fileLine)
            Dim showLen As Integer = lLen
            If showLen > ConCols Then showLen = ConCols
            For c As Integer = 0 To showLen - 1
                EdScreen(rowOff + c) = (Cast(UShort, textAttr) Shl 8) Or EdLines(fileLine, c)
            Next
            For c As Integer = showLen To ConCols - 1
                EdScreen(rowOff + c) = blankCell
            Next
        Else
            EdScreen(rowOff) = (Cast(UShort, tildeAttr) Shl 8) Or 126
            For c As Integer = 1 To ConCols - 1
                EdScreen(rowOff + c) = blankCell
            Next
        End If
    Next

    ' Bottom Row: Status / Keybinding Bar
    Dim botRow As Integer = ConRows - 1
    Scr_FillRow(botRow, 32, barAttr)
    If EdStatusMsg(0) <> 0 Then
        Scr_WriteAt(botRow, 1, Cast(ZString Ptr, @EdStatusMsg(0)), MAKE_COLOR(COLOR_YELLOW, COLOR_BLUE))
    Else
        Scr_WriteAt(botRow, 1, @"[Ctrl+S]Save [Ctrl+K]Del [Ctrl+Q]Quit [Alt+N/Tab]Next [Alt+H]Main", barAttr)
    End If

    Dim curX As Integer = EdCurCol
    If curX >= ConCols Then curX = ConCols - 1
    SysSetCursor((EdCurLine - EdTopLine) + 1, curX)
    SysBlitScreen(@EdScreen(0))
End Sub

' ============================================================================
' Editing Operations
' ============================================================================
Sub Ed_InsertChar(ByVal ch As UByte)
    If EdReadOnly <> 0 Then
        Ed_SetStatus(@"Read-Only Room: cannot edit.")
        Exit Sub
    End If
    Dim lLen As Integer = Ed_LineLen(EdCurLine)
    If lLen >= EdMaxLineCols Then
        Ed_SetStatus(@"Line reached width limit.")
        Exit Sub
    End If
    For i As Integer = lLen To EdCurCol Step -1
        EdLines(EdCurLine, i + 1) = EdLines(EdCurLine, i)
    Next
    EdLines(EdCurLine, EdCurCol) = ch
    EdCurCol += 1
    EdModified = 1
End Sub

Sub Ed_SplitLine()
    If EdReadOnly <> 0 Then
        Ed_SetStatus(@"Read-Only Room: cannot edit.")
        Exit Sub
    End If
    If EdLineCount >= ED_MAX_LINES Then
        Ed_SetStatus(@"Max 144 lines reached.")
        Exit Sub
    End If

    For r As Integer = EdLineCount To EdCurLine + 2 Step -1
        MemCopy(@EdLines(r, 0), @EdLines(r - 1, 0), ED_LINE_STRIDE)
    Next
    EdLineCount += 1

    Dim lLen As Integer = Ed_LineLen(EdCurLine)
    Dim newCol As Integer = 0
    For i As Integer = EdCurCol To lLen - 1
        EdLines(EdCurLine + 1, newCol) = EdLines(EdCurLine, i)
        newCol += 1
    Next
    EdLines(EdCurLine + 1, newCol) = 0
    EdLines(EdCurLine, EdCurCol) = 0

    EdCurLine += 1
    EdCurCol = 0
    EdModified = 1
End Sub

Sub Ed_Backspace()
    If EdReadOnly <> 0 Then
        Ed_SetStatus(@"Read-Only Room: cannot edit.")
        Exit Sub
    End If
    If EdCurCol > 0 Then
        Dim lLen As Integer = Ed_LineLen(EdCurLine)
        For i As Integer = EdCurCol - 1 To lLen - 1
            EdLines(EdCurLine, i) = EdLines(EdCurLine, i + 1)
        Next
        EdCurCol -= 1
        EdModified = 1
    ElseIf EdCurLine > 0 Then
        Dim prevLen As Integer = Ed_LineLen(EdCurLine - 1)
        Dim curLen As Integer = Ed_LineLen(EdCurLine)
        If prevLen + curLen <= EdMaxLineCols Then
            For i As Integer = 0 To curLen
                EdLines(EdCurLine - 1, prevLen + i) = EdLines(EdCurLine, i)
            Next
            For r As Integer = EdCurLine To EdLineCount - 2
                MemCopy(@EdLines(r, 0), @EdLines(r + 1, 0), ED_LINE_STRIDE)
            Next
            EdLineCount -= 1
            EdLines(EdLineCount, 0) = 0
            EdCurLine -= 1
            EdCurCol = prevLen
            EdModified = 1
        Else
            Ed_SetStatus(@"Cannot join lines: combined length exceeds width limit.")
        End If
    End If
End Sub

Sub Ed_DeleteChar()
    If EdReadOnly <> 0 Then
        Ed_SetStatus(@"Read-Only Room: cannot edit.")
        Exit Sub
    End If
    Dim lLen As Integer = Ed_LineLen(EdCurLine)
    If EdCurCol < lLen Then
        For i As Integer = EdCurCol To lLen - 1
            EdLines(EdCurLine, i) = EdLines(EdCurLine, i + 1)
        Next
        EdModified = 1
    ElseIf EdCurLine + 1 < EdLineCount Then
        Dim nextLen As Integer = Ed_LineLen(EdCurLine + 1)
        If lLen + nextLen <= EdMaxLineCols Then
            For i As Integer = 0 To nextLen
                EdLines(EdCurLine, lLen + i) = EdLines(EdCurLine + 1, i)
            Next
            For r As Integer = EdCurLine + 1 To EdLineCount - 2
                MemCopy(@EdLines(r, 0), @EdLines(r + 1, 0), ED_LINE_STRIDE)
            Next
            EdLineCount -= 1
            EdLines(EdLineCount, 0) = 0
            EdModified = 1
        Else
            Ed_SetStatus(@"Cannot join lines: combined length exceeds width limit.")
        End If
    End If
End Sub

Sub Ed_DeleteCurrentLine()
    If EdReadOnly <> 0 Then
        Ed_SetStatus(@"Read-Only Room: cannot edit.")
        Exit Sub
    End If
    If EdLineCount <= 1 Then
        EdLines(0, 0) = 0
        EdCurCol = 0
        EdModified = 1
        Exit Sub
    End If
    For r As Integer = EdCurLine To EdLineCount - 2
        MemCopy(@EdLines(r, 0), @EdLines(r + 1, 0), ED_LINE_STRIDE)
    Next
    EdLineCount -= 1
    EdLines(EdLineCount, 0) = 0
    If EdCurLine >= EdLineCount Then EdCurLine = EdLineCount - 1
    EdCurCol = 0
    EdModified = 1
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
' Entry Point (Called from apps/hxp_crt.asm)
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    RefreshConsoleSize()

    Dim argLen As Integer = SysGetArgs(@EdPathBuf(0), 63)
    If argLen <= 0 Then
        WaitKeyAndExit(@"Usage: EDIT <ROOM:FILE>  (e.g. EDIT SHELF:NOTES.TXT)")
    End If

    Dim colonIdx As Integer = -1
    For i As Integer = 0 To argLen - 1
        If EdPathBuf(i) = 58 Then
            colonIdx = i
            Exit For
        End If
    Next
    If colonIdx <= 0 Or colonIdx > 14 Or EdPathBuf(colonIdx + 1) = 0 Then
        WaitKeyAndExit(@"Invalid path. Use <ROOM:FILE> (e.g. SHELF:NOTES.TXT).")
    End If

    For i As Integer = 0 To colonIdx
        EdRoomPrefix(i) = EdPathBuf(i)
    Next
    EdRoomPrefix(colonIdx + 1) = 0

    Dim rInfo As HxpFileInfo
    If SysGetFileInfo(@EdRoomPrefix(0), @rInfo) < 0 Then
        WaitKeyAndExit(@"Denied: Invalid Room or permission denied.")
    End If

    EdReadOnly = 0
    If (rInfo.Policy And RPOL_READONLY) <> 0 Then EdReadOnly = 1

    Dim nRead As Integer = SysReadFile(@EdPathBuf(0), @EdIoBuf(0), HFS_MAX_BYTES - 1)
    If nRead >= 32 And EdIoBuf(0) = 72 And EdIoBuf(1) = 79 And EdIoBuf(2) = 77 And EdIoBuf(3) = 69 Then
        WaitKeyAndExit(@"Denied: Cannot edit a binary .HXP executable.")
    End If
    If nRead < 0 And EdReadOnly <> 0 Then
        WaitKeyAndExit(@"Denied: Cannot create a new file in a Read-Only Room.")
    End If

    If nRead >= 0 Then
        Ed_LoadFromBuf(nRead)
        If EdReadOnly <> 0 Then
            Ed_SetStatus(@"Opened Read-Only. Alt+N/Tab: Next | Alt+H: Main> | Alt+T: TaskMgr")
        Else
            Ed_SetStatus(@"Loaded. Ctrl+S: Save | Ctrl+Q: Quit | Alt+N/Tab: Next")
        End If
    Else
        Ed_ClearBuffer()
        Ed_SetStatus(@"New file. Ctrl+S: Save | Ctrl+Q: Quit | Alt+N/Tab: Next")
    End If

    Ed_Render()

    Do
        Dim k As UByte = SysGetKey()
        If k = 0 Then
            SysYield()
            Continue Do
        End If

        EdStatusMsg(0) = 0

        If k = 19 Then ' Ctrl+S
            Ed_SaveFile()
        ElseIf k = 11 Then ' Ctrl+K
            Ed_DeleteCurrentLine()
        ElseIf k = 17 Or k = 27 Then ' Ctrl+Q or Esc
            If EdModified <> 0 And EdReadOnly = 0 Then
                Ed_SetStatus(@"Unsaved changes! [Y] Save & Exit | [N] Discard | [Esc] Cancel")
                Ed_Render()
                Dim confirmDone As Integer = 0
                While confirmDone = 0
                    Dim ck As UByte = SysGetKey()
                    If ck = 0 Then
                        SysYield()
                    ElseIf ck = 89 Or ck = 121 Then
                        If Ed_SaveFile() <> 0 Then
                            confirmDone = 2
                        Else
                            confirmDone = 1
                        End If
                    ElseIf ck = 78 Or ck = 110 Then
                        confirmDone = 2
                    ElseIf ck = 27 Or ck = 67 Or ck = 99 Then
                        EdStatusMsg(0) = 0
                        confirmDone = 1
                    End If
                Wend
                If confirmDone = 2 Then Exit Do
            Else
                Exit Do
            End If
        ElseIf k = KEY_ARROW_UP Then
            If EdCurLine > 0 Then EdCurLine -= 1
        ElseIf k = KEY_ARROW_DOWN Then
            If EdCurLine + 1 < EdLineCount Then EdCurLine += 1
        ElseIf k = KEY_ARROW_LEFT Then
            If EdCurCol > 0 Then
                EdCurCol -= 1
            ElseIf EdCurLine > 0 Then
                EdCurLine -= 1
                EdCurCol = Ed_LineLen(EdCurLine)
            End If
        ElseIf k = KEY_ARROW_RIGHT Then
            Dim lLen As Integer = Ed_LineLen(EdCurLine)
            If EdCurCol < lLen Then
                EdCurCol += 1
            ElseIf EdCurLine + 1 < EdLineCount Then
                EdCurLine += 1
                EdCurCol = 0
            End If
        ElseIf k = KEY_HOME Then
            EdCurCol = 0
        ElseIf k = KEY_END Then
            EdCurCol = Ed_LineLen(EdCurLine)
        ElseIf k = KEY_PGUP Then
            EdCurLine -= EdViewRows
            If EdCurLine < 0 Then EdCurLine = 0
        ElseIf k = KEY_PGDN Then
            EdCurLine += EdViewRows
            If EdCurLine >= EdLineCount Then EdCurLine = EdLineCount - 1
        ElseIf k = 8 Then
            Ed_Backspace()
        ElseIf k = KEY_DELETE Then
            Ed_DeleteChar()
        ElseIf k = 10 Then
            Ed_SplitLine()
        ElseIf k = 9 Then
            For sp As Integer = 0 To 3
                Ed_InsertChar(32)
            Next
        ElseIf k >= 32 And k <= 126 Then
            Ed_InsertChar(k)
        End If

        Ed_Render()
    Loop

    SysExit(0)
End Sub
