;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-14 (Ceiling XXXI / Defect M23a-M23d) Hygienic `Std.Testing` POO PBT,
;;; Complexity & Live Cross-Plane Integration Suite
;;; (`t/yanxu/Std/std-wave-fourteen-coherent-serving-lease-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/speculative-plane/spec-tree-actors
        :tao3k/kontinuum/server/speculative-plane/draft-provider)

(export coherent-serving-lease-pbt-test
        wave-fourteen-coherent-serving-cross-plane-test)

(def %w14-tmp-seq 0)
(def (w14-tmp-dir tag)
  (set! %w14-tmp-seq (fx+ %w14-tmp-seq 1))
  (string-append "/tmp/" tag "-" (number->string (now-ms)) "-" (number->string %w14-tmp-seq)))

(def (mk-s32 lst)
  (let* ((n (length lst))
         (v (make-s32vector n 0)))
    (let lp ((i 0) (xs lst))
      (when (pair? xs)
        (s32vector-set! v i (car xs))
        (lp (fx+ i 1) (cdr xs))))
    v))

;; 1. Hygienic `Std.Testing` POO Specification (`O-const` + 3 PBT properties x 160 trials)
(define-algorithm-spec CoherentServingLeaseSpec. [AlgorithmVerificationSpec.]
  (engine: CoherentServingLeaseEngine.)
  (feature: 'coherent-serving-lease-governor)
  (zero-ulp?: #t)
  (properties
    (property "semantic-vs-resource-config-epoch-exactness" (spec)
      (trials: 160)
      (seed: 14001)
      ((th (gen-bool))
       (proj (gen-fixnum-range 0 3))
       (gdn-a (gen-fixnum-range 1 32))
       (gdn-b (gen-fixnum-range 1 32)))
      (let* ((slab (coherent-lease-create th proj gdn-a))
             (ep0  (coherent-lease-policy-epoch slab))
             (r1   (coherent-lease-apply-config! slab th proj gdn-b))
             (ep1  (coherent-lease-policy-epoch slab))
             (v1   (coherent-lease-check-serve! slab 0 #b100 0 ep0))
             (r2   (coherent-lease-apply-config! slab (not th) proj gdn-b))
             (ep2  (coherent-lease-policy-epoch slab))
             (v2   (coherent-lease-check-serve! slab 0 #b100 0 ep0)))
        (and (eq? r1 'resource-only-preserved)
             (fx= ep1 ep0)
             (eq? v1 'admit)
             (eq? r2 'semantic-epoch-bumped)
             (fx= ep2 (fx+ ep0 1))
             (eq? v2 'config-epoch-stale)
             (coherent-lease-safe? slab))))

    (property "dirty-cone-install-and-zero-mask-serve-fail-closed" (spec)
      (trials: 160)
      (seed: 14002)
      ((b1 (gen-fixnum-range 0 15))
       (b2 (gen-fixnum-range 16 31))
       (we (gen-fixnum-range 2 64)))
      (let* ((dirty-bit (fxarithmetic-shift-left 1 b1))
             (clean-bit (fxarithmetic-shift-left 1 b2))
             (slab      (coherent-lease-create #t 1 8))
             (ok-dirty  (coherent-lease-check-install! slab dirty-bit dirty-bit we we))
             (ok-stale  (coherent-lease-check-install! slab clean-bit dirty-bit (fx- we 1) we))
             (ok-clean  (coherent-lease-check-install! slab clean-bit dirty-bit we we))
             (v-zero    (coherent-lease-check-serve! slab 0 dirty-bit dirty-bit 1))
             (v-clean   (coherent-lease-check-serve! slab 0 clean-bit dirty-bit 1)))
        (and (not ok-dirty)
             (not ok-stale)
             ok-clean
             (eq? v-zero 'dirty-cone-blocked)
             (eq? v-clean 'admit)
             (fx= (coherent-lease-blocked-dirty-installs slab) 2)
             (coherent-lease-safe? slab))))

    (property "branch-cold-miss-liveness-and-stale-epoch-isolation" (spec)
      (trials: 160)
      (seed: 14003)
      ((wave-k (gen-fixnum-range 1 4))
       (misses (gen-fixnum-range 4 16)))
      (let ((bg (branch-gov-create 8)))
        (let lp ((i 0) (all-ok #t))
          (if (fx>= i misses)
            (and all-ok
                 (fx= (branch-gov-active-branches bg) 0)
                 (fx= (branch-gov-cross-branch-leaks bg) 0)
                 (let* ((_f1 (branch-gov-fork! bg wave-k))
                        (ep1 (branch-gov-committed-epoch bg))
                        (_c1 (branch-gov-commit-winner! bg ep1 #t 1))
                        (_f2 (branch-gov-fork! bg wave-k))
                        (st  (branch-gov-release-wave! bg ep1 wave-k))
                        (act (branch-gov-active-branches bg)))
                   (and (eq? st 'stale-epoch-already-excised)
                        (fx= act wave-k)
                        (branch-gov-commit-winner! bg (branch-gov-committed-epoch bg) #t 2)
                        (fx= (branch-gov-active-branches bg) 0))))
            (let* ((fok? (branch-gov-fork! bg wave-k))
                   (ep   (branch-gov-committed-epoch bg))
                   (rel  (branch-gov-release-wave! bg ep wave-k)))
              (lp (fx+ i 1)
                  (and all-ok fok? (eq? rel 'released-current-epoch)
                       (fx= (branch-gov-active-branches bg) 0)))))))))
  (complexity
    (complexity-law "lease-serve-gate-const-time-across-history" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((slab (coherent-lease-create #t 1 8)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (coherent-lease-apply-config! slab #t 1 (fx+ 1 (fxremainder i 16))))
          slab))
      (op: (slab _n)
        (coherent-lease-check-serve! slab 0 #b100 #b001 1))))
  (benchmarks
    (benchmark "coherent-lease-check-serve-hot" (spec)
      (iters: 80000)
      (samples: 5)
      (max-us-per-op: 50.0)
      (setup: () (coherent-lease-create #t 1 8))
      (op: (slab)
        (coherent-lease-check-serve! slab 0 #b100 #b001 1)))))

(define-algorithm-test-suite coherent-serving-lease-pbt-test
  "Std.Algorithms Engine #29 CoherentServingLease Spec"
  CoherentServingLeaseSpec.)

;; 2. Live Cross-Plane Integration Suite (M23a x M23b x M23c x M23d)
(def wave-fourteen-coherent-serving-cross-plane-test
  (test-suite "Wave-14 (Ceiling XXXI / Defect M23a-M23d) Live Cross-Plane Closure"

    (test-case "M23a: 25 consecutive cold lineage misses NEVER starve M8 branch pool"
      (reset-draft-provider-metrics!)
      (let* ((dir  (w14-tmp-dir "kont-w14-m23a"))
             (lp   (lineage-pool-create 64 256))
             (br   (post-bandwidth-live-bridge-create 32 35000 lp dir))
             (miss-q (mk-s32 '(991 992)))
             (warm-h (mk-s32 '(10 20 30 40 50 60)))
             (warm-q (mk-s32 '(10 20))))
        ;; Run 25 consecutive cold misses with max-b = 4 (would deadlock after 2 misses before fix!)
        (do ((i 0 (fx+ i 1))) ((fx>= i 25))
          (let ((f (create-spec-tree-frontier 992 16)))
            (let-values (((nb added)
                          (propose-lineage-tree-frontier-scratch! lp 555 miss-q 2 4 4 f br)))
              (check nb => 0)
              (check added => 0))))
        (let ((met0 (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref met0 "spec_branches_active") => 0)
          (check (fx>= (hash-ref met0 "cold_miss_branch_releases") 25) => #t)
          (check (hash-ref met0 "defect_m8_cross_branch_leaks") => 0))
        ;; Verify delayed stale-epoch release NEVER clobbers a newer epoch's active wave
        (let* ((ep1 (post-bandwidth-spec-branch-fork! br 3))
               (_c1 (post-bandwidth-spec-branch-finish! br ep1 3 #t 1))
               (ep2 (post-bandwidth-spec-branch-fork! br 3))
               (_st (post-bandwidth-spec-branch-finish! br ep1 3 #f 1)))
          (check (fx> ep2 ep1) => #t)
          (check (hash-ref (post-bandwidth-live-metrics-payload br) "spec_branches_active") => 3)
          (check (hash-ref (post-bandwidth-live-metrics-payload br) "stale_epoch_branch_noops") => 1)
          (check (post-bandwidth-spec-branch-finish! br ep2 3 #t 2) => #t))
        ;; Now install warm history and verify drafting succeeds immediately!
        (lineage-pool-append! lp 555 warm-h 6)
        (let ((f (create-spec-tree-frontier 20 16)))
          (let-values (((nb added)
                        (propose-lineage-tree-frontier-scratch! lp 555 warm-q 2 4 4 f br)))
            (check (fx>= nb 1) => #t)
            (check (fx>= added 2) => #t)))
        (check (hash-ref (post-bandwidth-live-metrics-payload br) "spec_branches_active") => 0)))

    (test-case "M23b: Dirty-cone/stale-epoch installs rejected & zero-mask serve catches dirty slot"
      (let* ((dir (w14-tmp-dir "kont-w14-m23b"))
             (br  (post-bandwidth-live-bridge-create 32 35000 #f dir))
             (m1  (fact-id->cone-mask "fact:tariff-x"))
             (m2  (fact-id->cone-mask "fact:policy-y"))
             (p1  "Resolve tariff-x canonical quote")
             (p2  "Resolve policy-y canonical quote"))
        (check (fx= (fxand m1 m2) 0) => #t)
        (post-bandwidth-boot-serving-plane! br 1)
        ;; Retract fact:tariff-x -> worldEpoch 1 -> 2, m1 dirty
        (post-bandwidth-on-fact-mutation! br "fact:tariff-x" #f 1001)
        ;; 1. Dirty-cone install MUST fail closed (slot == -1)
        (check (post-bandwidth-install-short-circuit!
                 br (epistemic-string-hash-unboxed p1) 0 m1 (lambda (_) "POISON") 11 1101 -1 2)
               => -1)
        ;; 2. Stale compile-world-epoch (1 != 2) on clean cone MUST fail closed (slot == -1)
        (check (post-bandwidth-install-short-circuit!
                 br (epistemic-string-hash-unboxed p2) 0 m2 (lambda (_) "STALE_EP") 12 1201 -1 1)
               => -1)
        ;; 3. Fresh install on clean cone m2 at epoch 2 succeeds
        (let ((slot (post-bandwidth-install-short-circuit!
                      br (epistemic-string-hash-unboxed p2) 0 m2 (lambda (_) "CLEAN_Y") 12 1201 -1 2)))
          (check (fx>= slot 0) => #t)
          ;; Zero-mask OpenAI request hits clean slot
          (let-values (((hit? st _pay _meta)
                        (evaluate-epistemic-http-short-circuit
                          br "req-y-ok" "m" #t p2 #f 0.0 1 #f #f)))
            (check hit? => #t)
            (check st => 'l0-short-circuit))
          ;; Now mark m2 dirty in world-drift directly (simulating concurrent/hydrated unrevoked slot)
          ;; and prove zero-mask OpenAI caller (req-obj = #f -> im = 0) STILL fails closed!
          (world-drift-external-shift! (post-bandwidth-live-bridge-world-drift br) m2)
          (let-values (((hit2? st2 _p2 _m2)
                        (evaluate-epistemic-http-short-circuit
                          br "req-y-dirty-zero-mask" "m" #t p2 #f 0.0 1 #f #f)))
            (check hit2? => #f)
            (check st2 => 'dirty-cone-reverify-required)))
        (let ((met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref met "blocked_dirty_installs") => 2)
          (check (hash-ref met "coherent_lease_safe") => #t))))

    (test-case "M23c/d: Semantic reload blocks stale L0, GDN reload keeps warm, constraints fail closed"
      (let* ((dir (w14-tmp-dir "kont-w14-m23c"))
             (br  (post-bandwidth-live-bridge-create 32 35000 #f dir))
             (m   (fact-id->cone-mask "fact:vat-z"))
             (p   "Canonical VAT Z rate"))
        (post-bandwidth-boot-serving-plane! br 1)
        (check (fx>= (post-bandwidth-install-short-circuit!
                       br (epistemic-string-hash-unboxed p) 0 m (lambda (_) "VAT_Z_V1") 21 2101)
                     0)
               => #t)
        ;; 1. Resource-only GDN slot-limit reload (8 -> 4) keeps policy_epoch=1 & warm hit!
        (check (post-bandwidth-hot-reload-config! br #t 1 4) => 'applied)
        (let-values (((hit1? st1 _p1 _m1)
                      (evaluate-epistemic-http-short-circuit
                        br "r-gdn-warm" "m" #t p #f 0.0 1 #f #f)))
          (check hit1? => #t)
          (check st1 => 'l0-short-circuit))
        ;; 2. Output constraints (ban_substr, stop, mismatched enable_thinking) MUST fail closed!
        (let-values (((h-ban s-ban _pb _mb)
                      (evaluate-epistemic-http-short-circuit
                        br "r-ban" "m" #t p #f 0.0 1 #f (hash ("ban_substr" "VAT")))))
          (check h-ban => #f)
          (check s-ban => 'intent-open-gpu-fallback))
        (let-values (((h-stp s-stp _ps _ms)
                      (evaluate-epistemic-http-short-circuit
                        br "r-stp" "m" #t p #f 0.0 1 #f (hash ("stop" (list "\n"))))))
          (check h-stp => #f)
          (check s-stp => 'intent-open-gpu-fallback))
        (let-values (((h-th s-th _pt _mt)
                      (evaluate-epistemic-http-short-circuit
                        br "r-th" "m" #t p #f 0.0 1 #f (hash ("enable_thinking" #f)))))
          (check h-th => #f)
          (check s-th => 'intent-open-gpu-fallback))
        ;; 3. Semantic config reload (enable-thinking #t -> #f) bumps policy_epoch -> 2 & rejects V1!
        (check (post-bandwidth-hot-reload-config! br #f 1 4) => 'applied)
        (let-values (((h-st s-st _pc _mc)
                      (evaluate-epistemic-http-short-circuit
                        br "r-cfg-stale" "m" #t p #f 0.0 1 #f (hash ("enable_thinking" #f)))))
          (check h-st => #f)
          (check s-st => 'config-epoch-stale))
        ;; 4. Re-installing under new policy_epoch=2 restores warm hits cleanly
        (check (fx>= (post-bandwidth-install-short-circuit!
                       br (epistemic-string-hash-unboxed p) 0 m (lambda (_) "VAT_Z_V2") 22 2201)
                     0)
               => #t)
        (let-values (((h-v2 s-v2 pay-v2 _)
                      (evaluate-epistemic-http-short-circuit
                        br "r-v2" "m" #t p #f 0.0 1 #f (hash ("enable_thinking" #f)))))
          (check h-v2 => #t)
          (check s-v2 => 'l0-short-circuit)
          (check (hash-ref (hash-ref (car (hash-ref pay-v2 "choices")) "message") "content")
                 => "VAT_Z_V2"))
        (let ((met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref met "config_policy_epoch") => 2)
          (check (hash-ref met "blocked_config_stale") => 1)
          (check (hash-ref met "blocked_constraint_mismatches") => 3)
          (check (hash-ref met "unnecessary_config_wipes") => 0)
          (check (hash-ref met "coherent_lease_safe") => #t))))))
