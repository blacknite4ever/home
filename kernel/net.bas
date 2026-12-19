' ============================================================================
' Home GARAGE: Freestanding TCP/IP Stack - Milestone 8B (Passes 1 & 2)
' ARP, IPv4, ICMP Echo (PING), UDP Framing/Checksums & DNS A-Record Resolver
' Zero third-party code, zero libc/libfb.
' ============================================================================

#define ETH_TYPE_IPV4     &h0800
#define ETH_TYPE_ARP      &h0806

#define IP_PROTO_ICMP     1
#define IP_PROTO_TCP      6
#define IP_PROTO_UDP      17

#define ARP_TABLE_SIZE    16
#define ARP_OP_REQUEST    1
#define ARP_OP_REPLY      2

#define ICMP_ECHO_REPLY   0
#define ICMP_ECHO_REQUEST 8

#define DNS_SERVER_PORT   53
#define DNS_CLIENT_PORT   49152
#define DNS_MAX_PKT       256

#define DHCP_CLIENT_PORT  68
#define DHCP_SERVER_PORT  67
#define DHCP_MSG_DISCOVER 1
#define DHCP_MSG_OFFER    2
#define DHCP_MSG_REQUEST  3
#define DHCP_MSG_ACK      5

Type ArpEntry
    Valid As UByte
    Pad0  As UByte
    Pad1  As UShort
    Ip    As UInteger
    Mac(0 To 5) As UByte
    Pad2  As UShort
    Stamp As UInteger
End Type

' Static / QEMU & PCem SLiRP Network Configuration (.bss)
Dim Shared NetIp      As UInteger
Dim Shared NetMask    As UInteger
Dim Shared NetGateway As UInteger
Dim Shared NetDns     As UInteger
Dim Shared IpNextId   As UShort

Dim Shared ArpTable(0 To ARP_TABLE_SIZE - 1) As ArpEntry
Dim Shared NetRxBuf(0 To 1535) As UByte
Dim Shared NetTxBuf(0 To 1535) As UByte
Dim Shared UdpPktBuf(0 To 1471) As UByte
Dim Shared TcpSegBuf(0 To 1463) As UByte
Dim Shared NetRawSeen As UByte
Dim Shared NetRawTick As UInteger

' Active PING Reply Latch (.bss)
Dim Shared PingWaitActive As UByte
Dim Shared PingReplyGot   As UByte
Dim Shared PingReplyTtl   As UByte
Dim Shared PingExpectId   As UShort
Dim Shared PingExpectSeq  As UShort
Dim Shared PingReplySrc   As UInteger

' Active DNS Resolver State (.bss)
Dim Shared DnsWaitActive As UByte
Dim Shared DnsGotReply   As UByte
Dim Shared DnsResolvedIp As UInteger
Dim Shared DnsTxId       As UShort
Dim Shared DnsNextPort   As UShort
Dim Shared DnsRxBuf(0 To DNS_MAX_PKT - 1) As UByte
Dim Shared DnsRxLen      As UInteger

' Freestanding DHCP Client State (.bss)
Dim Shared NetModeDhcp    As UByte
Dim Shared DhcpWaitActive As UByte
Dim Shared DhcpGotType    As UByte
Dim Shared DhcpXid        As UInteger
Dim Shared DhcpOfferIp    As UInteger
Dim Shared DhcpServerIp   As UInteger
Dim Shared DhcpMask       As UInteger
Dim Shared DhcpGw         As UInteger
Dim Shared DhcpDns        As UInteger
Dim Shared DhcpPktBuf(0 To 575) As UByte

Declare Sub Net_Poll()
Declare Sub Net_DispatchTransport(ByVal proto As UByte, ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal ttl As UByte, ByVal payPtr As UByte Ptr, ByVal payLen As UInteger)
Declare Sub Tcp_HandlePacket(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal seg As UByte Ptr, ByVal segLen As UInteger)
Declare Sub Dhcp_HandlePacket(ByVal pkt As UByte Ptr, ByVal pktLen As UInteger)
Declare Sub VCon_PrintHexByte(ByVal taskId As Integer, ByVal b As UByte)
Declare Sub VCon_PrintHexWord(ByVal taskId As Integer, ByVal w As UShort)

' ============================================================================
' Byte-Order, IPv4 Formatting & RFC 1071 Checksum Helpers
' ============================================================================
Function Net_PackIp(ByVal a As UByte, ByVal b As UByte, ByVal c As UByte, ByVal d As UByte) As UInteger
    Return CUInt(a) Or (CUInt(b) Shl 8) Or (CUInt(c) Shl 16) Or (CUInt(d) Shl 24)
End Function

Function Net_Htons(ByVal v As UShort) As UShort
    Return ((v And &h00FF) Shl 8) Or ((v Shr 8) And &h00FF)
End Function

Function Net_Ntohs(ByVal v As UShort) As UShort
    Return ((v And &h00FF) Shl 8) Or ((v Shr 8) And &h00FF)
End Function

Function Net_Htonl(ByVal v As UInteger) As UInteger
    Return ((v And &h000000FF) Shl 24) Or ((v And &h0000FF00) Shl 8) Or _
           ((v Shr 8) And &h0000FF00) Or ((v Shr 24) And &h000000FF)
End Function

Function Net_ReadBe16(ByVal p As UByte Ptr) As UShort
    Return (CUShort(p[0]) Shl 8) Or CUShort(p[1])
End Function

Sub Net_WriteBe16(ByVal p As UByte Ptr, ByVal v As UShort)
    p[0] = CUByte((v Shr 8) And &hFF)
    p[1] = CUByte(v And &hFF)
End Sub

Function Net_ReadIp(ByVal p As UByte Ptr) As UInteger
    Return Net_PackIp(p[0], p[1], p[2], p[3])
End Function

Sub Net_WriteIp(ByVal p As UByte Ptr, ByVal ip As UInteger)
    p[0] = CUByte(ip And &hFF)
    p[1] = CUByte((ip Shr 8) And &hFF)
    p[2] = CUByte((ip Shr 16) And &hFF)
    p[3] = CUByte((ip Shr 24) And &hFF)
End Sub

Sub Net_PrintIp(ByVal taskId As Integer, ByVal ip As UInteger)
    VCon_PrintUInt(taskId, ip And &hFF)
    VCon_PutChar(taskId, 46)
    VCon_PrintUInt(taskId, (ip Shr 8) And &hFF)
    VCon_PutChar(taskId, 46)
    VCon_PrintUInt(taskId, (ip Shr 16) And &hFF)
    VCon_PutChar(taskId, 46)
    VCon_PrintUInt(taskId, (ip Shr 24) And &hFF)
End Sub

Function Net_FormatIp(ByVal ip As UInteger, ByVal outBuf As UByte Ptr) As Integer
    Dim posIdx As Integer = 0
    For part As Integer = 0 To 3
        Dim octVal As UInteger = (ip Shr (part * 8)) And &hFF
        If octVal >= 100 Then
            outBuf[posIdx] = CUByte(48 + (octVal \ 100)) : posIdx += 1
            outBuf[posIdx] = CUByte(48 + ((octVal \ 10) Mod 10)) : posIdx += 1
            outBuf[posIdx] = CUByte(48 + (octVal Mod 10)) : posIdx += 1
        ElseIf octVal >= 10 Then
            outBuf[posIdx] = CUByte(48 + (octVal \ 10)) : posIdx += 1
            outBuf[posIdx] = CUByte(48 + (octVal Mod 10)) : posIdx += 1
        Else
            outBuf[posIdx] = CUByte(48 + octVal) : posIdx += 1
        End If
        If part < 3 Then
            outBuf[posIdx] = 46 : posIdx += 1
        End If
    Next
    outBuf[posIdx] = 0
    Return posIdx
End Function

Function Net_ParseIp(ByVal s As UByte Ptr, ByRef outIp As UInteger) As Integer
    If s = 0 Then Return 0
    Dim idx As Integer = 0
    While s[idx] = 32 Or s[idx] = 9 : idx = idx + 1 : Wend
    Dim octs(0 To 3) As UByte
    For part As Integer = 0 To 3
        If s[idx] < 48 Or s[idx] > 57 Then Return 0
        Dim acc As UInteger = 0
        Dim digits As Integer = 0
        While s[idx] >= 48 And s[idx] <= 57
            acc = (acc * 10) + CUInt(s[idx] - 48)
            If acc > 255 Then Return 0
            idx = idx + 1
            digits = digits + 1
        Wend
        If digits = 0 Then Return 0
        octs(part) = CUByte(acc)
        If part < 3 Then
            If s[idx] <> 46 Then Return 0
            idx = idx + 1
        End If
    Next
    If s[idx] <> 0 And s[idx] <> 32 And s[idx] <> 9 Then Return 0
    outIp = Net_PackIp(octs(0), octs(1), octs(2), octs(3))
    Return 1
