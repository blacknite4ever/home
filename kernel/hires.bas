' ============================================================================
' Home High-Resolution Console (CONSOLE=HIRES, 1024x768, 128x48, 8x16)
' Freestanding 32-bit FreeBASIC (Zero libc/libfb)
' Uses Standard VESA BIOS Extensions (INT 10h) via bios_int10 Real-Mode Thunk:
'   - VBE 2.0+ Linear Framebuffer (32-bpp, 16-bpp RGB565, or 8-bpp)
'   - VBE 1.2 Banked 0xA0000 Fallback (8-bpp 256-color, e.g. ISA ET4000)
' ============================================================================

#define VBE_LFB_VIRT            &hE0000000
#define VGA_FONT_VIRT           &hC0006000
#define VBE_INFO_PHYS           &h00007400
#define VBE_INFO_VIRT           &hC0007400
#define VBE_MODE_PHYS           &h00007600
#define VBE_MODE_VIRT           &hC0007600

#define HIRES_W                 1024
#define HIRES_H                 768
#define HIRES_COLS              128
#define HIRES_ROWS              48

Type BiosRegs Field = 1
    eax As UInteger
    ebx As UInteger
    ecx As UInteger
    edx As UInteger
    esi As UInteger
    edi As UInteger
    es  As UShort
    ds  As UShort
End Type

Declare Sub bios_int10 cdecl Alias "bios_int10" (ByVal regs As BiosRegs Ptr)

Dim Shared HiResAvailable As UByte
Dim Shared HiResModeNum As UShort
Dim Shared HiResBpp As UByte
Dim Shared HiResIsBanked As UByte
Dim Shared HiResPitch As UInteger
Dim Shared HiResLfbPhys As UInteger
Dim Shared HiResWinGranKb As UInteger
Dim Shared HiResCurBank As Integer
Dim Shared HiResMappedPages As UInteger
Dim Shared HiResItalics As UByte

' Dirty-cell shadow buffer (0 = invalid, 1 = full 128x48 grid, 2 = centered 80x25)

Dim Shared HiResTcHash(0 To 6143) As UInteger

Dim Shared HiResShadow(0 To 6143) As UShort
Dim Shared HiResCurRow As Integer
Dim Shared HiResCurCol As Integer

' 16-color VGA palette mapped to TrueColor 0x00RRGGBB
Dim Shared HiResPal(0 To 15) As UInteger = { _
    &h00000000, &h000000AA, &h0000AA00, &h0000AAAA, _
    &h00AA0000, &h00AA00AA, &h00AA5500, &h00AAAAAA, _
    &h00555555, &h005555FF, &h0055FF55, &h0055FFFF, _
    &h00FF5555, &h00FF55FF, &h00FFFF55, &h00FFFFFF  _
}

Function RgbTo565(ByVal rgbVal As UInteger) As UShort
    Dim r As UInteger = (rgbVal Shr 16) And &hFF
    Dim g As UInteger = (rgbVal Shr 8) And &hFF
    Dim b As UInteger = rgbVal And &hFF
    Return CUShort(((r Shr 3) Shl 11) Or ((g Shr 2) Shl 5) Or (b Shr 3))
End Function

Sub Vbe_SetBank(ByVal bankNum As Integer)
    If bankNum = HiResCurBank Then Exit Sub
    Dim regs As BiosRegs
    regs.eax = &h4F05
    regs.ebx = 0
    regs.edx = CUInt(bankNum)
    bios_int10(@regs)
    HiResCurBank = bankNum
End Sub

Sub Vga_ProgramPalette16()
    OutB(&h3C8, 0)
    For i As Integer = 0 To 15
        Dim rgbVal As UInteger = HiResPal(i)
        OutB(&h3C9, CUByte(((rgbVal Shr 16) And &hFF) Shr 2))
        OutB(&h3C9, CUByte(((rgbVal Shr 8) And &hFF) Shr 2))
        OutB(&h3C9, CUByte((rgbVal And &hFF) Shr 2))
    Next
End Sub

