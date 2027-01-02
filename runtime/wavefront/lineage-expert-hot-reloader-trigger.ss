;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Per-Layer Lineage Hot-Reload Scoring, Zero-Eviction Free-Slot Expansion,
;;; Quiesced Victim Replacement & `madvise` Prefetch Engine
;;; (`runtime/wavefront/lineage-expert-hot-reloader-trigger.ss`).
;;;
;;; Extracted from `lineage-expert-hot-reloader.ss` per Vyzo `26.02` modular
;;; style while preserving 100% export and binary `.o1` struct ABI parity.

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-overlay-loader.ss")

(export
  %lineage-trigger-execute-layers!)

(declare (block) (standard-bindings) (extended-bindings))

;; Execute per-layer candidate scoring, zero-eviction free-slot expansion,
;; quiesced victim swaps, `madvise` prefetches, and Tier-1 materialization.
;; `strata-vecs` is a list of `(cons layer-scores-vec weight-q16)`.
;; Returns `(values tot-fills tot-swaps tot-advs deferred-cnt next-desired-gen)`.
(def (%lineage-trigger-execute-layers!
       prog
       (drv : pre-wired-expert-slab-driver)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (lays : :vector)
       (nl : :fixnum)
       (E : :fixnum)
       (base-core-cap : :fixnum)
       (base-floor-count : :fixnum)
       (mvec : :s32vector)
       (scores : :s32vector)
       (dmarks : :s32vector)
       (dgen0 : :fixnum)
       (strata-vecs : :list)
       clamped)
  (let* ((comp-ep     (pre-wired-pool-state-completed-epoch pool))
         (next-wep    (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
         (dswap-cap   (nd10-clamped-policy-demand-swap-cap clamped))
         (max-tot-sw  (nd10-clamped-policy-eff-max-total-swaps clamped))
         (eff-hyst    (nd10-clamped-policy-eff-hyst clamped))
         (eff-mk      (nd10-clamped-policy-eff-madvise-k clamped))
         (eff-ml      (nd10-clamped-policy-eff-advise-layers clamped))
         (max-tot-adv (nd10-clamped-policy-eff-max-total-advises clamped))
         (min-sc      (nd10-clamped-policy-min-trigger-score clamped))
         (live-v      (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts       (pre-wired-pool-state-hot-counts pool))
         (tot-miss    (let lp ((i 0) (a 0))
                        (if (fx>= i nl) a (lp (fx+ i 1) (fx+ a (s32vector-ref mvec i))))))
         (tot-fills   0)
         (tot-swaps   0)
         (tot-advs    0)
         (deferred    0)
         (dgen        dgen0))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl))
      (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! scores e 0))
      (for-each
        (lambda (sp)
          (let* ((lsv (:- (vector-ref (:- (car sp) :vector) li) :s32vector))
                 (wq  (:- (cdr sp) :fixnum)))
            (do ((e 0 (fx+ e 1))) ((fx>= e E))
              (let ((v (s32vector-ref lsv e)))
                (when (fx> v 0)
                  (let ((add (fxmax 1 (fxarithmetic-shift-right (fx* v wq) 16))))
                    (s32vector-set! scores e (fxmin 65535 (fx+ (s32vector-ref scores e) add)))))))))
        strata-vecs)
      (let* ((rem-bud  (fxmax 0 (fx- max-tot-sw (fx+ tot-fills tot-swaps))))
             (l-m      (s32vector-ref mvec li))
             (l-cap    (nd11-adaptive-layer-swap-cap l-m tot-miss rem-bud dswap-cap))
             (lay      (:- (vector-ref lays li) pre-wired-slab-layer))
             (slots    (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
             (lcap     (vector-length slots))
             (lbcap    (fxmin base-core-cap lcap))
             (cands    (if (fx> lcap 0) (expert-extract-top-candidates scores E min-sc (fx+ lcap eff-mk)) '()))
             (e2s      (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
             (live-n   (s32vector-ref live-v li))
             (floor-s  (expert-find-floor-slot slots lcap))
             (bind-plans '()) (unbind-sl '()) (reserved '()) (l-swaps 0) (l-advs 0))
        ;; Decay per-layer miss density gently (`3/4`) so recent bottleneck layers dominate.
        (when (fx> l-m 0) (s32vector-set! mvec li (fxquotient (fx* l-m 3) 4)))
        (set! dgen (fx+ dgen 1))
        (let ml ((xs cands) (k 0))
          (when (and (pair? xs) (fx< k lcap))
            (s32vector-set! dmarks (:- (caar xs) :fixnum) dgen)
            (ml (cdr xs) (fx+ k 1))))
        (for-each
          (lambda (pr)
            (let* ((eid  (:- (car pr) :fixnum))
                   (sc   (:- (cdr pr) :fixnum))
                   (res? (fx>= (s32vector-ref e2s eid) 0)))
              (unless res?
                (let ((reloaded? #f))
                  ;; Zero-eviction lazy expand into FREE dynamic slots first (`0` evictions!).
                  (let* ((fdyn   (expert-find-free-t1-slot slots lbcap lcap reserved))
                         (free-s (if (fx>= fdyn 0) fdyn (expert-find-free-t1-slot slots 0 lcap reserved)))
                         (fcap   (fxmax l-cap (fxmin 8 (fxmax 0 (fx- lcap live-n))))))
                    (if (and (fx>= free-s 0)
                             (nd10-tier1-hot-reload-admissible?
                               free-s lcap eid E #f #t #f #f
                               0 comp-ep 0 next-wep sc 0 eff-hyst
                               l-swaps fcap tot-swaps (fxmax max-tot-sw (fx+ tot-swaps 1))))
                      (let* ((sl (:- (vector-ref slots free-s) pre-wired-pool-slot))
                             (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                        (set! (pre-wired-pool-state-tick-counter pool) tk)
                        (set! (pre-wired-pool-slot-expert-id sl) eid)
                        (set! (pre-wired-pool-slot-freq sl) (fxmax 2 (fxmin 16 sc)))
                        (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                        (set! (pre-wired-pool-slot-hot? sl) #t)
                        (s32vector-set! e2s eid free-s)
                        (set! live-n (nd10-post-reload-live-slots live-n lcap #t #t))
                        (s32vector-set! live-v li live-n)
                        (s32vector-set! hcnts li live-n)
                        (set! reserved (cons free-s reserved))
                        (set! bind-plans (cons (cons eid free-s) bind-plans))
                        (set! l-swaps (fx+ l-swaps 1))
                        (set! tot-fills (fx+ tot-fills 1))
                        (set! reloaded? #t))
                      (when (and (fx< l-swaps l-cap) (fx< tot-swaps max-tot-sw))
                        (let-values (((vic vsc blocked?)
                                      (expert-find-coldest-lineage-victim
                                        slots lcap lbcap base-floor-count
                                        scores dmarks dgen comp-ep next-wep floor-s reserved)))
                          (if (and (fx>= vic 0)
                                   (let ((vsl (:- (vector-ref slots vic) pre-wired-pool-slot)))
                                     (nd10-tier1-hot-reload-admissible?
                                       vic lcap eid E #f #f #f #f
                                       (pre-wired-pool-slot-last-gpu-epoch vsl) comp-ep
                                       (pre-wired-pool-slot-pinned-wave-epoch vsl) next-wep
                                       sc vsc eff-hyst
                                       l-swaps l-cap tot-swaps max-tot-sw)))
                            (let* ((vsl   (:- (vector-ref slots vic) pre-wired-pool-slot))
                                   (old-e (pre-wired-pool-slot-expert-id vsl))
                                   (ogpu  (pre-wired-pool-slot-last-gpu-epoch vsl))
                                   (tk    (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                              (set! (pre-wired-pool-state-tick-counter pool) tk)
                              (when (fx> ogpu (pre-wired-pool-state-max-copied-slot-gpu-epoch pool))
                                (set! (pre-wired-pool-state-max-copied-slot-gpu-epoch pool) ogpu))
                              (when (fx>= old-e 0)
                                (s32vector-set! e2s old-e -1)
                                (set! (pre-wired-pool-state-evictions pool)
                                  (fx+ (pre-wired-pool-state-evictions pool) 1)))
                              (set! (pre-wired-pool-slot-expert-id vsl) eid)
                              (set! (pre-wired-pool-slot-freq vsl) (fxmax 2 (fxmin 16 sc)))
                              (set! (pre-wired-pool-slot-last-used-tick vsl) tk)
                              (set! (pre-wired-pool-slot-hot? vsl) #t)
                              (s32vector-set! e2s eid vic)
                              (set! reserved (cons vic reserved))
                              (set! unbind-sl (cons vic unbind-sl))
                              (set! bind-plans (cons (cons eid vic) bind-plans))
                              (set! l-swaps (fx+ l-swaps 1))
                              (set! tot-swaps (fx+ tot-swaps 1))
                              (set! reloaded? #t))
                            (when blocked?
                              (set! deferred (fx+ deferred 1))))))))
                  (when (and (not reloaded?) (fx< li eff-ml) (fx< l-advs eff-mk) (fx< tot-advs max-tot-adv))
                    (let* ((gs (pre-wired-slab-layer-gu-stride lay)) (ds (pre-wired-slab-layer-dn-stride lay))
                           (sup (pre-wired-expert-slab-driver-split-up drv))
                           (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                           (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                      (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                      (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                      (when (and sup (pre-wired-slab-layer-split-gu? lay))
                        (pre-wired-split-up-advise-expert! prog sup (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay) li eid))
                      (set! l-advs (fx+ l-advs 1)) (set! tot-advs (fx+ tot-advs 1))
                      (set! (pre-wired-transient-staging-hc-affinity-advises stg) (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))))))))
          cands)
        (when (or (pair? bind-plans) (pair? unbind-sl))
          (pre-wired-expert-slab-driver-materialize-tier1-binds!
            drv lay (reverse bind-plans) (reverse unbind-sl)))))
    (values tot-fills tot-swaps tot-advs deferred dgen)))
