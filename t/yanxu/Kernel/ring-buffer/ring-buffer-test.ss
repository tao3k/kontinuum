;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/model model.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/init)
(export ring-buffer-test)

;;; Pure reference model for C11 SPSC lock-free ring (`kont_ring_t`, cap=4):
;;; State = `(epoch . fifo-checksums)` verifying wrap-around, full backpressure,
;;; exact FIFO checksum parity, empty `-1` sentinel, and monotonic epoch fence.
(def (spsc-ring-model cap)
  (model.make-model
    (lambda () (cons 1 '()))
    (lambda (_st cmd) (and (pair? cmd) (pair? (memq (car cmd) '(enqueue dequeue fence)))))
    (lambda (st cmd)
      (let ((ep (car st)) (q (cdr st)))
        (case (car cmd)
          ((enqueue)
           (if (< (length q) cap)
             (let ((cs (+ (cadr cmd) ep (caddr cmd) (cadddr cmd))))
               (values (cons ep (append q (list cs))) #t))
             (values st #f)))
          ((dequeue)
           (if (null? q)
             (values st -1)
             (values (cons ep (cdr q)) (car q))))
          ((fence)
           (values (cons (+ ep 1) q) (+ ep 1))))))
    (lambda (st) (car st))
    (lambda (cmd)
      (and (list? cmd)
           (or (and (eq? (car cmd) 'enqueue) (= (length cmd) 4)
                    (exact-integer? (cadr cmd)) (exact-integer? (caddr cmd)) (exact-integer? (cadddr cmd)))
               (and (eq? (car cmd) 'dequeue) (= (length cmd) 1))
               (and (eq? (car cmd) 'fence)   (= (length cmd) 1)))))
    identity))

(def (draw-ring-cmd _st random _size)
  (let ((k (random 10)))
    (cond
      ((< k 5) (values #t (list 'enqueue (+ 1 (random 7)) (random 1000) (random 1000))))
      ((< k 8) (values #t '(dequeue)))
      (else    (values #t '(fence))))))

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
          (check (> (cdr (assq 'mops-per-sec bench)) 0.1) => #t))))

    (test-case "ADR-0038 Official :clan/poo/testing/property/model Stateful PBT (Scheme u64 ring & C11 kont_ring_t parity)"
      (let* ((mod (.get Kernel ring-buffer))
             (sub (.get Kernel substrate))
             (cap 4)
             (mdl (spsc-ring-model cap))
             (tgen (model.trace-generator mdl draw-ring-cmd (lambda (_) '()) 25))
             (tspec (pbt.make-specification
                      (lambda (cmds) (model.valid-trace? mdl cmds))
                      (lambda (cmds) (length cmds))))
             (rep-scm
              (pbt.check-property tgen
                (lambda (cmds)
                  (let ((ring ((.get mod create-command-ring) cap))
                        (enq! (.get mod ring-enqueue!))
                        (deq! (.get mod ring-dequeue-checksum!))
                        (fence! (.get mod ring-epoch-fence!))
                        (epoch-of (.get mod ring-current-epoch)))
                    (let ((tr
                           (model.check-trace mdl cmds
                             (lambda (run)
                               (run
                                 (model.make-system
                                   ring
                                   (lambda (r cmd)
                                     (case (car cmd)
                                       ((enqueue) (values r (enq! r (cadr cmd) (caddr cmd) (cadddr cmd))))
                                       ((dequeue) (values r (deq! r)))
                                       ((fence)   (values r (fence! r)))))
                                   (lambda (r) (epoch-of r))))))))
                      (model.trace-report-matched? tr))))
                tspec
                name: 'scheme-u64-ring-stateful-model
                cases: 60 seed: 20260438))
             (rep-c11
              (pbt.check-property tgen
                (lambda (cmds)
                  (let ((ring ((.get sub ring-create) cap))
                        (enq! (.get sub ring-enqueue!))
                        (deq! (.get sub ring-dequeue-checksum!))
                        (fence! (.get sub ring-fence-epoch!))
                        (epoch-of (.get sub ring-current-epoch)))
                    (try
                      (let ((tr
                             (model.check-trace mdl cmds
                               (lambda (run)
                                 (run
                                   (model.make-system
                                     ring
                                     (lambda (r cmd)
                                       (case (car cmd)
                                         ((enqueue) (values r (enq! r (cadr cmd) (caddr cmd) (cadddr cmd))))
                                         ((dequeue) (values r (deq! r)))
                                         ((fence)   (values r (fence! r)))))
                                     (lambda (r) (epoch-of r))))))))
                        (model.trace-report-matched? tr))
                      (finally
                        ((.get sub ring-destroy!) ring)))))
                tspec
                name: 'c11-spsc-ring-stateful-model
                cases: 60 seed: 20260439)))
        (require-passed rep-scm)
        (require-passed rep-c11)))))
