;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export ring-buffer-test)

(def ring-buffer-test
  (test-suite "Kernel.ring-buffer"
    (test-case "off-heap u64 command ring enqueue/dequeue, epoch fence, and 100k-op throughput"
      (let* ((mod (.get Kernel ring-buffer))
             (ring ((.get mod create-command-ring) 16))
             (enq! (.get mod ring-enqueue!))
             (deq! (.get mod ring-dequeue-checksum!))
             (fence! (.get mod ring-epoch-fence!))
             (epoch-of (.get mod ring-current-epoch)))
        (check (epoch-of ring) => 1)
        (check (enq! ring 1 42 7) => #t)
        (check (deq! ring) => 51)
        (check (deq! ring) => -1)
        (check (fence! ring) => 2)
        (let ((bench ((.get mod benchmark-ring-throughput) 50000)))
          (check (cdr (assq 'ops bench)) => 50000)
          (check (cdr (assq 'checksum-positive? bench)) => #t)
          (check (> (cdr (assq 'mops-per-sec bench)) 0.1) => #t))))))
