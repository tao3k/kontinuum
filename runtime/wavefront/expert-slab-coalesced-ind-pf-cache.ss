;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cached SMP Concurrent-DAG Template Compiler, O(L) Position Patcher, &
;;; Stage-Slot `0 -> 1` Handle-Rebind Cloner for In-RAM AMX `64x64` MoE Prefill
;;; (`runtime/wavefront/expert-slab-coalesced-ind-pf-cache.ss`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model hardcodes, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/concurrent
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node dag-extract-conservative-node
                 dag-compile-segmented-concurrent-tape! dag-concurrent-profitable?)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 tape-handle-rebind-admissible?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss")

(export
  %coal-pf-clear!
  %coal-pf-cache-stats-impl
  %coal-ind-clone-pf-cache-slot-impl!
  %coal-ind-compile-pf-template-impl!)

(def (%pf-h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%pf-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

;; Identity-keyed (`eq?`/`eq?-hash`) side-table mapping `expert-slab-coal-ind-state`
;; -> `#(ht enc rev hits misses dag-tapes dag-bars-emit dag-bars-saved slot-clones)`,
;; preserving `make-expert-slab-coal-ind-state` positional binary ABI 100%.
(def +coal-pf-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%coal-pf-box st) => :vector
  (let ((cur (concurrent-table-ref +coal-pf-cache+ st #f)))
    (if (vector? cur)
      (:- cur :vector)
      (let ((b (vector (make-hash-table) #f -1 0 0 0 0 0 0)))
        (concurrent-table-set! +coal-pf-cache+ st b)
        b))))

(def (%coal-pf-clear! st) => :void
  (concurrent-table-delete! +coal-pf-cache+ st)
  (void))

(def (%coal-pf-cache-stats-impl st) => :list
  (let ((b (concurrent-table-ref +coal-pf-cache+ st #f)))
    (if (vector? b)
      `((pf-cache-hits . ,(vector-ref b 3))
        (pf-cache-misses . ,(vector-ref b 4))
        (pf-dag-tapes . ,(vector-ref b 5))
        (pf-dag-bars-emit . ,(vector-ref b 6))
        (pf-dag-bars-saved . ,(vector-ref b 7))
        (pf-slot-clones . ,(vector-ref b 8)))
      '((pf-cache-hits . 0) (pf-cache-misses . 0)
        (pf-dag-tapes . 0) (pf-dag-bars-emit . 0)
        (pf-dag-bars-saved . 0) (pf-slot-clones . 0)))))

(def (%coal-find-seg-tpl (enc : graph-tape-encoder) tu8)
  (let ((found #f))
    (hash-for-each
      (lambda (_k v)
        (when (and (not found) (compiled-tape-template? v)
                   (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) tu8))
          (set! found v)))
      (graph-tape-encoder-tape-cache enc))
    found))

(def (%coal-count-compute-records (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd)
      c
      (let ((k0 (##u8vector-ref tape (fxarithmetic-shift-left i 8))))
        (lp (fx+ i 1) (if (or (fx= k0 0) (fx= k0 1) (fx= k0 2)) (fx+ c 1) c))))))

;; O(nd) bijective handle-rebind clone across double-buffered `stage-slot = 0 -> 1`:
;; clones every cached concurrent-DAG AMX prefill template from `(tok0, plan0, oopp0, ple0)`
;; to `(tok1, plan1, oopp1, ple1)` so Turn-1/streaming slot flips hit 100% warm cache (< 0.2 ms)
;; instead of paying a ~210 ms cold compile! Returns count of cloned cache entries.
(def (%coal-ind-clone-pf-cache-slot-impl!
       st (tok0 : :fixnum) (tok1 : :fixnum)
       (plan0 : :fixnum) (plan1 : :fixnum)
       (oopp0 : :fixnum) (oopp1 : :fixnum)
       (ple0 : :fixnum := -1) (ple1 : :fixnum := -1)) => :fixnum
  (let ((b (concurrent-table-ref +coal-pf-cache+ st #f)))
    (if (not (vector? b))
      0
      (let* ((box   (:- b :vector))
             (ht    (vector-ref box 0))
             (swaps (let* ((base  (list (cons tok0 tok1) (cons plan0 plan1)))
                           (witho (if (and (fx>= oopp0 0) (fx>= oopp1 0))
                                    (cons (cons oopp0 oopp1) base)
                                    base)))
                      (if (and (fx>= ple0 0) (fx>= ple1 0) (not (fx= ple0 ple1))
                               (not (or (fx= ple0 tok1) (fx= ple0 plan1) (fx= ple0 oopp1)
                                        (fx= ple1 tok0) (fx= ple1 plan0) (fx= ple1 oopp0))))
                        (cons (cons ple0 ple1) witho)
                        witho)))
             (to-add '()))
        (hash-for-each
          (lambda (k ent)
            (when (and (list? k) (fx>= (length k) 22) (vector? ent) (fx>= (vector-length ent) 5))
              (let ((k-pln  (list-ref k 6))
                    (k-tok  (list-ref k 16))
                    (k-rb1  (list-ref k 17))
                    (u8     (vector-ref ent 0))
                    (nd     (vector-ref ent 1)))
                (when (and (fixnum? k-pln) (fixnum? k-tok) (fixnum? k-rb1)
                           (fx= k-pln plan0) (fx= k-tok tok0) (fx= k-rb1 plan0)
                           (u8vector? u8) (fixnum? nd)
                           (tape-handle-rebind-admissible?
                             nd (u8vector-length u8) tok0 tok1 plan0 plan1 oopp0 oopp1))
                  (let ((k1 (let rep ((xs k) (i 0))
                              (cond
                                ((null? xs) '())
                                ((fx= i 6)  (cons plan1 (rep (cdr xs) (fx+ i 1))))
                                ((fx= i 16) (cons tok1  (rep (cdr xs) (fx+ i 1))))
                                ((fx= i 17) (cons plan1 (rep (cdr xs) (fx+ i 1))))
                                ((and (fx= i 19) (fx>= oopp0 0) (fx>= oopp1 0) (fx= (car xs) oopp0))
                                 (cons oopp1 (rep (cdr xs) (fx+ i 1))))
                                (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                    (unless (hash-get ht k1)
                      (set! to-add
                        (cons (cons k1 (vector (clone-raw-tape-u8-rebind-handles u8 nd swaps)
                                               nd (vector-ref ent 2) (vector-ref ent 3)
                                               (vector-ref ent 4)))
                              to-add))))))))
          ht)
        (let ((n (length to-add)))
          (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) to-add)
          (when (fx> n 0)
            (vector-set! box 8 (fx+ (vector-ref box 8) n)))
          n)))))

;; Cached SMP Concurrent-DAG Template Compiler + O(L) Position Patcher for
;; In-RAM Apple AMX `64x64` MoE Prefill (`B >= 17`).
;; Returns `(values sub-u8 sub-nd conc? hit?)`.
(def (%coal-ind-compile-pf-template-impl!
       st (p-bkt : :fixnum) (p-rdh : :fixnum)
       (pgv : :s32vector) (pdv : :s32vector)
       (ensure-tape-fn : :procedure) (get-raw-tape-fn : :procedure)
       (gbufs : :s32vector) (dbufs : :s32vector)
       (enc : graph-tape-encoder) (lvec : :vector) (B : :fixnum)
       (op-start : :fixnum) (op-end : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (bkt : :fixnum) (pln : :fixnum) (mtmp : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (let* ((box   (%coal-pf-box st))
         (ht    (vector-ref box 0))
         (rev   (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                     (object-state-revision (graph-tape-encoder-tape-state enc))))
         (rw    (graph-tape-encoder-op-rewriter enc))
         (ph    (graph-tape-encoder-post-op-hook enc))
         (rb-fn (graph-tape-encoder-runtime-bufs-fn enc))
         (rb    (and rb-fn (rb-fn)))
         (rb-at (lambda (i) (if (and (vector? rb) (fx> (vector-length rb) i)) (vector-ref rb i) -1)))
         (ws4   (graph-tape-encoder-ws4 enc))
         (dag?  (wavefront-inram-concurrent-dag-enabled?))
         (ckey  (list B op-start op-end lm? akb bkt pln mtmp dag?
                      (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                      (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                      (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)
                      (rb-at 0) (rb-at 1) (rb-at 3) (rb-at 8)
                      (fx= (u32vector-ref ws4 0) 0) (u32vector-ref ws4 1))))
    (when (or (not (eq? enc (vector-ref box 1))) (not (fx= rev (vector-ref box 2))))
      (hash-clear! ht)
      (vector-set! box 1 enc)
      (vector-set! box 2 rev))
    (let ((ent (hash-get ht ckey)))
      (if ent
        (let ((u (:- (vector-ref ent 0) :u8vector)))
          (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
          (vector-set! box 3 (fx+ (vector-ref box 3) 1))
          (values u (:- (vector-ref ent 1) :fixnum) (vector-ref ent 4) #t))
        (let* ((h-bkt  (%pf-h-dev bkt))
               (h-pln  (%pf-h-dev pln))
               (h-mt   (%pf-h-dev mtmp))
               (m      (vector-length lvec))
               (cur    1)
               (p0-acc '())
               (p1-acc '())
               (ok-tpl? #t)
               (dnodes (make-vector (fxmax 64 (fx* (fx+ m 2) 24)) #f))
               (ensure-dn!
                 (lambda (need)
                   (when (fx> need (vector-length dnodes))
                     (let* ((nc (fxmax need (fx* (vector-length dnodes) 2)))
                            (nv (make-vector nc #f)))
                       (do ((i 0 (fx+ i 1))) ((fx>= i cur))
                         (vector-set! nv i (vector-ref dnodes i)))
                       (set! dnodes nv)))))
               (append-seg!
                 (lambda (tu tn)
                   (when (fx> tn 0)
                     (let* ((boff (fx* cur +dev-disp-bytes+))
                            (tape (:- (ensure-tape-fn (fx+ cur tn)) :u8vector))
                            (snv  (graph-tape-dag-lookup tu)))
                       (ensure-dn! (fx+ cur tn))
                       (subu8vector-move! tu 0 (fx* tn +dev-disp-bytes+) tape boff)
                       (do ((j 0 (fx+ j 1))) ((fx>= j tn))
                         (vector-set! dnodes (fx+ cur j)
                           (if (and (vector? snv) (fx< j (vector-length snv)))
                             (vector-ref snv j)
                             (dag-extract-conservative-node tu j))))
                       (when ok-tpl?
                         (let ((tpl (%coal-find-seg-tpl enc tu)))
                           (if tpl
                             (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                   (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                               (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                                 (set! p0-acc (cons (fx+ boff (u32vector-ref v0 j)) p0-acc)))
                               (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                                 (set! p1-acc (cons (fx+ boff (u32vector-ref v1 j)) p1-acc))))
                             (set! ok-tpl? #f))))
                       (set! cur (fx+ cur tn))))))
               (op-c  op-start)
               (eb-all-amx #x80000000))
          (vector-set! box 4 (fx+ (vector-ref box 4) 1))
          (pack-gpu-dispatch-256b! (:- (ensure-tape-fn 1) :u8vector) 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
          (vector-set! dnodes 0 (make-dag-node '() '() #t))
          (do ((idx 0 (fx+ idx 1))) ((fx>= idx m))
            (let* ((lay  (vector-ref lvec idx))
                   (li   (:- (lay-idx-fn lay) :fixnum))
                   (guop (:- (lay-gu-op-fn lay) :fixnum))
                   (mlo  (:- (lay-merge-lo-fn lay) :fixnum))
                   (H    (:- (lay-H-fn lay) :fixnum))
                   (ffe  (:- (lay-ffe-fn lay) :fixnum))
                   (E    (:- (lay-E-fn lay) :fixnum))
                   (K    (:- (lay-K-fn lay) :fixnum))
                   (act  (:- (lay-act-fn lay) :fixnum))
                   (h-hm (%pf-h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                   (h-id (%pf-h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                   (h-tw (%pf-h-dev (:- (lay-b-w-fn lay) :fixnum)))
                   (h-ma (%pf-h-dev (:- (lay-b-act-fn lay) :fixnum)))
                   (h-ym (%pf-h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                   (h-gb (%pf-h-dev (s32vector-ref gbufs li)))
                   (h-db (%pf-h-dev (s32vector-ref dbufs li))))
              (when (fx< op-c guop)
                (let-values (((tu tn _sr) (graph-tape-compile-or-patch-range! enc op-c guop B pos0 #f akb)))
                  (append-seg! tu tn)))
              (let ((tape (:- (ensure-tape-fn (fx+ cur 4)) :u8vector)))
                (ensure-dn! (fx+ cur 4))
                (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ p-bkt 1 1 1 32 1 1
                  (list (list 0 h-id) (list 1 h-bkt) (list 7 h-tw) (list 9 h-pln))
                  (list (list 2 B) (list 3 K) (list 4 E) (list 5 ffe) (list 6 H) (list 8 eb-all-amx)))
                (vector-set! dnodes cur
                  (make-dag-node (list (make-dag-access h-id 'all) (make-dag-access h-tw 'all) (make-dag-access h-pln 'all))
                                 (list (make-dag-access h-bkt 'all)) #f))
                (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref pgv li) 0 0 0 256 1 1
                  (list (list 0 h-gb) (list 1 h-hm) (list 2 h-bkt) (list 3 h-ma))
                  (list (list 4 H) (list 5 ffe) (list 6 K) (list 7 act))
                  h-bkt 48)
                (vector-set! dnodes (fx+ cur 1)
                  (make-dag-node (list (make-dag-access h-hm 'all) (make-dag-access h-bkt 'all))
                                 (list (make-dag-access h-ma 'all)) #f))
                (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-indirect+ (s32vector-ref pdv li) 0 0 0 256 1 1
                  (list (list 0 h-db) (list 1 h-ma) (list 2 h-bkt) (list 3 h-mt))
                  (list (list 4 H) (list 5 ffe) (list 6 K))
                  h-bkt 36)
                (vector-set! dnodes (fx+ cur 2)
                  (make-dag-node (list (make-dag-access h-ma 'all) (make-dag-access h-bkt 'all))
                                 (list (make-dag-access h-mt 'all)) #f))
                (pack-gpu-dispatch-256b! tape (fx+ cur 3) +dev-disp-threads+ p-rdh (%pf-ceil-div H 4) B 1 256 1 1
                  (list (list 0 h-mt) (list 1 h-tw) (list 2 h-ym))
                  (list (list 3 H) (list 4 K) (list 5 B)))
                (vector-set! dnodes (fx+ cur 3)
                  (make-dag-node (list (make-dag-access h-mt 'all) (make-dag-access h-tw 'all))
                                 (list (make-dag-access h-ym 'all)) #f))
                (set! cur (fx+ cur 4))
                (set! op-c mlo))))
          (when (fx< op-c op-end)
            (let-values (((tu tn _sr) (graph-tape-compile-or-patch-range! enc op-c op-end B pos0 lm? akb)))
              (append-seg! tu tn)))
          (let* ((raw-u8 (:- (get-raw-tape-fn) :u8vector))
                 (p0v    (list->u32vector (reverse p0-acc)))
                 (p1v    (list->u32vector (reverse p1-acc)))
                 (store! (lambda (u nd vp0 vp1 c?)
                           (let ((uc (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
                             (subu8vector-move! u 0 (fx* nd +dev-disp-bytes+) uc 0)
                             (when ok-tpl? (hash-put! ht ckey (vector uc nd vp0 vp1 c?)))
                             (values uc nd c? #f)))))
            (if (and dag? (fx> cur 2))
              (let* ((nv    (make-vector cur #f))
                     (n-cmp (%coal-count-compute-records raw-u8 cur))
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
                  (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node raw-u8 k))))
                (let-values (((du8 dnd dp0 dp1 nbars nsav)
                              (dag-compile-segmented-concurrent-tape! raw-u8 nv p0v p1v par)))
                  (if (dag-concurrent-profitable? n-cmp (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nsav)) 10)
                    (begin
                      (vector-set! box 5 (fx+ (vector-ref box 5) 1))
                      (vector-set! box 6 (fx+ (vector-ref box 6) nbars))
                      (vector-set! box 7 (fx+ (vector-ref box 7) nsav))
                      (store! du8 dnd dp0 dp1 #t))
                    (store! raw-u8 cur p0v p1v #f))))
              (store! raw-u8 cur p0v p1v #f))))))))
