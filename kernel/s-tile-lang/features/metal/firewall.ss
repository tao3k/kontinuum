;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal Physics Firewall, Condition-Scoped Anti-Regression
;;; Knowledge Ledger, Single-Source Split-K Dispatch Guard, & Static CST
;;; Kernel Certification (`kernel/s-tile-lang/features/metal/firewall.ss`).
;;;
;;; Delegates CST certification mechanics to the shared SIMT firewall engine
;;; (`kernel/s-tile-lang/simt-firewall.ss`) so Metal and CUDA enforce symmetric
;;; compile-time hardware physics contracts with zero duplicated logic.
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@)
        "../../simt-firewall.ss"
        "./lowering.ss"
        "./physics.ss")

(export
  +metal-knowledge-ledger+
  resolve-metal-knowledge-ledger
  metal-knowledge-ledger-blocked?
  metal-splitk-wks-admissible?
  metal-sram-tier-cap-bytes
  certify-metal-kernel-cst
  certify-metal-kernel-ast)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 1. Condition-Scoped Apple Silicon Anti-Regression Knowledge Ledger
;; ---------------------------------------------------------------------------

(def +metal-knowledge-ledger+
  '((m16-wks256
     . ((scope . q4gpu-splitk-m16)
        (severity . block)
        (reason . "256t 4-accumulator wks_sk_m16 drops occupancy on M=16 (-25% to -37% vs sk_m16); keep wks strictly on B <= 8")))
    (q4gpu-doublebuf-sb
     . ((scope . q4gpu-linear)
        (severity . block)
        (reason . "Double-buffering sB in Q4_0_GPU crosses 12 KiB SRAM cliff and increases register pressure (-15% to -50% vs single-buf)")))
    (q4gpu-strided-warp-sb
     . ((scope . q4gpu-top2-linear)
        (severity . block)
        (reason . "Stride-64B non-coalesced warp-private sB regresses Q4_0_GPU m16 DRAM throughput vs coalesced ltid loads")))
    (moe-v16-sram-over-12k
     . ((scope . moe-hot-v16)
        (severity . block)
        (reason . "256t Hot-MoE v16 SRAM > 12 KiB (e.g. sA[32*68]=13.6 KiB) crosses M2 Pro occupancy cliff (+19% to +76% latency)")))
    (attn-hd128-sram-over-16k
     . ((scope . dflash-attn-hd128)
        (severity . block)
        (reason . "hd=128 attention allocating > 16 KiB SRAM drops to 1 TG/core (2x-3x slower than <= 16 KiB register-O BN=32)")))
    (kmajor-sb-stride-32-bank-conflict
     . ((scope . moe-hot-v16)
        (severity . block)
        (reason . "Removing +4 bank-conflict pad in K-major sB (stride 36 -> 32) regresses Apple Silicon throughput +9.6% despite 10 KiB SRAM")))
    (hot-moe-zero-sram-reg-over-b2
     . ((scope . moe-hot-dispatch)
        (severity . block)
        (reason . "Zero-SRAM register-hoisted Hot-MoE at B > 2 loses 1.5x-4x vs K-major AMX due to 8x redundant activation loads")))
    (kmajor-linear-doublebuf-sa-sram-bloat
     . ((scope . kmajor-q4k-linear)
        (severity . block)
        (reason . "Double-buffering sA on 128t KMajorPrefetchQ4kLinearOp regresses +9.7% (m8) and +31.7% (m16) due to SRAM occupancy drop")))
    (pk-m64-q5-0-packed-u16x2-unaligned-replay
     . ((scope . paired-k-q5-0-prefill)
        (severity . block)
        (reason . "Using 4-byte packed_ushort2 loads on 22-byte-strided Q5_0 blocks in BM=64 prefill regresses +25.7% on Apple Silicon due to 2B-aligned odd-block LSU replays; keep 2B ushort loads")))
    (q4k-v16-cntgt8-qv-prefetch-reg-spill
     . ((scope . moe-hot-v16-q4k)
        (severity . block)
        (reason . "Keeping prefetched Q4_K hd/d/dm/qv live across dual-accumulator c0+c1 MMA loop in cnt>8 Hot-MoE Down regresses +4.7% via register spill; use sb-outer register-lean loop (-18.7%)")))
    (pk-m64-q6k-half-sb-reg-hoist-cliff
     . ((scope . paired-k-q6k-prefill)
        (severity . block)
        (reason . "Hoisting 6 live uint ql/qh registers across 8-accumulator BM=64 BN=64 BK=64 Q6_K prefill regresses +12.3% via register-file occupancy cliff; use BK=32 3-TG/core K-major (-11.9%)")))
    (wgg-q6k-bm16-sub4-reorder-reg-spill
     . ((scope . wgg-q6k-down)
        (severity . block)
        (reason . "Reordering Q6_K sub4=0,2,1,3 with live ql+qh across MMA in BM=16 Wave Grouped GEMM Down regresses +15.0% via register pressure and introduces K-reorder FP32 drift")))
    (wgg-dn-q4k-256t-bk64-2tg-occupancy-cliff
     . ((scope . wgg-q4k-down)
        (severity . block)
        (reason . "Scaling single-weight WGG Down Q4_K to 256t BK=64 balloons SRAM from 6,656 B (4 TGs/core) to 13,056 B (2 TGs/core), losing ~14% at B=128 vs 128t BK=32 K-major sB[32][68] with sb-outer hoisted header (-10.6% to -16.0%)")))
    (pk-verify-small-bm-bk32-barrier-regression
     . ((scope . paired-k-verify-small-bm)
        (severity . block)
        (reason . "Shrinking small-batch verify MMA tiles (BM <= 16, PK-V8/PK-V16) from BK=64 to BK=32 regresses +10% to +41% by doubling threadgroup barriers and superblock header loads on small grids; use BK=64 K-major non-transposed sB[64][68] (-5.2% to -30.8%)")))
    (q4-0-gemv-packed-u16x4-unaligned-replay
     . ((scope . q4-0-gemv-decode)
        (severity . block)
        (reason . "Issuing 8-byte packed_ushort4 (uint2) loads across 18-byte (2B-aligned) Q4_0 blocks in memory-bound B=1 GEMV regresses +25.1% on Apple Silicon via unaligned LSU replay and uint->ushort shifts; keep four 2B ushort loads in mg_q4_0_zshift_blk8")))
    (iq4xs-gemv-16lane-sb2-lut-reg-spill
     . ((scope . iq4xs-gemv-decode)
        (severity . block)
        (reason . "Widening IQ4_XS B=1 GEMV from 32-lane/SB uint loads to 16-lane/SB uint2 sb2 regresses +16.3% on Apple Silicon due to 2x constant-LUT kMgIq4Nl serialization and 32 live float registers dropping occupancy; keep 32-lane mg_iq4_xs_sb")))
    (q8-0-gemv-2lane-reg-spill
     . ((scope . q8-0-gemv-decode)
        (severity . block)
        (reason . "Widening Q8_0 B=1 GEMV from 4-lane/block (2x packed_char4, mg_q8_0_blk4) to 2-lane/block (4x packed_char4) regresses +18.7% on Apple Silicon via doubled live activation/weight vectors dropping occupancy; keep 4-lane mg_q8_0_blk4")))
    (glu-b1-fused-nr4-dual-stream-spill
     . ((scope . dense-glu-decode)
        (severity . block)
        (reason . "Fusing Gate+Up B=1 GLU in a single NR=4 loop (8 live accumulators + dual Wg/Wu pointers) regresses +20.0% on Apple Silicon via register spill cliff; use 2xNR=2 single-X-load dual-stream (-10.5% Q4_K, -6.5% Q8_0, 0-ULP)")))
    (amx-bn16-kmajor-scalar-store-penalty
     . ((scope . hc-ssm-amx-bn16)
        (severity . block)
        (reason . "Converting small-BN=16 AMX tiles (sB[16][40] = 1,280 B already at max occupancy) to K-major scalar SRAM stores regresses +7.2% vs vectorized half4 N-major stores; reserve K-major sB[32][68] for BN >= 64 tiles")))
    (mv-b4-sb2-wide-x-reg-spill
     . ((scope . mv-b4-quant-decode)
        (severity . block)
        (reason . "Widening multi-vector B=2..4 quantized GEMV/mrow4 from 32-lane (b+=1) to 16-lane sb2 (b+=2) or 2-lane Q4_0 doubles live activation registers across 4 batches (64 FP32 X regs + 16 accs), regressing Q4_K +19.6%, Q5_K +25.8%, Q6_K +9.6%, Q4_0 +9.6% on Apple Silicon; keep 32-lane/4-lane lanes for B=2..4")))
    (mv-b4-inner-branch-predication-cliff
     . ((scope . mv-b4-quant-decode)
        (severity . block)
        (reason . "Keeping per-batch if (B > bi) branches inside the per-row inner K-loop of B=2..4 multi-vector GEMV/mrow4 stalls Metal LLVM instruction scheduling by +22% to +56%; zero-init inactive X lanes outside the row loop and issue unconditional FMAs while guarding final output stores by if (B > bi)")))
    (q80-grouped-cnt2-uncond-4slot-lsu-cliff
     . ((scope . moe-8slice-grouped-q8-0)
        (severity . block)
        (reason . "Unconditionally loading 4 moe_act slots (ap0..ap3) inside LSU-bound Q8_0 8-slice grouped Down when cnt <= 2 regresses +33.96% on Apple Silicon via doubled L1 activation load pressure; hoist if (cnt <= 2) outside the K-loop into branchless 2-slot vs 4-slot paths (-14.1% cnt=4, -17.0% cnt=2, 0-ULP)")))
    (dflash-q6k-16ptr-reg-spill
     . ((scope . dflash-frspec-blk-q6-k)
        (severity . block)
        (reason . "Hoisting 16 64-bit device const float* row pointers into registers in mg_dflash_frspec_blk_q6_k_b consumes 32 GPRs and regresses +3.55% at Bd=16 on Apple Silicon; index from a single base pointer xbp + ulong(min(r, bdm1)) * H inside Bd <= 8 vs Bd > 8 branchless loops (-7.0% Bd=8, -8.3% Bd=16, 0-ULP)")))
    (grouped-4float4-4slot-x-reg-spill
     . ((scope . moe-grouped-32t-quant)
        (severity . block)
        (reason . "Preloading 4 simultaneous activation slots (4 x 18 = 72 FP32 X regs) in 32-thread Q4_K/Q5_K/Q4_0 grouped MoE kernels triggers an Apple Silicon register spill cliff (+28.55% chunk2 cnt=4, +514.35% fused32); iterate in spill-free 2-slot pairs (ti += 2, 36 X regs: -30.1% dn_q4k, -30.0% gu_q4k, -24.3% dn_q5k/gu_q40) while reserving 4-slot preload for 2-float4 quants (Q6_K -62.2%, IQ4_XS -56.9%, Q8_0 -54.8%)")))
    (q40-zshift-alu-overhead-vs-half2-bias
     . ((scope . q4-0-gemv-decode)
        (severity . block)
        (reason . "The 20-ALU-op xs horizontal sum plus y0..y3 reciprocal scaling in mg_q4_0_zshift_blk8 underperforms native dual-issue FP16 half2 magic-bias -8 (h1032, mg_q4_0_h2_blk8) on Apple Silicon by +9.46% on NR=4 GEMV (-8.64% win) and +13.88% on NR=2 dual-stream Gate+Up (-12.19% win); use mg_q4_0_h2_blk8 across all 2-lane Q4_0 decode kernels")))
    (gdn-b1-16warp-float4-sram-reduction-overhead
     . ((scope . gdn-recurrence-b1)
        (severity . block)
        (reason . "Repartitioning mg_gdn_recurrence_b1 (dk=128, 512t) from 4x128 scalar columns into 16 warps x 32 float4 columns forces every thread to sum 16 float4 values (64 floats) from SRAM instead of 4 scalars, regressing +6.24% on Apple Silicon despite 8 float4 global R/W ops; keep 4x128 4-way SRAM reduction")))
    (dflash-frspec-q4-q8-bd16-zero-bar-l1-thrash
     . ((scope . dflash-frspec-blk-q4-q8)
        (severity . block)
        (reason . "Removing sA[512] threadgroup staging in mg_dflash_frspec_blk_{q4_0,q8_0}_b at Bd > 8 (Bd=16) causes 8 warps x 16 rows of unshared float4 L1 misses and register pressure, regressing +59.94% (Q4_0) and +21.26% (Q8_0) on Apple Silicon; use zero-barrier direct float4 strictly for Bd <= 8 (-20.5% to -26.7% at Bd=4) and preserve sA[512] broadcast for Bd > 8")))
    (multi-branch-quant-dequant-8row-reg-cliff
     . ((scope . moe-ind-hot-reg-quant)
        (severity . block)
        (reason . "Cloning an 8-accumulator quantized dequant loop (e.g. mg_moe_down_ind_hot_reg_q8_0 / q4_k) into 2-way or 3-way cnt branches inside one Metal PSO inflates function-wide register pressure and I-cache footprint, regressing cnt=8 by +10.39% (2-way) to +26.77% (3-way) on Apple Silicon despite winning at cnt=2; restrict in-kernel batch/count loop hoisting to lightweight <= 4-accumulator FP32 dot loops (where it wins 1.71x-2.86x across B=1..8) or dispatch separate specialized PSOs")))
    (same-abi-vec4-under-occupancy-cliff
     . ((scope . kv-compact-1d-copy)
        (severity . block)
        (reason . "Applying same-ABI 4x vectorization (c4 = c << 2; if (c4 >= stride) return) inside a small 1D element-wise copy kernel (mg_kv_compact_tree, stride=4096) shrinks active threadgroups from 16 to 4 below Apple Silicon GPU core saturation, regressing +1.13% median / +1.63% min (0.98x); reserve same-ABI vec4 for multi-pass/per-TG loops (e.g. mg_kv_super32_summarize_b half4: 2.27x-3.94x) or scale launch grid alongside vector width")))
    (q6k-half2-magic-bias-enables-nr2-x-reuse
     . ((scope . q6k-lmhead-nr2)
        (severity . block)
        (reason . "Loading X[0..B-1] twice per superblock across NR=2 rows in mg_dot2_mv8_q6_k and running 2*B threadgroup barriers in the argmax epilogue leaves 1.43x-1.53x on the table on Apple Silicon; unpack both Q6_K rows via 0-ULP FP16 magic-bias (0x64006400 - 1056.0h, keeping int8 sc in FP32 to avoid >2048 FP16 integer rounding) so both rows stay live in registers for single-pass X reuse + 1-barrier sv[32] epilogue (-30.21% B=4, -34.78% B=8)")))))