End Function

' Standard RFC 1071 16-bit One's-Complement Checksum (returns host-order value for Net_WriteBe16)
Function Net_Checksum16(ByVal buf As UByte Ptr, ByVal byteLen As UInteger) As UShort
    Dim sum As UInteger = 0
    Dim i As UInteger = 0
    While i + 1 < byteLen
        sum = sum + ((CUInt(buf[i]) Shl 8) Or CUInt(buf[i + 1]))
        i = i + 2
    Wend
    If i < byteLen Then
        sum = sum + (CUInt(buf[i]) Shl 8)
    End If
    While (sum Shr 16) <> 0
        sum = (sum And &hFFFF) + (sum Shr 16)
    Wend
    Return CUShort((Not sum) And &hFFFF)
End Function

Sub Arp_Clear()
    For i As Integer = 0 To ARP_TABLE_SIZE - 1
        ArpTable(i).Valid = 0
    Next
End Sub

Sub Net_Init()
    NetIp       = Net_PackIp(10, 0, 2, 15)
    NetMask     = Net_PackIp(255, 255, 255, 0)
    NetGateway  = Net_PackIp(10, 0, 2, 2)
    NetDns      = Net_PackIp(10, 0, 2, 3)
    NetModeDhcp = 0
    IpNextId    = 1
    Arp_Clear()
End Sub

Sub Net_Idle()
    Asm
        pushfd
        sti
        hlt
        popfd
    End Asm
End Sub


' ============================================================================
' ARP (Address Resolution Protocol)
' ============================================================================
Sub Arp_Update(ByVal ip As UInteger, ByVal macPtr As UByte Ptr)
    If ip = 0 Then Exit Sub
    Dim freeSlot As Integer = -1
    Dim oldestSlot As Integer = 0
    Dim oldestStamp As UInteger = &hFFFFFFFF

    For i As Integer = 0 To ARP_TABLE_SIZE - 1
        If ArpTable(i).Valid <> 0 And ArpTable(i).Ip = ip Then
            For m As Integer = 0 To 5 : ArpTable(i).Mac(m) = macPtr[m] : Next
            ArpTable(i).Stamp = SystemTicks
            Exit Sub
        End If
        If ArpTable(i).Valid = 0 And freeSlot < 0 Then
            freeSlot = i
        End If
        If ArpTable(i).Valid <> 0 And ArpTable(i).Stamp < oldestStamp Then
            oldestStamp = ArpTable(i).Stamp
            oldestSlot = i
        End If
    Next

    Dim slot As Integer = freeSlot
    If slot < 0 Then slot = oldestSlot
    ArpTable(slot).Valid = 1
    ArpTable(slot).Ip    = ip
    For m As Integer = 0 To 5 : ArpTable(slot).Mac(m) = macPtr[m] : Next
    ArpTable(slot).Stamp = SystemTicks
End Sub

Function Arp_Lookup(ByVal ip As UInteger, ByVal outMac As UByte Ptr) As Integer
    For i As Integer = 0 To ARP_TABLE_SIZE - 1
        If ArpTable(i).Valid <> 0 And ArpTable(i).Ip = ip Then
            For m As Integer = 0 To 5 : outMac[m] = ArpTable(i).Mac(m) : Next
            Return 1
        End If
    Next
    Return 0
End Function

Sub Arp_SendPacket(ByVal op As UShort, ByVal dstMac As UByte Ptr, ByVal targetIp As UInteger)
    If NicPresent = 0 Then Exit Sub
    Dim f(0 To 59) As UByte
    For i As Integer = 0 To 59 : f(i) = 0 : Next

    For m As Integer = 0 To 5
        f(m)     = dstMac[m]
        f(6 + m) = NicCur.Mac(m)
    Next
    Net_WriteBe16(@f(12), ETH_TYPE_ARP)

    Net_WriteBe16(@f(14), 1)
    Net_WriteBe16(@f(16), ETH_TYPE_IPV4)
    f(18) = 6
    f(19) = 4
    Net_WriteBe16(@f(20), op)
    For m As Integer = 0 To 5 : f(22 + m) = NicCur.Mac(m) : Next
    Net_WriteIp(@f(28), NetIp)
    If op = ARP_OP_REPLY Then
        For m As Integer = 0 To 5 : f(32 + m) = dstMac[m] : Next
    End If
    Net_WriteIp(@f(38), targetIp)

    Nic_SendFrame(@f(0), 60)
End Sub

Sub Arp_SendRequest(ByVal targetIp As UInteger)
    Dim bcast(0 To 5) As UByte = { &hFF, &hFF, &hFF, &hFF, &hFF, &hFF }
    Arp_SendPacket(ARP_OP_REQUEST, @bcast(0), targetIp)
End Sub

Sub Arp_HandlePacket(ByVal frame As UByte Ptr, ByVal length As UInteger)
    If length < 42 Then Exit Sub
    If Net_ReadBe16(frame + 14) <> 1 Or Net_ReadBe16(frame + 16) <> ETH_TYPE_IPV4 Then Exit Sub
    If frame[18] <> 6 Or frame[19] <> 4 Then Exit Sub

    Dim op As UShort = Net_ReadBe16(frame + 20)
    Dim senderIp As UInteger = Net_ReadIp(frame + 28)
    Dim targetIp As UInteger = Net_ReadIp(frame + 38)

    Arp_Update(senderIp, frame + 22)

    If op = ARP_OP_REQUEST And targetIp = NetIp Then
        Arp_SendPacket(ARP_OP_REPLY, frame + 22, senderIp)
    End If
End Sub

Function Arp_Resolve(ByVal targetIp As UInteger, ByVal outMac As UByte Ptr, ByVal timeoutTicks As UInteger) As Integer
    If Arp_Lookup(targetIp, outMac) <> 0 Then Return 1
    If NicPresent = 0 Then Return 0

    Dim startT As UInteger = SystemTicks
    Dim lastTx As UInteger = startT - 100
    Do
        If (SystemTicks - lastTx) >= 50 Then
            Arp_SendRequest(targetIp)
            lastTx = SystemTicks
        End If
        Net_Poll()
        If Arp_Lookup(targetIp, outMac) <> 0 Then Return 1
        If (SystemTicks - startT) >= timeoutTicks Then Return 0
        Net_Idle()
    Loop
End Function

' ============================================================================
' IPv4 & ICMP Echo (PING)
' ============================================================================
Function Ip_NextHop(ByVal dstIp As UInteger) As UInteger
    If (dstIp And NetMask) = (NetIp And NetMask) Then Return dstIp
    Return NetGateway
End Function

Function Ip_SendPacketEx(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal proto As UByte, ByVal payload As UByte Ptr, ByVal payloadLen As UInteger) As Integer
    If NicPresent = 0 Then Return 0
    If payloadLen > (NIC_MAX_FRAME - 34) Then Return 0

    Dim dstMac(0 To 5) As UByte
    If dstIp = &hFFFFFFFF Then
        For m As Integer = 0 To 5 : dstMac(m) = &hFF : Next
    Else
        Dim nextHop As UInteger = Ip_NextHop(dstIp)
        If Arp_Resolve(nextHop, @dstMac(0), 150) = 0 Then Return 0
    End If

    For m As Integer = 0 To 5
        NetTxBuf(m)     = dstMac(m)
        NetTxBuf(6 + m) = NicCur.Mac(m)
    Next
    Net_WriteBe16(@NetTxBuf(12), ETH_TYPE_IPV4)

    Dim totalLen As UShort = CUShort(20 + payloadLen)
    NetTxBuf(14) = &h45
    NetTxBuf(15) = 0
    Net_WriteBe16(@NetTxBuf(16), totalLen)
    Net_WriteBe16(@NetTxBuf(18), IpNextId)
    IpNextId = IpNextId + 1
    Net_WriteBe16(@NetTxBuf(20), &h4000)
    NetTxBuf(22) = 64
    NetTxBuf(23) = proto
    Net_WriteBe16(@NetTxBuf(24), 0)
    Net_WriteIp(@NetTxBuf(26), srcIp)
    Net_WriteIp(@NetTxBuf(30), dstIp)
    Dim hdrSum As UShort = Net_Checksum16(@NetTxBuf(14), 20)
    Net_WriteBe16(@NetTxBuf(24), hdrSum)

    If payloadLen > 0 Then
        MemCopyBytes(@NetTxBuf(34), payload, payloadLen)
    End If

    Dim frameLen As UInteger = 34 + payloadLen
    While frameLen < 60
        NetTxBuf(frameLen) = 0
        frameLen = frameLen + 1
    Wend

    If Nic_SendFrame(@NetTxBuf(0), frameLen) >= 0 Then Return 1
    Return 0
