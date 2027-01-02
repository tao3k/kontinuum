;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-7a..7e`):
;;;   - `ND-7a`: Non-Adjacent Query-Topic Prefix Elision & Pure-Attention
;;;              Head-Noun Tree Alignment (`0` value mutation, short/adjacent
;;;              keys unconditionally preserved)
;;;   - `ND-7b`: Zero-Value-Leakage Bounded Sticky-Majority Style Hysteresis
;;;              (`<= 2` enum slots) & Separator-Triad Cold-Tail Sub-Slices (`<= 8`)
;;;   - `ND-7c`: Turn-Scoped Epoch/Tenant-Fenced Hole-DAG Cut-Plan Memoization &
;;;              Idempotent GDN-Tip Restore Guard (fail-closed on dirty/drift)
;;;   - `ND-7d`: Tight Sparse-MoE Adaptive Spine-Adjacent Shield (`W_adj = 1`),
;;;              Pool-Independent Deterministic Verify-Row Floor (`>= 96.875%`),
;;;              and Tight Prefix-Union Cap (`min(env-cap, stage-cap)`)
;;;   - `ND-7e`: Exact Additive M-Cone Per-Hole Wave Conservation (`Σ share = W`)
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4 (`-DwarningAsError=true`, `0 sorry`, `0 axiom`):
;;;     `dev/proofs/lean/InferenceContextSystem/TightCausalityColdConvergenceSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsTightCausalityColdConvergenceSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice)

(export
  +nd7-min-topic-elision-words+
  +nd7-min-rest-words+
  +nd7-min-head-noun-branches+
  +nd7-max-hysteresis-slots+
  +nd7-tight-spine-adj-window+
  +nd7-tight-verify-floor-q16+
  current-nd7-turn-cut-memo
  nd7-topic-prefix-elision-admissible?
  nd7-elide-non-adjacent-topic-prefix
  nd7-head-noun-tree-branch-admissible?
  nd7-tail-one-word
  nd7-style-hysteresis-switch?
  nd7-style-hysteresis-next-slots
  nd7-derive-cold-subslice-strings
  nd7-gdn-restore-skippable?
  nd7-turn-cut-memo-hit?
  nd7-tight-prefix-union-cap
  nd7-mcone-hole-wave-share
  TightCausalityColdConvergencePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd7-min-topic-elision-words+ 3)
(def +nd7-min-rest-words+          2)
(def +nd7-min-head-noun-branches+  4)
(def +nd7-max-hysteresis-slots+    2)
(def +nd7-tight-spine-adj-window+  1)
(def +nd7-tight-verify-floor-q16+  63488) ;; 96.875% deterministic verify floor on tight MoE

