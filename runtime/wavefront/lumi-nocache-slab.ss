;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
;;;
;;; ESPA/LUMI Fixed-Capacity Zero-`mmap` `F_NOCACHE` GPU Tier-1 Expert Slab Pool
;;; (`runtime/wavefront/lumi-nocache-slab.ss`, `< 280 LOC`, `0` C/FFI edits).
;;;
;;; Eliminates BOTH `MTLResidencySet` full-model hard-wiring (`+13.75 GiB` wired)
;;; AND `mmap`-backed Tier-1 OS page-cache/fault storms (`204,268` faults on 35B):
;;;   - Allocates fixed-size per-layer shared Metal buffers (`lcap * stride`) ONCE,
;;;     registers each in `weight_res_sets[0]`, and captures its exact 64-bit GPU
;;;     virtual address `base64`.
;;;   - Materializes EVERY Tier-1 hot-expert fill and in-place replacement strictly
;;;     via non-blocking striped `F_NOCACHE` direct NVMe `pread` DMA
;;;     (`gpu-prog-copy-mmap-stripes-async!`) straight into `buf[slot * stride]`,
;;;     followed by direct 64-bit `e2addr` publication (`base64 + slot * stride`).
;;;   - Supports BOTH Fused (`gate_up + down`) and Split (`gate + up + down`) MoE
;;;     across `8slice`, `4slice`, `grouped-gemm`, and `1-CB` Indirect Superblocks.
;;;   - Physical GPU + host footprint stays strictly constant across unbounded turns
;;;     (`0` `mmap` expert binds, `0` `MADV_WILLNEED`, `0` OS page-cache growth).

