;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal Physics Firewall, Condition-Scoped Anti-Regression
;;; Knowledge Ledger, Single-Source Split-K Dispatch Guard, & Static CST
;;; Kernel Certification (`kernel/s-tile-lang/features/metal/firewall.ss`).
;;;
;;; Symmetric counterpart to `features/ascend/shadow-firewall.ss` so Apple
;;; Silicon SIMT/AMX kernels receive the exact same compile-time hardware
;;; physics protection as Ascend NPU kernels.
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .cc .call object?)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/audit
        "../../receipt-base.ss"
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
        (reason . "hd=128 attention allocating > 16 KiB SRAM drops to 1 TG/core (2x-3x slower than <= 16 KiB register-O BN=32)")))))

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

;; Certify a lowered Metal `c-node` CST against Apple Silicon hardware physics:
;;   1. Valid Metal CST buffer bindings (`c-tree-validate!`)
;;   2. Strict FP32 `0-ULP` accumulation cleanliness when `require-0ulp?` is `#t`
;;   3. Zero `smem-raw-missing-barrier` hazards (`c-tree-resource-report-smem-hazards`)
;;   4. Static SRAM bytes `<= metal-sram-tier-cap-bytes(sram-tier)`
;;   5. Total static barriers `<= max-barriers` when `max-barriers` is provided
;;   6. Pattern not blocked by `+metal-knowledge-ledger+`
(def (certify-metal-kernel-cst tree
                               physics: (physics MetalAppleSiliconPhysics.)
                               sram-tier: (sram-tier : :symbol := 'dual-tg)
                               tg-threads: (tg-threads : :fixnum := 256)
                               max-barriers: (max-barriers #f)
                               require-0ulp?: (require-0ulp? : :boolean := #t)
                               forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                               pattern-tags: (pattern-tags : :list := '()))
  (let* ((sram-cap  (metal-sram-tier-cap-bytes sram-tier physics))
         (valid?    (c-tree-validate! tree))
         (zero-ulp? (or (not require-0ulp?) (c-tree-audit-0ulp-clean? tree)))
         (rep       (analyze-c-tree-resources tree
                      tg-threads: tg-threads
                      max-sram-bytes: sram-cap
                      require-audit-0ulp?: require-0ulp?
                      forbid-indirect-core?: forbid-indirect-core?))
         (sram-b    (c-tree-resource-report-sram-bytes rep))
         (bars      (c-tree-resource-report-barrier-count rep))
         (hazards   (c-tree-resource-report-smem-hazards rep))
         (led-blks  (let lp ((xs pattern-tags) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((tag (car xs)))
                          (lp (cdr xs)
                              (if (metal-knowledge-ledger-blocked? tag physics)
                                (cons (list 'ledger-blocked tag) acc)
                                acc))))))
         (reasons   (append
                      (if valid? '() '(invalid-c-tree))
                      (if zero-ulp? '() '(audit-0ulp-failed))
                      (if (null? hazards) '() (list (cons 'smem-hazards hazards)))
                      (if (fx<= sram-b sram-cap) '()
                        (list (list 'sram-cliff-exceeded sram-b sram-cap sram-tier)))
                      (if (and (fixnum? max-barriers) (fx> bars max-barriers))
                        (list (list 'barrier-budget-exceeded bars max-barriers))
                        '())
                      led-blks))
         (admitted? (null? reasons)))
    (.cc ReceiptBase.
      receipt-kind:  'metal-kernel-physics-certification
      profile-id:    (.@ physics profile-id)
      sram-tier:     sram-tier
      sram-cap:      sram-cap
      sram-bytes:    sram-b
      barrier-count: bars
      zero-ulp-ok?:  zero-ulp?
      smem-hazards:  hazards
      admitted?:     admitted?
      reasons:       reasons)))

(def (certify-metal-kernel-ast ast
                               lowering: (lowering MetalTileLowering.)
                               physics: (physics MetalAppleSiliconPhysics.)
                               sram-tier: (sram-tier : :symbol := 'dual-tg)
                               tg-threads: (tg-threads : :fixnum := 256)
                               max-barriers: (max-barriers #f)
                               require-0ulp?: (require-0ulp? : :boolean := #t)
                               forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                               pattern-tags: (pattern-tags : :list := '()))
  (let* ((bid  (.@ lowering backend-id))
         (tree (tile-kernel-ast->c-tree bid ast)))
    (certify-metal-kernel-cst tree
      physics: physics
      sram-tier: sram-tier
      tg-threads: tg-threads
      max-barriers: max-barriers
      require-0ulp?: require-0ulp?
      forbid-indirect-core?: forbid-indirect-core?
      pattern-tags: pattern-tags)))
