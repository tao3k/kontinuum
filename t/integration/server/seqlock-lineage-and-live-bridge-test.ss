;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-10D (ADR-0193) True-SMP Stress, PBT & Live Serving Bridge Suite:
;;;   1. SRFI-230 Seqlock concurrent 8-reader + live-writer/evictor test
;;;      verifying ZERO torn drafts & exact 16-way striped hit conservation.
;;;   2. Multi-branch zero-alloc scratch parity (`lineage-pool-propose-tree-scratch!`)
;;;      and instant quarantine/parent-link fallback visibility.
;;;   3. Live `PostBandwidthLiveBridge` (Ceilings I-XXIV): live scheduler ticks,
;;;      surgical fact-mutation L0 TLB invalidation, Defect M9 stale-commit block
;;;      with `clean_cone_wasted == 0`, retraction auto-quarantine, and JSON-ready
;;;      `"post_bandwidth_convergence"` telemetry payload verification.

(import :std/test
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge)

(export seqlock-lineage-and-live-bridge-test)

(def (mk-req bisim inv-mask unresolved choices known? est-us bytes bits)
  (make-epistemic-request-desc
    bisim inv-mask 1
    10 20 30 40 50
    unresolved choices known? #t est-us bytes bits))

(def seqlock-lineage-and-live-bridge-test
  (test-suite "Wave-10D (ADR-0193): SRFI-230 Seqlock LineagePool & Live Post-Bandwidth Bridge"

    (test-case "Seqlock 8-reader + concurrent writer produces ZERO torn drafts & exact striped hits"
      (let* ((pool  (lineage-pool-create 32 512))
             (trajA (s32vector 10 20 30 40 101 102 103 104 105 106 107 108))
             (trajB (s32vector 10 20 30 40 201 202 203 204 205 206 207 208))
             (stop? (box #f)))
        (let lp ((k 1))
          (when (<= k 8)
            (lineage-pool-append! pool (* k 1009) trajA 12 1)
            (lp (+ k 1))))
        ;; Concurrent writer continuously appending alternate trajectory versions
        ;; to trigger genuine SRFI-230 Seqlock write-begin/write-end transitions.
        (let* ((writer
                 (spawn
                   (lambda ()
                     (let wlp ((i 0))
                       (when (and (not (unbox stop?)) (< i 300))
                         (let ((lk (* (+ 1 (remainder i 8)) 1009)))
                           (lineage-pool-append! pool lk (if (even? i) trajB trajA) 12 1))
                         (wlp (+ i 1)))))))
               (readers
                 (let rlp ((k 1) (acc '()))
                   (if (> k 8)
                     acc
                     (let ((lk (* k 1009)))
                       (rlp (+ k 1)
                            (cons
                              (spawn
                                (lambda ()
                                  (let ((hist (s32vector 10 20 30 40))
                                        (out  (make-s32vector 16 0))
                                        (torn 0)
                                        (ok   0))
                                    (let lp ((i 0))
                                      (when (< i 2000)
                                        (let ((n (lineage-pool-propose-ngram! pool lk hist 4 8 2 out #f)))
                                          (when (> n 0)
                                            (let ((t0 (s32vector-ref out 0)))
                                              ;; Every returned draft MUST be a consistent suffix of trajA (101..108)
                                              ;; OR trajB (201..208), NEVER a torn mix across versions!
                                              (let ((base (cond ((= t0 101) 101)
                                                                ((= t0 201) 201)
                                                                (else -1))))
                                                (if (= base -1)
                                                  (set! torn (+ torn 1))
                                                  (let chk ((j 0) (good? #t))
                                                    (if (>= j n)
                                                      (if good?
                                                        (set! ok (+ ok 1))
                                                        (set! torn (+ torn 1)))
                                                      (chk (+ j 1)
                                                           (and good? (= (s32vector-ref out j) (+ base j)))))))))))
                                        (lp (+ i 1))))
                                    (cons ok torn))))
                              acc)))))))
          (let ((res (map thread-join! readers)))
            (set-box! stop? #t)
            (thread-join! writer)
            (let ((tot-ok   (foldl + 0 (map car res)))
                  (tot-torn (foldl + 0 (map cdr res))))
              (check tot-torn => 0)
              (check (> tot-ok 15000) => #t)
              (check (= (lineage-pool-hits pool) tot-ok) => #t))))))

    (test-case "Multi-branch reusable scratch exact parity & instant quarantine visibility"
      (let* ((pool (lineage-pool-create 16 512))
             (sc   (lineage-pool-make-scratch))
             (t1   (s32vector 5 6 7 8 11 12 13 14))
             (t2   (s32vector 5 6 7 8 21 22 23 24))
             (t3   (s32vector 5 6 7 8 31 32 33 34))
             (hist (s32vector 5 6 7 8)))
        (lineage-pool-append! pool 701 t1 8 1)
        (lineage-pool-append! pool 701 t2 8 1)
        (lineage-pool-append! pool 701 t3 8 1)
        (let ((bt1 (make-s32vector 64 0)) (bl1 (make-u32vector 4 0))
              (bt2 (make-s32vector 64 0)) (bl2 (make-u32vector 4 0)))
          (let ((nb1 (lineage-pool-propose-tree! pool 701 hist 4 4 2 3 bt1 bl1 #f))
                (nb2 (lineage-pool-propose-tree-scratch! pool 701 hist 4 4 2 3 bt2 bl2 sc #f)))
            (check nb1 => 3)
            (check nb2 => nb1)
            (let lp ((i 0))
              (when (< i 3)
                (check (u32vector-ref bl2 i) => (u32vector-ref bl1 i))
                (let lk ((k 0))
                  (when (< k (u32vector-ref bl1 i))
                    (check (s32vector-ref bt2 (+ (* i 4) k))
                           => (s32vector-ref bt1 (+ (* i 4) k)))
                    (lk (+ k 1))))
                (lp (+ i 1))))))
        ;; Instant atomic quarantine visibility: lock-free fast-path yields immediately
        (let ((out (make-s32vector 16 0)))
          (let-values (((tag1 n1) (lineage-pool-propose-vsync! pool 701 hist 4 8 2 100 #f out)))
            (check tag1 => 'tier1-lineage-draft)
            (check (> n1 0) => #t))
          (lineage-pool-quarantine! pool 701)
          (check (lineage-pool-quarantined? pool 701) => #t)
          (let-values (((tag2 n2) (lineage-pool-propose-vsync! pool 701 hist 4 8 2 100 #f out)))
            (check tag2 => 'quarantined-dead-cone)
            (check n2 => 0)))))

    (test-case "Live PostBandwidthLiveBridge: scheduler ticks, surgical fact mutation, Defect M9 & telemetry"
      (let* ((lpool (lineage-pool-create 32 512))
             (br    (post-bandwidth-live-bridge-create 64 35000 lpool))
             (fs    (post-bandwidth-live-bridge-frame-sched br))
             (maskA (fact-id->cone-mask "fact-alpha-pricing"))
             (maskB (fact-id->cone-mask "fact-beta-inventory")))
        ;; Ensure distinct cone bits for disjoint test (fallback if rare collision)
        (when (= maskA maskB)
          (set! maskB (fact-id->cone-mask "fact-gamma-routing-distinct")))
        (check (not (= maskA maskB)) => #t)

        ;; Install SpecComplete L0 TLB morphisms on disjoint Cone A & Cone B
        (epistemic-scheduler-install-morphism! fs 1101 maskA 1 10 20 30 40 50 1 901 maskA #t (lambda () 'okA) 2 #t)
        (epistemic-scheduler-install-morphism! fs 1102 maskB 1 10 20 30 40 50 2 902 maskB #t (lambda () 'okB) 2 #t)

        ;; Run 10 live scheduler ticks (triggers 120Hz FrameQuantumBank + Ceiling XVII + Long-Horizon)
        (let lp ((i 0))
          (when (< i 10)
            (post-bandwidth-scheduler-tick! br 1.25 4 2)
            (lp (+ i 1))))

        ;; Clean Cone A & Cone B both short-circuit in L0 TLB at world-epoch 1
        (let ((vA0 (post-bandwidth-dispatch-request! br (mk-req 1101 maskA 1 4 #t 900 1024 4.0) 1))
              (vB0 (post-bandwidth-dispatch-request! br (mk-req 1102 maskB 1 4 #t 900 1024 4.0) 1)))
          (check (epistemic-dispatch-verdict-route vA0) => 'l0-tlb-short-circuit)
          (check (epistemic-dispatch-verdict-route vB0) => 'l0-tlb-short-circuit))

        ;; Live bi-temporal fact mutation on Cone A ONLY (retraction valid? = #f)
        (let-values (((m tlb-inv ep2) (post-bandwidth-on-fact-mutation! br "fact-alpha-pricing" #f 9001)))
          (check m => maskA)
          (check (>= tlb-inv 1) => #t)
          (check ep2 => 2)
          ;; Retraction automatically quarantined lineage key 9001 in live LineagePool!
          (check (lineage-pool-quarantined? lpool 9001) => #t)

          ;; Cone A is now dirty -> Defect M9 blocks stale commit cleanly!
          (let ((vA1 (post-bandwidth-dispatch-request! br (mk-req 1101 maskA 1 4 #t 900 1024 4.0) ep2)))
            (check (epistemic-dispatch-verdict-route vA1) => 'dirty-cone-reverify-required))

          ;; Disjoint Cone B is STILL clean & hits L0 TLB at ep2 (`clean_cone_wasted == 0`)!
          (let ((vB1 (post-bandwidth-dispatch-request! br (mk-req 1102 maskB 1 4 #t 900 1024 4.0) ep2)))
            (check (epistemic-dispatch-verdict-route vB1) => 'l0-tlb-short-circuit))

          ;; Stale epoch-1 commit on Cone B is ALSO blocked by Defect M9 epoch fence!
          (let ((vB-stale (post-bandwidth-dispatch-request! br (mk-req 1102 maskB 1 4 #t 900 1024 4.0) 1)))
            (check (epistemic-dispatch-verdict-route vB-stale) => 'dirty-cone-reverify-required))

          ;; Surgical re-verification of Cone A restores commit eligibility!
          (check (post-bandwidth-reverify-cone! br maskA #t) => #t)
          (epistemic-scheduler-install-morphism! fs 1101 maskA 1 10 20 30 40 50 1 901 maskA #t (lambda () 'okA) 2 #t)
          (let ((vA2 (post-bandwidth-dispatch-request! br (mk-req 1101 maskA 1 4 #t 900 1024 4.0) ep2)))
            (check (epistemic-dispatch-verdict-route vA2) => 'l0-tlb-short-circuit)))

        ;; Verify JSON-ready `/metrics` telemetry payload covers Ceilings I-XXIV
        (let ((m (post-bandwidth-live-metrics-payload br)))
          (check (hash-table? m) => #t)
          (check (hash-ref m "paradigm") => "post_bandwidth_epistemic_convergence")
          (check (hash-ref m "scheduler_ticks") => 10)
          (check (hash-ref m "fact_mutations_seen") => 1)
          (check (hash-ref m "dirty_cone_blocks") => 2)
          (check (>= (hash-ref m "ui_headroom_us") 4333) => #t)
          (check (hash-ref m "motifs_refuted") => 1)
          (check (hash-ref m "defect_m8_cross_branch_leaks") => 0)
          (check (hash-ref m "defect_m9_stale_commits") => 0)
          (check (hash-ref m "defect_m9_clean_cone_wasted") => 0)
          (check (>= (hash-ref m "defect_m9_blocked_stale") 2) => #t))))))
