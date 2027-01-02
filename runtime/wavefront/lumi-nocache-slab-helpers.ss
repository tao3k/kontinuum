;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Device Address Probing, Layer Slab Allocation, Quant Stride Checks &
;;; Concurrent-DAG Telemetry Helpers for `lumi-nocache-slab`
;;; (`runtime/wavefront/lumi-nocache-slab-helpers.ss`).

(import :std/sync/concurrent
        "device-program.ss")

(export
  %h-dev
  %probe-dev-buf-gpu-addr!
  %free-s32-bufs!
  %alloc-layer-slabs!
  %q2-ceil-div
  %q2-src-stride-matches?
  %lumi-dag-telemetry-record!
  %lumi-dag-telemetry-ref
  %lumi-dag-telemetry-delete!)

(declare (block) (standard-bindings) (extended-bindings))

;; Side-table telemetry for Concurrent-DAG Q2/Q3 requantization (preserves
;; exact `make-lumi-nocache-slab` positional arity across all callers & tests).
(def +lumi-slab-dag-telemetry+ (make-concurrent-table 16 eq? eq?-hash))

(def (%lumi-dag-telemetry-record! slab (bars-saved : :fixnum)) => :void
  (let ((cur (concurrent-table-ref +lumi-slab-dag-telemetry+ slab #f)))
    (if (pair? cur)
      (concurrent-table-set! +lumi-slab-dag-telemetry+ slab
        (cons (fx+ (:- (car cur) :fixnum) 1)
              (fx+ (:- (cdr cur) :fixnum) bars-saved)))
      (concurrent-table-set! +lumi-slab-dag-telemetry+ slab (cons 1 bars-saved))))
  (void))

(def (%lumi-dag-telemetry-ref slab)
  (let ((cur (concurrent-table-ref +lumi-slab-dag-telemetry+ slab #f)))
    (if (pair? cur)
      (values (:- (car cur) :fixnum) (:- (cdr cur) :fixnum))
      (values 0 0))))

(def (%lumi-dag-telemetry-delete! slab) => :void
  (concurrent-table-delete! +lumi-slab-dag-telemetry+ slab)
  (void))

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

;; Register device buffer `bid` into Metal `weight_res_sets[0]` once and capture
;; its exact 64-bit `MTLBuffer.gpuAddress` (`0` C/FFI edits!).
(def (%probe-dev-buf-gpu-addr! prog (tmp-buf : :fixnum) (tmp2 : :u32vector) (bid : :fixnum)) => :integer
  (if (fx< bid 0)
    0
    (let ((rc (gpu-prog-write-handle-gpu-addr! prog tmp-buf 0 (%h-dev bid))))
      (if (not (and (fixnum? rc) (fx= rc 0)))
        0
        (begin
          (gpu-prog-read-u32! prog tmp-buf 0 tmp2 2)
          (+ (u32vector-ref tmp2 0)
             (* (u32vector-ref tmp2 1) 4294967296)))))))

(def (%free-s32-bufs! prog v) => :void
  (when (s32vector? v)
    (let* ((sv (:- v :s32vector))
           (n  (s32vector-length sv)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let ((bid (s32vector-ref sv i)))
          (when (fx>= bid 0)
            (gpu-prog-free-buf! prog bid)
            (s32vector-set! sv i -1))))))
  (void))

;; Allocate per-layer `MTLBuffer` array (`storage_kind = 2` shared unzeroed) + register 64-bit `gpuAddress`.
;; Returns `(values ok? gbufs ubufs dbufs gbases ubases dbases total-bytes)`.
(def (%alloc-layer-slabs!
       prog (tbuf : :fixnum) (tmp2 : :u32vector)
       (nl : :fixnum) (split-gu? : :boolean)
       (cap-fn : :procedure) (gstrs : :vector) (ustrs : :vector) (dstrs : :vector))
  (let* ((gbufs  (make-s32vector nl -1))
         (ubufs  (make-s32vector (if split-gu? nl 0) -1))
         (dbufs  (make-s32vector nl -1))
         (gbases (make-vector nl 0))
         (ubases (make-vector (if split-gu? nl 0) 0))
         (dbases (make-vector nl 0))
         (tot-b  0)
         (ok?    #t))
    (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
      (let* ((lc (fxmax 0 (:- (cap-fn l) :fixnum)))
             (gs (vector-ref gstrs l))
             (us (if split-gu? (vector-ref ustrs l) 0))
             (ds (vector-ref dstrs l)))
        (when (fx> lc 0)
          (let* ((gb-sz (* lc gs))
                 (ub-sz (if split-gu? (* lc us) 0))
                 (db-sz (* lc ds))
                 (sz-ok? (and (> gb-sz 0) (<= gb-sz #xFFFFFFFF)
                              (> db-sz 0) (<= db-sz #xFFFFFFFF)
                              (or (not split-gu?) (and (> ub-sz 0) (<= ub-sz #xFFFFFFFF))))))
            (if (not sz-ok?)
              (set! ok? #f)
              (let* ((gb (gpu-prog-alloc-raw-buf! prog gb-sz 2))
                     (ub (if (and split-gu? (fx>= gb 0)) (gpu-prog-alloc-raw-buf! prog ub-sz 2) 0))
                     (db (if (and (fx>= gb 0) (or (not split-gu?) (fx>= ub 0)))
                           (gpu-prog-alloc-raw-buf! prog db-sz 2)
                           -1)))
                (if (or (fx< gb 0) (fx< db 0) (and split-gu? (fx< ub 0)))
                  (begin
                    (when (fx>= gb 0) (gpu-prog-free-buf! prog gb))
                    (when (and split-gu? (fx>= ub 0)) (gpu-prog-free-buf! prog ub))
                    (when (fx>= db 0) (gpu-prog-free-buf! prog db))
                    (set! ok? #f))
                  (let ((ga (%probe-dev-buf-gpu-addr! prog tbuf tmp2 gb))
                        (ua (if split-gu? (%probe-dev-buf-gpu-addr! prog tbuf tmp2 ub) 1))
                        (da (%probe-dev-buf-gpu-addr! prog tbuf tmp2 db)))
                    (s32vector-set! gbufs l gb)
                    (when split-gu? (s32vector-set! ubufs l ub))
                    (s32vector-set! dbufs l db)
                    (if (or (<= ga 0) (<= da 0) (and split-gu? (<= ua 0)))
                      (set! ok? #f)
                      (begin
                        (vector-set! gbases l ga)
                        (when split-gu? (vector-set! ubases l ua))
                        (vector-set! dbases l da)
                        (set! tot-b (+ tot-b gb-sz ub-sz db-sz))))))))))))
    (unless ok?
      (%free-s32-bufs! prog gbufs)
      (when split-gu? (%free-s32-bufs! prog ubufs))
      (%free-s32-bufs! prog dbufs))
    (values ok? gbufs ubufs dbufs gbases ubases dbases tot-b)))

(def (%q2-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%q2-src-stride-matches? (qt : :fixnum) (row-dim : :fixnum) (nblks : :fixnum) (stride : :integer)) => :boolean
  (case qt
    ((2)  (= (* nblks 18) stride))
    ((6)  (= (* nblks 22) stride))
    ((8)  (= (* nblks 34) stride))
    ((12) (and (fx= (fxand row-dim 255) 0)
               (fx= (fxand nblks 7) 0)
               (= (* (quotient nblks 8) 144) stride)))
    ((14) (and (fx= (fxand row-dim 255) 0)
               (fx= (fxand nblks 7) 0)
               (= (* (quotient nblks 8) 210) stride)))
    (else #f)))
