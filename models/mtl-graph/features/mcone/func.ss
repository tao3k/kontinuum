;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/func
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Pure functional-first planning, online speculative draft cache, depth-2 &
;;; entropy-adaptive variable-depth `EMUU-KV` `1120B` forest builders, exact
;;; longest-matching-prefix subtree verification, generalized monotonic
;;; `n_acc in [1 .. D]` compaction, root scoring, and Tier-1 native Lean 4 FFI
;;; 8-bit proof-frame certification.

(import :std/list/list
        :std/iter
        (only-in :clan/poo/object .@ object?)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-attest-digest)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "../../func.ss"
        "./types.ss"
        "./draft.ss")

(export
  make-mcone-draft-cache
  mcone-draft-cache-predict
  mcone-draft-cache-learn!
  mcone-resolve-spec-children
  mcone-score-best-root
  mcone-build-depth2-plan
  mcone-prepare-depth2-promotion!
  mcone-build-adaptive-tree-plan
  mcone-verify-winning-subtree-prefix
  mcone-prepare-adaptive-promotion!
  mcone-certify-speculative-round)

(declare (block) (standard-bindings) (extended-bindings))

(def %mcone-spec-obl-deps '(1 2 4 8 16 32 64 128))

;; Legacy compatibility 1-level bigram cache (`root-tok -> child-tok`).
(def (make-mcone-draft-cache) (make-hash-table))

(def (mcone-draft-cache-predict cache (root-tok : :fixnum) (fallback-tok : :fixnum)) => :fixnum
  (cond
   ((mcone-draft-state? cache)
    (let-values (((p src) (mcone-draft-predict-next cache -1 -1 root-tok)))
      (if (and (not (eq? src 'none)) (fx>= p 0)) p fallback-tok)))
   ((hash-table? cache)
    (let ((v (hash-get cache root-tok)))
      (if (and (fixnum? v) (fx>= v 0)) v fallback-tok)))
   (else fallback-tok)))

(def (mcone-draft-cache-learn! cache (root-tok : :fixnum) (next-tok : :fixnum))
  (cond
   ((mcone-draft-state? cache)
    (mcone-draft-learn-transition! cache -1 -1 root-tok next-tok))
   ((and (hash-table? cache) (fx>= root-tok 0) (fx>= next-tok 0))
    (hash-put! cache root-tok next-tok)))
  cache)

;; Pure functional draft proposal resolution for competing roots.
(def (mcone-resolve-spec-children (ri : :fixnum) (root-toks : :list) (root-vals : :list)
                                  cache child-draft-fn
                                  ctx-p2: (ctx-p2 : :fixnum := -1)
                                  ctx-p1: (ctx-p1 : :fixnum := -1)) => :list
  (let* ((k   (length root-toks))
         (fb  (if (and (pair? root-toks) (pair? (cdr root-toks))) (cadr root-toks) (car root-toks)))
         (raw (and (procedure? child-draft-fn) (child-draft-fn ri root-toks root-vals cache))))
    (if (and (list? raw) (fx= (length raw) k))
      raw
      (map (lambda (rt)
             (if (mcone-draft-state? cache)
               (let-values (((p src) (mcone-draft-predict-next cache ctx-p2 ctx-p1 rt)))
                 (if (and (not (eq? src 'none)) (fx>= p 0)) p fb))
               (mcone-draft-cache-predict cache rt fb)))
           root-toks))))

;; Pure functional root selection using stdlib `for/fold` + `memv`.
(def (mcone-score-best-root (root-toks : :list) (root-vals : :list)
                            cout vout (rhist : :list)
                            (gamma : :flonum) (rpen : :flonum)) => :fixnum
  (let ((vrv (list->vector root-vals)))
    (cdr (for/fold (best (cons -1.0e30 0)) ((rt (in-list root-toks)) (r (in-range (length root-toks))))
           (let* ((pt (s32vector-ref cout r))
                  (pv (f32vector-ref vout r))
                  (rh (fx+ (if (memv rt rhist) 1 0) (if (memv pt rhist) 1 0)))
                  (sc (fl- (fl+ (vector-ref vrv r) (fl* gamma pv))
                           (fl* rpen (exact->inexact rh)))))
             (if (fl> sc (car best)) (cons sc r) best))))))

;; Pairwise cross-tree ancestor bitmask isolation verifier (`0` = fully isolated).
(def (%verify-cross-tree-bits (am-v : :u64vector) (root-of : :s32vector)
                              (k-use : :fixnum) (tot : :fixnum)) => :fixnum
  (let ((sm (make-u64vector k-use 0)))
    (for ((i (in-range tot)))
      (let ((r (s32vector-ref root-of i)))
        (when (and (fx>= r 0) (fx< r k-use))
          (u64vector-set! sm r (bitwise-ior (u64vector-ref sm r) (u64vector-ref am-v i))))))
    (for/fold (acc 0) ((r1 (in-range k-use)))
      (let ((m1 (u64vector-ref sm r1)))
        (for/fold (acc2 acc) ((r2 (in-range (fx+ r1 1) k-use)))
          (if (zero? (bitwise-and m1 (u64vector-ref sm r2))) acc2 (fx+ acc2 1)))))))

;; Build a balanced Multi-Root Depth-2 Speculative `EMUU-KV` `1120B` forest plan.
(def (mcone-build-depth2-plan
       (root-toks : :list) (child-toks : :list)
       (pre-pos : :fixnum) (max-seq : :fixnum) (is-recurrent? : :boolean)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.)
       reuse-st: (opt-st #f))
  (let* ((cap (mcone-policy-slot-cap policy is-recurrent?))
         (nr  (length root-toks))
         (tot (fx* 2 nr)))
    (if (or (fx< nr 2) (not (fx= (length child-toks) nr)) (fx> tot cap)
            (fx< pre-pos 0) (fx>= (fx+ pre-pos tot) max-seq)
            (not (fx= (count-unique-fixnums root-toks) nr))
            (not (all-nonneg-fixnums? root-toks))
            (not (all-nonneg-fixnums? child-toks)))
      (values #f #f tot -1)
      (let* ((st     (if (emmu-kv-tree-state? opt-st) opt-st (make-emmu-kv-tree max-seq)))
             (toks-v (emmu-kv-tree-state-eff-tokens st))
             (pars-v (emmu-kv-tree-state-eff-parents st))
             (am-v   (emmu-kv-tree-state-ancestor-masks st))
             (dp-v   (emmu-kv-tree-state-depths st))
             (rof    (make-s32vector tot 0)))
        (for ((rt (in-list root-toks)) (ct (in-list child-toks)) (r (in-range nr)))
          (let ((ci (fx+ nr r))
                (rm (arithmetic-shift 1 r))
                (cm (arithmetic-shift 1 (fx+ nr r))))
            (s32vector-set! toks-v r  rt) (s32vector-set! pars-v r  -1)
            (u32vector-set! dp-v   r  0)  (u64vector-set! am-v   r  rm) (s32vector-set! rof r r)
            (s32vector-set! toks-v ci ct) (s32vector-set! pars-v ci r)
            (u32vector-set! dp-v   ci 1)  (u64vector-set! am-v   ci (bitwise-ior rm cm))
            (s32vector-set! rof ci r)))
        (let ((xb (%verify-cross-tree-bits am-v rof nr tot)))
          (set! (emmu-kv-tree-state-eff-n st) tot)
          (set! (emmu-kv-tree-state-is-chain? st) #f)
          (set! (emmu-kv-tree-state-spine-len st) pre-pos)
          (emmu-kv-pack-plan-u8! st pre-pos 0)
          (values (fx= xb 0) st tot xb))))))

;; Entropy-Adaptive Variable-Depth Multi-Root Speculative Tree Builder:
;;   - High confidence (`margin >= deep-thr` & draft chain len >= 2):
;;     Depth-`D` (`<= 4` GDN / `<= 6` Attn) primary spine + `K >= 2` competing roots.
;;   - Medium confidence (`margin >= fan-thr` & 2 distinct fan-out children):
;;     2 competing children under `r_0` + competing roots & optional grandchild.
;;   - High entropy (or explicit `child-draft-fn`): balanced `K x 2` multi-root tree.
;; Returns `(values ok? adaptive-plan)`.
(def (mcone-build-adaptive-tree-plan
       (root-toks : :list) (root-vals : :list) (margin : :flonum)
       (ctx-p2 : :fixnum) (ctx-p1 : :fixnum)
       dcache (pre-pos : :fixnum) (max-seq : :fixnum) (is-recurrent? : :boolean)
       policy: (policy :~ object? := MconeAdaptiveTreePolicy.)
       round-idx: (ri : :fixnum := 0)
       child-draft-fn: (child-fn #f)
       reuse-st: (opt-st #f))
  (let* ((cap       (mcone-policy-slot-cap policy is-recurrent?))
         (dcap      (fxmin (mcone-policy-depth-cap policy is-recurrent?)
                           (as-fixnum-or (.@ policy max-spec-depth) 4)))
         (nr        (length root-toks))
         (adaptive? (and (.@ policy adaptive-tree?) (not (procedure? child-fn)) #t))
         (dpol      (if (object? (.@ policy draft-policy)) (.@ policy draft-policy) MconeDraftPredictorPolicy.))
         (deep-thr  (as-flonum-or (.@ policy deep-margin-thresh) 2.5))
         (fan-thr   (as-flonum-or (.@ policy fanout-margin-thresh) 1.2)))
    (if (or (fx< nr 2) (fx< pre-pos 0) (fx>= (fx+ pre-pos cap) max-seq)
            (not (fx= (count-unique-fixnums root-toks) nr))
            (not (all-nonneg-fixnums? root-toks)))
      (values #f #f)
      (let* ((st     (if (emmu-kv-tree-state? opt-st) opt-st (make-emmu-kv-tree max-seq)))
             (toks-v (emmu-kv-tree-state-eff-tokens st))
             (pars-v (emmu-kv-tree-state-eff-parents st))
             (am-v   (emmu-kv-tree-state-ancestor-masks st))
             (dp-v   (emmu-kv-tree-state-depths st))
             (rof    (make-s32vector cap 0))
             (r0     (car root-toks))
             (fb     (cadr root-toks))
             (chain  (if (and adaptive? (mcone-draft-state? dcache) (fx>= dcap 3))
                       (mcone-draft-propose-chain dcache ctx-p2 ctx-p1 r0 (fx- dcap 1) policy: dpol)
                       '()))
             (fan2   (if (and adaptive? (mcone-draft-state? dcache))
                       (mcone-draft-propose-fanout dcache ctx-p2 ctx-p1 r0 fb policy: dpol)
                       '()))
             (deep?  (and adaptive? (fl>= margin deep-thr) (fx>= (length chain) 2)))
             (fan?   (and adaptive? (not deep?) (fl>= margin fan-thr) (fx>= (length fan2) 2))))
        (if (not (or deep? fan?))
          ;; Balanced Depth-2 multi-root path (exact backward compatibility).
          (let* ((k-use (fxmin nr (quotient cap 2)))
                 (rts   (take-up-to root-toks k-use))
                 (rvs   (take-up-to root-vals k-use))
                 (cts   (mcone-resolve-spec-children ri rts rvs dcache child-fn
                                                     ctx-p2: ctx-p2 ctx-p1: ctx-p1)))
            (let-values (((ok? st2 tot xb)
                          (mcone-build-depth2-plan
                            rts cts pre-pos max-seq is-recurrent? policy: policy reuse-st: st)))
              (values ok?
                      (and ok?
                           (make-mcone-adaptive-tree-plan
                             st2 k-use 2 1 tot xb 'balanced-depth2 rts
                             (emmu-kv-tree-state-eff-tokens st2)
                             (emmu-kv-tree-state-eff-parents st2))))))
          ;; Entropy-adaptive Deep-Spine or Fan-Out topology (strictly K >= 2 roots).
          (let* ((chain-len (if deep? (fxmin (length chain) (fx- cap 2)) 0))
                 (k-use     (if deep?
                              (fxmin nr (fxmax 2 (fx- cap chain-len)))
                              (fxmin nr (fxmax 2 (fx- cap 2)))))
                 (rts       (take-up-to root-toks k-use))
                 (idx       k-use)
                 (p-depth   1)
                 (p-fan     1)
                 (mtag      (if deep? 'adaptive-deep-spine 'adaptive-fanout))
                 (add-node! (lambda (tok par root-i)
                              (let ((d (fx+ (u32vector-ref dp-v par) 1))
                                    (m (bitwise-ior (u64vector-ref am-v par) (arithmetic-shift 1 idx))))
                                (s32vector-set! toks-v idx tok)
                                (s32vector-set! pars-v idx par)
                                (u32vector-set! dp-v   idx d)
                                (u64vector-set! am-v   idx m)
                                (s32vector-set! rof    idx root-i)
                                (let ((cur idx))
                                  (set! idx (fx+ idx 1))
                                  cur)))))
            (for ((rt (in-list rts)) (r (in-range k-use)))
              (s32vector-set! toks-v r rt) (s32vector-set! pars-v r -1)
              (u32vector-set! dp-v   r 0)  (u64vector-set! am-v   r (arithmetic-shift 1 r))
              (s32vector-set! rof    r r))
            (if deep?
              (begin
                (let lp ((ds (take-up-to chain chain-len)) (par 0))
                  (when (and (pair? ds) (fx< idx cap))
                    (let ((ni (add-node! (car ds) par 0)))
                      (set! p-depth (fx+ p-depth 1))
                      (lp (cdr ds) ni))))
                ;; Fill any remaining slots with depth-1 children on secondary roots.
                (for ((r (in-range 1 k-use)))
                  (when (fx< idx cap)
                    (let* ((rt (list-ref rts r))
                           (ct (mcone-draft-cache-predict dcache rt fb)))
                      (add-node! ct r r)))))
              (begin
                (set! p-depth 2)
                (set! p-fan 2)
                (let ((c0 (add-node! (car fan2) 0 0))
                      (_c1 (add-node! (cadr fan2) 0 0)))
                  ;; Optional depth-2 grandchild under primary fan-out child `c0` if slots allow.
                  (when (and (fx< idx cap) (mcone-draft-state? dcache))
                    (let-values (((g1 gsrc) (mcone-draft-predict-next dcache ctx-p1 r0 (car fan2) policy: dpol)))
                      (when (and (not (eq? gsrc 'none)) (fx>= g1 0))
                        (add-node! g1 c0 0)
                        (set! p-depth 3))))
                  (for ((r (in-range 1 k-use)))
                    (when (fx< idx cap)
                      (let* ((rt (list-ref rts r))
                             (ct (mcone-draft-cache-predict dcache rt fb)))
                        (add-node! ct r r)))))))
            (let ((xb (%verify-cross-tree-bits am-v rof k-use idx)))
              (set! (emmu-kv-tree-state-eff-n st) idx)
              (set! (emmu-kv-tree-state-is-chain? st) #f)
              (set! (emmu-kv-tree-state-spine-len st) pre-pos)
              (emmu-kv-pack-plan-u8! st pre-pos 0)
              (values (fx= xb 0)
                      (and (fx= xb 0)
                           (make-mcone-adaptive-tree-plan
                             st k-use p-depth p-fan idx xb mtag rts toks-v pars-v))))))))))

;; Exact lossless prefix verification on any adaptive tree:
;; walks strictly monotonic descendants `c > cur` where `parent[c] == cur` and
;; `tok[c] == cout[cur]`. Returns `(values acc-path promoted-toks leaf-idx next-tok)`.
(def (mcone-verify-winning-subtree-prefix
       (plan : mcone-adaptive-tree-plan) (win-root-idx : :fixnum) (cout : :s32vector))
  (let ((toks-v (mcone-adaptive-tree-plan-node-tokens plan))
        (pars-v (mcone-adaptive-tree-plan-node-parents plan))
        (tot    (mcone-adaptive-tree-plan-total-nodes plan)))
    (let lp ((cur win-root-idx) (acc (list win-root-idx))
             (ptoks (list (s32vector-ref toks-v win-root-idx))))
      (let ((want (s32vector-ref cout cur)))
        (let find-child ((c (fx+ cur 1)))
          (cond
           ((fx>= c tot)
            (values (reverse acc) (reverse ptoks) cur want))
           ((and (fx= (s32vector-ref pars-v c) cur)
                 (fx= (s32vector-ref toks-v c) want))
            (lp c (cons c acc) (cons want ptoks)))
           (else (find-child (fx+ c 1)))))))))

;; Generalized monotonic promotion planning for any verified `acc-path` (`n_acc in [1 .. D]`).
(def (mcone-prepare-adaptive-promotion!
       (st : emmu-kv-tree-state) (acc-path : :list) (pre-pos : :fixnum))
  (let ((effn  (emmu-kv-tree-state-eff-n st))
        (n-acc (length acc-path)))
    (if (or (fx< n-acc 1) (fx> n-acc effn) (fx< pre-pos 0))
      (values #f 0 #f)
      (let ((acc-v (emmu-kv-tree-state-acc-nodes st)))
        (let lp ((xs acc-path) (i 0) (prev -1) (ncmp? #f))
          (if (null? xs)
            (begin
              (set! (emmu-kv-tree-state-spine-len st) (fx+ pre-pos n-acc))
              (emmu-kv-pack-plan-u8! st pre-pos n-acc)
              (values #t n-acc (or ncmp? (fx> n-acc 1))))
            (let ((nid (car xs)))
              (if (or (not (fixnum? nid)) (fx<= nid prev) (fx>= nid effn))
                (values #f 0 #f)
                (begin
                  (u32vector-set! acc-v i nid)
                  (lp (cdr xs) (fx+ i 1) nid (or ncmp? (not (fx= nid i)))))))))))))

;; Legacy depth-2 promotion helper kept 100% compatible via `mcone-prepare-adaptive-promotion!`.
(def (mcone-prepare-depth2-promotion!
       (st : emmu-kv-tree-state) (root-count : :fixnum)
       (win-root-idx : :fixnum) (spec-hit? : :boolean) (pre-pos : :fixnum))
  (let ((effn (emmu-kv-tree-state-eff-n st)))
    (if (or (fx< root-count 2) (not (fx= effn (fx* 2 root-count)))
            (fx< win-root-idx 0) (fx>= win-root-idx root-count) (fx< pre-pos 0))
      (values #f 0 #f '())
      (let ((path (if spec-hit? (list win-root-idx (fx+ root-count win-root-idx)) (list win-root-idx))))
        (let-values (((ok? n-acc ncmp?) (mcone-prepare-adaptive-promotion! st path pre-pos)))
          (values ok? n-acc ncmp? (if ok? path '())))))))

;; Discharge all 8 Lean 4 obligations via Tier-1 `FormalProofKernelCap.`
;; (`close-pending-mask` + chained `128-bit` digest) for both depth-2 and
;; variable-depth adaptive speculative rounds (`committed-len in [1 .. D]`).
(def (mcone-certify-speculative-round
       (round-idx : :fixnum) (root-count : :fixnum) (unique-roots : :fixnum)
       (wave-nodes : :fixnum) (is-recurrent? : :boolean)
       (cross-bits : :fixnum) (warm-entry? : :boolean) (forwarded-round? : :boolean)
       (lazy-cp? : :boolean) (healthy-blits : :fixnum)
       (round-seed-waves : :fixnum) (repulsion-seed-waves : :fixnum)
       (repulsions-used : :fixnum) (max-repulsions : :fixnum)
       (repulsed-now? : :boolean) (alpha-bps : :fixnum) (added-prompt-toks : :fixnum)
       (depth2-round? : :boolean) (spec-hit? : :boolean)
       (pre-pos : :fixnum) (committed-len : :fixnum) (post-pos : :fixnum)
       (post-ro : :fixnum) (win-idx : :fixnum) (prev-digest : :string)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.)
       max-prefix-depth: (max-d : :fixnum := 2))
  (let* ((cap      (mcone-policy-slot-cap policy is-recurrent?))
         (dcap     (mcone-policy-depth-cap policy is-recurrent?))
         (fm       (:- (.@ policy cert-mask) :fixnum))
         (mrep-cap (:- (.@ policy max-repulsions) :fixnum))
         (adapt?   (fx> max-d 2))
         (slots-ok (and (fx>= wave-nodes 2) (fx<= wave-nodes cap)
                        (if (and depth2-round? (not adapt?))
                          (fx= wave-nodes (fx* 2 root-count))
                          (fx>= wave-nodes root-count))))
         (seed-ok? (and (fx= repulsion-seed-waves 0)
                        (or (not forwarded-round?) (fx= round-seed-waves 0))
                        (or (not warm-entry?) (fx= round-seed-waves 0))
                        (or (not lazy-cp?) (fx= healthy-blits 0))
                        (fx<= round-seed-waves 1)))
         (rep-ok?  (and (fx<= max-repulsions mrep-cap)
                        (fx<= repulsions-used max-repulsions)
                        (fx= added-prompt-toks 0)
                        (or (not repulsed-now?)
                            (and (fx>= alpha-bps 100) (fx<= alpha-bps 250)))))
         (len-ok?  (cond
                    (adapt?
                     (and (fx>= committed-len 1)
                          (fx<= committed-len (fxmin max-d dcap))
                          (if spec-hit? (fx>= committed-len 2) (fx= committed-len 1))))
                    (depth2-round?
                     (fx= committed-len (if spec-hit? 2 1)))
                    (else (fx>= committed-len 1))))
         (disch    (fxior (if (fx>= round-idx 0) 1 0)
                          (if (and (fx>= root-count 2) (fx= unique-roots root-count)) 2 0)
                          (if slots-ok 4 0)
                          (if (fx= cross-bits 0) 8 0)
                          (if seed-ok? 16 0)
                          (if rep-ok? 32 0)
                          (if (and len-ok? (fx= post-pos (fx+ pre-pos committed-len))
                                   (fx= post-ro 0))
                            64 0)
                          (if (and (fx>= win-idx 0) (fx< win-idx root-count)
                                   (fx> (string-length prev-digest) 0))
                            128 0)))
         (pk?      (and (active-formal-proof-kernel-capability) #t))
         (pend     (if pk? (formal-proof-kernel-pending-mask %mcone-spec-obl-deps fm) fm))
         (cert     (if pk?
                     (formal-proof-kernel-close-pending-mask fm fm pend disch)
                     (if (fx= (fxand disch pend) pend) fm 0)))
         (ok?      (fx= cert fm))
         (msg      (string-append "spec-mcone|prev=" prev-digest
                                  "|r=" (number->string round-idx)
                                  "|k=" (number->string root-count)
                                  "|n=" (number->string wave-nodes)
                                  "|hit=" (if spec-hit? "1" "0")
                                  "|clen=" (number->string committed-len)
                                  "|blits=" (number->string healthy-blits)
                                  "|pre=" (number->string pre-pos)
                                  "|post=" (number->string post-pos)
                                  "|win=" (number->string win-idx)
                                  "|cert=" (number->string cert)))
         (dig      (if ok? (if pk? (formal-proof-kernel-attest-digest msg) msg) "")))
    (values ok? cert dig)))
