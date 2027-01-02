;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Stage-Batched Concurrent GDN Recurrent Replay Planner &
;;; Adaptive Dyadic Scratch Allocator (`runtime/wavefront/device-program-recur-replay.ss`).
;;;
;;; Modularized from `runtime/wavefront/device-program-waves.ss` with 100%
;;; export parity and zero struct ABI changes.

(import (only-in :clan/poo/object .@ .has?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b!
                 pack-gpu-barrier-256b!
                 tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 active-execution-platform
                 platform-max-parallel-holes)
        "device-program.ss")

(export
  recur-replay-kernel-kind
  recur-replay-stage4-concurrent-admissible?
  recur-replay-adaptive-scratch-width
  %ensure-recur-replay-y-scratch!
  %emit-gdn-stage-batched-replay!)

(def (%write-compute-rec! tape idx kind pso gx gy gz bx by bz bufs imms)
  (pack-gpu-dispatch-256b! tape idx kind pso gx gy gz bx by bz bufs imms))

;; Pure Lean-bound GDN recurrent replay kernel selector.
(def (recur-replay-kernel-kind (n-acc : :fixnum) (dk : :fixnum)
                               (has-b1? : :boolean) (has-narrow? : :boolean)) => :symbol
  (cond
    ((and (fx= n-acc 1) (fx= dk 128) has-b1?) 'b1)
    ((and (fx>= n-acc 2) (fx<= n-acc 16) (fx= dk 128) has-narrow?) 'narrow-b)
    (else 'wide-b)))

;; Pure Lean-bound Stage-4 concurrent GDN replay gate.
(def (recur-replay-stage4-concurrent-admissible?
       (n-gdn : :fixnum) (n-acc : :fixnum) (max-scratch-b : :fixnum)
       (has-scratch-buf? : :boolean)) => :boolean
  (and has-scratch-buf? (fx> n-gdn 0) (fx>= n-acc 1) (fx<= n-acc max-scratch-b)))

;; Demand-driven adaptive dyadic recurrent scratch-width planner (zero hardcoded width).
(def (%next-pow2-fixnum (x : :fixnum)) => :fixnum
  (let lp ((p 1)) (if (fx>= p x) p (lp (fxarithmetic-shift-left p 1)))))

(def (recur-replay-adaptive-scratch-width
       (cur-width : :fixnum) (n-acc : :fixnum) (plat-cap : :fixnum)
       (n-gdn : :fixnum) (row-bytes : :fixnum) (byte-budget : :fixnum)) => :fixnum
  (if (or (fx<= n-acc 0) (fx<= plat-cap 0) (fx<= n-gdn 0)
          (fx<= row-bytes 0) (fx<= byte-budget 0))
    0
    (let* ((per-step (* n-gdn row-bytes))
           (mem-cap  (quotient byte-budget per-step))
           (eff-cap  (fxmin plat-cap mem-cap)))
      (cond
        ((fx> n-acc eff-cap) 0)
        ((and (fx>= cur-width n-acc) (fx<= cur-width eff-cap)) cur-width)
        (else (fxmin eff-cap (%next-pow2-fixnum n-acc)))))))

(def (%platform-recur-scratch-budget-bytes) => :fixnum
  (let ((plat (active-execution-platform)))
    (cond
      ((and plat (.has? plat recur-scratch-budget-bytes))
       (let ((v (.@ plat recur-scratch-budget-bytes)))
         (if (fixnum? v) (fxmax 0 v) 4194304)))
      ((and plat (.@ plat unified-memory?))
       4194304)
      (else
       16777216))))

;; Demand-driven dyadic allocator for disjoint per-layer recurrent `y_out` scratch
;; stored in `recur-tape-cache` under `'recur-y-scratch` as `#(handle y-str width bid)`.
(def (%ensure-recur-replay-y-scratch! prog gdn-rec-ops (n-acc : :fixnum))
  (let* ((cache (gpu-program-recur-tape-cache prog))
         (hit   (hash-get cache 'recur-y-scratch))
         (n-gdn (length gdn-rec-ops)))
    (if (or (fx<= n-gdn 0) (fx<= n-acc 0))
      #f
      (let* ((cur-b   (if (vector? hit) (vector-ref hit 2) 0))
             (old-bid (if (and (vector? hit) (>= (vector-length hit) 4)) (vector-ref hit 3) -1))
             (max-row (let lp ((xs gdn-rec-ops) (m 0))
                        (if (null? xs) m
                          (let* ((op (cdar xs))
                                 (rb (* (u32vector-ref op 26) (u32vector-ref op 27) 4)))
                            (lp (cdr xs) (max m rb))))))
             (plat    (active-execution-platform))
             (p-cap   (platform-max-parallel-holes #t plat))
             (budget  (%platform-recur-scratch-budget-bytes))
             (tgt-b   (recur-replay-adaptive-scratch-width cur-b n-acc p-cap n-gdn max-row budget)))
        (cond
          ((fx<= tgt-b 0) #f)
          ((and (vector? hit) (fx= tgt-b cur-b)) hit)
          (else
           (let* ((y-str (* max-row tgt-b))
                  (tot   (* n-gdn y-str))
                  (bid   (if (> tot 0)
                           (with-catch (lambda (_e) -1) (lambda () (gpu-prog-alloc-raw-buf! prog tot 1)))
                           -1)))
             (if (< bid 0)
               #f
               (begin
                 (when (>= old-bid 0)
                   (gpu-prog-drain-pending-commit! prog)
                   (hash-clear! cache)
                   (gpu-prog-free-buf! prog old-bid))
                 (let ((v (vector (bitwise-ior +dev-buf-device+ bid) y-str tgt-b bid)))
                   (hash-put! cache 'recur-y-scratch v)
                   v))))))))))

;; Stage-batched concurrent GDN replay emitter (Stages 1..4).
(def (%emit-gdn-stage-batched-replay!
       tape nd0 gdn-conv-ops gdn-l2-ops gdn-rec-ops
       gdn-qkv gdn-ba plan-b n-acc cmp?
       p-cmp p-conv p-l2 p-b1 p-narrow p-wide hw (y-scratch #f))
  (let ((nd nd0)
        (n-gdn (length gdn-rec-ops)))
    (when (and cmp? (>= p-cmp 0) (or (pair? gdn-conv-ops) (pair? gdn-rec-ops)))
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr)) (sf (quotient (u32vector-ref op 37) 4)))
            (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp sf 1 1 256 1 1
              `((0 ,(vector-ref gdn-qkv gi)) (1 ,plan-b)) `((2 ,sf)))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-conv-ops)
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr)) (ba-f (* 2 (u32vector-ref op 26))))
            (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp ba-f 1 1 64 1 1
              `((0 ,(vector-ref gdn-ba gi)) (1 ,plan-b)) `((2 ,ba-f)))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-rec-ops)
      (pack-gpu-barrier-256b! tape nd)
      (set! nd (+ nd 1)))
    (when (and (pair? gdn-conv-ops) (>= p-conv 0))
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr))
                 (nch (u32vector-ref op 25)) (sf (quotient (u32vector-ref op 37) 4)))
            (%write-compute-rec! tape nd +dev-disp-threads+ p-conv nch 1 1 256 1 1
              `((0 ,(vector-ref gdn-qkv gi)) (1 ,(u32vector-ref op 2)) (2 ,(hw (u32vector-ref op 9))) (6 ,plan-b))
              `((3 ,nch) (4 ,sf) (5 ,n-acc) (7 0)))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-conv-ops)
      (pack-gpu-barrier-256b! tape nd)
      (set! nd (+ nd 1)))
    (when (and (pair? gdn-l2-ops) (>= p-l2 0))
      (for-each
        (lambda (pr)
          (let ((gi (car pr)) (op (cdr pr)))
            (%write-compute-rec! tape nd +dev-disp-tg+ p-l2 (* 2 (u32vector-ref op 25)) n-acc 1 128 1 1
              `((0 ,(vector-ref gdn-qkv gi)))
              `((1 ,(u32vector-ref op 25)) (2 ,(u32vector-ref op 26)) (3 ,(quotient (u32vector-ref op 37) 4)) (4 ,(u32vector-ref op 33))))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-l2-ops)
      (pack-gpu-barrier-256b! tape nd)
      (set! nd (+ nd 1)))
    (let* ((y-ok?   (and (vector? y-scratch)
                         (recur-replay-stage4-concurrent-admissible?
                           n-gdn n-acc (vector-ref y-scratch 2) #t)))
           (y-hand  (if y-ok? (vector-ref y-scratch 0) 0))
           (y-str   (if y-ok? (vector-ref y-scratch 1) 0)))
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr))
                 (nk (u32vector-ref op 25)) (nv (u32vector-ref op 26)) (dk (u32vector-ref op 27))
                 (ga (u32vector-ref op 28)) (f0 (u32vector-ref op 33))
                 (kind (recur-replay-kernel-kind n-acc dk (>= p-b1 0) (>= p-narrow 0)))
                 (y-arg (if y-ok? `(6 ,y-hand ,(* gi y-str)) `(6 ,(u32vector-ref op 4))))
                 (base-bufs `((0 ,(vector-ref gdn-qkv gi)) (1 ,(vector-ref gdn-ba gi))
                              (2 ,(hw (u32vector-ref op 9))) (3 ,(hw (u32vector-ref op 10)))
                              (4 ,(hw (u32vector-ref op 11))) (5 ,(u32vector-ref op 3)) ,y-arg)))
            (case kind
              ((b1)
               (%write-compute-rec! tape nd +dev-disp-tg+ p-b1 nv 1 1 512 1 1
                 base-bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,ga) (11 ,f0)))
               (when y-ok? (tape-record-set-concurrent! tape nd #t))
               (set! nd (+ nd 1)))
              ((narrow-b)
               (%write-compute-rec! tape nd +dev-disp-tg+ p-narrow nv 1 1 512 1 1
                 base-bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,n-acc) (11 ,ga) (12 ,f0)))
               (when y-ok? (tape-record-set-concurrent! tape nd #t))
               (set! nd (+ nd 1)))
              (else
               (when (>= p-wide 0)
                 (%write-compute-rec! tape nd +dev-disp-tg+ p-wide nv (if (= dk 128) 2 1) 1 (if (= dk 128) 512 128) 1 1
                   (append base-bufs `((13 ,plan-b)))
                   `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,n-acc) (11 ,ga) (12 ,f0)))
                 (when y-ok? (tape-record-set-concurrent! tape nd #t))
                 (set! nd (+ nd 1)))))))
        gdn-rec-ops))
    nd))