End Function

Function Ip_SendPacket(ByVal dstIp As UInteger, ByVal proto As UByte, ByVal payload As UByte Ptr, ByVal payloadLen As UInteger) As Integer
    Return Ip_SendPacketEx(NetIp, dstIp, proto, payload, payloadLen)
End Function

Sub Icmp_HandlePacket(ByVal srcIp As UInteger, ByVal ttl As UByte, ByVal pkt As UByte Ptr, ByVal pktLen As UInteger)
    If pktLen < 8 Then Exit Sub
    If Net_Checksum16(pkt, pktLen) <> 0 Then Exit Sub

    Dim icmpType As UByte = pkt[0]
    Dim icmpId   As UShort = Net_ReadBe16(pkt + 4)
    Dim icmpSeq  As UShort = Net_ReadBe16(pkt + 6)

    If icmpType = ICMP_ECHO_REQUEST Then
        Dim replyLen As UInteger = pktLen
        If replyLen > 128 Then replyLen = 128
        Dim rBuf(0 To 127) As UByte
        MemCopyBytes(@rBuf(0), pkt, replyLen)
        rBuf(0) = ICMP_ECHO_REPLY
        rBuf(1) = 0
        Net_WriteBe16(@rBuf(2), 0)
        Net_WriteBe16(@rBuf(2), Net_Checksum16(@rBuf(0), replyLen))
        Ip_SendPacket(srcIp, IP_PROTO_ICMP, @rBuf(0), replyLen)
    ElseIf icmpType = ICMP_ECHO_REPLY Then
        If PingWaitActive <> 0 And icmpId = PingExpectId And icmpSeq = PingExpectSeq Then
            PingReplySrc = srcIp
            PingReplyTtl = ttl
            PingReplyGot = 1
        End If
    End If
End Sub

Sub Ip_HandlePacket(ByVal frame As UByte Ptr, ByVal length As UInteger)
    If length < 34 Then Exit Sub
    Dim verIhl As UByte = frame[14]
    If (verIhl Shr 4) <> 4 Then Exit Sub
    Dim ihlBytes As UInteger = CUInt(verIhl And &h0F) * 4
    If ihlBytes < 20 Or (14 + ihlBytes) > length Then Exit Sub

    Dim totalLen As UInteger = CUInt(Net_ReadBe16(frame + 16))
    If totalLen < ihlBytes Or (14 + totalLen) > length Then Exit Sub
    If Net_Checksum16(frame + 14, ihlBytes) <> 0 Then Exit Sub

    Dim dstIp As UInteger = Net_ReadIp(frame + 30)
    If dstIp <> NetIp And dstIp <> &hFFFFFFFF And DhcpWaitActive = 0 Then Exit Sub

    Dim srcIp As UInteger = Net_ReadIp(frame + 26)
    Dim ttl   As UByte    = frame[22]
    Dim proto As UByte    = frame[23]
    Dim payPtr As UByte Ptr = frame + 14 + ihlBytes
    Dim payLen As UInteger  = totalLen - ihlBytes

    Net_DispatchTransport(proto, srcIp, dstIp, ttl, payPtr, payLen)
End Sub

Sub Net_Poll()
    If NicPresent = 0 Then Exit Sub
    If NetRawSeen <> 0 Then
        If (SystemTicks - NetRawTick) < 100 Then Exit Sub
        NetRawSeen = 0
    End If
    For burst As Integer = 0 To 7
        Dim rLen As Integer = Nic_PollFrame(@NetRxBuf(0), NIC_MAX_FRAME)
        If rLen <= 0 Then Exit For
        If rLen >= 14 Then
            Dim ethType As UShort = Net_ReadBe16(@NetRxBuf(12))
            If ethType = ETH_TYPE_ARP Then
                Arp_HandlePacket(@NetRxBuf(0), CUInt(rLen))
            ElseIf ethType = ETH_TYPE_IPV4 Then
                Ip_HandlePacket(@NetRxBuf(0), CUInt(rLen))
            End If
        End If
    Next
End Sub

' ============================================================================
' Pass 2: UDP Framing/Checksums & Freestanding DNS A-Record Resolver
' ============================================================================
' Raw UDP one's-complement checksum over pseudo-header + datagram.
' A received datagram with a correct checksum returns exactly 0 here.
Function Udp_Sum16(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal udpHdr As UByte Ptr, ByVal udpLen As UInteger) As UShort
    Dim sum As UInteger = 0

    sum = sum + ((CUInt(srcIp And &hFF) Shl 8) Or CUInt((srcIp Shr 8) And &hFF))
    sum = sum + ((CUInt((srcIp Shr 16) And &hFF) Shl 8) Or CUInt((srcIp Shr 24) And &hFF))
    sum = sum + ((CUInt(dstIp And &hFF) Shl 8) Or CUInt((dstIp Shr 8) And &hFF))
    sum = sum + ((CUInt((dstIp Shr 16) And &hFF) Shl 8) Or CUInt((dstIp Shr 24) And &hFF))
    sum = sum + IP_PROTO_UDP
    sum = sum + udpLen

    Dim i As UInteger = 0
    While i + 1 < udpLen
        sum = sum + ((CUInt(udpHdr[i]) Shl 8) Or CUInt(udpHdr[i + 1]))
        i = i + 2
    Wend
    If i < udpLen Then
        sum = sum + (CUInt(udpHdr[i]) Shl 8)
    End If

    While (sum Shr 16) <> 0
        sum = (sum And &hFFFF) + (sum Shr 16)
    Wend

    Return CUShort((Not sum) And &hFFFF)
End Function

' TX-side checksum: RFC 768 says a computed 0 must be sent as 0xFFFF (0 means "no checksum").
Function Udp_Checksum16(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal udpHdr As UByte Ptr, ByVal udpLen As UInteger) As UShort
    Dim csum As UShort = Udp_Sum16(srcIp, dstIp, udpHdr, udpLen)
    If csum = 0 Then csum = &hFFFF
    Return csum
End Function

Function Udp_SendPacketEx(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal srcPort As UShort, ByVal dstPort As UShort, ByVal payload As UByte Ptr, ByVal payloadLen As UInteger) As Integer
    If payloadLen > (NIC_MAX_FRAME - 42) Then Return 0
    Dim udpLen As UInteger = 8 + payloadLen

    Net_WriteBe16(@UdpPktBuf(0), srcPort)
    Net_WriteBe16(@UdpPktBuf(2), dstPort)
    Net_WriteBe16(@UdpPktBuf(4), CUShort(udpLen))
    Net_WriteBe16(@UdpPktBuf(6), 0)

    If payloadLen > 0 Then
        MemCopyBytes(@UdpPktBuf(8), payload, payloadLen)
    End If

    Dim uSum As UShort = Udp_Checksum16(srcIp, dstIp, @UdpPktBuf(0), udpLen)
    Net_WriteBe16(@UdpPktBuf(6), uSum)

    Return Ip_SendPacketEx(srcIp, dstIp, IP_PROTO_UDP, @UdpPktBuf(0), udpLen)
End Function

Function Udp_SendPacket(ByVal dstIp As UInteger, ByVal srcPort As UShort, ByVal dstPort As UShort, ByVal payload As UByte Ptr, ByVal payloadLen As UInteger) As Integer
    Return Udp_SendPacketEx(NetIp, dstIp, srcPort, dstPort, payload, payloadLen)
End Function

Function Dns_SkipName(ByVal buf As UByte Ptr, ByVal bufLen As UInteger, ByVal off As UInteger, ByRef outNextOff As UInteger) As Integer
    Dim cur As UInteger = off
    Dim jumped As Integer = 0
    Dim guard As UInteger = 0

    While cur < bufLen And guard < 128
        guard = guard + 1
        Dim ln As UByte = buf[cur]
        If ln = 0 Then
            If jumped = 0 Then outNextOff = cur + 1
            Return 1
        End If
        If (ln And &hC0) = &hC0 Then
            If cur + 1 >= bufLen Then Return 0
            If jumped = 0 Then
                outNextOff = cur + 2
                jumped = 1
            End If
            Dim ptrOff As UInteger = (CUInt(ln And &h3F) Shl 8) Or CUInt(buf[cur + 1])
            If ptrOff >= bufLen Then Return 0
            cur = ptrOff
        Else
            cur = cur + 1 + CUInt(ln)
        End If
    Wend
    Return 0
End Function

