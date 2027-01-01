;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pre-Wired Sparse-MoE Sub-Range & In-RAM Zero-Copy Strided Tape Prewarm
;;; (`runtime/residency/features/idwr-tape-prewarm/tape-prewarm-moe.ss`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-op-count gpu-prog-has-recurrent? gpu-prog-batch-cap
                 gpu-prog-ensure-batch-capacity!
                 gpu-program-max-moe-h gpu-program-moe-tmp-bytes gpu-program-moe-tmp-bytes-set!
                 gpu-program-moe-tmp-buf gpu-program-moe-tmp-buf-set!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-program-stage-slot gpu-prog-set-stage-slot! gpu-prog-runtime-bufs
                 gpu-prog-ple-slot-pair
                 gpu-program-last-plan-linear? gpu-program-last-plan-linear?-set!
                 gpu-program-wave-save-recur-in? gpu-program-wave-save-recur-in?-set!
                 gpu-program-wave-gdn-readonly? gpu-program-wave-gdn-readonly?-set!
                 gpu-prog-oopp-compacted? gpu-prog-set-oopp-compacted!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled? oopp-prewarm-psos!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder graph-tape-encoder?
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-clone-template-with-dag!
                 graph-tape-encoder-tape-cache graph-tape-run-pre-submit!)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank certified-super32-bank?)
        (only-in :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
                 compiled-tape-template? compiled-tape-template-n-dispatches
                 compiled-tape-template-tape-u8
                 clone-raw-tape-u8-rebind-handles)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-prewarm-batch-cap)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 tape-handle-rebind-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-layers
                 pre-wired-expert-slab-driver-staging pre-wired-expert-slab-driver-split-up
                 pre-wired-expert-slab-driver-mass-floor-q16
                 pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-gg-batch-cap
                 pre-wired-expert-slab-driver-residency-stratum
                 pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                 pre-wired-expert-slab-driver-prewarm-coal-pf-cache!
                 pre-wired-slab-layer pre-wired-slab-layer-layer-idx pre-wired-slab-layer-router-end
                 pre-wired-slab-layer-moe-gu-op
                 pre-wired-slab-layer-dense-lo pre-wired-slab-layer-dense-hi
                 pre-wired-slab-layer-merge-lo
                 pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w
                 pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym
                 pre-wired-slab-layer-H pre-wired-slab-layer-ff-e
                 pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging? pre-wired-transient-staging-ind-table)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
                 pre-wired-split-up-staging? pre-wired-split-up-staging-ind-table)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind
                 expert-slab-ind-table? expert-slab-ind-prewarm-sb-cache!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
                 expert-slab-split-ind-table? expert-slab-split-ind-prewarm-sb-cache!)
        (only-in :tao3k/kontinuum/runtime/wavefront/residency-stratum-governor
                 pre-wired-residency-stratum-ctx? pre-wired-residency-stratum-ctx-inram-strided)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
                 pre-wired-inram-strided-ctx? pre-wired-inram-strided-ctx-ind-cache)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 inram-ind-cache-prefill-width?
                 inram-ind-cache-b1-pruner-admissible?
                 inram-prewarm-compacted-positions
                 inram-prewarm-decode-positions
                 inram-shortlist-prewarm-positions
                 inram-ind-cache-stage-slot-clone-key-admissible?))

(export
  %with-prewarm-presubmit-sync!
  %prewarm-prewired-moe-tapes-impl!)

