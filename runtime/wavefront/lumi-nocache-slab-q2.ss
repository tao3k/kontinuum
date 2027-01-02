;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Barrier-Free Concurrent-DAG Online GPU Lloyd-Max Q2/Q3 Requantization,
;;; Q4/Tier-1 Demotion & Batch Surge Mount (`runtime/wavefront/lumi-nocache-slab-q2.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b!
                 tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/control-plane-safety-policy
                 q2-slab-mutation-guard-packed)
        "device-program.ss"
        "lumi-nocache-slab-core.ss"
        "lumi-nocache-slab-surge.ss")

(export
  lumi-nocache-slab-pack-concurrent-requant-batch!
  lumi-nocache-slab-requant-buf-to-q2-surge!
  lumi-nocache-slab-demote-q4-slot-to-q2!
  lumi-nocache-slab-demote-t1-slot-to-q2!
  lumi-nocache-slab-load-q2-surge-plans!)

(declare (block) (standard-bindings) (extended-bindings))

;; Verify pairwise distinct destination `q2-slot` indices across a batch chunk so
;; barrier-free concurrent requantization never introduces a WAW race on the same slot.
(def (%chunk-slots-distinct? (ch : :list)) => :boolean
  (let lp ((xs ch))
    (if (null? xs)
      #t
      (let ((s (:- (cdar xs) :fixnum)))
        (let dup ((ys (cdr xs)))
          (cond
            ((null? ys) (lp (cdr xs)))
            ((fx= s (:- (cdar ys) :fixnum)) #f)
            (else (dup (cdr ys)))))))))

;; Pack a batch of `cn` independent expert Lloyd-Max Q2/Q3 requantization jobs
;; (`(GU, [UP], DN)` per expert) into `tape`. When `wavefront-inram-concurrent-dag-enabled?`
;; holds and all destination `q2-slot`s are pairwise distinct (fail-closed otherwise),
;; marks all `n-ops` dispatches `MTLDispatchTypeConcurrent` with `0` barriers
;; (eliminating `n-ops - 1` GPU barriers per chunk, up to `11` barriers for 4 split experts).
;; Returns `(values n-ops conc? bars-saved)`.
(def (lumi-nocache-slab-pack-concurrent-requant-batch!
       (tape : :u8vector)
       (sp? : :boolean)
       (p-gu : :fixnum) (p-dn : :fixnum)
       (gnb : :fixnum) (dnb : :fixnum)
       (tgu : :fixnum) (tup : :fixnum) (tdn : :fixnum)
       (gs : :integer) (us : :integer) (ds : :integer)
       (dst-g : :fixnum) (dst-u : :fixnum) (dst-d : :fixnum)
       (q2gs : :integer) (q2us : :integer) (q2ds : :integer)
       (ch : :list)
       (allow-conc? : :boolean := #t))
  (let* ((ops-per (if sp? 3 2))
         (cn      (length ch))
         (n-ops   (fx* cn ops-per))
         (conc?   (and allow-conc?
                       (wavefront-inram-concurrent-dag-enabled?)
                       (fx>= n-ops 2)
                       (%chunk-slots-distinct? ch))))
    (let qlp ((ys ch) (j 0))
      (when (pair? ys)
        (let ((slot (:- (cdar ys) :fixnum))
              (base (fx* j ops-per)))
          (pack-gpu-dispatch-256b! tape base +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
            (list (list 0 (%h-dev tgu) (* j gs))
                  (list 1 (%h-dev dst-g) (* slot q2gs)))
            (list (list 2 gnb)))
          (when conc? (tape-record-set-concurrent! tape base #t))
          (if sp?
            (begin
              (pack-gpu-dispatch-256b! tape (fx+ base 1) +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
                (list (list 0 (%h-dev tup) (* j us))
                      (list 1 (%h-dev dst-u) (* slot q2us)))
                (list (list 2 gnb)))
              (when conc? (tape-record-set-concurrent! tape (fx+ base 1) #t))
              (pack-gpu-dispatch-256b! tape (fx+ base 2) +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                (list (list 0 (%h-dev tdn) (* j ds))
                      (list 1 (%h-dev dst-d) (* slot q2ds)))
                (list (list 2 dnb)))
              (when conc? (tape-record-set-concurrent! tape (fx+ base 2) #t)))
            (begin
              (pack-gpu-dispatch-256b! tape (fx+ base 1) +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                (list (list 0 (%h-dev tdn) (* j ds))
                      (list 1 (%h-dev dst-d) (* slot q2ds)))
                (list (list 2 dnb)))
              (when conc? (tape-record-set-concurrent! tape (fx+ base 1) #t))))
          (qlp (cdr ys) (fx+ j 1)))))
    (values n-ops conc? (if conc? (fxmax 0 (fx- n-ops 1)) 0))))

;; Zero-NVMe Online GPU Lloyd-Max Requantization (`src_buf -> Q2_0_OPT/Q3_NU32 Surge[q2-slot]`):
;; serves BOTH Tier-2 -> Q2 promotion (`EQD-2b`) AND Q4-Surge -> Q2 victim demotion!
;; Executes all disjoint `(GU, [UP], DN)` kernels concurrently with `0` barriers under
;; `MTLDispatchTypeConcurrent` when enabled.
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
      (let-values (((tr lsl dst-g dst-u dst-d _gb _ub _db q2gs q2us q2ds _tag)
                    (%comp-slot-target slab li q2-slot)))
        (let* ((prog  (lumi-nocache-slab-prog slab))
               (gt    (s32vector-ref (:- (lumi-nocache-slab-q2-gu-types slab) :s32vector) li))
               (dt    (s32vector-ref (:- (lumi-nocache-slab-q2-dn-types slab) :s32vector) li))
               (p-gu  (%pso-for-tier-and-type slab tr gt))
               (p-dn  (%pso-for-tier-and-type slab tr dt))
               (gnb   (s32vector-ref (:- (lumi-nocache-slab-q2-gu-nblks slab) :s32vector) li))
               (dnb   (s32vector-ref (:- (lumi-nocache-slab-q2-dn-nblks slab) :s32vector) li))
               (e2s   (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-e2s-vec slab) :vector) li) :s32vector))
               (seid  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids slab) :vector) li) :s32vector))
               (sown  (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-own slab) :vector) li) :vector))
               (lv    (:- (lumi-nocache-slab-q2-surge-live-v slab) :s32vector))
               (tape  (:- (lumi-nocache-slab-req-tape-u8 slab) :u8vector))
               (old   (s32vector-ref seid q2-slot)))
          (if (or (fx< p-gu 0) (fx< p-dn 0) (fx< dst-g 0) (fx< dst-d 0) (and sp? (fx< dst-u 0)))
            #f
            (begin
              ;; Pass 1: Strict S4 unbind of BOTH displaced destination occupant AND any
              ;; prior distinct slot already holding `eid` (bijection & live-count conservation).
              (let ((q2c  (lumi-nocache-slab-q2-surge-cap slab))
                    (prev (if (and (fx>= eid 0) (fx< eid (s32vector-length e2s)))
                            (s32vector-ref e2s eid) -1)))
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
                (when (fx= (fxand (q2-slab-mutation-guard-packed (fx>= prev 0) (fxmax 0 prev) q2-slot q2c #t #f) 1) 1)
                  (when (fx= (s32vector-ref seid prev) eid)
                    (s32vector-set! seid prev -1)
                    (vector-set! sown prev #f)
                    (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1))))
                  (s32vector-set! e2s eid -1)))
              ;; Pass 2: Barrier-free concurrent Lloyd-Max GPU requantization (`GU || [UP] || DN`)!
              (let* ((conc? (wavefront-inram-concurrent-dag-enabled?))
                     (n-ops
                       (begin
                         (pack-gpu-dispatch-256b! tape 0 +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
                           (list (list 0 (%h-dev src-gu-buf) src-gu-off)
                                 (list 1 (%h-dev dst-g) (* lsl q2gs)))
                           (list (list 2 gnb)))
                         (when conc? (tape-record-set-concurrent! tape 0 #t))
                         (if sp?
                           (begin
                             (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ p-gu (%q2-ceil-div gnb 4) 1 1 128 1 1
                               (list (list 0 (%h-dev src-up-buf) src-up-off)
                                     (list 1 (%h-dev dst-u) (* lsl q2us)))
                               (list (list 2 gnb)))
                             (when conc? (tape-record-set-concurrent! tape 1 #t))
                             (pack-gpu-dispatch-256b! tape 2 +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                               (list (list 0 (%h-dev src-dn-buf) src-dn-off)
                                     (list 1 (%h-dev dst-d) (* lsl q2ds)))
                               (list (list 2 dnb)))
                             (when conc? (tape-record-set-concurrent! tape 2 #t))
                             3)
                           (begin
                             (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ p-dn (%q2-ceil-div dnb 4) 1 1 128 1 1
                               (list (list 0 (%h-dev src-dn-buf) src-dn-off)
                                     (list 1 (%h-dev dst-d) (* lsl q2ds)))
                               (list (list 2 dnb)))
                             (when conc? (tape-record-set-concurrent! tape 1 #t))
                             2)))))
                (let* ((tk  (gpu-prog-submit-tape! prog tape n-ops 0))
                       (wrc (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                  (when (fx>= tk 0) (gpu-prog-release-tickets! prog))
                  (if (not (fx= wrc 0))
                    (begin
                      ;; Fail-closed GPU unbind on requant failure so `e2addr[eid]` is never dangling
                      ;; (covers self-requant `old == eid` and relocated prior-slot eviction).
                      (when (and (procedure? unbind-ind-fn)
                                 (fx= (fxand (q2-slab-mutation-guard-packed
                                               #f 0 q2-slot (lumi-nocache-slab-q2-surge-cap slab) #f
                                               (fx>= (lumi-nocache-slab-lookup-surge-slot slab li eid) 0))
                                             2)
                                      2))
                        (unbind-ind-fn li eid))
                      #f)
                    (begin
                      (when conc? (%lumi-dag-telemetry-record! slab (fx- n-ops 1)))
                      ;; Pass 3: Publish Q2 metadata + Bit-63/Bit-62-tagged `e2addr` strictly AFTER GPU requant!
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
                      #t)))))))))))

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

;; Stream `plans = ((eid . q2-slot) ...)` via transient staging (`storage_kind = 2`,
;; freed immediately if locally allocated -> `0 B` persistent overhead) + barrier-free
;; concurrent batched GPU Lloyd-Max requantization. When `own-t?` and `length(plans) > cmax`
;; (`double-buf?: #t`), ping-pongs `N = 2` staging banks & tape slots to overlap Chunk `k+1`
;; `F_NOCACHE` async NVMe DMA behind Chunk `k` GPU Lloyd-Max requantization!
(def (lumi-nocache-slab-load-q2-surge-plans!
       (slab : lumi-nocache-slab) (li : :fixnum)
       (gu-base-off : :integer) (dn-base-off : :integer)
       (plans : :list) owner-tag unbind-ind-fn bind-ind-fn
       (tmp-gu-opt : :fixnum := -1) (tmp-dn-opt : :fixnum := -1)
       (tmp-slots-opt : :fixnum := 4)
       (up-base-off : :integer := 0) (tmp-up-opt : :fixnum := -1)
       double-buf?: (double-buf? : :boolean := #t)) => :fixnum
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
           (tape0 (:- (lumi-nocache-slab-req-tape-u8 slab) :u8vector))
           (cmax  (fxmax 1 (fxmin 4 tmp-slots-opt)))
           (own-t? (or (fx< tmp-gu-opt 0) (fx< tmp-dn-opt 0) (and sp? (fx< tmp-up-opt 0))))
           (tgu0  (if own-t? (gpu-prog-alloc-raw-buf! prog (* cmax gs) 2) tmp-gu-opt))
           (tup0  (if own-t? (if (and sp? (fx>= tgu0 0)) (gpu-prog-alloc-raw-buf! prog (* cmax us) 2) 0) tmp-up-opt))
           (tdn0  (if own-t? (if (and (fx>= tgu0 0) (or (not sp?) (fx>= tup0 0))) (gpu-prog-alloc-raw-buf! prog (* cmax ds) 2) -1) tmp-dn-opt))
           (want-pp? (and double-buf? own-t? (fx> (length plans) cmax)
                          (fx>= tgu0 0) (fx>= tdn0 0) (or (not sp?) (fx>= tup0 0))))
           (tgu1  (if want-pp? (gpu-prog-alloc-raw-buf! prog (* cmax gs) 2) -1))
           (tup1  (if (and want-pp? sp? (fx>= tgu1 0)) (gpu-prog-alloc-raw-buf! prog (* cmax us) 2) 0))
           (tdn1  (if (and want-pp? (fx>= tgu1 0) (or (not sp?) (fx>= tup1 0))) (gpu-prog-alloc-raw-buf! prog (* cmax ds) 2) -1))
           (pp?   (and want-pp? (fx>= tgu1 0) (fx>= tdn1 0) (or (not sp?) (fx>= tup1 0))))
           (tape1 (if pp? (make-u8vector (u8vector-length tape0) 0) tape0))
           (free-staging!
             (lambda ()
               (when (and want-pp? (fx>= tgu1 0)) (gpu-prog-free-buf! prog tgu1))
               (when (and want-pp? sp? (fx>= tup1 0)) (gpu-prog-free-buf! prog tup1))
               (when (and want-pp? (fx>= tdn1 0)) (gpu-prog-free-buf! prog tdn1))
               (when (and own-t? (fx>= tgu0 0)) (gpu-prog-free-buf! prog tgu0))
               (when (and own-t? sp? (fx>= tup0 0)) (gpu-prog-free-buf! prog tup0))
               (when (and own-t? (fx>= tdn0 0)) (gpu-prog-free-buf! prog tdn0))))
           (st-sz +actor-staging-nvme-stripe-bytes+)
           (ng    (actor-staging-stripe-count gs st-sz))
           (nu    (if sp? (actor-staging-stripe-count us st-sz) 0))
           (nd    (actor-staging-stripe-count ds st-sz))
           (eb    (+ gs us ds))
           (done  0))
      (if (or (fx< tgu0 0) (fx< tdn0 0) (and sp? (fx< tup0 0)) (fx< p-gu 0) (fx< p-dn 0))
        (begin (free-staging!) 0)
        (begin
          (when (and want-pp? (not pp?))
            (when (fx>= tgu1 0) (gpu-prog-free-buf! prog tgu1))
            (when (and sp? (fx>= tup1 0)) (gpu-prog-free-buf! prog tup1))
            (when (fx>= tdn1 0) (gpu-prog-free-buf! prog tdn1))
            (set! want-pp? #f))
          ;; Pass 1: Strict S4 unbind of any overwritten destination slots AND any
          ;; prior distinct Q2/Q3 slot already holding a planned `eid`.
          (let ((q2c (lumi-nocache-slab-q2-surge-cap slab)))
            (for-each
              (lambda (mp)
                (let* ((eid  (:- (car mp) :fixnum))
                       (slot (:- (cdr mp) :fixnum))
                       (old  (s32vector-ref seid slot))
                       (prev (if (and (fx>= eid 0) (fx< eid (s32vector-length e2s)))
                               (s32vector-ref e2s eid) -1)))
                  (when (fx>= old 0)
                    (s32vector-set! e2s old -1)
                    (s32vector-set! seid slot -1)
                    (vector-set! sown slot #f)
                    (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
                    (when (and (fx< (lumi-nocache-slab-lookup-surge-slot slab li old) 0)
                               (procedure? unbind-ind-fn))
                      (unbind-ind-fn li old))
                    (set! (lumi-nocache-slab-surge-replacements slab)
                      (fx+ (lumi-nocache-slab-surge-replacements slab) 1)))
                  (when (fx= (fxand (q2-slab-mutation-guard-packed (fx>= prev 0) (fxmax 0 prev) slot q2c #t #f) 1) 1)
                    (when (fx= (s32vector-ref seid prev) eid)
                      (s32vector-set! seid prev -1)
                      (vector-set! sown prev #f)
                      (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1))))
                    (s32vector-set! e2s eid -1)
                    (when (and (fx< (lumi-nocache-slab-lookup-surge-slot slab li eid) 0)
                               (procedure? unbind-ind-fn))
                      (unbind-ind-fn li eid)))))
              plans))
          ;; Pass 2: Partition plans by tier (`pri` `[0 .. pc)` vs `tail` `[pc .. tot)`),
          ;; running `N = 2` ping-pong F_NOCACHE DMA overlapped behind concurrent GPU Lloyd-Max CBs!
          (let* ((pc     (%comp-primary-cap slab))
                 (tc     (%comp-tail-cap slab))
                 (pri-ps (let flp ((xs plans) (a '()))
                           (if (null? xs) (reverse a)
                             (flp (cdr xs) (if (or (fx<= tc 0) (fx< (:- (cdar xs) :fixnum) pc)) (cons (car xs) a) a)))))
                 (tl-ps  (if (fx<= tc 0) '()
                           (let flp ((xs plans) (a '()))
                             (if (null? xs) (reverse a)
                               (flp (cdr xs) (if (fx>= (:- (cdar xs) :fixnum) pc) (cons (car xs) a) a))))))
                 (publish-chunk!
                   (lambda (ch cn conc? bsav)
                     (when conc? (%lumi-dag-telemetry-record! slab bsav))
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
                 (run-group!
                   (lambda (gplans)
                     (when (pair? gplans)
                       (let-values (((tr _lsl dg du dd _gb _ub _db cg cu cd _tag)
                                     (%comp-slot-target slab li (:- (cdar gplans) :fixnum))))
                         (let ((pg (%pso-for-tier-and-type slab tr gt))
                               (pd (%pso-for-tier-and-type slab tr dt))
                               (off (if (and (fx> tc 0) (fx>= (:- (cdar gplans) :fixnum) pc)) pc 0)))
                           (when (and (fx>= pg 0) (fx>= pd 0) (fx>= dg 0) (fx>= dd 0) (or (not sp?) (fx>= du 0)))
                             (let ((prev-tk -1) (prev-ch '()) (prev-cn 0) (prev-conc? #f) (prev-bsav 0))
                               (let ((reap-prev!
                                       (lambda (rel?)
                                         (when (fx>= prev-tk 0)
                                           (let ((wrc (gpu-prog-wait-ticket! prog prev-tk)))
                                             (when rel? (gpu-prog-release-tickets! prog))
                                             (when (fx= wrc 0)
                                               (publish-chunk! prev-ch prev-cn prev-conc? prev-bsav)))
                                           (set! prev-tk -1)
                                           (set! prev-ch '())))))
                                 (let lp ((rem gplans) (bi 0))
                                   (if (null? rem)
                                     (reap-prev! #t)
                                     (let take ((xs rem) (k 0) (chunk '()))
                                       (if (or (null? xs) (fx>= k cmax))
                                         (let* ((use1? (and pp? (fx= bi 1)))
                                                (tgu   (if use1? tgu1 tgu0))
                                                (tup   (if use1? tup1 tup0))
                                                (tdn   (if use1? tdn1 tdn0))
                                                (tape  (if use1? tape1 tape0))
                                                (ch    (reverse chunk))
                                                (ch-lo (map (lambda (mp) (cons (car mp) (fx- (:- (cdr mp) :fixnum) off))) ch))
                                                (cn    (length ch))
                                                (tks   (make-s32vector (fxmax 1 (fx* cn (fx+ ng (fx+ nu nd)))) -1))
                                                (n-tks 0))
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
                                                 (reap-prev! #t)
                                                 (free-staging!)
                                                 (error "lumi-nocache-slab-load-q2-surge-plans!: async F_NOCACHE DMA failed" li n-tks arc))))
                                           (let-values (((n-ops conc? bsav)
                                                         (lumi-nocache-slab-pack-concurrent-requant-batch!
                                                           tape sp? pg pd gnb dnb
                                                           tgu tup tdn gs us ds
                                                           dg du dd cg cu cd ch-lo)))
                                             (let ((tk (gpu-prog-submit-tape! prog tape n-ops 0)))
                                               (if pp?
                                                 ;; Overlap: submit chunk `k` on bank `bi` before waiting chunk `k-1` on bank `1-bi`!
                                                 (begin
                                                   (reap-prev! #f)
                                                   (set! prev-tk tk)
                                                   (set! prev-ch ch)
                                                   (set! prev-cn cn)
                                                   (set! prev-conc? conc?)
                                                   (set! prev-bsav bsav))
                                                 (when (fx>= tk 0)
                                                   (let ((wrc (gpu-prog-wait-ticket! prog tk)))
                                                     (gpu-prog-release-tickets! prog)
                                                     (when (fx= wrc 0)
                                                       (publish-chunk! ch cn conc? bsav)))))))
                                           (lp xs (if pp? (fx- 1 bi) 0)))
                                         (take (cdr xs) (fx+ k 1) (cons (car xs) chunk)))))))))))))))
            (run-group! pri-ps)
            (run-group! tl-ps))
          (free-staging!)
          done)))))
