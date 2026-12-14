;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Suite: Total Runtime Substrate-Controller Decoupling
;;; (`t/yanxu/Std/total-runtime-substrate-controller-decoupling-test.ss`).
;;;
;;; Verifies:
;;;   1. Tier-1 `std/contracts/execution-platform-port-capability` SSOT,
;;;      lock-free COW registry, dynamic `platform-max-*` queries, and
;;;      100% hermetic override + LIFO unwind via `with-total-hermetic-world`.
;;;   2. Tier-1 `std/contracts/platform-catalog-port-capability` SSOT,
;;;      slot geometry (`kv-slot-bytes`, `mla-slot-bytes`), FNV-64 DAG digest,
;;;      and hermetic override of `probe-model-format-kind` / `resolve-linear-det-flag`.
;;;   3. Tier-1 `std/lease/` SSOT identity (`eq?`) with thin re-exports in
;;;      `runtime/substrate-bridge/*` across all lifted residency & policy governors.
;;;   4. Full 25-slice `TotalHermeticWorldCap.` audit and nested LIFO restoration.

(import :std/test
        (only-in :clan/poo/object .@ .o .mix)
        :tao3k/kontinuum/std/contracts/execution-platform-port-capability
        :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-platforms
                   (ExecutionPlatformBase. sb-plat-ExecutionPlatformBase.)
                   (active-execution-platform sb-plat-active-execution-platform))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/platform-catalog
                   (kv-slot-bytes sb-cat-kv-slot-bytes)
                   (dag-desc-compute-digest-fields sb-cat-dag-desc-compute-digest-fields))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/profile-bundle
                   (profile-bundle-install-atomic-u32! sb-pb-install!))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/memory-floor-governor
                   (make-memory-floor-governor sb-mfg-make))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/slice-residency-governor
                   (slice-residency-live-state sb-slc-live-state))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/dispatch-residency-governor
                   (default-dispatch-residency-governor sb-dsp-default-gov))
        (rename-in :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-governor
                   (new-device-handle-pool sb-erg-new-pool))
        (rename-in :tao3k/kontinuum/std/lease/profile-bundle
                   (profile-bundle-install-atomic-u32! ls-pb-install!))
        (rename-in :tao3k/kontinuum/std/lease/memory-floor-governor
                   (make-memory-floor-governor ls-mfg-make))
        (rename-in :tao3k/kontinuum/std/lease/slice-residency-governor
                   (slice-residency-live-state ls-slc-live-state))
        (rename-in :tao3k/kontinuum/std/lease/dispatch-residency-governor
                   (default-dispatch-residency-governor ls-dsp-default-gov))
        (rename-in :tao3k/kontinuum/std/lease/execution-residency-governor
                   (new-device-handle-pool ls-erg-new-pool)))

(export total-runtime-substrate-controller-decoupling-test)

(def total-runtime-substrate-controller-decoupling-test
  (test-suite "Total Runtime Substrate-Controller Decoupling (14 Modules -> Tier-1 SSOT)"
    (test-case "1. Tier-1 ExecutionPlatformPortCap SSOT, COW registry & hermetic LIFO intercept"
      (reset-active-execution-platform!)
      (check (eq? (active-execution-platform) MetalAppleSiliconPlatform.) => #t)
      (check (platform-max-batch-cap) => 128)
      (let ((reg (make-cow-registry '((a . 1)))))
        (check (cow-registry-get reg 'a #f) => 1)
        (cow-registry-put! reg 'b 2)
        (check (cow-registry-get reg 'b #f) => 2)
        (check (length (cow-registry-keys reg)) => 2))
      (let ((vplat (.mix (.o platform-id: 'hermetic-custom-sim
                             backend-name: "hermetic-sim"
                             max-batch: 512
                             max-gamma: 15)
                         ExecutionPlatformBase.)))
        (with-execution-platform-port-capability
          (make-hermetic-execution-platform-port 'hermetic-custom-exec-plat vplat)
          (lambda ()
            (check (.@ (active-execution-platform) platform-id) => 'hermetic-custom-sim)
            (check (platform-max-batch-cap) => 512)
            (check (platform-max-gamma-cap) => 15))))
      ;; Exact LIFO unwind restores active execution platform
      (check (eq? (active-execution-platform) MetalAppleSiliconPlatform.) => #t)
      (check (platform-max-batch-cap) => 128))

    (test-case "2. Tier-1 PlatformCatalogPortCap SSOT geometry, FNV-64 digest & hermetic intercept"
      (check (kv-slot-bytes 128 0) => 1024)
      (check (kv-slot-bytes 128 6) => 272)
      (check (mla-slot-bytes 512 0) => 2048)
      (check (mla-slot-bytes 512 6) => 544)
      (let ((d1 (dag-desc-compute-digest-fields 1 64 64 64 8 128 4 8 8 32))
            (d2 (dag-desc-compute-digest-fields 1 64 64 64 8 128 4 8 8 32)))
        (check (= d1 d2) => #t)
        (check (> d1 0) => #t))
      (check (resolve-linear-det-flag "metal" "audit" 2) => 1)
      (check (resolve-linear-det-flag "metal" "fast" 2) => 0)
      (with-platform-catalog-port-capability
        (make-hermetic-platform-catalog-port 'hermetic-cat-test 2 1)
        (lambda ()
          (check (probe-model-format-kind "/virtual/nonexistent.gguf") => 2)
          (check (resolve-linear-det-flag "cpu" "fast" 0) => 1)))
      ;; Unwound back to real default
      (check (resolve-linear-det-flag "cpu" "fast" 0) => 0))

    (test-case "3. Single Source of Truth identity (eq?) between Tier-1 SSOT and substrate-bridge re-exports"
      (check (eq? ExecutionPlatformBase. sb-plat-ExecutionPlatformBase.) => #t)
      (check (eq? active-execution-platform sb-plat-active-execution-platform) => #t)
      (check (eq? kv-slot-bytes sb-cat-kv-slot-bytes) => #t)
      (check (eq? dag-desc-compute-digest-fields sb-cat-dag-desc-compute-digest-fields) => #t)
      (check (eq? ls-pb-install! sb-pb-install!) => #t)
      (check (eq? ls-mfg-make sb-mfg-make) => #t)
      (check (eq? ls-slc-live-state sb-slc-live-state) => #t)
      (check (eq? ls-dsp-default-gov sb-dsp-default-gov) => #t)
      (check (eq? ls-erg-new-pool sb-erg-new-pool) => #t))

    (test-case "4. Full 25-slice TotalHermeticWorldCap audit & nested LIFO unwind"
      (let ((w-outer (make-total-hermetic-world 'hermetic-outer-25))
            (w-inner (make-total-hermetic-world 'hermetic-inner-25)))
        (with-total-hermetic-world w-outer
          (lambda ()
            (check (total-hermetic-world-all-25-slices-hermetic? w-outer) => #t)
            (check (length (total-hermetic-world-audit-active-slices)) => 25)
            (check (platform-max-batch-cap) => 64)
            (with-total-hermetic-world w-inner
              (lambda ()
                (check (total-hermetic-world-all-25-slices-hermetic? w-inner) => #t)))
            (check (total-hermetic-world-all-25-slices-hermetic? w-outer) => #t)))))))
