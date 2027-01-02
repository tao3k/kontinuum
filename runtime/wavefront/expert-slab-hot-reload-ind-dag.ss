;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind-dag
;;;
;;; Pure DAG Descriptors, Layer Topology Discovery, PSO Resolution &
;;; Profitability-Gated Concurrent-DAG Compilation Helpers for
;;; `expert-slab-hot-reload-ind.ss`.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-concurrent-profitable?
                 dag-compile-segmented-concurrent-tape!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-b1-effective-floor-q16)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-bkl-single-cb-min-cap-pct)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss")

(export
  %ind-ceil-div
  %ind-h-dev
  %ind-record-coal-dag!
  %ind-discover-layer-ends
  %ind-resolve-layer-psos
  %ind-write-u64-addr!
  %ind-find-seg-tpl
  %ind-count-compute-records
  %ind-try-compile-concurrent-dag!
  expert-slab-b1-safe-floor-q16)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ind-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%ind-h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

;; Exact disjoint-region DAG descriptors for Coalesced MoE (`COLD || HOT [|| Q2]` overlap).
(def (%ind-record-coal-dag! (dnodes : :vector) (c0 : :fixnum) (mnd : :fixnum)
                            (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                            (h-ma : :fixnum) (h-ym : :fixnum) (h-wb : :fixnum)
                            (h-mf : :fixnum) (h-cm : :fixnum) (h-bv : :fixnum) (h-yp : :fixnum)) => :void
  (vector-set! dnodes c0
    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all)]
                   [(make-dag-access h-wb 'all) (make-dag-access h-bv 'all)
                    (make-dag-access h-cm 'all) (make-dag-access h-mf 'all)] #f))
  (vector-set! dnodes (fx+ c0 1)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'cold)] #f))
  (vector-set! dnodes (fx+ c0 2)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'hot)] #f))
  (cond
    ((fx= mnd 10)
     ;; 4-way disjoint parallel GU (`cold || hot || q2c || q2h`) and DN (`cold || hot || q2c || q2h`)
     (vector-set! dnodes (fx+ c0 3)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                      [(make-dag-access h-ma 'q2c)] #f))
     (vector-set! dnodes (fx+ c0 4)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                      [(make-dag-access h-ma 'q2h)] #f))
     (vector-set! dnodes (fx+ c0 5)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                      [(make-dag-access h-yp 'cold)] #f))
     (vector-set! dnodes (fx+ c0 6)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                      [(make-dag-access h-yp 'hot)] #f))
     (vector-set! dnodes (fx+ c0 7)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'q2c)]
                      [(make-dag-access h-yp 'q2c)] #f))
     (vector-set! dnodes (fx+ c0 8)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'q2h)]
                      [(make-dag-access h-yp 'q2h)] #f))
     (vector-set! dnodes (fx+ c0 9)
       (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                      [(make-dag-access h-ym 'all)] #f)))
    ((fx= mnd 8)
     (vector-set! dnodes (fx+ c0 3)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                      [(make-dag-access h-ma 'q2)] #f))
     (vector-set! dnodes (fx+ c0 4)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                      [(make-dag-access h-yp 'cold)] #f))
     (vector-set! dnodes (fx+ c0 5)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                      [(make-dag-access h-yp 'hot)] #f))
     (vector-set! dnodes (fx+ c0 6)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'q2)]
                      [(make-dag-access h-yp 'q2)] #f))
     (vector-set! dnodes (fx+ c0 7)
       (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                      [(make-dag-access h-ym 'all)] #f)))
    (else
     (vector-set! dnodes (fx+ c0 3)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                      [(make-dag-access h-yp 'cold)] #f))
     (vector-set! dnodes (fx+ c0 4)
       (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                      [(make-dag-access h-yp 'hot)] #f))
     (vector-set! dnodes (fx+ c0 5)
       (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                      [(make-dag-access h-ym 'all)] #f))))
  (void))

;; Model-blind discovery of the residual stream buffer `b-x` and each layer's post-merge end-op.
(def (%ind-discover-layer-ends prog (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure))
  (let* ((nl   (vector-length lays))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0))
         (r0   (:- (lay-router-fn (vector-ref lays 0)) :fixnum))
         (_    (gpu-prog-read-op prog r0 meta))
         (bx   (:- (u32vector-ref meta 1) :fixnum))
         (ends (make-s32vector nl -1)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) (values bx ends))
      (let ((mlo (:- (lay-merge-fn (vector-ref lays l)) :fixnum))
            (lim (if (fx< (fx+ l 1) nl) (:- (lay-router-fn (vector-ref lays (fx+ l 1))) :fixnum) nops)))
        (let scan ((op mlo))
          (if (fx>= op lim)
            (s32vector-set! ends l -1)
            (begin
              (gpu-prog-read-op prog op meta)
              (let* ((k (u32vector-ref meta 0))
                     (w (cond ((or (fx= k +mg-op-merge-norm-scale+) (fx= k +mg-op-residual-add+)) (u32vector-ref meta 3))
                              ((fx= k +mg-op-rmsnorm-add+) (u32vector-ref meta 2))
                              (else -1))))
                (if (fx= w bx)
                  (s32vector-set! ends l (fx+ op 1))
                  (scan (fx+ op 1)))))))))))

(def (%ind-resolve-layer-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (def gv (make-s32vector nl -1))
  (def dv (make-s32vector nl -1))
  (def ok? #t)
  (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
    (let* ((ly (vector-ref lays l))
           (gt (if (procedure? gu-type-fn) (:- (gu-type-fn ly) :fixnum) 2))
           (dt (if (procedure? dn-type-fn) (:- (dn-type-fn ly) :fixnum) 2))
           (gn (case gt ((2) "mg_moe_gu_ind_q4_0") ((12) "mg_moe_gu_ind_q4_k") (else #f)))
           (dn (case dt
                 ((2) "mg_moe_down_ind_q4_0") ((6) "mg_moe_down_ind_q5_0") ((8) "mg_moe_down_ind_q8_0")
                 ((12) "mg_moe_down_ind_q4_k") ((13) "mg_moe_down_ind_q5_k") ((14) "mg_moe_down_ind_q6_k")
                 ((23) "mg_moe_down_ind_iq4xs") (else #f)))
           (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
           (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
      (if (and (fx>= pg 0) (fx>= pd 0))
        (begin (s32vector-set! gv l pg) (s32vector-set! dv l pd))
        (set! ok? #f))))
  (values ok? gv dv))

(def (%ind-write-u64-addr! prog (bid : :fixnum) (eid : :fixnum) (addr : :integer) (tmp2 : :u32vector)) => :void
  (u32vector-set! tmp2 0 (bitwise-and addr #xFFFFFFFF))
  (u32vector-set! tmp2 1 (bitwise-and (arithmetic-shift addr -32) #xFFFFFFFF))
  (gpu-prog-write-u32! prog bid (fx* eid 8) tmp2 2)
  (void))

(def (%ind-find-seg-tpl (enc : graph-tape-encoder) tu8)
  (let ((found #f))
    (hash-for-each
      (lambda (_k v)
        (when (and (not found) (compiled-tape-template? v)
                   (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) tu8))
          (set! found v)))
      (graph-tape-encoder-tape-cache enc))
    found))

(def (%ind-count-compute-records (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd)
      c
      (let ((k0 (##u8vector-ref tape (fxarithmetic-shift-left i 8))))
        (lp (fx+ i 1) (if (or (fx= k0 0) (fx= k0 1) (fx= k0 2)) (fx+ c 1) c))))))

;; Profitability-gated Concurrent-DAG compiler for fused-GU super-blocks.
;; Returns `(values out-tape out-nd out-p0v out-p1v conc? nbars nsav)`.
(def (%ind-try-compile-concurrent-dag!
       (tape : :u8vector) (dnodes : :vector) (cur : :fixnum)
       (p0v : :u32vector) (p1v : :u32vector))
  (if (and (wavefront-inram-concurrent-dag-enabled?) (fx> cur 2))
    (let* ((nv    (make-vector cur #f))
           (n-cmp (%ind-count-compute-records tape cur))
           (par   (and (fx>= cur 48)
                       (lambda (fn items)
                         (let* ((v   (list->vector items))
                                (ln  (vector-length v))
                                (out (make-vector ln #f)))
                           (default-ws-pool-for-each-range! 4 ln
                             (lambda (_wid _scratch lo hi)
                               (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                 (vector-set! out i (fn (vector-ref v i))))))
                           (vector->list out))))))
      (do ((k 0 (fx+ k 1))) ((fx>= k cur))
        (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
      (let-values (((du8 dnd dp0 dp1 nbars nsav)
                    (dag-compile-segmented-concurrent-tape! tape nv p0v p1v par)))
        (if (dag-concurrent-profitable? n-cmp (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nsav)) 10)
          (values du8 dnd dp0 dp1 #t nbars nsav)
          (values tape cur p0v p1v #f 0 0))))
    (values tape cur p0v p1v #f 0 0)))

(def (expert-slab-b1-safe-floor-q16 cert-kind (floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum)
                                    (sg-ext : :fixnum := 0) (K : :fixnum := 0)) => :fixnum
  (def fl (bounded-kl-b1-effective-floor-q16 cert-kind floor-q16))
  (def mp (fxmin (:- (.@ (current-epistemic-collapse-think-oopp-spec) think-bkl-min-cap-pct) :fixnum)
                 (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct)))))
  (def sg-ok? (and (fx> sg-ext 0) (fx> K 0) (fx>= sg-ext K) (fx>= cap (fx* K 2))))
  (if (and (not sg-ok?) (fx> E 0) (fx< fl 52429) (fx< (fx* (fxmax 0 cap) 100) (fx* E mp))) 52429 fl))
