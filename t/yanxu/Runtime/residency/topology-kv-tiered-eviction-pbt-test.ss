;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 28:
;;;   Hardware-Topology-Certified Exact `EMUU-KV` Accounting, Shannon Causal-Sparsity
;;;   Conservation Boundary, & Autonomous Multi-Turn Bounded Host-RAM <-> NVMe `KONTSLB1`
;;;   Spill-Before-Evict LRU Governance (`TC-1a..1d`, `[RED-NEG-TC-1..7]`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-emmu-kv-slab-codec
        :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-slab-codec
        :tao3k/kontinuum/runtime/residency/epistemic-prefix-floor-disk-tier-closure
        :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-fanout-closure
        :tao3k/kontinuum/runtime/residency/epistemic-multi-stratum-composition-closure
        :tao3k/kontinuum/runtime/residency/epistemic-radix-batch-tenant-closure
        :tao3k/kontinuum/runtime/residency/epistemic-async-spill-radix-closure
        :tao3k/kontinuum/runtime/residency/epistemic-topology-kv-tiered-eviction-closure)

(export topology-kv-tiered-eviction-pbt-test)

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
        (puts  (make-atomic-fxbox 0)))
    (make-remote-emmu-kv-slab-port-capability
      'hermetic-law28-slab-port
      (lambda (k u8)
        (hash-put! store k u8)
        (atomic-fxbox-fetch-add! puts 1 (memory-order acquire-release))
        "sha256:law28-ok")
      (lambda (k) (hash-ref store k #f))
      (lambda (k) (if (eq? k 'all) (set! store (make-hash-table)) (hash-remove! store k)) 1)
      (lambda () `((entries . ,(hash-length store))
                   (puts . ,(atomic-fxbox-ref puts (memory-order acquire))))))))

(def (%make-gemma4-profile)
  (let ((descs (append
                 (let lp ((i 0) (acc '()))
                   (if (= i 25) acc
                     (lp (+ i 1) (cons (make-topology-attn-layer-descriptor 8 256 2 1024) acc))))
                 (let lp ((i 0) (acc '()))
                   (if (= i 5) acc
                     (lp (+ i 1) (cons (make-topology-attn-layer-descriptor 2 512 2 0) acc)))))))
    (topology-kv-build-profile TopologyKvTieredEvictionPolicy. descs 0)))

(def (%make-openjev4b-profile)
  (let ((descs (let lp ((i 0) (acc '()))
                 (if (= i 8) acc
                   (lp (+ i 1) (cons (make-topology-attn-layer-descriptor 4 256 2 0) acc))))))
    (topology-kv-build-profile TopologyKvTieredEvictionPolicy. descs 53477376)))

(def topology-kv-tiered-eviction-pbt-test
  (test-suite "Constitutional Law 28: Topology-Certified KV Accounting & Tiered Host-RAM Eviction PBT"

    (test-case "TC-1a/1b: Exact GGUF dual-model 10M accounting + Shannon dense bound + Amdahl ceiling"
      (let* ((gp    (%make-gemma4-profile))
             (op    (%make-openjev4b-profile))
             (gcert (topology-kv-certify-accounting
                      TopologyKvTieredEvictionPolicy. gp 10413280 1735 245452800 #f #f #f))
             (ocert (topology-kv-certify-accounting
                      TopologyKvTieredEvictionPolicy. op 10123489 1744 110624768 #f #f #f))
             (g-dense (topology-kv-certify-accounting
                        TopologyKvTieredEvictionPolicy. gp 10413280 10413280 213473894400 #f #f #f)))
        (check (topology-kv-accounting-certificate-valid? gcert) => #t)
        (check (topology-kv-accounting-certificate-global-bpt gcert) => 20480)
        (check (topology-kv-accounting-certificate-virtual-cone-bytes gcert) => 245452800)
        (check (topology-kv-accounting-certificate-flat-hybrid-kv-bytes gcert) => 213473894400)
        (check (topology-kv-accounting-certificate-bundle-drift-bytes gcert) => 0)
        (check (topology-kv-accounting-certificate-amdahl-bound-holds? gcert) => #t)
        (check (quotient (topology-kv-accounting-certificate-flat-hybrid-kv-bytes gcert)
                         (topology-kv-accounting-certificate-virtual-cone-bytes gcert)) => 869)
        (check (topology-kv-accounting-certificate-valid? ocert) => #t)
        (check (topology-kv-accounting-certificate-global-bpt ocert) => 32768)
        (check (topology-kv-accounting-certificate-virtual-cone-bytes ocert) => 110624768)
        (check (topology-kv-accounting-certificate-flat-hybrid-kv-bytes ocert) => 331779964928)
        (check (topology-kv-accounting-certificate-bundle-drift-bytes ocert) => 0)
        (check (quotient (topology-kv-accounting-certificate-flat-hybrid-kv-bytes ocert)
                         (topology-kv-accounting-certificate-virtual-cone-bytes ocert)) => 2999)
        (check (topology-kv-accounting-certificate-valid? g-dense) => #t)
        (check (topology-kv-accounting-certificate-shannon-dense-parity? g-dense) => #t)
        (check (topology-kv-accounting-certificate-collapse-ratio g-dense) => 1.0)))

    (test-case "[RED-NEG-TC-1..2]: Inflated h_q=16 headcount, bundle drift, & fake Shannon dense collapse rejected"
      (let* ((gp (%make-gemma4-profile))
             (r-inflated (topology-kv-certify-accounting
                           TopologyKvTieredEvictionPolicy. gp 10413280 1735 245452800
                           163840 (* 10413280 163840) 245452800))
             (r-drift    (topology-kv-certify-accounting
                           TopologyKvTieredEvictionPolicy. gp 10413280 1735 245452801 #f #f #f))
             (r-dense    (topology-kv-certify-accounting
                           TopologyKvTieredEvictionPolicy. gp 10413280 10413280 213473894400
                           20480 213473894400 245452800)))
        (check (topology-kv-accounting-certificate-valid? r-inflated) => #f)
        (check (topology-kv-accounting-certificate-reason r-inflated) => 'reject-inflated-or-mismatched-global-bpt)
        (check (topology-kv-accounting-certificate-valid? r-drift) => #f)
        (check (topology-kv-accounting-certificate-reason r-drift) => 'reject-observed-metal-bundle-byte-drift)
        (check (topology-kv-accounting-certificate-valid? r-dense) => #f)
        (check (topology-kv-accounting-certificate-reason r-dense) => 'reject-shannon-dense-lower-bound-violation)))

    (test-case "TC-1c/1d + [RED-NEG-TC-3..7]: Spill-before-evict LRU, cross-tenant isolation & cold reload fences"
      (let* ((c-a1 (make-host-radix-eviction-candidate "tenant-a" "cone-a1" 100 1 #f))
             (c-a2 (make-host-radix-eviction-candidate "tenant-a" "cone-a2" 100 2 #t))
             (c-b1 (make-host-radix-eviction-candidate "tenant-b" "cone-b1" 100 0 #t))
             (p1 (tiered-host-plan-lru-eviction
                   TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a3" 100 200 (list c-a1 c-a2 c-b1)))
             (c-a2-un (make-host-radix-eviction-candidate "tenant-a" "cone-a2" 100 2 #f))
             (p-flush (tiered-host-plan-lru-eviction
                        TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a3" 100 200 (list c-a1 c-a2-un c-b1)))
             (p-over (tiered-host-plan-lru-eviction
                       TopologyKvTieredEvictionPolicy. "tenant-a" "cone-huge" 250 200 (list c-a2 c-b1))))
        (check (host-radix-eviction-plan-admitted? p1) => #t)
        (check (host-radix-eviction-plan-victim-cone-ids p1) => '("cone-a2"))
        (check (host-radix-eviction-plan-next-tenant-host-bytes p1) => 200)
        (check (host-radix-eviction-plan-admitted? p-flush) => #f)
        (check (host-radix-eviction-plan-needs-spill-flush? p-flush) => #t)
        (check (host-radix-eviction-plan-reason p-flush) => 'requires-spill-flush-before-lru-evict)
        (check (host-radix-eviction-plan-admitted? p-over) => #f)
        (check (tiered-host-allow-cold-disk-reload?
                 TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a1" 2 '() "tenant-a" "cone-a1" 2 '("s1" "s2")) => #t)
        (check (tiered-host-allow-cold-disk-reload?
                 TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a1" 2 '("s2") "tenant-a" "cone-a1" 2 '("s1" "s2")) => #f)
        (check (tiered-host-allow-cold-disk-reload?
                 TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a1" 3 '() "tenant-a" "cone-a1" 2 '("s1" "s2")) => #f)
        (check (tiered-host-allow-cold-disk-reload?
                 TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a1" 2 '() "tenant-b" "cone-a1" 2 '("s1" "s2")) => #f)))

    (test-case "Live multi-tenant Host-RAM cap spill-before-evict LRU + KONTSLB1 cold reload + CLOS-MOP deps"
      (let* ((kport   (%make-inmem-slab-port))
             (thub    (unified-pipeline-create-tiered-host-eviction-hub
                        max-host-radix-bytes-per-tenant: 2048
                        max-inflight-host-bytes: 8192))
             (ahub    (tiered-host-eviction-hub-async-hub thub))
             (bhub    (async-spill-radix-hub-base-hub ahub))
             (et-a    (make-hash-table))
             (et-b    (make-hash-table))
             (_ea1    (begin (hash-put! et-a "s1" '(10 11))
                             (hash-put! et-a "s2" '(20 21))
                             (hash-put! et-a "s3" '(30 31))
                             (hash-put! et-b "s1" '(90 91))))
             ((values ws-a mws-a) (%make-dummy-mws "tenant-a" kport et-a))
             ((values ws-b mws-b) (%make-dummy-mws "tenant-b" kport et-b))
             (sha-a1  (ics-anchor-tokens-sha256-hex '(1 2 10 11)))
             (sha-a2  (ics-anchor-tokens-sha256-hex '(1 2 10 11 20 21)))
             (sha-a3  (ics-anchor-tokens-sha256-hex '(1 2 10 11 30 31)))
             (sha-b1  (ics-anchor-tokens-sha256-hex '(1 2 90 91)))
             (p1      (make-u8vector 1024 11))
             (p2      (make-u8vector 1024 22))
             (p3      (make-u8vector 1024 33))
             (pb      (make-u8vector 1024 99)))
        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                          '(("tenant-a" . (1 . ())) ("tenant-b" . (1 . ())))
                          (memory-order acquire-release))
        (hash-put! (multi-tenant-radix-hub-tenants-by-id bhub) "tenant-a" mws-a)
        (hash-put! (multi-tenant-radix-hub-tenants-by-id bhub) "tenant-b" mws-b)
        ;; Put Tenant B's entry FIRST (oldest globally!) and commit to NVMe.
        ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws-b "cone-b1" sha-b1) pb)
        (check (unified-pipeline-tiered-host-promote-bounded! thub ws-b "cone-b1" '("s1") sha-b1 pb) => #t)
        ;; Enqueue Tenant A's c1 and c2 asynchronously and promote into Host-RAM (`2048 B` = AT CAP!).
        (unified-pipeline-async-radix-enqueue-slab-spill! ahub ws-a "cone-a1" '("s1") sha-a1 p1 promote-host-ram?: #f)
        (check (unified-pipeline-tiered-host-promote-bounded! thub ws-a "cone-a1" '("s1") sha-a1 p1) => #t)
        (unified-pipeline-async-radix-enqueue-slab-spill! ahub ws-a "cone-a2" '("s1" "s2") sha-a2 p2 promote-host-ram?: #f)
        (check (unified-pipeline-tiered-host-promote-bounded! thub ws-a "cone-a2" '("s1" "s2") sha-a2 p2) => #t)
        ;; Promote Tenant A's `cone-a3` (`1024 B`): MUST flush spills first if needed, evict `cone-a1`,
        ;; keep Tenant A `<= 2048 B`, and leave Tenant B's `cone-b1` INTACT!
        (unified-pipeline-async-radix-enqueue-slab-spill! ahub ws-a "cone-a3" '("s1" "s3") sha-a3 p3 promote-host-ram?: #f)
        (check (unified-pipeline-tiered-host-promote-bounded! thub ws-a "cone-a3" '("s1" "s3") sha-a3 p3) => #t)
        (unified-pipeline-async-radix-flush-spills! ahub)
        (let* ((st    (unified-pipeline-tiered-host-hub-stats thub))
               (in-a  (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) "tenant-a"))
               (in-b  (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) "tenant-b"))
               (a-b   (cdr (assoc "tenant-a" (cdr (assq 'tenant-host-bytes st)))))
               (b-b   (cdr (assoc "tenant-b" (cdr (assq 'tenant-host-bytes st)))))
               (disk1 ((.@ kport get-slab) (three-tier-workspace-make-slab-key ws-a "cone-a1" sha-a1))))
          (check (<= a-b 2048) => #t)
          (check b-b => 1024)
          (check (hash-key? in-a "cone-a1") => #f)
          (check (hash-key? in-a "cone-a3") => #t)
          (check (hash-key? in-b "cone-b1") => #t)
          (check (u8vector? disk1) => #t)
          (check (u8vector-ref disk1 0) => 11)
          (check (>= (cdr (assq 'host-evictions-total st)) 1) => #t)
          ;; Now cold-reload evicted `cone-a1` from NVMe `KONTSLB1`! MUST succeed, re-evict `cone-a2`,
          ;; keep `a-b <= 2048`, and keep Tenant B's `cone-b1` untouched!
          (check (unified-pipeline-tiered-host-try-cold-reload! thub mws-a "cone-a1" '("s1") repromote?: #t) => #t)
          (let ((st2 (unified-pipeline-tiered-host-hub-stats thub)))
            (check (cdr (assq 'cold-disk-reloads st2)) => 1)
            (check (cdr (assq 'cold-disk-reload-bytes st2)) => 1024)
            (check (<= (cdr (assoc "tenant-a" (cdr (assq 'tenant-host-bytes st2)))) 2048) => #t)
            (check (hash-key? in-a "cone-a1") => #t)
            (check (hash-key? in-a "cone-a2") => #f)
            (check (hash-key? in-b "cone-b1") => #t)))
        ;; Verify POO inheritance & CLOS-MOP `trace-slot-dependencies`!
        (check (.@ EpistemicTopologyKvTieredEvictionPipeline. hardware-topology-certified-kv?) => #t)
        (check (.@ EpistemicTopologyKvTieredEvictionPipeline. spill-before-evict-durability?) => #t)
        (check (pair? (topology-kv-tiered-eviction-slot-dependencies)) => #t)))))
