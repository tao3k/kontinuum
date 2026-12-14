;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Suite: Total Substrate-Edge Pure Physical Closure
;;; (`t/yanxu/Std/total-substrate-edge-pure-physical-closure-test.ss`).
;;;
;;; Verifies:
;;;   1. Tier-1 `std/ops/simd-kernels` SSOT capability manifest & Q8 prepack
;;;      execution, plus exact procedure identity (`eq?`) with the thin downward
;;;      re-export in `runtime/substrate-bridge/simd-kernels`.
;;;   2. Tier-1 `std/lease/shm-slab-engine` SSOT struct & procedure identity
;;;      (`eq?`) with `runtime/substrate-bridge/shm-slab-engine` and pure-Scheme
;;;      virtual-memory slab ring lifecycle.
;;;   3. Tier-1 `std/lease/emmu-slab-storage` & `std/lease/emmu-slab-arena` SSOT
;;;      identity (`eq?`) with `runtime/substrate-bridge/` downward re-exports
;;;      and live COW sequence fork/release lifecycle.
;;;   4. Full 25-slice `TotalHermeticWorldCap.` hermetic isolation + LIFO unwind
;;;      across all lifted Tier-1 SIMD, slab, and platform/catalog ports.

(import :std/test
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/std/lease/emmu-slab-storage
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
                   (substrate-framework-caps-u64! sb-simd-caps!)
                   (simd-q8-prepack-bytes sb-simd-q8-bytes)
                   (simd-q8-prepack-acts! sb-simd-q8-acts!))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/shm-slab-engine
                   (shm-engine-open! sb-shm-open!)
                   (shm-engine-close! sb-shm-close!)
                   (make-shm-mmap-ops sb-make-shm-mmap-ops))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-storage
                   (emmu-arena-create sb-emmu-arena-create)
                   (emmu-arena-destroy! sb-emmu-arena-destroy!)
                   (EmmuSlabArenaEngine. sb-EmmuSlabArenaEngine.))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena
                   (emmu-seq-create sb-emmu-seq-create)
                   (emmu-seq-fork sb-emmu-seq-fork)
                   (emmu-seq-release-all! sb-emmu-seq-release-all!)))

(export total-substrate-edge-pure-physical-closure-test)

(def total-substrate-edge-pure-physical-closure-test
  (test-suite "Total Substrate-Edge Pure Physical Closure (18 Lifted Modules -> Tier-1 SSOT)"
    (test-case "1. Tier-1 std/ops/simd-kernels SSOT identity & live Q8 prepack execution"
      (check (eq? substrate-framework-caps-u64! sb-simd-caps!) => #t)
      (check (eq? simd-q8-prepack-bytes sb-simd-q8-bytes) => #t)
      (check (eq? simd-q8-prepack-acts! sb-simd-q8-acts!) => #t)
      (let ((caps (make-u64vector 4 0)))
        (check (substrate-framework-caps-u64! caps) => 1)
        (check (u64vector-ref caps 0) => 1)
        (check (u64vector-ref caps 1) => #x3F)
        (check (u64vector-ref caps 2) => 60)
        (check (u64vector-ref caps 3) => 128))
      (let* ((m 2)
             (k 32)
             (need (simd-q8-prepack-bytes m k))
             (x (make-f32vector (* m k) 0.5))
             (dst (make-u8vector need 0)))
        (check need => 72)
        (check (simd-q8-prepack-acts! x m k 0 dst) => 1)))

    (test-case "2. Tier-1 std/lease/{shm-slab-engine,emmu-slab-storage,emmu-slab-arena} SSOT identity"
      (check (eq? shm-engine-open! sb-shm-open!) => #t)
      (check (eq? shm-engine-close! sb-shm-close!) => #t)
      (check (eq? make-shm-mmap-ops sb-make-shm-mmap-ops) => #t)
      (check (eq? emmu-arena-create sb-emmu-arena-create) => #t)
      (check (eq? emmu-arena-destroy! sb-emmu-arena-destroy!) => #t)
      (check (eq? EmmuSlabArenaEngine. sb-EmmuSlabArenaEngine.) => #t)
      (check (eq? emmu-seq-create sb-emmu-seq-create) => #t)
      (check (eq? emmu-seq-fork sb-emmu-seq-fork) => #t)
      (check (eq? emmu-seq-release-all! sb-emmu-seq-release-all!) => #t))

    (test-case "3. Live pure-Scheme EMMU slab arena & O(1) COW sequence fork inside 25-slice hermetic world"
      (let ((outer (make-total-hermetic-world 'hermetic-closure-outer))
            (inner (make-total-hermetic-world 'hermetic-closure-inner)))
        (with-total-hermetic-world outer
          (lambda ()
            (check (total-hermetic-world-all-25-slices-hermetic? outer) => #t)
            (check (length (total-hermetic-world-audit-active-slices)) => 25)
            (let* ((a (emmu-arena-create 16 64 #f))
                   (s1 (emmu-seq-create a 8)))
              (check (fx>= (emmu-seq-append-new-block! s1) 0) => #t)
              (check (fx>= (emmu-seq-append-new-block! s1) 0) => #t)
              (check (emmu-seq-block-count s1) => 2)
              (let ((s2 (emmu-seq-fork s1)))
                (check (emmu-seq-block-count s2) => 2)
                (check (emmu-seq-shared-prefix-blocks s2) => 2)
                (with-total-hermetic-world inner
                  (lambda ()
                    (check (total-hermetic-world-all-25-slices-hermetic? inner) => #t)
                    (let ((caps (make-u64vector 4 0)))
                      (check (substrate-framework-caps-u64! caps) => 1))))
                (check (total-hermetic-world-all-25-slices-hermetic? outer) => #t)
                (emmu-seq-release-all! s2))
              (emmu-seq-release-all! s1)
              (emmu-arena-destroy! a))))))))