Function HiRes_Detect() As Integer
    HiResAvailable = 0
    HiResModeNum   = 0
    HiResBpp       = 0
    HiResIsBanked  = 0
    HiResPitch     = 0
    HiResLfbPhys   = 0
    HiResWinGranKb = 64

    Dim vbeInfo As UByte Ptr = Cast(UByte Ptr, VBE_INFO_VIRT)
    MemZero32(Cast(UInteger Ptr, vbeInfo), 128)
    vbeInfo[0] = 86 : vbeInfo[1] = 66 : vbeInfo[2] = 69 : vbeInfo[3] = 50 ' "VBE2"

    Dim regs As BiosRegs
    regs.eax = &h4F00
    regs.es  = 0
    regs.edi = VBE_INFO_PHYS
    bios_int10(@regs)
    If (regs.eax And &hFFFF) <> &h004F Then Return 0
    If vbeInfo[0] <> 86 Or vbeInfo[1] <> 69 Or vbeInfo[2] <> 83 Or vbeInfo[3] <> 65 Then Return 0 ' "VESA"

    Dim modeOff As UInteger = CUInt(*Cast(UShort Ptr, vbeInfo + 14))
    Dim modeSeg As UInteger = CUInt(*Cast(UShort Ptr, vbeInfo + 16))
    Dim modeListPhys As UInteger = (modeSeg Shl 4) + modeOff
    If modeListPhys = 0 Or modeListPhys >= &h00100000 Then Return 0

    Dim modeList As UShort Ptr = Cast(UShort Ptr, KERNEL_VIRT_BASE + modeListPhys)
    Dim mInfo As UByte Ptr = Cast(UByte Ptr, VBE_MODE_VIRT)
    Dim bestScore As Integer = 0

    For idx As Integer = 0 To 255
        Dim mNum As UShort = modeList[idx]
        If mNum = &hFFFF Then Exit For

        MemZero32(Cast(UInteger Ptr, mInfo), 64)
        regs.eax = &h4F01
        regs.ecx = CUInt(mNum)
        regs.es  = 0
        regs.edi = VBE_MODE_PHYS
        bios_int10(@regs)
        If (regs.eax And &hFFFF) <> &h004F Then Continue For

        Dim attr  As UShort   = *Cast(UShort Ptr, mInfo + 0)
        Dim gran  As UShort   = *Cast(UShort Ptr, mInfo + 4)
        Dim pitch As UShort   = *Cast(UShort Ptr, mInfo + 16)
        Dim w     As UShort   = *Cast(UShort Ptr, mInfo + 18)
        Dim h     As UShort   = *Cast(UShort Ptr, mInfo + 20)
        Dim bpp   As UByte    = mInfo[25]
        Dim lfb   As UInteger = *Cast(UInteger Ptr, mInfo + 40)

        ' Require supported + graphics mode + 1024x768
        If (attr And &h11) <> &h11 Then Continue For
        If w <> HIRES_W Or h <> HIRES_H Then Continue For

        Dim hasLfb As Integer = 0
        If (attr And &h80) <> 0 And lfb <> 0 Then hasLfb = 1

        Dim score As Integer = 0
        If hasLfb <> 0 And bpp = 32 Then
            score = 4
        ElseIf hasLfb <> 0 And bpp = 16 Then
            score = 3
        ElseIf hasLfb <> 0 And bpp = 8 Then
            score = 2
        ElseIf bpp = 8 And gran > 0 Then
            score = 1
        End If

        If score > bestScore Then
            bestScore      = score
            HiResModeNum   = mNum
            HiResBpp       = bpp
            HiResPitch     = CUInt(pitch)
            HiResLfbPhys   = lfb
            HiResIsBanked  = IIf(hasLfb <> 0, 0, 1)
            HiResWinGranKb = CUInt(gran)
            If HiResWinGranKb = 0 Then HiResWinGranKb = 64
        End If
    Next

    If bestScore = 0 Then Return 0
    HiResAvailable = 1
    Return 1
End Function

Function HiRes_MapLfb() As Integer
    If HiResIsBanked <> 0 Then Return 1
    If HiResLfbPhys = 0 Then Return 0
    Dim totalBytes As UInteger = HiResPitch * HIRES_H
    Dim totalPages As UInteger = (totalBytes + PAGE_SIZE - 1) \ PAGE_SIZE
    If HiResMappedPages >= totalPages Then Return 1
    For pg As UInteger = 0 To totalPages - 1
        Dim vAddr As UInteger = VBE_LFB_VIRT + (pg * PAGE_SIZE)
        Dim pAddr As UInteger = HiResLfbPhys + (pg * PAGE_SIZE)
        If Vmm_MapPage(KernelPdVirt, vAddr, pAddr, PAGE_WRITABLE) = 0 Then Return 0
        Vmm_SyncKernelPde(vAddr)
    Next
    HiResMappedPages = totalPages
    Return 1
End Function

Sub HiRes_ClearScreen(ByVal bgIdx As UByte)
    If HiResActive = 0 Then Exit Sub
    Dim bgRgb As UInteger = HiResPal(bgIdx And &h0F)

    If HiResIsBanked <> 0 Then
        Dim totalBytes As UInteger = HiResPitch * HIRES_H
        Dim granBytes As UInteger = HiResWinGranKb * 1024
        Dim bankCount As UInteger = (totalBytes + granBytes - 1) \ granBytes
        Dim winPtr As UByte Ptr = Cast(UByte Ptr, &hC00A0000)
        For b As UInteger = 0 To bankCount - 1
            Vbe_SetBank(CInt(b))
            Dim fillN As UInteger = granBytes
            If (b * granBytes) + fillN > totalBytes Then fillN = totalBytes - (b * granBytes)
            For i As UInteger = 0 To fillN - 1
                winPtr[i] = bgIdx
            Next
        Next
    ElseIf HiResBpp = 32 Then
        For y As Integer = 0 To HIRES_H - 1
            Dim rowPtr As UInteger Ptr = Cast(UInteger Ptr, VBE_LFB_VIRT + (CUInt(y) * HiResPitch))
            For x As Integer = 0 To HIRES_W - 1
                rowPtr[x] = bgRgb
            Next
        Next
    ElseIf HiResBpp = 16 Then
        Dim bg16 As UShort = RgbTo565(bgRgb)
        For y As Integer = 0 To HIRES_H - 1
            Dim rowPtr As UShort Ptr = Cast(UShort Ptr, VBE_LFB_VIRT + (CUInt(y) * HiResPitch))
            For x As Integer = 0 To HIRES_W - 1
                rowPtr[x] = bg16
            Next
        Next
    Else
        For y As Integer = 0 To HIRES_H - 1
            Dim rowPtr As UByte Ptr = Cast(UByte Ptr, VBE_LFB_VIRT + (CUInt(y) * HiResPitch))
            For x As Integer = 0 To HIRES_W - 1
                rowPtr[x] = bgIdx
            Next
        Next
    End If
