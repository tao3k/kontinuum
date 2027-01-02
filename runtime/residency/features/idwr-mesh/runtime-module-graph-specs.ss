;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph-specs
;;;
;;; Declarative feature-module spec builder for live IDWR serving
;;; (extracted from `runtime-module-graph.ss` to keep each module crisp).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@)
        "./thermodynamic-residency-policy.ss"
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        :tao3k/kontinuum/std/protocols/syntax)

(export build-idwr-runtime-module-specs)

;; ANY host & model: every omitted hardware budget (`#f`) is probed live from the OS
;; and derived via dimensionless ratios (`constant_hardcode_always_refuted`).
(def (build-idwr-runtime-module-specs
       inram-strided?:    (inram? : :boolean := #f)
       elastic-vmm-pool?: (elastic-pool? #f)
       oopp-enabled?:     (oopp? : :boolean := #t)
       prewarm-enabled?:  (prewarm? : :boolean := #t)
       ics-enabled?:      (ics? : :boolean := #t)
       jacobi-enabled?:   (jacobi? : :boolean := #t)
       has-nextn-mtp?:    (has-mtp? : :boolean := #f)
       has-dflash-ckpt?:  (has-df? : :boolean := #f)
       mtp-slice-mmap?:   (mtp-slice? : :boolean := #t)
       avail-ram-mib:     (avail-opt #f)
       swap-used-mib:     (swap-mib : :fixnum := 0)
       delta-swapouts:    (delta-swaps : :fixnum := 0)
       pressure-level:    (prs : :fixnum := 0)
       abliterated?:      (ablit? : :boolean := #f)
       mtp-min-avail-mib: (mtp-min : :fixnum := +idwr-decoupled-mtp-kv-floor-mib+)
       default-pf-cap:    (def-pf-cap : :fixnum := 512)
       min-gg-batch:      (min-gg : :fixnum := 8)
       uma-ceiling-mib:   (uma-opt #f)
       gpu-cap-mib:       (gcap-opt #f)
       os-floor-mib:      (os-floor-opt #f)
       cbf-min-os-headroom-mib: (cbf-os-opt #f)
       cold-tail-host-simd-max-load: (cold-tail-max : :fixnum := 0)
       spine-mib:         (spine-opt #f)
       emuu-cap-mib:      (emuu-opt #f)
       routed-full-mib:   (routed-opt #f)
       engram-disk-mib:   (engram-m : :fixnum := 0)
       n-layers:          (n-lays : :fixnum := 40)
       n-experts:         (n-exps : :fixnum := 128)
       top-k:             (tk : :fixnum := 8)
       boundary-layers:   (b-lays : :fixnum := 4)
       staging-slots:     (stg-slots : :fixnum := +idwr-default-staging-slots+)
       slice-bytes:       (sbytes : :integer := 2097152)) => :list
  (let-values (((live-tram live-avail live-gcap)
                (if (and (fixnum? uma-opt) (fixnum? avail-opt) (fixnum? os-floor-opt))
                  (values (:- uma-opt :fixnum) (:- avail-opt :fixnum) (if (fixnum? gcap-opt) (:- gcap-opt :fixnum) 0))
                  (probe-live-host-uma))))
    (let* ((uma-mib     (if (and (fixnum? uma-opt) (fx> (:- uma-opt :fixnum) 0))
                          (:- uma-opt :fixnum) live-tram))
           (gcap-mib    (if (and (fixnum? gcap-opt) (fx> (:- gcap-opt :fixnum) 0))
                          (:- gcap-opt :fixnum) live-gcap))
           (avail-mib   (if (fixnum? avail-opt) (:- avail-opt :fixnum) live-avail))
           (os-floor    (if (and (fixnum? os-floor-opt) (fx>= (:- os-floor-opt :fixnum) 0))
                          (:- os-floor-opt :fixnum)
                          (adaptive-os-floor-mib uma-mib gcap-mib +idwr-os-floor-bps+)))
           (emuu-max    (adaptive-emuu-max-mib uma-mib))
           (emuu-m      (if (and (fixnum? emuu-opt) (fx>= (:- emuu-opt :fixnum) 0))
                          (fxmin emuu-max (:- emuu-opt :fixnum))
                          (adaptive-emuu-cap-mib uma-mib +idwr-emuu-cap-bps+)))
           (spine-m     (if (and (fixnum? spine-opt) (fx>= (:- spine-opt :fixnum) 0))
                          (:- spine-opt :fixnum)
                          (adaptive-ratio-mib uma-mib 800)))
           (routed-m    (if (and (fixnum? routed-opt) (fx>= (:- routed-opt :fixnum) 0))
                          (:- routed-opt :fixnum)
                          (fxmax 1 (:- (quotient (+ (* n-lays n-exps (max 1 sbytes)) 1048575) 1048576) :fixnum))))
           (shared-mtp-min (adaptive-ratio-mib uma-mib +idwr-mtp-shared-headroom-bps+))
           (eff-mtp-min (if mtp-slice?
                          (fxmax +idwr-decoupled-mtp-kv-floor-mib+ mtp-min)
                          shared-mtp-min))
           (mtp-on?     (and jacobi? has-mtp? mtp-slice?
                             (fx< prs 2)
                             (fx>= avail-mib eff-mtp-min)))
           (dflash-on?  (and jacobi? has-df? (not mtp-on?)))
           (eff-cbf-os  (if (and (fixnum? cbf-os-opt) (fx> (:- cbf-os-opt :fixnum) 0))
                          (:- cbf-os-opt :fixnum)
                          os-floor))
           (elastic-on? (cond
                          ((eq? elastic-pool? 'auto)
                           (elastic-vmm-auto-admissible? inram? ics? delta-swaps avail-mib eff-cbf-os))
                          (else (and (not inram?) (and elastic-pool? #t)))))
           (capsule-on? (and (not inram?) (not elastic-on?)))
           (eff-ct-load (if (fx> cold-tail-max 0)
                          cold-tail-max
                          (fxmax 1 (fxmin 8 (fxquotient (fxmax 1 (:- (quotient (+ sbytes 524287) 524288) :fixnum)) 1)))))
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
        'inram-strided inram? '() '(elastic-overram-vmm-pool overram-capsule-ring)
        `((decode-cert-floor-rank ,+feature-opt-prio-derived+ 0)
          (prefill-chunk-cap      ,+feature-opt-prio-default+ 1024)
          (prewarm-moe-tmp-batch  ,+feature-opt-prio-derived+ ,moe-tmp-b)
          (prewarm-token-cap      ,+feature-opt-prio-default+ 1024)
          (warm-prime-batch       ,+feature-opt-prio-default+ ,(fxmax 64 min-gg))
          (warm-full-splitk       ,+feature-opt-prio-derived+ #t)
          (decouple-slab-cert-bridge ,+feature-opt-prio-derived+ #t))
        '())

      ;; 1b. Elastic Over-RAM VMM Expert Pool
      (make-feature-module-spec
        'elastic-overram-vmm-pool elastic-on? '(idwr-context-folding) '(inram-strided overram-capsule-ring)
        `((vmm-lend-free-kv-to-experts  ,+feature-opt-prio-derived+ #t)
          (expert-capsule-coalesce-kb   ,+feature-opt-prio-default+ 16)
          (bpat-cold-miss-prune-tree    ,+feature-opt-prio-derived+ #t)
          (cold-tail-host-simd-max-load ,(if (fx> cold-tail-max 0) +feature-opt-prio-explicit+ +feature-opt-prio-derived+)
                                        ,eff-ct-load)
          (online-gamma-concurrency-fit ,+feature-opt-prio-default+ #t)
          (cbf-min-os-headroom-mib      ,(if (and (fixnum? cbf-os-opt) (fx> (:- cbf-os-opt :fixnum) 0))
                                           +feature-opt-prio-explicit+ +feature-opt-prio-derived+)
                                        ,eff-cbf-os)
          (decode-cert-floor-rank       ,+feature-opt-prio-default+ 0)
          (prefill-chunk-cap            ,+feature-opt-prio-default+ ,pf-cap)
          (prewarm-moe-tmp-batch        ,+feature-opt-prio-default+ 64)
          (prewarm-token-cap            ,+feature-opt-prio-default+ 64)
          (warm-prime-batch             ,+feature-opt-prio-default+ 4))
        `((cbf-zero-delta-swap-guard
            ,(lambda (p)
               (and (fx= delta-swaps 0)
                    (fx>= avail-mib
                          (:- (feature-module-plan-option p 'cbf-min-os-headroom-mib os-floor) :fixnum))))
            "elastic-overram-vmm-pool requires delta_swapouts == 0 and live avail >= adaptive CBF OS headroom")
          (bpat-tree-requires-context-folding
            ,(lambda (p) (feature-module-plan-enabled? p 'idwr-context-folding))
            "elastic-overram-vmm-pool requires idwr-context-folding to bound per-request state")))

      ;; 2. Bounded Over-RAM Capsule Ring
      (make-feature-module-spec
        'overram-capsule-ring capsule-on? '() '(inram-strided elastic-overram-vmm-pool)
        `((decode-cert-floor-rank ,+feature-opt-prio-default+ 1)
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

      ;; 4. Compile-Only Zero-Recompile Tape Prewarm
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
          (mtp-min-avail-mib ,+feature-opt-prio-default+ ,shared-mtp-min))
        '())

      ;; 7. Decoupled `bit-62` Per-Tensor Zero-Copy MMap Native `blk.40` MTP
      (make-feature-module-spec
        'native-blk40-mtp mtp-on? '(jacobi-lookahead) '(dflash-speculation)
        `((aux-drafter-kind  ,+feature-opt-prio-derived+ native-blk40-mtp)
          (mtp-min-avail-mib ,+feature-opt-prio-derived+ ,eff-mtp-min)
          (mtp-slice-mmap    ,+feature-opt-prio-force+   #t)
          (mtp-rollout-cap   ,+feature-opt-prio-derived+ 3))
        `((mtp-slice-isolated-mmap
            ,(lambda (p)
               (let ((mm (:- (feature-module-plan-option p 'mtp-min-avail-mib shared-mtp-min) :fixnum)))
                 (and (feature-module-plan-option p 'mtp-slice-mmap #f)
                      (fx< prs 2)
                      (fx>= mm +idwr-decoupled-mtp-kv-floor-mib+)
                      (fx>= avail-mib mm))))
            "native-blk40-mtp requires bit-62 slice-isolated MMap, non-critical pressure, and >= 256 MiB KV scratch")))

      ;; 8. Block-Diffusion DFlash Drafter
      (make-feature-module-spec
        'dflash-speculation dflash-on? '(jacobi-lookahead) '(native-blk40-mtp)
        `((aux-drafter-kind ,+feature-opt-prio-derived+ dflash-speculation))
        '())

      ;; 9. Closed-Loop Entropy Certificate Governor
      (make-feature-module-spec
        'wave-cert-governor #t '() '()
        `((protected-span-cert-rank ,+feature-opt-prio-force+ 2))
        `((protected-span-zero-ulp
            ,(lambda (p) (fx= (:- (feature-module-plan-option p 'protected-span-cert-rank 0) :fixnum) 2))
            "protected spans must strictly enforce ZeroUlpExact (rank 2)")))

      ;; 10. Profile-Driven Dynamical Stability
      (make-feature-module-spec
        'dynamical-stability ablit? '() '()
        `((abliterated-loop-guard ,+feature-opt-prio-derived+ #t))
        '())

      ;; 11. Thermodynamic-Stratum Residency & Discrete CBF Open-Recursion Module
      (make-feature-module-spec
        'thermodynamic-stratum-ledger #t '() '()
        `((uma-ceiling-mib        ,+feature-opt-prio-default+ ,uma-mib)
          (os-floor-mib           ,+feature-opt-prio-default+ ,os-floor)
          (spine-mib              ,+feature-opt-prio-default+ ,spine-m)
          (emuu-cap-mib           ,+feature-opt-prio-default+ ,emuu-m)
          (routed-full-mib        ,+feature-opt-prio-default+ ,routed-m)
          (engram-disk-mib        ,+feature-opt-prio-default+ ,engram-m)
          (engram-resident-mib    ,+feature-opt-prio-force+   0)
          (capsule-coalesce-kb    ,+feature-opt-prio-default+ 16)
          (stratum2-regime        ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (cond
                  ((thermodynamic-stratum-use-inram?
                     (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                     (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                     (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                     (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                     (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum))
                   'inram-strided)
                  ((feature-module-plan-enabled? p 'elastic-overram-vmm-pool)
                   'elastic-overram-vmm-pool)
                  (else
                   'overram-capsule-ring)))))
          (stratum2-staging-mib   ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (thermodynamic-stratum-stage-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  stg-slots sbytes))))
          (stratum2-hot-core-mib  ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (thermodynamic-stratum-hot-core-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  stg-slots sbytes))))
          (cbf-margin-mib         ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (thermodynamic-stratum-cbf-margin-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  stg-slots sbytes))))
          (min-verify-gg-batch    ,+feature-opt-prio-derived+
           ,(idwr-expert-tile-density-min-gg-batch n-exps tk min-gg))
          (effective-warm-prime-batch ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (thermodynamic-stratum-warm-prime-batch
                  inram? oopp?
                  (:- (feature-module-plan-option p 'min-verify-gg-batch min-gg) :fixnum)
                  (:- (feature-module-plan-option p 'cbf-margin-mib 0) :fixnum)
                  avail-mib
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)))))
          (oopp-compile-only-prewarm ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (oopp-compile-only-prewarm-required?
                  inram? oopp?
                  (:- (feature-module-plan-option p 'effective-warm-prime-batch 4) :fixnum)
                  +idwr-oopp-tail-len+))))
          (fisher-boundary-cap    ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (let* ((hm    (:- (feature-module-plan-option p 'stratum2-hot-core-mib 0) :fixnum))
                       (sb    (max 1 sbytes))
                       (slots (:- (quotient (* hm 1048576) sb) :fixnum)))
                  (thermodynamic-stratum-fisher-boundary-cap n-lays n-exps tk slots b-lays)))))
          (fisher-middle-cap      ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (let* ((hm    (:- (feature-module-plan-option p 'stratum2-hot-core-mib 0) :fixnum))
                       (sb    (max 1 sbytes))
                       (slots (:- (quotient (* hm 1048576) sb) :fixnum)))
                  (thermodynamic-stratum-fisher-middle-cap n-lays n-exps tk slots b-lays))))))
        `((thermodynamic-stratum-cbf-no-swap
            ,(lambda (p)
               (let ((u (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)))
                 (and (fx= (:- (feature-module-plan-option p 'engram-resident-mib 1) :fixnum) 0)
                      (fx<= (:- (feature-module-plan-option p 'emuu-cap-mib (fx+ emuu-max 1)) :fixnum)
                            (adaptive-emuu-max-mib u))
                      (fx>= (:- (feature-module-plan-option p 'cbf-margin-mib -1) :fixnum) 0))))
            "Thermodynamic-stratum ledger must satisfy engram-resident=0, emuu<=adaptive-emuu-max, and discrete CBF h(x_t)>=0")
          (oopp-turn0-prewarm-closure
            ,(lambda (p)
               (or (not (and (feature-module-plan-enabled? p 'inram-strided)
                             (feature-module-plan-enabled? p 'oopp-prefill)))
                   (fx> (:- (feature-module-plan-option p 'effective-warm-prime-batch 4) :fixnum) +idwr-oopp-tail-len+)
                   (and (feature-module-plan-option p 'oopp-compile-only-prewarm #f) #t)))
            "inram-strided + oopp-prefill must either live-prime > 256 or run compile-only OOPP PSO prewarm")))

      ;; 12. SRFI-230 + SRFI-226 Joint Concurrency-Peak & Minimax Cold-Tail BPAT Wave Solver
      (make-feature-module-spec
        'bpat-wave-solver #t '(thermodynamic-stratum-ledger) '()
        `((bpat-solver-plan-word-bits   ,+feature-opt-prio-force+   60)
          (bpat-solver-max-observer-bps ,+feature-opt-prio-derived+ 900)
          (bpat-solver-qsbr-tri-domain  ,+feature-opt-prio-force+   #t))
        `((bpat-solver-atomic-and-observer-law
            ,(lambda (p)
               (and (fx= (:- (feature-module-plan-option p 'bpat-solver-plan-word-bits 0) :fixnum) 60)
                    (fx<= (:- (feature-module-plan-option p 'bpat-solver-max-observer-bps 10000) :fixnum) 900)
                    (and (feature-module-plan-option p 'bpat-solver-qsbr-tri-domain #f) #t)))
            "bpat-wave-solver requires 60-bit tear-free atomic plan word, <= 900 bps observer budget, and tri-domain QSBR")))

      ;; 13. Silence Preemptible Background Warm-Up & Single-Flight Boot Coalescing
      (make-feature-module-spec
        'silence-background-warm #t '(thermodynamic-stratum-ledger) '()
        `((silence-boot-autowarm        ,+feature-opt-prio-default+ #t)
          (silence-yield-on-live-turn   ,+feature-opt-prio-force+   #t)
          (silence-resume-after-turn    ,+feature-opt-prio-default+ #t))
        `((silence-yield-safety
            ,(lambda (p)
               (and (feature-module-plan-option p 'silence-yield-on-live-turn #f) #t))
            "silence-background-warm must yield Phase-2 optional warm whenever a live user turn arrives")))

      ;; 14. Zero-Cross-Weight Lexicographic POO × Schmitt Hysteresis × Empirical-Bayes Beta-KL Tiering
      (make-feature-module-spec
        'lexicographic-lcb-tiering #t '(thermodynamic-stratum-ledger bpat-wave-solver) '()
        `((lex-lcb-cbf-preempts-lease         ,+feature-opt-prio-force+   #t)
          (lex-lcb-dusa-tier2-isolated        ,+feature-opt-prio-force+   #t)
          (lex-lcb-dred-tri-domain-qsbr       ,+feature-opt-prio-force+   #t)
          (lex-lcb-schmitt-hysteresis         ,+feature-opt-prio-force+   #t)
          (lex-lcb-max-observer-bps           ,+feature-opt-prio-derived+ 900)
          (lexicographic-lcb-tiering-policy   ,+feature-opt-prio-default+ ,LexicographicLcbTieringPolicy.))
        `((lexicographic-lcb-safety-law
            ,(lambda (p)
               (let ((pol (feature-module-plan-option p 'lexicographic-lcb-tiering-policy LexicographicLcbTieringPolicy.)))
                 (and (and (feature-module-plan-option p 'lex-lcb-cbf-preempts-lease #f) #t)
                      (and (feature-module-plan-option p 'lex-lcb-dusa-tier2-isolated #f) #t)
                      (and (feature-module-plan-option p 'lex-lcb-dred-tri-domain-qsbr #f) #t)
                      (and (feature-module-plan-option p 'lex-lcb-schmitt-hysteresis #f) #t)
                      (fx< (:- (.@ pol schmitt-tau-exit-bp) :fixnum)
                           (:- (.@ pol schmitt-tau-enter-bp) :fixnum))
                      (fx<= (:- (feature-module-plan-option p 'lex-lcb-max-observer-bps 10000) :fixnum) 900))))
            "lexicographic-lcb-tiering requires CBF > Wave-Lease, Dusa Tier-2 isolation, 3-domain QSBR, strict Schmitt deadband, and <= 900 bps observer budget")))))))
