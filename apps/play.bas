' ============================================================================
' Home Unified Audio Player (UTILITY:PLAY.HXP) - Milestone 14 Pass 2
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Supports:
'   - Local MEDIA: WAV (8/16-bit, mono/stereo) streaming via SYS_FILE_*
'   - ID3v1 & ID3v2.3/2.4 metadata parsing (TIT2/TPE1/TALB)
'   - .M3U playlists mixing local files and Icecast http:// URLs
'   - Icecast HTTP/1.0 streaming with live Icy-MetaData StreamTitle parsing
'   - Built-in SB16 chime self-test (PLAY TEST)
'   - Pass 3 hook: Mp3_FeedBytes() for freestanding integer MP3 decoding
' ============================================================================

#define MAX_CON_COLS         128
#define MAX_CON_ROWS         48
#define MAX_CON_CELLS        6144

#define COLOR_BLACK          0
#define COLOR_BLUE           1
#define COLOR_GREEN          2
#define COLOR_CYAN           3
#define COLOR_RED            4
#define COLOR_MAGENTA        5
#define COLOR_BROWN          6
#define COLOR_LGRAY          7
#define COLOR_DGRAY          8
#define COLOR_LBLUE          9
#define COLOR_LGREEN         10
#define COLOR_LCYAN          11
#define COLOR_LRED           12
#define COLOR_LMAGENTA       13
#define COLOR_YELLOW         14
#define COLOR_WHITE          15
#define MAKE_COLOR(fg, bg)   (((bg) Shl 4) Or ((fg) And &h0F))

' INT 0x80 Syscall Numbers
#define SYS_EXIT             0
#define SYS_PRINT            1
#define SYS_CLEAR            3
#define SYS_GET_TICKS        4
#define SYS_GET_KEY          5
#define SYS_YIELD            6
#define SYS_LIST_ROOM        11
#define SYS_GET_ARGS         12
#define SYS_SET_CURSOR       13
#define SYS_BLIT_SCREEN      16
#define SYS_GET_CONSOLE_INFO 17
#define SYS_TCP_OPEN         25
#define SYS_TCP_SEND         26
#define SYS_TCP_RECV         27
#define SYS_TCP_CLOSE        28
#define SYS_DNS_RESOLVE      29
#define SYS_FILE_OPEN        34
#define SYS_FILE_READ        35
#define SYS_FILE_SEEK        37
#define SYS_FILE_CLOSE       38
#define SYS_AUDIO_WRITE      40
#define SYS_AUDIO_STOP       41
#define SYS_AUDIO_FM         42
#define SYS_AUDIO_STATUS     43

#define ROOM_MEDIA           4
#define HFS_MODE_READ        1
#define HFS_SEEK_SET         0
#define HFS_SEEK_END         2

#define KEY_ARROW_UP         &h83
#define KEY_ARROW_DOWN       &h84

' Player States & Modes
#define ST_STOPPED           0
#define ST_PLAYING           1
#define ST_PAUSED            2
#define ST_CONNECTING        3
#define ST_ERROR             4

#define SRC_NONE             0
#define SRC_WAV_FILE         1
#define SRC_MP3_FILE         2
#define SRC_ICECAST          3
#define SRC_TEST_TONE        4

#define MAX_PLAYLIST         32
#define PL_PATH_LEN          80
#define PL_LABEL_LEN         48
#define PCM_CHUNK_BYTES      2048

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

Declare Sub PcmRing_DrainToSb16()
Declare Sub mp3_c_reset cdecl Alias "mp3_c_reset" ()
Declare Function mp3_c_decode cdecl Alias "mp3_c_decode" ( _
    ByVal inBuf As UByte Ptr, _
    ByVal inLen As Integer, _
    ByVal pcmOut As Short Ptr, _
    ByVal outConsumed As Integer Ptr, _
    ByVal outRate As UInteger Ptr, _
    ByVal outChans As UInteger Ptr, _
    ByVal outKbps As UInteger Ptr _
) As Integer

Dim Shared Mp3CurRate As UInteger
Dim Shared Mp3CurChans As UInteger
Dim Shared Mp3CurBitrate As UInteger
Dim Shared Mp3FramesDecoded As UInteger

Sub Mp3_DecoderReset()
    Mp3CurRate       = 0
    Mp3CurChans      = 0
    Mp3CurBitrate    = 0
    Mp3FramesDecoded = 0
    mp3_c_reset()
End Sub

Function Mp3_DecodeOneFrame(ByVal inBuf As UByte Ptr, ByVal inLen As Integer, _
                            ByVal pcmOutBytes As UByte Ptr, ByRef outConsumed As Integer) As Integer
    Dim cons As Integer = 0
    Dim rate As UInteger = 0, chans As UInteger = 0, kbps As UInteger = 0
    Dim nBytes As Integer = mp3_c_decode(inBuf, inLen, Cast(Short Ptr, pcmOutBytes), @cons, @rate, @chans, @kbps)
    outConsumed = cons
    If nBytes > 0 Then
        Mp3CurRate    = rate
        Mp3CurChans   = chans
        Mp3CurBitrate = kbps
        Mp3FramesDecoded += 1
    End If
    Return nBytes
End Function

#define MP3_IN_BUF_SIZE      131072
#define ICE_PREBUF_START     49152
#define ICE_PREBUF_REBUF     32768
#define PCM_RING_SIZE        65536

' ============================================================================
' Ring 3 Static Buffers (.bss)
' ============================================================================
Dim Shared ScrBuf(0 To MAX_CON_CELLS - 1) As UShort
Dim Shared ConCols As Integer
Dim Shared ConRows As Integer

Dim Shared ArgBuf(0 To 79) As UByte
Dim Shared PlPaths(0 To MAX_PLAYLIST - 1, 0 To PL_PATH_LEN - 1) As UByte
Dim Shared PlLabels(0 To MAX_PLAYLIST - 1, 0 To PL_LABEL_LEN - 1) As UByte
Dim Shared PlCount As Integer
Dim Shared PlCur As Integer
Dim Shared PlSel As Integer
Dim Shared PlTop As Integer

Dim Shared PlayState As Integer
Dim Shared PlaySrcKind As Integer
Dim Shared AudioStatus As UInteger
Dim Shared CurVol As Integer
Dim Shared IsMuted As Integer

' Metadata Strings
Dim Shared MetaTitle(0 To 63) As UByte
Dim Shared MetaArtist(0 To 47) As UByte
Dim Shared MetaAlbum(0 To 47) As UByte
Dim Shared MetaGenre(0 To 31) As UByte
Dim Shared MetaBitrate(0 To 15) As UByte
Dim Shared StatusLine(0 To 95) As UByte

' Active File / WAV / PCM State
Dim Shared CurFd As Integer
Dim Shared FileTotalBytes As UInteger
Dim Shared DataStartOff As UInteger
Dim Shared DataTotalBytes As UInteger
Dim Shared DataPlayedBytes As UInteger
Dim Shared WavRate As UInteger
Dim Shared WavBits As UInteger
Dim Shared WavChans As UInteger
Dim Shared WavAudioFmt As UInteger
Dim Shared WavBytesPerSec As UInteger
Dim Shared PlayStartTick As UInteger
Dim Shared ElapsedSecs As UInteger
Dim Shared TotalSecs As UInteger

' PCM Staging Buffer (for WAV / Test Chime) & MP3 Streaming Buffers
Dim Shared PcmBuf(0 To PCM_CHUNK_BYTES - 1) As UByte
Dim Shared PcmPending As Integer
Dim Shared PcmOffset As Integer
Dim Shared Mp3InBuf(0 To MP3_IN_BUF_SIZE - 1) As UByte
Dim Shared Mp3InPos As Integer
Dim Shared Mp3InLen As Integer
Dim Shared IceBuffering As Integer
Dim Shared IceBufTarget As Integer
Dim Shared Mp3FileEof As Integer
Dim Shared Mp3FramePcm(0 To 4607) As UByte
Dim Shared PcmRing(0 To PCM_RING_SIZE - 1) As UByte
Dim Shared PcmRingHead As Integer
Dim Shared PcmRingTail As Integer
Dim Shared PcmRingCount As Integer

' Built-in Test Chime State
Dim Shared TestSamplesLeft As UInteger
Dim Shared TestSamplePos As UInteger

' Icecast HTTP/1.0 Streaming State
Dim Shared IceSock As Integer
Dim Shared IceHeaderDone As Integer
Dim Shared IceMetaInt As UInteger
Dim Shared IceAudioCount As UInteger
Dim Shared IceMetaRem As Integer
Dim Shared IceMetaLen As Integer
Dim Shared IceMetaBuf(0 To 4095) As UByte
Dim Shared IceHdrBuf(0 To 2047) As UByte
Dim Shared IceHdrLen As Integer
Dim Shared IceRxBuf(0 To 1499) As UByte
Dim Shared IceAudioBytes As UInteger
Dim Shared IceIsWav As Integer

