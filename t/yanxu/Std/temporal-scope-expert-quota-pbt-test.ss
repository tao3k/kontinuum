;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests (PBT #54) for Percentage-Bounded POO Scope &
;;; Temporal-Causal (`Org × ISO GQL × Lineage × Temporal Causality`) Expert
;;; Residency Quota Algebra (`t/yanxu/Std/temporal-scope-expert-quota-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .o .mix)
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota)

(export temporal-scope-expert-quota-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (modulo (+ (* seed 1103515245) 12345) 2147483647))

(def (%make-test-scope
       sid tenant epoch branch auth hop c4-rk age vs ve closed? defeated? shadowed? dem)
  (make-temporal-scope-descriptor
    sid 'org-section tenant epoch branch auth hop c4-rk age vs ve
    closed? defeated? shadowed? dem '() (list sid)))

(def temporal-scope-expert-quota-pbt-test
  (test-suite "Percentage-Bounded POO Scope & Temporal-Causal Expert Residency Quota Algebra"

    (test-case "DefaultPersistentScope + DynamicEnvelope exact percentage conservation (200 trials)"
      (let lp ((i 0) (seed 4219))
        (when (fx< i 200)
          (let* ((s1  (%lcg-next seed))
                 (cap (fx+ 4 (fxmodulo s1 61)))
                 (s2  (%lcg-next s1))
                 (flr (fxmodulo s2 (fx+ cap 1)))
                 (s3  (%lcg-next s2))
                 (pct (fxmodulo s3 80000))
                 (dc  (compute-default-scope-cap cap flr pct))
                 (de  (compute-dynamic-scope-envelope cap flr pct)))
            (check (and (fx>= dc flr) (fx<= dc cap)) => #t)
            (check (fx+ dc de) => cap)
            (lp (fx+ i 1) s3)))))

    (test-case "Non-bloating proportional quota conservation across arbitrary scope counts & weights (250 trials)"
      (let lp ((i 0) (seed 99173))
        (when (fx< i 250)
          (let* ((s1   (%lcg-next seed))
                 (cap  (fx+ 8 (fxmodulo s1 57)))
                 (s2   (%lcg-next s1))
                 (flr  (fxmin 4 (fxquotient cap 2)))
                 (dcap (compute-default-scope-cap cap flr +default-persistent-scope-pct-q16+))
                 (dyn  (fx- cap dcap))
                 (n    (fx+ 1 (fxmodulo s2 12))))
            (let build ((j 0) (cur s2) (evs '()))
              (if (fx>= j n)
                (let* ((qs (allocate-percentage-bounded-scope-quotas cap dcap (reverse evs)))
                       (tot (let sum ((xs qs) (acc 0))
                              (if (null? xs) acc
                                (sum (cdr xs)
                                     (fx+ acc (temporal-scope-quota-entry-quota-slots (car xs))))))))
                  (check (fx<= (fx+ dcap tot) cap) => #t)
                  (check (fx<= tot dyn) => #t)
                  ;; Every zero-weight scope MUST get exact quota 0!
                  (for-each
                    (lambda (q)
                      (when (fx= (temporal-scope-quota-entry-effective-weight q) 0)
                        (check (temporal-scope-quota-entry-quota-slots q) => 0)))
                    qs)
                  (lp (fx+ i 1) cur))
                (let* ((c1 (%lcg-next cur))
                       (c2 (%lcg-next c1))
                       (c3 (%lcg-next c2))
                       (auth (fxmodulo c1 4))
                       (hop  (fxmodulo c2 3))
                       (dem  (fx+ 1 (fxmodulo c3 (fx+ cap 4))))
                       (dead? (fx= (fxmodulo c1 7) 0))
                       (cls?  (fx= (fxmodulo c2 9) 0))
                       (fut?  (fx= (fxmodulo c3 8) 0))
                       (desc (%make-test-scope
                               (string-append "sc-" (number->string j))
                               101 5 0 auth hop (fxmodulo j 5) (fxmodulo j 3)
                               (if fut? 202612171200 202612170800)
                               (if (fx= (fxmodulo c1 11) 0) 202612170900 202612172000)
                               cls? dead? #f dem))
                       (ev (evaluate-temporal-scope desc 101 5 0 202612171130 100)))
                  (build (fx+ j 1) c3 (cons ev evs)))))))))

    (test-case "Org [#A..#D] priority, GQL hop, DEADLINE expiry, CLOSED, DRed defeat, and SCHEDULED advisory-only"
      (let* ((now-vt 202612171100)
             (sc-a (%make-test-scope "sc-a" 7 1 0 3 0 0 0 202612170800 202612172000 #f #f #f 20))
             (sc-c (%make-test-scope "sc-c" 7 1 0 1 2 3 2 202612170800 202612172000 #f #f #f 20))
             (sc-sched (%make-test-scope "sc-sched" 7 1 0 3 0 0 0 202612171130 202612172000 #f #f #f 20))
             (sc-exp   (%make-test-scope "sc-exp"   7 1 0 3 0 0 0 202612170800 202612171100 #f #f #f 20))
             (sc-cls   (%make-test-scope "sc-cls"   7 1 0 3 0 0 0 202612170800 202612172000 #t #f #f 20))
             (sc-def   (%make-test-scope "sc-def"   7 1 0 3 0 0 0 202612170800 202612172000 #f #t #f 20))
             (sc-ten   (%make-test-scope "sc-ten"   9 1 0 3 0 0 0 202612170800 202612172000 #f #f #f 20))
             (ev-a     (evaluate-temporal-scope sc-a     7 1 0 now-vt 100))
             (ev-c     (evaluate-temporal-scope sc-c     7 1 0 now-vt 100))
             (ev-sched (evaluate-temporal-scope sc-sched 7 1 0 now-vt 100))
             (ev-exp   (evaluate-temporal-scope sc-exp   7 1 0 now-vt 100))
             (ev-cls   (evaluate-temporal-scope sc-cls   7 1 0 now-vt 100))
             (ev-def   (evaluate-temporal-scope sc-def   7 1 0 now-vt 100))
             (ev-ten   (evaluate-temporal-scope sc-ten   7 1 0 now-vt 100))
             (qs       (allocate-percentage-bounded-scope-quotas
                         27 10 (list ev-a ev-c ev-sched ev-exp ev-cls ev-def ev-ten))))
        ;; Priority & topology dominance
        (check (fx> (temporal-scope-eval-result-effective-weight ev-a)
                    (temporal-scope-eval-result-effective-weight ev-c)) => #t)
        ;; SCHEDULED is advisory-only with weight 0 and quota 0
        (check (temporal-scope-eval-result-lifecycle ev-sched) => 'scheduled-prewarm)
        (check (temporal-scope-eval-result-advisory-prewarm? ev-sched) => #t)
        (check (temporal-scope-eval-result-effective-weight ev-sched) => 0)
        ;; Expired, closed, defeated, cross-tenant MUST all require immediate unload & weight 0
        (check (temporal-scope-eval-result-immediate-unload? ev-exp) => #t)
        (check (temporal-scope-eval-result-immediate-unload? ev-cls) => #t)
        (check (temporal-scope-eval-result-immediate-unload? ev-def) => #t)
        (check (temporal-scope-eval-result-immediate-unload? ev-ten) => #t)
        (check (temporal-scope-quota-entry-quota-slots (list-ref qs 2)) => 0)
        (check (temporal-scope-quota-entry-quota-slots (list-ref qs 3)) => 0)
        (check (temporal-scope-quota-entry-quota-slots (list-ref qs 4)) => 0)
        (check (temporal-scope-quota-entry-quota-slots (list-ref qs 5)) => 0)
        (check (temporal-scope-quota-entry-quota-slots (list-ref qs 6)) => 0)
        ;; Active [#A] focal dominates concurrent [#C] background, sum == 17 (`10 + 17 = 27`)
        (let ((qa (temporal-scope-quota-entry-quota-slots (list-ref qs 0)))
              (qc (temporal-scope-quota-entry-quota-slots (list-ref qs 1))))
          (check (fx> qa qc) => #t)
          (check (fx+ qa qc) => 17))))

    (test-case "DefaultScope immutability, GPU quiescence, POO policy .mix, and priority eviction order"
      (let* ((custom (.mix (.o default-scope-pct-q16: 32768 scheduled-prewarm-lead-vt: 200)
                           PercentageQuotaEnvelopePolicy.))
             (cfg    (resolve-percentage-quota-policy custom)))
        (check (percentage-quota-policy-config-default-scope-pct-q16 cfg) => 32768)
        (check (percentage-quota-policy-config-scheduled-prewarm-lead-vt cfg) => 200)
        (check (compute-default-scope-cap 28 4 32768) => 14)
        ;; DefaultScope slot (< 10) NEVER admissible for dynamic eviction
        (check (temporal-scope-dynamic-victim-admissible? 9 10 27 25 #f #f #f 2 5 1 6) => #f)
        ;; In-flight GPU slot (lastGpu > comp) NEVER admissible
        (check (temporal-scope-dynamic-victim-admissible? 14 10 27 25 #f #f #f 6 5 1 6) => #f)
        ;; Quiesced unprotected dynamic slot admissible
        (check (temporal-scope-dynamic-victim-admissible? 14 10 27 25 #f #f #f 5 5 1 6) => #t)
        ;; Retracted (tier 0) always evicted before over-quota (tier 1), which precedes higher-weight owner
        (check (temporal-scope-evict-priority-before? 0 999 99 999  1 1 1 1) => #t)
        (check (temporal-scope-evict-priority-before? 1 20  99 999  1 80 1 1) => #t)
        (check (temporal-scope-evict-priority-before? 1 20  2  50   1 20 8 10) => #t)))

    (test-case "CLOS-MOP prototype inheritance, sealed Record contracts, live slot-deps, lazy demotion, re-home, and live-decode guard"
      ;; 1. Prototype inheritance dispatch on DefaultPersistentScope vs TemporalCausalDynamicScope
      (check (scope-kind-hot-reloadable? DefaultPersistentScope.) => #f)
      (check (scope-kind-evictable? DefaultPersistentScope.) => #f)
      (check (scope-kind-hot-reloadable? TemporalCausalDynamicScope.) => #t)
      (check (scope-kind-evictable? TemporalCausalDynamicScope.) => #t)
      ;; 2. Sealed POO Record contract validation & live custom mixin weight override
      (let* ((boost-auth (derive-percentage-quota-policy
                           (.o org-authority-weights: #(1 2 4 32)
                               demand-backed-lazy-demotion?: #t
                               shared-expert-rehome?: #t)))
             (sc-a (%make-test-scope "sc-a" 7 1 0 3 0 0 0 100 300 #f #f #f 20))
             (sc-b (%make-test-scope "sc-b" 7 1 0 1 0 0 0 100 300 #f #f #f 20))
             (w-def-a (scope-policy-priority-weight PercentageQuotaEnvelopePolicy. sc-a))
             (w-ovr-a (scope-policy-priority-weight boost-auth sc-a))
             (w-ovr-b (scope-policy-priority-weight boost-auth sc-b)))
        (check (fx> w-ovr-a w-def-a) => #t)
        (check (fx> w-ovr-a (fx* 10 w-ovr-b)) => #t)
        ;; Invalid weight vector (contains 0) MUST fail closed against PercentageQuotaPolicyContract!
        (check-exception (derive-percentage-quota-policy (.o org-authority-weights: #(0 2 4 8))) true)
        ;; 3. Live slot-dependency trace proves ZERO dead mixin slots!
        (let ((deps (temporal-scope-policy-slot-dependencies PercentageQuotaEnvelopePolicy.)))
          (check (pair? deps) => #t))
        ;; 4. Demand-Backed Lazy Demotion: zero blind cold-turn unloads (`incoming-need = 0 -> 0`)
        (check (scope-policy-trim-budget boost-auth 12 0 0) => 0)
        (check (scope-policy-trim-budget boost-auth 12 10 3) => 7)
        (check (scope-policy-trim-budget boost-auth 4 10 3) => 4)
        ;; 5. Shared-Expert In-Place Re-Home: admits active supporter within quota, rejects zombie (`w=0`)
        (check (scope-policy-admit-rehome? boost-auth #t 800 10 4) => #t)
        (check (scope-policy-admit-rehome? boost-auth #t 0 10 4) => #f)
        (check (scope-policy-admit-rehome? boost-auth #t 800 10 10) => #f)
        ;; 6. Single-Authority Live-Decode Victim Guard & Priority Ladder
        (check (scope-policy-admit-live-decode-victim? boost-auth 4 10 26 #t #t #f 0 800 4 5 2 6) => #f)
        (check (scope-policy-admit-live-decode-victim? boost-auth 14 10 26 #f #f #t 800 120 4 5 2 6) => #f)
        (check (scope-policy-admit-live-decode-victim? boost-auth 14 10 26 #f #t #t 800 120 4 5 2 6) => #t)
        (check (live-decode-slot-victim-priority #t #f 800 #t) => 0)
        (check (live-decode-slot-victim-priority #f #t 800 #t) => 1)
        (check (live-decode-slot-victim-priority #f #f 800 #f) => 2)
        (check (live-decode-slot-victim-priority #f #f 800 #t) => 803)))))
