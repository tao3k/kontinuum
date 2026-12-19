;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 33 Hermetic PBT:
;;; Cache-Aware Holographic Co-Routing, Zero-Weight Co-Router Elimination &
;;; Entropy-Certified Resident-First Cold-Miss Mass Pruning (`HR-1a..1e` +
;;; `RED-NEG-HR-1..7`).

(import :std/test
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate)

(export holographic-residency-corouting-pbt-test)

(def (%mk-primed-pool)
  (let ((p (create-pre-wired-pool-state
             2 128 8
             slice-bytes: 3345408
             dense-and-kv-mib: 100
             um2a-wired-budget-mib: 4000
             cap-per-layer: 28)))
    (pre-wired-pool-activate-pools! p)
    ;; Prime resident experts {114, 29, 1, 69, 30} on layer 0
    (pre-wired-pool-plan-wave! p 0 '(114 29 1 69 30) 1 #f)
    (pre-wired-pool-mark-wave-submitted! p 0 '(114 29 1 69 30) 1)
    (pre-wired-pool-complete-epoch! p 1)
    p))

(def holographic-residency-corouting-pbt-test
  (test-suite "Constitutional Law 33: Holographic Residency Co-Routing (HR-1a..1e)"

    (test-case "HR-1b/1c: Continuous Q16 floor witnesses & strict monotonicity"
      (check (hr-res-mass-floor-q16 0)     => 65536)
      (check (hr-res-mass-floor-q16 34499) => 52431) ;; ArgmaxInvariantCert. = 80.0%
      (check (hr-res-mass-floor-q16 16076) => 45430) ;; BoundedKlCert. = 69.3%
      (check (hr-res-mass-floor-q16 13107) => 44302) ;; CanonicalQuotientCert. = 67.6%
      (check (hr-default-k-min 8)          => 4)
      (check (cert-residency-mass-floor-q16 ZeroUlpExactCert.)     => 65536)
      (check (cert-residency-mass-floor-q16 ArgmaxInvariantCert.)  => 52431)
      (check (cert-residency-mass-floor-q16 BoundedKlCert.)        => 45430)
      (check (cert-residency-mass-floor-q16 CanonicalQuotientCert.) => 52431)
      (check (cert-residency-mass-floor-q16 (make-bounded-kl-cert delta: 0.15)) => 44302)
      ;; Monotonicity across [1..65536] and exact dominance
      (let lp ((a 1))
        (when (fx<= a 65000)
          (let ((f1 (hr-res-mass-floor-q16 a))
                (f2 (hr-res-mass-floor-q16 (fx+ a 500))))
            (check (fx>= f1 +hr-floor-min-q16+) => #t)
            (check (fx<= f1 f2) => #t)
            (check (fx<= f2 +hr-q16-one+) => #t))
          (lp (fx+ a 2500))))
      ;; Prefill (B > 16 or explicit is-prefill?) always fails closed to 65536
      (check (hr-effective-wave-floor-q16 52431 81 #f) => 65536)
      (check (hr-effective-wave-floor-q16 45430 4  #t) => 65536)
      (check (hr-effective-wave-floor-q16 52431 1  #f) => 52431)
      ;; Law 1 x Law 8 HM-2 Root-Exact Spine Sanctity:
      ;;   - B >= 2 row 0 ALWAYS exact (65536)!
      ;;   - ArgmaxInvariantCert. (alpha=34499): B=1 exact (65536), B>=2 off-spine 80% (52431)!
      ;;   - BoundedKlCert. (alpha=16076): B=1 pruned 69.3% (45430), B>=2 spine exact (65536), off-spine 69.3%!
      (check (hr-effective-row-floor-q16 34499 4 0 1 #f) => 65536)
      (check (hr-effective-row-floor-q16 34499 4 1 1 #f) => 52431)
      (check (hr-effective-row-floor-q16 34499 1 0 1 #f) => 65536)
      (check (hr-effective-row-floor-q16 16076 1 0 1 #f) => 45430)
      (check (hr-effective-row-floor-q16 16076 4 0 1 #f) => 65536)
      (check (hr-b1-mass-floor-q16 34499 52431) => 65536)
      (check (hr-b1-mass-floor-q16 16076 45430) => 45430))

    (test-case "HR-1a/1b/1c/1d: B=1 Resident-First pruning, exact conservation & ZeroUlpExact sanctity"
      (let* ((pool (%mk-primed-pool))
             ;; Gemma-4 tok[2] real-silicon distribution: 5 resident hits (78.9% mass) + 3 cold misses
             (eids '(114 29 1 64 125 69 30 0))
             (ws   '(0.3608 0.1709 0.1340 0.0831 0.0693 0.0634 0.0600 0.0582))
             (orig-s (apply fl+ ws)))
        ;; 1. ZeroUlpExactCert. (65536): 0 drops, 0 renorm, literal 0-ULP!
        (let-values (((ke kw zw cd ren?) (hr-prune-row-resident-first pool 0 eids ws 65536 4)))
          (check (length ke) => 8)
          (check zw => 0)
          (check cd => 0)
          (check ren? => #f)
          (check ke => eids)
          (check kw => ws))
        ;; 2. ArgmaxInvariantCert. (52431 = 80.0%): keeps ALL 5 resident (78.9%) + top 1 cold (64: 8.3%) -> 87.2% >= 80%, drops 2 cold tail (125, 0)!
        (let-values (((ke kw zw cd ren?) (hr-prune-row-resident-first pool 0 eids ws 52431 4)))
          (check zw => 0)
          (check cd => 2)
          (check (length ke) => 6)
          (check ren? => #t)
          ;; All 5 resident experts MUST be retained
          (for-each (lambda (re) (check (and (memv re ke) #t) => #t)) '(114 29 1 69 30))
          ;; Top cold miss (64) admitted; lowest cold misses (125, 0) dropped
          (check (and (memv 64 ke) #t) => #t)
          (check (memv 125 ke) => #f)
          (check (memv 0 ke) => #f)
          ;; Exact L1 mass conservation after renormalization
          (check (fl< (flabs (fl- (apply fl+ kw) orig-s)) 1e-5) => #t))
        ;; 3. BoundedKlCert. (45430 = 69.3%): 5 resident already carry 78.9% >= 69.3% AND 5 >= kMin=4 -> 0 cold misses admitted (all 3 dropped)!
        (let-values (((ke kw zw cd ren?) (hr-prune-row-resident-first pool 0 eids ws 45430 4)))
          (check zw => 0)
          (check cd => 3)
          (check (length ke) => 5)
          (check ren? => #t)
          (check (fl< (flabs (fl- (apply fl+ kw) orig-s)) 1e-5) => #t))
        ;; 4. HR-1a zero-weight co-router slot stripped even under exact floor 65536
        (let-values (((ke kw zw cd ren?)
                      (hr-prune-row-resident-first pool 0 eids
                        '(0.4 0.3 0.2 0.1 0.0 0.0 0.0 0.0) 65536 4)))
          (check zw => 4)
          (check cd => 0)
          (check (length ke) => 4)
          (check ren? => #t))))

    (test-case "HR-1a/1e: Batched B=4 zero-weight elimination + resident-first pruning + Prefill exactness"
      (let* ((pool (%mk-primed-pool))
             (B 4) (K 8) (E 128)
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.0)))
        ;; Row 0: 5 resident + 3 cold; Row 1: 4 experts already zeroed by kont_holo_moe_coroute_b!
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (let ((base (fx* b K))
                (re   #(114 29 1 64 125 69 30 0))
                (rw   #(0.36 0.17 0.13 0.08 0.07 0.06 0.06 0.07)))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (u32vector-set! ids (fx+ base k) (vector-ref re k))
              (f32vector-set! ws  (fx+ base k)
                (if (and (fx= b 1) (fx>= k 4)) 0.0 (vector-ref rw k))))))
        ;; Under ArgmaxInvariantCert. (52431), B=4 with spine-rows=1:
        ;;   - Row 0 (root spine): 100% EXACT (`0` cold drops, HM-2 sanctity!)
        ;;   - Row 1 (off-spine): strips 4 zero-weight slots (`ids == E`)
        ;;   - Rows 2 & 3 (off-spine): drop cold tails + renormalize surviving weights to 1.000!
        (let-values (((zw cd rp re ren?)
                      (hr-prune-batch-resident-first! pool 0 B K E ids ws 52431 4 #f 1)))
          (check zw => 4)
          (check (fx> cd 0) => #t)
          (check ren? => #t)
          ;; Row 0 (spine) MUST remain 100% untouched (all 8 experts < E!)
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (check (fx< (u32vector-ref ids k) E) => #t))
          ;; Zero-weight slots of Row 1 MUST have sentinel ids == E (128)
          (do ((k 4 (fx+ k 1))) ((fx>= k K))
            (check (u32vector-ref ids (fx+ K k)) => E))
          ;; Row 2 (off-spine pruned) surviving weights sum to 1.0000 (orig mass = 1.00)
          (let ((s2 (let lp ((k 0) (s 0.0)) (if (fx>= k K) s (lp (fx+ k 1) (fl+ s (f32vector-ref ws (fx+ (* 2 K) k))))))))
            (check (fl< (flabs (fl- s2 1.0)) 1e-4) => #t)))
        ;; Prefill (is-prefill? = #t): zero cold drops even under floor 45430!
        (let ((ids-p (make-u32vector (* 2 K) 0))
              (ws-p  (make-f32vector (* 2 K) 0.125)))
          (do ((i 0 (fx+ i 1))) ((fx>= i (* 2 K))) (u32vector-set! ids-p i (fxmodulo i 128)))
          (let-values (((zw cd rp re ren?)
                        (hr-prune-batch-resident-first! pool 0 2 K E ids-p ws-p 45430 4 #t)))
            (check zw => 0)
            (check cd => 0)
            (check rp => 0)
            (check re => 2)
            (check ren? => #f)))))

    (test-case "RED-NEG-HR-1..7: Constructive adversarial refutations"
      ;; Positive compliant witness
      (check (hr-row-compliant? 34499 1 4 8 3 6 2 0 0 1000 850 #t #f) => #t)
      ;; RED-NEG-HR-1: zero-weight slot materialized
      (check (hr-row-compliant? 34499 4 4 8 3 6 2 0 1 1000 850 #t #f) => #f)
      ;; RED-NEG-HR-2: exact cert drops positive expert
      (check (hr-row-compliant? 0 1 4 8 3 7 1 0 0 1000 950 #t #f) => #f)
      ;; RED-NEG-HR-3: prefill prunes cold experts
      (check (hr-row-compliant? 34499 81 4 8 3 6 2 0 0 1000 850 #t #t) => #f)
      ;; RED-NEG-HR-4: resident hot-core hit dropped
      (check (hr-row-compliant? 34499 1 4 8 3 7 0 1 0 1000 900 #t #f) => #f)
      ;; RED-NEG-HR-5: surviving mass below ArgmaxCert 80% floor
      (check (hr-row-compliant? 34499 1 4 8 4 5 3 0 0 1000 750 #t #f) => #f)
      ;; RED-NEG-HR-6: keptCount < kMin = 4
      (check (hr-row-compliant? 34499 1 4 8 5 3 5 0 0 1000 850 #t #f) => #f)
      ;; RED-NEG-HR-7: missing mass-conservation renormalization
      (check (hr-row-compliant? 34499 1 4 8 3 6 2 0 0 1000 850 #f #f) => #f))))