End Sub

Sub HiRes_DrawGlyphPx(ByVal pxX As Integer, ByVal pxY As Integer, ByVal ch As UByte, ByVal attr As UByte, ByVal italic As UByte)
    If HiResActive = 0 Then Exit Sub
    If pxX < 0 Or pxY < 0 Or (pxX + 8) > HIRES_W Or (pxY + 16) > HIRES_H Then Exit Sub

    Dim fgIdx As UByte = attr And &h0F
    Dim bgIdx As UByte = (attr Shr 4) And &h07
    Dim fgRgb As UInteger = HiResPal(fgIdx)
    Dim bgRgb As UInteger = HiResPal(bgIdx)
    Dim fontBase As UByte Ptr = Cast(UByte Ptr, VGA_FONT_VIRT + (CUInt(ch) * 16))

    If HiResIsBanked <> 0 Then
        Dim granBytes As UInteger = HiResWinGranKb * 1024
        Dim winPtr As UByte Ptr = Cast(UByte Ptr, &hC00A0000)
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            Dim slant As Integer = IIf(italic <> 0 And gy < 8, 1, 0)
            Dim linOff As UInteger = (CUInt(pxY + gy) * HiResPitch) + CUInt(pxX)
            Dim bank As Integer = CInt(linOff \ granBytes)
            Dim offInBank As UInteger = linOff Mod granBytes
            Vbe_SetBank(bank)
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                winPtr[offInBank + CUInt(gx)] = IIf(lit <> 0, fgIdx, bgIdx)
            Next
        Next
    ElseIf HiResBpp = 32 Then
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            Dim slant As Integer = IIf(italic <> 0 And gy < 8, 1, 0)
            Dim rowPtr As UInteger Ptr = Cast(UInteger Ptr, VBE_LFB_VIRT + (CUInt(pxY + gy) * HiResPitch) + (CUInt(pxX) * 4))
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                rowPtr[gx] = IIf(lit <> 0, fgRgb, bgRgb)
            Next
        Next
    ElseIf HiResBpp = 16 Then
        Dim fg16 As UShort = RgbTo565(fgRgb)
        Dim bg16 As UShort = RgbTo565(bgRgb)
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            Dim slant As Integer = IIf(italic <> 0 And gy < 8, 1, 0)
            Dim rowPtr As UShort Ptr = Cast(UShort Ptr, VBE_LFB_VIRT + (CUInt(pxY + gy) * HiResPitch) + (CUInt(pxX) * 2))
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                rowPtr[gx] = IIf(lit <> 0, fg16, bg16)
            Next
        Next
    Else
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            Dim slant As Integer = IIf(italic <> 0 And gy < 8, 1, 0)
            Dim rowPtr As UByte Ptr = Cast(UByte Ptr, VBE_LFB_VIRT + (CUInt(pxY + gy) * HiResPitch) + CUInt(pxX))
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                rowPtr[gx] = IIf(lit <> 0, fgIdx, bgIdx)
            Next
        Next
    End If
End Sub

Sub HiRes_DrawCell(ByVal row As Integer, ByVal col As Integer, ByVal cell As UShort)
    If HiResActive = 0 Then Exit Sub
    If row < 0 Or row >= HIRES_ROWS Or col < 0 Or col >= HIRES_COLS Then Exit Sub
    HiResShadow((row * HIRES_COLS) + col) = cell
    HiRes_DrawGlyphPx(col * 8, row * 16, CUByte(cell And &hFF), CUByte((cell Shr 8) And &hFF), HiResItalics)
End Sub

Sub HiRes_DrawCursor(ByVal row As UByte, ByVal col As UByte)
    If HiResActive = 0 Then Exit Sub
    If row >= HIRES_ROWS Or col >= HIRES_COLS Then Exit Sub

    If HiResShadowMode = 1 And HiResCurRow >= 0 And HiResCurRow < HIRES_ROWS And HiResCurCol >= 0 And HiResCurCol < HIRES_COLS Then
        If HiResCurRow <> CInt(row) Or HiResCurCol <> CInt(col) Then
            Dim prevCell As UShort = HiResShadow((HiResCurRow * HIRES_COLS) + HiResCurCol)
            HiRes_DrawGlyphPx(HiResCurCol * 8, HiResCurRow * 16, CUByte(prevCell And &hFF), CUByte((prevCell Shr 8) And &hFF), HiResItalics)
        End If
    End If

    HiResCurRow = CInt(row)
    HiResCurCol = CInt(col)
    Dim pxX As Integer = HiResCurCol * 8
    Dim pxY As Integer = (HiResCurRow * 16) + 14

    If HiResIsBanked <> 0 Then
        Dim granBytes As UInteger = HiResWinGranKb * 1024
        Dim winPtr As UByte Ptr = Cast(UByte Ptr, &hC00A0000)
        For dy As Integer = 0 To 1
            Dim linOff As UInteger = (CUInt(pxY + dy) * HiResPitch) + CUInt(pxX)
            Vbe_SetBank(CInt(linOff \ granBytes))
            Dim offInBank As UInteger = linOff Mod granBytes
            For dx As Integer = 0 To 7
                winPtr[offInBank + CUInt(dx)] = 7 ' COLOR_LGRAY
            Next
        Next
    ElseIf HiResBpp = 32 Then
        For dy As Integer = 0 To 1
            Dim rowPtr As UInteger Ptr = Cast(UInteger Ptr, VBE_LFB_VIRT + (CUInt(pxY + dy) * HiResPitch) + (CUInt(pxX) * 4))
            For dx As Integer = 0 To 7 : rowPtr[dx] = &h00CCCCCC : Next
        Next
    ElseIf HiResBpp = 16 Then
        Dim c16 As UShort = RgbTo565(&h00CCCCCC)
        For dy As Integer = 0 To 1
            Dim rowPtr As UShort Ptr = Cast(UShort Ptr, VBE_LFB_VIRT + (CUInt(pxY + dy) * HiResPitch) + (CUInt(pxX) * 2))
            For dx As Integer = 0 To 7 : rowPtr[dx] = c16 : Next
        Next
    Else
        For dy As Integer = 0 To 1
            Dim rowPtr As UByte Ptr = Cast(UByte Ptr, VBE_LFB_VIRT + (CUInt(pxY + dy) * HiResPitch) + CUInt(pxX))
            For dx As Integer = 0 To 7 : rowPtr[dx] = 7 : Next
        Next
    End If
