;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Blue Adversarial Property-Based Test Suite for `(decode +jacobi-lookahead)`:
;;;   1. Yuanxu Feature registration & contract validation (`EpistemicCollapse`,
;;;      `DecodeJacobiLookaheadFeatureContract`, `EnableDecodeJacobiLookahead`).
;;;   2. Exact Break-Even & Serial Self-Draft Impossibility Laws (exact integer
;;;      invariants with zero floating-point drift).
;;;   3. Disjoint `non_committable` Lookahead Partition & Zero-Blit Capacity
;;;      Conservation (`<= 8` recurrent GDN, `<= 16` pure-attention) + zero
;;;      KV/GDN state contamination under adversarial `J`-slot mutation and
;;;      excess commit requests.
;;;   4. Zero-Extra-Expert-DRAM MoE Confinement (`J_experts ⊆ V_experts`,
;;;      `|V ∪ J| == |V|`, normalized routing weights, disjoint fallback).
;;;   5. Online Break-Even ROI Gate under incompressible prose storms (`|J| -> 0`
;;;      within `max-neg-roi-streak`, 0-regret `B=1` quiet waves, periodic
;;;      single-slot canary probe, and positive-ROI re-expansion).
;;;   6. Bounded Jacobi N-Gram Pool, pluggable `SubMsDraftSlotIface`, and thin
;;;      server leaf caller `build-disjoint-jacobi-augmented-tree!`.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        :tao3k/kontinuum/runtime/epistemic-collapse/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/interface jl-feat.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine)

