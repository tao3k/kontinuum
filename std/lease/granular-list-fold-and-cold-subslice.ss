;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-6a..6e`):
;;;   - `ND-6a`: Lossless Granular ORG Plain-List Partitioning (`N > 8`) &
;;;              Shannon Self-Information Selective Sibling Unfold (`I(t) > 0`)
;;;              with Fail-Closed Universal Query Fallback (`0` silent omission)
;;;   - `ND-6b`: Zero-Tax Prompt-Embedded Value Novelty Guard (`H(V | Q) > 0`)
;;;   - `ND-6c`: Bounded Defeat-Fenced Clause-Boundary & Head-Trimmed BPE-Clean
;;;              Cold-Tail Sub-Slice Seeding (`<= 8` sequences)
;;;   - `ND-6d`: Monotonic Cross-Cut Wave Delta & Honest M-Cone Total Wave
;;;              Accounting (zero negative deltas, zero hidden stem-tail waves)
;;;   - `ND-6e`: Zero-Value-Leakage Multi-Clause Style Arity Generalization
;;;              (`1 <-> 1`, `>=2 <-> >=2` polymorphism)
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4 (`-DwarningAsError=true`, `0 sorry`, `0 axiom`):
;;;     `dev/proofs/lean/InferenceContextSystem/GranularListFoldAndColdSubsliceSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsGranularListFoldAndColdSubsliceSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv)

(export
  +nd6-min-list-split-items+
  +nd6-max-foldable-blocks+
  +nd6-max-cold-subslice-seeds+
  +nd6-min-head-trim-words+
  nd6-list-chunk-count
  nd6-list-chunk-size
  nd6-term-is-selective?
  nd6-sibling-chunk-unfold?
  nd6-cold-fpv-prompt-novelty-admissible?
  nd6-count-embedded-values-in-prompt
  nd6-cold-subslice-admissible?
  nd6-head-trim-admissible?
  nd6-derive-cold-subslice-strings
  nd6-monotonic-wave-delta
  nd6-honest-mcone-total-waves
  nd6-multiclause-style-reusable?
  GranularListFoldAndColdSubslicePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd6-min-list-split-items+ 8)
(def +nd6-max-foldable-blocks+ 28)
(def +nd6-max-cold-subslice-seeds+ 8)
(def +nd6-min-head-trim-words+ 3)

;; ============================================================================
;; 1. `ND-6a`: Lossless Granular ORG Plain-List Partitioning & Selective Unfold
;; ============================================================================

;; Bit-identical to Lean 4 `nd6ListChunkCount`.
(def (nd6-list-chunk-count (item-count : :fixnum) (rem-slots : :fixnum)) => :fixnum
  (cond
    ((or (fx<= item-count 0) (fx<= rem-slots 0)) 0)
    ((fx<= item-count +nd6-min-list-split-items+) 1)
    (else (fxmin item-count rem-slots))))

;; Bit-identical to Lean 4 `nd6ListChunkSize`: `ceil(item-count / chunk-count)`.
(def (nd6-list-chunk-size (item-count : :fixnum) (chunk-count : :fixnum)) => :fixnum
  (if (or (fx<= item-count 0) (fx<= chunk-count 0))
    0
    (fxquotient (fx+ item-count (fx- chunk-count 1)) chunk-count)))

;; Bit-identical to Lean 4 `nd6TermIsSelective`: `I(t) = log2(M / df) > 0`.
(def (nd6-term-is-selective? (df : :fixnum) (sibling-count : :fixnum)) => :boolean
  (and (fx>= df 1) (fx< df sibling-count)))

;; Bit-identical to Lean 4 `nd6SiblingChunkUnfold`.
(def (nd6-sibling-chunk-unfold?
       (force-all? : :boolean)
       (prose-starved? : :boolean)
       (sel-term-count : :fixnum)
       (item-sel-hits : :fixnum)
       (item-any-hits : :fixnum)) => :boolean
  (or force-all?
      prose-starved?
      (if (fx> sel-term-count 0)
        (fx> item-sel-hits 0)
        (fx> item-any-hits 0))))

;; ============================================================================
;; 2. `ND-6b`: Zero-Tax Prompt-Embedded Value Novelty Guard (`H(V | Q) > 0`)
;; ============================================================================

;; Bit-identical to Lean 4 `nd6ColdFpvPromptNoveltyAdmissible`.
(def (nd6-cold-fpv-prompt-novelty-admissible?
       (ranked-count : :fixnum)
       (embedded-val-count : :fixnum)) => :boolean
  (and (fx> ranked-count 0) (fx< embedded-val-count ranked-count)))

