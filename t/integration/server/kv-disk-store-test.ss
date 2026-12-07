;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme True-SMP unit suite for Tier-3 Content-Addressed Persistent
;;; Disk KV Store (`server/kv-tiering-plane/kv-disk-store.ss` + `csrc/core/arena_disk.c`).

(import :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/kv-tiering-plane/kv-disk-store)

(export kv-disk-store-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def kv-disk-store-test
  (test-suite "server/kv-disk-store Tier-3 persistent disk KV invariants"
    (test-case "disabled store reports clean zero metrics"
      (shutdown-kv-disk-store!)
      (check (kv-disk-store-enabled?) => #f)
      (let ((m (kv-disk-store-metrics)))
        (check (hash-get m "enabled") => #f)
        (check (hash-get m "used_bytes") => 0)
        (check (hash-get m "corrupt_rejects") => 0)))

    (test-case "C11 Tier-3 disk KV 0-ULP oracle passes on CPU (FP16 & Q8_0, restart, tamper, LRU)"
      (check (c-kont-verify-tier3-disk-kv-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-tier3-disk-kv-0ulp "metal") => 1)))

    (test-case "direct C11 disk store persist, restart reload, domain isolation, and 0-slab drain"
      (let* ((dir (string-append "/tmp/kont-unit-disk-" (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))))
             (bpb 4096)
             (tpb 4)
             (toks (u32vector 10 20 30 40 50 60 70 80 90))
             (arena (c-kont-arena-create 16 bpb)))
        (try
          (let* ((seq (c-kont-seq-create arena 8))
                 (_b0 (c-kont-seq-append-new-block seq))
                 (_b1 (c-kont-seq-append-new-block seq))
                 (ds1 (c-kont-disk-store-create dir (* 4 (+ 64 bpb)) bpb tpb 4 0 0))
                 (w1  (c-kont-disk-store-put-seq-prefix ds1 seq toks 9 "d1|p1|r1|prod"))
                 (w2  (c-kont-disk-store-put-seq-prefix ds1 seq toks 9 "d1|p1|r1|prod")))
            (check w1 => 2)
            (check w2 => 0)
            (check (>= (c-kont-disk-store-dedup-skips ds1) 2) => #t)
            (c-kont-disk-store-destroy ds1)
            (c-kont-seq-release-all seq)
            (check (c-kont-arena-live-blocks arena) => 0)
            ;; Reopen after simulated restart
            (let* ((ds2 (c-kont-disk-store-create dir (* 4 (+ 64 bpb)) bpb tpb 4 0 0))
                   (out (make-u32vector 1 0))
                   (miss (c-kont-disk-store-load-prefix ds2 arena 8 toks 8 "d2|p1|r1|prod" out))
                   (_ (begin (check miss => #f)
                             (check (u32vector-ref out 0) => 0)
                             (check (c-kont-arena-live-blocks arena) => 0)))
                   (hit (c-kont-disk-store-load-prefix ds2 arena 8 toks 8 "d1|p1|r1|prod" out)))
              (check (not (not hit)) => #t)
              (check (u32vector-ref out 0) => 2)
              (check (c-kont-seq-block-count hit) => 2)
              (check (c-kont-arena-live-blocks arena) => 2)
              (c-kont-seq-release-all hit)
              (c-kont-disk-store-destroy ds2)
              (check (c-kont-arena-live-blocks arena) => 0)))
          (finally
            (c-kont-arena-destroy arena)
            (%rm-rf! dir)))))))