End Sub

Sub HiRes_BlitGrid(ByVal srcBuf As UShort Ptr, ByVal cols As Integer, ByVal rows As Integer)
    If HiResActive = 0 Or srcBuf = 0 Then Exit Sub
    Dim forceAll As Integer = 0
    If HiResShadowMode <> 1 Then
        forceAll = 1
        HiResCurRow = -1
        HiResCurCol = -1
    End If

    For r As Integer = 0 To rows - 1
        Dim rowOff As Integer = r * cols
        Dim py As Integer = r * 16
        For c As Integer = 0 To cols - 1
            Dim idx As Integer = rowOff + c
            Dim cell As UShort = srcBuf[idx]
            If forceAll <> 0 Or cell <> HiResShadow(idx) Then
                HiResShadow(idx) = cell
                HiRes_DrawGlyphPx(c * 8, py, CUByte(cell And &hFF), CUByte((cell Shr 8) And &hFF), HiResItalics)
            End If
        Next
    Next
    HiResShadowMode = 1
End Sub

Sub HiRes_Blit80x25Centered(ByVal srcBuf As UShort Ptr)
    If HiResActive = 0 Or srcBuf = 0 Then Exit Sub
    Dim forceAll As Integer = 0
    If HiResShadowMode <> 2 Then
        HiRes_ClearScreen(0)
        forceAll = 1
        HiResCurRow = -1
        HiResCurCol = -1
    End If

    Dim offX As Integer = (HIRES_W - (VGA_COLS * 8)) \ 2
    Dim offY As Integer = (HIRES_H - (VGA_ROWS * 16)) \ 2
    For r As Integer = 0 To VGA_ROWS - 1
        Dim rowOff As Integer = r * VGA_COLS
        Dim py As Integer = offY + (r * 16)
        For c As Integer = 0 To VGA_COLS - 1
            Dim idx As Integer = rowOff + c
            Dim cell As UShort = srcBuf[idx]
            If forceAll <> 0 Or cell <> HiResShadow(idx) Then
                HiResShadow(idx) = cell
                HiRes_DrawGlyphPx(offX + (c * 8), py, CUByte(cell And &hFF), CUByte((cell Shr 8) And &hFF), 0)
            End If
        Next
    Next
    HiResShadowMode = 2
End Sub


Function HiRes_NearestVga16(ByVal rgbVal As UInteger) As UByte
    Dim r As Integer = CInt((rgbVal Shr 16) And &hFF)
    Dim g As Integer = CInt((rgbVal Shr 8) And &hFF)
    Dim b As Integer = CInt(rgbVal And &hFF)
    Dim bestIdx As UByte = 7
    Dim bestDist As Integer = &h7FFFFFFF
    For i As Integer = 0 To 15
        Dim pr As Integer = CInt((HiResPal(i) Shr 16) And &hFF)
        Dim pg As Integer = CInt((HiResPal(i) Shr 8) And &hFF)
        Dim pb As Integer = CInt(HiResPal(i) And &hFF)
        Dim dr As Integer = r - pr
        Dim dg As Integer = g - pg
        Dim db As Integer = b - pb
        Dim dist As Integer = (dr * dr) + (dg * dg) + (db * db)
        If dist < bestDist Then
            bestDist = dist
            bestIdx = CUByte(i)
        End If
    Next
    Return bestIdx
End Function

