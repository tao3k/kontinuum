;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests (ADR-0187 Wave-8 — Unified Gerbil Native Thread
;;; Nursery Parallelism, M5b 16 KiB VM-Page Buffer & 3-Engine Triple-Overlap):
;;;   - Unified `runtime/concurrency/nursery` `parallel-for-each-range!` + `std/ops/hash-ops`:
;;;     bit-exact parallel SplitMix64 row hashing (`w=1 == w=4 == w=8`)
;;;   - M5b native 16 KiB VM-page unified buffer allocator (`m5-bytes-nocopy-eligible?`)
;;;   - Live 3-engine heterogeneous triple-overlap coordinator directly on Gerbil threads

(import :std/test
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology
        :tao3k/kontinuum/runtime/residency/features/triple-overlap-scheduler/scheduler)

(export native-thread-parallel-and-overlap-test)

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fx+ base i)))))

(def (%alu (iters : :fixnum) (seed : :fixnum)) => :fixnum
  (let lp ((i 0) (v (fxand seed #x3fffffff)))
    (if (fx>= i iters) v
      (lp (fx+ i 1)
          (fxand (fxxor (fx+ (fx* v 33) 17) (fxarithmetic-shift v -7)) #x3fffffff)))))

(def (%hash-rows-parallel! in-u32 count stride out-u64 workers)
  (parallel-for-each-range!
    count workers
    (lambda (_tid lo hi)
      (let rlp ((i lo))
        (when (fx< i hi)
          (let ((base (fx* i stride)))
            (let clp ((j 0) (h (bitwise-xor #x9E3779B97F4A7C15 i)))
              (if (fx>= j stride)
                (u64vector-set! out-u64 i h)
                (clp (fx+ j 1)
                     (splitmix64-mix (bitwise-xor h (u32vector-ref in-u32 (fx+ base j))))))))
          (rlp (fx+ i 1))))))
  #t)

(def native-thread-parallel-and-overlap-test
  (test-suite "Unified Gerbil Thread Parallelism, M5b Page Alloc & 3-Engine Triple-Overlap"

    (test-case "Unified runtime/concurrency/nursery parallel-for-each-range! bit-exact hash parity"
      (let* ((cnt 137) (stride 64)
             (in (%make-seq 777 (fx* cnt stride)))
             (o1 (make-u64vector cnt 0))
             (o4 (make-u64vector cnt 0))
             (o8 (make-u64vector cnt 0)))
        (check (%hash-rows-parallel! in cnt stride o1 1) => #t)
        (check (%hash-rows-parallel! in cnt stride o4 4) => #t)
        (check (%hash-rows-parallel! in cnt stride o8 8) => #t)
        (check (equal? o1 o4) => #t)
        (check (equal? o1 o8) => #t)))

    (test-case "M5b native 16 KiB VM-page unified buffer allocation"
      (let* ((topo (probe-silicon-topology))
             (pg   (%al (silicon-topology->alist topo) 'page-bytes)))
        (for-each
          (lambda (spec)
            (let ((want (car spec)) (expect (cadr spec)))
              (let-values (((addr aligned) (m5b-alloc-page-buf! want)))
                (dynamic-wind void
                  (lambda ()
                    (check (> addr 0) => #t)
                    (check aligned => expect)
                    (check (m5-bytes-nocopy-eligible? addr aligned pg) => #t))
                  (lambda () (m5b-free-page-buf! addr))))))
          (list (list 0 pg) (list 1 pg) (list pg pg) (list (fx+ pg 1) (fx* pg 2))))))

    (test-case "Live 3-engine heterogeneous triple-overlap coordinator directly on Gerbil threads"
      (check (m8-overlap-saved-ns 1000 600 400) => 1000)
      (check (m8-overlap-saved-ns 500 900 400) => 900)
      (let* ((coord (open-triple-overlap-coordinator! p-workers: 4))
             (in (make-u32vector (fx* 256 64) 42))
             (out (make-u64vector 256 0)))
        (dynamic-wind void
          (lambda ()
            (check (triple-overlap-p-workers coord) => 4)
            (let-values (((gr pr er met)
                          (triple-overlap-run-wave!
                            coord
                            (lambda () (%alu 800000 11))
                            (lambda (pw) (%hash-rows-parallel! in 256 64 out pw))
                            (lambda () (%alu 400000 29)))))
              (check (fixnum? gr) => #t)
              (check pr => #t)
              (check (fixnum? er) => #t)
              (let ((g (%al met 'gpu-ns))
                    (p (%al met 'pcore-ns))
                    (e (%al met 'ecore-ns))
                    (s (%al met 'serial-ns))
                    (ts (%al met 'theoretical-saved-ns)))
                (check (+ g p e) => s)
                (check (+ ts (max g (max p e))) => s)
                (check (> ts 0) => #t)))
            (let ((st (triple-overlap-stats coord)))
              (check (%al st 'waves) => 1)
              (check (> (%al st 'theoretical-saved-ns) 0) => #t)))
          (lambda () (close-triple-overlap-coordinator! coord)))))))