(def (resolve-metal-knowledge-ledger (physics MetalAppleSiliconPhysics.))
  +metal-knowledge-ledger+)

(def (metal-knowledge-ledger-blocked? (pattern-sym : :symbol)
                                      (physics MetalAppleSiliconPhysics.)) => :boolean
  (cond
    ((eq? pattern-sym 'm16-wks256)            (and (.@ physics forbid-m16-wks256?) #t))
    ((eq? pattern-sym 'q4gpu-doublebuf-sb)    (and (.@ physics forbid-q4gpu-doublebuf-sb?) #t))
    ((eq? pattern-sym 'q4gpu-strided-warp-sb) (and (.@ physics forbid-q4gpu-strided-warp-sb?) #t))
    ((assq pattern-sym +metal-knowledge-ledger+) #t)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 2. Single-Source-of-Truth Apple Silicon Split-K WKS Law (Target + DFlash)
;; ---------------------------------------------------------------------------

;; Authoritative hardware law shared by `runtime/wavefront/gpu-weight-arena.ss`
;; (Target) AND `runtime/epistemic-collapse/dflash-engine-state.ss` (DFlash):
;; `mg_qmm_q4gpu_wks_sk_m8` (`128t`, `BN=32`) is admitted strictly for `1 <= B <= 8`;
;; `B > 8` (`9..16`) MUST use `mg_qmm_q4gpu_sk_m16` (`256t`, `BN=64`, `2` accs).
(def (metal-splitk-wks-admissible? (eff-b : :fixnum)
                                   (physics MetalAppleSiliconPhysics.)) => :boolean
  (and (fx>= eff-b 1)
       (fx<= eff-b 8)
       (if (fx> eff-b 8)
         (not (.@ physics forbid-m16-wks256?))
         #t)))

;; ---------------------------------------------------------------------------
;; 3. Static Metal CST Hardware Physics Certification Gate
;; ---------------------------------------------------------------------------

(def (metal-sram-tier-cap-bytes (tier : :symbol)
                                (physics MetalAppleSiliconPhysics.)) => :fixnum
  (case tier
    ((high-occ-256t moe-v16 q4gpu-mma) (.@ physics high-occ-256t-sram-cap-bytes))
    ((dual-tg attn-hd128 attn-d256)    (.@ physics dual-tg-sram-cap-bytes))
    ((wide-attn attn-d512)             (.@ physics wide-attn-sram-cap-bytes))
    (else                              (.@ physics sram-bytes))))

(def (certify-metal-kernel-cst tree
                               physics: (physics MetalAppleSiliconPhysics.)
                               sram-tier: (sram-tier : :symbol := 'dual-tg)
                               tg-threads: (tg-threads : :fixnum := 256)
                               max-barriers: (max-barriers #f)
                               require-0ulp?: (require-0ulp? : :boolean := #t)
                               forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                               pattern-tags: (pattern-tags : :list := '()))
  (certify-simt-kernel-cst tree
    backend-sym: 'metal
    receipt-kind: 'metal-kernel-physics-certification
    physics: physics
    sram-tier-cap-fn: metal-sram-tier-cap-bytes
    ledger-blocked-fn: metal-knowledge-ledger-blocked?
    sram-tier: sram-tier
    tg-threads: tg-threads
    max-barriers: max-barriers
    require-0ulp?: require-0ulp?
    forbid-indirect-core?: forbid-indirect-core?
    pattern-tags: pattern-tags))

(def (certify-metal-kernel-ast ast
                               lowering: (lowering MetalTileLowering.)
                               physics: (physics MetalAppleSiliconPhysics.)
                               sram-tier: (sram-tier : :symbol := 'dual-tg)
                               tg-threads: (tg-threads : :fixnum := 256)
                               max-barriers: (max-barriers #f)
                               require-0ulp?: (require-0ulp? : :boolean := #t)
                               forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                               pattern-tags: (pattern-tags : :list := '()))
  (certify-simt-kernel-ast ast
    lowering: lowering
    backend-sym: 'metal
    receipt-kind: 'metal-kernel-physics-certification
    physics: physics
    sram-tier-cap-fn: metal-sram-tier-cap-bytes
    ledger-blocked-fn: metal-knowledge-ledger-blocked?
    sram-tier: sram-tier
    tg-threads: tg-threads
    max-barriers: max-barriers
    require-0ulp?: require-0ulp?
    forbid-indirect-core?: forbid-indirect-core?
    pattern-tags: pattern-tags))
