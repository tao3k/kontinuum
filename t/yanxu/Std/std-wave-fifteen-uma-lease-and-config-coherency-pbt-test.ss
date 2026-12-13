;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-15 (Ceiling XXXII / Defect M29a-M29c) Hygienic `Std.Testing` POO PBT,
;;; Complexity & Live Cross-Plane Integration Suite
;;; (`t/yanxu/Std/std-wave-fifteen-uma-lease-and-config-coherency-pbt-test.ss`).

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/reasoning/decision-head/decision-head)

(export decision-head-uma-lease-pbt-test
        wave-fifteen-uma-lease-and-config-coherency-test)

(def %wf-tmp-seq 0)
(def (wf-tmp-dir tag)
  (set! %wf-tmp-seq (fx+ %wf-tmp-seq 1))
  (string-append "/tmp/" tag "-" (number->string (now-ms)) "-" (number->string %wf-tmp-seq)))

;; 1. Hygienic `Std.Testing` POO Specification (`O-const` + 3 PBT properties x 160 trials)
(define-algorithm-spec DecisionHeadUmaLeaseSpec. [AlgorithmVerificationSpec.]
  (engine: DecisionHeadUmaLeaseEngine.)
  (feature: 'decision-head-uma-lease-governor)
  (zero-ulp?: #t)
  (properties
    (property "exclusive-uma-lease-and-generation-fence" (spec)
      (trials: 160)
      (seed: 15001)
      ((owner-a (gen-fixnum-range 1 1000))
       (delta   (gen-fixnum-range 1 500)))
      (let* ((owner-b (fx+ owner-a delta))
             (ul      (uma-lease-create)))
        (let-values (((ok-a gen-a) (uma-lease-try-acquire! ul owner-a))
                     ((ok-b gen-b) (uma-lease-try-acquire! ul owner-b)))
          (let* ((ver-good  (uma-lease-verify-resident! ul owner-a gen-a))
                 (ver-other (uma-lease-verify-resident! ul owner-b gen-a))
                 (ver-stale (uma-lease-verify-resident! ul owner-a (fx- gen-a 1)))
                 (rel-other (uma-lease-release! ul owner-b))
                 (rel-good  (uma-lease-release! ul owner-a)))
            (let-values (((ok-b-after gen-b-after) (uma-lease-try-acquire! ul owner-b)))
              (and ok-a (not ok-b) (fx= gen-b 0)
                   ver-good (not ver-other) (not ver-stale)
                   (not rel-other) rel-good
                   ok-b-after (fx> gen-b-after gen-a)
                   (fx= (uma-lease-uma-clobbers ul) 0)
                   (uma-lease-safe? ul)))))))

    (property "prefix-anchor-watermark-epoch-aba-soundness" (spec)
      (trials: 160)
      (seed: 15002)
      ((slot-id (gen-fixnum-range 0 15))
       (lim     (gen-fixnum-range 1 16))
       (sep     (gen-fixnum-range 1 32))
       (wep     (gen-fixnum-range 1 32))
       (pep     (gen-fixnum-range 1 32)))
      (let* ((ul    (uma-lease-create))
             (v-ok  (uma-lease-check-prefix-anchor! ul slot-id lim #t sep sep wep wep pep pep))
             (v-aba (uma-lease-check-prefix-anchor! ul slot-id lim #t (fx+ sep 1) sep wep wep pep pep))
             (v-wdr (uma-lease-check-prefix-anchor! ul slot-id lim #t sep sep (fx+ wep 1) wep pep pep))
             (v-pdr (uma-lease-check-prefix-anchor! ul slot-id lim #t sep sep wep wep (fx+ pep 1) pep)))
        (and (if (fx< slot-id lim)
               (eq? v-ok 'hit-clean)
               (eq? v-ok 'evict-draining-watermark))
             (eq? v-aba 'evict-aba-slot-mismatch)
             (if (fx< slot-id lim)
               (and (eq? v-wdr 'evict-epoch-drift)
                    (eq? v-pdr 'evict-epoch-drift))
               (and (eq? v-wdr 'evict-draining-watermark)
                    (eq? v-pdr 'evict-draining-watermark)))
             (fx= (uma-lease-stale-anchor-restores ul) 0)
             (fx= (uma-lease-draining-anchor-pins ul) 0)
             (uma-lease-safe? ul))))

    (property "still-slab-invariants-preserved-across-cycles" (spec)
      (trials: 160)
      (seed: 15003)
      ((cycles (gen-fixnum-range 1 16))
       (sid    (gen-fixnum-range 0 7)))
      (let ((ul (uma-lease-create)))
        (let lp ((i 0))
          (when (fx< i cycles)
            (let-values (((ok? lg) (uma-lease-try-acquire! ul (fx+ i 1))))
              (when ok?
                (uma-lease-verify-resident! ul (fx+ i 1) lg)
                (uma-lease-record-prefix-seed! ul sid (fx+ i 1) 1 1)
                (uma-lease-release! ul (fx+ i 1))))
            (lp (fx+ i 1))))
        (let ((iface (cast StillSlabIface (uma-lease-cell ul))))
          (and (fx= (StillSlabIface-stride-words iface) +DHUL-SLAB-WORDS+)
               (fx= (fxmodulo (slab-cell-aligned-byte-addr
                                8 (StillSlabIface-pad-words iface) 0
                                (StillSlabIface-stride-words iface))
                              128)
                    0)
               (fx= (uma-lease-acquisitions ul) cycles)
               (fx= (uma-lease-owner ul) 0)
               (uma-lease-safe? ul))))))
  (complexity
    (complexity-law "uma-lease-anchor-gate-const-time-across-history" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((ul (uma-lease-create)))
          (let lp ((i 0))
            (when (fx< i n)
              (uma-lease-check-prefix-anchor! ul 2 8 #t 3 3 1 1 1 1)
              (lp (fx+ i 1))))
          ul))
      (op: (ul _n)
        (uma-lease-check-prefix-anchor! ul 2 8 #t 3 3 1 1 1 1))))
  (benchmarks
    (benchmark "uma-lease-acquire-verify-release-hot" (spec)
      (iters: 80000)
      (samples: 5)
      (max-us-per-op: 50.0)
      (setup: () (uma-lease-create))
      (op: (ul)
        (let-values (((ok? lg) (uma-lease-try-acquire! ul 7)))
          (when ok?
            (uma-lease-verify-resident! ul 7 lg)
            (uma-lease-release! ul 7)))))))

(define-algorithm-test-suite decision-head-uma-lease-pbt-test
  "Std.Algorithms Engine #30 DecisionHeadUmaLease Spec"
  DecisionHeadUmaLeaseSpec.)

;; 2. Live Cross-Plane Integration Tests (M29a + M29b + M29c)
(def wave-fifteen-uma-lease-and-config-coherency-test
  (test-suite "Wave-15 Ceiling XXXII Cross-Plane Closure (M29a, M29b, M29c)"

    (test-case "M29a: Live Runtime.config sync propagates semantic flips, purges distiller & preserves warm GDN shrink"
      (let* ((dir  (wf-tmp-dir "kont-w15-m29a"))
             (rt   (make-dynamic-config-runtime))
             (br   (epistemic-bridge-create 32 28000 #f dir))
             (_bt  (epistemic-boot-serving-plane! br 1))
             (_att (epistemic-attach-dynamic-config! br rt))
             (pr-a "Canonical deterministic invoice hash A")
             (pr-b "Canonical deterministic invoice hash B")
             (cdig "sha256:w15-m29a")
             (cm-a (fact-id->cone-mask "fact:w15-a"))
             (cm-b (fact-id->cone-mask "fact:w15-b"))
             (obj-a (hash ("fact_ids" (list "fact:w15-a"))))
             (obj-b (hash ("fact_ids" (list "fact:w15-b"))))
             (obj-bad-th (hash ("fact_ids" (list "fact:w15-b")) ("enable_thinking" #f))))
        ;; Install warm L0 morphism under policy-epoch 1 (enable-thinking = #t)
        (check (fx>= (epistemic-install-short-circuit!
                       br (epistemic-string-hash-unboxed pr-a)
                       (epistemic-string-hash-unboxed cdig)
                       cm-a (lambda (_) "INV_A_V1") 301 301)
                     0)
               => #t)
        ;; M29a: Explicit mismatched enable_thinking on L2 observation MUST be ignored!
        (let-values (((v-bad cnt-bad _sl-bad)
                      (observe-epistemic-l2-completion!
                        br pr-b cdig 0.0 1 #f "INV_B_WRONG" obj-bad-th)))
          (check v-bad => 'ignored)
          (check cnt-bad => 0))
        ;; Accumulate 2 clean probationary observations (k = 3)
        (let-values (((v1 c1 _s1) (observe-epistemic-l2-completion! br pr-b cdig 0.0 1 #f "INV_B_V1" obj-b))
                     ((v2 c2 _s2) (observe-epistemic-l2-completion! br pr-b cdig 0.0 1 #f "INV_B_V1" obj-b)))
          (check v1 => 'probation) (check c1 => 1)
          (check v2 => 'probation) (check c2 => 2))
        (check (probationary-distiller-candidate-count (epistemic-bridge-distiller br)) => 1)
        ;; Resource-only Runtime.config override (gdn-snapshot-slots 8 -> 4):
        ;; MUST preserve policy-epoch == 1, warm L0 hit, AND warm distiller candidate!
        (dynamic-config-reload-json!
          rt 'serving
          "{\"gdn-snapshot-slots\": 4, \"enable-thinking\": true, \"fact-projection-mode\": \"dfa-constrained\"}")
        (check (epistemic-sync-dynamic-config! br) => #t)
        (let ((m1 (epistemic-live-metrics-payload br)))
          (check (hash-ref m1 "config_policy_epoch") => 1)
          (check (hash-ref m1 "config_gdn_soft_limit") => 4)
          (check (hash-ref m1 "probation_candidates") => 1))
        (let-values (((hit? st _p _m)
                      (evaluate-epistemic-http-short-circuit br "r-warm" "m" #t pr-a cdig 0.0 1 #f obj-a)))
          (check hit? => #t)
          (check st => 'l0-short-circuit))
        ;; Semantic Runtime.config override (enable-thinking #t -> #f, mode -> 'decision-head):
        ;; MUST bump policy-epoch -> 2, purge stale distiller candidates -> 0, and block stale L0 slot!
        (dynamic-config-reload-json!
          rt 'serving
          "{\"gdn-snapshot-slots\": 4, \"enable-thinking\": false, \"fact-projection-mode\": \"decision-head\"}")
        (check (epistemic-sync-dynamic-config! br) => #t)
        (let ((m2 (epistemic-live-metrics-payload br)))
          (check (hash-ref m2 "config_policy_epoch") => 2)
          (check (hash-ref m2 "probation_candidates") => 0))
        (let-values (((hit2? st2 _p2 _m2)
                      (evaluate-epistemic-http-short-circuit br "r-stale" "m" #t pr-a cdig 0.0 1 #f obj-a)))
          (check hit2? => #f)
          (check st2 => 'config-epoch-stale))))

    (test-case "M29b: 8-thread Actor-Fanout concurrent UMA mount lease preserves 0 clobbers & exact serialization"
      (let* ((ul         (uma-lease-create))
             (mu         (make-mutex 'w15-uma-stress))
             (in-crit    (make-atomic-fxbox 0))
             (overlaps   (make-atomic-fxbox 0))
             (n-threads  8)
             (iters      250)
             (threads
              (let mk ((t 0) (acc '()))
                (if (fx>= t n-threads)
                  acc
                  (mk (fx+ t 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let ((aid (fx+ t 1)))
                              (let lp ((i 0))
                                (when (fx< i iters)
                                  (when (fx> (uma-lease-owner ul) 0)
                                    (uma-lease-record-wait-contention! ul))
                                  (mutex-lock! mu)
                                  (unwind-protect
                                    (let-values (((ok? lg) (uma-lease-try-acquire! ul aid)))
                                      (if (not ok?)
                                        (atomic-fxbox-fetch-add! overlaps 1 (memory-order relaxed))
                                        (unwind-protect
                                          (let ((prev (atomic-fxbox-fetch-add! in-crit 1 (memory-order acquire-release))))
                                            (when (not (fx= prev 0))
                                              (atomic-fxbox-fetch-add! overlaps 1 (memory-order relaxed)))
                                            (unless (uma-lease-verify-resident! ul aid lg)
                                              (atomic-fxbox-fetch-add! overlaps 1 (memory-order relaxed)))
                                            (atomic-fxbox-fetch-add! in-crit -1 (memory-order acquire-release)))
                                          (uma-lease-release! ul aid))))
                                    (mutex-unlock! mu))
                                  (lp (fx+ i 1)))))))
                        acc))))))
        (for-each thread-join! threads)
        (check (atomic-fxbox-ref overlaps (memory-order acquire)) => 0)
        (check (uma-lease-acquisitions ul) => (* n-threads iters))
        (check (uma-lease-uma-clobbers ul) => 0)
        (check (uma-lease-owner ul) => 0)
        (check (uma-lease-safe? ul) => #t)))

    (test-case "M29c: Prefix-anchor cache evicts fail-closed on draining watermark, world/policy drift & ABA recycle"
      ;; Build a lightweight synthetic pool matching `gdn-lineage-pool.ss` vector layout (7 slots)
      ;; so we can test `decision-head-prefix-cache-validate!` without requiring Metal GPU weights.
      (let* ((cap   8)
             (svec  (make-vector cap #f))
             (_init (do ((s 0 (fx+ s 1))) ((fx>= s cap))
                      (vector-set! svec s (vector #f 0 0 0 -1 -1 '()))))
             (pool  (vector #f cap svec (make-s64vector 8 0) (make-completion-fifo-gate 'syn-pool) cap '()))
             (cache (make-decision-head-prefix-cache #f pool 5 '(10 20 30) 0 0 0 0 7 1 1 (uma-lease-create))))
        ;; Slot 5 allocated with refcount=1, epoch=7, soft-limit=8 -> clean hit!
        (vector-set! svec 5 (vector #t 1 7 3 -1 -1 '()))
        (check (decision-head-prefix-cache-validate! cache 1 1) => 'hit-clean)
        (check (decision-head-prefix-cache-slot-id cache) => 5)
        ;; M22a shrink soft-limit 8 -> 4 -> slot 5 >= 4 MUST evict & release immediately!
        (vector-set! pool 5 4)
        (check (decision-head-prefix-cache-validate! cache 1 1) => 'evict-draining-watermark)
        (check (decision-head-prefix-cache-slot-id cache) => -1)
        (check (vector-ref (vector-ref svec 5) 0) => #f)
        ;; Reseed on slot 2 (below soft-limit 4), epoch=9, world=1, policy=1
        (vector-set! svec 2 (vector #t 1 9 3 -1 -1 '()))
        (set! (decision-head-prefix-cache-slot-id cache) 2)
        (set! (decision-head-prefix-cache-bound-slot-epoch cache) 9)
        (set! (decision-head-prefix-cache-bound-world-epoch cache) 1)
        (set! (decision-head-prefix-cache-bound-policy-epoch cache) 1)
        ;; World-epoch advance 1 -> 2 MUST evict & release!
        (check (decision-head-prefix-cache-validate! cache 2 1) => 'evict-epoch-drift)
        (check (decision-head-prefix-cache-slot-id cache) => -1)
        ;; Reseed on slot 1 with epoch=11, then simulate ABA recycle (pool epoch 11 -> 12)
        (vector-set! svec 1 (vector #t 1 12 3 -1 -1 '()))
        (set! (decision-head-prefix-cache-slot-id cache) 1)
        (set! (decision-head-prefix-cache-bound-slot-epoch cache) 11)
        (set! (decision-head-prefix-cache-bound-world-epoch cache) 2)
        (set! (decision-head-prefix-cache-bound-policy-epoch cache) 1)
        (check (decision-head-prefix-cache-validate! cache 2 1) => 'evict-aba-slot-mismatch)
        (check (decision-head-prefix-cache-slot-id cache) => -1)
        (let ((st (decision-head-prefix-cache-stats cache)))
          (check (cdr (assq 'draining-evictions st)) => 1)
          (check (cdr (assq 'epoch-evictions st)) => 1)
          (check (cdr (assq 'aba-evictions st)) => 1)
          (check (cdr (assq 'stale-anchor-restores st)) => 0)
          (check (cdr (assq 'draining-anchor-pins st)) => 0)
          (check (cdr (assq 'safe st)) => #t))))))
