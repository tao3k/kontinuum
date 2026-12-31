;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Split-Indirect superblock tape compilation and floor patching.

(import (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!
                 tape-record-set-concurrent! +gpu-disp-barrier+
                 u8-ref-u32-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-node-reads dag-node-writes dag-node-hard-fence?
                 dag-extract-conservative-node
                 dag-compile-concurrent-blocks-with-marks!
                 dag-concurrent-profitable?
                 dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy
                 pack-split-ind-bk-with-ucap)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-b1-effective-floor-q16 bounded-kl-effective-k-min
                 single-cb-mode-b-block-outcome current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-lookup-slot)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 coalesce-res-1cb-mode-bits)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 live-single-cb-mode-a-cert-admissible?
                 live-recurrent-split-single-cb-admissible?
                 live-recurrent-split-single-cb-batch-admissible?
                 split-ind-row-floor-q16
                 live-recurrent-split-checkpointed-mode-b-admissible?
                 overram-linear-checkpointed-mode-b-admissible?
                 live-recurrent-split-recovery-bounds
                 ics-bkl-mode-b-max-layer-misses
                 split-ind-bailout-cooldown split-ind-rate-gated-bailout?
                 split-ind-next-consec-clean split-ind-wave-end-cooldown
                 split-ind-oopp-sb-cache-admissible?
                 split-ind-batch-cold-compile-observed?
                 split-ind-root-row
                 SlabConvergencePolicy.)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-single-cb-superblock-layers wave-gov-single-cb-max-layer-misses)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-bkl-single-cb-min-cap-pct)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss"
        "./expert-slab-split-ind-core.ss")