Sub Dns_ParseReply(ByVal pkt As UByte Ptr, ByVal pktLen As UInteger)
    If pktLen < 12 Then Exit Sub
    Dim rxId As UShort = Net_ReadBe16(pkt)
    Dim flags As UShort = Net_ReadBe16(pkt + 2)
    Dim qdCount As UInteger = CUInt(Net_ReadBe16(pkt + 4))
    Dim anCount As UInteger = CUInt(Net_ReadBe16(pkt + 6))

    If DnsWaitActive <> 0 And CurrentTask = 0 Then
        VCon_Print(0, @"  [DNS RX] len=")
        VCon_PrintUInt(0, pktLen)
        VCon_Print(0, @" id=")
        VCon_PrintHexWord(0, rxId)
        VCon_Print(0, @" exp=")
        VCon_PrintHexWord(0, DnsTxId)
        VCon_Print(0, @" flg=")
        VCon_PrintHexWord(0, flags)
        VCon_Print(0, @" qd=")
        VCon_PrintUInt(0, qdCount)
        VCon_Print(0, @" an=")
        VCon_PrintUInt(0, anCount)
        VCon_NewLine(0)
    End If

    If DnsWaitActive = 0 Or rxId <> DnsTxId Then Exit Sub
    If (flags And &h8000) = 0 Then Exit Sub
    If (flags And &h000F) <> 0 Then Exit Sub

    Dim off As UInteger = 12
    Dim nextOff As UInteger = 0

    If qdCount > 0 Then
        For q As UInteger = 0 To qdCount - 1
            If Dns_SkipName(pkt, pktLen, off, nextOff) = 0 Then Exit Sub
            If nextOff + 4 > pktLen Then Exit Sub
            off = nextOff + 4
        Next
    End If

    If anCount > 0 Then
        For a As UInteger = 0 To anCount - 1
            If Dns_SkipName(pkt, pktLen, off, nextOff) = 0 Then Exit Sub
            If nextOff + 10 > pktLen Then Exit Sub
            Dim rType  As UShort   = Net_ReadBe16(pkt + nextOff)
            Dim rClass As UShort   = Net_ReadBe16(pkt + nextOff + 2)
            Dim rdLen  As UInteger = CUInt(Net_ReadBe16(pkt + nextOff + 8))
            Dim rData  As UInteger = nextOff + 10
            If rData + rdLen > pktLen Then Exit Sub

            If rType = 1 And rClass = 1 And rdLen = 4 Then
                DnsResolvedIp = Net_ReadIp(pkt + rData)
                DnsGotReply   = 1
                Exit Sub
            End If

            off = rData + rdLen
        Next
    End If
End Sub

Sub Udp_HandlePacket(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal pkt As UByte Ptr, ByVal pktLen As UInteger)
    If pktLen < 8 Then Exit Sub
    Dim udpLen As UInteger = CUInt(Net_ReadBe16(pkt + 4))
    If udpLen < 8 Or udpLen > pktLen Then Exit Sub

    Dim wireSum As UShort = Net_ReadBe16(pkt + 6)
    If wireSum <> 0 Then
        If Udp_Sum16(srcIp, dstIp, pkt, udpLen) <> 0 Then Exit Sub
    End If

    Dim srcPort As UShort = Net_ReadBe16(pkt)
    Dim dstPort As UShort = Net_ReadBe16(pkt + 2)
    If DnsWaitActive <> 0 And CurrentTask = 0 Then
        VCon_Print(0, @"  [UDP RX] sport=")
        VCon_PrintUInt(0, CUInt(srcPort))
        VCon_Print(0, @" dport=")
        VCon_PrintUInt(0, CUInt(dstPort))
        VCon_Print(0, @" len=")
        VCon_PrintUInt(0, udpLen)
        VCon_NewLine(0)
    End If
    Dim payPtr  As UByte Ptr = pkt + 8
    Dim payLen  As UInteger  = udpLen - 8

    If srcPort = DNS_SERVER_PORT And dstPort = DnsNextPort And payLen <= DNS_MAX_PKT Then
        MemCopyBytes(@DnsRxBuf(0), payPtr, payLen)
        DnsRxLen = payLen
        Dns_ParseReply(@DnsRxBuf(0), DnsRxLen)
    End If
    If srcPort = DHCP_SERVER_PORT And dstPort = DHCP_CLIENT_PORT And DhcpWaitActive <> 0 Then
        Dhcp_HandlePacket(payPtr, payLen)
    End If
End Sub

Sub Net_DispatchTransport(ByVal proto As UByte, ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal ttl As UByte, ByVal payPtr As UByte Ptr, ByVal payLen As UInteger)
    If proto = IP_PROTO_ICMP Then
        Icmp_HandlePacket(srcIp, ttl, payPtr, payLen)
    ElseIf proto = IP_PROTO_UDP Then
        Udp_HandlePacket(srcIp, dstIp, payPtr, payLen)
    ElseIf proto = IP_PROTO_TCP Then
        Tcp_HandlePacket(srcIp, dstIp, payPtr, payLen)
    End If
End Sub

Function Dns_BuildAndSendQuery(ByVal hostPtr As UByte Ptr, ByVal txId As UShort, ByVal srcPort As UShort) As Integer
    Dim qBuf(0 To 191) As UByte
    For i As Integer = 0 To 191 : qBuf(i) = 0 : Next

    Net_WriteBe16(@qBuf(0), txId)
    Net_WriteBe16(@qBuf(2), &h0100)
    Net_WriteBe16(@qBuf(4), 1)

    Dim qPos As Integer = 12
    Dim hIdx As Integer = 0
    While hostPtr[hIdx] <> 0
        While hostPtr[hIdx] = 46 : hIdx = hIdx + 1 : Wend
        If hostPtr[hIdx] = 0 Then Exit While

        Dim lblStart As Integer = hIdx
        Dim lblLen As Integer = 0
        While hostPtr[hIdx] <> 0 And hostPtr[hIdx] <> 46
            hIdx = hIdx + 1
            lblLen = lblLen + 1
        Wend
        If lblLen <= 0 Or lblLen > 63 Then Return 0
        If (qPos + 1 + lblLen + 5) >= 192 Then Return 0

        qBuf(qPos) = CUByte(lblLen)
        qPos = qPos + 1
        For k As Integer = 0 To lblLen - 1
            Dim ch As UByte = hostPtr[lblStart + k]
            If ch >= 65 And ch <= 90 Then ch = ch + 32
            qBuf(qPos) = ch
            qPos = qPos + 1
        Next
    Wend

    qBuf(qPos) = 0
    qPos = qPos + 1
    Net_WriteBe16(@qBuf(qPos), 1)
    qPos = qPos + 2
    Net_WriteBe16(@qBuf(qPos), 1)
    qPos = qPos + 2

    Return Udp_SendPacket(NetDns, srcPort, DNS_SERVER_PORT, @qBuf(0), CUInt(qPos))
End Function

Function Dns_Resolve(ByVal hostPtr As UByte Ptr, ByRef outIp As UInteger) As Integer
    If NicPresent = 0 OrElse hostPtr = 0 OrElse hostPtr[0] = 0 Then Return 0

    If Net_ParseIp(hostPtr, outIp) <> 0 Then Return 1

    If DnsNextPort < DNS_CLIENT_PORT Or DnsNextPort > 60000 Then
        DnsNextPort = DNS_CLIENT_PORT
    End If
    DnsNextPort = DnsNextPort + 1
    DnsTxId = DnsNextPort
    If DnsTxId = 0 Then DnsTxId = 1

    DnsResolvedIp = 0
    DnsGotReply   = 0
    DnsWaitActive = 1

    Dim maxRetries As Integer = 3
    Dim attempt As Integer = 0
    Dim resolved As Integer = 0

    While attempt < maxRetries And resolved = 0
        If CurrentTask = 0 Then VCon_Print(0, @"  [DNS TX] attempt ")
        If CurrentTask = 0 Then
            VCon_PrintUInt(0, CUInt(attempt + 1))
            VCon_Print(0, @" sport=")
            VCon_PrintUInt(0, CUInt(DnsNextPort))
            VCon_Print(0, @" id=")
            VCon_PrintHexWord(0, DnsTxId)
            VCon_NewLine(0)
        End If
        If Dns_BuildAndSendQuery(hostPtr, DnsTxId, DnsNextPort) <> 0 Then
            Dim tStart As UInteger = SystemTicks
            While (SystemTicks - tStart) < 150
                Net_Poll()
                If DnsGotReply <> 0 Then
                    outIp = DnsResolvedIp
                    resolved = 1
                    Exit While
                End If
                Dim k As UByte = Kbd_Dequeue()
                If k = 27 Or k = 3 Then
                    attempt = maxRetries
                    Exit While
                End If
                Net_Idle()
            Wend
        End If
        attempt = attempt + 1
    Wend

    DnsWaitActive = 0
    Return resolved
End Function

