;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/spine
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Leading-Spine Zero-Compaction Multi-Root Tree Topology & Zero-Wave Multi-Row
;;; UMA Top-2 Draft Harvesting:
;;;   - Places primary root `r_0` and its speculative continuation chain into
;;;     contiguous leading slots `[0, 1, ..., primary-depth - 1]` so every
;;;     primary speculative hit (`acc-path = [0 .. n_acc - 1]`) executes with
;;;     `needs-compact? = #f` (bypassing `mg_kv_compact_tree` and
;;;     `mg_compact_rows_by_plan` and hitting the cached GDN replay tape).
;;;   - Isolates competing roots `r_1 .. r_{K-1}` at disjoint slots `>= p-depth`
;;;     (`parent[i] < i`, `cross-bits = 0`).
;;;   - Harvests Top-2 candidates from ALL evaluated wave rows in UMA memory at
;;;     `0` extra GPU waves and `0` vector allocations.

(import :std/list/list
        :std/iter
        (only-in :clan/poo/object .@ .slot? object?)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "../../func.ss"
        "./types.ss"
        "./draft.ss"
        "./scratch.ss")

(export
  mcone-verify-cross-tree-bits
  mcone-score-best-root-at-indices
  mcone-adaptive-root-width
  mcone-unpack-spine-proposal
  mcone-build-leading-spine-depth2-plan
  mcone-build-leading-spine-adaptive-plan
  mcone-harvest-frontier-secondary!
  mcone-harvest-wave-topk-draft!)

(declare (block) (standard-bindings) (extended-bindings))