Sub HiRes_DrawGlyphTc(ByVal pxX As Integer, ByVal pxY As Integer, ByVal ch As UByte, ByVal flags As UByte, ByVal fgRgb As UInteger, ByVal bgRgb As UInteger)
    If HiResActive = 0 Then Exit Sub
    If pxX < 0 Or pxY < 0 Or (pxX + 8) > HIRES_W Or (pxY + 16) > HIRES_H Then Exit Sub

    If (flags And &h08) <> 0 Then
        Dim tmp As UInteger = fgRgb
        fgRgb = bgRgb
        bgRgb = tmp
    End If

    Dim isBold   As Integer = IIf((flags And &h01) <> 0, 1, 0)
    Dim isItalic As Integer = IIf((flags And &h02) <> 0, 1, 0)
    Dim isUnder  As Integer = IIf((flags And &h04) <> 0, 1, 0)
    Dim fontBase As UByte Ptr = Cast(UByte Ptr, VGA_FONT_VIRT + (CUInt(ch) * 16))

    If HiResIsBanked <> 0 Then
        Dim fgIdx As UByte = HiRes_NearestVga16(fgRgb)
        Dim bgIdx As UByte = HiRes_NearestVga16(bgRgb)
        Dim granBytes As UInteger = HiResWinGranKb * 1024
        Dim winPtr As UByte Ptr = Cast(UByte Ptr, &hC00A0000)
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            If isBold <> 0 Then bits = bits Or (bits Shr 1)
            If isUnder <> 0 And gy = 14 Then bits = &hFF
            Dim slant As Integer = IIf(isItalic <> 0 And gy < 8, 1, 0)
            Dim linOff As UInteger = (CUInt(pxY + gy) * HiResPitch) + CUInt(pxX)
            Vbe_SetBank(CInt(linOff \ granBytes))
            Dim offInBank As UInteger = linOff Mod granBytes
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                winPtr[offInBank + CUInt(gx)] = IIf(lit <> 0, fgIdx, bgIdx)
            Next
        Next
    ElseIf HiResBpp = 32 Then
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            If isBold <> 0 Then bits = bits Or (bits Shr 1)
            If isUnder <> 0 And gy = 14 Then bits = &hFF
            Dim slant As Integer = IIf(isItalic <> 0 And gy < 8, 1, 0)
            Dim rowPtr As UInteger Ptr = Cast(UInteger Ptr, VBE_LFB_VIRT + (CUInt(pxY + gy) * HiResPitch) + (CUInt(pxX) * 4))
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                rowPtr[gx] = IIf(lit <> 0, fgRgb, bgRgb)
            Next
        Next
    ElseIf HiResBpp = 16 Then
        Dim fg16 As UShort = RgbTo565(fgRgb)
        Dim bg16 As UShort = RgbTo565(bgRgb)
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            If isBold <> 0 Then bits = bits Or (bits Shr 1)
            If isUnder <> 0 And gy = 14 Then bits = &hFF
            Dim slant As Integer = IIf(isItalic <> 0 And gy < 8, 1, 0)
            Dim rowPtr As UShort Ptr = Cast(UShort Ptr, VBE_LFB_VIRT + (CUInt(pxY + gy) * HiResPitch) + (CUInt(pxX) * 2))
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                rowPtr[gx] = IIf(lit <> 0, fg16, bg16)
            Next
        Next
    Else
        Dim fgIdx As UByte = HiRes_NearestVga16(fgRgb)
        Dim bgIdx As UByte = HiRes_NearestVga16(bgRgb)
        For gy As Integer = 0 To 15
            Dim bits As UByte = fontBase[gy]
            If isBold <> 0 Then bits = bits Or (bits Shr 1)
            If isUnder <> 0 And gy = 14 Then bits = &hFF
            Dim slant As Integer = IIf(isItalic <> 0 And gy < 8, 1, 0)
            Dim rowPtr As UByte Ptr = Cast(UByte Ptr, VBE_LFB_VIRT + (CUInt(pxY + gy) * HiResPitch) + CUInt(pxX))
            For gx As Integer = 0 To 7
                Dim srcX As Integer = gx - slant
                Dim lit As Integer = 0
                If srcX >= 0 And srcX <= 7 Then
                    If (bits And (CUByte(&h80) Shr srcX)) <> 0 Then lit = 1
                End If
                rowPtr[gx] = IIf(lit <> 0, fgIdx, bgIdx)
            Next
        Next
    End If
End Sub

Sub HiRes_BlitTrueColor(ByVal cells As HxpTermCell Ptr, ByVal cols As Integer, ByVal rows As Integer, ByVal curR As UByte, ByVal curC As UByte)
    If HiResActive = 0 Or cells = 0 Then Exit Sub
    Dim forceAll As Integer = 0
    If HiResShadowMode <> 3 Then
        forceAll = 1
        HiResCurRow = -1
        HiResCurCol = -1
    End If

    For r As Integer = 0 To rows - 1
        Dim rowOff As Integer = r * cols
        Dim py As Integer = r * 16
        For c As Integer = 0 To cols - 1
            Dim idx As Integer = rowOff + c
            Dim fg As UInteger = cells[idx].FgRgb
            Dim bg As UInteger = cells[idx].BgRgb
            Dim ch As UByte    = cells[idx].Ch
            Dim fl As UByte    = cells[idx].Flags
            Dim h  As UInteger = CUInt(ch) Or (CUInt(fl) Shl 8) Xor (fg * 33) Xor (bg * 131)
            If forceAll <> 0 Or h <> HiResTcHash(idx) Or (r = HiResCurRow And c = HiResCurCol) Then
                HiResTcHash(idx) = h
                HiRes_DrawGlyphTc(c * 8, py, ch, fl, fg, bg)
            End If
        Next
    Next
    HiResShadowMode = 3
    If curR >= HIRES_ROWS Then
        HiResCurRow = -1
        HiResCurCol = -1
    Else
        HiRes_DrawCursor(curR, curC)
    End If
End Sub

