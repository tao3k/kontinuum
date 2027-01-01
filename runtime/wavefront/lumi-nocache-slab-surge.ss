;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; On-Demand Elastic Dual-Tier Surge Lifecycle, Lookups, Q4 Surge DMA/Blit,
;;; and Causal Unload (`runtime/wavefront/lumi-nocache-slab-surge.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/rate-distortion-q3-surge-policy
                 +rdq-tier-q3-nu32+ +rdq-tier-q2-0-opt+)
        "device-program.ss"
        "lumi-nocache-slab-core.ss")

(export
  lumi-nocache-slab-mount-tri-surge!
  lumi-nocache-slab-mount-dual-surge!
  lumi-nocache-slab-mount-surge!
  lumi-nocache-slab-unload-surge!
  lumi-nocache-slab-load-surge-plans!
  lumi-nocache-slab-blit-t2-to-surge!
  lumi-nocache-slab-blit-t2-batch-to-surge!
  lumi-nocache-slab-evict-q2-eid!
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
  lumi-nocache-slab-q2-surge-live-count)

(declare (block) (standard-bindings) (extended-bindings))

;; Mount Tri-Tier (`Q4` Hot + `Q3_NU32` Warm + `Q2_0_OPT` Cold Tail) Elastic Surge.
;; Unified compressed slots: `[0 .. eff-q3)` = `Q3_NU32`, `[eff-q3 .. eff-q3 + eff-q2)` = `Q2_0_OPT`.
(def (lumi-nocache-slab-mount-tri-surge!
       (slab : lumi-nocache-slab) (n-experts : :fixnum)
       (q4-cap : :fixnum) (q3-cap : :fixnum) (q2-cap : :fixnum)
       (unbind-fn : :t := #f)) => :boolean
  (let* ((eff-q4 (fxmax 0 q4-cap))
         (eff-q3 (if (lumi-nocache-slab-q3-supported? slab) (fxmax 0 q3-cap) 0))
         (eff-q2 (if (lumi-nocache-slab-q2-supported? slab) (fxmax 0 q2-cap) 0))
         (pri-tr (cond ((fx> eff-q3 0) +rdq-tier-q3-nu32+)
                       ((fx> eff-q2 0) +rdq-tier-q2-0-opt+)
                       (else 0)))
         (pri-c  (if (fx> eff-q3 0) eff-q3 eff-q2))
         (tail-c (if (fx> eff-q3 0) eff-q2 0))
         (tot-c  (fx+ pri-c tail-c)))
    (cond
      ((or (lumi-nocache-slab-closed? slab) (fx<= n-experts 0) (fx<= (fx+ eff-q4 tot-c) 0)) #f)
      ((and (fx= (lumi-nocache-slab-surge-cap slab) eff-q4)
            (fx= (lumi-nocache-slab-compressed-tier slab) pri-tr)
            (fx= (%comp-primary-cap slab) pri-c)
            (fx= (%comp-tail-cap slab) tail-c))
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
              (pri-g (if (fx= pri-tr +rdq-tier-q3-nu32+) (lumi-nocache-slab-q3-gu-strides slab) (lumi-nocache-slab-q2-gu-strides slab)))
              (pri-u (if (fx= pri-tr +rdq-tier-q3-nu32+) (lumi-nocache-slab-q3-up-strides slab) (lumi-nocache-slab-q2-up-strides slab)))
              (pri-d (if (fx= pri-tr +rdq-tier-q3-nu32+) (lumi-nocache-slab-q3-dn-strides slab) (lumi-nocache-slab-q2-dn-strides slab)))
              (alloc-for (lambda (cap gs us ds)
                           (if (fx> cap 0)
                             (%alloc-layer-slabs! prog tbuf tmp2 nl sp? (lambda (_l) cap)
                               (:- gs :vector) (if sp? (:- us :vector) '#()) (:- ds :vector))
                             (values #t #f #f #f #f #f #f 0))))
              (free-set! (lambda (gb ub db)
                           (%free-s32-bufs! prog gb)
                           (when sp? (%free-s32-bufs! prog ub))
                           (%free-s32-bufs! prog db))))
         (let-values (((ok4? g4 u4 d4 ga4 ua4 da4 b4)
                       (alloc-for eff-q4 (lumi-nocache-slab-gu-strides slab)
                                         (lumi-nocache-slab-up-strides slab)
                                         (lumi-nocache-slab-dn-strides slab))))
           (if (not ok4?)
             #f
             (let-values (((okp? gp up dp gap uap dap bp) (alloc-for pri-c pri-g pri-u pri-d)))
               (if (not okp?)
                 (begin (free-set! g4 u4 d4) #f)
                 (let-values (((okt? gt ut dt gat uat dat bt)
                               (alloc-for tail-c (lumi-nocache-slab-q2-gu-strides slab)
                                                 (lumi-nocache-slab-q2-up-strides slab)
                                                 (lumi-nocache-slab-q2-dn-strides slab))))
                   (if (not okt?)
                     (begin (free-set! g4 u4 d4) (free-set! gp up dp) #f)
                     (let ((e2sv   (and (fx> eff-q4 0) (make-vector nl #f)))
                           (seid   (and (fx> eff-q4 0) (make-vector nl #f)))
                           (sown   (and (fx> eff-q4 0) (make-vector nl #f)))
                           (q2e2sv (and (fx> tot-c 0) (make-vector nl #f)))
                           (q2seid (and (fx> tot-c 0) (make-vector nl #f)))
                           (q2sown (and (fx> tot-c 0) (make-vector nl #f))))
                       (when (fx> eff-q4 0)
                         (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                           (vector-set! e2sv l (make-s32vector n-experts -1))
                           (vector-set! seid l (make-s32vector eff-q4 -1))
                           (vector-set! sown l (make-vector eff-q4 #f))))
                       (when (fx> tot-c 0)
                         (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                           (vector-set! q2e2sv l (make-s32vector n-experts -1))
                           (vector-set! q2seid l (make-s32vector tot-c -1))
                           (vector-set! q2sown l (make-vector tot-c #f))))
                       (set! (lumi-nocache-slab-surge-cap slab) eff-q4)
                       (set! (lumi-nocache-slab-surge-mib slab) (:- (quotient (+ b4 1048575) 1048576) :fixnum))
                       (set! (lumi-nocache-slab-surge-n-experts slab) n-experts)
                       (set! (lumi-nocache-slab-surge-gu-bufs slab) g4)
                       (set! (lumi-nocache-slab-surge-up-bufs slab) u4)
                       (set! (lumi-nocache-slab-surge-dn-bufs slab) d4)
                       (set! (lumi-nocache-slab-surge-gu-bases slab) ga4)
                       (set! (lumi-nocache-slab-surge-up-bases slab) ua4)
                       (set! (lumi-nocache-slab-surge-dn-bases slab) da4)
                       (set! (lumi-nocache-slab-surge-e2s-vec slab) e2sv)
                       (set! (lumi-nocache-slab-surge-slot-eids slab) seid)
                       (set! (lumi-nocache-slab-surge-slot-own slab) sown)
                       (set! (lumi-nocache-slab-surge-live-v slab) (and (fx> eff-q4 0) (make-s32vector nl 0)))
                       (set! (lumi-nocache-slab-compressed-tier slab) pri-tr)
                       (set! (lumi-nocache-slab-q2-surge-cap slab) tot-c)
                       (set! (lumi-nocache-slab-q2-surge-mib slab) (:- (quotient (+ bp bt 1048575) 1048576) :fixnum))
                       (set! (lumi-nocache-slab-q2-surge-gu-bufs slab) gp)
                       (set! (lumi-nocache-slab-q2-surge-up-bufs slab) up)
                       (set! (lumi-nocache-slab-q2-surge-dn-bufs slab) dp)
                       (set! (lumi-nocache-slab-q2-surge-gu-bases slab) gap)
                       (set! (lumi-nocache-slab-q2-surge-up-bases slab) uap)
                       (set! (lumi-nocache-slab-q2-surge-dn-bases slab) dap)
                       (set! (lumi-nocache-slab-q2-surge-e2s-vec slab) q2e2sv)
                       (set! (lumi-nocache-slab-q2-surge-slot-eids slab) q2seid)
                       (set! (lumi-nocache-slab-q2-surge-slot-own slab) q2sown)
                       (set! (lumi-nocache-slab-q2-surge-live-v slab) (and (fx> tot-c 0) (make-s32vector nl 0)))
                       (%lumi-tri-tail-set! slab
                         (and (fx> tot-c 0)
                              (make-lumi-tri-tail-state pri-c tail-c gt ut dt gat uat dat)))
                       (set! (lumi-nocache-slab-surge-mounts slab) (fx+ (lumi-nocache-slab-surge-mounts slab) 1))
                       #t))))))))))))

(def (lumi-nocache-slab-mount-dual-surge!
       (slab : lumi-nocache-slab) (n-experts : :fixnum)
       (q4-cap-per-layer : :fixnum) (q2-cap-per-layer : :fixnum)
       (unbind-fn : :t := #f)
       comp-tier: (comp-tier : :fixnum := 2)) => :boolean
  (if (and (fx= comp-tier +rdq-tier-q3-nu32+) (lumi-nocache-slab-q3-supported? slab))
    (lumi-nocache-slab-mount-tri-surge! slab n-experts q4-cap-per-layer q2-cap-per-layer 0 unbind-fn)
    (lumi-nocache-slab-mount-tri-surge! slab n-experts q4-cap-per-layer 0 q2-cap-per-layer unbind-fn)))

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
  (let ((sp? (lumi-nocache-slab-split-gu? slab)))
    (let-values (((_tr lsl _gb _ub _db gbase ubase dbase gstr ustr dstr tag)
                  (%comp-slot-target slab li slot)))
      (values (bitwise-ior (+ gbase (* lsl gstr)) tag)
              (if sp? (bitwise-ior (+ ubase (* lsl ustr)) tag) 0)
              (bitwise-ior (+ dbase (* lsl dstr)) tag)))))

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
      (when (fx>= old 0)
        (when (procedure? unbind-ind-fn) (unbind-ind-fn li old))
        (s32vector-set! e2s old -1)
        (s32vector-set! seid surge-slot -1)
        (vector-set! sown surge-slot #f)
        (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
        (set! (lumi-nocache-slab-surge-replacements slab)
          (fx+ (lumi-nocache-slab-surge-replacements slab) 1)))
      ;; Shared UMA (`storage_kind = 2`): direct CPU `memcpy` via `gpu-prog-copy-buf!`
      ;; (`~35 us`, 0 Metal CBs — empirically 7.6x faster than Metal Blit CB on Apple Silicon UMA).
      (gpu-prog-copy-buf! prog t2-gu-buf (* t2-slot t2-gs) prog gbuf (* surge-slot gs) gs)
      (when (and sp? (fx>= t2-up-buf 0) (fx>= ubuf 0) (> us 0))
        (gpu-prog-copy-buf! prog t2-up-buf (* t2-slot t2-us) prog ubuf (* surge-slot us) us))
      (gpu-prog-copy-buf! prog t2-dn-buf (* t2-slot t2-ds) prog dbuf (* surge-slot ds) ds)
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

;; Batched Zero-NVMe Tier-2 -> Elastic Surge Promotion over Shared UMA (`storage_kind = 2`):
;; `items` is a list of `#(eid surge-slot t2-slot)`. Unbinds displaced slots first (`S4`),
;; then copies all disjoint `(GU, UP?, DN)` expert slices in parallel across `WSDeque` Actors
;; when total UMA volume `>= 1 MiB` (`m >= 4`), saturating multi-core Apple Silicon memory bandwidth!
(def (lumi-nocache-slab-blit-t2-batch-to-surge!
       (slab : lumi-nocache-slab) (li : :fixnum) (items : :list) owner-tag
       (t2-gu-buf : :fixnum) (t2-up-buf : :fixnum) (t2-dn-buf : :fixnum)
       (t2-gs : :integer) (t2-us : :integer) (t2-ds : :integer)
       unbind-ind-fn bind-ind-fn) => :fixnum
  (let ((scap (lumi-nocache-slab-surge-cap slab)))
    (if (or (lumi-nocache-slab-closed? slab) (fx<= scap 0) (null? items))
      0
      (let* ((prog (lumi-nocache-slab-prog slab))
             (sp?  (lumi-nocache-slab-split-gu? slab))
             (gbuf (s32vector-ref (:- (lumi-nocache-slab-surge-gu-bufs slab) :s32vector) li))
             (ubuf (if sp? (s32vector-ref (:- (lumi-nocache-slab-surge-up-bufs slab) :s32vector) li) -1))
             (dbuf (s32vector-ref (:- (lumi-nocache-slab-surge-dn-bufs slab) :s32vector) li))
             (gs   (vector-ref (lumi-nocache-slab-gu-strides slab) li))
             (us   (if sp? (vector-ref (lumi-nocache-slab-up-strides slab) li) 0))
             (ds   (vector-ref (lumi-nocache-slab-dn-strides slab) li))
             (up?  (and sp? (fx>= t2-up-buf 0) (fx>= ubuf 0) (> us 0)))
             (e2s  (:- (vector-ref (:- (lumi-nocache-slab-surge-e2s-vec slab) :vector) li) :s32vector))
             (seid (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids slab) :vector) li) :s32vector))
             (sown (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-own slab) :vector) li) :vector))
             (lv   (:- (lumi-nocache-slab-surge-live-v slab) :s32vector))
             (valid-rev '())
             (slot-seen (make-u8vector scap 0))
             (disjoint? #t))
        (for-each
          (lambda (it)
            (let ((eid  (:- (vector-ref it 0) :fixnum))
                  (slot (:- (vector-ref it 1) :fixnum))
                  (t2s  (:- (vector-ref it 2) :fixnum)))
              (when (and (fx>= eid 0) (fx>= slot 0) (fx< slot scap) (fx>= t2s 0))
                (if (not (fx= (u8vector-ref slot-seen slot) 0))
                  (set! disjoint? #f)
                  (u8vector-set! slot-seen slot 1))
                (let ((old (s32vector-ref seid slot)))
                  (when (fx>= old 0)
                    (when (procedure? unbind-ind-fn) (unbind-ind-fn li old))
                    (s32vector-set! e2s old -1)
                    (s32vector-set! seid slot -1)
                    (vector-set! sown slot #f)
                    (s32vector-set! lv li (fxmax 0 (fx- (s32vector-ref lv li) 1)))
                    (set! (lumi-nocache-slab-surge-replacements slab)
                      (fx+ (lumi-nocache-slab-surge-replacements slab) 1))))
                (set! valid-rev (cons it valid-rev)))))
          items)
        (if (null? valid-rev)
          0
          (let* ((vvec (list->vector (reverse valid-rev)))
                 (cnt  (vector-length vvec))
                 (eb   (+ gs us ds))
                 (copy-one!
                   (lambda (idx)
                     (let* ((it   (vector-ref vvec idx))
                            (slot (:- (vector-ref it 1) :fixnum))
                            (t2s  (:- (vector-ref it 2) :fixnum)))
                       (gpu-prog-copy-buf! prog t2-gu-buf (* t2s t2-gs) prog gbuf (* slot gs) gs)
                       (when up?
                         (gpu-prog-copy-buf! prog t2-up-buf (* t2s t2-us) prog ubuf (* slot us) us))
                       (gpu-prog-copy-buf! prog t2-dn-buf (* t2s t2-ds) prog dbuf (* slot ds) ds)))))
            (if (and disjoint? (fx>= cnt 4) (>= (* cnt eb) 1048576))
              (default-ws-pool-for-each-range! 4 cnt
                (lambda (_wid _sbuf lo hi)
                  (do ((i lo (fx+ i 1))) ((fx>= i hi))
                    (copy-one! i)))
                1)
              (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                (copy-one! i)))
            (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
              (let* ((it   (vector-ref vvec i))
                     (eid  (:- (vector-ref it 0) :fixnum))
                     (slot (:- (vector-ref it 1) :fixnum)))
                (lumi-nocache-slab-evict-q2-eid! slab li eid #f)
                (s32vector-set! e2s eid slot)
                (s32vector-set! seid slot eid)
                (vector-set! sown slot owner-tag)
                (s32vector-set! lv li (fx+ (s32vector-ref lv li) 1))
                (when (procedure? bind-ind-fn)
                  (let-values (((ga ua da) (lumi-nocache-slab-surge-slot-gpu-addrs slab li slot)))
                    (bind-ind-fn li eid ga ua da)))))
            (set! (lumi-nocache-slab-t2-to-surge-blits slab)
              (fx+ (lumi-nocache-slab-t2-to-surge-blits slab) cnt))
            (set! (lumi-nocache-slab-t2-blit-bytes slab)
              (+ (lumi-nocache-slab-t2-blit-bytes slab) (* cnt eb)))
            (set! (lumi-nocache-slab-surge-hot-loads slab)
              (fx+ (lumi-nocache-slab-surge-hot-loads slab) cnt))
            cnt))))))

;; Zero-Zombie Causal Unload of a single Ontology Concept owner (`OEH-2` / `EQD-1`):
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
        (let ((tt (%lumi-tri-tail-ref slab)))
          (when (lumi-tri-tail-state? tt)
            (let ((ts (:- tt lumi-tri-tail-state)))
              (%free-s32-bufs! prog (lumi-tri-tail-state-tail-gu-bufs ts))
              (when (lumi-nocache-slab-split-gu? slab)
                (%free-s32-bufs! prog (lumi-tri-tail-state-tail-up-bufs ts)))
              (%free-s32-bufs! prog (lumi-tri-tail-state-tail-dn-bufs ts)))))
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
      (%lumi-tri-tail-delete! slab)
      (set! (lumi-nocache-slab-surge-unloads slab)
        (fx+ (lumi-nocache-slab-surge-unloads slab) 1))
      (fx+ unb4 unb2))))
