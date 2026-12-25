;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-11a..11e`: POO Base-Profile Expert
;;; Core Warm Pre-Binder, Live `:gerbil-ascent` Stratified Datalog Eviction
;;; Arbiter, Cold-Start ISO GQL Semantic Neighbor Extractor, and Signed
;;; Base-Core / Lineage Sediment Store (`runtime/wavefront/expert-overlay-loader.ss`).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO new Metal kernels,
;;; ZERO raw mutexes, ZERO raw I/O (uses `HostStorageCap.`), `GLOBAL_SCC = 0`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/pre-mount-hydration-and-topic-lifecycle
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-empty-slot-reclaim-safe?)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        (only-in "expert-trigger.ss" run-causal-expert-analyzer run-causal-expert-analyzer-int)
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-expert-slab-driver.ss"
        (only-in "layer-residency-pipeline.ss" current-silence-warm-yield?-fn))

(export
  expert-fnv64-string
  expert-model-identity-digest
  expert-sediment-file-admissible?
  expert-overlay-loader-fault-count
  expert-extract-top-candidates
  expert-find-free-t1-slot
  expert-find-coldest-lineage-victim
  expert-find-floor-slot
  expert-extract-semantic-neighbors
  expert-ascent-arbitrate-layer
  expert-unbind-ascent-safe-slots!
  expert-unbind-all-layers-ascent!
  expert-fill-free-dynamic-layers!
  expert-bind-base-core-layers!
  expert-promote-base-core-slot!
  expert-sediment-save!
  expert-sediment-load
  expert-decode-layer-top-lists!)

(declare (block) (standard-bindings) (extended-bindings))

(def +expert-overlay-loader-faults+ (make-atomic-fxbox 0))
(def (expert-overlay-loader-fault-count) => :fixnum (atomic-fxbox-ref +expert-overlay-loader-faults+ (memory-order acquire)))
(def (%record-sediment-fault! (label : :string) e) => :void
  (atomic-fxbox-fetch-add! +expert-overlay-loader-faults+ 1 (memory-order acquire-release))
  (display (string-append "[expert-overlay-loader] " label " fault: ") (host-console-error-port))
  (display-exception e (host-console-error-port)) (void))

;; Deterministic FNV-1a 64-bit string hash for tenant & model-digest isolation.
(def (expert-fnv64-string (s : :string)) => :integer
  (let* ((bv (string->utf8 s)) (n (u8vector-length bv)))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (fx>= i n) h (lp (fx+ i 1) (bitwise-and (* (bitwise-xor h (u8vector-ref bv i)) #x100000001b3) #xffffffffffffffff))))))

;; Worktree-invariant canonical model identity digest (`worktree_invariant_model_digest_sound`):
;; hashes `(basename(path), file-size)` via `HostStorageCap.` across worktrees & relative/abs paths.
(def (expert-model-identity-digest (gguf-path : :string)) => :integer
  (let* ((len (string-length gguf-path))
         (sl  (let lp ((i (fx- len 1))) (cond ((fx< i 0) -1) ((char=? (string-ref gguf-path i) #\/) i) (else (lp (fx- i 1))))))
         (base (if (fx>= sl 0) (substring gguf-path (fx+ sl 1) len) gguf-path))
         (sz   (with-catch (lambda (_) 0) (lambda () (let ((v (host-storage-file-size gguf-path))) (if (integer? v) v 0))))))
    (expert-fnv64-string (if (> sz 0) (string-append base ":" (number->string sz)) base))))

(def (expert-sediment-file-admissible? (path : :string) (req-mdig : :integer) (nl : :fixnum) (ne : :fixnum) (base? : :boolean)) => :boolean
  (let-values (((ok? _pay) (expert-sediment-load path req-mdig nl ne base? 0 0 0))) ok?))

(def (expert-extract-top-candidates (scores : :s32vector) (E : :fixnum) (min-score : :fixnum) (limit : :fixnum)) => :list
  (let ((pairs '()))
    (do ((e 0 (fx+ e 1))) ((fx>= e E))
      (let ((sc (s32vector-ref scores e))) (when (fx>= sc min-score) (set! pairs (cons (cons e sc) pairs)))))
    (let lp ((xs (pre-wired-transient-sort-freq-desc pairs)) (k 0) (acc '()))
      (if (or (null? xs) (fx>= k limit)) (reverse acc) (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))))

;; Prefer empty dynamic slots `[start .. cap - 1]` first; only when none remain,
;; reclaim strictly unoccupied (`eid < 0`) Base-Core slots `[0 .. start - 1]` (`0` evictions!).
(def (expert-find-free-t1-slot (slots : :vector) (start : :fixnum)
                               (cap : :fixnum) (reserved : :list)) => :fixnum
  (let* ((lim (fxmin cap (vector-length slots)))
         (st  (fxmax 0 (fxmin start lim))))
    (let lp ((s st))
      (cond
        ((fx< s lim)
         (if (and (not (memv s reserved))
                  (fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot)) 0))
           s
           (lp (fx+ s 1))))
        (else
         (let lp0 ((s0 0))
           (cond
             ((fx>= s0 st) -1)
             ((and (not (memv s0 reserved))
                   (fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s0) pre-wired-pool-slot)) 0))
              s0)
             (else (lp0 (fx+ s0 1))))))))))

;; Victim selector strictly protects immutable Base-Core floor slots `[0 .. floor-count - 1]`
;; AND prefers dynamic slots `[base-core-cap .. cap - 1]` over Base-Core slots!
(def (expert-find-coldest-lineage-victim
       (slots : :vector) (cap : :fixnum) (base-cap : :fixnum) (floor-count : :fixnum)
       (scores : :s32vector) (dmarks : :s32vector) (dgen : :fixnum)
       (comp-ep : :fixnum) (next-wave-ep : :fixnum)
       (floor-slot : :fixnum) (reserved : :list))
  (let ((lim (fxmin cap (vector-length slots))))
    (let lp ((s 0) (best -1) (bscore 99999999) (btick 0) (blocked? #f))
      (if (fx>= s lim)
        (values best bscore blocked?)
        (if (or (fx< s floor-count) (fx= s floor-slot) (memv s reserved))
          (lp (fx+ s 1) best bscore btick blocked?)
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                 (e  (pre-wired-pool-slot-expert-id sl)))
            (cond
              ((fx< e 0) (lp (fx+ s 1) best bscore btick blocked?))
              ((fx= (s32vector-ref dmarks e) dgen)
               (lp (fx+ s 1) best bscore btick blocked?))
              ((or (fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep)
                   (fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) next-wave-ep))
               (lp (fx+ s 1) best bscore btick #t))
              (else
               (let* ((lin-s  (s32vector-ref scores e))
                      (rec-s  (fxquotient (pre-wired-pool-slot-freq sl) 4))
                      (b-bias (if (fx< s base-cap) 4 0))
                      (eff-s  (fx+ b-bias (fx+ lin-s rec-s)))
                      (tk     (pre-wired-pool-slot-last-used-tick sl)))
                 (if (or (fx< best 0)
                         (fx< eff-s bscore)
                         (and (fx= eff-s bscore) (fx< tk btick)))
                   (lp (fx+ s 1) s eff-s tk blocked?)
                   (lp (fx+ s 1) best bscore btick blocked?)))))))))))

(def (expert-find-floor-slot (slots : :vector) (cap : :fixnum)) => :fixnum
  (let ((lim (fxmin cap (vector-length slots))))
    (let lp ((s 0) (best -1) (bf -1))
      (if (fx>= s lim)
        best
        (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
               (e  (pre-wired-pool-slot-expert-id sl))
               (f  (pre-wired-pool-slot-freq sl)))
          (if (and (fx>= e 0) (fx> f bf))
            (lp (fx+ s 1) s f)
            (lp (fx+ s 1) best bf)))))))

;; ============================================================================
;; 1. Cold-Start ISO GQL Semantic Neighborhood Extractor (`ND-11c`)
;; ============================================================================

(def (%str-member? (s : :string) (xs : :list)) => :boolean
  (let lp ((cur xs))
    (cond ((null? cur) #f)
          ((and (string? (car cur)) (string=? (:- (car cur) :string) s)) #t)
          (else (lp (cdr cur))))))

(def (%node-tenant-hash (nd : epistemic-org-node) (fallback-h : :integer)) => :integer
  (let ((t (epistemic-org-node-tenant nd)))
    (if (and (string? t) (fx> (string-length t) 0))
      (expert-fnv64-string (:- t :string))
      fallback-h)))

;; Extract bounded non-defeated 1-hop ISO GQL semantic neighbors (`:tags` siblings
;; + `:DEPENDS_ON:`, `:SUPPORTS:`, `:MITIGATES:`) for cold-start pre-warming.
;; Strictly excludes `:SUPERSEDES:`, `:CONTRADICTS:`, `shadowed-ids`,
;; `external-defeats`, retracted nodes, cross-tenant nodes, and stale cuts.
;; Returns list of `(section-id . weight-q16)`.
(def (expert-extract-semantic-neighbors
       graph-index
       (focal-ids : :list)
       (exclude-ids : :list)
       (shadowed-ids : :list)
       (external-defeats : :list)
       (req-tenant-h : :integer)
       (live-epoch : :fixnum)
       (stale-in-cut : :fixnum)
       (base-sem-w-q16 : :fixnum)
       max-neighbors: (max-neighbors : :fixnum := 8)) => :list
  (if (or (not (epistemic-org-graph-index? graph-index))
          (not (fx= stale-in-cut 0))
          (fx<= base-sem-w-q16 0)
          (null? focal-ids))
    '()
    (let* ((idx   (:- graph-index epistemic-org-graph-index))
           (g     (epistemic-org-graph-index-graph idx))
           (nbyid (epistemic-org-graph-nodes-by-id g))
           (nvec  (epistemic-org-graph-index-nodes-vec idx))
           (bytag (epistemic-org-graph-index-by-tag idx))
           (outa  (epistemic-org-graph-index-out-adj idx))
           (ina   (epistemic-org-graph-index-in-adj idx))
           (seen  (make-hash-table))
           (out   '())
           (cnt   0))
      (for-each (lambda (s) (when (string? s) (hash-put! seen s #t))) focal-ids)
      (for-each (lambda (s) (when (string? s) (hash-put! seen s #t))) exclude-ids)
      (def (try-add-neighbor! (nid : :string) (edge-code : :fixnum) (tag-sib? : :boolean) (wq : :fixnum))
        (when (and (fx< cnt max-neighbors)
                   (not (hash-ref seen nid #f)))
          (let ((nd (hash-ref nbyid nid #f)))
            (when (epistemic-org-node? nd)
              (let* ((n    (:- nd epistemic-org-node))
                     (ret? (eq? (epistemic-org-node-epistemic-mode n) +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
                     (sh?  (or ret? (%str-member? nid shadowed-ids)))
                     (ed?  (%str-member? nid external-defeats))
                     (nth  (%node-tenant-hash n req-tenant-h)))
                (when (nd11-semantic-neighbor-admissible?
                        edge-code tag-sib? sh? ed? req-tenant-h nth live-epoch live-epoch stale-in-cut)
                  (hash-put! seen nid #t)
                  (set! out (cons (cons nid wq) out))
                  (set! cnt (fx+ cnt 1))))))))
      ;; 1-hop positive lateral edges first (`DEPENDS_ON`, `SUPPORTS`, `MITIGATES`).
      (for-each
        (lambda (fid)
          (when (and (string? fid) (fx< cnt max-neighbors))
            (for-each
              (lambda (e)
                (let* ((ed (:- e epistemic-lateral-edge))
                       (ec (nd11-edge-kind->code (epistemic-lateral-edge-rel ed))))
                  (try-add-neighbor! (epistemic-lateral-edge-dst-id ed) ec #f base-sem-w-q16)))
              (hash-ref outa fid '()))
            (for-each
              (lambda (e)
                (let* ((ed (:- e epistemic-lateral-edge))
                       (ec (nd11-edge-kind->code (epistemic-lateral-edge-rel ed))))
                  (try-add-neighbor! (epistemic-lateral-edge-src-id ed) ec #f base-sem-w-q16)))
              (hash-ref ina fid '()))))
        focal-ids)
      ;; Shared ISO GQL `:tags` siblings (`3/4` of lateral neighbor weight).
      (let ((tag-w (fxmax 1 (fxquotient (fx* base-sem-w-q16 3) 4))))
        (for-each
          (lambda (fid)
            (when (and (string? fid) (fx< cnt max-neighbors))
              (let ((fnd (hash-ref nbyid fid #f)))
                (when (epistemic-org-node? fnd)
                  (for-each
                    (lambda (tg)
                      (when (and (string? tg) (fx< cnt max-neighbors))
                        (let ((ranks (hash-ref bytag (index-norm-key tg) '())))
                          (for-each
                            (lambda (rk)
                              (when (and (fx< cnt max-neighbors) (fx>= rk 0) (fx< rk (vector-length nvec)))
                                (let ((sn (:- (vector-ref nvec rk) epistemic-org-node)))
                                  (try-add-neighbor! (epistemic-org-node-id sn) +nd11-edge-unknown+ #t tag-w))))
                            ranks))))
                    (epistemic-org-node-tags (:- fnd epistemic-org-node)))))))
          focal-ids))
      (reverse out))))

;; ============================================================================
;; 2. Live `:gerbil-ascent` Stratified Datalog Arbiter & Explicit POO Remove
;; ============================================================================

(def (%eid->sym (e : :fixnum)) => :symbol
  (string->symbol (string-append "e" (number->string e))))

(def (%sym->eid s) => :fixnum
  (if (symbol? s)
    (let* ((str (symbol->string s))
           (n   (and (fx> (string-length str) 1)
                     (string->number (substring str 1 (string-length str))))))
      (if (fixnum? n) (:- n :fixnum) -1))
    -1))

(def (%syms->eids (xs : :list)) => :list
  (let lp ((cur xs) (acc '()))
    (if (null? cur)
      (reverse acc)
      (let ((e (%sym->eid (car cur))))
        (lp (cdr cur) (if (fx>= e 0) (cons e acc) acc))))))

;; Run the REAL `:gerbil-ascent` semi-naive Datalog engine (`expert-trigger.ss`)
;; to derive stratified `causal_active`, `must_pin`, `promote_tier1`, and `safe_evict`
;; (`safe_evict ∩ (must_pin ∪ causal_active) = ∅`).
(def (%run-ascent-analyze all-s flr-s pin-s edges act-s ret-s hot-s)
  (run-causal-expert-analyzer all-s flr-s pin-s edges act-s ret-s hot-s))

(def (%run-ascent-analyze-int all-k flr-k pin-k edges act-k ret-k hot-k)
  (run-causal-expert-analyzer-int all-k flr-k pin-k edges act-k ret-k hot-k))

(def (expert-ascent-arbitrate-layer
       (slots : :vector) (cap : :fixnum) (base-cap : :fixnum) (floor-count : :fixnum)
       (desired-eids : :list) (retracted-eids : :list) (hot-stable-eids : :list))
  (let ((lim (fxmin cap (vector-length slots)))
        (all-s '()) (flr-s '()) (pin-s '()) (act-s '()) (ret-s '()) (hot-s '()))
    (do ((s 0 (fx+ s 1))) ((fx>= s lim))
      (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
             (e  (pre-wired-pool-slot-expert-id sl)))
        (when (fx>= e 0)
          (let ((sym (%eid->sym e)))
            (set! all-s (cons sym all-s))
            (when (fx< s (fxmin base-cap lim))
              (if (fx< s floor-count)
                (set! flr-s (cons sym flr-s))
                (set! pin-s (cons sym pin-s))))))))
    (for-each (lambda (e)
                (let ((sym (%eid->sym (:- e :fixnum))))
                  (set! all-s (cons sym all-s))
                  (set! act-s (cons sym act-s))))
              desired-eids)
    (for-each (lambda (e)
                (let ((sym (%eid->sym (:- e :fixnum))))
                  (set! all-s (cons sym all-s))
                  (set! ret-s (cons sym ret-s))))
              retracted-eids)
    (for-each (lambda (e)
                (set! hot-s (cons (%eid->sym (:- e :fixnum)) hot-s)))
              hot-stable-eids)
    (if (null? all-s)
      (values '() '() '() '())
      (let-values (((ca mp pt se) (%run-ascent-analyze all-s flr-s pin-s '() act-s ret-s hot-s)))
        (values (%syms->eids ca) (%syms->eids mp) (%syms->eids pt) (%syms->eids se))))))

(def (%sort-victims-coldest-first (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((it (car r)) (ys acc))
            (if (or (null? ys)
                    (victim-colder-than? (cadr it) (cddr it)
                                         (cadr (car ys)) (cddr (car ys))))
              (cons it ys)
              (cons (car ys) (ins it (cdr ys)))))))))

(def (%unbind-layer-from-certified-sets!
       (drv : pre-wired-expert-slab-driver) (li : :fixnum) (base-cap : :fixnum) (floor-count : :fixnum)
       c-act-ht m-pin-ht s-evict-ht ret-ht (max-removes : :fixnum))
  (let* ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lay  (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) li) pre-wired-slab-layer))
         (slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (e2s  (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (cap  (vector-length slots)) (comp-ep (pre-wired-pool-state-completed-epoch pool))
         (next-wep (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts (pre-wired-pool-state-hot-counts pool)) (live-n (s32vector-ref live-v li))
         (cands '()) (def-n 0))
    (if (or (fx<= max-removes 0) (fx>= base-cap cap) (fx<= live-n 0))
      (values 0 0)
      (begin
        (do ((s base-cap (fx+ s 1))) ((fx>= s cap))
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot)) (e (pre-wired-pool-slot-expert-id sl)))
            (when (and (fx>= e 0) (hash-ref s-evict-ht e #f))
              (let ((fl? (fx< s floor-count)) (pin? (and (hash-ref m-pin-ht e #f) #t))
                    (act? (and (hash-ref c-act-ht e #f) #t)) (ret? (and (hash-ref ret-ht e #f) #t))
                    (lg (pre-wired-pool-slot-last-gpu-epoch sl)) (pw (pre-wired-pool-slot-pinned-wave-epoch sl)))
                (if (and (dynamic-victim-slot-admissible? s base-cap cap live-n fl? pin? act? lg comp-ep pw next-wep)
                         (nd11-explicit-remove-admissible? s base-cap cap live-n fl? pin? act? ret? lg comp-ep pw next-wep))
                  (set! cands (cons (cons s (cons (pre-wired-pool-slot-freq sl) (pre-wired-pool-slot-last-used-tick sl))) cands))
                  (when (or (fx> lg comp-ep) (fx>= pw next-wep)) (set! def-n (fx+ def-n 1))))))))
        (let ((unb '()) (rem-n 0))
          (for-each
            (lambda (it)
              (when (and (fx< rem-n max-removes) (fx> live-n 0))
                (let* ((s (:- (car it) :fixnum)) (sl (:- (vector-ref slots s) pre-wired-pool-slot)) (e (pre-wired-pool-slot-expert-id sl)))
                  (when (fx>= e 0)
                    (s32vector-set! e2s e -1) (set! (pre-wired-pool-slot-expert-id sl) -1)
                    (set! (pre-wired-pool-slot-freq sl) 0) (set! (pre-wired-pool-slot-hot? sl) #f)
                    (set! live-n (nd11-post-remove-live-slots live-n #t))
                    (s32vector-set! live-v li live-n) (s32vector-set! hcnts li live-n)
                    (set! unb (cons s unb)) (set! rem-n (fx+ rem-n 1))))))
            (%sort-victims-coldest-first cands))
          (when (pair? unb) (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay '() (reverse unb)))
          (values rem-n def-n))))))

;; Explicitly unbind epoch-quiesced dynamic Tier-1 slots certified `safe_evict` coldest-first.
(def (expert-unbind-ascent-safe-slots!
       (drv : pre-wired-expert-slab-driver) (li : :fixnum) (base-cap : :fixnum) (floor-count : :fixnum)
       (desired-eids : :list) (retracted-eids : :list) (max-removes : :fixnum))
  (let* ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (cap (vector-length slots)))
    (if (or (fx<= max-removes 0) (fx>= base-cap cap))
      (values 0 0)
      (let-values (((c-act m-pin _prom s-evict)
                    (expert-ascent-arbitrate-layer slots cap base-cap floor-count desired-eids retracted-eids '())))
        (let ((ca-ht (make-hash-table-eq)) (mp-ht (make-hash-table-eq))
              (se-ht (make-hash-table-eq)) (rt-ht (make-hash-table-eq)))
          (for-each (lambda (e) (hash-put! ca-ht e #t)) c-act) (for-each (lambda (e) (hash-put! mp-ht e #t)) m-pin)
          (for-each (lambda (e) (hash-put! se-ht e #t)) s-evict) (for-each (lambda (e) (hash-put! rt-ht e #t)) retracted-eids)
          (%unbind-layer-from-certified-sets! drv li base-cap floor-count ca-ht mp-ht se-ht rt-ht max-removes))))))

;; Reclaim epoch-quiesced `safe_evict` dynamic slots across all `L` layers in ONE batched `:gerbil-ascent` session.
(def (expert-unbind-all-layers-ascent!
       (drv : pre-wired-expert-slab-driver) (n-layers : :fixnum) (base-cap : :fixnum) (floor-count : :fixnum)
       active-overlays-ht retracted-vec (max-removes-per-layer : :fixnum)
       protect-eids-vec: (protect-eids-vec #f))
  (let* ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (cap (pre-wired-pool-state-cap-per-layer pool)))
    (if (or (fx<= n-layers 0) (fx<= max-removes-per-layer 0) (fx>= base-cap cap))
      (values 0 0)
      (let ((all-k '()) (flr-k '()) (pin-k '()) (act-k '()) (ret-k '()) (ret-hts (make-vector n-layers #f)))
        (def (add-act! li xs)
          (for-each (lambda (x) (let ((e (if (pair? x) (:- (car x) :fixnum) (:- x :fixnum))))
                                  (when (fx>= e 0) (set! act-k (cons (batched-layer-expert-key li e) act-k))))) xs))
        (do ((li 0 (fx+ li 1))) ((fx>= li n-layers))
          (let* ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                 (lcap  (vector-length slots))
                 (rht   (make-hash-table-eq)))
            (vector-set! ret-hts li rht)
            (do ((s 0 (fx+ s 1))) ((fx>= s lcap))
              (let ((e (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot))))
                (when (fx>= e 0)
                  (let ((k (batched-layer-expert-key li e)))
                    (set! all-k (cons k all-k))
                    (when (fx< s floor-count) (set! flr-k (cons k flr-k)))
                    (when (fx< s base-cap) (set! pin-k (cons k pin-k)))))))
            (when (and (vector? retracted-vec) (fx< li (vector-length retracted-vec)))
              (for-each (lambda (x) (let ((e (if (pair? x) (:- (car x) :fixnum) (:- x :fixnum))))
                                      (when (fx>= e 0) (hash-put! rht e #t) (set! ret-k (cons (batched-layer-expert-key li e) ret-k)))))
                        (:- (vector-ref retracted-vec li) :list)))
            (when (and (vector? protect-eids-vec) (fx< li (vector-length protect-eids-vec)))
              (add-act! li (vector-ref protect-eids-vec li)))
            (when active-overlays-ht
              (hash-for-each (lambda (_k ov) (let ((ev (vector-ref ov 2)))
                                               (when (and (vector? ev) (fx< li (vector-length ev))) (add-act! li (vector-ref ev li)))))
                             active-overlays-ht))))
        (if (null? all-k)
          (values 0 0)
          (let-values (((ca mp _pt se) (%run-ascent-analyze-int all-k flr-k pin-k '() act-k ret-k '())))
            (let ((ca-v (make-vector n-layers #f)) (mp-v (make-vector n-layers #f)) (se-v (make-vector n-layers #f)))
              (do ((li 0 (fx+ li 1))) ((fx>= li n-layers))
                (vector-set! ca-v li (make-hash-table-eq)) (vector-set! mp-v li (make-hash-table-eq)) (vector-set! se-v li (make-hash-table-eq)))
              (for-each (lambda (pair)
                          (for-each (lambda (k) (let ((li (decode-batched-layer-idx k)) (e (decode-batched-expert-id k)))
                                                  (when (and (fx>= li 0) (fx< li n-layers)) (hash-put! (vector-ref (cdr pair) li) e #t))))
                                    (car pair)))
                        (list (cons ca ca-v) (cons mp mp-v) (cons se se-v)))
              (let ((tot-rem 0) (tot-def 0))
                (do ((li 0 (fx+ li 1))) ((fx>= li n-layers) (values tot-rem tot-def))
                  (let-values (((rem def) (%unbind-layer-from-certified-sets!
                                            drv li base-cap floor-count (vector-ref ca-v li) (vector-ref mp-v li)
                                            (vector-ref se-v li) (vector-ref ret-hts li) max-removes-per-layer)))
                    (set! tot-rem (fx+ tot-rem rem))
                    (set! tot-def (fx+ tot-def def))))))))))))

;; Lazy-load overlay experts directly into FREE dynamic Tier-1 slots `[base-cap .. cap - 1]`
;; with targeted slice `MADV_WILLNEED` (`0` evictions, `free-fills > 0`).
(def (expert-fill-free-dynamic-layers!
       (drv : pre-wired-expert-slab-driver) (n-layers : :fixnum) (n-experts : :fixnum)
       (base-cap : :fixnum) (layer-eids-vec : :vector) (max-free-per-layer : :fixnum)) => :fixnum
  (let* ((prog   (pre-wired-expert-slab-driver-prog drv))
         (pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lays   (pre-wired-expert-slab-driver-layers drv))
         (cap    (pre-wired-pool-state-cap-per-layer pool))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (tot-f  0))
    (do ((li 0 (fx+ li 1))) ((fx>= li n-layers) tot-f)
      (let* ((lay    (:- (vector-ref lays li) pre-wired-slab-layer))
             (gs     (pre-wired-slab-layer-gu-stride lay))
             (ds     (pre-wired-slab-layer-dn-stride lay))
             (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
             (lcap   (vector-length slots))
             (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
             (live-n (s32vector-ref live-v li))
             (cands  (if (fx< li (vector-length layer-eids-vec))
                       (:- (vector-ref layer-eids-vec li) :list) '()))
             (binds  '()) (res '()) (lf 0))
        (for-each
          (lambda (item)
            (when (fx< lf max-free-per-layer)
              (let* ((eid (if (pair? item) (:- (car item) :fixnum) (:- item :fixnum)))
                     (sc  (if (pair? item) (fxmax 2 (fxmin 16 (:- (cdr item) :fixnum))) 6)))
                (when (and (fx>= eid 0) (fx< eid n-experts) (fx< (s32vector-ref e2s eid) 0))
                  (let* ((fd  (expert-find-free-t1-slot slots base-cap lcap res))
                         (fs  (if (fx>= fd 0) fd (expert-find-free-t1-slot slots 0 (fxmin base-cap lcap) res))))
                    (when (and (fx>= fs 0)
                               (slab-empty-slot-reclaim-safe?
                                 fs base-cap lcap
                                 (fx>= (pre-wired-pool-slot-expert-id (:- (vector-ref slots fs) pre-wired-pool-slot)) 0)
                                 (fx>= fd 0)))
                      (let* ((sl (:- (vector-ref slots fs) pre-wired-pool-slot))
                             (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                             (sup (pre-wired-expert-slab-driver-split-up drv))
                             (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                             (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                        (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                        (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                        (when (and sup (pre-wired-slab-layer-split-gu? lay))
                          (pre-wired-split-up-advise-expert!
                            prog sup (pre-wired-slab-layer-up-path lay)
                            (pre-wired-slab-layer-up-base-off lay) li eid))
                        (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                          (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))
                        (set! (pre-wired-pool-state-tick-counter pool) tk)
                        (set! (pre-wired-pool-slot-expert-id sl) eid)
                        (set! (pre-wired-pool-slot-freq sl) sc)
                        (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                        (set! (pre-wired-pool-slot-hot? sl) #t)
                        (s32vector-set! e2s eid fs)
                        (set! live-n (nd10-post-reload-live-slots live-n lcap #t #t))
                        (s32vector-set! live-v li live-n)
                        (s32vector-set! hcnts li live-n)
                        (set! res (cons fs res))
                        (set! binds (cons (cons eid fs) binds))
                        (set! lf (fx+ lf 1))
                        (set! tot-f (fx+ tot-f 1)))))))))
          cands)
        (when (pair? binds)
          (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (reverse binds) '()))))))

;; ============================================================================
;; 3. Targeted POO Base-Core Warm Pre-Binder (`ND-11b`: Replaces Blind Wiring!)
;; ============================================================================

;; Bind up to `base-cap` universal POO Base-Core experts per layer directly into
;; Tier-1 `bit-62` slots `[0 .. base-cap - 1]` + issue targeted `MADV_WILLNEED`
;; ONLY on those exact slices (`0` blind whole-file sweep, leaving `C_dyn` FREE!).
;; `layer-eids-vec` is a vector(L) of ordered lists of `(eid . score)` or `eid`.
;; Returns `(values bound-slots advised-slices)`.
(def (expert-bind-base-core-layers!
       (drv : pre-wired-expert-slab-driver)
       (base-cap : :fixnum)
       (layer-eids-vec : :vector))
  (let* ((prog   (pre-wired-expert-slab-driver-prog drv))
         (pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lays   (pre-wired-expert-slab-driver-layers drv))
         (nl     (vector-length lays))
         (E      (pre-wired-pool-state-n-experts pool))
         (cap    (pre-wired-pool-state-cap-per-layer pool))
         (bcap   (fxmin (fxmax 0 base-cap) cap))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (tot-b  0)
         (tot-a  0))
    (if (or (fx<= nl 0) (fx<= bcap 0)
            (not (nd11-warm-base-core-admissible? nl cap bcap bcap (fx* 2 (fx* nl bcap)) #f)))
      (values 0 0)
      (begin
        (do ((li 0 (fx+ li 1)))
            ((or (fx>= li nl)
                 (let ((yf (current-silence-warm-yield?-fn)))
                   (and (procedure? yf) (yf)))))
          (let* ((lay    (:- (vector-ref lays li) pre-wired-slab-layer))
                 (gs     (pre-wired-slab-layer-gu-stride lay))
                 (ds     (pre-wired-slab-layer-dn-stride lay))
                 (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                 (lcap   (vector-length slots))
                 (lbcap  (fxmin bcap lcap))
                 (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                 (live-n (s32vector-ref live-v li))
                 (raw-ls (if (fx< li (vector-length layer-eids-vec))
                           (:- (vector-ref layer-eids-vec li) :list)
                           '()))
                 (adv-s  (make-vector lbcap #f))
                 (binds  '())
                 (next-s 0))
            (let lp ((xs raw-ls))
              (when (and (pair? xs) (fx< next-s lbcap))
                (let* ((item (car xs))
                       (eid  (if (pair? item) (:- (car item) :fixnum) (:- item :fixnum)))
                       (sc   (if (pair? item) (fxmax 4 (fxmin 24 (:- (cdr item) :fixnum))) 8)))
                  (when (and (fx>= eid 0) (fx< eid E) (fx< (s32vector-ref e2s eid) 0))
                    ;; Advance `next-s` to next free slot strictly inside `[0 .. lbcap - 1]`.
                    (let find-s ()
                      (when (and (fx< next-s lbcap)
                                 (fx>= (pre-wired-pool-slot-expert-id
                                         (:- (vector-ref slots next-s) pre-wired-pool-slot)) 0))
                        (set! next-s (fx+ next-s 1))
                        (find-s)))
                    (when (fx< next-s lbcap)
                      (let* ((sl (:- (vector-ref slots next-s) pre-wired-pool-slot))
                             (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                             (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                             (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                        ;; Targeted `MADV_WILLNEED` ONLY for this Base-Core expert's slices (`ΔSwapouts = 0`!).
                        (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                        (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                        (vector-set! adv-s next-s #t)
                        (set! tot-a (fx+ tot-a 2))
                        (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                          (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))
                        (set! (pre-wired-pool-state-tick-counter pool) tk)
                        (set! (pre-wired-pool-slot-expert-id sl) eid)
                        (set! (pre-wired-pool-slot-freq sl) sc)
                        (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                        (set! (pre-wired-pool-slot-hot? sl) #t)
                        (s32vector-set! e2s eid next-s)
                        (set! live-n (fxmin lcap (fx+ live-n 1)))
                        (s32vector-set! live-v li live-n)
                        (s32vector-set! hcnts li live-n)
                        (set! (pre-wired-transient-staging-hot-core-fills stg)
                          (fx+ (pre-wired-transient-staging-hot-core-fills stg) 1))
                        (set! binds (cons (cons eid next-s) binds))
                        (set! tot-b (fx+ tot-b 1))
                        (set! next-s (fx+ next-s 1))))))
                (lp (cdr xs))))
            (do ((s 0 (fx+ s 1))) ((fx>= s lbcap))
              (unless (vector-ref adv-s s)
                (let* ((sl  (:- (vector-ref slots s) pre-wired-pool-slot))
                       (eid (pre-wired-pool-slot-expert-id sl)))
                  (when (and (fx>= eid 0) (fx< eid E))
                    (let ((gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                          (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                      (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                      (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                      (set! tot-a (fx+ tot-a 2))
                      (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                        (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1)))))))
            (when (pair? binds)
              (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (reverse binds) '()))))
        (values tot-b tot-a)))))

;; `ND-12c`: Online cross-topic Base-Core promotion into a non-floor Base-Core slot
;; `[floor-count .. base-cap - 1]` under strict quiescence & zero slot aliasing.
(def (expert-promote-base-core-slot!
       (drv : pre-wired-expert-slab-driver) (li : :fixnum) (cand-eid : :fixnum)
       (distinct-scopes : :fixnum) (min-promo-scopes : :fixnum)
       (floor-count : :fixnum) (base-cap : :fixnum)
       (cand-stability : :fixnum) (stability-vec : :s32vector)
       (tenant-match? : :boolean) (digest-match? : :boolean)) => :boolean
  (let* ((prog     (pre-wired-expert-slab-driver-prog drv))
         (pool     (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg      (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lay      (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) li) pre-wired-slab-layer))
         (slots    (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (e2s      (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (E        (pre-wired-pool-state-n-experts pool))
         (cap      (vector-length slots))
         (comp-ep  (pre-wired-pool-state-completed-epoch pool))
         (next-wep (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
         (live-v   (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts    (pre-wired-pool-state-hot-counts pool))
         (gs       (pre-wired-slab-layer-gu-stride lay))
         (ds       (pre-wired-slab-layer-dn-stride lay))
         (cur-s    (if (and (fx>= cand-eid 0) (fx< cand-eid E)) (s32vector-ref e2s cand-eid) -2)))
    (if (or (fx< cand-eid 0) (fx>= cand-eid E) (fx<= base-cap floor-count) (fx> base-cap cap)
            (and (fx>= cur-s 0) (fx< cur-s base-cap)))
      #f
      ;; Pick weakest quiescent non-floor Base-Core slot `[floor-count .. base-cap - 1]`.
      (let ((best-s -1) (best-vs 1000000000))
        (do ((s floor-count (fx+ s 1))) ((fx>= s base-cap))
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                 (ve (pre-wired-pool-slot-expert-id sl))
                 (vs (if (and (fx>= ve 0) (fx< ve E)) (s32vector-ref stability-vec ve) 0)))
            (when (and (fx< vs best-vs)
                       (nd12-base-core-promotion-admissible?
                         distinct-scopes min-promo-scopes s floor-count base-cap cap
                         cand-stability vs
                         (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep
                         (pre-wired-pool-slot-pinned-wave-epoch sl) next-wep
                         tenant-match? digest-match?))
              (set! best-s s)
              (set! best-vs vs))))
        (if (fx< best-s 0)
          #f
          ;; If `cand-eid` is resident in a dynamic slot `cur-s >= base-cap`, ensure `cur-s` is quiescent too.
          (let ((unb '()))
            (when (fx>= cur-s base-cap)
              (let ((dsl (:- (vector-ref slots cur-s) pre-wired-pool-slot)))
                (if (or (fx> (pre-wired-pool-slot-last-gpu-epoch dsl) comp-ep)
                        (fx>= (pre-wired-pool-slot-pinned-wave-epoch dsl) next-wep))
                  (set! best-s -1)
                  (begin
                    (set! (pre-wired-pool-slot-expert-id dsl) -1)
                    (set! (pre-wired-pool-slot-freq dsl) 0)
                    (set! (pre-wired-pool-slot-hot? dsl) #f)
                    (set! unb (list cur-s))))))
            (if (fx< best-s 0)
              #f
              (let* ((bsl   (:- (vector-ref slots best-s) pre-wired-pool-slot))
                     (old-e (pre-wired-pool-slot-expert-id bsl))
                     (live0 (s32vector-ref live-v li))
                     (delta (fx- (if (fx< old-e 0) 1 0) (if (pair? unb) 1 0)))
                     (live1 (fxmax 0 (fxmin cap (fx+ live0 delta))))
                     (tk    (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                     (gu-o  (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) cand-eid gs))
                     (dn-o  (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) cand-eid ds)))
                (when (and (fx>= old-e 0) (fx< old-e E)) (s32vector-set! e2s old-e -1))
                (set! (pre-wired-pool-state-tick-counter pool) tk)
                (set! (pre-wired-pool-slot-expert-id bsl) cand-eid)
                (set! (pre-wired-pool-slot-freq bsl) (fxmax 8 (fxmin 24 cand-stability)))
                (set! (pre-wired-pool-slot-last-used-tick bsl) tk)
                (set! (pre-wired-pool-slot-hot? bsl) #t)
                (s32vector-set! e2s cand-eid best-s)
                (s32vector-set! live-v li live1)
                (s32vector-set! hcnts li live1)
                (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-o gs)
                (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-o ds)
                (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (list (cons cand-eid best-s)) unb)
                #t))))))))

;; ============================================================================
;; 4. Signed Persistent Base-Core & Lineage Sediment Store (`ND-11d`)
;; ============================================================================

(def (%path-dirname (p : :string)) => :string
  (let ((n (string-length p)))
    (let lp ((i (fx- n 1)))
      (cond ((fx< i 0) ".")
            ((char=? (string-ref p i) #\/) (if (fx= i 0) "/" (substring p 0 i)))
            (else (lp (fx- i 1)))))))

;; Save compact signed Top-K Base-Core or Lineage sediment via `HostStorageCap.`.
;; `payload` is a list of `(kind scope turns-recorded layer-topk-lists)`.
(def (expert-sediment-save!
       (path : :string)
       (model-digest : :integer)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (is-base-core? : :boolean)
       (tenant-hash : :integer)
       (corpus-epoch : :fixnum)
       (active-branch : :fixnum)
       (payload : :list)) => :boolean
  (if (or (fx<= (string-length path) 0) (= model-digest 0) (fx<= n-layers 0) (fx<= n-experts 0))
    #f
    (with-catch
      (lambda (e) (%record-sediment-fault! "sediment-save" e) #f)
      (lambda ()
        (let ((dir (%path-dirname path)))
          (when (and (fx> (string-length dir) 0) (not (string=? dir ".")))
            (host-storage-create-directory* dir)))
        (host-storage-call-with-output-file
          path
          (lambda (port)
            (write (list 'kont-nd11-sediment
                         +nd11-sediment-schema-ver+
                         model-digest n-layers n-experts
                         is-base-core? tenant-hash corpus-epoch active-branch
                         payload)
                   port)
            (newline port)))
        #t))))

;; Fail-closed load of signed Base-Core or Lineage sediment via `HostStorageCap.`.
;; Returns `(values ok? payload)`.
(def (expert-sediment-load
       (path : :string)
       (req-model-digest : :integer)
       (req-layers : :fixnum)
       (req-experts : :fixnum)
       (expect-base-core? : :boolean)
       (req-tenant-hash : :integer)
       (live-epoch : :fixnum)
       (req-branch : :fixnum))
  (if (or (fx<= (string-length path) 0) (not (host-storage-file-exists? path)))
    (values #f '())
    (with-catch
      (lambda (e) (%record-sediment-fault! "sediment-load" e) (values #f '()))
      (lambda ()
        (let ((raw (host-storage-call-with-input-file path (lambda (p) (read p)))))
          (if (and (list? raw) (fx= (length raw) 10) (eq? (car raw) 'kont-nd11-sediment))
            (let ((f-ver   (list-ref raw 1))
                  (f-mdig  (list-ref raw 2))
                  (f-nl    (list-ref raw 3))
                  (f-ne    (list-ref raw 4))
                  (f-base? (list-ref raw 5))
                  (f-ten   (list-ref raw 6))
                  (f-ep    (list-ref raw 7))
                  (f-br    (list-ref raw 8))
                  (f-pay   (list-ref raw 9)))
              (if (and (fixnum? f-ver) (integer? f-mdig) (fixnum? f-nl) (fixnum? f-ne)
                       (boolean? f-base?) (eq? f-base? expect-base-core?)
                       (integer? f-ten) (fixnum? f-ep) (fixnum? f-br) (list? f-pay)
                       (nd11-sediment-load-admissible?
                         (:- f-ver :fixnum) f-mdig req-model-digest
                         (:- f-nl :fixnum) req-layers
                         (:- f-ne :fixnum) req-experts
                         f-base? f-ten req-tenant-hash
                         (:- f-ep :fixnum) live-epoch
                         (:- f-br :fixnum) req-branch))
                (values #t (:- f-pay :list))
                (values #f '())))
            (values #f '())))))))

(def (expert-decode-layer-top-lists! (vecs : :vector) (ltops : :list)
                                     (n-layers : :fixnum) (n-experts : :fixnum)) => :void
  (let lp ((ls ltops) (li 0))
    (when (and (pair? ls) (fx< li n-layers))
      (let ((sv (:- (vector-ref vecs li) :s32vector)))
        (for-each
          (lambda (pr)
            (when (and (pair? pr) (fixnum? (car pr)) (fixnum? (cdr pr)))
              (let ((eid (:- (car pr) :fixnum)) (sc (:- (cdr pr) :fixnum)))
                (when (and (fx>= eid 0) (fx< eid n-experts) (fx> sc 0))
                  (s32vector-set! sv eid (fxmin 65535 sc))))))
          (:- (car ls) :list)))
      (lp (cdr ls) (fx+ li 1))))
  (void))