(def (%str-find-ci (hay : :string) (ndl : :string)) => :boolean
  (let ((n (string-length hay))
        (m (string-length ndl)))
    (and (fx> m 0)
         (fx>= n m)
         (let lp ((i 0))
           (cond
             ((fx> (fx+ i m) n) #f)
             ((let eq ((k 0))
                (or (fx>= k m)
                    (and (char-ci=? (string-ref hay (fx+ i k)) (string-ref ndl k))
                         (eq (fx+ k 1)))))
              #t)
             (else (lp (fx+ i 1))))))))

;; Count how many focal clause values already appear verbatim (case-insensitive)
;; in `prompt-text` (measuring conditional value novelty `H(V | Q)`).
(def (nd6-count-embedded-values-in-prompt (prompt-text : :string) (val-strings : :list)) => :fixnum
  (let lp ((xs val-strings) (cnt 0))
    (if (null? xs)
      cnt
      (let ((v (:- (car xs) :string)))
        (lp (cdr xs)
            (if (and (fx>= (string-length v) 2) (%str-find-ci prompt-text v))
              (fx+ cnt 1)
              cnt))))))

;; ============================================================================
;; 3. `ND-6c`: Defeat-Fenced Bounded BPE-Clean Cold-Tail Sub-Slice Seeding
;; ============================================================================

;; Bit-identical to Lean 4 `nd6ColdSubsliceAdmissible`.
(def (nd6-cold-subslice-admissible?
       (warm-hit? : :boolean)
       (enable-thinking? : :boolean)
       (has-ple? : :boolean)
       (cut-admitted? : :boolean)
       (ring-synced? : :boolean)
       (stale-in-cut : :fixnum)
       (ranked-count : :fixnum)
       (embedded-val-count : :fixnum)
       (seed-count : :fixnum)) => :boolean
  (and (not warm-hit?)
       (not enable-thinking?)
       (not has-ple?)
       cut-admitted?
       ring-synced?
       (fx= stale-in-cut 0)
       (nd6-cold-fpv-prompt-novelty-admissible? ranked-count embedded-val-count)
       (fx> seed-count 0)
       (fx<= seed-count +nd6-max-cold-subslice-seeds+)))

;; Bit-identical to Lean 4 `nd6HeadTrimAdmissible`.
(def (nd6-head-trim-admissible? (word-count : :fixnum)) => :boolean
  (fx>= word-count +nd6-min-head-trim-words+))

(def (%ws-c? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%find-sub-pos (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (and (fx> m 0) (fx<= (fx+ start m) n)
         (let lp ((i start))
           (cond
             ((fx> (fx+ i m) n) #f)
             ((let eq ((k 0))
                (or (fx>= k m)
                    (and (char=? (string-ref s (fx+ i k)) (string-ref sub k))
                         (eq (fx+ k 1)))))
              i)
             (else (lp (fx+ i 1))))))))

(def (%count-words-in-range (s : :string) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let lp ((i lo) (in-w? #f) (c 0))
    (if (fx>= i hi)
      c
      (if (%ws-c? (string-ref s i))
        (lp (fx+ i 1) #f c)
        (lp (fx+ i 1) #t (if in-w? c (fx+ c 1)))))))

(def (%upcase-head-char (s : :string)) => :string
  (let ((n (string-length s)))
    (if (fx= n 0) ""
      (let ((c0 (string-ref s 0)))
        (if (char-lower-case? c0)
          (string-append (string (char-upcase c0)) (substring s 1 n))
          s)))))

;; Pure structural 1-word head-trim when the leading key before `": "` has `>= 3` words
;; (restoring exact start-of-turn BPE alignment without a leading space token!).
(def (%derive-head-trimmed-candidate (s : :string))
  (let ((cpos (%find-sub-pos s ": " 0)))
    (and cpos
         (nd6-head-trim-admissible? (%count-words-in-range s 0 cpos))
         (let ((sp (%find-sub-pos s " " 0)))
           (and sp (fx< (fx+ sp 1) cpos)
                (%upcase-head-char (substring s (fx+ sp 1) (string-length s))))))))

;; Replace all occurrences of `old-sep` with `new-sep` purely structurally.
(def (%replace-delim (s : :string) (old-sep : :string) (new-sep : :string)) => :string
  (let ((ol (string-length old-sep)) (n (string-length s)))
    (let lp ((st 0) (parts '()))
      (let ((p (%find-sub-pos s old-sep st)))
        (if (not p)
          (apply string-append (reverse (cons (substring s st n) parts)))
          (lp (fx+ p ol) (cons new-sep (cons (substring s st p) parts))))))))

;; Pure structural derivation of bounded `<= 8` BPE-clean cold-tail sub-slice strings:
;;   1. All primary synthesized grounded candidates (deduplicated)
;;   2. 1-word head-trimmed start-of-turn BPE variants for `>= 3`-word leading keys
;;   3. Period-delimited (`". "`) multi-clause boundary variants for `"; "` / `", "` clauses
(def (nd6-derive-cold-subslice-strings
       (c-strs : :list)
       (max-seeds : :fixnum := +nd6-max-cold-subslice-seeds+)) => :list
  (let* ((cap (fxmax 0 (fxmin max-seeds +nd6-max-cold-subslice-seeds+)))
         (out '())
         (cnt 0))
    (def (push! s)
      (when (and (string? s) (fx> (string-length s) 0) (fx< cnt cap) (not (member s out)))
        (set! out (cons s out))
        (set! cnt (fx+ cnt 1))))
    ;; Primary grounded candidates
    (for-each push! c-strs)
    ;; Head-trimmed start-of-turn BPE variants (`>= 3`-word keys)
    (for-each
      (lambda (cs)
        (let ((ht (%derive-head-trimmed-candidate (:- cs :string))))
          (when ht (push! ht))))
      c-strs)
    ;; Period-delimited multi-clause boundary variants (`"; "` / `", "` -> `". "`)
    (for-each
      (lambda (cs)
        (let ((s (:- cs :string)))
          (cond
            ((%find-sub-pos s "; " 0)
             (push! (%replace-delim s "; " ". ")))
            ((%find-sub-pos s ", " 0)
             (push! (%replace-delim s ", " ". "))))))
      c-strs)
    (reverse out)))

;; ============================================================================
;; 4. `ND-6d`: Monotonic Cross-Cut & Honest M-Cone Wave Accounting
;; ============================================================================

;; Bit-identical to Lean 4 `nd6MonotonicWaveDelta`.
(def (nd6-monotonic-wave-delta (w0 : :fixnum) (w1 : :fixnum)) => :fixnum
  (if (fx>= w1 w0) (fx- w1 w0) (fxmax 0 w1)))

;; Bit-identical to Lean 4 `nd6HonestMconeTotalWaves`.
(def (nd6-honest-mcone-total-waves (folded? : :boolean) (mimo-total-waves : :fixnum)) => :fixnum
  (fx+ (if folded? 1 0) (fxmax 0 mimo-total-waves)))

;; ============================================================================
;; 5. `ND-6e`: Zero-Value-Leakage Multi-Clause Style Arity Generalization
;; ============================================================================

;; Bit-identical to Lean 4 `nd6MultiClauseStyleReusable`.
(def (nd6-multiclause-style-reusable?
       (tpl-model-fp : :integer)
       (cur-model-fp : :integer)
       (tpl-tenant-id : :integer)
       (cur-tenant-id : :integer)
       (tpl-arity : :fixnum)
       (req-arity : :fixnum)
       (tpl-thinking? : :boolean)
       (cur-thinking? : :boolean)
       (carries-raw-values? : :boolean)) => :boolean
  (and (not carries-raw-values?)
       (= tpl-model-fp cur-model-fp)
       (= tpl-tenant-id cur-tenant-id)
       (eq? tpl-thinking? cur-thinking?)
       (fx>= tpl-arity 1)
       (fx>= req-arity 1)
       (or (and (fx= tpl-arity 1) (fx= req-arity 1))
           (and (fx>= tpl-arity 2) (fx>= req-arity 2)))))

;; ============================================================================
;; 6. POO Policy Object (Extending `HotCoreInvariantPrefixPolicy.`)
;; ============================================================================

(.def (GranularListFoldAndColdSubslicePolicy. self [HotCoreInvariantPrefixPolicy.])
  policy-name:                  'granular-list-fold-and-cold-subslice-nd-6a-6e
  min-list-split-items:         +nd6-min-list-split-items+
  max-foldable-blocks:          +nd6-max-foldable-blocks+
  max-cold-subslice-seeds:      +nd6-max-cold-subslice-seeds+
  min-head-trim-words:          +nd6-min-head-trim-words+
  list-chunk-count:             nd6-list-chunk-count
  list-chunk-size:              nd6-list-chunk-size
  term-is-selective?:           nd6-term-is-selective?
  sibling-chunk-unfold?:        nd6-sibling-chunk-unfold?
  prompt-novelty-admissible?:   nd6-cold-fpv-prompt-novelty-admissible?
  cold-subslice-admissible?:    nd6-cold-subslice-admissible?
  head-trim-admissible?:        nd6-head-trim-admissible?
  derive-cold-subslices:        nd6-derive-cold-subslice-strings
  monotonic-wave-delta:         nd6-monotonic-wave-delta
  honest-mcone-total-waves:     nd6-honest-mcone-total-waves
  multiclause-style-reusable?:  nd6-multiclause-style-reusable?)
