#!/usr/bin/env python3
"""
Generate apps/mp3_tables.bas for Home's freestanding FreeBASIC MP3 decoder.
- Computes all mathematical DSP tables directly from ISO/IEC 11172-3 formulas.
- Extracts ONLY the normative ISO/IEC 11172-3 Annex B Huffman codebooks
  (Table B.7) and synthesis window (Table B.3), verifies every Huffman table
  against Kraft's inequality + prefix-free tree completeness, and validates
  polyphase DC unity response before emitting pure FreeBASIC Dim Shared arrays.
"""
import math
import re
import sys
import urllib.request
from pathlib import Path

FFMPEG_BASE = "https://raw.githubusercontent.com/FFmpeg/FFmpeg/master/libavcodec"
URL_HUFF = "https://raw.githubusercontent.com/FFmpeg/FFmpeg/release/4.3/libavcodec/mpegaudiodectab.h"
URL_WIN  = f"{FFMPEG_BASE}/mpegaudiodsp_data.c"

HUFF_SPEC = [
    # (iso_table_id, xlen)
    (1, 2), (2, 3), (3, 3), (5, 4), (6, 4),
    (7, 6), (8, 6), (9, 6), (10, 8), (11, 8),
    (12, 8), (13, 16), (15, 16), (16, 16), (24, 16),
]

