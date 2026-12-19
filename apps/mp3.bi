' ============================================================================
' Home Freestanding Integer MPEG-1 / MPEG-2 Layer III (MP3) Decoder
' Pure 32-bit FreeBASIC (Zero C, Zero libc/libfb, Zero Floating Point)
' Fixed-Point Pipeline: Q24 spectral samples, Q15 DSP LUTs, 3-inst Asm MUL
' ============================================================================

#define MP3_MAX_FRAME_BYTES  1448
#define MP3_RES_SIZE         4096

Type Mp3GranuleInfo
    Part23Len       As UInteger
    BigValues       As UInteger
    GlobalGain      As Integer
    ScalefacComp    As UInteger
    WinSwitch       As UByte
    BlockType       As UByte
    MixedFlag       As UByte
    Preflag         As UByte
    ScalefacScale   As UByte
    Count1Tab       As UByte
    Region0Count    As UByte
    Region1Count    As UByte
    TableSel(0 To 2) As UByte
    SubblockGain(0 To 2) As UByte
End Type

' ============================================================================
' Standard ISO/IEC 11172-3 & 13818-3 Rate & Scalefactor Band Tables
' ============================================================================
Dim Shared Mp3Bitrates1(0 To 15) As UShort = { _
    0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0 _
}
Dim Shared Mp3Bitrates2(0 To 15) As UShort = { _
    0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0 _
}
Dim Shared Mp3Rates(0 To 8) As UShort = { _
    44100, 48000, 32000, _
    22050, 24000, 16000, _
    11025, 12000, 8000   _
}

Dim Shared Mp3GainPow2(0 To 3) As UInteger = { 32768, 38968, 46341, 55109 }

Dim Shared Mp3Slen1(0 To 15) As UByte = { 0, 0, 0, 0, 3, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4 }
Dim Shared Mp3Slen2(0 To 15) As UByte = { 0, 1, 2, 3, 0, 1, 2, 3, 1, 2, 3, 1, 2, 3, 2, 3 }
Dim Shared Mp3PreTab(0 To 21) As UByte = { _
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 3, 2, 0 _
}

Dim Shared Mp3SfbLong(0 To 8, 0 To 22) As UShort = { _
    { 0,4,8,12,16,20,24,30,36,44,52,62,74,90,110,134,162,196,238,288,342,418,576 }, _
    { 0,4,8,12,16,20,24,30,36,42,50,60,72,88,106,128,156,190,230,276,330,384,576 }, _
    { 0,4,8,12,16,20,24,30,36,44,54,66,82,102,126,156,194,240,296,364,448,550,576 }, _
    { 0,6,12,18,24,30,36,44,54,66,80,96,116,140,168,200,238,284,336,396,464,522,576 }, _
    { 0,6,12,18,24,30,36,44,54,66,80,96,114,136,162,194,232,278,332,394,464,540,576 }, _
    { 0,6,12,18,24,30,36,44,54,66,80,96,116,140,168,200,238,284,336,396,464,522,576 }, _
    { 0,6,12,18,24,30,36,44,54,66,80,96,116,140,168,200,238,284,336,396,464,522,576 }, _
    { 0,6,12,18,24,30,36,44,54,66,80,96,116,140,168,200,238,284,336,396,464,522,576 }, _
    { 0,12,24,36,48,60,72,88,108,132,160,192,232,280,336,400,476,566,568,570,572,574,576 } _
}

Dim Shared Mp3SfbShort(0 To 8, 0 To 13) As UShort = { _
    { 0,4,8,12,16,22,30,40,52,66,84,106,136,192 }, _
    { 0,4,8,12,16,22,28,38,50,64,80,100,126,192 }, _
    { 0,4,8,12,16,22,30,42,58,78,104,138,180,192 }, _
    { 0,4,8,12,18,24,32,42,56,74,100,132,174,192 }, _
    { 0,4,8,12,18,26,36,48,62,80,104,136,180,192 }, _
    { 0,4,8,12,18,26,36,48,62,80,104,134,174,192 }, _
    { 0,4,8,12,18,26,36,48,62,80,104,134,174,192 }, _
    { 0,4,8,12,18,26,36,48,62,80,104,134,174,192 }, _
    { 0,8,16,24,36,52,72,96,124,160,162,164,166,192 } _
}

' ============================================================================
' Decoder State (.bss)
' ============================================================================
Dim Shared Mp3ResBuf(0 To MP3_RES_SIZE - 1) As UByte
Dim Shared Mp3ResLen As Integer

Dim Shared Mp3BitPtr As UByte Ptr
Dim Shared Mp3BitPos As Integer
Dim Shared Mp3BitLim As Integer

Dim Shared Mp3CurRate As UInteger
Dim Shared Mp3CurChans As UInteger
Dim Shared Mp3CurBitrate As UInteger
Dim Shared Mp3FramesDecoded As UInteger

Dim Shared Mp3Scfsi(0 To 1, 0 To 3) As UByte
Dim Shared Mp3GrInfo(0 To 1, 0 To 1) As Mp3GranuleInfo
Dim Shared Mp3ScfL(0 To 1, 0 To 22) As UByte
Dim Shared Mp3ScfS(0 To 1, 0 To 12, 0 To 2) As UByte

Dim Shared Mp3IsBuf(0 To 575) As Integer
Dim Shared Mp3Xr(0 To 1, 0 To 575) As Integer
Dim Shared Mp3TmpXr(0 To 575) As Integer
Dim Shared Mp3ZeroPart(0 To 1) As Integer
Dim Shared Mp3Overlap(0 To 1, 0 To 31, 0 To 17) As Integer
Dim Shared Mp3VBuf(0 To 1, 0 To 1023) As Integer
Dim Shared Mp3VOff(0 To 1) As Integer
Dim Shared Mp3ImdctRaw(0 To 35) As Integer

' ============================================================================
' 3-Instruction Fixed-Point Primitives (Zero 64-bit Runtime Helper Calls)
' ============================================================================
Function Mp3_MulQ15(ByVal a As Integer, ByVal b As Integer) As Integer
    Dim res As Integer
    Asm
        mov eax, [a]
        imul dword ptr [b]
        shrd eax, edx, 15
        mov [res], eax
    End Asm
    Return res
End Function

