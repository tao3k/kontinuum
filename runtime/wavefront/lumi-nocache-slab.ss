;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
;;;
;;; Hardware-Adaptive Fixed-Base + On-Demand Elastic Surge Zero-`mmap`
;;; `F_NOCACHE` Metal GPU Expert Slab Pool (`runtime/wavefront/lumi-nocache-slab.ss`,
;;; `0` C/FFI edits):
;;;   - Uses `storage_kind = 2` (shared unzeroed overwrite-before-read `MTLBuffer`)
;;;     so allocating Base Tier-1 or Elastic Surge Slabs incurs `0` zero-fill faults.
;;;   - Streams Base Tier-1 and Elastic Surge experts strictly via parallel striped
;;;     `F_NOCACHE` direct NVMe `pread` DMA (`0` `mmap` binds, `0` OS page-cache bloat).
;;;   - Supports `0-NVMe` GPU-to-GPU blit promotion (`gpu-prog-copy-buf!`) straight from
;;;     Tier-2 staging ring into Tier-1 fixed slab (`~5 us` vs NVMe re-read!).
;;;   - Mounts on-demand Elastic Surge Slabs (`+2..3 GiB`) for active Ontology-Memory
;;;     reasoning intents, binds exact 64-bit `gpuAddress`es into `e2addr` for native
;;;     `1-CB` GPU execution, and causally unloads them via `gpu-prog-free-buf!`
;;;     (`MTLPurgeableStateEmpty`) the instant an intent closes or OS pressure rises!

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-q2-dual-tier-policy
                 +eqd-q2-addr-tag+)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/rate-distortion-q3-surge-policy
                 +rdq-tier-q3-nu32+ +rdq-tier-q2-0-opt+ +rdq-q3-addr-tag+ +rdq-q2-addr-tag+)
        "device-program.ss")

