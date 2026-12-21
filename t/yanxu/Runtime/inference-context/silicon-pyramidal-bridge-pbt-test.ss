;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Red-Team Test Suite for RFC-0006
;;; Inference Context System (ICS — Constitutional Laws 5 & 6, REQ-ICS-1..6):
;;;   - Verifies pure GPU-agnostic `Context-C4-IR` (`compiler/stratum-graph-kv/context-algebra-ir`)
;;;   - Verifies 5-Mode `StructuralKvHitLattice` + GDN Affine Monoid (`[RED-NEG ICS-2/3/6/8/9]`, `[RED-NEG 72]`)
;;;   - Verifies Hybrid Frequency-Split 3-Level `PyramidalSuperBlockIndex` (`[RED-NEG ICS-1/7]`, `[RED-NEG 73]`)
;;;   - Verifies Parametric `500K`/`3M` Tier-1 Residency, Sealed Canonical Distributed
;;;     Softmax Reduction (`[RED-NEG ICS-10]`, `[RED-NEG 75]`), and Wait-Free CAS-COW
;;;     `ContextDecodeResonanceBus` Hysteresis + Maxwell Guard (`[RED-NEG ICS-5]`, `[RED-NEG 74]`).

(import :std/test
        (only-in :clan/poo/object .@ .o)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/hit-lattice
        :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/pyramidal-index
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/residency-resonance
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/objects
        :tao3k/kontinuum/runtime/inference-context/system
        (only-in :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/interface Feature))

(export silicon-pyramidal-bridge-pbt-test)

(def (%f32-exact-bits-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond
            ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f))))))

;; Build synthetic RoPE-rotated key matrix `[n-toks x head-dim]` where block `hot-block`
;; aligns strongly with `q-f32` on slow/NoPE semantic dims while all other blocks are
;; anti-aligned, and fast RoPE pairs rotate at full angular frequency `theta_p * t`.
(def (%make-rope-rotated-test-keys
       (n-toks : :fixnum)
       (head-dim : :fixnum)
       (rotary-dim : :fixnum)
       (rope-theta : :flonum)
       (hot-tok-start : :fixnum)
       (hot-tok-end : :fixnum))
  (let ((keys (make-f32vector (fx* n-toks head-dim) 0.0))
        (q    (make-f32vector head-dim 0.0))
        (npairs (fxquotient rotary-dim 2))
        (rdim-fl (exact->inexact rotary-dim)))
    ;; Query: diagonal (0.6, 0.6) on fast RoPE pairs + positive semantic cue on slow/NoPE dims.
    (do ((p 0 (fx+ p 1))) ((fx>= p npairs))
      (f32vector-set! q (fx* p 2) 0.6)
      (f32vector-set! q (fx+ (fx* p 2) 1) 0.6))
    (do ((d rotary-dim (fx+ d 1))) ((fx>= d head-dim))
      (f32vector-set! q d 1.0))
    ;; Keys: rotate fast RoPE pairs around circle radius 0.4; set slow/NoPE semantic dims
    ;; to +1.5 inside `[hot-tok-start, hot-tok-end)` and -1.5 outside.
    (do ((t 0 (fx+ t 1))) ((fx>= t n-toks))
      (let ((row (fx* t head-dim))
            (hot? (and (fx>= t hot-tok-start) (fx< t hot-tok-end)))
            (t-fl (exact->inexact t)))
        (do ((p 0 (fx+ p 1))) ((fx>= p npairs))
          (let* ((freq (flexpt rope-theta (fl/ (fl* -2.0 (exact->inexact p)) rdim-fl)))
                 (ang  (fl* freq t-fl))
                 (r    0.35))
            (f32vector-set! keys (fx+ row (fx* p 2)) (fl* r (flcos ang)))
            (f32vector-set! keys (fx+ row (fx+ (fx* p 2) 1)) (fl* r (flsin ang)))))
        (do ((d rotary-dim (fx+ d 1))) ((fx>= d head-dim))
          (f32vector-set! keys (fx+ row d) (if hot? 1.5 -1.5)))))
    (values keys q)))

