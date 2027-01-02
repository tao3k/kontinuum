;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Non-Struct Primitives for Concurrent GPU Dispatch-Tape Scheduling
;;; (`std/algorithms/concurrent-tape-dag-ops.ss`).
;;; Split from `concurrent-tape-dag.ss` under Vyzo `26.02` modularization while
;;; keeping `dag-access` and `dag-node` strictly in-place inside
;;; `concurrent-tape-dag.ss` for 100% `.o1` struct ABI parity.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gpu-dispatch-record-bytes+
                 +gpu-flag-concurrent+
                 u8-ref-u32-le
                 pack-gpu-barrier-256b!))

(export
  dag-region-overlap?
  dag-mutable-device-handle?
  dag-remap-patch-byte-offset
  dag-remap-patch-u32vector
  dag-remap-patch-vector
  dag-remap-batch-quads
  %record-is-compute?
  %record-wants-concurrent-flag?
  dag-concurrent-profitable?
  dag-tape-concurrent?
  dag-fuse-concurrent-tapes-with-barrier!
  dag-fuse-adaptive-tapes!
  dual-norm-merge-fusion-admissible?)

(def (dag-region-overlap? (r1 : :t) (r2 : :t)) => :boolean
  (or (eq? r1 'all) (eq? r2 'all) (eq? r1 r2)))

