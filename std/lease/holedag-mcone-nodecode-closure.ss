;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-2a..2e`) Serving Authoritative
;;; Scientific Laws (Shannon Predictive Entropy & Rate-Distortion, Chain-Rule
;;; Probability Bounds, Hardware Memory-Bandwidth Physics, MVCC/Causal
;;; Consistency & Formal Soundness):
;;;   Unified Hole-DAG x `M-Cone` x Quotient-DFA Zero-Serial No-Decode Closure
;;;   (`std/lease/holedag-mcone-nodecode-closure.ss`).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `dev/proofs/lean/InferenceContextSystem/HoleDagMconeNodecodeClosureSafety.lean`
;;;     (`0 sorry`, `0 axiom`, `-DwarningAsError=true`, `RED-NEG-ND2-1..8`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsHoleDagMconeNodecodeClosureSpec.lean`
;;;     -> `ics_holedag_mcone_nodecode_closure_spec.qnt` (`9/9` Quint, `8` delta mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO raw mutex).

(import (only-in :clan/poo/object .def)
        "full-line-nodecode-closure.ss")

(export
  +nd2-max-risk-mnats+
  +nd2-max-shortlist-branch+
  +nd2-kind-skeleton+
  +nd2-kind-closed-set+
  +nd2-kind-grounded-open+
  +nd2-kind-open-mcone+
  +nd2-stage-zero-gpu-skeleton+
  +nd2-stage-closed-shortlist+
  +nd2-stage-grounded-fpv+
  +nd2-stage-mcone-open+
  +nd2-stage-blocked+
  +nd2-open-mode-spec-kv-rewind+
  +nd2-open-mode-spec-gdn-rewind+
  +nd2-open-mode-serial-safe+
  (struct-out nd2-hole-spec)
  nd2-make-skeleton-hole
  nd2-make-closed-set-hole
  nd2-make-grounded-open-hole
  nd2-make-open-mcone-hole
  nd2-causal-order-admissible?
  nd2-joint-turn-risk-admissible?
  nd2-joint-risk-next
  nd2-hole-dispatch-stage
  nd2-dfa-open-span-mode
  nd2-dfa-open-span-strategy-name
  nd2-kv-rewind-pos
  nd2-kv-rewind-in-bounds?
  nd2-cut-isolation-preserved?
  nd2-total-dag-waves
  nd2-strict-wave-savings?
  nd2-zero-tax-overhead?
  nd2-stratify-hole-dag
  nd2-substitute-upstream-bindings
  HoleDagNoDecodePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd2-max-risk-mnats+          +nd-max-risk-lcb-mnats+)
(def +nd2-max-shortlist-branch+    +nd-max-shortlist-branch+)

(def +nd2-kind-skeleton+           0)
(def +nd2-kind-closed-set+         1)
(def +nd2-kind-grounded-open+      2)
(def +nd2-kind-open-mcone+         3)

(def +nd2-stage-zero-gpu-skeleton+ 0)
(def +nd2-stage-closed-shortlist+  1)
(def +nd2-stage-grounded-fpv+      2)
(def +nd2-stage-mcone-open+        3)
(def +nd2-stage-blocked+           4)

(def +nd2-open-mode-spec-kv-rewind+  0)
(def +nd2-open-mode-spec-gdn-rewind+ 1)
(def +nd2-open-mode-serial-safe+     2)

