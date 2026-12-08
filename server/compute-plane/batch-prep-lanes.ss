;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Persistent-Pool Gambit-SMP Batch Tensor-Span Hashing, C4 DAG Linearization &
;;; Multi-Shard PLAS Scheduling (`server/compute-plane/batch-prep-lanes.ss`, extracted from `server/compute-plane/batch-prep.ss`).

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/server/compute-plane/worker-pool
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime)

(export smp-parallel-hash-tensor-spans!
        smp-parallel-span-hash-waves-count
        smp-parallel-compile-c4-dags!
        smp-c4-compile-waves-count
        smp-parallel-plas-schedule-shards!
        smp-parallel-plas-waves-count)

(def *smp-parallel-span-hash-waves* (make-fx-counter 0))
(def *smp-parallel-c4-compile-waves* (make-fx-counter 0))
(def *smp-parallel-plas-waves* (make-fx-counter 0))

(def (smp-parallel-span-hash-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-span-hash-waves*))

(def (smp-c4-compile-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-c4-compile-waves*))

(def (smp-parallel-plas-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-plas-waves*))

(def (smp-parallel-hash-tensor-spans! (buf-u8 : :u8vector)
                                      (spans-vec : :vector)
                                      (out-hashes-u64 : :u64vector)
                                      (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length spans-vec)))
    (if (fx<= n 0)
      0
      (let* ((total-bytes
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((sp (vector-ref spans-vec i)))
                    (lp (fx+ i 1) (if (pair? sp) (+ acc (cdr sp)) acc))))))
             (hash-one!
              (lambda (idx)
                (let ((sp (vector-ref spans-vec idx)))
                  (if (not (pair? sp))
                    (u64vector-set! out-hashes-u64 idx 0)
                    (u64vector-set! out-hashes-u64 idx
                      (format-fnv64-span-u8 buf-u8 (car sp) (cdr sp))))))))
        (if (and (fx>= n 2) (>= total-bytes 65536) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-span-hash-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (hash-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (hash-one! idx)
              (lp (fx+ idx 1)))))
        n))))

(def (%compile-one-c4-dag (spec : :vector))
  (let* ((root-id (vector-ref spec 0))
         (node-specs (vector-ref spec 1))
         (wire-fmt (vector-ref spec 2))
         (tbl (make-hash-table)))
    (for-each
      (lambda (ns)
        (let* ((id (vector-ref ns 0))
               (stratum (vector-ref ns 1))
               (birth (vector-ref ns 2))
               (suffix? (vector-ref ns 3))
               (parents (vector-ref ns 4))
               (deps (vector-ref ns 5))
               (payload (vector-ref ns 6))
               (sup (vector-ref ns 7))
               (chash (c4-fnv1a-64-string (c4-sexpr->canonical-string payload))))
          (hash-put! tbl id (vector id stratum birth suffix? parents deps payload chash sup))))
      node-specs)
    (let* ((get-id (lambda (nd) (vector-ref nd 0)))
           (get-str (lambda (nd) (vector-ref nd 1)))
           (get-bir (lambda (nd) (vector-ref nd 2)))
           (get-suf (lambda (nd) (vector-ref nd 3)))
           (get-par (lambda (nd) (vector-ref nd 4)))
           (get-dep (lambda (nd) (vector-ref nd 5)))
           (get-pay (lambda (nd) (vector-ref nd 6)))
           (get-hsh (lambda (nd) (vector-ref nd 7)))
           (get-sup (lambda (nd) (vector-ref nd 8)))
           (emit0 (reverse (c4-linearize-node-table tbl root-id get-id get-str get-bir get-hsh get-suf get-par))))
      (let-values (((tbl1 rebased?)
                    (c4-epoch-rebase-node-table
                      tbl emit0 get-par get-dep get-sup
                      (lambda (nd ps ds sup)
                        (vector (vector-ref nd 0) (vector-ref nd 1) (vector-ref nd 2)
                                (vector-ref nd 3) ps ds (vector-ref nd 6) (vector-ref nd 7) sup)))))
        (let* ((final-tbl (if rebased? tbl1 tbl))
               (emit (if rebased?
                       (reverse (c4-linearize-node-table final-tbl root-id get-id get-str get-bir get-hsh get-suf get-par))
                       emit0))
               (out (open-output-string)))
          (for-each
            (lambda (nid)
              (let ((nd (hash-get final-tbl nid)))
                (when nd
                  (display (c4-render-node-wire-fields
                             (get-id nd) (get-str nd) (get-hsh nd) (get-pay nd) wire-fmt)
                           out)
                  (write-char #\newline out))))
            emit)
          (let* ((wire (get-output-string out))
                 (digest (c4-fnv1a-64-string wire)))
            (values wire digest (length emit))))))))

(def (smp-parallel-compile-c4-dags! (dags-vec : :vector)
                                    (out-wire-vec : :vector)
                                    (out-hashes-u64 : :u64vector)
                                    (out-node-cnts : :s32vector)
                                    (min-parallel : :fixnum := 2)
                                    (workers : :fixnum := 4))
  => :fixnum
  (let ((n (vector-length dags-vec)))
    (if (fx<= n 0)
      0
      (let ((run-one!
             (lambda (idx)
               (let ((spec (vector-ref dags-vec idx)))
                 (if (not (vector? spec))
                   (begin
                     (vector-set! out-wire-vec idx "")
                     (u64vector-set! out-hashes-u64 idx 0)
                     (s32vector-set! out-node-cnts idx 0))
                   (let-values (((wire digest cnt) (%compile-one-c4-dag spec)))
                     (vector-set! out-wire-vec idx wire)
                     (u64vector-set! out-hashes-u64 idx digest)
                     (s32vector-set! out-node-cnts idx cnt)))))))
        (if (and (fx>= n min-parallel) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-c4-compile-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (run-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (run-one! idx)
              (lp (fx+ idx 1)))))
        n))))

(def (smp-parallel-plas-schedule-shards! (shards-vec : :vector)
                                         (token-budget : :fixnum)
                                         (use-plas : :fixnum)
                                         (out-picked-u32 : :u32vector)
                                         (out-counts-s32 : :s32vector)
                                         (pick-stride : :fixnum)
                                         (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length shards-vec)))
    (if (or (fx<= n 0) (fx<= token-budget 0) (fx<= pick-stride 0))
      0
      (let* ((total-work
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((sh (vector-ref shards-vec i)))
                    (lp (fx+ i 1) (if sh (fx+ acc (vector-ref sh 0)) acc))))))
             (step-one!
              (lambda (idx)
                (let ((sh (vector-ref shards-vec idx)))
                  (if (not sh)
                    (s32vector-set! out-counts-s32 idx 0)
                    (let ((cnt (plas-step-arrays!
                                 (vector-ref sh 0)
                                 (vector-ref sh 1)
                                 (vector-ref sh 2)
                                 (vector-ref sh 3)
                                 (vector-ref sh 4)
                                 (vector-ref sh 5)
                                 token-budget
                                 use-plas
                                 out-picked-u32
                                 (fx* idx pick-stride)
                                 pick-stride)))
                      (s32vector-set! out-counts-s32 idx (if (fx< cnt 0) 0 cnt))))))))
        (if (and (fx>= n 2) (fx>= total-work 512) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-plas-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (step-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (step-one! idx)
              (lp (fx+ idx 1)))))
        n))))
