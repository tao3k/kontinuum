;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Mutation-Killing Test Suite for
;;; `reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy.ss`
;;; (Target: `epistemic-topology-kv-tiered-eviction`).

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy)

(export epistemic-topology-kv-tiered-eviction-pure-pbt-test)

(def epistemic-topology-kv-tiered-eviction-pure-pbt-test
  (test-suite "epistemic-topology-kv-tiered-eviction pure PBT"
    (test-case "build-profile and exact-bytes cover Global, SWA saturation, and recur bytes"
      (let* ((l-glob (make-topology-attn-layer-descriptor 2 256 2 0))
             (l-swa1 (make-topology-attn-layer-descriptor 4 128 2 63))
             (l-swa2 (make-topology-attn-layer-descriptor 2 128 4 127))
             (prof   (topology-kv-build-profile
                       TopologyKvTieredEvictionPolicy.
                       (list l-glob l-swa1 l-swa2)
                       4096))
             ;; l-glob bpt = 2*2*256*2 = 2048
             ;; l-swa1 bpt = 2*4*128*2 = 2048, tail = 64 -> 131072
             ;; l-swa2 bpt = 2*2*128*4 = 2048, tail = 128 -> 262144
             (b-short (topology-kv-exact-bytes TopologyKvTieredEvictionPolicy. prof 32))
             (b-mid   (topology-kv-exact-bytes TopologyKvTieredEvictionPolicy. prof 80))
             (b-long  (topology-kv-exact-bytes TopologyKvTieredEvictionPolicy. prof 512)))
        (check (topology-kv-profile-n-global-layers prof) => 1)
        (check (topology-kv-profile-n-swa-layers prof) => 2)
        (check (topology-kv-profile-recur-fixed-bytes prof) => 4096)
        (check (topology-kv-profile-global-bpt prof) => 2048)
        (check (topology-kv-profile-swa-bpt-sum prof) => 4096)
        (check (topology-kv-profile-swa-fixed-tail-bytes prof) => (+ (* 2048 64) (* 2048 128)))
        (check (topology-kv-profile-max-swa-tail prof) => 128)
        ;; Below both SWA windows: all 3 layers linear in 32
        (check b-short => (+ 4096 (* 2048 32) (* 2048 32) (* 2048 32)))
        ;; Between swa1 (64) and swa2 (128): swa1 saturates at 64, swa2 at 80
        (check b-mid => (+ 4096 (* 2048 80) (* 2048 64) (* 2048 80)))
        ;; Above both SWA windows: swa1 at 64, swa2 at 128
        (check b-long => (+ 4096 (* 2048 512) (* 2048 64) (* 2048 128)))))

    (test-case "certify-accounting enforces zero drift, Shannon dense bound, and claim parity"
      (let* ((l-glob (make-topology-attn-layer-descriptor 2 256 2 0))
             (l-swa  (make-topology-attn-layer-descriptor 2 256 2 63))
             (prof   (topology-kv-build-profile
                       TopologyKvTieredEvictionPolicy. (list l-glob l-swa) 1024))
             (flat-b (topology-kv-exact-bytes TopologyKvTieredEvictionPolicy. prof 1024))
             (cone-b (topology-kv-exact-bytes TopologyKvTieredEvictionPolicy. prof 128))
             (gbpt   (topology-kv-profile-global-bpt prof))
             ;; 1. Exact sparse certificate
             (c-ok   (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 128 cone-b gbpt flat-b cone-b))
             ;; 2. Exact dense certificate
             (c-den  (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 1024 flat-b gbpt flat-b flat-b))
             ;; 3. Reject cone > corpus
             (c-gt   (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 128 256 cone-b #f #f #f))
             ;; 4. Reject fake dense collapse (< flat-b)
             (c-shn  (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 1024 flat-b gbpt flat-b (- flat-b 1)))
             ;; 5. Reject mismatched global-bpt
             (c-gbp  (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 128 cone-b (+ gbpt 1) flat-b cone-b))
             ;; 6. Reject mismatched flat-bytes
             (c-flt  (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 128 cone-b gbpt (+ flat-b 1) cone-b))
             ;; 7. Reject mismatched cone-bytes (sparse)
             (c-cnm  (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 128 cone-b gbpt flat-b (+ cone-b 1)))
             ;; 8. Reject observed bundle byte drift
             (c-drf  (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. prof 1024 128 (+ cone-b 8) gbpt flat-b cone-b))
             ;; 9. Zero-token edge (guards > cone-b 0 and > cone-tokens 0 branches)
             (p-zero (topology-kv-build-profile TopologyKvTieredEvictionPolicy. (list l-glob) 0))
             (c-zero (topology-kv-certify-accounting
                       TopologyKvTieredEvictionPolicy. p-zero 0 0 0 #f #f #f)))
        (check (topology-kv-accounting-certificate-valid? c-ok) => #t)
        (check (topology-kv-accounting-certificate-reason c-ok) => 'certified-exact-hardware-topology-kv)
        (check (topology-kv-accounting-certificate-bundle-drift-bytes c-ok) => 0)
        (check (topology-kv-accounting-certificate-amdahl-bound-holds? c-ok) => #t)
        (check (> (topology-kv-accounting-certificate-collapse-ratio c-ok) 1.0) => #t)
        (check (= (topology-kv-accounting-certificate-token-ratio c-ok) 8.0) => #t)
        (check (topology-kv-accounting-certificate-valid? c-den) => #t)
        (check (topology-kv-accounting-certificate-shannon-dense-parity? c-den) => #t)
        (check (topology-kv-accounting-certificate-valid? c-gt) => #f)
        (check (topology-kv-accounting-certificate-reason c-gt) => 'reject-cone-exceeds-corpus)
        (check (topology-kv-accounting-certificate-valid? c-shn) => #f)
        (check (topology-kv-accounting-certificate-reason c-shn) => 'reject-shannon-dense-lower-bound-violation)
        (check (topology-kv-accounting-certificate-valid? c-gbp) => #f)
        (check (topology-kv-accounting-certificate-reason c-gbp) => 'reject-inflated-or-mismatched-global-bpt)
        (check (topology-kv-accounting-certificate-valid? c-flt) => #f)
        (check (topology-kv-accounting-certificate-reason c-flt) => 'reject-mismatched-flat-hybrid-kv-bytes)
        (check (topology-kv-accounting-certificate-valid? c-cnm) => #f)
        (check (topology-kv-accounting-certificate-reason c-cnm) => 'reject-mismatched-cone-bytes)
        (check (topology-kv-accounting-certificate-valid? c-drf) => #f)
        (check (topology-kv-accounting-certificate-reason c-drf) => 'reject-observed-metal-bundle-byte-drift)
        (check (topology-kv-accounting-certificate-bundle-drift-bytes c-drf) => 8)
        (check (topology-kv-accounting-certificate-valid? c-zero) => #t)
        (check (= (topology-kv-accounting-certificate-collapse-ratio c-zero) 1.0) => #t)
        (check (= (topology-kv-accounting-certificate-token-ratio c-zero) 1.0) => #t)))

    (test-case "tiered-host-plan-lru-eviction enforces cap, deterministic LRU tie-break, spill-before-evict, and tenant isolation"
      (let* ((c-t1-a  (make-host-radix-eviction-candidate "tenant-a" "cone-b" 300 2 #t))
             (c-t1-b  (make-host-radix-eviction-candidate "tenant-a" "cone-a" 300 2 #t))
             (c-t1-c  (make-host-radix-eviction-candidate "tenant-a" "cone-old-unc" 250 1 #f))
             (c-t1-d  (make-host-radix-eviction-candidate "tenant-a" "cone-newest" 200 5 #t))
             (c-t2-x  (make-host-radix-eviction-candidate "tenant-b" "cone-foreign" 900 0 #t))
             ;; 1. Single entry > max-host-bytes rejected
             (p-over  (tiered-host-plan-lru-eviction
                        TopologyKvTieredEvictionPolicy. "tenant-a" "cone-huge" 1200 1000 (list c-t1-a)))
             ;; 2. Fits within headroom (also overwrites existing cone-a, excluding its old 300 bytes)
             (p-fit   (tiered-host-plan-lru-eviction
                        TopologyKvTieredEvictionPolicy. "tenant-a" "cone-a" 400 1000
                        (list c-t1-a c-t1-b c-t2-x)))
             ;; 3. Spill-backed LRU eviction: skips uncommitted seq=1 (cone-old-unc),
             ;;    breaks seq=2 tie by cone-id ASC -> evicts cone-a before cone-b!
             (p-evict (tiered-host-plan-lru-eviction
                        TopologyKvTieredEvictionPolicy. "tenant-a" "cone-new" 300 1000
                        (list c-t1-a c-t1-b c-t1-c c-t1-d c-t2-x)))
             ;; 4. All remaining candidates uncommitted -> requires-spill-flush-before-lru-evict
             (p-flush (tiered-host-plan-lru-eviction
                        TopologyKvTieredEvictionPolicy. "tenant-a" "cone-new" 800 1000
                        (list c-t1-c c-t2-x)))
             ;; 5. Insufficient cap even after evicting committed (no uncommitted)
             (p-insuf (tiered-host-plan-lru-eviction
                        TopologyKvTieredEvictionPolicy. "tenant-a" "cone-new" 800 1000
                        (list (make-host-radix-eviction-candidate "tenant-a" "cone-zero" 0 1 #t)
                              (make-host-radix-eviction-candidate "tenant-a" "cone-zero2" 300 2 #f))))
             ;; 6. Relaxed spill override allows evicting uncommitted candidate
             (p-relax (let ((relaxed (.o (:: @ TopologyKvTieredEvictionPolicy.)
                                       enforce-spill-before-evict?: #f)))
                        (tiered-host-plan-lru-eviction
                          relaxed "tenant-a" "cone-new" 800 1000 (list c-t1-c c-t2-x)))))
        (check (host-radix-eviction-plan-admitted? p-over) => #f)
        (check (host-radix-eviction-plan-reason p-over) => 'reject-single-entry-exceeds-host-radix-cap)
        (check (host-radix-eviction-plan-admitted? p-fit) => #t)
        (check (host-radix-eviction-plan-reason p-fit) => 'admit-within-host-radix-headroom)
        (check (host-radix-eviction-plan-next-tenant-host-bytes p-fit) => 700)
        ;; cur-other-bytes for tenant-a = 300+300+250+200 = 1050; +300 = 1350; need = 350
        ;; Skips cone-old-unc (uncommitted), evicts cone-a (300) then cone-b (300) -> recl = 600 >= 350
        (check (host-radix-eviction-plan-admitted? p-evict) => #t)
        (check (host-radix-eviction-plan-reason p-evict) => 'admit-after-spill-backed-lru-eviction)
        (check (host-radix-eviction-plan-victim-cone-ids p-evict) => '("cone-a" "cone-b"))
        (check (host-radix-eviction-plan-reclaimed-bytes p-evict) => 600)
        (check (host-radix-eviction-plan-next-tenant-host-bytes p-evict) => 750)
        (check (host-radix-eviction-plan-admitted? p-flush) => #f)
        (check (host-radix-eviction-plan-needs-spill-flush? p-flush) => #t)
        (check (host-radix-eviction-plan-reason p-flush) => 'requires-spill-flush-before-lru-evict)
        (check (host-radix-eviction-plan-admitted? p-insuf) => #f)
        (check (host-radix-eviction-plan-needs-spill-flush? p-insuf) => #t)
        (check (host-radix-eviction-plan-admitted? p-relax) => #t)
        (check (host-radix-eviction-plan-victim-cone-ids p-relax) => '("cone-old-unc"))))

    (test-case "cold-disk-reload fence and reactive slot dependencies"
      (check (tiered-host-allow-cold-disk-reload?
               TopologyKvTieredEvictionPolicy.
               "tenant-a" "cone-1" 7 '("def-1" "def-2")
               "tenant-a" "cone-1" 7 '("c1" "c2"))
             => #t)
      ;; Wrong tenant / wrong cone / stale epoch / defeated constituent
      (check (tiered-host-allow-cold-disk-reload?
               TopologyKvTieredEvictionPolicy.
               "tenant-a" "cone-1" 7 '("def-1")
               "tenant-b" "cone-1" 7 '("c1"))
             => #f)
      (check (tiered-host-allow-cold-disk-reload?
               TopologyKvTieredEvictionPolicy.
               "tenant-a" "cone-1" 7 '("def-1")
               "tenant-a" "cone-2" 7 '("c1"))
             => #f)
      (check (tiered-host-allow-cold-disk-reload?
               TopologyKvTieredEvictionPolicy.
               "tenant-a" "cone-1" 7 '("def-1")
               "tenant-a" "cone-1" 6 '("c1"))
             => #f)
      (check (tiered-host-allow-cold-disk-reload?
               TopologyKvTieredEvictionPolicy.
               "tenant-a" "cone-1" 7 '("def-1" "def-2")
               "tenant-a" "cone-1" 7 '("c1" "def-2"))
             => #f)
      (let ((deps (topology-kv-tiered-eviction-slot-dependencies)))
        (check (>= (length deps) 8) => #t)
        (check (eq? (.@ TopologyKvTieredEvictionPolicy. policy-id)
                    'constitutional-law-topology-kv-tiered-host-eviction)
               => #t)
        (check (= +tiered-host-default-max-radix-bytes+ 1073741824) => #t)))))