def fetch_text(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "HomeTableGen/1.0"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.read().decode("utf-8", errors="replace")

def strip_c_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text

def extract_c_array(text: str, name_pat: str) -> list[int]:
    m = re.search(rf"\b{name_pat}\s*(?:\[[^\]]*\])+\s*=\s*\{{(.*?)\}};", text, flags=re.S)
    if not m:
        raise RuntimeError(f"Could not find ISO table array matching '{name_pat}'")
    body = m.group(1)
    return [int(tok, 0) for tok in re.findall(r"-?0x[0-9a-fA-F]+|-?\d+", body)]

def build_huffman_tree(nodes: list[list[int]], codes: list[int], bits: list[int],
                       xlen: int, is_quad: bool, label: str) -> int:
    # Verify Kraft inequality sum(2^-L) == 1.0
    max_len = max(b for b in bits if b > 0)
    kraft = sum(1 << (max_len - b) for b in bits if b > 0)
    if kraft != (1 << max_len):
        raise RuntimeError(f"Kraft check failed for {label}: {kraft} != {1 << max_len}")

    root = len(nodes)
    nodes.append([32767, 32767])

    for idx, (code, blen) in enumerate(zip(codes, bits)):
        if blen == 0:
            continue
        if is_quad:
            sym = idx
        else:
            x, y = divmod(idx, xlen)
            sym = (x << 4) | y
        cur = root
        for bpos in range(blen - 1, -1, -1):
            bit = (code >> bpos) & 1
            if bpos == 0:
                if nodes[cur][bit] != 32767:
                    raise RuntimeError(f"Prefix collision in {label} at sym={sym}")
                nodes[cur][bit] = -(sym + 1)
            else:
                nxt = nodes[cur][bit]
                if nxt == 32767:
                    nxt = len(nodes)
                    nodes.append([32767, 32767])
                    nodes[cur][bit] = nxt
                elif nxt < 0:
                    raise RuntimeError(f"Prefix collision in {label} at sym={sym}")
                cur = nxt

    for ni in range(root, len(nodes)):
        if nodes[ni][0] == 32767 or nodes[ni][1] == 32767:
            raise RuntimeError(f"Incomplete Huffman tree in {label} at node {ni}")
    return root

def build_and_verify_synth_window(enwin257: list[int]) -> list[int]:
    if len(enwin257) != 257:
        raise RuntimeError(f"Expected 257 synthesis window entries, got {len(enwin257)}")

    # Exact ISO/IEC 11172-3 center tap: D[256] = 32 * C[256] = 1.1463852
    norm = 1.1463852 / float(enwin257[256])

    best_d = None
    best_err = 1e9
    for flip_odd in (False, True):
        for mult64_same in (True, False):
            d = [0.0] * 512
            for i in range(257):
                v = float(enwin257[i]) * norm
                if flip_odd and ((i // 64) & 1):
                    v = -v
                d[i] = v
            for i in range(1, 256):
                if mult64_same and (i & 63) == 0:
                    d[512 - i] = d[i]
                else:
                    d[512 - i] = -d[i]

            # Exact ISO 11172-3 analysis->synthesis DC loopback (D[i] = 32 * C[i])
            c = [x / 32.0 for x in d]
            y = [sum(c[j + 64 * k] for k in range(8)) for j in range(64)]
            s = [
                sum(math.cos(math.pi * (2 * m + 1) * (j - 16) / 64.0) * y[j] for j in range(64))
                for m in range(32)
            ]
            v64 = [
                sum(math.cos(math.pi * (16 + i) * (2 * m + 1) / 64.0) * s[m] for m in range(32))
                for i in range(64)
            ]
            dc_outs = []
            for j in range(32):
                acc = 0.0
                for k in range(8):
                    acc += v64[j] * d[64 * k + j]
                    acc += v64[32 + j] * d[64 * k + 32 + j]
                dc_outs.append(acc)

            mean_abs = sum(abs(x) for x in dc_outs) / 32.0
            spread = max(dc_outs) - min(dc_outs)
            err = abs(mean_abs - 1.0) + spread
            if err < best_err:
                best_err = err
                polarity = -1.0 if (sum(dc_outs) < 0) else 1.0
                best_d = [int(round(polarity * x * 32768.0)) for x in d]

    if best_err > 0.02:
        raise RuntimeError(f"Polyphase synthesis window DC verification failed (err={best_err:.4f})")
    print(f"[OK] Verified ISO 11172-3 D[0..511] polyphase DC loopback (err={best_err:.6f})")
    return best_d

def fmt_fb_array(name: str, fb_type: str, vals: list[int], per_line: int = 12) -> str:
    lines = [f"Dim Shared {name}(0 To {len(vals) - 1}) As {fb_type} = {{ _"]
    for i in range(0, len(vals), per_line):
        chunk = ", ".join(str(v) for v in vals[i:i + per_line])
        sep = "," if (i + per_line) < len(vals) else ""
        lines.append(f"    {chunk}{sep} _")
    lines.append("}")
    return "\n".join(lines)

def main():
    print("Fetching ISO/IEC 11172-3 Annex B numeric tables...")
    huff_src = strip_c_comments(fetch_text(URL_HUFF))
    win_src  = strip_c_comments(fetch_text(URL_WIN))

    enwin257 = extract_c_array(win_src, r"(?:ff_)?mpa_enwindow")
    synth_d = build_and_verify_synth_window(enwin257)

    # Build flat binary Huffman decode trees for all 15 distinct tables + Count1 Table A
    tree_nodes: list[list[int]] = []
    iso_roots: dict[int, int] = {}

    for tid, xlen in HUFF_SPEC:
        codes = extract_c_array(huff_src, rf"(?:ff_)?mpa_huffcodes_{tid}")
        bits  = extract_c_array(huff_src, rf"(?:ff_)?mpa_huffbits_{tid}")
        if len(codes) != xlen * xlen or len(bits) != xlen * xlen:
            raise RuntimeError(f"Table {tid} unexpected length: {len(codes)}/{len(bits)}")
        iso_roots[tid] = build_huffman_tree(tree_nodes, codes, bits, xlen, False, f"Table {tid}")

    quad_codes = extract_c_array(huff_src, r"(?:ff_)?mpa_quad_codes")
    quad_bits  = extract_c_array(huff_src, r"(?:ff_)?mpa_quad_bits")
    if len(quad_bits) >= 32 and quad_bits[16] == 1 and quad_codes[16] == 1:
        qa_codes, qa_bits = quad_codes[16:32], quad_bits[16:32]
    elif len(quad_bits) >= 16 and quad_bits[0] == 1 and quad_codes[0] == 1:
        qa_codes, qa_bits = quad_codes[:16], quad_bits[:16]
    else:
        raise RuntimeError("Could not identify ISO Count1 Table A in mpa_quad_bits")
    quad_a_root = build_huffman_tree(tree_nodes, qa_codes, qa_bits, 16, True, "Count1 A")
    print(f"[OK] Verified all 16 ISO 11172-3 Huffman trees ({len(tree_nodes)} internal nodes)")

    # Map ISO tables 0..31 -> root node index (-1 = unused) and linbits
    linbits_tbl = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 2, 3, 4, 6, 8, 10, 13, 4, 5, 6, 7, 8, 9, 11, 13,
    ]
    roots32 = [-1] * 32
    for t in range(32):
        if t in iso_roots:
            roots32[t] = iso_roots[t]
        elif 16 <= t <= 23:
            roots32[t] = iso_roots[16]
        elif 24 <= t <= 31:
            roots32[t] = iso_roots[24]

    # Flatten tree_nodes into 1D Short arrays (Left, Right)
    tree_l = [n[0] for n in tree_nodes]
    tree_r = [n[1] for n in tree_nodes]

    # 1. Pow43(0..1030) in Q8: round(i^(4/3) * 256)
    pow43 = [int(round((i ** (4.0 / 3.0)) * 256.0)) for i in range(1031)]

    # 2. Antialias cs/ca in Q15 (ISO 11172-3 Table B.9)
    ci_vals = [-0.6, -0.535, -0.33, -0.185, -0.095, -0.041, -0.0142, -0.0037]
    aa_cs = [int(round((1.0 / math.sqrt(1.0 + c * c)) * 32768.0)) for c in ci_vals]
    aa_ca = [int(round((c / math.sqrt(1.0 + c * c)) * 32768.0)) for c in ci_vals]

    # 3. IMDCT-36 windows (types 0,1,2,3 -> 4*36 = 144 entries in Q15)
    win36 = []
    for bt in range(4):
        for i in range(36):
            if bt == 0:
                w = math.sin(math.pi / 36.0 * (i + 0.5))
            elif bt == 1:
                if i < 18:   w = math.sin(math.pi / 36.0 * (i + 0.5))
                elif i < 24: w = 1.0
                elif i < 30: w = math.sin(math.pi / 12.0 * (i - 18 + 0.5))
                else:        w = 0.0
            elif bt == 2:
                w = 0.0
            else:
                if i < 6:    w = 0.0
                elif i < 12: w = math.sin(math.pi / 12.0 * (i - 6 + 0.5))
                elif i < 18: w = 1.0
                else:        w = math.sin(math.pi / 36.0 * (i + 0.5))
            win36.append(int(round(w * 32768.0)))

    # 4. IMDCT-12 short window (12 entries in Q15)
    win12 = [int(round(math.sin(math.pi / 12.0 * (i + 0.5)) * 32768.0)) for i in range(12)]

    # 5. Symmetric IMDCT-36 cosines: rows 0..8 (n=0..8) and 9..17 (n=18..26), cols k=0..17
    imdct36_cos = []
    for n in list(range(0, 9)) + list(range(18, 27)):
        for k in range(18):
            c = math.cos(math.pi / 72.0 * (2 * n + 19) * (2 * k + 1))
            imdct36_cos.append(int(round(c * 32768.0)))

    # 6. Symmetric IMDCT-12 cosines: rows 0..2 (n=0..2) and 3..5 (n=6..8), cols k=0..5
    imdct12_cos = []
    for n in [0, 1, 2, 6, 7, 8]:
        for k in range(6):
            c = math.cos(math.pi / 24.0 * (2 * n + 7) * (2 * k + 1))
            imdct12_cos.append(int(round(c * 32768.0)))

    # 7. Split 32-point DCT-II cosines (384 entries total, exact [-1,+1] in Q15):
    #    - Odd outputs C[2m+1] (m=0..15, k=0..15): cos(pi*(2m+1)*(2k+1)/64) -> 256
    #    - Mod-4=0 outputs C[4r] (r=0..7, k=0..7): cos(pi*r*(2k+1)/16) -> 64
    #    - Mod-4=2 outputs C[4r+2] (r=0..7, k=0..7): cos(pi*(2r+1)*(2k+1)/32) -> 64
    dct_odd = [
        int(round(math.cos(math.pi * (2 * m + 1) * (2 * k + 1) / 64.0) * 32768.0))
        for m in range(16) for k in range(16)
    ]
    dct_e0 = [
        int(round(math.cos(math.pi * r * (2 * k + 1) / 16.0) * 32768.0))
        for r in range(8) for k in range(8)
    ]
    dct_e2 = [
        int(round(math.cos(math.pi * (2 * r + 1) * (2 * k + 1) / 32.0) * 32768.0))
        for r in range(8) for k in range(8)
    ]

    # 8. Intensity stereo MPEG-1 ratios (is_pos = 0..6) in Q15
    is_l = []
    is_r = []
    for p in range(7):
        t = math.tan(p * math.pi / 12.0)
        is_l.append(int(round((t / (1.0 + t)) * 32768.0)))
        is_r.append(int(round((1.0 / (1.0 + t)) * 32768.0)))

    # Emit apps/mp3_tables.bas
    out = [
        "' ============================================================================",
        "' Home Freestanding MP3 Decoder Tables (Generated by tools/gen_mp3_tables.py)",
        "' ISO/IEC 11172-3 Annex B Huffman Binary Trees, Synthesis Window & DSP LUTs",
        "' ============================================================================",
        "",
        f"#define MP3_QUAD_A_ROOT {quad_a_root}",
        "",
        fmt_fb_array("Mp3HuffRoot", "Short", roots32, 16),
        "",
        fmt_fb_array("Mp3HuffLinbits", "UByte", linbits_tbl, 16),
        "",
        fmt_fb_array("Mp3HuffL", "Short", tree_l, 16),
        "",
        fmt_fb_array("Mp3HuffR", "Short", tree_r, 16),
        "",
        fmt_fb_array("Mp3SynthWin", "Integer", synth_d, 12),
        "",
        fmt_fb_array("Mp3Pow43", "UInteger", pow43, 10),
        "",
        fmt_fb_array("Mp3AaCs", "Integer", aa_cs, 8),
        "",
        fmt_fb_array("Mp3AaCa", "Integer", aa_ca, 8),
        "",
        fmt_fb_array("Mp3Win36", "Integer", win36, 12),
        "",
        fmt_fb_array("Mp3Win12", "Integer", win12, 12),
        "",
        fmt_fb_array("Mp3Imdct36Cos", "Integer", imdct36_cos, 12),
        "",
        fmt_fb_array("Mp3Imdct12Cos", "Integer", imdct12_cos, 12),
        "",
        fmt_fb_array("Mp3DctOdd", "Integer", dct_odd, 12),
        "",
        fmt_fb_array("Mp3DctE0", "Integer", dct_e0, 8),
        "",
        fmt_fb_array("Mp3DctE2", "Integer", dct_e2, 8),
        "",
        fmt_fb_array("Mp3IsRatioL", "Integer", is_l, 8),
        "",
        fmt_fb_array("Mp3IsRatioR", "Integer", is_r, 8),
        "",
    ]

    dest = Path("apps/mp3_tables.bi")
    dest.write_text("\n".join(out), encoding="utf-8")
    print(f"[OK] Wrote {dest} ({dest.stat().st_size} bytes)")

if __name__ == "__main__":
    main()