(def silicon-pyramidal-bridge-pbt-test
  (test-suite "Runtime.InferenceContext +silicon-pyramidal-bridge PBT & Red-Team Suite"

    (test-case "REQ-ICS-1: Context-C4-IR DAG linearization, Star-Causal 3M zero-OOD & fail-closed guards"
      (let* ((anchor (create-context-ir-atom
                       "anchor-sys" +context-stratum-anchor+ 4096
                       payload: "system-contract-v1"
                       orthogonal?: #f))
             ;; Build 300 orthogonal 10K Stratum-1 regions (= 3,000,000 logical tokens!).
             (regions
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 300)
                   (reverse acc)
                   (lp (fx+ i 1)
                       (cons (create-context-ir-atom
                               (string-append "doc-" (number->string i))
                               +context-stratum-mutable+ 10000
                               parents: '("anchor-sys")
                               payload: (string-append "corpus-doc-" (number->string i))
                               orthogonal?: #t)
                             acc)))))
             (g (build-context-ir-graph (cons anchor regions) epoch: 7))
             (lin (context-ir-linearize g))
             (wire (context-ir-graph->canonical-wire g)))
        (check (context-ir-linearized-anchor-len lin) => 4096)
        (check (context-ir-linearized-total-tokens lin) => 3004096)
        ;; Theorem ICS-5: Every orthogonal region starts at `|Anchor| = 4096`, so
        ;; max RoPE pos stays `14,096 <= 131,072` (`0` RoPE OOD even at 3,004,096 tokens!).
        (check (context-ir-linearized-max-star-pos lin) => 14096)
        (check (<= (context-ir-linearized-max-star-pos lin) 131072) => #t)
        (check (hash-get (context-ir-linearized-star-causal-starts lin) "doc-299") => 4096)
        ;; Sorted deterministic wire projection.
        (check (string? wire) => #t)
        (check (> (string-length wire) 40) => #t)
        ;; Bi-temporal interval validation.
        (let ((iv (make-bitemporal-interval 10 50 1 100)))
          (check (bitemporal-interval-active-at? iv 25 50) => #t)
          (check (bitemporal-interval-active-at? iv 60 50) => #f))
        ;; Fail-closed rejection: Stratum-0 depending on Stratum-1 MUST error.
        (check-exception
          (build-context-ir-graph
            (list (create-context-ir-atom "mut" +context-stratum-mutable+ 64)
                  (create-context-ir-atom "bad-anchor" +context-stratum-anchor+ 64
                                          parents: '("mut"))))
          error?)
        ;; Fail-closed rejection: C4 dependency cycle MUST error.
        (check-exception
          (build-context-ir-graph
            (list (create-context-ir-atom "a" +context-stratum-mutable+ 64 parents: '("b"))
                  (create-context-ir-atom "b" +context-stratum-mutable+ 64 parents: '("a"))))
          error?)))

    (test-case "REQ-ICS-2/4/6: 5-Mode Structural KV-Hit Lattice, 74.2x Reorder, Causal Diff & GDN Monoid"
      (let* ((a0 (create-context-ir-atom "anchor" +context-stratum-anchor+ 4096
                                         payload: "anchor-v1" orthogonal?: #f))
             (da (create-context-ir-atom "doc-a" +context-stratum-mutable+ 100000
                                         parents: '("anchor") payload: "alpha-body"
                                         orthogonal?: #t write-set: '("mod-a")))
             (db (create-context-ir-atom "doc-b" +context-stratum-mutable+ 200000
                                         parents: '("anchor") payload: "beta-body"
                                         orthogonal?: #t write-set: '("mod-b")))
             ;; Graph 1: `[Anchor(4K), Doc_A(100K), Doc_B(200K)]`
             (g1 (build-context-ir-graph (list a0 da db) epoch: 1))
             (lin1 (context-ir-linearize g1))
             (anchor-dig (context-ir-linearized-anchor-digest lin1))
             ;; Populate cached table as materialized in Request 1 sequential order:
             ;; Anchor@0, Doc_A@4096, Doc_B@104096 (Star-Causal orthogonal).
             (cache (make-hash-table)))
        (hash-put! cache "anchor"
                   (make-ics-cached-region
                     "anchor" 0 anchor-dig (context-ir-atom-content-digest a0)
                     0 4096 #f #f +ics-tier-hot+ +ics-codec-lossless-fp-or-mla+ 0 0 #f))
        ;; Put Doc_B at origin 4096 and Doc_A at origin 204096 so Request 2 (linearized
        ;; order `[Anchor, Doc_A, Doc_B]` or swapped) has 0% non-anchor prefix overlap!
        (let ((seq1 (context-ir-linearized-sequential-starts lin1)))
          (hash-put! cache "doc-a"
                     (make-ics-cached-region
                       "doc-a" 1 anchor-dig (context-ir-atom-content-digest da)
                       (fx+ (hash-get seq1 "doc-a") 9999) 100000 #t #t
                       +ics-tier-hot+ +ics-codec-lossless-fp-or-mla+ 0 0 #f))
          (hash-put! cache "doc-b"
                     (make-ics-cached-region
                       "doc-b" 1 anchor-dig (context-ir-atom-content-digest db)
                       (fx+ (hash-get seq1 "doc-b") 9999) 200000 #t #t
                       +ics-tier-hot+ +ics-codec-lossless-fp-or-mla+ 0 0 #f)))
        ;; Theorem ICS-2c: On pure Attention backbone (`has-gdn-layers?: #f`),
        ;; structural hit recovers ALL 304,096 tokens (`74.2x` over 4,096 prefix-only!).
        (let ((plan (ics-plan-structural-hits g1 cache
                                              track: +ics-track-strict-zero-ulp+
                                              has-gdn-layers?: #f)))
          (check (ics-hit-plan-prefix-only-toks plan) => 4096)
          (check (ics-hit-plan-structural-hit-toks plan) => 304096)
          (check (ics-hit-plan-recompute-tokens plan) => 0)
          (check (> (ics-hit-plan-structural-hit-toks plan)
                    (fx* (ics-hit-plan-prefix-only-toks plan) 74)) => #t))
        ;; `[RED-NEG 72]` (F3): On hybrid GDN backbone (`has-gdn-layers?: #t`), reordered
        ;; regions MUST fail closed under default `strict-bit-zero-ulp`!
        (let ((gdn-strict-plan (ics-plan-structural-hits g1 cache
                                                         track: +ics-track-strict-zero-ulp+
                                                         has-gdn-layers?: #t)))
          (check (ics-hit-plan-structural-hit-toks gdn-strict-plan) => 4096)
          (check (ics-hit-plan-recompute-tokens gdn-strict-plan) => 300000))
        ;; `[RED-NEG ICS-2]` & `[RED-NEG ICS-3]` & `[RED-NEG ICS-9]`:
        ;; Cross-attending relocation, mismatched anchor, and quantized cold slab MUST all
        ;; fail closed under `strict-bit-zero-ulp`, while opt-in `measure-conserving-splice`
        ;; admits bounded splice!
        (let* ((cross-atom (create-context-ir-atom "cross" +context-stratum-mutable+ 1024
                                                   parents: '("anchor") payload: "cross-doc"
                                                   orthogonal?: #f))
               (cross-cache (make-ics-cached-region
                              "cross" 1 anchor-dig (context-ir-atom-content-digest cross-atom)
                              8192 1024 #f #f +ics-tier-warm+ +ics-codec-lossless-fp-or-mla+ 0 0 #f))
               (wrong-anchor-cache (make-ics-cached-region
                                     "cross" 1 "wrong-anchor-digest"
                                     (context-ir-atom-content-digest cross-atom)
                                     8192 1024 #t #t +ics-tier-hot+ +ics-codec-lossless-fp-or-mla+ 0 0 #f))
               (quant-cache (make-ics-cached-region
                              "cross" 1 anchor-dig (context-ir-atom-content-digest cross-atom)
                              4096 1024 #t #t +ics-tier-cold-folded+ +ics-codec-quantized-subbit+ 10 10 #f))
               (d-strict-cross (ics-classify-region-hit +ics-track-strict-zero-ulp+ cross-atom cross-cache
                                                        anchor-dig #f 4096 4096 #f))
               (d-optin-cross  (ics-classify-region-hit +ics-track-measure-conserving-splice+ cross-atom cross-cache
                                                        anchor-dig #f 4096 4096 #f kl-milli: 12 kl-budget-milli: 50))
               (d-wrong-anchor (ics-classify-region-hit +ics-track-strict-zero-ulp+ cross-atom wrong-anchor-cache
                                                        anchor-dig #f 4096 4096 #f))
               (d-strict-quant (ics-classify-region-hit +ics-track-strict-zero-ulp+ cross-atom quant-cache
                                                        anchor-dig #t 4096 4096 #f)))
          (check (ics-region-hit-decision-mode d-strict-cross) => 'cold-prefill)
          (check (ics-region-hit-decision-mode d-optin-cross)  => 'mode-opt-in-splice)
          (check (ics-region-hit-decision-mode d-wrong-anchor) => 'cold-prefill)
          (check (ics-region-hit-decision-mode d-strict-quant) => 'cold-prefill))
        ;; Mode 3: `O(blast_radius)` Causal Diff Splice — mutating ONLY `doc-a` preserves
        ;; `anchor` (4K) + untouched `doc-b` (200K) = 204,096 tokens!
        (let* ((da-v2 (create-context-ir-atom "doc-a" +context-stratum-mutable+ 100000
                                              parents: '("anchor") payload: "alpha-body-v2"
                                              orthogonal?: #t write-set: '("mod-a")))
               (g2 (build-context-ir-graph (list a0 da-v2 db) epoch: 2))
               (diff (context-ir-causal-diff g1 g2)))
          (check (context-ir-diff-report-anchor-intact? diff) => #t)
          (check (context-ir-diff-report-preserved-tokens diff) => 204096)
          (check (context-ir-diff-report-blast-tokens diff) => 100000))
        ;; Theorem ICS-7 & `[RED-NEG ICS-8]`: GDN Affine State-Transition Monoid `(M, B)`
        ;; is strictly associative (`(op1 ⊗ op2) ⊗ op3 == op1 ⊗ (op2 ⊗ op3)`) and strictly
        ;; non-commutative (`op1 ⊗ op2 != op2 ⊗ op1`).
        (let* ((op1 (make-ics-gdn-affine-monoid 2 (f32vector 1.0 2.0 0.0 3.0) (f32vector 1.0 -1.0)))
               (op2 (make-ics-gdn-affine-monoid 2 (f32vector 2.0 0.0 1.0 1.0) (f32vector 0.5 2.0)))
               (op3 (make-ics-gdn-affine-monoid 2 (f32vector 0.5 1.0 -1.0 2.0) (f32vector 3.0 0.0)))
               (lhs (ics-gdn-monoid-compose (ics-gdn-monoid-compose op1 op2) op3))
               (rhs (ics-gdn-monoid-compose op1 (ics-gdn-monoid-compose op2 op3)))
               (ab  (ics-gdn-monoid-compose op1 op2))
               (ba  (ics-gdn-monoid-compose op2 op1))
               (s0  (f32vector 1.5 -2.0))
               (seq-out (ics-gdn-monoid-apply op2 (ics-gdn-monoid-apply op1 s0)))
               (mon-out (ics-gdn-monoid-apply ab s0)))
          (check (fl< (ics-gdn-monoid-max-abs-diff lhs rhs) 1e-5) => #t)
          (check (fl> (ics-gdn-monoid-max-abs-diff ab ba) 1.0) => #t)
          (check (fl< (flabs (fl- (f32vector-ref seq-out 0) (f32vector-ref mon-out 0))) 1e-5) => #t)
          (check (fl< (flabs (fl- (f32vector-ref seq-out 1) (f32vector-ref mon-out 1))) 1e-5) => #t))))

    (test-case "REQ-ICS-3: Hybrid 3-Level Pyramidal Index (0 false skips, F2 tightness & 500K/3M Tier-1)"
      ;; 4,096 tokens, head-dim 128, rotary-dim 64 (decoupled RoPE + 64 NoPE dims like MLA).
      (let-values (((keys q) (%make-rope-rotated-test-keys 4096 128 64 10000.0 1024 1056)))
        (let* ((idx (ics-build-pyramidal-index keys 4096 128
                                               rotary-dim: 64
                                               rope-theta: 10000.0
                                               leaf-stride: 32
                                               mid-fanout: 16
                                               top-fanout: 4))
               (scale (fl/ 1.0 (flsqrt 128.0)))
               ;; Exact running max from hot token 1024.
               (hot-dot (let ((acc 0.0) (off (fx* 1024 128)))
                          (do ((d 0 (fx+ d 1))) ((fx>= d 128) acc)
                            (set! acc (fl+ acc (fl* (f32vector-ref q d)
                                                    (f32vector-ref keys (fx+ off d))))))))
               (running-max (fl* scale hot-dot))
               ;; Use tight margin 4.0 to exercise genuine hierarchical L2/L1/L0 pruning!
               (qres (ics-pyramidal-query-surviving idx q scale running-max margin: 4.0))
               (false-skips (ics-pyramidal-verify-zero-false-skip
                              idx keys q scale running-max qres margin: 4.0)))
          ;; ZERO false skips (`0-ULP` sound!).
          (check false-skips => 0)
          ;; Hot leaf `1024 / 32 = 32` MUST survive, and vast majority of cold leaves pruned!
          (check (and (member 32 (ics-pyramid-query-result-surviving-leaves qres)) #t) => #t)
          (check (> (ics-pyramid-query-result-pruned-leaf-count qres) 100) => #t)
          (check (< (ics-pyramid-query-result-total-evals qres)
                    (ics-pyramid-query-result-flat-leaf-count qres)) => #t)
          ;; F2 (`[RED-NEG ICS-7]`): On a wide Level-1 block `[0, 512)` where fast RoPE pairs
          ;; complete multiple 360-degree rotations, Hybrid 2D Radial Norm + Centroid-Ball
          ;; MUST be strictly tighter than naive full-dim Axis-Aligned Box!
          (let* ((l1-node0 (vector-ref (ics-pyramid-index-level-one idx) 0))
                 (box-ub (ics-node-axis-box-upper-bound keys 128 0 512 q))
                 (q-fast (let* ((fp (ics-pyramid-index-fast-pair-indices idx))
                                (nf (u32vector-length fp))
                                (v  (make-f32vector nf 0.0)))
                           (do ((i 0 (fx+ i 1))) ((fx>= i nf) v)
                             (let* ((p (u32vector-ref fp i))
                                    (qx (f32vector-ref q (fx* p 2)))
                                    (qy (f32vector-ref q (fx+ (fx* p 2) 1))))
                               (f32vector-set! v i (flsqrt (fl+ (fl* qx qx) (fl* qy qy))))))))
                 (q-slow-norm (let* ((sd (ics-pyramid-index-slow-dim-indices idx))
                                     (ns (u32vector-length sd))
                                     (sq 0.0))
                                (do ((i 0 (fx+ i 1))) ((fx>= i ns) (flsqrt sq))
                                  (let ((qv (f32vector-ref q (u32vector-ref sd i))))
                                    (set! sq (fl+ sq (fl* qv qv)))))))
                 (hyb-ub (ics-node-hybrid-upper-bound idx l1-node0 q q-fast q-slow-norm)))
            (check (fl< hyb-ub box-ub) => #t))))
      ;; Theorem ICS-1c: `3,000,000` tokens -> `93,750` flat vs `732` pyramidal (`> 128x`).
      (let-values (((flat l2 pyr) (ics-pyramidal-estimate-three-million-evals 3000000 4 16)))
        (check flat => 93750)
        (check l2   => 92)
        (check pyr  => 732)
        (check (< (fx* pyr 128) flat) => #t))
      ;; Theorem ICS-3: Parametric `500K` (`< 512 MiB`) and `3M` (`< 1 GiB`) Tier-1 residency.
      (let ((t1-500k (ics-compute-tier-one-bytes 25 1024 5 16384 500000 4096 2048))
            (t1-3m   (ics-compute-tier-one-bytes 25 1024 5 16384 3000000 4096 2048))
            (naive-500k (ics-compute-naive-flat-kv-bytes 25 5 500000 4096)))
        (check (< t1-500k 536870912) => #t)
        (check (< t1-3m 1073741824) => #t)
        (check (< (* t1-500k 120) naive-500k) => #t)))

    (test-case "REQ-ICS-5/6: Sealed Canonical Distributed Reduction, Wait-Free Resonance & Feature POO"
      ;; F5 (`[RED-NEG ICS-10]` & `[RED-NEG 75]`): Bit-exact across all arrival permutations
      ;; and fail-closed rejection of stale-epoch / wrong-digest shards.
      (let* ((t0 (make-ics-shard-partial-tile 0 "dig-abc" 9 3.2 4.5 (f32vector 1.25 -0.75 2.0 0.5)))
             (t1 (make-ics-shard-partial-tile 1 "dig-abc" 9 2.8 3.1 (f32vector -0.5 1.75 0.25 1.1)))
             (t2 (make-ics-shard-partial-tile 2 "dig-abc" 9 3.7 6.2 (f32vector 2.1 0.3 -1.4 0.9)))
             (stale (make-ics-shard-partial-tile 3 "dig-abc" 8 9.9 9.9 (f32vector 9.0 9.0 9.0 9.0)))
             (wrong-dig (make-ics-shard-partial-tile 4 "dig-xyz" 9 9.9 9.9 (f32vector 9.0 9.0 9.0 9.0)))
             (r-perm-a (ics-reduce-distributed-softmax-tiles "dig-abc" 9 (list t2 stale t0 t1 wrong-dig)))
             (r-perm-b (ics-reduce-distributed-softmax-tiles "dig-abc" 9 (list t1 t2 wrong-dig t0 stale))))
        (check (ics-distributed-reduce-result-admitted-count r-perm-a) => 3)
        (check (ics-distributed-reduce-result-rejected-count r-perm-a) => 2)
        (check (ics-distributed-reduce-result-canonical-order r-perm-a) => '(0 1 2))
        (check (ics-distributed-reduce-result-canonical-order r-perm-b) => '(0 1 2))
        (check (%f32-exact-bits-equal?
                 (ics-distributed-reduce-result-out-f32 r-perm-a)
                 (ics-distributed-reduce-result-out-f32 r-perm-b)) => #t))
      ;; REQ-ICS-5 (`[RED-NEG ICS-5]` & `[RED-NEG 74]` & Theorem 13):
      ;; Zero hysteresis (`50 >= 50`) MUST fail closed at creation.
      (check-exception
        (create-ics-resonance-bus "anchor-dig" fold-thresh: 50 promote-thresh: 50)
        error?)
      (let* ((bus (create-ics-resonance-bus "anchor-dig"
                                            verify-track: +ics-track-strict-zero-ulp+
                                            fold-thresh: 25 promote-thresh: 75))
             ;; Deadband hold (`25 < 50 < 75`) preserves tier without thrash.
             (d1 (ics-resonance-bus-step! bus "doc-1" 50 100 500))
             ;; Maxwell guard (`observer 900 > savings 200`) blocks even hot score 99!
             (d2 (ics-resonance-bus-step! bus "doc-1" 99 900 200))
             ;; Valid hot promotion (`90 >= 75`, `observer 100 <= savings 800`).
             (d3 (ics-resonance-bus-step! bus "doc-1" 90 100 800))
             ;; Valid cold fold (`10 <= 25`, `observer 100 <= savings 800`).
             (d4 (ics-resonance-bus-step! bus "doc-1" 10 100 800))
             (snap (ics-resonance-bus-snapshot bus)))
        (check (ics-resonance-decision-action d1) => 'deadband-hold)
        (check (ics-resonance-decision-next-tier d1) => +ics-tier-warm+)
        (check (ics-resonance-decision-action d2) => 'maxwell-blocked)
        (check (ics-resonance-decision-next-tier d2) => +ics-tier-warm+)
        (check (ics-resonance-decision-action d3) => 'promote)
        (check (ics-resonance-decision-next-tier d3) => +ics-tier-hot+)
        (check (ics-resonance-decision-action d4) => 'fold)
        (check (ics-resonance-decision-next-tier d4) => +ics-tier-cold-folded+)
        ;; Theorem 13: CAS-COW publication preserves immutable `anchor-digest` & `verify-track`.
        (check (ics-resonance-snapshot-anchor-digest snap) => "anchor-dig")
        (check (ics-resonance-snapshot-verify-track snap) => +ics-track-strict-zero-ulp+)
        (check (ics-resonance-snapshot-epoch snap) => 5))
      ;; Yuanxu POO Feature refinement check + pure-Scheme IEEE-754 F16/F32 bridge checks.
      (check (fl< (flabs (fl- (ics-f16-bits->flonum #x3C00) 1.0)) 1e-6) => #t)
      (check (fl< (flabs (fl- (ics-f16-bits->flonum #xC000) -2.0)) 1e-6) => #t)
      (check (fl< (flabs (fl- (ics-u32-bits->f32 #x3F800000) 1.0)) 1e-6) => #t)
      (let* ((refined ((.@ Feature refine) (.o)))
             (exports (.@ refined pyramidal-index)))
        (check (.@ exports feature) => 'pyramidal-index)
        (check (.@ (.@ InferenceContextSystem. ir) agent-leak-count) => 0)
        (check (.@ (.@ InferenceContextSystem. hits) hit-modes) => 5)
        (check (.@ InferenceContextSystem. pyramidal-index) => SiliconPyramidalIndex.)
        (check (.@ exports silicon) => SiliconPyramidalBridge.)))))
