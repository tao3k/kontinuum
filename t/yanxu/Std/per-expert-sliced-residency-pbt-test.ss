;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based & Adversarial Red-Team Tests for Constitutional Law 31:
;;; Per-Expert Sliced Active-Only GPU Buffer Residency (`ES-1a..1d`, `[RED-NEG-ES-1..7]`).

(import :std/test
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/per-expert-sliced-residency
        :tao3k/kontinuum/std/lease/host-uma-weight-profile
        :tao3k/kontinuum/std/lease/host-uma-process-lease)

(export per-expert-sliced-residency-pbt-test)

(def per-expert-sliced-residency-pbt-test
  (test-suite "Constitutional Law 31: Per-Expert Sliced Active-Only GPU Binding (ES-1a..1d & RED-NEG-ES-1..7)"

    (test-case "ES-1b & [RED-NEG-ES-6]: Exact 16 KiB page-aligned byte-range slice equivalence on Gemma-4 Q4_0 strides"
      (let ((base   16384)
            (gu-st  2230272) ;; 1408 * 2816 * 18 / 32 (non-multiple of 16384: rem = 2048!)
            (dn-st  1115136) ;; 2816 * 704 * 18 / 32  (non-multiple of 16384: rem = 1024!)
            (page   16384))
        (do ((e 0 (fx+ e 1))) ((fx>= e 128))
          (let ((mg (expert-slice-compute-span base gu-st e page))
                (md (expert-slice-compute-span base dn-st e page)))
            ;; Aligned base divisible by 16 KiB
            (check (= (modulo (expert-slice-span-aligned-off mg) page) 0) => #t)
            (check (= (modulo (expert-slice-span-aligned-off md) page) 0) => #t)
            ;; Exact address reconstruction: aligned-off + rel-off == base + e * stride
            (check (= (+ (expert-slice-span-aligned-off mg) (expert-slice-span-rel-off mg))
                      (+ base (* e gu-st))) => #t)
            (check (= (+ (expert-slice-span-aligned-off md) (expert-slice-span-rel-off md))
                      (+ base (* e dn-st))) => #t)
            ;; Exact containment: rel-off + stride <= aligned-len
            (check (<= (+ (expert-slice-span-rel-off mg) gu-st)
                       (expert-slice-span-aligned-len mg)) => #t)
            (check (<= (+ (expert-slice-span-rel-off md) dn-st)
                       (expert-slice-span-aligned-len md)) => #t)))
        ;; [RED-NEG-ES-6] explicit witness: e=1 has nonzero rel-off=2048
        (let ((m1 (expert-slice-compute-span base gu-st 1 page)))
          (check (expert-slice-span-rel-off m1) => 2048)
          (check (not (= (expert-slice-span-aligned-off m1) (+ base gu-st))) => #t))))

    (test-case "ES-1a & UM-2a bridge: Gemma-4-26B-A4B (30x128x8, C_cap=24) collapses wired bound to <= 4,102 MiB <= 4,901 MiB"
      (let* ((cache (create-per-expert-sliced-cache
                      30 128 8
                      expert-slice-bytes: 3345408
                      dense-and-kv-mib:   1804))
             (cert  (per-expert-sliced-cache-certify cache))
             (prof  (host-uma-compute-weight-profile
                      HostUmaWeightResidencyEstimator.
                      13770 640 #t (per-expert-sliced-certificate-certified? cert) 128 8 "gemma4"))
             (tel-tight (make-host-memory-telemetry
                          32768 3200 7500 4096 0 0 0 0 0 0 50 21845 0 0 0 0 12 8 4 #t))
             (v1    (host-uma-classify-admission-with-profile
                      HostUmaCrossProcessGuard. tel-tight '() 'primary prof #t 0.0))
             (v2    (host-uma-classify-admission-with-profile
                      HostUmaCrossProcessGuard. tel-tight
                      (list (make-host-uma-process-reservation "u1" 9999 'primary 13770 640 14410 "gemma4" 1))
                      'primary prof #t 0.0)))
        (check (per-expert-sliced-certificate-certified? cert) => #t)
        (check (per-expert-sliced-certificate-cap-per-layer cert) => 24)
        (check (per-expert-sliced-certificate-wired-cap-mib cert) => 4102)
        (check (<= (per-expert-sliced-certificate-wired-cap-mib cert)
                   (host-uma-weight-profile-active-working-set-mib prof)) => #t)
        ;; Tight 7.5 GiB desktop admits 1st sliced Gemma-4 safely, STILL blocks 2nd primary!
        (check (host-uma-admission-verdict-action v1) => 'admit-now)
        (check (host-uma-admission-verdict-action v2) => 'reject-timeout)
        (check (not (eq? (host-uma-admission-verdict-reason v2) 'admitted)) => #t)))

    (test-case "ES-1c: Bounded LRU + Epoch-Pinned eviction has zero thrash, zero live overflow, and deterministic drain"
      (let ((cache (create-per-expert-sliced-cache
                     4 128 8
                     cap-per-layer: 24
                     expert-slice-bytes: 3345408
                     dense-and-kv-mib: 1804))
            (next-wid 100))
        ;; Run 60 synthetic waves across 4 layers with Zipfian + cold bursts
        (do ((step 1 (fx+ step 1))) ((fx> step 60))
          (do ((l 0 (fx+ l 1))) ((fx>= l 4))
            (let ((active
                    (let lp ((k 0) (acc '()))
                      (if (fx>= k 8) (reverse acc)
                        (lp (fx+ k 1)
                            (cons (modulo (fx+ (fx* step 7) (fx* l 13) (fx* k 5)) 128) acc))))))
              (let-values (((hits misses evicts)
                            (per-expert-sliced-cache-plan-wave! cache l active step #t)))
                ;; Active wave experts MUST NEVER appear in evicts!
                (for-each
                  (lambda (ev)
                    (check (not (memv (per-expert-slice-entry-expert-id ev) active)) => #t))
                  evicts)
                (for-each
                  (lambda (mp)
                    (let ((eid (car mp)) (slot (cdr mp))
                          (gw next-wid) (dw (fx+ next-wid 1)))
                      (set! next-wid (fx+ next-wid 2))
                      (per-expert-sliced-cache-install-slot! cache l slot eid gw dw step)))
                  misses)
                ;; Every active expert is now resident & pinned at `step`
                (for-each
                  (lambda (eid)
                    (let ((ent (per-expert-sliced-cache-lookup cache l eid)))
                      (check (per-expert-slice-entry? ent) => #t)
                      (check (per-expert-slice-entry-pinned-epoch ent) => step)))
                  active)
                ;; Global live slices NEVER exceed `L * C_cap = 96`!
                (check (fx<= (per-expert-sliced-cache-live-slices cache) 96) => #t))))
          (per-expert-sliced-cache-complete-epoch! cache step)
          (check (per-expert-sliced-cache-quarantined-slices cache) => 0))
        (let ((cert (per-expert-sliced-cache-certify cache)))
          (check (per-expert-sliced-certificate-certified? cert) => #t)
          (check (fx> (per-expert-sliced-cache-evictions cache) 0) => #t))
        ;; Teardown drains 100% of live slices cleanly
        (let ((drained (per-expert-sliced-cache-drain-all! cache)))
          (check (fx= (length drained) 96) => #t)
          (check (per-expert-sliced-cache-live-slices cache) => 0))))

    (test-case "ES-1c: B=64 prefill 128-expert micro-wave partitioning covers all experts under C_cap=24"
      (let* ((cache (create-per-expert-sliced-cache 30 128 8 cap-per-layer: 24))
             (all-128 (let lp ((i 0) (acc '())) (if (fx>= i 128) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
             (with-dups (append all-128 '(0 1 2 3 127 42 42)))
             (waves (per-expert-sliced-cache-partition-waves cache with-dups))
             (flat  (apply append waves)))
        ;; ceil(128 / 24) = 6 micro-waves, every wave <= 24, exact 128 unique experts covered
        (check (length waves) => 6)
        (for-each (lambda (w) (check (fx<= (length w) 24) => #t)) waves)
        (check (length flat) => 128)
        (check (equal? flat all-128) => #t)))

    (test-case "ES-1d & [RED-NEG-ES-1..4, 7]: Fail-closed rejection of whole-chunk leaks, monolithic exps, bad caps & overflow"
      ;; [RED-NEG-ES-1] coarse 256 MiB chunk bound
      (let ((c1 (create-per-expert-sliced-cache 30 128 8 cap-per-layer: 24)))
        (per-expert-sliced-cache-record-whole-chunk! c1)
        (let ((r1 (per-expert-sliced-cache-certify c1)))
          (check (per-expert-sliced-certificate-certified? r1) => #f)
          (check (per-expert-sliced-certificate-reason r1) => 'coarse-whole-file-chunk-bound)))
      ;; [RED-NEG-ES-2] monolithic `_exps` tensor bound
      (let ((c2 (create-per-expert-sliced-cache 30 128 8 cap-per-layer: 24)))
        (per-expert-sliced-cache-record-monolithic-exps! c2)
        (let ((r2 (per-expert-sliced-cache-certify c2)))
          (check (per-expert-sliced-certificate-certified? r2) => #f)
          (check (per-expert-sliced-certificate-reason r2) => 'monolithic-exps-tensor-bound)))
      ;; [RED-NEG-ES-3] cap < top_k
      (let* ((c3 (create-per-expert-sliced-cache 30 128 8 cap-per-layer: 7))
             (r3 (per-expert-sliced-cache-certify c3)))
        (check (per-expert-sliced-certificate-certified? r3) => #f)
        (check (per-expert-sliced-certificate-reason r3) => 'cap-below-topk-thrash))
      ;; [RED-NEG-ES-4] cap > 3 * top_k
      (let* ((c4 (create-per-expert-sliced-cache 30 128 8 cap-per-layer: 32))
             (r4 (per-expert-sliced-cache-certify c4)))
        (check (per-expert-sliced-certificate-certified? r4) => #f)
        (check (per-expert-sliced-certificate-reason r4) => 'cap-exceeds-burst-ceiling))
      ;; [RED-NEG-ES-7] live slices exceed L * C_cap
      (let ((c7 (create-per-expert-sliced-cache 30 128 8 cap-per-layer: 24)))
        (set! (per-expert-sliced-cache-live-slices c7) 3840)
        (let ((r7 (per-expert-sliced-cache-certify c7)))
          (check (per-expert-sliced-certificate-certified? r7) => #f)
          (check (per-expert-sliced-certificate-reason r7) => 'live-slices-exceed-cap)))
      ;; POO MOP slot dependency trace works cleanly
      (check (pair? (per-expert-sliced-policy-slot-dependencies)) => #t))))
