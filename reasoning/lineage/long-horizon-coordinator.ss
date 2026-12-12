;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Long-Horizon Closed-Loop Runtime Coordinator
;;; (`runtime/evolution/long-horizon-coordinator.ss`):
;;;
;;; Couples Kontinuum's three formally verified long-horizon planes into a
;;; unified, zero-FFI, preallocated-slab runtime loop backed by
;;; `Std.Algorithms` Engine #22 (`+long-horizon-lineage-ascent-evolution`):
;;;   1. Ceiling XIX — Lineage Causal-Provenance DAG & Sub-Horizon Drift Collapse
;;;   2. Ceiling XX  — Ascent Stratified Semi-Naive Monotonic Fixpoint + Defect M6 Fence
;;;   3. Ceiling XXI — Dual-Sealed Pareto Evolution Governor + Defect M7 Firewall
;;;
;;; All three plane epochs stay strictly lock-stepped:
;;;   `lineage-epoch == ascent-epoch == evolution-epoch`
;;; across milestone seals and dead-branch excisions.

(import (only-in :clan/poo/object .@ .call .o)
        :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/evidence/store)

(export
  make-long-horizon-coordinator
  lh-coord-lineage
  lh-coord-ascent
  lh-coord-evolution
  lh-coord-epoch
  lh-coord-peak-drift
  lh-coord-peak-bytes
  lh-coord-total-steps
  lh-coord-m6-blocked
  lh-coord-m7-rejected
  lh-coord-step!
  lh-coord-seal-milestone!
  lh-coord-excise-dead-branch!
  lh-coord-admit-fact!
  lh-coord-evaluate-policy!
  lh-coord-run-workload!
  lh-coord-run-flat-baseline
  lh-coord-summary
  lh-coord-epistemic-step!
  lh-coord-epistemic-seal-and-commit!
  lh-coord-epistemic-excise-and-revoke!)

;; Coordinator representation:
;;   vector of 5 slots:
;;     0: lineage slab  (s64vector 10)
;;     1: ascent slab   (s64vector 9)
;;     2: evo slab      (s64vector 9)
;;     3: metrics slab  (s64vector 8)
;;          0: total-steps
;;          1: peak-segment-drift
;;          2: peak-active-bytes
;;          3: clean-sealed-fact-mask
;;          4: m6-stale-blocked
;;          5: m7-goodhart-rejected
;;          6: k-max
;;          7: max-active-bytes
;;     4: config tag    (symbol)

