;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/pre-wired-grouped-gemm-dispatch
;;;
;;; Sibling GPU Bucket-Sort + `simdgroup_matrix` 8x8 Tile Grouped GEMM Dispatcher
;;; for `pre-wired-expert-slab-driver` (`runtime/wavefront/pre-wired-grouped-gemm-dispatch.ss`).
;;;
;;; Replaces 20–60 scalar `dot4` 4/8-expert sliced GEMV dispatches per MoE layer
;;; on `4K / 8K` Prefill (`B >= min-grouped-gemm-batch`) with:
;;;   1. `mg_moe_coalesce_wave_buckets` (GPU token-by-expert bucket sort + scatter),
;;;   2. 1 indirect `mg_moe_gu[_split]_camx_wave_<q>` (`128t` `6.75 KiB` SRAM MMA),
;;;   3. 1 indirect `mg_moe_dn_camx_wave_<q>` (`128t` `6.75 KiB` SRAM MMA),
;;;   4. 1 `mg_moe_reduce_k_f32` (on final micro-wave `last?`).
;;;
;;; Governed by `WavefrontGroupedGemmPolicy.` (`grouped-gemm-prefill-default.json`)
;;; and formally certified by `Wavefront/GroupedGemmPrefillSafety.lean` (`GG-1..GG-3`).
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO `std/` additions.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-lookup-slot)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy
                 WavefrontGroupedGemmPolicy. wavefront-grouped-gemm-admissible?)
        "device-program.ss"
        "lumi-nocache-slab.ss"
        "expert-slab-hot-reload.ss"
        "expert-slab-split-ind.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss")

