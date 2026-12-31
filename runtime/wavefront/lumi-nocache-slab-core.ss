;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Struct, Tier-1 Slab Allocation, Q2/Q3 Metadata & Tier-1 DMA/Blit Ops
;;; for `lumi-nocache-slab` (`runtime/wavefront/lumi-nocache-slab-core.ss`).

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/rate-distortion-q3-surge-policy
                 +rdq-tier-q3-nu32+ +rdq-tier-q2-0-opt+ +rdq-q3-addr-tag+ +rdq-q2-addr-tag+)
        "device-program.ss")

(export
  (struct-out lumi-nocache-slab)
  %h-dev
  %probe-dev-buf-gpu-addr!
  %free-s32-bufs!
  %alloc-layer-slabs!
  %q2-ceil-div
  %q2-pso-for-type
  %q3-pso-for-type
  %pso-for-tier-and-type
  %comp-gu-strides
  %comp-up-strides
  %comp-dn-strides
  %comp-addr-tag
  %q2-src-stride-matches?
  %lumi-dag-telemetry-record!
  %lumi-dag-telemetry-ref
  %lumi-dag-telemetry-delete!
  (struct-out lumi-tri-tail-state)
  %lumi-tri-tail-ref
  %lumi-tri-tail-set!
  %lumi-tri-tail-delete!
  %comp-primary-cap
  %comp-tail-cap
  %comp-slot-target
  lumi-nocache-slab-q3-surge-cap
  lumi-nocache-slab-q2-tail-cap
  lumi-nocache-slab-min-total-live
  lumi-nocache-slab-create!
  lumi-nocache-slab-configure-q2-meta!
  lumi-nocache-slab-tier1-arg
  lumi-nocache-slab-t1-slot-eid
  lumi-nocache-slab-slot-gpu-addrs
  lumi-nocache-slab-load-plans!
  lumi-nocache-slab-blit-t2-to-t1!
  lumi-nocache-slab-blit-q4-surge-to-t1!
  lumi-nocache-slab-record-evicts!)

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

;; Side-table telemetry for Concurrent-DAG Q2/Q3 requantization (preserves
;; exact `make-lumi-nocache-slab` positional arity across all callers & tests).
(def +lumi-slab-dag-telemetry+ (make-concurrent-table 16 eq? eq?-hash))