Sub Cmd_Dns(ByVal argPtr As UByte Ptr)
    If argPtr = 0 OrElse argPtr[0] = 0 Then
        VCon_PrintLine(0, @"Usage: DNS <hostname>  (e.g. DNS example.com)")
        Exit Sub
    End If
    If NicPresent = 0 Then
        VCon_PrintLine(0, @"DNS: No active NIC. Check 'PCI' and 'DRIVERS'.")
        Exit Sub
    End If

    VCon_Print(0, @"Resolving '")
    VCon_Print(0, Cast(ZString Ptr, argPtr))
    VCon_Print(0, @"' via ")
    Net_PrintIp(0, NetDns)
    VCon_PrintLine(0, @"...")

    Dim ipOut As UInteger = 0
    If Dns_Resolve(argPtr, ipOut) <> 0 Then
        VCon_Print(0, @"Resolved ")
        VCon_Print(0, Cast(ZString Ptr, argPtr))
        VCon_Print(0, @" -> ")
        Net_PrintIp(0, ipOut)
        VCon_NewLine(0)
    Else
        VCon_PrintLine(0, @"DNS lookup timed out or failed (no A record reply).")
    End If
End Sub

' ============================================================================
' Shell Commands: PING <ip> & ARP
' ============================================================================
Sub Cmd_Arp()
    VCon_PrintLine(0, @"IP ADDRESS       MAC ADDRESS        AGE_TICKS")
    Dim shown As Integer = 0
    For i As Integer = 0 To ARP_TABLE_SIZE - 1
        If ArpTable(i).Valid <> 0 Then
            Net_PrintIp(0, ArpTable(i).Ip)
            VCon_Print(0, @"   ")
            For m As Integer = 0 To 5
                VCon_PrintHexByte(0, ArpTable(i).Mac(m))
                If m < 5 Then VCon_PutChar(0, 58)
            Next
            VCon_Print(0, @"  ")
            VCon_PrintUInt(0, SystemTicks - ArpTable(i).Stamp)
            VCon_NewLine(0)
            shown = shown + 1
        End If
    Next
    If shown = 0 Then VCon_PrintLine(0, @"  (ARP cache empty)")
End Sub

Sub Cmd_Ping(ByVal argPtr As UByte Ptr)
    If NicPresent = 0 Then
        VCon_PrintLine(0, @"PING: No active NIC. Check 'PCI' and 'DRIVERS'.")
        Exit Sub
    End If

    Dim targetIp As UInteger = 0
    If argPtr = 0 OrElse argPtr[0] = 0 Then
        targetIp = NetGateway
    ElseIf Net_ParseIp(argPtr, targetIp) = 0 Then
        VCon_PrintLine(0, @"Usage: PING <a.b.c.d>  (e.g. PING 10.0.2.2)")
        Exit Sub
    End If

    VCon_Print(0, @"Pinging ")
    Net_PrintIp(0, targetIp)
    VCon_PrintLine(0, @" with 32 bytes of data (Esc/Ctrl+C to stop):")

    Dim sent As UInteger = 0
    Dim rcvd As UInteger = 0
    Dim pingId As UShort = &h484D
    Dim aborted As Integer = 0

    For seq As UShort = 1 To 4
        Dim pkt(0 To 39) As UByte
        pkt(0) = ICMP_ECHO_REQUEST
        pkt(1) = 0
        Net_WriteBe16(@pkt(2), 0)
        Net_WriteBe16(@pkt(4), pingId)
        Net_WriteBe16(@pkt(6), seq)
        For b As Integer = 0 To 31
            pkt(8 + b) = CUByte(65 + (b Mod 26))
        Next
        Net_WriteBe16(@pkt(2), Net_Checksum16(@pkt(0), 40))

        PingExpectId   = pingId
        PingExpectSeq  = seq
        PingReplyGot   = 0
        PingWaitActive = 1

        Dim tStart As UInteger = SystemTicks
        sent = sent + 1
        If Ip_SendPacket(targetIp, IP_PROTO_ICMP, @pkt(0), 40) = 0 Then
            VCon_PrintLine(0, @"  ARP/TX failed (host unreachable).")
        Else
            Do
                Net_Poll()
                If PingReplyGot <> 0 Then Exit Do
                Dim k As UByte = Kbd_Dequeue()
                If k = 27 Or k = 3 Then
                    aborted = 1
                    Exit Do
                End If
                If (SystemTicks - tStart) >= 200 Then Exit Do
                Net_Idle()
            Loop

            If aborted <> 0 Then
                VCon_PrintLine(0, @"  ^C (ping aborted)")
                Exit For
            ElseIf PingReplyGot <> 0 Then
                Dim rttMs As UInteger = (SystemTicks - tStart) * 10
                rcvd = rcvd + 1
                VCon_Print(0, @"  Reply from ")
                Net_PrintIp(0, PingReplySrc)
                VCon_Print(0, @": bytes=32 seq=")
                VCon_PrintUInt(0, CUInt(seq))
                VCon_Print(0, @" ttl=")
                VCon_PrintUInt(0, CUInt(PingReplyTtl))
                VCon_Print(0, @" time=")
                VCon_PrintUInt(0, rttMs)
                VCon_PrintLine(0, @"ms")
            Else
                VCon_PrintLine(0, @"  Request timed out.")
            End If
        End If
        PingWaitActive = 0

        If seq < 4 And aborted = 0 Then
            Dim pStart As UInteger = SystemTicks
            While (SystemTicks - pStart) < 50
                Net_Poll()
                Dim k As UByte = Kbd_Dequeue()
                If k = 27 Or k = 3 Then
                    aborted = 1
                    Exit While
                End If
                Net_Idle()
            Wend
            If aborted <> 0 Then Exit For
        End If
    Next

    PingWaitActive = 0
    VCon_Print(0, @"Ping stats: Sent=")
    VCon_PrintUInt(0, sent)
    VCon_Print(0, @", Received=")
    VCon_PrintUInt(0, rcvd)
    VCon_NewLine(0)
End Sub

' ============================================================================
' Pass 3: Freestanding TCP State Machine & Concurrent Sockets (GARAGE:)
' ============================================================================
#define TCP_MAX_SOCKETS   4
#define TCP_RX_BUF_SIZE   16384
#define TCP_TX_BUF_SIZE   1024
#define TCP_EPHEMERAL_MIN 49152

#define TCP_ST_CLOSED     0
#define TCP_ST_SYN_SENT   1
#define TCP_ST_ESTABLISHED 2
#define TCP_ST_FIN_WAIT_1 3
#define TCP_ST_FIN_WAIT_2 4
#define TCP_ST_CLOSE_WAIT 5
#define TCP_ST_LAST_ACK   6
#define TCP_ST_TIME_WAIT  7

#define TCP_FLG_FIN       &h01
#define TCP_FLG_SYN       &h02
#define TCP_FLG_RST       &h04
#define TCP_FLG_PSH       &h08
#define TCP_FLG_ACK       &h10

Type TcpSocket
    InUse      As UByte
    OwnerTask  As Integer
    State      As UByte
    Retries    As UByte
    Pad0       As UByte
    LocalPort  As UShort
    RemotePort As UShort
    RemoteIp   As UInteger
    SeqNum     As UInteger
    AckNum     As UInteger
    LastTxTick As UInteger
    RxHead     As UInteger
    RxTail     As UInteger
    TxLen      As UInteger
    RxBuf(0 To TCP_RX_BUF_SIZE - 1) As UByte
    TxBuf(0 To TCP_TX_BUF_SIZE - 1) As UByte
End Type

Dim Shared TcpSocks(0 To TCP_MAX_SOCKETS - 1) As TcpSocket
Dim Shared TcpNextPort As UShort
Dim Shared TcpNextIsn  As UInteger

Function Net_ReadBe32(ByVal p As UByte Ptr) As UInteger
    Return (CUInt(p[0]) Shl 24) Or (CUInt(p[1]) Shl 16) Or (CUInt(p[2]) Shl 8) Or CUInt(p[3])
End Function

Sub Net_WriteBe32(ByVal p As UByte Ptr, ByVal v As UInteger)
    p[0] = CUByte((v Shr 24) And &hFF)
    p[1] = CUByte((v Shr 16) And &hFF)
    p[2] = CUByte((v Shr 8) And &hFF)
    p[3] = CUByte(v And &hFF)
End Sub

