;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Persistent Megakernel VM Multi-Op Subgraph Matcher & Liveness Analyzer
;;; (`runtime/wavefront/persistent-megakernel-matcher.ss`):
;;;   Pure-Scheme read-only pattern matchers for `B = 1` dense `Q4_0` subgraphs:
;;;     - `pvm-match-ffn-at`: 3-op (`RMSNORM -> GLU -> LINEAR(add=1)`) or 4-op
;;;       (`RMSNORM -> GLU -> LINEAR(add=0) -> RESIDUAL_ADD`) with conservative
;;;       dead-scratch proof for `y_down`.
;;;     - `pvm-match-qkv-at`: 4-op (`RMSNORM -> LINEAR_Q -> LINEAR_K -> LINEAR_V`).
;;;     - `pvm-match-cat2-at`: 4-op GDN pre-projection (`RMSNORM -> LINEAR_A ->
;;;       LINEAR_B -> PAIR_CONCAT(axis=2)`) with conservative dead-scratch proof
;;;       for both `tmp_a` and `tmp_b` (`DualOccupancyQ4GpuPvmSafety.lean`
;;;       Theorems 11-12 & `[RED-NEG 43]`).
;;;
;;; Strictly ZERO C/FFI, ZERO `make-mutex`, ZERO hardcoded hardware constants.

(import "device-program.ss")

(export
  +pvm-op-rmsnorm+
  +pvm-op-linear+
  +pvm-op-glu-linear+
  +pvm-op-residual-add+
  +pvm-op-pair-concat+
  +pvm-quant-q4-0+
  pvm-valid-buf?
  pvm-dim-valid?
  pvm-dim-valid-64?
  (struct-out pvm-ffn-match)
  (struct-out pvm-qkv-match)
  (struct-out pvm-cat2-match)
  (struct-out pvm-direct-qkv-match)
  (struct-out pvm-direct-cat2-match)
  pvm-scratch-buf-dead-after?
  pvm-match-ffn-at
  pvm-match-qkv-at
  pvm-match-cat2-at
  pvm-match-direct-qkv-at
  pvm-match-direct-cat2-at
  pvm-match-wide-rmsnorm-qkv-at
  pvm-match-wide-rmsnorm-qk-at)

(def +pvm-op-rmsnorm+      1)
(def +pvm-op-linear+       4)
(def +pvm-op-glu-linear+   5)
(def +pvm-op-residual-add+ 21)
(def +pvm-op-pair-concat+  22)
(def +pvm-quant-q4-0+      2)