(def (%with-prewarm-presubmit-sync! tenc (nops : :fixnum) (bw : :fixnum) (pos-h : :fixnum) (run-lm? : :boolean) thunk)
  (if (graph-tape-encoder? tenc)
    (dynamic-wind
      (lambda () (graph-tape-run-pre-submit! tenc 0 nops bw pos-h run-lm? 0))
      thunk
      (lambda () (graph-tape-run-pre-submit! tenc 0 nops 1 0 #t 0)))
    (thunk)))

(def (%slot-rebind-swaps prog (tok0 : :fixnum) (tok1 : :fixnum)
                         (plan0 : :fixnum) (plan1 : :fixnum)
                         (oopp0 : :fixnum) (oopp1 : :fixnum)) => :list
  (let* ((base  (list (cons tok0 tok1) (cons plan0 plan1)))
         (witho (if (and (fx>= oopp0 0) (fx>= oopp1 0))
                  (cons (cons oopp0 oopp1) base)
                  base))
         (ple-p (gpu-prog-ple-slot-pair prog)))
    (if (and (pair? ple-p)
             (fixnum? (car ple-p)) (fixnum? (cdr ple-p))
             (fx>= (car ple-p) 0) (fx>= (cdr ple-p) 0)
             (not (fx= (car ple-p) (cdr ple-p)))
             (not (or (fx= (car ple-p) tok1) (fx= (car ple-p) plan1) (fx= (car ple-p) oopp1)
                      (fx= (cdr ple-p) tok0) (fx= (cdr ple-p) plan0) (fx= (cdr ple-p) oopp0))))
      (cons ple-p witho)
      witho)))

(def (%prewarm-prewired-moe-tapes-impl! prog (tenc : graph-tape-encoder) drv
                                        with-super32-fn batch-cap-fn clone-eligible?-fn
                                        (cs32-opt #f)
                                        (fast-warm? : :boolean := #f)) => :fixnum
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (lays (pre-wired-expert-slab-driver-layers drv))
         (nl   (if (vector? lays) (vector-length lays) 0)))
    (if (or (fx<= nops 0) (fx<= nl 0))
      0
      (let* ((inram?  (and (pre-wired-expert-slab-driver-inram-strided? drv) #t))
             (leg-cap (wave-gov-prewarm-batch-cap
                        #t #f (gpu-prog-batch-cap prog) 1
                        (:- (.@ WaveExecutionGovernorSpec. prewarm-max-batch-prewired) :fixnum)
                        (:- (.@ WaveExecutionGovernorSpec. prewarm-max-batch-monolithic) :fixnum)))
             (pre-cap (batch-cap-fn inram? 1024 leg-cap))
             (tok-cap (if (and inram? (oopp-prefill-enabled?)) (fxmax 2048 pre-cap) pre-cap))
             (mt-cap  (if inram? (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv)) pre-cap))
             (mh      (let ((m (gpu-program-max-moe-h prog))) (if (fx> m 0) m 4096)))
             (need-mt (fx* mt-cap 8 mh 4))
             (lay0    (:- (vector-ref lays 0) pre-wired-slab-layer))
             (cs32    (and (certified-super32-bank? cs32-opt) (:- cs32-opt certified-super32-bank)))
             (ncmp    0))
        (gpu-prog-ensure-batch-capacity! prog tok-cap)
        (when (fx> need-mt (gpu-program-moe-tmp-bytes prog))
          (let ((old (gpu-program-moe-tmp-buf prog)) (nb (gpu-prog-alloc-raw-buf! prog need-mt 1)))
            (set! (gpu-program-moe-tmp-buf prog) nb) (set! (gpu-program-moe-tmp-bytes prog) need-mt)
            (when (fx>= old 0) (gpu-prog-free-buf! prog old))))
        (let ((old-lin  (gpu-program-last-plan-linear? prog))
              (old-slot (:- (gpu-program-stage-slot prog) :fixnum))
              (old-save (gpu-program-wave-save-recur-in? prog))
              (old-ro   (gpu-program-wave-gdn-readonly? prog)))
          (dynamic-wind
            void
            (lambda ()
              (if inram?
                (let ((compile-inram-spec!
                        (lambda (bw lin? lm-last? pos-h)
                          (let ((body
                                  (lambda ()
                                    (set! (gpu-program-last-plan-linear? prog) lin?)
                                    (graph-tape-compile-or-patch-concurrent-range! tenc 0 (pre-wired-slab-layer-moe-gu-op lay0) bw pos-h #f 0)
                                    (set! ncmp (fx+ ncmp 1))
                                    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                                      (let* ((lay   (:- (vector-ref lays i) pre-wired-slab-layer))
                                             (mlo   (pre-wired-slab-layer-merge-lo lay))
                                             (last? (fx= (fx+ i 1) nl)))
                                        (if (not last?)
                                          (let ((ngu (pre-wired-slab-layer-moe-gu-op (:- (vector-ref lays (fx+ i 1)) pre-wired-slab-layer))))
                                            (graph-tape-compile-or-patch-concurrent-range! tenc mlo ngu bw pos-h #f 0)
                                            (set! ncmp (fx+ ncmp 1)))
                                          (begin
                                            (graph-tape-compile-or-patch-concurrent-range! tenc mlo nops bw pos-h lm-last? 0)
                                            (set! ncmp (fx+ ncmp 1))
                                            (when (and lm-last? (fx= bw 1) (fx> nops 1))
                                              (graph-tape-compile-or-patch-concurrent-range! tenc mlo (fx- nops 1) 1 pos-h #f 0)
                                              (set! ncmp (fx+ ncmp 1))))))))))
                            (if cs32
                              (with-super32-fn cs32 tenc lm-last? lin? bw pos-h body)
                              (%with-prewarm-presubmit-sync! tenc nops bw pos-h lm-last? body))))))
                  (gpu-prog-set-stage-slot! prog 0)
                  (set! (gpu-program-wave-save-recur-in? prog) #f)
                  (set! (gpu-program-wave-gdn-readonly? prog) 0)
                  (let ((dec-pos   (inram-prewarm-decode-positions (and cs32 #t) fast-warm?))
                        (dec-specs (if fast-warm?
                                     '((1 #f #t) (1 #t #t) (2 #f #t) (4 #f #t) (8 #f #t))
                                     '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t)))))
                    (for-each
                      (lambda (pos-h)
                        (for-each
                          (lambda (spec)
                            (compile-inram-spec! (car spec) (cadr spec) (caddr spec) pos-h))
                          dec-specs))
                      dec-pos))
                  (unless fast-warm?
                    (let ((sk-horizons (if (or (gpu-prog-has-recurrent? prog) (not cs32)) '(2048) '(1536 2048))))
                      (for-each
                        (lambda (pos-h)
                          (for-each
                            (lambda (spec)
                              (compile-inram-spec! (car spec) (cadr spec) (caddr spec) pos-h))
                            (if (fx>= pos-h 2048)
                              '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t))
                              '((1 #f #t) (2 #f #t) (4 #f #t) (8 #f #t)))))
                        sk-horizons)))
                  (when (and (not fast-warm?) (oopp-prefill-enabled?))
                    (oopp-prewarm-psos! prog)
                    (let ((old-comp? (and (gpu-prog-oopp-compacted? prog) #t))
                          (gg-cap-c  (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv))))
                      (dynamic-wind
                        (lambda () (gpu-prog-set-oopp-compacted! prog #t))
                        (lambda ()
                          (for-each
                            (lambda (pos-h)
                              (for-each
                                (lambda (spec)
                                  (compile-inram-spec! (car spec) (cadr spec) (caddr spec) pos-h))
                                '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t)))
                              (for-each
                                (lambda (pb)
                                  (when (fx<= pb gg-cap-c)
                                    (compile-inram-spec! pb #t #f pos-h)
                                    (when (fx= pb 1)
                                      (compile-inram-spec! 1 #f #f pos-h))))
                                '(1 2 4 8 16 32 64 128)))
                            (inram-prewarm-compacted-positions)))
                        (lambda () (gpu-prog-set-oopp-compacted! prog old-comp?)))))
                  (when (gpu-prog-has-recurrent? prog)
                    (let ((rec-ros   (if fast-warm? '(0 1) '(0 1 2)))
                          (rec-pos   (if fast-warm? '(0 256) '(0 256 1088 2048)))
                          (rec-bws   (if fast-warm? '(2 4) '(2 4 8 16))))
                      (let ((compile-rec-band!
                              (lambda ()
                                (for-each
                                  (lambda (ro)
                                    (set! (gpu-program-wave-save-recur-in? prog) #t)
                                    (set! (gpu-program-wave-gdn-readonly? prog) ro)
                                    (for-each
                                      (lambda (pos-h)
                                        (for-each
                                          (lambda (bw)
                                            (compile-inram-spec! bw #f #t pos-h))
                                          rec-bws))
                                      rec-pos))
                                  rec-ros))))
                        (compile-rec-band!)
                        (when (and (not fast-warm?) (oopp-prefill-enabled?))
                          (let ((old-comp? (and (gpu-prog-oopp-compacted? prog) #t)))
                            (dynamic-wind
                              (lambda () (gpu-prog-set-oopp-compacted! prog #t))
                              compile-rec-band!
                              (lambda () (gpu-prog-set-oopp-compacted! prog old-comp?)))))
                        (set! (gpu-program-wave-save-recur-in? prog) #f)
                        (set! (gpu-program-wave-gdn-readonly? prog) 0))))
                  (let ((gg-cap (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv)))
                        (pf-pos (inram-shortlist-prewarm-positions (and cs32 #t)))
                        (pf-bws (if fast-warm?
                                  '(64 256 512)
                                  '(1 2 4 8 16 32 64 128 256 512 1024 2048))))
                    (for-each
                      (lambda (pb)
                        (when (fx<= pb gg-cap)
                          (compile-inram-spec! pb #t #f 0)
                          (when (fx= pb 1)
                            (compile-inram-spec! 1 #f #f 0))
                          (when (and (not fast-warm?) (fx<= pb 64))
                            (for-each
                              (lambda (pos-h)
                                (when (fx> pos-h 0)
                                  (compile-inram-spec! pb #t #f pos-h)
                                  (when (fx= pb 1)
                                    (compile-inram-spec! 1 #f #f pos-h))))
                              pf-pos))
                          (when (and (not fast-warm?) (fx>= pb 128) (fx<= pb 512))
                            (compile-inram-spec! pb #t #f 256))
                          (when (and (fx>= pb 16) (fx<= pb 1024))
                            (compile-inram-spec! pb #f #t 0)
                            (when (and (not fast-warm?) cs32)
                              (compile-inram-spec! pb #f #t 256)))))
                      pf-bws))
                  (gpu-prog-set-stage-slot! prog 0)
                  (let* ((rb0   (gpu-prog-runtime-bufs prog))
                         (tok0  (:- (vector-ref rb0 0) :fixnum))
                         (plan0 (:- (vector-ref rb0 1) :fixnum))
                         (oopp0 (:- (vector-ref rb0 8) :fixnum)))
                    (gpu-prog-set-stage-slot! prog 1)
                    (let* ((rb1   (gpu-prog-runtime-bufs prog))
                           (tok1  (:- (vector-ref rb1 0) :fixnum))
                           (plan1 (:- (vector-ref rb1 1) :fixnum))
                           (oopp1 (:- (vector-ref rb1 8) :fixnum))
                           (ht    (graph-tape-encoder-tape-cache tenc))
                           (swaps (%slot-rebind-swaps prog tok0 tok1 plan0 plan1 oopp0 oopp1))
                           (to-add '()))
                      (hash-for-each
                        (lambda (k tpl)
                          (when (and (clone-eligible?-fn k tok0)
                                     (compiled-tape-template? tpl)
                                     (tape-handle-rebind-admissible?
                                       (compiled-tape-template-n-dispatches tpl)
                                       (u8vector-length (compiled-tape-template-tape-u8 tpl))
                                       tok0 tok1 plan0 plan1 oopp0 oopp1))
                            (let ((k1 (let rep ((xs k) (i 0))
                                        (cond ((null? xs) '())
                                              ((fx= i 12) (cons tok1 (cdr xs)))
                                              (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                              (unless (hash-get ht k1)
                                (set! to-add
                                  (cons (cons k1 (graph-tape-clone-template-with-dag! tpl swaps))
                                        to-add))))))
                        ht)
                      (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) to-add)))
                  (gpu-prog-set-stage-slot! prog 0)
                  (let* ((ind-pos    (inram-prewarm-decode-positions (and cs32 #t) fast-warm?))
                         (sk-ind-pos (if fast-warm? '() (if (or (gpu-prog-has-recurrent? prog) (not cs32)) '(2048) '(1536 2048))))
                         (ind-bws    (if fast-warm? '(1 2 4 8 12 16) '(1 2 3 4 5 6 7 8 10 12 16)))
                         (sk-bws     '(1 2 4 8))
                         (prewarm-ind-band!
                           (lambda (pos-list bws)
                             (for-each
                               (lambda (pos-h)
                                 (for-each
                                   (lambda (bw)
                                     (let ((compile-one!
                                             (lambda (lin?)
                                               (let ((body (lambda ()
                                                             (set! (gpu-program-last-plan-linear? prog) lin?)
                                                             (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache! drv tenc (list bw) (list pos-h)))))))
                                                 (if cs32
                                                   (with-super32-fn cs32 tenc #t lin? bw pos-h body)
                                                   (%with-prewarm-presubmit-sync! tenc nops bw pos-h #t body))))))
                                       (compile-one! #f)
                                       (when (and (fx>= bw 1) (fx<= bw 8))
                                         (compile-one! #t))))
                                   bws))
                               pos-list))))
                    (prewarm-ind-band! ind-pos ind-bws)
                    (when (pair? sk-ind-pos)
                      (prewarm-ind-band! sk-ind-pos sk-bws))
                    (dynamic-wind
                      void
                      (lambda ()
                        (let ((pf-sk-pos (inram-shortlist-prewarm-positions (and cs32 #t))))
                          (gpu-prog-set-stage-slot! prog 0)
                          (for-each
                            (lambda (pos-h)
                              (for-each
                                (lambda (bw)
                                  (when (inram-ind-cache-prefill-width? #t bw)
                                    (let ((body (lambda ()
                                                  (set! (gpu-program-last-plan-linear? prog) #t)
                                                  (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                         drv tenc (list bw) (list pos-h)
                                                                         lm?: #f certs-opt: '(zero-ulp-exact)))))))
                                      (if cs32
                                        (with-super32-fn cs32 tenc #f #t bw pos-h body)
                                        (%with-prewarm-presubmit-sync! tenc nops bw pos-h #f body)))
                                    (when (fx<= bw 8)
                                      (let ((body-t (lambda ()
                                                      (set! (gpu-program-last-plan-linear? prog) #t)
                                                      (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                             drv tenc (list bw) (list pos-h)
                                                                             lm?: #t certs-opt: '(zero-ulp-exact)))))))
                                        (if cs32
                                          (with-super32-fn cs32 tenc #t #t bw pos-h body-t)
                                          (%with-prewarm-presubmit-sync! tenc nops bw pos-h #t body-t))))))
                                (if (fx= pos-h 0) '(1 2 4 8 16 32 64) '(1 2 4 8 16))))
                            pf-sk-pos)
                          (let* ((foc (pre-wired-expert-slab-driver-residency-stratum drv))
                                 (irx (and (pre-wired-residency-stratum-ctx? foc)
                                           (pre-wired-residency-stratum-ctx-inram-strided foc)))
                                 (iht (and (pre-wired-inram-strided-ctx? irx)
                                           (pre-wired-inram-strided-ctx-ind-cache irx))))
                            (when (hash-table? iht)
                              (gpu-prog-set-stage-slot! prog 0)
                              (let* ((rb0   (gpu-prog-runtime-bufs prog))
                                     (tok0  (:- (vector-ref rb0 0) :fixnum))
                                     (plan0 (:- (vector-ref rb0 1) :fixnum))
                                     (oopp0 (:- (vector-ref rb0 8) :fixnum)))
                                (gpu-prog-set-stage-slot! prog 1)
                                (let* ((rb1   (gpu-prog-runtime-bufs prog))
                                       (tok1  (:- (vector-ref rb1 0) :fixnum))
                                       (plan1 (:- (vector-ref rb1 1) :fixnum))
                                       (oopp1 (:- (vector-ref rb1 8) :fixnum))
                                       (swaps (%slot-rebind-swaps prog tok0 tok1 plan0 plan1 oopp0 oopp1))
                                       (to-add '()))
                                  (hash-for-each
                                    (lambda (k ent)
                                      (when (and (list? k) (fx>= (length k) 27) (vector? ent) (fx>= (vector-length ent) 5))
                                        (let ((bw     (list-ref k 1))
                                              (lm?    (list-ref k 4))
                                              (fl-sp  (list-ref k 7))
                                              (comp?  (list-ref k 10))
                                              (lin?   (list-ref k 13))
                                              (sl-buf (list-ref k 17))
                                              (tokb   (list-ref k 22))
                                              (planb  (list-ref k 23))
                                              (u8     (vector-ref ent 0))
                                              (nd     (vector-ref ent 1)))
                                          (when (and (fixnum? bw) (boolean? lm?) (fixnum? fl-sp)
                                                     (boolean? comp?) (boolean? lin?) (fixnum? sl-buf)
                                                     (fixnum? tokb) (fixnum? planb)
                                                     (u8vector? u8) (fixnum? nd)
                                                     (inram-ind-cache-stage-slot-clone-key-admissible?
                                                       bw lm? comp? lin? fl-sp sl-buf tokb planb tok0 plan0)
                                                     (tape-handle-rebind-admissible?
                                                       nd (u8vector-length u8) tok0 tok1 plan0 plan1 oopp0 oopp1))
                                            (let ((k1 (let rep ((xs k) (i 0))
                                                        (cond ((null? xs) '())
                                                              ((fx= i 22) (cons tok1 (rep (cdr xs) (fx+ i 1))))
                                                              ((fx= i 23) (cons plan1 (rep (cdr xs) (fx+ i 1))))
                                                              ((and (fx= i 25) (fx>= oopp0 0) (fx>= oopp1 0) (fx= (car xs) oopp0))
                                                               (cons oopp1 (rep (cdr xs) (fx+ i 1))))
                                                              (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                                              (unless (hash-get iht k1)
                                                (set! to-add
                                                  (cons (cons k1 (vector (clone-raw-tape-u8-rebind-handles u8 nd swaps)
                                                                         nd (vector-ref ent 2) (vector-ref ent 3)
                                                                         (vector-ref ent 4)))
                                                        to-add))))))))
                                    iht)
                                  (for-each (lambda (p) (hash-put! iht (car p) (cdr p))) to-add)))))))
                      (lambda ()
                        (gpu-prog-set-stage-slot! prog 0)))
                    (when (inram-ind-cache-b1-pruner-admissible? #t nops)
                      (for-each
                        (lambda (pos-h)
                          (for-each
                            (lambda (lin?)
                              (for-each
                                (lambda (rlm?)
                                  (let ((body (lambda ()
                                                (set! (gpu-program-last-plan-linear? prog) lin?)
                                                (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                       drv tenc '(1) (list pos-h)
                                                                       lm?: #f op-end-opt: (fx- nops 1)
                                                                       certs-opt: '(zero-ulp-exact)))))))
                                    (if cs32
                                      (with-super32-fn cs32 tenc rlm? lin? 1 pos-h body)
                                      (%with-prewarm-presubmit-sync! tenc nops 1 pos-h rlm? body))))
                                '(#f #t)))
                            '(#f #t)))
                        (inram-shortlist-prewarm-positions (and cs32 #t))))
                    ;; Prewarm `B >= 17` cached AMX MoE prefill templates + `stage-slot 0 -> 1` clone
                    ;; so Turn-1 TTFT and streaming slot flips hit warm cache (`< 0.1 ms` vs `~210 ms`).
                    (let* ((gg-cap-pf (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv)))
                           (pf-ws     (filter (lambda (w) (fx<= w gg-cap-pf))
                                              (if fast-warm? '(64) '(64 128 256)))))
                      (when (pair? pf-ws)
                        (set! (gpu-program-last-plan-linear? prog) #t)
                        (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-coal-pf-cache!
                                               drv tenc pf-ws pos0: 0)))))
                    (when (and (not fast-warm?) (oopp-prefill-enabled?))
                      (let ((old-comp? (and (gpu-prog-oopp-compacted? prog) #t)))
                        (dynamic-wind
                          (lambda () (gpu-prog-set-oopp-compacted! prog #t))
                          (lambda ()
                            (let ((c-pos (inram-prewarm-compacted-positions)))
                              (prewarm-ind-band! c-pos ind-bws)
                              (for-each
                                (lambda (pos-h)
                                  (for-each
                                    (lambda (bw)
                                      (when (inram-ind-cache-prefill-width? #t bw)
                                        (let ((body (lambda ()
                                                      (set! (gpu-program-last-plan-linear? prog) #t)
                                                      (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                             drv tenc (list bw) (list pos-h)
                                                                             lm?: #f certs-opt: '(zero-ulp-exact)))))))
                                          (if cs32
                                            (with-super32-fn cs32 tenc #f #t bw pos-h body)
                                            (%with-prewarm-presubmit-sync! tenc nops bw pos-h #f body)))))
                                    '(1 2 4 8 16)))
                                c-pos)))
                          (lambda () (gpu-prog-set-oopp-compacted! prog old-comp?)))))))
                (begin
                (for-each
                  (lambda (spec)
                    (let* ((bw (car spec)) (lin? (cadr spec)) (lm-last? (caddr spec))
                           (body
                             (lambda ()
                               (set! (gpu-program-last-plan-linear? prog) lin?)
                               (graph-tape-compile-or-patch-concurrent-range! tenc 0 (pre-wired-slab-layer-router-end lay0) bw 0 #f 0)
                               (set! ncmp (fx+ ncmp 1))
                               (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                                 (let* ((lay  (:- (vector-ref lays i) pre-wired-slab-layer))
                                        (dlo  (pre-wired-slab-layer-dense-lo lay))
                                        (dhi  (pre-wired-slab-layer-dense-hi lay))
                                        (last? (and lm-last? (fx= (fx+ i 1) nl)))
                                        (tend (if (fx= (fx+ i 1) nl) nops (pre-wired-slab-layer-router-end (:- (vector-ref lays (fx+ i 1)) pre-wired-slab-layer)))))
                                   (when (fx< dlo dhi)
                                     (graph-tape-compile-or-patch-concurrent-range! tenc dlo dhi bw 0 #f 0)
                                     (set! ncmp (fx+ ncmp 1)))
                                   (graph-tape-compile-or-patch-concurrent-range! tenc (pre-wired-slab-layer-merge-lo lay) tend bw 0 last? 0)
                                   (set! ncmp (fx+ ncmp 1))
                                   (when lm-last?
                                     (when (fx= i 0)
                                       (graph-tape-compile-or-patch-concurrent-range! tenc 0 (pre-wired-slab-layer-moe-gu-op lay) bw 0 #f 0)
                                       (set! ncmp (fx+ ncmp 1)))
                                     (if (fx< (fx+ i 1) nl)
                                       (let ((ngu (pre-wired-slab-layer-moe-gu-op (:- (vector-ref lays (fx+ i 1)) pre-wired-slab-layer))))
                                         (graph-tape-compile-or-patch-concurrent-range! tenc (pre-wired-slab-layer-merge-lo lay) ngu bw 0 #f 0)
                                         (set! ncmp (fx+ ncmp 1)))
                                       (when (and (fx= bw 1) (fx> nops 1))
                                         (graph-tape-compile-or-patch-concurrent-range! tenc (pre-wired-slab-layer-merge-lo lay) (fx- nops 1) 1 0 #f 0)
                                         (set! ncmp (fx+ ncmp 1))))))))))
                      (if cs32
                        (begin
                          (with-super32-fn cs32 tenc lm-last? lin? bw 0 body)
                          (when (and lm-last? (or (fx<= bw 8) (fx= bw 10) (fx= bw 12) (fx= bw 16)))
                            (for-each
                              (lambda (ph) (with-super32-fn cs32 tenc lm-last? lin? bw ph body))
                              '(256 400 1088 1536))))
                        (body))))
                  '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t) (16 #f #f) (32 #f #f) (32 #f #t) (64 #f #f) (64 #f #t)))
                ;; Over-RAM `stage-slot 0 -> 1` template clone + compile-only `sb-cache` prewarm:
                ;; eliminates `47-97 ms` Turn-1 Wave-0 & Wave-1 Over-RAM superblock compile stalls!
                (gpu-prog-set-stage-slot! prog 0)
                (let* ((rb0   (gpu-prog-runtime-bufs prog))
                       (tok0  (:- (vector-ref rb0 0) :fixnum))
                       (plan0 (:- (vector-ref rb0 1) :fixnum))
                       (oopp0 (:- (vector-ref rb0 8) :fixnum)))
                  (gpu-prog-set-stage-slot! prog 1)
                  (let* ((rb1   (gpu-prog-runtime-bufs prog))
                         (tok1  (:- (vector-ref rb1 0) :fixnum))
                         (plan1 (:- (vector-ref rb1 1) :fixnum))
                         (oopp1 (:- (vector-ref rb1 8) :fixnum))
                         (ht    (graph-tape-encoder-tape-cache tenc))
                         (swaps (%slot-rebind-swaps prog tok0 tok1 plan0 plan1 oopp0 oopp1))
                         (to-add '()))
                    (hash-for-each
                      (lambda (k tpl)
                        (when (and (clone-eligible?-fn k tok0)
                                   (compiled-tape-template? tpl)
                                   (tape-handle-rebind-admissible?
                                     (compiled-tape-template-n-dispatches tpl)
                                     (u8vector-length (compiled-tape-template-tape-u8 tpl))
                                     tok0 tok1 plan0 plan1 oopp0 oopp1))
                          (let ((k1 (let rep ((xs k) (i 0))
                                      (cond ((null? xs) '())
                                            ((fx= i 12) (cons tok1 (cdr xs)))
                                            (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                            (unless (hash-get ht k1)
                              (set! to-add (cons (cons k1 (graph-tape-clone-template-with-dag! tpl swaps)) to-add))))))
                      ht)
                    (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) to-add)))
                (gpu-prog-set-stage-slot! prog 0)
                (let* ((sb-ws (if fast-warm? '(1 2) '(1 2 4)))
                       (fl0   (pre-wired-expert-slab-driver-mass-floor-q16 drv))
                       (stg   (pre-wired-expert-slab-driver-staging drv))
                       (itbl  (and (pre-wired-transient-staging? stg)
                                   (pre-wired-transient-staging-ind-table stg)))
                       (sup   (pre-wired-expert-slab-driver-split-up drv))
                       (stbl  (and (pre-wired-split-up-staging? sup)
                                   (pre-wired-split-up-staging-ind-table sup))))
                  (when (expert-slab-ind-table? itbl)
                    (set! (gpu-program-last-plan-linear? prog) #f)
                    (set! ncmp (fx+ ncmp
                                    (expert-slab-ind-prewarm-sb-cache!
                                      itbl prog tenc lays sb-ws 0 nops 0 #t 0 fl0 fl0 #f
                                      pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op
                                      pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm
                                      pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w
                                      pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym
                                      pre-wired-slab-layer-H pre-wired-slab-layer-ff-e
                                      pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k
                                      pre-wired-slab-layer-act-kind))))
                  (when (expert-slab-split-ind-table? stbl)
                    (set! (gpu-program-last-plan-linear? prog) #f)
                    (set! ncmp (fx+ ncmp
                                    (expert-slab-split-ind-prewarm-sb-cache!
                                      stbl prog tenc lays sb-ws 0 nops 0 #t 0 fl0 fl0 1
                                      pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op
                                      pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm
                                      pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w
                                      pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym
                                      pre-wired-slab-layer-H pre-wired-slab-layer-ff-e
                                      pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k
                                      pre-wired-slab-layer-act-kind))))))))
            (lambda ()
              (gpu-prog-set-stage-slot! prog old-slot)
              (set! (gpu-program-wave-save-recur-in? prog) old-save)
              (set! (gpu-program-wave-gdn-readonly? prog) old-ro)
              (set! (gpu-program-last-plan-linear? prog) old-lin))))
        ncmp))))
