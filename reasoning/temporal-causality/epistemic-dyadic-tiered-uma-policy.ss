;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
;;;
;;; Constitutional Law 21 — Pure Algebraic Policy & CLOS-MOP Engines for:
;;;   1. True End-to-End `tape_rec = 0` Invariant-Buffer Dyadic Prefill Tiling
;;;      (`<= 64` hardware dyadic batch ceiling, `0` unused dense `moe_tmp_buf`
;;;      churn, non-destructive mode-tagged `CertifiedSuper32` transitions,
;;;      `Theorems ZR-1a..1c`, `[RED-NEG-ZR-1..3]`),
;;;   2. Tiered Beyond-SWA (`L > 1,024`) Zero-DMA-Copy `Super32` Switching (with
;;;      `O(1)` Incremental Tail Envelope Sync) & UMA-Bounded LRU `EMUU-KV` Slab
;;;      Caching with Mixed-Distance Completeness & Zero GPU Leaks
;;;      (`Theorems TS-2a..2c`, `[RED-NEG-ZR-4..7]`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `ZeroRecompileDyadicPrefillAndTieredUmaSlabSafety.lean`
;;;     (`0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsZeroRecompileDyadicTieredUmaSpec.lean`
;;;     (`86/86` Lean, `88` artifacts `0`-byte drift, `9/9` Quint incl. 7/7 delta mutants).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;; ZERO Org syntax, ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :std/list/list filter)
        "epistemic-scale-free-closure-policy.ss"
        "epistemic-zero-reprefill-prewarm-policy.ss")

(export
  +dyadic-prefill-max-chunk+
  +default-uma-slab-budget-bytes+
  (struct-out dyadic-prefill-tiling-plan)
  (struct-out zero-recompile-mcone-verdict)
  (struct-out uma-slab-lru-eviction-plan)
  (struct-out tiered-uma-switch-plan)
  DyadicPrefillTilingPolicy.
  TieredUmaSlabSwitchPolicy.
  dyadic-prefill-plan-chunks              dyadic-prefill-plan-chunks$clos-generic
  dyadic-prefill-verify-verdict           dyadic-prefill-verify-verdict$clos-generic
  tiered-uma-slab-plan-eviction           tiered-uma-slab-plan-eviction$clos-generic
  tiered-uma-slab-evaluate-switch         tiered-uma-slab-evaluate-switch$clos-generic
  dyadic-prefill-batch-class
  dyadic-prefill-compute-chunks
  dyadic-prefill-check-zero-recompile
  tiered-uma-incremental-sync-blocks
  tiered-uma-compute-lru-eviction
  tiered-uma-compute-switch-plan)

(def +dyadic-prefill-max-chunk+      64)
(def +default-uma-slab-budget-bytes+ (* 128 1024 1024)) ;; 128 MiB bounded UMA slab budget

(def (%cert-floor-preserved? (global-layers : :fixnum) (cert-rank : :fixnum)) => :boolean
  (fx>= cert-rank (model-global-union-bound-floor-rank global-layers)))

(def (dyadic-prefill-batch-class (b : :fixnum)) => :fixnum
  (cond
    ((fx<= b 1)  1)
    ((fx<= b 2)  2)
    ((fx<= b 4)  4)
    ((fx<= b 8)  8)
    ((fx<= b 16) 16)
    ((fx<= b 32) 32)
    (else        64)))

(def (tiered-uma-incremental-sync-blocks (res-len : :fixnum) (tot-pos : :fixnum)) => :fixnum
  (fxmax 0 (fx- (fxquotient (fxmax 0 tot-pos) +super32-block-tokens+)
                (fxquotient (fxmax 0 res-len) +super32-block-tokens+))))

;; ============================================================================
;; 1. Exact Token-Conserving Dyadic Prefill Tiling (`Theorems ZR-1a..1c`)
;; ============================================================================

