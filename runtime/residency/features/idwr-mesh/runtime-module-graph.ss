;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
;;;
;;; NixOS-Style Declarative Feature Module Composition for Live IDWR Serving.
;;;
;;; Unifies cross-module coupling across:
;;;   - `inram-strided`        (Full-residency zero-copy 1-CB MoE)
;;;   - `oopp-prefill`         (Pyramidal compaction + 2048 super-wave prefill)
;;;   - `idwr-tape-prewarm`    (B=320 OOPP warm-prime + comp?=#t tape closure)
;;;   - `idwr-context-folding` (ICS Org-GQL folding + bounded archive grounding)
;;;   - `jacobi-lookahead`     (Unified multi-branch speculative wave driver)
;;;   - `native-blk40-mtp`     (Zero-duplicate-weight shared-mmap GGUF MTP)
;;;   - `dflash-speculation`   (Block-diffusion drafter, mutually exclusive with MTP)
;;;   - `wave-cert-governor`   (BoundedKl calm prose + 0-wave ZeroUlp span guard)
;;;   - `dynamical-stability`  (Abliterated phase-space & CJK recurrence guard)
;;;
;;; Bound 1-to-1 with `dev/proofs/lean/Wavefront/PrefillRooflineAndDecodeVelocitySafety.lean`
;;; (`nixos_feature_module_priority_lattice_sound`, `oopp_4k_8k_prewarm_closure_sound`,
;;; `shared_mmap_native_mtp_admission_sound`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model-name hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/protocols/syntax)

(export
  +idwr-shared-mmap-mtp-min-avail-mib+
  +idwr-decoupled-mtp-kv-floor-mib+
  +idwr-oopp-tail-len+
  +idwr-cold-topology-options+
  four-stratum-ledger-feasible?
  four-stratum-avail-for-s2-mib
  four-stratum-use-inram?
  four-stratum-stage-mib
  four-stratum-hot-core-mib
  four-stratum-cbf-margin-mib
  build-idwr-runtime-module-specs
  resolve-idwr-runtime-module-plan
  idwr-plan-warm-prime-batch
  idwr-plan-prewarm-oopp-compacted?
  idwr-plan-prefill-chunk-cap
  idwr-plan-prewarm-moe-tmp-batch
  idwr-plan-prewarm-token-batch-cap
  idwr-plan-mtp-min-avail-mib
  idwr-plan-aux-drafter-kind
  idwr-plan-decode-cert-floor-rank
  idwr-plan-legacy-slab-reconcile?
  idwr-plan-warm-full-splitk?
  idwr-plan-decouple-slab-cert-bridge?
  idwr-plan-stratum2-regime
  idwr-plan-hot-core-mib
  idwr-plan-staging-mib
  idwr-plan-cbf-margin-mib
  idwr-plan-hot-reload-safe?
  idwr-plan->summary-alist
  idwr-plan->json-hash
  IdwrRuntimeModuleGraph.)

(def +idwr-shared-mmap-mtp-min-avail-mib+ 4096)
(def +idwr-decoupled-mtp-kv-floor-mib+    256)
(def +idwr-oopp-tail-len+                 256)
(def +idwr-cold-topology-options+
  '(stratum2-regime engram-resident-mib capsule-coalesce-kb))

;; Pure Lean-bound Four-Stratum Thermodynamic Ledger & Discrete CBF `h(x_t) >= 0`
;; (1-to-1 with `four_stratum_thermodynamic_cbf_and_stratum2_dispatch_sound`):
;;   - Stratum 0: `spine-mib` (pinned attention + shared experts + FP32 GDN gates + LM-head)
;;   - Stratum 1: `engram-resident-mib = 0` (Zero-RAM N-gram Engram / cold PLE row gather)
;;   - Stratum 3: `emuu-cap-mib <= 240` (EMUU-KV + OOPP + GDN Tree-WY algebraic cap)
;;   - Stratum 2: switches cleanly between `inram-strided` (`0` staging!) when full routed
;;     experts fit `uma-ceiling - (os-floor + spine + emuu)` and `overram-capsule-ring`
;;     (`<= 128 MiB` 16-slot ExpertCapsule staging + Fisher Hot-Core waterfill) otherwise.
(def (four-stratum-ledger-feasible?
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)) => :boolean
  (fx<= (fx+ os-floor-mib (fx+ spine-mib emuu-mib)) uma-mib))

(def (four-stratum-avail-for-s2-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)) => :fixnum
  (let ((base (fx+ os-floor-mib (fx+ spine-mib emuu-mib))))
    (if (fx<= base uma-mib) (fx- uma-mib base) 0)))

