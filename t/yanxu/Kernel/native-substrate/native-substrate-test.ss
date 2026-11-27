;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export native-substrate-test)

(def native-substrate-test
  (test-suite "Kernel.native-substrate"
    (test-case "C11 atomic off-heap slab arena, lock-free ring, and bit-exact batch-invariant RMSNorm"
      (let* ((mod (.get Kernel native-substrate))
             (arena ((.get mod native-arena-create) 64 4096))
             (b0 ((.get mod native-slab-alloc!) arena))
             (ring ((.get mod native-ring-create) 64)))
        (check ((.get mod native-backend-symbol)) => 'cpu-c11)
        (check (>= b0 0) => #t)
        (check ((.get mod native-arena-live-blocks) arena) => 1)
        (check ((.get mod native-slab-retain!) arena b0) => 2)
        (check ((.get mod native-slab-set-tier!) arena b0 1) => 1)
        (check ((.get mod native-slab-get-tier) arena b0) => 1)
        (check ((.get mod native-slab-release!) arena b0) => 1)
        (check ((.get mod native-slab-release!) arena b0) => 0)
        (check ((.get mod native-arena-live-blocks) arena) => 0)
        (check ((.get mod native-arena-destroy!) arena) => #t)

        (check ((.get mod native-ring-current-epoch) ring) => 1)
        (check ((.get mod native-ring-enqueue!) ring 1 42 7) => #t)
        (check ((.get mod native-ring-dequeue-checksum!) ring) => 51)
        (check ((.get mod native-ring-dequeue-checksum!) ring) => -1)
        (check ((.get mod native-ring-fence-epoch!) ring) => 2)
        (check ((.get mod native-ring-destroy!) ring) => #t)

        ;; Bit-for-bit identical IEEE-754 FP32 RMSNorm across batch=1 and batch=64
        (check ((.get mod native-verify-batch-invariance?) 512 64) => #t)

        (let ((rb ((.get mod native-benchmark-c11-ring) 500000))
              (cb ((.get mod native-benchmark-c11-cow) 500000)))
          (check (cdr (assq 'checksum-positive? rb)) => #t)
          (check (cdr (assq 'zero-leak-verified? cb)) => #t))))))
