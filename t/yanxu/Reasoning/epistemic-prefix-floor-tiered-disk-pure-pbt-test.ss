;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for Constitutional Law 22:
;;;   `reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy.ss`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy)

(export epistemic-prefix-floor-tiered-disk-pure-pbt-test)

(def (%mk-fence model: (model "m-gemma") arch: (arch 7) dtype: (dtype "fp16") tenant: (tenant "t-1")
                epoch: (epoch 5) entity: (entity "e-1") tsha: (tsha "sha-tok")
                sha-ok?: (sha-ok? #t) defeated?: (defeated? #f) recur: (recur 0))
  (make-tier-disk-slab-fence
    model arch dtype tenant epoch entity tsha sha-ok? defeated? recur))

(def (%mk-query model: (model "m-gemma") arch: (arch 7) dtype: (dtype "fp16") tenant: (tenant "t-1")
                epoch: (epoch 5) entity: (entity "e-1") tsha: (tsha "sha-tok")
                gdn?: (gdn? #f) exp-recur: (exp-recur 0))
  (make-tier-disk-live-query
    model arch dtype tenant epoch entity tsha gdn? exp-recur))

(def epistemic-prefix-floor-tiered-disk-pure-pbt-test
  (test-suite "epistemic-prefix-floor-tiered-disk-pure-pbt-test"
    (test-case "prefix-floor safe tokens, blocks, and monotonic rewind transitions"
      ;; Clamps negative values to 0 and computes floor(min/32)
      (check (prefix-floor-safe-tokens 128 75 96) => 75)
      (check (prefix-floor-safe-blocks 128 75 96) => 2)
      (check (prefix-floor-safe-tokens 60 75 96) => 60)
      (check (prefix-floor-safe-blocks 60 75 96) => 1)
      (check (prefix-floor-safe-tokens 128 96 40) => 40)
      (check (prefix-floor-safe-tokens -5 96 40) => 0)
      (check (prefix-floor-safe-blocks -5 96 40) => 0)
      ;; Monotonic rewind floor transitions
      (check (prefix-floor-next-rewind-floor 128 64 #f) => 64)
      (check (prefix-floor-next-rewind-floor 32 64 #f) => 32)
      (check (prefix-floor-next-rewind-floor -10 64 #f) => 0)
      (check (prefix-floor-next-rewind-floor 128 0 #f) => 0)
      (check (prefix-floor-next-rewind-floor 128 -1 #f) => 0)
      (check (prefix-floor-next-rewind-floor 128 64 #t) => 0))

    (test-case "prefix-floor-plan-env-sync covers all 5 planner branches"
      ;; 1. hist-blks <= 0 -> noop
      (let ((p0 (prefix-floor-plan-env-sync 0 0 16 1 1 1 1 1 1))
            (pn (prefix-floor-plan-env-sync 64 64 -4 1 1 1 1 1 1)))
        (check (prefix-floor-env-plan-action p0) => 'noop)
        (check (prefix-floor-env-plan-full-rebuild? p0) => #f)
        (check (prefix-floor-env-plan-action pn) => 'noop))
      ;; 2. safe-blks <= 0 -> full-rebuild
      (let ((pf1 (prefix-floor-plan-env-sync 64 16 96 1 1 1 1 1 1)))
        (check (prefix-floor-env-plan-action pf1) => 'full-rebuild)
        (check (prefix-floor-env-plan-start-blk pf1) => 0)
        (check (prefix-floor-env-plan-end-blk pf1) => 3)
        (check (prefix-floor-env-plan-clamped-n-kv pf1) => 96)
        (check (prefix-floor-env-plan-full-rebuild? pf1) => #t))
      ;; 3. prefix-epoch mismatch -> full-rebuild
      (let ((pf2 (prefix-floor-plan-env-sync 96 96 96 2 1 1 1 1 1)))
        (check (prefix-floor-env-plan-action pf2) => 'full-rebuild)
        (check (prefix-floor-env-plan-full-rebuild? pf2) => #t))
      ;; 4. safe-blks < hist-blks -> incr-range [safe-blks .. hist-blks)
      (let ((pi (prefix-floor-plan-env-sync 128 75 96 1 1 1 1 1 1)))
        (check (prefix-floor-env-plan-action pi) => 'incr-range)
        (check (prefix-floor-env-plan-start-blk pi) => 2)
        (check (prefix-floor-env-plan-end-blk pi) => 3)
        (check (prefix-floor-env-plan-safe-blks pi) => 2)
        (check (prefix-floor-env-plan-hist-blks pi) => 3)
        (check (prefix-floor-env-plan-full-rebuild? pi) => #f))
      ;; 5. zero-dispatch-refresh on indexed > safe-end, write-ep mismatch, comp-ep mismatch
      (let ((pz1 (prefix-floor-plan-env-sync 128 96 96 1 1 1 1 1 1))
            (pz2 (prefix-floor-plan-env-sync 96 96 96 1 1 2 1 1 1))
            (pz3 (prefix-floor-plan-env-sync 96 96 96 1 1 1 1 2 1)))
        (check (prefix-floor-env-plan-action pz1) => 'zero-dispatch-refresh)
        (check (prefix-floor-env-plan-clamped-n-kv pz1) => 96)
        (check (prefix-floor-env-plan-action pz2) => 'zero-dispatch-refresh)
        (check (prefix-floor-env-plan-action pz3) => 'zero-dispatch-refresh))
      ;; 6. Clean exact match -> noop
      (let ((pok (prefix-floor-plan-env-sync 96 96 96 1 1 1 1 1 1)))
        (check (prefix-floor-env-plan-action pok) => 'noop)
        (check (prefix-floor-env-plan-safe-blks pok) => 3)
        (check (prefix-floor-env-plan-hist-blks pok) => 3)))

    (test-case "tier-disk 7-axis zero-trust fence rejects every fault and admits exact match"
      (let ((q (%mk-query))
            (q-gdn (%mk-query gdn?: #t exp-recur: 48))
            (q-gdn-zero (%mk-query gdn?: #t exp-recur: 0)))
        (check (tier-disk-reject-reason (%mk-fence) q) => 'admitted)
        (check (tier-disk-fence-admissible? (%mk-fence) q) => #t)
        (check (tier-disk-reject-reason (%mk-fence sha-ok?: #f) q) => 'sha256-payload-corrupted)
        (check (tier-disk-reject-reason (%mk-fence defeated?: #t) q) => 'defeated-entity-zombie-rejected)
        (check (tier-disk-reject-reason (%mk-fence model: "other") q) => 'foreign-model-digest-rejected)
        (check (tier-disk-reject-reason (%mk-fence arch: 99) q) => 'topology-fingerprint-mismatch)
        (check (tier-disk-reject-reason (%mk-fence dtype: "bf16") q) => 'kv-dtype-mismatch)
        (check (tier-disk-reject-reason (%mk-fence tenant: "t-2") q) => 'foreign-tenant-rejected)
        (check (tier-disk-reject-reason (%mk-fence epoch: 4) q) => 'stale-graph-epoch-rejected)
        (check (tier-disk-reject-reason (%mk-fence entity: "e-2") q) => 'entity-id-mismatch)
        (check (tier-disk-reject-reason (%mk-fence tsha: "bad-sha") q) => 'anchor-tokens-digest-mismatch)
        ;; GDN recurrent state completeness
        (check (tier-disk-reject-reason (%mk-fence recur: 48) q-gdn) => 'admitted)
        (check (tier-disk-reject-reason (%mk-fence recur: 0) q-gdn) => 'gdn-incomplete-recurrent-state-rejected)
        (check (tier-disk-reject-reason (%mk-fence recur: 0) q-gdn-zero) => 'gdn-incomplete-recurrent-state-rejected)
        (check (tier-disk-fence-admissible? (%mk-fence recur: 0) q-gdn) => #f)))

    (test-case "three-tier-plan-slab-switch & POO/CLOS-MOP dispatch"
      (let* ((q (%mk-query))
             (f-ok (%mk-fence))
             (f-bad (%mk-fence sha-ok?: #f))
             (lru '(("cold-1" 4096 10)
                    ("e-1" 4096 20)))
             ;; Tier-1 hit
             (p-hit (three-tier-evaluate-slab-switch
                      ThreeTierDiskSlabPolicy. "e-1" #t f-ok q 128 4096 4096 8192 lru 32 #f 1))
             ;; UMA cap smaller than single slab -> not admitted
             (p-cap (three-tier-plan-slab-switch
                      "e-1" #f f-ok q 128 8192 4096 4096 lru 32 #f 1))
             ;; Tier-2 valid disk warm reload -> cut-reprefill = 0, spill = #t
             (p-t2 (three-tier-plan-slab-switch
                     "e-1" #f f-ok q 128 4096 6144 8192 lru 32 #f 1))
             ;; Tier-2 corrupt fence -> fallback to SSOT with exact reason
             (p-corrupt (three-tier-plan-slab-switch
                          "e-1" #f f-bad q 128 4096 6144 8192 lru 32 #f 1))
             ;; Tier-2 missing fence (#f) -> tier2-disk-slab-miss
             (p-miss (three-tier-plan-slab-switch
                       "e-1" #f #f q 128 4096 6144 8192 lru 32 #f 1))
             (obs (three-tier-policy-slot-dependencies)))
        (check (three-tier-slab-switch-plan-admitted? p-hit) => #t)
        (check (three-tier-slab-switch-plan-mode p-hit) => 'tier1-uma-hit)
        (check (three-tier-slab-switch-plan-expected-cut-reprefill p-hit) => 0)
        (check (three-tier-slab-switch-plan-spill-victims-to-disk? p-hit) => #f)
        ;; Effective cert floor rank = max(requested, union-bound-floor) (kills L226 fxmax->fxmin)
        (let ((p-lo-cert (three-tier-plan-slab-switch
                           "e-1" #t f-ok q 128 4096 4096 8192 lru 32 #f -1))
              (p-hi-cert (three-tier-plan-slab-switch
                           "e-1" #t f-ok q 128 4096 4096 8192 lru 32 #f 99)))
          (check (fx>= (three-tier-slab-switch-plan-effective-cert-floor-rank p-lo-cert) 0) => #t)
          (check (three-tier-slab-switch-plan-effective-cert-floor-rank p-hi-cert) => 99))
        (check (three-tier-slab-switch-plan-admitted? p-cap) => #f)
        (check (three-tier-slab-switch-plan-reason p-cap) => 'uma-cap-smaller-than-single-slab)
        (check (three-tier-slab-switch-plan-admitted? p-t2) => #t)
        (check (three-tier-slab-switch-plan-mode p-t2) => 'tier2-disk-warm-reload)
        (check (three-tier-slab-switch-plan-expected-cut-reprefill p-t2) => 0)
        (check (three-tier-slab-switch-plan-spill-victims-to-disk? p-t2) => #t)
        (check (three-tier-slab-switch-plan-mode p-corrupt) => 'tier2-rejected-fallback-ssot)
        (check (three-tier-slab-switch-plan-reason p-corrupt) => 'sha256-payload-corrupted)
        (check (three-tier-slab-switch-plan-expected-cut-reprefill p-corrupt) => 128)
        (check (three-tier-slab-switch-plan-reason p-miss) => 'tier2-disk-slab-miss)
        (check (pair? obs) => #t)
        (check (.@ PrefixFloorEnvelopePolicy. super32-block-tokens) => 32)
        (check (.@ ThreeTierDiskSlabPolicy. persistent-tier-magic) => "KONTSLB1")))))