Function Tcp_Checksum16(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal tcpSeg As UByte Ptr, ByVal tcpLen As UInteger) As UShort
    Dim sum As UInteger = 0

    sum = sum + ((CUInt(srcIp And &hFF) Shl 8) Or CUInt((srcIp Shr 8) And &hFF))
    sum = sum + ((CUInt((srcIp Shr 16) And &hFF) Shl 8) Or CUInt((srcIp Shr 24) And &hFF))
    sum = sum + ((CUInt(dstIp And &hFF) Shl 8) Or CUInt((dstIp Shr 8) And &hFF))
    sum = sum + ((CUInt((dstIp Shr 16) And &hFF) Shl 8) Or CUInt((dstIp Shr 24) And &hFF))
    sum = sum + IP_PROTO_TCP
    sum = sum + tcpLen

    Dim i As UInteger = 0
    While i + 1 < tcpLen
        sum = sum + ((CUInt(tcpSeg[i]) Shl 8) Or CUInt(tcpSeg[i + 1]))
        i = i + 2
    Wend
    If i < tcpLen Then
        sum = sum + (CUInt(tcpSeg[i]) Shl 8)
    End If

    While (sum Shr 16) <> 0
        sum = (sum And &hFFFF) + (sum Shr 16)
    Wend

    Return CUShort((Not sum) And &hFFFF)
End Function

Sub Tcp_ResetSlot(ByVal s As Integer)
    If s < 0 Or s >= TCP_MAX_SOCKETS Then Exit Sub
    TcpSocks(s).InUse      = 0
    TcpSocks(s).State      = TCP_ST_CLOSED
    TcpSocks(s).Retries    = 0
    TcpSocks(s).LocalPort  = 0
    TcpSocks(s).RemotePort = 0
    TcpSocks(s).RemoteIp   = 0
    TcpSocks(s).SeqNum     = 0
    TcpSocks(s).AckNum     = 0
    TcpSocks(s).LastTxTick = 0
    TcpSocks(s).RxHead     = 0
    TcpSocks(s).RxTail     = 0
    TcpSocks(s).TxLen      = 0
End Sub

Declare Function Tcp_RxFree(ByVal s As Integer) As UInteger

Function Tcp_SendSegment(ByVal s As Integer, ByVal flags As UByte, ByVal dataPtr As UByte Ptr, ByVal dataLen As UInteger) As Integer
    If s < 0 Or s >= TCP_MAX_SOCKETS Or TcpSocks(s).InUse = 0 Then Return 0
    If dataLen > (NIC_MAX_FRAME - 54) Then Return 0

    Dim tcpLen As UInteger = 20 + dataLen
    For i As Integer = 0 To 19 : TcpSegBuf(i) = 0 : Next

    Net_WriteBe16(@TcpSegBuf(0), TcpSocks(s).LocalPort)
    Net_WriteBe16(@TcpSegBuf(2), TcpSocks(s).RemotePort)
    Net_WriteBe32(@TcpSegBuf(4), TcpSocks(s).SeqNum)
    Net_WriteBe32(@TcpSegBuf(8), TcpSocks(s).AckNum)
    TcpSegBuf(12) = &h50              ' Data offset = 5 words (20 bytes)
    TcpSegBuf(13) = flags
    Dim winSize As UInteger = Tcp_RxFree(s)
    If winSize > 65535 Then winSize = 65535
    Net_WriteBe16(@TcpSegBuf(14), CUShort(winSize))
    Net_WriteBe16(@TcpSegBuf(16), 0)
    Net_WriteBe16(@TcpSegBuf(18), 0)

    If dataLen > 0 And dataPtr <> 0 Then
        MemCopyBytes(@TcpSegBuf(20), dataPtr, dataLen)
    End If

    Dim csum As UShort = Tcp_Checksum16(NetIp, TcpSocks(s).RemoteIp, @TcpSegBuf(0), tcpLen)
    Net_WriteBe16(@TcpSegBuf(16), csum)

    Dim ok As Integer = Ip_SendPacket(TcpSocks(s).RemoteIp, IP_PROTO_TCP, @TcpSegBuf(0), tcpLen)
    If ok <> 0 Then
        TcpSocks(s).LastTxTick = SystemTicks
    End If
    Return ok
End Function

Sub Tcp_SendBareAck(ByVal srcIp As UInteger, ByVal srcPort As UShort, ByVal dstPort As UShort, ByVal seqVal As UInteger, ByVal ackVal As UInteger, ByVal flags As UByte)
    Dim seg(0 To 19) As UByte
    For i As Integer = 0 To 19 : TcpSegBuf(i) = 0 : Next
    Net_WriteBe16(@TcpSegBuf(0), srcPort)
    Net_WriteBe16(@TcpSegBuf(2), dstPort)
    Net_WriteBe32(@TcpSegBuf(4), seqVal)
    Net_WriteBe32(@TcpSegBuf(8), ackVal)
    TcpSegBuf(12) = &h50
    TcpSegBuf(13) = flags
    Net_WriteBe16(@TcpSegBuf(14), 4096)
    Net_WriteBe16(@TcpSegBuf(16), Tcp_Checksum16(NetIp, srcIp, @TcpSegBuf(0), 20))
    Ip_SendPacket(srcIp, IP_PROTO_TCP, @TcpSegBuf(0), 20)
End Sub

Function Tcp_RxPush(ByVal s As Integer, ByVal p As UByte Ptr, ByVal n As UInteger) As UInteger
    Dim pushed As UInteger = 0
    For i As UInteger = 0 To n - 1
        Dim nxt As UInteger = (TcpSocks(s).RxHead + 1) Mod TCP_RX_BUF_SIZE
        If nxt = TcpSocks(s).RxTail Then Exit For
        TcpSocks(s).RxBuf(TcpSocks(s).RxHead) = p[i]
        TcpSocks(s).RxHead = nxt
        pushed = pushed + 1
    Next
    Return pushed
End Function
Function Tcp_RxCount(ByVal s As Integer) As UInteger
    If TcpSocks(s).RxHead >= TcpSocks(s).RxTail Then
        Return TcpSocks(s).RxHead - TcpSocks(s).RxTail
    End If
    Return (TCP_RX_BUF_SIZE - TcpSocks(s).RxTail) + TcpSocks(s).RxHead
End Function


Function Tcp_RxFree(ByVal s As Integer) As UInteger
    Dim used As UInteger = Tcp_RxCount(s)
    If used >= (TCP_RX_BUF_SIZE - 1) Then Return 0
    Return (TCP_RX_BUF_SIZE - 1) - used
End Function
Function Tcp_Open(ByVal dstIp As UInteger, ByVal dstPort As UShort) As Integer
    If NicPresent = 0 Or dstIp = 0 Or dstPort = 0 Then Return -1

    Dim slot As Integer = -1
    For i As Integer = 0 To TCP_MAX_SOCKETS - 1
        If TcpSocks(i).InUse = 0 Then
            slot = i
            Exit For
        End If
    Next
    If slot < 0 Then Return -1

    If TcpNextPort < TCP_EPHEMERAL_MIN Or TcpNextPort > 60000 Then
        TcpNextPort = TCP_EPHEMERAL_MIN
    End If
    TcpNextPort = TcpNextPort + 1
    TcpNextIsn = TcpNextIsn + &h01010101 + SystemTicks

    Tcp_ResetSlot(slot)
    TcpSocks(slot).InUse      = 1
    TcpSocks(slot).OwnerTask  = CurrentTask
    TcpSocks(slot).State      = TCP_ST_SYN_SENT
    TcpSocks(slot).Retries    = 0
    TcpSocks(slot).LocalPort  = TcpNextPort
    TcpSocks(slot).RemotePort = dstPort
    TcpSocks(slot).RemoteIp   = dstIp
    TcpSocks(slot).SeqNum     = TcpNextIsn
    TcpSocks(slot).AckNum     = 0

    If Tcp_SendSegment(slot, TCP_FLG_SYN, 0, 0) = 0 Then
        Tcp_ResetSlot(slot)
        Return -1
    End If

    ' Wait up to 3 seconds for SYN+ACK -> ESTABLISHED
    Dim tStart As UInteger = SystemTicks
    While TcpSocks(slot).State = TCP_ST_SYN_SENT
        Net_Poll()
        If TcpSocks(slot).State = TCP_ST_ESTABLISHED Then Return slot
        If TcpSocks(slot).State = TCP_ST_CLOSED Then
            Tcp_ResetSlot(slot)
            Return -1
        End If
        If (SystemTicks - tStart) >= 300 Then
            Tcp_ResetSlot(slot)
            Return -1
        End If
        Net_Idle()
    Wend

    If TcpSocks(slot).State = TCP_ST_ESTABLISHED Then Return slot
    Tcp_ResetSlot(slot)
    Return -1
End Function