Function Mp3_DequantScale(ByVal p43 As UInteger, ByVal g2 As UInteger, ByVal shift As Integer) As Integer
    Dim res As Integer = 0
    Asm
        mov eax, [p43]
        mul dword ptr [g2]
        mov ecx, [shift]
        cmp ecx, 0
        jge .dq_shl
        neg ecx
        cmp ecx, 63
        ja  .dq_zero
        cmp ecx, 32
        jae .dq_shr32
        shrd eax, edx, cl
        shr edx, cl
        jmp .dq_clamp
    .dq_shr32:
        sub ecx, 32
        mov eax, edx
        shr eax, cl
        xor edx, edx
        jmp .dq_clamp
    .dq_shl:
        cmp ecx, 31
        ja  .dq_sat
        test edx, edx
        jnz .dq_sat
        shld edx, eax, cl
        shl eax, cl
    .dq_clamp:
        test edx, edx
        jnz .dq_sat
        cmp eax, 0x3FFFFFFF
        ja  .dq_sat
        mov [res], eax
        jmp .dq_done
    .dq_sat:
        mov dword ptr [res], 0x3FFFFFFF
        jmp .dq_done
    .dq_zero:
        mov dword ptr [res], 0
    .dq_done:
    End Asm
    Return res
End Function

Function Mp3_Pow43Val(ByVal v As UInteger) As UInteger
    If v <= 1023 Then Return Mp3Pow43(v)
    If v > 8206 Then v = 8206
    Dim q As UInteger = v Shr 3
    Dim r As UInteger = v And 7
    Dim lo As UInteger = Mp3Pow43(q) Shl 4
    Dim hi As UInteger = Mp3Pow43(q + 1) Shl 4
    Return lo + (((hi - lo) * r) Shr 3)
End Function

' ============================================================================
' Bitstream Reader (MSB-First, Bounds-Safe)
' ============================================================================
Sub Mp3_BrInit(ByVal bufPtr As UByte Ptr, ByVal startBit As Integer, ByVal limitBit As Integer)
    Mp3BitPtr = bufPtr
    Mp3BitPos = startBit
    Mp3BitLim = limitBit
End Sub

Function Mp3_BrGet1() As Integer
    If Mp3BitPos >= Mp3BitLim Then Return 0
    Dim b As Integer = CInt((Mp3BitPtr[Mp3BitPos Shr 3] Shr (7 - (Mp3BitPos And 7))) And 1)
    Mp3BitPos += 1
    Return b
End Function

Function Mp3_BrGetBits(ByVal n As Integer) As UInteger
    If n <= 0 Then Return 0
    Dim acc As UInteger = 0
    For i As Integer = 1 To n
        acc = (acc Shl 1) Or CUInt(Mp3_BrGet1())
    Next
    Return acc
End Function

' ============================================================================
' Decoder Reset
' ============================================================================
Sub Mp3_DecoderReset()
    Mp3ResLen        = 0
    Mp3CurRate       = 0
    Mp3CurChans      = 0
    Mp3CurBitrate    = 0
    Mp3FramesDecoded = 0
    Mp3VOff(0)       = 0
    Mp3VOff(1)       = 0
    For ch As Integer = 0 To 1
        For sb As Integer = 0 To 31
            For i As Integer = 0 To 17
                Mp3Overlap(ch, sb, i) = 0
            Next
        Next
        For i As Integer = 0 To 1023
            Mp3VBuf(ch, i) = 0
        Next
    Next
End Sub

' ============================================================================
' Frame Header Validator & Parser
' ============================================================================
Function Mp3_ParseHeader(ByVal p As UByte Ptr, ByRef outMpegVer As Integer, _
                         ByRef outSrIdx As Integer, ByRef outRate As UInteger, _
                         ByRef outBitrate As UInteger, ByRef outChans As Integer, _
                         ByRef outMode As Integer, ByRef outModeExt As Integer, _
                         ByRef outHasCrc As Integer) As Integer
    If p[0] <> &hFF Or (p[1] And &hE0) <> &hE0 Then Return 0
    Dim verId As Integer = CInt((p[1] Shr 3) And 3)
    If verId = 1 Then Return 0
    Dim layer As Integer = CInt((p[1] Shr 1) And 3)
    If layer <> 1 Then Return 0

    Dim brIdx As Integer = CInt((p[2] Shr 4) And &h0F)
    Dim srRaw As Integer = CInt((p[2] Shr 2) And 3)
    If brIdx = 0 Or brIdx = 15 Or srRaw = 3 Then Return 0

    Dim pad As Integer = CInt((p[2] Shr 1) And 1)
    Dim mode As Integer = CInt((p[3] Shr 6) And 3)
    Dim modeExt As Integer = CInt((p[3] Shr 4) And 3)

    Dim srIdx As Integer
    Dim kbps As UInteger
    Dim frameLen As UInteger
    If verId = 3 Then
        srIdx      = srRaw
        kbps       = CUInt(Mp3Bitrates1(brIdx))
        outRate    = CUInt(Mp3Rates(srIdx))
        frameLen   = ((144000 * kbps) \ outRate) + CUInt(pad)
        outMpegVer = 1
    Else
        srIdx      = IIf(verId = 2, 3 + srRaw, 6 + srRaw)
        kbps       = CUInt(Mp3Bitrates2(brIdx))
        outRate    = CUInt(Mp3Rates(srIdx))
        frameLen   = ((72000 * kbps) \ outRate) + CUInt(pad)
        outMpegVer = 2
    End If

    If frameLen < 24 Or frameLen > MP3_MAX_FRAME_BYTES Then Return 0

    outSrIdx   = srIdx
    outBitrate = kbps
    outChans   = IIf(mode = 3, 1, 2)
    outMode    = mode
    outModeExt = modeExt
    outHasCrc  = IIf((p[1] And 1) = 0, 1, 0)
    Return CInt(frameLen)
End Function

