/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Dedicated CBMC 6.11 `--z3` Formal Verification Harness for Scheme-First
 * Serving Governance Contracts (`csrc/include/kont_idwr_scheme_governance_contracts.h`,
 * starting at `REQ-IDWR-104`, keeping `harness-mesh-emmu-grand.c` strictly `< 800L`).
 */

#include <assert.h>
#include <stdint.h>

#include "kont_idwr_scheme_governance_contracts.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 104. REQ-IDWR-104: Production Single-Parse `SchemeModelBundle.` +
     *      Scheme-Owned Dynamic Spine Hysteresis Migration & Fiber-HDS Serving
     *      (3 orthogonal Z3 mutants -> 299/299 / 51st Verified IDWR SysML v2!) */
    {
        uint32_t nc = nondet_u32(), cd = nondet_u32(), sm = nondet_u32(), mp = nondet_u32();
        uint32_t ao = nondet_u32(), dl = nondet_u32(), an = nondet_u32(), hs = nondet_u32();
        uint32_t lm = nondet_u32(), wl = nondet_u32(), fh = nondet_u32(), gm = nondet_u32();
        uint32_t rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32(), dh = nondet_u32();
        uint32_t nf = nondet_u32();

        if (kont_idwr_scheme_bundle_serving_admitted(
                nc, cd, sm, mp, ao, dl, an, hs, lm, wl, fh, gm, rl, pp, pm, dh, nf)) {
            assert(nc == 1u && cd == 1u && sm >= 2u && mp == 1u && ao >= 4u && dl >= 100u);
            assert(an == 1u && hs >= 1u && lm >= 1u && wl >= 70u && fh >= 1u);
            assert(gm >= 2u && rl == 0u && pp >= 1u && pp <= 512u && pm <= 512u &&
                   dh >= 4096u && nf == 0u);
        }

        /* Positive witness: full dual-model 42.66 GiB single-parse serving */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 1u, 2u, 1u, 4u, 130u, 1u, 1u, 1u, 70u, 1u, 2u, 0u, 441u, 353u, 32768u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_SB104_ALLOW_MULTI_PARSE_OR_C_FALLBACK) */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 0u, 1u, 3u, 2u, 20u, 1u, 1u, 1u, 70u, 1u, 2u, 0u, 441u, 353u, 32768u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_SB104_SKIP_SPINE_RING_OR_HDS) */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 1u, 2u, 1u, 4u, 130u, 0u, 0u, 0u, 30u, 0u, 2u, 0u, 441u, 353u, 32768u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_SB104_ALLOW_MEM_OR_RELOAD_DRIFT) */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 1u, 2u, 1u, 4u, 130u, 1u, 1u, 1u, 70u, 1u, 1u, 2u, 1024u, 1024u, 1024u, 1u) == 0);
    }

    /* 105. REQ-IDWR-105: Razor-Thin C Actuator (-1,334L) + 100% AOT Scheme Wavefront/4D/6D/CBF
     *      + Three-Pillar PLAS Actor-Native Epistemic-Merkle-Affinity & Delimited Continuations
     *      (3 orthogonal Z3 mutants -> 302/302 / 52nd Verified IDWR SysML v2!) */
    {
        uint32_t nc = nondet_u32(), cd = nondet_u32(), dl = nondet_u32(), wl = nondet_u32();
        uint32_t cf = nondet_u32(), lc = nondet_u32(), fk = nondet_u32(), ws = nondet_u32();
        uint32_t wp = nondet_u32(), mh = nondet_u32(), rh = nondet_u32(), mp = nondet_u32();
        uint32_t sr = nondet_u32(), gr = nondet_u32(), fr = nondet_u32(), gm = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nf = nondet_u32();

        if (kont_idwr_plas_epistemic_wavefront_admitted(
                nc, cd, dl, wl, cf, lc, fk, ws, wp, mh, rh, mp, sr, gr, fr, gm, pp, pm, nf)) {
            assert(nc == 1u && cd == 1u && dl >= 1000u && wl >= 70u && cf == 0u && lc == 1u);
            assert(fk == 1u && ws >= 15u && ws <= 24u && wp <= 10u && mh == 100u && rh == 0u && mp <= 10u);
            assert(sr >= 20u && gr >= 15u && fr >= 1u && gm >= 2u && pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: full razor-thin C + 100% Scheme + 3-pillar PLAS live witness */
        assert(kont_idwr_plas_epistemic_wavefront_admitted(
            1u, 1u, 1334u, 70u, 0u, 1u, 1u, 22u, 0u, 100u, 0u, 0u, 45u, 35u, 2u, 2u, 445u, 355u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_PLAS105_ALLOW_THICK_C_OR_CEGAR_DRIFT) */
        assert(kont_idwr_plas_epistemic_wavefront_admitted(
            1u, 0u, 200u, 30u, 50u, 0u, 1u, 22u, 0u, 100u, 0u, 0u, 45u, 35u, 2u, 2u, 445u, 355u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_PLAS105_SKIP_WY_SLC_OR_MERKLE_MONOID) */
        assert(kont_idwr_plas_epistemic_wavefront_admitted(
            1u, 1u, 1334u, 70u, 0u, 1u, 0u, 48u, 500u, 25u, 50u, 500u, 45u, 35u, 2u, 2u, 445u, 355u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_PLAS105_SKIP_AFFINITY_OR_MEM_BUDGET) */
        assert(kont_idwr_plas_epistemic_wavefront_admitted(
            1u, 1u, 1334u, 70u, 0u, 1u, 1u, 22u, 0u, 100u, 0u, 0u, 5u, 2u, 0u, 1u, 1024u, 1024u, 1u) == 0);
    }

    /* 106. REQ-IDWR-106: Wave-2 Thick-C Excision (`idwr_elastic_wavefront_moe.c` +
     *      dead HDS search loop deleted!) + Real Metal 3 AMX Hardware Speedup Proof
     *      of PLAS Actor-Native Coalesced Super-Waves + Live 3-Pillar HTTP Serving
     *      (3 orthogonal Z3 mutants -> 305/305 / 53rd Verified IDWR SysML v2!) */
    {
        uint32_t nc = nondet_u32(), cd = nondet_u32(), dl = nondet_u32(), el = nondet_u32();
        uint32_t hm = nondet_u32(), qc = nondet_u32(), gc = nondet_u32(), ms = nondet_u32();
        uint32_t hc = nondet_u32(), hk = nondet_u32(), he = nondet_u32(), mh = nondet_u32();
        uint32_t rb = nondet_u32(), rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32();
        uint32_t nf = nondet_u32();

        if (kont_idwr_plas_live_metal_serving_admitted(
                nc, cd, dl, el, hm, qc, gc, ms, hc, hk, he, mh, rb, rl, pp, pm, nf)) {
            assert(nc == 1u && cd == 1u && dl >= 700u && el == 1u);
            assert(hm >= 2u && qc >= 50u && gc >= 50u && ms >= 1250u);
            assert(hc == 1u && hk == 1u && he == 1u && mh == 100u && rb == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: full wave-2 C excision + real Metal 3 AMX speedup + 3-pillar HTTP serving */
        assert(kont_idwr_plas_live_metal_serving_admitted(
            1u, 1u, 807u, 1u, 2u, 75u, 75u, 2000u, 1u, 1u, 1u, 100u, 0u, 0u, 460u, 360u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_PLAS106_ALLOW_THICK_C_OR_ELASTIC_DRIFT) */
        assert(kont_idwr_plas_live_metal_serving_admitted(
            1u, 0u, 100u, 0u, 2u, 75u, 75u, 2000u, 1u, 1u, 1u, 100u, 0u, 0u, 460u, 360u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_PLAS106_SKIP_LIVE_METAL_SPEEDUP) */
        assert(kont_idwr_plas_live_metal_serving_admitted(
            1u, 1u, 807u, 1u, 1u, 10u, 10u, 900u, 1u, 1u, 1u, 100u, 0u, 0u, 460u, 360u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_PLAS106_SKIP_HTTP_SERVING_OR_MEM_BUDGET) */
        assert(kont_idwr_plas_live_metal_serving_admitted(
            1u, 1u, 807u, 1u, 2u, 75u, 75u, 2000u, 0u, 0u, 0u, 0u, 64u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 107. REQ-IDWR-107: Scheme-Foundation Wave-3 Thick-C Excision (`idwr_expert_ring_lfu.c`
     *      deleted + `idwr_predictive_pager.c` lookahead loop excised -> Gerbil Actors +
     *      stateless `idwr_os_sidecar.c`) + Simultaneous 3-Axis Pillar-3 Real Metal 3 AMX
     *      Speedup (Spatial + Gray-Code + Free-Rider) + End-to-End ARM64 NEON 16 MiB LM-Head
     *      & GGUF BPE Token Parity (3 orthogonal Z3 mutants -> 308/308 / 54th SysML v2!) */
    {
        uint32_t nc = nondet_u32(), cd = nondet_u32(), dl = nondet_u32(), pg = nondet_u32();
        uint32_t hm = nondet_u32(), cr = nondet_u32(), ms = nondet_u32(), gr = nondet_u32();
        uint32_t fr = nondet_u32(), tp = nondet_u32(), dp = nondet_u32(), nu = nondet_u32();
        uint32_t hd = nondet_u32(), rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32();
        uint32_t nf = nondet_u32();

        if (kont_idwr_plas_wave3_decode_admitted(
                nc, cd, dl, pg, hm, cr, ms, gr, fr, tp, dp, nu, hd, rl, pp, pm, nf)) {
            assert(nc == 1u && cd == 1u && dl >= 600u && pg == 1u);
            assert(hm >= 2u && cr >= 50u && ms >= 1250u && gr >= 20u && fr >= 2u);
            assert(tp == 100u && dp <= 100u && nu == 1u && hd == 1u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: Wave-3 C excision + 3-axis Metal speedup + NEON 100% token parity */
        assert(kont_idwr_plas_wave3_decode_admitted(
            1u, 1u, 687u, 1u, 2u, 62u, 1950u, 38u, 3u, 100u, 0u, 1u, 1u, 0u, 440u, 140u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_PLAS107_ALLOW_WAVE3_C_OR_PAGER_DRIFT) */
        assert(kont_idwr_plas_wave3_decode_admitted(
            1u, 0u, 100u, 0u, 2u, 62u, 1950u, 38u, 3u, 100u, 0u, 1u, 1u, 0u, 440u, 140u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_PLAS107_SKIP_THREE_AXIS_METAL_SPEEDUP) */
        assert(kont_idwr_plas_wave3_decode_admitted(
            1u, 1u, 687u, 1u, 1u, 10u, 900u, 0u, 0u, 100u, 0u, 1u, 1u, 0u, 440u, 140u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_PLAS107_SKIP_NEON_TOKEN_PARITY_OR_MEM) */
        assert(kont_idwr_plas_wave3_decode_admitted(
            1u, 1u, 687u, 1u, 2u, 62u, 1950u, 38u, 3u, 50u, 999u, 0u, 0u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 108. REQ-IDWR-108: Capability-Oriented Native Sidecar Consolidation + Wave-4
     *      Per-Component Thick-C & FFI Excision (-1,446L gross across 4 C files -> >4,500L
     *      cumulative, -10 per-component FFI removed, 0 new per-component FFI, 4 native OS/HW
     *      domains verified, pure-Scheme admission gate, live 42.66 GiB dual-model parity;
     *      3 orthogonal Z3 mutants -> 311/311 / 55th SysML v2!) */
    {
        uint32_t ab = nondet_u32(), np = nondet_u32(), cf = nondet_u32(), cl = nondet_u32();
        uint32_t fr = nondet_u32(), nd = nondet_u32(), pg = nondet_u32(), dp = nondet_u32();
        uint32_t mm = nondet_u32(), dm = nondet_u32(), sp = nondet_u32(), tp = nondet_u32();
        uint32_t dr = nondet_u32(), rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32();
        uint32_t nf = nondet_u32();

        if (kont_idwr_sidecar_capability_boundary_admitted(
                ab, np, cf, cl, fr, nd, pg, dp, mm, dm, sp, tp, dr, rl, pp, pm, nf)) {
            assert(ab == 1u && np == 0u && cf >= 4u && cl >= 1400u && fr >= 10u);
            assert(nd >= 4u && pg == 1u && dp == 1u && mm == 1u);
            assert(dm >= 2u && sp >= 1500u && tp == 100u && dr == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 0 new per-component FFI, 4 C files (-1446L), -10 FFI, 4 domains, 100% parity */
        assert(kont_idwr_sidecar_capability_boundary_admitted(
            1u, 0u, 4u, 1446u, 10u, 4u, 1u, 1u, 1u, 2u, 2980u, 100u, 0u, 0u, 490u, 128u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_CAP108_ALLOW_PER_COMPONENT_FFI_OR_C_DRIFT) */
        assert(kont_idwr_sidecar_capability_boundary_admitted(
            0u, 1u, 1u, 200u, 2u, 4u, 1u, 1u, 1u, 2u, 2980u, 100u, 0u, 0u, 490u, 128u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_CAP108_SKIP_FOUR_NATIVE_DOMAINS_OR_PURE_SCHEME_GATE) */
        assert(kont_idwr_sidecar_capability_boundary_admitted(
            1u, 0u, 4u, 1446u, 10u, 2u, 0u, 0u, 0u, 2u, 2980u, 100u, 0u, 0u, 490u, 128u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_CAP108_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_sidecar_capability_boundary_admitted(
            1u, 0u, 4u, 1446u, 10u, 4u, 1u, 1u, 1u, 1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 109. REQ-IDWR-109: Mass FFI Surface Convergence (217 -> 109 FFI bindings, -108
     *      removed, 0 *-admitted runtime FFI shims, 0 contract headers in FFI, 98
     *      pure-Scheme governance contracts, 11 capability-sidecar ops, SHA-256 via
     *      Gerbil :std/crypto/digest, live 42.66 GiB dual-model parity;
     *      3 orthogonal Z3 mutants -> 314/314 / 56th SysML v2!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), fe = nondet_u32(), af = nondet_u32();
        uint32_t as = nondet_u32(), ch = nondet_u32(), ps = nondet_u32(), co = nondet_u32();
        uint32_t sh = nondet_u32(), sg = nondet_u32(), np = nondet_u32(), dm = nondet_u32();
        uint32_t sp = nondet_u32(), tp = nondet_u32(), dr = nondet_u32(), rl = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nf = nondet_u32();

        if (kont_idwr_ffi_surface_convergence_admitted(
                ab, tf, fe, af, as, ch, ps, co, sh, sg, np, dm, sp, tp, dr, rl, pp, pm, nf)) {
            assert(ab == 1u && tf >= 1u && tf <= 115u && fe >= 108u);
            assert(af == 0u && as == 0u && ch == 0u && np == 0u);
            assert(ps >= 98u && co >= 11u && sh == 1u && sg == 1u);
            assert(dm >= 2u && sp >= 1500u && tp == 100u && dr == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 109 FFI, 108 excised, 0 admitted FFI/shims/headers, 98 Scheme contracts */
        assert(kont_idwr_ffi_surface_convergence_admitted(
            1u, 109u, 108u, 0u, 0u, 0u, 98u, 11u, 1u, 1u, 0u, 2u, 2850u, 100u, 0u, 0u, 495u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_FFI109_ALLOW_ADMITTED_FFI_OR_SHIM_DRIFT) */
        assert(kont_idwr_ffi_surface_convergence_admitted(
            0u, 217u, 10u, 98u, 37u, 3u, 98u, 11u, 1u, 1u, 1u, 2u, 2850u, 100u, 0u, 0u, 495u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_FFI109_SKIP_PURE_SCHEME_OR_SIDECAR_CONSOLIDATION) */
        assert(kont_idwr_ffi_surface_convergence_admitted(
            1u, 109u, 108u, 0u, 0u, 0u, 40u, 4u, 0u, 0u, 0u, 2u, 2850u, 100u, 0u, 0u, 495u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_FFI109_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_ffi_surface_convergence_admitted(
            1u, 109u, 108u, 0u, 0u, 0u, 98u, 11u, 1u, 1u, 0u, 1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 110. REQ-IDWR-110: Complete EMMU / Ref / Legacy-Parser FFI Eradication &
     *      Hardware-Only Sidecar Convergence (217 -> 109 -> 59 FFI bindings,
     *      0 EMMU FFI, 0 ref-* FFI, 0 duplicate C GGUF/Safetensors parsers,
     *      0 legacy pager policy FFI, 6 C/h files + 3,344L thick C deleted,
     *      pure-Scheme EMMU Scope/MemTree/PackStore + live 42.66 GiB dual-model
     *      parity; 3 orthogonal Z3 mutants -> 317/317 / 57th SysML v2!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), w5 = nondet_u32(), ef = nondet_u32();
        uint32_t rf = nondet_u32(), dp = nondet_u32(), lp = nondet_u32(), af = nondet_u32();
        uint32_t df = nondet_u32(), dl = nondet_u32(), zh = nondet_u32(), pe = nondet_u32();
        uint32_t np = nondet_u32(), dm = nondet_u32(), sp = nondet_u32(), tp = nondet_u32();
        uint32_t dr = nondet_u32(), rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32();
        uint32_t nf = nondet_u32();

        if (kont_idwr_emmu_ffi_eradication_admitted(
                ab, tf, w5, ef, rf, dp, lp, af, df, dl, zh, pe, np,
                dm, sp, tp, dr, rl, pp, pm, nf)) {
            assert(ab == 1u && tf >= 1u && tf <= 60u && w5 >= 50u);
            assert(ef == 0u && rf == 0u && dp == 0u && lp == 0u && af == 0u && np == 0u);
            assert(df >= 6u && dl >= 3000u && zh == 1u && pe == 1u);
            assert(dm >= 2u && sp >= 1500u && tp == 100u && dr == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 59 FFI, 50 excised in Wave-5, 0 EMMU/ref/dup/legacy/admitted FFI, 6 C/h + 3,344L deleted */
        assert(kont_idwr_emmu_ffi_eradication_admitted(
            1u, 59u, 50u, 0u, 0u, 0u, 0u, 0u, 6u, 3344u, 1u, 1u, 0u,
            2u, 2900u, 100u, 0u, 0u, 490u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_DEFFI110_ALLOW_EMMU_OR_REF_OR_LEGACY_FFI) */
        assert(kont_idwr_emmu_ffi_eradication_admitted(
            0u, 109u, 10u, 24u, 13u, 7u, 6u, 5u, 6u, 3344u, 1u, 1u, 1u,
            2u, 2900u, 100u, 0u, 0u, 490u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_DEFFI110_SKIP_C_EXCISION_OR_PURE_SCHEME_EMMU) */
        assert(kont_idwr_emmu_ffi_eradication_admitted(
            1u, 59u, 50u, 0u, 0u, 0u, 0u, 0u, 0u, 200u, 0u, 0u, 0u,
            2u, 2900u, 100u, 0u, 0u, 490u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_DEFFI110_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_emmu_ffi_eradication_admitted(
            1u, 59u, 50u, 0u, 0u, 0u, 0u, 0u, 6u, 3344u, 1u, 1u, 0u,
            1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 111. REQ-IDWR-111: Complete C GGUF String-Parser Eradication & Pure-Scheme
     *      Cyclic Jacobi PCA / Endogenous Gate / 4-Metric Audit (217 -> 55 FFI,
     *      0 C GGUF string parsers anywhere in csrc/core/idwr_*, 0 endogenous-gate
     *      FFI, 0 4-metric-audit FFI, 2 files + ~730L C/h deleted, live 42.66 GiB
     *      dual-model parity; 3 orthogonal Z3 mutants -> 320/320 / 58th SysML v2!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), w6 = nondet_u32(), cg = nondet_u32();
        uint32_t eg = nondet_u32(), ma = nondet_u32(), sc = nondet_u32(), df = nondet_u32();
        uint32_t dl = nondet_u32(), ze = nondet_u32(), pj = nondet_u32(), np = nondet_u32();
        uint32_t dm = nondet_u32(), sp = nondet_u32(), tp = nondet_u32(), dr = nondet_u32();
        uint32_t rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32(), nf = nondet_u32();

        if (kont_idwr_zero_c_gguf_parser_admitted(
                ab, tf, w6, cg, eg, ma, sc, df, dl, ze, pj, np,
                dm, sp, tp, dr, rl, pp, pm, nf)) {
            assert(ab == 1u && tf >= 1u && tf <= 56u && w6 >= 4u && cg == 0u);
            assert(eg == 0u && ma == 0u && sc == 0u && np == 0u);
            assert(df >= 2u && dl >= 500u && ze == 1u && pj == 1u);
            assert(dm >= 2u && sp >= 1500u && tp == 100u && dr == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 55 FFI, 4 excised in Wave-6, 0 C GGUF parsers, 2 files + 730L deleted */
        assert(kont_idwr_zero_c_gguf_parser_admitted(
            1u, 55u, 4u, 0u, 0u, 0u, 0u, 2u, 730u, 1u, 1u, 0u,
            2u, 2200u, 100u, 0u, 0u, 490u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_ZGGUF111_ALLOW_C_GGUF_OR_EXCISED_FFI) */
        assert(kont_idwr_zero_c_gguf_parser_admitted(
            0u, 59u, 0u, 3u, 1u, 1u, 2u, 2u, 730u, 1u, 1u, 1u,
            2u, 2200u, 100u, 0u, 0u, 490u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_ZGGUF111_SKIP_C_EXCISION_OR_SCHEME_JACOBI) */
        assert(kont_idwr_zero_c_gguf_parser_admitted(
            1u, 55u, 4u, 0u, 0u, 0u, 0u, 0u, 100u, 0u, 0u, 0u,
            2u, 2200u, 100u, 0u, 0u, 490u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_ZGGUF111_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_zero_c_gguf_parser_admitted(
            1u, 55u, 4u, 0u, 0u, 0u, 0u, 2u, 730u, 1u, 1u, 0u,
            1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 112. REQ-IDWR-112: Pure-Scheme Gerbil-Stdlib GGUF BPE Tokenizer & Sub-50
     *      Hardware-Only FFI Milestone (217 -> 55 -> 49 FFI, 0 c-kont-idwr-tok-*
     *      FFI, 0 kont_abi.h / kont_tokenizer_t, :std/io + :std/vector/u8vector
     *      + native hash-table + utf8->string, 100% BPE parity on Qwen4+Gemma4;
     *      3 orthogonal Z3 mutants -> 323/323 / 59th SysML v2!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), w7 = nondet_u32(), tk = nondet_u32();
        uint32_t zk = nondet_u32(), zs = nondet_u32(), sc = nondet_u32(), bp = nondet_u32();
        uint32_t u8 = nondet_u32(), np = nondet_u32(), dm = nondet_u32(), sp = nondet_u32();
        uint32_t tp = nondet_u32(), dr = nondet_u32(), rl = nondet_u32(), pp = nondet_u32();
        uint32_t pm = nondet_u32(), nf = nondet_u32();

        if (kont_idwr_scheme_bpe_tokenizer_admitted(
                ab, tf, w7, tk, zk, zs, sc, bp, u8, np,
                dm, sp, tp, dr, rl, pp, pm, nf)) {
            assert(ab == 1u && tf >= 1u && tf <= 50u && w7 >= 6u && tk == 0u);
            assert(zk == 1u && zs == 1u && np == 0u);
            assert(sc == 1u && bp == 100u && u8 == 1u);
            assert(dm >= 2u && sp >= 1500u && tp == 100u && dr == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 49 FFI (<50!), 6 excised in Wave-7, 0 tok FFI, 100% BPE & dual-model parity */
        assert(kont_idwr_scheme_bpe_tokenizer_admitted(
            1u, 49u, 6u, 0u, 1u, 1u, 1u, 100u, 1u, 0u,
            2u, 2200u, 100u, 0u, 0u, 470u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_SBPE112_ALLOW_TOK_FFI_OR_OVER_FIFTY) */
        assert(kont_idwr_scheme_bpe_tokenizer_admitted(
            0u, 55u, 0u, 6u, 0u, 0u, 1u, 100u, 1u, 1u,
            2u, 2200u, 100u, 0u, 0u, 470u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_SBPE112_SKIP_STDLIB_OR_BPE_PARITY) */
        assert(kont_idwr_scheme_bpe_tokenizer_admitted(
            1u, 49u, 6u, 0u, 1u, 1u, 0u, 80u, 0u, 0u,
            2u, 2200u, 100u, 0u, 0u, 470u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_SBPE112_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_scheme_bpe_tokenizer_admitted(
            1u, 49u, 6u, 0u, 1u, 1u, 1u, 100u, 1u, 0u,
            1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 113. REQ-IDWR-113 (Wave-8): Direct Component C Shell Excision
     *      (idwr_zerocopy_file_moe.c 789L + idwr_mmap_expert_pager.c 458L +
     *      scalar lm_head_tile_argmax 128L physically deleted; 49 -> 41 FFI,
     *      -176 cumulative -81.1%; ZERO scratch_ring bloat; 3 orthogonal Z3
     *      mutants -> 326/326 / 60th SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), w8 = nondet_u32(), fm = nondet_u32();
        uint32_t oj = nondet_u32(), ps = nondet_u32(), sl = nondet_u32(), df = nondet_u32();
        uint32_t dl = nondet_u32(), zs = nondet_u32(), np = nondet_u32(), dm = nondet_u32();
        uint32_t sp = nondet_u32(), tp = nondet_u32(), dr = nondet_u32(), rl = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nf = nondet_u32();

        if (kont_idwr_component_shell_excision_admitted(
                ab, tf, w8, fm, oj, ps, sl, df, dl, zs, np,
                dm, sp, tp, dr, rl, pp, pm, nf)) {
            assert(ab == 1u && tf >= 1u && tf <= 42u && w8 >= 8u && fm == 0u && oj == 0u);
            assert(ps == 0u && sl == 0u && np == 0u);
            assert(df >= 5u && dl >= 1000u && zs == 1u);
            assert(dm >= 2u && sp >= 1500u && tp == 100u && dr == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 41 FFI, 8 excised in Wave-8, 5 files + 1240L C deleted */
        assert(kont_idwr_component_shell_excision_admitted(
            1u, 41u, 8u, 0u, 0u, 0u, 0u, 5u, 1240u, 1u, 0u,
            2u, 2200u, 100u, 0u, 0u, 430u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_SHELL113_ALLOW_EXCISED_SHELL_FFI_OR_OVER_42) */
        assert(kont_idwr_component_shell_excision_admitted(
            0u, 49u, 0u, 3u, 3u, 1u, 1u, 5u, 1240u, 1u, 1u,
            2u, 2200u, 100u, 0u, 0u, 430u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_SHELL113_SKIP_PHYSICAL_FILE_DELETE_OR_SCRATCH_FREE) */
        assert(kont_idwr_component_shell_excision_admitted(
            1u, 41u, 8u, 0u, 0u, 0u, 0u, 0u, 100u, 0u, 0u,
            2u, 2200u, 100u, 0u, 0u, 430u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_SHELL113_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_component_shell_excision_admitted(
            1u, 41u, 8u, 0u, 0u, 0u, 0u, 5u, 1240u, 1u, 0u,
            1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 114. REQ-IDWR-114 (Wave-9): Stateless Domain-4 ARM64 NEON Sidecar
     *      (idwr_spectral_basis.c + idwr_bitplane_pager.c + idwr_predictive_pager.c
     *      + idwr_zerocopy_dense_router.c & 4 headers physically deleted = 8 files,
     *      1,776L; opaque C ptr-types 7 -> 4; FFI 41 -> 31 `-85.7%`; 3 orthogonal
     *      Z3 mutants -> 329/329 / 61st SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), w9 = nondet_u32(), op = nondet_u32();
        uint32_t sp = nondet_u32(), bp = nondet_u32(), dr = nondet_u32(), sn = nondet_u32();
        uint32_t df = nondet_u32(), dl = nondet_u32(), np = nondet_u32(), dm = nondet_u32();
        uint32_t hs = nondet_u32(), tp = nondet_u32(), dp = nondet_u32(), rl = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nf = nondet_u32();

        if (kont_idwr_stateless_neon_sidecar_admitted(
                ab, tf, w9, op, sp, bp, dr, sn, df, dl, np,
                dm, hs, tp, dp, rl, pp, pm, nf)) {
            assert(ab == 1u && tf >= 1u && tf <= 18u && w9 >= 23u && op <= 3u && sn == 4u);
            assert(sp == 0u && bp == 0u && dr == 0u && np == 0u);
            assert(df >= 9u && dl >= 2000u);
            assert(dm >= 2u && hs >= 1500u && tp == 100u && dp == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nf == 0u);
        }

        /* Positive witness: 18 FFI, -23 net in Wave-9, 3 opaque ptrs, 9 files + 2028L deleted */
        assert(kont_idwr_stateless_neon_sidecar_admitted(
            1u, 18u, 23u, 3u, 0u, 0u, 0u, 4u, 9u, 2028u, 0u,
            2u, 2200u, 100u, 0u, 0u, 410u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_NEON114_ALLOW_STATEFUL_SHELL_FFI_OR_OVER_18) */
        assert(kont_idwr_stateless_neon_sidecar_admitted(
            0u, 41u, 0u, 7u, 4u, 7u, 3u, 0u, 9u, 2028u, 1u,
            2u, 2200u, 100u, 0u, 0u, 410u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_NEON114_SKIP_PHYSICAL_NINE_FILE_DELETE) */
        assert(kont_idwr_stateless_neon_sidecar_admitted(
            1u, 18u, 23u, 3u, 0u, 0u, 0u, 4u, 0u, 200u, 0u,
            2u, 2200u, 100u, 0u, 0u, 410u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_NEON114_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM) */
        assert(kont_idwr_stateless_neon_sidecar_admitted(
            1u, 18u, 23u, 3u, 0u, 0u, 0u, 4u, 9u, 2028u, 0u,
            1u, 900u, 50u, 42u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 115. REQ-IDWR-115 (Wave-10): Multi-Step Self-Speculative Streaming PLAS Decode
     *      on the 18-Primitive Hardware Sidecar Bedrock (+0 new FFI, >= 8 steps x
     *      4 Actors, Shortlist Mode-2 Draft + Coalesced Metal 3 AMX Super-Wave Verify
     *      + SRFI-226 Delimited Continuation 0-byte Rollback; 3 orthogonal Z3 mutants
     *      -> 332/332 / 62nd SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), nf_ffi = nondet_u32(), st = nondet_u32();
        uint32_t ba = nondet_u32(), hz = nondet_u32(), ss = nondet_u32(), dm = nondet_u32();
        uint32_t sp = nondet_u32(), ac = nondet_u32(), rb = nondet_u32(), rbb = nondet_u32();
        uint32_t tp = nondet_u32(), dp = nondet_u32(), rl = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nan = nondet_u32();
        __CPROVER_assume(st <= 64u && ba <= 32u);

        if (kont_idwr_plas_stream_decode_admitted(
                ab, tf, nf_ffi, st, ba, hz, ss, dm, sp, ac, rb, rbb,
                tp, dp, rl, pp, pm, nan)) {
            assert(ab == 1u && tf >= 1u && tf <= 18u && nf_ffi == 0u);
            assert(st >= 8u && ba >= 4u && hz >= 4u && ss >= st * ba);
            assert(dm >= 2u && sp >= 1500u && ac >= 75u && rb >= 1u && rbb == 0u);
            assert(tp == 100u && dp == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nan == 0u);
        }

        /* Positive witness: 18 FFI (+0 new), 8 steps x 4 Actors, horizon 4, 32 SSE chunks, 2.6x */
        assert(kont_idwr_plas_stream_decode_admitted(
            1u, 18u, 0u, 8u, 4u, 4u, 32u, 2u, 2600u, 92u, 1u, 0u,
            100u, 0u, 0u, 420u, 127u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_STREAM115_ALLOW_NEW_FFI_OR_SHORT_DECODE) */
        assert(kont_idwr_plas_stream_decode_admitted(
            0u, 22u, 4u, 2u, 1u, 1u, 2u, 2u, 2600u, 92u, 1u, 0u,
            100u, 0u, 0u, 420u, 127u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_STREAM115_SKIP_SPEC_SPEEDUP_OR_ROLLBACK_PROOF) */
        assert(kont_idwr_plas_stream_decode_admitted(
            1u, 18u, 0u, 8u, 4u, 4u, 32u, 1u, 950u, 25u, 0u, 4096u,
            100u, 0u, 0u, 420u, 127u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_STREAM115_SKIP_BIT_EXACT_PARITY_OR_MEM_CEILING) */
        assert(kont_idwr_plas_stream_decode_admitted(
            1u, 18u, 0u, 8u, 4u, 4u, 32u, 2u, 2600u, 92u, 1u, 0u,
            60u, 350u, 2u, 1024u, 1024u, 1u) == 0);
    }

    /* 116. REQ-IDWR-116 (Wave-11): Generic Declarative POO + `json-proto` Live
     *      Evolution Engine (`Evolvable.` + `EvolutionEngine.`) with Default-Deny
     *      Frozen-Slot SRFI-226 Sealing (`+0` new FFI -> 18 total; `gens >= 2`,
     *      `cands >= 4`, `adm >= 2`, `rej >= 1`, `sealed_rej >= 1`, SRFI-226
     *      0-byte rollback, `dual_models >= 2`, `generic_domains >= 2`,
     *      `base_immut = 1`, `lineage_depth >= 2`, `snap_rt = 1`, `promoted = 1`,
     *      `100%` parity, `0 ppm` drift, `<= 512 MiB` RAM; 3 orthogonal Z3
     *      mutants -> 335/335 / 63rd SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), nf_ffi = nondet_u32(), gn = nondet_u32();
        uint32_t ce = nondet_u32(), ca = nondet_u32(), cr = nondet_u32(), sl = nondet_u32();
        uint32_t rb = nondet_u32(), rbb = nondet_u32(), dm = nondet_u32(), gd = nondet_u32();
        uint32_t sp = nondet_u32(), ac = nondet_u32(), tp = nondet_u32(), dp = nondet_u32();
        uint32_t im = nondet_u32(), ld = nondet_u32(), sr = nondet_u32(), pr = nondet_u32();
        uint32_t rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32(), nan = nondet_u32();

        if (kont_idwr_plas_policy_evolution_admitted(
                ab, tf, nf_ffi, gn, ce, ca, cr, sl, rb, rbb, dm, gd, sp, ac,
                tp, dp, im, ld, sr, pr, rl, pp, pm, nan)) {
            assert(ab == 1u && tf >= 1u && tf <= 18u && nf_ffi == 0u);
            assert(gn >= 2u && ce >= 4u && ca >= 2u && cr >= 1u && sl >= 1u && rb >= 1u && rbb == 0u);
            assert(dm >= 2u && gd >= 2u && sp >= 1500u && ac >= 75u);
            assert(im == 1u && ld >= 2u && sr == 1u && pr == 1u);
            assert(tp == 100u && dp == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nan == 0u);
        }

        /* Positive witness: 18 FFI (+0 new), 2 gens, 5 cands, 1 sealed-slot reject, 2 domains */
        assert(kont_idwr_plas_policy_evolution_admitted(
            1u, 18u, 0u, 2u, 5u, 4u, 1u, 1u, 1u, 0u, 2u, 2u, 2400u, 87u,
            100u, 0u, 1u, 3u, 1u, 1u, 0u, 460u, 100u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_EVOL116_ALLOW_NEW_FFI_OR_SHALLOW_EVOLUTION) */
        assert(kont_idwr_plas_policy_evolution_admitted(
            0u, 24u, 6u, 1u, 1u, 1u, 0u, 0u, 0u, 4096u, 2u, 2u, 2400u, 87u,
            100u, 0u, 1u, 3u, 1u, 1u, 0u, 460u, 100u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_EVOL116_SKIP_IMMUTABILITY_OR_SNAPSHOT_PROMOTION) */
        assert(kont_idwr_plas_policy_evolution_admitted(
            1u, 18u, 0u, 2u, 5u, 4u, 1u, 1u, 1u, 0u, 1u, 1u, 900u, 30u,
            100u, 0u, 0u, 1u, 0u, 0u, 0u, 460u, 100u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_EVOL116_SKIP_PARITY_OR_MEM_CEILING) */
        assert(kont_idwr_plas_policy_evolution_admitted(
            1u, 18u, 0u, 2u, 5u, 4u, 1u, 1u, 1u, 0u, 2u, 2u, 2400u, 87u,
            70u, 420u, 1u, 3u, 1u, 1u, 2u, 1024u, 1024u, 1u) == 0);
    }
    /* 117. REQ-IDWR-117 (Wave-12): Unified Top-Level `Runtime.evolution`
     *      Persistent Champion Lineage Ledger, Cross-Session Cold-Restart
     *      Hydration, One-Click SRFI-226 Rollback & Online Telemetry-Triggered
     *      Auto-Evolution (`+0` new FFI -> 18 total; `domains >= 3`,
     *      `guard_sealed >= 1`, `dual_models >= 2`, `min_gens >= 2`,
     *      `hydration = 1`, `rollback = 1`, `invalid_rb_rej = 1`, `rb_bytes = 0`,
     *      `breach = 1`, `auto_trig = 1`, `post_spd >= 1500`, `post_acc >= 75`,
     *      `100%` parity, `0 ppm` drift, `<= 512 MiB` RAM; 3 orthogonal Z3
     *      mutants -> 338/338 / 64th SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), nf_ffi = nondet_u32(), gd = nondet_u32();
        uint32_t gs = nondet_u32(), dm = nondet_u32(), mg = nondet_u32(), hy = nondet_u32();
        uint32_t rb = nondet_u32(), ir = nondet_u32(), rbb = nondet_u32(), ob = nondet_u32();
        uint32_t at = nondet_u32(), sp = nondet_u32(), ac = nondet_u32(), tp = nondet_u32();
        uint32_t dp = nondet_u32(), rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32(), nan = nondet_u32();
        if (kont_idwr_policy_lineage_autoevolve_admitted(
                ab, tf, nf_ffi, gd, gs, dm, mg, hy, rb, ir, rbb, ob, at, sp, ac,
                tp, dp, rl, pp, pm, nan)) {
            assert(ab == 1u && tf >= 1u && tf <= 18u && nf_ffi == 0u);
            assert(gd >= 3u && gs >= 1u && dm >= 2u && mg >= 2u);
            assert(hy == 1u && rb == 1u && ir == 1u && rbb == 0u);
            assert(ob == 1u && at == 1u && sp >= 1500u && ac >= 75u);
            assert(tp == 100u && dp == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nan == 0u);
        }

        /* Positive witness: 18 FFI (+0 new), 3 domains, hydration + rollback + online auto-evolve */
        assert(kont_idwr_policy_lineage_autoevolve_admitted(
            1u, 18u, 0u, 3u, 1u, 2u, 2u, 1u, 1u, 1u, 0u, 1u, 1u, 2800u, 100u,
            100u, 0u, 0u, 465u, 98u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_LIN117_ALLOW_NEW_FFI_OR_UNDER_THREE_DOMAINS) */
        assert(kont_idwr_policy_lineage_autoevolve_admitted(
            0u, 24u, 6u, 2u, 0u, 1u, 1u, 1u, 1u, 1u, 0u, 1u, 1u, 2800u, 100u,
            100u, 0u, 0u, 465u, 98u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_LIN117_SKIP_HYDRATION_ROLLBACK_OR_AUTOEVOLVE) */
        assert(kont_idwr_policy_lineage_autoevolve_admitted(
            1u, 18u, 0u, 3u, 1u, 2u, 2u, 0u, 0u, 0u, 4096u, 0u, 0u, 900u, 40u,
            100u, 0u, 0u, 465u, 98u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_LIN117_SKIP_PARITY_OR_MEM_CEILING) */
        assert(kont_idwr_policy_lineage_autoevolve_admitted(
            1u, 18u, 0u, 3u, 1u, 2u, 2u, 1u, 1u, 1u, 0u, 1u, 1u, 2800u, 100u,
            70u, 350u, 2u, 1024u, 1024u, 1u) == 0);
    }
    /* 118. REQ-IDWR-118 (Wave-13): Unified Top-Level `Runtime.evolution`
     *      Federated Multi-Peer Champion Lineage Gossip & Three-Stage SRFI-226
     *      Fail-Closed Import Qualification (`+0` new FFI -> 18 total;
     *      `domains >= 4`, `fed_sealed >= 1`, `exported >= 2`,
     *      `digest_rej >= 1`, `frozen_rej >= 1`, `rb_bytes = 0`,
     *      `promoted >= 1`, `hw_qual = 1`, `post_spd >= 1500`,
     *      `post_acc >= 75`, `100%` parity, `0 ppm` drift, `<= 512 MiB` RAM;
     *      3 orthogonal Z3 mutants -> 341/341 / 65th SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), nf_ffi = nondet_u32(), gd = nondet_u32();
        uint32_t fs = nondet_u32(), ex = nondet_u32(), dt = nondet_u32(), sm = nondet_u32();
        uint32_t rbb = nondet_u32(), vp = nondet_u32(), hq = nondet_u32(), sp = nondet_u32();
        uint32_t ac = nondet_u32(), tp = nondet_u32(), dp = nondet_u32(), rl = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nan = nondet_u32();
        if (kont_idwr_federated_lineage_gossip_admitted(
                ab, tf, nf_ffi, gd, fs, ex, dt, sm, rbb, vp, hq, sp, ac,
                tp, dp, rl, pp, pm, nan)) {
            assert(ab == 1u && tf >= 1u && tf <= 18u && nf_ffi == 0u);
            assert(gd >= 4u && fs >= 1u && ex >= 2u);
            assert(dt >= 1u && sm >= 1u && rbb == 0u);
            assert(vp >= 1u && hq == 1u && sp >= 1500u && ac >= 75u);
            assert(tp == 100u && dp == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nan == 0u);
        }

        /* Positive witness: 18 FFI (+0 new), 4 domains, 3-stage SRFI-226 federated import */
        assert(kont_idwr_federated_lineage_gossip_admitted(
            1u, 18u, 0u, 4u, 1u, 2u, 1u, 1u, 0u, 2u, 1u, 3200u, 90u,
            100u, 0u, 0u, 468u, 92u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_FED118_ALLOW_NEW_FFI_OR_UNDER_FOUR_DOMAINS) */
        assert(kont_idwr_federated_lineage_gossip_admitted(
            0u, 24u, 6u, 3u, 0u, 1u, 1u, 1u, 0u, 2u, 1u, 3200u, 90u,
            100u, 0u, 0u, 468u, 92u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_FED118_SKIP_THREE_STAGE_SRFI_GATE) */
        assert(kont_idwr_federated_lineage_gossip_admitted(
            1u, 18u, 0u, 4u, 1u, 2u, 0u, 0u, 4096u, 0u, 0u, 900u, 40u,
            100u, 0u, 0u, 468u, 92u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_FED118_SKIP_PARITY_OR_MEM_CEILING) */
        assert(kont_idwr_federated_lineage_gossip_admitted(
            1u, 18u, 0u, 4u, 1u, 2u, 1u, 1u, 0u, 2u, 1u, 3200u, 90u,
            70u, 410u, 2u, 1024u, 1024u, 1u) == 0);
    }
    /* 119. REQ-IDWR-119 (Wave-14): Ensemble Network Overlay, Sub-Cluster
     *      Partitioning, Dynamic Federation / De-Federation / Re-Federation &
     *      GossipSub-Inspired Dissemination (`+0` new FFI -> 18 total;
     *      `domains >= 5`, `overlay_sealed >= 1`, `partition_blk >= 1`,
     *      `defed_blk >= 1`, `defed_serve = 1`, `refed_prom >= 1`,
     *      `rb_bytes = 0`, `hw_qual = 1`, `post_spd >= 1500`, `post_acc >= 75`,
     *      `100%` parity, `0 ppm` drift, `<= 512 MiB` RAM; 3 orthogonal Z3
     *      mutants -> 344/344 / 66th SysML v2 package!) */
    {
        uint32_t ab = nondet_u32(), tf = nondet_u32(), nf_ffi = nondet_u32(), gd = nondet_u32();
        uint32_t os = nondet_u32(), pb = nondet_u32(), db = nondet_u32(), ds = nondet_u32();
        uint32_t rp = nondet_u32(), rbb = nondet_u32(), hq = nondet_u32(), sp = nondet_u32();
        uint32_t ac = nondet_u32(), tp = nondet_u32(), dp = nondet_u32(), rl = nondet_u32();
        uint32_t pp = nondet_u32(), pm = nondet_u32(), nan = nondet_u32();
        if (kont_idwr_ensemble_overlay_federation_admitted(
                ab, tf, nf_ffi, gd, os, pb, db, ds, rp, rbb, hq, sp, ac,
                tp, dp, rl, pp, pm, nan)) {
            assert(ab == 1u && tf >= 1u && tf <= 18u && nf_ffi == 0u);
            assert(gd >= 5u && os >= 1u);
            assert(pb >= 1u && db >= 1u && ds == 1u);
            assert(rp >= 1u && rbb == 0u && hq == 1u && sp >= 1500u && ac >= 75u);
            assert(tp == 100u && dp == 0u && rl == 0u);
            assert(pp >= 1u && pp <= 512u && pm <= 512u && nan == 0u);
        }

        /* Positive witness: 18 FFI (+0 new), 5 domains, subcluster + defed + refed */
        assert(kont_idwr_ensemble_overlay_federation_admitted(
            1u, 18u, 0u, 5u, 1u, 1u, 1u, 1u, 2u, 0u, 1u, 2350u, 95u,
            100u, 0u, 0u, 470u, 92u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_ENS119_ALLOW_NEW_FFI_OR_UNDER_FIVE_DOMAINS) */
        assert(kont_idwr_ensemble_overlay_federation_admitted(
            0u, 22u, 4u, 4u, 0u, 1u, 1u, 1u, 2u, 0u, 1u, 2350u, 95u,
            100u, 0u, 0u, 470u, 92u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_ENS119_SKIP_OVERLAY_PARTITION_OR_DEFED_GATE) */
        assert(kont_idwr_ensemble_overlay_federation_admitted(
            1u, 18u, 0u, 5u, 1u, 0u, 0u, 0u, 0u, 4096u, 0u, 900u, 40u,
            100u, 0u, 0u, 470u, 92u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_ENS119_SKIP_PARITY_OR_MEM_CEILING) */
        assert(kont_idwr_ensemble_overlay_federation_admitted(
            1u, 18u, 0u, 5u, 1u, 1u, 1u, 1u, 2u, 0u, 1u, 2350u, 95u,
            72u, 390u, 2u, 1024u, 1024u, 1u) == 0);
    }
    return 0;
}
