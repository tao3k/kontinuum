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
        "device-program.ss")

(export
  (struct-out lumi-nocache-slab)
  lumi-nocache-slab-create!
  lumi-nocache-slab-tier1-arg
  lumi-nocache-slab-slot-gpu-addrs
  lumi-nocache-slab-load-plans!
  lumi-nocache-slab-blit-t2-to-t1!
  lumi-nocache-slab-record-evicts!
  lumi-nocache-slab-mount-surge!
  lumi-nocache-slab-unload-surge!
  lumi-nocache-slab-load-surge-plans!
  lumi-nocache-slab-blit-t2-to-surge!
  lumi-nocache-slab-causal-unload-owner!
  lumi-nocache-slab-lookup-surge-slot
  lumi-nocache-slab-surge-arg
  lumi-nocache-slab-surge-slot-gpu-addrs
  lumi-nocache-slab-surge-live-at
  lumi-nocache-slab-surge-live-count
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
              (begin
                (gpu-prog-set-suppress-mmap-advise! prog #t)
                (make-lumi-nocache-slab
                  prog mmap-idx nl split-gu?
                  (fxmax 0 rss-budget-mib)
                  (:- (quotient (+ tot-b 1048575) 1048576) :fixnum)
                  (fxmax 0 tier2-ring-mib)
                  lcaps gbufs ubufs dbufs gbases ubases dbases gstrs ustrs dstrs
                  tbuf tmp2
                  0 0 0 #f #f #f #f #f #f #f #f #f #f
                  0 0 0 0 0 0 0 0 0 0 0 #f)))))))))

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
       (t2-slot : :fixnum) (t2-gs : :integer) (t2-us : :integer) (t2-ds : :integer)) => :boolean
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
      (set! (lumi-nocache-slab-t2-to-t1-blits slab)
        (fx+ (lumi-nocache-slab-t2-to-t1-blits slab) 1))
      (set! (lumi-nocache-slab-t2-blit-bytes slab)
        (+ (lumi-nocache-slab-t2-blit-bytes slab) gs us ds))
      #t)))

(def (lumi-nocache-slab-record-evicts! (slab : lumi-nocache-slab) (n : :fixnum)) => :void
  (when (fx> n 0)
    (set! (lumi-nocache-slab-inplace-evicts slab)
      (fx+ (lumi-nocache-slab-inplace-evicts slab) n)))
  (void))

;; ── On-Demand Elastic Surge Slab Lifecycle (`OEH-1` / `OEH-2`) ──────────────

(def (lumi-nocache-slab-mount-surge!
       (slab : lumi-nocache-slab) (n-experts : :fixnum) (surge-cap-per-layer : :fixnum)
       (unbind-fn : :t := #f)) => :boolean
  (cond
    ((or (lumi-nocache-slab-closed? slab) (fx<= surge-cap-per-layer 0) (fx<= n-experts 0)) #f)
    ((fx>= (lumi-nocache-slab-surge-cap slab) surge-cap-per-layer) #t)
    (else
     (when (fx> (lumi-nocache-slab-surge-cap slab) 0)
       (lumi-nocache-slab-unload-surge! slab unbind-fn))
     (let* ((prog  (lumi-nocache-slab-prog slab))
            (nl    (lumi-nocache-slab-n-layers slab))
            (sp?   (lumi-nocache-slab-split-gu? slab))
            (tbuf  (lumi-nocache-slab-tmp-addr-buf slab))
            (tmp2  (lumi-nocache-slab-tmp2-u32 slab))
            (gstrs (lumi-nocache-slab-gu-strides slab))
            (ustrs (lumi-nocache-slab-up-strides slab))
            (dstrs (lumi-nocache-slab-dn-strides slab)))
       (let-values (((ok? gbufs ubufs dbufs gbases ubases dbases tot-b)
                     (%alloc-layer-slabs!
                       prog tbuf tmp2 nl sp?
                       (lambda (_l) surge-cap-per-layer) gstrs ustrs dstrs)))
         (if (not ok?)
           #f
           (let ((e2sv (make-vector nl #f))
                 (seid (make-vector nl #f))
                 (sown (make-vector nl #f)))
             (do ((l 0 (fx+ l 1))) ((fx>= l nl))
               (vector-set! e2sv l (make-s32vector n-experts -1))
               (vector-set! seid l (make-s32vector surge-cap-per-layer -1))
               (vector-set! sown l (make-vector surge-cap-per-layer #f)))
             (set! (lumi-nocache-slab-surge-cap slab) surge-cap-per-layer)
             (set! (lumi-nocache-slab-surge-mib slab) (:- (quotient (+ tot-b 1048575) 1048576) :fixnum))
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
             (set! (lumi-nocache-slab-surge-live-v slab) (make-s32vector nl 0))
             (set! (lumi-nocache-slab-surge-mounts slab) (fx+ (lumi-nocache-slab-surge-mounts slab) 1))
             #t)))))))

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

;; Zero-Zombie Causal Unload of a single Ontology Concept owner (`OEH-2`):
;; leaves Base-Core and surviving active intents bitwise untouched; if all surge
;; slots become empty, releases the Elastic Surge `MTLBuffer`s back to macOS!
(def (lumi-nocache-slab-causal-unload-owner!
       (slab : lumi-nocache-slab) owner-tag unbind-ind-fn) => :fixnum
  (if (or (lumi-nocache-slab-closed? slab) (fx<= (lumi-nocache-slab-surge-cap slab) 0))
    0
    (let* ((nl   (lumi-nocache-slab-n-layers slab))
           (scap (lumi-nocache-slab-surge-cap slab))
           (e2sv (:- (lumi-nocache-slab-surge-e2s-vec slab) :vector))
           (seiv (:- (lumi-nocache-slab-surge-slot-eids slab) :vector))
           (sowv (:- (lumi-nocache-slab-surge-slot-own slab) :vector))
           (lv   (:- (lumi-nocache-slab-surge-live-v slab) :s32vector))
           (freed 0))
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
                (set! freed (fx+ freed 1)))))))
      (when (fx> freed 0)
        (set! (lumi-nocache-slab-surge-causal-u slab)
          (fx+ (lumi-nocache-slab-surge-causal-u slab) freed)))
      (when (fx= (lumi-nocache-slab-surge-live-count slab) 0)
        (lumi-nocache-slab-unload-surge! slab unbind-ind-fn))
      freed)))

;; Instant Elastic Surge Contraction (`OEH-1` / `OEH-2`):
;; zeroes all surge `e2addr` pointers FIRST, then frees all surge `MTLBuffer`s
;; (`removeAllocation:` + `MTLPurgeableStateEmpty`), snapping physical footprint back to Base Floor!
(def (lumi-nocache-slab-unload-surge! (slab : lumi-nocache-slab) unbind-ind-fn) => :fixnum
  (if (fx<= (lumi-nocache-slab-surge-cap slab) 0)
    0
    (let* ((prog (lumi-nocache-slab-prog slab))
           (nl   (lumi-nocache-slab-n-layers slab))
           (scap (lumi-nocache-slab-surge-cap slab))
           (seiv (lumi-nocache-slab-surge-slot-eids slab))
           (unb  0))
      (when (and (vector? seiv) (procedure? unbind-ind-fn))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((seid (:- (vector-ref seiv l) :s32vector)))
            (do ((s 0 (fx+ s 1))) ((fx>= s scap))
              (let ((eid (s32vector-ref seid s)))
                (when (fx>= eid 0)
                  (unbind-ind-fn l eid)
                  (set! unb (fx+ unb 1)))))))
        (when (fx> unb 0)
          (set! (lumi-nocache-slab-surge-causal-u slab)
            (fx+ (lumi-nocache-slab-surge-causal-u slab) unb))))
      (when prog
        ;; Drain completed Metal tickets FIRST so `n_active_tickets == 0` and
        ;; `gpu-prog-free-buf!` immediately purges (`MTLPurgeableStateEmpty`) +
        ;; removes from `weight_res_sets[0]` instead of quarantining buffers!
        (when (gpu-program? prog)
          (gpu-prog-release-tickets! prog))
        (%free-s32-bufs! prog (lumi-nocache-slab-surge-gu-bufs slab))
        (when (lumi-nocache-slab-split-gu? slab)
          (%free-s32-bufs! prog (lumi-nocache-slab-surge-up-bufs slab)))
        (%free-s32-bufs! prog (lumi-nocache-slab-surge-dn-bufs slab))
        ;; Immediately commit dirty Metal `weight_res_sets[0]` AND run a 4-byte `BLIT_ZERO`
        ;; command encoder on `tmp-addr-buf` so AGX GPU firmware unwires removed allocations
        ;; in `< 1 ms` right inside contraction (not waiting for the next inference turn!).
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
      (set! (lumi-nocache-slab-surge-unloads slab)
        (fx+ (lumi-nocache-slab-surge-unloads slab) 1))
      unb)))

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
        (oeh-surge-active?      . ,(fx> (lumi-nocache-slab-surge-cap s) 0))
        (oeh-surge-cap          . ,(lumi-nocache-slab-surge-cap s))
        (oeh-surge-mib          . ,(lumi-nocache-slab-surge-mib s))
        (oeh-surge-live-slots   . ,(lumi-nocache-slab-surge-live-count s))
        (oeh-surge-mounts       . ,(lumi-nocache-slab-surge-mounts s))
        (oeh-surge-unloads      . ,(lumi-nocache-slab-surge-unloads s))
        (oeh-surge-hot-loads    . ,(lumi-nocache-slab-surge-hot-loads s))
        (oeh-surge-causal-unloads . ,(lumi-nocache-slab-surge-causal-u s))
        (oeh-surge-replacements . ,(lumi-nocache-slab-surge-replacements s))
        (oeh-t2-to-surge-blits  . ,(lumi-nocache-slab-t2-to-surge-blits s))))))
