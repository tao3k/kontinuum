;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ontology-Memory Intent-Driven Tri-Tier MoE Hot-Load, Zero-Drop Topic-Shift
;;; Swap Refresh & Zero-Zombie Causal Unload Controller
;;; (`runtime/wavefront/ontology-intent-hot-loader.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/concurrent
        (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/func
                 make-default-context-ontology-contract
                 context-ontology-contract-extend
                 context-ontology-resolve-edge-role
                 context-ontology-role-plane)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/types
                 context-ontology-contract-custom-label-count)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state
                 pre-wired-pool-state-cap-per-layer
                 pre-wired-pool-lookup-slot pre-wired-pool-complete-epoch!
                 pre-wired-pool-corouter-predict-confident)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "device-program.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-expert-slab-driver.ss"
        "ontology-intent-surge-ops.ss")

(export
  OntologyIntentHotLoader.
  (struct-out ontology-intent-residency-bank)
  ontology-intent-loader-for-driver
  ontology-intent-loader-for-prog
  ontology-intent-extend-contract!
  ontology-intent-seed-concept-affinity!
  ontology-intent-has-learned-affinity?
  ontology-intent-full-pyramid-mounted?
  ontology-intent-can-full-pyramid?
  ontology-intent-set-focals!
  ontology-intent-decay-concept-affinity!
  ontology-intent-refresh-surge!
  ontology-intent-maybe-expand-surge!
  ontology-intent-midturn-blit-layer!
  ontology-intent-activate!
  ontology-intent-retract-or-close!
  ontology-intent-contract-on-pressure!
  ontology-intent-loader-stats)

(.def (OntologyIntentHotLoader. self [ewm.TriTierZeroMissPyramidPolicy.])
  feature-name:                'wavefront-ontology-intent-elastic-hot-loader
  implementation-name:         'open-ontology-tri-tier-pyramid-elastic-surge-hot-loader
  delegates-ontology-to-lab?:  #t
  zero-domain-hardcoding?:     #t
  default-intent-demand-bps:   7500
  max-lookahead-per-layer:     4)

(force-object OntologyIntentHotLoader.)

(def +ontology-loaders-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(def (%plane-sym->code (p : :symbol)) => :fixnum
  (case p ((kinetic) 1) ((dynamic) 2) (else 0)))

(def (%observe-router-for-ontology!
       (bk : ontology-intent-residency-bank)
       (li : :fixnum) (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (ids : :u32vector) (ws : :f32vector)) => :void
  (def focals (ontology-intent-residency-bank-active-focals bk))
  (when (and (pair? focals) (fx>= li 0) (fx< li (ontology-intent-residency-bank-n-layers bk)))
    (let ()
      (def need  (fxmin (fx* (fxmax 1 B) (fxmax 1 K)) (u32vector-length ids)))
      (def scale (if (fx<= B 8) 8192.0 512.0))
      (for-each
        (lambda (cid)
          (def scv (:- (vector-ref (%ensure-concept-vecs! bk cid) li) :s32vector))
          (do ((i 0 (fx1+ i))) ((fx>= i need))
            (def e (u32vector-ref ids i))
            (def w (if (fx< i (f32vector-length ws)) (f32vector-ref ws i) 0.125))
            (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
              (let (inc (fxmax 1 (inexact->exact (flround (fl* w scale)))))
                (s32vector-set! scv e (fxmin 1000000 (fx+ (s32vector-ref scv e) inc)))))))
        focals)
      (set! (ontology-intent-residency-bank-observations bk)
        (fx1+ (ontology-intent-residency-bank-observations bk)))))
  (void))

(def (ontology-intent-loader-for-driver drv)
  (if (not (pre-wired-expert-slab-driver? drv))
    #f
    (let ()
      (def d    (:- drv pre-wired-expert-slab-driver))
      (def lays (pre-wired-expert-slab-driver-layers d))
      (def nl   (if (vector? lays) (vector-length lays) 0))
      (if (fx<= nl 0) #f
        (or (concurrent-table-ref +ontology-loaders-by-drv+ d #f)
            (let* ((E  (pre-wired-slab-layer-n-experts (:- (vector-ref lays 0) pre-wired-slab-layer)))
                   (bk (make-ontology-intent-residency-bank
                         d nl E (make-default-context-ontology-contract)
                         (make-hash-table) '() '() #f 0 0 0 0 0 0 0 -1 0 -1)))
              (pre-wired-expert-slab-driver-set-observe-hook!
                (lambda (d0 li B K E0 ids ws)
                  (when (eq? d0 d) (%observe-router-for-ontology! bk li B K E0 ids ws))))
              (pre-wired-expert-slab-driver-set-midturn-blit-hook!
                (lambda (d0 li B)
                  (alet (b0 (concurrent-table-ref +ontology-loaders-by-drv+ d0 #f))
                    (ontology-intent-midturn-blit-layer! b0 li B))))
              (concurrent-table-set! +ontology-loaders-by-drv+ d bk)
              bk))))))

(def (ontology-intent-loader-for-prog prog)
  (alet (drv (and prog (pre-wired-expert-slab-driver-for-prog prog)))
    (ontology-intent-loader-for-driver drv)))

(def (ontology-intent-extend-contract!
       (bk : ontology-intent-residency-bank)
       node-roles: (nrs : :list := '())
       edge-roles: (ers : :list := '())) => :fixnum
  (def ext (context-ontology-contract-extend (ontology-intent-residency-bank-ontology bk)
             node-roles: nrs edge-roles: ers))
  (set! (ontology-intent-residency-bank-ontology bk) ext)
  (context-ontology-contract-custom-label-count ext))

(def (ontology-intent-seed-concept-affinity!
       (bk : ontology-intent-residency-bank) (concept-id : :string)
       (layer-expert-lists : :vector) weight: (weight : :fixnum := 4096)) => :void
  (def vecs (%ensure-concept-vecs! bk concept-id))
  (def nl   (fxmin (ontology-intent-residency-bank-n-layers bk) (vector-length layer-expert-lists)))
  (def E    (ontology-intent-residency-bank-n-experts bk))
  (def w    (fxmax 1 weight))
  (do ((l 0 (fx1+ l))) ((fx>= l nl))
    (def scv (:- (vector-ref vecs l) :s32vector))
    (def es  (vector-ref layer-expert-lists l))
    (when (list? es)
      (for-each
        (lambda (e)
          (when (and (fixnum? e) (fx>= e 0) (fx< e E))
            (s32vector-set! scv e (fxmin 1000000 (fx+ (s32vector-ref scv e) w)))))
        es)))
  (void))

;; Activate Ontology-Memory reasoning intent and mount the hardware-adaptive
;; Tri-Tier Zero-Miss Pyramid (`Q4 + Q3_NU32 + Q2_0_OPT`), contracting instantly on pressure.
(def (ontology-intent-activate!
       (bk : ontology-intent-residency-bank) (focal-concepts : :list)
       edges: (edges : :list := '()) demand-bps: (demand-bps : :fixnum := 7500)) => :fixnum
  (def drv   (ontology-intent-residency-bank-drv bk))
  (def pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def lslab (pre-wired-transient-staging-lumi-slab stg))
  (def ont   (ontology-intent-residency-bank-ontology bk))
  (def lays  (pre-wired-expert-slab-driver-layers drv))
  (def nl    (ontology-intent-residency-bank-n-layers bk))
  (def E     (ontology-intent-residency-bank-n-experts bk))
  (def lay0  (:- (vector-ref lays 0) pre-wired-slab-layer))
  (def K     (pre-wired-slab-layer-top-k lay0))
  (def sbyte (+ (pre-wired-slab-layer-gu-stride lay0)
                (pre-wired-slab-layer-up-stride lay0)
                (pre-wired-slab-layer-dn-stride lay0)))
  (def skib  (:- (quotient (+ sbyte 1023) 1024) :fixnum))
  (def dmib  (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576) :fixnum))
  (def foc-ht (make-hash-table)) (def nbrs '()) (def retrs '())
  (for-each (lambda (c) (when (string? c) (hash-put! foc-ht c #t))) focal-concepts)
  (for-each
    (lambda (ed)
      (match ed
        ([src lbl dst . _]
         (let-values (((rl _dir) (context-ontology-resolve-edge-role ont lbl)))
           (def pl (%plane-sym->code (context-ontology-role-plane rl)))
           (cond
             ((eq? rl 'invalidate) (when (string? dst) (set! retrs (cons dst retrs))))
             ((and (string? src) (string? dst) (hash-key? foc-ht src) (not (hash-key? foc-ht dst)))
              (set! nbrs (cons (cons dst pl) nbrs))))))
        (else (void))))
    edges)
  (when (pair? retrs) (ontology-intent-retract-or-close! bk retracted-concepts: retrs))
  (set! (ontology-intent-residency-bank-active-focals bk) focal-concepts)
  (set! (ontology-intent-residency-bank-active-neighbors bk) nbrs)
  (set! (ontology-intent-residency-bank-activations bk) (fx1+ (ontology-intent-residency-bank-activations bk)))
  (let ()
    (def own-s (if (lumi-nocache-slab? lslab)
                 (let (ls0 (:- lslab lumi-nocache-slab))
                   (fx+ (lumi-nocache-slab-surge-mib ls0) (lumi-nocache-slab-q2-surge-mib ls0)))
                 0))
    (def env (ewm.resolve-live-oeh-adaptive-envelope
               dmib 450 nl E K skib intent-demand-bps: demand-bps reclaimable-surge-mib: own-s))
    (def scap (ewm.oeh-adaptive-envelope-plan-surge-t1-cap env))
    (def loaded 0)
    (def preds-vec (make-vector nl '()))
    (def nbr-ids
      (let lp ((xs nbrs) (a '()))
        (if (null? xs) (reverse a)
          (lp (cdr xs)
              (if (fx= (ewm.oeh-ontology-residency-action #f (cdar xs) 1 #f #f 0 8192 4096) 4)
                (cons (caar xs) a) a)))))
    (set! (ontology-intent-residency-bank-last-envelope bk) env)
    (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
    (let (sup0 (pre-wired-expert-slab-driver-split-up drv))
      (if (pre-wired-split-up-staging? sup0)
        (pre-wired-split-reap-pending-lookahead! stg sup0 (pre-wired-expert-slab-driver-prog drv) pool -1)
        (pre-wired-transient-reap-async-lookahead! stg pool -1)))
    (when (lumi-nocache-slab? lslab)
      (let-values (((bfn ufn) (%driver-surge-bind/unbind drv)))
        (def ls      (:- lslab lumi-nocache-slab))
        (def cands-v (make-vector nl '()))
        (def max-c   0)
        (when (fx> scap 0)
          (do ((l 0 (fx1+ l))) ((fx>= l nl))
            (def cs (%top-concept-experts-for-layer bk pool l focal-concepts E))
            (vector-set! cands-v l cs)
            (when (fx> (length cs) max-c) (set! max-c (length cs)))))
      (let-values (((wq4 wq3 wq2) (%compute-tri-tier-surge-caps bk ls env max-c)))
        (def wcomp (fx+ wq3 wq2))
        (def full-cov? (fx>= (fx+ (pre-wired-pool-state-cap-per-layer pool) (fx+ wq4 wcomp)) E))
        (cond
          ((fx<= scap 0)
           (lumi-nocache-slab-unload-surge! ls ufn)
           (%sync-driver-surge-extra! drv 0 0))
          ((and (fx> (fx+ wq4 wcomp) 0)
                (lumi-nocache-slab-mount-tri-surge! ls E wq4 wq3 wq2 ufn))
           (def owner-tag (if (pair? focal-concepts) (car focal-concepts) "intent"))
           (def rle2s     (pre-wired-transient-staging-ring-le2s stg))
           (%with-q2-transient-stg ls (fx> wcomp 0)
             (lambda (tgu tup tdn)
               (do ((l 0 (fx1+ l))) ((fx>= l nl))
                 (set! loaded
                   (fx+ loaded
                        (%populate-tri-tier-layer!
                          drv pool ls l (:- (vector-ref lays l) pre-wired-slab-layer)
                          E wq4 wcomp full-cov? cands-v rle2s owner-tag ufn bfn tgu tup tdn))))))
           (%sync-driver-surge-extra! drv (lumi-nocache-slab-surge-cap ls) (lumi-nocache-slab-q2-surge-cap ls))
           (set! (ontology-intent-residency-bank-hot-loaded-exps bk)
             (fx+ (ontology-intent-residency-bank-hot-loaded-exps bk) loaded))
           (set! (ontology-intent-residency-bank-last-refresh-obs bk)
             (ontology-intent-residency-bank-observations bk)))))))
  (let (all-pred-c (append focal-concepts nbr-ids))
    (do ((l 0 (fx1+ l))) ((fx>= l nl))
      (vector-set! preds-vec l (map car (%top-concept-experts-for-layer bk pool l all-pred-c 6)))))
  (pre-wired-transient-set-ontology-preds! stg preds-vec)
  (:- loaded :fixnum)))

(def (ontology-intent-retract-or-close!
       (bk : ontology-intent-residency-bank)
       retracted-concepts: (retracted : :list := '())
       close-all?: (close-all? : :boolean := #f)) => :fixnum
  (def drv   (ontology-intent-residency-bank-drv bk))
  (def pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def lslab (pre-wired-transient-staging-lumi-slab stg))
  (def unloaded 0)
  (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
  (set! (ontology-intent-residency-bank-retractions bk) (fx1+ (ontology-intent-residency-bank-retractions bk)))
  (let-values (((_bfn ufn) (%driver-surge-bind/unbind drv)))
    (cond
      (close-all?
       (set! (ontology-intent-residency-bank-active-focals bk) '())
       (set! (ontology-intent-residency-bank-active-neighbors bk) '())
       (pre-wired-transient-set-ontology-preds! stg (make-vector (ontology-intent-residency-bank-n-layers bk) '()))
       (when (lumi-nocache-slab? lslab)
         (set! unloaded (lumi-nocache-slab-unload-surge! (:- lslab lumi-nocache-slab) ufn))
         (%sync-driver-surge-extra! drv 0 0)))
      ((pair? retracted)
       (def rht (make-hash-table))
       (for-each (lambda (c) (when (string? c) (hash-put! rht c #t))) retracted)
       (set! (ontology-intent-residency-bank-active-focals bk)
         (let lp ((xs (ontology-intent-residency-bank-active-focals bk)) (a '()))
           (if (null? xs) (reverse a) (lp (cdr xs) (if (hash-key? rht (car xs)) a (cons (car xs) a))))))
       (when (lumi-nocache-slab? lslab)
         (for-each
           (lambda (c)
             (when (and (string? c) (fx= (ewm.oeh-ontology-residency-action #f 2 0 #t #f 0 0 4096) 1))
               (set! unloaded (fx+ unloaded (lumi-nocache-slab-causal-unload-owner! (:- lslab lumi-nocache-slab) c ufn)))))
           retracted)
         (when (and (fx= (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0)
                    (fx= (lumi-nocache-slab-q2-surge-cap (:- lslab lumi-nocache-slab)) 0))
           (%sync-driver-surge-extra! drv 0 0))))))
  (set! (ontology-intent-residency-bank-causal-unloaded bk)
    (fx+ (ontology-intent-residency-bank-causal-unloaded bk) unloaded))
  (:- unloaded :fixnum))

(def (ontology-intent-has-learned-affinity?
       (bk : ontology-intent-residency-bank) (concepts : :list)) => :boolean
  (def ht (ontology-intent-residency-bank-concept-aff-ht bk))
  (let lp ((cs concepts))
    (if (null? cs) #f
      (let (vecs (and (string? (car cs)) (hash-ref ht (car cs) #f)))
        (if (and (vector? vecs) (fx> (vector-length vecs) 0))
          (let* ((v0 (:- (vector-ref (:- vecs :vector) 0) :s32vector)) (n (s32vector-length v0)))
            (if (let scan ((e 0))
                  (cond ((fx>= e n) #f) ((fx> (s32vector-ref v0 e) 0) #t) (else (scan (fx1+ e)))))
              #t (lp (cdr cs))))
          (lp (cdr cs)))))))

(def (ontology-intent-full-pyramid-mounted? (bk : ontology-intent-residency-bank)) => :boolean
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (pool  (pre-wired-expert-slab-driver-pool drv))
         (stg   (pre-wired-expert-slab-driver-staging drv))
         (lslab (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging)))))
    (and (lumi-nocache-slab? lslab)
         (not (lumi-nocache-slab-closed? (:- lslab lumi-nocache-slab)))
         (let* ((ls   (:- lslab lumi-nocache-slab))
                (bcap (pre-wired-pool-state-cap-per-layer (:- pool pre-wired-pool-state)))
                (E    (ontology-intent-residency-bank-n-experts bk)))
           (fx>= (fx+ bcap (fx+ (lumi-nocache-slab-surge-cap ls)
                                (lumi-nocache-slab-q2-surge-cap ls)))
                 E)))))

(def (ontology-intent-can-full-pyramid?
       (bk : ontology-intent-residency-bank)
       demand-bps: (demand-bps : :fixnum := 9000)) => :boolean
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (pool  (pre-wired-expert-slab-driver-pool drv))
         (stg   (pre-wired-expert-slab-driver-staging drv))
         (lslab (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging)))))
    (if (not (and (lumi-nocache-slab? lslab)
                  (not (lumi-nocache-slab-closed? (:- lslab lumi-nocache-slab)))))
      #f
      (let* ((ls    (:- lslab lumi-nocache-slab))
             (lays  (pre-wired-expert-slab-driver-layers drv))
             (nl    (ontology-intent-residency-bank-n-layers bk))
             (E     (ontology-intent-residency-bank-n-experts bk))
             (lay0  (:- (vector-ref lays 0) pre-wired-slab-layer))
             (K     (pre-wired-slab-layer-top-k lay0))
             (bcap  (pre-wired-pool-state-cap-per-layer (:- pool pre-wired-pool-state)))
             (sbyte (+ (pre-wired-slab-layer-gu-stride lay0)
                       (pre-wired-slab-layer-up-stride lay0)
                       (pre-wired-slab-layer-dn-stride lay0)))
             (skib  (:- (quotient (+ sbyte 1023) 1024) :fixnum))
             (dmib  (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576) :fixnum))
             (own-s (fx+ (lumi-nocache-slab-surge-mib ls) (lumi-nocache-slab-q2-surge-mib ls)))
             (env   (ewm.resolve-live-oeh-adaptive-envelope
                      dmib 450 nl E K skib intent-demand-bps: demand-bps reclaimable-surge-mib: own-s)))
        (if (fx<= (ewm.oeh-adaptive-envelope-plan-surge-t1-cap env) 0)
          #f
          (let-values (((wq4 wq3 wq2) (%compute-tri-tier-surge-caps bk ls env 0)))
            (fx>= (fx+ bcap (fx+ wq4 (fx+ wq3 wq2))) E)))))))

(def (ontology-intent-set-focals! (bk : ontology-intent-residency-bank) (focal-concepts : :list)) => :void
  (set! (ontology-intent-residency-bank-active-focals bk) focal-concepts)
  (void))

(def (ontology-intent-decay-concept-affinity! (bk : ontology-intent-residency-bank) (concepts : :list)) => :void
  (def ht (ontology-intent-residency-bank-concept-aff-ht bk))
  (def nl (ontology-intent-residency-bank-n-layers bk))
  (def E  (ontology-intent-residency-bank-n-experts bk))
  (for-each
    (lambda (cid)
      (alet (vecs (and (string? cid) (hash-ref ht cid #f)))
        (when (vector? vecs)
          (do ((l 0 (fx1+ l))) ((fx>= l nl))
            (def scv (:- (vector-ref (:- vecs :vector) l) :s32vector))
            (do ((e 0 (fx1+ e))) ((fx>= e E))
              (let (v (s32vector-ref scv e))
                (when (fx> v 0) (s32vector-set! scv e (fxquotient (fx* v 3) 4)))))))))
    concepts)
  (void))

;; Zero-Drop In-Place Tri-Tier Refresh (`TTP-5` / `RDQ-5`):
;; under 100% full pyramid, promoting a warm/cold expert `eid` (at `s_eid`) to `Q4[vic4]`
;; demotes `old4` directly into `s_eid`, preserving exact `E/E` bijection (`0` drops!).
(def (ontology-intent-refresh-surge!
       (bk : ontology-intent-residency-bank) (focal-concepts : :list)
       force?: (force? : :boolean := #f)) => :fixnum
  (def drv   (ontology-intent-residency-bank-drv bk))
  (def pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def lslab (pre-wired-transient-staging-lumi-slab stg))
  (def tel   (host-os-detailed-memory-telemetry))
  (def prs   (host-memory-telemetry-kernel-pressure-level tel))
  (def swp   (host-memory-telemetry-swapout-pages-per-s tel))
  (def obs   (ontology-intent-residency-bank-observations bk))
  (def lobs  (ontology-intent-residency-bank-last-refresh-obs bk))
  (set! (ontology-intent-residency-bank-active-focals bk) focal-concepts)
  (if (or (and (not force?) (not (ewm.rdq-retained-refresh-admissible? obs lobs prs swp)))
          (fx> prs 0) (fx> swp 0)
          (not (and (lumi-nocache-slab? lslab)
                    (or (fx> (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0)
                        (fx> (lumi-nocache-slab-q2-surge-cap (:- lslab lumi-nocache-slab)) 0)))))
    0
    (let ()
      (def ls      (:- lslab lumi-nocache-slab))
      (def cur-q4  (lumi-nocache-slab-surge-cap ls))
      (def cur-q2  (lumi-nocache-slab-q2-surge-cap ls))
      (def max-r4  (ewm.rdq-layer-replace-budget cur-q4))
      (def max-r2  (ewm.rdq-layer-replace-budget cur-q2))
      (def lays    (pre-wired-expert-slab-driver-layers drv))
      (def nl      (ontology-intent-residency-bank-n-layers bk))
      (def E0      (ontology-intent-residency-bank-n-experts bk))
      (def owner   (if (pair? focal-concepts) (car focal-concepts) "intent"))
      (def sup0    (pre-wired-expert-slab-driver-split-up drv))
      (def preds-v (make-vector nl '()))
      (def loaded  0)
      (def (find-free seid pin cap)
        (if (not seid) -1
          (let lp ((s 0))
            (cond ((fx>= s cap) -1)
                  ((and (fx= (u8vector-ref pin s) 0) (fx< (s32vector-ref seid s) 0)) s)
                  (else (lp (fx1+ s)))))))
      (def (find-cold seid pin cap acc)
        (if (not seid) (values -1 2000000000)
          (let lp ((s 0) (bs -1) (ba 2000000000))
            (if (fx>= s cap) (values bs ba)
              (let (oe (s32vector-ref seid s))
                (if (and (fx= (u8vector-ref pin s) 0) (fx>= oe 0))
                  (let (va (s32vector-ref acc oe))
                    (if (fx< va ba) (lp (fx1+ s) s va) (lp (fx1+ s) bs ba)))
                  (lp (fx1+ s) bs ba)))))))
      (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
      (if (pre-wired-split-up-staging? sup0)
        (pre-wired-split-reap-pending-lookahead! stg sup0 (pre-wired-expert-slab-driver-prog drv) pool -1)
        (pre-wired-transient-reap-async-lookahead! stg pool -1))
      (let-values (((bfn ufn) (%driver-surge-bind/unbind drv)))
        (%with-q2-transient-stg ls (fx> cur-q2 0)
          (lambda (tgu tup tdn)
            (do ((l 0 (fx1+ l))) ((fx>= l nl))
              (def lay    (:- (vector-ref lays l) pre-wired-slab-layer))
              (def seid4  (and (fx> cur-q4 0) (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids ls) :vector) l) :s32vector)))
              (def seid2  (and (fx> cur-q2 0) (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids ls) :vector) l) :s32vector)))
              (def acc    (%layer-concept-affinity-vec bk l focal-concepts))
              (def cands  (%top-concept-experts-for-layer bk pool l focal-concepts (fx+ (fx+ cur-q4 cur-q2) 8)))
              (def pin4   (make-u8vector (fxmax 1 cur-q4) 0))
              (def pin2   (make-u8vector (fxmax 1 cur-q2) 0))
              (def q4-ps '()) (def q2-ps '()) (def rep4 0) (def rep2 0)
              (for-each
                (lambda (pr)
                  (def eid   (:- (car pr) :fixnum))
                  (def c-aff (:- (cdr pr) :fixnum))
                  (when (fx< (lumi-nocache-slab-lookup-surge-slot ls l eid) 0)
                    (let ()
                      (def s-comp (lumi-nocache-slab-lookup-q2-surge-slot ls l eid))
                      (def free4  (find-free seid4 pin4 cur-q4))
                      (def free2  (find-free seid2 pin2 cur-q2))
                      (cond
                        ((fx>= free4 0)
                         (u8vector-set! pin4 free4 1) (set! q4-ps (cons (cons eid free4) q4-ps)))
                        ((and (fx< s-comp 0) (fx>= free2 0))
                         (u8vector-set! pin2 free2 1) (set! q2-ps (cons (cons eid free2) q2-ps)))
                        (else
                         (let-values (((vic4 va4) (find-cold seid4 pin4 cur-q4 acc)))
                           (if (and (fx>= vic4 0) (fx< rep4 max-r4)
                                    (ewm.srm-surge-replace-admissible? #f #f #f prs swp rep4 cur-q4 c-aff va4 50))
                             (begin
                               ;; Zero-Drop `TTP-5` bijection: demote `old4` straight into `s-comp`
                               ;; (the exact slot vacated by `eid`) if `eid` was already in `Q3/Q2`!
                               (when (and seid2 (fx< (lumi-nocache-slab-lookup-q2-surge-slot ls l (s32vector-ref seid4 vic4)) 0))
                                 (let-values (((ds2 da2)
                                               (cond
                                                 ((and (fx>= s-comp 0) (fx= (u8vector-ref pin2 s-comp) 0)) (values s-comp 0))
                                                 ((fx>= free2 0) (values free2 0))
                                                 (else (find-cold seid2 pin2 cur-q2 acc)))))
                                   (when (and (fx>= ds2 0) (or (fx>= s-comp 0) (fx>= free2 0) (fx< da2 va4)))
                                     (when (lumi-nocache-slab-demote-q4-slot-to-q2! ls l vic4 ds2 owner ufn bfn)
                                       (u8vector-set! pin2 ds2 1)))))
                               (u8vector-set! pin4 vic4 1)
                               (set! q4-ps (cons (cons eid vic4) q4-ps))
                               (set! rep4 (fx1+ rep4)))
                             (when (and seid2 (fx< s-comp 0))
                               (let-values (((vic2 va2) (find-cold seid2 pin2 cur-q2 acc)))
                                 (when (and (fx>= vic2 0) (fx< rep2 max-r2)
                                            (ewm.srm-surge-replace-admissible? #f #f #f prs swp rep2 cur-q2 c-aff va2 50))
                                   (u8vector-set! pin2 vic2 1)
                                   (set! q2-ps (cons (cons eid vic2) q2-ps))
                                   (set! rep2 (fx1+ rep2))))))))))))
                cands)
              (when (and seid2 (fx> l 0))
                (for-each
                  (lambda (apr)
                    (for-each
                      (lambda (cpr)
                        (def ce (:- (car cpr) :fixnum))
                        (when (and (fx>= ce 0) (fx< ce E0)
                                   (fx< (pre-wired-pool-lookup-slot pool l ce) 0)
                                   (fx< (lumi-nocache-slab-lookup-any-surge-slot ls l ce) 0)
                                   (not (assv ce q2-ps)))
                          (let (fs (find-free seid2 pin2 cur-q2))
                            (when (fx>= fs 0)
                              (u8vector-set! pin2 fs 1)
                              (set! q2-ps (cons (cons ce fs) q2-ps))))))
                      (pre-wired-pool-corouter-predict-confident pool (fx- l 1) (:- (car apr) :fixnum) 1 6)))
                  (%top-concept-experts-for-layer bk pool (fx- l 1) focal-concepts 8)))
              (when (pair? q4-ps)
                (set! loaded (fx+ loaded (%load-or-blit-surge-plans! drv ls l lay (reverse q4-ps) owner ufn bfn))))
              (when (pair? q2-ps)
                (set! loaded (fx+ loaded (%load-or-requant-q2-plans! drv ls l lay (reverse q2-ps) owner ufn bfn tgu tup tdn))))
              (vector-set! preds-v l
                (let plp ((xs cands) (k 0) (out '()))
                  (if (or (null? xs) (fx>= k 6)) (reverse out) (plp (cdr xs) (fx1+ k) (cons (caar xs) out)))))))))
      (pre-wired-transient-set-ontology-preds! stg preds-v)
      (set! (ontology-intent-residency-bank-hot-loaded-exps bk)
        (fx+ (ontology-intent-residency-bank-hot-loaded-exps bk) loaded))
      (set! (ontology-intent-residency-bank-last-refresh-obs bk) obs)
      (:- loaded :fixnum))))

(def (ontology-intent-maybe-expand-surge!
       (bk : ontology-intent-residency-bank) (focal-concepts : :list)
       demand-bps: (demand-bps : :fixnum := 9000))
  (def drv   (ontology-intent-residency-bank-drv bk))
  (def pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
  (def stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
  (def lslab (pre-wired-transient-staging-lumi-slab stg))
  (if (not (lumi-nocache-slab? lslab))
    (values 0 #f)
    (let ()
      (def ls    (:- lslab lumi-nocache-slab))
      (def cur-c (fx+ (lumi-nocache-slab-surge-cap ls) (lumi-nocache-slab-q2-surge-cap ls)))
      (def tel   (host-os-detailed-memory-telemetry))
      (def prs   (host-memory-telemetry-kernel-pressure-level tel))
      (def swp   (host-memory-telemetry-swapout-pages-per-s tel))
      (def lays  (pre-wired-expert-slab-driver-layers drv))
      (def nl    (ontology-intent-residency-bank-n-layers bk))
      (def E     (ontology-intent-residency-bank-n-experts bk))
      (def lay0  (:- (vector-ref lays 0) pre-wired-slab-layer))
      (def K     (pre-wired-slab-layer-top-k lay0))
      (def sbyte (+ (pre-wired-slab-layer-gu-stride lay0)
                    (pre-wired-slab-layer-up-stride lay0)
                    (pre-wired-slab-layer-dn-stride lay0)))
      (def skib  (:- (quotient (+ sbyte 1023) 1024) :fixnum))
      (def dmib  (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576) :fixnum))
      (def own-s (fx+ (lumi-nocache-slab-surge-mib ls) (lumi-nocache-slab-q2-surge-mib ls)))
      (def env   (ewm.resolve-live-oeh-adaptive-envelope
                   dmib 450 nl E K skib intent-demand-bps: demand-bps reclaimable-surge-mib: own-s))
      (def max-c (let lp ((l 0) (m 0))
                   (if (fx>= l nl) m
                     (lp (fx1+ l) (fxmax m (length (%top-concept-experts-for-layer bk pool l focal-concepts E)))))))
      (let-values (((wq4 wq3 wq2) (%compute-tri-tier-surge-caps bk ls env max-c)))
        (def act (ewm.eqd-retained-surge-resize-action
                   (lumi-nocache-slab-closed? ls) (fx> cur-c 0) prs swp cur-c (fx+ wq4 (fx+ wq3 wq2))))
        (cond
          ((fx= act 0)
           (when (or (fx> prs 0) (fx> swp 0)) (ontology-intent-retract-or-close! bk close-all?: #t))
           (values 0 #f))
          ((fx= act 2)
           (values (ontology-intent-activate! bk focal-concepts demand-bps: demand-bps) #t))
          (else
           (values (ontology-intent-refresh-surge! bk focal-concepts) #f)))))))

(def (ontology-intent-contract-on-pressure! (bk : ontology-intent-residency-bank)) => :boolean
  (def tel (host-os-detailed-memory-telemetry))
  (if (or (fx> (host-memory-telemetry-kernel-pressure-level tel) 0)
          (fx> (host-memory-telemetry-swapout-pages-per-s tel) 0))
    (begin
      (set! (ontology-intent-residency-bank-pressure-drops bk)
        (fx1+ (ontology-intent-residency-bank-pressure-drops bk)))
      (ontology-intent-retract-or-close! bk close-all?: #t)
      #t)
    #f))

(def (ontology-intent-loader-stats (bk : :t)) => :list
  (if (not (ontology-intent-residency-bank? bk))
    '()
    (let* ((b (:- bk ontology-intent-residency-bank))
           (env (ontology-intent-residency-bank-last-envelope b)))
      `((oeh-activations . ,(ontology-intent-residency-bank-activations b))
        (oeh-retractions . ,(ontology-intent-residency-bank-retractions b))
        (oeh-observations . ,(ontology-intent-residency-bank-observations b))
        (oeh-hot-loaded-exps . ,(ontology-intent-residency-bank-hot-loaded-exps b))
        (oeh-causal-unloaded . ,(ontology-intent-residency-bank-causal-unloaded b))
        (oeh-pressure-drops . ,(ontology-intent-residency-bank-pressure-drops b))
        (oeh-midturn-blits . ,(ontology-intent-residency-bank-midturn-blits b))
        (oeh-active-concepts . ,(length (ontology-intent-residency-bank-active-focals b)))
        (oeh-learned-concepts . ,(hash-length (ontology-intent-residency-bank-concept-aff-ht b)))
        (oeh-ontology-custom-labels . ,(context-ontology-contract-custom-label-count (ontology-intent-residency-bank-ontology b)))
        (oeh-base-floor-mib . ,(if (ewm.oeh-adaptive-envelope-plan? env) (ewm.oeh-adaptive-envelope-plan-base-floor-mib env) 0))
        (oeh-surge-extra-mib . ,(if (ewm.oeh-adaptive-envelope-plan? env) (ewm.oeh-adaptive-envelope-plan-surge-extra-mib env) 0))))))
