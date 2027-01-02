;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Online Multi-Turn Cold/Hot Expert Residency
;;; Convergence (`t/yanxu/Std/online-expert-residency-convergence-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .mix)
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        :tao3k/kontinuum/runtime/wavefront/expert-trigger)

(export online-expert-residency-convergence-pbt-test)

(def online-expert-residency-convergence-pbt-test
  (test-suite "Online Multi-Turn Cold/Hot Expert Residency Convergence PBTs"

    (test-case "C4 prototype policy resolution and mixin composition"
      (let* ((d  (resolve-online-expert-residency-config OnlineExpertResidencyPolicy.))
             (sc (resolve-online-expert-residency-config SameClusterRetainMixin.))
             (sd (resolve-online-expert-residency-config ShiftDecayPromoteMixin.))
             (ph (resolve-online-expert-residency-config PrefillDecodeHandoffMixin.))
             (cc (resolve-online-expert-residency-config ClusterContinuityMixin.))
             (mx (resolve-online-expert-residency-config
                   (.mix SameClusterRetainMixin.
                         (.mix ShiftDecayPromoteMixin.
                               (.mix PrefillDecodeHandoffMixin. ClusterContinuityMixin.))))))
        (check (online-expert-residency-config-forbid-same-cluster-reclaim? d) => #t)
        (check (online-expert-residency-config-protect-incoming-on-reclaim? sc) => #t)
        (check (online-expert-residency-config-coldest-first-reclaim? sc) => #t)
        (check (online-expert-residency-config-shift-decay-bits sd) => 2)
        (check (online-expert-residency-config-shift-boost-waves sd) => 16)
        (check (online-expert-residency-config-shift-promote-hyst sd) => 3)
        (check (online-expert-residency-config-shift-max-wave-promotes sd) => 8)
        (check (online-expert-residency-config-prefill-handoff-max-swaps ph) => 4)
        (check (online-expert-residency-config-prefill-handoff-max-advises ph) => 4)
        (check (online-expert-residency-config-cluster-sig-max-hashes cc) => 48)
        (check (online-expert-residency-config-cluster-sig-max-hashes mx) => 48)))

    (test-case "Bijective multi-layer batched key roundtrip and injectivity"
      (let ((seen (make-hash-table-eq))
            (ok?  #t))
        (do ((li 0 (fx+ li 1))) ((fx>= li 30))
          (do ((eid 0 (fx+ eid 1))) ((fx>= eid 128))
            (let ((k (batched-layer-expert-key li eid)))
              (unless (and (fx= (decode-batched-layer-idx k) li)
                           (fx= (decode-batched-expert-id k) eid)
                           (not (hash-key? seen k)))
                (set! ok? #f))
              (hash-put! seen k #t))))
        (check ok? => #t)))

    (test-case "Same-cluster zero-churn guard and dynamic victim protections"
      (check (same-cluster-reclaim-admissible? 777 777 #t 8) => #f)
      (check (same-cluster-reclaim-admissible? 777 888 #f 8) => #f)
      (check (same-cluster-reclaim-admissible? 777 888 #t 0) => #f)
      (check (same-cluster-reclaim-admissible? 777 888 #t 8) => #t)
      ;; Base-Core [0..9], incoming active, floor, pinned, and in-flight GPU slots are strictly blocked
      (check (dynamic-victim-slot-admissible? 4  10 27 27 #f #f #f 5 5 4 6) => #f)
      (check (dynamic-victim-slot-admissible? 12 10 27 27 #f #f #t 5 5 4 6) => #f)
      (check (dynamic-victim-slot-admissible? 12 10 27 27 #t #f #f 5 5 4 6) => #f)
      (check (dynamic-victim-slot-admissible? 12 10 27 27 #f #t #f 5 5 4 6) => #f)
      (check (dynamic-victim-slot-admissible? 12 10 27 27 #f #f #f 6 5 4 6) => #f)
      (check (dynamic-victim-slot-admissible? 12 10 27 27 #f #f #f 5 5 6 6) => #f)
      (check (dynamic-victim-slot-admissible? 12 10 27 27 #f #f #f 5 5 4 6) => #t))

    (test-case "Coldest-first strict preorder and monotone dynamic shift decay"
      (check (victim-colder-than? 4 10 4 10) => #f)
      (check (victim-colder-than? 3 99 4 10) => #t)
      (check (victim-colder-than? 4 10 3 99) => #f)
      (check (victim-colder-than? 4 10 4 20) => #t)
      (check (victim-colder-than? 4 20 4 10) => #f)
      (let ((ok? #t))
        (do ((f 1 (fx+ f 1))) ((fx> f 64))
          (do ((sb 0 (fx+ sb 1))) ((fx> sb 4))
            (let ((d (dynamic-shift-decay-freq f sb)))
              (unless (and (fx>= d 1) (fx<= d f)) (set! ok? #f)))))
        (check ok? => #t)))

    (test-case "Post-shift online promotion & prefill handoff safety guards"
      ;; Base-Core slot < 10 and prefill waves rejected
      (check (online-shift-promote-admissible? #f 9  10 27 0 1 0 8 2 2 20 2 3 5 5 4 6) => #f)
      (check (online-shift-promote-admissible? #t 12 10 27 0 1 0 8 2 2 20 2 3 5 5 4 6) => #f)
      (check (online-shift-promote-admissible? #f 12 10 27 0 1 8 8 2 2 20 2 3 5 5 4 6) => #f)
      (check (online-shift-promote-admissible? #f 12 10 27 0 1 0 8 2 2 20 2 3 6 5 4 6) => #f)
      (check (online-shift-promote-admissible? #f 12 10 27 0 1 0 8 2 2 7  4 3 5 5 4 6) => #t)
      ;; Prefill handoff swap guard
      (check (prefill-handoff-swap-admissible? #f 14 10 27 0 4 8 2 4 8 5 5 4 6) => #f)
      (check (prefill-handoff-swap-admissible? #t 9  10 27 0 4 8 2 4 8 5 5 4 6) => #f)
      (check (prefill-handoff-swap-admissible? #t 14 10 27 4 4 8 2 4 8 5 5 4 6) => #f)
      (check (prefill-handoff-swap-admissible? #t 14 10 27 0 4 8 2 4 8 6 5 4 6) => #f)
      (check (prefill-handoff-swap-admissible? #t 14 10 27 0 4 8 2 4 8 5 5 4 6) => #t))

    (test-case "Bounded cluster signature consolidation and tenant/zombie continuity fences"
      (let* ((a (let lp ((i 1) (acc '())) (if (fx> i 32) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
             (b (let lp ((i 20) (acc '())) (if (fx> i 60) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
             (u (consolidate-cluster-signature-hashes a b 48)))
        (check (fx<= (length u) 48) => #t)
        (check (length u) => 48)
        ;; Incoming hashes prioritized & deduplicated
        (check (car u) => 20))
      (check (cluster-continuity-admissible? 1 2 1 1 1 1 #f 40000 16384) => #f)
      (check (cluster-continuity-admissible? 1 1 1 2 1 1 #f 40000 16384) => #f)
      (check (cluster-continuity-admissible? 1 1 1 1 1 2 #f 40000 16384) => #f)
      (check (cluster-continuity-admissible? 1 1 1 1 1 1 #t 40000 16384) => #f)
      (check (cluster-continuity-admissible? 1 1 1 1 1 1 #f 12000 16384) => #f)
      (check (cluster-continuity-admissible? 1 1 1 1 1 1 #f 20695 16384) => #t))

    (test-case "Single-session multi-layer batched :gerbil-ascent preserves cross-layer disjointness"
      (let* ((k-l0-base (batched-layer-expert-key 0 5))
             (k-l0-inc  (batched-layer-expert-key 0 21))
             (k-l0-old  (batched-layer-expert-key 0 77))
             (k-l1-old  (batched-layer-expert-key 1 5))
             (k-l1-base (batched-layer-expert-key 1 21))
             (rep (ascent-analyze-causal-experts-int
                    (list k-l0-base k-l0-inc k-l0-old k-l1-old k-l1-base)
                    (list k-l0-base)
                    (list k-l0-base k-l1-base)
                    '()
                    (list k-l0-inc)
                    '()
                    '()))
             (se  (causal-expert-trigger-report-safe-evict rep)))
        ;; Layer 0 eid=5 is pinned, Layer 1 eid=5 is safe_evict (no cross-layer aliasing!)
        (check (and (memv k-l0-base se) #t) => #f)
        (check (and (memv k-l0-inc  se) #t) => #f)
        (check (and (memv k-l0-old  se) #t) => #t)
        (check (and (memv k-l1-old  se) #t) => #t)
        (check (and (memv k-l1-base se) #t) => #f)))))
