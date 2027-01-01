;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tri-Tier (`Q4` Hot Core + `Q3_NU32` Warm Ring + `Q2_0_OPT` Cold Tail) Elastic
;;; Surge Plan Execution, Full-Coverage Sweep & Mid-Turn Blit Helpers
;;; (`runtime/wavefront/ontology-intent-surge-ops.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-state?
                 pre-wired-pool-state-cap-per-layer
                 pre-wired-pool-state-completed-epoch
                 pre-wired-pool-lookup-slot
                 pre-wired-pool-corouter-predict-confident)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "device-program.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-expert-slab-driver.ss")

(export
  (struct-out ontology-intent-residency-bank)
  %ensure-concept-vecs!
  %layer-concept-affinity-vec
  %top-concept-experts-for-layer
  %sync-driver-surge-extra!
  %driver-surge-bind/unbind
  %with-q2-transient-stg
  %compute-tri-tier-surge-caps
  %load-or-blit-surge-plans!
  %load-or-requant-q2-plans!
  %populate-tri-tier-layer!
  ontology-intent-midturn-blit-layer!)

(defstruct ontology-intent-residency-bank
  ((drv              : pre-wired-expert-slab-driver)
   (n-layers         : :fixnum)
   (n-experts        : :fixnum)
   (ontology         : :t)
   (concept-aff-ht   : :t)
   (active-focals    : :list)
   (active-neighbors : :list)
   (last-envelope    : :t)
   (activations      : :fixnum)
   (retractions      : :fixnum)
   (observations     : :fixnum)
   (hot-loaded-exps  : :fixnum)
   (causal-unloaded  : :fixnum)
   (pressure-drops   : :fixnum)
   (midturn-blits    : :fixnum)
   (midturn-wave-ep  : :fixnum)
   (midturn-wave-cnt : :fixnum)
   (last-refresh-obs : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ontology-intent-residency-bank)

(def (%ensure-concept-vecs! (bk : ontology-intent-residency-bank) (cid : :string)) => :vector
  (def ht  (ontology-intent-residency-bank-concept-aff-ht bk))
  (def cur (hash-ref ht cid #f))
  (if (vector? cur)
    (:- cur :vector)
    (let ()
      (def nl (ontology-intent-residency-bank-n-layers bk))
      (def E  (ontology-intent-residency-bank-n-experts bk))
      (def v  (make-vector nl #f))
      (do ((l 0 (fx1+ l))) ((fx>= l nl)) (vector-set! v l (make-s32vector E 0)))
      (hash-put! ht cid v)
      v)))

(def (%layer-concept-affinity-vec
       (bk : ontology-intent-residency-bank) (li : :fixnum) (concepts : :list)) => :s32vector
  (def E   (ontology-intent-residency-bank-n-experts bk))
  (def ht  (ontology-intent-residency-bank-concept-aff-ht bk))
  (def acc (make-s32vector E 0))
  (for-each
    (lambda (cid)
      (alet (vecs (hash-ref ht cid #f))
        (when (vector? vecs)
          (let (scv (:- (vector-ref (:- vecs :vector) li) :s32vector))
            (do ((e 0 (fx1+ e))) ((fx>= e E))
              (let (v (s32vector-ref scv e))
                (when (fx> v 0)
                  (s32vector-set! acc e (fxmin 1000000 (fx+ (s32vector-ref acc e) v))))))))))
    concepts)
  acc)

(def (%top-concept-experts-for-layer
       (bk : ontology-intent-residency-bank) (pool : pre-wired-pool-state)
       (li : :fixnum) (concepts : :list) (k-max : :fixnum)) => :list
  (if (or (null? concepts) (fx<= k-max 0))
    '()
    (let ()
      (def E   (ontology-intent-residency-bank-n-experts bk))
      (def acc (%layer-concept-affinity-vec bk li concepts))
      (def pairs '())
      (do ((e 0 (fx1+ e))) ((fx>= e E))
        (let (sc (s32vector-ref acc e))
          (when (and (fx> sc 0) (fx< (pre-wired-pool-lookup-slot pool li e) 0))
            (set! pairs (cons (cons e sc) pairs)))))
      (let lp ((xs (pre-wired-transient-sort-freq-desc pairs)) (k 0) (out '()))
        (if (or (null? xs) (fx>= k k-max)) (reverse out)
          (lp (cdr xs) (fx1+ k) (cons (car xs) out)))))))

(def (%sync-driver-surge-extra! (drv : pre-wired-expert-slab-driver)
                                (q4-extra : :fixnum) (comp-extra : :fixnum := 0)) => :void
  (def stg (pre-wired-expert-slab-driver-staging drv))
  (def sup (pre-wired-expert-slab-driver-split-up drv))
  (when (pre-wired-transient-staging? stg)
    (let ()
      (def s     (:- stg pre-wired-transient-staging))
      (def lslab (pre-wired-transient-staging-lumi-slab s))
      (pre-wired-transient-set-surge-cap-extra! s q4-extra)
      (pre-wired-transient-set-q2-surge-cap-extra! s comp-extra)
      (when (lumi-nocache-slab? lslab)
        (pre-wired-transient-set-min-live-per-layer!
          s (lumi-nocache-slab-min-total-live
              lslab (lambda (l) (pre-wired-transient-layer-live-hot s l)))))))
  (when (pre-wired-split-up-staging? sup)
    (pre-wired-split-set-surge-cap-extra! sup q4-extra)
    (pre-wired-split-set-q2-surge-cap-extra! sup comp-extra))
  (void))

(def (%driver-surge-bind/unbind (drv : pre-wired-expert-slab-driver))
  (def prog (pre-wired-expert-slab-driver-prog drv))
  (def pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def sup  (pre-wired-expert-slab-driver-split-up drv))
  (def sp?  (pre-wired-slab-layer-split-gu? (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) 0) pre-wired-slab-layer)))
  (values
    (lambda (li eid ga ua da)
      (if sp?
        (pre-wired-split-sync-ind-bind-surge-u64! sup prog li eid ga ua da)
        (pre-wired-transient-sync-ind-bind-surge-u64! stg prog li eid ga da)))
    (lambda (li eid)
      (when (fx< (pre-wired-pool-lookup-slot pool li eid) 0)
        (if sp?
          (pre-wired-split-sync-ind-unbind-eid! sup prog li eid)
          (pre-wired-transient-sync-ind-unbind-eid! stg prog li eid))))))

;; Reusable 8-slot transient Q4 staging (`storage_kind = 2`, freed on exit -> `0 B` persistent).
(def (%with-q2-transient-stg ls (want-comp? : :boolean) body-fn)
  (if (not (and want-comp? (lumi-nocache-slab-q2-supported? ls)))
    (body-fn -1 -1 -1)
    (let ()
      (def prog (lumi-nocache-slab-prog ls))
      (def nl   (lumi-nocache-slab-n-layers ls))
      (def sp?  (lumi-nocache-slab-split-gu? ls))
      (def (max-v v)
        (let lp ((l 0) (m 0)) (if (fx>= l nl) m (lp (fx1+ l) (max m (vector-ref v l))))))
      (def mgs (max-v (lumi-nocache-slab-gu-strides ls)))
      (def mus (if sp? (max-v (lumi-nocache-slab-up-strides ls)) 0))
      (def mds (max-v (lumi-nocache-slab-dn-strides ls)))
      (def tgu (gpu-prog-alloc-raw-buf! prog (* 8 mgs) 2))
      (def tup (if (and sp? (fx>= tgu 0)) (gpu-prog-alloc-raw-buf! prog (* 8 mus) 2) -1))
      (def tdn (if (and (fx>= tgu 0) (or (not sp?) (fx>= tup 0))) (gpu-prog-alloc-raw-buf! prog (* 8 mds) 2) -1))
      (try
        (body-fn tgu tup tdn)
        (finally
          (when (fx>= tgu 0) (gpu-prog-free-buf! prog tgu))
          (when (and sp? (fx>= tup 0)) (gpu-prog-free-buf! prog tup))
          (when (fx>= tdn 0) (gpu-prog-free-buf! prog tdn)))))))

;; Law TTP-1: Hardware-adaptive calm Tri-Tier (`Q4 + Q3_NU32 + Q2_0_OPT`) waterfill.
;; Returns `(values q4-cap q3-cap q2-cap)`.
(def (%compute-tri-tier-surge-caps
       (bk : ontology-intent-residency-bank) (ls : lumi-nocache-slab)
       env (max-c : :fixnum))
  (def drv   (ontology-intent-residency-bank-drv bk))
  (def pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def lay0  (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) 0) pre-wired-slab-layer))
  (def nl    (ontology-intent-residency-bank-n-layers bk))
  (def E     (ontology-intent-residency-bank-n-experts bk))
  (def K     (pre-wired-slab-layer-top-k lay0))
  (def H     (pre-wired-slab-layer-H lay0))
  (def ffe   (pre-wired-slab-layer-ff-e lay0))
  (def bcap  (pre-wired-pool-state-cap-per-layer pool))
  (def sbyte (+ (pre-wired-slab-layer-gu-stride lay0)
                (pre-wired-slab-layer-up-stride lay0)
                (pre-wired-slab-layer-dn-stride lay0)))
  (def q4k   (:- (quotient (+ sbyte 1023) 1024) :fixnum))
  (def q3k   (ewm.rdq-q3-slice-kib H ffe))
  (def q2k   (ewm.aqs-split-gu-q2-slice-kib H ffe))
  (def q3ok? (and (lumi-nocache-slab-q3-supported? ls) (fx> q3k 0)))
  (def q2ok? (and (lumi-nocache-slab-q2-supported? ls) (fx> q2k 0)))
  (def tel   (host-os-detailed-memory-telemetry))
  (def tram  (host-memory-telemetry-total-ram-mib tel))
  (def raw-a (host-memory-telemetry-effective-avail-mib tel))
  (def prs   (host-memory-telemetry-kernel-pressure-level tel))
  (def swp   (host-memory-telemetry-swapout-pages-per-s tel))
  (def own-s (fx+ (lumi-nocache-slab-surge-mib ls) (lumi-nocache-slab-q2-surge-mib ls)))
  (def eff-a (if (and (fx= prs 0) (fx= swp 0) (fx> own-s 0))
               (fxmin tram (fx+ raw-a own-s))
               raw-a))
  (def smib  (ewm.ttp-pyramid-surge-budget-mib
               q3ok? q2ok? tram eff-a
               (ewm.oeh-adaptive-envelope-plan-base-floor-mib env)
               (ewm.oeh-adaptive-envelope-plan-surge-extra-mib env)
               bcap nl E q4k q2k prs swp))
  (def rem     (fxmax 0 (fx- E bcap)))
  (def bud-k   (* smib 1024))
  (def full-ok?
    (and q3ok? (fx> rem 0)
         (or (>= bud-k (* nl rem q3k))
             (and q2ok? (> q3k q2k) (>= bud-k (* nl rem q2k))
                  (<= (* 4 (- rem (min rem (quotient (- bud-k (* nl rem q2k)) (* nl (- q3k q2k)))))) rem)))))
  (def cur-q4  (lumi-nocache-slab-surge-cap ls))
  (def cur-q3  (lumi-nocache-slab-q3-surge-cap ls))
  (def cur-q2  (lumi-nocache-slab-q2-tail-cap ls))
  (def cur-full? (fx>= (fx+ bcap (fx+ cur-q4 (fx+ cur-q3 cur-q2))) E))
  (def ws-need (cond
                 ((fx> max-c 0) (ewm.swu-working-set-surge-target rem bcap E K (fx+ max-c K) #t))
                 (full-ok? rem)
                 (else 0)))
  (if (and cur-full? full-ok? (fx= prs 0) (fx= swp 0) (fx<= own-s (fx+ smib 512)))
    (values cur-q4 cur-q3 cur-q2)
    (ewm.ttp-tri-tier-pyramid-partition q3ok? q2ok? smib bcap nl E K q4k q3k q2k ws-need)))

(def (%load-or-blit-surge-plans!
       (drv : pre-wired-expert-slab-driver) (ls : lumi-nocache-slab)
       (l : :fixnum) (lay : pre-wired-slab-layer) (plans : :list)
       owner-tag ufn bfn) => :fixnum
  (if (null? plans) 0
    (let ()
      (def stg     (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
      (def pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
      (def sup     (pre-wired-expert-slab-driver-split-up drv))
      (def sp?     (pre-wired-slab-layer-split-gu? lay))
      (def scap    (lumi-nocache-slab-surge-cap ls))
      (def sc      (pre-wired-transient-staging-stage-cap stg))
      (def rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
      (def reid    (pre-wired-transient-staging-ring-slot-eid stg))
      (def rep     (pre-wired-transient-staging-ring-slot-gpu-ep stg))
      (def rinf    (pre-wired-transient-staging-ring-slot-inflight stg))
      (def rle2s   (pre-wired-transient-staging-ring-le2s stg))
      (def rle2-l  (and (fx>= l 0) (fx< l (vector-length rle2s)) (:- (vector-ref rle2s l) :s32vector)))
      (def comp-ep (pre-wired-pool-state-completed-epoch pool))
      (def t2-gu   (pre-wired-transient-staging-stage-gu-buf stg))
      (def t2-dn   (pre-wired-transient-staging-stage-dn-buf stg))
      (def t2-up   (if (and sp? (pre-wired-split-up-staging? sup)) (pre-wired-split-up-staging-stage-up-buf (:- sup pre-wired-split-up-staging)) -1))
      (def t2-gs   (pre-wired-transient-staging-gu-stride stg))
      (def t2-ds   (pre-wired-transient-staging-dn-stride stg))
      (def t2-us   (if (and sp? (pre-wired-split-up-staging? sup)) (pre-wired-split-up-staging-up-stride (:- sup pre-wired-split-up-staging)) 0))
      (def t2-items '())
      (def nvme-ps '())
      (for-each
        (lambda (mp)
          (def eid  (:- (car mp) :fixnum))
          (def slot (:- (cdr mp) :fixnum))
          (def t2s  (if (and rle2-l (fx>= eid 0) (fx< eid (s32vector-length rle2-l))) (s32vector-ref rle2-l eid) -1))
          (if (and (fx>= t2s 0) (fx< t2s sc) (or (not sp?) (fx>= t2-up 0))
                   (ewm.srm-t2-to-surge-blit-admissible?
                     (lumi-nocache-slab-closed? ls) (not (fx= (u8vector-ref rinf t2s) 0))
                     scap t2s sc (s32vector-ref rlayer t2s) l (s32vector-ref reid t2s) eid (s32vector-ref rep t2s) comp-ep))
            (set! t2-items (cons (vector eid slot t2s) t2-items))
            (set! nvme-ps (cons mp nvme-ps))))
        plans)
      (def blitted
        (if (pair? t2-items)
          (lumi-nocache-slab-blit-t2-batch-to-surge!
            ls l (reverse t2-items) owner-tag t2-gu t2-up t2-dn t2-gs t2-us t2-ds ufn bfn)
          0))
      (fx+ blitted
           (if (pair? nvme-ps)
             (lumi-nocache-slab-load-surge-plans!
               ls l (pre-wired-slab-layer-gu-base-off lay)
               (pre-wired-slab-layer-up-base-off lay) (pre-wired-slab-layer-dn-base-off lay)
               (reverse nvme-ps) owner-tag ufn bfn)
             0)))))

(def (%load-or-requant-q2-plans!
       (drv : pre-wired-expert-slab-driver) (ls : lumi-nocache-slab)
       (l : :fixnum) (lay : pre-wired-slab-layer) (plans : :list)
       owner-tag ufn bfn (tmp-gu : :fixnum) (tmp-up : :fixnum) (tmp-dn : :fixnum)) => :fixnum
  (if (or (null? plans) (not (lumi-nocache-slab-q2-supported? ls))) 0
    (let ()
      (def stg     (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
      (def sup     (pre-wired-expert-slab-driver-split-up drv))
      (def pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
      (def sp?     (pre-wired-slab-layer-split-gu? lay))
      (def sc      (pre-wired-transient-staging-stage-cap stg))
      (def rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
      (def reid    (pre-wired-transient-staging-ring-slot-eid stg))
      (def rep     (pre-wired-transient-staging-ring-slot-gpu-ep stg))
      (def rinf    (pre-wired-transient-staging-ring-slot-inflight stg))
      (def rle2s   (pre-wired-transient-staging-ring-le2s stg))
      (def rle2-l  (and (fx>= l 0) (fx< l (vector-length rle2s)) (:- (vector-ref rle2s l) :s32vector)))
      (def comp-ep (pre-wired-pool-state-completed-epoch pool))
      (def t2-gu   (pre-wired-transient-staging-stage-gu-buf stg))
      (def t2-up   (if (and sp? (pre-wired-split-up-staging? sup)) (pre-wired-split-up-staging-stage-up-buf (:- sup pre-wired-split-up-staging)) -1))
      (def t2-dn   (pre-wired-transient-staging-stage-dn-buf stg))
      (def t2-gs   (pre-wired-transient-staging-gu-stride stg))
      (def t2-us   (if (and sp? (pre-wired-split-up-staging? sup)) (pre-wired-split-up-staging-up-stride (:- sup pre-wired-split-up-staging)) 0))
      (def t2-ds   (pre-wired-transient-staging-dn-stride stg))
      (def q2cap   (lumi-nocache-slab-q2-surge-cap ls))
      (def nvme-ps '())
      (def reqed   0)
      (for-each
        (lambda (mp)
          (def eid  (:- (car mp) :fixnum))
          (def slot (:- (cdr mp) :fixnum))
          (def t2s  (if (and rle2-l (fx>= eid 0) (fx< eid (s32vector-length rle2-l))) (s32vector-ref rle2-l eid) -1))
          (if (and (fx>= t2s 0) (fx< t2s sc) (or (not sp?) (fx>= t2-up 0))
                   (ewm.srm-t2-to-surge-blit-admissible?
                     (lumi-nocache-slab-closed? ls) (not (fx= (u8vector-ref rinf t2s) 0))
                     q2cap t2s sc (s32vector-ref rlayer t2s) l (s32vector-ref reid t2s) eid (s32vector-ref rep t2s) comp-ep)
                   (lumi-nocache-slab-requant-buf-to-q2-surge!
                     ls l eid slot owner-tag t2-gu (* t2s t2-gs) t2-dn (* t2s t2-ds) ufn bfn #f t2-up (* t2s t2-us)))
            (set! reqed (fx1+ reqed))
            (set! nvme-ps (cons mp nvme-ps))))
        plans)
      (fx+ reqed
           (if (pair? nvme-ps)
             (lumi-nocache-slab-load-q2-surge-plans!
               ls l (pre-wired-slab-layer-gu-base-off lay) (pre-wired-slab-layer-dn-base-off lay)
               (reverse nvme-ps) owner-tag ufn bfn tmp-gu tmp-dn 8
               (pre-wired-slab-layer-up-base-off lay) tmp-up)
             0)))))

;; Populate one layer across Q4 Hot Core -> Q3_NU32 Warm Ring -> Q2_0_OPT Cold Tail:
;; Phase A (ranked ontology affinity) -> Phase B (0-NVMe T2 ring) -> Phase C (co-router)
;; -> Phase D (full-coverage zero-miss sweep of any remaining experts when `full-cov?`).
(def (%populate-tri-tier-layer!
       (drv : pre-wired-expert-slab-driver) (pool : pre-wired-pool-state)
       (ls : lumi-nocache-slab) (l : :fixnum) (lay : pre-wired-slab-layer)
       (E : :fixnum) (want-q4 : :fixnum) (want-comp : :fixnum) (full-cov? : :boolean)
       cands-v rle2s owner-tag ufn bfn tgu tup tdn) => :fixnum
  (def stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def bcap   (pre-wired-pool-state-cap-per-layer pool))
  (def seid   (and (fx> want-q4 0) (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids ls) :vector) l) :s32vector)))
  (def cseid  (and (fx> want-comp 0) (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids ls) :vector) l) :s32vector)))
  (def rle2-l (and (fx< l (vector-length rle2s)) (:- (vector-ref rle2s l) :s32vector)))
  (def seen   (make-u8vector E 0))
  (def base-ps '())
  (def q4-ps  '()) (def q4-i 0)
  (def c-ps   '()) (def c-i  0)
  (def (next-free sv start lim)
    (let lp ((s start))
      (cond ((fx>= s lim) -1)
            ((fx< (s32vector-ref sv s) 0) s)
            (else (lp (fx1+ s))))))
  (def (assign-eid! eid)
    (when (and (fx>= eid 0) (fx< eid E) (fx= (u8vector-ref seen eid) 0)
               (fx< (pre-wired-pool-lookup-slot pool l eid) 0))
      (cond
        ((and full-cov? (fx< (pre-wired-transient-layer-live-hot stg l) bcap)
              (fx< (lumi-nocache-slab-lookup-any-surge-slot ls l eid) 0))
         (let (fs (pre-wired-transient-claim-free-base-slot! stg pool l eid))
           (when (fx>= fs 0)
             (u8vector-set! seen eid 1)
             (set! base-ps (cons (cons eid fs) base-ps)))))
        ((and seid (fx< q4-i want-q4) (fx< (lumi-nocache-slab-lookup-surge-slot ls l eid) 0))
         (let (fs (next-free seid q4-i want-q4))
           (when (fx>= fs 0)
             (u8vector-set! seen eid 1)
             (set! q4-ps (cons (cons eid fs) q4-ps))
             (set! q4-i (fx1+ fs)))))
        ((and cseid (fx< c-i want-comp) (fx< (lumi-nocache-slab-lookup-any-surge-slot ls l eid) 0))
         (let (fs (next-free cseid c-i want-comp))
           (when (fx>= fs 0)
             (u8vector-set! seen eid 1)
             (set! c-ps (cons (cons eid fs) c-ps))
             (set! c-i (fx1+ fs))))))))
  ;; Phase A: Ranked ontology-intent experts claim empty Base Q4 -> Surge Q4 -> Q3_NU32 -> Q2_0_OPT.
  (for-each
    (lambda (pr)
      (when (fx= (ewm.oeh-ontology-residency-action #f 0 0 #f #f 0 65536 4096) 3)
        (assign-eid! (:- (car pr) :fixnum))))
    (vector-ref cands-v l))
  ;; Phase B: Zero-NVMe Tier-2 ring backfill.
  (when rle2-l
    (let (lim-e (fxmin E (s32vector-length rle2-l)))
      (do ((e 0 (fx1+ e))) ((fx>= e lim-e))
        (when (fx>= (s32vector-ref rle2-l e) 0) (assign-eid! e)))))
  ;; Phase C: Co-router successor backfill into open compressed slots.
  (when (and cseid (fx< c-i want-comp) (fx> l 0))
    (for-each
      (lambda (apr)
        (when (fx< c-i want-comp)
          (for-each
            (lambda (cpr) (assign-eid! (:- (car cpr) :fixnum)))
            (pre-wired-pool-corouter-predict-confident pool (fx- l 1) (:- (car apr) :fixnum) 1 (fx- want-comp c-i)))))
      (vector-ref cands-v (fx- l 1))))
  ;; Phase D (TTP-1 Zero-Miss Full Sweep): when the Tri-Tier Pyramid covers 100% of `E`,
  ;; fill every empty Base Tier-1 slot + Q4/Q3/Q2 surge slot so `min-live == E` (`0` holes!).
  (when (and full-cov?
             (or (fx< (pre-wired-transient-layer-live-hot stg l) bcap)
                 (and seid (fx< q4-i want-q4))
                 (and cseid (fx< c-i want-comp))))
    (do ((e 0 (fx1+ e))) ((fx>= e E)) (assign-eid! e)))
  (when (pair? base-ps)
    (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (reverse base-ps) '()))
  (fx+ (length base-ps)
       (fx+ (if (pair? q4-ps) (%load-or-blit-surge-plans! drv ls l lay (reverse q4-ps) owner-tag ufn bfn) 0)
            (if (pair? c-ps)  (%load-or-requant-q2-plans! drv ls l lay (reverse c-ps) owner-tag ufn bfn tgu tup tdn) 0))))

(def (%scan-slot-victim seid cap acc cap-live)
  (cond
    ((not seid) (values -1 2000000000))
    ((fx< cap-live cap)
     (values (let lp ((s 0))
               (cond ((fx>= s cap) -1) ((fx< (s32vector-ref seid s) 0) s) (else (lp (fx1+ s)))))
             0))
    (else
     (let lp ((s 0) (bs -1) (ba 2000000000))
       (if (fx>= s cap) (values bs ba)
         (let (oe (s32vector-ref seid s))
           (if (fx>= oe 0)
             (let (va (s32vector-ref acc oe))
               (if (fx< va ba) (lp (fx1+ s) s va) (lp (fx1+ s) bs ba)))
             (lp (fx1+ s) bs ba))))))))

;; Mid-turn Zero-NVMe Dual/Tri-Tier Promotion (`Law EQD-2b`).
(def (ontology-intent-midturn-blit-layer!
       (bk : ontology-intent-residency-bank) (li : :fixnum) (B : :fixnum)) => :fixnum
  (def drv   (ontology-intent-residency-bank-drv bk))
  (def stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def lslab (pre-wired-transient-staging-lumi-slab stg))
  (def nl    (ontology-intent-residency-bank-n-layers bk))
  (def E     (ontology-intent-residency-bank-n-experts bk))
  (if (or (fx< li 0) (fx>= li nl) (fx< B 1) (fx> B 8) (not (lumi-nocache-slab? lslab)))
    0
    (let ()
      (def ls    (:- lslab lumi-nocache-slab))
      (def q4cap (lumi-nocache-slab-surge-cap ls))
      (def q2cap (lumi-nocache-slab-q2-surge-cap ls))
      (def tel   (host-os-detailed-memory-telemetry))
      (def prs   (host-memory-telemetry-kernel-pressure-level tel))
      (def swp   (host-memory-telemetry-swapout-pages-per-s tel))
      (def rle2s (pre-wired-transient-staging-ring-le2s stg))
      (def rle2-l (and (fx< li (vector-length rle2s)) (:- (vector-ref rle2s li) :s32vector)))
      (def cur-ep (pre-wired-expert-slab-driver-wave-epoch drv))
      (unless (fx= cur-ep (ontology-intent-residency-bank-midturn-wave-ep bk))
        (set! (ontology-intent-residency-bank-midturn-wave-ep bk) cur-ep)
        (set! (ontology-intent-residency-bank-midturn-wave-cnt bk) 0))
      (if (or (lumi-nocache-slab-closed? ls) (and (fx<= q4cap 0) (fx<= q2cap 0))
              (fx> prs 0) (fx> swp 0) (not rle2-l))
        0
        (let ()
          (def comp-ep (pre-wired-pool-state-completed-epoch pool))
          (def ck-rk   (case (pre-wired-expert-slab-driver-cert-kind drv) ((zero-ulp-exact) 2) ((argmax-invariant) 1) (else 0)))
          (def sc      (pre-wired-transient-staging-stage-cap stg))
          (def rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
          (def reid    (pre-wired-transient-staging-ring-slot-eid stg))
          (def rep     (pre-wired-transient-staging-ring-slot-gpu-ep stg))
          (def rinf    (pre-wired-transient-staging-ring-slot-inflight stg))
          (def sup     (pre-wired-expert-slab-driver-split-up drv))
          (def lay     (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) li) pre-wired-slab-layer))
          (def sp?     (pre-wired-slab-layer-split-gu? lay))
          (def t2-gu   (pre-wired-transient-staging-stage-gu-buf stg))
          (def t2-dn   (pre-wired-transient-staging-stage-dn-buf stg))
          (def t2-up   (if (and sp? (pre-wired-split-up-staging? sup)) (pre-wired-split-up-staging-stage-up-buf (:- sup pre-wired-split-up-staging)) -1))
          (def t2-gs   (pre-wired-transient-staging-gu-stride stg))
          (def t2-ds   (pre-wired-transient-staging-dn-stride stg))
          (def t2-us   (if (and sp? (pre-wired-split-up-staging? sup)) (pre-wired-split-up-staging-up-stride (:- sup pre-wired-split-up-staging)) 0))
          (def focals  (ontology-intent-residency-bank-active-focals bk))
          (def owner   (if (pair? focals) (car focals) "intent"))
          (def acc     (%layer-concept-affinity-vec bk li focals))
          (def seid4   (and (fx> q4cap 0) (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids ls) :vector) li) :s32vector)))
          (def seid2   (and (fx> q2cap 0) (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids ls) :vector) li) :s32vector)))
          (def lim-e   (fxmin E (s32vector-length rle2-l)))
          (def max-wb  8)
          (def blitted 0)
          (let-values (((bfn ufn) (%driver-surge-bind/unbind drv)))
            (do ((e 0 (fx1+ e))) ((or (fx>= e lim-e) (fx>= (ontology-intent-residency-bank-midturn-wave-cnt bk) max-wb)))
              (def t2s (s32vector-ref rle2-l e))
              (when (and (fx>= t2s 0) (fx< t2s sc) (fx= (s32vector-ref rlayer t2s) li)
                         (fx= (s32vector-ref reid t2s) e) (or (not sp?) (fx>= t2-up 0)))
                (let ()
                  (def q4-live (lumi-nocache-slab-surge-live-at ls li))
                  (def q2-live (lumi-nocache-slab-q2-surge-live-at ls li))
                  (def ca      (fxmax 1 (s32vector-ref acc e)))
                  (let-values (((vic4 va4) (%scan-slot-victim seid4 q4cap acc q4-live))
                               ((vic2 va2) (%scan-slot-victim seid2 q2cap acc q2-live)))
                    (def act (ewm.eqd-midturn-dual-tier-blit-action
                               (lumi-nocache-slab-closed? ls) #f
                               (fx>= (pre-wired-pool-lookup-slot pool li e) 0)
                               (fx>= (lumi-nocache-slab-lookup-surge-slot ls li e) 0)
                               (fx>= (lumi-nocache-slab-lookup-q2-surge-slot ls li e) 0)
                               (not (fx= (u8vector-ref rinf t2s) 0))
                               ck-rk B prs swp q4cap q4-live q2cap q2-live t2s sc
                               (s32vector-ref rep t2s) comp-ep
                               (ontology-intent-residency-bank-midturn-wave-cnt bk) max-wb ca va4 va2 25))
                    (cond
                      ((and (or (fx= act 1) (fx= act 2)) (fx>= vic4 0) (fx< vic4 q4cap))
                       (when (and (fx= act 2) seid2 (fx< ck-rk 2) (fx>= vic2 0) (fx< vic2 q2cap))
                         (let (old4 (s32vector-ref seid4 vic4))
                           (when (and (fx>= old4 0) (or (fx< q2-live q2cap) (fx< va2 va4)))
                             (lumi-nocache-slab-demote-q4-slot-to-q2! ls li vic4 vic2 owner ufn bfn))))
                       (when (lumi-nocache-slab-blit-t2-to-surge!
                               ls li e vic4 owner t2-gu t2-up t2-dn t2s t2-gs t2-us t2-ds ufn bfn)
                         (set! blitted (fx1+ blitted))
                         (set! (ontology-intent-residency-bank-midturn-wave-cnt bk) (fx1+ (ontology-intent-residency-bank-midturn-wave-cnt bk)))
                         (set! (ontology-intent-residency-bank-midturn-blits bk) (fx1+ (ontology-intent-residency-bank-midturn-blits bk)))))
                      ((and (or (fx= act 3) (fx= act 4)) (fx>= vic2 0) (fx< vic2 q2cap))
                       (when (lumi-nocache-slab-requant-buf-to-q2-surge!
                               ls li e vic2 owner t2-gu (* t2s t2-gs) t2-dn (* t2s t2-ds) ufn bfn #f t2-up (* t2s t2-us))
                         (set! blitted (fx1+ blitted))
                         (set! (ontology-intent-residency-bank-midturn-wave-cnt bk) (fx1+ (ontology-intent-residency-bank-midturn-wave-cnt bk)))
                         (set! (ontology-intent-residency-bank-midturn-blits bk) (fx1+ (ontology-intent-residency-bank-midturn-blits bk)))))))))))
          (:- blitted :fixnum))))))