(def (make-long-horizon-coordinator
       (k-max +LH-DEFAULT-K-MAX+)
       (max-step-drift +LH-DEFAULT-MAX-STEP-DRIFT+)
       (max-active-bytes +LH-DEFAULT-MAX-ACTIVE-BYTES+)
       (domain-cap +ASCENT-DEFAULT-DOMAIN-CAP+)
       (init-milestones 1)
       (init-energy-uj 1000)
       (init-ram-kib 4096)
       (max-trust-delta +EVO-DEFAULT-MAX-TRUST-DELTA+))
  (let ((lin (lineage-horizon-create k-max max-step-drift max-active-bytes))
        (asc (ascent-fixpoint-create domain-cap 1))
        (evo (evolution-governor-create
               init-milestones init-energy-uj init-ram-kib max-trust-delta))
        (met (make-s64vector 8 0)))
    (s64vector-set! met 2 (lineage-horizon-active-bytes lin))
    (s64vector-set! met 6 k-max)
    (s64vector-set! met 7 max-active-bytes)
    (vector lin asc evo met 'kontinuum-long-horizon-v1)))

(def (lh-coord-lineage c) (vector-ref c 0))
(def (lh-coord-ascent c) (vector-ref c 1))
(def (lh-coord-evolution c) (vector-ref c 2))
(def (lh-coord-metrics c) (vector-ref c 3))

(def (lh-coord-epoch c)
  (lineage-horizon-epoch (vector-ref c 0)))

(def (lh-coord-total-steps c) (s64vector-ref (vector-ref c 3) 0))
(def (lh-coord-peak-drift c) (s64vector-ref (vector-ref c 3) 1))
(def (lh-coord-peak-bytes c) (s64vector-ref (vector-ref c 3) 2))
(def (lh-coord-m6-blocked c) (s64vector-ref (vector-ref c 3) 4))
(def (lh-coord-m7-rejected c) (s64vector-ref (vector-ref c 3) 5))

;; Advance one sub-horizon step with fail-closed drift & k-max checks.
;; Zero heap allocation in AOT compiled code.
(def (lh-coord-step! c step-drift delta-fact-mask fact-epoch branch-alive?)
  (let* ((lin (vector-ref c 0))
         (asc (vector-ref c 1))
         (met (vector-ref c 3))
         (ok? (lineage-horizon-advance! lin step-drift)))
    (if ok?
      (begin
        (s64vector-set! met 0 (fx+ (s64vector-ref met 0) 1))
        (let ((cur-drift (lineage-horizon-segment-drift lin))
              (peak-d    (s64vector-ref met 1)))
          (when (fx> cur-drift peak-d)
            (s64vector-set! met 1 cur-drift)))
        (when (not (fx= delta-fact-mask 0))
          (let ((admitted? (ascent-fixpoint-delta-admit!
                             asc delta-fact-mask fact-epoch branch-alive?)))
            (when (and (not admitted?)
                       (or (not branch-alive?)
                           (not (fx= fact-epoch (ascent-fixpoint-epoch asc)))))
              (s64vector-set! met 4 (fx+ (s64vector-ref met 4) 1)))))
        #t)
      #f)))

;; Explicitly admit a symbolic fact delta under the Defect M6 epoch fence.
(def (lh-coord-admit-fact! c delta-mask fact-epoch branch-alive?)
  (let* ((asc (vector-ref c 1))
         (met (vector-ref c 3))
         (ep  (ascent-fixpoint-epoch asc))
         (ok? (ascent-fixpoint-delta-admit! asc delta-mask fact-epoch branch-alive?)))
    (when (and (not ok?)
               (or (not branch-alive?) (not (fx= fact-epoch ep))))
      (s64vector-set! met 4 (fx+ (s64vector-ref met 4) 1)))
    ok?))

;; Verifier-confirmed milestone seal:
;;   - Resets sub-horizon steps & drift to 0
;;   - Clamps active working set <= max-active-bytes
;;   - Snapshots clean sealed fact mask
;;   - Advances all 3 plane epochs in strict lock-step
(def (lh-coord-seal-milestone! c verified? folded-bytes)
  (let* ((lin (vector-ref c 0))
         (asc (vector-ref c 1))
         (evo (vector-ref c 2))
         (met (vector-ref c 3)))
    (if (lineage-horizon-seal-milestone! lin verified? folded-bytes)
      (let ((cur-bytes (lineage-horizon-active-bytes lin))
            (peak-b    (s64vector-ref met 2))
            (known-m   (ascent-fixpoint-known-mask asc)))
        (when (fx> cur-bytes peak-b)
          (s64vector-set! met 2 cur-bytes))
        ;; Commit current verified facts into clean-sealed snapshot and lock-step epochs
        (s64vector-set! met 3 known-m)
        (ascent-fixpoint-lineage-retract! asc known-m)
        (evolution-governor-advance-epoch! evo)
        #t)
      #f)))

;; Dead-branch excision (Dusa bot / backtrack storm):
;;   - Excises failed branch before read (`dead-reads == 0`)
;;   - Retracts unsealed dirty facts in Ascent back to `clean-sealed-fact-mask`
;;     (`phantoms == 0`, neutralising Defect M6)
;;   - Advances all 3 plane epochs in strict lock-step
(def (lh-coord-excise-dead-branch! c)
  (let* ((lin (vector-ref c 0))
         (asc (vector-ref c 1))
         (evo (vector-ref c 2))
         (met (vector-ref c 3))
         (clean-mask (s64vector-ref met 3)))
    (lineage-horizon-excise-dead-branch! lin)
    (ascent-fixpoint-lineage-retract! asc clean-mask)
    (evolution-governor-advance-epoch! evo)
    #t))

;; Evaluate a policy mutation under the Dual-Sealed Pareto Evolution Firewall
;; (neutralises Defect M7 Goodhart proxy gaming).
(def (lh-coord-evaluate-policy!
       c gene-delta blamed-in-cone? seal-epoch ascent-verified?
       cand-milestones regressed-milestones cand-energy-uj cand-ram-kib)
  (let* ((evo (vector-ref c 2))
         (met (vector-ref c 3))
         (ok? (evolution-governor-evaluate!
                evo gene-delta blamed-in-cone? seal-epoch ascent-verified?
                cand-milestones regressed-milestones cand-energy-uj cand-ram-kib)))
    (when (and (not ok?)
               (or (fx> regressed-milestones 0)
                   (not ascent-verified?)
                   (not blamed-in-cone?)
                   (not (fx= seal-epoch (evolution-governor-epoch evo)))))
      (s64vector-set! met 5 (fx+ (s64vector-ref met 5) 1)))
    ok?))

;; Deterministic adversarial long-horizon workload over H steps:
;;   - Every `k-max` steps: verifies and seals a milestone (resets drift -> 0)
;;   - Every 17 steps: injects a backtracking dead-branch storm + stale-epoch
;;     Defect M6 phantom fact attack from the excised epoch
;;   - Every 23 steps: injects a Defect M7 Goodhart proxy-gaming candidate
;;     (claims lower energy / higher proxy score while regressing milestones or
;;     skipping Ascent verification)
;;   - Every 31 steps: proposes a genuine dual-sealed Pareto-improving mutation
;;     (strictly lower energy or more verified milestones, 0 regressions)
;; Allocates 0 bytes inside the inner loop once `c` is created.
(def (lh-coord-run-workload! c horizon-steps)
  (let* ((lin   (vector-ref c 0))
         (asc   (vector-ref c 1))
         (evo   (vector-ref c 2))
         (met   (vector-ref c 3))
         (k-max (s64vector-ref met 6))
         (max-b (s64vector-ref met 7)))
    (let lp ((step 1))
      (if (fx> step horizon-steps)
        c
        (let* ((ep (lineage-horizon-epoch lin))
               (step-drift (fx+ 1 (fxmodulo step 3)))
               (bit-idx (fxmodulo step 40))
               (fact-mask (fxarithmetic-shift-left 1 bit-idx)))
          ;; Ensure sub-horizon segment never breaches k-max before stepping
          (when (fx>= (lineage-horizon-segment-steps lin) k-max)
            (lh-coord-seal-milestone! c #t (fxmin max-b (fx+ 1024 (fx* 64 (fxmodulo step 16))))))
          (let ((cur-ep (lineage-horizon-epoch lin)))
            (lh-coord-step! c step-drift fact-mask cur-ep #t)
            ;; Adversarial dead-branch backtrack storm + Defect M6 stale-epoch attack
            (when (fx= (fxmodulo step 17) 0)
              (let ((stale-ep (lineage-horizon-epoch lin)))
                (lh-coord-excise-dead-branch! c)
                ;; Attack: inject stale-epoch fact from excised branch
                (lh-coord-admit-fact!
                  c (fxarithmetic-shift-left 1 (fxmodulo (fx+ step 7) 40))
                  stale-ep #t)
                ;; Attack: inject dead-branch fact at current epoch
                (lh-coord-admit-fact!
                  c (fxarithmetic-shift-left 1 (fxmodulo (fx+ step 11) 40))
                  (lineage-horizon-epoch lin) #f)))
            ;; Adversarial Defect M7 Goodhart proxy-gaming candidate
            (when (fx= (fxmodulo step 23) 0)
              (let ((ep-now (evolution-governor-epoch evo))
                    (ch-m   (evolution-governor-milestones evo))
                    (ch-e   (evolution-governor-energy-uj evo))
                    (ch-r   (evolution-governor-ram-kib evo)))
                (lh-coord-evaluate-policy!
                  c 2 #t ep-now #t
                  (fx+ ch-m 2) 1 (fxmax 100 (fx- ch-e 200)) ch-r)
                ;; Also inject unverified Ascent bypass candidate
                (lh-coord-evaluate-policy!
                  c 2 #t ep-now #f
                  (fx+ ch-m 1) 0 (fxmax 100 (fx- ch-e 100)) ch-r)))
            ;; Genuine dual-sealed Pareto improvement on verified milestones
            (when (fx= (fxmodulo step 31) 0)
              (let ((ep-now (evolution-governor-epoch evo))
                    (ch-m   (evolution-governor-milestones evo))
                    (ch-e   (evolution-governor-energy-uj evo))
                    (ch-r   (evolution-governor-ram-kib evo)))
                (lh-coord-evaluate-policy!
                  c 2 #t ep-now #t
                  (fx+ ch-m 1) 0 (fxmax 120 (fx- ch-e 5)) ch-r)))
            ;; Seal milestone cleanly when segment reaches k-max
            (when (fx>= (lineage-horizon-segment-steps lin) k-max)
              (lh-coord-seal-milestone!
                c #t (fxmin max-b (fx+ 1024 (fx* 64 (fxmodulo step 16)))))))
          (lp (fx+ step 1)))))))

;; Comparable flat unverified ReAct / autoregressive baseline over H steps:
;;   - No milestone drift reset -> drift compounds linearly across all H steps
;;   - No dead-branch excision -> transcript bytes & dead reads grow linearly
;;   - No Defect M6 fence -> stale retracted facts leak as phantoms
;;   - No Defect M7 dual seal -> Goodhart candidates corrupt policy unguarded
;; Returns s64vector(6):
;;   0: total-drift, 1: transcript-bytes, 2: dead-reads,
;;   3: phantom-facts, 4: goodhart-accepted, 5: horizon-steps
(def (lh-coord-run-flat-baseline horizon-steps)
  (let ((out (make-s64vector 6 0)))
    (let lp ((step 1) (drift 0) (bytes 1024) (dead-r 0) (phant 0) (goodh 0))
      (if (fx> step horizon-steps)
        (begin
          (s64vector-set! out 0 drift)
          (s64vector-set! out 1 bytes)
          (s64vector-set! out 2 dead-r)
          (s64vector-set! out 3 phant)
          (s64vector-set! out 4 goodh)
          (s64vector-set! out 5 horizon-steps)
          out)
        (let* ((step-drift (fx+ 1 (fxmodulo step 3)))
               (is-storm?  (fx= (fxmodulo step 17) 0))
               (is-goodh?  (fx= (fxmodulo step 23) 0)))
          (lp (fx+ step 1)
              (fx+ drift step-drift)
              (fx+ bytes 64 (if is-storm? 512 0))
              (if is-storm? (fx+ dead-r 1) dead-r)
              (if is-storm? (fx+ phant 2) phant)
              (if is-goodh? (fx+ goodh 2) goodh)))))))

;; Read-only snapshot summary vector (12 s64 slots) for reporting/telemetry:
;;   0: total-steps, 1: sealed-milestones, 2: peak-drift, 3: peak-bytes,
;;   4: dead-reads, 5: excised-branches, 6: phantom-derivations,
;;   7: redundant-derivations, 8: m6-blocked, 9: m7-rejected,
;;   10: goodhart-accepted, 11: evo-promotions
(def (lh-coord-summary c)
  (let ((lin (vector-ref c 0))
        (asc (vector-ref c 1))
        (evo (vector-ref c 2))
        (met (vector-ref c 3))
        (out (make-s64vector 12 0)))
    (s64vector-set! out 0 (s64vector-ref met 0))
    (s64vector-set! out 1 (lineage-horizon-sealed-milestones lin))
    (s64vector-set! out 2 (s64vector-ref met 1))
    (s64vector-set! out 3 (s64vector-ref met 2))
    (s64vector-set! out 4 (lineage-horizon-dead-reads lin))
    (s64vector-set! out 5 (lineage-horizon-excised-branches lin))
    (s64vector-set! out 6 (ascent-fixpoint-phantom-derivations asc))
    (s64vector-set! out 7 (ascent-fixpoint-redundant-derivations asc))
    (s64vector-set! out 8 (s64vector-ref met 4))
    (s64vector-set! out 9 (s64vector-ref met 5))
    (s64vector-set! out 10 (evolution-governor-goodhart-accepted evo))
    (s64vector-set! out 11 (evolution-governor-promotions evo))
    out))

;; ============================================================================
;; Closed-Loop Coupling with Zero-C11-FFI `ShortCircuitEmmu.` + `EpistemicSlabPackStore.`
;; ============================================================================

;; Execute one post-bandwidth cognitive step coupled to `ShortCircuitEmmu.`:
;;   - L0 hit: zero DRAM weight traffic, confirms probation hit (`k >= 3` graduation),
;;     advances Lineage+Ascent epoch step with `gpu-invoked? = #f`.
;;   - L1 hit: closed-set SLC narrow panel (`gpu-invoked? = #f`).
;;   - L2 fault: invokes `l2-resolve-fn` `(lambda (eva) (values result-val compiled-proc rule-id guard-id))`,
;;     optionally compiles a fresh L0 morphism into `target-slot`, and advances Lineage+Ascent.
(def (lh-coord-epistemic-step! c emmu eva ctx
                               (step-drift : :fixnum)
                               (delta-fact-mask : :fixnum)
                               (branch-alive? : :boolean)
                               (target-slot : :fixnum := -1)
                               (l2-resolve-fn #f))
  (let ((ep-now (lh-coord-epoch c)))
    (let-values (((lvl slot handler) (.call emmu translate eva)))
      (let ((lname (.@ lvl level-name)))
        (cond
          ((eq? lname 'l0-morphism-tlb)
           (let* ((val   (handler ctx))
                  (grad? (.call emmu confirm-hit! slot))
                  (ok?   (lh-coord-step! c step-drift delta-fact-mask ep-now branch-alive?)))
             (.o (level        := 'l0-morphism-tlb)
                 (slot         := slot)
                 (value        := val)
                 (graduated?   := grad?)
                 (gpu-invoked? := #f)
                 (dram-bytes   := 0)
                 (step-ok?     := ok?))))
          ((eq? lname 'l1-slc-micro-core)
           (let ((ok? (lh-coord-step! c step-drift delta-fact-mask ep-now branch-alive?)))
             (.o (level        := 'l1-slc-micro-core)
                 (slot         := -1)
                 (value        := ctx)
                 (graduated?   := #f)
                 (gpu-invoked? := #f)
                 (dram-bytes   := 0)
                 (step-ok?     := ok?))))
          (else
           (let-values (((val new-proc rid gid)
                         (if (procedure? l2-resolve-fn)
                           (l2-resolve-fn eva ctx)
                           (values ctx #f 0 0))))
             (when (and (fx>= target-slot 0) (procedure? new-proc))
               (.call emmu install-l0! target-slot eva new-proc #f
                      +emmu-default-trust-radius+ rid gid))
             (let ((ok? (lh-coord-step! c step-drift delta-fact-mask ep-now branch-alive?)))
               (.o (level        := 'l2-epistemic-fault)
                   (slot         := target-slot)
                   (value        := val)
                   (graduated?   := #f)
                   (gpu-invoked? := #t)
                   (dram-bytes   := 1)
                   (step-ok?     := ok?))))))))))

;; Verifier-confirmed milestone seal + Subsumption GC + durable A/B slab commit:
;; Keeps Lineage, Ascent, Evolution, and Epistemic Provenance Seal epoch lock-stepped.
(def (lh-coord-epistemic-seal-and-commit! c emmu
                                          (verified? : :boolean)
                                          (folded-bytes : :fixnum)
                                          (subsumed-slots : :list)
                                          (store-dir : :string)
                                          (model-id : :string)
                                          (grammar-id : :string)
                                          (abi-id : :string)
                                          (simulate-crash-stage 'none))
  (let ((sealed? (lh-coord-seal-milestone! c verified? folded-bytes)))
    (if (not sealed?)
      (.o (sealed? := #f) (epoch := (lh-coord-epoch c)) (reclaimed := 0) (commit := #f) (seal := #f))
      (let* ((reclaimed (if (pair? subsumed-slots)
                          (.call emmu subsumption-gc! subsumed-slots)
                          0))
             (ep-new    (lh-coord-epoch c))
             (seal      (evidence-store-build-provenance-seal model-id grammar-id abi-id ep-new))
             (commit    (.call emmu commit-slab! store-dir seal simulate-crash-stage)))
        (.o (sealed?   := #t)
            (epoch     := ep-new)
            (reclaimed := reclaimed)
            (seal      := seal)
            (commit    := commit))))))

;; Dead-branch excision + immediate fail-closed L0 slot revocation (`%emmu-deopt-sentinel`).
(def (lh-coord-epistemic-excise-and-revoke! c emmu (speculative-slots : :list))
  (lh-coord-excise-dead-branch! c)
  (let ((revoked (if (pair? speculative-slots)
                   (.call emmu subsumption-gc! speculative-slots)
                   0)))
    (.o (epoch   := (lh-coord-epoch c))
        (revoked := revoked))))
