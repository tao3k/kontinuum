;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for Constitutional Law 24:
;;;   `reasoning/temporal-causality/epistemic-direct-mount-fanout-policy.ss`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy)

(export epistemic-direct-mount-fanout-policy-pure-pbt-test)

(def (%mk-fence gen: (gen 5) model: (model "m-1") arch: (arch 7) dtype: (dtype "fp16") tenant: (tenant "t-1")
                epoch: (epoch 3) entity: (entity "e-b1") tsha: (tsha "sha-1")
                sha-ok?: (sha-ok? #t) hdr-ok?: (hdr-ok? #t) recur: (recur 48) hbytes: (hbytes 4096) gpu: (gpu 0))
  (make-causal-prefetch-fence-record
    gen model arch dtype tenant epoch entity tsha sha-ok? hdr-ok? recur hbytes gpu))

(def (%mk-query model: (model "m-1") arch: (arch 7) dtype: (dtype "fp16") tenant: (tenant "t-1")
                epoch: (epoch 3) entity: (entity "e-b1") tsha: (tsha "sha-1")
                gdn?: (gdn? #t) exp-recur: (exp-recur 48))
  (make-tier-disk-live-query
    model arch dtype tenant epoch entity tsha gdn? exp-recur))

(def epistemic-direct-mount-fanout-policy-pure-pbt-test
  (test-suite "epistemic-direct-mount-fanout-policy-pure-pbt-test"
    (test-case "direct-live-choose-mount-plan enforces fail-closed, dual-target boundary, and disk backing"
      (let* ((d-bad-cpu (direct-live-choose-mount-plan DirectFusedMountPolicy. #f #t #t 100 200 1000))
             (d-zero    (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #t #t 100 0 1000))
             (d-neg     (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #t #t 100 -5 1000))
             ;; Exact boundary active + slab == max-uma -> dual-target-fused-1cb
             (d-dual-eq (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #t #t 700 300 1000))
             ;; Over UMA cap -> falls through to direct-live-zero-dup when disk-backed
             (d-dl-over (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #t #t 701 300 1000))
             ;; Retain false + disk-backed -> direct-live-zero-dup
             (d-dl-no-t1 (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #t #f 100 300 1000))
             ;; No disk backing + over UMA cap -> reject-fail-closed
             (d-nodisk  (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #f #t 701 300 1000))
             (d-nodisk2 (direct-live-choose-mount-plan DirectFusedMountPolicy. #t #f #f 100 300 1000)))
        (for-each
          (lambda (d)
            (check (direct-live-mount-decision-strategy d) => 'reject-fail-closed)
            (check (direct-live-mount-decision-command-buffers-used d) => 0)
            (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 0)
            (check (direct-live-mount-decision-pf1c-invalidated? d) => #f)
            (check (direct-live-mount-decision-gdn-restored? d) => #f)
            (check (direct-live-mount-decision-reason d) => 'emkv2-cpu-validation-failed))
          (list d-bad-cpu d-zero d-neg))
        (check (direct-live-mount-decision-strategy d-dual-eq) => 'dual-target-fused-1cb)
        (check (direct-live-mount-decision-command-buffers-used d-dual-eq) => 1)
        (check (direct-live-mount-decision-extra-private-gpu-bytes d-dual-eq) => 300)
        (check (direct-live-mount-decision-pf1c-invalidated? d-dual-eq) => #t)
        (check (direct-live-mount-decision-gdn-restored? d-dual-eq) => #t)
        (check (direct-live-mount-decision-reason d-dual-eq) => 'dual-target-fused-1cb-tier1-fit)
        (for-each
          (lambda (d)
            (check (direct-live-mount-decision-strategy d) => 'direct-live-zero-dup)
            (check (direct-live-mount-decision-command-buffers-used d) => 1)
            (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 0)
            (check (direct-live-mount-decision-pf1c-invalidated? d) => #t)
            (check (direct-live-mount-decision-gdn-restored? d) => #t)
            (check (direct-live-mount-decision-reason d) => 'direct-live-zero-dup-1cb-disk-backed))
          (list d-dl-over d-dl-no-t1))
        (for-each
          (lambda (d)
            (check (direct-live-mount-decision-strategy d) => 'reject-fail-closed)
            (check (direct-live-mount-decision-command-buffers-used d) => 0)
            (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 0)
            (check (direct-live-mount-decision-reason d) => 'direct-live-requires-kontslb-backing))
          (list d-nodisk d-nodisk2))))

    (test-case "direct-live-can-reuse-without-remount forbids dirty state and mismatched ids"
      (check (direct-live-can-reuse-without-remount? DirectFusedMountPolicy. "e-a" "e-a" #f) => #t)
      (check (direct-live-can-reuse-without-remount? DirectFusedMountPolicy. "e-a" "e-a" #t) => #f)
      (check (direct-live-can-reuse-without-remount? DirectFusedMountPolicy. "e-a" "e-b" #f) => #f)
      (check (direct-live-can-reuse-without-remount? DirectFusedMountPolicy. #f "e-a" #f) => #f))

    (test-case "causal-fanout-plan-batch caps Top-K, preserves pooled successors, and evicts oldest non-successors"
      (let* ((edges '(("f0" . "f0")
                      ("f0" . "res-1")
                      ("f0" . "def-1")
                      ("f0" . "zero-sz")
                      ("f0" . "huge-sz")
                      ("f0" . "b1")
                      ("f0" . "b1")
                      ("f0" . "b2")
                      ("f0" . "b3")
                      ("f0" . "b4")
                      ("other" . "z9")
                      bad-edge))
             (sizes '(("res-1" . 100) ("def-1" . 100) ("zero-sz" . 0) ("huge-sz" . 5000)
                      ("b1" . 400) ("b2" . 400) ("b3" . 400) ("b4" . 400)))
             ;; Pooled items include: defeated entry, already-wanted b1, and two stale non-successors (seq 20 and seq 5)
             (pooled (list (make-causal-fanout-pool-item-desc "def-1" 100 1)
                           (make-causal-fanout-pool-item-desc "b1" 400 10)
                           (make-causal-fanout-pool-item-desc "old-newer" 300 20)
                           (make-causal-fanout-pool-item-desc "old-oldest" 300 5)))
             ;; max-fanout-k=5 gets clamped to policy max (3); max-host-bytes=1200 forces eviction of oldest first
             (p1 (causal-fanout-plan-batch
                   CausalDiamondFanoutPolicy.
                   "f0" edges '("res-1") '("def-1") pooled sizes 5 1200))
             ;; All successors already pooled -> all-causal-diamond-branches-already-pooled
             (p2 (causal-fanout-plan-batch
                   CausalDiamondFanoutPolicy.
                   "f0" '(("f0" . "b1")) '() '()
                   (list (make-causal-fanout-pool-item-desc "b1" 400 10))
                   sizes 3 1200))
             ;; Negative/zero max-fanout-k or no eligible branch -> no-eligible-causal-diamond-branch
             (p3 (causal-fanout-plan-batch
                   CausalDiamondFanoutPolicy.
                   "f0" edges '("res-1") '("def-1") '() sizes -2 1200))
             ;; Tight byte budget that cannot admit b2 even after evicting stale pool items
             (p4 (causal-fanout-plan-batch
                   CausalDiamondFanoutPolicy.
                   "f0" '(("f0" . "b1") ("f0" . "b2")) '() '()
                   (list (make-causal-fanout-pool-item-desc "b1" 400 10)
                         (make-causal-fanout-pool-item-desc "stale-a" 300 2))
                   '(("b1" . 400) ("b2" . 400)) 3 600)))
        (check (causal-fanout-batch-plan-reason p1) => 'admit-causal-diamond-fanout-batch)
        (check (causal-fanout-batch-plan-selected-targets p1) => '(("b2" . 400) ("b3" . 400)))
        (check (causal-fanout-batch-plan-retained-pool-ids p1) => '("b1"))
        ;; Both def-1 and old-oldest/old-newer evicted (oldest evicted before newer!)
        (check (causal-fanout-batch-plan-evict-pool-ids p1) => '("def-1" "old-oldest" "old-newer"))
        (check (causal-fanout-batch-plan-total-planned-host-bytes p1) => 1200)
        (check (causal-fanout-batch-plan-speculative-gpu-bytes p1) => 0)
        (check (causal-fanout-batch-plan-reason p2) => 'all-causal-diamond-branches-already-pooled)
        (check (causal-fanout-batch-plan-selected-targets p2) => '())
        (check (causal-fanout-batch-plan-retained-pool-ids p2) => '("b1"))
        (check (causal-fanout-batch-plan-total-planned-host-bytes p2) => 400)
        (check (causal-fanout-batch-plan-reason p3) => 'no-eligible-causal-diamond-branch)
        (check (causal-fanout-batch-plan-selected-targets p3) => '())
        (check (causal-fanout-batch-plan-total-planned-host-bytes p3) => 0)
        (check (causal-fanout-batch-plan-reason p4) => 'all-causal-diamond-branches-already-pooled)
        (check (causal-fanout-batch-plan-evict-pool-ids p4) => '("stale-a"))
        (check (causal-fanout-batch-plan-total-planned-host-bytes p4) => 400)))

    (test-case "causal-fanout-evaluate-pool-promote enforces 7-axis, epoch, defeat, GDN, and mount strategy"
      (let* ((q  (%mk-query))
             (f  (%mk-fence))
             ;; Pool miss
             (r-miss (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. #f q #f #t #t #f 100 400 1000))
             ;; Target defeated
             (r-def  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. f q #t #t #t #f 100 400 1000))
             ;; Entity mismatch
             (r-ent  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence entity: "e-other") q #f #t #t #f 100 400 1000))
             ;; Foreign model / arch / dtype / tenant
             (r-mod  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence model: "m-2") q #f #t #t #f 100 400 1000))
             (r-arch (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence arch: 99) q #f #t #t #f 100 400 1000))
             (r-dt   (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence dtype: "bf16") q #f #t #t #f 100 400 1000))
             (r-ten  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence tenant: "t-2") q #f #t #t #f 100 400 1000))
             ;; Stale graph epoch
             (r-ep   (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence epoch: 2) q #f #t #t #f 100 400 1000))
             ;; Tokens sha mismatch
             (r-sha  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence tsha: "sha-bad") q #f #t #t #f 100 400 1000))
             ;; Unverified payload / header / cpu / nonzero speculative GPU
             (r-unv1 (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence sha-ok?: #f) q #f #t #t #f 100 400 1000))
             (r-unv2 (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence hdr-ok?: #f) q #f #t #t #f 100 400 1000))
             (r-unv3 (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. f q #f #f #t #f 100 400 1000))
             (r-unv4 (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence gpu: 64) q #f #t #t #f 100 400 1000))
             ;; GDN recur mismatch vs non-GDN model
             (r-gdn  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. (%mk-fence recur: 12) q #f #t #t #f 100 400 1000))
             ;; Promote direct-live vs dual-target vs unbacked fail-closed
             (r-dl   (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. f q #f #t #t #f 100 400 1000))
             (r-dt1  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. f (%mk-query gdn?: #f exp-recur: 0) #f #t #t #t 100 400 1000))
             (r-rej  (causal-fanout-evaluate-pool-promote CausalDiamondFanoutPolicy. f q #f #t #f #f 100 400 1000)))
        (check (causal-fanout-pool-promote-plan-decision r-miss) => 'pool-miss)
        (check (causal-fanout-pool-promote-plan-reason r-miss) => 'fanout-pool-miss)
        (check (causal-fanout-pool-promote-plan-reason r-def) => 'fanout-target-defeated-dred)
        (check (causal-fanout-pool-promote-plan-reason r-ent) => 'fanout-entity-mismatch)
        (for-each (lambda (r)
                    (check (causal-fanout-pool-promote-plan-decision r) => 'reject-stale-or-defeated)
                    (check (causal-fanout-pool-promote-plan-reason r) => 'fanout-foreign-model-or-tenant))
                  (list r-mod r-arch r-dt r-ten))
        (check (causal-fanout-pool-promote-plan-reason r-ep) => 'fanout-stale-graph-epoch)
        (check (causal-fanout-pool-promote-plan-reason r-sha) => 'fanout-tokens-sha-mismatch)
        (for-each (lambda (r)
                    (check (causal-fanout-pool-promote-plan-decision r) => 'reject-stale-or-defeated)
                    (check (causal-fanout-pool-promote-plan-reason r) => 'fanout-unverified-payload))
                  (list r-unv1 r-unv2 r-unv3 r-unv4))
        (check (causal-fanout-pool-promote-plan-reason r-gdn) => 'fanout-gdn-recur-count-mismatch)
        (check (causal-fanout-pool-promote-plan-decision r-dl) => 'promote-direct-live-zero-fg-io)
        (check (causal-fanout-pool-promote-plan-fg-disk-read-bytes r-dl) => 0)
        (check (causal-fanout-pool-promote-plan-decision r-dt1) => 'promote-dual-target-zero-fg-io)
        (check (causal-fanout-pool-promote-plan-fg-disk-read-bytes r-dt1) => 0)
        (check (causal-fanout-pool-promote-plan-decision r-rej) => 'reject-stale-or-defeated)
        (check (causal-fanout-pool-promote-plan-reason r-rej) => 'direct-live-requires-kontslb-backing)
        (check (pair? (causal-fanout-policy-slot-dependencies CausalDiamondFanoutPolicy.)) => #t)
        (check (.@ CausalDiamondFanoutPolicy. max-fanout-k) => +direct-live-default-max-fanout-k+)))))