(def (%lumi-dag-telemetry-record! slab (bars-saved : :fixnum)) => :void
  (let ((cur (concurrent-table-ref +lumi-slab-dag-telemetry+ slab #f)))
    (if (pair? cur)
      (concurrent-table-set! +lumi-slab-dag-telemetry+ slab
        (cons (fx+ (:- (car cur) :fixnum) 1)
              (fx+ (:- (cdr cur) :fixnum) bars-saved)))
      (concurrent-table-set! +lumi-slab-dag-telemetry+ slab (cons 1 bars-saved))))
  (void))

(def (%lumi-dag-telemetry-ref slab)
  (let ((cur (concurrent-table-ref +lumi-slab-dag-telemetry+ slab #f)))
    (if (pair? cur)
      (values (:- (car cur) :fixnum) (:- (cdr cur) :fixnum))
      (values 0 0))))

(def (%lumi-dag-telemetry-delete! slab) => :void
  (concurrent-table-delete! +lumi-slab-dag-telemetry+ slab)
  (void))

;; Side-table Tri-Tier (`Q3_NU32` primary + `Q2_0_OPT` cold-tail) slab metadata,
;; preserving exact `make-lumi-nocache-slab` positional arity across all callers.
(defstruct lumi-tri-tail-state
  ((pri-cap       : :fixnum)
   (tail-cap      : :fixnum)
   (tail-gu-bufs  : :t)
   (tail-up-bufs  : :t)
   (tail-dn-bufs  : :t)
   (tail-gu-bases : :t)
   (tail-up-bases : :t)
   (tail-dn-bases : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#lumi-tri-tail-state)

(def +lumi-slab-tri-tail+ (make-concurrent-table 16 eq? eq?-hash))

(def (%lumi-tri-tail-ref slab)
  (concurrent-table-ref +lumi-slab-tri-tail+ slab #f))

(def (%lumi-tri-tail-set! slab st) => :void
  (if st
    (concurrent-table-set! +lumi-slab-tri-tail+ slab st)
    (concurrent-table-delete! +lumi-slab-tri-tail+ slab))
  (void))

(def (%lumi-tri-tail-delete! slab) => :void
  (concurrent-table-delete! +lumi-slab-tri-tail+ slab)
  (void))

(def (%comp-primary-cap (slab : lumi-nocache-slab)) => :fixnum
  (let ((tt (%lumi-tri-tail-ref slab)))
    (if (lumi-tri-tail-state? tt)
      (lumi-tri-tail-state-pri-cap (:- tt lumi-tri-tail-state))
      (:- (lumi-nocache-slab-q2-surge-cap slab) :fixnum))))

(def (%comp-tail-cap (slab : lumi-nocache-slab)) => :fixnum
  (let ((tt (%lumi-tri-tail-ref slab)))
    (if (lumi-tri-tail-state? tt)
      (lumi-tri-tail-state-tail-cap (:- tt lumi-tri-tail-state))
      0)))

(def (lumi-nocache-slab-q3-surge-cap slab) => :fixnum
  (if (and (lumi-nocache-slab? slab)
           (fx= (lumi-nocache-slab-compressed-tier (:- slab lumi-nocache-slab)) +rdq-tier-q3-nu32+))
    (%comp-primary-cap (:- slab lumi-nocache-slab))
    0))

(def (lumi-nocache-slab-q2-tail-cap slab) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    0
    (let ((s (:- slab lumi-nocache-slab)))
      (if (fx= (lumi-nocache-slab-compressed-tier s) +rdq-tier-q3-nu32+)
        (%comp-tail-cap s)
        (:- (lumi-nocache-slab-q2-surge-cap s) :fixnum)))))

(def (lumi-nocache-slab-min-total-live slab (t1-live-fn : :procedure)) => :fixnum
  (if (not (lumi-nocache-slab? slab))
    0
    (let* ((s   (:- slab lumi-nocache-slab))
           (nl  (lumi-nocache-slab-n-layers s))
           (lv4 (lumi-nocache-slab-surge-live-v s))
           (lvc (lumi-nocache-slab-q2-surge-live-v s)))
      (if (fx<= nl 0)
        0
        (let lp ((l 0) (mn 1000000))
          (if (fx>= l nl)
            (if (fx= mn 1000000) 0 mn)
            (let* ((a (:- (t1-live-fn l) :fixnum))
                   (b (if (s32vector? lv4) (s32vector-ref (:- lv4 :s32vector) l) 0))
                   (c (if (s32vector? lvc) (s32vector-ref (:- lvc :s32vector) l) 0)))
              (lp (fx+ l 1) (fxmin mn (fx+ a (fx+ b c)))))))))))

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

(def (%pso-for-tier-and-type (slab : lumi-nocache-slab) (tier : :fixnum) (qt : :fixnum)) => :fixnum
  (if (fx= tier +rdq-tier-q3-nu32+)
    (%q3-pso-for-type slab qt)
    (case qt
      ((2)  (lumi-nocache-slab-pso-req-q4-0 slab))
      ((6)  (lumi-nocache-slab-pso-req-q5-0 slab))
      ((8)  (lumi-nocache-slab-pso-req-q8-0 slab))
      ((12) (lumi-nocache-slab-pso-req-q4-k slab))
      ((14) (lumi-nocache-slab-pso-req-q6-k slab))
      (else -1))))

;; Resolve `(values tier local-slot gbuf ubuf dbuf gbase ubase dbase gstr ustr dstr tag)`
;; for unified compressed slot `slot` across primary (`[0 .. pri-cap)`) and cold-tail (`[pri-cap .. tot)`).
(def (%comp-slot-target (slab : lumi-nocache-slab) (li : :fixnum) (slot : :fixnum))
  (let* ((sp? (lumi-nocache-slab-split-gu? slab))
         (pc  (%comp-primary-cap slab))
         (tc  (%comp-tail-cap slab))
         (tt  (%lumi-tri-tail-ref slab)))
    (if (and (fx> tc 0) (fx>= slot pc) (lumi-tri-tail-state? tt))
      (let ((ts (:- tt lumi-tri-tail-state)))
        (values +rdq-tier-q2-0-opt+ (fx- slot pc)
                (s32vector-ref (:- (lumi-tri-tail-state-tail-gu-bufs ts) :s32vector) li)
                (if sp? (s32vector-ref (:- (lumi-tri-tail-state-tail-up-bufs ts) :s32vector) li) -1)
                (s32vector-ref (:- (lumi-tri-tail-state-tail-dn-bufs ts) :s32vector) li)
                (vector-ref (:- (lumi-tri-tail-state-tail-gu-bases ts) :vector) li)
                (if sp? (vector-ref (:- (lumi-tri-tail-state-tail-up-bases ts) :vector) li) 0)
                (vector-ref (:- (lumi-tri-tail-state-tail-dn-bases ts) :vector) li)
                (vector-ref (:- (lumi-nocache-slab-q2-gu-strides slab) :vector) li)
                (if sp? (vector-ref (:- (lumi-nocache-slab-q2-up-strides slab) :vector) li) 0)
                (vector-ref (:- (lumi-nocache-slab-q2-dn-strides slab) :vector) li)
                +rdq-q2-addr-tag+))
      (values (lumi-nocache-slab-compressed-tier slab) slot
              (s32vector-ref (:- (lumi-nocache-slab-q2-surge-gu-bufs slab) :s32vector) li)
              (if sp? (s32vector-ref (:- (lumi-nocache-slab-q2-surge-up-bufs slab) :s32vector) li) -1)
              (s32vector-ref (:- (lumi-nocache-slab-q2-surge-dn-bufs slab) :s32vector) li)
              (vector-ref (:- (lumi-nocache-slab-q2-surge-gu-bases slab) :vector) li)
              (if sp? (vector-ref (:- (lumi-nocache-slab-q2-surge-up-bases slab) :vector) li) 0)
              (vector-ref (:- (lumi-nocache-slab-q2-surge-dn-bases slab) :vector) li)
              (vector-ref (%comp-gu-strides slab) li)
              (if sp? (vector-ref (%comp-up-strides slab) li) 0)
              (vector-ref (%comp-dn-strides slab) li)
              (%comp-addr-tag slab)))))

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
