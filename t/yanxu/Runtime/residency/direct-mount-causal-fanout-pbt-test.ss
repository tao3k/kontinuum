;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based & Adversarial Test Suite for Constitutional Law 24:
;;;   Direct-to-Live 1-CB Zero-Duplicate-Snapshot Mount (`DL-1a..1e`) &
;;;   Bounded Top-K Multi-Branch `Org/GQL` Causal Diamond Fan-Out GPU-Zero Pool (`CF-2a..2f`)
;;;   and Constructive Red-Team Refutations (`[RED-NEG-DL-1..7]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
        :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-slab-codec
        :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-fanout-closure)

(export direct-mount-causal-fanout-pbt-test)

(def +diamond-edges+
  '(("sec-root"     . "sec-branch-a")
    ("sec-root"     . "sec-branch-b")
    ("sec-root"     . "sec-branch-c")
    ("sec-branch-a" . "sec-merge")
    ("sec-branch-b" . "sec-merge")
    ("sec-merge"    . "sec-root")))

(def +diamond-sizes+
  '(("sec-root"     . 100000000)
    ("sec-branch-a" . 100000000)
    ("sec-branch-b" . 100000000)
    ("sec-branch-c" . 100000000)
    ("sec-merge"    . 100000000)))

(def (mk-live-q eid (epoch 1) (tenant "tenant-a") (model "m-dig") (sha "sha-ok") (has-gdn? #t) (nrec 48))
  (make-tier-disk-live-query model 777 "f16" tenant epoch eid sha has-gdn? nrec))

(def (mk-fence eid (epoch 1) (tenant "tenant-a") (model "m-dig") (sha "sha-ok")
               (sha-ok? #t) (hdr-ok? #t) (nrec 48) (hb 100000000) (spec-gpu 0))
  (make-causal-prefetch-fence-record 1 model 777 "f16" tenant epoch eid sha sha-ok? hdr-ok? nrec hb spec-gpu))

(def direct-mount-causal-fanout-pbt-test
  (test-suite "Constitutional Law 24: Direct-to-Live 1-CB & Causal Diamond Fan-Out Pool"

    (test-case "DL-1b..1d & [RED-NEG-DL-1]: Direct-to-Live 1-CB vs Dual-Target 1-CB vs Fail-Closed"
      ;; Direct-to-Live Zero-Dup 1-CB (`0 B` Private snapshot alloc, `1 CB`, `PF-1c`!)
      (let ((d (direct-live-choose-mount-plan
                 CausalDiamondFanoutPolicy. #t #t #f 0 100000000 120000000)))
        (check (direct-live-mount-decision-strategy d) => 'direct-live-zero-dup)
        (check (direct-live-mount-decision-command-buffers-used d) => 1)
        (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 0)
        (check (direct-live-mount-decision-pf1c-invalidated? d) => #t)
        (check (direct-live-mount-decision-gdn-restored? d) => #t))
      ;; Dual-Target Fused 1-CB when Tier-1 retention is requested and fits UMA cap!
      (let ((d (direct-live-choose-mount-plan
                 CausalDiamondFanoutPolicy. #t #t #t 50000000 100000000 200000000)))
        (check (direct-live-mount-decision-strategy d) => 'dual-target-fused-1cb)
        (check (direct-live-mount-decision-command-buffers-used d) => 1)
        (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 100000000)
        (check (direct-live-mount-decision-pf1c-invalidated? d) => #t))
      ;; Dual-Target falls back cleanly to Direct-to-Live 1-CB when UMA cap would overflow & disk-backed!
      (let ((d (direct-live-choose-mount-plan
                 CausalDiamondFanoutPolicy. #t #t #t 150000000 100000000 200000000)))
        (check (direct-live-mount-decision-strategy d) => 'direct-live-zero-dup)
        (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 0))
      ;; `[RED-NEG-DL-1]`: Direct-to-Live without KONTSLB1 disk backing MUST reject fail-closed!
      (let ((d (direct-live-choose-mount-plan
                 CausalDiamondFanoutPolicy. #t #f #f 0 100000000 120000000)))
        (check (direct-live-mount-decision-strategy d) => 'reject-fail-closed)
        (check (direct-live-mount-decision-command-buffers-used d) => 0)
        (check (direct-live-mount-decision-extra-private-gpu-bytes d) => 0))
      ;; CPU verification failure MUST reject fail-closed (`0 CB`, `0 B` GPU)!
      (let ((d (direct-live-choose-mount-plan
                 CausalDiamondFanoutPolicy. #f #t #t 0 100000000 200000000)))
        (check (direct-live-mount-decision-strategy d) => 'reject-fail-closed)
        (check (direct-live-mount-decision-command-buffers-used d) => 0)))

    (test-case "DL-1e & [RED-NEG-DL-3]: Dirty post-decode live GDN/SWA forbids silent reuse"
      (check (direct-live-can-reuse-without-remount?
               CausalDiamondFanoutPolicy. "sec-branch-a" "sec-branch-a" #f) => #t)
      (check (direct-live-can-reuse-without-remount?
               CausalDiamondFanoutPolicy. "sec-branch-a" "sec-branch-a" #t) => #f)
      (check (direct-live-can-reuse-without-remount?
               CausalDiamondFanoutPolicy. "sec-branch-a" "sec-branch-b" #f) => #f)
      (check (direct-live-can-reuse-without-remount?
               CausalDiamondFanoutPolicy. #f "sec-branch-a" #f) => #f))

    (test-case "CF-2a..2b & [RED-NEG-DL-4]: Bounded Top-K Causal Diamond Fan-Out & GPU-Zero"
      ;; Diamond `sec-root -> {sec-branch-a, sec-branch-b, sec-branch-c}` with K=2 & host=250 MB
      ;; admits EXACTLY 2 branches (`sec-branch-a`, `sec-branch-b`), `total_host = 200 MB <= 250 MB`, `spec_gpu = 0`!
      (let ((bp (causal-fanout-plan-batch
                  CausalDiamondFanoutPolicy. "sec-root" +diamond-edges+
                  '() '() '() +diamond-sizes+ 2 250000000)))
        (check (map car (causal-fanout-batch-plan-selected-targets bp)) => '("sec-branch-a" "sec-branch-b"))
        (check (causal-fanout-batch-plan-total-planned-host-bytes bp) => 200000000)
        (check (causal-fanout-batch-plan-speculative-gpu-bytes bp) => 0)
        (check (causal-fanout-batch-plan-reason bp) => 'admit-causal-diamond-fanout-batch))
      ;; Defeating `sec-branch-a` skips it cleanly and admits `{sec-branch-b, sec-branch-c}` instead!
      (let ((bp (causal-fanout-plan-batch
                  CausalDiamondFanoutPolicy. "sec-root" +diamond-edges+
                  '() '("sec-branch-a")
                  (list (make-causal-fanout-pool-item-desc "sec-branch-a" 100000000 1)
                        (make-causal-fanout-pool-item-desc "sec-branch-b" 100000000 2))
                  +diamond-sizes+ 2 250000000)))
        (check (causal-fanout-batch-plan-evict-pool-ids bp) => '("sec-branch-a"))
        (check (causal-fanout-batch-plan-retained-pool-ids bp) => '("sec-branch-b"))
        (check (map car (causal-fanout-batch-plan-selected-targets bp)) => '("sec-branch-c"))
        (check (causal-fanout-batch-plan-total-planned-host-bytes bp) => 200000000)
        (check (causal-fanout-batch-plan-speculative-gpu-bytes bp) => 0))
      ;; Tight host budget (`150 MB`) with stale non-successor pooled entry evicts oldest stale entry
      ;; so `active_host <= max_host` NEVER overflows (`[RED-NEG-DL-4]`)!
      (let ((bp (causal-fanout-plan-batch
                  CausalDiamondFanoutPolicy. "sec-branch-a" +diamond-edges+
                  '() '()
                  (list (make-causal-fanout-pool-item-desc "sec-branch-c" 100000000 1))
                  +diamond-sizes+ 2 150000000)))
        (check (causal-fanout-batch-plan-evict-pool-ids bp) => '("sec-branch-c"))
        (check (map car (causal-fanout-batch-plan-selected-targets bp)) => '("sec-merge"))
        (check (<= (causal-fanout-batch-plan-total-planned-host-bytes bp) 150000000) => #t)
        (check (causal-fanout-batch-plan-speculative-gpu-bytes bp) => 0)))

    (test-case "CF-2c..2e & [RED-NEG-DL-5..6]: Commit-Time 7-Axis, DRed, & Epoch Fencing"
      ;; Valid branch promotion -> Direct-to-Live 1-CB (`fg_disk_read_bytes = 0`, `extra_priv = 0`)
      (let ((pp (causal-fanout-evaluate-pool-promote
                  CausalDiamondFanoutPolicy.
                  (mk-fence "sec-branch-b") (mk-live-q "sec-branch-b")
                  #f #t #t #f 0 100000000 120000000)))
        (check (causal-fanout-pool-promote-plan-decision pp) => 'promote-direct-live-zero-fg-io)
        (check (causal-fanout-pool-promote-plan-fg-disk-read-bytes pp) => 0)
        (check (direct-live-mount-decision-extra-private-gpu-bytes
                 (causal-fanout-pool-promote-plan-mount-decision pp)) => 0))
      ;; Valid branch promotion with Tier-1 retention fit -> Dual-Target 1-CB (`fg_disk_read_bytes = 0`)
      (let ((pp (causal-fanout-evaluate-pool-promote
                  CausalDiamondFanoutPolicy.
                  (mk-fence "sec-branch-b") (mk-live-q "sec-branch-b")
                  #f #t #t #t 0 100000000 200000000)))
        (check (causal-fanout-pool-promote-plan-decision pp) => 'promote-dual-target-zero-fg-io)
        (check (causal-fanout-pool-promote-plan-fg-disk-read-bytes pp) => 0))
      ;; `[RED-NEG-DL-5]`: Defeated branch MUST be rejected fail-closed (zero zombie!)
      (let ((pp (causal-fanout-evaluate-pool-promote
                  CausalDiamondFanoutPolicy.
                  (mk-fence "sec-branch-a") (mk-live-q "sec-branch-a")
                  #t #t #t #f 0 100000000 120000000)))
        (check (causal-fanout-pool-promote-plan-decision pp) => 'reject-stale-or-defeated)
        (check (causal-fanout-pool-promote-plan-reason pp) => 'fanout-target-defeated-dred))
      ;; `[RED-NEG-DL-6a]`: Stale `graph_epoch` MUST be rejected fail-closed!
      (let ((pp (causal-fanout-evaluate-pool-promote
                  CausalDiamondFanoutPolicy.
                  (mk-fence "sec-branch-a" 1) (mk-live-q "sec-branch-a" 2)
                  #f #t #t #f 0 100000000 120000000)))
        (check (causal-fanout-pool-promote-plan-decision pp) => 'reject-stale-or-defeated)
        (check (causal-fanout-pool-promote-plan-reason pp) => 'fanout-stale-graph-epoch))
      ;; `[RED-NEG-DL-6b]`: Foreign tenant or foreign model digest MUST be rejected fail-closed!
      (let ((pp (causal-fanout-evaluate-pool-promote
                  CausalDiamondFanoutPolicy.
                  (mk-fence "sec-branch-a" 1 "tenant-foreign") (mk-live-q "sec-branch-a" 1 "tenant-a")
                  #f #t #t #f 0 100000000 120000000)))
        (check (causal-fanout-pool-promote-plan-decision pp) => 'reject-stale-or-defeated)
        (check (causal-fanout-pool-promote-plan-reason pp) => 'fanout-foreign-model-or-tenant))
      ;; GDN recurrent buffer count mismatch MUST be rejected fail-closed!
      (let ((pp (causal-fanout-evaluate-pool-promote
                  CausalDiamondFanoutPolicy.
                  (mk-fence "sec-branch-a" 1 "tenant-a" "m-dig" "sha-ok" #t #t 0)
                  (mk-live-q "sec-branch-a" 1 "tenant-a" "m-dig" "sha-ok" #t 48)
                  #f #t #t #f 0 100000000 120000000)))
        (check (causal-fanout-pool-promote-plan-decision pp) => 'reject-stale-or-defeated)
        (check (causal-fanout-pool-promote-plan-reason pp) => 'fanout-gdn-recur-count-mismatch)))

    (test-case "DL-1a & POO/CLOS-MOP: Reusable Stage Pool & trace-slot-dependencies"
      (let ((sp (make-emmu-kv-reusable-stage-pool-empty 268435456)))
        (check (emmu-kv-reusable-stage-pool-stage-bid sp) => -1)
        (check (emmu-kv-reusable-stage-pool-stage-cap-bytes sp) => 0)
        (check (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp) => 0)
        (check (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp) => 0))
      (let ((deps (causal-fanout-policy-slot-dependencies CausalDiamondFanoutPolicy.)))
        (check (and (pair? deps) (>= (length deps) 5)) => #t))
      (check (.@ EpistemicDirectMountFanoutPipeline. direct-live-zero-dup-1cb?) => #t)
      (check (.@ EpistemicDirectMountFanoutPipeline. gpu-zero-speculative-isolation?) => #t)
      (check (.@ EpistemicDirectMountFanoutPipeline. multi-branch-causal-fanout?) => #t)
      (check (causal-fanout-worker-fault-count) => 0))))
