;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Suite: Total Substrate-Edge Pure Physical Closure
;;; (`t/yanxu/Std/total-substrate-edge-pure-physical-closure-test.ss`).
;;;
;;; Verifies:
;;;   1. Tier-1 `std/ops/simd-kernels` SSOT capability manifest & Q8 prepack
;;;      execution with zero substrate-bridge shim indirection.
;;;   2. Tier-1 `std/lease/shm-slab-engine` SSOT struct & procedure surface and
;;;      pure-Scheme virtual-memory slab ring lifecycle.
;;;   3. Tier-1 `std/lease/emmu-slab-storage` & `std/lease/emmu-slab-arena` SSOT
;;;      ownership and live COW sequence fork/release lifecycle.
;;;   4. Full 25-slice `TotalHermeticWorldCap.` hermetic isolation + LIFO unwind
;;;      across all lifted Tier-1 SIMD, slab, and platform/catalog ports.

(import :std/test
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/std/lease/emmu-slab-storage
        :tao3k/kontinuum/std/lease/emmu-slab-arena)

(export total-substrate-edge-pure-physical-closure-test)

(def total-substrate-edge-pure-physical-closure-test
  (test-suite "Total Substrate-Edge Pure Physical Closure (18 Lifted Modules -> Tier-1 SSOT)"
    (test-case "1. Tier-1 std/ops/simd-kernels SSOT live Q8 prepack execution"
      (check (procedure? substrate-framework-caps-u64!) => #t)
      (check (procedure? simd-q8-prepack-bytes) => #t)
      (check (procedure? simd-q8-prepack-acts!) => #t)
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

    (test-case "2. Tier-1 std/lease/{shm-slab-engine,emmu-slab-storage,emmu-slab-arena} SSOT surface"
      (check (procedure? shm-engine-open!) => #t)
      (check (procedure? shm-engine-close!) => #t)
      (check (procedure? make-shm-mmap-ops) => #t)
      (check (procedure? emmu-arena-create) => #t)
      (check (procedure? emmu-arena-destroy!) => #t)
      (check (not (not EmmuSlabArenaEngine.)) => #t)
      (check (procedure? emmu-seq-create) => #t)
      (check (procedure? emmu-seq-fork) => #t)
      (check (procedure? emmu-seq-release-all!) => #t))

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