;; Typed Hole-DAG descriptor for heterogeneous `K = 1` multi-hole turns.
(defstruct nd2-hole-spec
  ((id                   : :symbol)
   (kind                 : :fixnum)   ;; `0=skeleton`, `1=closed-set`, `2=grounded-open`, `3=open-mcone`
   (raw-query            : :t)        ;; `#f` (inherit turn query) or section/GQL query
   (prompt-text          : :string)   ;; Skeleton literal (kind=0) or prompt template
   (candidates           : :list)     ;; Finite options (`kind=1`, `2 <= |opts| <= 64`)
   (max-tokens           : :fixnum)
   (deps                 : :list)     ;; Upstream hole IDs (`:symbol` list)
   (upstream-defeaters   : :fixnum)   ;; Unresolved external defeater count on this hole
   (risk-estimate-mnats  : :fixnum))  ;; Conservative pre-check risk estimate (`>= 0`)
  transparent: #t
  final: #t)

(def (nd2-make-skeleton-hole
       (id : :symbol)
       (literal-text : :string)
       deps: (deps : :list := '())) => nd2-hole-spec
  (make-nd2-hole-spec id +nd2-kind-skeleton+ #f literal-text (list literal-text) 0 deps 0 0))

(def (nd2-make-closed-set-hole
       (id : :symbol)
       (prompt-text : :string)
       (candidates : :list)
       raw-query: (raw-query #f)
       deps: (deps : :list := '())
       upstream-defeaters: (ud : :fixnum := 0)
       risk-estimate-mnats: (re : :fixnum := 0)) => nd2-hole-spec
  (make-nd2-hole-spec id +nd2-kind-closed-set+ raw-query prompt-text candidates 8 deps ud re))

(def (nd2-make-grounded-open-hole
       (id : :symbol)
       (prompt-text : :string)
       max-tokens: (max-tokens : :fixnum := 32)
       raw-query: (raw-query #f)
       deps: (deps : :list := '())
       upstream-defeaters: (ud : :fixnum := 0)) => nd2-hole-spec
  (make-nd2-hole-spec id +nd2-kind-grounded-open+ raw-query prompt-text '() max-tokens deps ud 0))

(def (nd2-make-open-mcone-hole
       (id : :symbol)
       (prompt-text : :string)
       max-tokens: (max-tokens : :fixnum := 28)
       raw-query: (raw-query #f)
       deps: (deps : :list := '())
       upstream-defeaters: (ud : :fixnum := 0)) => nd2-hole-spec
  (make-nd2-hole-spec id +nd2-kind-open-mcone+ raw-query prompt-text '() max-tokens deps ud 0))

;; ============================================================================
;; 1. `ND-2a` & `ND-2c`: Causal-Order Think-Trap Gate & Joint Turn Risk
;; ============================================================================

;; Bit-identical to Lean 4 `nd2CausalOrderAdmissible`.
(def (nd2-causal-order-admissible?
       (has-upstream-dep? : :boolean)
       (upstream-resolved? : :boolean)
       (unresolved-defeaters : :fixnum)) => :boolean
  (or (not has-upstream-dep?)
      (and upstream-resolved? (fx= unresolved-defeaters 0))))

;; Bit-identical to Lean 4 `nd2JointTurnRiskAdmissible`.
(def (nd2-joint-turn-risk-admissible?
       (acc-risk-before : :fixnum)
       (hole-risk : :fixnum)
       (max-turn-risk : :fixnum)
       (stale-in-cut : :fixnum)) => :boolean
  (and (fx= stale-in-cut 0)
       (fx>= max-turn-risk 0)
       (fx<= max-turn-risk +nd2-max-risk-mnats+)
       (fx>= acc-risk-before 0)
       (fx>= hole-risk 0)
       (fx<= acc-risk-before max-turn-risk)
       (fx<= (fx+ acc-risk-before hole-risk) max-turn-risk)))

;; Bit-identical to Lean 4 `nd2JointRiskNext`.
(def (nd2-joint-risk-next
       (acc-risk-before : :fixnum)
       (hole-risk : :fixnum)
       (max-turn-risk : :fixnum)
       (stale-in-cut : :fixnum)) => :fixnum
  (if (nd2-joint-turn-risk-admissible? acc-risk-before hole-risk max-turn-risk stale-in-cut)
    (fx+ acc-risk-before hole-risk)
    acc-risk-before))

;; Bit-identical to Lean 4 `nd2HoleDispatchStage`.
(def (nd2-hole-dispatch-stage
       (hole-kind : :fixnum)
       (out-degree : :fixnum)
       (has-grounded-clauses? : :boolean)
       (cut-admitted? : :boolean)
       (stale-in-cut : :fixnum)
       (acc-turn-risk : :fixnum)
       (hole-risk-est : :fixnum)
       (max-turn-risk : :fixnum)
       (has-strict-prefix? : :boolean)
       (eos-disambig? : :boolean)
       (has-upstream-dep? : :boolean)
       (upstream-resolved? : :boolean)
       (unresolved-defeaters : :fixnum)) => :fixnum
  (cond
    ((or (not cut-admitted?)
         (not (nd2-causal-order-admissible?
                has-upstream-dep? upstream-resolved? unresolved-defeaters)))
     +nd2-stage-blocked+)
    ((and (fx= hole-kind +nd2-kind-skeleton+) (fx= out-degree 1))
     +nd2-stage-zero-gpu-skeleton+)
    ((fx= hole-kind +nd2-kind-closed-set+)
     (if (and (fx>= out-degree 2)
              (fx<= out-degree +nd2-max-shortlist-branch+)
              (nd2-joint-turn-risk-admissible? acc-turn-risk hole-risk-est max-turn-risk stale-in-cut)
              (or (not has-strict-prefix?) eos-disambig?))
       +nd2-stage-closed-shortlist+
       +nd2-stage-mcone-open+))
    ((fx= hole-kind +nd2-kind-grounded-open+)
     (if (and (fx= stale-in-cut 0) has-grounded-clauses?)
       +nd2-stage-grounded-fpv+
       +nd2-stage-mcone-open+))
    (else
     +nd2-stage-mcone-open+)))

;; ============================================================================
;; 2. `ND-2b`: Quotient-DFA Open-Span Speculative Mode & Exact KV Rewind
;; ============================================================================

;; Bit-identical to Lean 4 `nd2DfaOpenSpanMode`.
(def (nd2-dfa-open-span-mode
       (has-recurrent? : :boolean)
       (has-gdn-rollback-slot? : :boolean)) => :fixnum
  (cond
    ((not has-recurrent?)   +nd2-open-mode-spec-kv-rewind+)
    (has-gdn-rollback-slot? +nd2-open-mode-spec-gdn-rewind+)
    (else                   +nd2-open-mode-serial-safe+)))

;; Maps `nd2-dfa-open-span-mode` cleanly to registered strategy names (ZERO blind `b1-baseline`!).
(def (nd2-dfa-open-span-strategy-name
       (has-recurrent? : :boolean)
       (has-gdn-rollback-slot? : :boolean)) => :string
  (let ((m (nd2-dfa-open-span-mode has-recurrent? has-gdn-rollback-slot?)))
    (cond
      ((fx= m +nd2-open-mode-spec-kv-rewind+)  "tree-spec")
      ((fx= m +nd2-open-mode-spec-gdn-rewind+) "lossless-spec")
      (else                                    "b1-baseline"))))

;; Bit-identical to Lean 4 `nd2KvRewindPos`.
(def (nd2-kv-rewind-pos
       (pos-before : :fixnum)
       (pos-after : :fixnum)
       (consumed-body-toks : :fixnum)) => :fixnum
  (fxmin pos-after (fx+ pos-before (fx+ 1 consumed-body-toks))))

;; Bit-identical to Lean 4 `nd2KvRewindInBounds`.
(def (nd2-kv-rewind-in-bounds?
       (pos-before : :fixnum)
       (pos-after : :fixnum)
       (consumed-body-toks : :fixnum)) => :boolean
  (let ((target (nd2-kv-rewind-pos pos-before pos-after consumed-body-toks)))
    (and (fx<= pos-before target) (fx<= target pos-after))))

;; ============================================================================
;; 3. `ND-2d` & `ND-2e`: Cut Isolation, Wave Dominance & Topological Stratifier
;; ============================================================================

;; Bit-identical to Lean 4 `nd2CutIsolationPreserved`.
(def (nd2-cut-isolation-preserved?
       (active-cut-len : :fixnum)
       (pos-after-restore : :fixnum)
       (cut-prefill-repeats : :fixnum)
       (has-recurrent? : :boolean)
       (gdn-tip-valid? : :boolean)
       (gdn-restored? : :boolean)) => :boolean
  (and (fx= cut-prefill-repeats 0)
       (fx= pos-after-restore active-cut-len)
       (or (not has-recurrent?) (and gdn-tip-valid? gdn-restored?))))

;; Bit-identical to Lean 4 `nd2TotalDagWaves`.
(def (nd2-total-dag-waves
       (w-closed : :fixnum)
       (w-fpv : :fixnum)
       (w-open : :fixnum)) => :fixnum
  (fx+ w-closed (fx+ w-fpv w-open)))

;; Bit-identical to Lean 4 `nd2StrictWaveSavings`.
(def (nd2-strict-wave-savings?
       (w-closed : :fixnum)
       (w-fpv : :fixnum)
       (w-open : :fixnum)
       (w-skel-base : :fixnum)
       (w-closed-base : :fixnum)
       (w-fpv-base : :fixnum)
       (w-open-base : :fixnum)) => :boolean
  (fx< (nd2-total-dag-waves w-closed w-fpv w-open)
       (fx+ w-skel-base (fx+ w-closed-base (fx+ w-fpv-base w-open-base)))))

;; Bit-identical to Lean 4 `nd2ZeroTaxOverhead`.
(def (nd2-zero-tax-overhead?
       (n-skel : :fixnum)
       (n-closed : :fixnum)
       (n-fpv : :fixnum)
       (extra-probe-waves : :fixnum)) => :boolean
  (or (fx> (fx+ n-skel (fx+ n-closed n-fpv)) 0)
      (fx= extra-probe-waves 0)))

;; Pure `O(V^2)` topological wave stratifier for a list of `nd2-hole-spec`:
;; Separates independent Tier-0 holes from causally dependent Tier-1+ holes.
;; Any cycle or missing upstream ID fails closed cleanly in `blocked-ids`.
;; Returns `(values all-admitted? tiers-list blocked-specs)`.
(def (nd2-stratify-hole-dag (specs : :list))
  (let ((known-ids (map (lambda (h) (nd2-hole-spec-id (:- h nd2-hole-spec))) specs)))
    (let lp ((rem specs) (resolved '()) (tiers-rev '()))
      (if (null? rem)
        (values #t (reverse tiers-rev) '())
        (let split ((xs rem) (ready '()) (later '()))
          (if (null? xs)
            (let ((rdy (reverse ready))
                  (ltr (reverse later)))
              (if (null? rdy)
                ;; Remaining holes form a cycle, depend on missing IDs, or have unresolved defeaters!
                (values #f (reverse tiers-rev) ltr)
                (let ((new-res (append resolved (map (lambda (h) (nd2-hole-spec-id (:- h nd2-hole-spec))) rdy))))
                  (lp ltr new-res (cons rdy tiers-rev)))))
            (let* ((h    (:- (car xs) nd2-hole-spec))
                   (deps (nd2-hole-spec-deps h))
                   (ud   (nd2-hole-spec-upstream-defeaters h))
                   (all-ok?
                     (let chk ((ds deps))
                       (if (null? ds)
                         #t
                         (let ((d (car ds)))
                           (and (memq d known-ids) (memq d resolved) (chk (cdr ds))))))))
              (if (and all-ok?
                       (nd2-causal-order-admissible? (pair? deps) #t ud))
                (split (cdr xs) (cons h ready) later)
                (split (cdr xs) ready (cons h later))))))))))

;; Replace `{{dep-id}}` placeholders in `tmpl` with resolved upstream hole outputs (`alist: sym -> str`).
(def (%replace-all-sub (src : :string) (pat : :string) (rep : :string)) => :string
  (let ((slen (string-length src)) (plen (string-length pat)))
    (if (or (fx<= plen 0) (fx< slen plen))
      src
      (let ((out (open-output-string)))
        (let lp ((i 0))
          (cond
            ((fx> (fx+ i plen) slen)
             (display (substring src i slen) out)
             (get-output-string out))
            ((string=? (substring src i (fx+ i plen)) pat)
             (display rep out)
             (lp (fx+ i plen)))
            (else
             (write-char (string-ref src i) out)
             (lp (fx+ i 1)))))))))

(def (nd2-substitute-upstream-bindings (tmpl : :string) (deps : :list) (resolved-alist : :list)) => :string
  (let lp ((ds deps) (cur tmpl))
    (if (null? ds)
      cur
      (let* ((did (:- (car ds) :symbol))
             (pr  (assq did resolved-alist))
             (val (if (and pr (string? (cdr pr))) (:- (cdr pr) :string) ""))
             (pat (string-append "{{" (symbol->string did) "}}")))
        (lp (cdr ds) (%replace-all-sub cur pat val))))))

(.def HoleDagNoDecodePolicy.
  feature-name:              'nd-2-holedag-mcone-quotient-dfa-nodecode-closure
  max-risk-mnats:            +nd2-max-risk-mnats+
  max-shortlist-branch:      +nd2-max-shortlist-branch+
  causal-order-admissible?:  nd2-causal-order-admissible?
  joint-risk-admissible?:    nd2-joint-turn-risk-admissible?
  joint-risk-next:           nd2-joint-risk-next
  hole-dispatch-stage:       nd2-hole-dispatch-stage
  dfa-open-span-mode:        nd2-dfa-open-span-mode
  dfa-open-span-strategy:    nd2-dfa-open-span-strategy-name
  kv-rewind-pos:             nd2-kv-rewind-pos
  kv-rewind-in-bounds?:      nd2-kv-rewind-in-bounds?
  cut-isolation-preserved?:  nd2-cut-isolation-preserved?
  strict-wave-savings?:      nd2-strict-wave-savings?
  zero-tax-overhead?:        nd2-zero-tax-overhead?
  stratify-hole-dag:         nd2-stratify-hole-dag)