;; Mutable device buffer iff high 4-bit tag == 0 (not weight `0x10000000`)
;; and handle != dummy sentinel (`0x0FFFFFFF`).
(def (dag-mutable-device-handle? (h : :fixnum)) => :boolean
  (and (fx>= h 0)
       (fx= (fxand h #xF0000000) 0)
       (not (fx= h #x0FFFFFFF))))

(def (dag-remap-patch-byte-offset (out-idx : :s32vector) (old-byte-off : :fixnum)) => :fixnum
  (let* ((old-rec (fxarithmetic-shift-right old-byte-off 8))
         (field   (fxand old-byte-off 255))
         (new-rec (if (and (fx>= old-rec 0) (fx< old-rec (s32vector-length out-idx)))
                    (s32vector-ref out-idx old-rec)
                    old-rec)))
    (fxior (fxarithmetic-shift-left new-rec 8) field)))

(def (dag-remap-patch-u32vector (out-idx : :s32vector) (offs : :u32vector)) => :u32vector
  (let* ((m   (u32vector-length offs))
         (res (make-u32vector m 0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k m) res)
      (u32vector-set! res k (dag-remap-patch-byte-offset out-idx (u32vector-ref offs k))))))

(def (dag-remap-patch-vector (out-idx : :s32vector) (offs : :vector)) => :vector
  (let* ((m   (vector-length offs))
         (res (make-vector m 0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k m) res)
      (vector-set! res k (dag-remap-patch-byte-offset out-idx (:- (vector-ref offs k) :fixnum))))))

;; Bijectively remap stride-4 packed `compiled-tape-template` batch-patch quads
;; `[byte-off kind arg1 arg2 ...]`, preserving `kind`/`arg1`/`arg2` verbatim.
(def (dag-remap-batch-quads (out-idx : :s32vector) (bt-quads : :u32vector)) => :u32vector
  (let* ((qlen (u32vector-length bt-quads))
         (res  (make-u32vector qlen 0)))
    (do ((j 0 (fx+ j 4))) ((fx>= j qlen) res)
      (u32vector-set! res j         (dag-remap-patch-byte-offset out-idx (u32vector-ref bt-quads j)))
      (u32vector-set! res (fx+ j 1) (u32vector-ref bt-quads (fx+ j 1)))
      (u32vector-set! res (fx+ j 2) (u32vector-ref bt-quads (fx+ j 2)))
      (u32vector-set! res (fx+ j 3) (u32vector-ref bt-quads (fx+ j 3))))))

(def (%record-is-compute? (tape : :u8vector) (rec-idx : :fixnum)) => :boolean
  (let ((k (u8-ref-u32-le tape (fxarithmetic-shift-left rec-idx 8))))
    (or (fx= k 0) (fx= k 1) (fx= k 2))))

(def (%record-wants-concurrent-flag? (tape : :u8vector) (rec-idx : :fixnum)) => :boolean
  (let ((k (u8-ref-u32-le tape (fxarithmetic-shift-left rec-idx 8))))
    (or (fx= k 0) (fx= k 1) (fx= k 2) (fx= k 5))))

;; Profitability law for concurrent vs serial GPU encoders: rejects serial chains
;; where `saved == 0`.
(def (dag-concurrent-profitable?
       (n-cmp : :fixnum) (n-bars : :fixnum) (min-saved-pct : :fixnum := 10)) => :boolean
  (let* ((serial-bars (fxmax 0 (fx- n-cmp 1)))
         (saved       (fxmax 0 (fx- serial-bars n-bars))))
    (and (fx>= n-cmp 2)
         (fx>= saved 1)
         (>= (* saved 100) (* n-cmp (fxmax 0 min-saved-pct))))))

;; Inspect whether any compute record in `tape[0..nd)` has `+gpu-flag-concurrent+` set.
(def (dag-tape-concurrent? (tape : :u8vector) (nd : :fixnum)) => :boolean
  (let lp ((i 0))
    (if (fx>= i nd)
      #f
      (if (and (%record-is-compute? tape i)
               (not (fx= (fxand (##u8vector-ref tape (fx+ (fxarithmetic-shift-left i 8) 42))
                                +gpu-flag-concurrent+)
                         0)))
        #t
        (lp (fx+ i 1))))))

;; Fuse two compiled concurrent tapes with one explicit `+gpu-disp-barrier+` record between them.
(def (dag-fuse-concurrent-tapes-with-barrier!
       (dst-tape : :u8vector)
       (a-tape : :u8vector) (a-nd : :fixnum)
       (b-tape : :u8vector) (b-nd : :fixnum)) => :fixnum
  (let* ((tot   (fx+ a-nd 1 b-nd))
         (cap-d (fxquotient (u8vector-length dst-tape) +gpu-dispatch-record-bytes+)))
    (if (or (fx< a-nd 0) (fx< b-nd 0) (fx> tot cap-d))
      -1
      (begin
        (when (fx> a-nd 0)
          (subu8vector-move! a-tape 0 (fx* a-nd +gpu-dispatch-record-bytes+) dst-tape 0))
        (pack-gpu-barrier-256b! dst-tape a-nd)
        (when (fx> b-nd 0)
          (subu8vector-move! b-tape 0 (fx* b-nd +gpu-dispatch-record-bytes+)
                             dst-tape (fx* (fx+ a-nd 1) +gpu-dispatch-record-bytes+)))
        tot))))

;; Fuse two compiled tapes with an explicit barrier strictly iff BOTH run concurrently.
(def (dag-fuse-adaptive-tapes!
       (dst-tape : :u8vector)
       (a-tape : :u8vector) (a-nd : :fixnum) (a-conc? : :boolean)
       (b-tape : :u8vector) (b-nd : :fixnum) (b-conc? : :boolean)) => :fixnum
  (if (and a-conc? b-conc?)
    (dag-fuse-concurrent-tapes-with-barrier! dst-tape a-tape a-nd b-tape b-nd)
    (let* ((tot   (fx+ a-nd b-nd))
           (cap-d (fxquotient (u8vector-length dst-tape) +gpu-dispatch-record-bytes+)))
      (if (or (fx< a-nd 0) (fx< b-nd 0) (fx> tot cap-d))
        -1
        (begin
          (when (fx> a-nd 0)
            (subu8vector-move! a-tape 0 (fx* a-nd +gpu-dispatch-record-bytes+) dst-tape 0))
          (when (fx> b-nd 0)
            (subu8vector-move! b-tape 0 (fx* b-nd +gpu-dispatch-record-bytes+)
                               dst-tape (fx* a-nd +gpu-dispatch-record-bytes+)))
          tot)))))

;; Fused Dual-Norm + Merge-Norm-Scale Peephole Admissibility.
(def (dual-norm-merge-fusion-admissible?
       (yd-norm-ref-count : :fixnum) (ym-norm-ref-count : :fixnum)
       (yd-norm-buf : :fixnum) (ym-norm-buf : :fixnum) (x-buf : :fixnum)
       (eps1-eq-eps2? : :boolean) (eps2-eq-eps-post? : :boolean)) => :boolean
  (and (fx= yd-norm-ref-count 1)
       (fx= ym-norm-ref-count 1)
       (not (fx= yd-norm-buf ym-norm-buf))
       (not (fx= yd-norm-buf x-buf))
       (not (fx= ym-norm-buf x-buf))
       eps1-eq-eps2?
       eps2-eq-eps-post?))