(export jacobi-lookahead-feature-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (:- (bitwise-and (+ (* seed 1103515245) 12345) #x3fffffff) :fixnum))

(def (%s32-equal? (a : :s32vector) (b : :s32vector)) => :boolean
  (and (fx= (s32vector-length a) (s32vector-length b))
       (let lp ((i 0 :- :fixnum)) => :boolean
         (if (fx>= i (s32vector-length a))
           #t
           (and (fx= (s32vector-ref a i) (s32vector-ref b i))
                (lp (fx+ i 1)))))))

(def (%list-subset? (sub : :list) (sup : :list)) => :boolean
  (let lp ((xs sub)) => :boolean
    (if (null? xs)
      #t
      (and (if (memv (car xs) sup) #t #f)
           (lp (cdr xs))))))

(def (%sum-fl (xs : :list)) => :flonum
  (let lp ((r xs) (acc 0.0 :- :flonum)) => :flonum
    (if (null? r) acc (lp (cdr r) (fl+ acc (:- (car r) :flonum))))))

(def jacobi-lookahead-feature-pbt-test
  (test-suite "Decode +jacobi-lookahead Feature Red-Blue PBT"

    (test-case "Yuanxu feature registration and scope contract"
      (check (and (memq 'jacobi-lookahead (.@ EpistemicCollapse features)) #t) => #t)
      (check (eq? (.@ jl-feat.Feature contract) DecodeJacobiLookaheadFeatureContract) => #t)
      (let* ((base-scope (.@ EpistemicCollapse core exports))
             (refined    (EnableDecodeJacobiLookahead base-scope)))
        (check (element? EpistemicCollapseScopeType refined) => #t)
        (check (element? DecodeJacobiLookaheadFeatureContract refined) => #t)
        (let ((slot (.@ refined jacobi-lookahead)))
          (check (.@ slot feature) => 'decode-disjoint-parallel-jacobi-lookahead)
          (check (.@ (.@ slot jacobi-lookahead-engine) zero-extra-expert-dram) => #t)
          (check (.@ (.@ slot jacobi-lookahead-engine) non-committable-j) => #t))))

    (test-case "Exact break-even and serial self-draft dominance laws"
      ;; Serial self-drafting with tDraft >= tB1 and tVerify >= tB1 NEVER beats B=1.
      (let lp ((seed 4242 :- :fixnum) (trial 0 :- :fixnum))
        (when (fx< trial 120)
          (let* ((s1 (:- (%lcg-next seed) :fixnum))
                 (s2 (:- (%lcg-next s1) :fixnum))
                 (s3 (:- (%lcg-next s2) :fixnum))
                 (k  (fx+ 1 (fxmodulo s1 12)))
                 (tb (fx+ 10 (fxmodulo s2 500)))
                 (td (fx+ tb (fxmodulo s3 200)))
                 (tv (fx+ tb (fxmodulo (fx+ s1 s3) 250))))
            (check (serial-self-draft-dominated? k td tv tb) => #t)
            (lp s3 (fx+ trial 1)))))
      ;; Zero-extra-pass tree break-even iff `kDen * tExtra < (kNum - kDen) * tB1`.
      (let lp ((seed 9191 :- :fixnum) (trial 0 :- :fixnum))
        (when (fx< trial 150)
          (let* ((s1    (:- (%lcg-next seed) :fixnum))
                 (s2    (:- (%lcg-next s1) :fixnum))
                 (s3    (:- (%lcg-next s2) :fixnum))
                 (k-den (fx+ 1 (fxmodulo s1 10)))
                 (k-num (fx+ k-den (fxmodulo s2 30)))
                 (t-b1  (fx+ 10 (fxmodulo s3 400)))
                 (t-ex  (fxmodulo (fx+ s1 s2) 300))
                 (lhs   (< (* k-den t-ex) (* (- k-num k-den) t-b1))))
            (check (zero-extra-pass-tree-beats-baseline? k-num k-den t-b1 t-ex) => lhs)
            ;; Incompressible prose (`k-num == k-den`) with `t-ex > 0` NEVER beats B=1.
            (when (fx> t-ex 0)
              (check (zero-extra-pass-tree-beats-baseline? k-den k-den t-b1 t-ex) => #f))
            (lp s3 (fx+ trial 1))))))

    (test-case "Red-Blue disjoint lookahead zero contamination and zero-blit capacity cap"
      (let-values (((planner-iface raw-planner) (make-jacobi-lookahead-planner-iface 4 4 3 8)))
        ;; 1. Recurrent GDN overflow injection: V=6 + J_req=4 must clamp to cap=8 (`V=6, J=2`).
        (let* ((toks (make-s32vector 16 0))
               (pars (make-s32vector 16 -1)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 6))
            (s32vector-set! toks i (fx+ 100 i))
            (s32vector-set! pars i (fx- i 1)))
          (let ((plan (:- (JacobiLookaheadPlannerIface-plan-wave!
                            planner-iface toks pars 6 16 #t)
                          jacobi-wave-plan)))
            (check (verify-disjoint-plan-invariants plan) => #t)
            (check (jacobi-wave-plan-capacity-cap plan) => 8)
            (check (jacobi-wave-plan-verify-count plan) => 6)
            (check (jacobi-wave-plan-lookahead-count plan) => 2)
            (check (jacobi-wave-plan-total-slots plan) => 8)
            ;; Adversarial J-slot mutation must leave committed KV/GDN state BIT-IDENTICAL.
            (let* ((vals-a  (s32vector 10 20 30 40 50 60 777 888))
                   (vals-b  (s32vector 10 20 30 40 50 60 -999999 1234567))
                   (state-a (make-s32vector 8 -1))
                   (state-b (make-s32vector 8 -1))
                   (blk0    (cdr (assq 'contamination-blocks (jacobi-planner-telemetry-snapshot))))
                   ;; Requesting commit of ALL 8 slots (including 2 non-committable J slots!)
                   ;; must fail-closed to 6 committable V slots and record 2 contamination blocks.
                   (k-a     (apply-disjoint-wave-commit! plan vals-a state-a 8))
                   (k-b     (apply-disjoint-wave-commit! plan vals-b state-b 8))
                   (blk1    (cdr (assq 'contamination-blocks (jacobi-planner-telemetry-snapshot)))))
              (check k-a => 6)
              (check k-b => 6)
              (check (%s32-equal? state-a state-b) => #t)
              ;; Lookahead indices [6, 7] remain untouched (`-1`).
              (check (s32vector-ref state-a 6) => -1)
              (check (s32vector-ref state-a 7) => -1)
              (check (fx>= (- blk1 blk0) 4) => #t))))
        ;; 2. Pure-attention cap=16: V=6 + J=4 fits cleanly (`total=10 <= 16`).
        (let* ((toks (make-s32vector 16 0))
               (pars (make-s32vector 16 -1)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 6))
            (s32vector-set! toks i (fx+ 200 i))
            (s32vector-set! pars i (fx- i 1)))
          (let ((plan (:- (JacobiLookaheadPlannerIface-plan-wave!
                            planner-iface toks pars 6 16 #f)
                          jacobi-wave-plan)))
            (check (verify-disjoint-plan-invariants plan) => #t)
            (check (jacobi-wave-plan-capacity-cap plan) => 16)
            (check (jacobi-wave-plan-verify-count plan) => 6)
            (check (jacobi-wave-plan-lookahead-count plan) => 4)
            (check (jacobi-wave-plan-total-slots plan) => 10)
            (check (jacobi-slot-committable? plan 5) => #t)
            (check (jacobi-slot-committable? plan 6) => #f)))
        ;; 3. Randomized topology fuzzing across 60 waves.
        (let lp ((seed 7777 :- :fixnum) (trial 0 :- :fixnum))
          (when (fx< trial 60)
            (let* ((s1   (:- (%lcg-next seed) :fixnum))
                   (s2   (:- (%lcg-next s1) :fixnum))
                   (rec? (fx= (fxmodulo s1 2) 0))
                   (v-n  (fx+ 1 (fxmodulo s2 12)))
                   (toks (make-s32vector 16 0))
                   (pars (make-s32vector 16 -1)))
              (do ((i 0 (fx+ i 1))) ((fx>= i 16))
                (s32vector-set! toks i (fx+ 500 i))
                (s32vector-set! pars i (if (fx= i 0) -1 (fxmodulo (fx- i 1) i))))
              (let ((plan (jacobi-plan-disjoint-wave! raw-planner toks pars v-n 16 rec?)))
                (check (verify-disjoint-plan-invariants plan) => #t)
                (check (fx<= (jacobi-wave-plan-total-slots plan) (if rec? 8 16)) => #t))
              (lp s2 (fx+ trial 1)))))))

    (test-case "Zero-extra-expert-DRAM MoE confinement invariant"
      (let-values (((planner-iface _raw) (make-jacobi-lookahead-planner-iface)))
        ;; Partial overlap: V={0,2,4,6}, J_raw={2,6,13,15} -> confined={2,6}, 0 extra experts.
        (let* ((v-exp '(0 2 4 6))
               (j-raw '(2 6 13 15))
               (j-w   '(0.30 0.20 0.25 0.25))
               (res   (:- (JacobiLookaheadPlannerIface-confine-experts
                            planner-iface v-exp j-raw j-w)
                          jacobi-moe-confinement))
               (conf  (jacobi-moe-confinement-confined-experts res))
               (union (dedup-expert-ids (append v-exp conf))))
          (check conf => '(2 6))
          (check (jacobi-moe-confinement-dropped-count res) => 2)
          (check (jacobi-moe-confinement-extra-experts-count res) => 0)
          (check (%list-subset? conf v-exp) => #t)
          (check (length union) => (length (dedup-expert-ids v-exp)))
          (check (fl< (flabs (fl- (%sum-fl (jacobi-moe-confinement-confined-weights res)) 1.0)) 1e-6) => #t))
        ;; Completely disjoint adversarial J proposal: V={3,7}, J_raw={11,13,15} -> fallback inside V!
        (let* ((v-exp '(3 7))
               (j-raw '(11 13 15))
               (res   (confine-lookahead-experts-to-verification-union v-exp j-raw '(0.4 0.4 0.2)))
               (conf  (jacobi-moe-confinement-confined-experts res))
               (union (dedup-expert-ids (append v-exp conf))))
          (check conf => '(3))
          (check (jacobi-moe-confinement-dropped-count res) => 3)
          (check (jacobi-moe-confinement-extra-experts-count res) => 0)
          (check (length union) => 2)
          (check (jacobi-moe-confinement-confined-weights res) => '(1.0)))
        ;; Empty V edge case fails closed cleanly.
        (let ((res (confine-lookahead-experts-to-verification-union '() '(1 2) '(0.5 0.5))))
          (check (jacobi-moe-confinement-confined-experts res) => '())
          (check (jacobi-moe-confinement-extra-experts-count res) => 0))
        ;; Coupled MoE dominance check depends strictly on `|dedup(V)|` (0 extra experts from J).
        (check (jacobi-moe-wave-beats-baseline? 4.0 1.5 4 '(0 2 4 6) 2.0) => #t)
        (check (jacobi-moe-wave-beats-baseline? 4.0 1.5 4 '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 1.1) => #f)))

    (test-case "Online break-even ROI gate under incompressible prose storm and canary recovery"
      (let ((p    (create-jacobi-lookahead-planner 2 4 3 5))
            (toks (make-s32vector 8 0))
            (pars (make-s32vector 8 -1)))
        (s32vector-set! toks 0 42)
        (s32vector-set! pars 0 -1)
        ;; Incompressible entropy regime: 3 consecutive waves (`accepted-k = 1`, `18us > 15us`)
        ;; must trigger immediate shrink `budget -> 0` while maintaining `consecutive-neg-roi < 3`.
        (do ((w 0 (fx+ w 1))) ((fx>= w 3))
          (let ((plan (jacobi-plan-disjoint-wave! p toks pars 1 8 #t)))
            (check (jacobi-wave-plan-lookahead-count plan) => 2)
            (check (jacobi-wave-plan-canary-probe? plan) => #f)
            (let ((snap (jacobi-observe-wave-outcome! p 1 18.0 15.0)))
              (check (fx< (jacobi-roi-snapshot-consecutive-neg-roi snap) 3) => #t))))
        (let ((snap (jacobi-planner-roi-snapshot p)))
          (check (jacobi-roi-snapshot-lookahead-budget snap) => 0)
          (check (jacobi-roi-snapshot-roi-shrink-count snap) => 1))
        ;; Quiet baseline regime: 5 zero-regret `B=1` waves (`lookahead-count == 0`).
        (do ((w 0 (fx+ w 1))) ((fx>= w 5))
          (let ((plan (jacobi-plan-disjoint-wave! p toks pars 1 8 #t)))
            (check (jacobi-wave-plan-lookahead-count plan) => 0)
            (check (jacobi-wave-plan-canary-probe? plan) => #f)
            (jacobi-observe-wave-outcome! p 1 15.0 15.0)))
        ;; Canary recovery regime: next wave after cooldown triggers ONE single-slot canary probe.
        (let ((canary-plan (jacobi-plan-disjoint-wave! p toks pars 1 8 #t)))
          (check (jacobi-wave-plan-canary-probe? canary-plan) => #t)
          (check (jacobi-wave-plan-lookahead-count canary-plan) => 1)
          (check (jacobi-wave-plan-total-slots canary-plan) => 2)
          ;; Canary succeeds with `accepted-k = 3` at `18us / 15us` (`3 > 1.2`) -> re-expands!
          (let ((snap (jacobi-observe-wave-outcome! p 3 18.0 15.0 (s32vector 77 88) 2 42)))
            (check (jacobi-roi-snapshot-lookahead-budget snap) => 2)
            (check (jacobi-roi-snapshot-roi-canary-count snap) => 1)
            (check (jacobi-roi-snapshot-roi-reexpand-count snap) => 1)
            (check (jacobi-roi-snapshot-pool-inserts snap) => 1)))))

    (test-case "Jacobi n-gram pool, pluggable SubMsDraftSlotIface, and thin server leaf coupling"
      ;; 1. Bounded ring-buffer eviction on Jacobi N-gram pool (`capacity = 16`).
      (let ((pool (make-jacobi-ngram-pool-empty 16))
            (out  (make-s32vector 4 0)))
        (do ((k 0 (fx+ k 1))) ((fx>= k 40))
          (jacobi-ngram-pool-insert! pool k (s32vector (fx+ k 1000) (fx+ k 2000)) 2))
        (check (jacobi-ngram-pool-ring-len pool) => 16)
        ;; Oldest evicted key 0 misses; newest key 39 hits with exact tokens.
        (check (jacobi-ngram-pool-probe! pool 0 out 4) => 0)
        (check (jacobi-ngram-pool-probe! pool 39 out 4) => 2)
        (check (s32vector-ref out 0) => 1039)
        (check (s32vector-ref out 1) => 2039))
      ;; 2. Pluggable `SubMsDraftSlotIface` + thin server leaf caller `build-disjoint-jacobi-augmented-tree!`.
      (let* ((sub-slot (make-closure-sub-ms-draft-slot-iface
                         (lambda (anchor out max-j)
                           (let ((n (fxmin 2 max-j)))
                             (when (fx>= n 1) (s32vector-set! out 0 (fx+ anchor 11)))
                             (when (fx>= n 2) (s32vector-set! out 1 (fx+ anchor 22)))
                             n))))
             (planner  (create-jacobi-lookahead-planner 3 4 3 8 64 sub-slot))
             (drafter  (make-suffix-automaton-span-drafter-iface #f 8))
             (toks     (make-s32vector 16 0))
             (pars     (make-s32vector 16 -1)))
        ;; Harvest a Jacobi continuation for anchor 500 too.
        (jacobi-observe-wave-outcome! planner 2 16.0 15.0 (s32vector 901 902) 2 500)
        (let ((plan (build-disjoint-jacobi-augmented-tree!
                      drafter planner 500 toks pars 16 #t)))
          (check (verify-disjoint-plan-invariants plan) => #t)
          (check (jacobi-wave-plan-capacity-cap plan) => 8)
          (check (fx>= (jacobi-wave-plan-verify-count plan) 1) => #t)
          (check (fx>= (jacobi-wave-plan-lookahead-count plan) 2) => #t)
          ;; First two non-committable J slots come from pluggable `SubMsDraftSlotIface`.
          (let ((v-n (jacobi-wave-plan-verify-count plan)))
            (check (s32vector-ref (jacobi-wave-plan-slot-tokens plan) v-n) => 511)
            (check (s32vector-ref (jacobi-wave-plan-slot-tokens plan) (fx+ v-n 1)) => 522)
            ;; Third J slot backfills from Jacobi n-gram pool!
            (when (fx>= (jacobi-wave-plan-lookahead-count plan) 3)
              (check (s32vector-ref (jacobi-wave-plan-slot-tokens plan) (fx+ v-n 2)) => 901))
            (check (jacobi-slot-committable? plan 0) => #t)
            (check (jacobi-slot-committable? plan v-n) => #f)))))))