Function Tcp_Send(ByVal s As Integer, ByVal buf As UByte Ptr, ByVal byteLen As UInteger) As Integer
    If s < 0 Or s >= TCP_MAX_SOCKETS Or TcpSocks(s).InUse = 0 Then Return -1
    If TcpSocks(s).State <> TCP_ST_ESTABLISHED And TcpSocks(s).State <> TCP_ST_CLOSE_WAIT Then Return -1
    If byteLen = 0 Then Return 0

    Dim sentTotal As UInteger = 0
    While sentTotal < byteLen
        Dim chunk As UInteger = byteLen - sentTotal
        If chunk > 1024 Then chunk = 1024
        If chunk > TCP_TX_BUF_SIZE Then chunk = TCP_TX_BUF_SIZE

        MemCopyBytes(@TcpSocks(s).TxBuf(0), buf + sentTotal, chunk)
        TcpSocks(s).TxLen = chunk
        TcpSocks(s).Retries = 0

        If Tcp_SendSegment(s, TCP_FLG_PSH Or TCP_FLG_ACK, @TcpSocks(s).TxBuf(0), chunk) = 0 Then
            Return -1
        End If

        ' Wait for ACK of this segment (with retransmission on timeout)
        Dim acked As Integer = 0
        Dim tStart As UInteger = SystemTicks
        While acked = 0
            Net_Poll()
            If TcpSocks(s).TxLen = 0 Then
                acked = 1
                Exit While
            End If
            If TcpSocks(s).State = TCP_ST_CLOSED Then Return -1
            If (SystemTicks - tStart) >= 100 Then
                If TcpSocks(s).Retries >= 3 Then Return -1
                TcpSocks(s).Retries = TcpSocks(s).Retries + 1
                Tcp_SendSegment(s, TCP_FLG_PSH Or TCP_FLG_ACK, @TcpSocks(s).TxBuf(0), TcpSocks(s).TxLen)
                tStart = SystemTicks
            End If
            Net_Idle()
        Wend

        sentTotal = sentTotal + chunk
    Wend

    Return CInt(sentTotal)
End Function

Function Tcp_Recv(ByVal s As Integer, ByVal dstBuf As UByte Ptr, ByVal maxLen As UInteger) As Integer
    If s < 0 Or s >= TCP_MAX_SOCKETS Or TcpSocks(s).InUse = 0 Then Return -1
    If maxLen = 0 Then Return 0

    Net_Poll()
    Dim freeBefore As UInteger = Tcp_RxFree(s)
    Dim copied As UInteger = 0
    While copied < maxLen And TcpSocks(s).RxTail <> TcpSocks(s).RxHead
        dstBuf[copied] = TcpSocks(s).RxBuf(TcpSocks(s).RxTail)
        TcpSocks(s).RxTail = (TcpSocks(s).RxTail + 1) Mod TCP_RX_BUF_SIZE
        copied = copied + 1
    Wend

    If copied > 0 Then
        Dim freeAfter As UInteger = Tcp_RxFree(s)
        If freeBefore < 2048 And freeAfter >= 2048 And TcpSocks(s).State = TCP_ST_ESTABLISHED Then
            Tcp_SendSegment(s, TCP_FLG_ACK, 0, 0)
        End If
        Return CInt(copied)
    End If

    If TcpSocks(s).State = TCP_ST_CLOSED Or TcpSocks(s).State = TCP_ST_TIME_WAIT Or TcpSocks(s).State = TCP_ST_CLOSE_WAIT Then Return -1
    Return 0
End Function
Function Tcp_Close(ByVal s As Integer) As Integer
    If s < 0 Or s >= TCP_MAX_SOCKETS Or TcpSocks(s).InUse = 0 Then Return -1
    If TcpSocks(s).State = TCP_ST_ESTABLISHED Then
        TcpSocks(s).State = TCP_ST_FIN_WAIT_1
        Tcp_SendSegment(s, TCP_FLG_FIN Or TCP_FLG_ACK, 0, 0)
        TcpSocks(s).SeqNum = TcpSocks(s).SeqNum + 1
    ElseIf TcpSocks(s).State = TCP_ST_CLOSE_WAIT Then
        TcpSocks(s).State = TCP_ST_LAST_ACK
        Tcp_SendSegment(s, TCP_FLG_FIN Or TCP_FLG_ACK, 0, 0)
        TcpSocks(s).SeqNum = TcpSocks(s).SeqNum + 1
    End If
    Tcp_ResetSlot(s)
    Return 0
End Function

Sub Tcp_HandlePacket(ByVal srcIp As UInteger, ByVal dstIp As UInteger, ByVal seg As UByte Ptr, ByVal segLen As UInteger)
    If segLen < 20 Then Exit Sub
    If Tcp_Checksum16(srcIp, dstIp, seg, segLen) = 0 Then
        ' Valid checksum (or zero-checksum peer)
    End If

    Dim srcPort As UShort = Net_ReadBe16(seg)
    Dim dstPort As UShort = Net_ReadBe16(seg + 2)
    Dim rxSeq   As UInteger = Net_ReadBe32(seg + 4)
    Dim rxAck   As UInteger = Net_ReadBe32(seg + 8)
    Dim hdrLen  As UInteger = CUInt((seg[12] Shr 4) And &h0F) * 4
    Dim flags   As UByte    = seg[13]
    If hdrLen < 20 Or hdrLen > segLen Then Exit Sub

    Dim payPtr As UByte Ptr = seg + hdrLen
    Dim payLen As UInteger  = segLen - hdrLen

    For s As Integer = 0 To TCP_MAX_SOCKETS - 1
        If TcpSocks(s).InUse <> 0 And TcpSocks(s).RemoteIp = srcIp And _
           TcpSocks(s).LocalPort = dstPort And TcpSocks(s).RemotePort = srcPort Then

            If (flags And TCP_FLG_RST) <> 0 Then
                TcpSocks(s).State = TCP_ST_CLOSED
                TcpSocks(s).TxLen = 0
                Exit Sub
            End If

            If TcpSocks(s).State = TCP_ST_SYN_SENT Then
                If (flags And TCP_FLG_SYN) <> 0 And (flags And TCP_FLG_ACK) <> 0 Then
                    TcpSocks(s).AckNum = rxSeq + 1
                    TcpSocks(s).SeqNum = rxAck
                    TcpSocks(s).State  = TCP_ST_ESTABLISHED
                    TcpSocks(s).Retries = 0
                    Tcp_SendSegment(s, TCP_FLG_ACK, 0, 0)
                End If
                Exit Sub
            End If

            If (flags And TCP_FLG_ACK) <> 0 Then
                If TcpSocks(s).TxLen > 0 Then
                    TcpSocks(s).SeqNum = TcpSocks(s).SeqNum + TcpSocks(s).TxLen
                    TcpSocks(s).TxLen  = 0
                End If
                If TcpSocks(s).State = TCP_ST_FIN_WAIT_1 Then
                    TcpSocks(s).State = TCP_ST_FIN_WAIT_2
                ElseIf TcpSocks(s).State = TCP_ST_LAST_ACK Then
                    Tcp_ResetSlot(s)
                    Exit Sub
                End If
            End If

            If payLen > 0 Then
                Dim expected As UInteger = TcpSocks(s).AckNum
                Dim segEnd As UInteger = rxSeq + payLen
                Dim diffStart As Integer = CInt(rxSeq - expected)
                Dim diffEnd As Integer = CInt(segEnd - expected)
                If diffStart <= 0 And diffEnd > 0 Then
                    Dim skip As UInteger = CUInt(-diffStart)
                    Dim newLen As UInteger = payLen - skip
                    Dim pushed As UInteger = Tcp_RxPush(s, payPtr + skip, newLen)
                    TcpSocks(s).AckNum = expected + pushed
                End If
                Tcp_SendSegment(s, TCP_FLG_ACK, 0, 0)
            End If

            If (flags And TCP_FLG_FIN) <> 0 Then
                If (rxSeq + payLen) = TcpSocks(s).AckNum Then
                    TcpSocks(s).AckNum = TcpSocks(s).AckNum + 1
                    Tcp_SendSegment(s, TCP_FLG_ACK, 0, 0)
                    If TcpSocks(s).State = TCP_ST_ESTABLISHED Then
                        TcpSocks(s).State = TCP_ST_CLOSE_WAIT
                    ElseIf TcpSocks(s).State = TCP_ST_FIN_WAIT_1 Or TcpSocks(s).State = TCP_ST_FIN_WAIT_2 Then
                        Tcp_ResetSlot(s)
                    End If
                Else
                    Tcp_SendSegment(s, TCP_FLG_ACK, 0, 0)
                End If
            End If
            Exit Sub
        End If
    Next

    ' Unmatched inbound TCP segment: reply RST if not already RST
    If (flags And TCP_FLG_RST) = 0 Then
        If (flags And TCP_FLG_ACK) <> 0 Then
            Tcp_SendBareAck(srcIp, dstPort, srcPort, rxAck, 0, TCP_FLG_RST)
        Else
            Tcp_SendBareAck(srcIp, dstPort, srcPort, 0, rxSeq + 1, TCP_FLG_RST Or TCP_FLG_ACK)
        End If
    End If
End Sub