' Scratch Buffers (M3U / ID3 / File Read)
Dim Shared ScratchBuf(0 To 4095) As UByte
Dim Shared NeedRedraw As Integer
Dim Shared LastUiTick As UInteger

' ============================================================================
' INT 0x80 Syscall Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Function SysGetTicks() As UInteger
    Return CUInt(hxp_syscall3(SYS_GET_TICKS, 0, 0, 0))
End Function

Function SysGetKey() As UByte
    Return CUByte(hxp_syscall3(SYS_GET_KEY, 0, 0, 0) And &hFF)
End Function

Sub SysYield()
    hxp_syscall3(SYS_YIELD, 0, 0, 0)
End Sub

Function SysListRoom(ByVal roomId As Integer, ByVal idx As UInteger, ByVal outEnt As HxpDirEntry Ptr) As Integer
    Return hxp_syscall3(SYS_LIST_ROOM, CUInt(roomId), idx, Cast(UInteger, outEnt))
End Function

Function SysGetArgs(ByVal dst As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, dst), maxLen, 0)
End Function

Sub SysSetCursor(ByVal row As Integer, ByVal col As Integer)
    hxp_syscall3(SYS_SET_CURSOR, CUInt(row), CUInt(col), 0)
End Sub

Sub SysBlitScreen(ByVal buf As UShort Ptr, ByVal cellCount As UInteger)
    hxp_syscall3(SYS_BLIT_SCREEN, Cast(UInteger, buf), cellCount, 0)
End Sub

Function SysGetConsoleInfo() As UInteger
    Return CUInt(hxp_syscall3(SYS_GET_CONSOLE_INFO, 0, 0, 0))
End Function

Function SysFileOpen(ByVal pathPtr As UByte Ptr, ByVal mode As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, pathPtr), mode, 0)
End Function

Function SysFileRead(ByVal fd As Integer, ByVal dst As UByte Ptr, ByVal n As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_READ, CUInt(fd), Cast(UInteger, dst), n)
End Function

Function SysFileSeek(ByVal fd As Integer, ByVal off As Integer, ByVal whence As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_SEEK, CUInt(fd), CUInt(off), whence)
End Function

Function SysFileClose(ByVal fd As Integer) As Integer
    Return hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
End Function

Function SysTcpOpen(ByVal ip As UInteger, ByVal port As UShort) As Integer
    Return hxp_syscall3(SYS_TCP_OPEN, ip, CUInt(port), 0)
End Function

Function SysTcpSend(ByVal sock As Integer, ByVal src As UByte Ptr, ByVal n As UInteger) As Integer
    Return hxp_syscall3(SYS_TCP_SEND, CUInt(sock), Cast(UInteger, src), n)
End Function

Function SysTcpRecv(ByVal sock As Integer, ByVal dst As UByte Ptr, ByVal maxN As UInteger) As Integer
    Return hxp_syscall3(SYS_TCP_RECV, CUInt(sock), Cast(UInteger, dst), maxN)
End Function

Sub SysTcpClose(ByVal sock As Integer)
    hxp_syscall3(SYS_TCP_CLOSE, CUInt(sock), 0, 0)
End Sub

Function SysDnsResolve(ByVal host As UByte Ptr) As UInteger
    Return CUInt(hxp_syscall3(SYS_DNS_RESOLVE, Cast(UInteger, host), 0, 0))
End Function

Function SysAudioWrite(ByVal pcmPtr As UByte Ptr, ByVal n As UInteger, ByVal fmt As UInteger) As Integer
    Return hxp_syscall3(SYS_AUDIO_WRITE, Cast(UInteger, pcmPtr), n, fmt)
End Function

Sub SysAudioStop()
    hxp_syscall3(SYS_AUDIO_STOP, 0, 0, 0)
End Sub

Function SysAudioStatus() As UInteger
    Return CUInt(hxp_syscall3(SYS_AUDIO_STATUS, 0, 0, 0))
End Function

Sub SysAudioSetVol(ByVal vol31 As Integer)
    If vol31 < 0 Then vol31 = 0
    If vol31 > 31 Then vol31 = 31
    hxp_syscall3(SYS_AUDIO_FM, &h1FF, CUInt(vol31), 0)
End Sub

' ============================================================================
' Freestanding String & Memory Helpers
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

Sub StrCopyMax(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal maxChars As Integer)
    Dim i As Integer = 0
    While i < maxChars And src[i] <> 0
        dst[i] = src[i]
        i += 1
    Wend
    dst[i] = 0
End Sub

Sub StrCopyZ(ByVal dst As UByte Ptr, ByVal src As ZString Ptr, ByVal maxChars As Integer)
    StrCopyMax(dst, Cast(UByte Ptr, src), maxChars)
End Sub

Sub StrAppendZ(ByVal dst As UByte Ptr, ByVal src As ZString Ptr, ByVal maxChars As Integer)
    Dim dLen As Integer = StrLen(dst)
    Dim sp As UByte Ptr = Cast(UByte Ptr, src)
    Dim i As Integer = 0
    While (dLen + i) < maxChars And sp[i] <> 0
        dst[dLen + i] = sp[i]
        i += 1
    Wend
    dst[dLen + i] = 0
End Sub

Function StrStartsWithI(ByVal a As UByte Ptr, ByVal prefix As ZString Ptr) As Integer
    Dim bp As UByte Ptr = Cast(UByte Ptr, prefix)
    Dim i As Integer = 0
    While bp[i] <> 0
        If CharUpper(a[i]) <> CharUpper(bp[i]) Then Return 0
        i += 1
    Wend
    Return 1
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

Function StrEndsWithI(ByVal a As UByte Ptr, ByVal suffix As ZString Ptr) As Integer
    Dim sLen As Integer = StrLen(a)
    Dim pLen As Integer = StrLen(Cast(UByte Ptr, suffix))
    If sLen < pLen Then Return 0
    Return StrEqualsI(a + (sLen - pLen), suffix)
End Function

Function ReadU16LE(ByVal p As UByte Ptr) As UShort
    Return CUShort(p[0]) Or (CUShort(p[1]) Shl 8)
End Function

Function ReadU32LE(ByVal p As UByte Ptr) As UInteger
    Return CUInt(p[0]) Or (CUInt(p[1]) Shl 8) Or (CUInt(p[2]) Shl 16) Or (CUInt(p[3]) Shl 24)
End Function

Function ReadU32BE(ByVal p As UByte Ptr) As UInteger
    Return (CUInt(p[0]) Shl 24) Or (CUInt(p[1]) Shl 16) Or (CUInt(p[2]) Shl 8) Or CUInt(p[3])
End Function

Sub TrimTrailingSpaces(ByVal s As UByte Ptr)
    Dim n As Integer = StrLen(s)
    While n > 0 And (s[n - 1] = 32 Or s[n - 1] = 13 Or s[n - 1] = 10 Or s[n - 1] = 9)
        n -= 1
        s[n] = 0
    Wend
End Sub

Sub SetStatus(ByVal msg As ZString Ptr)
    StrCopyZ(@StatusLine(0), msg, 94)
    NeedRedraw = 1
End Sub

Sub ClearMeta()
    MetaTitle(0)   = 0
    MetaArtist(0)  = 0
    MetaAlbum(0)   = 0
    MetaGenre(0)   = 0
    MetaBitrate(0) = 0
End Sub