(export
  (struct-out pre-wired-grouped-gemm-ctx)
  pre-wired-grouped-gemm-dn-dtype-supported?
  pre-wired-grouped-gemm-create!
  pre-wired-grouped-gemm-close!
  pre-wired-grouped-gemm-pack-wave!
  pre-wired-grouped-gemm-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +wgg-src-absent+ #xFFFFFFFF)
(def +wgg-src-tier1+  #xFFFFFFFE)
(def +wgg-max-exp+    512)
(def +wgg-indir-gu-a-off+ 24)
(def +wgg-indir-dn-a-off+ 36)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%gu-camx-wave-name (split? : :boolean) (gt : :fixnum))
  (if split?
    (cond
      ((fx= gt +split-ggml-iq4-xs+) "mg_moe_gu_split_camx_wave_iq4xs")
      ((fx= gt +split-ggml-q4-k+)   "mg_moe_gu_split_camx_wave_q4_k")
      ((fx= gt +split-ggml-q5-k+)   "mg_moe_gu_split_camx_wave_q5_k")
      ((fx= gt +split-ggml-q8-0+)   "mg_moe_gu_split_camx_wave_q8_0")
      ((fx= gt +split-ggml-q4-0+)   "mg_moe_gu_split_camx_wave_q4_0")
      (else #f))
    (cond
      ((fx= gt +split-ggml-q4-0+) "mg_moe_gu_camx_wave_q4_0")
      ((fx= gt +split-ggml-q4-k+) "mg_moe_gu_camx_wave_q4_k")
      (else #f))))

(def (%dn-camx-wave-name (dt : :fixnum))
  (cond
    ((fx= dt +split-ggml-q4-0+) "mg_moe_dn_camx_wave_q4_0")
    ((fx= dt +split-ggml-q5-0+) "mg_moe_dn_camx_wave_q5_0")
    ((fx= dt +split-ggml-q8-0+) "mg_moe_dn_camx_wave_q8_0")
    ((fx= dt +split-ggml-q4-k+) "mg_moe_dn_camx_wave_q4_k")
    ((fx= dt +split-ggml-q5-k+) "mg_moe_dn_camx_wave_q5_k")
    ((fx= dt +split-ggml-q6-k+) "mg_moe_dn_camx_wave_q6_k")
    ((fx= dt +split-ggml-iq4-xs+) "mg_moe_dn_camx_wave_iq4xs")
    (else #f)))

(def (pre-wired-grouped-gemm-dn-dtype-supported? (dt : :fixnum)) => :boolean
  (and (%dn-camx-wave-name dt) #t))

(defstruct pre-wired-grouped-gemm-ctx
  ((n-layers     : :fixnum)
   (pso-coal     : :fixnum)
   (pso-gu-v     : :s32vector)
   (gu-tg-v      : :s32vector)
   (pso-dn-v     : :s32vector)
   (wave-src-buf : :fixnum)
   (tmp-wsrc-u32 : :u32vector)
   (waves-count  : :fixnum)
   (closed?      : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#pre-wired-grouped-gemm-ctx)

(def (pre-wired-grouped-gemm-create!
       prog (nl : :fixnum) (lays : :vector)
       (lay-split?-fn : :procedure) (lay-gu-type-fn : :procedure) (lay-dn-type-fn : :procedure))
  (let ((p-coal (gpu-prog-resolve-pso! prog 1 "mg_moe_coalesce_wave_buckets" -1 0 0 0 0)))
    (if (or (fx<= nl 0) (fx< p-coal 0))
      #f
      (let* ((gu-v  (make-s32vector nl -1))
             (gtg-v (make-s32vector nl 128))
             (dn-v  (make-s32vector nl -1))
             (any?  #f))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let* ((lay  (vector-ref lays l))
                 (sp?  (and (lay-split?-fn lay) #t))
                 (gt   (:- (lay-gu-type-fn lay) :fixnum))
                 (gnm  (%gu-camx-wave-name sp? gt))
                 (dnm  (%dn-camx-wave-name (:- (lay-dn-type-fn lay) :fixnum)))
                 (p-gu (if gnm (gpu-prog-resolve-pso! prog 1 gnm -1 0 0 0 0) -1))
                 (p-dn (if dnm (gpu-prog-resolve-pso! prog 1 dnm -1 0 0 0 0) -1)))
            (s32vector-set! gu-v l p-gu)
            (s32vector-set! gtg-v l
                            (if (or (fx= gt +split-ggml-q4-k+)
                                    (fx= gt +split-ggml-q4-0+)
                                    (fx= gt +split-ggml-q8-0+))
                              256 128))
            (s32vector-set! dn-v l p-dn)
            (when (and (fx>= p-gu 0) (fx>= p-dn 0)) (set! any? #t))))
        (if (not any?)
          #f
          (let ((wsb (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* +wgg-max-exp+ 4)) 0)))
            (if (fx< wsb 0)
              #f
              (make-pre-wired-grouped-gemm-ctx
                nl p-coal gu-v gtg-v dn-v wsb
                (make-u32vector +wgg-max-exp+ +wgg-src-absent+)
                0 #f))))))))

(def (pre-wired-grouped-gemm-close! ctx prog) => :void
  (when (and (pre-wired-grouped-gemm-ctx? ctx)
             (not (pre-wired-grouped-gemm-ctx-closed? (:- ctx pre-wired-grouped-gemm-ctx))))
    (let ((c (:- ctx pre-wired-grouped-gemm-ctx)))
      (set! (pre-wired-grouped-gemm-ctx-closed? c) #t)
      (when (and prog (fx>= (pre-wired-grouped-gemm-ctx-wave-src-buf c) 0))
        (gpu-prog-free-buf! prog (pre-wired-grouped-gemm-ctx-wave-src-buf c))
        (set! (pre-wired-grouped-gemm-ctx-wave-src-buf c) -1))))
  (void))

;; Try packing a micro-wave via GPU bucket-sort + indirect `simdgroup_matrix` 8x8 MMA.
;; Returns packed MoE dispatch count (`3` or `4`) on admission, or `#f` fail-closed.
(def (pre-wired-grouped-gemm-pack-wave!
       ctx prog (ensure-tape! : :procedure) (tail-nd : :fixnum)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       stg-up (sp? : :boolean)
       (li : :fixnum) (B : :fixnum) (E : :fixnum) (K : :fixnum)
       (H : :fixnum) (ff-e : :fixnum) (act : :fixnum)
       (p-redk : :fixnum) stage-e2s (w-eids : :list)
       (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
       (h-ma : :fixnum) (h-ym : :fixnum) (h-ymp : :fixnum) (h-bks : :fixnum)
       (wi : :fixnum) (last? : :boolean))
  (if (not (and (pre-wired-grouped-gemm-ctx? ctx)
                (not (pre-wired-grouped-gemm-ctx-closed? (:- ctx pre-wired-grouped-gemm-ctx)))
                (fx>= li 0) (fx< li (pre-wired-grouped-gemm-ctx-n-layers (:- ctx pre-wired-grouped-gemm-ctx)))))
    #f
    (let* ((c      (:- ctx pre-wired-grouped-gemm-ctx))
           (p-coal (pre-wired-grouped-gemm-ctx-pso-coal c))
           (p-gu   (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v c) li))
           (gu-tg  (s32vector-ref (pre-wired-grouped-gemm-ctx-gu-tg-v c) li))
           (p-dn   (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-dn-v c) li))
           (bkt-id (gpu-program-moe-buckets-buf prog))
           (ind-f  (and (not sp?) (pre-wired-transient-staging-ind-table stg)))
           (ind-s  (and sp? (pre-wired-split-up-staging? stg-up)
                        (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))))
           (ind-ok? (if sp?
                      (and (expert-slab-split-ind-table? ind-s)
                           (not (expert-slab-split-ind-table-closed? (:- ind-s expert-slab-split-ind-table))))
                      (and (expert-slab-ind-table? ind-f)
                           (not (expert-slab-ind-table-closed? (:- ind-f expert-slab-ind-table))))))
           (pso-ok? (and (fx>= p-coal 0) (fx>= p-gu 0) (fx>= p-dn 0)
                         (fx>= p-redk 0) (fx>= bkt-id 0)
                         (fx>= (pre-wired-grouped-gemm-ctx-wave-src-buf c) 0)))
           (nbufs   (if sp? 8 6))
           (pol     WavefrontGroupedGemmPolicy.))
      (if (not (wavefront-grouped-gemm-admissible?
                 B K E H ff-e nbufs ind-ok? pso-ok?
                 (:- (.@ pol min-grouped-gemm-batch) :fixnum)
                 (:- (.@ pol max-bucket-pairs) :fixnum)
                 (:- (.@ pol max-wave-experts) :fixnum)
                 (:- (.@ pol max-abi-buffers) :fixnum)))
        #f
        (let ((wsrc  (pre-wired-grouped-gemm-ctx-tmp-wsrc-u32 c))
              (lslab (pre-wired-transient-staging-lumi-slab stg)))
          (do ((e 0 (fx+ e 1))) ((fx>= e E))
            (u32vector-set! wsrc e +wgg-src-absent+))
          (let fill ((es w-eids))
            (if (null? es)
              (let* ((wsb      (pre-wired-grouped-gemm-ctx-wave-src-buf c))
                     (wsrc-off (fx* li (fx* +wgg-max-exp+ 4)))
                     (h-wsrc   (%h-dev wsb))
                     (h-bkt    (%h-dev bkt-id))
                     (mnd      (if last? 5 4))
                     (tape     (ensure-tape! (fx+ mnd tail-nd)))
                     (gx-rd    (%ceil-div H 256))
                     (h-stg-gu (%h-dev (pre-wired-transient-staging-stage-gu-buf stg)))
                     (stg-gu-s (:- (pre-wired-transient-staging-gu-stride stg) :fixnum))
                     (h-stg-dn (%h-dev (pre-wired-transient-staging-stage-dn-buf stg)))
                     (stg-dn-s (:- (pre-wired-transient-staging-dn-stride stg) :fixnum)))
                (gpu-prog-write-u32! prog wsb wsrc-off wsrc E)
                ;; 0. Commit Metal 3 ResidencySet / `useResources:` for 64-bit `e2addr` pointers!
                (pack-gpu-dispatch-256b! tape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
                ;; 1. GPU Token-by-Expert Bucket Coalescer (`GG-1`)
                (pack-gpu-dispatch-256b!
                  tape 1 +dev-disp-tg+ p-coal 1 1 1 128 1 1
                  (list (list 0 h-ids) (list 1 h-tw) (list 2 h-wsrc wsrc-off)
                        (list 3 h-bkt) (list 4 h-bks 0))
                  (list (list 5 B) (list 6 K) (list 7 E) (list 8 ff-e) (list 9 H)
                        (list 10 (if (fx= wi 0) 1 0))))
                ;; 2. Indirect `simdgroup_matrix` 8x8 MMA Gate+Up (`GG-2`)
                (if sp?
                  (let* ((ts       (:- ind-s expert-slab-split-ind-table))
                         (su       (:- stg-up pre-wired-split-up-staging))
                         (h-e2g    (%h-dev (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs ts) li)))
                         (h-e2u    (%h-dev (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs ts) li)))
                         (h-stg-u  (%h-dev (pre-wired-split-up-staging-stage-up-buf su)))
                         (stg-u-s  (:- (pre-wired-split-up-staging-up-stride su) :fixnum)))
                    (pack-gpu-dispatch-256b!
                      tape 2 +dev-disp-indirect+ p-gu 0 0 0 gu-tg 1 1
                      (list (list 0 h-e2g) (list 1 h-e2u)
                            (list 2 h-stg-gu) (list 3 h-stg-u)
                            (list 4 h-wsrc wsrc-off) (list 5 h-hm)
                            (list 6 h-bkt) (list 7 h-ma))
                      (list (list 8 H) (list 9 ff-e) (list 10 K)
                            (list 11 act) (list 12 stg-gu-s) (list 13 stg-u-s))
                      h-bkt +wgg-indir-gu-a-off+))
                  (let* ((tf     (:- ind-f expert-slab-ind-table))
                         (h-e2gu (%h-dev (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs tf) li))))
                    (pack-gpu-dispatch-256b!
                      tape 2 +dev-disp-indirect+ p-gu 0 0 0 gu-tg 1 1
                      (list (list 0 h-e2gu) (list 1 h-stg-gu)
                            (list 2 h-wsrc wsrc-off) (list 3 h-hm)
                            (list 4 h-bkt) (list 5 h-ma))
                      (list (list 6 H) (list 7 ff-e) (list 8 K)
                            (list 9 act) (list 10 stg-gu-s))
                      h-bkt +wgg-indir-gu-a-off+)))
                ;; 3. Indirect `simdgroup_matrix` 8x8 MMA Down (`GG-2`)
                (let ((h-e2dn (if sp?
                                (%h-dev (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs (:- ind-s expert-slab-split-ind-table)) li))
                                (%h-dev (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs (:- ind-f expert-slab-ind-table)) li)))))
                  (pack-gpu-dispatch-256b!
                    tape 3 +dev-disp-indirect+ p-dn 0 0 0 128 1 1
                    (list (list 0 h-e2dn) (list 1 h-stg-dn)
                          (list 2 h-wsrc wsrc-off) (list 3 h-ma)
                          (list 4 h-bkt) (list 5 h-ymp))
                    (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 stg-dn-s))
                    h-bkt +wgg-indir-dn-a-off+))
                ;; 4. Final Canonical Ascending `k = 0..K-1` Weighted Reduction
                (when last?
                  (pack-gpu-dispatch-256b!
                    tape 4 +dev-disp-tg+ p-redk gx-rd B 1 256 1 1
                    (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                    (list (list 4 H) (list 5 K))))
                (set! (pre-wired-grouped-gemm-ctx-waves-count c)
                  (fx+ (pre-wired-grouped-gemm-ctx-waves-count c) 1))
                mnd)
              (let* ((eid (:- (car es) :fixnum))
                     (t1s (if (and (fx>= eid 0) (fx< eid E))
                            (pre-wired-pool-lookup-slot pool li eid)
                            -1)))
                (cond
                  ((or (fx>= t1s 0)
                       (and (fx>= eid 0) (fx< eid E)
                            (fx>= (lumi-nocache-slab-lookup-surge-slot lslab li eid) 0)))
                   (u32vector-set! wsrc eid +wgg-src-tier1+)
                   (fill (cdr es)))
                  ((and (s32vector? stage-e2s)
                        (fx>= eid 0) (fx< eid (s32vector-length (:- stage-e2s :s32vector)))
                        (fx>= (s32vector-ref (:- stage-e2s :s32vector) eid) 0))
                   (u32vector-set! wsrc eid (s32vector-ref (:- stage-e2s :s32vector) eid))
                   (fill (cdr es)))
                  (else #f))))))))))

(def (pre-wired-grouped-gemm-stats ctx) => :list
  (if (pre-wired-grouped-gemm-ctx? ctx)
    (list (cons 'grouped-gemm-waves (pre-wired-grouped-gemm-ctx-waves-count (:- ctx pre-wired-grouped-gemm-ctx))))
    '()))