(export #t)

(declare (block) (standard-bindings) (extended-bindings))
(def (%assemble-sb-core!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum) (root-b : :fixnum)
       (want-ig? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (let* ((cnt     (fx+ (fx- e s) 1))
         (entries (expert-slab-split-ind-table-moe-entry-ops tbl))
         (ends    (expert-slab-split-ind-table-layer-end-ops tbl))
         (p-gu-v  (expert-slab-split-ind-table-pso-gu-ind-v tbl))
         (p-dn-v  (expert-slab-split-ind-table-pso-dn-ind-v tbl))
         (p-guc-v (expert-slab-split-ind-table-pso-gu-cmp-v tbl))
         (p-dnc-v (expert-slab-split-ind-table-pso-dn-cmp-v tbl))
         (p-plan  (expert-slab-split-ind-table-pso-plan tbl))
         (p-ag    (expert-slab-split-ind-table-pso-args-gate tbl))
         (lay0    (vector-ref lvec s))
         (need-mt (* B (:- (lay-K-fn lay0) :fixnum) (:- (lay-H-fn lay0) :fixnum) 4))
         (_mt     (when (and (fx>= B 9) (expert-slab-split-ind-table-gg-1cb-ready? tbl)
                             (< (gpu-program-moe-tmp-bytes prog) need-mt))
                    (gpu-prog-ensure-moe-tmp-bytes! prog need-mt)))
         (bkt-id  (gpu-program-moe-buckets-buf prog))
         (ymp-id  (gpu-program-moe-tmp-buf prog))
         (use-gg? (and (fx>= B 9)
                       (expert-slab-split-ind-table-gg-1cb-ready? tbl)
                       (fx>= bkt-id 0) (fx>= ymp-id 0)
                       (>= (gpu-program-moe-tmp-bytes prog) need-mt)))
         (use-ig?  (and want-ig? (expert-slab-split-ind-table-ind-gate-ready? tbl)))
         (use-cmp? (and use-ig? (not use-gg?) (expert-slab-split-ind-table-compact-plan-ready? tbl)))
         (cross-fuse? (and use-ig? use-cmp?))
         (use-conc? (wavefront-inram-concurrent-dag-enabled?))
         (moe-nd  (cond ((and use-gg? use-ig?) 5) (use-gg? 4) (use-ig? 3) (else 2)))
         (gbufs   (expert-slab-split-ind-table-e2addr-g-bufs tbl))
         (ubufs   (expert-slab-split-ind-table-e2addr-u-bufs tbl))
         (dbufs   (expert-slab-split-ind-table-e2addr-d-bufs tbl))
         (wbufs   (expert-slab-split-ind-table-eff-w-bufs tbl))
         (h-mf    (%h-dev (expert-slab-split-ind-table-miss-flag-buf tbl)))
         (h-res   (%h-dev (expert-slab-split-ind-table-b-res tbl)))
         (h-sres  (%h-dev (expert-slab-split-ind-table-save-res-buf tbl)))
         (h-asrc  (if use-ig? (%h-dev (expert-slab-split-ind-table-args-src-buf tbl)) 0))
         (h-alive (if use-ig? (%h-dev (expert-slab-split-ind-table-args-live-buf tbl)) 0))
         (h-kbk   (if use-cmp? (%h-dev (expert-slab-split-ind-table-kept-bk-buf tbl)) 0))
         (h-rkr   (if use-cmp? (%h-dev (expert-slab-split-ind-table-row-kept-buf tbl)) 0))
         (rb      (expert-slab-split-ind-table-res-bytes tbl))
         (max-b   (expert-slab-split-ind-table-max-ind-b tbl))
         (b-rb    (fx* B rb))
         (l-str   (fx* max-b rb))
         (segs    '())
         (tot-nd  (if use-ig? 2 1)))
    (let lp ((k 0) (cur-op blk-lo))
      (if (fx>= k cnt)
        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op blk-hi B pos0 blk-lm? akb)))
          (let ((last-li (:- (lay-idx-fn (vector-ref lvec e)) :fixnum)))
            (set! segs (cons (vector 'seg-post tu8 nd last-li) segs))
            (set! tot-nd (fx+ tot-nd nd))))
        (let* ((lay   (vector-ref lvec (fx+ s k)))
               (li    (:- (lay-idx-fn lay) :fixnum))
               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
               (mlo   (:- (lay-merge-lo-fn lay) :fixnum))
               (me    (s32vector-ref entries li)))
          (if (and (not use-ig?) (fx>= me cur-op) (fx< me gu-op))
            (begin
              (when (fx> me cur-op)
                (let-values (((u1 n1 _s1) (graph-tape-compile-or-patch-range! enc cur-op me B pos0 #f akb)))
                  (set! segs (cons (vector 'seg u1 n1) segs)) (set! tot-nd (fx+ tot-nd n1))))
              (set! segs (cons (vector 'svx li) segs)) (set! tot-nd (fx+ tot-nd 1))
              (let-values (((u2 n2 _s2) (graph-tape-compile-or-patch-range! enc me gu-op B pos0 #f akb)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg u2 n2) segs)))
                (set! tot-nd (fx+ tot-nd (fx+ n2 moe-nd)))))
            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
              (let ((prev-li (if (fx> k 0) (:- (lay-idx-fn (vector-ref lvec (fx+ s (fx- k 1)))) :fixnum) -1)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg-pre tu8 nd li prev-li) segs))))
              (set! tot-nd (fx+ tot-nd (fx+ nd moe-nd)))))
          (if (fx< (fx+ k 1) cnt)
            (let ((le (s32vector-ref ends li)))
              (if (and (not cross-fuse?) (fx> le mlo) (fx<= le blk-hi))
                (let-values (((u3 n3 _s3) (graph-tape-compile-or-patch-range! enc mlo le B pos0 #f akb)))
                  (set! segs (cons (vector 'mark (fx+ k 1)) (cons (vector 'seg-post u3 n3 li) segs)))
                  (set! tot-nd (fx+ tot-nd n3))
                  (lp (fx+ k 1) le))
                (begin
                  (set! segs (cons (vector 'mark (fx+ k 1)) segs))
                  (lp (fx+ k 1) mlo))))
            (lp (fx+ k 1) mlo)))))
    (let* ((tape    (%ensure-tape! tbl (fx+ tot-nd 16)))
           (dnodes  (if use-conc? (make-vector (fx+ tot-nd 16) #f) #f))
           (cur     0) (p0-acc '()) (p1-acc '()) (fl-acc '())
           (sd-v    (make-s32vector cnt (if use-ig? 2 1)))
           (ok-tpl? #t) (ok-g? #t))
      (pack-gpu-dispatch-256b! tape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
      (when dnodes (vector-set! dnodes 0 (make-dag-node '() '() #t)))
      (if use-ig?
        (begin
          (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ (expert-slab-split-ind-table-pso-args-init tbl) 1 1 1 256 1 1
            (list (list 0 h-asrc) (list 1 h-alive))
            (list (list 2 0)))
          (when dnodes (vector-set! dnodes 1 (make-dag-node '() '() #t)))
          (set! cur 2))
        (set! cur 1))
      (for-each
        (lambda (it)
          (when ok-g?
            (case (vector-ref it 0)
              ((mark)
               (s32vector-set! sd-v (vector-ref it 1) cur))
              ((seg seg-pre seg-post)
               (let* ((pre?    (eq? (vector-ref it 0) 'seg-pre))
                      (post?   (eq? (vector-ref it 0) 'seg-post))
                      (seg-li  (if (or pre? post?) (:- (vector-ref it 3) :fixnum) -1))
                      (su      (vector-ref it 1))
                      (nd      (vector-ref it 2)))
                 (when (fx> nd 0)
                   (let ((boff (fx* cur +dev-disp-bytes+))
                         (snv  (and dnodes (graph-tape-dag-lookup su))))
                     (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) tape boff)
                     (unless (%patch-seg-recurrent-gates! tbl B tape boff nd h-mf)
                       (set! ok-g? #f))
                     (when (and ok-g? dnodes)
                       (let* ((prev-li (if (and pre? (fx>= (vector-length it) 5)) (:- (vector-ref it 4) :fixnum) -1))
                              (al-extra
                                (cond
                                  ((and pre? use-ig?)
                                   (let ((a-cur (make-dag-access h-alive (fx* 2 seg-li))))
                                     (if (fx>= prev-li 0)
                                       (list a-cur (make-dag-access h-alive (fx+ (fx* 2 prev-li) 1)))
                                       (list a-cur))))
                                  ((and post? use-ig?)
                                   (list (make-dag-access h-alive (fx+ (fx* 2 seg-li) 1))))
                                  (else '()))))
                         (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                           (let ((dn0 (if (and (vector? snv) (fx< j (vector-length snv)))
                                        (vector-ref snv j)
                                        (dag-extract-conservative-node tape (fx+ cur j)))))
                             (vector-set! dnodes (fx+ cur j)
                               (if (and (pair? al-extra) (not (dag-node-hard-fence? dn0)))
                                 (make-dag-node (append al-extra (dag-node-reads dn0))
                                                (dag-node-writes dn0) #f)
                                 dn0))))))
                     (when (and ok-g? ok-tpl?)
                       (let ((tpl (%find-seg-tpl enc su)))
                         (if tpl
                           (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                 (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                             (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                               (set! p0-acc (cons (fx+ boff (u32vector-ref v0 j)) p0-acc)))
                             (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                               (set! p1-acc (cons (fx+ boff (u32vector-ref v1 j)) p1-acc))))
                           (set! ok-tpl? #f))))
                     (set! cur (fx+ cur nd))))))
              ((svx)
               (pack-gpu-dispatch-256b! tape cur +dev-disp-blit-copy+ 0 b-rb 0 0 0 0 0
                 (list (list 0 h-res 0) (list 1 h-sres (fx* (vector-ref it 1) l-str))) '())
               (when dnodes (vector-set! dnodes cur (make-dag-node '() '() #t)))
               (set! cur (fx+ cur 1)))
              ((moe)
               (let* ((lay  (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                      (H    (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                      (E    (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum))
                      (act  (:- (lay-act-fn lay) :fixnum))
                      (kmin (fxmax 1 (fxmin K kmin-root)))
                      (mpk  (fxior (fxarithmetic-shift-left li 16)
                                   (fxior (fxarithmetic-shift-left (fxand kmin 255) 8)
                                          (fxior (fxarithmetic-shift-left (fxand root-b 63) 2)
                                                 (fxand act 3)))))
                      (h-e2g (%h-dev (s32vector-ref gbufs li)))
                      (h-e2u (%h-dev (s32vector-ref ubufs li)))
                      (h-e2d (%h-dev (s32vector-ref dbufs li)))
                      (h-ew  (%h-dev (s32vector-ref wbufs li)))
                      (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                      (h-tw  (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                      (h-hm  (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                      (h-ma  (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                      (h-ym  (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                      (al-pre  (and use-ig? (make-dag-access h-alive (fx* 2 li))))
                      (al-post (and use-ig? (make-dag-access h-alive (fx+ (fx* 2 li) 1)))))
                 (set! fl-acc (cons (fx* cur +dev-disp-bytes+) fl-acc))
                 (cond
                   (use-gg?
                    ;; GPU-side 1-CB AMX Grouped-GEMM (`9 <= B <= 64` shortlists & warmed short prompts);
                    ;; `p-ag` right after `mg_moe_coalesce_res_1cb` zeroes ALL downstream dense/GDN
                    ;; dispatches on miss (`0` recurrent corruption!).
                    (let ((h-bkt (%h-dev bkt-id))
                          (h-ymp (%h-dev ymp-id))
                          (h-bkv (%h-dev (expert-slab-split-ind-table-gg-bk-valid-buf tbl)))
                          (h-ws  (%h-dev (expert-slab-split-ind-table-gg-wsrc-t1-buf tbl)))
                          (ag-d  (if use-ig? 1 0))
                          (cmpk  (fxior (fxarithmetic-shift-left li 16)
                                        (fxior (fxarithmetic-shift-left (fxand kmin 255) 8)
                                               (fxior (fxarithmetic-shift-left (fxand root-b 63) 2)
                                                      (coalesce-res-1cb-mode-bits
                                                        (graph-tape-encoder-shortlist-len enc)
                                                        fl-root-q16))))))
                      (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (expert-slab-split-ind-table-pso-coal-1cb tbl) 1 1 1 128 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                              (list 4 h-bkt) (list 5 h-bkv) (list 6 h-mf))
                        (list (list 7 B) (list 8 K) (list 9 E) (list 10 ff-e) (list 11 H) (list 12 fl-root-q16) (list 13 cmpk)))
                      (when use-ig?
                        (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ p-ag 1 1 1 256 1 1
                          (list (list 0 h-mf) (list 1 h-alive))
                          (list (list 2 0) (list 3 0))))
                      (pack-gpu-dispatch-256b! tape (fx+ cur (fx+ 1 ag-d)) +dev-disp-indirect+ (s32vector-ref (expert-slab-split-ind-table-pso-gu-gg-v tbl) li) 0 0 0 (s32vector-ref (expert-slab-split-ind-table-gu-gg-tg-v tbl) li) 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 +dev-buf-dummy+) (list 3 +dev-buf-dummy+)
                              (list 4 h-ws) (list 5 h-hm) (list 6 h-bkt) (list 7 h-ma))
                        (list (list 8 H) (list 9 ff-e) (list 10 K) (list 11 act) (list 12 0) (list 13 0))
                        h-bkt 24)
                      (pack-gpu-dispatch-256b! tape (fx+ cur (fx+ 2 ag-d)) +dev-disp-indirect+ (s32vector-ref (expert-slab-split-ind-table-pso-dn-gg-v tbl) li) 0 0 0 128 1 1
                        (list (list 0 h-e2d) (list 1 +dev-buf-dummy+) (list 2 h-ws) (list 3 h-ma)
                              (list 4 h-bkt) (list 5 h-ymp))
                        (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 0))
                        h-bkt 36)
                      (pack-gpu-dispatch-256b! tape (fx+ cur (fx+ 3 ag-d)) +dev-disp-tg+ (expert-slab-split-ind-table-pso-redk-renorm tbl) (%cdiv H 256) B 1 256 1 1
                        (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bkv) (list 3 h-ym) (list 4 h-mf))
                        (list (list 5 H) (list 6 K)))
                      (when dnodes
                        (vector-set! dnodes cur
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-mf 'all))
                            (list (make-dag-access h-bkt 'all) (make-dag-access h-bkv 'all) (make-dag-access h-mf 'all)) #f))
                        (when use-ig?
                          (vector-set! dnodes (fx+ cur 1)
                            (make-dag-node
                              (list (make-dag-access h-mf 'all))
                              (list al-pre al-post) #f)))
                        (let ((post-rd (if use-ig? (list al-post) '())))
                          (vector-set! dnodes (fx+ cur (fx+ 1 ag-d))
                            (make-dag-node
                              (append post-rd (list (make-dag-access h-hm 'all) (make-dag-access h-bkt 'all) (make-dag-access h-mf 'all)))
                              (list (make-dag-access h-ma 'all)) #f))
                          (vector-set! dnodes (fx+ cur (fx+ 2 ag-d))
                            (make-dag-node
                              (append post-rd (list (make-dag-access h-ma 'all) (make-dag-access h-bkt 'all) (make-dag-access h-mf 'all)))
                              (list (make-dag-access h-ymp 'all)) #f))
                          (vector-set! dnodes (fx+ cur (fx+ 3 ag-d))
                            (make-dag-node
                              (append post-rd (list (make-dag-access h-ymp 'all) (make-dag-access h-tw 'all)
                                                    (make-dag-access h-bkv 'all) (make-dag-access h-mf 'all)))
                              (list (make-dag-access h-ym 'all)) #f))))
                      (set! cur (fx+ cur (fx+ 4 ag-d)))))
                   (use-cmp?
                    ;; 1-TG Fused Plan/Gate + Zero-Spill Compact Indirect GU + 4-Warp Compact Down (`B in 1..8`).
                    ;; Leverages Apple Silicon's 16 MiB SLC/L2 for hardware cross-row coalescing at full occupancy
                    ;; (~34 regs/thread, 0 register spill, 0 inner-loop branch divergence).
                    (let* ((u-cap   (if (fx> B 1) (fxmax 0 (fxmin 255 (current-split-ind-sc3-ucap))) 0))
                           (bk-pack (pack-split-ind-bk-with-ucap B K u-cap #f))
                           (et-pack (fxior (fxand E #xFFFF) (fxarithmetic-shift-left (fxand (%cdiv ff-e 4) #xFFFF) 16)))
                           (gu-pso  (s32vector-ref p-guc-v li))
                           (dn-pso  (s32vector-ref p-dnc-v li)))
                      (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ p-plan 1 1 1 256 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                              (list 4 h-ew) (list 5 h-mf) (list 6 h-kbk) (list 7 h-rkr) (list 8 h-alive))
                        (list (list 9 bk-pack) (list 10 et-pack) (list 11 0) (list 12 0)
                              (list 13 fl-root-q16) (list 14 fl-spec-q16) (list 15 mpk)))
                      (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ gu-pso (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-hm)
                              (list 4 h-ma) (list 5 h-kbk) (list 6 h-mf))
                        (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 act)))
                      (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-tg+ dn-pso (%cdiv H 4) B 1 128 1 1
                        (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-ew)
                              (list 4 h-ym) (list 5 h-mf) (list 6 h-kbk) (list 7 h-rkr))
                        (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K)))
                      (when dnodes
                        (vector-set! dnodes cur
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-mf 'all))
                            (list (make-dag-access h-ew 'all) (make-dag-access h-kbk 'all)
                                  (make-dag-access h-rkr 'all) (make-dag-access h-mf 'all) al-pre al-post) #f))
                        (vector-set! dnodes (fx+ cur 1)
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-hm 'all)
                                  (make-dag-access h-kbk 'all) (make-dag-access h-mf 'all) al-post)
                            (list (make-dag-access h-ma 'all)) #f))
                        (vector-set! dnodes (fx+ cur 2)
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all)
                                  (make-dag-access h-ew 'all) (make-dag-access h-kbk 'all)
                                  (make-dag-access h-rkr 'all) (make-dag-access h-mf 'all) al-post)
                            (list (make-dag-access h-ym 'all)) #f)))
                      (set! cur (fx+ cur 3))))
                   (use-ig?
                    (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                      (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                            (list 4 h-hm) (list 5 h-ma) (list 6 h-ew) (list 7 h-mf))
                      (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 fl-root-q16) (list 13 fl-spec-q16) (list 14 mpk)))
                    (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ p-ag 1 1 1 256 1 1
                      (list (list 0 h-mf) (list 1 h-alive))
                      (list (list 2 0) (list 3 0)))
                    (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%cdiv H 4) B 1 256 1 1
                      (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-ew)
                            (list 4 h-ym) (list 5 h-mf))
                      (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                    (when dnodes
                      (vector-set! dnodes cur
                        (make-dag-node
                          (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all))
                          (list (make-dag-access h-ma 'all) (make-dag-access h-ew 'all) (make-dag-access h-mf 'all)) #f))
                      (vector-set! dnodes (fx+ cur 1)
                        (make-dag-node
                          (list (make-dag-access h-mf 'all))
                          (list al-pre al-post) #f))
                      (vector-set! dnodes (fx+ cur 2)
                        (make-dag-node
                          (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all)
                                (make-dag-access h-ew 'all) (make-dag-access h-mf 'all) al-post)
                          (list (make-dag-access h-ym 'all)) #f)))
                    (set! cur (fx+ cur 3)))
                   (else
                    (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                      (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                            (list 4 h-hm) (list 5 h-ma) (list 6 h-ew) (list 7 h-mf))
                      (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 fl-root-q16) (list 13 fl-spec-q16) (list 14 mpk)))
                    (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%cdiv H 4) B 1 256 1 1
                      (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-ew)
                            (list 4 h-ym) (list 5 h-mf))
                      (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                    (when dnodes
                      (vector-set! dnodes cur
                        (make-dag-node
                          (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all)
                                (make-dag-access h-hm 'all) (make-dag-access h-mf 'all))
                          (list (make-dag-access h-ma 'all) (make-dag-access h-ew 'all) (make-dag-access h-mf 'all)) #f))
                      (vector-set! dnodes (fx+ cur 1)
                        (make-dag-node
                          (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all)
                                (make-dag-access h-ew 'all) (make-dag-access h-mf 'all))
                          (list (make-dag-access h-ym 'all)) #f)))
                    (set! cur (fx+ cur 2)))))))))
        (reverse segs))
      ;; Per-layer concurrent DAG compilation (Gambit SMP parallel)
      (let* ((p0v0 (list->u32vector (reverse p0-acc)))
             (p1v0 (list->u32vector (reverse p1-acc)))
             (flv0 (list->u32vector (reverse fl-acc)))
             (do-conc? (and ok-g? ok-tpl? use-conc? dnodes (fx> cur 2))))
        (let-values (((ftape fnd fp0 fp1 ffl fsd conc-used?)
                      (if do-conc?
                        (let* ((nv  (make-vector cur #f))
                               (par (lambda (fn items)
                                      (let* ((v   (list->vector items))
                                             (ln  (vector-length v))
                                             (out (make-vector ln #f)))
                                        (default-ws-pool-for-each-range! 4 ln
                                          (lambda (_wid _scratch lo hi)
                                            (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                              (vector-set! out i (fn (vector-ref v i))))))
                                        (vector->list out)))))
                          (let ((n-cmp 0))
                            (do ((k 0 (fx+ k 1))) ((fx>= k cur))
                              (let ((kd (u8-ref-u32-le tape (fxarithmetic-shift-left k 8))))
                                (when (or (fx= kd 0) (fx= kd 1) (fx= kd 2))
                                  (set! n-cmp (fx+ n-cmp 1))))
                              (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
                            (let-values (((du8 dnd dp0 dp1 dfl dsd nbars nsav)
                                          (dag-compile-concurrent-blocks-with-marks! tape nv p0v0 p1v0 flv0 sd-v par)))
                              ;; Unified concurrent encoder profitability gate (`10%`, matching
                              ;; `graph-tape-dag.ss` and `pre-wired-inram-strided-core.ss`):
                              ;; prevents post-superstage-fusion superblocks (`25%..33%` barrier
                              ;; savings) from silently falling back to serial dispatch.
                              (if (dag-concurrent-profitable? n-cmp nbars 10)
                                (begin
                                  (set! (expert-slab-split-ind-table-conc-dag-tapes tbl)
                                    (fx+ (expert-slab-split-ind-table-conc-dag-tapes tbl) 1))
                                  (set! (expert-slab-split-ind-table-conc-dag-bars-saved tbl)
                                    (fx+ (expert-slab-split-ind-table-conc-dag-bars-saved tbl) nsav))
                                  (values du8 dnd dp0 dp1 dfl dsd #t))
                                (values tape cur p0v0 p1v0 flv0 sd-v #f)))))
                        (values tape cur p0v0 p1v0 flv0 sd-v #f))))
          ;; Post-DAG single linear indirect-arg conversion pass:
          ;; assigns contiguous sequential `ind-i` AFTER DAG reordering so `args_live[start_u32..end_u32)`
          ;; strictly covers ALL post-plan ops (and zero pre-plan ops) with ZERO RAW/WAR races!
          (let ((ig-ok?  use-ig?)
                (in-g?   #f)
                (first-g-rec fnd)
                (ind-i   0)
                (src-u32 (if use-ig? (make-u32vector (fx* +split-ind-max-indir-disps+ 3) 0) #f))
                (p-ents  '())
                (g-offs  '()))
            (when (and ok-g? ig-ok?)
              (let ((conv!
                      (lambda (rec-idx)
                        (if (fx>= ind-i +split-ind-max-indir-disps+)
                          (set! ig-ok? #f)
                          (let* ((off  (fx* rec-idx +dev-disp-bytes+))
                                 (kind (u8-ref-u32-le ftape off))
                                 (gx   (u8-ref-u32-le ftape (fx+ off 8)))
                                 (gy   (u8-ref-u32-le ftape (fx+ off 12)))
                                 (gz   (u8-ref-u32-le ftape (fx+ off 16)))
                                 (bx   (u8-ref-u32-le ftape (fx+ off 20)))
                                 (by   (u8-ref-u32-le ftape (fx+ off 24)))
                                 (bz   (u8-ref-u32-le ftape (fx+ off 28))))
                            (cond
                              ((fx= kind +dev-disp-tg+)
                               (let ((u0 (fx* ind-i 3)))
                                 (u32vector-set! src-u32 u0 gx)
                                 (u32vector-set! src-u32 (fx+ u0 1) gy)
                                 (u32vector-set! src-u32 (fx+ u0 2) gz)
                                 (u8-put-u32-le! ftape off +dev-disp-indirect+)
                                 (u8-put-u32-le! ftape (fx+ off 32) h-alive)
                                 (u8-put-u32-le! ftape (fx+ off 36) (fx* ind-i 12))
                                 (set! ind-i (fx+ ind-i 1))))
                              ((fx= kind +dev-disp-threads+)
                               (let ((u0 (fx* ind-i 3)))
                                 (u32vector-set! src-u32 u0 (%cdiv gx bx))
                                 (u32vector-set! src-u32 (fx+ u0 1) (%cdiv gy by))
                                 (u32vector-set! src-u32 (fx+ u0 2) (%cdiv gz bz))
                                 (u8-put-u32-le! ftape off +dev-disp-indirect+)
                                 (u8-put-u32-le! ftape (fx+ off 32) h-alive)
                                 (u8-put-u32-le! ftape (fx+ off 36) (fx* ind-i 12))
                                 (set! ind-i (fx+ ind-i 1))))
                              (else
                               (set! ig-ok? #f))))))))
                (do ((r 2 (fx+ r 1))) ((or (not ig-ok?) (fx>= r fnd)))
                  (let* ((off  (fx* r +dev-disp-bytes+))
                         (kind (u8-ref-u32-le ftape off))
                         (pso  (u8-ref-u32-le ftape (fx+ off 4))))
                    (cond
                      ((or (fx= kind +gpu-disp-barrier+)
                           (fx= kind +dev-disp-use-weights+)
                           (fx= kind +dev-disp-indirect+))
                       (void))
                      (use-cmp?
                       (cond
                         ((fx= pso p-plan)
                          (when in-g? (conv! r))
                          (when ig-ok?
                            (unless in-g? (set! first-g-rec (fx+ r 1)))
                            (set! p-ents (cons (vector off (fx* ind-i 3) -1) p-ents))
                            (set! in-g? #t)))
                         (in-g?
                          (when (and (pair? p-ents)
                                     (fx< (vector-ref (car p-ents) 2) 0)
                                     (%pso-in-s32v? pso p-guc-v))
                            (vector-set! (car p-ents) 2 (fx* ind-i 3)))
                          (conv! r))))
                      (else
                       (cond
                         ((fx= pso p-ag)
                          (when in-g? (conv! r))
                          (when ig-ok?
                            (unless in-g? (set! first-g-rec (fx+ r 1)))
                            (set! g-offs (cons (cons off (fx* ind-i 3)) g-offs))
                            (set! in-g? #t)))
                         (in-g?
                          (conv! r)))))))
                ;; Reject if any dynamic pos0/pos0+1 patch targets grid dims (< 176) of an indirect record
                (let ((chk-p (lambda (pv)
                               (do ((j 0 (fx+ j 1))) ((or (not ig-ok?) (fx>= j (u32vector-length pv))))
                                 (let* ((po (u32vector-ref pv j))
                                        (ri (fxarithmetic-shift-right po 8)))
                                   (when (and (fx>= ri first-g-rec) (fx< (fxand po 255) 176))
                                     (set! ig-ok? #f)))))))
                  (chk-p fp0) (chk-p fp1))
                (when (and ig-ok? use-cmp?)
                  (let ((tot-u32 (fx* ind-i 3)))
                    (when (or (fx<= tot-u32 0) (fx>= tot-u32 65536))
                      (set! ig-ok? #f))
                    (for-each
                      (lambda (pe)
                        (when (fx< (vector-ref pe 2) 0) (set! ig-ok? #f)))
                      p-ents)))))
            (if (and use-ig? (not ig-ok?))
              ;; Fail-closed fallback: assemble proven `svx` serial tape
              (%assemble-sb-core! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b #f
                lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)
              (let* ((tot-u32 (if ig-ok? (fx* ind-i 3) 0))
                     (trim-u32 (if (and ig-ok? (fx> tot-u32 0))
                                 (let ((v (make-u32vector tot-u32 0)))
                                   (do ((j 0 (fx+ j 1))) ((fx>= j tot-u32) v)
                                     (u32vector-set! v j (u32vector-ref src-u32 j))))
                                 #f)))
                (when (and ig-ok? (fx> tot-u32 0))
                  (u8-put-u32-le! ftape (fx+ +dev-disp-bytes+ 176) tot-u32)
                  (if use-cmp?
                    (for-each
                      (lambda (pe)
                        (let ((boff   (vector-ref pe 0))
                              (st-u32 (vector-ref pe 1))
                              (gu-u32 (vector-ref pe 2)))
                          (u8-put-u32-le! ftape (fx+ boff 184) gu-u32)
                          (u8-put-u32-le! ftape (fx+ boff 188)
                            (fxior (fxand st-u32 #xFFFF) (fxarithmetic-shift-left tot-u32 16)))))
                      p-ents)
                    (for-each
                      (lambda (pr)
                        (u8-put-u32-le! ftape (fx+ (car pr) 176) (cdr pr))
                        (u8-put-u32-le! ftape (fx+ (car pr) 180) tot-u32))
                      g-offs)))
                (values ok-g? ftape fnd fp0 fp1 ok-tpl? fsd ffl use-gg? trim-u32 conc-used? (and ig-ok? (or use-cmp? use-gg?)))))))))))

(def (%assemble-sb!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum) (root-b : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (%assemble-sb-core! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b #t
    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
    lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))

;; In-Place Floor/KMin/SC-3-UCap Tape Patching:
;; Patches `fl-root-q16`, `fl-spec-q16`, `kmin` bits `8..15`, and `u_cap` bits `22..29`
;; directly in the cached superblock tape (`< 1 us`, ZERO `sb-cache` misses!).
(def (%patch-sb-floors! (u : :u8vector) (fl-v : :u32vector) (use-gg? : :boolean)
                        (K : :fixnum) (sl-len : :fixnum)
                        (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum)
                        (use-cmp? : :boolean := #f) (u-cap : :fixnum := 0)) => :void
  (let ((n    (u32vector-length fl-v))
        (kmin (fxmax 1 (fxmin K kmin-root))))
    (if use-gg?
      (let ((sl-bit (coalesce-res-1cb-mode-bits sl-len fl-root-q16)))
        (do ((j 0 (fx+ j 1))) ((fx>= j n))
          (let* ((boff (u32vector-ref fl-v j))
                 (old  (u8-ref-u32-le u (fx+ boff 200)))
                 (nmpk (fxior (fxand old #xFFFF00FE)
                              (fxior (fxarithmetic-shift-left (fxand kmin 255) 8) sl-bit))))
            (u8-put-u32-le! u (fx+ boff 196) fl-root-q16)
            (u8-put-u32-le! u (fx+ boff 200) nmpk))))
      (do ((j 0 (fx+ j 1))) ((fx>= j n))
        (let* ((boff (u32vector-ref fl-v j))
               (old  (u8-ref-u32-le u (fx+ boff 200)))
               (nmpk (fxior (fxand old #xFFFF00FF)
                            (fxarithmetic-shift-left (fxand kmin 255) 8))))
          (when use-cmp?
            (let* ((obk  (u8-ref-u32-le u (fx+ boff 176)))
                   (ob   (fxand obk #xFFFF))
                   (ok   (fxand (fxarithmetic-shift-right obk 16) #x3F))
                   (mrow (not (fx= (fxand (fxarithmetic-shift-right obk 30) 1) 0))))
              (u8-put-u32-le! u (fx+ boff 176) (pack-split-ind-bk-with-ucap ob ok u-cap mrow))))
          (u8-put-u32-le! u (fx+ boff 192) fl-root-q16)
          (u8-put-u32-le! u (fx+ boff 196) fl-spec-q16)
          (u8-put-u32-le! u (fx+ boff 200) nmpk))))))

;; Dynamic RFC-0007 SC-3 bounded-union expert cap (`0` = disabled; `K <= u_cap <= 255`).
(def current-split-ind-sc3-ucap (make-parameter 0))

;; Dynamic hook bound by `pre-wired-expert-slab-driver` for Single-CB In-Place `Plan(m)`
;; miss-resume staging: `(stager miss-li B root-b fl-root fl-spec kmin-r) => :boolean`.
(def current-split-ind-plan-resume-stager (make-parameter #f))

;; Pure Lean-bound strictly monotone `mg_moe_split_ind_plan` admission floor
;; (`monotonePlanAdmitFloor` in `CoupledRateDistortionPhaseTransitionLaw.lean`).