' ============================================================================
' Stage 3: Scalefactors (MPEG-1 & MPEG-2 LSF)
' ============================================================================
Sub Mp3_DecodeScalefactors(ByVal mpegVer As Integer, ByVal gr As Integer, ByVal ch As Integer, _
                           ByVal isIntCh As Integer)
    Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)

    If mpegVer = 1 Then
        Dim slen1 As Integer = CInt(Mp3Slen1(gi->ScalefacComp And 15))
        Dim slen2 As Integer = CInt(Mp3Slen2(gi->ScalefacComp And 15))

        If gi->WinSwitch <> 0 And gi->BlockType = 2 Then
            If gi->MixedFlag <> 0 Then
                For sfb As Integer = 0 To 7
                    Mp3ScfL(ch, sfb) = CUByte(Mp3_BrGetBits(slen1))
                Next
                For sfb As Integer = 3 To 5
                    For w As Integer = 0 To 2
                        Mp3ScfS(ch, sfb, w) = CUByte(Mp3_BrGetBits(slen1))
                    Next
                Next
                For sfb As Integer = 6 To 11
                    For w As Integer = 0 To 2
                        Mp3ScfS(ch, sfb, w) = CUByte(Mp3_BrGetBits(slen2))
                    Next
                Next
            Else
                For sfb As Integer = 0 To 5
                    For w As Integer = 0 To 2
                        Mp3ScfS(ch, sfb, w) = CUByte(Mp3_BrGetBits(slen1))
                    Next
                Next
                For sfb As Integer = 6 To 11
                    For w As Integer = 0 To 2
                        Mp3ScfS(ch, sfb, w) = CUByte(Mp3_BrGetBits(slen2))
                    Next
                Next
            End If
            Mp3ScfS(ch, 12, 0) = 0 : Mp3ScfS(ch, 12, 1) = 0 : Mp3ScfS(ch, 12, 2) = 0
        Else
            If gr = 0 Or Mp3Scfsi(ch, 0) = 0 Then
                For sfb As Integer = 0 To 5 : Mp3ScfL(ch, sfb) = CUByte(Mp3_BrGetBits(slen1)) : Next
            End If
            If gr = 0 Or Mp3Scfsi(ch, 1) = 0 Then
                For sfb As Integer = 6 To 10 : Mp3ScfL(ch, sfb) = CUByte(Mp3_BrGetBits(slen1)) : Next
            End If
            If gr = 0 Or Mp3Scfsi(ch, 2) = 0 Then
                For sfb As Integer = 11 To 15 : Mp3ScfL(ch, sfb) = CUByte(Mp3_BrGetBits(slen2)) : Next
            End If
            If gr = 0 Or Mp3Scfsi(ch, 3) = 0 Then
                For sfb As Integer = 16 To 20 : Mp3ScfL(ch, sfb) = CUByte(Mp3_BrGetBits(slen2)) : Next
            End If
            Mp3ScfL(ch, 21) = 0
        End If
        Exit Sub
    End If

    ' MPEG-2 / 2.5 LSF 9-bit scalefac_compress
    Dim sc As UInteger = gi->ScalefacComp
    Dim slen(0 To 3) As Integer
    Dim nr(0 To 3) As Integer
    Dim blockIdx As Integer = 0
    If gi->WinSwitch <> 0 And gi->BlockType = 2 Then
        blockIdx = IIf(gi->MixedFlag <> 0, 2, 1)
    End If
    gi->Preflag = 0

    If isIntCh = 0 Then
        If sc < 400 Then
            slen(0) = CInt((sc Shr 4) \ 5)
            slen(1) = CInt((sc Shr 4) Mod 5)
            slen(2) = CInt((sc And 15) Shr 2)
            slen(3) = CInt(sc And 3)
            If blockIdx = 0 Then
                nr(0) = 6 : nr(1) = 5 : nr(2) = 5 : nr(3) = 5
            ElseIf blockIdx = 1 Then
                nr(0) = 9 : nr(1) = 9 : nr(2) = 9 : nr(3) = 9
            Else
                nr(0) = 6 : nr(1) = 9 : nr(2) = 9 : nr(3) = 9
            End If
        ElseIf sc < 500 Then
            Dim t As UInteger = sc - 400
            slen(0) = CInt((t Shr 2) \ 5)
            slen(1) = CInt((t Shr 2) Mod 5)
            slen(2) = CInt(t And 3)
            slen(3) = 0
            If blockIdx = 0 Then
                nr(0) = 6 : nr(1) = 5 : nr(2) = 7 : nr(3) = 3
            ElseIf blockIdx = 1 Then
                nr(0) = 9 : nr(1) = 9 : nr(2) = 12 : nr(3) = 6
            Else
                nr(0) = 6 : nr(1) = 9 : nr(2) = 12 : nr(3) = 6
            End If
        Else
            Dim t As UInteger = sc - 500
            slen(0) = CInt(t \ 3)
            slen(1) = CInt(t Mod 3)
            slen(2) = 0 : slen(3) = 0
            gi->Preflag = 1
            If blockIdx = 0 Then
                nr(0) = 11 : nr(1) = 10 : nr(2) = 0 : nr(3) = 0
            ElseIf blockIdx = 1 Then
                nr(0) = 18 : nr(1) = 18 : nr(2) = 0 : nr(3) = 0
            Else
                nr(0) = 15 : nr(1) = 18 : nr(2) = 0 : nr(3) = 0
            End If
        End If
    Else
        Dim intSc As UInteger = sc Shr 1
        If intSc < 180 Then
            slen(0) = CInt(intSc \ 36)
            slen(1) = CInt((intSc Mod 36) \ 6)
            slen(2) = CInt(intSc Mod 6)
            slen(3) = 0
            If blockIdx = 0 Then
                nr(0) = 7 : nr(1) = 7 : nr(2) = 7 : nr(3) = 0
            ElseIf blockIdx = 1 Then
                nr(0) = 12 : nr(1) = 12 : nr(2) = 12 : nr(3) = 0
            Else
                nr(0) = 6 : nr(1) = 15 : nr(2) = 12 : nr(3) = 0
            End If
        ElseIf intSc < 244 Then
            Dim t As UInteger = intSc - 180
            slen(0) = CInt((t And &h3F) Shr 4)
            slen(1) = CInt((t And &h0F) Shr 2)
            slen(2) = CInt(t And 3)
            slen(3) = 0
            If blockIdx = 0 Then
                nr(0) = 6 : nr(1) = 6 : nr(2) = 6 : nr(3) = 3
            ElseIf blockIdx = 1 Then
                nr(0) = 12 : nr(1) = 9 : nr(2) = 9 : nr(3) = 6
            Else
                nr(0) = 6 : nr(1) = 12 : nr(2) = 9 : nr(3) = 6
            End If
        Else
            Dim t As UInteger = intSc - 244
            slen(0) = CInt(t \ 3)
            slen(1) = CInt(t Mod 3)
            slen(2) = 0 : slen(3) = 0
            If blockIdx = 0 Then
                nr(0) = 8 : nr(1) = 8 : nr(2) = 5 : nr(3) = 0
            ElseIf blockIdx = 1 Then
                nr(0) = 15 : nr(1) = 12 : nr(2) = 9 : nr(3) = 0
            Else
                nr(0) = 6 : nr(1) = 18 : nr(2) = 9 : nr(3) = 0
            End If
        End If
    End If

    Dim rawSf(0 To 39) As UByte
    Dim rIdx As Integer = 0
    For p As Integer = 0 To 3
        For k As Integer = 0 To nr(p) - 1
            If rIdx < 40 Then rawSf(rIdx) = CUByte(Mp3_BrGetBits(slen(p))) : rIdx += 1
        Next
    Next
    While rIdx < 40 : rawSf(rIdx) = 0 : rIdx += 1 : Wend

    If blockIdx = 0 Then
        For sfb As Integer = 0 To 20 : Mp3ScfL(ch, sfb) = rawSf(sfb) : Next
        Mp3ScfL(ch, 21) = 0
    ElseIf blockIdx = 1 Then
        Dim k As Integer = 0
        For sfb As Integer = 0 To 11
            For w As Integer = 0 To 2 : Mp3ScfS(ch, sfb, w) = rawSf(k) : k += 1 : Next
        Next
        Mp3ScfS(ch, 12, 0) = 0 : Mp3ScfS(ch, 12, 1) = 0 : Mp3ScfS(ch, 12, 2) = 0
    Else
        Dim k As Integer = 0
        For sfb As Integer = 0 To 5 : Mp3ScfL(ch, sfb) = rawSf(k) : k += 1 : Next
        For sfb As Integer = 3 To 11
            For w As Integer = 0 To 2 : Mp3ScfS(ch, sfb, w) = rawSf(k) : k += 1 : Next
        Next
        Mp3ScfS(ch, 12, 0) = 0 : Mp3ScfS(ch, 12, 1) = 0 : Mp3ScfS(ch, 12, 2) = 0
    End If
