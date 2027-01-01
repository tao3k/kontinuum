;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit GDN Q8 Speculative-Tree/Batched-Req Kernels & 2-Slot Async FFN
;;; Pool (`runtime/emmu-kv/emmu-gdn-ffn-kernels.ss`).
;;;
;;; Extracted from `emmu-attention-kernels.ss` (Vyzo `26.02` modularization,
;;; `100%` re-exported with zero ABI change).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate call-with-completion-fifo-gate))

(export
  %u8->i8
  %i8->u8
  %emmu-rdom-valid?
  emmu-gdn-q8-spec-tree-range!
  emmu-gdn-q8-batched-req-range!
  emmu-ffn-is-available
  emmu-ffn-init-pool!
  emmu-ffn-submit-async!
  emmu-ffn-await!)

(def (%u8->i8 (b : :fixnum)) (if (fx>= b 128) (fx- b 256) b))
(def (%i8->u8 (v : :fixnum)) (fxand (fxmax -127 (fxmin 127 v)) #xFF))

(def (%emmu-rdom-valid? (wdom : :fixnum) (rdom : :t) (n-req : :fixnum))
  (and (fx> wdom 0)
       (or (not (u32vector? rdom))
           (and (fx>= (u32vector-length rdom) n-req)
                (let lp ((r 0))
                  (or (fx>= r n-req)
                      (and (fx= (u32vector-ref rdom r) wdom)
                           (lp (fx+ r 1)))))))))

(def (%emmu-gdn-q8-tree-eval-head!
      s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32
      h n-nodes dk dv accept-path commit-len out-f32)
  ;; Q8_0 state layout per head: [dv, dk] row-major (row = v-dim j, col = k-dim i)
  (let* ((s-elems (fx* dv dk))
         (row0    (fx* h dv))
         (s-root  (make-f32vector s-elems 0.0))
         (states  (make-vector n-nodes #f))
         (qbase   (fx* h (fx* n-nodes dk)))
         (vbase   (fx* h (fx* n-nodes dv)))
         (abase   (fx* h n-nodes)))
    (let r ((j 0))
      (when (fx< j dv)
        (let ((sc   (f32vector-ref sc-f32 (fx+ row0 j)))
              (soff (fx* (fx+ row0 j) dk))
              (doff (fx* j dk)))
          (let c ((i 0))
            (when (fx< i dk)
              (f32vector-set! s-root (fx+ doff i)
                              (fl* sc (exact->inexact (%u8->i8 (u8vector-ref s-u8 (fx+ soff i))))))
              (c (fx+ i 1)))))
        (r (fx+ j 1))))
    (let n-lp ((n 0))
      (when (fx< n n-nodes)
        (let* ((par  (if (and (u32vector? par-u32) (fx< n (u32vector-length par-u32)))
                       (u32vector-ref par-u32 n)
                       (if (fx= n 0) #xFFFFFFFF (fx- n 1))))
               (psrc (if (and (fx>= par 0) (fx< par n) (f32vector? (vector-ref states par)))
                       (vector-ref states par)
                       s-root))
               (scur (make-f32vector s-elems 0.0))
               (a    (f32vector-ref al-f32 (fx+ abase n)))
               (b    (f32vector-ref be-f32 (fx+ abase n)))
               (koff (fx+ qbase (fx* n dk)))
               (voff (fx+ vbase (fx* n dv))))
          (let j-lp ((j 0))
            (when (fx< j dv)
              (let ((joff (fx* j dk)))
                (let dk-lp ((i 0) (sk 0.0))
                  (if (fx>= i dk)
                    (let ((delta (fl* b (fl- (f32vector-ref v-f32 (fx+ voff j)) sk))))
                      (let u-lp ((i 0) (yq 0.0))
                        (if (fx>= i dk)
                          (f32vector-set! out-f32 (fx+ voff j) yq)
                          (let ((nv (fl+ (f32vector-ref scur (fx+ joff i))
                                         (fl* (f32vector-ref k-f32 (fx+ koff i)) delta))))
                            (f32vector-set! scur (fx+ joff i) nv)
                            (u-lp (fx+ i 1) (fl+ yq (fl* nv (f32vector-ref q-f32 (fx+ koff i)))))))))
                    (let ((sv (fl* a (f32vector-ref psrc (fx+ joff i)))))
                      (f32vector-set! scur (fx+ joff i) sv)
                      (dk-lp (fx+ i 1) (fl+ sk (fl* sv (f32vector-ref k-f32 (fx+ koff i)))))))))
              (j-lp (fx+ j 1))))
          (vector-set! states n scur)
          (n-lp (fx+ n 1)))))
    (when (and (fx> commit-len 0) (u32vector? accept-path))
      (let* ((last-node (u32vector-ref accept-path (fx- commit-len 1)))
             (s-fin     (vector-ref states last-node)))
        (let r ((j 0))
          (when (fx< j dv)
            (let* ((joff (fx* j dk))
                   (mx (let lp ((i 0) (m 0.0))
                         (if (fx>= i dk) m
                             (let ((av (flabs (f32vector-ref s-fin (fx+ joff i)))))
                               (lp (fx+ i 1) (if (fl> av m) av m))))))
                   (sc (if (fl> mx 0.0) (fl/ mx 127.0) 0.0))
                   (inv (if (fl> sc 0.0) (fl/ 1.0 sc) 0.0))
                   (dst-off (fx* (fx+ row0 j) dk)))
              (f32vector-set! sc-f32 (fx+ row0 j) sc)
              (let c ((i 0))
                (when (fx< i dk)
                  (u8vector-set! s-u8 (fx+ dst-off i)
                                 (%i8->u8 (inexact->exact (flround (fl* (f32vector-ref s-fin (fx+ joff i)) inv)))))
                  (c (fx+ i 1)))))
            (r (fx+ j 1))))))))

(def (emmu-gdn-q8-spec-tree-range!
      s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32 _mask accept-path
      nh h-lo h-hi n-nodes commit-len dk dv wdom expected-domain out-f32)
  (if (or (fx<= wdom 0)
          (not (fx= wdom expected-domain))
          (fx< h-lo 0) (fx> h-hi nh)
          (fx< commit-len 0) (fx> commit-len n-nodes)
          (and (fx> commit-len 0)
               (or (not (u32vector? accept-path))
                   (fx< (u32vector-length accept-path) commit-len))))
    0
    (let h-lp ((h h-lo))
      (if (fx>= h h-hi)
        1
        (begin
          (%emmu-gdn-q8-tree-eval-head!
           s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32
           h n-nodes dk dv accept-path commit-len out-f32)
          (h-lp (fx+ h 1)))))))

(def (emmu-gdn-q8-batched-req-range!
      s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32 _mask
      b-req nh i-lo i-hi chunk-k dk dv wdom rdom-u32 out-f32)
  (if (or (not (%emmu-rdom-valid? wdom rdom-u32 b-req))
          (fx< i-lo 0) (fx> i-hi (fx* b-req nh)))
    0
    (let h-lp ((h i-lo))
      (if (fx>= h i-hi)
        1
        (begin
          (%emmu-gdn-q8-tree-eval-head!
           s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32
           h chunk-k dk dv #f 0 out-f32)
          (h-lp (fx+ h 1)))))))

;; --- Pure-Scheme Async FFN Pool (2-slot FSM, atomic-box singleton, zero hash table) ---
(def *emmu-ffn-pool-box* (make-atomic-box #f))
(def *emmu-ffn-mu* (make-completion-fifo-gate 'emmu-ffn))

(def (emmu-ffn-is-available) 1)

(def (emmu-ffn-init-pool! (max-b : :fixnum) (max-m : :fixnum) (max-k : :fixnum)
                          (w-gate : :f32vector) (w-up : :f32vector))
  (let ((w-need (fx* max-m max-k)))
    (if (or (fx<= max-b 0) (fx<= max-m 0) (fx<= max-k 0)
            (fx< (f32vector-length w-gate) w-need)
            (fx< (f32vector-length w-up) w-need))
      0
      (call-with-completion-fifo-gate *emmu-ffn-mu*
        (lambda ()
          ;; Pool vector: #(max-b max-m max-k w-gate w-up slots-vec)
          ;; Each slot: #f (idle) or #(out-f32 b m domain) (inflight)
          (atomic-box-set! *emmu-ffn-pool-box*
                           (vector max-b max-m max-k w-gate w-up (make-vector 2 #f))
                           (memory-order release))
          1)))))

(def (%emmu-ffn-eval-glu (x-f32 : :f32vector) (wg : :f32vector) (wu : :f32vector)
                         (b : :fixnum) (m : :fixnum) (k : :fixnum) (act-kind : :fixnum))
  (let ((out (make-f32vector (fx* b m) 0.0)))
    (let blp ((bi 0))
      (when (fx< bi b)
        (let ((xb (fx* bi k))
              (ob (fx* bi m)))
          (let mlp ((mi 0))
            (when (fx< mi m)
              (let ((wm (fx* mi k)))
                (let klp ((ki 0) (g 0.0) (u 0.0))
                  (if (fx< ki k)
                    (let ((xv (f32vector-ref x-f32 (fx+ xb ki))))
                      (klp (fx+ ki 1)
                           (fl+ g (fl* xv (f32vector-ref wg (fx+ wm ki))))
                           (fl+ u (fl* xv (f32vector-ref wu (fx+ wm ki))))))
                    (let ((val
                           (if (fx= act-kind 0)
                             (fl* (fl/ g (fl+ 1.0 (flexp (fl- g)))) u)
                             (let* ((c  (fl* 0.7978845608
                                             (fl+ g (fl* 0.044715 (fl* g (fl* g g))))))
                                    (th (cond ((fl> c 20.0) 1.0)
                                              ((fl< c -20.0) -1.0)
                                              (else (let ((e2 (flexp (fl* 2.0 c))))
                                                      (fl/ (fl- e2 1.0) (fl+ e2 1.0)))))))
                               (fl* (fl* 0.5 (fl* g (fl+ 1.0 th))) u)))))
                      (f32vector-set! out (fx+ ob mi) val)))))
              (mlp (fx+ mi 1)))))
        (blp (fx+ bi 1))))
    out))

(def (emmu-ffn-submit-async! (slot : :fixnum) (x-f32 : :f32vector) (b : :fixnum)
                             (m : :fixnum) (k : :fixnum)
                             (act-kind : :fixnum) (weaver-domain : :fixnum)
                             (expected-domain : :fixnum))
  (call-with-completion-fifo-gate *emmu-ffn-mu*
    (lambda ()
      (let ((pool (atomic-box-ref *emmu-ffn-pool-box* (memory-order acquire))))
        (if (not pool)
          0
          (let ((max-b (vector-ref pool 0))
                (max-m (vector-ref pool 1))
                (max-k (vector-ref pool 2))
                (wg    (vector-ref pool 3))
                (wu    (vector-ref pool 4))
                (slots (vector-ref pool 5)))
            (if (or (fx< slot 0) (fx>= slot (vector-length slots))
                    (vector-ref slots slot)
                    (fx<= weaver-domain 0)
                    (not (fx= weaver-domain expected-domain))
                    (fx<= b 0) (fx> b max-b)
                    (fx<= m 0) (fx> m max-m)
                    (fx<= k 0) (fx> k max-k)
                    (not (or (fx= act-kind 0) (fx= act-kind 1)))
                    (fx< (f32vector-length x-f32) (fx* b k)))
              0
              (let ((out (%emmu-ffn-eval-glu x-f32 wg wu b m k act-kind)))
                (vector-set! slots slot (vector out b m expected-domain))
                1))))))))

(def (emmu-ffn-await! (slot : :fixnum) (y-f32 : :f32vector)
                      (b : :fixnum) (m : :fixnum) (expected-domain : :fixnum))
  (call-with-completion-fifo-gate *emmu-ffn-mu*
    (lambda ()
      (let ((pool (atomic-box-ref *emmu-ffn-pool-box* (memory-order acquire))))
        (if (not pool)
          0
          (let ((slots (vector-ref pool 5)))
            (if (or (fx< slot 0) (fx>= slot (vector-length slots)))
              0
              (let ((st (vector-ref slots slot)))
                (if (or (not (vector? st))
                        (fx<= expected-domain 0)
                        (not (fx= (vector-ref st 1) b))
                        (not (fx= (vector-ref st 2) m))
                        (not (fx= (vector-ref st 3) expected-domain))
                        (fx< (f32vector-length y-f32) (fx* b m)))
                  0
                  (let ((out (vector-ref st 0))
                        (n   (fx* b m)))
                    (let lp ((i 0))
                      (when (fx< i n)
                        (f32vector-set! y-f32 i (f32vector-ref out i))
                        (lp (fx+ i 1))))
                    (vector-set! slots slot #f)
                    1))))))))))
