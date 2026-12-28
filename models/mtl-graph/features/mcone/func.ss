;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/func
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Pure functional-first planning, online speculative draft cache, depth-2
;;; multi-root `EMUU-KV` `1120B` forest builder, generalized monotonic
;;; `n_acc in {1, 2}` compaction, root scoring, and Tier-1 native Lean 4 FFI
;;; 8-bit proof-frame certification. Built on Gerbil stdlib (`:std/list/list`,
;;; `:std/iter`), `:clan/poo` policy prototypes, and `models/mtl-graph/func.ss`.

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
        "./types.ss")

(export
  make-mcone-draft-cache
  mcone-draft-cache-predict
  mcone-draft-cache-learn!
  mcone-resolve-spec-children
  mcone-score-best-root
  mcone-build-depth2-plan
  mcone-prepare-depth2-promotion!
  mcone-certify-speculative-round)

(declare (block) (standard-bindings) (extended-bindings))

;; 8-bit obligation dependency vector for Tier-1 Lean 4 `FormalProofKernelCap.`:
;;   0: round-idx >= 0
;;   1: root-count >= 2 & all unique
;;   2: depth-2 wave slots (2*K <= hardware-cap) or bounded cold bootstrap
;;   3: pairwise cross-tree attention bitmask leakage == 0
;;   4: zero-seed forwarding & zero-blit lazy-checkpoint invariant
;;   5: repulsion envelope (<= 2, 0 prompt bloat, 0 repulsion seeds, alpha in [1.0,2.5])
;;   6: exact dual-commit (`n_acc = 2` on hit, `1` on miss) lockstep & `post_ro = 0`
;;   7: valid winner & non-empty digest-chain predecessor
(def %mcone-spec-obl-deps '(1 2 4 8 16 32 64 128))

;; Zero-GPU pure-Scheme online speculative draft cache (`root-tok -> child-tok`).
(def (make-mcone-draft-cache) (make-hash-table))

(def (mcone-draft-cache-predict cache (root-tok : :fixnum) (fallback-tok : :fixnum)) => :fixnum
  (let ((v (and (hash-table? cache) (hash-get cache root-tok))))
    (if (and (fixnum? v) (fx>= v 0)) v fallback-tok)))

(def (mcone-draft-cache-learn! cache (root-tok : :fixnum) (next-tok : :fixnum))
  (when (and (hash-table? cache) (fx>= root-tok 0) (fx>= next-tok 0))
    (hash-put! cache root-tok next-tok))
  cache)

;; Pure functional draft proposal resolution for competing roots.
(def (mcone-resolve-spec-children (ri : :fixnum) (root-toks : :list) (root-vals : :list)
                                  cache child-draft-fn) => :list
  (let* ((k   (length root-toks))
         (fb  (if (and (pair? root-toks) (pair? (cdr root-toks))) (cadr root-toks) (car root-toks)))
         (raw (and (procedure? child-draft-fn) (child-draft-fn ri root-toks root-vals cache))))
    (if (and (list? raw) (fx= (length raw) k))
      raw
      (map (lambda (rt) (mcone-draft-cache-predict cache rt fb)) root-toks))))

;; Pure functional root selection using stdlib `for/fold` + `in-indexed` + `memv`.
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

;; Build a native Multi-Root Depth-2 Speculative `EMUU-KV` `1120B` forest plan:
;;   - Roots `0 .. K-1`: `parent[r] = -1`, `depth[r] = 0`, `mask[r] = 1 << r`
;;   - Speculative children `K .. 2K-1`: `parent[K+r] = r`, `depth[K+r] = 1`,
;;     `mask[K+r] = (1 << r) | (1 << (K+r))`
;; Hardware ceiling is read directly from the `:clan/poo` `policy` prototype.
;; Returns `(values ok? st total-nodes cross-tree-bits)`.
(def (mcone-build-depth2-plan
       (root-toks : :list) (child-toks : :list)
       (pre-pos : :fixnum) (max-seq : :fixnum) (is-recurrent? : :boolean)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.))
  (let* ((cap (mcone-policy-slot-cap policy is-recurrent?))
         (nr  (length root-toks))
         (tot (fx* 2 nr)))
    (if (or (fx< nr 2) (not (fx= (length child-toks) nr)) (fx> tot cap)
            (fx< pre-pos 0) (fx>= (fx+ pre-pos tot) max-seq)
            (not (fx= (count-unique-fixnums root-toks) nr))
            (not (all-nonneg-fixnums? root-toks))
            (not (all-nonneg-fixnums? child-toks)))
      (values #f #f tot -1)
      (let* ((st     (make-emmu-kv-tree max-seq))
             (toks-v (emmu-kv-tree-state-eff-tokens st))
             (pars-v (emmu-kv-tree-state-eff-parents st))
             (am-v   (emmu-kv-tree-state-ancestor-masks st))
             (dp-v   (emmu-kv-tree-state-depths st)))
        (for ((rt (in-list root-toks)) (ct (in-list child-toks)) (r (in-range nr)))
          (let ((ci (fx+ nr r))
                (rm (arithmetic-shift 1 r))
                (cm (arithmetic-shift 1 (fx+ nr r))))
            (s32vector-set! toks-v r  rt)
            (s32vector-set! pars-v r  -1)
            (u32vector-set! dp-v   r  0)
            (u64vector-set! am-v   r  rm)
            (s32vector-set! toks-v ci ct)
            (s32vector-set! pars-v ci r)
            (u32vector-set! dp-v   ci 1)
            (u64vector-set! am-v   ci (bitwise-ior rm cm))))
        (let ((xb (for/fold (acc 0) ((r1 (in-range nr)))
                    (let ((t1 (bitwise-ior (u64vector-ref am-v r1)
                                           (u64vector-ref am-v (fx+ nr r1)))))
                      (for/fold (acc2 acc) ((r2 (in-range (fx+ r1 1) nr)))
                        (let ((t2 (bitwise-ior (u64vector-ref am-v r2)
                                               (u64vector-ref am-v (fx+ nr r2)))))
                          (if (zero? (bitwise-and t1 t2)) acc2 (fx+ acc2 1))))))))
          (set! (emmu-kv-tree-state-eff-n st) tot)
          (set! (emmu-kv-tree-state-is-chain? st) #f)
          (set! (emmu-kv-tree-state-spine-len st) pre-pos)
          (emmu-kv-pack-plan-u8! st pre-pos 0)
          (values (fx= xb 0) st tot xb))))))

;; Generalized monotonic promotion planning (`n_acc in {1, 2}`):
;;   - Hit:  `acc = [w, K + w]` (`acc[0] < acc[1]`, `needs-compact? = #t`, `spine + 2`)
;;   - Miss: `acc = [w]` (`needs-compact? = (w > 0)`, `spine + 1`)
(def (mcone-prepare-depth2-promotion!
       (st : emmu-kv-tree-state) (root-count : :fixnum)
       (win-root-idx : :fixnum) (spec-hit? : :boolean) (pre-pos : :fixnum))
  (let ((effn (emmu-kv-tree-state-eff-n st)))
    (if (or (fx< root-count 2) (not (fx= effn (fx* 2 root-count)))
            (fx< win-root-idx 0) (fx>= win-root-idx root-count) (fx< pre-pos 0))
      (values #f 0 #f '())
      (let ((acc-v (emmu-kv-tree-state-acc-nodes st)))
        (if spec-hit?
          (let ((c-idx (fx+ root-count win-root-idx)))
            (u32vector-set! acc-v 0 win-root-idx)
            (u32vector-set! acc-v 1 c-idx)
            (set! (emmu-kv-tree-state-spine-len st) (fx+ pre-pos 2))
            (emmu-kv-pack-plan-u8! st pre-pos 2)
            (values #t 2 #t (list win-root-idx c-idx)))
          (let ((ncmp? (fx> win-root-idx 0)))
            (u32vector-set! acc-v 0 win-root-idx)
            (set! (emmu-kv-tree-state-spine-len st) (fx+ pre-pos 1))
            (emmu-kv-pack-plan-u8! st pre-pos 1)
            (values #t 1 ncmp? (list win-root-idx))))))))

;; Discharge all 8 `LazyCheckpointSpecRollout` Lean 4 obligations via Tier-1
;; `FormalProofKernelCap.` (`close-pending-mask` + chained `128-bit` digest).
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
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.))
  (let* ((cap      (mcone-policy-slot-cap policy is-recurrent?))
         (fm       (:- (.@ policy cert-mask) :fixnum))
         (mrep-cap (:- (.@ policy max-repulsions) :fixnum))
         (slots-ok (and (fx>= wave-nodes 2) (fx<= wave-nodes cap)
                        (or (not depth2-round?) (fx= wave-nodes (fx* 2 root-count)))))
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
         (len-ok?  (if depth2-round?
                     (fx= committed-len (if spec-hit? 2 1))
                     (fx>= committed-len 1)))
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