End Sub

' ============================================================================
' Stage 4: Huffman Decoding & Fixed-Point Q24 Dequantization
' ============================================================================
Function Mp3_HuffDecodeTree(ByVal root As Integer) As Integer
    Dim bPtr As UByte Ptr = Mp3BitPtr
    Dim bPos As Integer   = Mp3BitPos
    Dim bLim As Integer   = Mp3BitLim
    Dim lTbl As Short Ptr = @Mp3HuffL(0)
    Dim rTbl As Short Ptr = @Mp3HuffR(0)
    Dim res  As Integer   = 0
    Asm
        push esi
        push edi
        push ebx
        mov eax, [root]
        mov edx, [bPos]
        mov esi, [bPtr]
    .ht_loop:
        cmp eax, 0
        jl .ht_done
        cmp edx, [bLim]
        jge .ht_bit0
        mov ebx, edx
        shr ebx, 3
        movzx ebx, byte ptr [esi + ebx]
        mov ecx, edx
        and ecx, 7
        inc edx
        mov edi, 128
        shr edi, cl
        test ebx, edi
        jnz .ht_bit1
    .ht_bit0:
        mov edi, [lTbl]
        movsx eax, word ptr [edi + eax * 2]
        jmp .ht_loop
    .ht_bit1:
        mov edi, [rTbl]
        movsx eax, word ptr [edi + eax * 2]
        jmp .ht_loop
    .ht_done:
        mov [bPos], edx
        neg eax
        dec eax
        mov [res], eax
        pop ebx
        pop edi
        pop esi
    End Asm
    Mp3BitPos = bPos
    Return res
End Function

Sub Mp3_DecodeHuffman(ByVal srIdx As Integer, ByVal gr As Integer, ByVal ch As Integer, _
                      ByVal part23End As Integer)
    Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)
    For i As Integer = 0 To 575 : Mp3IsBuf(i) = 0 : Next

    Dim bigEnd As Integer = CInt(gi->BigValues) * 2
    If bigEnd > 576 Then bigEnd = 576

    Dim reg1Start As Integer
    Dim reg2Start As Integer
    If gi->WinSwitch <> 0 And gi->BlockType = 2 Then
        If gi->MixedFlag <> 0 Then
            reg1Start = CInt(Mp3SfbLong(srIdx, 8))
        Else
            reg1Start = CInt(Mp3SfbShort(srIdx, 3)) * 3
        End If
        reg2Start = 576
    Else
        Dim r0 As Integer = CInt(gi->Region0Count) + 1
        If r0 > 22 Then r0 = 22
        Dim r1 As Integer = r0 + CInt(gi->Region1Count) + 1
        If r1 > 22 Then r1 = 22
        reg1Start = CInt(Mp3SfbLong(srIdx, r0))
        reg2Start = CInt(Mp3SfbLong(srIdx, r1))
    End If

    Dim idx As Integer = 0
    While idx < bigEnd And Mp3BitPos < part23End
        Dim tbl As Integer
        If idx < reg1Start Then
            tbl = CInt(gi->TableSel(0))
        ElseIf idx < reg2Start Then
            tbl = CInt(gi->TableSel(1))
        Else
            tbl = CInt(gi->TableSel(2))
        End If

        Dim root As Integer = -1
        If tbl >= 0 And tbl < 32 Then root = CInt(Mp3HuffRoot(tbl))
        If root < 0 Then
            idx += 2
            Continue While
        End If

        Dim sym As Integer = Mp3_HuffDecodeTree(root)
        Dim x As Integer = sym Shr 4
        Dim y As Integer = sym And 15
        Dim linb As Integer = CInt(Mp3HuffLinbits(tbl))

        If x = 15 And linb > 0 Then x += CInt(Mp3_BrGetBits(linb))
        If x <> 0 And Mp3_BrGet1() <> 0 Then x = -x
        If y = 15 And linb > 0 Then y += CInt(Mp3_BrGetBits(linb))
        If y <> 0 And Mp3_BrGet1() <> 0 Then y = -y

        Mp3IsBuf(idx)     = x
        Mp3IsBuf(idx + 1) = y
        idx += 2
    Wend

    While idx <= 572 And Mp3BitPos < part23End
        Dim qSym As Integer
        If gi->Count1Tab = 0 Then
            qSym = Mp3_HuffDecodeTree(MP3_QUAD_A_ROOT)
        Else
            qSym = (Not CInt(Mp3_BrGetBits(4))) And 15
        End If
        Dim v As Integer = (qSym Shr 3) And 1
        Dim w As Integer = (qSym Shr 2) And 1
        Dim x As Integer = (qSym Shr 1) And 1
        Dim y As Integer = qSym And 1

        If v <> 0 And Mp3_BrGet1() <> 0 Then v = -v
        If w <> 0 And Mp3_BrGet1() <> 0 Then w = -w
        If x <> 0 And Mp3_BrGet1() <> 0 Then x = -x
        If y <> 0 And Mp3_BrGet1() <> 0 Then y = -y

        Mp3IsBuf(idx + 0) = v
        Mp3IsBuf(idx + 1) = w
        Mp3IsBuf(idx + 2) = x
        Mp3IsBuf(idx + 3) = y
        idx += 4
    Wend

    Mp3ZeroPart(ch) = idx
    Mp3BitPos = part23End