;; Pairwise cross-tree ancestor bitmask isolation verifier (`0` = fully isolated).
;; Reuses caller-provided workspace `sm-buf` (`0` per-round allocations) when sized.
(def (mcone-verify-cross-tree-bits
       (am-v : :u64vector) (root-of : :s32vector)
       (k-use : :fixnum) (tot : :fixnum)
       (sm-buf #f)) => :fixnum
  (let ((sm (if (and (u64vector? sm-buf) (fx>= (u64vector-length sm-buf) k-use))
              (begin (for ((r (in-range k-use))) (u64vector-set! sm-buf r 0)) sm-buf)
              (make-u64vector k-use 0))))
    (for ((i (in-range tot)))
      (let ((r (s32vector-ref root-of i)))
        (when (and (fx>= r 0) (fx< r k-use))
          (u64vector-set! sm r (bitwise-ior (u64vector-ref sm r) (u64vector-ref am-v i))))))
    (for/fold (acc 0) ((r1 (in-range k-use)))
      (let ((m1 (u64vector-ref sm r1)))
        (for/fold (acc2 acc) ((r2 (in-range (fx+ r1 1) k-use)))
          (if (zero? (bitwise-and m1 (u64vector-ref sm r2))) acc2 (fx+ acc2 1)))))))

;; Score competing roots placed at explicit node slots `root-indices`.
(def (mcone-score-best-root-at-indices
       (root-toks : :list) (root-vals : :list) (root-indices : :list)
       cout vout (rhist : :list) (gamma : :flonum) (rpen : :flonum)) => :fixnum
  (let ((vrv (list->vector root-vals))
        (vri (list->vector root-indices)))
    (cdr (for/fold (best (cons -1.0e30 0)) ((rt (in-list root-toks)) (r (in-range (length root-toks))))
           (let* ((slot (vector-ref vri r))
                  (pt   (s32vector-ref cout slot))
                  (pv   (f32vector-ref vout slot))
                  (rh   (fx+ (if (memv rt rhist) 1 0) (if (memv pt rhist) 1 0)))
                  (sc   (fl- (fl+ (vector-ref vrv r) (fl* gamma pv))
                             (fl* rpen (exact->inexact rh)))))
             (if (fl> sc (car best)) (cons sc r) best))))))

;; Balanced Depth-2 Leading-Spine Plan:
;;   slot 0 = r_0, slot 1 = c_0 (contiguous leading spine -> `needs-compact? = #f`!)
;;   slots 2 .. K = r_1 .. r_{K-1} (disjoint roots)
;;   slots K+1 .. 2K-1 = c_1 .. c_{K-1} (parents 2 .. K)
(def (mcone-build-leading-spine-depth2-plan
       (root-toks : :list) (child-toks : :list)
       (pre-pos : :fixnum) (max-seq : :fixnum) (is-recurrent? : :boolean)
       policy: (policy :~ object? := MconeAdaptiveTreePolicy.)
       reuse-st: (opt-st #f) rof-buf: (opt-rof #f) sm-buf: (opt-sm #f))
  (let* ((cap (mcone-policy-slot-cap policy is-recurrent?))
         (nr  (length root-toks))
         (tot (fx* 2 nr)))
    (if (or (fx< nr 2) (not (fx= (length child-toks) nr)) (fx> tot cap)
            (fx< pre-pos 0) (fx>= (fx+ pre-pos tot) max-seq)
            (not (fx= (count-unique-fixnums root-toks) nr))
            (not (all-nonneg-fixnums? root-toks))
            (not (all-nonneg-fixnums? child-toks)))
      (values #f #f)
      (let* ((st     (if (emmu-kv-tree-state? opt-st) opt-st (make-emmu-kv-tree max-seq)))
             (toks-v (emmu-kv-tree-state-eff-tokens st))
             (pars-v (emmu-kv-tree-state-eff-parents st))
             (am-v   (emmu-kv-tree-state-ancestor-masks st))
             (dp-v   (emmu-kv-tree-state-depths st))
             (rof    (if (and (s32vector? opt-rof) (fx>= (s32vector-length opt-rof) tot))
                       opt-rof (make-s32vector tot 0)))
             (rts-v  (list->vector root-toks))
             (cts-v  (list->vector child-toks)))
        ;; Contiguous leading spine `(0, 1)` for primary root `r_0`
        (s32vector-set! toks-v 0 (vector-ref rts-v 0)) (s32vector-set! pars-v 0 -1)
        (u32vector-set! dp-v   0 0) (u64vector-set! am-v 0 1) (s32vector-set! rof 0 0)
        (s32vector-set! toks-v 1 (vector-ref cts-v 0)) (s32vector-set! pars-v 1 0)
        (u32vector-set! dp-v   1 1) (u64vector-set! am-v 1 3) (s32vector-set! rof 1 0)
        ;; Competing roots `r = 1 .. nr-1` at `slot = r + 1`, children at `slot = nr + r`
        (let ((ridxs (cons 0 (for/collect ((r (in-range 1 nr))) (fx+ r 1)))))
          (for ((r (in-range 1 nr)))
            (let* ((rs (fx+ r 1)) (cs (fx+ nr r))
                   (rm (arithmetic-shift 1 rs)) (cm (arithmetic-shift 1 cs)))
              (s32vector-set! toks-v rs (vector-ref rts-v r)) (s32vector-set! pars-v rs -1)
              (u32vector-set! dp-v   rs 0) (u64vector-set! am-v rs rm) (s32vector-set! rof rs r)
              (s32vector-set! toks-v cs (vector-ref cts-v r)) (s32vector-set! pars-v cs rs)
              (u32vector-set! dp-v   cs 1) (u64vector-set! am-v cs (bitwise-ior rm cm))
              (s32vector-set! rof cs r)))
          (let ((xb (mcone-verify-cross-tree-bits am-v rof nr tot opt-sm)))
            (set! (emmu-kv-tree-state-eff-n st) tot)
            (set! (emmu-kv-tree-state-is-chain? st) #f)
            (set! (emmu-kv-tree-state-spine-len st) pre-pos)
            (emmu-kv-pack-plan-u8! st pre-pos 0)
            (values (fx= xb 0)
                    (and (fx= xb 0)
                         (make-mcone-adaptive-tree-plan
                           st nr 2 1 tot xb 'balanced-depth2
                           root-toks ridxs toks-v pars-v)))))))))

;; Unpack a `spine-draft-fn` proposal: accepts either a plain chain list
;; `(t1 t2 ...)` or `#(chain forks)` where `forks` is `((parent-slot . alt-tok) ...)`.
(def (mcone-unpack-spine-proposal raw (max-ch : :fixnum))
  (cond
   ((and (vector? raw) (fx>= (vector-length raw) 2)
         (list? (vector-ref raw 0)) (pair? (vector-ref raw 0))
         (all-nonneg-fixnums? (vector-ref raw 0)))
    (values (take-up-to (vector-ref raw 0) max-ch)
            (if (list? (vector-ref raw 1)) (vector-ref raw 1) '())))
   ((and (list? raw) (pair? raw) (all-nonneg-fixnums? raw))
    (values (take-up-to raw max-ch) '()))
   (else (values '() '()))))

;; Parametric margin-adaptive demand-driven competing-root width allocator
;; (mirrors `adaptiveRootWidth` in `MconeSessionCoherentNeuralResyncSoundness.lean`):
;; strictly preserves `2 <= min-roots <= eff-k <= desired-roots` and full competing-root
;; diversity whenever `margin-bps < compress-margin-bps` or `n-forks == 0`.
(def (mcone-adaptive-root-width
       (desired-roots : :fixnum) (min-roots : :fixnum) (slot-cap : :fixnum)
       (primary-depth : :fixnum) (margin-bps : :fixnum) (compress-margin-bps : :fixnum)
       (n-forks : :fixnum) (enabled? : :boolean)) => :fixnum
  (let ((min-k (fxmax 2 min-roots)))
    (if (fx>= primary-depth slot-cap)
      min-k
      (let* ((avail-roots (fx+ (fx- slot-cap primary-depth) 1))
             (max-fit     (fxmax min-k (fxmin desired-roots avail-roots)))
             (free-dark   (fxmax 0 (fx- (fx- slot-cap primary-depth) (fx- max-fit 1)))))
        (if (and enabled? (fx> n-forks 0) (fx>= margin-bps compress-margin-bps) (fx> n-forks free-dark))
          (let ((needed (fx- n-forks free-dark)))
            (fxmax min-k (fx- max-fit needed)))
          max-fit)))))

;; Leading-Spine Entropy-Adaptive Tree Builder (`adaptive-deep-spine` / `adaptive-fanout`):
;; Primary root `r_0` + primary speculative chain ALWAYS occupy contiguous slots
;; `[0, 1, ..., primary-depth - 1]`; optional dark-slot neural forks & competing roots follow.
(def (mcone-build-leading-spine-adaptive-plan
       (root-toks : :list) (chain : :list) (fan2 : :list)
       (deep? : :boolean) (ctx-p1 : :fixnum) (fb : :fixnum)
       dcache (pre-pos : :fixnum) (max-seq : :fixnum) (is-recurrent? : :boolean)
       (cap : :fixnum) (dpol :~ object?)
       neural-forks: (nforks : :list := '())
       margin: (margin : :flonum := 0.0)
       policy: (policy #f)
       reuse-st: (opt-st #f) rof-buf: (opt-rof #f) sm-buf: (opt-sm #f))
  (let* ((st     (if (emmu-kv-tree-state? opt-st) opt-st (make-emmu-kv-tree max-seq)))
         (toks-v (emmu-kv-tree-state-eff-tokens st))
         (pars-v (emmu-kv-tree-state-eff-parents st))
         (am-v   (emmu-kv-tree-state-ancestor-masks st))
         (dp-v   (emmu-kv-tree-state-depths st))
         (rof    (if (and (s32vector? opt-rof) (fx>= (s32vector-length opt-rof) cap))
                   opt-rof (make-s32vector cap 0)))
         (nr     (length root-toks))
         (r0     (car root-toks))
         (idx    0) (p-depth 1) (p-fan 1)
         (mtag   (if deep? 'adaptive-deep-spine 'adaptive-fanout))
         (add-node! (lambda (tok par root-i)
                      (let* ((cur idx)
                             (d   (if (fx< par 0) 0 (fx+ (u32vector-ref dp-v par) 1)))
                             (m   (if (fx< par 0)
                                    (arithmetic-shift 1 cur)
                                    (bitwise-ior (u64vector-ref am-v par) (arithmetic-shift 1 cur)))))
                        (s32vector-set! toks-v cur tok) (s32vector-set! pars-v cur par)
                        (u32vector-set! dp-v   cur d)   (u64vector-set! am-v   cur m)
                        (s32vector-set! rof    cur root-i)
                        (set! idx (fx+ cur 1))
                        cur))))
    ;; 1. Contiguous leading spine `[0, 1, ..., primary-depth - 1]`
    (add-node! r0 -1 0)
    (if deep?
      (let* ((chain-len (fxmin (length chain) (fx- cap 2))))
        (let lp ((ds (take-up-to chain chain-len)) (par 0))
          (when (and (pair? ds) (fx< idx (fx- cap 1)))
            (let ((ni (add-node! (car ds) par 0)))
              (set! p-depth (fx+ p-depth 1))
              (lp (cdr ds) ni)))))
      (begin
        (set! p-depth 2) (set! p-fan 2)
        (let ((c0 (add-node! (car fan2) 0 0)))
          (when (and (fx< (fx+ idx 2) cap) (mcone-draft-state? dcache))
            (let-values (((g1 gsrc) (mcone-draft-predict-next dcache ctx-p1 r0 (car fan2) policy: dpol)))
              (when (and (not (eq? gsrc 'none)) (fx>= g1 0))
                (add-node! g1 c0 0)
                (set! p-depth 3))))
          ;; Secondary fan-out child placed right after leading spine (`par = 0`)
          (when (fx< (fx+ idx 1) cap)
            (add-node! (cadr fan2) 0 0)))))
    ;; 2. Competing roots `r = 1 .. k-use - 1` placed FIRST after leading spine
    ;;    (optionally compressed down to `min-competing-roots >= 2` strictly on high-margin
    ;;    deep waves when validated neural Top-2 forks require dark slots).
    (let* ((rem-slots (fx- cap idx))
           (nf-cnt    (if (and deep? (pair? nforks)) (length nforks) 0))
           (comp-en?  (and deep? (object? policy) (.slot? policy 'adaptive-root-compress?)
                           (.@ policy adaptive-root-compress?) #t))
           (comp-mg   (if (and (object? policy) (.slot? policy 'fork-compress-margin-bps))
                        (as-fixnum-or (.@ policy fork-compress-margin-bps) 2500) 2500))
           (min-k     (if (and (object? policy) (.slot? policy 'min-competing-roots))
                        (fxmax 2 (as-fixnum-or (.@ policy min-competing-roots) 2)) 2))
           (mg-bps    (clamp-fixnum (inexact->exact (round (fl* (flmax 0.0 margin) 1000.0))) 0 10000))
           (k-use     (if comp-en?
                        (fxmin nr (mcone-adaptive-root-width nr min-k cap idx mg-bps comp-mg nf-cnt #t))
                        (fxmin nr (fx+ 1 (fxmax 1 rem-slots)))))
           (rts       (take-up-to root-toks k-use))
           (comp-ridxs
             (let lp ((rs (cdr rts)) (r 1) (acc '()))
               (if (or (null? rs) (fx>= idx cap))
                 (reverse acc)
                 (let ((slot (add-node! (car rs) -1 r)))
                   (lp (cdr rs) (fx+ r 1) (cons slot acc))))))
           (eff-k     (fx+ 1 (length comp-ridxs)))
           (eff-rts   (take-up-to rts eff-k))
           (ridxs     (cons 0 comp-ridxs)))
      ;; 2b. True dark-slot neural Top-2 forks grafted into slots remaining AFTER all
      ;;     `K` competing roots (`par < p-depth - 1`, `alt != primary-child`, `root-of = 0`).
      (when (and deep? (pair? nforks))
        (let lp ((fs nforks))
          (when (and (pair? fs) (fx< idx cap))
            (let ((e (car fs)))
              (when (and (pair? e) (fixnum? (car e)) (fixnum? (cdr e)))
                (let ((par (car e)) (alt (cdr e)))
                  (when (and (fx>= par 0) (fx< (fx+ par 1) p-depth)
                             (fx>= alt 0)
                             (not (fx= alt (s32vector-ref toks-v (fx+ par 1)))))
                    (add-node! alt par 0)
                    (set! p-fan (fxmax p-fan 2))))))
            (lp (cdr fs)))))
      ;; 3. Optional depth-2 children for competing roots while slots remain
      (for ((r (in-range 1 eff-k)) (rs (in-list comp-ridxs)))
        (when (fx< idx cap)
          (let ((pred (if (mcone-draft-state? dcache)
                        (let-values (((p src) (mcone-draft-predict-next dcache -1 -1 (list-ref eff-rts r) policy: dpol)))
                          (if (and (not (eq? src 'none)) (fx>= p 0)) p fb))
                        (let ((v (and (hash-table? dcache) (hash-get dcache (list-ref eff-rts r)))))
                          (if (and (fixnum? v) (fx>= v 0)) v fb)))))
            (add-node! pred rs r))))
      (let ((xb (mcone-verify-cross-tree-bits am-v rof eff-k idx opt-sm)))
        (set! (emmu-kv-tree-state-eff-n st) idx)
        (set! (emmu-kv-tree-state-is-chain? st) #f)
        (set! (emmu-kv-tree-state-spine-len st) pre-pos)
        (emmu-kv-pack-plan-u8! st pre-pos 0)
        (values (and (fx= xb 0) (fx>= eff-k 2))
                (and (fx= xb 0) (fx>= eff-k 2)
                     (make-mcone-adaptive-tree-plan
                       st eff-k p-depth p-fan idx xb mtag eff-rts ridxs toks-v pars-v)))))))

;; O(1) zero-UMA-read secondary candidate harvester: reuses the winning leaf's
;; already-extracted Top-K frontier `nft` (`< 100 ns`, `0` extra GPU reads).
(def (mcone-harvest-frontier-secondary!
       (ds : mcone-draft-state) (node-toks : :s32vector)
       (frow : :fixnum) (frontier-toks : :list)) => :boolean
  (if (and (fx>= frow 0) (fx< frow (s32vector-length node-toks))
           (pair? frontier-toks) (pair? (cdr frontier-toks)))
    (let ((tok (s32vector-ref node-toks frow))
          (t1  (car frontier-toks))
          (t2  (cadr frontier-toks)))
      (when (and (fx>= tok 0) (fx>= t2 0) (not (fx= t2 t1)))
        (mcone-draft-learn-secondary! ds tok t2))
      #t)
    #f))

;; Zero-wave, zero-allocation Multi-Row UMA Top-2 Draft Harvester:
;; Extracts `(t1, t2)` for every evaluated tree node row directly from the
;; already-computed UMA LM-head block buffers (`bv-buf`, `bi-buf`), learning
;; both primary N-gram transitions and distinct secondary fan-out candidates.
(def (mcone-harvest-wave-topk-draft!
       prog tenc (ws : mcone-scratch-workspace) (ds : mcone-draft-state)
       (ctx-p2 : :fixnum) (ctx-p1 : :fixnum)
       (node-toks : :s32vector) (node-parents : :s32vector)
       (cout : :s32vector) (tot : :fixnum)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.)) => :fixnum
  (let ((nb     (graph-tape-encoder-last-lm-nb tenc))
        (bv-buf (mcone-scratch-workspace-bv-buf ws))
        (bi-buf (mcone-scratch-workspace-bi-buf ws))
        (voc    (mcone-scratch-workspace-vocab-size ws)))
    (if (or (not (.@ dpol enable-all-node-learn?)) (fx< tot 1))
      0
      (let ((can-uma? (and (fx>= nb 1) (fx>= bv-buf 0) (fx>= bi-buf 0) (fx>= voc 2)
                           (fx<= nb (mcone-scratch-workspace-nb-cap ws))))
            (vals     (mcone-scratch-workspace-vals-buf ws))
            (idxs     (mcone-scratch-workspace-idxs-buf ws))
            (bt       (mcone-scratch-workspace-bt-buf ws))
            (bvk      (mcone-scratch-workspace-bv-buf-k ws))
            (learned  0))
        (for ((i (in-range tot)))
          (let* ((tok (s32vector-ref node-toks i))
                 (nxt (s32vector-ref cout i))
                 (par (s32vector-ref node-parents i))
                 (p1  (if (fx>= par 0) (s32vector-ref node-toks par) ctx-p1))
                 (p2  (cond
                       ((fx< par 0) ctx-p2)
                       (else
                        (let ((gp (s32vector-ref node-parents par)))
                          (if (fx>= gp 0) (s32vector-ref node-toks gp) ctx-p1))))))
            (when (and (fx>= tok 0) (fx>= nxt 0))
              (mcone-draft-learn-transition! ds p2 p1 tok nxt policy: dpol)
              (set! (mcone-draft-state-wave-learned ds)
                    (fx+ (mcone-draft-state-wave-learned ds) 1))
              (set! learned (fx+ learned 1))
              (when can-uma?
                (let ((off (fx* (fx* i nb) 4)))
                  (gpu-prog-read-f32! prog bv-buf off vals nb)
                  (gpu-prog-read-u32! prog bi-buf off idxs nb)
                  (let-values (((ok? ts _vs _mg)
                                (mcone-select-topk-unboxed! vals idxs nb voc 2 '() bt bvk)))
                    (when (and ok? (pair? ts) (pair? (cdr ts)))
                      (let ((t1 (car ts)) (t2 (cadr ts)))
                        (let ((sec (if (not (fx= t1 nxt)) t1 t2)))
                          (when (and (fx>= sec 0) (not (fx= sec nxt)))
                            (mcone-draft-learn-secondary! ds tok sec)))))))))))
        learned))))
