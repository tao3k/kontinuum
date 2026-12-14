;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/hit-lattice
;;;
;;; Five-Mode Structural KV-Hit Lattice & Associative GDN State-Transition Monoid
;;; (RFC-0006 Constitutional Law 6, REQ-ICS-2, REQ-ICS-4, REQ-ICS-6):
;;;   - Mode 0 (`mode-prefix`): C4 ancestor_emission exact contiguous prefix.
;;;   - Mode 1A-Star (`mode-star-causal`): C4 Star-Causal orthogonal mount pinned
;;;     at canonical origin `p_start = |Anchor|` (`0%` non-anchor prefix overlap,
;;;     `0-ULP` exact wrt Star-Causal, zero RoPE OOD even at `3,000,000` tokens!).
;;;   - Mode 1B (`mode-opt-in-splice`): Explicit opt-in `measure-conserving-splice`
;;;     within `kl-milli <= kl-budget-milli` (strictly rejected fail-closed under
;;;     default `strict-bit-zero-ulp`, `[RED-NEG ICS-2]`).
;;;   - Mode 2 (`mode-commutative-reorder`): C4 canonical content-digest sibling
;;;     isomorphism (`[Anchor, B, A]` vs `[Anchor, A, B]` -> 100% hit on Attn;
;;;     fails closed under strict mode on non-commutative hybrid GDN, `[RED-NEG 72]`).
;;;   - Mode 3 (`mode-causal-diff-splice`): `O(blast_radius)` causal diff splice
;;;     preserving untouched orthogonal sibling slabs.
;;;   - Mode 4 (`mode-capsule-trace-jit`): Cross-session `<= 2 KiB` Lemma Capsule /
;;;     `< 256 B` Byzantine Trace-JIT hit (`0%` prefix & `0%` doc overlap).

(import :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "../../ics-types.ss")

(export
  ics-star-causal-offset-invariant?
  ics-admit-cold-slab-codec?
  ics-classify-region-hit
  ics-plan-structural-hits
  ics-plan-causal-diff-hits
  ics-gdn-monoid-identity
  ics-gdn-monoid-apply
  ics-gdn-monoid-compose
  ics-gdn-monoid-max-abs-diff)

;; Theorem ICS-2a & ICS-5b: exact signed relative-offset invariance under
;; relocation `p0 -> p1` for intra-region pairs `(i, j)` and Star-Causal anchor.
(def (ics-star-causal-offset-invariant?
       (p0 : :fixnum) (p1 : :fixnum) (i : :fixnum) (j : :fixnum)) => :boolean
  (fx= (fx- (fx+ p1 i) (fx+ p1 j))
       (fx- (fx+ p0 i) (fx+ p0 j))))

