;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based & contract verification for converged EMMU-KV tiering,
;;; disk store, memory governor, and residency wave guard Yuanxu Features.

(import :std/test
        :std/interface
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/ops/clock
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/types
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/interface
                   (Feature KvSliceWorkerFeature))
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/types
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/offload
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/kv-tiering/interface
                   (Feature KvTieringFeature))
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/types
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/kv-disk-store/interface
                   (Feature KvDiskStoreFeature))
        :tao3k/kontinuum/runtime/residency/features/memory-governor/types
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/memory-governor/interface
                   (Feature MemoryGovernorFeature))
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/types
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/interface
                   (Feature ResidencyWaveGuardFeature)))

(export runtime-kv-tiering-and-residency-governor-features-pbt-test)

(def runtime-kv-tiering-and-residency-governor-features-pbt-test
  (test-suite "Runtime KV-Tiering, Disk-Store, Memory-Governor & Wave-Guard Yuanxu Features"

    (test-case "std/ops/clock returns monotonic flonum seconds and integer ms/epoch"
      (let ((s0 (now-s))
            (m0 (now-ms))
            (e0 (now-epoch-s))
            (s1 (now-s))
            (m1 (now-ms)))
        (check (flonum? s0) => #t)
        (check (integer? m0) => #t)
        (check (integer? e0) => #t)
        (check (>= s1 s0) => #t)
        (check (>= m1 m0) => #t)))

    (test-case "All five Yuanxu Features satisfy contracts and scope-qualified requires"
      (let* ((base-kv (.o (module := 'emmu-kv) (layer := 'runtime)))
             (base-rs (.o (module := 'residency) (layer := 'runtime)))
             (s1 (EnableEmmuKvSliceWorker base-kv))
             (s2 (EnableEmmuKvTiering s1))
             (s3 (EnableEmmuKvDiskStore s2))
             (s4 (EnableResidencyMemoryGovernor base-rs))
             (s5 (EnableResidencyWaveGuard s4)))
        (check (element? EmmuKvSliceWorkerFeatureContract s1) => #t)
        (check (element? EmmuKvTieringFeatureContract s2) => #t)
        (check (element? EmmuKvDiskStoreFeatureContract s3) => #t)
        (check (element? ResidencyMemoryGovernorFeatureContract s4) => #t)
        (check (element? ResidencyWaveGuardFeatureContract s5) => #t)
        (check (.@ KvSliceWorkerFeature requires) => '(concurrency/actor-executor))
        (check (.@ KvTieringFeature requires) => '(residency/kv-slice-worker emmu-kv/kv-scope))
        (check (.@ KvDiskStoreFeature requires) => '(concurrency/actor-executor))
        (check (.@ MemoryGovernorFeature requires)
               => '(residency/memory-governor-policy residency/kv-tiering residency/kv-disk-store))
        (check (.@ ResidencyWaveGuardFeature requires)
               => '(residency/memory-governor residency/residency-guard))))

    (test-case "Native :std/interface static accessors operate across all five Features"
      (let ((sw (make-kv-slice-worker-iface))
            (kt (make-kv-tiering-iface))
            (kd (make-kv-disk-store-iface))
            (mg (make-memory-governor-iface))
            (wg (make-residency-wave-guard-iface)))
        (KvSliceWorkerIface-reset-stats! sw)
        (KvSliceWorkerIface-set-slice-slabs-cap! sw 4)
        (check (fx>= (KvSliceWorkerIface-slice-slabs-config sw) 1) => #t)
        (KvSliceWorkerIface-record-copy-rate! sw 4 0.12)
        (check (> (KvSliceWorkerIface-copy-ms-per-blk sw) 0.0) => #t)
        (KvSliceWorkerIface-set-slice-slabs-cap! sw 0)

        (KvTieringIface-reset-stats! kt)
        (KvTieringIface-set-dram-floor-cap-bytes! kt 67108864)
        (check (KvTieringIface-dram-floor-cap-bytes kt) => 67108864)
        (KvTieringIface-set-host-budget-mb! kt 2048)
        (check (KvTieringIface-host-budget-mb kt) => 2048)
        (KvTieringIface-set-dram-floor-cap-bytes! kt 0)
        (KvTieringIface-set-host-budget-mb! kt 0)

        (KvDiskStoreIface-reset-stats! kd)
        (check (boolean? (KvDiskStoreIface-enabled? kd)) => #t)
        (check (hash-table? (KvDiskStoreIface-metrics kd)) => #t)

        (MemoryGovernorIface-reset! mg)
        (check (MemoryGovernorIface-closed? mg) => #f)
        (check (fixnum? (MemoryGovernorIface-pressure-code mg)) => #t)
        (check (string? (MemoryGovernorIface-pressure-level mg)) => #t)
        (check (pair? (MemoryGovernorIface-policy-summary mg)) => #t)

        (ResidencyWaveGuardIface-reset-metrics! wg)
        (check (residency-wave-budget? (ResidencyWaveGuardIface-snapshot-budget wg)) => #t)
        (check (hash-table? (ResidencyWaveGuardIface-metrics-hash wg)) => #t)))

    (test-case "All six superseded server engine files are physically deleted"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("runtime/emmu-kv/features/kv-tiering-projection/kv-slice-worker.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/kv-offload.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/kv-tiering.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/kv-disk-store.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/memory-governor.ss"
          "server/scheduler-plane/residency-wave-guard.ss")))))
