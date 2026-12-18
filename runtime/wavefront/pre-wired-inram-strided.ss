;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
;;;
;;; Pure-Scheme In-RAM Zero-Copy Contiguous Strided 1-CB MoE Engine
;;; (`AR-2, AR-3, AR-4, AR-6, AR-8, AR-9` in `runtime/wavefront/pre-wired-inram-strided.ss`).
;;;
;;; Eliminates ALL three in-RAM MoE bottlenecks without a single line of C/FFI:
;;;   1. Contiguous Zero-Copy Binding (`AR-2`): binds 1 contiguous `mmap` buffer
;;;      per MoE tensor per layer (`2*L = 60` buffers for 30L Gemma-4-26B instead
;;;      of 5,700 fragmented per-expert `bit-62` slices; 0 staging copies, 0 evictions).
;;;   2. Pure-Scheme Strided 64-Bit `e2addr` Hydration (`AR-6`): writes slot 0's
;;;      `MTLBuffer.gpuAddress + bo`, reads back the 64-bit base once, and populates
;;;      ALL `E` experts `base + e * stride` into `e2addr_gu`/`e2addr_dn` at init.
;;;   3. True 1-CB Multi-Layer Execution (`AR-3`, `AR-4`, `AR-9`):
;;;      - `B >= min-verify-grouped-gemm-batch` (`8..512`): packs ALL `m` MoE layers
;;;        (Attention + Dense FFN + Router + GPU Bucket-Sort + Indirect `simdgroup_matrix`
;;;        8x8 Grouped GEMM GU/DN + Reduce-K + Residual + Tail/LM-Head) into ONE SINGLE
;;;        Metal Command Buffer (`0` CPU layer syncs, `0` micro-waves, `0` staging copies!).
;;;      - `1 <= B < min-verify-grouped-gemm-batch` (`1..7`): cached 1-CB Indirect MoE
;;;        superblock across ALL `m` layers with `100%` resident `e2addr` (`0` misses,
;;;        `0` rollbacks, `0` `save-x` blits, `0` `miss-flag` readback waits!).
;;;
;;; Strictly ZERO C/FFI, ZERO `std/` additions, ZERO model-name hardcodes.

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 WavefrontInRamStridedPolicy.
                 wavefront-inram-strided-admissible?
                 wavefront-inram-strided-dispatch-mode
                 wavefront-strided-expert-addr)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "expert-slab-hot-reload.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-grouped-gemm-dispatch.ss")

