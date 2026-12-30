;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/ontology-intent-hot-loader
;;;
;;; Ontology-Memory Intent- & Reasoning-Driven Continuous MoE Hot-Load,
;;; Hot-Reload & Zero-Zombie Causal Unload Controller (`< 360 LOC`, `0` C/FFI edits).
;;;
;;; Consumes `agentic-ai-lab` First-Class Open-Ontology Algebra
;;; (`:tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/func`)
;;; and extends `ewm.AdaptiveElasticResidencyPolicy.` via Yuanxu POO composition.

(import :std/sync/concurrent
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/func
                 make-default-context-ontology-contract
                 context-ontology-contract-extend
                 context-ontology-resolve-edge-role
                 context-ontology-role-plane)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/types
                 context-ontology-contract-custom-label-count)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-state?
                 pre-wired-pool-state-cap-per-layer
                 pre-wired-pool-state-completed-epoch
                 pre-wired-pool-lookup-slot pre-wired-pool-complete-epoch!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "device-program.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-expert-slab-driver.ss")

(export
  OntologyIntentHotLoader.
  (struct-out ontology-intent-residency-bank)
  ontology-intent-loader-for-driver
  ontology-intent-loader-for-prog
  ontology-intent-extend-contract!
  ontology-intent-seed-concept-affinity!
  ontology-intent-has-learned-affinity?
  ontology-intent-set-focals!
  ontology-intent-decay-concept-affinity!
  ontology-intent-refresh-surge!
  ontology-intent-midturn-blit-layer!
  ontology-intent-activate!
  ontology-intent-retract-or-close!
  ontology-intent-contract-on-pressure!
  ontology-intent-loader-stats)

(declare (block) (standard-bindings) (extended-bindings))

(.def (OntologyIntentHotLoader. self [ewm.AdaptiveElasticResidencyPolicy.])
  feature-name:                'wavefront-ontology-intent-elastic-hot-loader
  implementation-name:         'open-ontology-3plane-elastic-surge-hot-loader
  delegates-ontology-to-lab?:  #t
  zero-domain-hardcoding?:     #t
  default-intent-demand-bps:   7500
  max-lookahead-per-layer:     4)

(force-object OntologyIntentHotLoader.)

