;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 29:
;;;   Cross-Turn Global Longest-Prefix Discovery (`K..1`), GPU-Zero Async
;;;   Cold-Reload Lookahead Pipelining, & Scan-Resistant Frequency-Protected
;;;   Bounded Host-RAM Tiering (`CT-1a..1d`, `[RED-NEG-CT-1..7]`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-emmu-kv-slab-codec
        :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-slab-codec
        :tao3k/kontinuum/runtime/residency/epistemic-prefix-floor-disk-tier-closure
        :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-fanout-closure
        :tao3k/kontinuum/runtime/residency/epistemic-multi-stratum-composition-closure
        :tao3k/kontinuum/runtime/residency/epistemic-radix-batch-tenant-closure
        :tao3k/kontinuum/runtime/residency/epistemic-async-spill-radix-closure
        :tao3k/kontinuum/runtime/residency/epistemic-topology-kv-tiered-eviction-closure
        :tao3k/kontinuum/runtime/residency/epistemic-cross-turn-prefix-reload-closure)

(export cross-turn-prefix-reload-pbt-test)

(def (%make-dummy-mws tid kport et-ht)
  (let* ((ws   (make-three-tier-disk-uma-workspace
                 "test-model" "f16" tid 1 101 #f 0 kport
                 4096 0 0 0 0 0 0 0 0 0 0 0 #t '() '(1 2) et-ht (make-hash-table)))
         (topo (make-ics-gpu-topology 0 0 1 0 #f 256 (vector)))
         (cs   (make-emkv-cpu-topology-spec 101 #f topo '()))
         (sp   (make-emmu-kv-reusable-stage-pool-empty 4096))
         (fw   (make-causal-fanout-workspace
                 ws cs sp '() '() 4 4096 #f #t #f
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-box '()) (make-atomic-box #f)
                 #f #f 0 0 0 0 0 0 0 0 0 0 0.0)))
    (values ws
            (make-multi-stratum-composition-workspace
              fw (make-hash-table) (make-hash-table) (make-hash-table)
              1000 (make-atomic-box #f) 0 0 0 0 0 0 0 0))))

(def (%make-inmem-slab-port)
  (let ((store (make-hash-table))
        (puts  (make-atomic-fxbox 0))
        (gets  (make-atomic-fxbox 0)))
    (make-remote-emmu-kv-slab-port-capability
      'hermetic-law29-slab-port
      (lambda (k u8)
        (hash-put! store k u8)
        (atomic-fxbox-fetch-add! puts 1 (memory-order acquire-release))
        "sha256:law29-ok")
      (lambda (k)
        (atomic-fxbox-fetch-add! gets 1 (memory-order acquire-release))
        (hash-ref store k #f))
      (lambda (k) (if (eq? k 'all) (set! store (make-hash-table)) (hash-remove! store k)) 1)
      (lambda () `((entries . ,(hash-length store))
                   (puts . ,(atomic-fxbox-ref puts (memory-order acquire)))
                   (gets . ,(atomic-fxbox-ref gets (memory-order acquire))))))))

(def cross-turn-prefix-reload-pbt-test
  (test-suite "Constitutional Law 29: Cross-Turn Longest-Prefix, GPU-Zero Async Reload & Scan-Resistant Tiering PBT"

    (test-case "CT-1a + [RED-NEG-CT-1]: Cross-turn K..1 prefix dominates intra-batch Steiner prefix (0 B fg disk)"
      (let* ((descs (cross-turn-enumerate-descending-prefixes
                      CrossTurnPrefixReloadPolicy. '("s1" "s2" "s3")))
             (c123  (car (list-ref descs 0)))
             (c12   (car (list-ref descs 1)))
             (c1    (car (list-ref descs 2)))
             (p123  (make-cross-turn-prefix-probe "tenant-a" c123 '("s1" "s2" "s3") 3 #f #f #f #t #t #t 0))
             (p12   (make-cross-turn-prefix-probe "tenant-a" c12  '("s1" "s2")      2 #t #f #t #t #t #t 233845712))
             (p1    (make-cross-turn-prefix-probe "tenant-a" c1   '("s1")           1 #t #f #t #t #t #t 116922856))
             (p-for (make-cross-turn-prefix-probe "tenant-b" c123 '("s1" "s2" "s3") 3 #t #f #t #t #t #t 245452800))
             (res   (cross-turn-select-longest-prefix
                      CrossTurnPrefixReloadPolicy. "tenant-a" (list p-for p123 p1 p12))))
        (check (length descs) => 3)
        (check (cross-turn-prefix-resolution-found? res) => #t)
        (check (cross-turn-prefix-resolution-source res) => 'host-ram)
        (check (cross-turn-prefix-resolution-cone-id res) => c12)
        (check (cross-turn-prefix-resolution-prefix-len res) => 2)
        (check (cross-turn-prefix-resolution-fg-disk-bytes res) => 0)))

    (test-case "CT-1b + [RED-NEG-CT-2..4,7]: GPU-zero double-checked async cold-reload fence"
      (let* ((f-ok  (make-async-cold-reload-fence-spec "tenant-a" "c12" '("s1" "s2") 2 "sha-ok" 1024))
             (v-ok  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 2 '() "sha-ok" 0 0))
             (v-gpu (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 2 '() "sha-ok" 1 0))
             (v-spc (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 2 '() "sha-ok" 0 64))
             (v-drd (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 2 '("s2") "sha-ok" 0 0))
             (v-ep  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 3 '() "sha-ok" 0 0))
             (v-xt  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-b" 2 '() "sha-ok" 0 0))
             (v-sha (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 2 '() "sha-bad" 0 0)))
        (check (async-cold-reload-verdict-commit-allowed? v-ok) => #t)
        (check (async-cold-reload-verdict-commit-allowed? v-gpu) => #f)
        (check (async-cold-reload-verdict-reason v-gpu) => 'reject-reload-gpu-handle-held)
        (check (async-cold-reload-verdict-commit-allowed? v-spc) => #f)
        (check (async-cold-reload-verdict-commit-allowed? v-drd) => #f)
        (check (async-cold-reload-verdict-reason v-drd) => 'reject-dred-defeated-async-reload)
        (check (async-cold-reload-verdict-commit-allowed? v-ep) => #f)
        (check (async-cold-reload-verdict-reason v-ep) => 'reject-stale-epoch-async-reload)
        (check (async-cold-reload-verdict-commit-allowed? v-xt) => #f)
        (check (async-cold-reload-verdict-reason v-xt) => 'reject-cross-tenant-reload-bleed)
        (check (async-cold-reload-verdict-commit-allowed? v-sha) => #f)))

    (test-case "CT-1c/1d + [RED-NEG-CT-5..7]: Scan-resistant Protected parent survives Probationary leaf scan"
      (let* ((prot-p (make-scan-resistant-eviction-candidate "tenant-a" "c13"  100 1 2 #t #t))
             (prob-l (make-scan-resistant-eviction-candidate "tenant-a" "c123" 100 9 1 #f #t))
             (prob-u (make-scan-resistant-eviction-candidate "tenant-a" "c123" 100 9 1 #f #f))
             (prob-u2 (make-scan-resistant-eviction-candidate "tenant-a" "c12"  100 8 1 #f #f))
             (ten-b  (make-scan-resistant-eviction-candidate "tenant-b" "cb1"  100 0 1 #f #t))
             (p-scan (scan-resistant-plan-eviction
                       CrossTurnPrefixReloadPolicy. "tenant-a" "c134" 100 200 (list prot-p prob-l ten-b)))
             (p-unc  (scan-resistant-plan-eviction
                       CrossTurnPrefixReloadPolicy. "tenant-a" "c134" 100 200 (list prob-u prob-u2 ten-b))))
        ;; Even though `prot-p` has OLDER access-seq (1 < 9), Probationary leaf `prob-l` is evicted FIRST!
        (check (scan-resistant-eviction-plan-admitted? p-scan) => #t)
        (check (scan-resistant-eviction-plan-victim-cone-ids p-scan) => '("c123"))
        (check (scan-resistant-eviction-plan-probationary-evicted p-scan) => 1)
        (check (scan-resistant-eviction-plan-protected-evicted p-scan) => 0)
        (check (scan-resistant-eviction-plan-next-tenant-host-bytes p-scan) => 200)
        ;; Uncommitted Probationary leaf triggers spill-before-evict flush (`[RED-NEG-CT-6]`)!
        (check (scan-resistant-eviction-plan-admitted? p-unc) => #f)
        (check (scan-resistant-eviction-plan-needs-spill-flush? p-unc) => #t)))

    (test-case "Hermetic Runtime: Cross-Turn K..1 Hit + Scan-Resistant Protection + GPU-Zero Async Cold Reload + CLOS-MOP"
      (reset-cross-turn-reload-worker-fault-count!)
      (with-host-os-probe-port-capability
        (make-hermetic-host-os-probe-port 'law29-hermetic-probe total-mb: 32768 avail-mb: 26000 pressure-level: 0)
        (lambda ()
      (let* ((kport  (%make-inmem-slab-port))
             (chub   (unified-pipeline-create-cross-turn-reload-hub
                       max-host-radix-bytes-per-tenant: 2048
                       max-inflight-host-bytes: 8192
                       max-inflight-reload-bytes: 8192))
             (thub   (cross-turn-prefix-reload-hub-tiered-hub chub))
             (ahub   (tiered-host-eviction-hub-async-hub thub))
             (bhub   (async-spill-radix-hub-base-hub ahub))
             (et-a   (make-hash-table))
             (et-b   (make-hash-table))
             (_et    (begin (hash-put! et-a "s1" '(10 11))
                            (hash-put! et-a "s2" '(20 21))
                            (hash-put! et-a "s3" '(30 31))
                            (hash-put! et-a "s4" '(40 41))
                            (hash-put! et-b "s1" '(90 91))))
             ((values ws-a mws-a) (%make-dummy-mws "tenant-a" kport et-a))
             ((values ws-b mws-b) (%make-dummy-mws "tenant-b" kport et-b))
             (c12    (multi-stratum-cone-id-for-ids CrossTurnPrefixReloadPolicy. '("s1" "s2")))
             (c13    (multi-stratum-cone-id-for-ids CrossTurnPrefixReloadPolicy. '("s1" "s3")))
             (c123   (multi-stratum-cone-id-for-ids CrossTurnPrefixReloadPolicy. '("s1" "s2" "s3")))
             (c134   (multi-stratum-cone-id-for-ids CrossTurnPrefixReloadPolicy. '("s1" "s3" "s4")))
             (cb1    (multi-stratum-cone-id-for-ids CrossTurnPrefixReloadPolicy. '("s1")))
             (sha12  (ics-anchor-tokens-sha256-hex '(1 2 10 11 20 21)))
             (sha13  (ics-anchor-tokens-sha256-hex '(1 2 10 11 30 31)))
             (sha123 (ics-anchor-tokens-sha256-hex '(1 2 10 11 20 21 30 31)))
             (sha134 (ics-anchor-tokens-sha256-hex '(1 2 10 11 30 31 40 41)))
             (shab1  (ics-anchor-tokens-sha256-hex '(1 2 90 91)))
             (u12    (make-u8vector 1024 12))
             (u13    (make-u8vector 1024 13))
             (u123   (make-u8vector 1024 23))
             (u134   (make-u8vector 1024 34))
             (ub1    (make-u8vector 1024 91)))
        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                          '(("tenant-a" . (1 . ())) ("tenant-b" . (1 . ())))
                          (memory-order acquire-release))
        (atomic-box-swap! (cross-turn-prefix-reload-hub-tenant-fence-box chub)
                          '(("tenant-a" . (1 . ())) ("tenant-b" . (1 . ())))
                          (memory-order acquire-release))
        (hash-put! (multi-tenant-radix-hub-tenants-by-id bhub) "tenant-a" mws-a)
        (hash-put! (multi-tenant-radix-hub-tenants-by-id bhub) "tenant-b" mws-b)
        ;; Seed Tenant B oldest + Tenant A `(s1,s2)` and `(s1,s3)` on disk & Host-RAM (`2048 B` = AT CAP!).
        ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws-b cb1 shab1) ub1)
        ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws-a c12 sha12) u12)
        ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws-a c13 sha13) u13)
        ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws-a c123 sha123) u123)
        ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws-a c134 sha134) u134)
        (check (unified-pipeline-cross-turn-promote-bounded! chub ws-b cb1 '("s1") shab1 ub1) => #t)
        (check (unified-pipeline-cross-turn-promote-bounded! chub ws-a c12 '("s1" "s2") sha12 u12) => #t)
        (check (unified-pipeline-cross-turn-promote-bounded! chub ws-a c13 '("s1" "s3") sha13 u13) => #t)
        ;; T2a: Cross-turn K..1 discovery for `("s1" "s2" "s3")` hits `c12` (len 2 > intra len 1 -> 0 B fg disk)!
        (let ((r1 (unified-pipeline-cross-turn-discover-and-inject-prefix!
                    chub mws-a '("s1" "s2" "s3") intra-parent-len: 1 pinned-cone-ids: (list c13))))
          (check (cross-turn-prefix-resolution-found? r1) => #t)
          (check (cross-turn-prefix-resolution-cone-id r1) => c12)
          (check (cross-turn-prefix-resolution-fg-disk-bytes r1) => 0))
        ;; Promote T2a leaf `c123` while pinning `c13` for T2b -> evicts `c12`, preserves `c13`!
        (check (unified-pipeline-cross-turn-promote-bounded!
                 chub ws-a c123 '("s1" "s2" "s3") sha123 u123 pinned-cone-ids: (list c13)) => #t)
        ;; T2b: Cross-turn K..1 discovery for `("s1" "s3" "s4")` hits `c13` (0 B fg disk, promotes `c13` to Protected)!
        (let ((r2 (unified-pipeline-cross-turn-discover-and-inject-prefix!
                    chub mws-a '("s1" "s3" "s4") intra-parent-len: 1)))
          (check (cross-turn-prefix-resolution-found? r2) => #t)
          (check (cross-turn-prefix-resolution-cone-id r2) => c13)
          (check (cross-turn-prefix-resolution-fg-disk-bytes r2) => 0))
        ;; Promote T2b leaf `c134`: Scan-Resistant Tiering MUST evict Probationary `c123`, NOT Protected `c13`!
        (check (unified-pipeline-cross-turn-promote-bounded!
                 chub ws-a c134 '("s1" "s3" "s4") sha134 u134) => #t)
        (let ((in-a (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) "tenant-a"))
              (in-b (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) "tenant-b")))
          (check (and (hash-get in-a c13) #t) => #t)
          (check (and (hash-get in-a c134) #t) => #t)
          (check (hash-get in-a c123) => #f)
          (check (hash-get in-a c12) => #f)
          (check (and (hash-get in-b cb1) #t) => #t))
        ;; T3: Fire GPU-zero async cold reload for evicted `c12` -> await -> consume via discover -> `bg_reload_hits=1`!
        (check (unified-pipeline-cross-turn-enqueue-async-reload! chub "tenant-a" '("s1" "s2")) => #t)
        (unified-pipeline-cross-turn-await-reloads! chub)
        (let ((r3 (unified-pipeline-cross-turn-discover-and-inject-prefix!
                    chub mws-a '("s1" "s2") intra-parent-len: 0)))
          (check (cross-turn-prefix-resolution-found? r3) => #t)
          (check (cross-turn-prefix-resolution-source r3) => 'async-reload-ready)
          (check (cross-turn-prefix-resolution-fg-disk-bytes r3) => 0))
        ;; Reject GPU-handle reload (`[RED-NEG-CT-2]`) & verify stats + CLOS-MOP slot deps!
        (check (unified-pipeline-cross-turn-enqueue-async-reload!
                 chub "tenant-a" '("s1" "s2" "s3") gpu-handles-held: 1) => #f)
        (let ((st (unified-pipeline-cross-turn-hub-stats chub))
              (deps (cross-turn-prefix-reload-slot-dependencies)))
          (check (cdr (assq 'cross-turn-prefix-hits st)) => 3)
          (check (cdr (assq 'longer-than-intra-hits st)) => 2)
          (check (cdr (assq 'bg-reload-hits st)) => 1)
          (check (cdr (assq 'bg-reloads-inflight st)) => 0)
          (check (cdr (assq 'probationary-evicts st)) => 2)
          (check (cdr (assq 'reload-worker-faults st)) => 0)
          (check (and (pair? deps) (eq? (.@ EpistemicCrossTurnPrefixReloadPipeline. feature-name)
                                        'constitutional-law-cross-turn-prefix-async-reload-tiering)) => #t))))))))