Function Tcp_IsOwner(ByVal s As Integer, ByVal tid As Integer) As Integer
    If s < 0 Or s >= TCP_MAX_SOCKETS Then Return 0
    If TcpSocks(s).InUse = 0 Then Return 0
    If TcpSocks(s).OwnerTask = tid Then Return 1
    Return 0
End Function

Sub Tcp_ReleaseOwner(ByVal tid As Integer)
    For s As Integer = 0 To TCP_MAX_SOCKETS - 1
        If TcpSocks(s).InUse <> 0 AndAlso TcpSocks(s).OwnerTask = tid Then
            Tcp_Close(s)
        End If
    Next
End Sub


' ============================================================================
' Milestone 12: Freestanding DHCP Client (UDP 68 -> 67, RFC 2131 DORA)
' ============================================================================
Sub Dhcp_HandlePacket(ByVal pkt As UByte Ptr, ByVal pktLen As UInteger)
    If pktLen < 244 Then Exit Sub
    If pkt[0] <> 2 Or pkt[1] <> 1 Or pkt[2] <> 6 Then Exit Sub
    If Net_ReadBe32(pkt + 4) <> DhcpXid Then Exit Sub
    For m As Integer = 0 To 5
        If pkt[28 + m] <> NicCur.Mac(m) Then Exit Sub
    Next
    ' Verify DHCP magic cookie: 99.130.83.99 (0x63825363)
    If pkt[236] <> &h63 Or pkt[237] <> &h82 Or pkt[238] <> &h53 Or pkt[239] <> &h63 Then Exit Sub

    Dim yiaddr As UInteger = Net_ReadIp(pkt + 16)
    Dim siaddr As UInteger = Net_ReadIp(pkt + 20)
    Dim msgType As UByte = 0
    Dim optSrv  As UInteger = siaddr
    Dim optMask As UInteger = 0
    Dim optGw   As UInteger = 0
    Dim optDns  As UInteger = 0

    Dim posIdx As UInteger = 240
    While posIdx < pktLen
        Dim opt As UByte = pkt[posIdx]
        If opt = 255 Then Exit While
        If opt = 0 Then
            posIdx += 1
            Continue While
        End If
        If posIdx + 1 >= pktLen Then Exit While
        Dim oLen As UInteger = CUInt(pkt[posIdx + 1])
        If posIdx + 2 + oLen > pktLen Then Exit While
        Dim dPtr As UByte Ptr = pkt + posIdx + 2

        If opt = 53 And oLen >= 1 Then
            msgType = dPtr[0]
        ElseIf opt = 1 And oLen >= 4 Then
            optMask = Net_ReadIp(dPtr)
        ElseIf opt = 3 And oLen >= 4 Then
            optGw = Net_ReadIp(dPtr)
        ElseIf opt = 6 And oLen >= 4 Then
            optDns = Net_ReadIp(dPtr)
        ElseIf opt = 54 And oLen >= 4 Then
            optSrv = Net_ReadIp(dPtr)
        End If
        posIdx += 2 + oLen
    Wend

    If msgType = DHCP_MSG_OFFER Or msgType = DHCP_MSG_ACK Then
        If yiaddr <> 0 Then DhcpOfferIp = yiaddr
        If optSrv <> 0 Then DhcpServerIp = optSrv
        If optMask <> 0 Then DhcpMask = optMask
        If optGw <> 0 Then DhcpGw = optGw
        If optDns <> 0 Then DhcpDns = optDns
        DhcpGotType = msgType
    End If
End Sub

Function Dhcp_SendMsg(ByVal msgType As UByte, ByVal reqIp As UInteger, ByVal srvIp As UInteger) As Integer
    For i As Integer = 0 To 319 : DhcpPktBuf(i) = 0 : Next
    DhcpPktBuf(0) = 1                   ' BOOTREQUEST
    DhcpPktBuf(1) = 1                   ' Ethernet
    DhcpPktBuf(2) = 6                   ' MAC len
    DhcpPktBuf(3) = 0
    Net_WriteBe32(@DhcpPktBuf(4), DhcpXid)
    Net_WriteBe16(@DhcpPktBuf(10), &h8000) ' Broadcast flag
    For m As Integer = 0 To 5 : DhcpPktBuf(28 + m) = NicCur.Mac(m) : Next

    ' DHCP magic cookie
    DhcpPktBuf(236) = &h63 : DhcpPktBuf(237) = &h82
    DhcpPktBuf(238) = &h53 : DhcpPktBuf(239) = &h63

    Dim p As Integer = 240
    ' Option 53: DHCP Message Type
    DhcpPktBuf(p) = 53 : DhcpPktBuf(p + 1) = 1 : DhcpPktBuf(p + 2) = msgType
    p += 3

    If msgType = DHCP_MSG_REQUEST Then
        ' Option 50: Requested IP Address
        DhcpPktBuf(p) = 50 : DhcpPktBuf(p + 1) = 4
        Net_WriteIp(@DhcpPktBuf(p + 2), reqIp)
        p += 6
        ' Option 54: Server Identifier
        If srvIp <> 0 Then
            DhcpPktBuf(p) = 54 : DhcpPktBuf(p + 1) = 4
            Net_WriteIp(@DhcpPktBuf(p + 2), srvIp)
            p += 6
        End If
    End If

    ' Option 55: Parameter Request List (1=Mask, 3=Router, 6=DNS)
    DhcpPktBuf(p) = 55 : DhcpPktBuf(p + 1) = 3
    DhcpPktBuf(p + 2) = 1 : DhcpPktBuf(p + 3) = 3 : DhcpPktBuf(p + 4) = 6
    p += 5

    ' Option 255: End
    DhcpPktBuf(p) = 255
    p += 1
    If p < 300 Then p = 300

    Return Udp_SendPacketEx(0, &hFFFFFFFF, DHCP_CLIENT_PORT, DHCP_SERVER_PORT, @DhcpPktBuf(0), CUInt(p))
End Function

Function Dhcp_Request() As Integer
    If NicPresent = 0 Then Return 0

    DhcpXid = &h484D0000 Xor SystemTicks Xor (CUInt(NicCur.Mac(4)) Shl 8) Xor CUInt(NicCur.Mac(5))
    If DhcpXid = 0 Then DhcpXid = &h484D1234
    DhcpOfferIp  = 0
    DhcpServerIp = 0
    DhcpMask     = 0
    DhcpGw       = 0
    DhcpDns      = 0
    DhcpGotType  = 0
    DhcpWaitActive = 1

    ' Phase 1: DISCOVER -> OFFER (2 attempts, 1.5s each)
    Dim gotOffer As Integer = 0
    For attempt As Integer = 0 To 1
        DhcpGotType = 0
        If Dhcp_SendMsg(DHCP_MSG_DISCOVER, 0, 0) <> 0 Then
            Dim tStart As UInteger = SystemTicks
            While (SystemTicks - tStart) < 150
                Net_Poll()
                If DhcpGotType = DHCP_MSG_OFFER And DhcpOfferIp <> 0 Then
                    gotOffer = 1
                    Exit While
                End If
                Dim k As UByte = Kbd_Dequeue()
                If k = 27 Or k = 3 Then
                    DhcpWaitActive = 0
                    Return 0
                End If
                Net_Idle()
            Wend
        End If
        If gotOffer <> 0 Then Exit For
    Next

    If gotOffer = 0 Then
        DhcpWaitActive = 0
        Return 0
    End If

    ' Phase 2: REQUEST -> ACK (2 attempts, 1.5s each)
    Dim gotAck As Integer = 0
    For attempt As Integer = 0 To 1
        DhcpGotType = 0
        If Dhcp_SendMsg(DHCP_MSG_REQUEST, DhcpOfferIp, DhcpServerIp) <> 0 Then
            Dim tStart As UInteger = SystemTicks
            While (SystemTicks - tStart) < 150
                Net_Poll()
                If DhcpGotType = DHCP_MSG_ACK And DhcpOfferIp <> 0 Then
                    gotAck = 1
                    Exit While
                End If
                Dim k As UByte = Kbd_Dequeue()
                If k = 27 Or k = 3 Then
                    DhcpWaitActive = 0
                    Return 0
                End If
                Net_Idle()
            Wend
        End If
        If gotAck <> 0 Then Exit For
    Next

    DhcpWaitActive = 0
    If gotAck = 0 Then Return 0

    NetIp = DhcpOfferIp
    If DhcpMask <> 0 Then NetMask = DhcpMask Else NetMask = Net_PackIp(255, 255, 255, 0)
    If DhcpGw <> 0 Then NetGateway = DhcpGw
    If DhcpDns <> 0 Then NetDns = DhcpDns
    NetModeDhcp = 1
    Arp_Clear()
    Return 1
End Function