(def (four-stratum-use-inram?
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)) => :boolean
  (and (four-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
       (fx> routed-full-mib 0)
       (fx<= routed-full-mib (four-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib))))

(def (four-stratum-stage-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)) => :fixnum
  (cond
    ((four-stratum-use-inram? uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib) 0)
    ((four-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
     (fxmin 128 (four-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib)))
    (else 0)))

(def (four-stratum-hot-core-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)) => :fixnum
  (cond
    ((four-stratum-use-inram? uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib) routed-full-mib)
    ((four-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
     (fx- (four-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib)
          (four-stratum-stage-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib)))
    (else 0)))

(def (four-stratum-cbf-margin-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)) => :fixnum
  (fx- uma-mib
       (fx+ os-floor-mib
            (fx+ spine-mib
                 (fx+ emuu-mib
                      (fx+ (four-stratum-hot-core-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib)
                           (four-stratum-stage-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib)))))))

;; Build the canonical NixOS-style list of `feature-module-spec` declarations for
;; the live serving host given observed hardware/session capabilities.
(def (build-idwr-runtime-module-specs
       inram-strided?:    (inram? : :boolean := #f)
       oopp-enabled?:     (oopp? : :boolean := #t)
       prewarm-enabled?:  (prewarm? : :boolean := #t)
       ics-enabled?:      (ics? : :boolean := #t)
       jacobi-enabled?:   (jacobi? : :boolean := #t)
       has-nextn-mtp?:    (has-mtp? : :boolean := #f)
       has-dflash-ckpt?:  (has-df? : :boolean := #f)
       mtp-slice-mmap?:   (mtp-slice? : :boolean := #t)
       avail-ram-mib:     (avail-mib : :fixnum := 8192)
       swap-used-mib:     (swap-mib : :fixnum := 0)
       pressure-level:    (prs : :fixnum := 0)
       abliterated?:      (ablit? : :boolean := #f)
       mtp-min-avail-mib: (mtp-min : :fixnum := +idwr-decoupled-mtp-kv-floor-mib+)
       default-pf-cap:    (def-pf-cap : :fixnum := 512)
       min-gg-batch:      (min-gg : :fixnum := 8)
       uma-ceiling-mib:   (uma-mib : :fixnum := 32768)
       os-floor-mib:      (os-floor : :fixnum := 6144)
       spine-mib:         (spine-m : :fixnum := 2560)
       emuu-cap-mib:      (emuu-m : :fixnum := 240)
       routed-full-mib:   (routed-m : :fixnum := 19200)
       engram-disk-mib:   (engram-m : :fixnum := 0)) => :list
  (let* ((eff-mtp-min (if mtp-slice?
                        (fxmax +idwr-decoupled-mtp-kv-floor-mib+ mtp-min)
                        +idwr-shared-mmap-mtp-min-avail-mib+))
         (mtp-on?     (and jacobi? has-mtp? mtp-slice?
                           (fx< prs 2)
                           (fx>= avail-mib eff-mtp-min)))
         (dflash-on?  (and jacobi? has-df? (not mtp-on?)))
         (legacy-on?  (not inram?))
         (warm-pb     (cond
                        ((and inram? oopp?) (fxmax 320 min-gg))
                        (inram?             (fxmax 64 min-gg))
                        (else               4)))
         (pf-cap      (cond
                        (inram?
                         (if (fx<= prs 1)
                           (if oopp? 2048 1024)
                           64))
                        (else
                         (if (fx= prs 0) def-pf-cap 64))))
         (moe-tmp-b   (if inram? (fxmin 1024 (fxmax 64 pf-cap)) 64)))
    (list
      ;; 1. Core In-RAM Zero-Copy Contiguous Strided 1-CB MoE
      (make-feature-module-spec
        'inram-strided inram? '() '(legacy-overram-slab)
        `((legacy-slab-reconcile  ,+feature-opt-prio-derived+ #f)
          (decode-cert-floor-rank ,+feature-opt-prio-derived+ 0)
          (prefill-chunk-cap      ,+feature-opt-prio-default+ 1024)
          (prewarm-moe-tmp-batch  ,+feature-opt-prio-derived+ ,moe-tmp-b)
          (prewarm-token-cap      ,+feature-opt-prio-default+ 1024)
          (warm-prime-batch       ,+feature-opt-prio-default+ ,(fxmax 64 min-gg))
          (warm-full-splitk       ,+feature-opt-prio-derived+ #t)
          (decouple-slab-cert-bridge ,+feature-opt-prio-derived+ #t))
        `((inram-no-legacy-slab
            ,(lambda (p) (not (feature-module-plan-option p 'legacy-slab-reconcile #f)))
            "inram-strided forbids legacy Over-RAM slab reconciliation")))

      ;; 2. Legacy Over-RAM Two-Tier Slab Driver (mutually exclusive with inram-strided)
      (make-feature-module-spec
        'legacy-overram-slab legacy-on? '() '(inram-strided)
        `((legacy-slab-reconcile  ,+feature-opt-prio-default+ #t)
          (decode-cert-floor-rank ,+feature-opt-prio-default+ 1)
          (prefill-chunk-cap      ,+feature-opt-prio-default+ ,pf-cap)
          (prewarm-moe-tmp-batch  ,+feature-opt-prio-default+ 64)
          (prewarm-token-cap      ,+feature-opt-prio-default+ 64)
          (warm-prime-batch       ,+feature-opt-prio-default+ 4))
        '())

      ;; 3. OOPP Pyramidal Prefill Compaction & 2048 Super-Wave Coupling
      (make-feature-module-spec
        'oopp-prefill oopp? '() '()
        (if inram?
          `((prefill-chunk-cap      ,+feature-opt-prio-derived+ ,pf-cap)
            (prewarm-token-cap      ,+feature-opt-prio-derived+ 2048)
            (prewarm-oopp-compacted ,+feature-opt-prio-derived+ #t)
            (warm-prime-batch       ,+feature-opt-prio-derived+ ,warm-pb))
          `((prewarm-oopp-compacted ,+feature-opt-prio-default+ #f)))
        `((oopp-inram-superwave-cap
            ,(lambda (p)
               (let ((cap (:- (feature-module-plan-option p 'prefill-chunk-cap 64) :fixnum))
                     (mt  (:- (feature-module-plan-option p 'prewarm-moe-tmp-batch 64) :fixnum)))
                 (and (fx<= cap 2048) (fx<= mt 1024))))
            "prefill-chunk-cap <= 2048 and moe-tmp-batch <= 1024")))

      ;; 4. Compile-Only Zero-Recompile Tape Prewarm (coupled to In-RAM + OOPP!)
      (make-feature-module-spec
        'idwr-tape-prewarm prewarm? '() '()
        `((prewarm-oopp-compacted ,+feature-opt-prio-default+ #f))
        `((prewarm-oopp-4k-closure
            ,(lambda (p)
               (or (not (and (feature-module-plan-enabled? p 'inram-strided)
                             (feature-module-plan-enabled? p 'oopp-prefill)))
                   (and (fx> (:- (feature-module-plan-option p 'warm-prime-batch 4) :fixnum) +idwr-oopp-tail-len+)
                        (and (feature-module-plan-option p 'prewarm-oopp-compacted #f) #t))))
            "inram-strided + oopp-prefill requires warm-prime-batch > 256 and comp?=#t tape prewarm")))

      ;; 5. ICS Org-GQL Context Folding & Bounded Salient Archive Grounding
      (make-feature-module-spec
        'idwr-context-folding ics? '() '()
        `((ics-archive-max-snippets ,+feature-opt-prio-default+ 3)
          (ics-archive-max-chars    ,+feature-opt-prio-default+ 2048))
        `((ics-ring-floor
            ,(lambda (p) (fx>= (:- (feature-module-plan-option p 'prefill-chunk-cap 64) :fixnum) 64))
            "ICS context folding requires prefill-chunk-cap >= 64")))

      ;; 6. Unified Jacobi / Tree-Grammar Speculative Wave Session
      (make-feature-module-spec
        'jacobi-lookahead jacobi? '() '()
        `((aux-drafter-kind  ,+feature-opt-prio-default+ none)
          (mtp-min-avail-mib ,+feature-opt-prio-default+ 24576))
        '())

      ;; 7. Decoupled `bit-62` Per-Tensor Zero-Copy MMap Native `blk.40` MTP (`RED-NEG-PRDV-35A`):
      ;;    maps strictly MTP's ~22 active tensors (0 whole-file ResidencySet wiring, ~49 MiB KV+scratch!).
      (make-feature-module-spec
        'native-blk40-mtp mtp-on? '(jacobi-lookahead) '(dflash-speculation)
        `((aux-drafter-kind  ,+feature-opt-prio-derived+ native-blk40-mtp)
          (mtp-min-avail-mib ,+feature-opt-prio-derived+ ,eff-mtp-min)
          (mtp-slice-mmap    ,+feature-opt-prio-force+   #t)
          (mtp-rollout-cap   ,+feature-opt-prio-derived+ 2))
        `((mtp-slice-isolated-mmap
            ,(lambda (p)
               (let ((mm (:- (feature-module-plan-option p 'mtp-min-avail-mib 24576) :fixnum)))
                 (and (feature-module-plan-option p 'mtp-slice-mmap #f)
                      (fx< prs 2)
                      (fx>= mm +idwr-decoupled-mtp-kv-floor-mib+)
                      (fx>= avail-mib mm))))
            "native-blk40-mtp requires bit-62 slice-isolated MMap, non-critical pressure, and >= 256 MiB KV scratch")))

      ;; 8. Block-Diffusion DFlash Drafter (mutually exclusive with native MTP)
      (make-feature-module-spec
        'dflash-speculation dflash-on? '(jacobi-lookahead) '(native-blk40-mtp)
        `((aux-drafter-kind ,+feature-opt-prio-derived+ dflash-speculation))
        '())

      ;; 9. Closed-Loop Entropy Certificate Governor (protected spans always ZeroUlpExact = 2)
      (make-feature-module-spec
        'wave-cert-governor #t '() '()
        `((protected-span-cert-rank ,+feature-opt-prio-force+ 2))
        `((protected-span-zero-ulp
            ,(lambda (p) (fx= (:- (feature-module-plan-option p 'protected-span-cert-rank 0) :fixnum) 2))
            "protected spans must strictly enforce ZeroUlpExact (rank 2)")))

      ;; 10. Profile-Driven Dynamical Stability (auto-enabled for abliterated/uncensored models)
      (make-feature-module-spec
        'dynamical-stability ablit? '() '()
        `((abliterated-loop-guard ,+feature-opt-prio-derived+ #t))
        '())

      ;; 11. Four-Stratum Thermodynamic Residency & Discrete CBF (`h(x_t) >= 0`) Open-Recursion Module
      (make-feature-module-spec
        'four-stratum-ledger #t '() '()
        `((uma-ceiling-mib        ,+feature-opt-prio-default+ ,uma-mib)
          (os-floor-mib           ,+feature-opt-prio-default+ ,os-floor)
          (spine-mib              ,+feature-opt-prio-default+ ,spine-m)
          (emuu-cap-mib           ,+feature-opt-prio-default+ ,(fxmin 240 (fxmax 0 emuu-m)))
          (routed-full-mib        ,+feature-opt-prio-default+ ,routed-m)
          (engram-disk-mib        ,+feature-opt-prio-default+ ,engram-m)
          (engram-resident-mib    ,+feature-opt-prio-force+   0)
          (capsule-coalesce-kb    ,+feature-opt-prio-default+ 16)
          (stratum2-regime        ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (if (four-stratum-use-inram?
                      (:- (feature-module-plan-option p 'uma-ceiling-mib 32768) :fixnum)
                      (:- (feature-module-plan-option p 'os-floor-mib 6144) :fixnum)
                      (:- (feature-module-plan-option p 'spine-mib 2560) :fixnum)
                      (:- (feature-module-plan-option p 'emuu-cap-mib 240) :fixnum)
                      (:- (feature-module-plan-option p 'routed-full-mib 19200) :fixnum))
                  'inram-strided
                  'overram-capsule-ring))))
          (stratum2-staging-mib   ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-stage-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib 32768) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib 6144) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib 2560) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib 240) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib 19200) :fixnum)))))
          (stratum2-hot-core-mib  ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-hot-core-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib 32768) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib 6144) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib 2560) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib 240) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib 19200) :fixnum)))))
          (cbf-margin-mib         ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-cbf-margin-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib 32768) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib 6144) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib 2560) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib 240) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib 19200) :fixnum))))))
        `((four-stratum-cbf-no-swap
            ,(lambda (p)
               (and (fx= (:- (feature-module-plan-option p 'engram-resident-mib 1) :fixnum) 0)
                    (fx<= (:- (feature-module-plan-option p 'emuu-cap-mib 999) :fixnum) 240)
                    (fx>= (:- (feature-module-plan-option p 'cbf-margin-mib -1) :fixnum) 0)))
            "Four-Stratum ledger must satisfy engram-resident=0, emuu<=240 MiB, and discrete CBF h(x_t)>=0"))))))

(def (resolve-idwr-runtime-module-plan
       inram-strided?:    (inram? : :boolean := #f)
       oopp-enabled?:     (oopp? : :boolean := #t)
       prewarm-enabled?:  (prewarm? : :boolean := #t)
       ics-enabled?:      (ics? : :boolean := #t)
       jacobi-enabled?:   (jacobi? : :boolean := #t)
       has-nextn-mtp?:    (has-mtp? : :boolean := #f)
       has-dflash-ckpt?:  (has-df? : :boolean := #f)
       mtp-slice-mmap?:   (mtp-slice? : :boolean := #t)
       avail-ram-mib:     (avail-mib : :fixnum := 8192)
       swap-used-mib:     (swap-mib : :fixnum := 0)
       pressure-level:    (prs : :fixnum := 0)
       abliterated?:      (ablit? : :boolean := #f)
       mtp-min-avail-mib: (mtp-min : :fixnum := +idwr-decoupled-mtp-kv-floor-mib+)
       default-pf-cap:    (def-pf-cap : :fixnum := 512)
       min-gg-batch:      (min-gg : :fixnum := 8)
       uma-ceiling-mib:   (uma-mib : :fixnum := 32768)
       os-floor-mib:      (os-floor : :fixnum := 6144)
       spine-mib:         (spine-m : :fixnum := 2560)
       emuu-cap-mib:      (emuu-m : :fixnum := 240)
       routed-full-mib:   (routed-m : :fixnum := 19200)
       engram-disk-mib:   (engram-m : :fixnum := 0)) => feature-module-plan
  (eval-feature-module-graph!
    (build-idwr-runtime-module-specs
      inram-strided?: inram?
      oopp-enabled?: oopp?
      prewarm-enabled?: prewarm?
      ics-enabled?: ics?
      jacobi-enabled?: jacobi?
      has-nextn-mtp?: has-mtp?
      has-dflash-ckpt?: has-df?
      mtp-slice-mmap?: mtp-slice?
      avail-ram-mib: avail-mib
      swap-used-mib: swap-mib
      pressure-level: prs
      abliterated?: ablit?
      mtp-min-avail-mib: mtp-min
      default-pf-cap: def-pf-cap
      min-gg-batch: min-gg
      uma-ceiling-mib: uma-mib
      os-floor-mib: os-floor
      spine-mib: spine-m
      emuu-cap-mib: emuu-m
      routed-full-mib: routed-m
      engram-disk-mib: engram-m)))

(def (idwr-plan-warm-prime-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'warm-prime-batch 4) :fixnum))

(def (idwr-plan-prewarm-oopp-compacted? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'prewarm-oopp-compacted #f) #t))

(def (idwr-plan-prefill-chunk-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prefill-chunk-cap 512) :fixnum))

(def (idwr-plan-prewarm-moe-tmp-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prewarm-moe-tmp-batch 64) :fixnum))

(def (idwr-plan-prewarm-token-batch-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prewarm-token-cap 64) :fixnum))

(def (idwr-plan-mtp-min-avail-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'mtp-min-avail-mib +idwr-shared-mmap-mtp-min-avail-mib+) :fixnum))

(def (idwr-plan-aux-drafter-kind (plan : feature-module-plan)) => :symbol
  (:- (feature-module-plan-option plan 'aux-drafter-kind 'none) :symbol))

(def (idwr-plan-decode-cert-floor-rank (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'decode-cert-floor-rank 1) :fixnum))

(def (idwr-plan-legacy-slab-reconcile? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'legacy-slab-reconcile #t) #t))

;; Pure Lean-bound In-RAM Split-K prewarm decoupling (`inram_warm_full_splitk_and_hook_order_closure_sound`):
;; returns `#t` whenever `inram-strided` is enabled OR `allow-sync-pack?` is `#t`.
(def (idwr-plan-warm-full-splitk? (plan : feature-module-plan) (allow-sync-pack? : :boolean := #f)) => :boolean
  (or allow-sync-pack?
      (and (feature-module-plan-option plan 'warm-full-splitk #f) #t)))

;; Pure Lean-bound In-RAM slab cert-bridge decoupling (`inram_decoupled_slab_bridge_and_dflash_tau_priors_sound`):
;; In-RAM Strided models hold 100% of experts resident in UMA (0 Tier-2 staging copies);
;; decoupling `slab-drv-opt` in non-thinking `BoundedKl` mode avoids 20-30x benign prose morphs,
;; `+35` `ind-cache` misses, and `DFlash` canary starvation while keeping thinking/ZeroUlp coupled.
(def (idwr-plan-decouple-slab-cert-bridge?
       (plan : feature-module-plan)
       (thinking? : :boolean := #f)
       (caller-floor-rank : :fixnum := 0)) => :boolean
  (and (feature-module-plan-option plan 'decouple-slab-cert-bridge #f)
       (not thinking?)
       (fx= caller-floor-rank 0)))

(def (idwr-plan-stratum2-regime (plan : feature-module-plan)) => :symbol
  (:- (feature-module-plan-option plan 'stratum2-regime 'overram-capsule-ring) :symbol))

(def (idwr-plan-hot-core-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'stratum2-hot-core-mib 0) :fixnum))

(def (idwr-plan-staging-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'stratum2-staging-mib 0) :fixnum))

(def (idwr-plan-cbf-margin-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cbf-margin-mib 0) :fixnum))

(def (idwr-plan-hot-reload-safe?
       (old-plan : feature-module-plan)
       (new-plan : feature-module-plan)) => :boolean
  (null? (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ old-plan new-plan)))

(def (idwr-plan->summary-alist (plan : feature-module-plan)) => :list
  `((enabled-modules . ,(feature-module-plan-enabled-ids plan))
    (aux-drafter-kind . ,(idwr-plan-aux-drafter-kind plan))
    (prefill-chunk-cap . ,(idwr-plan-prefill-chunk-cap plan))
    (warm-prime-batch . ,(idwr-plan-warm-prime-batch plan))
    (warm-full-splitk? . ,(idwr-plan-warm-full-splitk? plan #f))
    (decouple-slab-cert-bridge? . ,(idwr-plan-decouple-slab-cert-bridge? plan #f 0))
    (prewarm-oopp-compacted? . ,(idwr-plan-prewarm-oopp-compacted? plan))
    (legacy-slab-reconcile? . ,(idwr-plan-legacy-slab-reconcile? plan))
    (stratum2-regime . ,(idwr-plan-stratum2-regime plan))
    (stratum2-hot-core-mib . ,(idwr-plan-hot-core-mib plan))
    (stratum2-staging-mib . ,(idwr-plan-staging-mib plan))
    (cbf-margin-mib . ,(idwr-plan-cbf-margin-mib plan))))

(def (idwr-plan->json-hash (plan : feature-module-plan))
  (list->hash-table
    `(("ok"                       . ,(feature-module-plan-assertions-ok? plan))
      ("enabled_modules"          . ,(map symbol->string (feature-module-plan-enabled-ids plan)))
      ("aux_drafter_kind"         . ,(symbol->string (idwr-plan-aux-drafter-kind plan)))
      ("prefill_chunk_cap"        . ,(idwr-plan-prefill-chunk-cap plan))
      ("warm_prime_batch"         . ,(idwr-plan-warm-prime-batch plan))
      ("warm_full_splitk"         . ,(idwr-plan-warm-full-splitk? plan #f))
      ("decouple_slab_cert_bridge" . ,(idwr-plan-decouple-slab-cert-bridge? plan #f 0))
      ("prewarm_oopp_compacted"   . ,(idwr-plan-prewarm-oopp-compacted? plan))
      ("legacy_slab_reconcile"    . ,(idwr-plan-legacy-slab-reconcile? plan))
      ("stratum2_regime"          . ,(symbol->string (idwr-plan-stratum2-regime plan)))
      ("stratum2_hot_core_mib"    . ,(idwr-plan-hot-core-mib plan))
      ("stratum2_staging_mib"     . ,(idwr-plan-staging-mib plan))
      ("engram_resident_mib"      . ,(:- (feature-module-plan-option plan 'engram-resident-mib 0) :fixnum))
      ("emuu_cap_mib"             . ,(:- (feature-module-plan-option plan 'emuu-cap-mib 240) :fixnum))
      ("cbf_margin_mib"           . ,(idwr-plan-cbf-margin-mib plan))
      ("cold_topology_options"    . ,(map symbol->string +idwr-cold-topology-options+)))))

(.def (IdwrRuntimeModuleGraph. self [])
  role:                   'nixos-declarative-idwr-module-graph
  build-specs:            build-idwr-runtime-module-specs
  resolve-plan:           resolve-idwr-runtime-module-plan
  warm-prime-batch:       idwr-plan-warm-prime-batch
  prewarm-oopp-compacted?: idwr-plan-prewarm-oopp-compacted?
  prefill-chunk-cap:      idwr-plan-prefill-chunk-cap
  prewarm-moe-tmp-batch:  idwr-plan-prewarm-moe-tmp-batch
  prewarm-token-batch-cap: idwr-plan-prewarm-token-batch-cap
  mtp-min-avail-mib:      idwr-plan-mtp-min-avail-mib
  aux-drafter-kind:       idwr-plan-aux-drafter-kind
  decode-cert-floor-rank: idwr-plan-decode-cert-floor-rank
  legacy-slab-reconcile?: idwr-plan-legacy-slab-reconcile?
  warm-full-splitk?:      idwr-plan-warm-full-splitk?
  decouple-slab-cert-bridge?: idwr-plan-decouple-slab-cert-bridge?
  stratum2-regime:        idwr-plan-stratum2-regime
  hot-core-mib:           idwr-plan-hot-core-mib
  staging-mib:            idwr-plan-staging-mib
  cbf-margin-mib:         idwr-plan-cbf-margin-mib
  hot-reload-safe?:       idwr-plan-hot-reload-safe?
  plan->summary-alist:    idwr-plan->summary-alist)