End Sub

Sub Mp3_DequantLine(ByVal ch As Integer, ByVal lineIdx As Integer, ByVal exp4 As Integer)
    Dim v As Integer = Mp3IsBuf(lineIdx)
    If v = 0 Then
        Mp3Xr(ch, lineIdx) = 0
        Exit Sub
    End If
    Dim neg As Integer = 0
    If v < 0 Then neg = 1 : v = -v
    Dim r As Integer = exp4 And 3
    Dim q As Integer = (exp4 - r) \ 4
    Dim mag As Integer = Mp3_DequantScale(Mp3_Pow43Val(CUInt(v)), Mp3GainPow2(r), q + 1)
    If neg <> 0 Then Mp3Xr(ch, lineIdx) = -mag Else Mp3Xr(ch, lineIdx) = mag
End Sub

Sub Mp3_Dequantize(ByVal srIdx As Integer, ByVal gr As Integer, ByVal ch As Integer)
    Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)
    Dim sfShift As Integer = CInt(gi->ScalefacScale) + 1
    Dim baseGain As Integer = gi->GlobalGain - 210

    For i As Integer = 0 To 575 : Mp3Xr(ch, i) = 0 : Next

    If gi->WinSwitch <> 0 And gi->BlockType = 2 Then
        Dim sfbStart As Integer = 0
        Dim posIdx As Integer = 0
        If gi->MixedFlag <> 0 Then
            For sfb As Integer = 0 To 7
                Dim sf As Integer = CInt(Mp3ScfL(ch, sfb))
                If gi->Preflag <> 0 Then sf += CInt(Mp3PreTab(sfb))
                Dim exp4 As Integer = baseGain - (sf Shl sfShift)
                Dim s0 As Integer = CInt(Mp3SfbLong(srIdx, sfb))
                Dim s1 As Integer = CInt(Mp3SfbLong(srIdx, sfb + 1)) - 1
                For i As Integer = s0 To s1
                    Mp3_DequantLine(ch, i, exp4)
                Next
            Next
            sfbStart = 3
            posIdx = CInt(Mp3SfbLong(srIdx, 8))
        End If

        For sfb As Integer = sfbStart To 12
            Dim wLen As Integer = CInt(Mp3SfbShort(srIdx, sfb + 1)) - CInt(Mp3SfbShort(srIdx, sfb))
            For w As Integer = 0 To 2
                Dim sf As Integer = CInt(Mp3ScfS(ch, sfb, w))
                Dim exp4 As Integer = baseGain - (CInt(gi->SubblockGain(w)) Shl 3) - (sf Shl sfShift)
                For k As Integer = 0 To wLen - 1
                    If posIdx < 576 Then
                        Mp3_DequantLine(ch, posIdx, exp4)
                        posIdx += 1
                    End If
                Next
            Next
        Next
    Else
        For sfb As Integer = 0 To 21
            Dim sf As Integer = CInt(Mp3ScfL(ch, sfb))
            If gi->Preflag <> 0 Then sf += CInt(Mp3PreTab(sfb))
            Dim exp4 As Integer = baseGain - (sf Shl sfShift)
            Dim s0 As Integer = CInt(Mp3SfbLong(srIdx, sfb))
            Dim s1 As Integer = CInt(Mp3SfbLong(srIdx, sfb + 1)) - 1
            For i As Integer = s0 To s1
                Mp3_DequantLine(ch, i, exp4)
            Next
        Next
    End If
End Sub

' ============================================================================
' Stage 5 & 6: Joint Stereo (MS + Intensity) & Short-Block Reordering
' ============================================================================
Sub Mp3_Stereo(ByVal mpegVer As Integer, ByVal srIdx As Integer, ByVal gr As Integer, _
               ByVal modeExt As Integer)
    Dim useMs As Integer = IIf((modeExt And 2) <> 0, 1, 0)
    Dim useIs As Integer = IIf((modeExt And 1) <> 0, 1, 0)
    If useMs = 0 And useIs = 0 Then Exit Sub

    Dim gi0 As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, 0)
    Dim isBound As Integer = 576

    If useIs <> 0 And mpegVer = 1 And Not (gi0->WinSwitch <> 0 And gi0->BlockType = 2) Then
        Dim zp As Integer = Mp3ZeroPart(1)
        For sfb As Integer = 0 To 20
            Dim s0 As Integer = CInt(Mp3SfbLong(srIdx, sfb))
            Dim s1 As Integer = CInt(Mp3SfbLong(srIdx, sfb + 1))
            If s0 >= zp Then
                Dim isPos As Integer = CInt(Mp3ScfL(1, sfb))
                If isPos < 7 Then
                    If s0 < isBound Then isBound = s0
                    Dim rL As Integer = Mp3IsRatioL(isPos)
                    Dim rR As Integer = Mp3IsRatioR(isPos)
                    For i As Integer = s0 To s1 - 1
                        Dim m As Integer = Mp3Xr(0, i)
                        Mp3Xr(0, i) = Mp3_MulQ15(m, rL)
                        Mp3Xr(1, i) = Mp3_MulQ15(m, rR)
                    Next
                End If
            End If
        Next
    End If

    If useMs <> 0 Then
        Dim lim As Integer = isBound
        If gi0->WinSwitch <> 0 And gi0->BlockType = 2 Then lim = 576
        Dim pL As Integer Ptr = @Mp3Xr(0, 0)
        Dim pR As Integer Ptr = @Mp3Xr(1, 0)
        Dim kInv As Integer = 23170
        Asm
            push esi
            push edi
            push ebx
            mov esi, [pL]
            mov edi, [pR]
            mov ecx, [lim]
            test ecx, ecx
            jle .ms_done
        .ms_loop:
            mov eax, [esi]
            mov ebx, [edi]
            push eax
            add eax, ebx
            imul dword ptr [kInv]
            shrd eax, edx, 15
            mov [esi], eax
            pop eax
            sub eax, ebx
            imul dword ptr [kInv]
            shrd eax, edx, 15
            mov [edi], eax
            add esi, 4
            add edi, 4
            dec ecx
            jnz .ms_loop
        .ms_done:
            pop ebx
            pop edi
            pop esi
        End Asm
    End If