Function HiRes_Enable() As Integer
    If HiResActive <> 0 Then Return 1
    If HiResAvailable = 0 Then
        If HiRes_Detect() = 0 Then Return 0
    End If
    If HiRes_MapLfb() = 0 Then Return 0

    Dim regs As BiosRegs
    regs.eax = &h4F02
    regs.ebx = CUInt(HiResModeNum)
    If HiResIsBanked = 0 Then regs.ebx = regs.ebx Or &h4000
    bios_int10(@regs)
    If (regs.eax And &hFFFF) <> &h004F Then Return 0

    If HiResBpp = 8 Then Vga_ProgramPalette16()
    HiResCurBank = -1

    ' Reflow Task 0's existing 80x25 lines onto bottom rows 23..47 of the 128x48 grid
    Dim buf As UShort Ptr = Tasks(0).VConBuf
    Dim blank As UShort = (Cast(UShort, Tasks(0).VConAttr) Shl 8) Or 32
    For r As Integer = VGA_ROWS - 1 To 0 Step -1
        Dim dstRow As Integer = r + (HIRES_ROWS - VGA_ROWS)
        Dim dstOff As Integer = dstRow * HIRES_COLS
        Dim srcOff As Integer = r * VGA_COLS
        For c As Integer = HIRES_COLS - 1 To VGA_COLS Step -1
            buf[dstOff + c] = blank
        Next
        For c As Integer = VGA_COLS - 1 To 0 Step -1
            buf[dstOff + c] = buf[srcOff + c]
        Next
    Next
    For r As Integer = 0 To (HIRES_ROWS - VGA_ROWS) - 1
        Dim rowOff As Integer = r * HIRES_COLS
        For c As Integer = 0 To HIRES_COLS - 1
            buf[rowOff + c] = blank
        Next
    Next

    ConCols         = HIRES_COLS
    ConRows         = HIRES_ROWS
    ConActiveRow    = HIRES_ROWS - 1
    Tasks(0).VConRow = ConActiveRow
    HiResActive     = 1
    HiResShadowMode = 0
    HiResCurRow     = -1
    HiResCurCol     = -1
    Vga_BlitTask(FocusedTask)
    Return 1
End Function

Sub HiRes_Disable()
    If HiResActive = 0 Then Exit Sub

    Dim buf As UShort Ptr = Tasks(0).VConBuf
    For r As Integer = 0 To VGA_ROWS - 1
        Dim srcOff As Integer = (r + (HIRES_ROWS - VGA_ROWS)) * HIRES_COLS
        Dim dstOff As Integer = r * VGA_COLS
        For c As Integer = 0 To VGA_COLS - 1
            buf[dstOff + c] = buf[srcOff + c]
        Next
    Next

    ' Clean BIOS INT 10h Mode 3 reset (restores all VGA CRTC/Sequencer/Font state)
    Dim regs As BiosRegs
    regs.eax = &h0003
    bios_int10(@regs)

    ConCols          = VGA_COLS
    ConRows          = VGA_ROWS
    ConActiveRow     = ACTIVE_ROW
    Tasks(0).VConRow = ConActiveRow
    If Tasks(0).VConCol >= VGA_COLS Then Tasks(0).VConCol = VGA_COLS - 1

    HiResActive     = 0
    HiResShadowMode = 0
    Vga_BlitTask(FocusedTask)
End Sub

' ============================================================================
' Game Graphics ABI Backend (Mode 13h 320x200x8 & VBE 640x480x32/16)
' ============================================================================
#define GFX_LFB_VIRT            &hE1000000
#define GFX_MODE_NONE           0
#define GFX_MODE_13H            1
#define GFX_MODE_640X480        2

Dim Shared GfxSavedHiRes  As UByte
Dim Shared GfxVbeModeNum  As UShort
Dim Shared GfxVbeBpp      As UByte
Dim Shared GfxVbePitch    As UInteger
Dim Shared GfxVbeLfbPhys  As UInteger
Dim Shared GfxMappedPages As UInteger
Dim Shared GfxPaletteSet  As UByte
Dim Shared GfxPalette(0 To 767) As UByte

Sub Gfx_InitState()
    GfxOwnerTask   = -1
    GfxMode        = GFX_MODE_NONE
    GfxActive      = 0
    GfxSavedHiRes  = 0
    GfxVbeModeNum  = 0
    GfxVbeBpp      = 0
    GfxVbePitch    = 0
    GfxVbeLfbPhys  = 0
    GfxMappedPages = 0
    GfxPaletteSet  = 0
End Sub

Sub HiRes_ReenterVideoMode()
    If HiResActive = 0 Then Exit Sub
    Dim regs As BiosRegs
    regs.eax = &h4F02
    regs.ebx = CUInt(HiResModeNum)
    If HiResIsBanked = 0 Then regs.ebx = regs.ebx Or &h4000
    bios_int10(@regs)
    If HiResBpp = 8 Then Vga_ProgramPalette16()
    HiResCurBank    = -1
    HiResShadowMode = 0
    HiResCurRow     = -1
    HiResCurCol     = -1
End Sub

