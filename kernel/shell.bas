' ============================================================================
' Home Main Shell (Task 0) - Milestone 5
' TeleBASIC-Style Command & Scripting Interpreter + Core Built-in Utilities
' Written cleanly from scratch in freestanding 32-bit FreeBASIC (Zero libc/libfb)
' ============================================================================

#define SHELL_HIST_MAX      12
#define TB_MAX_LINES        128
#define TB_LINE_LEN         72
#define TB_MAX_GOSUB        16
#define TB_MAX_FOR          8
#define TB_STR_COUNT        8
#define TB_STR_LEN          64
#define NOTE_BUF_MAX        4096

Type TbProgramLine
    LineNum As Integer
    Used    As UByte
    Text(0 To TB_LINE_LEN) As UByte
End Type

Type TbForFrame
    VarIdx   As Integer
    EndVal   As Integer
    StepVal  As Integer
    LoopSlot As Integer
End Type

' Shell Room Context, Line Editor & Command History (.bss)
Dim Shared ShellRoom As Integer                 ' -1 = Main>, 0..7 = Room>
Dim Shared InputCursor As UByte
Dim Shared HistBuf(0 To SHELL_HIST_MAX - 1, 0 To INPUT_MAX_LEN) As UByte
Dim Shared HistCount As Integer
Dim Shared HistHead As Integer
Dim Shared HistBrowse As Integer                ' -1 = not browsing

' TeleBASIC Program Store & Runtime State (.bss)
Dim Shared TbLines(0 To TB_MAX_LINES - 1) As TbProgramLine
Dim Shared TbIntVars(0 To 25) As Integer        ' A..Z
Dim Shared TbStrVars(0 To TB_STR_COUNT - 1, 0 To TB_STR_LEN) As UByte ' A$..H$
Dim Shared TbGosubStack(0 To TB_MAX_GOSUB - 1) As Integer
Dim Shared TbGosubSp As Integer
Dim Shared TbForStack(0 To TB_MAX_FOR - 1) As TbForFrame
Dim Shared TbForSp As Integer
Dim Shared TbRunning As UByte
Dim Shared TbBreakFlag As UByte
Dim Shared TbCurSlot As Integer
Dim Shared TbNextSlot As Integer
Dim Shared TbErrFlag As UByte

' Expression Parser Cursor
Dim Shared TbExprPtr As UByte Ptr
Dim Shared TbExprIdx As Integer

' Interactive Multi-Line NOTE Writer Buffer (.bss)
Dim Shared NoteBuf(0 To NOTE_BUF_MAX) As UByte

' Forward Declarations
Declare Sub VCon_PrintInt(ByVal taskId As Integer, ByVal num As Integer)
Declare Sub Shell_ExecuteLine(ByVal linePtr As UByte Ptr, ByRef outFocusTask As Integer)

Declare Function Tb_EvalExpr() As Integer
Declare Sub Tb_ExecStatement(ByVal stmtPtr As UByte Ptr, ByVal isDirect As Integer, ByRef outFocusTask As Integer)

' ============================================================================
' Low-Level String, Character & Signed Integer Helpers
' ============================================================================
Function CharToUpper(ByVal ch As UByte) As UByte
    If ch >= 97 And ch <= 122 Then Return ch - 32
    Return ch
End Function

Function IsDigitCh(ByVal ch As UByte) As Integer
    If ch >= 48 And ch <= 57 Then Return 1
    Return 0
End Function

Function IsAlphaCh(ByVal ch As UByte) As Integer
    Dim u As UByte = CharToUpper(ch)
    If u >= 65 And u <= 90 Then Return 1
    Return 0
End Function

Function SkipSpaces(ByVal p As UByte Ptr) As UByte Ptr
    While p[0] = 32 Or p[0] = 9
        p += 1
    Wend
    Return p
End Function

Sub TrimTrailingSpaces(ByVal buf As UByte Ptr)
    Dim nLen As Integer = CInt(StrLenUB(buf))
    While nLen > 0 And (buf[nLen - 1] = 32 Or buf[nLen - 1] = 9 Or buf[nLen - 1] = 13)
        nLen -= 1
        buf[nLen] = 0
    Wend
End Sub

Function StrEndsWithI(ByVal s As UByte Ptr, ByVal suffix As ZString Ptr) As Integer
    Dim sLen As Integer = CInt(StrLenUB(s))
    Dim sufPtr As UByte Ptr = Cast(UByte Ptr, suffix)
    Dim sufLen As Integer = CInt(StrLenUB(sufPtr))
    If sufLen = 0 Or sLen < sufLen Then Return 0
    Dim baseOff As Integer = sLen - sufLen
    For i As Integer = 0 To sufLen - 1
        If CharToUpper(s[baseOff + i]) <> CharToUpper(sufPtr[i]) Then Return 0
    Next
    Return 1
End Function

Function StrContainsI(ByVal hay As UByte Ptr, ByVal hayLen As Integer, ByVal needle As UByte Ptr) As Integer
    Dim nLen As Integer = CInt(StrLenUB(needle))
    If nLen = 0 Then Return 1
    If hayLen < nLen Then Return 0
    For i As Integer = 0 To hayLen - nLen
        Dim matched As Integer = 1
        For j As Integer = 0 To nLen - 1
            If CharToUpper(hay[i + j]) <> CharToUpper(needle[j]) Then
                matched = 0
                Exit For
            End If
        Next
        If matched <> 0 Then Return 1
    Next
    Return 0
End Function

Function ParseIntToken(ByVal p As UByte Ptr, ByRef outVal As Integer, ByRef outConsumed As Integer) As Integer
    Dim idx As Integer = 0
    While p[idx] = 32 Or p[idx] = 9
        idx += 1
    Wend
    Dim isNeg As Integer = 0
    If p[idx] = 45 Then
        isNeg = 1
        idx += 1
    ElseIf p[idx] = 43 Then
        idx += 1
    End If
    If IsDigitCh(p[idx]) = 0 Then
        outConsumed = 0
        Return 0
    End If
    Dim acc As Integer = 0
    While IsDigitCh(p[idx]) <> 0
        acc = (acc * 10) + CInt(p[idx] - 48)
        idx += 1
    Wend
    If isNeg <> 0 Then acc = -acc
    outVal = acc
    outConsumed = idx
    Return 1
End Function

Sub VCon_PrintInt(ByVal taskId As Integer, ByVal num As Integer)
    If num < 0 Then
        VCon_PutChar(taskId, 45)
        If num = -2147483648 Then
            VCon_Print(taskId, @"2147483648")
            Exit Sub
        End If
        VCon_PrintUInt(taskId, CUInt(-num))
    Else
        VCon_PrintUInt(taskId, CUInt(num))
    End If
End Sub

Sub VCon_PrintUInt2(ByVal taskId As Integer, ByVal num As UInteger)
    If num < 10 Then VCon_PutChar(taskId, 48)
    VCon_PrintUInt(taskId, num)
End Sub

' ============================================================================
' Context-Aware Prompt, Row 24 Line Editor & Command History
' ============================================================================
Sub Shell_Init()
    ShellRoom = -1
    InputLen = 0
    InputCursor = 0
    HistCount = 0
    HistHead = 0
    HistBrowse = -1
    TbRunning = 0
    TbBreakFlag = 0
    TbGosubSp = 0
    TbForSp = 0
    For i As Integer = 0 To TB_MAX_LINES - 1
        TbLines(i).Used = 0
        TbLines(i).LineNum = 0
        TbLines(i).Text(0) = 0
    Next
    For i As Integer = 0 To 25
        TbIntVars(i) = 0
    Next
    For i As Integer = 0 To TB_STR_COUNT - 1
        TbStrVars(i, 0) = 0
    Next
End Sub

Function Shell_GetPromptText(ByVal outBuf As UByte Ptr) As UByte
    If ShellRoom < 0 Then
        outBuf[0] = 77 : outBuf[1] = 97 : outBuf[2] = 105 : outBuf[3] = 110
        outBuf[4] = 62 : outBuf[5] = 32 : outBuf[6] = 0
        Return 6
    End If
    Dim rName As UByte Ptr = Cast(UByte Ptr, Room_GetName(ShellRoom))
    Dim idx As Integer = 0
    While rName[idx] <> 0 And rName[idx] <> 58 And idx < 12
        outBuf[idx] = rName[idx]
        idx += 1
    Wend
    outBuf[idx] = 62 : idx += 1
    outBuf[idx] = 32 : idx += 1
    outBuf[idx] = 0
    Return CUByte(idx)
End Function

Function Shell_GetPromptLen() As UByte
    Dim tmp(0 To 15) As UByte
    Return Shell_GetPromptText(@tmp(0))
End Function

Sub Shell_PrintPrompt()
    Dim tmp(0 To 15) As UByte
    Shell_GetPromptText(@tmp(0))
    VCon_Print(0, Cast(ZString Ptr, @tmp(0)))
End Sub

Sub Shell_RedrawInputLine()
    Dim cols As Integer = CInt(ConCols)
    Dim actRow As Integer = CInt(ConActiveRow)
    Dim pBuf(0 To 15) As UByte
    Dim pLen As Integer = CInt(Shell_GetPromptText(@pBuf(0)))
    Dim buf As UShort Ptr = Tasks(0).VConBuf
    Dim attr As UShort = Cast(UShort, Tasks(0).VConAttr) Shl 8
    Dim rowOff As Integer = actRow * cols

    For c As Integer = 0 To pLen - 1
        buf[rowOff + c] = attr Or pBuf(c)
    Next
    Dim maxShow As Integer = cols - 1 - pLen
    Dim showLen As Integer = CInt(InputLen)
    If showLen > maxShow Then showLen = maxShow
    For c As Integer = 0 To showLen - 1
        buf[rowOff + pLen + c] = attr Or InputBuf(c)
    Next
    For c As Integer = pLen + showLen To cols - 1
        buf[rowOff + c] = attr Or 32
    Next

    Dim curCol As Integer = pLen + CInt(InputCursor)
    If curCol >= cols Then curCol = cols - 1
    Tasks(0).VConCol = CUByte(curCol)

    If FocusedTask = 0 And TaskMgrOpen = 0 Then
        If HiResActive <> 0 Then
            For c As Integer = 0 To cols - 1
                HiRes_DrawCell(actRow, c, buf[rowOff + c])
            Next
            HiRes_DrawCursor(ConActiveRow, Tasks(0).VConCol)
        Else
            Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
            For c As Integer = 0 To cols - 1
                vga[rowOff + c] = buf[rowOff + c]
            Next
            Vga_SetCursor(ConActiveRow, Tasks(0).VConCol)
        End If
    End If
End Sub

Sub Shell_HistoryAdd(ByVal linePtr As UByte Ptr)
    If linePtr[0] = 0 Then Exit Sub
    If HistCount > 0 Then
        Dim lastIdx As Integer = (HistHead + SHELL_HIST_MAX - 1) Mod SHELL_HIST_MAX
        If StrEqualsUB(@HistBuf(lastIdx, 0), linePtr) <> 0 Then Exit Sub
    End If
    Dim i As Integer = 0
    While linePtr[i] <> 0 And i < INPUT_MAX_LEN
        HistBuf(HistHead, i) = linePtr[i]
        i += 1
    Wend
    HistBuf(HistHead, i) = 0
    HistHead = (HistHead + 1) Mod SHELL_HIST_MAX
    If HistCount < SHELL_HIST_MAX Then HistCount += 1
End Sub

Sub Shell_HistoryRecall(ByVal delta As Integer)
    If HistCount = 0 Then Exit Sub
    If delta < 0 Then
        If HistBrowse < 0 Then
            HistBrowse = 0
        ElseIf HistBrowse < HistCount - 1 Then
            HistBrowse += 1
        End If
    Else
        If HistBrowse < 0 Then Exit Sub
        HistBrowse -= 1
    End If

    If HistBrowse < 0 Then
        InputLen = 0
        InputCursor = 0
        InputBuf(0) = 0
        Shell_RedrawInputLine()
        Exit Sub
    End If

    Dim slot As Integer = (HistHead - 1 - HistBrowse + SHELL_HIST_MAX * 2) Mod SHELL_HIST_MAX
    Dim i As Integer = 0
    While HistBuf(slot, i) <> 0 And i < INPUT_MAX_LEN
        InputBuf(i) = HistBuf(slot, i)
        i += 1
    Wend
    InputBuf(i) = 0
    InputLen = CUByte(i)
    InputCursor = InputLen
    Shell_RedrawInputLine()
End Sub