(export
  (struct-out lumi-nocache-slab)
  lumi-nocache-slab-create!
  lumi-nocache-slab-configure-q2-meta!
  lumi-nocache-slab-tier1-arg
  lumi-nocache-slab-t1-slot-eid
  lumi-nocache-slab-slot-gpu-addrs
  lumi-nocache-slab-load-plans!
  lumi-nocache-slab-blit-t2-to-t1!
  lumi-nocache-slab-blit-q4-surge-to-t1!
  lumi-nocache-slab-record-evicts!
  lumi-nocache-slab-mount-dual-surge!
  lumi-nocache-slab-mount-surge!
  lumi-nocache-slab-unload-surge!
  lumi-nocache-slab-load-surge-plans!
  lumi-nocache-slab-blit-t2-to-surge!
  lumi-nocache-slab-evict-q2-eid!
  lumi-nocache-slab-requant-buf-to-q2-surge!
  lumi-nocache-slab-demote-q4-slot-to-q2!
  lumi-nocache-slab-demote-t1-slot-to-q2!
  lumi-nocache-slab-load-q2-surge-plans!
  lumi-nocache-slab-causal-unload-owner!
  lumi-nocache-slab-lookup-surge-slot
  lumi-nocache-slab-lookup-q2-surge-slot
  lumi-nocache-slab-lookup-any-surge-slot
  lumi-nocache-slab-surge-arg
  lumi-nocache-slab-surge-slot-gpu-addrs
  lumi-nocache-slab-q2-surge-slot-gpu-addrs
  lumi-nocache-slab-surge-live-at
  lumi-nocache-slab-surge-live-count
  lumi-nocache-slab-q2-surge-live-at
  lumi-nocache-slab-q2-surge-live-count
  lumi-nocache-slab-close!
  lumi-nocache-slab-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct lumi-nocache-slab
  (prog
   (mmap-idx        : :fixnum)
   (n-layers        : :fixnum)
   (split-gu?       : :boolean)
   (rss-budget-mib  : :fixnum)
   (tier1-slab-mib  : :fixnum)
   (tier2-ring-mib  : :fixnum)
   (layer-caps      : :s32vector)
   (gu-bufs         : :s32vector)
   (up-bufs         : :s32vector)
   (dn-bufs         : :s32vector)
   (gu-bases        : :vector)
   (up-bases        : :vector)
   (dn-bases        : :vector)
   (gu-strides      : :vector)
   (up-strides      : :vector)
   (dn-strides      : :vector)
   (tmp-addr-buf    : :fixnum)
   (tmp2-u32        : :u32vector)
   ;; On-demand Elastic Surge Slab (`0` when contracted to Base Floor!)
   (surge-cap       : :fixnum)
   (surge-mib       : :fixnum)
   (surge-n-experts : :fixnum)
   (surge-gu-bufs   : :t)
   (surge-up-bufs   : :t)
   (surge-dn-bufs   : :t)
   (surge-gu-bases  : :t)
   (surge-up-bases  : :t)
   (surge-dn-bases  : :t)
   (surge-e2s-vec   : :t)   ;; `vector(nl)` of `s32vector(E)` -> `surge-slot | -1`
   (surge-slot-eids : :t)   ;; `vector(nl)` of `s32vector(surge-cap)` -> `eid | -1`
   (surge-slot-own  : :t)   ;; `vector(nl)` of `vector(surge-cap)` -> `owner-tag | #f`
   (surge-live-v    : :t)   ;; `s32vector(nl)` live count per layer
   ;; Elastic Dual-Tier Compressed Warm-Tail Surge (`Q3_NU32` 14 B/32 | `Q2_0_OPT` 10 B/32)
   (q2-supported?      : :boolean)
   (q3-supported?      : :boolean)
   (compressed-tier    : :fixnum)   ;; `0` = none, `1` = `Q3_NU32` (bit 62), `2` = `Q2_0_OPT` (bit 63)
   (q2-surge-cap       : :fixnum)
   (q2-surge-mib       : :fixnum)
   (q2-gu-strides      : :t)
   (q2-up-strides      : :t)
   (q2-dn-strides      : :t)
   (q3-gu-strides      : :t)
   (q3-up-strides      : :t)
   (q3-dn-strides      : :t)
   (q2-gu-types        : :t)
   (q2-dn-types        : :t)
   (q2-gu-nblks        : :t)
   (q2-dn-nblks        : :t)
   (q2-surge-gu-bufs   : :t)
   (q2-surge-up-bufs   : :t)
   (q2-surge-dn-bufs   : :t)
   (q2-surge-gu-bases  : :t)
   (q2-surge-up-bases  : :t)
   (q2-surge-dn-bases  : :t)
   (q2-surge-e2s-vec   : :t)
   (q2-surge-slot-eids : :t)
   (q2-surge-slot-own  : :t)
   (q2-surge-live-v    : :t)
   (pso-req-q4-0       : :fixnum)
   (pso-req-q4-k       : :fixnum)
   (pso-req-q5-0       : :fixnum)
   (pso-req-q8-0       : :fixnum)
   (pso-req-q6-k       : :fixnum)
   (pso-req-q3-q4-0    : :fixnum)
   (pso-req-q3-q4-k    : :fixnum)
   (pso-req-q3-q5-0    : :fixnum)
   (pso-req-q3-q8-0    : :fixnum)
   (pso-req-q3-q6-k    : :fixnum)
   (req-tape-u8        : :t)
   (q2-requants        : :fixnum)
   (q2-demotions       : :fixnum)
   (q2-t1-spills       : :fixnum)
   (q4-to-t1-blits     : :fixnum)
   (t1-slot-eids       : :t)
   (q2-causal-u        : :fixnum)
   ;; Telemetry
   (nocache-loads   : :fixnum)
   (nocache-bytes   : :integer)
   (inplace-evicts  : :fixnum)
   (t2-to-t1-blits  : :fixnum)
   (t2-blit-bytes   : :integer)
   (surge-mounts    : :fixnum)
   (surge-unloads   : :fixnum)
   (surge-hot-loads : :fixnum)
   (surge-causal-u  : :fixnum)
   (surge-replacements : :fixnum)
   (t2-to-surge-blits  : :fixnum)
   (closed?         : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#lumi-nocache-slab)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

;; Register device buffer `bid` into Metal `weight_res_sets[0]` once and capture
;; its exact 64-bit `MTLBuffer.gpuAddress` (`0` C/FFI edits!).
(def (%probe-dev-buf-gpu-addr! prog (tmp-buf : :fixnum) (tmp2 : :u32vector) (bid : :fixnum)) => :integer
  (if (fx< bid 0)
    0
    (let ((rc (gpu-prog-write-handle-gpu-addr! prog tmp-buf 0 (%h-dev bid))))
      (if (not (and (fixnum? rc) (fx= rc 0)))
        0
        (begin
          (gpu-prog-read-u32! prog tmp-buf 0 tmp2 2)
          (+ (u32vector-ref tmp2 0)
             (* (u32vector-ref tmp2 1) 4294967296)))))))

(def (%free-s32-bufs! prog v) => :void
  (when (s32vector? v)
    (let* ((sv (:- v :s32vector))
           (n  (s32vector-length sv)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let ((bid (s32vector-ref sv i)))
          (when (fx>= bid 0)
            (gpu-prog-free-buf! prog bid)
            (s32vector-set! sv i -1))))))
  (void))

;; Allocate per-layer `MTLBuffer` array (`storage_kind = 2` shared unzeroed) + register 64-bit `gpuAddress`.
;; Returns `(values ok? gbufs ubufs dbufs gbases ubases dbases total-bytes)`.
(def (%alloc-layer-slabs!
       prog (tbuf : :fixnum) (tmp2 : :u32vector)
       (nl : :fixnum) (split-gu? : :boolean)
       (cap-fn : :procedure) (gstrs : :vector) (ustrs : :vector) (dstrs : :vector))
  (let* ((gbufs  (make-s32vector nl -1))
         (ubufs  (make-s32vector (if split-gu? nl 0) -1))
         (dbufs  (make-s32vector nl -1))
         (gbases (make-vector nl 0))
         (ubases (make-vector (if split-gu? nl 0) 0))
         (dbases (make-vector nl 0))
         (tot-b  0)
         (ok?    #t))
    (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
      (let* ((lc (fxmax 0 (:- (cap-fn l) :fixnum)))
             (gs (vector-ref gstrs l))
             (us (if split-gu? (vector-ref ustrs l) 0))
             (ds (vector-ref dstrs l)))
        (when (fx> lc 0)
          (let* ((gb-sz (* lc gs))
                 (ub-sz (if split-gu? (* lc us) 0))
                 (db-sz (* lc ds))
                 (sz-ok? (and (> gb-sz 0) (<= gb-sz #xFFFFFFFF)
                              (> db-sz 0) (<= db-sz #xFFFFFFFF)
                              (or (not split-gu?) (and (> ub-sz 0) (<= ub-sz #xFFFFFFFF))))))
            (if (not sz-ok?)
              (set! ok? #f)
              ;; `storage_kind = 2`: shared unzeroed (overwrite-before-read, 0 zero-fill page faults!)
              (let* ((gb (gpu-prog-alloc-raw-buf! prog gb-sz 2))
                     (ub (if (and split-gu? (fx>= gb 0)) (gpu-prog-alloc-raw-buf! prog ub-sz 2) 0))
                     (db (if (and (fx>= gb 0) (or (not split-gu?) (fx>= ub 0)))
                           (gpu-prog-alloc-raw-buf! prog db-sz 2)
                           -1)))
                (if (or (fx< gb 0) (fx< db 0) (and split-gu? (fx< ub 0)))
                  (begin
                    (when (fx>= gb 0) (gpu-prog-free-buf! prog gb))
                    (when (and split-gu? (fx>= ub 0)) (gpu-prog-free-buf! prog ub))
                    (when (fx>= db 0) (gpu-prog-free-buf! prog db))
                    (set! ok? #f))
                  (let ((ga (%probe-dev-buf-gpu-addr! prog tbuf tmp2 gb))
                        (ua (if split-gu? (%probe-dev-buf-gpu-addr! prog tbuf tmp2 ub) 1))
                        (da (%probe-dev-buf-gpu-addr! prog tbuf tmp2 db)))
                    (s32vector-set! gbufs l gb)
                    (when split-gu? (s32vector-set! ubufs l ub))
                    (s32vector-set! dbufs l db)
                    (if (or (<= ga 0) (<= da 0) (and split-gu? (<= ua 0)))
                      (set! ok? #f)
                      (begin
                        (vector-set! gbases l ga)
                        (when split-gu? (vector-set! ubases l ua))
                        (vector-set! dbases l da)
                        (set! tot-b (+ tot-b gb-sz ub-sz db-sz))))))))))))
    (unless ok?
      (%free-s32-bufs! prog gbufs)
      (when split-gu? (%free-s32-bufs! prog ubufs))
      (%free-s32-bufs! prog dbufs))
    (values ok? gbufs ubufs dbufs gbases ubases dbases tot-b)))

(def (lumi-nocache-slab-create!
       prog (mmap-idx : :fixnum) (nl : :fixnum) (split-gu? : :boolean)
       (rss-budget-mib : :fixnum) (tier2-ring-mib : :fixnum)
       (layer-cap-fn : :procedure)
       (gu-stride-fn : :procedure)
       (up-stride-fn : :procedure)
       (dn-stride-fn : :procedure))
  (if (or (not prog) (fx< mmap-idx 0) (fx<= nl 0))
    #f
    (let ((tbuf (gpu-prog-alloc-raw-buf! prog 8 0)))
      (if (fx< tbuf 0)
        #f
        (let* ((tmp2  (make-u32vector 2 0))
               (lcaps (make-s32vector nl 0))
               (gstrs (make-vector nl 0))
               (ustrs (make-vector (if split-gu? nl 0) 0))
               (dstrs (make-vector nl 0)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (s32vector-set! lcaps l (fxmax 0 (:- (layer-cap-fn l) :fixnum)))
            (vector-set! gstrs l (gu-stride-fn l))
            (when split-gu? (vector-set! ustrs l (up-stride-fn l)))
            (vector-set! dstrs l (dn-stride-fn l)))
          (let-values (((ok? gbufs ubufs dbufs gbases ubases dbases tot-b)
                        (%alloc-layer-slabs!
                          prog tbuf tmp2 nl split-gu?
                          (lambda (l) (s32vector-ref lcaps l)) gstrs ustrs dstrs)))
            (if (not ok?)
              (begin (gpu-prog-free-buf! prog tbuf) #f)
              (let ((t1se (make-vector nl #f)))
                (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                  (vector-set! t1se l (make-s32vector (fxmax 1 (s32vector-ref lcaps l)) -1)))
                (gpu-prog-set-suppress-mmap-advise! prog #t)
                (make-lumi-nocache-slab
                  prog mmap-idx nl split-gu?
                  (fxmax 0 rss-budget-mib)
                  (:- (quotient (+ tot-b 1048575) 1048576) :fixnum)
                  (fxmax 0 tier2-ring-mib)
                  lcaps gbufs ubufs dbufs gbases ubases dbases gstrs ustrs dstrs
                  tbuf tmp2
                  0 0 0 #f #f #f #f #f #f #f #f #f #f
                  #f #f 0 0 0 #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 #f 0 0 0 0 t1se 0
                  0 0 0 0 0 0 0 0 0 0 0 #f)))))))))

(def (%q2-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%q2-pso-for-type (slab : lumi-nocache-slab) (qt : :fixnum)) => :fixnum
  (if (fx= (lumi-nocache-slab-compressed-tier slab) +rdq-tier-q3-nu32+)
    (case qt
      ((2)  (lumi-nocache-slab-pso-req-q3-q4-0 slab))
      ((6)  (lumi-nocache-slab-pso-req-q3-q5-0 slab))
      ((8)  (lumi-nocache-slab-pso-req-q3-q8-0 slab))
      ((12) (lumi-nocache-slab-pso-req-q3-q4-k slab))
      ((14) (lumi-nocache-slab-pso-req-q3-q6-k slab))
      (else -1))
    (case qt
      ((2)  (lumi-nocache-slab-pso-req-q4-0 slab))
      ((6)  (lumi-nocache-slab-pso-req-q5-0 slab))
      ((8)  (lumi-nocache-slab-pso-req-q8-0 slab))
      ((12) (lumi-nocache-slab-pso-req-q4-k slab))
      ((14) (lumi-nocache-slab-pso-req-q6-k slab))
      (else -1))))

(def (%q3-pso-for-type (slab : lumi-nocache-slab) (qt : :fixnum)) => :fixnum
  (case qt
    ((2)  (lumi-nocache-slab-pso-req-q3-q4-0 slab))
    ((6)  (lumi-nocache-slab-pso-req-q3-q5-0 slab))
    ((8)  (lumi-nocache-slab-pso-req-q3-q8-0 slab))
    ((12) (lumi-nocache-slab-pso-req-q3-q4-k slab))
    ((14) (lumi-nocache-slab-pso-req-q3-q6-k slab))
    (else -1)))

(def (%comp-gu-strides (slab : lumi-nocache-slab)) => :vector
  (:- (if (fx= (lumi-nocache-slab-compressed-tier slab) +rdq-tier-q3-nu32+)
        (lumi-nocache-slab-q3-gu-strides slab)
        (lumi-nocache-slab-q2-gu-strides slab))
      :vector))

(def (%comp-up-strides (slab : lumi-nocache-slab)) => :vector
  (:- (if (fx= (lumi-nocache-slab-compressed-tier slab) +rdq-tier-q3-nu32+)
        (lumi-nocache-slab-q3-up-strides slab)
        (lumi-nocache-slab-q2-up-strides slab))
      :vector))

(def (%comp-dn-strides (slab : lumi-nocache-slab)) => :vector
  (:- (if (fx= (lumi-nocache-slab-compressed-tier slab) +rdq-tier-q3-nu32+)
        (lumi-nocache-slab-q3-dn-strides slab)
        (lumi-nocache-slab-q2-dn-strides slab))
      :vector))

(def (%comp-addr-tag (slab : lumi-nocache-slab)) => :integer
  (if (fx= (lumi-nocache-slab-compressed-tier slab) +rdq-tier-q3-nu32+)
    +rdq-q3-addr-tag+
    +rdq-q2-addr-tag+))

(def (%q2-src-stride-matches? (qt : :fixnum) (row-dim : :fixnum) (nblks : :fixnum) (stride : :integer)) => :boolean
  (case qt
    ((2)  (= (* nblks 18) stride))
    ((6)  (= (* nblks 22) stride))
    ((8)  (= (* nblks 34) stride))
    ((12) (and (fx= (fxand row-dim 255) 0)
               (fx= (fxand nblks 7) 0)
               (= (* (quotient nblks 8) 144) stride)))
    ((14) (and (fx= (fxand row-dim 255) 0)
               (fx= (fxand nblks 7) 0)
               (= (* (quotient nblks 8) 210) stride)))
    (else #f)))

;; Probe per-layer shapes, exact source quant strides, and online GPU Lloyd-Max
;; requantizer PSOs (`Q4_0`, `Q4_K`, `Q5_0`, `Q8_0`, `Q6_K`) for BOTH Fused-GU
;; AND Split-GU (`AQS-5`) so `Q2_0_OPT` Dual-Tier Surge activates strictly when exact.
(def (lumi-nocache-slab-configure-q2-meta!
       (slab : lumi-nocache-slab)
       (H-fn : :procedure) (ffe-fn : :procedure)
       (gu-type-fn : :procedure) (dn-type-fn : :procedure)) => :boolean
  (if (lumi-nocache-slab-closed? slab)
    (begin
      (set! (lumi-nocache-slab-q2-supported? slab) #f)
      #f)
    (let* ((prog   (lumi-nocache-slab-prog slab))
           (nl     (lumi-nocache-slab-n-layers slab))
           (sp?    (lumi-nocache-slab-split-gu? slab))
           (gstrs  (lumi-nocache-slab-gu-strides slab))
           (ustrs  (lumi-nocache-slab-up-strides slab))
           (dstrs  (lumi-nocache-slab-dn-strides slab))
           (p-q40  (gpu-prog-resolve-pso! prog 1 "mg_requant_q4_0_to_q2_0" -1 0 0 0 0))
           (p-q4k  (gpu-prog-resolve-pso! prog 1 "mg_requant_q4_k_to_q2_0" -1 0 0 0 0))
           (p-q50  (gpu-prog-resolve-pso! prog 1 "mg_requant_q5_0_to_q2_0" -1 0 0 0 0))
           (p-q80  (gpu-prog-resolve-pso! prog 1 "mg_requant_q8_0_to_q2_0" -1 0 0 0 0))
           (p-q6k  (gpu-prog-resolve-pso! prog 1 "mg_requant_q6_k_to_q2_0" -1 0 0 0 0))
           (p3-q40 (gpu-prog-resolve-pso! prog 1 "mg_requant_q4_0_to_q3_nu32" -1 0 0 0 0))
           (p3-q4k (gpu-prog-resolve-pso! prog 1 "mg_requant_q4_k_to_q3_nu32" -1 0 0 0 0))
           (p3-q50 (gpu-prog-resolve-pso! prog 1 "mg_requant_q5_0_to_q3_nu32" -1 0 0 0 0))
           (p3-q80 (gpu-prog-resolve-pso! prog 1 "mg_requant_q8_0_to_q3_nu32" -1 0 0 0 0))
           (p3-q6k (gpu-prog-resolve-pso! prog 1 "mg_requant_q6_k_to_q3_nu32" -1 0 0 0 0))
           (q2gs   (make-vector nl 0))
           (q2us   (make-vector (if sp? nl 0) 0))
           (q2ds   (make-vector nl 0))
           (q3gs   (make-vector nl 0))
           (q3us   (make-vector (if sp? nl 0) 0))
           (q3ds   (make-vector nl 0))
           (q2gt   (make-s32vector nl -1))
           (q2dt   (make-s32vector nl -1))
           (q2gnb  (make-s32vector nl 0))
           (q2dnb  (make-s32vector nl 0))
           (ok?    #t)
           (ok3?   #t))
      (set! (lumi-nocache-slab-pso-req-q4-0 slab) p-q40)
      (set! (lumi-nocache-slab-pso-req-q4-k slab) p-q4k)
      (set! (lumi-nocache-slab-pso-req-q5-0 slab) p-q50)
      (set! (lumi-nocache-slab-pso-req-q8-0 slab) p-q80)
      (set! (lumi-nocache-slab-pso-req-q6-k slab) p-q6k)
      (set! (lumi-nocache-slab-pso-req-q3-q4-0 slab) p3-q40)
      (set! (lumi-nocache-slab-pso-req-q3-q4-k slab) p3-q4k)
      (set! (lumi-nocache-slab-pso-req-q3-q5-0 slab) p3-q50)
      (set! (lumi-nocache-slab-pso-req-q3-q8-0 slab) p3-q80)
      (set! (lumi-nocache-slab-pso-req-q3-q6-k slab) p3-q6k)
      (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
        (let* ((H    (:- (H-fn l) :fixnum))
               (ffe  (:- (ffe-fn l) :fixnum))
               (gt   (:- (gu-type-fn l) :fixnum))
               (dt   (:- (dn-type-fn l) :fixnum))
               (pg   (%q2-pso-for-type slab gt))
               (pd   (%q2-pso-for-type slab dt))
               (pg3  (%q3-pso-for-type slab gt))
               (pd3  (%q3-pso-for-type slab dt))
               (gnb  (if (and (fx> H 0) (fx> ffe 0) (fx= (fxand H 31) 0))
                       (fx* (if sp? ffe (fx* 2 ffe)) (fxarithmetic-shift-right H 5))
                       0))
               (dnb  (if (and (fx> H 0) (fx> ffe 0) (fx= (fxand ffe 31) 0))
                       (fx* H (fxarithmetic-shift-right ffe 5))
                       0)))
          (if (and (fx>= pg 0) (fx>= pd 0) (fx> gnb 0) (fx> dnb 0)
                   (%q2-src-stride-matches? gt H gnb (vector-ref gstrs l))
                   (or (not sp?) (%q2-src-stride-matches? gt H gnb (vector-ref ustrs l)))
                   (%q2-src-stride-matches? dt ffe dnb (vector-ref dstrs l)))
            (begin
              (vector-set! q2gs l (* gnb 10))
              (when sp? (vector-set! q2us l (* gnb 10)))
              (vector-set! q2ds l (* dnb 10))
              (vector-set! q3gs l (* gnb 14))
              (when sp? (vector-set! q3us l (* gnb 14)))
              (vector-set! q3ds l (* dnb 14))
              (unless (and (fx>= pg3 0) (fx>= pd3 0)) (set! ok3? #f))
              (s32vector-set! q2gt l gt)
              (s32vector-set! q2dt l dt)
              (s32vector-set! q2gnb l gnb)
              (s32vector-set! q2dnb l dnb))
            (set! ok? #f))))
      (if ok?
        (begin
          (set! (lumi-nocache-slab-q2-gu-strides slab) q2gs)
          (set! (lumi-nocache-slab-q2-up-strides slab) q2us)
          (set! (lumi-nocache-slab-q2-dn-strides slab) q2ds)
          (set! (lumi-nocache-slab-q3-gu-strides slab) q3gs)
          (set! (lumi-nocache-slab-q3-up-strides slab) q3us)
          (set! (lumi-nocache-slab-q3-dn-strides slab) q3ds)
          (set! (lumi-nocache-slab-q2-gu-types slab) q2gt)
          (set! (lumi-nocache-slab-q2-dn-types slab) q2dt)
          (set! (lumi-nocache-slab-q2-gu-nblks slab) q2gnb)
          (set! (lumi-nocache-slab-q2-dn-nblks slab) q2dnb)
          (set! (lumi-nocache-slab-req-tape-u8 slab) (make-u8vector (fx* 24 +dev-disp-bytes+) 0))
          (set! (lumi-nocache-slab-q2-supported? slab) #t)
          (set! (lumi-nocache-slab-q3-supported? slab) ok3?)
          #t)
        (begin
          (set! (lumi-nocache-slab-q2-supported? slab) #f)
          (set! (lumi-nocache-slab-q3-supported? slab) #f)
          #f)))))

(def (lumi-nocache-slab-tier1-arg
       (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum)
       (kind : :symbol) (arg-slot : :fixnum)) => :list
  (let* ((bid (case kind
                ((gu) (s32vector-ref (lumi-nocache-slab-gu-bufs slab) li))
                ((up) (s32vector-ref (lumi-nocache-slab-up-bufs slab) li))
                (else (s32vector-ref (lumi-nocache-slab-dn-bufs slab) li))))
         (str (case kind
                ((gu) (vector-ref (lumi-nocache-slab-gu-strides slab) li))
                ((up) (vector-ref (lumi-nocache-slab-up-strides slab) li))
                (else (vector-ref (lumi-nocache-slab-dn-strides slab) li)))))
    (list arg-slot (%h-dev bid) (* slot str))))

(def (lumi-nocache-slab-t1-slot-eid (slab : :t) (li : :fixnum) (slot : :fixnum)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    -1
    (let ((tv (lumi-nocache-slab-t1-slot-eids (:- slab lumi-nocache-slab))))
      (if (and (vector? tv) (fx>= li 0) (fx< li (vector-length tv)))
        (let ((v (:- (vector-ref tv li) :s32vector)))
          (if (and (fx>= slot 0) (fx< slot (s32vector-length v)))
            (s32vector-ref v slot)
            -1))
        -1))))

(def (%record-t1-slot-eid! (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum) (eid : :fixnum)) => :void
  (let ((tv (lumi-nocache-slab-t1-slot-eids slab)))
    (when (and (vector? tv) (fx>= li 0) (fx< li (vector-length tv)))
      (let ((v (:- (vector-ref tv li) :s32vector)))
        (when (and (fx>= slot 0) (fx< slot (s32vector-length v)))
          (s32vector-set! v slot eid)))))
  (void))

(def (lumi-nocache-slab-slot-gpu-addrs
       (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum))
  (let* ((ga (+ (vector-ref (lumi-nocache-slab-gu-bases slab) li)
                (* slot (vector-ref (lumi-nocache-slab-gu-strides slab) li))))
         (ua (if (lumi-nocache-slab-split-gu? slab)
               (+ (vector-ref (lumi-nocache-slab-up-bases slab) li)
                  (* slot (vector-ref (lumi-nocache-slab-up-strides slab) li)))
               0))
         (da (+ (vector-ref (lumi-nocache-slab-dn-bases slab) li)
                (* slot (vector-ref (lumi-nocache-slab-dn-strides slab) li)))))
    (values ga ua da)))

(def (lumi-nocache-slab-load-plans!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (gu-base-off : :integer) (up-base-off : :integer) (dn-base-off : :integer)
       (bind-plans : :list)) => :void
  (when (and (pair? bind-plans) (not (lumi-nocache-slab-closed? slab)))
    (let* ((prog  (lumi-nocache-slab-prog slab))
           (mi    (lumi-nocache-slab-mmap-idx slab))
           (sp?   (lumi-nocache-slab-split-gu? slab))
           (gbuf  (s32vector-ref (lumi-nocache-slab-gu-bufs slab) li))
           (ubuf  (if sp? (s32vector-ref (lumi-nocache-slab-up-bufs slab) li) -1))
           (dbuf  (s32vector-ref (lumi-nocache-slab-dn-bufs slab) li))
           (gs    (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us    (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds    (vector-ref (lumi-nocache-slab-dn-strides slab) li))
           (st-sz +actor-staging-nvme-stripe-bytes+)
           (cnt   (length bind-plans))
           (ng    (actor-staging-stripe-count gs st-sz))
           (nu    (if sp? (actor-staging-stripe-count us st-sz) 0))
           (nd    (actor-staging-stripe-count ds st-sz))
           (max-t (fxmax 1 (fx* cnt (fx+ ng (fx+ nu nd)))))
           (tks   (make-s32vector max-t -1))
           (n-tks 0)
           (eb    (+ gs us ds)))
      (for-each
        (lambda (mp)
          (let ((eid  (:- (car mp) :fixnum))
                (slot (:- (cdr mp) :fixnum)))
            (set! n-tks
              (gpu-prog-copy-mmap-stripes-async!
                prog mi (+ gu-base-off (* eid gs)) gbuf (* slot gs) gs tks n-tks st-sz))
            (when sp?
              (set! n-tks
                (gpu-prog-copy-mmap-stripes-async!
                  prog mi (+ up-base-off (* eid us)) ubuf (* slot us) us tks n-tks st-sz)))
            (set! n-tks
              (gpu-prog-copy-mmap-stripes-async!
                prog mi (+ dn-base-off (* eid ds)) dbuf (* slot ds) ds tks n-tks st-sz))))
        bind-plans)
      (when (fx> n-tks 0)
        (let ((arc (gpu-prog-await-async-io-tickets! prog tks n-tks)))
          (when (not (fx= arc 0))
            (error "lumi-nocache-slab-load-plans!: async F_NOCACHE Tier-1 DMA failed"
                   li n-tks arc))))
      (for-each (lambda (mp) (%record-t1-slot-eid! slab li (:- (cdr mp) :fixnum) (:- (car mp) :fixnum))) bind-plans)
      (set! (lumi-nocache-slab-nocache-loads slab)
        (fx+ (lumi-nocache-slab-nocache-loads slab) cnt))
      (set! (lumi-nocache-slab-nocache-bytes slab)
        (+ (lumi-nocache-slab-nocache-bytes slab) (* cnt eb)))))
  (void))

;; Zero-NVMe GPU-to-GPU Blit Promotion (`OEH-3`):
;; copies an expert already resident in Tier-2 ring directly into Tier-1 fixed slab (~5 us, 0 B NVMe!).
(def (lumi-nocache-slab-blit-t2-to-t1!
       (slab : lumi-nocache-slab) (li : :fixnum) (t1-slot : :fixnum)
       (t2-gu-buf : :fixnum) (t2-up-buf : :fixnum) (t2-dn-buf : :fixnum)
       (t2-slot : :fixnum) (t2-gs : :integer) (t2-us : :integer) (t2-ds : :integer)
       (eid : :fixnum := -1)) => :boolean
  (if (lumi-nocache-slab-closed? slab)
    #f
    (let* ((prog (lumi-nocache-slab-prog slab))
           (sp?  (lumi-nocache-slab-split-gu? slab))
           (gbuf (s32vector-ref (lumi-nocache-slab-gu-bufs slab) li))
           (ubuf (if sp? (s32vector-ref (lumi-nocache-slab-up-bufs slab) li) -1))
           (dbuf (s32vector-ref (lumi-nocache-slab-dn-bufs slab) li))
           (gs   (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us   (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds   (vector-ref (lumi-nocache-slab-dn-strides slab) li)))
      (gpu-prog-copy-buf! prog t2-gu-buf (* t2-slot t2-gs) prog gbuf (* t1-slot gs) gs)
      (when (and sp? (fx>= t2-up-buf 0) (fx>= ubuf 0) (> us 0))
        (gpu-prog-copy-buf! prog t2-up-buf (* t2-slot t2-us) prog ubuf (* t1-slot us) us))
      (gpu-prog-copy-buf! prog t2-dn-buf (* t2-slot t2-ds) prog dbuf (* t1-slot ds) ds)
      (when (fx>= eid 0) (%record-t1-slot-eid! slab li t1-slot eid))
      (set! (lumi-nocache-slab-t2-to-t1-blits slab)
        (fx+ (lumi-nocache-slab-t2-to-t1-blits slab) 1))
      (set! (lumi-nocache-slab-t2-blit-bytes slab)
        (+ (lumi-nocache-slab-t2-blit-bytes slab) gs us ds))
      #t)))

;; Zero-NVMe GPU-to-GPU Promotion (`AQS-2b`):
;; copies an exact `Q4` expert already resident in `Q4` Surge directly into Tier-1 (`~5 us, 0 B NVMe!`).
(def (lumi-nocache-slab-blit-q4-surge-to-t1!
       (slab : lumi-nocache-slab) (li : :fixnum) (t1-slot : :fixnum)
       (q4-slot : :fixnum) (eid : :fixnum := -1)) => :boolean
  (if (or (lumi-nocache-slab-closed? slab)
          (fx<= (lumi-nocache-slab-surge-cap slab) 0)
          (fx< q4-slot 0) (fx>= q4-slot (lumi-nocache-slab-surge-cap slab)))
    #f
    (let* ((prog  (lumi-nocache-slab-prog slab))
           (sp?   (lumi-nocache-slab-split-gu? slab))
           (sgbuf (s32vector-ref (:- (lumi-nocache-slab-surge-gu-bufs slab) :s32vector) li))
           (subuf (if sp? (s32vector-ref (:- (lumi-nocache-slab-surge-up-bufs slab) :s32vector) li) -1))
           (sdbuf (s32vector-ref (:- (lumi-nocache-slab-surge-dn-bufs slab) :s32vector) li))
           (gbuf  (s32vector-ref (lumi-nocache-slab-gu-bufs slab) li))
           (ubuf  (if sp? (s32vector-ref (lumi-nocache-slab-up-bufs slab) li) -1))
           (dbuf  (s32vector-ref (lumi-nocache-slab-dn-bufs slab) li))
           (gs    (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us    (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds    (vector-ref (lumi-nocache-slab-dn-strides slab) li)))
      (gpu-prog-copy-buf! prog sgbuf (* q4-slot gs) prog gbuf (* t1-slot gs) gs)
      (when (and sp? (fx>= subuf 0) (fx>= ubuf 0) (> us 0))
        (gpu-prog-copy-buf! prog subuf (* q4-slot us) prog ubuf (* t1-slot us) us))
      (gpu-prog-copy-buf! prog sdbuf (* q4-slot ds) prog dbuf (* t1-slot ds) ds)
      (when (fx>= eid 0) (%record-t1-slot-eid! slab li t1-slot eid))
      (set! (lumi-nocache-slab-q4-to-t1-blits slab)
        (fx+ (lumi-nocache-slab-q4-to-t1-blits slab) 1))
      (set! (lumi-nocache-slab-t2-blit-bytes slab)
        (+ (lumi-nocache-slab-t2-blit-bytes slab) gs us ds))
      #t)))

(def (lumi-nocache-slab-record-evicts! (slab : lumi-nocache-slab) (n : :fixnum)) => :void
  (when (fx> n 0)
    (set! (lumi-nocache-slab-inplace-evicts slab)
      (fx+ (lumi-nocache-slab-inplace-evicts slab) n)))
  (void))

;; ── On-Demand Elastic Dual-Tier (`Q4` + `Q2_0_OPT`) Surge Lifecycle (`OEH-1` / `EQD-1`) ──

(def (lumi-nocache-slab-mount-dual-surge!
       (slab : lumi-nocache-slab) (n-experts : :fixnum)
       (q4-cap-per-layer : :fixnum) (q2-cap-per-layer : :fixnum)
       (unbind-fn : :t := #f)
       comp-tier: (comp-tier : :fixnum := 2)) => :boolean
  (let* ((eff-q4 (fxmax 0 q4-cap-per-layer))
         (eff-q2 (if (lumi-nocache-slab-q2-supported? slab) (fxmax 0 q2-cap-per-layer) 0))
         (eff-tr (cond
                   ((fx<= eff-q2 0) 0)
                   ((and (fx= comp-tier +rdq-tier-q3-nu32+) (lumi-nocache-slab-q3-supported? slab))
                    +rdq-tier-q3-nu32+)
                   (else +rdq-tier-q2-0-opt+))))
    (cond
      ((or (lumi-nocache-slab-closed? slab)
           (fx<= n-experts 0)
           (and (fx<= eff-q4 0) (fx<= eff-q2 0)))
       #f)
      ((and (fx= (lumi-nocache-slab-surge-cap slab) eff-q4)
            (fx= (lumi-nocache-slab-q2-surge-cap slab) eff-q2)
            (fx= (lumi-nocache-slab-compressed-tier slab) eff-tr))
       #t)
      (else
       (when (or (fx> (lumi-nocache-slab-surge-cap slab) 0)
                 (fx> (lumi-nocache-slab-q2-surge-cap slab) 0))
         (lumi-nocache-slab-unload-surge! slab unbind-fn))
       (let* ((prog  (lumi-nocache-slab-prog slab))
              (nl    (lumi-nocache-slab-n-layers slab))
              (sp?   (lumi-nocache-slab-split-gu? slab))
              (tbuf  (lumi-nocache-slab-tmp-addr-buf slab))
              (tmp2  (lumi-nocache-slab-tmp2-u32 slab))
              (gstrs (lumi-nocache-slab-gu-strides slab))
              (ustrs (lumi-nocache-slab-up-strides slab))
              (dstrs (lumi-nocache-slab-dn-strides slab))
              (cgstr (if (fx= eff-tr +rdq-tier-q3-nu32+)
                       (lumi-nocache-slab-q3-gu-strides slab)
                       (lumi-nocache-slab-q2-gu-strides slab)))
              (custr (if (fx= eff-tr +rdq-tier-q3-nu32+)
                       (lumi-nocache-slab-q3-up-strides slab)
                       (lumi-nocache-slab-q2-up-strides slab)))
              (cdstr (if (fx= eff-tr +rdq-tier-q3-nu32+)
                       (lumi-nocache-slab-q3-dn-strides slab)
                       (lumi-nocache-slab-q2-dn-strides slab))))
         (let-values (((ok4? gbufs ubufs dbufs gbases ubases dbases tot4-b)
                       (if (fx> eff-q4 0)
                         (%alloc-layer-slabs!
                           prog tbuf tmp2 nl sp?
                           (lambda (_l) eff-q4) gstrs ustrs dstrs)
                         (values #t #f #f #f #f #f #f 0))))
           (if (not ok4?)
             #f
             (let-values (((ok2? q2gb q2ub q2db q2ga q2ua q2da tot2-b)
                           (if (fx> eff-q2 0)
                             (%alloc-layer-slabs!
                               prog tbuf tmp2 nl sp?
                               (lambda (_l) eff-q2)
                               (:- cgstr :vector)
                               (if sp? (:- custr :vector) '#())
                               (:- cdstr :vector))
                             (values #t #f #f #f #f #f #f 0))))
               (if (not ok2?)
                 (begin
                   (%free-s32-bufs! prog gbufs)
                   (when sp? (%free-s32-bufs! prog ubufs))
                   (%free-s32-bufs! prog dbufs)
                   #f)
                 (let ((e2sv   (and (fx> eff-q4 0) (make-vector nl #f)))
                       (seid   (and (fx> eff-q4 0) (make-vector nl #f)))
                       (sown   (and (fx> eff-q4 0) (make-vector nl #f)))
                       (q2e2sv (and (fx> eff-q2 0) (make-vector nl #f)))
                       (q2seid (and (fx> eff-q2 0) (make-vector nl #f)))
                       (q2sown (and (fx> eff-q2 0) (make-vector nl #f))))
                   (when (fx> eff-q4 0)
                     (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                       (vector-set! e2sv l (make-s32vector n-experts -1))
                       (vector-set! seid l (make-s32vector eff-q4 -1))
                       (vector-set! sown l (make-vector eff-q4 #f))))
                   (when (fx> eff-q2 0)
                     (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                       (vector-set! q2e2sv l (make-s32vector n-experts -1))
                       (vector-set! q2seid l (make-s32vector eff-q2 -1))
                       (vector-set! q2sown l (make-vector eff-q2 #f))))
                   (set! (lumi-nocache-slab-surge-cap slab) eff-q4)
                   (set! (lumi-nocache-slab-surge-mib slab) (:- (quotient (+ tot4-b 1048575) 1048576) :fixnum))
                   (set! (lumi-nocache-slab-surge-n-experts slab) n-experts)
                   (set! (lumi-nocache-slab-surge-gu-bufs slab) gbufs)
                   (set! (lumi-nocache-slab-surge-up-bufs slab) ubufs)
                   (set! (lumi-nocache-slab-surge-dn-bufs slab) dbufs)
                   (set! (lumi-nocache-slab-surge-gu-bases slab) gbases)
                   (set! (lumi-nocache-slab-surge-up-bases slab) ubases)
                   (set! (lumi-nocache-slab-surge-dn-bases slab) dbases)
                   (set! (lumi-nocache-slab-surge-e2s-vec slab) e2sv)
                   (set! (lumi-nocache-slab-surge-slot-eids slab) seid)
                   (set! (lumi-nocache-slab-surge-slot-own slab) sown)
                   (set! (lumi-nocache-slab-surge-live-v slab) (and (fx> eff-q4 0) (make-s32vector nl 0)))
                   (set! (lumi-nocache-slab-compressed-tier slab) eff-tr)
                   (set! (lumi-nocache-slab-q2-surge-cap slab) eff-q2)
                   (set! (lumi-nocache-slab-q2-surge-mib slab) (:- (quotient (+ tot2-b 1048575) 1048576) :fixnum))
                   (set! (lumi-nocache-slab-q2-surge-gu-bufs slab) q2gb)
                   (set! (lumi-nocache-slab-q2-surge-up-bufs slab) q2ub)
                   (set! (lumi-nocache-slab-q2-surge-dn-bufs slab) q2db)
                   (set! (lumi-nocache-slab-q2-surge-gu-bases slab) q2ga)
                   (set! (lumi-nocache-slab-q2-surge-up-bases slab) q2ua)
                   (set! (lumi-nocache-slab-q2-surge-dn-bases slab) q2da)
                   (set! (lumi-nocache-slab-q2-surge-e2s-vec slab) q2e2sv)
                   (set! (lumi-nocache-slab-q2-surge-slot-eids slab) q2seid)
                   (set! (lumi-nocache-slab-q2-surge-slot-own slab) q2sown)
                   (set! (lumi-nocache-slab-q2-surge-live-v slab) (and (fx> eff-q2 0) (make-s32vector nl 0)))
                   (set! (lumi-nocache-slab-surge-mounts slab) (fx+ (lumi-nocache-slab-surge-mounts slab) 1))
                   #t))))))))))

(def (lumi-nocache-slab-mount-surge!
       (slab : lumi-nocache-slab) (n-experts : :fixnum) (surge-cap-per-layer : :fixnum)
       (unbind-fn : :t := #f)) => :boolean
  (if (and (fx> surge-cap-per-layer 0)
           (fx>= (lumi-nocache-slab-surge-cap slab) surge-cap-per-layer)
           (fx= (lumi-nocache-slab-q2-surge-cap slab) 0))
    #t
    (lumi-nocache-slab-mount-dual-surge! slab n-experts surge-cap-per-layer 0 unbind-fn)))

(def (lumi-nocache-slab-lookup-surge-slot (slab : :t) (li : :fixnum) (eid : :fixnum)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    -1
    (let* ((s    (:- slab lumi-nocache-slab))
           (e2sv (lumi-nocache-slab-surge-e2s-vec s)))
      (if (and (vector? e2sv)
               (fx> (lumi-nocache-slab-surge-cap s) 0)
               (fx>= li 0) (fx< li (vector-length e2sv)))
        (let ((v (:- (vector-ref e2sv li) :s32vector)))
          (if (and (fx>= eid 0) (fx< eid (s32vector-length v)))
            (s32vector-ref v eid)
            -1))
        -1))))

(def (lumi-nocache-slab-lookup-q2-surge-slot (slab : :t) (li : :fixnum) (eid : :fixnum)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    -1
    (let* ((s    (:- slab lumi-nocache-slab))
           (e2sv (lumi-nocache-slab-q2-surge-e2s-vec s)))
      (if (and (vector? e2sv)
               (fx> (lumi-nocache-slab-q2-surge-cap s) 0)
               (fx>= li 0) (fx< li (vector-length e2sv)))
        (let ((v (:- (vector-ref e2sv li) :s32vector)))
          (if (and (fx>= eid 0) (fx< eid (s32vector-length v)))
            (s32vector-ref v eid)
            -1))
        -1))))

(def (lumi-nocache-slab-lookup-any-surge-slot (slab : :t) (li : :fixnum) (eid : :fixnum)) => :fixnum
  (let ((s4 (lumi-nocache-slab-lookup-surge-slot slab li eid)))
    (if (fx>= s4 0) s4 (lumi-nocache-slab-lookup-q2-surge-slot slab li eid))))

(def (lumi-nocache-slab-surge-arg
       (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum)
       (kind : :symbol) (arg-slot : :fixnum)) => :list
  (let* ((bid (case kind
                ((gu) (s32vector-ref (:- (lumi-nocache-slab-surge-gu-bufs slab) :s32vector) li))
                ((up) (s32vector-ref (:- (lumi-nocache-slab-surge-up-bufs slab) :s32vector) li))
                (else (s32vector-ref (:- (lumi-nocache-slab-surge-dn-bufs slab) :s32vector) li))))
         (str (case kind
                ((gu) (vector-ref (lumi-nocache-slab-gu-strides slab) li))
                ((up) (vector-ref (lumi-nocache-slab-up-strides slab) li))
                (else (vector-ref (lumi-nocache-slab-dn-strides slab) li)))))
    (list arg-slot (%h-dev bid) (* slot str))))

(def (lumi-nocache-slab-surge-slot-gpu-addrs
       (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum))
  (let* ((ga (+ (vector-ref (:- (lumi-nocache-slab-surge-gu-bases slab) :vector) li)
                (* slot (vector-ref (lumi-nocache-slab-gu-strides slab) li))))
         (ua (if (lumi-nocache-slab-split-gu? slab)
               (+ (vector-ref (:- (lumi-nocache-slab-surge-up-bases slab) :vector) li)
                  (* slot (vector-ref (lumi-nocache-slab-up-strides slab) li)))
               0))
         (da (+ (vector-ref (:- (lumi-nocache-slab-surge-dn-bases slab) :vector) li)
                (* slot (vector-ref (lumi-nocache-slab-dn-strides slab) li)))))
    (values ga ua da)))

(def (lumi-nocache-slab-q2-surge-slot-gpu-addrs
       (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum))
  (let* ((sp? (lumi-nocache-slab-split-gu? slab))
         (tag (%comp-addr-tag slab))
         (ga  (+ (vector-ref (:- (lumi-nocache-slab-q2-surge-gu-bases slab) :vector) li)
                 (* slot (vector-ref (%comp-gu-strides slab) li))))
         (ua  (if sp?
                (+ (vector-ref (:- (lumi-nocache-slab-q2-surge-up-bases slab) :vector) li)
                   (* slot (vector-ref (%comp-up-strides slab) li)))
                0))
         (da  (+ (vector-ref (:- (lumi-nocache-slab-q2-surge-dn-bases slab) :vector) li)
                 (* slot (vector-ref (%comp-dn-strides slab) li)))))
    (values (bitwise-ior ga tag)
            (if sp? (bitwise-ior ua tag) 0)
            (bitwise-ior da tag))))

(def (lumi-nocache-slab-surge-live-at (slab : :t) (li : :fixnum)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    0
    (let ((lv (lumi-nocache-slab-surge-live-v (:- slab lumi-nocache-slab))))
      (if (and (s32vector? lv) (fx>= li 0) (fx< li (s32vector-length (:- lv :s32vector))))
        (s32vector-ref (:- lv :s32vector) li)
        0))))

(def (lumi-nocache-slab-surge-live-count (slab : :t)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    0
    (let ((lv (lumi-nocache-slab-surge-live-v (:- slab lumi-nocache-slab))))
      (if (not (s32vector? lv))
        0
        (let* ((v (:- lv :s32vector)) (n (s32vector-length v)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i n) acc (lp (fx+ i 1) (fx+ acc (s32vector-ref v i))))))))))

(def (lumi-nocache-slab-q2-surge-live-at (slab : :t) (li : :fixnum)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    0
    (let ((lv (lumi-nocache-slab-q2-surge-live-v (:- slab lumi-nocache-slab))))
      (if (and (s32vector? lv) (fx>= li 0) (fx< li (s32vector-length (:- lv :s32vector))))
        (s32vector-ref (:- lv :s32vector) li)
        0))))

(def (lumi-nocache-slab-q2-surge-live-count (slab : :t)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    0
    (let ((lv (lumi-nocache-slab-q2-surge-live-v (:- slab lumi-nocache-slab))))
      (if (not (s32vector? lv))
        0
        (let* ((v (:- lv :s32vector)) (n (s32vector-length v)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i n) acc (lp (fx+ i 1) (fx+ acc (s32vector-ref v i))))))))))

(def (lumi-nocache-slab-evict-q2-eid!
       (slab : lumi-nocache-slab) (li : :fixnum) (eid : :fixnum)
       (unbind-ind-fn : :t := #f)) => :boolean
  (let ((s (lumi-nocache-slab-lookup-q2-surge-slot slab li eid)))
    (if (fx< s 0)
      #f
      (let* ((e2s  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-e2s-vec slab) :vector) li) :s32vector))
             (seid (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids slab) :vector) li) :s32vector))
             (sown (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-own slab) :vector) li) :vector))
             (lv   (:- (lumi-nocache-slab-q2-surge-live-v slab) :s32vector)))
        (s32vector-set! e2s eid -1)
        (s32vector-set! seid s -1)
        (vector-set! sown s #f)
        (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
        (when (procedure? unbind-ind-fn) (unbind-ind-fn li eid))
        #t))))

;; Stream `plans = ((eid . surge-slot) ...)` in ONE parallel async `F_NOCACHE` batch into the
;; Elastic Surge Slab, unbinding displaced eids first (`S4`) and binding new 64-bit `gpuAddress`es.
(def (lumi-nocache-slab-load-surge-plans!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (gu-base-off : :integer) (up-base-off : :integer) (dn-base-off : :integer)
       (plans : :list) owner-tag unbind-ind-fn bind-ind-fn) => :fixnum
  (if (or (lumi-nocache-slab-closed? slab)
          (fx<= (lumi-nocache-slab-surge-cap slab) 0)
          (null? plans))
    0
    (let* ((prog  (lumi-nocache-slab-prog slab))
           (mi    (lumi-nocache-slab-mmap-idx slab))
           (sp?   (lumi-nocache-slab-split-gu? slab))
           (gbuf  (s32vector-ref (:- (lumi-nocache-slab-surge-gu-bufs slab) :s32vector) li))
           (ubuf  (if sp? (s32vector-ref (:- (lumi-nocache-slab-surge-up-bufs slab) :s32vector) li) -1))
           (dbuf  (s32vector-ref (:- (lumi-nocache-slab-surge-dn-bufs slab) :s32vector) li))
           (gs    (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us    (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds    (vector-ref (lumi-nocache-slab-dn-strides slab) li))
           (e2s   (:- (vector-ref (:- (lumi-nocache-slab-surge-e2s-vec slab) :vector) li) :s32vector))
           (seid  (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids slab) :vector) li) :s32vector))
           (sown  (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-own slab) :vector) li) :vector))
           (lv    (:- (lumi-nocache-slab-surge-live-v slab) :s32vector))
           (st-sz +actor-staging-nvme-stripe-bytes+)
           (cnt   (length plans))
           (ng    (actor-staging-stripe-count gs st-sz))
           (nu    (if sp? (actor-staging-stripe-count us st-sz) 0))
           (nd    (actor-staging-stripe-count ds st-sz))
           (max-t (fxmax 1 (fx* cnt (fx+ ng (fx+ nu nd)))))
           (tks   (make-s32vector max-t -1))
           (n-tks 0)
           (eb    (+ gs us ds)))
      ;; Pass 1: Strict S4 unbind of any overwritten surge slot before DMA!
      (for-each
        (lambda (mp)
          (let* ((slot (:- (cdr mp) :fixnum))
                 (old  (s32vector-ref seid slot)))
            (when (fx>= old 0)
              (when (procedure? unbind-ind-fn) (unbind-ind-fn li old))
              (s32vector-set! e2s old -1)
              (s32vector-set! seid slot -1)
              (vector-set! sown slot #f)
              (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
              (set! (lumi-nocache-slab-surge-replacements slab)
                (fx+ (lumi-nocache-slab-surge-replacements slab) 1)))))
        plans)
      ;; Pass 2: Parallel async `F_NOCACHE` direct NVMe DMA into surge slab.
      (for-each
        (lambda (mp)
          (let ((eid  (:- (car mp) :fixnum))
                (slot (:- (cdr mp) :fixnum)))
            (set! n-tks
              (gpu-prog-copy-mmap-stripes-async!
                prog mi (+ gu-base-off (* eid gs)) gbuf (* slot gs) gs tks n-tks st-sz))
            (when sp?
              (set! n-tks
                (gpu-prog-copy-mmap-stripes-async!
                  prog mi (+ up-base-off (* eid us)) ubuf (* slot us) us tks n-tks st-sz)))
            (set! n-tks
              (gpu-prog-copy-mmap-stripes-async!
                prog mi (+ dn-base-off (* eid ds)) dbuf (* slot ds) ds tks n-tks st-sz))))
        plans)
      (when (fx> n-tks 0)
        (let ((arc (gpu-prog-await-async-io-tickets! prog tks n-tks)))
          (when (not (fx= arc 0))
            (error "lumi-nocache-slab-load-surge-plans!: async F_NOCACHE surge DMA failed"
                   li n-tks arc))))
      ;; Pass 3: Publish surge metadata + 64-bit `e2addr` pointers strictly AFTER DMA completion!
      (for-each
        (lambda (mp)
          (let ((eid  (:- (car mp) :fixnum))
                (slot (:- (cdr mp) :fixnum)))
            (lumi-nocache-slab-evict-q2-eid! slab li eid #f)
            (s32vector-set! e2s eid slot)
            (s32vector-set! seid slot eid)
            (vector-set! sown slot owner-tag)
            (s32vector-set! lv li (fx+ (s32vector-ref lv li) 1))
            (when (procedure? bind-ind-fn)
              (let-values (((ga ua da) (lumi-nocache-slab-surge-slot-gpu-addrs slab li slot)))
                (bind-ind-fn li eid ga ua da)))))
        plans)
      (set! (lumi-nocache-slab-nocache-loads slab)
        (fx+ (lumi-nocache-slab-nocache-loads slab) cnt))
      (set! (lumi-nocache-slab-nocache-bytes slab)
        (+ (lumi-nocache-slab-nocache-bytes slab) (* cnt eb)))
      (set! (lumi-nocache-slab-surge-hot-loads slab)
        (fx+ (lumi-nocache-slab-surge-hot-loads slab) cnt))
      cnt)))

;; Zero-NVMe GPU-to-GPU Blit Promotion into Elastic Surge (`Law SRM-4`):
;; unbinds any displaced Surge occupant first (`S4`), blits `Tier-2 -> Surge`
;; via `gpu-prog-copy-buf!` (`~5 us`, `0 B` NVMe, `0 B` extra `MTLBuffer`), and
;; binds the new 64-bit Surge `gpuAddress` into `e2addr` strictly after the blit!
(def (lumi-nocache-slab-blit-t2-to-surge!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (eid : :fixnum) (surge-slot : :fixnum) owner-tag
       (t2-gu-buf : :fixnum) (t2-up-buf : :fixnum) (t2-dn-buf : :fixnum)
       (t2-slot : :fixnum) (t2-gs : :integer) (t2-us : :integer) (t2-ds : :integer)
       unbind-ind-fn bind-ind-fn) => :boolean
  (if (or (lumi-nocache-slab-closed? slab)
          (fx<= (lumi-nocache-slab-surge-cap slab) 0)
          (fx< surge-slot 0)
          (fx>= surge-slot (lumi-nocache-slab-surge-cap slab)))
    #f
    (let* ((prog (lumi-nocache-slab-prog slab))
           (sp?  (lumi-nocache-slab-split-gu? slab))
           (gbuf (s32vector-ref (:- (lumi-nocache-slab-surge-gu-bufs slab) :s32vector) li))
           (ubuf (if sp? (s32vector-ref (:- (lumi-nocache-slab-surge-up-bufs slab) :s32vector) li) -1))
           (dbuf (s32vector-ref (:- (lumi-nocache-slab-surge-dn-bufs slab) :s32vector) li))
           (gs   (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us   (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds   (vector-ref (lumi-nocache-slab-dn-strides slab) li))
           (e2s  (:- (vector-ref (:- (lumi-nocache-slab-surge-e2s-vec slab) :vector) li) :s32vector))
           (seid (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids slab) :vector) li) :s32vector))
           (sown (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-own slab) :vector) li) :vector))
           (lv   (:- (lumi-nocache-slab-surge-live-v slab) :s32vector))
           (old  (s32vector-ref seid surge-slot)))
      ;; Pass 1: Strict S4 unbind of any overwritten surge slot before GPU blit!
      (when (fx>= old 0)
        (when (procedure? unbind-ind-fn) (unbind-ind-fn li old))
        (s32vector-set! e2s old -1)
        (s32vector-set! seid surge-slot -1)
        (vector-set! sown surge-slot #f)
        (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
        (set! (lumi-nocache-slab-surge-replacements slab)
          (fx+ (lumi-nocache-slab-surge-replacements slab) 1)))
      ;; Pass 2: Zero-NVMe GPU-to-GPU blit (`~5 us`).
      (gpu-prog-copy-buf! prog t2-gu-buf (* t2-slot t2-gs) prog gbuf (* surge-slot gs) gs)
      (when (and sp? (fx>= t2-up-buf 0) (fx>= ubuf 0) (> us 0))
        (gpu-prog-copy-buf! prog t2-up-buf (* t2-slot t2-us) prog ubuf (* surge-slot us) us))
      (gpu-prog-copy-buf! prog t2-dn-buf (* t2-slot t2-ds) prog dbuf (* surge-slot ds) ds)
      ;; Pass 3: Publish surge metadata + 64-bit `e2addr` strictly AFTER GPU blit!
      (lumi-nocache-slab-evict-q2-eid! slab li eid #f)
      (s32vector-set! e2s eid surge-slot)
      (s32vector-set! seid surge-slot eid)
      (vector-set! sown surge-slot owner-tag)
      (s32vector-set! lv li (fx+ (s32vector-ref lv li) 1))
      (when (procedure? bind-ind-fn)
        (let-values (((ga ua da) (lumi-nocache-slab-surge-slot-gpu-addrs slab li surge-slot)))
          (bind-ind-fn li eid ga ua da)))
      (set! (lumi-nocache-slab-t2-to-surge-blits slab)
        (fx+ (lumi-nocache-slab-t2-to-surge-blits slab) 1))
      (set! (lumi-nocache-slab-t2-blit-bytes slab)
        (+ (lumi-nocache-slab-t2-blit-bytes slab) gs us ds))
      (set! (lumi-nocache-slab-surge-hot-loads slab)
        (fx+ (lumi-nocache-slab-surge-hot-loads slab) 1))
      #t)))

;; Zero-NVMe Online GPU Lloyd-Max Requantization (`src_buf -> Q2_0_OPT Surge[q2-slot]`):
;; serves BOTH Tier-2 -> Q2 promotion (`EQD-2b`) AND Q4-Surge -> Q2 victim demotion!
(def (lumi-nocache-slab-requant-buf-to-q2-surge!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (eid : :fixnum) (q2-slot : :fixnum) owner-tag
       (src-gu-buf : :fixnum) (src-gu-off : :integer)
       (src-dn-buf : :fixnum) (src-dn-off : :integer)
       unbind-ind-fn bind-ind-fn
       (is-demotion? : :boolean := #f)
       (src-up-buf : :fixnum := -1) (src-up-off : :integer := 0)) => :boolean
  (let ((sp? (lumi-nocache-slab-split-gu? slab)))
    (if (or (lumi-nocache-slab-closed? slab)
            (not (lumi-nocache-slab-q2-supported? slab))
            (fx<= (lumi-nocache-slab-q2-surge-cap slab) 0)
            (fx< q2-slot 0) (fx>= q2-slot (lumi-nocache-slab-q2-surge-cap slab))
            (fx< src-gu-buf 0) (fx< src-dn-buf 0)
            (and sp? (fx< src-up-buf 0)))
      #f
      (let* ((prog  (lumi-nocache-slab-prog slab))
             (gt    (s32vector-ref (:- (lumi-nocache-slab-q2-gu-types slab) :s32vector) li))
             (dt    (s32vector-ref (:- (lumi-nocache-slab-q2-dn-types slab) :s32vector) li))
             (p-gu  (%q2-pso-for-type slab gt))
             (p-dn  (%q2-pso-for-type slab dt))
             (gnb   (s32vector-ref (:- (lumi-nocache-slab-q2-gu-nblks slab) :s32vector) li))
             (dnb   (s32vector-ref (:- (lumi-nocache-slab-q2-dn-nblks slab) :s32vector) li))
             (q2gs  (vector-ref (%comp-gu-strides slab) li))
             (q2us  (if sp? (vector-ref (%comp-up-strides slab) li) 0))
             (q2ds  (vector-ref (%comp-dn-strides slab) li))
             (dst-g (s32vector-ref (:- (lumi-nocache-slab-q2-surge-gu-bufs slab) :s32vector) li))
             (dst-u (if sp? (s32vector-ref (:- (lumi-nocache-slab-q2-surge-up-bufs slab) :s32vector) li) -1))
             (dst-d (s32vector-ref (:- (lumi-nocache-slab-q2-surge-dn-bufs slab) :s32vector) li))
             (e2s   (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-e2s-vec slab) :vector) li) :s32vector))
             (seid  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids slab) :vector) li) :s32vector))
             (sown  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-own slab) :vector) li) :vector))
             (lv    (:- (lumi-nocache-slab-q2-surge-live-v slab) :s32vector))
             (tape  (:- (lumi-nocache-slab-req-tape-u8 slab) :u8vector))
             (old   (s32vector-ref seid q2-slot)))
        (if (or (fx< p-gu 0) (fx< p-dn 0) (fx< dst-g 0) (fx< dst-d 0) (and sp? (fx< dst-u 0)))
          #f
          (begin
            ;; Pass 1: Strict S4 unbind of displaced Q2 occupant before GPU overwrite!
            (when (fx>= old 0)
              (s32vector-set! e2s old -1)
              (s32vector-set! seid q2-slot -1)
              (vector-set! sown q2-slot #f)
              (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
              (when (and (not (fx= old eid))
                         (fx< (lumi-nocache-slab-lookup-surge-slot slab li old) 0)
                         (procedure? unbind-ind-fn))
                (unbind-ind-fn li old))
              (set! (lumi-nocache-slab-surge-replacements slab)
                (fx+ (lumi-nocache-slab-surge-replacements slab) 1)))
            ;; Pass 2: 2-pass Lloyd-Max GPU requantization (`~80 us`, `0 B` NVMe!)
            (pack-gpu-dispatch-256b! tape 0 +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
              (list (list 0 (%h-dev src-gu-buf) src-gu-off)
                    (list 1 (%h-dev dst-g) (* q2-slot q2gs)))
              (list (list 2 gnb)))
            (let ((n-ops
                    (if sp?
                      (begin
                        (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
                          (list (list 0 (%h-dev src-up-buf) src-up-off)
                                (list 1 (%h-dev dst-u) (* q2-slot q2us)))
                          (list (list 2 gnb)))
                        (pack-gpu-dispatch-256b! tape 2 +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                          (list (list 0 (%h-dev src-dn-buf) src-dn-off)
                                (list 1 (%h-dev dst-d) (* q2-slot q2ds)))
                          (list (list 2 dnb)))
                        3)
                      (begin
                        (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                          (list (list 0 (%h-dev src-dn-buf) src-dn-off)
                                (list 1 (%h-dev dst-d) (* q2-slot q2ds)))
                          (list (list 2 dnb)))
                        2))))
              (let ((tk (gpu-prog-submit-tape! prog tape n-ops 0)))
                (if (or (fx< tk 0) (not (fx= (gpu-prog-wait-ticket! prog tk) 0)))
                  #f
                  (begin
                    ;; Pass 3: Publish Q2 metadata + Bit-63-tagged `e2addr` strictly AFTER GPU requant!
                    (s32vector-set! e2s eid q2-slot)
                    (s32vector-set! seid q2-slot eid)
                    (vector-set! sown q2-slot owner-tag)
                    (s32vector-set! lv li (fx+ (s32vector-ref lv li) 1))
                    (when (procedure? bind-ind-fn)
                      (let-values (((ga ua da) (lumi-nocache-slab-q2-surge-slot-gpu-addrs slab li q2-slot)))
                        (bind-ind-fn li eid ga ua da)))
                    (set! (lumi-nocache-slab-q2-requants slab)
                      (fx+ (lumi-nocache-slab-q2-requants slab) 1))
                    (when is-demotion?
                      (set! (lumi-nocache-slab-q2-demotions slab)
                        (fx+ (lumi-nocache-slab-q2-demotions slab) 1)))
                    (set! (lumi-nocache-slab-surge-hot-loads slab)
                      (fx+ (lumi-nocache-slab-surge-hot-loads slab) 1))
                    #t))))))))))

;; Zero-NVMe `Q4-Surge -> Q2-Surge` Victim Demotion (Fused-GU & Split-GU):
(def (lumi-nocache-slab-demote-q4-slot-to-q2!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (q4-slot : :fixnum) (q2-slot : :fixnum) owner-tag
       unbind-ind-fn bind-ind-fn) => :boolean
  (if (or (lumi-nocache-slab-closed? slab)
          (not (lumi-nocache-slab-q2-supported? slab))
          (fx<= (lumi-nocache-slab-surge-cap slab) 0)
          (fx<= (lumi-nocache-slab-q2-surge-cap slab) 0)
          (fx< q4-slot 0) (fx>= q4-slot (lumi-nocache-slab-surge-cap slab))
          (fx< q2-slot 0) (fx>= q2-slot (lumi-nocache-slab-q2-surge-cap slab)))
    #f
    (let* ((q4-e2s  (:- (vector-ref (:- (lumi-nocache-slab-surge-e2s-vec slab) :vector) li) :s32vector))
           (q4-seid (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids slab) :vector) li) :s32vector))
           (q4-sown (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-own slab) :vector) li) :vector))
           (q4-lv   (:- (lumi-nocache-slab-surge-live-v slab) :s32vector))
           (old     (s32vector-ref q4-seid q4-slot)))
      (if (fx< old 0)
        #f
        (let* ((sp?  (lumi-nocache-slab-split-gu? slab))
               (gbuf (s32vector-ref (:- (lumi-nocache-slab-surge-gu-bufs slab) :s32vector) li))
               (ubuf (if sp? (s32vector-ref (:- (lumi-nocache-slab-surge-up-bufs slab) :s32vector) li) -1))
               (dbuf (s32vector-ref (:- (lumi-nocache-slab-surge-dn-bufs slab) :s32vector) li))
               (gs   (vector-ref (lumi-nocache-slab-gu-strides slab) li))
               (us   (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
               (ds   (vector-ref (lumi-nocache-slab-dn-strides slab) li))
               (ok?  (lumi-nocache-slab-requant-buf-to-q2-surge!
                       slab li old q2-slot (or (vector-ref q4-sown q4-slot) owner-tag)
                       gbuf (* q4-slot gs) dbuf (* q4-slot ds)
                       unbind-ind-fn bind-ind-fn #t ubuf (* q4-slot us))))
          (when ok?
            (s32vector-set! q4-e2s old -1)
            (s32vector-set! q4-seid q4-slot -1)
            (vector-set! q4-sown q4-slot #f)
            (s32vector-set! q4-lv li (fxmax 0 (fx- (s32vector-ref q4-lv li) 1))))
          ok?)))))

;; Zero-NVMe `Tier-1 -> Q2-Surge` Eviction Spillover (`AQS-2a`):
;; called strictly AFTER Tier-1 unbind and BEFORE Tier-1 GPU overwrite, requanting
;; the still-intact Tier-1 `Q4` weights into `Q2[q2-slot]` (`~80 us`, `0 B` NVMe!).
(def (lumi-nocache-slab-demote-t1-slot-to-q2!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (t1-slot : :fixnum) (old-eid : :fixnum) (q2-slot : :fixnum) owner-tag
       unbind-ind-fn bind-ind-fn) => :boolean
  (if (or (lumi-nocache-slab-closed? slab)
          (not (lumi-nocache-slab-q2-supported? slab))
          (fx<= (lumi-nocache-slab-q2-surge-cap slab) 0)
          (fx< old-eid 0) (fx< t1-slot 0)
          (fx< q2-slot 0) (fx>= q2-slot (lumi-nocache-slab-q2-surge-cap slab)))
    #f
    (let* ((sp?  (lumi-nocache-slab-split-gu? slab))
           (gbuf (s32vector-ref (lumi-nocache-slab-gu-bufs slab) li))
           (ubuf (if sp? (s32vector-ref (lumi-nocache-slab-up-bufs slab) li) -1))
           (dbuf (s32vector-ref (lumi-nocache-slab-dn-bufs slab) li))
           (gs   (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us   (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds   (vector-ref (lumi-nocache-slab-dn-strides slab) li))
           (ok?  (lumi-nocache-slab-requant-buf-to-q2-surge!
                   slab li old-eid q2-slot owner-tag
                   gbuf (* t1-slot gs) dbuf (* t1-slot ds)
                   unbind-ind-fn bind-ind-fn #t ubuf (* t1-slot us))))
      (when ok?
        (set! (lumi-nocache-slab-q2-t1-spills slab)
          (fx+ (lumi-nocache-slab-q2-t1-spills slab) 1)))
      ok?)))

;; Stream `plans = ((eid . q2-slot) ...)` via 4-expert transient staging (`storage_kind = 2`,
;; freed immediately if locally allocated -> `0 B` persistent overhead) + batched GPU Lloyd-Max
;; requantization, binding Bit-63-tagged `Q2_0_OPT` addresses into `e2addr` (Fused-GU & Split-GU!).
(def (lumi-nocache-slab-load-q2-surge-plans!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (gu-base-off : :integer) (dn-base-off : :integer)
       (plans : :list) owner-tag unbind-ind-fn bind-ind-fn
       (tmp-gu-opt : :fixnum := -1) (tmp-dn-opt : :fixnum := -1)
       (tmp-slots-opt : :fixnum := 4)
       (up-base-off : :integer := 0) (tmp-up-opt : :fixnum := -1)) => :fixnum
  (if (or (lumi-nocache-slab-closed? slab)
          (not (lumi-nocache-slab-q2-supported? slab))
          (fx<= (lumi-nocache-slab-q2-surge-cap slab) 0)
          (null? plans))
    0
    (let* ((prog  (lumi-nocache-slab-prog slab))
           (mi    (lumi-nocache-slab-mmap-idx slab))
           (sp?   (lumi-nocache-slab-split-gu? slab))
           (gs    (vector-ref (lumi-nocache-slab-gu-strides slab) li))
           (us    (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
           (ds    (vector-ref (lumi-nocache-slab-dn-strides slab) li))
           (q2gs  (vector-ref (%comp-gu-strides slab) li))
           (q2us  (if sp? (vector-ref (%comp-up-strides slab) li) 0))
           (q2ds  (vector-ref (%comp-dn-strides slab) li))
           (gt    (s32vector-ref (:- (lumi-nocache-slab-q2-gu-types slab) :s32vector) li))
           (dt    (s32vector-ref (:- (lumi-nocache-slab-q2-dn-types slab) :s32vector) li))
           (p-gu  (%q2-pso-for-type slab gt))
           (p-dn  (%q2-pso-for-type slab dt))
           (gnb   (s32vector-ref (:- (lumi-nocache-slab-q2-gu-nblks slab) :s32vector) li))
           (dnb   (s32vector-ref (:- (lumi-nocache-slab-q2-dn-nblks slab) :s32vector) li))
           (dst-g (s32vector-ref (:- (lumi-nocache-slab-q2-surge-gu-bufs slab) :s32vector) li))
           (dst-u (if sp? (s32vector-ref (:- (lumi-nocache-slab-q2-surge-up-bufs slab) :s32vector) li) -1))
           (dst-d (s32vector-ref (:- (lumi-nocache-slab-q2-surge-dn-bufs slab) :s32vector) li))
           (e2s   (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-e2s-vec slab) :vector) li) :s32vector))
           (seid  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids slab) :vector) li) :s32vector))
           (sown  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-own slab) :vector) li) :vector))
           (lv    (:- (lumi-nocache-slab-q2-surge-live-v slab) :s32vector))
           (tape  (:- (lumi-nocache-slab-req-tape-u8 slab) :u8vector))
           (cmax  (fxmax 1 (fxmin 4 tmp-slots-opt)))
           (own-t? (or (fx< tmp-gu-opt 0) (fx< tmp-dn-opt 0) (and sp? (fx< tmp-up-opt 0))))
           (tgu   (if own-t? (gpu-prog-alloc-raw-buf! prog (* cmax gs) 2) tmp-gu-opt))
           (tup   (if own-t? (if (and sp? (fx>= tgu 0)) (gpu-prog-alloc-raw-buf! prog (* cmax us) 2) 0) tmp-up-opt))
           (tdn   (if own-t? (if (and (fx>= tgu 0) (or (not sp?) (fx>= tup 0))) (gpu-prog-alloc-raw-buf! prog (* cmax ds) 2) -1) tmp-dn-opt))
           (st-sz +actor-staging-nvme-stripe-bytes+)
           (ng    (actor-staging-stripe-count gs st-sz))
           (nu    (if sp? (actor-staging-stripe-count us st-sz) 0))
           (nd    (actor-staging-stripe-count ds st-sz))
           (eb    (+ gs us ds))
           (done  0))
      (if (or (fx< tgu 0) (fx< tdn 0) (and sp? (fx< tup 0)) (fx< p-gu 0) (fx< p-dn 0))
        (begin
          (when (and own-t? (fx>= tgu 0)) (gpu-prog-free-buf! prog tgu))
          (when (and own-t? sp? (fx>= tup 0)) (gpu-prog-free-buf! prog tup))
          (when (and own-t? (fx>= tdn 0)) (gpu-prog-free-buf! prog tdn))
          0)
        (begin
          ;; Pass 1: Strict S4 unbind of any overwritten Q2 slots before GPU requant.
          (for-each
            (lambda (mp)
              (let* ((slot (:- (cdr mp) :fixnum))
                     (old  (s32vector-ref seid slot)))
                (when (fx>= old 0)
                  (s32vector-set! e2s old -1)
                  (s32vector-set! seid slot -1)
                  (vector-set! sown slot #f)
                  (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
                  (when (and (fx< (lumi-nocache-slab-lookup-surge-slot slab li old) 0)
                             (procedure? unbind-ind-fn))
                    (unbind-ind-fn li old))
                  (set! (lumi-nocache-slab-surge-replacements slab)
                    (fx+ (lumi-nocache-slab-surge-replacements slab) 1)))))
            plans)
          ;; Pass 2: Chunked `<= 4` F_NOCACHE DMA -> 1 batched GPU Lloyd-Max CB -> Bit-63 bind!
          (let lp ((rem plans))
            (when (pair? rem)
              (let take ((xs rem) (k 0) (chunk '()))
                (if (or (null? xs) (fx>= k cmax))
                  (let* ((ch    (reverse chunk))
                         (cn    (length ch))
                         (tks   (make-s32vector (fxmax 1 (fx* cn (fx+ ng (fx+ nu nd)))) -1))
                         (n-tks 0)
                         (ops-per (if sp? 3 2)))
                    (let dlp ((ys ch) (j 0))
                      (when (pair? ys)
                        (let ((eid (:- (caar ys) :fixnum)))
                          (set! n-tks
                            (gpu-prog-copy-mmap-stripes-async!
                              prog mi (+ gu-base-off (* eid gs)) tgu (* j gs) gs tks n-tks st-sz))
                          (when sp?
                            (set! n-tks
                              (gpu-prog-copy-mmap-stripes-async!
                                prog mi (+ up-base-off (* eid us)) tup (* j us) us tks n-tks st-sz)))
                          (set! n-tks
                            (gpu-prog-copy-mmap-stripes-async!
                              prog mi (+ dn-base-off (* eid ds)) tdn (* j ds) ds tks n-tks st-sz))
                          (dlp (cdr ys) (fx+ j 1)))))
                    (when (fx> n-tks 0)
                      (let ((arc (gpu-prog-await-async-io-tickets! prog tks n-tks)))
                        (when (not (fx= arc 0))
                          (when own-t?
                            (gpu-prog-free-buf! prog tgu)
                            (when sp? (gpu-prog-free-buf! prog tup))
                            (gpu-prog-free-buf! prog tdn))
                          (error "lumi-nocache-slab-load-q2-surge-plans!: async F_NOCACHE DMA failed" li n-tks arc))))
                    (let qlp ((ys ch) (j 0))
                      (when (pair? ys)
                        (let ((slot (:- (cdar ys) :fixnum))
                              (base (fx* j ops-per)))
                          (pack-gpu-dispatch-256b! tape base +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
                            (list (list 0 (%h-dev tgu) (* j gs))
                                  (list 1 (%h-dev dst-g) (* slot q2gs)))
                            (list (list 2 gnb)))
                          (if sp?
                            (begin
                              (pack-gpu-dispatch-256b! tape (fx+ base 1) +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
                                (list (list 0 (%h-dev tup) (* j us))
                                      (list 1 (%h-dev dst-u) (* slot q2us)))
                                (list (list 2 gnb)))
                              (pack-gpu-dispatch-256b! tape (fx+ base 2) +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                                (list (list 0 (%h-dev tdn) (* j ds))
                                      (list 1 (%h-dev dst-d) (* slot q2ds)))
                                (list (list 2 dnb))))
                            (pack-gpu-dispatch-256b! tape (fx+ base 1) +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                              (list (list 0 (%h-dev tdn) (* j ds))
                                    (list 1 (%h-dev dst-d) (* slot q2ds)))
                              (list (list 2 dnb))))
                          (qlp (cdr ys) (fx+ j 1)))))
                    (let ((tk (gpu-prog-submit-tape! prog tape (fx* cn ops-per) 0)))
                      (when (and (fx>= tk 0) (fx= (gpu-prog-wait-ticket! prog tk) 0))
                        (for-each
                          (lambda (mp)
                            (let ((eid  (:- (car mp) :fixnum))
                                  (slot (:- (cdr mp) :fixnum)))
                              (s32vector-set! e2s eid slot)
                              (s32vector-set! seid slot eid)
                              (vector-set! sown slot owner-tag)
                              (s32vector-set! lv li (fx+ (s32vector-ref lv li) 1))
                              (when (procedure? bind-ind-fn)
                                (let-values (((ga ua da) (lumi-nocache-slab-q2-surge-slot-gpu-addrs slab li slot)))
                                  (bind-ind-fn li eid ga ua da)))))
                          ch)
                        (set! done (fx+ done cn))
                        (set! (lumi-nocache-slab-nocache-loads slab)
                          (fx+ (lumi-nocache-slab-nocache-loads slab) cn))
                        (set! (lumi-nocache-slab-nocache-bytes slab)
                          (+ (lumi-nocache-slab-nocache-bytes slab) (* cn eb)))
                        (set! (lumi-nocache-slab-q2-requants slab)
                          (fx+ (lumi-nocache-slab-q2-requants slab) cn))
                        (set! (lumi-nocache-slab-surge-hot-loads slab)
                          (fx+ (lumi-nocache-slab-surge-hot-loads slab) cn))))
                    (lp xs))
                  (take (cdr xs) (fx+ k 1) (cons (car xs) chunk))))))
          (when own-t?
            (gpu-prog-free-buf! prog tgu)
            (when sp? (gpu-prog-free-buf! prog tup))
            (gpu-prog-free-buf! prog tdn))
          done)))))

;; Zero-Zombie Causal Unload of a single Ontology Concept owner (`OEH-2` / `EQD-1`):
;; leaves Base-Core and surviving active intents bitwise untouched; if all `Q4` and `Q2`
;; surge slots become empty, releases BOTH Elastic Surge tiers back to macOS!
(def (lumi-nocache-slab-causal-unload-owner!
       (slab : lumi-nocache-slab) owner-tag unbind-ind-fn) => :fixnum
  (if (or (lumi-nocache-slab-closed? slab)
          (and (fx<= (lumi-nocache-slab-surge-cap slab) 0)
               (fx<= (lumi-nocache-slab-q2-surge-cap slab) 0)))
    0
    (let* ((nl     (lumi-nocache-slab-n-layers slab))
           (scap   (lumi-nocache-slab-surge-cap slab))
           (q2cap  (lumi-nocache-slab-q2-surge-cap slab))
           (freed4 0)
           (freed2 0))
      (when (fx> scap 0)
        (let ((e2sv (:- (lumi-nocache-slab-surge-e2s-vec slab) :vector))
              (seiv (:- (lumi-nocache-slab-surge-slot-eids slab) :vector))
              (sowv (:- (lumi-nocache-slab-surge-slot-own slab) :vector))
              (lv   (:- (lumi-nocache-slab-surge-live-v slab) :s32vector)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (let ((e2s  (:- (vector-ref e2sv l) :s32vector))
                  (seid (:- (vector-ref seiv l) :s32vector))
                  (sown (:- (vector-ref sowv l) :vector)))
              (do ((s 0 (fx+ s 1))) ((fx>= s scap))
                (let ((eid (s32vector-ref seid s))
                      (own (vector-ref sown s)))
                  (when (and (fx>= eid 0) (equal? own owner-tag))
                    (when (procedure? unbind-ind-fn) (unbind-ind-fn l eid))
                    (s32vector-set! e2s eid -1)
                    (s32vector-set! seid s -1)
                    (vector-set! sown s #f)
                    (s32vector-set! lv l (fxmax 0 (fx- (s32vector-ref lv l) 1)))
                    (set! freed4 (fx+ freed4 1)))))))))
      (when (fx> q2cap 0)
        (let ((e2sv (:- (lumi-nocache-slab-q2-surge-e2s-vec slab) :vector))
              (seiv (:- (lumi-nocache-slab-q2-surge-slot-eids slab) :vector))
              (sowv (:- (lumi-nocache-slab-q2-surge-slot-own slab) :vector))
              (lv   (:- (lumi-nocache-slab-q2-surge-live-v slab) :s32vector)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (let ((e2s  (:- (vector-ref e2sv l) :s32vector))
                  (seid (:- (vector-ref seiv l) :s32vector))
                  (sown (:- (vector-ref sowv l) :vector)))
              (do ((s 0 (fx+ s 1))) ((fx>= s q2cap))
                (let ((eid (s32vector-ref seid s))
                      (own (vector-ref sown s)))
                  (when (and (fx>= eid 0) (equal? own owner-tag))
                    (when (procedure? unbind-ind-fn) (unbind-ind-fn l eid))
                    (s32vector-set! e2s eid -1)
                    (s32vector-set! seid s -1)
                    (vector-set! sown s #f)
                    (s32vector-set! lv l (fxmax 0 (fx- (s32vector-ref lv l) 1)))
                    (set! freed2 (fx+ freed2 1)))))))))
      (when (fx> freed4 0)
        (set! (lumi-nocache-slab-surge-causal-u slab)
          (fx+ (lumi-nocache-slab-surge-causal-u slab) freed4)))
      (when (fx> freed2 0)
        (set! (lumi-nocache-slab-q2-causal-u slab)
          (fx+ (lumi-nocache-slab-q2-causal-u slab) freed2)))
      (when (and (fx= (lumi-nocache-slab-surge-live-count slab) 0)
                 (fx= (lumi-nocache-slab-q2-surge-live-count slab) 0))
        (lumi-nocache-slab-unload-surge! slab unbind-ind-fn))
      (fx+ freed4 freed2))))

;; Instant Dual-Tier Elastic Surge Contraction (`OEH-1` / `OEH-2` / `EQD-1`):
;; zeroes ALL `Q4` and `Q2` surge `e2addr` pointers FIRST, then frees ALL surge
;; `MTLBuffer`s (`removeAllocation:` + `MTLPurgeableStateEmpty`), snapping footprint to Base Floor!
(def (lumi-nocache-slab-unload-surge! (slab : lumi-nocache-slab) unbind-ind-fn) => :fixnum
  (if (and (fx<= (lumi-nocache-slab-surge-cap slab) 0)
           (fx<= (lumi-nocache-slab-q2-surge-cap slab) 0))
    0
    (let* ((prog  (lumi-nocache-slab-prog slab))
           (nl    (lumi-nocache-slab-n-layers slab))
           (scap  (lumi-nocache-slab-surge-cap slab))
           (q2cap (lumi-nocache-slab-q2-surge-cap slab))
           (seiv  (lumi-nocache-slab-surge-slot-eids slab))
           (q2sv  (lumi-nocache-slab-q2-surge-slot-eids slab))
           (unb4  0)
           (unb2  0))
      (when (and (fx> scap 0) (vector? seiv) (procedure? unbind-ind-fn))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((seid (:- (vector-ref seiv l) :s32vector)))
            (do ((s 0 (fx+ s 1))) ((fx>= s scap))
              (let ((eid (s32vector-ref seid s)))
                (when (fx>= eid 0)
                  (unbind-ind-fn l eid)
                  (set! unb4 (fx+ unb4 1)))))))
        (when (fx> unb4 0)
          (set! (lumi-nocache-slab-surge-causal-u slab)
            (fx+ (lumi-nocache-slab-surge-causal-u slab) unb4))))
      (when (and (fx> q2cap 0) (vector? q2sv) (procedure? unbind-ind-fn))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((seid (:- (vector-ref q2sv l) :s32vector)))
            (do ((s 0 (fx+ s 1))) ((fx>= s q2cap))
              (let ((eid (s32vector-ref seid s)))
                (when (fx>= eid 0)
                  (unbind-ind-fn l eid)
                  (set! unb2 (fx+ unb2 1)))))))
        (when (fx> unb2 0)
          (set! (lumi-nocache-slab-q2-causal-u slab)
            (fx+ (lumi-nocache-slab-q2-causal-u slab) unb2))))
      (when prog
        (when (gpu-program? prog)
          (gpu-prog-release-tickets! prog))
        (%free-s32-bufs! prog (lumi-nocache-slab-surge-gu-bufs slab))
        (when (lumi-nocache-slab-split-gu? slab)
          (%free-s32-bufs! prog (lumi-nocache-slab-surge-up-bufs slab)))
        (%free-s32-bufs! prog (lumi-nocache-slab-surge-dn-bufs slab))
        (%free-s32-bufs! prog (lumi-nocache-slab-q2-surge-gu-bufs slab))
        (when (lumi-nocache-slab-split-gu? slab)
          (%free-s32-bufs! prog (lumi-nocache-slab-q2-surge-up-bufs slab)))
        (%free-s32-bufs! prog (lumi-nocache-slab-q2-surge-dn-bufs slab))
        (when (gpu-program? prog)
          (let ((ftape (make-u8vector +dev-disp-bytes+ 0))
                (tbuf  (lumi-nocache-slab-tmp-addr-buf slab)))
            (if (fx>= tbuf 0)
              (pack-gpu-dispatch-256b! ftape 0 +dev-disp-blit-zero+ 0 4 0 0 0 0 0
                (list (list 0 (%h-dev tbuf) 0)) '())
              (pack-gpu-dispatch-256b! ftape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '()))
            (let ((ftk (gpu-prog-submit-tape! prog ftape 1 0)))
              (when (and (fixnum? ftk) (fx>= ftk 0))
                (gpu-prog-wait-ticket! prog ftk))))
          (gpu-prog-release-tickets! prog)))
      (set! (lumi-nocache-slab-surge-cap slab) 0)
      (set! (lumi-nocache-slab-surge-mib slab) 0)
      (set! (lumi-nocache-slab-surge-gu-bufs slab) #f)
      (set! (lumi-nocache-slab-surge-up-bufs slab) #f)
      (set! (lumi-nocache-slab-surge-dn-bufs slab) #f)
      (set! (lumi-nocache-slab-surge-gu-bases slab) #f)
      (set! (lumi-nocache-slab-surge-up-bases slab) #f)
      (set! (lumi-nocache-slab-surge-dn-bases slab) #f)
      (set! (lumi-nocache-slab-surge-e2s-vec slab) #f)
      (set! (lumi-nocache-slab-surge-slot-eids slab) #f)
      (set! (lumi-nocache-slab-surge-slot-own slab) #f)
      (set! (lumi-nocache-slab-surge-live-v slab) #f)
      (set! (lumi-nocache-slab-compressed-tier slab) 0)
      (set! (lumi-nocache-slab-q2-surge-cap slab) 0)
      (set! (lumi-nocache-slab-q2-surge-mib slab) 0)
      (set! (lumi-nocache-slab-q2-surge-gu-bufs slab) #f)
      (set! (lumi-nocache-slab-q2-surge-up-bufs slab) #f)
      (set! (lumi-nocache-slab-q2-surge-dn-bufs slab) #f)
      (set! (lumi-nocache-slab-q2-surge-gu-bases slab) #f)
      (set! (lumi-nocache-slab-q2-surge-up-bases slab) #f)
      (set! (lumi-nocache-slab-q2-surge-dn-bases slab) #f)
      (set! (lumi-nocache-slab-q2-surge-e2s-vec slab) #f)
      (set! (lumi-nocache-slab-q2-surge-slot-eids slab) #f)
      (set! (lumi-nocache-slab-q2-surge-slot-own slab) #f)
      (set! (lumi-nocache-slab-q2-surge-live-v slab) #f)
      (set! (lumi-nocache-slab-surge-unloads slab)
        (fx+ (lumi-nocache-slab-surge-unloads slab) 1))
      (fx+ unb4 unb2))))

(def (lumi-nocache-slab-close! slab) => :void
  (when (and (lumi-nocache-slab? slab)
             (not (lumi-nocache-slab-closed? (:- slab lumi-nocache-slab))))
    (let* ((s    (:- slab lumi-nocache-slab))
           (prog (lumi-nocache-slab-prog s)))
      (lumi-nocache-slab-unload-surge! s #f)
      (set! (lumi-nocache-slab-closed? s) #t)
      (when prog
        (gpu-prog-set-suppress-mmap-advise! prog #f)
        (%free-s32-bufs! prog (lumi-nocache-slab-gu-bufs s))
        (when (lumi-nocache-slab-split-gu? s)
          (%free-s32-bufs! prog (lumi-nocache-slab-up-bufs s)))
        (%free-s32-bufs! prog (lumi-nocache-slab-dn-bufs s))
        (when (fx>= (lumi-nocache-slab-tmp-addr-buf s) 0)
          (gpu-prog-free-buf! prog (lumi-nocache-slab-tmp-addr-buf s))
          (set! (lumi-nocache-slab-tmp-addr-buf s) -1)))))
  (void))

(def (lumi-nocache-slab-stats slab) => :list
  (if (not (lumi-nocache-slab? slab))
    '((lumi-nocache-active? . #f))
    (let ((s (:- slab lumi-nocache-slab)))
      `((lumi-nocache-active?   . ,(not (lumi-nocache-slab-closed? s)))
        (lumi-rss-budget-mib    . ,(lumi-nocache-slab-rss-budget-mib s))
        (lumi-tier1-slab-mib    . ,(lumi-nocache-slab-tier1-slab-mib s))
        (lumi-tier2-ring-mib    . ,(lumi-nocache-slab-tier2-ring-mib s))
        (lumi-nocache-loads     . ,(lumi-nocache-slab-nocache-loads s))
        (lumi-nocache-bytes-mb  . ,(quotient (lumi-nocache-slab-nocache-bytes s) 1048576))
        (lumi-inplace-evicts    . ,(lumi-nocache-slab-inplace-evicts s))
        (lumi-mmap-expert-binds . 0)
        (lumi-t2-to-t1-blits    . ,(lumi-nocache-slab-t2-to-t1-blits s))
        (lumi-t2-blit-bytes-mb  . ,(quotient (lumi-nocache-slab-t2-blit-bytes s) 1048576))
        (oeh-surge-active?      . ,(or (fx> (lumi-nocache-slab-surge-cap s) 0)
                                       (fx> (lumi-nocache-slab-q2-surge-cap s) 0)))
        (oeh-surge-cap          . ,(lumi-nocache-slab-surge-cap s))
        (oeh-q2-supported?      . ,(lumi-nocache-slab-q2-supported? s))
        (oeh-q3-supported?      . ,(lumi-nocache-slab-q3-supported? s))
        (oeh-compressed-tier    . ,(lumi-nocache-slab-compressed-tier s))
        (oeh-q2-surge-cap       . ,(lumi-nocache-slab-q2-surge-cap s))
        (oeh-total-surge-cap    . ,(fx+ (lumi-nocache-slab-surge-cap s)
                                        (lumi-nocache-slab-q2-surge-cap s)))
        (oeh-surge-mib          . ,(fx+ (lumi-nocache-slab-surge-mib s)
                                        (lumi-nocache-slab-q2-surge-mib s)))
        (oeh-q2-surge-mib       . ,(lumi-nocache-slab-q2-surge-mib s))
        (oeh-surge-live-slots   . ,(lumi-nocache-slab-surge-live-count s))
        (oeh-q2-surge-live-slots . ,(lumi-nocache-slab-q2-surge-live-count s))
        (oeh-q2-requants        . ,(lumi-nocache-slab-q2-requants s))
        (oeh-q2-demotions       . ,(lumi-nocache-slab-q2-demotions s))
        (oeh-q2-t1-spills       . ,(lumi-nocache-slab-q2-t1-spills s))
        (oeh-q4-to-t1-blits     . ,(lumi-nocache-slab-q4-to-t1-blits s))
        (oeh-surge-mounts       . ,(lumi-nocache-slab-surge-mounts s))
        (oeh-surge-unloads      . ,(lumi-nocache-slab-surge-unloads s))
        (oeh-surge-hot-loads    . ,(lumi-nocache-slab-surge-hot-loads s))
        (oeh-surge-causal-unloads . ,(fx+ (lumi-nocache-slab-surge-causal-u s)
                                          (lumi-nocache-slab-q2-causal-u s)))
        (oeh-surge-replacements . ,(lumi-nocache-slab-surge-replacements s))
        (oeh-t2-to-surge-blits  . ,(lumi-nocache-slab-t2-to-surge-blits s))))))