' ============================================================================
' Screen Drawing Helpers (Dynamic 80x25 / 128x48)
' ============================================================================
Sub Scr_PutCh(ByVal row As Integer, ByVal col As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Or col < 0 Or col >= ConCols Then Exit Sub
    ScrBuf((row * ConCols) + col) = (Cast(UShort, attr) Shl 8) Or ch
End Sub

Sub Scr_FillRow(ByVal row As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or ch
    Dim baseOff As Integer = row * ConCols
    For c As Integer = 0 To ConCols - 1
        ScrBuf(baseOff + c) = cell
    Next
End Sub

Sub Scr_WriteAt(ByVal row As Integer, ByVal col As Integer, ByVal text As ZString Ptr, ByVal attr As UByte)
    If row < 0 Or row >= ConRows Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim i As Integer = 0
    While p[i] <> 0 And (col + i) < ConCols
        Scr_PutCh(row, col + i, p[i], attr)
        i += 1
    Wend
End Sub

Sub Scr_WriteUIntAt(ByVal row As Integer, ByVal col As Integer, ByVal num As UInteger, ByVal attr As UByte)
    Dim digits(0 To 11) As UByte
    Dim cnt As Integer = 0
    If num = 0 Then
        digits(0) = 48 : cnt = 1
    Else
        While num > 0
            digits(cnt) = CUByte((num Mod 10) + 48)
            num = num \ 10
            cnt += 1
        Wend
    End If
    For i As Integer = 0 To cnt - 1
        Scr_PutCh(row, col + i, digits(cnt - 1 - i), attr)
    Next
End Sub

Sub Scr_WriteTimeAt(ByVal row As Integer, ByVal col As Integer, ByVal secs As UInteger, ByVal attr As UByte)
    Dim m As UInteger = secs \ 60
    Dim s As UInteger = secs Mod 60
    Scr_PutCh(row, col + 0, CUByte(48 + ((m \ 10) Mod 10)), attr)
    Scr_PutCh(row, col + 1, CUByte(48 + (m Mod 10)), attr)
    Scr_PutCh(row, col + 2, 58, attr)
    Scr_PutCh(row, col + 3, CUByte(48 + (s \ 10)), attr)
    Scr_PutCh(row, col + 4, CUByte(48 + (s Mod 10)), attr)
End Sub

' ============================================================================
' Playlist Management & .M3U Loader
' ============================================================================
Sub Playlist_Add(ByVal pathPtr As UByte Ptr, ByVal labelPtr As UByte Ptr)
    If PlCount >= MAX_PLAYLIST Then Exit Sub
    If pathPtr = 0 OrElse pathPtr[0] = 0 Then Exit Sub

    Dim isUrl As Integer = StrStartsWithI(pathPtr, @"http://") Or StrStartsWithI(pathPtr, @"https://") Or StrEqualsI(pathPtr, @"TEST")
    Dim hasColon As Integer = 0
    Dim i As Integer = 0
    While pathPtr[i] <> 0
        If pathPtr[i] = 58 Then hasColon = 1 : Exit While
        i += 1
    Wend

    If isUrl <> 0 Or hasColon <> 0 Then
        StrCopyMax(@PlPaths(PlCount, 0), pathPtr, PL_PATH_LEN - 1)
    Else
        StrCopyZ(@PlPaths(PlCount, 0), @"MEDIA:", PL_PATH_LEN - 1)
        StrAppendZ(@PlPaths(PlCount, 0), Cast(ZString Ptr, pathPtr), PL_PATH_LEN - 1)
    End If

    If labelPtr <> 0 AndAlso labelPtr[0] <> 0 Then
        StrCopyMax(@PlLabels(PlCount, 0), labelPtr, PL_LABEL_LEN - 1)
    Else
        StrCopyMax(@PlLabels(PlCount, 0), @PlPaths(PlCount, 0), PL_LABEL_LEN - 1)
    End If
    PlCount += 1
End Sub

Sub Playlist_LoadM3U(ByVal m3uPath As UByte Ptr)
    Dim fd As Integer = SysFileOpen(m3uPath, HFS_MODE_READ)
    If fd < 0 Then
        SetStatus(@"Could not open .M3U playlist.")
        Exit Sub
    End If

    Dim nRead As Integer = SysFileRead(fd, @ScratchBuf(0), 4095)
    SysFileClose(fd)
    If nRead <= 0 Then Exit Sub
    ScratchBuf(nRead) = 0

    Dim pendingLabel(0 To PL_LABEL_LEN - 1) As UByte
    pendingLabel(0) = 0

    Dim lineStart As Integer = 0
    For posIdx As Integer = 0 To nRead
        If posIdx = nRead Or ScratchBuf(posIdx) = 10 Then
            Dim lineBuf(0 To PL_PATH_LEN - 1) As UByte
            Dim lLen As Integer = posIdx - lineStart
            If lLen > (PL_PATH_LEN - 1) Then lLen = PL_PATH_LEN - 1
            For k As Integer = 0 To lLen - 1
                lineBuf(k) = ScratchBuf(lineStart + k)
            Next
            lineBuf(lLen) = 0
            TrimTrailingSpaces(@lineBuf(0))

            Dim sIdx As Integer = 0
            While lineBuf(sIdx) = 32 Or lineBuf(sIdx) = 9
                sIdx += 1
            Wend

            Dim lp As UByte Ptr = @lineBuf(sIdx)
            If lp[0] <> 0 Then
                If StrStartsWithI(lp, @"#EXTINF:") <> 0 Then
                    Dim cIdx As Integer = 8
                    While lp[cIdx] <> 0 And lp[cIdx] <> 44
                        cIdx += 1
                    Wend
                    If lp[cIdx] = 44 And lp[cIdx + 1] <> 0 Then
                        StrCopyMax(@pendingLabel(0), lp + cIdx + 1, PL_LABEL_LEN - 1)
                    End If
                ElseIf lp[0] <> 35 Then
                    Playlist_Add(lp, @pendingLabel(0))
                    pendingLabel(0) = 0
                End If
            End If
            lineStart = posIdx + 1
        End If
    Next
End Sub

Sub Playlist_ScanMediaRoom()
    Dim ent As HxpDirEntry
    Dim idx As UInteger = 0
    While PlCount < MAX_PLAYLIST
        Dim r As Integer = SysListRoom(ROOM_MEDIA, idx, @ent)
        If r <= 0 Then Exit While
        If StrEndsWithI(@ent.NameBuf(0), @".WAV") <> 0 Or _
           StrEndsWithI(@ent.NameBuf(0), @".MP3") <> 0 Then
            Playlist_Add(@ent.NameBuf(0), @ent.NameBuf(0))
        End If
        idx += 1
    Wend
End Sub

' ============================================================================
' ID3v1 & ID3v2.3/2.4 Metadata Parser
' ============================================================================
Sub ExtractId3Text(ByVal dst As UByte Ptr, ByVal maxOut As Integer, ByVal raw As UByte Ptr, ByVal rawLen As Integer)
    If rawLen <= 1 Then Exit Sub
    Dim enc As UByte = raw[0]
    Dim outIdx As Integer = 0
    If enc = 1 Or enc = 2 Then
        ' UTF-16 (skip optional BOM, keep printable low ASCII bytes)
        Dim i As Integer = 1
        If rawLen >= 3 And ((raw[1] = &hFF And raw[2] = &hFE) Or (raw[1] = &hFE And raw[2] = &hFF)) Then
            i = 3
        End If
        While i < rawLen And outIdx < maxOut
            Dim b As UByte = raw[i]
            If b >= 32 And b <= 126 Then
                dst[outIdx] = b
                outIdx += 1
            End If
            i += 1
        Wend
    Else
        ' ISO-8859-1 or UTF-8
        Dim i As Integer = 1
        While i < rawLen And raw[i] <> 0 And outIdx < maxOut
            Dim b As UByte = raw[i]
            If b >= 32 And b <= 126 Then
                dst[outIdx] = b
                outIdx += 1
            End If
            i += 1
        Wend
    End If
    dst[outIdx] = 0
    TrimTrailingSpaces(dst)
End Sub

Function ParseId3Tags(ByVal fd As Integer, ByVal fileSize As UInteger) As UInteger
    Dim audioStart As UInteger = 0

    ' 1. Check ID3v2 header at offset 0
    SysFileSeek(fd, 0, HFS_SEEK_SET)
    Dim hdr(0 To 9) As UByte
    If SysFileRead(fd, @hdr(0), 10) = 10 Then
        If hdr(0) = 73 And hdr(1) = 68 And hdr(2) = 51 Then ' "ID3"
            Dim verMajor As UByte = hdr(3)
            Dim tagSize As UInteger = (CUInt(hdr(6) And &h7F) Shl 21) Or _
                                      (CUInt(hdr(7) And &h7F) Shl 14) Or _
                                      (CUInt(hdr(8) And &h7F) Shl 7) Or _
                                      CUInt(hdr(9) And &h7F)
            audioStart = 10 + tagSize
            If verMajor = 3 Or verMajor = 4 Then
                Dim toRead As UInteger = tagSize
                If toRead > 4096 Then toRead = 4096
                Dim nTag As Integer = SysFileRead(fd, @ScratchBuf(0), toRead)
                Dim posOff As Integer = 0
                While (posOff + 10) <= nTag
                    If ScratchBuf(posOff) = 0 Then Exit While
                    Dim fSize As UInteger
                    If verMajor = 4 Then
                        fSize = (CUInt(ScratchBuf(posOff + 4) And &h7F) Shl 21) Or _
                                (CUInt(ScratchBuf(posOff + 5) And &h7F) Shl 14) Or _
                                (CUInt(ScratchBuf(posOff + 6) And &h7F) Shl 7) Or _
                                CUInt(ScratchBuf(posOff + 7) And &h7F)
                    Else
                        fSize = ReadU32BE(@ScratchBuf(posOff + 4))
                    End If
                    If fSize = 0 Or (posOff + 10 + CInt(fSize)) > nTag Then Exit While

                    Dim pId As UByte Ptr = @ScratchBuf(posOff)
                    Dim pVal As UByte Ptr = @ScratchBuf(posOff + 10)
                    If pId[0] = 84 And pId[1] = 73 And pId[2] = 84 And pId[3] = 50 Then       ' TIT2
                        ExtractId3Text(@MetaTitle(0), 62, pVal, CInt(fSize))
                    ElseIf pId[0] = 84 And pId[1] = 80 And pId[2] = 69 And pId[3] = 49 Then   ' TPE1
                        ExtractId3Text(@MetaArtist(0), 46, pVal, CInt(fSize))
                    ElseIf pId[0] = 84 And pId[1] = 65 And pId[2] = 76 And pId[3] = 66 Then   ' TALB
                        ExtractId3Text(@MetaAlbum(0), 46, pVal, CInt(fSize))
                    End If
                    posOff += 10 + CInt(fSize)
                Wend
            End If
        End If
    End If

    ' 2. Check ID3v1 tag at EOF - 128
    If fileSize >= 128 Then
        If SysFileSeek(fd, CInt(fileSize) - 128, HFS_SEEK_SET) >= 0 Then
            Dim v1(0 To 127) As UByte
            If SysFileRead(fd, @v1(0), 128) = 128 Then
                If v1(0) = 84 And v1(1) = 65 And v1(2) = 71 Then ' "TAG"
                    If MetaTitle(0) = 0 Then
                        For i As Integer = 0 To 29 : MetaTitle(i) = v1(3 + i) : Next
                        MetaTitle(30) = 0 : TrimTrailingSpaces(@MetaTitle(0))
                    End If
                    If MetaArtist(0) = 0 Then
                        For i As Integer = 0 To 29 : MetaArtist(i) = v1(33 + i) : Next
                        MetaArtist(30) = 0 : TrimTrailingSpaces(@MetaArtist(0))
                    End If
                    If MetaAlbum(0) = 0 Then
                        For i As Integer = 0 To 29 : MetaAlbum(i) = v1(63 + i) : Next
                        MetaAlbum(30) = 0 : TrimTrailingSpaces(@MetaAlbum(0))
                    End If
                End If
            End If
        End If
    End If

    SysFileSeek(fd, CInt(audioStart), HFS_SEEK_SET)
    Return audioStart
End Function

' ============================================================================
' Pass 3 MP3 Streaming & PCM Ring Bridge
' ============================================================================
Sub Mp3_Reset()
    Mp3_DecoderReset()
    Mp3InPos     = 0
    Mp3InLen     = 0
    Mp3FileEof   = 0
    PcmRingHead  = 0
    PcmRingTail  = 0
    PcmRingCount = 0
    WavAudioFmt  = 0
    IceBuffering = 1
    IceBufTarget = ICE_PREBUF_START
End Sub

Sub PcmRing_Push(ByVal srcPtr As UByte Ptr, ByVal nBytes As Integer)
    For i As Integer = 0 To nBytes - 1
        If PcmRingCount >= PCM_RING_SIZE Then Exit For
        PcmRing(PcmRingHead) = srcPtr[i]
        PcmRingHead = (PcmRingHead + 1) And (PCM_RING_SIZE - 1)
        PcmRingCount += 1
    Next
End Sub

Sub PcmRing_DrainToSb16()
    If PcmRingCount <= 0 Or WavAudioFmt = 0 Then Exit Sub
    If PlaySrcKind = SRC_ICECAST And IceBuffering <> 0 Then Exit Sub
    For tries As Integer = 0 To 7
        If PcmRingCount <= 0 Then Exit For
        Dim contig As Integer = PCM_RING_SIZE - PcmRingTail
        If contig > PcmRingCount Then contig = PcmRingCount
        If contig > 4096 Then contig = 4096
        Dim wrote As Integer = SysAudioWrite(@PcmRing(PcmRingTail), CUInt(contig), WavAudioFmt)
        If wrote <= 0 Then Exit For
        PcmRingTail  = (PcmRingTail + wrote) And (PCM_RING_SIZE - 1)
        PcmRingCount -= wrote
    Next
End Sub

Sub Mp3_CompactInBuf()
    If Mp3InPos <= 0 Then Exit Sub
    Dim remN As Integer = Mp3InLen - Mp3InPos
    If remN > 0 Then
        Dim dstP As UByte Ptr = @Mp3InBuf(0)
        Dim srcP As UByte Ptr = @Mp3InBuf(Mp3InPos)
        Asm
            push esi
            push edi
            mov esi, [srcP]
            mov edi, [dstP]
            mov ecx, [remN]
            cld
            rep movsb
            pop edi
            pop esi
        End Asm
    End If
    Mp3InLen = remN
    Mp3InPos = 0
End Sub

Sub Mp3_FeedBytes(ByVal buf As UByte Ptr, ByVal nBytes As Integer)
    If nBytes <= 0 Then Exit Sub
    IceAudioBytes += CUInt(nBytes)
    If (MP3_IN_BUF_SIZE - Mp3InLen) < nBytes Then
        Mp3_CompactInBuf()
    End If
    Dim freeSpace As Integer = MP3_IN_BUF_SIZE - Mp3InLen
    If nBytes > freeSpace Then
        Dim dropN As Integer = nBytes - freeSpace
        If dropN >= Mp3InLen Then
            Mp3InLen = 0
            Mp3InPos = 0
        Else
            Mp3InPos = dropN
            Mp3_CompactInBuf()
        End If
    End If
    Dim take As Integer = nBytes
    If take > (MP3_IN_BUF_SIZE - Mp3InLen) Then take = MP3_IN_BUF_SIZE - Mp3InLen
    If take > 0 Then
        Dim dstP As UByte Ptr = @Mp3InBuf(Mp3InLen)
        Asm
            push esi
            push edi
            mov esi, [buf]
            mov edi, [dstP]
            mov ecx, [take]
            cld
            rep movsb
            pop edi
            pop esi
        End Asm
        Mp3InLen += take
    End If
End Sub

Sub Mp3_PumpDecodeStep()
    Dim availIn As Integer = Mp3InLen - Mp3InPos

    If PlaySrcKind = SRC_ICECAST Then
        If IceBuffering <> 0 Then
            If availIn >= IceBufTarget Then
                IceBuffering = 0
                SetStatus(@"Icecast LIVE! Playing MPEG Layer III audio via SB16.")
            Else
                Exit Sub
            End If
        ElseIf PcmRingCount = 0 And availIn < 1500 And (SysAudioStatus() And &h02) = 0 Then
            IceBuffering = 1
            IceBufTarget = ICE_PREBUF_REBUF
            SetStatus(@"Network jitter: re-buffering 2s Icecast cushion...")
            Exit Sub
        End If
    End If

    PcmRing_DrainToSb16()

    Dim minIn As Integer = IIf(Mp3FileEof <> 0, 4, 1500)
    If (PCM_RING_SIZE - PcmRingCount) < 4608 Or availIn < minIn Then Exit Sub

    Dim consumed As Integer = 0
    Dim pcmBytes As Integer = Mp3_DecodeOneFrame(@Mp3InBuf(Mp3InPos), availIn, @Mp3FramePcm(0), consumed)
    If consumed > 0 Then
        Mp3InPos += consumed
        If Mp3InPos >= 32768 Then Mp3_CompactInBuf()
        If PlaySrcKind = SRC_MP3_FILE Then DataPlayedBytes += CUInt(consumed)
    End If

    If pcmBytes > 0 Then
        If WavAudioFmt = 0 And Mp3CurRate > 0 Then
            WavRate        = Mp3CurRate
            WavBits        = 16
            WavChans       = Mp3CurChans
            WavAudioFmt    = (WavRate And &hFFFF) Or &h00010000
            If WavChans = 2 Then WavAudioFmt = WavAudioFmt Or &h00020000
            WavBytesPerSec = WavRate * WavChans * 2
            If PlaySrcKind = SRC_MP3_FILE And Mp3CurBitrate > 0 Then
                TotalSecs = DataTotalBytes \ ((Mp3CurBitrate * 1000) \ 8)
            End If
            If PlaySrcKind = SRC_ICECAST Then
                SetStatus(@"Icecast LIVE! Playing MPEG Layer III audio via SB16.")
            Else
                SetStatus(@"Playing local MP3 via freestanding integer decoder.")
            End If
        End If
        PcmRing_Push(@Mp3FramePcm(0), pcmBytes)
        PcmRing_DrainToSb16()
    End If
End Sub

' ============================================================================
' Playback Stop & Cleanup
' ============================================================================
Sub StopPlayback()
    SysAudioStop()
    If CurFd >= 0 Then
        SysFileClose(CurFd)
        CurFd = -1
    End If
    If IceSock >= 0 Then
        SysTcpClose(IceSock)
        IceSock = -1
    End If
    PcmPending      = 0
    PcmOffset       = 0
    TestSamplesLeft = 0
    PlayState       = ST_STOPPED
    PlaySrcKind     = SRC_NONE
    NeedRedraw      = 1
End Sub

' ============================================================================
' Local WAV / MP3 Opener
' ============================================================================
Function OpenLocalWav(ByVal fd As Integer) As Integer
    SysFileSeek(fd, 0, HFS_SEEK_SET)
    Dim riff(0 To 11) As UByte
    If SysFileRead(fd, @riff(0), 12) <> 12 Then Return 0
    If riff(0) <> 82 Or riff(1) <> 73 Or riff(2) <> 70 Or riff(3) <> 70 Then Return 0 ' "RIFF"
    If riff(8) <> 87 Or riff(9) <> 65 Or riff(10) <> 86 Or riff(11) <> 69 Then Return 0 ' "WAVE"

    Dim gotFmt As Integer = 0
    Dim gotData As Integer = 0
    Dim curOff As UInteger = 12

    While curOff + 8 <= FileTotalBytes
        SysFileSeek(fd, CInt(curOff), HFS_SEEK_SET)
        Dim chdr(0 To 7) As UByte
        If SysFileRead(fd, @chdr(0), 8) <> 8 Then Exit While
        Dim cSize As UInteger = ReadU32LE(@chdr(4))

        If chdr(0) = 102 And chdr(1) = 109 And chdr(2) = 116 And chdr(3) = 32 Then ' "fmt "
            Dim fmtBuf(0 To 15) As UByte
            If cSize >= 16 And SysFileRead(fd, @fmtBuf(0), 16) = 16 Then
                Dim audioFmt As UShort = ReadU16LE(@fmtBuf(0))
                If audioFmt = 1 Then ' Linear PCM
                    WavChans = CUInt(ReadU16LE(@fmtBuf(2)))
                    WavRate  = ReadU32LE(@fmtBuf(4))
                    WavBits  = CUInt(ReadU16LE(@fmtBuf(14)))
                    If (WavChans = 1 Or WavChans = 2) And (WavBits = 8 Or WavBits = 16) And _
                       WavRate >= 4000 And WavRate <= 48000 Then
                        gotFmt = 1
                    End If
                End If
            End If
        ElseIf chdr(0) = 100 And chdr(1) = 97 And chdr(2) = 116 And chdr(3) = 97 Then ' "data"
            DataStartOff   = curOff + 8
            DataTotalBytes = cSize
            gotData        = 1
            Exit While
        End If

        curOff += 8 + cSize
        If (cSize And 1) <> 0 Then curOff += 1
    Wend

    If gotFmt = 0 Or gotData = 0 Then Return 0

    Dim fmtWord As UInteger = WavRate And &hFFFF
    If WavBits = 16 Then fmtWord = fmtWord Or &h00010000
    If WavChans = 2 Then fmtWord = fmtWord Or &h00020000
    WavAudioFmt    = fmtWord
    WavBytesPerSec = WavRate * WavChans * (WavBits \ 8)
    If WavBytesPerSec > 0 Then TotalSecs = DataTotalBytes \ WavBytesPerSec Else TotalSecs = 0

    DataPlayedBytes = 0
    SysFileSeek(fd, CInt(DataStartOff), HFS_SEEK_SET)
    Return 1
End Function

' ============================================================================
' Icecast HTTP/1.0 Stream Opener & Icy-MetaData Parser
' ============================================================================
Function OpenIcecastStream(ByVal urlPtr As UByte Ptr) As Integer
    Dim p As UByte Ptr = urlPtr
    If StrStartsWithI(p, @"http://") <> 0 Then p += 7

    Dim hostBuf(0 To 63) As UByte
    Dim pathBuf(0 To 79) As UByte
    Dim portNum As UShort = 80

    Dim hLen As Integer = 0
    While p[0] <> 0 And p[0] <> 58 And p[0] <> 47 And hLen < 63
        hostBuf(hLen) = p[0]
        hLen += 1
        p += 1
    Wend
    hostBuf(hLen) = 0
    If hLen = 0 Then
        SetStatus(@"Invalid Icecast URL (missing host).")
        Return 0
    End If

    If p[0] = 58 Then ' ':port'
        p += 1
        Dim acc As UInteger = 0
        While p[0] >= 48 And p[0] <= 57
            acc = (acc * 10) + CUInt(p[0] - 48)
            p += 1
        Wend
        If acc > 0 And acc <= 65535 Then portNum = CUShort(acc)
    End If

    If p[0] = 47 Then
        StrCopyMax(@pathBuf(0), p, 78)
    Else
        pathBuf(0) = 47 : pathBuf(1) = 0 ' "/"
    End If

    SetStatus(@"Resolving stream host via DNS...")
    Dim ip As UInteger = SysDnsResolve(@hostBuf(0))
    If ip = 0 Then
        SetStatus(@"DNS lookup failed for Icecast host.")
        Return 0
    End If

    SetStatus(@"Connecting to Icecast server...")
    Dim sock As Integer = SysTcpOpen(ip, portNum)
    If sock < 0 Then
        SetStatus(@"TCP connect failed.")
        Return 0
    End If

    Dim req(0 To 255) As UByte
    req(0) = 0
    StrAppendZ(@req(0), @"GET ", 254)
    StrAppendZ(@req(0), Cast(ZString Ptr, @pathBuf(0)), 254)
    StrAppendZ(@req(0), !" HTTP/1.0\r\nHost: ", 254)
    StrAppendZ(@req(0), Cast(ZString Ptr, @hostBuf(0)), 254)
    StrAppendZ(@req(0), !"\r\nUser-Agent: HomePlay/1.0\r\nIcy-MetaData: 1\r\nConnection: close\r\n\r\n", 254)

    If SysTcpSend(sock, @req(0), CUInt(StrLen(@req(0)))) < 0 Then
        SysTcpClose(sock)
        SetStatus(@"Failed sending Icecast HTTP request.")
        Return 0
    End If

    IceSock       = sock
    IceHeaderDone = 0
    IceHdrLen     = 0
    IceMetaInt    = 0
    IceAudioCount = 0
    IceMetaRem    = 0
    IceMetaLen    = 0
    IceAudioBytes = 0
    IceIsWav      = 0
    PlaySrcKind   = SRC_ICECAST
    PlayState     = ST_CONNECTING
    PlayStartTick = SysGetTicks()
    ElapsedSecs   = 0
    TotalSecs     = 0
    Mp3_Reset()
    SetStatus(@"Connected! Waiting for Icecast headers...")
    Return 1
End Function

Sub ParseIcyHeaders()
    Dim lineStart As Integer = 0
    For i As Integer = 0 To IceHdrLen - 1
        If IceHdrBuf(i) = 10 Then
            Dim lineBuf(0 To 95) As UByte
            Dim lLen As Integer = i - lineStart
            If lLen > 95 Then lLen = 95
            For k As Integer = 0 To lLen - 1 : lineBuf(k) = IceHdrBuf(lineStart + k) : Next
            lineBuf(lLen) = 0
            TrimTrailingSpaces(@lineBuf(0))

            If StrStartsWithI(@lineBuf(0), @"icy-name:") <> 0 Then
                Dim vp As UByte Ptr = @lineBuf(9)
                While vp[0] = 32 : vp += 1 : Wend
                StrCopyMax(@MetaAlbum(0), vp, 46)
                If MetaTitle(0) = 0 Then StrCopyMax(@MetaTitle(0), vp, 62)
            ElseIf StrStartsWithI(@lineBuf(0), @"icy-genre:") <> 0 Then
                Dim vp As UByte Ptr = @lineBuf(10)
                While vp[0] = 32 : vp += 1 : Wend
                StrCopyMax(@MetaGenre(0), vp, 30)
            ElseIf StrStartsWithI(@lineBuf(0), @"icy-br:") <> 0 Then
                Dim vp As UByte Ptr = @lineBuf(7)
                While vp[0] = 32 : vp += 1 : Wend
                StrCopyMax(@MetaBitrate(0), vp, 14)
            ElseIf StrStartsWithI(@lineBuf(0), @"icy-metaint:") <> 0 Then
                Dim vp As UByte Ptr = @lineBuf(12)
                While vp[0] = 32 : vp += 1 : Wend
                Dim acc As UInteger = 0
                While vp[0] >= 48 And vp[0] <= 57
                    acc = (acc * 10) + CUInt(vp[0] - 48)
                    vp += 1
                Wend
                IceMetaInt = acc
            ElseIf StrStartsWithI(@lineBuf(0), @"content-type:") <> 0 Then
                Dim vp As UByte Ptr = @lineBuf(13)
                While vp[0] = 32 : vp += 1 : Wend
                If StrStartsWithI(vp, @"audio/wav") <> 0 Or StrStartsWithI(vp, @"audio/x-wav") <> 0 Then
                    IceIsWav = 1
                End If
            End If
            lineStart = i + 1
        End If
    Next
End Sub

Sub ParseIcyMetaBlock()
    For i As Integer = 0 To IceMetaLen - 13
        If StrStartsWithI(@IceMetaBuf(i), @"StreamTitle='") <> 0 Then
            Dim sPos As Integer = i + 13
            Dim outIdx As Integer = 0
            While sPos < IceMetaLen And outIdx < 62
                If IceMetaBuf(sPos) = 39 Then
                    If (sPos + 1) >= IceMetaLen Or IceMetaBuf(sPos + 1) = 59 Or IceMetaBuf(sPos + 1) = 32 Then
                        Exit While
                    End If
                End If
                MetaTitle(outIdx) = IceMetaBuf(sPos)
                outIdx += 1
                sPos += 1
            Wend
            MetaTitle(outIdx) = 0
            TrimTrailingSpaces(@MetaTitle(0))
            NeedRedraw = 1
            Exit For
        End If
    Next
End Sub

Sub ProcessIceAudio(ByVal buf As UByte Ptr, ByVal nBytes As Integer)
    If nBytes <= 0 Then Exit Sub
    If IceMetaInt = 0 Then
        Mp3_FeedBytes(buf, nBytes)
        Exit Sub
    End If

    Dim idx As Integer = 0
    While idx < nBytes
        If IceMetaRem > 0 Then
            Dim take As Integer = nBytes - idx
            If take > IceMetaRem Then take = IceMetaRem
            For k As Integer = 0 To take - 1
                If IceMetaLen < 4095 Then
                    IceMetaBuf(IceMetaLen) = buf[idx + k]
                    IceMetaLen += 1
                End If
            Next
            idx += take
            IceMetaRem -= take
            If IceMetaRem = 0 Then
                IceMetaBuf(IceMetaLen) = 0
                ParseIcyMetaBlock()
                IceMetaLen = 0
            End If
        ElseIf IceAudioCount >= IceMetaInt Then
            Dim mLen As Integer = CInt(buf[idx]) * 16
            idx += 1
            IceAudioCount = 0
            If mLen > 0 Then
                IceMetaRem = mLen
                IceMetaLen = 0
            End If
        Else
            Dim toAudio As Integer = CInt(IceMetaInt - IceAudioCount)
            Dim avail As Integer = nBytes - idx
            If toAudio > avail Then toAudio = avail
            Mp3_FeedBytes(buf + idx, toAudio)
            IceAudioCount += CUInt(toAudio)
            idx += toAudio
        End If
    Wend
End Sub

' ============================================================================
' Built-In Test Chime Starter (PLAY TEST — 16-bit 22050 Hz Stereo)
' ============================================================================
Sub StartTestChime()
    StopPlayback()
    ClearMeta()
    StrCopyZ(@MetaTitle(0), @"SB16 16-Bit Stereo Chime Self-Test", 62)
    StrCopyZ(@MetaArtist(0), @"Home Built-In Synth", 46)
    StrCopyZ(@MetaAlbum(0), @"22050 Hz | 16-bit Stereo PCM", 46)
    WavRate         = 22050
    WavBits         = 16
    WavChans        = 2
    WavAudioFmt     = 22050 Or &h00010000 Or &h00020000
    WavBytesPerSec  = 22050 * 4
    TestSamplesLeft = 22050 * 3 ' 3 seconds
    TestSamplePos   = 0
    DataTotalBytes  = TestSamplesLeft * 4
    DataPlayedBytes = 0
    TotalSecs       = 3
    ElapsedSecs     = 0
    PlayStartTick   = SysGetTicks()
    PlaySrcKind     = SRC_TEST_TONE
    PlayState       = ST_PLAYING
    SetStatus(@"Playing built-in 3-second SB16 chime (C5-E5-G5 arpeggio)...")
End Sub

Sub FillTestChimeChunk()
    Dim frames As Integer = PCM_CHUNK_BYTES \ 4
    If CUInt(frames) > TestSamplesLeft Then frames = CInt(TestSamplesLeft)
    Dim sp As Short Ptr = Cast(Short Ptr, @PcmBuf(0))

    For i As Integer = 0 To frames - 1
        Dim t As UInteger = TestSamplePos
        ' 3-note arpeggio: 0..1s = ~523 Hz, 1..2s = ~659 Hz, 2..3s = ~784 Hz
        Dim halfPer As UInteger = 21
        If t >= 22050 And t < 44100 Then
            halfPer = 17
        ElseIf t >= 44100 Then
            halfPer = 14
        End If
        Dim amp As Integer = 6000
        If ((t \ halfPer) And 1) <> 0 Then amp = -6000
        sp[(i * 2) + 0] = CShort(amp)
        sp[(i * 2) + 1] = CShort(amp)
        TestSamplePos += 1
    Next

    TestSamplesLeft -= CUInt(frames)
    PcmPending = frames * 4
    PcmOffset  = 0
End Sub

' ============================================================================
' Start Track from Playlist Slot
' ============================================================================
Sub StartTrack(ByVal slotIdx As Integer)
    StopPlayback()
    ClearMeta()
    If slotIdx < 0 Or slotIdx >= PlCount Then Exit Sub

    PlCur = slotIdx
    PlSel = slotIdx
    Dim pPath As UByte Ptr = @PlPaths(slotIdx, 0)

    If StrEqualsI(pPath, @"TEST") <> 0 Then
        StartTestChime()
        Exit Sub
    End If

    If StrStartsWithI(pPath, @"https://") <> 0 Then
        PlayState = ST_ERROR
        SetStatus(@"HTTPS/TLS not supported; use a plain http:// Icecast stream URL.")
        NeedRedraw = 1
        Exit Sub
    End If

    If StrStartsWithI(pPath, @"http://") <> 0 Then
        StrCopyMax(@MetaTitle(0), @PlLabels(slotIdx, 0), 62)
        If OpenIcecastStream(pPath) = 0 Then
            PlayState = ST_ERROR
        End If
        NeedRedraw = 1
        Exit Sub
    End If

    Dim fd As Integer = SysFileOpen(pPath, HFS_MODE_READ)
    If fd < 0 Then
        PlayState = ST_ERROR
        SetStatus(@"Failed to open file in HouseFS.")
        Exit Sub
    End If

    Dim sz As Integer = SysFileSeek(fd, 0, HFS_SEEK_END)
    If sz <= 0 Then
        SysFileClose(fd)
        PlayState = ST_ERROR
        SetStatus(@"File is empty.")
        Exit Sub
    End If

    CurFd          = fd
    FileTotalBytes = CUInt(sz)
    PlayStartTick  = SysGetTicks()
    ElapsedSecs    = 0
    TotalSecs      = 0

    If StrEndsWithI(pPath, @".WAV") <> 0 Then
        StrCopyMax(@MetaTitle(0), @PlLabels(slotIdx, 0), 62)
        If OpenLocalWav(fd) <> 0 Then
            PlaySrcKind = SRC_WAV_FILE
            PlayState   = ST_PLAYING
            SetStatus(@"Streaming WAV PCM to SB16...")
        Else
            SysFileClose(fd)
            CurFd = -1
            PlayState = ST_ERROR
            SetStatus(@"Unsupported WAV format (requires uncompressed 8/16-bit PCM).")
        End If
    Else
        ' MP3 file: parse ID3v1/v2 tags now; integer MP3 frame decoder lands in Pass 3
        DataStartOff    = ParseId3Tags(fd, FileTotalBytes)
        DataTotalBytes  = FileTotalBytes - DataStartOff
        DataPlayedBytes = 0
        If MetaTitle(0) = 0 Then StrCopyMax(@MetaTitle(0), @PlLabels(slotIdx, 0), 62)
        PlaySrcKind = SRC_MP3_FILE
        PlayState   = ST_PLAYING
        Mp3_Reset()
        SetStatus(@"Decoding local MP3 stream...")
    End If
    NeedRedraw = 1
End Sub

' ============================================================================
' Non-Blocking Audio Pump (Called Every Main Loop Iteration)
' ============================================================================
Sub PumpAudio()
    If PlayState <> ST_PLAYING And PlayState <> ST_CONNECTING Then Exit Sub

    ' 1. For WAV / Test Chime: top off both SB16 DMA halves in a tight burst
    If PlaySrcKind = SRC_TEST_TONE Or PlaySrcKind = SRC_WAV_FILE Then
        For burst As Integer = 0 To 3
            If PcmPending = 0 Then
                If PlaySrcKind = SRC_TEST_TONE Then
                    If TestSamplesLeft = 0 Then
                        If (SysAudioStatus() And &h02) = 0 Then
                            StopPlayback()
                            SetStatus(@"SB16 chime self-test complete! Press [R] to replay or [Q] to quit.")
                        End If
                        Exit Sub
                    End If
                    FillTestChimeChunk()
                Else
                    If CurFd < 0 Or DataPlayedBytes >= DataTotalBytes Then
                        If (SysAudioStatus() And &h02) = 0 Then
                            If (PlCur + 1) < PlCount Then
                                StartTrack(PlCur + 1)
                            Else
                                StopPlayback()
                                SetStatus(@"Finished playlist.")
                            End If
                        End If
                        Exit Sub
                    End If
                    Dim remBytes As UInteger = DataTotalBytes - DataPlayedBytes
                    Dim req As UInteger = PCM_CHUNK_BYTES
                    If req > remBytes Then req = remBytes
                    Dim n As Integer = SysFileRead(CurFd, @PcmBuf(0), req)
                    If n <= 0 Then
                        StopPlayback()
                        SetStatus(@"Reached end of WAV file.")
                        Exit Sub
                    End If
                    PcmPending = n
                    PcmOffset  = 0
                End If
            End If

            Dim wrote As Integer = SysAudioWrite(@PcmBuf(PcmOffset), CUInt(PcmPending), WavAudioFmt)
            If wrote <= 0 Then Exit For
            PcmOffset       += wrote
            PcmPending      -= wrote
            DataPlayedBytes += CUInt(wrote)
            If WavBytesPerSec > 0 Then ElapsedSecs = DataPlayedBytes \ WavBytesPerSec
        Next
        Exit Sub
    End If
    If PlaySrcKind = SRC_MP3_FILE Then
        If CurFd >= 0 And Mp3FileEof = 0 And (Mp3InLen - Mp3InPos) < 8192 Then
            If (MP3_IN_BUF_SIZE - Mp3InLen) < 2048 Then Mp3_CompactInBuf()
            Dim freeSpace As Integer = MP3_IN_BUF_SIZE - Mp3InLen
            If freeSpace > 2048 Then freeSpace = 2048
            Dim n As Integer = SysFileRead(CurFd, @Mp3InBuf(Mp3InLen), CUInt(freeSpace))
            If n > 0 Then
                Mp3InLen += n
            Else
                Mp3FileEof = 1
            End If
        End If
        Mp3_PumpDecodeStep()
        ElapsedSecs = (SysGetTicks() - PlayStartTick) \ 100
        If Mp3FileEof <> 0 And (Mp3InLen - Mp3InPos) < 4 And PcmRingCount = 0 Then
            If (PlCur + 1) < PlCount Then
                StartTrack(PlCur + 1)
            Else
                StopPlayback()
                SetStatus(@"Finished MP3 playback.")
            End If
        End If
    ElseIf PlaySrcKind = SRC_ICECAST And IceSock >= 0 Then
        For rxBurst As Integer = 0 To 7
            If IceHeaderDone <> 0 And (Mp3InLen - Mp3InPos) > (MP3_IN_BUF_SIZE - 4096) Then Exit For
            Dim r As Integer = SysTcpRecv(IceSock, @IceRxBuf(0), 1400)
            If r < 0 Then
                StopPlayback()
                SetStatus(@"Icecast stream disconnected by server.")
                Exit Sub
            ElseIf r = 0 Then
                Exit For
            End If
            If IceHeaderDone = 0 Then
                Dim bodyStart As Integer = -1
                For i As Integer = 0 To r - 1
                    If IceHdrLen < 2046 Then
                        IceHdrBuf(IceHdrLen) = IceRxBuf(i)
                        IceHdrLen += 1
                    End If
                    If IceHdrLen >= 4 And _
                       IceHdrBuf(IceHdrLen - 4) = 13 And IceHdrBuf(IceHdrLen - 3) = 10 And _
                       IceHdrBuf(IceHdrLen - 2) = 13 And IceHdrBuf(IceHdrLen - 1) = 10 Then
                        bodyStart = i + 1
                        Exit For
                    End If
                Next
                If bodyStart >= 0 Then
                    IceHdrBuf(IceHdrLen) = 0
                    IceHeaderDone = 1
                    PlayState     = ST_PLAYING
                    ParseIcyHeaders()
                    SetStatus(@"Icecast live! Buffering MP3 frames...")
                    If bodyStart < r Then
                        ProcessIceAudio(@IceRxBuf(bodyStart), r - bodyStart)
                    End If
                End If
            Else
                ProcessIceAudio(@IceRxBuf(0), r)
            End If
        Next
        If IceHeaderDone <> 0 Then Mp3_PumpDecodeStep()
        ElapsedSecs = (SysGetTicks() - PlayStartTick) \ 100
    End If
End Sub

' ============================================================================
' Dynamic 80x25 / 128x48 Player TUI Renderer
' ============================================================================
Sub Play_Render()
    Dim bgAttr   As UByte = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    Dim barAttr  As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim lblAttr  As UByte = MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK)
    Dim valAttr  As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLACK)
    Dim hiAttr   As UByte = MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK)
    Dim selAttr  As UByte = MAKE_COLOR(COLOR_BLACK, COLOR_LCYAN)
    Dim dimAttr  As UByte = MAKE_COLOR(COLOR_DGRAY, COLOR_BLACK)
    Dim okAttr   As UByte = MAKE_COLOR(COLOR_LGREEN, COLOR_BLACK)
    Dim errAttr  As UByte = MAKE_COLOR(COLOR_LRED, COLOR_BLACK)

    For r As Integer = 0 To ConRows - 1
        Scr_FillRow(r, 32, bgAttr)
    Next

    ' Row 0: Header Bar
    Scr_FillRow(0, 32, barAttr)
    Scr_WriteAt(0, 2, @"HOME AUDIO PLAYER (UTILITY:PLAY.HXP)", barAttr)
    If (AudioStatus And 1) <> 0 Then
        Scr_WriteAt(0, ConCols - 29, @"VOL:", barAttr)
        If IsMuted <> 0 Then
            Scr_WriteAt(0, ConCols - 25, @"MUTE ", barAttr)
        Else
            Scr_WriteUIntAt(0, ConCols - 25, CUInt((CurVol * 100) \ 31), barAttr)
            Scr_WriteAt(0, ConCols - 22, @"% ", barAttr)
        End If
        Scr_WriteAt(0, ConCols - 18, @"SB16: READY", barAttr)
    Else
        Scr_WriteAt(0, ConCols - 18, @"SB16: NO DRIVER", barAttr)
    End If

    ' Rows 2..8: Now Playing Metadata Panel
    Scr_WriteAt(2, 2, @"NOW PLAYING", hiAttr)
    Scr_FillRow(3, 45, dimAttr)

    Scr_WriteAt(4, 2, @"Title : ", lblAttr)
    If MetaTitle(0) <> 0 Then
        Scr_WriteAt(4, 10, Cast(ZString Ptr, @MetaTitle(0)), valAttr)
    Else
        Scr_WriteAt(4, 10, @"(none)", dimAttr)
    End If

    Scr_WriteAt(5, 2, @"Artist: ", lblAttr)
    If MetaArtist(0) <> 0 Then
        Scr_WriteAt(5, 10, Cast(ZString Ptr, @MetaArtist(0)), valAttr)
    Else
        Scr_WriteAt(5, 10, @"-", dimAttr)
    End If

    Scr_WriteAt(6, 2, @"Album : ", lblAttr)
    If MetaAlbum(0) <> 0 Then
        Scr_WriteAt(6, 10, Cast(ZString Ptr, @MetaAlbum(0)), valAttr)
    Else
        Scr_WriteAt(6, 10, @"-", dimAttr)
    End If

    Scr_WriteAt(7, 2, @"State : ", lblAttr)
    If PlayState = ST_PLAYING Then
        If PlaySrcKind = SRC_ICECAST And IceBuffering <> 0 Then
            Scr_WriteAt(7, 10, @"BUFFERING", hiAttr)
        Else
            Scr_WriteAt(7, 10, @"PLAYING", okAttr)
        End If
    ElseIf PlayState = ST_PAUSED Then
        Scr_WriteAt(7, 10, @"PAUSED", hiAttr)
    ElseIf PlayState = ST_CONNECTING Then
        Scr_WriteAt(7, 10, @"CONNECTING", hiAttr)
    ElseIf PlayState = ST_ERROR Then
        Scr_WriteAt(7, 10, @"ERROR", errAttr)
    Else
        Scr_WriteAt(7, 10, @"STOPPED", dimAttr)
    End If

    Scr_WriteAt(7, 24, @"Time: ", lblAttr)
    Scr_WriteTimeAt(7, 30, ElapsedSecs, valAttr)
    If TotalSecs > 0 Then
        Scr_WriteAt(7, 35, @" / ", dimAttr)
        Scr_WriteTimeAt(7, 38, TotalSecs, valAttr)
    ElseIf PlaySrcKind = SRC_ICECAST Then
        Scr_WriteAt(7, 36, @" [LIVE]  RX=", okAttr)
        Scr_WriteUIntAt(7, 48, IceAudioBytes \ 1024, valAttr)
        Scr_WriteAt(7, 55, @"KB  BUF=", dimAttr)
        Scr_WriteUIntAt(7, 63, CUInt((Mp3InLen - Mp3InPos) \ 1024), valAttr)
        Scr_WriteAt(7, 67, @"KB", dimAttr)
    End If

    ' Row 8: Progress Bar
    Dim barW As Integer = ConCols - 6
    If barW > 70 Then barW = 70
    Scr_PutCh(8, 2, 91, dimAttr) ' '['
    Dim filled As Integer = 0
    If DataTotalBytes > 0 Then
        filled = CInt((DataPlayedBytes \ 1024) * CUInt(barW) \ ((DataTotalBytes \ 1024) + 1))
        If filled > barW Then filled = barW
    End If
    For x As Integer = 0 To barW - 1
        If x < filled Then
            Scr_PutCh(8, 3 + x, 61, okAttr) ' '='
        Else
            Scr_PutCh(8, 3 + x, 45, dimAttr) ' '-'
        End If
    Next
    Scr_PutCh(8, 3 + barW, 93, dimAttr) ' ']'

    ' Rows 10..(ConRows-3): Playlist Pane
    Scr_WriteAt(10, 2, @"PLAYLIST (", hiAttr)
    Scr_WriteUIntAt(10, 12, CUInt(PlCount), hiAttr)
    Scr_WriteAt(10, 15, @" items)", hiAttr)
    Scr_FillRow(11, 45, dimAttr)

    Dim listRows As Integer = ConRows - 15
    If listRows < 4 Then listRows = 4
    If PlSel < PlTop Then PlTop = PlSel
    If PlSel >= PlTop + listRows Then PlTop = PlSel - listRows + 1
    If PlTop < 0 Then PlTop = 0

    If PlCount = 0 Then
        Scr_WriteAt(12, 4, @"(No audio files in MEDIA:. Try 'PLAY TEST' or 'PLAY http://host:port/mount')", dimAttr)
    Else
        For r As Integer = 0 To listRows - 1
            Dim idx As Integer = PlTop + r
            If idx >= PlCount Then Exit For
            Dim scrR As Integer = 12 + r
            Dim rAttr As UByte = bgAttr
            If idx = PlSel Then
                Scr_FillRow(scrR, 32, selAttr)
                rAttr = selAttr
            End If
            If idx = PlCur And PlayState = ST_PLAYING Then
                Scr_WriteAt(scrR, 2, @">", rAttr)
            End If
            Scr_WriteUIntAt(scrR, 4, CUInt(idx + 1), rAttr)
            Scr_WriteAt(scrR, 7, Cast(ZString Ptr, @PlLabels(idx, 0)), rAttr)
        Next
    End If

    ' Row ConRows - 2: Status Message
    Scr_WriteAt(ConRows - 2, 2, Cast(ZString Ptr, @StatusLine(0)), hiAttr)

    ' Row ConRows - 1: Bottom Keybinding Bar
    Scr_FillRow(ConRows - 1, 32, barAttr)
    Scr_WriteAt(ConRows - 1, 1, @"[Spc]Pause [Ent]Play [N/P]Trk [+/-]Vol [M]Mute [T]Chime [S]Stop [Q]Quit", barAttr)

    SysSetCursor(ConRows - 1, ConCols - 1)
    SysBlitScreen(@ScrBuf(0), CUInt(ConCols * ConRows))
    NeedRedraw = 0
    LastUiTick = SysGetTicks()
