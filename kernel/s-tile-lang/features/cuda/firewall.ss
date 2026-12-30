;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA Physics Firewall, Condition-Scoped Anti-Regression Knowledge
;;; Ledger, Zero-Hardcoding Adaptive Prefill & Tensor Core SSOT Dispatch Guards,
;;; & Static CST Kernel Certification (`kernel/s-tile-lang/features/cuda/firewall.ss`).
;;;
;;; Symmetric counterpart to `features/metal/firewall.ss` and
;;; `features/ascend/shadow-firewall.ss`, delegating CST certification mechanics
;;; to the unified SIMT firewall engine (`kernel/s-tile-lang/simt-firewall.ss`).
;;; Strictly ZERO hardcoded GPU SKU tables, ZERO C/FFI, ZERO `eval`, ZERO `Any`.

(import (only-in :clan/poo/object .@)
        "../../simt-firewall.ss"
        "./lowering.ss"
        "./physics.ss")

(export
  +cuda-knowledge-ledger+
  resolve-cuda-knowledge-ledger
  cuda-knowledge-ledger-blocked?
  cuda-tensorcore-mma-admissible?
  cuda-int8-tc-mma-admissible?
  cuda-adaptive-prefill-crossover
  cuda-select-adaptive-prefill-path-by-hw
  cuda-select-multisess-q80-tile
  cuda-select-multisess-q80-kernel-mode
  cuda-select-moe-down-grouping
  cuda-gdn-state-storage-mode
  cuda-oopp-super32-admit?
  cuda-multisess-spec-shannon-admit?
  cuda-sram-tier-cap-bytes
  certify-cuda-kernel-cst
  certify-cuda-kernel-ast
  assert-cuda-cst-admitted-for-nvrtc!)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 1. Condition-Scoped NVIDIA CUDA Anti-Regression Knowledge Ledger
;; ---------------------------------------------------------------------------

(def +cuda-knowledge-ledger+
  '((cuda-local-mem-spill-oopp
     . ((scope . cuda-oopp-gqa-decode)
        (severity . block)
        (reason . "Register-spilling OOPP GQA decode into local memory destroys L1/HBM BW; use cooperative vectorized SMEM osh <= 12 KiB")))
    (cuda-static-sram-over-48k
     . ((scope . cuda-cta-static-smem)
        (severity . block)
        (reason . "Static __shared__ exceeding 48 KiB fails default launch without opt-in attribute and collapses SM occupancy")))
    (cuda-high-occ-sram-over-12k
     . ((scope . cuda-decode-dp4a-moe-vce)
        (severity . block)
        (reason . "Decode / dp4a / MoE / VCE CTA allocating > 12 KiB static SMEM loses multi-CTA latency hiding across SM generations")))
    (cuda-tc-mma-sram-over-16k
     . ((scope . cuda-tc-mma-oopp-prefill)
        (severity . block)
        (reason . "64x64x32 TC-MMA / OOPP prefill CTA allocating > 16 KiB static SMEM degrades SM warp occupancy")))
    (cuda-tc-mma-below-cc8
     . ((scope . cuda-tc-mma-dispatch)
        (severity . block)
        (reason . "PTX mma.sync.aligned.m16n8k16 requires cc_major >= 8 and warp_size == 32; route cc_major < 8 to dp4a-oopp")))
    (cuda-uncoalesced-q8-loads
     . ((scope . cuda-dp4a-linear)
        (severity . block)
        (reason . "Scalar uncoalesced byte weight loads regress dp4a DRAM bandwidth vs 128-bit uint4 / coalesced uint32 loads")))
    (cuda-multisess-m4-weight-reread
     . ((scope . cuda-multisess-q80-linear)
        (severity . block)
        (reason . "Dispatching M4/M8 on M >= 9 re-reads dense Q8_0 / ShExp weights 2x-4x; route to single-weight-read M16 CTA (<= 12 KiB SMEM)")))
    (cuda-ungrouped-moe-l2-thrash
     . ((scope . cuda-moe-grouped-down)
        (severity . block)
        (reason . "Ungrouped Q5_K MoE down working set exceeding physical l2-cache-bytes thrashes L2; engage spillover expert grouping")))
    (cuda-stale-spec-meta-elision
     . ((scope . cuda-multisess-spec-interop)
        (severity . block)
        (reason . "Speculative K>1 waves overwriting GdnSlots/BlockTable MUST invalidate K=1 metadata elision cache to keep 0-ULP")))
    (cuda-external-flashinfer-bypass
     . ((scope . cuda-oopp-emmu-profile)
        (severity . block)
        (reason . "Third-party FlashInfer/cuBLASLt placeholders bypass native OOPP x EMMU-KV dual-view retraction & Audit0ULP")))
    (cuda-shexp-m16-reg-spill
     . ((scope . cuda-shexp-m16)
        (severity . block)
        (reason . "32-accumulator 4-row ShExp M16 & 512x per-CTA inline warp-quant spill registers; use Cooperative 2-Row x 2-Half-Batch M16 + single-pass Q8_1")))
    (cuda-grouped-q5k-nonassociative-ulp
     . ((scope . cuda-moe-grouped-down)
        (severity . block)
        (reason . "Grouped Q5_K down + reduce_topk_add alters (lane, top_k) IEEE-754 summation order (1-ULP drift); under zero-ulp-strict? keep inline-l2-q5k or associativity-exact 0-ULP grouped reduction")))
    (cuda-m16-dp4a-alu-cliff
     . ((scope . cuda-multisess-q80-linear)
        (severity . block)
        (reason . "At M >= 8, scalar __dp4a Q8_0 throttles under 72W TDP from 293 GB/s to 41-164 GB/s; use mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32 INT8 Tensor Core matching 32-elem Q8_0/Q8_1 blocks 1:1")))
    (cuda-fp16-gdn-and-oopp-super32
     . ((scope . cuda-emmu-gdn-oopp)
        (severity . block)
        (reason . "FP32 GDN pools cap 24 GiB cards at B<=12 and waste 2x HBM; FP16-store/FP32-acc EMMU GDN halves VRAM to unlock B=16..24 while native OOPP Super32 skips certified-annihilated KV pages without FlashAttention")))))