Function Gfx_Detect640x480() As Integer
    If GfxVbeModeNum <> 0 Then Return 1

    Dim vbeInfo As UByte Ptr = Cast(UByte Ptr, VBE_INFO_VIRT)
    MemZero32(Cast(UInteger Ptr, vbeInfo), 128)
    vbeInfo[0] = 86 : vbeInfo[1] = 66 : vbeInfo[2] = 69 : vbeInfo[3] = 50 ' "VBE2"

    Dim regs As BiosRegs
    regs.eax = &h4F00
    regs.es  = 0
    regs.edi = VBE_INFO_PHYS
    bios_int10(@regs)
    If (regs.eax And &hFFFF) <> &h004F Then Return 0
    If vbeInfo[0] <> 86 Or vbeInfo[1] <> 69 Or vbeInfo[2] <> 83 Or vbeInfo[3] <> 65 Then Return 0

    Dim modeOff As UInteger = CUInt(*Cast(UShort Ptr, vbeInfo + 14))
    Dim modeSeg As UInteger = CUInt(*Cast(UShort Ptr, vbeInfo + 16))
    Dim modeListPhys As UInteger = (modeSeg Shl 4) + modeOff
    If modeListPhys = 0 Or modeListPhys >= &h00100000 Then Return 0

    Dim modeList As UShort Ptr = Cast(UShort Ptr, KERNEL_VIRT_BASE + modeListPhys)
    Dim mInfo As UByte Ptr = Cast(UByte Ptr, VBE_MODE_VIRT)
    Dim bestScore As Integer = 0

    For idx As Integer = 0 To 255
        Dim mNum As UShort = modeList[idx]
        If mNum = &hFFFF Then Exit For

        MemZero32(Cast(UInteger Ptr, mInfo), 64)
        regs.eax = &h4F01
        regs.ecx = CUInt(mNum)
        regs.es  = 0
        regs.edi = VBE_MODE_PHYS
        bios_int10(@regs)
        If (regs.eax And &hFFFF) <> &h004F Then Continue For

        Dim attr  As UShort   = *Cast(UShort Ptr, mInfo + 0)
        Dim pitch As UShort   = *Cast(UShort Ptr, mInfo + 16)
        Dim w     As UShort   = *Cast(UShort Ptr, mInfo + 18)
        Dim h     As UShort   = *Cast(UShort Ptr, mInfo + 20)
        Dim bpp   As UByte    = mInfo[25]
        Dim lfb   As UInteger = *Cast(UInteger Ptr, mInfo + 40)

        ' Require supported + graphics + LFB + 640x480
        If (attr And &h91) <> &h91 Or lfb = 0 Then Continue For
        If w <> 640 Or h <> 480 Then Continue For

        Dim score As Integer = 0
        If bpp = 32 Then
            score = 2
        ElseIf bpp = 16 Then
            score = 1
        End If

        If score > bestScore Then
            bestScore     = score
            GfxVbeModeNum = mNum
            GfxVbeBpp     = bpp
            GfxVbePitch   = CUInt(pitch)
            GfxVbeLfbPhys = lfb
        End If
    Next

    If bestScore = 0 Then Return 0
    Return 1
End Function

Function Gfx_MapLfb() As Integer
    If GfxVbeLfbPhys = 0 Then Return 0
    Dim totalBytes As UInteger = GfxVbePitch * 480
    Dim totalPages As UInteger = (totalBytes + PAGE_SIZE - 1) \ PAGE_SIZE
    If GfxMappedPages >= totalPages Then Return 1
    For pg As UInteger = 0 To totalPages - 1
        Dim vAddr As UInteger = GFX_LFB_VIRT + (pg * PAGE_SIZE)
        Dim pAddr As UInteger = GfxVbeLfbPhys + (pg * PAGE_SIZE)
        If Vmm_MapPage(KernelPdVirt, vAddr, pAddr, PAGE_WRITABLE) = 0 Then Return 0
        Vmm_SyncKernelPde(vAddr)
    Next
    GfxMappedPages = totalPages
    Return 1
End Function

Sub Gfx_ProgramPaletteHw(ByVal startIdx As UInteger, ByVal count As UInteger)
    OutB(&h3C8, CUByte(startIdx And &hFF))
    Dim baseOff As UInteger = startIdx * 3
    For i As UInteger = 0 To (count * 3) - 1
        OutB(&h3C9, GfxPalette(baseOff + i) Shr 2)
    Next
End Sub

Function Gfx_EnterHardwareMode(ByVal modeNum As UByte, ByVal clearScreen As Integer) As Integer
    Dim regs As BiosRegs
    If modeNum = GFX_MODE_13H Then
        regs.eax = &h0013
        bios_int10(@regs)
        If GfxPaletteSet <> 0 Then Gfx_ProgramPaletteHw(0, 256)
        If clearScreen <> 0 Then
            MemZero32(Cast(UInteger Ptr, &hC00A0000), 16000)
        End If
        GfxActive = 1
        Return 1
    ElseIf modeNum = GFX_MODE_640X480 Then
        If Gfx_Detect640x480() = 0 Then Return 0
        If Gfx_MapLfb() = 0 Then Return 0
        regs.eax = &h4F02
        regs.ebx = CUInt(GfxVbeModeNum) Or &h4000
        bios_int10(@regs)
        If (regs.eax And &hFFFF) <> &h004F Then Return 0
        If clearScreen <> 0 Then
            For y As Integer = 0 To 479
                Dim rowDwords As UInteger = IIf(GfxVbeBpp = 32, 640, 320)
                MemZero32(Cast(UInteger Ptr, GFX_LFB_VIRT + (CUInt(y) * GfxVbePitch)), rowDwords)
            Next
        End If
        GfxActive = 1
        Return 1
    End If
    Return 0