End Sub

Sub Mp3_Reorder(ByVal srIdx As Integer, ByVal gr As Integer, ByVal ch As Integer)
    Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)
    If Not (gi->WinSwitch <> 0 And gi->BlockType = 2) Then Exit Sub

    For i As Integer = 0 To 575 : Mp3TmpXr(i) = 0 : Next
    Dim sfbStart As Integer = 0
    Dim srcIdx As Integer = 0
    If gi->MixedFlag <> 0 Then
        Dim mEnd As Integer = CInt(Mp3SfbLong(srIdx, 8))
        For i As Integer = 0 To mEnd - 1 : Mp3TmpXr(i) = Mp3Xr(ch, i) : Next
        sfbStart = 3
        srcIdx = mEnd
    End If

    For sfb As Integer = sfbStart To 12
        Dim fStart As Integer = CInt(Mp3SfbShort(srIdx, sfb))
        Dim wLen As Integer = CInt(Mp3SfbShort(srIdx, sfb + 1)) - fStart
        For w As Integer = 0 To 2
            For k As Integer = 0 To wLen - 1
                Dim f As Integer = fStart + k
                Dim dstIdx As Integer = ((f \ 6) * 18) + (w * 6) + (f Mod 6)
                If srcIdx < 576 And dstIdx < 576 Then
                    Mp3TmpXr(dstIdx) = Mp3Xr(ch, srcIdx)
                End If
                srcIdx += 1
            Next
        Next
    Next

    For i As Integer = 0 To 575 : Mp3Xr(ch, i) = Mp3TmpXr(i) : Next
End Sub

' ============================================================================
' Stage 7: Antialias Butterflies
' ============================================================================
Sub Mp3_Antialias(ByVal gr As Integer, ByVal ch As Integer)
    Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)
    Dim sbMax As Integer = 31
    If gi->WinSwitch <> 0 And gi->BlockType = 2 Then
        If gi->MixedFlag = 0 Then Exit Sub
        sbMax = 1
    End If

    Dim csPtr As Integer Ptr = @Mp3AaCs(0)
    Dim caPtr As Integer Ptr = @Mp3AaCa(0)
    For sb As Integer = 1 To sbMax
        Dim pHi As Integer Ptr = @Mp3Xr(ch, sb * 18)
        Dim pLo As Integer Ptr = pHi - 1
        Asm
            push esi
            push edi
            push ebx
            mov esi, [pLo]
            mov edi, [pHi]
            xor ecx, ecx
        .aa_loop:
            mov eax, [esi]
            mov ebx, [edi]
            test eax, eax
            jnz .aa_do
            test ebx, ebx
            jz .aa_next
        .aa_do:
            push ebx
            push eax
            mov edx, [csPtr]
            imul dword ptr [edx + ecx * 4]
            shrd eax, edx, 15
            push eax
            mov eax, ebx
            mov edx, [caPtr]
            imul dword ptr [edx + ecx * 4]
            shrd eax, edx, 15
            pop edx
            sub edx, eax
            mov [esi], edx

            pop eax
            mov edx, [caPtr]
            imul dword ptr [edx + ecx * 4]
            shrd eax, edx, 15
            pop ebx
            push eax
            mov eax, ebx
            mov edx, [csPtr]
            imul dword ptr [edx + ecx * 4]
            shrd eax, edx, 15
            pop edx
            add eax, edx
            mov [edi], eax
        .aa_next:
            sub esi, 4
            add edi, 4
            inc ecx
            cmp ecx, 8
            jl .aa_loop
            pop ebx
            pop edi
            pop esi
        End Asm
    Next
End Sub

' ============================================================================
' Stage 8: Hybrid Synthesis (Symmetric IMDCT-36 / IMDCT-12 + Overlap + Inv)
' ============================================================================
Sub Mp3_Hybrid(ByVal gr As Integer, ByVal ch As Integer)
    Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)
    Dim bt As Integer = CInt(gi->BlockType)

    For sb As Integer = 0 To 31
        Dim sbBase As Integer = sb * 18
        Dim curBt As Integer = bt
        If gi->WinSwitch <> 0 And bt = 2 And gi->MixedFlag <> 0 And sb < 2 Then
            curBt = 0
        End If

        Dim anyIn As Integer = 0
        For k As Integer = 0 To 17
            If Mp3Xr(ch, sbBase + k) <> 0 Then anyIn = 1 : Exit For
        Next

        If anyIn = 0 Then
            For i As Integer = 0 To 17
                Dim v As Integer = Mp3Overlap(ch, sb, i)
                Mp3Overlap(ch, sb, i) = 0
                If (sb And 1) <> 0 And (i And 1) <> 0 Then v = -v
                Mp3Xr(ch, sbBase + i) = v
            Next
            Continue For
        End If

        If curBt = 2 Then
            For i As Integer = 0 To 35 : Mp3ImdctRaw(i) = 0 : Next
            For w As Integer = 0 To 2
                Dim wBase As Integer = sbBase + (w * 6)
                Dim outOff As Integer = 6 + (w * 6)
                Dim tmp12(0 To 11) As Integer
                For r As Integer = 0 To 2
                    Dim acc As Integer = 0
                    Dim cOff As Integer = r * 6
                    For k As Integer = 0 To 5
                        acc += Mp3_MulQ15(Mp3Xr(ch, wBase + k), Mp3Imdct12Cos(cOff + k))
                    Next
                    tmp12(r)     = acc
                    tmp12(5 - r) = -acc
                Next
                For r As Integer = 0 To 2
                    Dim acc As Integer = 0
                    Dim cOff As Integer = (r + 3) * 6
                    For k As Integer = 0 To 5
                        acc += Mp3_MulQ15(Mp3Xr(ch, wBase + k), Mp3Imdct12Cos(cOff + k))
                    Next
                    tmp12(6 + r)  = acc
                    tmp12(11 - r) = acc
                Next
                For i As Integer = 0 To 11
                    Mp3ImdctRaw(outOff + i) += Mp3_MulQ15(tmp12(i), Mp3Win12(i))
                Next
            Next
        Else
            For n As Integer = 0 To 8
                Dim acc As Integer = 0
                Dim cOff As Integer = n * 18
                For k As Integer = 0 To 17
                    Dim x As Integer = Mp3Xr(ch, sbBase + k)
                    If x <> 0 Then acc += Mp3_MulQ15(x, Mp3Imdct36Cos(cOff + k))
                Next
                Mp3ImdctRaw(n)      = acc
                Mp3ImdctRaw(17 - n) = -acc
            Next
            For n As Integer = 0 To 8
                Dim acc As Integer = 0
                Dim cOff As Integer = (n + 9) * 18
                For k As Integer = 0 To 17
                    Dim x As Integer = Mp3Xr(ch, sbBase + k)
                    If x <> 0 Then acc += Mp3_MulQ15(x, Mp3Imdct36Cos(cOff + k))
                Next
                Mp3ImdctRaw(18 + n) = acc
                Mp3ImdctRaw(35 - n) = acc
            Next
            Dim rPtr As Integer Ptr = @Mp3ImdctRaw(0)
            Dim wPtr As Integer Ptr = @Mp3Win36(curBt * 36)
            Asm
                push esi
                push edi
                mov esi, [rPtr]
                mov edi, [wPtr]
                mov ecx, 36
            .w36_loop:
                mov eax, [esi]
                imul dword ptr [edi]
                shrd eax, edx, 15
                mov [esi], eax
                add esi, 4
                add edi, 4
                dec ecx
                jnz .w36_loop
                pop edi
                pop esi
            End Asm
        End If

        For i As Integer = 0 To 17
            Dim v As Integer = Mp3ImdctRaw(i) + Mp3Overlap(ch, sb, i)
            Mp3Overlap(ch, sb, i) = Mp3ImdctRaw(18 + i)
            If (sb And 1) <> 0 And (i And 1) <> 0 Then v = -v
            Mp3Xr(ch, sbBase + i) = v
        Next
    Next
