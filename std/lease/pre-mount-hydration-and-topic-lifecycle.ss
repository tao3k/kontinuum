;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-12a..12d`: Pre-Mount Zero-Eviction Cold
;;; Hydration & Departed-Cut Reclamation, Free-Topic Live Chat Worker Automatic
;;; Expand/Remove, Deterministic Universal Base-Core Calibration & Online
;;; Cross-Topic Stable-Core Promotion, and Prefix-Pre-Advanced `M >= 3`
;;; Closed-Set Multi-Hole Coalescing
;;; (`std/lease/pre-mount-hydration-and-topic-lifecycle.ss`).
;;;
;;; Formal Grounding:
;;;   - Pure Lean 4 (`LeanPoo.C4.VerifiedOrder` + `LeanPoo.Proof.Patch`):
;;;     `dev/proofs/lean/InferenceContextSystem/PreMountColdHydrationAndTopicLifecycleSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint` (`IcsRegistry` 64/64, 8 mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsPreMountColdHydrationAndTopicLifecycleSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def .@ .has? .mix)
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy)

(export
  +nd12-q16-one+
  +nd12-max-tree-nodes+
  +nd12-max-union-shortlist+
  +nd12-default-shift-thresh-q16+
  +nd12-default-neighbor-thresh-q16+
  +nd12-default-min-promo-scopes+
  (struct-out nd12-lifecycle-config)
  TopicLifecyclePolicy.
  nd12-resolve-lifecycle-config
  nd12-pre-mount-hydrate-admissible?
  nd12-departed-cut-reclaim-admissible?
  nd12-topic-jaccard-q16
  nd12-topic-shift-remove-admissible?
  nd12-topic-recall-expand-admissible?
  nd12-calibration-advise-exact?
  nd12-base-core-promotion-admissible?
  nd12-prefix-preadvance-coalesce-admissible?
  nd12-prefix-preadvance-waves-saved
  nd12-extract-prompt-signature-hashes
  nd12-signature-jaccard-q16
  nd12-signature-primary-topic-hash)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd12-q16-one+                    65536)
(def +nd12-max-tree-nodes+             64)
(def +nd12-max-union-shortlist+        64)
(def +nd12-default-shift-thresh-q16+   13107) ;; ~20% Jaccard overlap
(def +nd12-default-neighbor-thresh-q16+ 16384) ;; 25% Jaccard overlap
(def +nd12-default-min-promo-scopes+   3)

(defstruct nd12-lifecycle-config
  ((topic-shift-jaccard-q16         : :fixnum)
   (topic-neighbor-jaccard-q16      : :fixnum)
   (base-core-promo-min-scopes      : :fixnum)
   (pre-mount-max-reclaim-per-layer : :fixnum)
   (pre-mount-max-fill-per-layer    : :fixnum)
   (enable-pre-mount-hydrate?       : :boolean)
   (enable-free-topic-lifecycle?    : :boolean)
   (enable-online-base-promo?       : :boolean)
   (enable-prefix-preadvance?       : :boolean))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Declarative POO Prototype Extending `ExpertBaseCorePolicy.`
;; ============================================================================

(.def (TopicLifecyclePolicy. @ ExpertBaseCorePolicy.)
  topic-shift-jaccard-q16:         +nd12-default-shift-thresh-q16+
  topic-neighbor-jaccard-q16:      +nd12-default-neighbor-thresh-q16+
  base-core-promo-min-scopes:      +nd12-default-min-promo-scopes+
  pre-mount-max-reclaim-per-layer: 8
  pre-mount-max-fill-per-layer:    12
  enable-pre-mount-hydrate?:       #t
  enable-free-topic-lifecycle?:    #t
  enable-online-base-promo?:       #t
  enable-prefix-preadvance?:       #t)

(def (nd12-resolve-lifecycle-config policy) => nd12-lifecycle-config
  (let* ((eff   (if (and policy (not (eq? policy TopicLifecyclePolicy.)))
                  (.mix policy TopicLifecyclePolicy.)
                  TopicLifecyclePolicy.))
         (sh-t  (if (.has? eff topic-shift-jaccard-q16) (:- (.@ eff topic-shift-jaccard-q16) :fixnum) +nd12-default-shift-thresh-q16+))
         (nb-t  (if (.has? eff topic-neighbor-jaccard-q16) (:- (.@ eff topic-neighbor-jaccard-q16) :fixnum) +nd12-default-neighbor-thresh-q16+))
         (mp    (if (.has? eff base-core-promo-min-scopes) (:- (.@ eff base-core-promo-min-scopes) :fixnum) +nd12-default-min-promo-scopes+))
         (mr    (if (.has? eff pre-mount-max-reclaim-per-layer) (:- (.@ eff pre-mount-max-reclaim-per-layer) :fixnum) 8))
         (mf    (if (.has? eff pre-mount-max-fill-per-layer) (:- (.@ eff pre-mount-max-fill-per-layer) :fixnum) 12))
         (pm?   (if (.has? eff enable-pre-mount-hydrate?) (and (.@ eff enable-pre-mount-hydrate?) #t) #t))
         (ft?   (if (.has? eff enable-free-topic-lifecycle?) (and (.@ eff enable-free-topic-lifecycle?) #t) #t))
         (pr?   (if (.has? eff enable-online-base-promo?) (and (.@ eff enable-online-base-promo?) #t) #t))
         (pa?   (if (.has? eff enable-prefix-preadvance?) (and (.@ eff enable-prefix-preadvance?) #t) #t)))
    (make-nd12-lifecycle-config
      (fxmax 0 (fxmin +nd12-q16-one+ sh-t))
      (fxmax 0 (fxmin +nd12-q16-one+ nb-t))
      (fxmax 1 mp)
      (fxmax 0 mr)
      (fxmax 0 mf)
      pm? ft? pr? pa?)))

;; ============================================================================
;; 2. Bit-Identical Lean 4 Admission Guards (`ND-12a..12d`)
;; ============================================================================

;; `ND-12a`: Pre-mount zero-eviction cold hydration guard (runs BEFORE prefill Layer 0).
(def (nd12-pre-mount-hydrate-admissible?
       (cut-admitted? : :boolean)
       (same-mounted-cut? : :boolean)
       (tenant-match? : :boolean)
       (epoch-match? : :boolean)
       (branch-match? : :boolean)
       (defeated? : :boolean)
       (stale-in-cut : :fixnum)
       (base-cap : :fixnum)
       (cap-per-layer : :fixnum)
       (live-before : :fixnum)
       (fill-count : :fixnum)) => :boolean
  (and cut-admitted?
       (not same-mounted-cut?)
       (fx= stale-in-cut 0)
       tenant-match?
       epoch-match?
       branch-match?
       (not defeated?)
       (fx>= base-cap 0)
       (fx<= base-cap cap-per-layer)
       (fx>= live-before 0)
       (fx>= fill-count 0)
       (fx<= (fx+ live-before fill-count) cap-per-layer)))

;; `ND-12a`: Departed-cut `:gerbil-ascent` reclamation guard (strictly protects Base-Core & incoming cut).
(def (nd12-departed-cut-reclaim-admissible?
       (slot-idx : :fixnum)
       (base-cap : :fixnum)
       (cap-per-layer : :fixnum)
       (floor-count : :fixnum)
       (prev-cut-digest : :integer)
       (incoming-cut-digest : :integer)
       (in-incoming-cut? : :boolean)
       (inflight? : :boolean)) => :boolean
  (and (not (= prev-cut-digest 0))
       (not (= prev-cut-digest incoming-cut-digest))
       (fx<= base-cap slot-idx)
       (fx< slot-idx cap-per-layer)
       (fx<= floor-count slot-idx)
       (not in-incoming-cut?)
       (not inflight?)))

;; `ND-12b`: Fixed-point Q16 Jaccard overlap (`[0 .. 65536]`).
(def (nd12-topic-jaccard-q16 (inter-count : :fixnum) (union-count : :fixnum)) => :fixnum
  (if (or (fx<= union-count 0) (fx<= inter-count 0))
    0
    (fxmin +nd12-q16-one+ (fxquotient (fx* inter-count +nd12-q16-one+) union-count))))

;; `ND-12b`: Automatic `:gerbil-ascent` topic-shift Remove guard.
(def (nd12-topic-shift-remove-admissible?
       (prev-topic-hash : :integer)
       (curr-topic-hash : :integer)
       (saved-lcp-toks : :fixnum)
       (jaccard-q16 : :fixnum)
       (shift-thresh-q16 : :fixnum)
       (tenant-match? : :boolean)
       (slot-match? : :boolean)) => :boolean
  (and tenant-match?
       slot-match?
       (not (= prev-topic-hash 0))
       (not (= prev-topic-hash curr-topic-hash))
       (or (fx= saved-lcp-toks 0)
           (fx< jaccard-q16 shift-thresh-q16))))

;; `ND-12b`: Automatic tenant/slot/epoch-fenced topic-recall Expand guard.
(def (nd12-topic-recall-expand-admissible?
       (cand-tenant : :integer)
       (req-tenant : :integer)
       (cand-slot : :fixnum)
       (req-slot : :fixnum)
       (cand-epoch : :fixnum)
       (live-epoch : :fixnum)
       (jaccard-q16 : :fixnum)
       (neigh-thresh-q16 : :fixnum)
       (exact-topic-match? : :boolean)
       (base-cap : :fixnum)
       (cap-per-layer : :fixnum)
       (live-before : :fixnum)) => :boolean
  (and (= cand-tenant req-tenant)
       (fx= cand-slot req-slot)
       (fx= cand-epoch live-epoch)
       (or exact-topic-match? (fx>= jaccard-q16 neigh-thresh-q16))
       (fx>= base-cap 0)
       (fx<= base-cap cap-per-layer)
       (fx>= live-before 0)
       (fx< live-before cap-per-layer)))

;; `ND-12c`: Exact targeted Base-Core warm slice-advise accounting (`2 * L * B_base`).
(def (nd12-calibration-advise-exact?
       (n-layers : :fixnum)
       (base-cap : :fixnum)
       (advised-slices : :fixnum)) => :boolean
  (and (fx>= n-layers 0)
       (fx>= base-cap 0)
       (fx= advised-slices (fx* 2 (fx* n-layers base-cap)))))

;; `ND-12c`: Online cross-topic Base-Core promotion guard (never touches immutable floor anchors).
(def (nd12-base-core-promotion-admissible?
       (distinct-scopes : :fixnum)
       (min-promo-scopes : :fixnum)
       (slot-idx : :fixnum)
       (floor-count : :fixnum)
       (base-cap : :fixnum)
       (cap-per-layer : :fixnum)
       (cand-stability : :fixnum)
       (victim-stability : :fixnum)
       (last-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)
       (pinned-wave : :fixnum)
       (next-wave : :fixnum)
       (tenant-match? : :boolean)
       (digest-match? : :boolean)) => :boolean
  (and tenant-match?
       digest-match?
       (fx> min-promo-scopes 0)
       (fx>= distinct-scopes min-promo-scopes)
       (fx<= floor-count slot-idx)
       (fx< slot-idx base-cap)
       (fx<= base-cap cap-per-layer)
       (fx> cand-stability victim-stability)
       (fx<= last-gpu-epoch completed-epoch)
       (fx< pinned-wave next-wave)))

;; `ND-12d`: Prefix-pre-advanced `M >= 3` closed-set coalescing guard (`1 + sum_suf <= 64`).
(def (nd12-prefix-preadvance-coalesce-admissible?
       (n-holes : :fixnum)
       (shared-prefix-len : :fixnum)
       (sum-suffix-len : :fixnum)
       (union-toks : :fixnum)
       (pos0 : :fixnum)
       (max-seq : :fixnum)
       (stale-in-cut : :fixnum)
       (has-rec? : :boolean)
       (has-ple? : :boolean)) => :boolean
  (and (fx>= n-holes 3)
       (fx>= shared-prefix-len 2)
       (fx> (fx+ shared-prefix-len sum-suffix-len) +nd12-max-tree-nodes+)
       (fx<= (fx+ 1 sum-suffix-len) +nd12-max-tree-nodes+)
       (fx>= union-toks 2)
       (fx<= union-toks +nd12-max-union-shortlist+)
       (fx< (fx+ pos0 (fx+ shared-prefix-len sum-suffix-len)) max-seq)
       (fx= stale-in-cut 0)
       (not has-rec?)
       (not has-ple?)))

(def (nd12-prefix-preadvance-waves-saved (n-holes : :fixnum)) => :fixnum
  (if (fx>= n-holes 2) (fx- n-holes 2) 0))

;; ============================================================================
;; 3. Pure Deterministic Zero-LLM Prompt Topic-Signature Extractor (`ND-12b`)
;; ============================================================================

(def (%nd12-fnv64-lower (s : :string) (lo : :fixnum) (hi : :fixnum)) => :integer
  (let ((mask #xFFFFFFFFFFFFFFFF))
    (let lp ((i lo) (h #xCBF29CE484222325))
      (if (fx>= i hi)
        h
        (let* ((b0 (char->integer (string-ref s i)))
               (b  (if (and (fx>= b0 65) (fx<= b0 90)) (fx+ b0 32) b0)))
          (lp (fx+ i 1) (bitwise-and (* (bitwise-xor h b) #x100000001B3) mask)))))))

(def (%nd12-word-char? (c : :char)) => :boolean
  (let ((b (char->integer c)))
    (or (and (fx>= b 48) (fx<= b 57))
        (and (fx>= b 65) (fx<= b 90))
        (and (fx>= b 97) (fx<= b 122))
        (fx>= b 128))))

;; Extract the last user-turn span if chat wire framing `\x01;user\x02;` is present.
(def (%nd12-last-user-span-start (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i (fx- n 1)))
      (cond ((fx< i 0) 0)
            ((fx= (char->integer (string-ref s i)) 2) (fx+ i 1))
            (else (lp (fx- i 1)))))))

;; Deterministic, zero-LLM content-word 64-bit hash set (up to 32 unique tokens).
;; Filters tokens shorter than 4 chars and common chat role markers.
(def (nd12-extract-prompt-signature-hashes (prompt-text : :string)
                                           max-tokens: (max-tokens : :fixnum := 32)) => :list
  (let* ((n     (string-length prompt-text))
         (start (%nd12-last-user-span-start prompt-text))
         (seen  (make-hash-table))
         (out   '())
         (cnt   0))
    (let lp ((i start) (wstart -1))
      (if (or (fx>= cnt max-tokens) (fx> i n))
        (reverse out)
        (let ((in-w? (and (fx< i n) (%nd12-word-char? (string-ref prompt-text i)))))
          (cond
            ((and in-w? (fx< wstart 0))
             (lp (fx+ i 1) i))
            ((and (not in-w?) (fx>= wstart 0))
             (let ((wlen (fx- i wstart)))
               (when (fx>= wlen 4)
                 (let ((h (%nd12-fnv64-lower prompt-text wstart i)))
                   (unless (hash-ref seen h #f)
                     (hash-put! seen h #t)
                     (set! out (cons h out))
                     (set! cnt (fx+ cnt 1))))))
             (lp (fx+ i 1) -1))
            (else
             (lp (fx+ i 1) wstart))))))))

(def (nd12-signature-jaccard-q16 (sig-a : :list) (sig-b : :list)) => :fixnum
  (if (or (null? sig-a) (null? sig-b))
    0
    (let ((ht (make-hash-table)) (na 0) (nb 0) (inter 0))
      (for-each (lambda (h) (unless (hash-ref ht h #f) (hash-put! ht h #t) (set! na (fx+ na 1)))) sig-a)
      (let ((seen-b (make-hash-table)))
        (for-each
          (lambda (h)
            (unless (hash-ref seen-b h #f)
              (hash-put! seen-b h #t)
              (set! nb (fx+ nb 1))
              (when (hash-ref ht h #f) (set! inter (fx+ inter 1)))))
          sig-b))
      (nd12-topic-jaccard-q16 inter (fx- (fx+ na nb) inter)))))

;; Order-independent primary topic hash (`XOR + sum` of sorted signature hashes, `0` if empty).
(def (nd12-signature-primary-topic-hash (sig : :list)) => :integer
  (if (null? sig)
    0
    (let ((mask #xFFFFFFFFFFFFFFFF))
      (let lp ((xs sig) (xh 0) (sh #x9E3779B97F4A7C15))
        (if (null? xs)
          (let ((comb (bitwise-and (bitwise-xor xh sh) mask)))
            (if (= comb 0) 1 comb))
          (let ((v (:- (car xs) :integer)))
            (lp (cdr xs)
                (bitwise-and (bitwise-xor xh v) mask)
                (bitwise-and (+ sh (* v 1315423911)) mask))))))))
