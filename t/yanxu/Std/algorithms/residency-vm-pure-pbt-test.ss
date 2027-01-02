;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Demand-Paged Multi-Shard Residency VM Governor
;;; (`std/algorithms/residency-vm.ss`).

(import :std/test
        :std/os/pid
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/residency-vm)

(export residency-vm-pure-pbt-test)

(def residency-vm-pure-pbt-test
  (test-suite "Std.algorithms.residency-vm Pure Demand-Paged Residency Governor PBT"

    (test-case "Inward page alignment, QSBR eviction predicate, budget admission, and SLC quota"
      (check (residency-inward-lo 0 16384) => 0)
      (check (residency-inward-lo 100 16384) => 16384)
      (check (residency-inward-hi 40000 16384) => 32768)
      (check (residency-inward-hi 16384 16384) => 16384)
      ;; Pinned or un-fenced QSBR epochs must reject eviction
      (check (residency-evict-admitted? #t 10 10 5 #t) => #f)
      (check (residency-evict-admitted? #f 5 10 5 #t) => #f)
      (check (residency-evict-admitted? #f 10 5 5 #t) => #f)
      (check (residency-evict-admitted? #f 10 10 5 #f) => #f)
      (check (residency-evict-admitted? #f 6 6 5 #t) => #t)
      ;; Admission arithmetic conservation
      (check (residency-admit-admitted? 100 50 40 100) => #t)
      (check (residency-admit-admitted? 100 120 10 100) => #f)
      (check (residency-admit-admitted? 100 20 30 100) => #f)
      ;; SLC 3-partition quota (<= 8, <= 6, <= 12, sum <= 24, headroom >= 8)
      (check (slc-partition-within-quota? 8 6 10 32) => #t)
      (check (slc-partition-within-quota? 9 6 8 32) => #f)
      (check (slc-partition-within-quota? 8 7 8 32) => #f)
      (check (slc-partition-within-quota? 8 6 13 40) => #f)
      (check (slc-partition-within-quota? 8 6 12 32) => #f)
      (check (slc-partition-within-quota? 4 4 4 16) => #f)
      (check (slc-host-ui-headroom-mib 8 6 10 32) => 8)
      (check (slc-host-ui-headroom-mib 10 10 20 32) => 0))

    (test-case "End-to-end shard attach, slot registration, fault-in, LFU-LRU reclaim, budget shrink, and stats"
      (check (residency-vm-create 0 65536) => #f)
      (check (residency-vm-create 4 0) => #f)
      (reset-residency-vm-fault-count!)
      (let* ((shard-path (string-append "/tmp/kont-residency-vm-pbt-" (number->string (getpid)) ".bin"))
             (blob (make-u8vector 65536 42))
             (vm   (residency-vm-create 4 32768
                     os-page-bytes: 4096
                     host-ram-fn: (lambda () 1048576)
                     proc-rss-fn: (lambda () 65536))))
        (call-with-output-file [path: shard-path create: 'maybe truncate: #t]
          (lambda (p) (write-subu8vector blob 0 65536 p)))
        (unwind-protect
          (begin
            ;; Bad shard path fails closed and records fault
            (check (residency-vm-attach-shard! vm "") => -1)
            (check (residency-vm-attach-shard! vm "/tmp/kont-nonexistent-shard-xyz.bin") => -1)
            (check (fx>= (residency-vm-fault-count) 1) => #t)
            (let ((sh (residency-vm-attach-shard! vm shard-path)))
              (check sh => 0)
              ;; Register pinned backbone slot (0) + two evictable expert slots (1, 2) + oversized slot (3)
              (let ((s-pin (residency-vm-register-slot! vm sh 0 16384 0 0 #t))
                    (s-e1  (residency-vm-register-slot! vm sh 16384 16384 1 1 #f))
                    (s-e2  (residency-vm-register-slot! vm sh 32768 16384 1 2 #f))
                    (s-big (residency-vm-register-slot! vm sh 0 49152 2 3 #f)))
                (check s-pin => 0)
                (check s-e1 => 1)
                (check s-e2 => 2)
                (check s-big => 3)
                ;; Slot cap exceeded & invalid offsets rejected
                (check (residency-vm-register-slot! vm sh 0 4096 2 4 #f) => -1)
                (check (residency-vm-register-slot! vm -1 0 4096 2 4 #f) => -1)
                (check (residency-vm-register-slot! vm sh 0 0 2 4 #f) => -1)
                ;; Admit s-e1 (16 KiB) & s-e2 (16 KiB) -> fills 32 KiB budget
                (check (residency-vm-admit-slot! vm s-pin 1 1 #t) => 1)
                (check (residency-vm-admit-slot! vm s-e1 1 1 #t) => 1)
                ;; Second hit boosts s-e1 LFU score above s-e2
                (check (residency-vm-admit-slot! vm s-e1 1 1 #f) => 1)
                (check (residency-vm-admit-slot! vm s-e2 1 1 #t) => 1)
                (check (residency-vm-admit-slot! vm s-big 1 1 #f) => 0)
                (check (residency-vm-admit-slot! vm -1 1 1 #f) => 0)
                (check (residency-vm-slot-resident-bytes vm s-e1) => 16384)
                (check (residency-vm-slot-resident-bytes vm 99) => 0)
                ;; Shrink budget to 16384 -> must evict lower-scored victim s-e2 (pinned s-pin immune!)
                (check (residency-vm-set-budget! vm -1 2 2) => -1)
                (check (residency-vm-set-budget! vm 16384 2 2) => 1)
                (check (residency-vm-slot-resident-bytes vm s-pin) => 16384)
                (check (residency-vm-slot-resident-bytes vm s-e1) => 16384)
                (check (residency-vm-slot-resident-bytes vm s-e2) => 0)
                ;; Reclaim with target-free <= 0 is no-op; positive target evicts remaining cold expert
                (check (residency-vm-reclaim-cold! vm 0 3 3) => 0)
                (check (residency-vm-reclaim-cold! vm 16384 3 3) => 1)
                (check (residency-vm-slot-resident-bytes vm s-e1) => 0)
                ;; Stats buffer length guard + telemetry population
                (check (residency-vm-stats! vm (make-u64vector 4 0)) => 0)
                (let ((st (make-u64vector 14 0)))
                  (check (residency-vm-stats! vm st) => 1)
                  (check (u64vector-ref st 0) => 1048576)
                  (check (u64vector-ref st 4) => 16384)
                  (check (u64vector-ref st 9) => 1)
                  (check (u64vector-ref st 10) => 4)
                  (check (u64vector-ref st 13) => 2))
                (residency-vm-close! vm)
                (check (residency-vm-admit-slot! vm s-e1 4 4 #f) => 0)
                (check (residency-vm-reclaim-cold! vm 16384 4 4) => 0)
                (check (residency-vm-set-budget! vm 16384 4 4) => -1)
                (check (.@ DemandPagedResidencyGovernor. zero-ulp-exact?) => #t))))
          (begin
            (residency-vm-close! vm)
            (with-catch void (lambda () (delete-file shard-path)))))))))