Sub Shell_HandleEditorKey(ByVal keyByte As UByte)
    Dim pLen As Integer = CInt(Shell_GetPromptLen())
    Dim maxEditable As Integer = CInt(ConCols) - 1 - pLen
    If maxEditable > INPUT_MAX_LEN Then maxEditable = INPUT_MAX_LEN

    If keyByte = KEY_ARROW_UP Then
        Shell_HistoryRecall(-1)
    ElseIf keyByte = KEY_ARROW_DOWN Then
        Shell_HistoryRecall(1)
    ElseIf keyByte = KEY_ARROW_LEFT Then
        If InputCursor > 0 Then
            InputCursor -= 1
            Shell_RedrawInputLine()
        End If
    ElseIf keyByte = KEY_ARROW_RIGHT Then
        If InputCursor < InputLen Then
            InputCursor += 1
            Shell_RedrawInputLine()
        End If
    ElseIf keyByte = KEY_HOME Then
        InputCursor = 0
        Shell_RedrawInputLine()
    ElseIf keyByte = KEY_END Then
        InputCursor = InputLen
        Shell_RedrawInputLine()
    ElseIf keyByte = 8 Then
        If InputCursor > 0 Then
            For i As Integer = CInt(InputCursor) - 1 To CInt(InputLen) - 2
                InputBuf(i) = InputBuf(i + 1)
            Next
            InputLen -= 1
            InputCursor -= 1
            InputBuf(InputLen) = 0
            Shell_RedrawInputLine()
        End If
    ElseIf keyByte = KEY_DELETE Then
        If InputCursor < InputLen Then
            For i As Integer = CInt(InputCursor) To CInt(InputLen) - 2
                InputBuf(i) = InputBuf(i + 1)
            Next
            InputLen -= 1
            InputBuf(InputLen) = 0
            Shell_RedrawInputLine()
        End If
    ElseIf keyByte = 3 Then
        VCon_PrintLine(0, @"^C")
        InputLen = 0
        InputCursor = 0
        InputBuf(0) = 0
        HistBrowse = -1
        Shell_PrintPrompt()
    ElseIf keyByte = 10 Then
        InputBuf(InputLen) = 0
        VCon_NewLine(0)
        HistBrowse = -1
        Dim focusAfter As Integer = -1
        If InputLen > 0 Then
            Shell_HistoryAdd(@InputBuf(0))
            Shell_ExecuteLine(@InputBuf(0), focusAfter)
        End If
        InputLen = 0
        InputCursor = 0
        InputBuf(0) = 0
        Shell_PrintPrompt()
        If focusAfter > 0 Then
            Console_SwitchFocus(focusAfter)
        End If
    ElseIf keyByte >= 32 And keyByte <= 126 Then
        If CInt(InputLen) < maxEditable Then
            If InputCursor = InputLen Then
                InputBuf(InputLen) = keyByte
                InputLen += 1
                InputCursor += 1
                InputBuf(InputLen) = 0
                VCon_PutChar(0, keyByte)
            Else
                For i As Integer = CInt(InputLen) To CInt(InputCursor) + 1 Step -1
                    InputBuf(i) = InputBuf(i - 1)
                Next
                InputBuf(InputCursor) = keyByte
                InputLen += 1
                InputCursor += 1
                InputBuf(InputLen) = 0
                Shell_RedrawInputLine()
            End If
        End If
    End If
End Sub

' ============================================================================
' Context-Aware Path Resolution & Room Navigation
' ============================================================================
Function Shell_ResolvePath(ByVal argPtr As UByte Ptr, ByRef outRoomId As Integer, ByVal outFile As UByte Ptr) As Integer
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If p[0] = 0 Then Return 0

    If HouseFS_ParsePath(p, outRoomId, outFile) <> 0 Then
        Return 1
    End If

    If ShellRoom >= 0 Then
        outRoomId = ShellRoom
        Dim idx As Integer = 0
        While p[idx] <> 0 And p[idx] <> 32 And p[idx] <> 9 And idx < 31
            outFile[idx] = CharToUpper(p[idx])
            idx += 1
        Wend
        outFile[idx] = 0
        If outFile[0] <> 0 Then Return 1
    End If

    Return 0
End Function

Function Shell_CountRoomFiles(ByVal roomId As Integer) As Integer
    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Or Floors(floorIdx).Mounted = 0 Then Return 0
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return 0
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    Dim cnt As Integer = 0
    For i As Integer = 0 To (CInt(Floors(floorIdx).DirSectorCount) * 8) - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            cnt += 1
        End If
    Next
    Return cnt
End Function

' ============================================================================
' Milestone 5 Core Built-in Utilities (LOOK, GO, COPY, APPEND, FIND, NOTE, COLOR)
' ============================================================================
Sub Cmd_LookRooms(ByVal showHidden As Integer)
    VCon_PrintLine(0, @"ROOM       FLOOR     FILES  POLICY")
    For r As Integer = 0 To NUM_ROOMS - 1
        Dim pol As UByte = Room_GetPolicy(r)
        If showHidden = 0 And (pol And RPOL_HIDDEN) <> 0 Then Continue For

        Dim rName As ZString Ptr = Room_GetName(r)
        Dim rLen As Integer = CInt(StrLenUB(Cast(UByte Ptr, rName)))
        VCon_Print(0, rName)
        For pad As Integer = rLen To 10
            VCon_PutChar(0, 32)
        Next

        Dim fIdx As Integer = Room_GetFloor(r)
        Dim fName As ZString Ptr = Cast(ZString Ptr, @Floors(fIdx).FloorName(0))
        Dim fLen As Integer = CInt(StrLenUB(Cast(UByte Ptr, fName)))
        VCon_Print(0, fName)
        For pad As Integer = fLen To 9
            VCon_PutChar(0, 32)
        Next

        Dim fCnt As Integer = Shell_CountRoomFiles(r)
        VCon_PrintUInt(0, CUInt(fCnt))
        If fCnt < 10 Then
            VCon_Print(0, @"      ")
        Else
            VCon_Print(0, @"     ")
        End If

        If (pol And RPOL_QUARANTINE) <> 0 Then
            VCon_PrintLine(0, @"Quarantine, No-Exec (incoming)")
        ElseIf (pol And RPOL_READONLY) <> 0 Then
            VCon_PrintLine(0, @"Read-Only, Executable (system)")
        ElseIf (pol And RPOL_HIDDEN) <> 0 Then
            VCon_PrintLine(0, @"Hidden, Read/Write, Executable")
        ElseIf (pol And RPOL_NO_EXEC) <> 0 Then
            VCon_PrintLine(0, @"Read/Write, No-Exec")
        Else
            VCon_PrintLine(0, @"Read/Write, Executable")
        End If
    Next
    If showHidden = 0 Then
        VCon_PrintLine(0, @"(BASEMENT: is hidden by default; use 'LOOK ALL' or 'LOOK BASEMENT:')")
    End If
End Sub