(def (resolve-cuda-knowledge-ledger (physics CudaHopperPhysics.))
  +cuda-knowledge-ledger+)

(def (cuda-knowledge-ledger-blocked? (pattern-sym : :symbol)
                                     (physics CudaHopperPhysics.)) => :boolean
  (cond
    ((eq? pattern-sym 'cuda-local-mem-spill-oopp) (and (.@ physics forbid-local-mem-spill-oopp?) #t))
    ((eq? pattern-sym 'cuda-uncoalesced-q8-loads) (and (.@ physics forbid-uncoalesced-q8-loads?) #t))
    ((eq? pattern-sym 'cuda-tc-mma-below-cc8)     (and (.@ physics forbid-tc-mma-below-cc8?) #t))
    ((assq pattern-sym +cuda-knowledge-ledger+)   #t)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 2. Zero-Hardcoding Single-Source-of-Truth CUDA Hardware Dispatch Policies
;; ---------------------------------------------------------------------------

;; Dynamic hardware capability gate for PTX `mma.sync.aligned.m16n8k16`
;; (`cc_major >= min-tensorcore-cc-major` and `warp_size == 32`; zero SKU tables).
(def (cuda-tensorcore-mma-admissible? (cc-major : :fixnum)
                                      (warp-size : :fixnum)
                                      (physics CudaHopperPhysics.)) => :boolean
  (and (fx>= cc-major (.@ physics min-tensorcore-cc-major))
       (fx= warp-size (.@ physics warp-width))))

;; Dynamic hardware capability gate for PTX `mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32`
;; (`cc_major >= min-tensorcore-cc-major` and `warp_size == 32`; exact 1:1 match to `Q8_0`/`Q8_1`).
(def (cuda-int8-tc-mma-admissible? (cc-major : :fixnum)
                                   (warp-size : :fixnum)
                                   (physics CudaHopperPhysics.)) => :boolean
  (cuda-tensorcore-mma-admissible? cc-major warp-size physics))

;; Authoritative dynamic crossover chunk size `M_cross` between `dp4a-oopp` and
;; `tc-mma-oopp`, derived strictly from probed SM count and model hidden dim `H`.
(def (cuda-adaptive-prefill-crossover (cc-major : :fixnum)
                                      (warp-size : :fixnum)
                                      (sm-count : :fixnum)
                                      (hidden-dim : :fixnum)
                                      (physics CudaHopperPhysics.)) => :fixnum
  (if (not (cuda-tensorcore-mma-admissible? cc-major warp-size physics))
    0
    (let* ((sms (fxmax 16 sm-count))
           (hd  (fxmax 16 (fxquotient (fxmax 256 hidden-dim) 64)))
           (raw (fxquotient (fx* 32 sms) hd))
           (r16 (fx* (fxquotient (fx+ raw 15) 16) 16)))
      (fxmin 128 (fxmax 32 r16)))))

;; Authoritative dynamic chunked prefill path selector: `'tc-mma-oopp` iff
;; hardware supports Tensor Core MMA and `chunk-m >= M_cross`, else `'dp4a-oopp`.
(def (cuda-select-adaptive-prefill-path-by-hw (cc-major : :fixnum)
                                              (warp-size : :fixnum)
                                              (sm-count : :fixnum)
                                              (hidden-dim : :fixnum)
                                              (chunk-m : :fixnum)
                                              (physics CudaHopperPhysics.)) => :symbol
  (let ((mc (cuda-adaptive-prefill-crossover cc-major warp-size sm-count hidden-dim physics)))
    (if (and (fx> mc 0) (fx>= chunk-m mc))
      'tc-mma-oopp
      'dp4a-oopp)))

;; Authoritative single-weight-read multi-session `Q8_0` / `ShExp` tile selector,
;; bounded strictly by probed `high-occ-cta-sram-cap-bytes` (ZERO GPU SKU tables):
;;   - `M <= 4`  -> `'m4`
;;   - `5..8`    -> `'m8`  (requires `>= 4 KiB` high-occ SMEM budget)
;;   - `M >= 9`  -> `'m16` (requires `>= 8 KiB` high-occ SMEM budget, else `'m8`)
(def (cuda-select-multisess-q80-tile (m-rows : :fixnum)
                                     (physics CudaHopperPhysics.)) => :symbol
  (let ((cap (.@ physics high-occ-cta-sram-cap-bytes)))
    (cond
      ((fx<= m-rows 4) 'm4)
      ((and (fx>= m-rows 9) (fx>= cap 8192)) 'm16)
      ((fx>= cap 4096) 'm8)
      (else 'm4))))

;; Authoritative multi-session `Q8_0` / `ShExp` kernel execution mode:
;; selects `'tc-int8-m24` (`mma.sync.aligned.m16n8k32`, `484 TOPS` Ada / Hopper)
;; whenever `M >= 5`, hardware supports INT8 TC MMA (`cc_major >= 8`), and SMEM
;; budget admits the `6.38 KiB` `wsh + q8sh` CTA; otherwise falls back cleanly to
;; `dp4a` `'m4`/`'m8`/`'m16` (ZERO GPU SKU hardcoding).
(def (cuda-select-multisess-q80-kernel-mode (m-rows : :fixnum)
                                            (physics CudaHopperPhysics.)
                                            allow-tc-int8?: (allow-tc? : :boolean := #t)) => :symbol
  (let ((cap  (.@ physics high-occ-cta-sram-cap-bytes))
        (cmaj (.@ physics cc-major))
        (ww   (.@ physics warp-width)))
    (if (and allow-tc?
             (fx>= m-rows 5)
             (fx>= cap 8192)
             (cuda-int8-tc-mma-admissible? cmaj ww physics))
      'tc-int8-m24
      (cuda-select-multisess-q80-tile m-rows physics))))

;; Authoritative L2-physics + 0-ULP spillover expert-grouped `Q5_K` MoE Down selector:
;; admits `'grouped-q5k-0ulp` whenever associativity-exact 0-ULP grouped reduction is
;; wired and `nslots >= 32`; preserves backward-compatible `'inline-l2-q5k` vs
;; `'grouped-q5k-spillover` behavior when `grouped-0ulp-ready?` is `#f`.
(def (cuda-select-moe-down-grouping (nslots : :fixnum)
                                    (exp-down-bytes : :fixnum)
                                    (physics CudaHopperPhysics.)
                                    zero-ulp-strict?: (zero-ulp-strict? : :boolean := #t)
                                    grouped-0ulp-ready?: (g0? : :boolean := #f)) => :symbol
  (let ((l2-cap (.@ physics l2-cache-bytes)))
    (cond
      ((and g0? (fx>= nslots 32)) 'grouped-q5k-0ulp)
      ((and (not zero-ulp-strict?)
            (fx>= nslots 64)
            (> (* (fxquotient nslots 2) exp-down-bytes) l2-cap))
       'grouped-q5k-spillover)
      (else 'inline-l2-q5k))))

;; Dynamic `EMMU` GDN state storage tier selector (ZERO GPU SKU hardcoding):
;; chooses `'fp16-emmu-store` (FP16 storage / FP32 register accumulation, halving VRAM
;; and GDN HBM bandwidth) whenever `n-sessions > 8` or FP32 slots exceed 60% of free VRAM.
(def (cuda-gdn-state-storage-mode (vram-free-bytes : :integer)
                                  (n-sessions : :fixnum)
                                  (gdn-slot-f32-bytes : :integer)) => :symbol
  (let ((fp32-total (* (fx+ n-sessions 1) gdn-slot-f32-bytes)))
    (if (or (fx> n-sessions 8)
            (> (* fp32-total 10) (* (max 1 vram-free-bytes) 6)))
      'fp16-emmu-store
      'fp32-store)))

;; Native `OOPP x EMMU-KV` Super32 outward-interval screening admission gate
;; (ZERO FlashAttention: admits whenever sequence spans >= 4 pages and cutoff > 0).
(def (cuda-oopp-super32-admit? (seq-len : :fixnum) (cert-cutoff : :flonum)) => :boolean
  (and (fx>= seq-len 64) (flfinite? cert-cutoff) (fl> cert-cutoff 0.0)))

;; Exact Shannon multi-session x speculative breakeven gate:
;; admits `K > 1` wave iff expected draft hits yield net extra tokens over `B` (`hits * (K - 1) > B`).
(def (cuda-multisess-spec-shannon-admit? (hits : :fixnum)
                                         (batch-b : :fixnum)
                                         (draft-k : :fixnum)) => :boolean
  (and (fx>= batch-b 1)
       (fx>= draft-k 2)
       (fx> (fx* hits (fx- draft-k 1)) batch-b)))

;; ---------------------------------------------------------------------------
;; 3. Static CUDA CST Hardware Physics Certification Gate
;; ---------------------------------------------------------------------------

(def (cuda-sram-tier-cap-bytes (tier : :symbol)
                               (physics CudaHopperPhysics.)) => :fixnum
  (case tier
    ((high-occ-cta decode-dp4a moe-dp4a vce-lmhead) (.@ physics high-occ-cta-sram-cap-bytes))
    ((tc-mma dual-cta oopp-attn dual-tg)            (.@ physics tc-mma-cta-sram-cap-bytes))
    ((static-default)                               (.@ physics default-static-sram-cap-bytes))
    ((optin)                                        (.@ physics optin-cta-sram-cap-bytes))
    (else                                           (.@ physics default-static-sram-cap-bytes))))

(def (certify-cuda-kernel-cst tree
                              physics: (physics CudaHopperPhysics.)
                              sram-tier: (sram-tier : :symbol := 'tc-mma)
                              tg-threads: (tg-threads : :fixnum := 256)
                              max-barriers: (max-barriers #f)
                              require-0ulp?: (require-0ulp? : :boolean := #t)
                              forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                              pattern-tags: (pattern-tags : :list := '()))
  (certify-simt-kernel-cst tree
    backend-sym: 'cuda
    receipt-kind: 'cuda-kernel-physics-certification
    physics: physics
    sram-tier-cap-fn: cuda-sram-tier-cap-bytes
    ledger-blocked-fn: cuda-knowledge-ledger-blocked?
    sram-tier: sram-tier
    tg-threads: tg-threads
    max-barriers: max-barriers
    require-0ulp?: require-0ulp?
    forbid-indirect-core?: forbid-indirect-core?
    pattern-tags: pattern-tags))

(def (certify-cuda-kernel-ast ast
                              lowering: (lowering CudaTileLowering.)
                              physics: (physics CudaHopperPhysics.)
                              sram-tier: (sram-tier : :symbol := 'tc-mma)
                              tg-threads: (tg-threads : :fixnum := 256)
                              max-barriers: (max-barriers #f)
                              require-0ulp?: (require-0ulp? : :boolean := #t)
                              forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                              pattern-tags: (pattern-tags : :list := '()))
  (certify-simt-kernel-ast ast
    lowering: lowering
    backend-sym: 'cuda
    receipt-kind: 'cuda-kernel-physics-certification
    physics: physics
    sram-tier-cap-fn: cuda-sram-tier-cap-bytes
    ledger-blocked-fn: cuda-knowledge-ledger-blocked?
    sram-tier: sram-tier
    tg-threads: tg-threads
    max-barriers: max-barriers
    require-0ulp?: require-0ulp?
    forbid-indirect-core?: forbid-indirect-core?
    pattern-tags: pattern-tags))

;; Proof-carrying pre-NVRTC admission gate: certifies a lowered CUDA CST against
;; live hardware physics BEFORE compiling via NVRTC; fails closed on any SMEM
;; occupancy cliff, `Audit0ULP` violation, SMEM RAW hazard, or ledger block.
(def (assert-cuda-cst-admitted-for-nvrtc! (id : :symbol)
                                          tree
                                          (physics CudaHopperPhysics.)
                                          sram-tier: (sram-tier : :symbol := 'high-occ-cta)
                                          tg-threads: (tg-threads : :fixnum := 256)
                                          max-barriers: (max-barriers #f)
                                          require-0ulp?: (require-0ulp? : :boolean := #t)
                                          pattern-tags: (pattern-tags : :list := '()))
  (let ((rec (certify-cuda-kernel-cst tree
               physics: physics
               sram-tier: sram-tier
               tg-threads: tg-threads
               max-barriers: max-barriers
               require-0ulp?: require-0ulp?
               pattern-tags: pattern-tags)))
    (unless (.@ rec admitted?)
      (error "s-tile-lang +cuda pre-NVRTC physics firewall rejected CST"
             id (.@ rec profile-id) (.@ rec sram-bytes) (.@ rec sram-cap) (.@ rec reasons)))
    rec))