End Sub

' ============================================================================
' Stage 9: Polyphase Synthesis Filterbank (384-MAC Split DCT-32 + 512-Tap Win)
' ============================================================================
Sub Mp3_SynthSubband(ByVal ch As Integer, ByVal stepIdx As Integer, _
                     ByVal pcmOut As Short Ptr, ByVal stride As Integer)
    Dim s(0 To 31) As Integer
    For sb As Integer = 0 To 31
        s(sb) = Mp3Xr(ch, (sb * 18) + stepIdx)
    Next

    Dim a(0 To 15) As Integer
    Dim b(0 To 15) As Integer
    For k As Integer = 0 To 15
        a(k) = s(k) + s(31 - k)
        b(k) = s(k) - s(31 - k)
    Next

    Dim ae(0 To 7) As Integer
    Dim ao(0 To 7) As Integer
    For k As Integer = 0 To 7
        ae(k) = a(k) + a(15 - k)
        ao(k) = a(k) - a(15 - k)
    Next

    Dim cVal(0 To 31) As Integer
    For r As Integer = 0 To 7
        Dim acc As Integer = 0
        Dim off As Integer = r * 8
        For k As Integer = 0 To 7
            acc += Mp3_MulQ15(ae(k), Mp3DctE0(off + k))
        Next
        cVal(r * 4) = acc
    Next
    For r As Integer = 0 To 7
        Dim acc As Integer = 0
        Dim off As Integer = r * 8
        For k As Integer = 0 To 7
            acc += Mp3_MulQ15(ao(k), Mp3DctE2(off + k))
        Next
        cVal((r * 4) + 2) = acc
    Next
    For m As Integer = 0 To 15
        Dim acc As Integer = 0
        Dim off As Integer = m * 16
        For k As Integer = 0 To 15
            acc += Mp3_MulQ15(b(k), Mp3DctOdd(off + k))
        Next
        cVal((m * 2) + 1) = acc
    Next

    Dim voff As Integer = (Mp3VOff(ch) - 64) And 1023
    Mp3VOff(ch) = voff

    For i As Integer = 0 To 15  : Mp3VBuf(ch, voff + i) = cVal(16 + i)  : Next
    Mp3VBuf(ch, voff + 16) = 0
    For i As Integer = 17 To 47 : Mp3VBuf(ch, voff + i) = -cVal(48 - i) : Next
    Mp3VBuf(ch, voff + 48) = -cVal(0)
    For i As Integer = 49 To 63 : Mp3VBuf(ch, voff + i) = -cVal(i - 48) : Next

    For j As Integer = 0 To 31
        Dim acc As Integer = 0
        For k As Integer = 0 To 7
            Dim idx0 As Integer = (voff + (k Shl 7) + j) And 1023
            Dim idx1 As Integer = (voff + (k Shl 7) + 96 + j) And 1023
            Dim d0 As Integer = (k Shl 6) + j
            acc += Mp3_MulQ15(Mp3VBuf(ch, idx0), Mp3SynthWin(d0))
            acc += Mp3_MulQ15(Mp3VBuf(ch, idx1), Mp3SynthWin(d0 + 32))
        Next
        Dim pcm As Integer = acc \ 512
        If pcm > 32767 Then pcm = 32767
        If pcm < -32768 Then pcm = -32768
        pcmOut[j * stride] = CShort(pcm)
    Next
End Sub