(def (pvm-valid-buf? id) => :boolean
  (and (fixnum? id) (fx>= id 0) (fx< id #x0FFFFFFF)))

(def (pvm-dim-valid? n) => :boolean
  (and (fx> n 0) (fx= (fxand n 31) 0)))

(def (pvm-dim-valid-64? n) => :boolean
  (and (fx> n 0) (fx= (fxand n 63) 0)))

(defstruct pvm-ffn-match
  ((ops-consumed : :fixnum)
   (x-in         : :fixnum)
   (x-norm       : :fixnum)
   (h-mid        : :fixnum)
   (w-norm       : :fixnum)
   (has-wn       : :fixnum)
   (w-gate       : :fixnum)
   (w-up         : :fixnum)
   (w-down       : :fixnum)
   (H            : :fixnum)
   (F            : :fixnum)
   (act-kind     : :fixnum)
   (eps-bits     : :fixnum)
   (scale-bits   : :fixnum)
   (is-res4      : :fixnum)
   (y-down-buf   : :fixnum))
  final: #t)

(defstruct pvm-qkv-match
  ((x-in       : :fixnum)
   (x-norm     : :fixnum)
   (w-norm     : :fixnum)
   (has-wn     : :fixnum)
   (w-q        : :fixnum)
   (w-k        : :fixnum)
   (w-v        : :fixnum)
   (out-q      : :fixnum)
   (out-k      : :fixnum)
   (out-v      : :fixnum)
   (H          : :fixnum)
   (Nq         : :fixnum)
   (Nk         : :fixnum)
   (Nv         : :fixnum)
   (eps-bits   : :fixnum)
   (add-q      : :fixnum)
   (add-k      : :fixnum)
   (add-v      : :fixnum))
  final: #t)

(defstruct pvm-cat2-match
  ((x-in       : :fixnum)
   (x-norm     : :fixnum)
   (w-norm     : :fixnum)
   (has-wn     : :fixnum)
   (w-a        : :fixnum)
   (w-b        : :fixnum)
   (out-cat    : :fixnum)
   (H          : :fixnum)
   (N0         : :fixnum)
   (N1         : :fixnum)
   (eps-bits   : :fixnum))
  final: #t)

(defstruct pvm-direct-qkv-match
  ((x-buf    : :fixnum)
   (w-q      : :fixnum)
   (w-k      : :fixnum)
   (w-v      : :fixnum)
   (out-q    : :fixnum)
   (out-k    : :fixnum)
   (out-v    : :fixnum)
   (K        : :fixnum)
   (Nq       : :fixnum)
   (Nk       : :fixnum)
   (Nv       : :fixnum)
   (add-q    : :fixnum)
   (add-k    : :fixnum)
   (add-v    : :fixnum))
  final: #t)

(defstruct pvm-direct-cat2-match
  ((x-buf    : :fixnum)
   (w-a      : :fixnum)
   (w-b      : :fixnum)
   (out-cat  : :fixnum)
   (K        : :fixnum)
   (N0       : :fixnum)
   (N1       : :fixnum))
  final: #t)

;; Conservative liveness check: returns `#t` iff scratch buffer `bid` is NOT read
;; by any op in `[start-idx .. nops)` before being overwritten (or never referenced).
(def (pvm-scratch-buf-dead-after? read-op-fn (bid : :fixnum)
                                  (start-idx : :fixnum) (nops : :fixnum)) => :boolean
  (let lp ((j start-idx))
    (if (fx>= j nops)
      #t
      (let* ((op (read-op-fn j))
             (k  (u32vector-ref op 0))
             (b0 (u32vector-ref op 1)) (b1 (u32vector-ref op 2))
             (b2 (u32vector-ref op 3)) (b3 (u32vector-ref op 4))
             (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6)))
        (cond
          ((or (fx= b0 bid) (fx= b2 bid) (fx= b3 bid) (fx= b4 bid) (fx= b5 bid)) #f)
          ((fx= b1 bid)
           (cond
             ((or (fx= k +pvm-op-rmsnorm+) (fx= k +pvm-op-glu-linear+)) #t)
             ((and (fx= k +pvm-op-linear+) (fx= (u32vector-ref op 27) 0)) #t)
             (else #f)))
          (else (lp (fx+ j 1))))))))

;; Pattern match a single 3-op or 4-op `Q4_0` FFN subgraph starting at `idx`.
(def (pvm-match-ffn-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 3)
    #f
    (let* ((o0 (read-op-fn idx))
           (o1 (read-op-fn (fx+ idx 1)))
           (o2 (read-op-fn (fx+ idx 2))))
      (if (not (and (fx= (u32vector-ref o0 0) +pvm-op-rmsnorm+)
                    (fx= (u32vector-ref o1 0) +pvm-op-glu-linear+)
                    (fx= (u32vector-ref o2 0) +pvm-op-linear+)))
        #f
        (let* ((x-in   (u32vector-ref o0 1))
               (x-norm (u32vector-ref o0 2))
               (w-norm (u32vector-ref o0 9))
               (has-wn (if (pvm-valid-buf? w-norm) 1 0))
               (H0     (u32vector-ref o0 25))
               (eps0   (u32vector-ref o0 33))
               (g-in   (u32vector-ref o1 1))
               (h-mid  (u32vector-ref o1 2))
               (w-gate (u32vector-ref o1 9))
               (w-up   (u32vector-ref o1 10))
               (t-gate (u32vector-ref o1 17))
               (t-up   (u32vector-ref o1 18))
               (F1     (u32vector-ref o1 25))
               (H1     (u32vector-ref o1 26))
               (act1   (u32vector-ref o1 27))
               (d-in   (u32vector-ref o2 1))
               (y-down (u32vector-ref o2 2))
               (w-down (u32vector-ref o2 9))
               (t-down (u32vector-ref o2 17))
               (H2     (u32vector-ref o2 25))
               (F2     (u32vector-ref o2 26))
               (add-y  (u32vector-ref o2 27))
               (mult2  (u32vector-ref o2 28))
               (base-ok?
                 (and (pvm-valid-buf? x-in) (pvm-valid-buf? x-norm) (pvm-valid-buf? h-mid)
                      (pvm-valid-buf? w-gate) (pvm-valid-buf? w-up) (pvm-valid-buf? w-down)
                      (not (fx= x-in x-norm)) (not (fx= x-in h-mid)) (not (fx= x-norm h-mid))
                      (fx= g-in x-norm) (fx= d-in h-mid)
                      (pvm-dim-valid? H0) (fx= H1 H0) (fx= H2 H0)
                      (pvm-dim-valid? F1) (fx= F2 F1)
                      (fx= t-gate +pvm-quant-q4-0+)
                      (or (fx= t-up 0) (fx= t-up +pvm-quant-q4-0+))
                      (fx= t-down +pvm-quant-q4-0+)
                      (or (fx= mult2 0) (fx= mult2 1)))))
          (if (not base-ok?)
            #f
            (cond
              ((and (fx= add-y 1) (fx= y-down x-in))
               (make-pvm-ffn-match
                 3 x-in x-norm h-mid (if (fx= has-wn 1) w-norm 0) has-wn
                 w-gate w-up w-down H0 F1 act1 eps0 #x3F800000 0 y-down))
              ((and (fx= add-y 0) (fx>= (fx- op-end idx) 4)
                    (not (fx= y-down x-in)) (not (fx= y-down h-mid)))
               (let ((o3 (read-op-fn (fx+ idx 3))))
                 (if (and (fx= (u32vector-ref o3 0) +pvm-op-residual-add+)
                          (fx= (u32vector-ref o3 1) x-in)
                          (fx= (u32vector-ref o3 2) y-down)
                          (fx= (u32vector-ref o3 25) H0)
                          (pvm-scratch-buf-dead-after? read-op-fn y-down (fx+ idx 4) op-end))
                   (make-pvm-ffn-match
                     4 x-in x-norm h-mid (if (fx= has-wn 1) w-norm 0) has-wn
                     w-gate w-up w-down H0 F1 act1 eps0 (u32vector-ref o3 33) 1 y-down)
                   #f)))
              (else #f))))))))

;; Pattern match a 4-op `RMSNORM -> LINEAR_Q -> LINEAR_K -> LINEAR_V` (`Q4_0`) subgraph.
(def (pvm-match-qkv-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 4)
    #f
    (let* ((o0 (read-op-fn idx))
           (o1 (read-op-fn (fx+ idx 1)))
           (o2 (read-op-fn (fx+ idx 2)))
           (o3 (read-op-fn (fx+ idx 3))))
      (if (not (and (fx= (u32vector-ref o0 0) +pvm-op-rmsnorm+)
                    (fx= (u32vector-ref o1 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o2 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o3 0) +pvm-op-linear+)))
        #f
        (let* ((x-in   (u32vector-ref o0 1))
               (x-norm (u32vector-ref o0 2))
               (w-norm (u32vector-ref o0 9))
               (has-wn (if (pvm-valid-buf? w-norm) 1 0))
               (H0     (u32vector-ref o0 25))
               (eps0   (u32vector-ref o0 33))
               (wq (u32vector-ref o1 9))  (wk (u32vector-ref o2 9))  (wv (u32vector-ref o3 9))
               (tq (u32vector-ref o1 17)) (tk (u32vector-ref o2 17)) (tv (u32vector-ref o3 17))
               (oq (u32vector-ref o1 2))  (ok (u32vector-ref o2 2))  (ov (u32vector-ref o3 2))
               (nq (u32vector-ref o1 25)) (nk (u32vector-ref o2 25)) (nv (u32vector-ref o3 25))
               (kq (u32vector-ref o1 26)) (kk (u32vector-ref o2 26)) (kv (u32vector-ref o3 26))
               (aq (u32vector-ref o1 27)) (ak (u32vector-ref o2 27)) (av (u32vector-ref o3 27))
               (mq (u32vector-ref o1 28)) (mk (u32vector-ref o2 28)) (mv (u32vector-ref o3 28)))
          (if (and (pvm-valid-buf? x-in) (pvm-valid-buf? x-norm)
                   (pvm-valid-buf? wq) (pvm-valid-buf? wk) (pvm-valid-buf? wv)
                   (pvm-valid-buf? oq) (pvm-valid-buf? ok) (pvm-valid-buf? ov)
                   (not (fx= x-in x-norm))
                   (not (fx= oq x-norm)) (not (fx= ok x-norm)) (not (fx= ov x-norm))
                   (not (fx= oq ok)) (not (fx= oq ov)) (not (fx= ok ov))
                   (fx= (u32vector-ref o1 1) x-norm)
                   (fx= (u32vector-ref o2 1) x-norm)
                   (fx= (u32vector-ref o3 1) x-norm)
                   (pvm-dim-valid? H0) (fx= kq H0) (fx= kk H0) (fx= kv H0)
                   (fx> nq 0) (fx> nk 0) (fx> nv 0)
                   (fx= tq +pvm-quant-q4-0+)
                   (fx= tk +pvm-quant-q4-0+)
                   (fx= tv +pvm-quant-q4-0+)
                   (or (fx= mq 0) (fx= mq 1))
                   (or (fx= mk 0) (fx= mk 1))
                   (or (fx= mv 0) (fx= mv 1)))
            (make-pvm-qkv-match
              x-in x-norm (if (fx= has-wn 1) w-norm 0) has-wn
              wq wk wv oq ok ov H0 nq nk nv eps0 aq ak av)
            #f))))))

;; Pattern match a 4-op GDN pre-projection subgraph:
;; `RMSNORM -> LINEAR_A(Q4_0, add=0) -> LINEAR_B(Q4_0, add=0) -> PAIR_CONCAT(axis=2)`
;; with strict dead-scratch proof on both `tmp_a` and `tmp_b` (`[RED-NEG 43]`).
(def (pvm-match-cat2-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 4)
    #f
    (let* ((o0 (read-op-fn idx))
           (o1 (read-op-fn (fx+ idx 1)))
           (o2 (read-op-fn (fx+ idx 2)))
           (o3 (read-op-fn (fx+ idx 3))))
      (if (not (and (fx= (u32vector-ref o0 0) +pvm-op-rmsnorm+)
                    (fx= (u32vector-ref o1 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o2 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o3 0) +pvm-op-pair-concat+)))
        #f
        (let* ((x-in    (u32vector-ref o0 1))
               (x-norm  (u32vector-ref o0 2))
               (w-norm  (u32vector-ref o0 9))
               (has-wn  (if (pvm-valid-buf? w-norm) 1 0))
               (H0      (u32vector-ref o0 25))
               (eps0    (u32vector-ref o0 33))
               (wa      (u32vector-ref o1 9))  (wb  (u32vector-ref o2 9))
               (ta      (u32vector-ref o1 17)) (tb  (u32vector-ref o2 17))
               (tmp-a   (u32vector-ref o1 2))  (tmp-b (u32vector-ref o2 2))
               (n0      (u32vector-ref o1 25)) (n1  (u32vector-ref o2 25))
               (ka      (u32vector-ref o1 26)) (kb  (u32vector-ref o2 26))
               (aa      (u32vector-ref o1 27)) (ab  (u32vector-ref o2 27))
               (ma      (u32vector-ref o1 28)) (mb  (u32vector-ref o2 28))
               (out-cat (u32vector-ref o3 3)))
          (if (and (pvm-valid-buf? x-in) (pvm-valid-buf? x-norm)
                   (pvm-valid-buf? wa) (pvm-valid-buf? wb)
                   (pvm-valid-buf? tmp-a) (pvm-valid-buf? tmp-b) (pvm-valid-buf? out-cat)
                   (not (fx= x-in x-norm)) (not (fx= out-cat x-in)) (not (fx= out-cat x-norm))
                   (not (fx= tmp-a x-norm)) (not (fx= tmp-b x-norm)) (not (fx= tmp-a tmp-b))
                   (fx= (u32vector-ref o1 1) x-norm)
                   (fx= (u32vector-ref o2 1) x-norm)
                   (fx= (u32vector-ref o3 1) tmp-a)
                   (fx= (u32vector-ref o3 2) tmp-b)
                   (fx= (u32vector-ref o3 25) n0)
                   (fx= (u32vector-ref o3 26) n1)
                   (fx= (u32vector-ref o3 27) 2)
                   (pvm-dim-valid-64? H0) (fx= ka H0) (fx= kb H0)
                   (fx> n0 0) (fx> n1 0)
                   (fx= ta +pvm-quant-q4-0+) (fx= tb +pvm-quant-q4-0+)
                   (fx= aa 0) (fx= ab 0)
                   (or (fx= ma 0) (fx= ma 1)) (or (fx= mb 0) (fx= mb 1))
                   (pvm-scratch-buf-dead-after? read-op-fn tmp-a (fx+ idx 4) op-end)
                   (pvm-scratch-buf-dead-after? read-op-fn tmp-b (fx+ idx 4) op-end))
            (make-pvm-cat2-match
              x-in x-norm (if (fx= has-wn 1) w-norm 0) has-wn
              wa wb out-cat H0 n0 n1 eps0)
            #f))))))

;; Pattern match a 3-op barrier-free QKV fan-out starting at `idx`:
;; `LINEAR_Q(Q4_0) -> LINEAR_K(Q4_0) -> LINEAR_V(Q4_0)` sharing input `x-buf`
;; with strictly disjoint output buffers (`DirectGridProjectionAndMultiProfilePvmSafety.lean`
;; Theorem 7 & `[RED-NEG 67]`).
(def (pvm-match-direct-qkv-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 3)
    #f
    (let* ((o0 (read-op-fn idx))
           (o1 (read-op-fn (fx+ idx 1)))
           (o2 (read-op-fn (fx+ idx 2))))
      (if (not (and (fx= (u32vector-ref o0 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o1 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o2 0) +pvm-op-linear+)))
        #f
        (let* ((x0 (u32vector-ref o0 1))
               (wq (u32vector-ref o0 9))  (wk (u32vector-ref o1 9))  (wv (u32vector-ref o2 9))
               (tq (u32vector-ref o0 17)) (tk (u32vector-ref o1 17)) (tv (u32vector-ref o2 17))
               (oq (u32vector-ref o0 2))  (ok (u32vector-ref o1 2))  (ov (u32vector-ref o2 2))
               (nq (u32vector-ref o0 25)) (nk (u32vector-ref o1 25)) (nv (u32vector-ref o2 25))
               (kq (u32vector-ref o0 26)) (kk (u32vector-ref o1 26)) (kv (u32vector-ref o2 26))
               (aq (u32vector-ref o0 27)) (ak (u32vector-ref o1 27)) (av (u32vector-ref o2 27))
               (mq (u32vector-ref o0 28)) (mk (u32vector-ref o1 28)) (mv (u32vector-ref o2 28)))
          (if (and (pvm-valid-buf? x0)
                   (pvm-valid-buf? wq) (pvm-valid-buf? wk) (pvm-valid-buf? wv)
                   (pvm-valid-buf? oq) (pvm-valid-buf? ok) (pvm-valid-buf? ov)
                   (fx= (u32vector-ref o1 1) x0) (fx= (u32vector-ref o2 1) x0)
                   (not (fx= oq x0)) (not (fx= ok x0)) (not (fx= ov x0))
                   (not (fx= oq ok)) (not (fx= oq ov)) (not (fx= ok ov))
                   (pvm-dim-valid-64? kq) (fx= kk kq) (fx= kv kq)
                   (fx> nq 0) (fx> nk 0) (fx> nv 0)
                   (fx= tq +pvm-quant-q4-0+) (fx= tk +pvm-quant-q4-0+) (fx= tv +pvm-quant-q4-0+)
                   (or (fx= mq 0) (fx= mq 1)) (or (fx= mk 0) (fx= mk 1)) (or (fx= mv 0) (fx= mv 1)))
            (make-pvm-direct-qkv-match
              x0 wq wk wv oq ok ov kq nq nk nv aq ak av)
            #f))))))

;; Pattern match a 3-op barrier-free Cat2 fan-out starting at `idx`:
;; `LINEAR_A(Q4_0, add=0) -> LINEAR_B(Q4_0, add=0) -> PAIR_CONCAT(axis=2)`
;; with strict dead-scratch proof on both `tmp-a` and `tmp-b` (`[RED-NEG 68]`).
(def (pvm-match-direct-cat2-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 3)
    #f
    (let* ((o0 (read-op-fn idx))
           (o1 (read-op-fn (fx+ idx 1)))
           (o2 (read-op-fn (fx+ idx 2))))
      (if (not (and (fx= (u32vector-ref o0 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o1 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o2 0) +pvm-op-pair-concat+)))
        #f
        (let* ((x0      (u32vector-ref o0 1))
               (wa      (u32vector-ref o0 9))  (wb    (u32vector-ref o1 9))
               (ta      (u32vector-ref o0 17)) (tb    (u32vector-ref o1 17))
               (tmp-a   (u32vector-ref o0 2))  (tmp-b (u32vector-ref o1 2))
               (n0      (u32vector-ref o0 25)) (n1    (u32vector-ref o1 25))
               (ka      (u32vector-ref o0 26)) (kb    (u32vector-ref o1 26))
               (aa      (u32vector-ref o0 27)) (ab    (u32vector-ref o1 27))
               (ma      (u32vector-ref o0 28)) (mb    (u32vector-ref o1 28))
               (out-cat (u32vector-ref o2 3)))
          (if (and (pvm-valid-buf? x0)
                   (pvm-valid-buf? wa) (pvm-valid-buf? wb)
                   (pvm-valid-buf? tmp-a) (pvm-valid-buf? tmp-b) (pvm-valid-buf? out-cat)
                   (not (fx= out-cat x0)) (not (fx= tmp-a x0)) (not (fx= tmp-b x0))
                   (not (fx= tmp-a tmp-b))
                   (fx= (u32vector-ref o1 1) x0)
                   (fx= (u32vector-ref o2 1) tmp-a)
                   (fx= (u32vector-ref o2 2) tmp-b)
                   (fx= (u32vector-ref o2 25) n0)
                   (fx= (u32vector-ref o2 26) n1)
                   (fx= (u32vector-ref o2 27) 2)
                   (pvm-dim-valid-64? ka) (fx= kb ka)
                   (fx> n0 0) (fx> n1 0)
                   (fx= ta +pvm-quant-q4-0+) (fx= tb +pvm-quant-q4-0+)
                   (fx= aa 0) (fx= ab 0)
                   (or (fx= ma 0) (fx= ma 1)) (or (fx= mb 0) (fx= mb 1))
                   (pvm-scratch-buf-dead-after? read-op-fn tmp-a (fx+ idx 3) op-end)
                   (pvm-scratch-buf-dead-after? read-op-fn tmp-b (fx+ idx 3) op-end))
            (make-pvm-direct-cat2-match x0 wa wb out-cat ka n0 n1)
            #f))))))

;; Wide-wave (`B in [3..64]`) barrier-free `RMSNORM -> Q -> K -> V` matcher:
;; extends `pvm-match-qkv-at` with mandatory `has-wn == 1`, `H % 64 == 0`,
;; output-vs-`x-in` anti-aliasing, and conservative dead-scratch proof on `x-norm`
;; (`WideWaveFusedRmsNormQ4GpuSafety.lean` `ww_dead_scratch_sound` & `ww_qkv_anti_aliasing_eliminates_xin_race`).
(def (pvm-match-wide-rmsnorm-qkv-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (let ((mq (pvm-match-qkv-at read-op-fn idx op-end)))
    (and mq
         (using (m mq :- pvm-qkv-match)
           (and (fx= m.has-wn 1)
                (pvm-dim-valid-64? m.H)
                (not (fx= m.out-q m.x-in))
                (not (fx= m.out-k m.x-in))
                (not (fx= m.out-v m.x-in))
                (pvm-scratch-buf-dead-after? read-op-fn m.x-norm (fx+ idx 4) op-end)))
         mq)))

;; Wide-wave (`B in [3..64]`) barrier-free `RMSNORM -> Q -> K` (`has-v? = #f`,
;; `Nv = 0`) matcher for KV-shared Global layers (e.g. Gemma-4-26B):
;; grounded in `CrossOpSuperstageAndSparseSplitKSafety.lean`
;; `cs_dual_qk_nv_zero_v_branch_unreachable` & `[RED-NEG-CS-5]`.
(def (pvm-match-wide-rmsnorm-qk-at read-op-fn (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 3)
    #f
    (let* ((o0 (read-op-fn idx))
           (o1 (read-op-fn (fx+ idx 1)))
           (o2 (read-op-fn (fx+ idx 2))))
      (if (not (and (fx= (u32vector-ref o0 0) +pvm-op-rmsnorm+)
                    (fx= (u32vector-ref o1 0) +pvm-op-linear+)
                    (fx= (u32vector-ref o2 0) +pvm-op-linear+)))
        #f
        (let* ((x-in   (u32vector-ref o0 1))
               (x-norm (u32vector-ref o0 2))
               (w-norm (u32vector-ref o0 9))
               (H0     (u32vector-ref o0 25))
               (eps0   (u32vector-ref o0 33))
               (wq (u32vector-ref o1 9))  (wk (u32vector-ref o2 9))
               (tq (u32vector-ref o1 17)) (tk (u32vector-ref o2 17))
               (oq (u32vector-ref o1 2))  (ok (u32vector-ref o2 2))
               (nq (u32vector-ref o1 25)) (nk (u32vector-ref o2 25))
               (kq (u32vector-ref o1 26)) (kk (u32vector-ref o2 26))
               (aq (u32vector-ref o1 27)) (ak (u32vector-ref o2 27))
               (mq (u32vector-ref o1 28)) (mk (u32vector-ref o2 28)))
          (if (and (pvm-valid-buf? x-in) (pvm-valid-buf? x-norm) (pvm-valid-buf? w-norm)
                   (pvm-valid-buf? wq) (pvm-valid-buf? wk)
                   (pvm-valid-buf? oq) (pvm-valid-buf? ok)
                   (not (fx= x-in x-norm))
                   (not (fx= oq x-in)) (not (fx= ok x-in))
                   (not (fx= oq x-norm)) (not (fx= ok x-norm))
                   (not (fx= oq ok))
                   (fx= (u32vector-ref o1 1) x-norm) (fx= (u32vector-ref o2 1) x-norm)
                   (pvm-dim-valid-64? H0) (fx= kq H0) (fx= kk H0)
                   (fx> nq 0) (fx> nk 0)
                   (fx= tq +pvm-quant-q4-0+) (fx= tk +pvm-quant-q4-0+)
                   (or (fx= mq 0) (fx= mq 1)) (or (fx= mk 0) (fx= mk 1))
                   (pvm-scratch-buf-dead-after? read-op-fn x-norm (fx+ idx 3) op-end))
            (make-pvm-qkv-match
              x-in x-norm w-norm 1 wq wk wk oq ok ok H0 nq nk 0 eps0 aq ak 0)
            #f))))))