;; Falsification F4 (`[RED-NEG ICS-9]`):
;; Default `strict-bit-zero-ulp` admits ONLY `lossless-fp-or-mla` cold slabs.
;; Quantized cold slabs require explicit opt-in `measure-conserving-splice`
;; bounded by `(max-eps-k-milli, max-eps-v-milli)`.
(def (ics-admit-cold-slab-codec?
       (track : :symbol)
       (codec : :symbol)
       (eps-k-milli : :fixnum)
       (eps-v-milli : :fixnum)
       max-eps-k-milli: (max-eps-k-milli 50)
       max-eps-v-milli: (max-eps-v-milli 50)) => :boolean
  (cond
   ((eq? codec +ics-codec-lossless-fp-or-mla+) #t)
   ((eq? track +ics-track-strict-zero-ulp+) #f)
   ((eq? track +ics-track-measure-conserving-splice+)
    (and (fx<= eps-k-milli max-eps-k-milli)
         (fx<= eps-v-milli max-eps-v-milli)))
   (else #f)))

;; Mirrors Lean 4 `classifyRegionHit` (`RuntimeLatticePyramidalAndResonanceBridge.lean`)
;; 1-to-1, enforcing F1, F3, F4, `[RED-NEG ICS-2/3/6/8/9]`, and `[RED-NEG 72]`.
(def (ics-classify-region-hit
       (track : :symbol)
       (atom : context-ir-atom)
       cached
       (anchor-digest : :string)
       (prefix-aligned? : :boolean)
       (target-star-pos : :fixnum)
       (target-seq-pos : :fixnum)
       (has-gdn-layers? : :boolean)
       untouched-by-diff?: (untouched-by-diff? #f)
       kl-milli: (kl-milli 0)
       kl-budget-milli: (kl-budget-milli 50)
       max-eps-k-milli: (max-eps-k-milli 50)
       max-eps-v-milli: (max-eps-v-milli 50))
  => ics-region-hit-decision
  (using (a atom :- context-ir-atom)
    (cond
     ((or (fx<= a.token-len 0) (not cached))
      (make-ics-region-hit-decision
        a.id 'cold-prefill 0 a.token-len target-star-pos -1 #t 'uncached-or-empty))
     (else
      (using (c cached :- ics-cached-region)
        (let* ((anchor-ok? (string=? c.anchor-digest anchor-digest))
               (digest-ok? (and (string=? c.content-digest a.content-digest)
                                (fx= c.token-len a.token-len)))
               (codec-ok?  (ics-admit-cold-slab-codec?
                             track c.codec c.eps-k-milli c.eps-v-milli
                             max-eps-k-milli: max-eps-k-milli
                             max-eps-v-milli: max-eps-v-milli))
               (reordered? (not (fx= c.origin-pos target-seq-pos))))
          (cond
           ;; Mismatched content or rejected cold codec -> check Mode 4 capsule or cold.
           ((or (not digest-ok?) (not codec-ok?))
            (if (and c.has-capsule? codec-ok?)
              (make-ics-region-hit-decision
                a.id 'mode-capsule-trace-jit a.token-len 0 target-star-pos c.origin-pos
                #t 'capsule-local-zero-ulp-verify)
              (make-ics-region-hit-decision
                a.id 'cold-prefill 0 a.token-len target-star-pos c.origin-pos #t
                (if (not codec-ok?) 'strict-quantized-cold-rejected 'content-mismatch))))
           ;; Mode 0: Contiguous C4 ancestor prefix match.
           ((and anchor-ok? prefix-aligned?)
            (make-ics-region-hit-decision
              a.id 'mode-prefix a.token-len 0 target-seq-pos c.origin-pos
              #t 'c4-ancestor-prefix))
           ;; `[RED-NEG ICS-3]`: Mismatched Stratum-0 anchor cannot mount Mode 1/2/3.
           ((not anchor-ok?)
            (if c.has-capsule?
              (make-ics-region-hit-decision
                a.id 'mode-capsule-trace-jit a.token-len 0 target-star-pos c.origin-pos
                #t 'cross-session-capsule)
              (make-ics-region-hit-decision
                a.id 'cold-prefill 0 a.token-len target-star-pos c.origin-pos
                #t 'anchor-digest-mismatch)))
           ;; Mode 1A-Star & Mode 2: C4 Star-Causal orthogonal region (`p_start = |Anchor|`).
           ((and a.orthogonal? c.orthogonal? c.star-causal?)
            (if reordered?
              ;; `[RED-NEG 72]` / F3: non-commutative hybrid GDN sequential reorder fails closed
              ;; under strict track unless explicitly opted into `measure-conserving-splice`.
              (if has-gdn-layers?
                (if (and (eq? track +ics-track-measure-conserving-splice+)
                         (fx<= kl-milli kl-budget-milli))
                  (make-ics-region-hit-decision
                    a.id 'mode-opt-in-splice a.token-len 0 target-star-pos c.origin-pos
                    #f 'opt-in-gdn-monoid-splice)
                  (make-ics-region-hit-decision
                    a.id 'cold-prefill 0 a.token-len target-star-pos c.origin-pos
                    #t 'strict-gdn-non-commutative-rejected))
                (make-ics-region-hit-decision
                  a.id 'mode-commutative-reorder a.token-len 0 target-star-pos c.origin-pos
                  #t 'star-causal-commutative-isomorphism))
              (make-ics-region-hit-decision
                a.id 'mode-star-causal a.token-len 0 target-star-pos c.origin-pos
                #t 'star-causal-orthogonal-mount)))
           ;; Mode 3: `O(blast_radius)` untouched orthogonal sibling under causal diff.
           ((and untouched-by-diff? a.orthogonal? c.orthogonal?)
            (make-ics-region-hit-decision
              a.id 'mode-causal-diff-splice a.token-len 0 target-star-pos c.origin-pos
              #t 'causal-diff-untouched-slab))
           ;; Mode 4: Cross-session lemma capsule / Trace-JIT structural hit.
           (c.has-capsule?
            (make-ics-region-hit-decision
              a.id 'mode-capsule-trace-jit a.token-len 0 target-star-pos c.origin-pos
              #t 'lemma-capsule-hit))
           ;; Mode 1B: Non-orthogonal cross-attending relocation (`[RED-NEG ICS-2]`):
           ;; STRICTLY rejected under default `strict-bit-zero-ulp`.
           ((and (eq? track +ics-track-measure-conserving-splice+)
                 (fx<= kl-milli kl-budget-milli))
            (make-ics-region-hit-decision
              a.id 'mode-opt-in-splice a.token-len 0 target-seq-pos c.origin-pos
              #f 'opt-in-delta-rope-splice))
           (else
            (make-ics-region-hit-decision
              a.id 'cold-prefill 0 a.token-len target-seq-pos c.origin-pos
              #t 'strict-non-orthogonal-rejected)))))))))

(def (%increment-mode-count (ht :~ hash-table?) (mode : :symbol)) => :void
  (hash-put! ht mode (fx+ (or (hash-get ht mode) 0) 1)))

(def (ics-plan-structural-hits
       (graph : context-ir-graph)
       (cached-table :~ hash-table?)
       track: (track +ics-track-strict-zero-ulp+)
       has-gdn-layers?: (has-gdn-layers? #f)
       untouched-set: (untouched-set #f)
       kl-milli: (kl-milli 0)
       kl-budget-milli: (kl-budget-milli 50))
  => ics-hit-plan
  (let* ((lin (context-ir-linearize graph))
         (atoms (context-ir-graph-atoms graph))
         (anchor-dig (context-ir-linearized-anchor-digest lin))
         (star-starts (context-ir-linearized-star-causal-starts lin))
         (seq-starts (context-ir-linearized-sequential-starts lin))
         (decisions '())
         (mode-ht (make-hash-table))
         (still-prefix? #t)
         (prefix-toks 0)
         (struct-hit-toks 0)
         (recomp-toks 0))
    (for-each
      (lambda (id)
        (let* ((atom (hash-get atoms id))
               (cached (hash-get cached-table id))
               (t-star (or (hash-get star-starts id) 0))
               (t-seq  (or (hash-get seq-starts id) 0))
               (this-prefix?
                 (and still-prefix?
                      cached
                      (string=? (ics-cached-region-anchor-digest cached) anchor-dig)
                      (string=? (ics-cached-region-content-digest cached)
                                (context-ir-atom-content-digest atom))
                      (fx= (ics-cached-region-origin-pos cached) t-seq)
                      (ics-admit-cold-slab-codec?
                        track
                        (ics-cached-region-codec cached)
                        (ics-cached-region-eps-k-milli cached)
                        (ics-cached-region-eps-v-milli cached))))
               (untouched? (and untouched-set (hash-get untouched-set id) #t))
               (dec (ics-classify-region-hit
                      track atom cached anchor-dig this-prefix?
                      t-star t-seq has-gdn-layers?
                      untouched-by-diff?: untouched?
                      kl-milli: kl-milli
                      kl-budget-milli: kl-budget-milli)))
          (if this-prefix?
            (set! prefix-toks (fx+ prefix-toks (context-ir-atom-token-len atom)))
            (set! still-prefix? #f))
          (set! struct-hit-toks (fx+ struct-hit-toks (ics-region-hit-decision-hit-tokens dec)))
          (set! recomp-toks (fx+ recomp-toks (ics-region-hit-decision-recompute-tokens dec)))
          (%increment-mode-count mode-ht (ics-region-hit-decision-mode dec))
          (set! decisions (cons dec decisions))))
      (context-ir-linearized-ordered-ids lin))
    (let ((mode-alist '()))
      (hash-for-each (lambda (k v) (set! mode-alist (cons (cons k v) mode-alist))) mode-ht)
      (make-ics-hit-plan
        track
        anchor-dig
        (context-ir-linearized-root-digest lin)
        (reverse decisions)
        (context-ir-linearized-total-tokens lin)
        struct-hit-toks
        prefix-toks
        recomp-toks
        (context-ir-linearized-max-star-pos lin)
        mode-alist))))

;; Mode 3 convenience planner: computes `context-ir-causal-diff` between `old-graph`
;; and `new-graph`, marks untouched atoms, and produces an `ics-hit-plan`.
(def (ics-plan-causal-diff-hits
       (old-graph : context-ir-graph)
       (new-graph : context-ir-graph)
       (cached-table :~ hash-table?)
       track: (track +ics-track-strict-zero-ulp+)
       has-gdn-layers?: (has-gdn-layers? #f))
  => ics-hit-plan
  (let* ((diff (context-ir-causal-diff old-graph new-graph))
         (untouched-ht (make-hash-table)))
    (for-each (lambda (id) (hash-put! untouched-ht id #t))
              (context-ir-diff-report-unaffected-ids diff))
    (ics-plan-structural-hits
      new-graph cached-table
      track: track
      has-gdn-layers?: has-gdn-layers?
      untouched-set: untouched-ht)))

;; --- Associative GDN Affine State-Transition Monoid `(M, B)` (Theorem ICS-7, F3) ---

(def (ics-gdn-monoid-identity (dim : :fixnum)) => ics-gdn-affine-monoid
  (let ((m (make-f32vector (fx* dim dim) 0.0))
        (b (make-f32vector dim 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i dim))
      (f32vector-set! m (fx+ (fx* i dim) i) 1.0))
    (make-ics-gdn-affine-monoid dim m b)))

;; Apply `Phi(s) = s * M + B` where `s` is row vector of length `dim`.
(def (ics-gdn-monoid-apply
       (op : ics-gdn-affine-monoid) (state-f32 : :f32vector)) => :f32vector
  (using (o op :- ics-gdn-affine-monoid)
    (let* ((d o.dim)
           (out (make-f32vector d 0.0)))
      (do ((j 0 (fx+ j 1))) ((fx>= j d) out)
        (let ((acc (f32vector-ref o.b-f32 j)))
          (do ((i 0 (fx+ i 1))) ((fx>= i d))
            (set! acc (fl+ acc (fl* (f32vector-ref state-f32 i)
                                    (f32vector-ref o.m-f32 (fx+ (fx* i d) j))))))
          (f32vector-set! out j acc))))))

;; Associative composition `(M1, B1) ⊗ (M2, B2) = (M1 * M2, B1 * M2 + B2)`.
(def (ics-gdn-monoid-compose
       (op1 : ics-gdn-affine-monoid)
       (op2 : ics-gdn-affine-monoid)) => ics-gdn-affine-monoid
  (using ((a op1 :- ics-gdn-affine-monoid)
          (b op2 :- ics-gdn-affine-monoid))
    (unless (fx= a.dim b.dim)
      (error "ics-gdn-monoid-compose: dimension mismatch" a.dim b.dim))
    (let* ((d a.dim)
           (m-out (make-f32vector (fx* d d) 0.0))
           (b-out (make-f32vector d 0.0)))
      (do ((i 0 (fx+ i 1))) ((fx>= i d))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (let ((acc 0.0))
            (do ((k 0 (fx+ k 1))) ((fx>= k d))
              (set! acc (fl+ acc (fl* (f32vector-ref a.m-f32 (fx+ (fx* i d) k))
                                      (f32vector-ref b.m-f32 (fx+ (fx* k d) j))))))
            (f32vector-set! m-out (fx+ (fx* i d) j) acc))))
      (do ((j 0 (fx+ j 1))) ((fx>= j d))
        (let ((acc (f32vector-ref b.b-f32 j)))
          (do ((k 0 (fx+ k 1))) ((fx>= k d))
            (set! acc (fl+ acc (fl* (f32vector-ref a.b-f32 k)
                                    (f32vector-ref b.m-f32 (fx+ (fx* k d) j))))))
          (f32vector-set! b-out j acc)))
      (make-ics-gdn-affine-monoid d m-out b-out))))

(def (ics-gdn-monoid-max-abs-diff
       (op1 : ics-gdn-affine-monoid)
       (op2 : ics-gdn-affine-monoid)) => :flonum
  (using ((a op1 :- ics-gdn-affine-monoid)
          (b op2 :- ics-gdn-affine-monoid))
    (let ((mx 0.0)
          (mn (f32vector-length a.m-f32))
          (bn (f32vector-length a.b-f32)))
      (do ((i 0 (fx+ i 1))) ((fx>= i mn))
        (set! mx (flmax mx (flabs (fl- (f32vector-ref a.m-f32 i)
                                       (f32vector-ref b.m-f32 i))))))
      (do ((i 0 (fx+ i 1))) ((fx>= i bn) mx)
        (set! mx (flmax mx (flabs (fl- (f32vector-ref a.b-f32 i)
                                       (f32vector-ref b.b-f32 i)))))))))