' ============================================================================
' Top-Level Frame Decoder
' ============================================================================
Function Mp3_DecodeOneFrame(ByVal inBuf As UByte Ptr, ByVal inLen As Integer, _
                            ByVal pcmOutBytes As UByte Ptr, ByRef outConsumed As Integer) As Integer
    outConsumed = 0
    If inLen < 4 Then Return 0

    Dim syncOff As Integer = -1
    Dim mpegVer As Integer = 0, srIdx As Integer = 0, chans As Integer = 0
    Dim mode As Integer = 0, modeExt As Integer = 0, hasCrc As Integer = 0
    Dim rate As UInteger = 0, kbps As UInteger = 0
    Dim frameLen As Integer = 0

    For off As Integer = 0 To inLen - 4
        Dim fl As Integer = Mp3_ParseHeader(inBuf + off, mpegVer, srIdx, rate, kbps, chans, mode, modeExt, hasCrc)
        If fl > 0 Then
            If Mp3FramesDecoded = 0 And (off + fl + 2) <= inLen Then
                Dim nx As UByte Ptr = inBuf + off + fl
                If nx[0] <> &hFF Or (nx[1] And &hE0) <> &hE0 Then Continue For
            End If
            syncOff  = off
            frameLen = fl
            Exit For
        End If
    Next

    If syncOff < 0 Then
        If inLen > 3 Then outConsumed = inLen - 3
        Return 0
    End If

    If (syncOff + frameLen) > inLen Then
        outConsumed = syncOff
        Return 0
    End If

    Dim fPtr As UByte Ptr = inBuf + syncOff
    Dim sideOff As Integer = 4 + IIf(hasCrc <> 0, 2, 0)
    Dim sideLen As Integer
    Dim numGr As Integer
    If mpegVer = 1 Then
        numGr   = 2
        sideLen = IIf(chans = 1, 17, 32)
    Else
        numGr   = 1
        sideLen = IIf(chans = 1, 9, 17)
    End If

    Dim mainDataOff As Integer = sideOff + sideLen
    Dim mainDataLen As Integer = frameLen - mainDataOff
    If mainDataLen < 0 Then
        outConsumed = syncOff + 1
        Return 0
    End If

    Mp3_BrInit(fPtr + sideOff, 0, sideLen * 8)
    Dim mainDataBegin As Integer
    If mpegVer = 1 Then
        mainDataBegin = CInt(Mp3_BrGetBits(9))
        Mp3_BrGetBits(IIf(chans = 1, 5, 3))
        For ch As Integer = 0 To chans - 1
            For band As Integer = 0 To 3
                Mp3Scfsi(ch, band) = CUByte(Mp3_BrGet1())
            Next
        Next
    Else
        mainDataBegin = CInt(Mp3_BrGetBits(8))
        Mp3_BrGetBits(IIf(chans = 1, 1, 2))
    End If

    For gr As Integer = 0 To numGr - 1
        For ch As Integer = 0 To chans - 1
            Dim gi As Mp3GranuleInfo Ptr = @Mp3GrInfo(gr, ch)
            gi->Part23Len    = Mp3_BrGetBits(12)
            gi->BigValues    = Mp3_BrGetBits(9)
            If gi->BigValues > 288 Then gi->BigValues = 288
            gi->GlobalGain   = CInt(Mp3_BrGetBits(8))
            gi->ScalefacComp = Mp3_BrGetBits(IIf(mpegVer = 1, 4, 9))
            gi->WinSwitch    = CUByte(Mp3_BrGet1())
            If gi->WinSwitch <> 0 Then
                gi->BlockType       = CUByte(Mp3_BrGetBits(2))
                gi->MixedFlag       = CUByte(Mp3_BrGet1())
                gi->TableSel(0)     = CUByte(Mp3_BrGetBits(5))
                gi->TableSel(1)     = CUByte(Mp3_BrGetBits(5))
                gi->TableSel(2)     = 0
                gi->SubblockGain(0) = CUByte(Mp3_BrGetBits(3))
                gi->SubblockGain(1) = CUByte(Mp3_BrGetBits(3))
                gi->SubblockGain(2) = CUByte(Mp3_BrGetBits(3))
                gi->Region0Count    = IIf(gi->BlockType = 2 And gi->MixedFlag = 0, 8, 7)
                gi->Region1Count    = 20 - gi->Region0Count
            Else
                gi->BlockType       = 0
                gi->MixedFlag       = 0
                gi->TableSel(0)     = CUByte(Mp3_BrGetBits(5))
                gi->TableSel(1)     = CUByte(Mp3_BrGetBits(5))
                gi->TableSel(2)     = CUByte(Mp3_BrGetBits(5))
                gi->SubblockGain(0) = 0 : gi->SubblockGain(1) = 0 : gi->SubblockGain(2) = 0
                gi->Region0Count    = CUByte(Mp3_BrGetBits(4))
                gi->Region1Count    = CUByte(Mp3_BrGetBits(3))
            End If
            If mpegVer = 1 Then gi->Preflag = CUByte(Mp3_BrGet1()) Else gi->Preflag = 0
            gi->ScalefacScale = CUByte(Mp3_BrGet1())
            gi->Count1Tab     = CUByte(Mp3_BrGet1())
        Next
    Next

    If (Mp3ResLen + mainDataLen) > MP3_RES_SIZE Then
        Mp3ResLen = 0
    End If
    For i As Integer = 0 To mainDataLen - 1
        Mp3ResBuf(Mp3ResLen + i) = fPtr[mainDataOff + i]
    Next
    Dim totalRes As Integer = Mp3ResLen + mainDataLen
    outConsumed = syncOff + frameLen

    If mainDataBegin > Mp3ResLen Then
        Dim keep As Integer = IIf(totalRes > 511, 511, totalRes)
        Dim srcOff As Integer = totalRes - keep
        For i As Integer = 0 To keep - 1 : Mp3ResBuf(i) = Mp3ResBuf(srcOff + i) : Next
        Mp3ResLen = keep
        Return 0
    End If

    Mp3CurRate    = rate
    Mp3CurChans   = CUInt(chans)
    Mp3CurBitrate = kbps

    Dim startBit As Integer = (Mp3ResLen - mainDataBegin) * 8
    Mp3_BrInit(@Mp3ResBuf(0), startBit, totalRes * 8)

    Dim pcmOut As Short Ptr = Cast(Short Ptr, pcmOutBytes)
    Dim pcmSampOff As Integer = 0

    For gr As Integer = 0 To numGr - 1
        For ch As Integer = 0 To chans - 1
            Dim endBit As Integer = Mp3BitPos + CInt(Mp3GrInfo(gr, ch).Part23Len)
            If endBit > Mp3BitLim Then endBit = Mp3BitLim
            Dim isIntCh As Integer = IIf(ch = 1 And mode = 1 And (modeExt And 1) <> 0, 1, 0)
            Mp3_DecodeScalefactors(mpegVer, gr, ch, isIntCh)
            Mp3_DecodeHuffman(srIdx, gr, ch, endBit)
            Mp3_Dequantize(srIdx, gr, ch)
        Next

        If chans = 2 And mode = 1 Then
            Mp3_Stereo(mpegVer, srIdx, gr, modeExt)
        End If

        PcmRing_DrainToSb16()
        For ch As Integer = 0 To chans - 1
            Mp3_Reorder(srIdx, gr, ch)
            Mp3_Antialias(gr, ch)
            Mp3_Hybrid(gr, ch)
        Next

        For stepIdx As Integer = 0 To 17
            If (stepIdx And 7) = 0 Then PcmRing_DrainToSb16()
            For ch As Integer = 0 To chans - 1
                Mp3_SynthSubband(ch, stepIdx, pcmOut + pcmSampOff + ch, chans)
            Next
            pcmSampOff += 32 * chans
        Next
    Next

    Dim keep As Integer = IIf(totalRes > 511, 511, totalRes)
    Dim srcOff As Integer = totalRes - keep
    For i As Integer = 0 To keep - 1 : Mp3ResBuf(i) = Mp3ResBuf(srcOff + i) : Next
    Mp3ResLen = keep
    Mp3FramesDecoded += 1

    Return pcmSampOff * 2
End Function