(import (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        "device-program.ss")

(export
  (struct-out lumi-nocache-slab)
  lumi-nocache-slab-create!
  lumi-nocache-slab-tier1-arg
  lumi-nocache-slab-slot-gpu-addrs
  lumi-nocache-slab-load-plans!
  lumi-nocache-slab-record-evicts!
  lumi-nocache-slab-close!
  lumi-nocache-slab-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct lumi-nocache-slab
  (prog
   (mmap-idx       : :fixnum)
   (n-layers       : :fixnum)
   (split-gu?      : :boolean)
   (rss-budget-mib : :fixnum)
   (tier1-slab-mib : :fixnum)
   (tier2-ring-mib : :fixnum)
   (layer-caps     : :s32vector)
   (gu-bufs        : :s32vector)
   (up-bufs        : :s32vector)
   (dn-bufs        : :s32vector)
   (gu-bases       : :vector)
   (up-bases       : :vector)
   (dn-bases       : :vector)
   (gu-strides     : :vector)
   (up-strides     : :vector)
   (dn-strides     : :vector)
   (tmp-addr-buf   : :fixnum)
   (tmp2-u32       : :u32vector)
   (nocache-loads  : :fixnum)
   (nocache-bytes  : :integer)
   (inplace-evicts : :fixnum)
   (closed?        : :boolean))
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

(def (%free-s32-bufs! prog (v : :s32vector)) => :void
  (let ((n (s32vector-length v)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((bid (s32vector-ref v i)))
        (when (fx>= bid 0)
          (gpu-prog-free-buf! prog bid)
          (s32vector-set! v i -1)))))
  (void))

;; Create fixed-capacity per-layer `F_NOCACHE` GPU Tier-1 slab pool.
;; Fails closed cleanly (freeing all partial allocations and returning `#f`) on any error.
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
        (let* ((tmp2   (make-u32vector 2 0))
               (lcaps  (make-s32vector nl 0))
               (gbufs  (make-s32vector nl -1))
               (ubufs  (make-s32vector (if split-gu? nl 0) -1))
               (dbufs  (make-s32vector nl -1))
               (gbases (make-vector nl 0))
               (ubases (make-vector (if split-gu? nl 0) 0))
               (dbases (make-vector nl 0))
               (gstrs  (make-vector nl 0))
               (ustrs  (make-vector (if split-gu? nl 0) 0))
               (dstrs  (make-vector nl 0))
               (tot-b  0)
               (ok?    #t))
          (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
            (let* ((lc (fxmax 0 (:- (layer-cap-fn l) :fixnum)))
                   (gs (gu-stride-fn l))
                   (us (if split-gu? (up-stride-fn l) 0))
                   (ds (dn-stride-fn l)))
              (s32vector-set! lcaps l lc)
              (vector-set! gstrs l gs)
              (when split-gu? (vector-set! ustrs l us))
              (vector-set! dstrs l ds)
              (when (fx> lc 0)
                (let* ((gb-sz (* lc gs))
                       (ub-sz (if split-gu? (* lc us) 0))
                       (db-sz (* lc ds))
                       ;; Enforce uint32 byte-offset safety for direct dispatch records.
                       (sz-ok? (and (> gb-sz 0) (<= gb-sz #xFFFFFFFF)
                                    (> db-sz 0) (<= db-sz #xFFFFFFFF)
                                    (or (not split-gu?) (and (> ub-sz 0) (<= ub-sz #xFFFFFFFF))))))
                  (if (not sz-ok?)
                    (set! ok? #f)
                    (let* ((gb (gpu-prog-alloc-raw-buf! prog gb-sz 0))
                           (ub (if (and split-gu? (fx>= gb 0)) (gpu-prog-alloc-raw-buf! prog ub-sz 0) 0))
                           (db (if (and (fx>= gb 0) (or (not split-gu?) (fx>= ub 0)))
                                 (gpu-prog-alloc-raw-buf! prog db-sz 0)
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
          (if (not ok?)
            (begin
              (%free-s32-bufs! prog gbufs)
              (when split-gu? (%free-s32-bufs! prog ubufs))
              (%free-s32-bufs! prog dbufs)
              (gpu-prog-free-buf! prog tbuf)
              #f)
            (begin
              (gpu-prog-set-suppress-mmap-advise! prog #t)
              (make-lumi-nocache-slab
                prog mmap-idx nl split-gu?
                (fxmax 0 rss-budget-mib)
                (:- (quotient (+ tot-b 1048575) 1048576) :fixnum)
                (fxmax 0 tier2-ring-mib)
                lcaps gbufs ubufs dbufs gbases ubases dbases gstrs ustrs dstrs
                tbuf tmp2 0 0 0 #f))))))))

;; Resolve direct buffer dispatch tuple `(arg-slot hdev byte-offset)` for a Tier-1 slot
;; in `8slice` / `4slice` kernels (zero `mmap` weight handles!).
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

;; Compute exact 64-bit GPU addresses `(values ga ua da)` for `(li, slot)`.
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

;; Stream ALL `(eid . slot)` bind plans for layer `li` in ONE parallel async `F_NOCACHE`
;; direct NVMe DMA batch straight into the fixed GPU Tier-1 `MTLBuffer`s (`0` `mmap` faults,
;; `0` OS page-cache growth, `0` `MADV_WILLNEED`!).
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

(def (lumi-nocache-slab-record-evicts! (slab : lumi-nocache-slab) (n : :fixnum)) => :void
  (when (fx> n 0)
    (set! (lumi-nocache-slab-inplace-evicts slab)
      (fx+ (lumi-nocache-slab-inplace-evicts slab) n)))
  (void))

(def (lumi-nocache-slab-close! slab) => :void
  (when (and (lumi-nocache-slab? slab)
             (not (lumi-nocache-slab-closed? (:- slab lumi-nocache-slab))))
    (let* ((s    (:- slab lumi-nocache-slab))
           (prog (lumi-nocache-slab-prog s)))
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
      `((lumi-nocache-active?  . ,(not (lumi-nocache-slab-closed? s)))
        (lumi-rss-budget-mib   . ,(lumi-nocache-slab-rss-budget-mib s))
        (lumi-tier1-slab-mib   . ,(lumi-nocache-slab-tier1-slab-mib s))
        (lumi-tier2-ring-mib   . ,(lumi-nocache-slab-tier2-ring-mib s))
        (lumi-nocache-loads    . ,(lumi-nocache-slab-nocache-loads s))
        (lumi-nocache-bytes-mb . ,(quotient (lumi-nocache-slab-nocache-bytes s) 1048576))
        (lumi-inplace-evicts   . ,(lumi-nocache-slab-inplace-evicts s))
        (lumi-mmap-expert-binds . 0)))))