End Function

Sub Gfx_RestoreHardwareConsole()
    If GfxActive = 0 Then Exit Sub
    GfxActive = 0
    If GfxSavedHiRes <> 0 Then
        HiResActive = 1
        HiRes_ReenterVideoMode()
    Else
        Dim regs As BiosRegs
        regs.eax = &h0003
        bios_int10(@regs)
    End If
End Sub

Sub Gfx_SuspendForConsole()
    If GfxActive = 0 Then Exit Sub
    Gfx_RestoreHardwareConsole()
End Sub

Sub Gfx_ResumeForTask()
    If GfxOwnerTask < 0 Or GfxMode = GFX_MODE_NONE Then Exit Sub
    If GfxActive <> 0 Then Exit Sub
    Gfx_EnterHardwareMode(GfxMode, 0)
End Sub

Sub Gfx_RestoreConsole()
    If GfxOwnerTask < 0 And GfxActive = 0 Then Exit Sub
    GfxOwnerTask  = -1
    GfxMode       = GFX_MODE_NONE
    GfxPaletteSet = 0
    If GfxActive <> 0 Then
        Gfx_RestoreHardwareConsole()
    End If
    If TaskMgrOpen = 0 Then Vga_BlitTask(FocusedTask)
End Sub

Function Gfx_SetMode(ByVal tid As Integer, ByVal reqMode As UInteger) As Integer
    If reqMode = GFX_MODE_NONE Then
        If GfxOwnerTask = tid Then
            Gfx_RestoreConsole()
        End If
        Return 0
    End If

    If reqMode <> GFX_MODE_13H And reqMode <> GFX_MODE_640X480 Then Return -1
    If GfxOwnerTask >= 0 And GfxOwnerTask <> tid Then Return -1

    If GfxOwnerTask < 0 Then
        GfxSavedHiRes = HiResActive
        GfxPaletteSet = 0
    End If

    If Gfx_EnterHardwareMode(CUByte(reqMode), 1) = 0 Then
        If GfxOwnerTask < 0 Then GfxSavedHiRes = 0
        Return -1
    End If

    GfxOwnerTask = tid
    GfxMode      = CUByte(reqMode)
    Return 0
End Function

Sub Gfx_WaitVsync()
    Dim tries As UInteger = 0
    While (InB(&h3DA) And &h08) <> 0 And tries < 500000
        tries += 1
    Wend
    tries = 0
    While (InB(&h3DA) And &h08) = 0 And tries < 500000
        tries += 1
    Wend
End Sub

Function Gfx_Blit(ByVal tid As Integer, ByVal userSrc As UInteger, ByVal flags As UInteger, ByVal pdPhys As UInteger) As Integer
    If GfxOwnerTask <> tid Or GfxMode = GFX_MODE_NONE Then Return -1

    Dim byteLen As UInteger = IIf(GfxMode = GFX_MODE_13H, 64000, 1228800)
    If ValidateUserRange(pdPhys, userSrc, byteLen, 0) = 0 Then Return -1

    If GfxActive = 0 Or tid <> FocusedTask Or TaskMgrOpen <> 0 Then Return 0
    If (flags And 1) <> 0 Then Gfx_WaitVsync()

    If GfxMode = GFX_MODE_13H Then
        Dim dstAddr As UInteger = &hC00A0000
        Asm
            push esi
            push edi
            mov esi, [userSrc]
            mov edi, [dstAddr]
            mov ecx, 16000
            cld
            rep movsd
            pop edi
            pop esi
        End Asm
        Return 0
    End If

    ' Mode 2: 640x480x32 (native 32-bpp LFB or 16-bpp RGB565 fallback)
    If GfxVbeBpp = 32 Then
        For y As UInteger = 0 To 479
            Dim srcRow As UInteger = userSrc + (y * 2560)
            Dim dstRow As UInteger = GFX_LFB_VIRT + (y * GfxVbePitch)
            Asm
                push esi
                push edi
                mov esi, [srcRow]
                mov edi, [dstRow]
                mov ecx, 640
                cld
                rep movsd
                pop edi
                pop esi
            End Asm
        Next
    Else
        For y As UInteger = 0 To 479
            Dim srcPx As UInteger Ptr = Cast(UInteger Ptr, userSrc + (y * 2560))
            Dim dstPx As UShort Ptr   = Cast(UShort Ptr, GFX_LFB_VIRT + (y * GfxVbePitch))
            For x As Integer = 0 To 639
                dstPx[x] = RgbTo565(srcPx[x])
            Next
        Next
    End If
    Return 0
End Function

Function Gfx_SetPalette(ByVal tid As Integer, ByVal startIdx As UInteger, ByVal count As UInteger, ByVal userRgb As UInteger, ByVal pdPhys As UInteger) As Integer
    If GfxOwnerTask <> tid Or GfxMode <> GFX_MODE_13H Then Return -1
    If count = 0 Or startIdx >= 256 Or (startIdx + count) > 256 Then Return -1

    Dim byteLen As UInteger = count * 3
    If CopyFromUser(@GfxPalette(startIdx * 3), userRgb, byteLen, pdPhys) = 0 Then Return -1
    GfxPaletteSet = 1

    If GfxActive <> 0 And tid = FocusedTask And TaskMgrOpen = 0 Then
        Gfx_ProgramPaletteHw(startIdx, count)
    End If
    Return 0
End Function
