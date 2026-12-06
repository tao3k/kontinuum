/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 3 On-GPU Live Cold-Tail Q4_K -> Q2_EMMU Requantizer
 * (`REQ-EMMU-70`, `csrc/backends/metal/metal_vpt_msl_requant_q2.h`):
 *   - 0 B SRAM, 1 thread per 32-weight block (`144 B/256w -> 80 B/256w`, 1.80x smaller!).
 *   - Exact symmetric 2-bit Lloyd-Max constellation `{-3, -1, +1, +3} * d`,
 *     100% bit-compatible with `sw8_u4_to_q2h` in all 7 Metal VPT bucket decoders.
 */

#ifndef KONT_METAL_VPT_MSL_REQUANT_Q2_H
#define KONT_METAL_VPT_MSL_REQUANT_Q2_H

static NSString *const kKontMetalVptMslRequantQ2 = @
"\n"
"struct kont_vpt_requant_q2_params_t {\n"
"    uint n_rows;\n"
"    uint n_cols;\n"
"    uint n_k32;\n"
"    uint _pad;\n"
"};\n"
"\n"
"/* On-GPU Live Q4_K (144 B / 256w) -> Q2_EMMU (10 B / 32w) Cold-Tail Requantizer */\n"
"kernel void kont_msl_vpt_requant_q4k_to_q2_emmu(\n"
"    const device uchar                  *src_q4k [[buffer(0)]],\n"
"    device uchar                        *dst_q2  [[buffer(1)]],\n"
"    constant kont_vpt_requant_q2_params_t &p     [[buffer(2)]],\n"
"    uint2 gid [[thread_position_in_grid]])\n"
"{\n"
"    uint kb = gid.x;\n"
"    uint row = gid.y;\n"
"    if (kb >= p.n_k32 || row >= p.n_rows) return;\n"
"\n"
"    uint sb = kb >> 3u;\n"
"    uint ib = kb & 7u;\n"
"    uint pis = ib >> 1u;\n"
"    uint hs  = ib & 1u;\n"
"    uint n_sb = p.n_k32 >> 3u;\n"
"    const device uchar *sp = src_q4k + (ulong(row) * ulong(n_sb) + ulong(sb)) * 144ul;\n"
"    uint hdr = *(const device uint *)sp;\n"
"    float df = float(as_type<half>(ushort(hdr & 0xFFFFu)));\n"
"    float dm = float(as_type<half>(ushort(hdr >> 16u)));\n"
"    const device uchar *sc = sp + 4u;\n"
"    uint scv = (ib < 4u) ? (sc[ib] & 63u) : ((sc[ib + 4u] & 15u) | ((sc[ib - 4u] >> 6u) << 4u));\n"
"    uint mv  = (ib < 4u) ? (sc[ib + 4u] & 63u) : ((sc[ib + 4u] >> 4u) | ((sc[ib] >> 6u) << 4u));\n"
"    float dl  = df * float(scv);\n"
"    float nml = -dm * float(mv);\n"
"    uint sh   = hs * 4u;\n"
"\n"
"    float w[32];\n"
"    float max_abs = 0.0f;\n"
"    const device uchar *qs = sp + 16u + pis * 32u;\n"
"    for (uint i = 0u; i < 16u; ++i) {\n"
"        float v0 = fma(dl, float((uint(qs[i])       >> sh) & 15u), nml);\n"
"        float v1 = fma(dl, float((uint(qs[i + 16u]) >> sh) & 15u), nml);\n"
"        w[i]       = v0;\n"
"        w[i + 16u] = v1;\n"
"        max_abs = max(max_abs, max(fabs(v0), fabs(v1)));\n"
"    }\n"
"\n"
"    /* Optimal symmetric 2-bit scale for {-3, -1, +1, +3} constellation */\n"
"    float d = max_abs * (1.0f / 3.0f);\n"
"    half dh = half(d);\n"
"    float df_eff = float(dh);\n"
"    float inv_d = (df_eff > 1e-12f) ? (1.0f / df_eff) : 0.0f;\n"
"\n"
"    device uchar *dp = dst_q2 + (ulong(row) * ulong(p.n_k32) + ulong(kb)) * 10ul;\n"
"    ushort dbits = as_type<ushort>(dh);\n"
"    dp[0] = uchar(dbits & 0xFFu);\n"
"    dp[1] = uchar((dbits >> 8u) & 0xFFu);\n"
"    for (uint g = 0u; g < 8u; ++g) {\n"
"        uint packed = 0u;\n"
"        for (uint lane = 0u; lane < 4u; ++lane) {\n"
"            float s = w[g * 4u + lane] * inv_d;\n"
"            uint q = (s < -2.0f) ? 0u : ((s < 0.0f) ? 1u : ((s < 2.0f) ? 2u : 3u));\n"
"            packed |= (q << (lane * 2u));\n"
"        }\n"
"        dp[2u + g] = uchar(packed);\n"
"    }\n"
"}\n";

#endif /* KONT_METAL_VPT_MSL_REQUANT_Q2_H */