;; Scoped per-turn Hole-DAG cut-plan memo (`#f` outside a Hole-DAG turn).
(def current-nd7-turn-cut-memo (make-parameter #f))

;; ============================================================================
;; 1. `ND-7a`: Non-Adjacent Query-Topic Prefix Elision & Head-Noun Alignment
;; ============================================================================

;; Bit-identical to Lean 4 `nd7TopicPrefixElisionAdmissible`.
(def (nd7-topic-prefix-elision-admissible?
       (is-prop? : :boolean)
       (key-words : :fixnum)
       (rest-words : :fixnum)
       (adjacent-in-query? : :boolean)
       (suffix-match? : :boolean)
       (topic-earlier? : :boolean)) => :boolean
  (and (not is-prop?)
       (fx>= key-words +nd7-min-topic-elision-words+)
       (fx>= rest-words +nd7-min-rest-words+)
       (fx= (fx+ rest-words 1) key-words)
       (not adjacent-in-query?)
       suffix-match?
       topic-earlier?))

;; Bit-identical to Lean 4 `nd7HeadNounTreeBranchAdmissible`.
(def (nd7-head-noun-tree-branch-admissible?
       (is-prop? : :boolean)
       (has-rec? : :boolean)
       (max-branches : :fixnum)
       (key-words : :fixnum)) => :boolean
  (and (not is-prop?)
       (not has-rec?)
       (fx>= max-branches +nd7-min-head-noun-branches+)
       (fx>= key-words +nd7-min-rest-words+)))

(def (%nd7-ws? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%nd7-split-words (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond
        ((fx>= i n) (reverse (if (fx> i st) (cons (substring s st i) acc) acc)))
        ((%nd7-ws? (string-ref s i))
         (lp (fx+ i 1) (fx+ i 1) (if (fx> i st) (cons (substring s st i) acc) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def (%nd7-join-space (ws : :list)) => :string
  (if (null? ws) ""
    (let lp ((xs (cdr ws)) (acc (:- (car ws) :string)))
      (if (null? xs) acc
        (lp (cdr xs) (string-append acc " " (:- (car xs) :string)))))))

(def (%nd7-ends-with-words? (hay-ws : :list) (suf-ws : :list)) => :boolean
  (let ((nh (length hay-ws)) (ns (length suf-ws)))
    (and (fx>= nh ns)
         (let drop ((xs hay-ws) (d (fx- nh ns)))
           (if (fx<= d 0)
             (equal? xs suf-ws)
             (drop (cdr xs) (fx- d 1)))))))

;; Pure structural non-adjacent query-topic prefix elision (`ND-7a`):
;; Given lowercased clause key `kl` (e.g., `"reactor bus voltage"`) and lowercased
;; query subject span `ql` (e.g., `"reactor baseline bus voltage"`), returns elided
;; `rest` (`"bus voltage"`) iff `w_0` precedes `rest` non-adjacently in `ql`.
;; Otherwise returns `#f` (preserving adjacent and `<= 2`-word keys 100% intact!).
(def (nd7-elide-non-adjacent-topic-prefix (is-prop? : :boolean) (kl : :string) (ql : :string))
  (if is-prop?
    #f
    (let* ((kws (%nd7-split-words kl))
           (kw  (length kws)))
      (if (fx< kw +nd7-min-topic-elision-words+)
        #f
        (let* ((w0      (:- (car kws) :string))
               (rest-ws (cdr kws))
               (rw      (length rest-ws))
               (qws     (%nd7-split-words ql))
               (nq      (length qws))
               (adj?    (%nd7-ends-with-words? qws kws))
               (suf?    (%nd7-ends-with-words? qws rest-ws))
               (head-n  (fxmax 0 (fx- nq rw)))
               (earlier?
                 (and suf?
                      (let lp ((xs qws) (i 0))
                        (and (pair? xs) (fx< i head-n)
                             (or (string=? (:- (car xs) :string) w0)
                                 (lp (cdr xs) (fx+ i 1))))))))
          (if (nd7-topic-prefix-elision-admissible? is-prop? kw rw adj? suf? earlier?)
            (%nd7-join-space rest-ws)
            #f))))))

;; Extract the final single head-noun word of a multi-word key phrase (`"bus voltage"` -> `"voltage"`).
(def (nd7-tail-one-word (s : :string)) => :string
  (let ((ws (%nd7-split-words s)))
    (if (null? ws) s (:- (car (reverse ws)) :string))))

;; ============================================================================
;; 2. `ND-7b`: Sticky-Majority Style Hysteresis & Separator-Triad Sub-Slices
;; ============================================================================

;; Bit-identical to Lean 4 `nd7StyleHysteresisSwitch`.
(def (nd7-style-hysteresis-switch?
       (carries-raw-values? : :boolean)
       (dom-votes : :fixnum)
       (chal-votes : :fixnum)
       (same-as-dom? : :boolean)) => :boolean
  (and (not carries-raw-values?)
       (not same-as-dom?)
       (or (fx= dom-votes 0) (fx>= chal-votes dom-votes))))

;; Bit-identical to Lean 4 `nd7StyleHysteresisNextSlots`.
(def (nd7-style-hysteresis-next-slots (cur-slots : :fixnum)) => :fixnum
  (fxmin +nd7-max-hysteresis-slots+ (fx+ (fxmax 0 cur-slots) 1)))

(def (%nd7-find-sub (s : :string) (sub : :string) (start : :fixnum))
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

(def (%nd7-replace-delim (s : :string) (old-sep : :string) (new-sep : :string)) => :string
  (let ((ol (string-length old-sep)) (n (string-length s)))
    (let lp ((st 0) (parts '()))
      (let ((p (%nd7-find-sub s old-sep st)))
        (if (not p)
          (apply string-append (reverse (cons (substring s st n) parts)))
          (lp (fx+ p ol) (cons new-sep (cons (substring s st p) parts))))))))

;; Extend `ND-6c` bounded `<= 8` BPE-clean cold-tail sub-slices with full clause-delimiter
;; triad coverage (`"; " <-> ", " <-> ". "`) so an outlier `". "` turn never starves `", "`/`"; "`!
(def (nd7-derive-cold-subslice-strings
       (c-strs : :list)
       (max-seeds : :fixnum := +nd6-max-cold-subslice-seeds+)) => :list
  (let* ((cap  (fxmax 0 (fxmin max-seeds +nd6-max-cold-subslice-seeds+)))
         (base (nd6-derive-cold-subslice-strings c-strs cap))
         (out  (reverse base))
         (cnt  (length base)))
    (def (push! s)
      (when (and (string? s) (fx> (string-length s) 0) (fx< cnt cap) (not (member s out)))
        (set! out (cons s out))
        (set! cnt (fx+ cnt 1))))
    (for-each
      (lambda (cs)
        (let ((s (:- cs :string)))
          (cond
            ((%nd7-find-sub s ". " 0)
             (push! (%nd7-replace-delim s ". " ", "))
             (push! (%nd7-replace-delim s ". " "; ")))
            ((%nd7-find-sub s "; " 0)
             (push! (%nd7-replace-delim s "; " ", ")))
            ((%nd7-find-sub s ", " 0)
             (push! (%nd7-replace-delim s ", " "; "))))))
      c-strs)
    (reverse out)))

;; ============================================================================
;; 3. `ND-7c`: Idempotent GDN Restore Guard & Turn-Scoped Cut-Plan Memoization
;; ============================================================================

;; Bit-identical to Lean 4 `nd7GdnRestoreSkippable`.
(def (nd7-gdn-restore-skippable?
       (tip-clean? : :boolean)
       (pos-eq-cut? : :boolean)
       (slot-eq-tip? : :boolean)
       (active-cut-len : :fixnum)) => :boolean
  (and tip-clean? pos-eq-cut? slot-eq-tip? (fx> active-cut-len 0)))

;; Bit-identical to Lean 4 `nd7TurnCutMemoHit`.
(def (nd7-turn-cut-memo-hit?
       (memo-valid? : :boolean)
       (memo-epoch : :fixnum) (cur-epoch : :fixnum)
       (memo-vt : :fixnum) (cur-vt : :fixnum)
       (memo-kt : :fixnum) (cur-kt : :fixnum)
       (memo-branch : :fixnum) (cur-branch : :fixnum)
       (memo-hops : :fixnum) (cur-hops : :fixnum)
       (query-match? : :boolean) (tenant-match? : :boolean)
       (defeats-match? : :boolean) (cert-match? : :boolean)
       (fold-match? : :boolean)) => :boolean
  (and memo-valid?
       (fx= memo-epoch cur-epoch)
       (fx= memo-vt cur-vt)
       (fx= memo-kt cur-kt)
       (fx= memo-branch cur-branch)
       (fx= memo-hops cur-hops)
       query-match? tenant-match? defeats-match? cert-match? fold-match?))

;; ============================================================================
;; 4. `ND-7d` & `ND-7e`: Tight Sparse-MoE Union Cap & Additive M-Cone Wave Share
;; ============================================================================

;; Bit-identical to Lean 4 `nd7TightPrefixUnionCap`.
(def (nd7-tight-prefix-union-cap (env-cap : :fixnum) (stage-cap : :fixnum)) => :fixnum
  (if (or (fx<= env-cap 0) (fx>= env-cap 48) (fx<= stage-cap 0))
    0
    (fxmin env-cap stage-cap)))

;; Bit-identical to Lean 4 `nd7MconeHoleWaveShare`.
(def (nd7-mcone-hole-wave-share (hole-idx : :fixnum) (total-waves : :fixnum)) => :fixnum
  (if (fx= hole-idx 0) (fxmax 0 total-waves) 0))

;; ============================================================================
;; 5. POO Policy Object (Extending `GranularListFoldAndColdSubslicePolicy.`)
;; ============================================================================

(.def (TightCausalityColdConvergencePolicy. self [GranularListFoldAndColdSubslicePolicy.])
  policy-name:                  'tight-causality-cold-convergence-nd-7a-7e
  min-topic-elision-words:      +nd7-min-topic-elision-words+
  min-rest-words:               +nd7-min-rest-words+
  min-head-noun-branches:       +nd7-min-head-noun-branches+
  max-hysteresis-slots:         +nd7-max-hysteresis-slots+
  tight-spine-adj-window:       +nd7-tight-spine-adj-window+
  tight-verify-floor-q16:       +nd7-tight-verify-floor-q16+
  topic-elision-admissible?:    nd7-topic-prefix-elision-admissible?
  elide-topic-prefix:           nd7-elide-non-adjacent-topic-prefix
  head-noun-tree-admissible?:   nd7-head-noun-tree-branch-admissible?
  tail-one-word:                nd7-tail-one-word
  style-hysteresis-switch?:     nd7-style-hysteresis-switch?
  style-hysteresis-next-slots:  nd7-style-hysteresis-next-slots
  derive-cold-subslices:        nd7-derive-cold-subslice-strings
  gdn-restore-skippable?:       nd7-gdn-restore-skippable?
  turn-cut-memo-hit?:           nd7-turn-cut-memo-hit?
  tight-prefix-union-cap:       nd7-tight-prefix-union-cap
  mcone-hole-wave-share:        nd7-mcone-hole-wave-share)