End Sub

' ============================================================================
' Ring 3 Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    Dim cInfo As UInteger = SysGetConsoleInfo()
    ConCols = CInt(cInfo And &hFF)
    ConRows = CInt((cInfo Shr 8) And &hFF)
    If ConCols < 80 Or ConCols > MAX_CON_COLS Then ConCols = 80
    If ConRows < 25 Or ConRows > MAX_CON_ROWS Then ConRows = 25

    CurFd        = -1
    IceSock      = -1
    PlCount      = 0
    PlCur        = 0
    PlSel        = 0
    PlTop        = 0
    PlayState    = ST_STOPPED
    PlaySrcKind  = SRC_NONE
    AudioStatus  = SysAudioStatus()
    CurVol       = 31
    IsMuted      = 0
    If (AudioStatus And 1) <> 0 Then SysAudioSetVol(CurVol)
    ClearMeta()
    SetStatus(@"Ready.")

    Dim argLen As Integer = SysGetArgs(@ArgBuf(0), 79)
    TrimTrailingSpaces(@ArgBuf(0))

    If argLen <= 0 Or ArgBuf(0) = 0 Then
        Playlist_ScanMediaRoom()
        If PlCount > 0 Then
            StartTrack(0)
        Else
            SetStatus(@"MEDIA: has no .WAV/.MP3 files. Press [T] for SB16 chime self-test.")
        End If
    ElseIf StrEqualsI(@ArgBuf(0), @"TEST") <> 0 Then
        Playlist_Add(Cast(UByte Ptr, @"TEST"), Cast(UByte Ptr, @"SB16 16-Bit Stereo Chime Test"))
        StartTrack(0)
    ElseIf StrEndsWithI(@ArgBuf(0), @".M3U") <> 0 Then
        Playlist_LoadM3U(@ArgBuf(0))
        If PlCount > 0 Then StartTrack(0)
    Else
        Playlist_Add(@ArgBuf(0), @ArgBuf(0))
        StartTrack(0)
    End If

    Play_Render()

    Do
        PumpAudio()

        Dim k As UByte = SysGetKey()
        If k <> 0 Then
            If k = 27 Or k = 113 Or k = 81 Then ' Esc / q / Q
                Exit Do
            ElseIf k = 32 Then ' Space: Pause / Resume
                If PlayState = ST_PLAYING Then
                    SysAudioStop()
                    PlayState = ST_PAUSED
                    SetStatus(@"Paused.")
                ElseIf PlayState = ST_PAUSED Then
                    PlayState = ST_PLAYING
                    SetStatus(@"Resumed.")
                End If
            ElseIf k = 115 Or k = 83 Then ' S: Stop
                StopPlayback()
                SetStatus(@"Stopped.")
            ElseIf k = 116 Or k = 84 Then ' T: Built-in SB16 Chime Test
                StartTestChime()
            ElseIf k = 114 Or k = 82 Then ' R: Restart current
                If PlaySrcKind = SRC_TEST_TONE Then
                    StartTestChime()
                ElseIf PlCount > 0 Then
                    StartTrack(PlCur)
                End If
            ElseIf k = 110 Or k = 78 Then ' N: Next track
                If PlCount > 0 And (PlCur + 1) < PlCount Then StartTrack(PlCur + 1)
            ElseIf k = 112 Or k = 80 Then ' P: Prev track
                If PlCount > 0 And PlCur > 0 Then StartTrack(PlCur - 1)
            ElseIf k = KEY_ARROW_UP Then
                If PlSel > 0 Then PlSel -= 1 : NeedRedraw = 1
            ElseIf k = KEY_ARROW_DOWN Then
                If (PlSel + 1) < PlCount Then PlSel += 1 : NeedRedraw = 1
            ElseIf k = 10 Then ' Enter: play selected
                If PlCount > 0 Then StartTrack(PlSel)
            ElseIf k = 43 Or k = 61 Then ' + or =: Volume Up
                IsMuted = 0
                CurVol += 2
                If CurVol > 31 Then CurVol = 31
                SysAudioSetVol(CurVol)
                NeedRedraw = 1
            ElseIf k = 45 Or k = 95 Then ' - or _: Volume Down
                IsMuted = 0
                CurVol -= 2
                If CurVol < 0 Then CurVol = 0
                SysAudioSetVol(CurVol)
                NeedRedraw = 1
            ElseIf k = 109 Or k = 77 Then ' m / M: Mute toggle
                IsMuted = IsMuted Xor 1
                If IsMuted <> 0 Then SysAudioSetVol(0) Else SysAudioSetVol(CurVol)
                NeedRedraw = 1
            End If
        End If

        Dim nowTick As UInteger = SysGetTicks()
        If NeedRedraw <> 0 Or (nowTick - LastUiTick) >= 25 Then
            Play_Render()
            PcmRing_DrainToSb16()
        End If

        ' Yield cleanly when idle, when SB16's 32 KB ring is full, or while waiting on TCP/disk
        Dim aSt As UInteger = SysAudioStatus()
        If PlayState <> ST_PLAYING Then
            SysYield()
        ElseIf PlaySrcKind = SRC_MP3_FILE Or PlaySrcKind = SRC_ICECAST Then
            If (aSt And &h10) = 0 Then
                If (PCM_RING_SIZE - PcmRingCount) >= 4608 And (Mp3InLen - Mp3InPos) >= 1500 Then
                    Mp3_PumpDecodeStep()
                Else
                    SysYield()
                End If
            ElseIf PcmRingCount = 0 And (Mp3InLen - Mp3InPos) < 1500 Then
                SysYield()
            End If
        ElseIf (aSt And &h02) <> 0 And (aSt And &h10) = 0 Then
            SysYield()
        End If
    Loop

    StopPlayback()
    SysExit(0)
End Sub