(export
  (struct-out pre-wired-inram-strided-ctx)
  pre-wired-inram-strided-create!
  pre-wired-inram-strided-submit-1cb!
  pre-wired-inram-strided-emit-oopp-op!
  pre-wired-inram-strided-close!
  pre-wired-inram-strided-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +ir-wgg-tier1+      #xFFFFFFFE)
(def +ir-wgg-max-exp+    512)
(def +ir-indir-gu-a-off+ 24)
(def +ir-indir-dn-a-off+ 36)
(def +ir-q16-exact+      65536)

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(defstruct pre-wired-inram-strided-ctx
  ((n-layers       : :fixnum)
   (n-experts      : :fixnum)
   (full-gu-wids   : :s32vector)
   (full-dn-wids   : :s32vector)
   (tape-u8        : :u8vector)
   (tape-cap       : :fixnum)
   (ind-cache      : :t)
   (ind-cache-enc  : :t)
   (ind-cache-rev  : :fixnum)
   (prefill-1cb    : :fixnum)
   (decode-1cb     : :fixnum)
   (verify-gg-1cb  : :fixnum)
   (closed?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#pre-wired-inram-strided-ctx)

(def (%ir-ensure-tape! (ctx : pre-wired-inram-strided-ctx) (need : :fixnum)) => :u8vector
  (if (fx<= need (pre-wired-inram-strided-ctx-tape-cap ctx))
    (pre-wired-inram-strided-ctx-tape-u8 ctx)
    (let* ((nc (let lp ((c (fxmax 1024 (pre-wired-inram-strided-ctx-tape-cap ctx))))
                 (if (fx>= c need) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (pre-wired-inram-strided-ctx-tape-u8 ctx) nt)
      (set! (pre-wired-inram-strided-ctx-tape-cap ctx) nc)
      nt)))

;; Pure-Scheme `AR-6` strided 64-bit GPU address hydration (`0` C/FFI additions!).
;; Reads exact 64-bit `MTLBuffer.gpuAddress + bo` of `full-wid` at slot 0 and writes
;; `base + e * stride` for ALL `e = 0 .. E-1`.
(def (%hydrate-strided-e2addr! prog (e2-bid : :fixnum) (full-wid : :fixnum)
                               (E : :fixnum) (stride : :integer)) => :boolean
  (let ((rc (gpu-prog-write-handle-gpu-addr! prog e2-bid 0 (bitwise-ior +dev-buf-weight+ full-wid))))
    (if (not (and (fixnum? rc) (fx= rc 0)))
      #f
      (let ((tmp2 (make-u32vector 2 0)))
        (gpu-prog-read-u32! prog e2-bid 0 tmp2 2)
        (let* ((lo     (u32vector-ref tmp2 0))
               (hi     (u32vector-ref tmp2 1))
               (base64 (+ lo (* hi 4294967296))))
          (if (<= base64 0)
            #f
            (let ((out (make-u32vector (fx* E 2) 0)))
              (do ((e 0 (fx+ e 1))) ((fx>= e E))
                (let ((a (wavefront-strided-expert-addr base64 e stride)))
                  (u32vector-set! out (fx* e 2) (bitwise-and a #xFFFFFFFF))
                  (u32vector-set! out (fx+ (fx* e 2) 1) (bitwise-and (arithmetic-shift a -32) #xFFFFFFFF))))
              (gpu-prog-write-u32! prog e2-bid 0 out (fx* E 2))
              #t)))))))

(def (%find-seg-tpl (enc : graph-tape-encoder) (su : :u8vector))
  (let ((ht (graph-tape-encoder-tape-cache enc)))
    (and (hash-table? ht)
         (let/cc ret
           (hash-for-each
             (lambda (_k v)
               (when (and (compiled-tape-template? v)
                          (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) su))
                 (ret v)))
             ht)
           #f))))

;; Create and hydrate In-RAM Zero-Copy Strided 1-CB context if model fits RAM (`AR-2`).
;; Returns `pre-wired-inram-strided-ctx` on admission or `#f` for Over-RAM / unsupported models.
(def (pre-wired-inram-strided-create!
       prog store stg gg-ctx (nl : :fixnum) (E : :fixnum) (lays : :vector)
       (lay-split?-fn : :procedure)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure))
  (let* ((pol      WavefrontInRamStridedPolicy.)
         (max-pct  (:- (.@ pol inram-max-file-ram-pct) :fixnum))
         (file-b   (if store (gguf-mmap-store-total-bytes store) 0))
         (file-mib (if (> file-b 0) (:- (quotient (+ file-b 1048575) 1048576) :fixnum) 0))
         (tel      (host-os-detailed-memory-telemetry))
         (ram-mib  (host-memory-telemetry-total-ram-mib tel))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (sp0?     (and (fx> nl 0) (and (lay-split?-fn (vector-ref lays 0)) #t)))
         (ind-f    (and (not sp0?) (pre-wired-transient-staging? stg)
                        (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
         (ind-ok?  (and (expert-slab-ind-table? ind-f)
                        (not (expert-slab-ind-table-closed? (:- ind-f expert-slab-ind-table)))))
         (gg-ok?   (and (pre-wired-grouped-gemm-ctx? gg-ctx)
                        (not (pre-wired-grouped-gemm-ctx-closed? (:- gg-ctx pre-wired-grouped-gemm-ctx))))))
    (if (not (and (not sp0?)
                  (wavefront-inram-strided-admissible?
                    file-mib ram-mib nl E has-rec? gg-ok? ind-ok? max-pct)))
      #f
      (let* ((tf      (:- ind-f expert-slab-ind-table))
             (gg      (:- gg-ctx pre-wired-grouped-gemm-ctx))
             (gbufs   (expert-slab-ind-table-e2addr-gu-bufs tf))
             (dbufs   (expert-slab-ind-table-e2addr-dn-bufs tf))
             (wsb     (pre-wired-grouped-gemm-ctx-wave-src-buf gg))
             (gu-wids (make-s32vector nl -1))
             (dn-wids (make-s32vector nl -1))
             (wsrc-all (make-u32vector E +ir-wgg-tier1+))
             (ok?     #t))
        (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
          (let* ((lay  (vector-ref lays l))
                 (gwid (gpu-prog-bind-file-slice! prog (lay-gu-path-fn lay) (lay-gu-off-fn lay) (* E (lay-gu-stride-fn lay))))
                 (dwid (gpu-prog-bind-file-slice! prog (lay-dn-path-fn lay) (lay-dn-off-fn lay) (* E (lay-dn-stride-fn lay)))))
            (if (or (fx< gwid 0) (fx< dwid 0))
              (begin
                (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
                (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
                (set! ok? #f))
              (begin
                (s32vector-set! gu-wids l gwid)
                (s32vector-set! dn-wids l dwid)
                (unless (and (%hydrate-strided-e2addr! prog (s32vector-ref gbufs l) gwid E (lay-gu-stride-fn lay))
                             (%hydrate-strided-e2addr! prog (s32vector-ref dbufs l) dwid E (lay-dn-stride-fn lay)))
                  (set! ok? #f))
                (when ok?
                  (gpu-prog-write-u32! prog wsb (fx* l (fx* +ir-wgg-max-exp+ 4)) wsrc-all E))))))
        (if (not ok?)
          (begin
            (do ((l 0 (fx+ l 1))) ((fx>= l nl))
              (when (fx>= (s32vector-ref gu-wids l) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref gu-wids l)))
              (when (fx>= (s32vector-ref dn-wids l) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref dn-wids l))))
            #f)
          (begin
            (gpu-prog-write-u32! prog (expert-slab-ind-table-miss-flag-buf tf) 0 (make-u32vector 1 0) 1)
            (make-pre-wired-inram-strided-ctx
              nl E gu-wids dn-wids
              (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
              (make-hash-table) #f -1
              0 0 0 #f)))))))

;; 1-CB All-Layer Grouped-GEMM Prefill & `B >= 8` Speculative Verify (`AR-3`, `AR-9`):
;; Packs ALL `m` MoE layers + Attention/Dense/Router/Merge/LM-Head into ONE Metal CB!
(def (%submit-grouped-gemm-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (tf : expert-slab-ind-table) (stg : pre-wired-transient-staging)
       (gg : pre-wired-grouped-gemm-ctx) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum) (p-redk : :fixnum) (bk-slot-buf : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :fixnum
  (let* ((m      (vector-length lvec))
         (p-coal (pre-wired-grouped-gemm-ctx-pso-coal gg))
         (p-gu-v (pre-wired-grouped-gemm-ctx-pso-gu-v gg))
         (p-dn-v (pre-wired-grouped-gemm-ctx-pso-dn-v gg))
         (gbufs  (expert-slab-ind-table-e2addr-gu-bufs tf))
         (dbufs  (expert-slab-ind-table-e2addr-dn-bufs tf))
         (wsb    (pre-wired-grouped-gemm-ctx-wave-src-buf gg))
         (h-wsrc (%h-dev wsb))
         (h-bkt  (%h-dev (gpu-program-moe-buckets-buf prog)))
         (h-ymp  (%h-dev (gpu-program-moe-tmp-buf prog)))
         (h-bks  (%h-dev bk-slot-buf))
         (h-sgu  (%h-dev (pre-wired-transient-staging-stage-gu-buf stg)))
         (h-sdn  (%h-dev (pre-wired-transient-staging-stage-dn-buf stg)))
         (sgu-s  (:- (pre-wired-transient-staging-gu-stride stg) :fixnum))
         (sdn-s  (:- (pre-wired-transient-staging-dn-stride stg) :fixnum))
         (segs   '())
         (tot-nd 1))
    (let lp ((k 0) (cur-op op-start))
      (if (fx>= k m)
        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op op-end B pos0 lm? akb)))
          (set! segs (cons (vector 'seg tu8 nd) segs))
          (set! tot-nd (fx+ tot-nd nd)))
        (let* ((lay   (vector-ref lvec k))
               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
               (mlo   (:- (lay-merge-lo-fn lay) :fixnum)))
          (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
            (set! segs (cons (vector 'gg lay) (cons (vector 'seg tu8 nd) segs)))
            (set! tot-nd (fx+ tot-nd (fx+ nd 4))))
          (lp (fx+ k 1) mlo))))
    (let ((tape (%ir-ensure-tape! ctx (fx+ tot-nd 16)))
          (cur  1))
      (pack-gpu-dispatch-256b! tape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
      (for-each
        (lambda (it)
          (if (eq? (vector-ref it 0) 'seg)
            (let ((su (vector-ref it 1)) (nd (vector-ref it 2)))
              (when (fx> nd 0)
                (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) tape (fx* cur +dev-disp-bytes+))
                (set! cur (fx+ cur nd))))
            (let* ((lay      (vector-ref it 1))
                   (li       (:- (lay-idx-fn lay) :fixnum))
                   (H        (:- (lay-H-fn lay) :fixnum))
                   (ff-e     (:- (lay-ffe-fn lay) :fixnum))
                   (E        (:- (lay-E-fn lay) :fixnum))
                   (K        (:- (lay-K-fn lay) :fixnum))
                   (act      (:- (lay-act-fn lay) :fixnum))
                   (wsrc-off (fx* li (fx* +ir-wgg-max-exp+ 4)))
                   (h-ids    (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                   (h-tw     (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                   (h-hm     (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                   (h-ma     (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                   (h-ym     (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                   (h-e2gu   (%h-dev (s32vector-ref gbufs li)))
                   (h-e2dn   (%h-dev (s32vector-ref dbufs li)))
                   (gx-rd    (%ceil-div H 256)))
              ;; 1. GPU Token-by-Expert Bucket Coalescer (all `E` experts Tier-1!)
              (pack-gpu-dispatch-256b!
                tape cur +dev-disp-tg+ p-coal 1 1 1 128 1 1
                (list (list 0 h-ids) (list 1 h-tw) (list 2 h-wsrc wsrc-off) (list 3 h-bkt) (list 4 h-bks 0))
                (list (list 5 B) (list 6 K) (list 7 E) (list 8 ff-e) (list 9 H) (list 10 1)))
              ;; 2. Indirect `simdgroup_matrix` 8x8 MMA Gate+Up
              (pack-gpu-dispatch-256b!
                tape (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref p-gu-v li) 0 0 0 128 1 1
                (list (list 0 h-e2gu) (list 1 h-sgu) (list 2 h-wsrc wsrc-off) (list 3 h-hm) (list 4 h-bkt) (list 5 h-ma))
                (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 act) (list 10 sgu-s))
                h-bkt +ir-indir-gu-a-off+)
              ;; 3. Indirect `simdgroup_matrix` 8x8 MMA Down
              (pack-gpu-dispatch-256b!
                tape (fx+ cur 2) +dev-disp-indirect+ (s32vector-ref p-dn-v li) 0 0 0 128 1 1
                (list (list 0 h-e2dn) (list 1 h-sdn) (list 2 h-wsrc wsrc-off) (list 3 h-ma) (list 4 h-bkt) (list 5 h-ymp))
                (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 sdn-s))
                h-bkt +ir-indir-dn-a-off+)
              ;; 4. Canonical Ascending `k = 0..K-1` Weighted Reduction
              (pack-gpu-dispatch-256b!
                tape (fx+ cur 3) +dev-disp-tg+ p-redk gx-rd B 1 256 1 1
                (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                (list (list 4 H) (list 5 K)))
              (set! cur (fx+ cur 4)))))
        (reverse segs))
      (set! (pre-wired-grouped-gemm-ctx-waves-count gg)
        (fx+ (pre-wired-grouped-gemm-ctx-waves-count gg) m))
      (if (fx>= B (:- (.@ WavefrontInRamStridedPolicy. min-prefill-1cb-batch) :fixnum))
        (set! (pre-wired-inram-strided-ctx-prefill-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-prefill-1cb ctx) 1))
        (set! (pre-wired-inram-strided-ctx-verify-gg-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-verify-gg-1cb ctx) 1)))
      (gpu-prog-submit-tape! prog tape cur 0))))

;; 1-CB Zero-Miss Cached Indirect MoE for `B = 1..7` (`AR-4`: 0 misses, 0 rollbacks, 0 CPU syncs!).
(def (%submit-indirect-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (tf : expert-slab-ind-table) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :fixnum
  (let* ((m      (vector-length lvec))
         (tb     (and (fx= B 1) (current-fused-lmhead-tail-tape)))
         (tpair  (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1))))
         (ext-nd (if (pair? tpair) (:- (cdr tpair) :fixnum) 0))
         (comp?  (let ((cf (graph-tape-encoder-oopp-compacted-fn enc))) (and cf (cf))))
         (use-c? (and (not comp?) (fx<= ext-nd 16)))
         (rev    (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                      (object-state-revision (graph-tape-encoder-tape-state enc)))))
    (when (and use-c? (or (not (eq? enc (pre-wired-inram-strided-ctx-ind-cache-enc ctx)))
                          (not (fx= rev (pre-wired-inram-strided-ctx-ind-cache-rev ctx)))))
      (hash-clear! (pre-wired-inram-strided-ctx-ind-cache ctx))
      (set! (pre-wired-inram-strided-ctx-ind-cache-enc ctx) enc)
      (set! (pre-wired-inram-strided-ctx-ind-cache-rev ctx) rev))
    (let* ((rw    (graph-tape-encoder-op-rewriter enc))
           (ph    (graph-tape-encoder-post-op-hook enc))
           (rb-fn (graph-tape-encoder-runtime-bufs-fn enc))
           (rb    (and rb-fn (rb-fn)))
           (tokb  (if (and (vector? rb) (fx> (vector-length rb) 0)) (vector-ref rb 0) -1))
           (planb (if (and (vector? rb) (fx> (vector-length rb) 1)) (vector-ref rb 1) -1))
           (mtmp  (if (and (vector? rb) (fx> (vector-length rb) 3)) (vector-ref rb 3) -1))
           (ooppb (if (and (vector? rb) (fx> (vector-length rb) 8)) (vector-ref rb 8) -1))
           (ckey  (and use-c?
                       (list B op-start op-end lm? akb
                             (and rw (car rw)) (and ph (car ph))
                             (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                             (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)
                             tokb planb mtmp ooppb)))
           (ht    (pre-wired-inram-strided-ctx-ind-cache ctx))
           (ent   (and ckey (hash-get ht ckey))))
      (let-values (((tape base-nd)
                    (if ent
                      (let ((u (vector-ref ent 0)))
                        (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
                        (values u (vector-ref ent 1)))
                      (let ((p-gu-v (expert-slab-ind-table-pso-gu-ind-v tf))
                            (p-dn-v (expert-slab-ind-table-pso-dn-ind-v tf))
                            (gbufs  (expert-slab-ind-table-e2addr-gu-bufs tf))
                            (dbufs  (expert-slab-ind-table-e2addr-dn-bufs tf))
                            (wbufs  (expert-slab-ind-table-eff-w-bufs tf))
                            (h-mf   (%h-dev (expert-slab-ind-table-miss-flag-buf tf)))
                            (segs   '()) (tot-nd 1))
                        (let lp ((k 0) (cur-op op-start))
                          (if (fx>= k m)
                            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op op-end B pos0 lm? akb)))
                              (set! segs (cons (vector 'seg tu8 nd) segs)) (set! tot-nd (fx+ tot-nd nd)))
                            (let* ((lay (vector-ref lvec k))
                                   (gu-op (:- (lay-gu-op-fn lay) :fixnum))
                                   (mlo   (:- (lay-merge-lo-fn lay) :fixnum)))
                              (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
                                (set! segs (cons (vector 'moe lay) (cons (vector 'seg tu8 nd) segs)))
                                (set! tot-nd (fx+ tot-nd (fx+ nd 2))))
                              (lp (fx+ k 1) mlo))))
                        (let ((u (%ir-ensure-tape! ctx (fx+ tot-nd 16))) (cur 1) (p0 '()) (p1 '()) (ok-t? use-c?))
                          (pack-gpu-dispatch-256b! u 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
                          (for-each
                            (lambda (it)
                              (if (eq? (vector-ref it 0) 'seg)
                                (let ((su (vector-ref it 1)) (nd (vector-ref it 2)))
                                  (when (fx> nd 0)
                                    (let ((boff (fx* cur +dev-disp-bytes+)))
                                      (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) u boff)
                                      (when ok-t?
                                        (let ((tpl (%find-seg-tpl enc su)))
                                          (if tpl
                                            (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                                  (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                                              (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                                                (set! p0 (cons (fx+ boff (u32vector-ref v0 j)) p0)))
                                              (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                                                (set! p1 (cons (fx+ boff (u32vector-ref v1 j)) p1))))
                                            (set! ok-t? #f))))
                                      (set! cur (fx+ cur nd)))))
                                (let* ((lay (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                                       (H (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                                       (E (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum))
                                       (act (:- (lay-act-fn lay) :fixnum)))
                                  (pack-gpu-dispatch-256b! u cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
                                    (list (list 0 (%h-dev (s32vector-ref gbufs li))) (list 1 (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                                          (list 2 (%h-dev (:- (lay-b-w-fn lay) :fixnum))) (list 3 (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                                          (list 4 (%h-dev (:- (lay-b-act-fn lay) :fixnum))) (list 5 (%h-dev (s32vector-ref wbufs li))) (list 6 h-mf))
                                    (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 +ir-q16-exact+) (list 12 +ir-q16-exact+)
                                          (list 13 (fxior (fxarithmetic-shift-left li 16) (fxior (fxarithmetic-shift-left (fxand K 255) 8) (fxand act 255))))))
                                  (pack-gpu-dispatch-256b! u (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%ceil-div H 4) B 1 256 1 1
                                    (list (list 0 (%h-dev (s32vector-ref dbufs li))) (list 1 (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                                          (list 2 (%h-dev (:- (lay-b-act-fn lay) :fixnum))) (list 3 (%h-dev (s32vector-ref wbufs li)))
                                          (list 4 (%h-dev (:- (lay-b-ym-fn lay) :fixnum))) (list 5 h-mf))
                                    (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                                  (set! cur (fx+ cur 2)))))
                            (reverse segs))
                          (if (and ok-t? ckey)
                            (let ((uc (make-u8vector (fx* (fx+ cur 16) +dev-disp-bytes+) 0)))
                              (subu8vector-move! u 0 (fx* cur +dev-disp-bytes+) uc 0)
                              (hash-put! ht ckey (vector uc cur (list->u32vector (reverse p0)) (list->u32vector (reverse p1))))
                              (values uc cur))
                            (values u cur)))))))
        (when (fx> ext-nd 0)
          (subu8vector-move! (car tpair) 0 (fx* ext-nd +dev-disp-bytes+) tape (fx* base-nd +dev-disp-bytes+))
          (vector-set! tb 2 #t))
        (set! (expert-slab-ind-table-fast-1cb-hits tf) (fx+ (expert-slab-ind-table-fast-1cb-hits tf) 1))
        (set! (pre-wired-inram-strided-ctx-decode-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-decode-1cb ctx) 1))
        (gpu-prog-submit-tape! prog tape (fx+ base-nd ext-nd) 0)))))

;; Unified 1-CB entry point for ALL `B >= 1` on In-RAM Zero-Copy Strided MoE.
;; Returns GPU ticket `>= 0` on submission or `#f` if context is inactive/closed.
(def (pre-wired-inram-strided-submit-1cb!
       ctx prog (enc : graph-tape-encoder) stg gg-ctx (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum) (p-redk : :fixnum)
       (ensure-bk-buf! : :procedure) (get-bk-buf : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx)))
    #f
    (let* ((c      (:- ctx pre-wired-inram-strided-ctx))
           (s      (:- stg pre-wired-transient-staging))
           (tf     (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table))
           (gg     (:- gg-ctx pre-wired-grouped-gemm-ctx))
           (lay0   (vector-ref lvec 0))
           (H      (:- (lay-H-fn lay0) :fixnum))
           (K      (:- (lay-K-fn lay0) :fixnum))
           (need-b (* B K H 4))
           (min-gb (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)))
      (when (and (fx>= B min-gb) (> need-b (gpu-program-moe-tmp-bytes prog)))
        (gpu-prog-ensure-moe-tmp-bytes! prog need-b))
      (let* ((tmp-ok? (and (fx>= (gpu-program-moe-tmp-buf prog) 0)
                           (>= (gpu-program-moe-tmp-bytes prog) need-b)))
             (mode    (wavefront-inram-strided-dispatch-mode #t B tmp-ok? min-gb)))
        (cond
          ((eq? mode 'grouped-gemm-1cb)
           (ensure-bk-buf! (fxmax 64 (fx+ (fx* B K) 16)))
           (%submit-grouped-gemm-1cb!
             c prog enc tf s gg lvec op-start op-end B pos0 lm? akb p-redk (get-bk-buf)
             lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
             lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))
          ((eq? mode 'indirect-1cb)
           (%submit-indirect-1cb!
             c prog enc tf lvec op-start op-end B pos0 lm? akb
             lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
             lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))
          (else #f))))))

;; Single-CB OOPP prefill inline MoE emitter (`AR-3`, `AR-9`):
;; Appends `+dev-disp-use-weights+` (once at layer 0) + 4 Grouped-GEMM MMA dispatches
;; (or 2 Indirect dispatches for `B < min-gb`) directly onto `enc`'s active OOPP tape!
;; Returns `#t` if `op-i` was a MoE op (`moe-gu-op` emitted, `moe-dn-op` consumed), `#f` else.
(def (pre-wired-inram-strided-emit-oopp-op!
       ctx prog (enc : graph-tape-encoder) stg gg-ctx (lays : :vector)
       (l : :fixnum) (op-i : :fixnum) (B : :fixnum) (p-redk : :fixnum)
       (ensure-bk-buf! : :procedure) (get-bk-buf : :procedure)
       (lay-gu-op-fn : :procedure) (lay-dn-op-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :boolean
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))
          (fx< l 0) (fx>= l (vector-length lays)))
    #f
    (let* ((lay   (vector-ref lays l))
           (gu-op (:- (lay-gu-op-fn lay) :fixnum))
           (dn-op (:- (lay-dn-op-fn lay) :fixnum)))
      (cond
        ((fx= op-i dn-op) #t)
        ((not (fx= op-i gu-op)) #f)
        (else
         (let* ((c      (:- ctx pre-wired-inram-strided-ctx))
                (s      (:- stg pre-wired-transient-staging))
                (tf     (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table))
                (gg     (:- gg-ctx pre-wired-grouped-gemm-ctx))
                (H      (:- (lay-H-fn lay) :fixnum))
                (ff-e   (:- (lay-ffe-fn lay) :fixnum))
                (E      (:- (lay-E-fn lay) :fixnum))
                (K      (:- (lay-K-fn lay) :fixnum))
                (act    (:- (lay-act-fn lay) :fixnum))
                (need-b (* B K H 4))
                (min-gb (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum))
                (tmp    (pre-wired-inram-strided-ctx-tape-u8 c))
                (cur    0))
           (when (fx= l 0)
             (pack-gpu-dispatch-256b! tmp cur +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
             (set! cur (fx+ cur 1))
             (set! (pre-wired-inram-strided-ctx-prefill-1cb c)
               (fx+ (pre-wired-inram-strided-ctx-prefill-1cb c) 1)))
           (when (and (fx>= B min-gb) (> need-b (gpu-program-moe-tmp-bytes prog)))
             (gpu-prog-ensure-moe-tmp-bytes! prog need-b))
           (let* ((tmp-ok? (and (fx>= (gpu-program-moe-tmp-buf prog) 0)
                                (>= (gpu-program-moe-tmp-bytes prog) need-b)))
                  (h-ids   (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                  (h-tw    (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                  (h-hm    (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                  (h-ma    (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                  (h-ym    (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                  (h-e2gu  (%h-dev (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs tf) l)))
                  (h-e2dn  (%h-dev (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs tf) l))))
             (if (and (fx>= B min-gb) tmp-ok?)
               (let* ((_bk    (ensure-bk-buf! (fxmax 64 (fx+ (fx* B K) 16))))
                      (h-bks  (%h-dev (get-bk-buf)))
                      (h-bkt  (%h-dev (gpu-program-moe-buckets-buf prog)))
                      (h-ymp  (%h-dev (gpu-program-moe-tmp-buf prog)))
                      (h-wsrc (%h-dev (pre-wired-grouped-gemm-ctx-wave-src-buf gg)))
                      (wsrc-o (fx* l (fx* +ir-wgg-max-exp+ 4)))
                      (h-sgu  (%h-dev (pre-wired-transient-staging-stage-gu-buf s)))
                      (h-sdn  (%h-dev (pre-wired-transient-staging-stage-dn-buf s)))
                      (sgu-s  (:- (pre-wired-transient-staging-gu-stride s) :fixnum))
                      (sdn-s  (:- (pre-wired-transient-staging-dn-stride s) :fixnum)))
                 (pack-gpu-dispatch-256b! tmp cur +dev-disp-tg+ (pre-wired-grouped-gemm-ctx-pso-coal gg) 1 1 1 128 1 1
                   (list (list 0 h-ids) (list 1 h-tw) (list 2 h-wsrc wsrc-o) (list 3 h-bkt) (list 4 h-bks 0))
                   (list (list 5 B) (list 6 K) (list 7 E) (list 8 ff-e) (list 9 H) (list 10 1)))
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v gg) l) 0 0 0 128 1 1
                   (list (list 0 h-e2gu) (list 1 h-sgu) (list 2 h-wsrc wsrc-o) (list 3 h-hm) (list 4 h-bkt) (list 5 h-ma))
                   (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 act) (list 10 sgu-s))
                   h-bkt +ir-indir-gu-a-off+)
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 2) +dev-disp-indirect+ (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-dn-v gg) l) 0 0 0 128 1 1
                   (list (list 0 h-e2dn) (list 1 h-sdn) (list 2 h-wsrc wsrc-o) (list 3 h-ma) (list 4 h-bkt) (list 5 h-ymp))
                   (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 sdn-s))
                   h-bkt +ir-indir-dn-a-off+)
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 3) +dev-disp-tg+ p-redk (%ceil-div H 256) B 1 256 1 1
                   (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                   (list (list 4 H) (list 5 K)))
                 (set! (pre-wired-grouped-gemm-ctx-waves-count gg)
                   (fx+ (pre-wired-grouped-gemm-ctx-waves-count gg) 1))
                 (set! cur (fx+ cur 4)))
               (let ((h-wbuf (%h-dev (s32vector-ref (expert-slab-ind-table-eff-w-bufs tf) l)))
                     (h-mf   (%h-dev (expert-slab-ind-table-miss-flag-buf tf))))
                 (pack-gpu-dispatch-256b! tmp cur +dev-disp-tg+ (s32vector-ref (expert-slab-ind-table-pso-gu-ind-v tf) l) (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
                   (list (list 0 h-e2gu) (list 1 h-ids) (list 2 h-tw) (list 3 h-hm) (list 4 h-ma) (list 5 h-wbuf) (list 6 h-mf))
                   (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 +ir-q16-exact+) (list 12 +ir-q16-exact+)
                         (list 13 (fxior (fxarithmetic-shift-left l 16) (fxior (fxarithmetic-shift-left (fxand K 255) 8) (fxand act 255))))))
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 1) +dev-disp-tg+ (s32vector-ref (expert-slab-ind-table-pso-dn-ind-v tf) l) (%ceil-div H 4) B 1 256 1 1
                   (list (list 0 h-e2dn) (list 1 h-ids) (list 2 h-ma) (list 3 h-wbuf) (list 4 h-ym) (list 5 h-mf))
                   (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                 (set! cur (fx+ cur 2))))
             (graph-tape-append-raw-tape! enc tmp cur)
             #t)))))))

(def (pre-wired-inram-strided-close! ctx prog) => :void
  (when (and (pre-wired-inram-strided-ctx? ctx)
             (not (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))))
    (let ((c (:- ctx pre-wired-inram-strided-ctx)))
      (set! (pre-wired-inram-strided-ctx-closed? c) #t)
      (when prog
        (let ((nl  (pre-wired-inram-strided-ctx-n-layers c))
              (gwv (pre-wired-inram-strided-ctx-full-gu-wids c))
              (dwv (pre-wired-inram-strided-ctx-full-dn-wids c)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (when (fx>= (s32vector-ref gwv l) 0)
              (gpu-prog-unbind-weight-slice! prog (s32vector-ref gwv l))
              (s32vector-set! gwv l -1))
            (when (fx>= (s32vector-ref dwv l) 0)
              (gpu-prog-unbind-weight-slice! prog (s32vector-ref dwv l))
              (s32vector-set! dwv l -1)))))))
  (void))

(def (pre-wired-inram-strided-stats ctx) => :list
  (if (not (pre-wired-inram-strided-ctx? ctx))
    '((inram-strided . #f) (inram-1cb-prefill . 0) (inram-1cb-decode . 0) (inram-1cb-verify-gg . 0))
    (let ((c (:- ctx pre-wired-inram-strided-ctx)))
      (list (cons 'inram-strided     #t)
            (cons 'inram-1cb-prefill (pre-wired-inram-strided-ctx-prefill-1cb c))
            (cons 'inram-1cb-decode  (pre-wired-inram-strided-ctx-decode-1cb c))
            (cons 'inram-1cb-verify-gg (pre-wired-inram-strided-ctx-verify-gg-1cb c))))))