(def +ontology-loaders-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(defstruct ontology-intent-residency-bank
  ((drv              : pre-wired-expert-slab-driver)
   (n-layers         : :fixnum)
   (n-experts        : :fixnum)
   (ontology         : :t)       ;; `agentic-ai-lab` `context-ontology-contract`
   (concept-aff-ht   : :t)       ;; `concept-id -> vector(nl)` of `s32vector(E)`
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
   (midturn-wave-cnt : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ontology-intent-residency-bank)

(def (%plane-sym->code (p : :symbol)) => :fixnum
  (case p ((kinetic) 1) ((dynamic) 2) (else 0)))

(def (%ensure-concept-vecs! (bk : ontology-intent-residency-bank) (cid : :string)) => :vector
  (let* ((ht  (ontology-intent-residency-bank-concept-aff-ht bk))
         (cur (hash-ref ht cid #f)))
    (if (vector? cur)
      (:- cur :vector)
      (let* ((nl (ontology-intent-residency-bank-n-layers bk))
             (E  (ontology-intent-residency-bank-n-experts bk))
             (v  (make-vector nl #f)))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (vector-set! v l (make-s32vector E 0)))
        (hash-put! ht cid v)
        v))))

(def (%observe-router-for-ontology!
       (bk : ontology-intent-residency-bank)
       (li : :fixnum) (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (ids : :u32vector) (ws : :f32vector)) => :void
  (let ((focals (ontology-intent-residency-bank-active-focals bk)))
    (when (and (pair? focals) (fx>= li 0) (fx< li (ontology-intent-residency-bank-n-layers bk)))
      ;; Decode waves (`B <= 8`) receive 16x higher affinity weight than one-shot prefill (`B > 8`)
      ;; so active reasoning-generation experts ALWAYS claim the Elastic Surge Slab first!
      (let ((need  (fxmin (fx* (fxmax 1 B) (fxmax 1 K)) (u32vector-length ids)))
            (scale (if (fx<= B 8) 8192.0 512.0)))
        (for-each
          (lambda (cid)
            (let ((scv (:- (vector-ref (%ensure-concept-vecs! bk cid) li) :s32vector)))
              (do ((i 0 (fx+ i 1))) ((fx>= i need))
                (let ((e (u32vector-ref ids i))
                      (w (if (fx< i (f32vector-length ws)) (f32vector-ref ws i) 0.125)))
                  (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (let ((inc (fxmax 1 (inexact->exact (flround (fl* w scale))))))
                      (s32vector-set! scv e (fxmin 1000000 (fx+ (s32vector-ref scv e) inc)))))))))
          focals)
        (set! (ontology-intent-residency-bank-observations bk)
          (fx+ (ontology-intent-residency-bank-observations bk) 1)))))
  (void))

(def (ontology-intent-loader-for-driver drv)
  (if (not (pre-wired-expert-slab-driver? drv))
    #f
    (let* ((d    (:- drv pre-wired-expert-slab-driver))
           (lays (pre-wired-expert-slab-driver-layers d))
           (nl   (if (vector? lays) (vector-length lays) 0)))
      (if (fx<= nl 0)
        #f
        (or (concurrent-table-ref +ontology-loaders-by-drv+ d #f)
            (let* ((E  (pre-wired-slab-layer-n-experts (:- (vector-ref lays 0) pre-wired-slab-layer)))
                   (bk (make-ontology-intent-residency-bank
                         d nl E (make-default-context-ontology-contract)
                         (make-hash-table) '() '() #f 0 0 0 0 0 0 0 -1 0)))
              (pre-wired-expert-slab-driver-set-observe-hook!
                (lambda (d0 li B K E0 ids ws)
                  (when (eq? d0 d) (%observe-router-for-ontology! bk li B K E0 ids ws))))
              (pre-wired-expert-slab-driver-set-midturn-blit-hook!
                (lambda (d0 li B)
                  (let ((b0 (concurrent-table-ref +ontology-loaders-by-drv+ d0 #f)))
                    (if b0 (ontology-intent-midturn-blit-layer! b0 li B) 0))))
              (concurrent-table-set! +ontology-loaders-by-drv+ d bk)
              bk))))))

(def (ontology-intent-loader-for-prog prog)
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and drv (ontology-intent-loader-for-driver drv))))

(def (ontology-intent-extend-contract!
       (bk : ontology-intent-residency-bank)
       node-roles: (nrs : :list := '())
       edge-roles: (ers : :list := '())) => :fixnum
  (let ((ext (context-ontology-contract-extend
               (ontology-intent-residency-bank-ontology bk)
               node-roles: nrs edge-roles: ers)))
    (set! (ontology-intent-residency-bank-ontology bk) ext)
    (context-ontology-contract-custom-label-count ext)))

(def (ontology-intent-seed-concept-affinity!
       (bk : ontology-intent-residency-bank)
       (concept-id : :string)
       (layer-expert-lists : :vector)
       weight: (weight : :fixnum := 4096)) => :void
  (let ((vecs (%ensure-concept-vecs! bk concept-id))
        (nl   (fxmin (ontology-intent-residency-bank-n-layers bk) (vector-length layer-expert-lists)))
        (E    (ontology-intent-residency-bank-n-experts bk))
        (w    (fxmax 1 weight)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let ((scv (:- (vector-ref vecs l) :s32vector))
            (es  (vector-ref layer-expert-lists l)))
        (when (list? es)
          (for-each
            (lambda (e)
              (when (and (fixnum? e) (fx>= e 0) (fx< e E))
                (s32vector-set! scv e (fxmin 1000000 (fx+ (s32vector-ref scv e) w)))))
            es)))))
  (void))

(def (%layer-concept-affinity-vec
       (bk : ontology-intent-residency-bank) (li : :fixnum) (concepts : :list)) => :s32vector
  (let* ((E   (ontology-intent-residency-bank-n-experts bk))
         (ht  (ontology-intent-residency-bank-concept-aff-ht bk))
         (acc (make-s32vector E 0)))
    (for-each
      (lambda (cid)
        (let ((vecs (hash-ref ht cid #f)))
          (when (vector? vecs)
            (let ((scv (:- (vector-ref (:- vecs :vector) li) :s32vector)))
              (do ((e 0 (fx+ e 1))) ((fx>= e E))
                (let ((v (s32vector-ref scv e)))
                  (when (fx> v 0)
                    (s32vector-set! acc e (fxmin 1000000 (fx+ (s32vector-ref acc e) v))))))))))
      concepts)
    acc))

(def (%top-concept-experts-for-layer
       (bk : ontology-intent-residency-bank) (pool : pre-wired-pool-state)
       (li : :fixnum) (concepts : :list) (k-max : :fixnum)) => :list
  (if (or (null? concepts) (fx<= k-max 0))
    '()
    (let* ((E   (ontology-intent-residency-bank-n-experts bk))
           (acc (%layer-concept-affinity-vec bk li concepts))
           (pairs '()))
      (do ((e 0 (fx+ e 1))) ((fx>= e E))
        (let ((sc (s32vector-ref acc e)))
          (when (and (fx> sc 0) (fx< (pre-wired-pool-lookup-slot pool li e) 0))
            (set! pairs (cons (cons e sc) pairs)))))
      (let lp ((xs (pre-wired-transient-sort-freq-desc pairs)) (k 0) (out '()))
        (if (or (null? xs) (fx>= k k-max)) (reverse out)
          (lp (cdr xs) (fx+ k 1) (cons (car xs) out)))))))

;; Execute `plans = ((eid . surge-slot) ...)` using `0-NVMe` GPU-to-GPU Tier-2 -> Surge
;; blits (`Law SRM-4`, `~5 us`) for experts already quiesced in Tier-2 ring, and batching
;; all remaining plans into ONE parallel striped `F_NOCACHE` async DMA (`0` mmap binds).
(def (%load-or-blit-surge-plans!
       (drv : pre-wired-expert-slab-driver) (ls : lumi-nocache-slab)
       (l : :fixnum) (lay : pre-wired-slab-layer) (plans : :list)
       owner-tag ufn bfn) => :fixnum
  (if (null? plans)
    0
    (let* ((stg     (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
           (pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
           (sup     (pre-wired-expert-slab-driver-split-up drv))
           (sp?     (pre-wired-slab-layer-split-gu? lay))
           (scap    (lumi-nocache-slab-surge-cap ls))
           (sc      (pre-wired-transient-staging-stage-cap stg))
           (rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
           (reid    (pre-wired-transient-staging-ring-slot-eid stg))
           (rep     (pre-wired-transient-staging-ring-slot-gpu-ep stg))
           (rinf    (pre-wired-transient-staging-ring-slot-inflight stg))
           (rle2s   (pre-wired-transient-staging-ring-le2s stg))
           (rle2-l  (and (fx>= l 0) (fx< l (vector-length rle2s))
                         (:- (vector-ref rle2s l) :s32vector)))
           (comp-ep (pre-wired-pool-state-completed-epoch pool))
           (t2-gu   (pre-wired-transient-staging-stage-gu-buf stg))
           (t2-dn   (pre-wired-transient-staging-stage-dn-buf stg))
           (t2-up   (if (and sp? (pre-wired-split-up-staging? sup))
                      (pre-wired-split-up-staging-stage-up-buf (:- sup pre-wired-split-up-staging))
                      -1))
           (t2-gs   (pre-wired-transient-staging-gu-stride stg))
           (t2-ds   (pre-wired-transient-staging-dn-stride stg))
           (t2-us   (if (and sp? (pre-wired-split-up-staging? sup))
                      (pre-wired-split-up-staging-up-stride (:- sup pre-wired-split-up-staging))
                      0))
           (nvme-ps '())
           (blitted 0))
      (for-each
        (lambda (mp)
          (let* ((eid  (:- (car mp) :fixnum))
                 (slot (:- (cdr mp) :fixnum))
                 (t2s  (if (and rle2-l (fx>= eid 0) (fx< eid (s32vector-length rle2-l)))
                         (s32vector-ref rle2-l eid)
                         -1)))
            (if (and (fx>= t2s 0) (fx< t2s sc)
                     (or (not sp?) (fx>= t2-up 0))
                     (ewm.srm-t2-to-surge-blit-admissible?
                       (lumi-nocache-slab-closed? ls)
                       (not (fx= (u8vector-ref rinf t2s) 0))
                       scap t2s sc
                       (s32vector-ref rlayer t2s) l
                       (s32vector-ref reid t2s) eid
                       (s32vector-ref rep t2s) comp-ep)
                     (lumi-nocache-slab-blit-t2-to-surge!
                       ls l eid slot owner-tag
                       t2-gu t2-up t2-dn t2s t2-gs t2-us t2-ds ufn bfn))
              (set! blitted (fx+ blitted 1))
              (set! nvme-ps (cons mp nvme-ps)))))
        plans)
      (fx+ blitted
           (if (pair? nvme-ps)
             (lumi-nocache-slab-load-surge-plans!
               ls l (pre-wired-slab-layer-gu-base-off lay)
               (pre-wired-slab-layer-up-base-off lay) (pre-wired-slab-layer-dn-base-off lay)
               (reverse nvme-ps) owner-tag ufn bfn)
             0)))))

(def (%sync-driver-surge-extra! (drv : pre-wired-expert-slab-driver) (extra : :fixnum)) => :void
  (let ((stg (pre-wired-expert-slab-driver-staging drv))
        (sup (pre-wired-expert-slab-driver-split-up drv)))
    (when (pre-wired-transient-staging? stg)
      (pre-wired-transient-set-surge-cap-extra! (:- stg pre-wired-transient-staging) extra))
    (when (pre-wired-split-up-staging? sup)
      (pre-wired-split-set-surge-cap-extra! sup extra)))
  (void))

(def (%driver-surge-bind/unbind (drv : pre-wired-expert-slab-driver))
  (let ((prog (pre-wired-expert-slab-driver-prog drv))
        (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
        (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
        (sup  (pre-wired-expert-slab-driver-split-up drv))
        (sp?  (pre-wired-slab-layer-split-gu? (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) 0) pre-wired-slab-layer))))
    (values
      (lambda (li eid ga ua da)
        (if sp?
          (pre-wired-split-sync-ind-bind-surge-u64! sup prog li eid ga ua da)
          (pre-wired-transient-sync-ind-bind-surge-u64! stg prog li eid ga da)))
      (lambda (li eid)
        (when (fx< (pre-wired-pool-lookup-slot pool li eid) 0)
          (if sp?
            (pre-wired-split-sync-ind-unbind-eid! sup prog li eid)
            (pre-wired-transient-sync-ind-unbind-eid! stg prog li eid)))))))

;; Activate Ontology-Memory reasoning intent (`focal-concepts` + open-world `edges`):
;; evaluates hardware-adaptive `OEH-1` envelope (ZERO hardcoded `4G`!), mounts unzeroed
;; Elastic Surge Slab (`storage_kind = 2`) when calm, proactively hot-loads focal experts
;; via parallel `F_NOCACHE` DMA + 64-bit `e2addr`, and publishes 1-hop `OEH-4` hints.
(def (ontology-intent-activate!
       (bk : ontology-intent-residency-bank)
       (focal-concepts : :list)
       edges:      (edges : :list := '())
       demand-bps: (demand-bps : :fixnum := 7500)) => :fixnum
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lslab (pre-wired-transient-staging-lumi-slab stg))
         (ont   (ontology-intent-residency-bank-ontology bk))
         (lays  (pre-wired-expert-slab-driver-layers drv))
         (nl    (ontology-intent-residency-bank-n-layers bk))
         (E     (ontology-intent-residency-bank-n-experts bk))
         (lay0  (:- (vector-ref lays 0) pre-wired-slab-layer))
         (K     (pre-wired-slab-layer-top-k lay0))
         (sbyte (+ (pre-wired-slab-layer-gu-stride lay0) (pre-wired-slab-layer-up-stride lay0) (pre-wired-slab-layer-dn-stride lay0)))
         (skib  (:- (quotient (+ sbyte 1023) 1024) :fixnum))
         (dmib  (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576) :fixnum))
         (foc-ht (make-hash-table)) (nbrs '()) (retrs '()))
    (for-each (lambda (c) (when (string? c) (hash-put! foc-ht c #t))) focal-concepts)
    (for-each
      (lambda (ed)
        (when (and (list? ed) (fx>= (length ed) 3))
          (let ((src (car ed)) (lbl (cadr ed)) (dst (caddr ed)))
            (let-values (((rl _dir) (context-ontology-resolve-edge-role ont lbl)))
              (let ((pl (%plane-sym->code (context-ontology-role-plane rl))))
                (cond
                  ((eq? rl 'invalidate) (when (string? dst) (set! retrs (cons dst retrs))))
                  ((and (string? src) (string? dst) (hash-key? foc-ht src) (not (hash-key? foc-ht dst)))
                   (set! nbrs (cons (cons dst pl) nbrs)))))))))
      edges)
    (when (pair? retrs) (ontology-intent-retract-or-close! bk retracted-concepts: retrs))
    (set! (ontology-intent-residency-bank-active-focals bk) focal-concepts)
    (set! (ontology-intent-residency-bank-active-neighbors bk) nbrs)
    (set! (ontology-intent-residency-bank-activations bk) (fx+ (ontology-intent-residency-bank-activations bk) 1))
    (let* ((env   (ewm.resolve-live-oeh-adaptive-envelope dmib 450 nl E K skib intent-demand-bps: demand-bps))
           (scap  (ewm.oeh-adaptive-envelope-plan-surge-t1-cap env))
           (loaded 0)
           (preds-vec (make-vector nl '()))
           (nbr-ids   (let lp ((xs nbrs) (a '()))
                        (if (null? xs) (reverse a)
                          (let ((act (ewm.oeh-ontology-residency-action #f (cdar xs) 1 #f #f 0 8192 4096)))
                            (lp (cdr xs) (if (fx= act 4) (cons (caar xs) a) a)))))))
      (set! (ontology-intent-residency-bank-last-envelope bk) env)
      (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
      (let ((sup0 (pre-wired-expert-slab-driver-split-up drv)))
        (if (pre-wired-split-up-staging? sup0)
          (pre-wired-split-reap-pending-lookahead! stg sup0 (pre-wired-expert-slab-driver-prog drv) pool -1)
          (pre-wired-transient-reap-async-lookahead! stg pool -1)))
      (when (lumi-nocache-slab? lslab)
        (let-values (((bfn ufn) (%driver-surge-bind/unbind drv)))
          (let* ((ls       (:- lslab lumi-nocache-slab))
                 (cands-v  (make-vector nl '()))
                 (max-c    0))
            (when (fx> scap 0)
              (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                (let ((cs (%top-concept-experts-for-layer bk pool l focal-concepts scap)))
                  (vector-set! cands-v l cs)
                  (when (fx> (length cs) max-c) (set! max-c (length cs))))))
            ;; Calm-host working-set Surge sizing (`Law SWU-4`): strictly `<= scap` (`OEH-1`),
            ;; NEVER allocates empty Surge when `max-c == 0` or `scap == 0`, and targets
            ;; `50%` working set for active speculative decode with `0-NVMe` T2 backfill.
            (let ((need-cap (ewm.swu-working-set-surge-target
                              scap (pre-wired-pool-state-cap-per-layer pool) E K max-c #t)))
              (cond
                ((fx<= scap 0)
                 (lumi-nocache-slab-unload-surge! ls ufn)
                 (%sync-driver-surge-extra! drv 0))
                ((and (fx> need-cap 0) (lumi-nocache-slab-mount-surge! ls E need-cap ufn))
                 (let ((owner-tag (if (pair? focal-concepts) (car focal-concepts) "intent"))
                       (rle2s     (pre-wired-transient-staging-ring-le2s stg)))
                   (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                     (let* ((lay   (:- (vector-ref lays l) pre-wired-slab-layer))
                            (cands (vector-ref cands-v l))
                            (seid  (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids ls) :vector) l) :s32vector))
                            (rle2-l (and (fx< l (vector-length rle2s)) (:- (vector-ref rle2s l) :s32vector)))
                            (seen  (make-u8vector E 0))
                            (plans '()) (slot-i 0))
                       (for-each
                         (lambda (pr)
                           (let ((eid (:- (car pr) :fixnum)))
                             (when (and (fx< slot-i need-cap)
                                        (fx>= eid 0) (fx< eid E)
                                        (fx= (u8vector-ref seen eid) 0)
                                        (fx= (ewm.oeh-ontology-residency-action #f 0 0 #f #f 0 65536 4096) 3)
                                        (fx< (lumi-nocache-slab-lookup-surge-slot ls l eid) 0))
                               (let ((fs (let flp ((s slot-i))
                                           (cond ((fx>= s need-cap) (fxremainder slot-i need-cap))
                                                 ((fx< (s32vector-ref seid s) 0) s)
                                                 (else (flp (fx+ s 1)))))))
                                 (u8vector-set! seen eid 1)
                                 (set! plans (cons (cons eid fs) plans))
                                 (set! slot-i (fx+ fs 1))))))
                         cands)
                       ;; `0-NVMe` GPU-to-GPU Tier-2 ring backfill for remaining open Surge slots
                       ;; so Turn 2 starts warm immediately without extra SSD reads.
                       (when (and (fx< slot-i need-cap) rle2-l)
                         (let ((lim-e (fxmin E (s32vector-length rle2-l))))
                           (do ((e 0 (fx+ e 1))) ((or (fx>= e lim-e) (fx>= slot-i need-cap)))
                             (when (and (fx>= (s32vector-ref rle2-l e) 0)
                                        (fx= (u8vector-ref seen e) 0)
                                        (fx< (pre-wired-pool-lookup-slot pool l e) 0)
                                        (fx< (lumi-nocache-slab-lookup-surge-slot ls l e) 0))
                               (let ((fs (let flp ((s slot-i))
                                           (cond ((fx>= s need-cap) -1)
                                                 ((fx< (s32vector-ref seid s) 0) s)
                                                 (else (flp (fx+ s 1)))))))
                                 (when (fx>= fs 0)
                                   (u8vector-set! seen e 1)
                                   (set! plans (cons (cons e fs) plans))
                                   (set! slot-i (fx+ fs 1))))))))
                       (when (pair? plans)
                         (set! loaded
                           (fx+ loaded
                                (%load-or-blit-surge-plans!
                                  drv ls l lay (reverse plans) owner-tag ufn bfn))))))
                   (%sync-driver-surge-extra! drv (lumi-nocache-slab-surge-cap ls))
                   (set! (ontology-intent-residency-bank-hot-loaded-exps bk)
                     (fx+ (ontology-intent-residency-bank-hot-loaded-exps bk) loaded)))))))))
      (let ((all-pred-c (append focal-concepts nbr-ids)))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (vector-set! preds-vec l (map car (%top-concept-experts-for-layer bk pool l all-pred-c 6)))))
      (pre-wired-transient-set-ontology-preds! stg preds-vec)
      loaded)))

;; Zero-Zombie Causal Unload & Instant Surge Contraction (`OEH-2` / `OEH-1`):
(def (ontology-intent-retract-or-close!
       (bk : ontology-intent-residency-bank)
       retracted-concepts: (retracted : :list := '())
       close-all?:         (close-all? : :boolean := #f)) => :fixnum
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lslab (pre-wired-transient-staging-lumi-slab stg))
         (unloaded 0))
    (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
    (set! (ontology-intent-residency-bank-retractions bk) (fx+ (ontology-intent-residency-bank-retractions bk) 1))
    (let-values (((_bfn ufn) (%driver-surge-bind/unbind drv)))
      (cond
        (close-all?
         (set! (ontology-intent-residency-bank-active-focals bk) '())
         (set! (ontology-intent-residency-bank-active-neighbors bk) '())
         (pre-wired-transient-set-ontology-preds! stg (make-vector (ontology-intent-residency-bank-n-layers bk) '()))
         (when (lumi-nocache-slab? lslab)
           (set! unloaded (lumi-nocache-slab-unload-surge! (:- lslab lumi-nocache-slab) ufn))
           (%sync-driver-surge-extra! drv 0)))
        ((pair? retracted)
         (let ((rht (make-hash-table)))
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
             (when (fx= (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0)
               (%sync-driver-surge-extra! drv 0)))))))
    (set! (ontology-intent-residency-bank-causal-unloaded bk)
      (fx+ (ontology-intent-residency-bank-causal-unloaded bk) unloaded))
    unloaded))

(def (ontology-intent-has-learned-affinity?
       (bk : ontology-intent-residency-bank) (concepts : :list)) => :boolean
  (let ((ht (ontology-intent-residency-bank-concept-aff-ht bk)))
    (let lp ((cs concepts))
      (if (null? cs)
        #f
        (let ((vecs (and (string? (car cs)) (hash-ref ht (car cs) #f))))
          (if (and (vector? vecs) (fx> (vector-length vecs) 0))
            (let* ((v0 (:- (vector-ref (:- vecs :vector) 0) :s32vector))
                   (n  (s32vector-length v0)))
              (if (let scan ((e 0))
                    (cond ((fx>= e n) #f)
                          ((fx> (s32vector-ref v0 e) 0) #t)
                          (else (scan (fx+ e 1)))))
                #t
                (lp (cdr cs))))
            (lp (cdr cs))))))))

(def (ontology-intent-set-focals!
       (bk : ontology-intent-residency-bank) (focal-concepts : :list)) => :void
  (set! (ontology-intent-residency-bank-active-focals bk) focal-concepts)
  (void))

;; Gentle turn-boundary recency decay (`3/4`) so newly routed Think/Answer experts
;; cleanly outrank stale earlier-turn occupants under `1.25x` hysteresis without
;; discarding persistent core concept experts.
(def (ontology-intent-decay-concept-affinity!
       (bk : ontology-intent-residency-bank) (concepts : :list)) => :void
  (let ((ht (ontology-intent-residency-bank-concept-aff-ht bk))
        (nl (ontology-intent-residency-bank-n-layers bk))
        (E  (ontology-intent-residency-bank-n-experts bk)))
    (for-each
      (lambda (cid)
        (let ((vecs (and (string? cid) (hash-ref ht cid #f))))
          (when (vector? vecs)
            (do ((l 0 (fx+ l 1))) ((fx>= l nl))
              (let ((scv (:- (vector-ref (:- vecs :vector) l) :s32vector)))
                (do ((e 0 (fx+ e 1))) ((fx>= e E))
                  (let ((v (s32vector-ref scv e)))
                    (when (fx> v 0)
                      (s32vector-set! scv e (fxquotient (fx* v 3) 4))))))))))
      concepts))
  (void))

;; Incrementally load newly-learned high-affinity experts into open Surge slots OR
;; perform bounded hysteresis in-place cold-Surge replacement (`Law SRM-3`, `0 B`
;; extra allocation) using `0-NVMe` Tier-2 -> Surge GPU blits (`Law SRM-4`) whenever
;; candidates are already resident in Tier-2 ring!
(def (ontology-intent-refresh-surge!
       (bk : ontology-intent-residency-bank) (focal-concepts : :list)) => :fixnum
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lslab (pre-wired-transient-staging-lumi-slab stg))
         (tel   (host-os-detailed-memory-telemetry))
         (prs   (host-memory-telemetry-kernel-pressure-level tel))
         (swp   (host-memory-telemetry-swapout-pages-per-s tel)))
    (set! (ontology-intent-residency-bank-active-focals bk) focal-concepts)
    (if (or (fx> prs 0) (fx> swp 0)
            (not (and (lumi-nocache-slab? lslab)
                      (fx> (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0))))
      0
      (let* ((ls     (:- lslab lumi-nocache-slab))
             (cur-c  (lumi-nocache-slab-surge-cap ls))
             (lays   (pre-wired-expert-slab-driver-layers drv))
             (nl     (ontology-intent-residency-bank-n-layers bk))
             (owner  (if (pair? focal-concepts) (car focal-concepts) "intent"))
             (hyst   25)
             (sup0   (pre-wired-expert-slab-driver-split-up drv))
             (preds-v (make-vector nl '()))
             (loaded 0))
        (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
        (if (pre-wired-split-up-staging? sup0)
          (pre-wired-split-reap-pending-lookahead! stg sup0 (pre-wired-expert-slab-driver-prog drv) pool -1)
          (pre-wired-transient-reap-async-lookahead! stg pool -1))
        (let-values (((bfn ufn) (%driver-surge-bind/unbind drv)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (let* ((lay     (:- (vector-ref lays l) pre-wired-slab-layer))
                   (seid    (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids ls) :vector) l) :s32vector))
                   (acc     (%layer-concept-affinity-vec bk l focal-concepts))
                   (cands   (%top-concept-experts-for-layer bk pool l focal-concepts (fx+ cur-c 8)))
                   (pinned  (make-u8vector cur-c 0))
                   (plans   '())
                   (rep-cnt 0))
              (for-each
                (lambda (pr)
                  (let ((eid   (:- (car pr) :fixnum))
                        (c-aff (:- (cdr pr) :fixnum)))
                    (when (fx< (lumi-nocache-slab-lookup-surge-slot ls l eid) 0)
                      ;; Prefer empty Surge slot first; otherwise bounded hysteresis in-place replacement.
                      (let ((free-s (let flp ((s 0))
                                      (cond ((fx>= s cur-c) -1)
                                            ((and (fx= (u8vector-ref pinned s) 0)
                                                  (fx< (s32vector-ref seid s) 0))
                                             s)
                                            (else (flp (fx+ s 1)))))))
                        (if (fx>= free-s 0)
                          (begin
                            (u8vector-set! pinned free-s 1)
                            (set! plans (cons (cons eid free-s) plans)))
                          (let-values (((vic-s vic-aff)
                                        (let vlp ((s 0) (bs -1) (ba 2000000000))
                                          (if (fx>= s cur-c)
                                            (values bs ba)
                                            (let ((oe (s32vector-ref seid s)))
                                              (if (and (fx= (u8vector-ref pinned s) 0) (fx>= oe 0))
                                                (let ((va (s32vector-ref acc oe)))
                                                  (if (fx< va ba)
                                                    (vlp (fx+ s 1) s va)
                                                    (vlp (fx+ s 1) bs ba)))
                                                (vlp (fx+ s 1) bs ba)))))))
                            (when (and (fx>= vic-s 0)
                                       (ewm.srm-surge-replace-admissible?
                                         #f #f #f prs swp rep-cnt cur-c c-aff vic-aff hyst))
                              (u8vector-set! pinned vic-s 1)
                              (set! plans (cons (cons eid vic-s) plans))
                              (set! rep-cnt (fx+ rep-cnt 1)))))))))
                cands)
              (when (pair? plans)
                (set! loaded
                  (fx+ loaded
                       (%load-or-blit-surge-plans!
                         drv ls l lay (reverse plans) owner ufn bfn))))
              (vector-set! preds-v l
                (let plp ((xs cands) (k 0) (out '()))
                  (if (or (null? xs) (fx>= k 6)) (reverse out)
                    (plp (cdr xs) (fx+ k 1) (cons (car (car xs)) out))))))))
        (pre-wired-transient-set-ontology-preds! stg preds-v)
        (set! (ontology-intent-residency-bank-hot-loaded-exps bk)
          (fx+ (ontology-intent-residency-bank-hot-loaded-exps bk) loaded))
        loaded))))

;; Mid-turn Zero-NVMe Tier-2 -> Surge Online Blit Promotion (`Law SWU-3`):
;; invoked strictly between GPU CBs on a quiesced miss layer (`li`) to blit
;; newly staged Tier-2 ring experts straight into open or cold Surge slots (`~5 us`,
;; `0` NVMe reads, `0 B` extra RAM) so subsequent waves in the same turn stay `1-CB`!
(def (ontology-intent-midturn-blit-layer!
       (bk : ontology-intent-residency-bank) (li : :fixnum) (B : :fixnum)) => :fixnum
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (lslab (pre-wired-transient-staging-lumi-slab stg))
         (nl    (ontology-intent-residency-bank-n-layers bk))
         (E     (ontology-intent-residency-bank-n-experts bk)))
    (if (or (fx< li 0) (fx>= li nl) (fx< B 1) (fx> B 8)
            (not (lumi-nocache-slab? lslab)))
      0
      (let* ((ls   (:- lslab lumi-nocache-slab))
             (scap (lumi-nocache-slab-surge-cap ls)))
        (if (or (lumi-nocache-slab-closed? ls) (fx<= scap 0))
          0
          (let* ((tel     (host-os-detailed-memory-telemetry))
                 (prs     (host-memory-telemetry-kernel-pressure-level tel))
                 (swp     (host-memory-telemetry-swapout-pages-per-s tel))
                 (cur-ep  (pre-wired-expert-slab-driver-wave-epoch drv))
                 (comp-ep (pre-wired-pool-state-completed-epoch pool))
                 (sc      (pre-wired-transient-staging-stage-cap stg))
                 (rle2s   (pre-wired-transient-staging-ring-le2s stg))
                 (rle2-l  (and (fx< li (vector-length rle2s)) (:- (vector-ref rle2s li) :s32vector)))
                 (rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
                 (reid    (pre-wired-transient-staging-ring-slot-eid stg))
                 (rep     (pre-wired-transient-staging-ring-slot-gpu-ep stg))
                 (rinf    (pre-wired-transient-staging-ring-slot-inflight stg)))
            (when (not (fx= cur-ep (ontology-intent-residency-bank-midturn-wave-ep bk)))
              (set! (ontology-intent-residency-bank-midturn-wave-ep bk) cur-ep)
              (set! (ontology-intent-residency-bank-midturn-wave-cnt bk) 0))
            (if (or (fx> prs 0) (fx> swp 0) (not rle2-l))
              0
              (let* ((sup     (pre-wired-expert-slab-driver-split-up drv))
                     (lays    (pre-wired-expert-slab-driver-layers drv))
                     (lay     (:- (vector-ref lays li) pre-wired-slab-layer))
                     (sp?     (pre-wired-slab-layer-split-gu? lay))
                     (t2-gu   (pre-wired-transient-staging-stage-gu-buf stg))
                     (t2-dn   (pre-wired-transient-staging-stage-dn-buf stg))
                     (t2-up   (if (and sp? (pre-wired-split-up-staging? sup))
                                (pre-wired-split-up-staging-stage-up-buf (:- sup pre-wired-split-up-staging))
                                -1))
                     (t2-gs   (pre-wired-transient-staging-gu-stride stg))
                     (t2-ds   (pre-wired-transient-staging-dn-stride stg))
                     (t2-us   (if (and sp? (pre-wired-split-up-staging? sup))
                                (pre-wired-split-up-staging-up-stride (:- sup pre-wired-split-up-staging))
                                0))
                     (focals  (ontology-intent-residency-bank-active-focals bk))
                     (owner   (if (pair? focals) (car focals) "intent"))
                     (acc     (%layer-concept-affinity-vec bk li focals))
                     (seid    (:- (vector-ref (:- (lumi-nocache-slab-surge-slot-eids ls) :vector) li) :s32vector))
                     (lim-e   (fxmin E (s32vector-length rle2-l)))
                     (max-wb  4)
                     (hyst    25)
                     (blitted 0))
                (let-values (((bfn ufn) (%driver-surge-bind/unbind drv)))
                  (do ((e 0 (fx+ e 1))) ((or (fx>= e lim-e) (fx>= (ontology-intent-residency-bank-midturn-wave-cnt bk) max-wb)))
                    (let ((t2s (s32vector-ref rle2-l e)))
                      (when (and (fx>= t2s 0) (fx< t2s sc)
                                 (fx= (s32vector-ref rlayer t2s) li)
                                 (fx= (s32vector-ref reid t2s) e)
                                 (or (not sp?) (fx>= t2-up 0)))
                        (let* ((in-t1?  (fx>= (pre-wired-pool-lookup-slot pool li e) 0))
                               (in-sg?  (fx>= (lumi-nocache-slab-lookup-surge-slot ls li e) 0))
                               (sg-live (lumi-nocache-slab-surge-live-at ls li))
                               (ca      (fxmax 1 (s32vector-ref acc e))))
                          (let-values (((vic-s vic-aff)
                                        (if (fx< sg-live scap)
                                          (values (let flp ((s 0))
                                                    (cond ((fx>= s scap) -1)
                                                          ((fx< (s32vector-ref seid s) 0) s)
                                                          (else (flp (fx+ s 1)))))
                                                  0)
                                          (let vlp ((s 0) (bs -1) (ba 2000000000))
                                            (if (fx>= s scap)
                                              (values bs ba)
                                              (let ((oe (s32vector-ref seid s)))
                                                (if (fx>= oe 0)
                                                  (let ((va (s32vector-ref acc oe)))
                                                    (if (fx< va ba) (vlp (fx+ s 1) s va) (vlp (fx+ s 1) bs ba)))
                                                  (vlp (fx+ s 1) bs ba))))))))
                            (let ((act (ewm.swu-midturn-t2-blit-action
                                         (lumi-nocache-slab-closed? ls) #f in-t1? in-sg?
                                         (not (fx= (u8vector-ref rinf t2s) 0))
                                         B prs swp scap sg-live t2s sc
                                         (s32vector-ref rep t2s) comp-ep
                                         (ontology-intent-residency-bank-midturn-wave-cnt bk) max-wb
                                         ca vic-aff hyst)))
                              (when (and (fx> act 0) (fx>= vic-s 0) (fx< vic-s scap)
                                         (lumi-nocache-slab-blit-t2-to-surge!
                                           ls li e vic-s owner
                                           t2-gu t2-up t2-dn t2s t2-gs t2-us t2-ds ufn bfn))
                                (set! blitted (fx+ blitted 1))
                                (set! (ontology-intent-residency-bank-midturn-wave-cnt bk)
                                  (fx+ (ontology-intent-residency-bank-midturn-wave-cnt bk) 1))
                                (set! (ontology-intent-residency-bank-midturn-blits bk)
                                  (fx+ (ontology-intent-residency-bank-midturn-blits bk) 1))))))))))
                blitted))))))))

(def (ontology-intent-contract-on-pressure! (bk : ontology-intent-residency-bank)) => :boolean
  (let* ((tel (host-os-detailed-memory-telemetry))
         (prs (host-memory-telemetry-kernel-pressure-level tel))
         (swp (host-memory-telemetry-swapout-pages-per-s tel)))
    (if (or (fx> prs 0) (fx> swp 0))
      (begin
        (set! (ontology-intent-residency-bank-pressure-drops bk) (fx+ (ontology-intent-residency-bank-pressure-drops bk) 1))
        (ontology-intent-retract-or-close! bk close-all?: #t)
        #t)
      #f)))

(def (ontology-intent-loader-stats (bk : :t)) => :list
  (if (not (ontology-intent-residency-bank? bk))
    '()
    (let* ((b (:- bk ontology-intent-residency-bank)) (env (ontology-intent-residency-bank-last-envelope b)))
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