Sub Cmd_LookFile(ByVal roomId As Integer, ByVal fileName As UByte Ptr)
    Dim fd As Integer = HouseFS_StreamOpen(roomId, fileName, HFS_MODE_READ, 0, 0)
    If fd < 0 Then
        VCon_PrintLine(0, @"File not found.")
        Exit Sub
    End If
    Dim totalBytes As UInteger = HfsHandles(fd).FileSize
    Dim nRead As Integer = HouseFS_StreamRead(fd, @FileIoBuf(0), 4096)
    If nRead >= 32 And FileIoBuf(0) = 72 And FileIoBuf(1) = 79 And FileIoBuf(2) = 77 And FileIoBuf(3) = 69 Then
        Dim hdr As HxpHeader Ptr = Cast(HxpHeader Ptr, @FileIoBuf(0))
        VCon_Print(0, @"[.HXP Binary] ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_Print(0, Cast(ZString Ptr, fileName))
        VCon_Print(0, @" | ")
        VCon_PrintUInt(0, totalBytes)
        VCon_Print(0, @" B | Entry=+")
        VCon_PrintUInt(0, hdr->EntryOffset)
        VCon_Print(0, @" | Perms=")
        VCon_PrintHex(0, CUInt(hdr->RoomPermissions))
        VCon_NewLine(0)
        VCon_PrintLine(0, @"Use 'RUN <FILE>' to execute.")
        HouseFS_StreamClose(fd)
        Exit Sub
    End If

    Dim lastCh As UByte = 0
    While nRead > 0
        For i As Integer = 0 To nRead - 1
            Dim ch As UByte = FileIoBuf(i)
            lastCh = ch
            If ch = 10 Then
                VCon_NewLine(0)
            ElseIf ch = 13 Then
                ' skip CR
            ElseIf ch = 9 Then
                VCon_Print(0, @"    ")
            ElseIf ch >= 32 And ch <= 126 Then
                VCon_PutChar(0, ch)
            Else
                VCon_PutChar(0, 46)
            End If
        Next
        nRead = HouseFS_StreamRead(fd, @FileIoBuf(0), 4096)
    Wend
    HouseFS_StreamClose(fd)
    If totalBytes = 0 Or lastCh <> 10 Then
        VCon_NewLine(0)
    End If
End Sub

Sub Cmd_Look(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)

    If p[0] = 0 Then
        If ShellRoom < 0 Then
            Cmd_LookRooms(0)
        Else
            Dim rName As ZString Ptr = Room_GetName(ShellRoom)
            Cmd_Dir(Cast(UByte Ptr, rName))
        End If
        Exit Sub
    End If

    If StrEqualsI(p, @"all") <> 0 Then
        Cmd_LookRooms(1)
        Exit Sub
    End If

    If StrEqualsI(p, @"rooms") <> 0 Then
        Cmd_LookRooms(0)
        Exit Sub
    End If

    ' Support GARAGE: physical drive inspection (LOOK C:, LOOK D:, LOOK E:, LOOK F:)
    If IsAlphaCh(p[0]) <> 0 And p[1] = 58 And p[2] = 0 Then
        Cmd_LookDrive(p[0])
        Exit Sub
    End If

    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If HouseFS_ParsePath(p, roomId, @fileName(0)) <> 0 Then
        If fileName(0) = 0 Then
            Cmd_Dir(Cast(UByte Ptr, Room_GetName(roomId)))
        Else
            Cmd_LookFile(roomId, @fileName(0))
        End If
        Exit Sub
    End If

    roomId = Room_NameToId(p)
    If roomId >= 0 Then
        Cmd_Dir(Cast(UByte Ptr, Room_GetName(roomId)))
        Exit Sub
    End If

    If ShellRoom >= 0 Then
        If Shell_ResolvePath(p, roomId, @fileName(0)) <> 0 Then
            Cmd_LookFile(roomId, @fileName(0))
            Exit Sub
        End If
    End If

    VCon_PrintLine(0, @"Usage: LOOK [ALL | ROOM: | ROOM:FILE]  (alias: L)")
End Sub

Sub Cmd_Go(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If p[0] = 0 Or StrEqualsI(p, @"main") <> 0 Or StrEqualsI(p, @"home") <> 0 Or StrEqualsI(p, @"/") <> 0 Then
        ShellRoom = -1
        VCon_PrintLine(0, @"Returned to Main Room.")
        Exit Sub
    End If

    Dim roomId As Integer = -1
    Dim dummy(0 To 31) As UByte
    If HouseFS_ParsePath(p, roomId, @dummy(0)) = 0 Then
        roomId = Room_NameToId(p)
    End If

    If roomId < 0 Then
        VCon_PrintLine(0, @"Unknown Room. Try: GO SHELF, GO DRAWER, GO UTILITY, or GO MAIN.")
        Exit Sub
    End If

    ShellRoom = roomId
    VCon_Print(0, @"Entered Room ")
    VCon_PrintLine(0, Room_GetName(roomId))
End Sub

Sub Cmd_Copy(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    Dim spIdx As Integer = -1
    Dim i As Integer = 0
    While p[i] <> 0
        If p[i] = 32 Then
            spIdx = i
            Exit While
        End If
        i += 1
    Wend

    If spIdx <= 0 Or p[spIdx + 1] = 0 Then
        VCon_PrintLine(0, @"Usage: COPY <SRC> <DST>  (e.g. COPY SHELF:NOTES.TXT ATTIC:NOTES.TXT)")
        Exit Sub
    End If

    Dim srcTok(0 To 47) As UByte
    Dim cLen As Integer = spIdx
    If cLen > 47 Then cLen = 47
    For k As Integer = 0 To cLen - 1
        srcTok(k) = p[k]
    Next
    srcTok(cLen) = 0

    Dim srcRoom As Integer = -1
    Dim dstRoom As Integer = -1
    Dim srcFile(0 To 31) As UByte
    Dim dstFile(0 To 31) As UByte

    If Shell_ResolvePath(@srcTok(0), srcRoom, @srcFile(0)) = 0 Or srcFile(0) = 0 Then
        VCon_PrintLine(0, @"Invalid source path.")
        Exit Sub
    End If
    If Shell_ResolvePath(SkipSpaces(p + spIdx + 1), dstRoom, @dstFile(0)) = 0 Or dstFile(0) = 0 Then
        VCon_PrintLine(0, @"Invalid destination path.")
        Exit Sub
    End If
    If (Room_GetPolicy(dstRoom) And RPOL_READONLY) <> 0 Then
        VCon_PrintLine(0, @"Denied: Destination Room is Read-Only.")
        Exit Sub
    End If

    Dim sFd As Integer = HouseFS_StreamOpen(srcRoom, @srcFile(0), HFS_MODE_READ, 0, 0)
    If sFd < 0 Then
        VCon_PrintLine(0, @"Source file not found.")
        Exit Sub
    End If
    Dim dFd As Integer = HouseFS_StreamOpen(dstRoom, @dstFile(0), HFS_MODE_WRITE, HfsHandles(sFd).FileSize, 0)
    If dFd < 0 Then
        HouseFS_StreamClose(sFd)
        VCon_PrintLine(0, @"Copy failed (disk error or Floor full).")
        Exit Sub
    End If
    Dim copyOk As Integer = 1
    Do
        Dim n As Integer = HouseFS_StreamRead(sFd, @FileIoBuf(0), 4096)
        If n < 0 Then copyOk = 0 : Exit Do
        If n = 0 Then Exit Do
        If HouseFS_StreamWrite(dFd, @FileIoBuf(0), CUInt(n)) <> n Then copyOk = 0 : Exit Do
    Loop
    HouseFS_StreamClose(sFd)
    If copyOk = 0 Or HouseFS_StreamClose(dFd) <> 0 Then
        VCon_PrintLine(0, @"Copy failed (disk error or Floor full).")
        Exit Sub
    End If

    VCon_Print(0, @"Copied ")
    VCon_Print(0, Room_GetName(srcRoom))
    VCon_Print(0, Cast(ZString Ptr, @srcFile(0)))
    VCon_Print(0, @" -> ")
    VCon_Print(0, Room_GetName(dstRoom))
    VCon_PrintLine(0, Cast(ZString Ptr, @dstFile(0)))
End Sub

Sub Cmd_Append(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    Dim spIdx As Integer = -1
    Dim i As Integer = 0
    While p[i] <> 0
        If p[i] = 32 Then
            spIdx = i
            Exit While
        End If
        i += 1
    Wend

    If spIdx <= 0 Or p[spIdx + 1] = 0 Then
        VCon_PrintLine(0, @"Usage: APPEND <ROOM:FILE> <text>")
        Exit Sub
    End If

    Dim pathTok(0 To 47) As UByte
    Dim cLen As Integer = spIdx
    If cLen > 47 Then cLen = 47
    For k As Integer = 0 To cLen - 1
        pathTok(k) = p[k]
    Next
    pathTok(cLen) = 0

    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If Shell_ResolvePath(@pathTok(0), roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: APPEND <ROOM:FILE> <text>")
        Exit Sub
    End If
    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then
        VCon_PrintLine(0, @"Denied: Room is Read-Only.")
        Exit Sub
    End If

    Dim existingLen As Integer = HouseFS_ReadFile(roomId, @fileName(0), @FileIoBuf(0), HFS_MAX_FILE_BYTES - 128)
    If existingLen < 0 Then existingLen = 0
    If existingLen > 0 And FileIoBuf(existingLen - 1) <> 10 Then
        FileIoBuf(existingLen) = 10
        existingLen += 1
    End If

    Dim textPtr As UByte Ptr = p + spIdx + 1
    Dim addLen As Integer = CInt(StrLenUB(textPtr))
    If existingLen + addLen + 1 >= HFS_MAX_FILE_BYTES Then
        VCon_PrintLine(0, @"File too large to append.")
        Exit Sub
    End If
    For k As Integer = 0 To addLen - 1
        FileIoBuf(existingLen + k) = textPtr[k]
    Next
    existingLen += addLen
    FileIoBuf(existingLen) = 10
    existingLen += 1

    If HouseFS_WriteFile(roomId, @fileName(0), @FileIoBuf(0), CUInt(existingLen)) <> 0 Then
        VCon_Print(0, @"Appended to ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_Print(0, Cast(ZString Ptr, @fileName(0)))
        VCon_Print(0, @" (now ")
        VCon_PrintUInt(0, CUInt(existingLen))
        VCon_PrintLine(0, @" B)")
    Else
        VCon_PrintLine(0, @"Append failed.")
    End If
End Sub

Sub Cmd_Find(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If p[0] = 0 Then
        VCon_PrintLine(0, @"Usage: FIND <text> [ROOM:]  (defaults to current Room or SHELF:)")
        Exit Sub
    End If

    Dim needle(0 To 47) As UByte
    Dim nIdx As Integer = 0
    While p[nIdx] <> 0 And p[nIdx] <> 32 And nIdx < 47
        needle(nIdx) = p[nIdx]
        nIdx += 1
    Wend
    needle(nIdx) = 0

    Dim roomId As Integer = ShellRoom
    If roomId < 0 Then roomId = ROOM_SHELF

    Dim restPtr As UByte Ptr = SkipSpaces(p + nIdx)
    If restPtr[0] <> 0 Then
        Dim dummy(0 To 31) As UByte
        Dim parsed As Integer = -1
        If HouseFS_ParsePath(restPtr, parsed, @dummy(0)) = 0 Then
            parsed = Room_NameToId(restPtr)
        End If
        If parsed >= 0 Then roomId = parsed
    End If

    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then
        VCon_PrintLine(0, @"Failed to read Room directory.")
        Exit Sub
    End If

    Dim fNames(0 To 15, 0 To 31) As UByte
    Dim fCount As Integer = 0
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    For i As Integer = 0 To (CInt(Floors(floorIdx).DirSectorCount) * 8) - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If fCount < 16 Then
                MemCopyBytes(@fNames(fCount, 0), @entries[i].NameBuf(0), 32)
                fCount += 1
            End If
        End If
    Next

    VCon_Print(0, @"Searching ")
    VCon_Print(0, Room_GetName(roomId))
    VCon_Print(0, @" for '")
    VCon_Print(0, Cast(ZString Ptr, @needle(0)))
    VCon_PrintLine(0, @"':")

    Dim hits As Integer = 0
    For f As Integer = 0 To fCount - 1
        Dim nRead As Integer = HouseFS_ReadFile(roomId, @fNames(f, 0), @FileIoBuf(0), HFS_MAX_FILE_BYTES - 1)
        If nRead > 0 Then
            If nRead >= 4 And FileIoBuf(0) = 72 And FileIoBuf(1) = 79 And FileIoBuf(2) = 77 And FileIoBuf(3) = 69 Then
                Continue For
            End If
            Dim lineStart As Integer = 0
            Dim lineNo As Integer = 1
            For posIdx As Integer = 0 To nRead
                If posIdx = nRead Or FileIoBuf(posIdx) = 10 Then
                    Dim lineLen As Integer = posIdx - lineStart
                    If lineLen > 0 And StrContainsI(@FileIoBuf(lineStart), lineLen, @needle(0)) <> 0 Then
                        VCon_Print(0, @"  ")
                        VCon_Print(0, Cast(ZString Ptr, @fNames(f, 0)))
                        VCon_Print(0, @":")
                        VCon_PrintUInt(0, CUInt(lineNo))
                        VCon_Print(0, @"  ")
                        Dim showN As Integer = lineLen
                        If showN > 54 Then showN = 54
                        For c As Integer = 0 To showN - 1
                            Dim ch As UByte = FileIoBuf(lineStart + c)
                            If ch >= 32 And ch <= 126 Then VCon_PutChar(0, ch)
                        Next
                        VCon_NewLine(0)
                        hits += 1
                    End If
                    lineStart = posIdx + 1
                    lineNo += 1
                End If
            Next
        End If
    Next

    If hits = 0 Then
        VCon_PrintLine(0, @"  (no matches)")
    End If
End Sub

Sub Cmd_Color(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If p[0] = 0 Then
        VCon_PrintLine(0, @"Usage: COLOR <fg 0-15> [bg 0-7] | COLOR RESET")
        Exit Sub
    End If
    If StrEqualsI(p, @"reset") <> 0 Then
        Tasks(0).VConAttr = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
        VCon_PrintLine(0, @"Console color reset to Light Gray on Black.")
        Exit Sub
    End If
    Dim fg As Integer = 7
    Dim bg As Integer = 0
    Dim cons1 As Integer = 0
    Dim cons2 As Integer = 0
    If ParseIntToken(p, fg, cons1) = 0 Then
        VCon_PrintLine(0, @"Usage: COLOR <fg 0-15> [bg 0-7] | COLOR RESET")
        Exit Sub
    End If
    ParseIntToken(p + cons1, bg, cons2)
    If fg < 0 Then fg = 0
    If fg > 15 Then fg = 15
    If bg < 0 Then bg = 0
    If bg > 7 Then bg = 7
    Tasks(0).VConAttr = MAKE_COLOR(fg, bg)
    VCon_Print(0, @"Color set: fg=")
    VCon_PrintUInt(0, CUInt(fg))
    VCon_Print(0, @" bg=")
    VCon_PrintUInt(0, CUInt(bg))
    VCon_NewLine(0)
End Sub

Sub Cmd_Uptime()
    Dim secs As UInteger = SystemTicks \ PIT_TARGET_HZ
    Dim hrs As UInteger = secs \ 3600
    Dim mins As UInteger = (secs Mod 3600) \ 60
    Dim remSec As UInteger = secs Mod 60
    VCon_Print(0, @"Uptime: ")
    VCon_PrintUInt2(0, hrs)
    VCon_PutChar(0, 58)
    VCon_PrintUInt2(0, mins)
    VCon_PutChar(0, 58)
    VCon_PrintUInt2(0, remSec)
    VCon_Print(0, @" (")
    VCon_PrintUInt(0, SystemTicks)
    VCon_PrintLine(0, @" ticks @ 100 Hz)")
End Sub

' Blocking line reader for Task 0 (used by TeleBASIC INPUT & NOTE writer)
Function Shell_ReadBlockingLine(ByVal outBuf As UByte Ptr, ByVal maxLen As Integer, ByVal minCol As UByte) As Integer
    Dim curLen As Integer = 0
    outBuf[0] = 0
    Do
        Sched_ReapDeadTasks()
        If UsbPresent <> 0 Then Usb_Poll()
        Dim k As UByte = Kbd_Dequeue()
        If k = 0 Then
            Cpu_Halt()
        ElseIf k = KEY_HOTKEY_TASKMGR Then
            TaskMgrOpen = 1
            TaskMgrSelected = FocusedTask
            TaskMgr_Render()
            While TaskMgrOpen <> 0
                Dim tk As UByte = Kbd_Dequeue()
                If tk <> 0 Then TaskMgr_HandleKey(tk)
                If TaskMgrOpen <> 0 Then
                    If TaskMgrDirty <> 0 Or (SystemTicks - TaskMgrLastRefresh) >= 25 Then
                        TaskMgr_Render()
                    End If
                End If
                If tk = 0 Then Cpu_Halt()
            Wend
        ElseIf k = KEY_HOTKEY_HOME Then
            If FocusedTask <> 0 Then Console_SwitchFocus(0)
        ElseIf k = 27 Or k = 3 Then
            VCon_NewLine(0)
            Return 0
        ElseIf k = 8 Then
            If curLen > 0 Then
                curLen -= 1
                outBuf[curLen] = 0
                VCon_Backspace(0, minCol)
            End If
        ElseIf k = 10 Then
            outBuf[curLen] = 0
            VCon_NewLine(0)
            Return 1
        ElseIf k >= 32 And k <= 126 Then
            If curLen < maxLen Then
                outBuf[curLen] = k
                curLen += 1
                outBuf[curLen] = 0
                VCon_PutChar(0, k)
            End If
        End If
    Loop
End Function

' Quick Teleprinter Multi-Line Note Writer: NOTE <ROOM:FILE>
Sub Cmd_Note(ByVal argPtr As UByte Ptr)
    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If Shell_ResolvePath(argPtr, roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: NOTE <ROOM:FILE>  (.SAVE to write, .QUIT to cancel)")
        Exit Sub
    End If
    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then
        VCon_PrintLine(0, @"Denied: Room is Read-Only.")
        Exit Sub
    End If

    VCon_Print(0, @"-- NOTE Writer: ")
    VCon_Print(0, Room_GetName(roomId))
    VCon_Print(0, Cast(ZString Ptr, @fileName(0)))
    VCon_PrintLine(0, @" (.SAVE to write, .QUIT or Esc to cancel) --")

    Dim totalBytes As Integer = 0
    Dim lineNo As Integer = 1
    Dim lineBuf(0 To 72) As UByte

    Do
        VCon_PrintUInt2(0, CUInt(lineNo))
        VCon_Print(0, @"> ")
        If Shell_ReadBlockingLine(@lineBuf(0), 70, 4) = 0 Then
            VCon_PrintLine(0, @"NOTE cancelled (nothing saved).")
            Exit Sub
        End If
        If StrEqualsI(@lineBuf(0), @".quit") <> 0 Then
            VCon_PrintLine(0, @"NOTE cancelled (nothing saved).")
            Exit Sub
        End If
        If StrEqualsI(@lineBuf(0), @".save") <> 0 Then
            Exit Do
        End If
        Dim lLen As Integer = CInt(StrLenUB(@lineBuf(0)))
        If totalBytes + lLen + 1 >= NOTE_BUF_MAX Then
            VCon_PrintLine(0, @"Buffer full (4 KB max). Saving...")
            Exit Do
        End If
        For i As Integer = 0 To lLen - 1
            NoteBuf(totalBytes) = lineBuf(i)
            totalBytes += 1
        Next
        NoteBuf(totalBytes) = 10
        totalBytes += 1
        lineNo += 1
    Loop

    If HouseFS_WriteFile(roomId, @fileName(0), @NoteBuf(0), CUInt(totalBytes)) <> 0 Then
        VCon_Print(0, @"Saved ")
        VCon_PrintUInt(0, CUInt(totalBytes))
        VCon_Print(0, @" B to ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_PrintLine(0, Cast(ZString Ptr, @fileName(0)))
    Else
        VCon_PrintLine(0, @"Save failed (disk error or Floor full).")
    End If
End Sub

' ============================================================================
' TeleBASIC Stored Program Buffer (Insert, Delete, Find, LIST, NEW, SAVE, LOAD)
' ============================================================================
Function Tb_FindSlot(ByVal lineNum As Integer) As Integer
    For i As Integer = 0 To TB_MAX_LINES - 1
        If TbLines(i).Used <> 0 And TbLines(i).LineNum = lineNum Then Return i
    Next
    Return -1
End Function

Sub Tb_SortLines()
    For i As Integer = 1 To TB_MAX_LINES - 1
        If TbLines(i).Used = 0 Then Continue For
        Dim j As Integer = i
        While j > 0
            If TbLines(j - 1).Used = 0 Or TbLines(j - 1).LineNum > TbLines(j).LineNum Then
                Dim tmpLine As TbProgramLine
                MemCopyBytes(Cast(UByte Ptr, @tmpLine), Cast(UByte Ptr, @TbLines(j)), SizeOf(TbProgramLine))
                MemCopyBytes(Cast(UByte Ptr, @TbLines(j)), Cast(UByte Ptr, @TbLines(j - 1)), SizeOf(TbProgramLine))
                MemCopyBytes(Cast(UByte Ptr, @TbLines(j - 1)), Cast(UByte Ptr, @tmpLine), SizeOf(TbProgramLine))
                j -= 1
            Else
                Exit While
            End If
        Wend
    Next
End Sub

Sub Tb_SetLine(ByVal lineNum As Integer, ByVal textPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(textPtr)
    Dim slot As Integer = Tb_FindSlot(lineNum)

    If p[0] = 0 Then
        If slot >= 0 Then
            TbLines(slot).Used = 0
            TbLines(slot).LineNum = 0
            TbLines(slot).Text(0) = 0
            Tb_SortLines()
        End If
        Exit Sub
    End If

    If slot < 0 Then
        For i As Integer = 0 To TB_MAX_LINES - 1
            If TbLines(i).Used = 0 Then
                slot = i
                Exit For
            End If
        Next
    End If
    If slot < 0 Then
        VCon_PrintLine(0, @"TeleBASIC: Program buffer full (128 lines max).")
        Exit Sub
    End If

    TbLines(slot).Used = 1
    TbLines(slot).LineNum = lineNum
    Dim idx As Integer = 0
    While p[idx] <> 0 And idx < TB_LINE_LEN
        TbLines(slot).Text(idx) = p[idx]
        idx += 1
    Wend
    TbLines(slot).Text(idx) = 0
    Tb_SortLines()
End Sub

Sub Tb_CmdNew()
    For i As Integer = 0 To TB_MAX_LINES - 1
        TbLines(i).Used = 0
        TbLines(i).LineNum = 0
        TbLines(i).Text(0) = 0
    Next
    For i As Integer = 0 To 25
        TbIntVars(i) = 0
    Next
    For i As Integer = 0 To TB_STR_COUNT - 1
        TbStrVars(i, 0) = 0
    Next
    VCon_PrintLine(0, @"Program cleared.")
End Sub

Sub Tb_CmdList(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    Dim minL As Integer = 0
    Dim maxL As Integer = 999999
    If p[0] <> 0 Then
        Dim cons As Integer = 0
        If ParseIntToken(p, minL, cons) <> 0 Then
            maxL = minL
            Dim p2 As UByte Ptr = SkipSpaces(p + cons)
            If p2[0] = 45 Then
                Dim cons2 As Integer = 0
                If ParseIntToken(p2 + 1, maxL, cons2) = 0 Then maxL = 999999
            End If
        End If
    End If

    Dim shown As Integer = 0
    For i As Integer = 0 To TB_MAX_LINES - 1
        If TbLines(i).Used <> 0 Then
            If TbLines(i).LineNum >= minL And TbLines(i).LineNum <= maxL Then
                VCon_PrintInt(0, TbLines(i).LineNum)
                VCon_PutChar(0, 32)
                VCon_PrintLine(0, Cast(ZString Ptr, @TbLines(i).Text(0)))
                shown += 1
            End If
        End If
    Next
    If shown = 0 Then
        VCon_PrintLine(0, @"(no program lines)")
    End If
End Sub

Sub Tb_CmdSave(ByVal argPtr As UByte Ptr)
    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If Shell_ResolvePath(argPtr, roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: SAVE <ROOM:FILE.BAS>")
        Exit Sub
    End If
    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then
        VCon_PrintLine(0, @"Denied: Room is Read-Only.")
        Exit Sub
    End If

    Dim outPos As Integer = 0
    For i As Integer = 0 To TB_MAX_LINES - 1
        If TbLines(i).Used <> 0 Then
            Dim numTmp(0 To 11) As UByte
            Dim nVal As Integer = TbLines(i).LineNum
            Dim dCnt As Integer = 0
            While nVal > 0 And dCnt < 10
                numTmp(dCnt) = CUByte(48 + (nVal Mod 10))
                nVal = nVal \ 10
                dCnt += 1
            Wend
            If dCnt = 0 Then
                numTmp(0) = 48 : dCnt = 1
            End If
            For d As Integer = dCnt - 1 To 0 Step -1
                If outPos < HFS_MAX_FILE_BYTES - 2 Then
                    FileIoBuf(outPos) = numTmp(d)
                    outPos += 1
                End If
            Next
            If outPos < HFS_MAX_FILE_BYTES - 2 Then
                FileIoBuf(outPos) = 32
                outPos += 1
            End If
            Dim k As Integer = 0
            While TbLines(i).Text(k) <> 0 And outPos < HFS_MAX_FILE_BYTES - 2
                FileIoBuf(outPos) = TbLines(i).Text(k)
                outPos += 1
                k += 1
            Wend
            FileIoBuf(outPos) = 10
            outPos += 1
        End If
    Next

    If HouseFS_WriteFile(roomId, @fileName(0), @FileIoBuf(0), CUInt(outPos)) <> 0 Then
        VCon_Print(0, @"Saved TeleBASIC program to ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_Print(0, Cast(ZString Ptr, @fileName(0)))
        VCon_Print(0, @" (")
        VCon_PrintUInt(0, CUInt(outPos))
        VCon_PrintLine(0, @" B)")
    Else
        VCon_PrintLine(0, @"Save failed.")
    End If
End Sub

Function Tb_LoadFromRoom(ByVal roomId As Integer, ByVal fileName As UByte Ptr) As Integer
    Dim nRead As Integer = HouseFS_ReadFile(roomId, fileName, @FileIoBuf(0), HFS_MAX_FILE_BYTES - 1)
    If nRead < 0 Then Return 0
    FileIoBuf(nRead) = 0

    For i As Integer = 0 To TB_MAX_LINES - 1
        TbLines(i).Used = 0
        TbLines(i).LineNum = 0
        TbLines(i).Text(0) = 0
    Next

    Dim lineBuf(0 To TB_LINE_LEN + 12) As UByte
    Dim lineStart As Integer = 0
    Dim autoNum As Integer = 10
    Dim loaded As Integer = 0

    For posIdx As Integer = 0 To nRead
        If posIdx = nRead Or FileIoBuf(posIdx) = 10 Then
            Dim lLen As Integer = posIdx - lineStart
            If lLen > TB_LINE_LEN + 11 Then lLen = TB_LINE_LEN + 11
            For c As Integer = 0 To lLen - 1
                lineBuf(c) = FileIoBuf(lineStart + c)
            Next
            lineBuf(lLen) = 0
            TrimTrailingSpaces(@lineBuf(0))
            Dim p As UByte Ptr = SkipSpaces(@lineBuf(0))
            If p[0] <> 0 Then
                Dim lNum As Integer = 0
                Dim cons As Integer = 0
                If IsDigitCh(p[0]) <> 0 And ParseIntToken(p, lNum, cons) <> 0 And lNum > 0 Then
                    Tb_SetLine(lNum, p + cons)
                    autoNum = lNum + 10
                Else
                    Tb_SetLine(autoNum, p)
                    autoNum += 10
                End If
                loaded += 1
            End If
            lineStart = posIdx + 1
        End If
    Next
    Return loaded
End Function

' ============================================================================
' TeleBASIC Recursive-Descent Expression Evaluator
' ============================================================================
Sub Tb_SkipExprWs()
    While TbExprPtr[TbExprIdx] = 32 Or TbExprPtr[TbExprIdx] = 9
        TbExprIdx += 1
    Wend
End Sub

Function Tb_MatchWordI(ByVal wordStr As ZString Ptr) As Integer
    Tb_SkipExprWs()
    Dim wPtr As UByte Ptr = Cast(UByte Ptr, wordStr)
    Dim i As Integer = 0
    While wPtr[i] <> 0
        If CharToUpper(TbExprPtr[TbExprIdx + i]) <> CharToUpper(wPtr[i]) Then Return 0
        i += 1
    Wend
    Dim nxt As UByte = TbExprPtr[TbExprIdx + i]
    If IsAlphaCh(nxt) <> 0 Or IsDigitCh(nxt) <> 0 Or nxt = 36 Then Return 0
    TbExprIdx += i
    Return 1
End Function

Function Tb_EvalFactor() As Integer
    Tb_SkipExprWs()
    Dim ch As UByte = TbExprPtr[TbExprIdx]

    If ch = 45 Then
        TbExprIdx += 1
        Return -Tb_EvalFactor()
    End If
    If ch = 43 Then
        TbExprIdx += 1
        Return Tb_EvalFactor()
    End If

    If ch = 40 Then
        TbExprIdx += 1
        Dim innerVal As Integer = Tb_EvalExpr()
        Tb_SkipExprWs()
        If TbExprPtr[TbExprIdx] = 41 Then TbExprIdx += 1
        Return innerVal
    End If

    If Tb_MatchWordI(@"TICKS") <> 0 Then
        Return CInt(SystemTicks)
    End If
    If Tb_MatchWordI(@"MEMFREE") <> 0 Then
        Return CInt(PmmFreeFrames * 4)
    End If
    If Tb_MatchWordI(@"TASKS") <> 0 Then
        Dim activeCnt As Integer = 0
        For t As Integer = 0 To MAX_TASKS - 1
            If Tasks(t).State <> TASK_UNUSED And Tasks(t).State <> TASK_DEAD Then activeCnt += 1
        Next
        Return activeCnt
    End If
    If Tb_MatchWordI(@"ABS") <> 0 Then
        Dim v As Integer = Tb_EvalFactor()
        If v < 0 Then Return -v
        Return v
    End If

    If IsDigitCh(ch) <> 0 Then
        Dim acc As Integer = 0
        While IsDigitCh(TbExprPtr[TbExprIdx]) <> 0
            acc = (acc * 10) + CInt(TbExprPtr[TbExprIdx] - 48)
            TbExprIdx += 1
        Wend
        Return acc
    End If

    If IsAlphaCh(ch) <> 0 Then
        Dim vIdx As Integer = CInt(CharToUpper(ch) - 65)
        TbExprIdx += 1
        If vIdx >= 0 And vIdx <= 25 Then Return TbIntVars(vIdx)
    End If

    Return 0
End Function

Function Tb_EvalTerm() As Integer
    Dim lhs As Integer = Tb_EvalFactor()
    Do
        Tb_SkipExprWs()
        Dim ch As UByte = TbExprPtr[TbExprIdx]
        If ch = 42 Then
            TbExprIdx += 1
            lhs = lhs * Tb_EvalFactor()
        ElseIf ch = 47 Or ch = 92 Then
            TbExprIdx += 1
            Dim rhs As Integer = Tb_EvalFactor()
            If rhs = 0 Then
                VCon_PrintLine(0, @"TeleBASIC Error: Division by zero.")
                TbErrFlag = 1
                Return 0
            End If
            lhs = lhs \ rhs
        ElseIf Tb_MatchWordI(@"MOD") <> 0 Then
            Dim rhs As Integer = Tb_EvalFactor()
            If rhs = 0 Then
                VCon_PrintLine(0, @"TeleBASIC Error: Modulo by zero.")
                TbErrFlag = 1
                Return 0
            End If
            lhs = lhs Mod rhs
        Else
            Exit Do
        End If
    Loop
    Return lhs
End Function

Function Tb_EvalExpr() As Integer
    Dim lhs As Integer = Tb_EvalTerm()
    Do
        Tb_SkipExprWs()
        Dim ch As UByte = TbExprPtr[TbExprIdx]
        If ch = 43 Then
            TbExprIdx += 1
            lhs = lhs + Tb_EvalTerm()
        ElseIf ch = 45 Then
            TbExprIdx += 1
            lhs = lhs - Tb_EvalTerm()
        Else
            Exit Do
        End If
    Loop
    Return lhs
End Function

Function Tb_EvalCondition() As Integer
    Dim lhs As Integer = Tb_EvalExpr()
    Tb_SkipExprWs()
    Dim c1 As UByte = TbExprPtr[TbExprIdx]
    Dim c2 As UByte = TbExprPtr[TbExprIdx + 1]
    Dim op As Integer = 0

    If c1 = 61 Then
        op = 1 : TbExprIdx += 1
    ElseIf c1 = 60 And c2 = 62 Then
        op = 2 : TbExprIdx += 2
    ElseIf c1 = 60 And c2 = 61 Then
        op = 3 : TbExprIdx += 2
    ElseIf c1 = 62 And c2 = 61 Then
        op = 4 : TbExprIdx += 2
    ElseIf c1 = 60 Then
        op = 5 : TbExprIdx += 1
    ElseIf c1 = 62 Then
        op = 6 : TbExprIdx += 1
    Else
        If lhs <> 0 Then Return 1 Else Return 0
    End If

    Dim rhs As Integer = Tb_EvalExpr()
    If op = 1 Then If lhs = rhs Then Return 1 Else Return 0
    If op = 2 Then If lhs <> rhs Then Return 1 Else Return 0
    If op = 3 Then If lhs <= rhs Then Return 1 Else Return 0
    If op = 4 Then If lhs >= rhs Then Return 1 Else Return 0
    If op = 5 Then If lhs < rhs Then Return 1 Else Return 0
    If op = 6 Then If lhs > rhs Then Return 1 Else Return 0
    Return 0
End Function

' ============================================================================
' TeleBASIC Statement Execution & Program Runner
' ============================================================================
Sub Tb_ExecPrint(ByVal argPtr As UByte Ptr)
    TbExprPtr = argPtr
    TbExprIdx = 0
    Dim suppressNl As Integer = 0

    Do
        Tb_SkipExprWs()
        Dim ch As UByte = TbExprPtr[TbExprIdx]
        If ch = 0 Then Exit Do

        suppressNl = 0
        If ch = 34 Then
            TbExprIdx += 1
            While TbExprPtr[TbExprIdx] <> 0 And TbExprPtr[TbExprIdx] <> 34
                VCon_PutChar(0, TbExprPtr[TbExprIdx])
                TbExprIdx += 1
            Wend
            If TbExprPtr[TbExprIdx] = 34 Then TbExprIdx += 1
        ElseIf StrStartsWithI(TbExprPtr + TbExprIdx, @"ROOM$") <> 0 Then
            TbExprIdx += 5
            If ShellRoom < 0 Then
                VCon_Print(0, @"MAIN")
            Else
                VCon_Print(0, Room_GetName(ShellRoom))
            End If
        ElseIf IsAlphaCh(ch) <> 0 And TbExprPtr[TbExprIdx + 1] = 36 Then
            Dim sIdx As Integer = CInt(CharToUpper(ch) - 65)
            TbExprIdx += 2
            If sIdx >= 0 And sIdx < TB_STR_COUNT Then
                VCon_Print(0, Cast(ZString Ptr, @TbStrVars(sIdx, 0)))
            End If
        Else
            Dim valOut As Integer = Tb_EvalExpr()
            VCon_PrintInt(0, valOut)
        End If

        Tb_SkipExprWs()
        If TbExprPtr[TbExprIdx] = 59 Then
            TbExprIdx += 1
            suppressNl = 1
        ElseIf TbExprPtr[TbExprIdx] = 44 Then
            TbExprIdx += 1
            VCon_Print(0, @"    ")
            suppressNl = 1
        Else
            Exit Do
        End If
    Loop

    If suppressNl = 0 Then VCon_NewLine(0)
End Sub

Sub Tb_ExecLet(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If IsAlphaCh(p[0]) = 0 Then
        VCon_PrintLine(0, @"TeleBASIC: Invalid variable name.")
        TbErrFlag = 1
        Exit Sub
    End If

    Dim vIdx As Integer = CInt(CharToUpper(p[0]) - 65)
    Dim isStr As Integer = 0
    If p[1] = 36 Then
        isStr = 1
        p += 2
    Else
        p += 1
    End If

    p = SkipSpaces(p)
    If p[0] <> 61 Then
        VCon_PrintLine(0, @"TeleBASIC: Expected '=' in LET.")
        TbErrFlag = 1
        Exit Sub
    End If
    p = SkipSpaces(p + 1)

    If isStr <> 0 Then
        If vIdx < 0 Or vIdx >= TB_STR_COUNT Then
            VCon_PrintLine(0, @"TeleBASIC: String variables are A$..H$.")
            TbErrFlag = 1
            Exit Sub
        End If
        If p[0] = 34 Then
            p += 1
            Dim k As Integer = 0
            While p[k] <> 0 And p[k] <> 34 And k < TB_STR_LEN
                TbStrVars(vIdx, k) = p[k]
                k += 1
            Wend
            TbStrVars(vIdx, k) = 0
        ElseIf IsAlphaCh(p[0]) <> 0 And p[1] = 36 Then
            Dim srcIdx As Integer = CInt(CharToUpper(p[0]) - 65)
            If srcIdx >= 0 And srcIdx < TB_STR_COUNT Then
                MemCopyBytes(@TbStrVars(vIdx, 0), @TbStrVars(srcIdx, 0), TB_STR_LEN + 1)
            End If
        End If
    Else
        TbExprPtr = p
        TbExprIdx = 0
        TbIntVars(vIdx) = Tb_EvalExpr()
    End If
End Sub

Sub Tb_ExecInput(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    Dim promptPrinted As Integer = 0
    If p[0] = 34 Then
        p += 1
        While p[0] <> 0 And p[0] <> 34
            VCon_PutChar(0, p[0])
            p += 1
        Wend
        If p[0] = 34 Then p += 1
        p = SkipSpaces(p)
        If p[0] = 59 Or p[0] = 44 Then p = SkipSpaces(p + 1)
        promptPrinted = 1
    End If

    If promptPrinted = 0 Then VCon_Print(0, @"? ")

    If IsAlphaCh(p[0]) = 0 Then
        VCon_PrintLine(0, @"TeleBASIC: INPUT expects A..Z or A$..H$.")
        TbErrFlag = 1
        Exit Sub
    End If

    Dim vIdx As Integer = CInt(CharToUpper(p[0]) - 65)
    Dim isStr As Integer = 0
    If p[1] = 36 Then isStr = 1

    Dim inBuf(0 To 64) As UByte
    Dim minCol As UByte = Tasks(0).VConCol
    If Shell_ReadBlockingLine(@inBuf(0), 60, minCol) = 0 Then
        TbBreakFlag = 1
        Exit Sub
    End If

    If isStr <> 0 Then
        If vIdx >= 0 And vIdx < TB_STR_COUNT Then
            Dim k As Integer = 0
            While inBuf(k) <> 0 And k < TB_STR_LEN
                TbStrVars(vIdx, k) = inBuf(k)
                k += 1
            Wend
            TbStrVars(vIdx, k) = 0
        End If
    Else
        Dim parsedVal As Integer = 0
        Dim cons As Integer = 0
        If ParseIntToken(@inBuf(0), parsedVal, cons) <> 0 Then
            TbIntVars(vIdx) = parsedVal
        Else
            TbIntVars(vIdx) = 0
        End If
    End If
End Sub

Sub Tb_ExecStatement(ByVal stmtPtr As UByte Ptr, ByVal isDirect As Integer, ByRef outFocusTask As Integer)
    Dim p As UByte Ptr = SkipSpaces(stmtPtr)
    If p[0] = 0 Or p[0] = 39 Then Exit Sub

    If StrEqualsI(p, @"rem") <> 0 Or StrStartsWithI(p, @"rem ") <> 0 Then
        Exit Sub
    ElseIf StrEqualsI(p, @"cls") <> 0 Then
        VCon_Clear(0)
    ElseIf StrEqualsI(p, @"print") <> 0 Then
        VCon_NewLine(0)
    ElseIf StrStartsWithI(p, @"print ") <> 0 Then
        Tb_ExecPrint(p + 6)
    ElseIf p[0] = 63 Then
        Tb_ExecPrint(p + 1)
    ElseIf StrStartsWithI(p, @"let ") <> 0 Then
        Tb_ExecLet(p + 4)
    ElseIf StrStartsWithI(p, @"input ") <> 0 Then
        Tb_ExecInput(p + 6)
    ElseIf StrStartsWithI(p, @"color ") <> 0 Then
        TbExprPtr = p + 6
        TbExprIdx = 0
        Dim fg As Integer = Tb_EvalExpr()
        Dim bg As Integer = 0
        Tb_SkipExprWs()
        If TbExprPtr[TbExprIdx] = 44 Then
            TbExprIdx += 1
            bg = Tb_EvalExpr()
        ElseIf TbExprPtr[TbExprIdx] <> 0 Then
            bg = Tb_EvalExpr()
        End If
        If fg < 0 Then fg = 0
        If fg > 15 Then fg = 15
        If bg < 0 Then bg = 0
        If bg > 7 Then bg = 7
        Tasks(0).VConAttr = MAKE_COLOR(fg, bg)
    ElseIf StrStartsWithI(p, @"sleep ") <> 0 Or StrStartsWithI(p, @"wait ") <> 0 Then
        Dim argOff As Integer = 6
        If StrStartsWithI(p, @"wait ") <> 0 Then argOff = 5
        TbExprPtr = p + argOff
        TbExprIdx = 0
        Dim waitTicks As Integer = Tb_EvalExpr()
        If waitTicks > 0 Then
            Dim startT As UInteger = SystemTicks
            While (SystemTicks - startT) < CUInt(waitTicks)
                Dim k As UByte = Kbd_Dequeue()
                If k = 27 Or k = 3 Then
                    TbBreakFlag = 1
                    Exit While
                ElseIf k = KEY_HOTKEY_TASKMGR Then
                    TaskMgrOpen = 1
                    TaskMgrSelected = FocusedTask
                    TaskMgr_Render()
                End If
                Cpu_Halt()
            Wend
        End If
    ElseIf StrStartsWithI(p, @"shell ") <> 0 Or StrStartsWithI(p, @"exec ") <> 0 Then
        Dim sp As UByte Ptr = SkipSpaces(p + 5)
        If StrStartsWithI(p, @"shell ") <> 0 Then sp = SkipSpaces(p + 6)
        Dim cmdBuf(0 To INPUT_MAX_LEN) As UByte
        If sp[0] = 34 Then
            sp += 1
            Dim k As Integer = 0
            While sp[k] <> 0 And sp[k] <> 34 And k < INPUT_MAX_LEN
                cmdBuf(k) = sp[k]
                k += 1
            Wend
            cmdBuf(k) = 0
        Else
            Dim k As Integer = 0
            While sp[k] <> 0 And k < INPUT_MAX_LEN
                cmdBuf(k) = sp[k]
                k += 1
            Wend
            cmdBuf(k) = 0
        End If
        Shell_ExecuteLine(@cmdBuf(0), outFocusTask)
    ElseIf StrEqualsI(p, @"end") <> 0 Or StrEqualsI(p, @"stop") <> 0 Then
        TbRunning = 0
    ElseIf StrStartsWithI(p, @"goto ") <> 0 Then
        TbExprPtr = p + 5
        TbExprIdx = 0
        Dim targetLine As Integer = Tb_EvalExpr()
        Dim slot As Integer = Tb_FindSlot(targetLine)
        If slot < 0 Then
            VCon_Print(0, @"TeleBASIC: GOTO target line not found: ")
            VCon_PrintInt(0, targetLine)
            VCon_NewLine(0)
            TbErrFlag = 1
        Else
            TbNextSlot = slot
        End If
    ElseIf StrStartsWithI(p, @"gosub ") <> 0 Then
        TbExprPtr = p + 6
        TbExprIdx = 0
        Dim targetLine As Integer = Tb_EvalExpr()
        Dim slot As Integer = Tb_FindSlot(targetLine)
        If slot < 0 Then
            VCon_PrintLine(0, @"TeleBASIC: GOSUB target line not found.")
            TbErrFlag = 1
        ElseIf TbGosubSp >= TB_MAX_GOSUB Then
            VCon_PrintLine(0, @"TeleBASIC: GOSUB stack overflow.")
            TbErrFlag = 1
        Else
            TbGosubStack(TbGosubSp) = TbCurSlot + 1
            TbGosubSp += 1
            TbNextSlot = slot
        End If
    ElseIf StrEqualsI(p, @"return") <> 0 Then
        If TbGosubSp <= 0 Then
            VCon_PrintLine(0, @"TeleBASIC: RETURN without GOSUB.")
            TbErrFlag = 1
        Else
            TbGosubSp -= 1
            TbNextSlot = TbGosubStack(TbGosubSp)
        End If
    ElseIf StrStartsWithI(p, @"if ") <> 0 Then
        TbExprPtr = p + 3
        TbExprIdx = 0
        Dim condRes As Integer = Tb_EvalCondition()
        If Tb_MatchWordI(@"THEN") = 0 Then
            VCon_PrintLine(0, @"TeleBASIC: Expected THEN after IF.")
            TbErrFlag = 1
            Exit Sub
        End If
        If condRes <> 0 Then
            Dim thenPtr As UByte Ptr = SkipSpaces(TbExprPtr + TbExprIdx)
            Dim jumpLine As Integer = 0
            Dim cons As Integer = 0
            If IsDigitCh(thenPtr[0]) <> 0 And ParseIntToken(thenPtr, jumpLine, cons) <> 0 Then
                Dim slot As Integer = Tb_FindSlot(jumpLine)
                If slot >= 0 Then
                    TbNextSlot = slot
                Else
                    VCon_PrintLine(0, @"TeleBASIC: IF THEN target line not found.")
                    TbErrFlag = 1
                End If
            Else
                Tb_ExecStatement(thenPtr, isDirect, outFocusTask)
            End If
        End If
    ElseIf StrStartsWithI(p, @"for ") <> 0 Then
        Dim fp As UByte Ptr = SkipSpaces(p + 4)
        If IsAlphaCh(fp[0]) = 0 Then
            VCon_PrintLine(0, @"TeleBASIC: FOR expects variable A..Z.")
            TbErrFlag = 1
            Exit Sub
        End If
        Dim vIdx As Integer = CInt(CharToUpper(fp[0]) - 65)
        fp = SkipSpaces(fp + 1)
        If fp[0] <> 61 Then
            VCon_PrintLine(0, @"TeleBASIC: Expected '=' in FOR.")
            TbErrFlag = 1
            Exit Sub
        End If
        TbExprPtr = fp + 1
        TbExprIdx = 0
        Dim startVal As Integer = Tb_EvalExpr()
        If Tb_MatchWordI(@"TO") = 0 Then
            VCon_PrintLine(0, @"TeleBASIC: Expected TO in FOR.")
            TbErrFlag = 1
            Exit Sub
        End If
        Dim endVal As Integer = Tb_EvalExpr()
        Dim stepVal As Integer = 1
        If Tb_MatchWordI(@"STEP") <> 0 Then
            stepVal = Tb_EvalExpr()
        End If
        TbIntVars(vIdx) = startVal
        If TbForSp >= TB_MAX_FOR Then
            VCon_PrintLine(0, @"TeleBASIC: FOR loop nesting limit reached.")
            TbErrFlag = 1
        Else
            TbForStack(TbForSp).VarIdx = vIdx
            TbForStack(TbForSp).EndVal = endVal
            TbForStack(TbForSp).StepVal = stepVal
            TbForStack(TbForSp).LoopSlot = TbCurSlot + 1
            TbForSp += 1
        End If
    ElseIf StrEqualsI(p, @"next") <> 0 Or StrStartsWithI(p, @"next ") <> 0 Then
        If TbForSp <= 0 Then
            VCon_PrintLine(0, @"TeleBASIC: NEXT without FOR.")
            TbErrFlag = 1
        Else
            Dim topIdx As Integer = TbForSp - 1
            Dim vIdx As Integer = TbForStack(topIdx).VarIdx
            Dim stp As Integer = TbForStack(topIdx).StepVal
            Dim lim As Integer = TbForStack(topIdx).EndVal
            TbIntVars(vIdx) += stp
            Dim keepLoop As Integer = 0
            If stp >= 0 Then
                If TbIntVars(vIdx) <= lim Then keepLoop = 1
            Else
                If TbIntVars(vIdx) >= lim Then keepLoop = 1
            End If
            If keepLoop <> 0 Then
                TbNextSlot = TbForStack(topIdx).LoopSlot
            Else
                TbForSp -= 1
            End If
        End If
    ElseIf IsAlphaCh(p[0]) <> 0 And (p[1] = 61 Or (p[1] = 32 And SkipSpaces(p + 1)[0] = 61) Or (p[1] = 36 And SkipSpaces(p + 2)[0] = 61)) Then
        Tb_ExecLet(p)
    Else
        If isDirect = 0 Then
            Shell_ExecuteLine(p, outFocusTask)
        Else
            VCon_Print(0, @"Unknown command: ")
            VCon_PrintLine(0, Cast(ZString Ptr, p))
        End If
    End If
End Sub

Sub Tb_RunProgram(ByRef outFocusTask As Integer)
    Tb_SortLines()
    If TbLines(0).Used = 0 Then
        VCon_PrintLine(0, @"No TeleBASIC program in memory. Try 'LOAD SHELF:WELCOME.BAS' then 'RUN'.")
        Exit Sub
    End If

    TbRunning = 1
    TbBreakFlag = 0
    TbErrFlag = 0
    TbGosubSp = 0
    TbForSp = 0
    TbCurSlot = 0

    While TbRunning <> 0 And TbBreakFlag = 0 And TbErrFlag = 0
        If TbCurSlot < 0 Or TbCurSlot >= TB_MAX_LINES Then Exit While
        If TbLines(TbCurSlot).Used = 0 Then Exit While

        Dim k As UByte = Kbd_Dequeue()
        If k = 27 Or k = 3 Then
            TbBreakFlag = 1
            Exit While
        ElseIf k = KEY_HOTKEY_TASKMGR Then
            TaskMgrOpen = 1
            TaskMgrSelected = FocusedTask
            TaskMgr_Render()
            While TaskMgrOpen <> 0
                Dim tk As UByte = Kbd_Dequeue()
                If tk <> 0 Then TaskMgr_HandleKey(tk)
                If TaskMgrOpen <> 0 Then
                    If TaskMgrDirty <> 0 Or (SystemTicks - TaskMgrLastRefresh) >= 25 Then
                        TaskMgr_Render()
                    End If
                End If
                If tk = 0 Then Cpu_Halt()
            Wend
        End If

        TbNextSlot = TbCurSlot + 1
        Tb_ExecStatement(@TbLines(TbCurSlot).Text(0), 0, outFocusTask)
        TbCurSlot = TbNextSlot
    Wend

    If TbBreakFlag <> 0 Then
        VCon_Print(0, @"BREAK at line ")
        If TbCurSlot >= 0 And TbCurSlot < TB_MAX_LINES And TbLines(TbCurSlot).Used <> 0 Then
            VCon_PrintInt(0, TbLines(TbCurSlot).LineNum)
        Else
            VCon_PrintInt(0, 0)
        End If
        VCon_NewLine(0)
    End If
    TbRunning = 0
End Sub

' ============================================================================
' Main Shell (Task 0) Unified Command & TeleBASIC Dispatcher
' ============================================================================
Sub Cmd_Edit(ByVal argPtr As UByte Ptr, ByRef outFocusTask As Integer)
    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If Shell_ResolvePath(argPtr, roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: EDIT <ROOM:FILE>  (e.g. EDIT SHELF:NOTES.TXT)")
        Exit Sub
    End If

    ' Build canonical uppercase "<ROOM>:<FILENAME>" argument string
    Dim fullPath(0 To 63) As UByte
    Dim rName As UByte Ptr = Cast(UByte Ptr, Room_GetName(roomId))
    Dim pIdx As Integer = 0
    While rName[pIdx] <> 0 And pIdx < 16
        fullPath(pIdx) = rName[pIdx]
        pIdx += 1
    Wend
    Dim fIdx As Integer = 0
    While fileName(fIdx) <> 0 And pIdx < 62
        fullPath(pIdx) = CharToUpper(fileName(fIdx))
        pIdx += 1
        fIdx += 1
    Wend
    fullPath(pIdx) = 0

    ' If this exact document is already open in a Ring 3 editor task, focus it
    For t As Integer = 1 To MAX_TASKS - 1
        If Tasks(t).State <> TASK_UNUSED And Tasks(t).State <> TASK_DEAD And Tasks(t).IsUser <> 0 Then
            If StrStartsWithI(@Tasks(t).NameBuf(0), @"ED:") <> 0 And StrEqualsUB(@Tasks(t).ArgsBuf(0), @fullPath(0)) <> 0 Then
                VCon_Print(0, @"Already open in Task #")
                VCon_PrintUInt(0, CUInt(t))
                VCon_PrintLine(0, @" (switching focus).")
                outFocusTask = t
                Exit Sub
            End If
        End If
    Next

    ' Build recognizable task name "ED:<FILENAME>" (up to 15 chars)
    Dim tName(0 To 15) As UByte
    tName(0) = 69 : tName(1) = 68 : tName(2) = 58 ' "ED:"
    Dim k As Integer = 0
    While fileName(k) <> 0 And k < 12
        tName(3 + k) = CharToUpper(fileName(k))
        k += 1
    Wend
    tName(3 + k) = 0

    Dim errCode As Integer = 0
    Dim tid As Integer = Task_SpawnHxpArgs(ROOM_UTILITY, Cast(UByte Ptr, @"EDIT.HXP"), @fullPath(0), Cast(ZString Ptr, @tName(0)), errCode)
    If tid > 0 Then
        VCon_Print(0, @"Launched ")
        VCon_Print(0, Cast(ZString Ptr, @tName(0)))
        VCon_Print(0, @" (UTILITY:EDIT.HXP) as Task #")
        VCon_PrintUInt(0, CUInt(tid))
        VCon_PrintLine(0, @" (Alt+N/Tab cycles, Alt+H Main>)")
        outFocusTask = tid
    Else
        VCon_Print(0, @"[ERR] Failed launching UTILITY:EDIT.HXP (code ")
        VCon_PrintUInt(0, CUInt(errCode))
        VCon_PrintLine(0, @")")
    End If
End Sub

Sub Cmd_Help(ByVal argPtr As UByte Ptr)
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If StrEqualsI(p, @"basic") <> 0 Then
        VCon_PrintLine(0, @"TeleBASIC Program: <num> <stmt>, LIST, NEW, RUN, LOAD <F>, SAVE <F>")
        VCon_PrintLine(0, @"Statements: PRINT/?, LET, INPUT, IF..THEN, GOTO, GOSUB/RETURN, FOR/NEXT")
        VCon_PrintLine(0, @"Extras: SLEEP <ticks>, COLOR <fg,bg>, CLS, SHELL ""cmd"", REM, END")
        VCon_PrintLine(0, @"Vars/Funcs: A..Z (int), A$..H$ (str), TICKS, MEMFREE, TASKS, ROOM$, ABS")
        VCon_PrintLine(0, @"Try: LOAD SHELF:WELCOME.BAS  then  LIST  or  RUN  (Esc/Ctrl+C breaks)")
        Exit Sub
    ElseIf StrEqualsI(p, @"files") <> 0 Then
        VCon_PrintLine(0, @"Rooms: LOOK/L [ALL|R:|R:F], GO <ROOM|MAIN>, HOME, DISK")
        VCon_PrintLine(0, @"Files: EDIT <F>, NOTE <F>, WRITE <F> <txt>, APPEND <F> <txt>")
        VCon_PrintLine(0, @"       COPY <S> <D>, MOVE <S> <D>, DEL <F>, FIND <text> [ROOM:]")
        VCon_PrintLine(0, @"Tip: Step inside a Room with 'GO SHELF' to use short filenames!")
        Exit Sub
    ElseIf StrEqualsI(p, @"sys") <> 0 Then
        VCon_PrintLine(0, @"System: RUN <F.HXP|F.BAS>, MEM, DISK, PCI, NET [DHCP|IP|DNS], ARP, PING")
        VCon_PrintLine(0, @"Power:  LEAVE [NOW] (power down) | CYCLE [NOW] (restart)")
        VCon_PrintLine(0, @"Tasks:  SPAWN <clock|counter>, COLOR <fg> [bg] | RESET (Alt+T: Tasks)")
        VCon_PrintLine(0, @"Keys:   Alt+T (TaskMgr) | Alt+N/Tab (Cycle) | Alt+H (Main) | Up/Dn (Hist)")
        Exit Sub
    End If

    VCon_PrintLine(0, @"HOME Shell - Use HELP FILES, HELP BASIC, or HELP SYS:")
    VCon_PrintLine(0, @"  Inspect: LOOK/L [ALL|R:|R:F], GO <ROOM|MAIN>, FIND <txt>, DISK")
    VCon_PrintLine(0, @"  Files:   EDIT <F>, NOTE <F>, WRITE, APPEND, COPY, MOVE, DEL")
    VCon_PrintLine(0, @"  BASIC:   <line> <stmt>, LIST, NEW, LOAD <F>, SAVE <F>, RUN [F.BAS|HXP]")
    VCon_PrintLine(0, @"  System:  MEM, UPTIME, COLOR <fg> [bg], LEAVE [NOW], CYCLE [NOW], CLEAR")
    VCon_PrintLine(0, @"  Hotkeys: Alt+T (TaskMgr) | Alt+N/Tab (Next) | Alt+H (Main) | Up/Dn (Hist)")
End Sub

Sub Cmd_TcpTest()
    If NicPresent = 0 Then
        VCon_PrintLine(0, @"TCPTEST: No active NIC.")
        Exit Sub
    End If
    Dim dstIp As UInteger = Net_PackIp(10, 0, 2, 2)
    VCon_Print(0, @"TCPTEST: Connecting to ")
    Net_PrintIp(0, dstIp)
    VCon_PrintLine(0, @":8080...")

    Dim sock As Integer = Tcp_Open(dstIp, 8080)
    If sock < 0 Then
        VCon_PrintLine(0, @"TCPTEST: Tcp_Open failed (start host http.server on 8080).")
        Exit Sub
    End If

    ' HTTP GET / HTTP/1.0 CRLF CRLF (built without libfb string ops)
    Dim req(0 To 17) As UByte = { _
        71, 69, 84, 32, 47, 32, 72, 84, 84, 80, 47, 49, 46, 48, 13, 10, 13, 10 _
    }
    If Tcp_Send(sock, @req(0), 18) < 0 Then
        VCon_PrintLine(0, @"TCPTEST: Tcp_Send failed.")
        Tcp_Close(sock)
        Exit Sub
    End If

    VCon_PrintLine(0, @"TCPTEST: Sent HTTP GET, polling reply...")
    Dim rxBuf(0 To 127) As UByte
    Dim totalRx As Integer = 0
    Dim tStart As UInteger = SystemTicks
    While (SystemTicks - tStart) < 200
        Dim n As Integer = Tcp_Recv(sock, @rxBuf(0), 127)
        If n > 0 Then
            For i As Integer = 0 To n - 1
                Dim ch As UByte = rxBuf(i)
                If ch = 10 Then
                    VCon_NewLine(0)
                ElseIf ch >= 32 And ch <= 126 Then
                    VCon_PutChar(0, ch)
                End If
            Next
            totalRx += n
            If totalRx >= 120 Then Exit While
        ElseIf n < 0 Then
            Exit While
        End If
        Net_Idle()
    Wend

    VCon_NewLine(0)
    VCon_Print(0, @"TCPTEST: Received ")
    VCon_PrintInt(0, totalRx)
    VCon_PrintLine(0, @" bytes; closing socket.")
    Tcp_Close(sock)
End Sub

' ============================================================================
' Serial UART Shell Commands (COM1 / Framed Transfer into ENTRY:)
' ============================================================================
Sub Cmd_SerStat()
    If SerialPresent = 0 Then
        VCon_PrintLine(0, @"COM1 (0x3F8): NOT DETECTED")
        Exit Sub
    End If
    VCon_Print(0, @"COM1 (0x3F8, IRQ4, 115200 8N1): ONLINE | RX=")
    VCon_PrintUInt(0, SerRxBytes)
    VCon_Print(0, @" B | TX=")
    VCon_PrintUInt(0, SerTxBytes)
    VCon_PrintLine(0, @" B")
End Sub

Sub Cmd_SerSend(ByVal argPtr As UByte Ptr)
    If SerialPresent = 0 Then
        VCon_PrintLine(0, @"COM1: NOT DETECTED")
        Exit Sub
    End If
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If p[0] = 0 Then
        VCon_PrintLine(0, @"Usage: SERSEND <text>")
        Exit Sub
    End If
    Serial_Print(Cast(ZString Ptr, p))
    Serial_PutByte(13)
    Serial_PutByte(10)
    VCon_PrintLine(0, @"COM1: Sent line.")
End Sub

' Frame format: "HSER" (4B) + length LE (4B) + payload (N B) + FNV-1a CRC32 LE (4B)
Sub Cmd_SerRecv(ByVal argPtr As UByte Ptr)
    If SerialPresent = 0 Then
        VCon_PrintLine(0, @"COM1: NOT DETECTED")
        Exit Sub
    End If
    Dim p As UByte Ptr = SkipSpaces(argPtr)
    If p[0] = 0 Then
        VCon_PrintLine(0, @"Usage: SERRECV <FILENAME>  (writes to ENTRY:<FILENAME>)")
        Exit Sub
    End If

    Dim fName(0 To 31) As UByte
    Dim fIdx As Integer = 0
    While p[fIdx] <> 0 And p[fIdx] <> 32 And fIdx < 31
        fName(fIdx) = CharToUpper(p[fIdx])
        fIdx += 1
    Wend
    fName(fIdx) = 0

    VCon_Print(0, @"SERRECV: Waiting for HSER frame on COM1 -> ENTRY:")
    VCon_Print(0, Cast(ZString Ptr, @fName(0)))
    VCon_PrintLine(0, @" (10s timeout)...")

    Dim magicMatch As Integer = 0
    Dim magic(0 To 3) As UByte = { 72, 83, 69, 82 } ' "HSER"
    While magicMatch < 4
        Dim b As Integer = Serial_ReadByteTimeout(1000)
        If b < 0 Then
            VCon_PrintLine(0, @"SERRECV: Timeout waiting for header.")
            Exit Sub
        End If
        If CUByte(b) = magic(magicMatch) Then
            magicMatch += 1
        ElseIf CUByte(b) = magic(0) Then
            magicMatch = 1
        Else
            magicMatch = 0
        End If
    Wend

    Dim fileLen As UInteger = 0
    For i As Integer = 0 To 3
        Dim b As Integer = Serial_ReadByteTimeout(500)
        If b < 0 Then
            VCon_PrintLine(0, @"SERRECV: Timeout reading length.")
            Exit Sub
        End If
        fileLen = fileLen Or (CUInt(b) Shl (i * 8))
    Next

    Dim fd As Integer = HouseFS_StreamOpen(ROOM_ENTRY, @fName(0), HFS_MODE_WRITE, fileLen, 0)
    If fd < 0 Then
        VCon_PrintLine(0, @"SERRECV: Failed to open ENTRY: file for writing.")
        Exit Sub
    End If

    Dim crc As UInteger = &h811C9DC5
    Dim rxDone As UInteger = 0
    Dim chunkPos As UInteger = 0
    Dim ioOk As Integer = 1

    While rxDone < fileLen
        Dim b As Integer = Serial_ReadByteTimeout(500)
        If b < 0 Then
            VCon_PrintLine(0, @"SERRECV: Timeout during payload.")
            ioOk = 0
            Exit While
        End If
        Dim ub As UByte = CUByte(b)
        FileIoBuf(chunkPos) = ub
        chunkPos += 1
        crc = (crc Xor CUInt(ub)) * &h01000193
        rxDone += 1

        If chunkPos = 512 Or rxDone = fileLen Then
            If HouseFS_StreamWrite(fd, @FileIoBuf(0), chunkPos) <> CInt(chunkPos) Then
                VCon_PrintLine(0, @"SERRECV: Disk write error.")
                ioOk = 0
                Exit While
            End If
            chunkPos = 0
        End If
    Wend

    If ioOk = 0 Then
        HouseFS_StreamClose(fd)
        HouseFS_DeleteFile(ROOM_ENTRY, @fName(0))
        Exit Sub
    End If

    Dim expectedCrc As UInteger = 0
    For i As Integer = 0 To 3
        Dim b As Integer = Serial_ReadByteTimeout(500)
        If b < 0 Then
            VCon_PrintLine(0, @"SERRECV: Timeout reading checksum.")
            HouseFS_StreamClose(fd)
            HouseFS_DeleteFile(ROOM_ENTRY, @fName(0))
            Exit Sub
        End If
        expectedCrc = expectedCrc Or (CUInt(b) Shl (i * 8))
    Next

    If crc <> expectedCrc Then
        HouseFS_StreamClose(fd)
        HouseFS_DeleteFile(ROOM_ENTRY, @fName(0))
        VCon_PrintLine(0, @"SERRECV: Checksum mismatch! Discarded.")
        Serial_Print(@"ERR") : Serial_PutByte(13) : Serial_PutByte(10)
        Exit Sub
    End If

    If HouseFS_StreamClose(fd) <> 0 Then
        VCon_PrintLine(0, @"SERRECV: Failed committing file.")
        Serial_Print(@"ERR") : Serial_PutByte(13) : Serial_PutByte(10)
        Exit Sub
    End If

    Serial_Print(@"OK") : Serial_PutByte(13) : Serial_PutByte(10)
    VCon_Print(0, @"SERRECV: OK! Saved ")
    VCon_PrintUInt(0, fileLen)
    VCon_Print(0, @" B to ENTRY:")
    VCon_PrintLine(0, Cast(ZString Ptr, @fName(0)))
End Sub

Function Shell_CountOpenTasks() As Integer
    Sched_ReapDeadTasks()
    Dim cnt As Integer = 0
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).State <> TASK_UNUSED And Tasks(i).State <> TASK_DEAD Then
            cnt += 1
        End If
    Next
    Return cnt
End Function

Sub Cmd_Leave(ByVal forceNow As Integer)
    Dim openCnt As Integer = Shell_CountOpenTasks()
    If openCnt > 0 And forceNow = 0 Then
        VCon_PrintUInt(0, CUInt(openCnt))
        VCon_PrintLine(0, @" task(s) still open. Close them (Alt+T) or run 'LEAVE NOW'.")
        Exit Sub
    End If
    VCon_PrintLine(0, @"Leaving Home...")
    Sys_Shutdown()
End Sub

Sub Cmd_Cycle(ByVal forceNow As Integer)
    Dim openCnt As Integer = Shell_CountOpenTasks()
    If openCnt > 0 And forceNow = 0 Then
        VCon_PrintUInt(0, CUInt(openCnt))
        VCon_PrintLine(0, @" task(s) still open. Close them (Alt+T) or run 'CYCLE NOW'.")
        Exit Sub
    End If
    VCon_PrintLine(0, @"Cycling Home...")
    Sys_Cycle()
End Sub

Sub Shell_ExecuteLine(ByVal linePtr As UByte Ptr, ByRef outFocusTask As Integer)
    Dim p As UByte Ptr = SkipSpaces(linePtr)
    If p[0] = 0 Then Exit Sub

    If IsDigitCh(p[0]) <> 0 Then
        Dim lNum As Integer = 0
        Dim cons As Integer = 0
        If ParseIntToken(p, lNum, cons) <> 0 And lNum > 0 Then
            Tb_SetLine(lNum, p + cons)
            Exit Sub
        End If
    End If

    If StrEqualsI(p, @"look") <> 0 Or StrEqualsI(p, @"l") <> 0 Then
        Cmd_Look(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"look ") <> 0 Then
        Cmd_Look(p + 5)
    ElseIf StrStartsWithI(p, @"l ") <> 0 Then
        Cmd_Look(p + 2)
    ElseIf StrEqualsI(p, @"go") <> 0 Then
        Cmd_Go(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"go ") <> 0 Then
        Cmd_Go(p + 3)
    ElseIf StrStartsWithI(p, @"enter ") <> 0 Then
        Cmd_Go(p + 6)
    ElseIf StrEqualsI(p, @"home") <> 0 Or StrEqualsI(p, @"main") <> 0 Then
        Cmd_Go(Cast(UByte Ptr, @"main"))
    ElseIf StrEqualsI(p, @"edit") <> 0 Then
        Cmd_Edit(Cast(UByte Ptr, @""), outFocusTask)
    ElseIf StrStartsWithI(p, @"edit ") <> 0 Then
        Cmd_Edit(p + 5, outFocusTask)

    ElseIf StrEqualsI(p, @"clear") <> 0 Or StrEqualsI(p, @"cls") <> 0 Then
        VCon_Clear(0)
    ElseIf StrEqualsI(p, @"disk") <> 0 Then
        Cmd_Disk()
    ElseIf StrEqualsI(p, @"drivers") <> 0 Or StrEqualsI(p, @"blueprint") <> 0 Then
        Cmd_Drivers()
    ElseIf StrEqualsI(p, @"pci") <> 0 Then
        Cmd_Pci()
    ElseIf StrEqualsI(p, @"net") <> 0 Then
        Cmd_Net(0)
    ElseIf StrStartsWithI(p, @"net ") <> 0 Then
        Cmd_Net(SkipSpaces(p + 4))
    ElseIf StrEqualsI(p, @"arp") <> 0 Then
        Cmd_Arp()
    ElseIf StrEqualsI(p, @"serstat") <> 0 Then
        Cmd_SerStat()
    ElseIf StrEqualsI(p, @"usb") <> 0 Then
        Cmd_Usb(0)
    ElseIf StrStartsWithI(p, @"usb ") <> 0 Then
        Cmd_Usb(SkipSpaces(p + 4))
    ElseIf StrStartsWithI(p, @"sersend ") <> 0 Then
        Cmd_SerSend(p + 8)
    ElseIf StrStartsWithI(p, @"serrecv ") <> 0 Then
        Cmd_SerRecv(p + 8)
    ElseIf StrEqualsI(p, @"tcptest") <> 0 Then
        Cmd_TcpTest()
    ElseIf StrEqualsI(p, @"ping") <> 0 Then
        Cmd_Ping(0)
    ElseIf StrStartsWithI(p, @"ping ") <> 0 Then
        Cmd_Ping(SkipSpaces(p + 5))
    ElseIf StrEqualsI(p, @"dns") <> 0 Then
        Cmd_Dns(0)
    ElseIf StrStartsWithI(p, @"dns ") <> 0 Then
        Cmd_Dns(SkipSpaces(p + 4))
    ElseIf StrEqualsI(p, @"rooms") <> 0 Then
        Cmd_LookRooms(1)
    ElseIf StrEqualsI(p, @"write") <> 0 Then
        VCon_PrintLine(0, @"Usage: WRITE <ROOM:FILE> <text>")
    ElseIf StrStartsWithI(p, @"write ") <> 0 Then
        Dim wp As UByte Ptr = SkipSpaces(p + 6)
        Dim spIdx As Integer = -1
        Dim i As Integer = 0
        While wp[i] <> 0
            If wp[i] = 32 Then
                spIdx = i
                Exit While
            End If
            i += 1
        Wend
        If spIdx <= 0 Or wp[spIdx + 1] = 0 Then
            VCon_PrintLine(0, @"Usage: WRITE <ROOM:FILE> <text>")
        Else
            Dim pathTok(0 To 47) As UByte
            Dim cLen As Integer = spIdx
            If cLen > 47 Then cLen = 47
            For k As Integer = 0 To cLen - 1 : pathTok(k) = wp[k] : Next
            pathTok(cLen) = 0
            Dim rId As Integer = -1
            Dim fName(0 To 31) As UByte
            If Shell_ResolvePath(@pathTok(0), rId, @fName(0)) = 0 Or fName(0) = 0 Then
                VCon_PrintLine(0, @"Usage: WRITE <ROOM:FILE> <text>")
            ElseIf (Room_GetPolicy(rId) And RPOL_READONLY) <> 0 Then
                VCon_Print(0, @"Denied: ")
                VCon_Print(0, Room_GetName(rId))
                VCon_PrintLine(0, @" is Read-Only during normal operation.")
            Else
                Dim txtPtr As UByte Ptr = wp + spIdx + 1
                Dim txtLen As UInteger = StrLenUB(txtPtr)
                If HouseFS_WriteFile(rId, @fName(0), txtPtr, txtLen) <> 0 Then
                    VCon_Print(0, @"Saved ")
                    VCon_PrintUInt(0, txtLen)
                    VCon_Print(0, @" bytes to ")
                    VCon_Print(0, Room_GetName(rId))
                    VCon_PrintLine(0, Cast(ZString Ptr, @fName(0)))
                Else
                    VCon_PrintLine(0, @"Write failed (disk error or Floor full).")
                End If
            End If
        End If
    ElseIf StrEqualsI(p, @"append") <> 0 Then
        VCon_PrintLine(0, @"Usage: APPEND <ROOM:FILE> <text>")
    ElseIf StrStartsWithI(p, @"append ") <> 0 Then
        Cmd_Append(p + 7)
    ElseIf StrEqualsI(p, @"copy") <> 0 Then
        VCon_PrintLine(0, @"Usage: COPY <SRC> <DST>")
    ElseIf StrStartsWithI(p, @"copy ") <> 0 Then
        Cmd_Copy(p + 5)
    ElseIf StrEqualsI(p, @"del") <> 0 Then
        VCon_PrintLine(0, @"Usage: DEL <ROOM:FILE>")
    ElseIf StrStartsWithI(p, @"del ") <> 0 Then
        Dim rId As Integer = -1
        Dim fName(0 To 31) As UByte
        If Shell_ResolvePath(p + 4, rId, @fName(0)) = 0 Or fName(0) = 0 Then
            VCon_PrintLine(0, @"Usage: DEL <ROOM:FILE>")
        ElseIf (Room_GetPolicy(rId) And RPOL_READONLY) <> 0 Then
            VCon_Print(0, @"Denied: ")
            VCon_Print(0, Room_GetName(rId))
            VCon_PrintLine(0, @" is Read-Only.")
        ElseIf HouseFS_DeleteFile(rId, @fName(0)) <> 0 Then
            VCon_Print(0, @"Deleted ")
            VCon_Print(0, Room_GetName(rId))
            VCon_PrintLine(0, Cast(ZString Ptr, @fName(0)))
        Else
            VCon_PrintLine(0, @"File not found.")
        End If
    ElseIf StrEqualsI(p, @"move") <> 0 Then
        VCon_PrintLine(0, @"Usage: MOVE <SRC> <DST>")
    ElseIf StrStartsWithI(p, @"move ") <> 0 Then
        Dim mp As UByte Ptr = SkipSpaces(p + 5)
        Dim spIdx As Integer = -1
        Dim i As Integer = 0
        While mp[i] <> 0
            If mp[i] = 32 Then
                spIdx = i
                Exit While
            End If
            i += 1
        Wend
        If spIdx <= 0 Or mp[spIdx + 1] = 0 Then
            VCon_PrintLine(0, @"Usage: MOVE <SRC> <DST>")
        Else
            Dim srcTok(0 To 47) As UByte
            Dim cLen As Integer = spIdx
            If cLen > 47 Then cLen = 47
            For k As Integer = 0 To cLen - 1 : srcTok(k) = mp[k] : Next
            srcTok(cLen) = 0
            Dim sRoom As Integer = -1
            Dim dRoom As Integer = -1
            Dim sFile(0 To 31) As UByte
            Dim dFile(0 To 31) As UByte
            If Shell_ResolvePath(@srcTok(0), sRoom, @sFile(0)) = 0 Or sFile(0) = 0 Then
                VCon_PrintLine(0, @"Invalid source path.")
            ElseIf Shell_ResolvePath(SkipSpaces(mp + spIdx + 1), dRoom, @dFile(0)) = 0 Or dFile(0) = 0 Then
                VCon_PrintLine(0, @"Invalid destination path.")
            ElseIf (Room_GetPolicy(sRoom) And RPOL_READONLY) <> 0 Or (Room_GetPolicy(dRoom) And RPOL_READONLY) <> 0 Then
                VCon_PrintLine(0, @"Denied: Cannot move from or into a Read-Only Room.")
            Else
                Dim sFd As Integer = HouseFS_StreamOpen(sRoom, @sFile(0), HFS_MODE_READ, 0, 0)
                If sFd < 0 Then
                    VCon_PrintLine(0, @"Source file not found.")
                Else
                    Dim dFd As Integer = HouseFS_StreamOpen(dRoom, @dFile(0), HFS_MODE_WRITE, HfsHandles(sFd).FileSize, 0)
                    If dFd < 0 Then
                        HouseFS_StreamClose(sFd)
                        VCon_PrintLine(0, @"Failed writing destination file.")
                    Else
                        Dim mvOk As Integer = 1
                        Do
                            Dim n As Integer = HouseFS_StreamRead(sFd, @FileIoBuf(0), 4096)
                            If n < 0 Then mvOk = 0 : Exit Do
                            If n = 0 Then Exit Do
                            If HouseFS_StreamWrite(dFd, @FileIoBuf(0), CUInt(n)) <> n Then mvOk = 0 : Exit Do
                        Loop
                        HouseFS_StreamClose(sFd)
                        If mvOk = 0 Or HouseFS_StreamClose(dFd) <> 0 Then
                            VCon_PrintLine(0, @"Failed writing destination file.")
                        Else
                            HouseFS_DeleteFile(sRoom, @sFile(0))
                            VCon_Print(0, @"Moved ")
                            VCon_Print(0, Room_GetName(sRoom))
                            VCon_Print(0, Cast(ZString Ptr, @sFile(0)))
                            VCon_Print(0, @" -> ")
                            VCon_Print(0, Room_GetName(dRoom))
                            VCon_PrintLine(0, Cast(ZString Ptr, @dFile(0)))
                        End If
                    End If
                End If
            End If
        End If
    ElseIf StrEqualsI(p, @"find") <> 0 Then
        Cmd_Find(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"find ") <> 0 Then
        Cmd_Find(p + 5)
    ElseIf StrEqualsI(p, @"note") <> 0 Then
        Cmd_Note(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"note ") <> 0 Then
        Cmd_Note(p + 5)

    ElseIf StrEqualsI(p, @"new") <> 0 Then
        Tb_CmdNew()
    ElseIf StrEqualsI(p, @"list") <> 0 Then
        Tb_CmdList(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"list ") <> 0 Then
        Tb_CmdList(p + 5)
    ElseIf StrEqualsI(p, @"save") <> 0 Then
        Tb_CmdSave(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"save ") <> 0 Then
        Tb_CmdSave(p + 5)
    ElseIf StrEqualsI(p, @"load") <> 0 Then
        VCon_PrintLine(0, @"Usage: LOAD <ROOM:FILE.BAS>")
    ElseIf StrStartsWithI(p, @"load ") <> 0 Then
        Dim rId As Integer = -1
        Dim fName(0 To 31) As UByte
        If Shell_ResolvePath(p + 5, rId, @fName(0)) = 0 Or fName(0) = 0 Then
            VCon_PrintLine(0, @"Usage: LOAD <ROOM:FILE.BAS>")
        Else
            Dim cnt As Integer = Tb_LoadFromRoom(rId, @fName(0))
            If cnt > 0 Then
                VCon_Print(0, @"Loaded ")
                VCon_PrintUInt(0, CUInt(cnt))
                VCon_Print(0, @" lines from ")
                VCon_Print(0, Room_GetName(rId))
                VCon_PrintLine(0, Cast(ZString Ptr, @fName(0)))
            Else
                VCon_PrintLine(0, @"File not found or empty.")
            End If
        End If
    ElseIf StrEqualsI(p, @"run") <> 0 Then
        Tb_RunProgram(outFocusTask)
    ElseIf StrStartsWithI(p, @"run ") <> 0 Then
        Dim rId As Integer = -1
        Dim fName(0 To 31) As UByte
        If Shell_ResolvePath(p + 4, rId, @fName(0)) = 0 Or fName(0) = 0 Then
            VCon_PrintLine(0, @"Usage: RUN [ROOM:FILE.HXP | ROOM:FILE.BAS]")
        ElseIf StrEndsWithI(@fName(0), @".BAS") <> 0 Then
            Dim pol As UByte = Room_GetPolicy(rId)
            If (pol And RPOL_QUARANTINE) <> 0 Then
                VCon_PrintLine(0, @"[BLOCKED] ENTRY: is Quarantine (No-Exec). Move file to SHELF: first!")
            ElseIf (pol And RPOL_NO_EXEC) <> 0 Then
                VCon_PrintLine(0, @"[BLOCKED] Room is No-Exec. Move .BAS script to SHELF: to run.")
            Else
                Dim cnt As Integer = Tb_LoadFromRoom(rId, @fName(0))
                If cnt > 0 Then
                    Tb_RunProgram(outFocusTask)
                Else
                    VCon_PrintLine(0, @"[ERR] .BAS script not found.")
                End If
            End If
        Else
            Dim rp As UByte Ptr = SkipSpaces(p + 4)
            Dim spIdx As Integer = -1
            Dim rScan As Integer = 0
            While rp[rScan] <> 0
                If rp[rScan] = 32 Then
                    spIdx = rScan
                    Exit While
                End If
                rScan += 1
            Wend
            Dim extraArgs As UByte Ptr = 0
            If spIdx > 0 Then
                Dim ap As UByte Ptr = SkipSpaces(rp + spIdx + 1)
                If ap[0] <> 0 Then extraArgs = ap
            End If
            Dim errCode As Integer = 0
            Dim tid As Integer = Task_SpawnHxpArgs(rId, @fName(0), extraArgs, 0, errCode)
            If tid > 0 Then
                VCon_Print(0, @"Launched .HXP as Task #")
                VCon_PrintUInt(0, CUInt(tid))
                VCon_PrintLine(0, @" (Alt+H returns to Main>)")
                outFocusTask = tid
            ElseIf errCode = 1 Then
                VCon_PrintLine(0, @"[BLOCKED] ENTRY: is Quarantine (No-Exec). Move file to SHELF: first!")
            ElseIf errCode = 2 Then
                VCon_PrintLine(0, @"[BLOCKED] Room is No-Exec. Move .HXP to SHELF: to execute.")
            ElseIf errCode = 3 Then
                VCon_PrintLine(0, @"[ERR] .HXP file not found.")
            ElseIf errCode = 4 Then
                VCon_PrintLine(0, @"[ERR] Invalid .HXP header (missing HOME magic).")
            Else
                VCon_Print(0, @"[ERR] Failed loading .HXP (code ")
                VCon_PrintUInt(0, CUInt(errCode))
                VCon_PrintLine(0, @")")
            End If
        End If

    ElseIf StrEqualsI(p, @"mem") <> 0 Then
        Cmd_Mem()
    ElseIf StrEqualsI(p, @"testpage") <> 0 Then
        Cmd_TestPage()
    ElseIf StrEqualsI(p, @"ticks") <> 0 Or StrEqualsI(p, @"uptime") <> 0 Then
        Cmd_Uptime()
    ElseIf StrEqualsI(p, @"color") <> 0 Then
        Cmd_Color(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"color ") <> 0 Then
        Cmd_Color(p + 6)
    ElseIf StrEqualsI(p, @"console") <> 0 Then
        If HiResActive <> 0 Then
            VCon_PrintLine(0, @"Console: HIRES (1024x768x32 TrueColor, 8x16)")
        Else
            VCon_PrintLine(0, @"Console: TEXT (80x25 VGA)")
        End If
    ElseIf StrStartsWithI(p, @"console ") <> 0 Then
        Dim cp As UByte Ptr = SkipSpaces(p + 8)
        If StrEqualsI(cp, @"hires") <> 0 Then
            If HiRes_Enable() <> 0 Then
                VCon_PrintLine(0, @"Switched to CONSOLE=HIRES (1024x768x32 TrueColor).")
            Else
                VCon_PrintLine(0, @"Hi-Res VBE adapter not detected.")
            End If
        ElseIf StrEqualsI(cp, @"text") <> 0 Then
            HiRes_Disable()
            VCon_PrintLine(0, @"Switched to CONSOLE=TEXT (80x25 VGA).")
        ElseIf StrEqualsI(cp, @"italic") <> 0 Then
            HiResItalics = HiResItalics Xor 1
            HiResShadowMode = 0
            If HiResActive <> 0 Then Vga_BlitTask(0)
            VCon_PrintLine(0, @"Toggled Hi-Res italic glyphs.")
        Else
            VCon_PrintLine(0, @"Usage: CONSOLE [HIRES | TEXT | ITALIC]")
        End If
    ElseIf StrEqualsI(p, @"spawn clock") <> 0 Then
        Dim tid As Integer = Task_Spawn(@"Clock", Cast(UInteger, @Task_ClockEntry), PRI_NORMAL)
        If tid > 0 Then
            VCon_Print(0, @"Spawned Clock as Task #")
            VCon_PrintUInt(0, CUInt(tid))
            VCon_PrintLine(0, @" (Alt+H returns to Main>)")
            outFocusTask = tid
        Else
            VCon_PrintLine(0, @"Failed to spawn task (max 8 tasks).")
        End If
    ElseIf StrEqualsI(p, @"spawn counter") <> 0 Then
        Dim tid As Integer = Task_Spawn(@"Counter", Cast(UInteger, @Task_CounterEntry), PRI_LOW)
        If tid > 0 Then
            VCon_Print(0, @"Spawned Counter as Task #")
            VCon_PrintUInt(0, CUInt(tid))
            VCon_PrintLine(0, @" (Alt+H returns to Main>)")
            outFocusTask = tid
        Else
            VCon_PrintLine(0, @"Failed to spawn task (max 8 tasks).")
        End If
    ElseIf StrEqualsI(p, @"spawn") <> 0 Or StrStartsWithI(p, @"spawn ") <> 0 Then
        VCon_PrintLine(0, @"Usage: SPAWN <clock|counter>")
    ElseIf StrEqualsI(p, @"leave") <> 0 Then
        Cmd_Leave(0)
    ElseIf StrStartsWithI(p, @"leave ") <> 0 Then
        If StrEqualsI(SkipSpaces(p + 6), @"now") <> 0 Then
            Cmd_Leave(1)
        Else
            VCon_PrintLine(0, @"Usage: LEAVE [NOW]")
        End If
    ElseIf StrEqualsI(p, @"cycle") <> 0 Then
        Cmd_Cycle(0)
    ElseIf StrStartsWithI(p, @"cycle ") <> 0 Then
        If StrEqualsI(SkipSpaces(p + 6), @"now") <> 0 Then
            Cmd_Cycle(1)
        Else
            VCon_PrintLine(0, @"Usage: CYCLE [NOW]")
        End If
    ElseIf StrEqualsI(p, @"help") <> 0 Then
        Cmd_Help(Cast(UByte Ptr, @""))
    ElseIf StrStartsWithI(p, @"help ") <> 0 Then
        Cmd_Help(p + 5)
    Else
        ' Check if bare command matches UTILITY:<CMD>.HXP
        Dim cmdTok(0 To 31) As UByte
        Dim cLen As Integer = 0
        While p[cLen] <> 0 And p[cLen] <> 32 And p[cLen] <> 9 And cLen < 26
            cmdTok(cLen) = CharToUpper(p[cLen])
            cLen += 1
        Wend
        If cLen > 0 And IsAlphaCh(cmdTok(0)) <> 0 Then
            cmdTok(cLen) = 46 : cmdTok(cLen + 1) = 72 : cmdTok(cLen + 2) = 88 : cmdTok(cLen + 3) = 80 : cmdTok(cLen + 4) = 0
            Dim uInfo As HxpFileInfo
            If HouseFS_GetFileInfo(ROOM_UTILITY, @cmdTok(0), @uInfo) <> 0 Then
                Dim uArgs As UByte Ptr = SkipSpaces(p + cLen)
                If uArgs[0] = 0 Then uArgs = 0
                Dim uErr As Integer = 0
                Dim uTid As Integer = Task_SpawnHxpArgs(ROOM_UTILITY, @cmdTok(0), uArgs, 0, uErr)
                If uTid > 0 Then
                    VCon_Print(0, @"Launched UTILITY:")
                    VCon_Print(0, Cast(ZString Ptr, @cmdTok(0)))
                    VCon_Print(0, @" as Task #")
                    VCon_PrintUInt(0, CUInt(uTid))
                    VCon_PrintLine(0, @" (Alt+H returns to Main>)")
                    outFocusTask = uTid
                    Exit Sub
                End If
            End If
        End If
        Tb_ExecStatement(p, 1, outFocusTask)
    End If
End Sub