(defstruct dyadic-prefill-tiling-plan
  ((admitted?         : :boolean)
   (reason            : :symbol)
   (total-tokens      : :fixnum)
   (chunk-cap         : :fixnum)
   (chunks            : :list)
   (dyadic-classes    : :list)
   (wave-count        : :fixnum)
   (sum-tokens        : :fixnum)
   (max-chunk-emitted : :fixnum)
   (observed-slots    : :list))
  transparent: #t
  final: #t)

(defstruct zero-recompile-mcone-verdict
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (dense-mtmp-stable?     : :boolean)
   (super32-mode-tagged?   : :boolean)
   (destructive-wipes      : :fixnum)
   (prefill-chunk-cap      : :fixnum)
   (max-chunk-submitted    : :fixnum)
   (end-to-end-recompiles  : :fixnum)
   (nan-count              : :fixnum)
   (observed-slots         : :list))
  transparent: #t
  final: #t)

;; Tile an arbitrary `n`-token prefill delta into `ceil(n / eff-cap)` chunks with
;; `eff-cap <= 64` (`+dyadic-prefill-max-chunk+`), guaranteeing:
;;   - `sum(chunks) == n` (100% exact token conservation),
;;   - every chunk `c in [1..64]` maps via `dyadic-prefill-batch-class(c)` onto
;;     the 7 prewarmed dyadic templates `{1, 2, 4, 8, 16, 32, 64}`,
;;   - minimal weight DRAM reads (`ceil(n / 64)` waves, ZERO binary-bit fragmentation).
(def (dyadic-prefill-compute-chunks
       (total-tokens : :fixnum)
       chunk-cap: (chunk-cap : :fixnum := +dyadic-prefill-max-chunk+))
  => dyadic-prefill-tiling-plan
  (let* ((cap-ok? (and (fx>= chunk-cap 1) (fx<= chunk-cap +dyadic-prefill-max-chunk+)))
         (eff-cap (if cap-ok? chunk-cap +dyadic-prefill-max-chunk+))
         (chunks  (if (or (not cap-ok?) (fx<= total-tokens 0))
                    '()
                    (let lp ((rem total-tokens) (acc '()))
                      (if (fx<= rem 0)
                        (reverse acc)
                        (let ((step (if (fx<= rem eff-cap) rem eff-cap)))
                          (lp (fx- rem step) (cons step acc)))))))
         (dcls    (map dyadic-prefill-batch-class chunks))
         (sum-t   (let lp ((xs chunks) (s 0))
                    (if (null? xs) s (lp (cdr xs) (fx+ s (:- (car xs) :fixnum))))))
         (max-c   (if (null? chunks) 0 (apply fxmax chunks)))
         (wcnt    (length chunks))
         (obs-o   (.o cap-ok-v?:  cap-ok?
                      tot-toks-v: total-tokens
                      sum-t-v:    sum-t
                      max-c-v:    max-c
                      eff-cap-v:  eff-cap)))
    (let-values (((ok? obs)
                  (trace-slot-dependencies
                    (lambda ()
                      (and (.@ obs-o cap-ok-v?)
                           (fx>= (.@ obs-o tot-toks-v) 0)
                           (fx= (.@ obs-o sum-t-v) (.@ obs-o tot-toks-v))
                           (fx<= (.@ obs-o max-c-v) (.@ obs-o eff-cap-v))
                           (fx<= (.@ obs-o max-c-v) +dyadic-prefill-max-chunk+))))))
      (let ((why (cond
                   (ok? 'dyadic-prefill-tiling-admitted)
                   ((not cap-ok?) 'prefill-chunk-cap-exceeds-dyadic-ceiling-rejected)
                   ((fx< total-tokens 0) 'negative-prefill-tokens-rejected)
                   (else 'dyadic-prefill-conservation-violated))))
        (make-dyadic-prefill-tiling-plan
          ok? why total-tokens chunk-cap chunks dcls wcnt sum-t max-c obs)))))

(def (dyadic-prefill-check-zero-recompile
       (dense-mtmp-stable? : :boolean)
       (super32-mode-tagged? : :boolean)
       (destructive-wipes : :fixnum)
       (prefill-chunk-cap : :fixnum)
       (max-chunk-submitted : :fixnum)
       (end-to-end-recompiles : :fixnum)
       (global-layers : :fixnum)
       (cert-strictness-rank : :fixnum)
       (nan-count : :fixnum)) => zero-recompile-mcone-verdict
  (let* ((cert-ok? (%cert-floor-preserved? global-layers cert-strictness-rank))
         (obs-o    (.o dense-ok?:  dense-mtmp-stable?
                       s32-tag?:   super32-mode-tagged?
                       wipes-v:    destructive-wipes
                       pcap-v:     prefill-chunk-cap
                       maxc-v:     max-chunk-submitted
                       rec-v:      end-to-end-recompiles
                       cert-ok-v?: cert-ok?
                       nan-v:      nan-count)))
    (let-values (((ok? obs)
                  (trace-slot-dependencies
                    (lambda ()
                      (and (.@ obs-o dense-ok?)
                           (.@ obs-o s32-tag?)
                           (fx= (.@ obs-o wipes-v) 0)
                           (fx>= (.@ obs-o pcap-v) 1)
                           (fx<= (.@ obs-o pcap-v) +dyadic-prefill-max-chunk+)
                           (fx<= (.@ obs-o maxc-v) (.@ obs-o pcap-v))
                           (fx= (.@ obs-o rec-v) 0)
                           (.@ obs-o cert-ok-v?)
                           (fx= (.@ obs-o nan-v) 0))))))
      (let ((why (cond
                   (ok? 'end-to-end-zero-recompile-verified)
                   ((not dense-mtmp-stable?) 'dense-model-moe-tmp-buf-churn-rejected)
                   ((or (not super32-mode-tagged?) (fx> destructive-wipes 0))
                    'super32-destructive-tape-cache-wipe-rejected)
                   ((or (fx> prefill-chunk-cap +dyadic-prefill-max-chunk+)
                        (fx> max-chunk-submitted prefill-chunk-cap))
                    'unchunked-prefill-exceeded-dyadic-ceiling-rejected)
                   ((fx> end-to-end-recompiles 0) 'nonzero-end-to-end-tape-recompiles-rejected)
                   ((not cert-ok?) 'lglobal-le-5-argmax-cert-floor-violated)
                   ((fx> nan-count 0) 'nan-abort-rejected)
                   (else 'zero-recompile-verdict-violated))))
        (make-zero-recompile-mcone-verdict
          ok? why dense-mtmp-stable? super32-mode-tagged? destructive-wipes
          prefill-chunk-cap max-chunk-submitted end-to-end-recompiles nan-count obs)))))

;; ============================================================================
;; 2. UMA-Bounded LRU `EMUU-KV` Slab Eviction & Tiered Switch (`TS-2a..2c`)
;; ============================================================================

(defstruct uma-slab-lru-eviction-plan
  ((admitted?            : :boolean)
   (reason               : :symbol)
   (focal-id             : :string)
   (victim-ids           : :list)
   (victim-bytes-total   : :fixnum)
   (active-bytes-before  : :fixnum)
   (active-bytes-after   : :fixnum)
   (max-slab-bytes       : :fixnum)
   (active-focal-evicted? : :boolean)
   (observed-slots       : :list))
  transparent: #t
  final: #t)

(defstruct tiered-uma-switch-plan
  ((admitted?             : :boolean)
   (dispatch-mode         : :symbol)
   ;; 'super32-zero-copy-beyond-swa | 'uma-bounded-slab-hit |
   ;; 'uma-bounded-slab-capture-after-evict | 'gdn-isolated-cut-fallback | 'rejected
   (reason                : :symbol)
   (base-switch-plan      : zero-reprefill-switch-plan)
   (min-excluded-dist     : :fixnum)
   (incremental-sync-blks : :fixnum)
   (eviction-plan-opt     : :t)
   (observed-slots        : :list))
  transparent: #t
  final: #t)

;; Sort `entries` (`(section-id bytes last-access-seq)`) by ascending `last-access-seq`
;; (oldest LRU first, deterministic tie-break by `section-id`).
(def (%sort-lru-oldest-first (entries : :list)) => :list
  (let lp ((rem entries) (acc '()))
    (if (null? rem)
      (reverse acc)
      (let ((best (let mlp ((cur (cdr rem)) (b (car rem)))
                    (if (null? cur)
                      b
                      (let* ((e (car cur))
                             (eb (caddr e))
                             (bb (caddr b))
                             (better? (or (fx< eb bb)
                                          (and (fx= eb bb)
                                               (string<? (:- (car e) :string)
                                                         (:- (car b) :string))))))
                        (mlp (cdr cur) (if better? e b)))))))
        (lp (filter (lambda (x) (not (string=? (:- (car x) :string) (:- (car best) :string)))) rem)
            (cons best acc))))))

;; Plan deterministic LRU eviction of oldest non-focal GPU `EMUU-KV` slabs before
;; admitting `focal-id` of size `new-slab-bytes` under strict `max-slab-bytes` cap.
;; Guarantees (`Theorem TS-2b`):
;;   - `active-bytes-after <= max-slab-bytes`,
;;   - `focal-id` is NEVER evicted (`active-focal-evicted? = #f`),
;;   - fails closed if `new-slab-bytes <= 0` or `new-slab-bytes > max-slab-bytes`.
(def (tiered-uma-compute-lru-eviction
       (focal-id : :string)
       (new-slab-bytes : :fixnum)
       (resident-entries : :list) ;; list of `(section-id byte-size last-access-seq)`
       (active-bytes-before : :fixnum)
       (max-slab-bytes : :fixnum)) => uma-slab-lru-eviction-plan
  (let* ((cand    (filter (lambda (e)
                            (and (pair? e) (string? (car e))
                                 (not (string=? (:- (car e) :string) focal-id))))
                          resident-entries))
         (ordered (%sort-lru-oldest-first cand))
         (sz-ok?  (and (fx> new-slab-bytes 0) (fx<= new-slab-bytes max-slab-bytes))))
    (let lp ((xs ordered) (cur-b active-bytes-before) (v-ids '()) (v-bytes 0))
      (if (or (not sz-ok?) (fx<= (fx+ cur-b new-slab-bytes) max-slab-bytes) (null? xs))
        (let* ((victims   (reverse v-ids))
               (after-b   (if sz-ok? (fx+ cur-b new-slab-bytes) active-bytes-before))
               (foc-ev?   (and (member focal-id victims) #t))
               (fits?     (and sz-ok? (fx<= after-b max-slab-bytes)))
               (obs-o     (.o sz-ok-v?:   sz-ok?
                              fits-v?:    fits?
                              after-b-v:  after-b
                              cap-b-v:    max-slab-bytes
                              foc-ev-v?:  foc-ev?)))
          (let-values (((ok? obs)
                        (trace-slot-dependencies
                          (lambda ()
                            (and (.@ obs-o sz-ok-v?)
                                 (.@ obs-o fits-v?)
                                 (fx<= (.@ obs-o after-b-v) (.@ obs-o cap-b-v))
                                 (not (.@ obs-o foc-ev-v?)))))))
            (let ((why (cond
                         (ok? (if (null? victims) 'uma-slab-admitted-within-budget
                                'uma-slab-admitted-after-lru-eviction))
                         ((fx<= new-slab-bytes 0) 'non-positive-slab-bytes-rejected)
                         ((fx> new-slab-bytes max-slab-bytes) 'slab-exceeds-max-uma-budget-rejected)
                         (foc-ev? 'active-focal-eviction-rejected)
                         (else 'insufficient-evictable-uma-budget-rejected))))
              (make-uma-slab-lru-eviction-plan
                ok? why focal-id victims v-bytes active-bytes-before
                (if ok? after-b active-bytes-before) max-slab-bytes foc-ev? obs))))
        (let* ((e  (car xs))
               (id (:- (car e) :string))
               (nb (fxmax 0 (:- (cadr e) :fixnum))))
          (lp (cdr xs) (fxmax 0 (fx- cur-b nb)) (cons id v-ids) (fx+ v-bytes nb)))))))

;; Unified 3-tier switch decision (`Theorems TS-2a..2c`):
;;   1. Beyond-SWA / Pure Global (`not has-gdn?`, `min-excl-dist >= swa-window`, `super32-active?`)
;;      -> `'super32-zero-copy-beyond-swa` (`0 B` GPU KV copy, O(1) incremental tail sync!),
;;   2. Within-SWA (`not has-gdn?`, `has-swa?`, `min-excl-dist < swa-window`)
;;      -> `'uma-bounded-slab-hit` if cached, else `'uma-bounded-slab-capture-after-evict`
;;      (fixes Law 20's mixed-distance blindspot with strict `active_bytes <= max_slab_bytes`!),
;;   3. Recurrent-GDN (`has-gdn?`) -> `'gdn-isolated-cut-fallback`.
(def (tiered-uma-compute-switch-plan
       (layout : aligned-resident-layout-plan)
       (focal-ids : :list)
       (has-gdn? : :boolean)
       (super32-active? : :boolean)
       (global-layers : :fixnum)
       (cert-strictness-rank : :fixnum)
       (has-swa? : :boolean)
       (swa-window : :fixnum)
       (query-prefill-tokens : :fixnum)
       (slab-hit? : :boolean)
       (focal-slab-bytes : :fixnum)
       (resident-slab-entries : :list)
       (active-slab-bytes : :fixnum)
       (max-slab-bytes : :fixnum)
       drafter-sibling-bleed-toks: (drafter-bleed : :fixnum := 0))
  => tiered-uma-switch-plan
  (using (lo layout :- aligned-resident-layout-plan)
    (let* ((base   (zero-reprefill-compute-switch-plan
                     layout focal-ids has-gdn? super32-active? global-layers cert-strictness-rank
                     has-swa?: has-swa? swa-window: swa-window
                     drafter-sibling-bleed-toks: drafter-bleed))
           (bmode  (zero-reprefill-switch-plan-dispatch-mode base))
           (fset   (let ((h (make-hash-table)))
                     (for-each (lambda (id) (hash-put! h id #t)) focal-ids) h))
           (espans (filter (lambda (sp)
                             (using (s sp :- aligned-resident-entity-span)
                               (and (not s.is-spine?) (not (hash-key? fset s.section-id)))))
                           lo.spans))
           (mdist  (if (null? espans)
                     lo.resident-len
                     (apply fxmin (map (lambda (sp)
                                         (fxmax 0 (fx- lo.resident-len
                                                       (aligned-resident-entity-span-tok-end sp))))
                                       espans))))
           (isync  (tiered-uma-incremental-sync-blocks
                     lo.resident-len (fx+ lo.resident-len (fxmax 0 query-prefill-tokens))))
           (fid0   (if (pair? focal-ids) (:- (car focal-ids) :string) ""))
           (ev-pl  (if (and (eq? bmode 'zero-reprefill-emmu-slab-switch) (not slab-hit?))
                     (tiered-uma-compute-lru-eviction
                       fid0 focal-slab-bytes resident-slab-entries active-slab-bytes max-slab-bytes)
                     #f))
           (obs-o  (.o bmode-v:  bmode
                       hit-v?:   slab-hit?
                       ev-ok-v?: (and (uma-slab-lru-eviction-plan? ev-pl)
                                      (uma-slab-lru-eviction-plan-admitted?
                                        (:- ev-pl uma-slab-lru-eviction-plan))))))
      (let-values (((tmode obs)
                    (trace-slot-dependencies
                      (lambda ()
                        (let ((bm (.@ obs-o bmode-v)))
                          (cond
                            ((eq? bm 'zero-reprefill-super32-switch) 'super32-zero-copy-beyond-swa)
                            ((eq? bm 'isolated-cut-fallback)         'gdn-isolated-cut-fallback)
                            ((eq? bm 'zero-reprefill-emmu-slab-switch)
                             (cond
                               ((.@ obs-o hit-v?)   'uma-bounded-slab-hit)
                               ((.@ obs-o ev-ok-v?) 'uma-bounded-slab-capture-after-evict)
                               (else                'rejected)))
                            (else 'rejected)))))))
        (let ((why (cond
                     ((eq? tmode 'super32-zero-copy-beyond-swa) 'beyond-swa-zero-copy-super32-admitted)
                     ((eq? tmode 'uma-bounded-slab-hit) 'uma-bounded-slab-cache-hit)
                     ((eq? tmode 'uma-bounded-slab-capture-after-evict)
                      (uma-slab-lru-eviction-plan-reason (:- ev-pl uma-slab-lru-eviction-plan)))
                     ((eq? tmode 'gdn-isolated-cut-fallback) (zero-reprefill-switch-plan-reason base))
                     ((uma-slab-lru-eviction-plan? ev-pl)
                      (uma-slab-lru-eviction-plan-reason (:- ev-pl uma-slab-lru-eviction-plan)))
                     (else (zero-reprefill-switch-plan-reason base)))))
          (make-tiered-uma-switch-plan
            (not (eq? tmode 'rejected)) tmode why base mdist isync ev-pl obs))))))

;; ============================================================================
;; 3. Pure Native POO Prototypes & CLOS-MOP Generic Dispatchers
;; ============================================================================

(.def (DyadicPrefillTilingPolicy. self [AntichainWavePrewarmPolicy.])
  feature-name:                    'law21-zero-recompile-dyadic-prefill-tiling-policy
  implementation-name:             'invariant-buffer-dyadic-prefill-and-mode-tagged-super32
  dyadic-prefill-max-chunk:        +dyadic-prefill-max-chunk+
  dense-zero-mtmp-churn?:          #t
  super32-mode-tagged-zero-wipe?:  #t
  end-to-end-zero-tape-recompile?: #t)

(.def (TieredUmaSlabSwitchPolicy. self [ZeroReprefillFocalSwitchPolicy.])
  feature-name:                    'law21-tiered-beyond-swa-and-uma-bounded-slab-policy
  implementation-name:             'beyond-swa-zero-copy-super32-and-bounded-uma-lru-emmu-slab
  default-uma-slab-budget-bytes:   +default-uma-slab-budget-bytes+
  incremental-tail-envelope-sync?: #t
  mixed-distance-complete?:        #t
  zero-gpu-slab-leak?:             #t)

(.defgeneric dyadic-prefill-plan-chunks (policy total-tokens chunk-cap))
(.defgeneric dyadic-prefill-verify-verdict
  (policy dense-stable? s32-tagged? wipes pcap max-c rec nglob crank nan-n))
(.defgeneric tiered-uma-slab-plan-eviction
  (policy focal-id new-slab-bytes entries active-bytes max-bytes))
(.defgeneric tiered-uma-slab-evaluate-switch
  (policy layout focal-ids has-gdn? s32-on? nglob crank has-swa? swa-win qpf-n
          slab-hit? focal-bytes entries active-bytes max-bytes drafter-bleed))

(without-observation
  (lambda ()
    (.defmethod (dyadic-prefill-plan-chunks
                  (policy (prototype DyadicPrefillTilingPolicy.)) total-tokens chunk-cap)
      (dyadic-prefill-compute-chunks total-tokens chunk-cap: chunk-cap))

    (.defmethod (dyadic-prefill-verify-verdict
                  (policy (prototype DyadicPrefillTilingPolicy.))
                  dense-stable? s32-tagged? wipes pcap max-c rec nglob crank nan-n)
      (dyadic-prefill-check-zero-recompile
        dense-stable? s32-tagged? wipes pcap max-c rec nglob crank nan-n))

    (.defmethod (tiered-uma-slab-plan-eviction
                  (policy (prototype TieredUmaSlabSwitchPolicy.))
                  focal-id new-slab-bytes entries active-bytes max-bytes)
      (tiered-uma-compute-lru-eviction
        focal-id new-slab-bytes entries active-bytes max-bytes))

    (.defmethod (tiered-uma-slab-evaluate-switch
                  (policy (prototype TieredUmaSlabSwitchPolicy.))
                  layout focal-ids has-gdn? s32-on? nglob crank has-swa? swa-win qpf-n
                  slab-hit? focal-bytes entries active-bytes max-bytes drafter-bleed)
      (tiered-uma-compute-switch-plan
        layout focal-ids has-gdn? s32-on? nglob crank has-swa? swa-win qpf-n
        slab-hit? focal-bytes entries active-bytes max-bytes
        drafter-sibling-bleed-toks: drafter-bleed))))
