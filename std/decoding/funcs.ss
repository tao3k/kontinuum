;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional-First Algorithm Primitives & POO Feature-Graph Combinators
;;; for `Std.Decoding` (`std/decoding/funcs.ss`).
;;;
;;; Grounded 1-to-1 in:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/StdDecodingFunctionalPrimitivesAndFeatureGraphLaw.lean`
;;;   - Quint:  `dev/proofs/quint/std_decoding_functional_primitives_and_feature_graph_spec.qnt` (5/5 mutants)
;;;
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO algorithm instances (`dflash`/`eagle`/etc.),
;;; ZERO upward imports (`runtime/`, `kernel/`, `models/`, `server/`), ZERO C/FFI, ZERO mutexes.

(import (only-in :clan/poo/object .o .@ .call .slot? object?)
        "rules.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  ;; 1. Exact Fixnum/Flonum Mathematical Primitives (Lean 4 bit-isomorphic)
  clamp-fx
  clamp-fl
  lerp-antitone-fx
  lerp-monotone-fx
  ewma-step-fx
  ceil-div-fx
  ratio-bps-fx
  renewal-reward-dominates?
  bucket-ceil-pow2-fx
  dyadic-splitk-floor
  resolve-tau-observation-cert-rank
  dyadic-floor-pow2
  dyadic-prefill-decompose
  dyadic-causal-prefill-decompose
  prefill-effective-anchor-pos
  inram-prefill-splitk-prewarm-positions
  dflash-kv-mib
  dflash-effective-max-ctx
  force-close-cert-authority
  force-close-notify-bridge?
  pipeline-overshoot-rollback-pos
  mimo-flash-effective-subtag
  mimo-flash-effective-subtag-for-batch
  causal-padded-prefill-width
  dflash-causal-padded-tap-rows
  inram-prewarm-compacted-positions
  inram-prewarm-decode-positions
  inram-shortlist-prewarm-positions
  silence-warm-pre-dflash-fast-warm?
  inram-bg-advise-layer-admissible?
  inram-bg-advise-launch-admissible?
  dflash-horizon-tail-gain-milli
  dflash-draft-frspec-k
  dflash-logits-buf-bytes
  tiered-bilingual-prefix-counts
  inram-stage-slot-clone-key-admissible?
  inram-ind-cache-stage-slot-clone-key-admissible?
  trace-jit-preempt-dflash-admissible?
  core-calibrated-m8-fill-width
  core-calibrated-obs-count
  super-wave-verify-cap
  deep-verbatim-superwave-admissible?
  deep-verbatim-effective-r-bps
  band-select-3
  ;; 2. Functional-First Higher-Order Combinators
  pipe-vals
  compose-fns
  gate-all
  gate-any
  gate-not
  fold-budget
  ;; 3. POO Feature-Graph Inspection, Composition & Fail-Closed Config Projection
  feature-pack
  feature-tunable-schema
  feature-law
  feature-gate
  feature-arbiter
  apply-feature-law
  eval-feature-gate
  eval-feature-arbiter
  compose-feature-graph
  project-feature-graph-config
  project-feature-graph-overrides)

;; ============================================================================
;; 1. Exact Fixnum/Flonum Mathematical Primitives (Lean 4 `Int`/`Nat` Isomorphic)
;; ============================================================================

;; Exact `[lo, hi]` integer clamp (`clampInt` in Lean 4).
(def (clamp-fx (x : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (cond
    ((fx< x lo) lo)
    ((fx> x hi) hi)
    (else x)))

;; Exact `[lo, hi]` flonum clamp.
(def (clamp-fl (x : :flonum) (lo : :flonum) (hi : :flonum)) => :flonum
  (cond
    ((fl< x lo) lo)
    ((fl> x hi) hi)
    (else x)))

;; Exact antitone piecewise-linear integer ramp (`lerpAntitoneInt` in Lean 4):
;; returns `max(y-hi, y-lo)` at `x <= x-lo`, `min(y-hi, y-lo)` at `x >= x-hi`,
;; decreasing monotonically via exact integer floor interpolation in between.
(def (lerp-antitone-fx (x : :fixnum) (x-lo : :fixnum) (x-hi : :fixnum)
                       (y-hi : :fixnum) (y-lo : :fixnum)) => :fixnum
  (let ((hi-y (fxmax y-hi y-lo))
        (lo-y (fxmin y-hi y-lo)))
    (cond
      ((fx<= x x-lo) hi-y)
      ((fx>= x x-hi) lo-y)
      ((fx<= x-hi x-lo) hi-y)
      (else
       (fx- hi-y
            (fxquotient (fx* (fx- x x-lo) (fx- hi-y lo-y))
                        (fx- x-hi x-lo)))))))

;; Exact monotone-increasing piecewise-linear integer ramp (`lerpMonotoneInt` in Lean 4).
(def (lerp-monotone-fx (x : :fixnum) (x-lo : :fixnum) (x-hi : :fixnum)
                       (y-lo : :fixnum) (y-hi : :fixnum)) => :fixnum
  (let ((lo-y (fxmin y-lo y-hi))
        (hi-y (fxmax y-lo y-hi)))
    (cond
      ((fx<= x x-lo) lo-y)
      ((fx>= x x-hi) hi-y)
      ((fx<= x-hi x-lo) lo-y)
      (else
       (fx+ lo-y
            (fxquotient (fx* (fx- x x-lo) (fx- hi-y lo-y))
                        (fx- x-hi x-lo)))))))

;; Exact rational-weight integer EWMA (`ewmaStepNat` in Lean 4):
;; `(w-prev * prev + (den - w-prev) * obs) / den`, strictly convex-hull preserving.
(def (ewma-step-fx (prev : :fixnum) (obs : :fixnum)
                   (w-prev : :fixnum) (den : :fixnum)) => :fixnum
  (if (or (fx<= den 0) (fx< w-prev 0) (fx> w-prev den))
    prev
    (fxquotient (fx+ (fx* w-prev prev) (fx* (fx- den w-prev) obs)) den)))

;; Exact positive ceiling division `(num + den - 1) / den` (fail-closed `0` when `num <= 0` or `den <= 0`).
(def (ceil-div-fx (num : :fixnum) (den : :fixnum)) => :fixnum
  (if (or (fx<= num 0) (fx<= den 0))
    0
    (fxquotient (fx+ num (fx- den 1)) den)))

;; Exact basis-points integer ratio `(num * 10000) / den` (fail-closed `0` when `den <= 0`).
(def (ratio-bps-fx (num : :fixnum) (den : :fixnum)) => :fixnum
  (if (fx<= den 0)
    0
    (quotient (* num 10000) den)))

;; Exact cross-multiplied zero-division renewal-reward dominance test
;; (`renewalRewardDominates` in Lean 4): strictly irreflexive, asymmetric, scale-invariant.
(def (renewal-reward-dominates? (el-a : :fixnum) (cost-a : :fixnum)
                                (el-b : :fixnum) (cost-b : :fixnum)) => :boolean
  (and (fx> cost-a 0)
       (fx> cost-b 0)
       (> (* el-a cost-b) (* el-b cost-a))))

;; Exact power-of-2 hardware tile bucketing clamped to `[lo, hi]`.
(def (bucket-ceil-pow2-fx (n : :fixnum) (lo : :fixnum := 1) (hi : :fixnum := 16)) => :fixnum
  (let ((c (clamp-fx n lo hi)))
    (let lp ((b 1))
      (if (or (fx>= b c) (fx>= b hi))
        (clamp-fx b lo hi)
        (lp (fx* b 2))))))

;; 3-regime threshold selector: `<= lo-thr` -> `v-lo`, `<= hi-thr` -> `v-mid`, else `v-hi`.
(def (band-select-3 (x : :fixnum) (lo-thr : :fixnum) (hi-thr : :fixnum)
                    v-lo v-mid v-hi)
  (cond
    ((fx<= x lo-thr) v-lo)
    ((fx<= x hi-thr) v-mid)
    (else v-hi)))

;; ============================================================================
;; 2. Functional-First Higher-Order Combinators
;; ============================================================================

;; Left-to-right pure value pipeline: `(pipe-vals x f1 f2 ...)` == `(f2 (f1 x))`.
(def (pipe-vals x . fns)
  (let lp ((acc x) (fs fns))
    (if (null? fs) acc (lp ((car fs) acc) (cdr fs)))))

;; Right-to-left pure function composition: `((compose-fns f g) x)` == `(f (g x))`.
(def (compose-fns . fns)
  (let ((rfs (reverse fns)))
    (lambda (x)
      (let lp ((acc x) (fs rfs))
        (if (null? fs) acc (lp ((car fs) acc) (cdr fs)))))))

;; Short-circuit conjunctive gate predicate combinator.
(def (gate-all . preds)
  (lambda args
    (let lp ((ps preds))
      (or (null? ps)
          (and (apply (car ps) args) (lp (cdr ps)))))))

;; Short-circuit disjunctive gate predicate combinator.
(def (gate-any . preds)
  (lambda args
    (let lp ((ps preds))
      (and (pair? ps)
           (or (apply (car ps) args) (lp (cdr ps)))))))

;; Gate negation combinator.
(def (gate-not pred)
  (lambda args (not (apply pred args))))

;; Pure left fold over a list of items (budget/slice/node accumulation).
(def (fold-budget init (items : :list) step-fn)
  (let lp ((acc init) (xs items))
    (if (null? xs) acc (lp (step-fn acc (car xs)) (cdr xs)))))

;; ============================================================================
;; 3. POO Feature-Graph Inspection, Composition & Fail-Closed Config Projection
;; ============================================================================

;; Extracts `decoding-rule-pack-meta` uniformly from a rule pack, POO `Proto.`, or POO feature.
(def (feature-pack feat-or-proto)
  (cond
    ((decoding-rule-pack-meta? feat-or-proto) feat-or-proto)
    ((object? feat-or-proto) (.@ feat-or-proto rule-pack))
    (else (error "feature-pack: expected decoding-rule-pack-meta or POO decoding feature/proto" feat-or-proto))))

;; Extracts ONLY `tunable` parameter descriptors from any feature/proto/pack (0 sealed entries).
(def (feature-tunable-schema feat-or-proto) => :list
  (decoding-rule-pack-tunable-schema (feature-pack feat-or-proto)))

;; Looks up a `decoding-law-meta` by name in a feature/proto/pack (`#f` if absent).
(def (feature-law feat-or-proto (law-name : :symbol))
  (let lp ((ls (decoding-rule-pack-meta-laws (feature-pack feat-or-proto))))
    (cond
      ((null? ls) #f)
      ((eq? (decoding-law-meta-law-name (car ls)) law-name) (car ls))
      (else (lp (cdr ls))))))

;; Looks up a `decoding-gate-meta` by name in a feature/proto/pack (`#f` if absent).
(def (feature-gate feat-or-proto (gate-name : :symbol))
  (let lp ((gs (decoding-rule-pack-meta-gates (feature-pack feat-or-proto))))
    (cond
      ((null? gs) #f)
      ((eq? (decoding-gate-meta-gate-name (car gs)) gate-name) (car gs))
      (else (lp (cdr gs))))))

;; Looks up a `decoding-arbiter-meta` by name in a feature/proto/pack (`#f` if absent).
(def (feature-arbiter feat-or-proto (arbiter-name : :symbol))
  (let lp ((as (decoding-rule-pack-meta-arbiters (feature-pack feat-or-proto))))
    (cond
      ((null? as) #f)
      ((eq? (decoding-arbiter-meta-arbiter-name (car as)) arbiter-name) (car as))
      (else (lp (cdr as))))))

;; Unified 1-line functional law dispatch on a POO feature/proto:
;;   - `cfg = #f` => `DirectFastEvaluator.` zero-overhead compiled path
;;   - `cfg` given => `DualLayerContractEvaluator.` fail-closed `[lo, hi]` clamped path
(def (apply-feature-law feat-or-proto (law-name : :symbol) cfg . args)
  (let ((meta (feature-law feat-or-proto law-name)))
    (unless meta
      (error "apply-feature-law: unknown law in feature pack" law-name))
    (if cfg
      (apply (.@ DualLayerContractEvaluator. .eval-law-with-cfg) meta cfg args)
      (apply (.@ DirectFastEvaluator. .eval-law) meta args))))

;; Unified 1-line gate dispatch switching cleanly between `DirectFastEvaluator.` and `ExplainTraceEvaluator.`.
(def (eval-feature-gate feat-or-proto (gate-name : :symbol) (explain? : :boolean) . args)
  (let ((meta (feature-gate feat-or-proto gate-name)))
    (unless meta
      (error "eval-feature-gate: unknown gate in feature pack" gate-name))
    (if explain?
      (apply (.@ ExplainTraceEvaluator. .eval-gate-explain) meta args)
      (apply (.@ DirectFastEvaluator. .eval-gate) meta args))))

;; Unified 1-line arbiter dispatch switching cleanly between `DirectFastEvaluator.` and `ExplainTraceEvaluator.`.
(def (eval-feature-arbiter feat-or-proto (arbiter-name : :symbol) (explain? : :boolean) . args)
  (let ((meta (feature-arbiter feat-or-proto arbiter-name)))
    (unless meta
      (error "eval-feature-arbiter: unknown arbiter in feature pack" arbiter-name))
    (if explain?
      (apply (.@ ExplainTraceEvaluator. .eval-arbiter-explain) meta args)
      (apply (.@ DirectFastEvaluator. .eval-arbiter) meta args))))

;; Deduplicates tunable specs by parameter name preserving first declaration order.
(def (%dedup-tunable-specs (specs : :list)) => :list
  (let lp ((xs specs) (seen '()) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((sp (:- (car xs) decoding-tunable-spec))
             (nm (decoding-tunable-spec-name sp)))
        (if (memq nm seen)
          (lp (cdr xs) seen acc)
          (lp (cdr xs) (cons nm seen) (cons sp acc)))))))

;; Composes an ordered list of POO decoding features/protos into a validated POO Feature-Graph
;; descriptor ready for downstream Dynamic Config projection & formal audit.
(def (compose-feature-graph (features : :list))
  (let* ((all-packs     (map feature-pack features))
         (all-pids      (map decoding-rule-pack-meta-pack-id all-packs))
         (merged-schema (%dedup-tunable-specs
                          (fold-budget '() all-packs
                            (lambda (acc pk)
                              (append acc (decoding-rule-pack-tunable-schema pk))))))
         (all-audits    (map (lambda (pk) (.call FormalAuditEvaluator. .audit-pack pk)) all-packs))
         (all-valid?    (andmap (lambda (pk) (.call FormalAuditEvaluator. .pack-valid? pk)) all-packs)))
    (.o pack-ids:       all-pids
        packs:          all-packs
        tunable-schema: merged-schema
        audit-ledgers:  all-audits
        valid?:         all-valid?)))

;; Projects an untrusted external `cfg` (alist or hash-table) through the composed Feature Graph's
;; `tunable-schema` (`projectGraphConfig` in Lean 4):
;;   - Every declared `tunable` key is resolved and fail-closed clamped into `[lo, hi]`.
;;   - Any unknown or `sealed` key in `cfg` is strictly dropped (ZERO sealed leakage).
(def (project-feature-graph-config (features : :list) cfg) => :list
  (let* ((graph  (compose-feature-graph features))
         (schema (.@ graph tunable-schema)))
    (map (lambda (sp)
           (using (ts sp :- decoding-tunable-spec)
             (let ((val (if (flonum? ts.default-val)
                          (resolve-tunable-fl cfg ts.name ts.default-val ts.lo ts.hi)
                          (resolve-tunable-fx cfg ts.name ts.default-val ts.lo ts.hi))))
               (cons ts.name val))))
         schema)))

;; Returns `#f` when `cfg` supplies ZERO overrides for any declared `tunable` key
;; (allowing callers to stay on the zero-overhead `DirectFastEvaluator.` direct path),
;; otherwise returns the fail-closed `[lo, hi]` clamped alist from `project-feature-graph-config`.
(def (%cfg-has-key? cfg (key : :symbol)) => :boolean
  (cond
    ((not cfg) #f)
    ((object? cfg) (.slot? cfg key))
    ((hash-table? cfg)
     (or (hash-key? cfg key) (hash-key? cfg (symbol->string key))))
    ((pair? cfg) (and (assq key cfg) #t))
    (else #f)))

(def (project-feature-graph-overrides (features : :list) cfg)
  (if (not cfg)
    #f
    (let* ((graph  (compose-feature-graph features))
           (schema (.@ graph tunable-schema)))
      (let lp ((xs schema))
        (cond
          ((null? xs) #f)
          ((%cfg-has-key? cfg (decoding-tunable-spec-name (:- (car xs) decoding-tunable-spec)))
           (project-feature-graph-config features cfg))
          (else (lp (cdr xs))))))))

;; Pure Lean-bound Dyadic Split-K Partition Floor (`dyadicSplitKFloor` in
;; `DyadicSplitKCausalTauAndFp32GluLaw.lean`):
;; quantizes any positive split count onto the closed dyadic lattice `{1, 2, 4, 8, 16}`,
;; preserving `P <= min(16, maxSplits)` and `>= 128` tokens/split while eliminating all
;; 10 non-power-of-two cache-thrashing split counts (`5..7, 9..15`).
(def (dyadic-splitk-floor (p : :fixnum)) => :fixnum
  (cond
    ((fx>= p 16) 16)
    ((fx>= p 8)  8)
    ((fx>= p 4)  4)
    ((fx>= p 2)  2)
    (else        1)))

;; Pure Lean-bound Pre-Execution Causal Certificate Attribution for `tau(B)`
;; (`resolveTauObservationCertRank` in `DyadicSplitKCausalTauAndFp32GluLaw.lean`):
;; attributes a completed verify wave strictly to its pre-execution certificate rank
;; when supplied (`exec-rank-opt >= 0`), invariant to post-wave entropy-sync morphing.
(def (resolve-tau-observation-cert-rank
       (exec-rank-opt : :fixnum)
       (live-rank     : :fixnum)) => :fixnum
  (if (fx>= exec-rank-opt 0) exec-rank-opt live-rank))

;; Pure Lean-bound Complete Power-of-Two Dyadic Prefill Decomposition & Split-K Horizon Closure
;; (`MultiturnDflashHorizonDyadicPrefillAndForceCloseLaw.lean` Section 1):
;; decomposes ANY positive in-RAM prefill delta `n` into strictly power-of-two widths
;; `c in {1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048}` bounded by `cap` whose sum
;; equals `n`, eliminating arbitrary non-dyadic `gg 50 / 79 / 268 / 467` cache keys.
(def (dyadic-floor-pow2 (x : :fixnum)) => :fixnum
  (cond
    ((fx>= x 2048) 2048)
    ((fx>= x 1024) 1024)
    ((fx>= x 512)  512)
    ((fx>= x 256)  256)
    ((fx>= x 128)  128)
    ((fx>= x 64)   64)
    ((fx>= x 32)   32)
    ((fx>= x 16)   16)
    ((fx>= x 8)    8)
    ((fx>= x 4)    4)
    ((fx>= x 2)    2)
    ((fx>= x 1)    1)
    (else          0)))

(def (dyadic-prefill-decompose
       (inram? : :boolean)
       (n      : :fixnum)
       (cap    : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((not inram?) (list n))
    (else
     (let ((eff-cap (dyadic-floor-pow2 (fxmax 1 (fxmin cap 2048)))))
       (let lp ((rem n) (acc '()))
         (if (fx<= rem 0)
           (reverse acc)
           (let ((c (dyadic-floor-pow2 (fxmin rem eff-cap))))
             (lp (fx- rem c) (cons c acc)))))))))

(def (inram-prefill-splitk-prewarm-positions (cs32? : :boolean)) => :list
  (if cs32? '(0 256 520 1088 2048) '(0 256 520 1088 2048)))

;; Pure Lean-bound Budget-Preserving Multi-Turn DFlash Context Horizon
;; (`MultiturnDflashHorizonDyadicPrefillAndForceCloseLaw.lean` Section 2):
;; upgrades `max-ctx` up to `4096` (or `2048`) strictly when weights + expanded KV + full
;; shortlist reservation fit inside `ram-lim-mb` (zero shortlist shrinkage, zero overrun).
(def (dflash-kv-mib (ctx : :fixnum) (kv-bytes-per-tok : :integer)) => :fixnum
  (if (or (fx<= ctx 0) (<= kv-bytes-per-tok 0))
    0
    (quotient (+ (* ctx kv-bytes-per-tok) 1048575) 1048576)))

(def (dflash-effective-max-ctx
       (req-max-ctx      : :fixnum)
       (ram-lim-mb       : :fixnum)
       (base-no-kv-mb    : :fixnum)
       (kv-bytes-per-tok : :integer)
       (fr-target-mb     : :fixnum)) => :fixnum
  (let ((base (fxmax 64 (fxmin 4096 req-max-ctx))))
    (cond
      ((<= kv-bytes-per-tok 0) base)
      ((<= (+ base-no-kv-mb (dflash-kv-mib 4096 kv-bytes-per-tok) fr-target-mb) ram-lim-mb)
       (fxmax base 4096))
      ((<= (+ base-no-kv-mb (dflash-kv-mib 2048 kv-bytes-per-tok) fr-target-mb) ram-lim-mb)
       (fxmax base 2048))
      (else base))))

;; Pure Lean-bound Single-Authority Force-Close Certificate Tri-Parity & Zero-Overshoot Rollback
;; (`MultiturnDflashHorizonDyadicPrefillAndForceCloseLaw.lean` Section 3):
(def (force-close-cert-authority
       (cb-attached?      : :boolean)
       (pdrv-cb-attached? : :boolean)) => :symbol
  (if (and cb-attached? pdrv-cb-attached?) 'bridge 'direct-pdrv))

(def (force-close-notify-bridge?
       (closed-before? : :boolean)
       (forced-emitted : :fixnum)) => :boolean
  (and (not closed-before?) (fx> forced-emitted 0)))

(def (pipeline-overshoot-rollback-pos
       (s2-stop?  : :boolean)
       (has-rec?  : :boolean)
       (produced  : :fixnum)
       (actual-em : :fixnum)
       (pos-start : :fixnum)
       (cur-pos   : :fixnum)) => :fixnum
  (if (and s2-stop? (not has-rec?) (fx> produced actual-em))
    (fxmax pos-start (fx- cur-pos (fx- produced actual-em)))
    -1))

;; Pure Lean-bound Canonical Compacted Subtag, Split-K Prewarm Deduplication,
;; Idle-Warn In-RAM Background Advise, & Shannon Geometric Horizon Tail Gain Laws
;; (`OoppSubtagPrewarmDedupMadviseAndHorizonTailLaw.lean` Sections 1-4):
(def (mimo-flash-effective-subtag (oopp-compacted? : :boolean) (want-p : :fixnum)) => :fixnum
  (if oopp-compacted? 0 (fxmax 1 want-p)))

;; Pure Lean-bound batch-bounded attention-split subtag normalization
;; (`NeuralDrafterDominanceForceCloseParityAndPrefillClosureLaw.lean` Section 3):
;; normalizes the split subtag to canonical `0` whenever compacted OR `B > max-batch`
;; (bypassing flash-decoding splits), eliminating stale prior-turn prefill cache misses.
(def (mimo-flash-effective-subtag-for-batch
       (oopp-compacted? : :boolean)
       (batch           : :fixnum)
       (max-batch       : :fixnum)
       (want-p          : :fixnum)) => :fixnum
  (if (or oopp-compacted? (fx<= batch 0) (fx> batch max-batch))
    0
    (fxmax 1 want-p)))

;; Pure Lean-bound non-recurrent causal-padded single-wave prefill width & exact tap rows
;; (`NeuralDrafterDominanceForceCloseParityAndPrefillClosureLaw.lean` Sections 3-4):
;; maps non-recurrent In-RAM deltas `3 -> 4`, `5..7 -> 8`, `9..15 -> 16`, and `25..31 -> 32`
;; (0-ULP causal exact, silicon-Pareto vs dyadic split), strictly preserving identity for
;; recurrent models, `17..24` (`16 + padded(1..8)` beats `B=32`), and exact dyadic widths.
(def (causal-padded-prefill-width
       (has-recurrent? : :boolean)
       (inram-strided? : :boolean)
       (n              : :fixnum)) => :fixnum
  (cond
    ((or has-recurrent? (not inram-strided?)) n)
    ((fx= n 3) 4)
    ((and (fx>= n 5) (fx<= n 7)) 8)
    ((and (fx>= n 9) (fx<= n 15)) 16)
    ((and (fx>= n 25) (fx<= n 31)) 32)
    (else n)))

(def (prefill-effective-anchor-pos
       (has-recurrent? : :boolean)
       (tot            : :fixnum)
       (req-anc        : :fixnum)) => :fixnum
  (if has-recurrent?
    (fxmax 0 (fxmin tot req-anc))
    (fxmax 0 tot)))

(def (dyadic-causal-prefill-decompose
       (has-recurrent? : :boolean)
       (inram?         : :boolean)
       (n              : :fixnum)
       (cap            : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((not inram?) (list n))
    (else
     (let ((eff-cap (dyadic-floor-pow2 (fxmax 1 (fxmin cap 2048)))))
       (let lp ((rem n) (acc '()))
         (if (fx<= rem 0)
           (reverse acc)
           (let* ((pad (causal-padded-prefill-width has-recurrent? inram? rem))
                  (c   (if (and (fx> pad rem) (fx<= pad eff-cap))
                         rem
                         (dyadic-floor-pow2 (fxmin rem eff-cap)))))
             (lp (fx- rem c) (cons c acc)))))))))

(def (dflash-causal-padded-tap-rows
       (real-n       : :fixnum)
       (padded-width : :fixnum)) => :fixnum
  (fxmin (fxmax 0 real-n) (fxmax 0 padded-width)))

(def (inram-prewarm-compacted-positions) => :list
  '(0))

;; Complete 2D attention-regime prewarm horizons (`AmxGqaPrewarmParityAndSiliconTauLaw.lean` Section 2):
;; includes `400` (`[384, 512)`, `amx-gqa-tier = 1` & `mimo-splits = 1`) alongside short/mid/long Split-K horizons.
(def (inram-prewarm-decode-positions (cs32? : :boolean) (fast-warm? : :boolean)) => :list
  (if fast-warm?
    (if cs32? '(0 256) '(0))
    (if cs32? '(0 256 400 520 1088) '(0 400 520 1088))))

(def (inram-shortlist-prewarm-positions (cs32? : :boolean)) => :list
  (if cs32? '(0 256 400 520 1088 2048) '(0 400 520 1088 2048)))

(def (silence-warm-pre-dflash-fast-warm?
       (has-dflash-plan?     : :boolean)
       (post-hook-reclosure? : :boolean)) => :boolean
  (and has-dflash-plan? (not post-hook-reclosure?)))

(def (inram-bg-advise-layer-admissible?
       (inram-strided?   : :boolean)
       (yield-requested? : :boolean)
       (active-turns     : :fixnum)
       (pressure-lvl     : :fixnum)
       (swapout-rate     : :fixnum)) => :boolean
  (and inram-strided?
       (not yield-requested?)
       (fx= active-turns 0)
       (fx<= pressure-lvl 1)
       (fx<= swapout-rate 0)))

;; Pure Lean-bound Early Single-Flight Interruptible Background `MADV_WILLNEED` Launch Guard
;; (`WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw.lean` Section 1):
;; permits launching background SSD read-ahead immediately after core open (overlapping
;; with CPU-only tape prewarm and auxiliary drafter attach) strictly once per slot open,
;; failing closed under Over-RAM, slot switch, or live-turn yield.
(def (inram-bg-advise-launch-admissible?
       (inram-strided?    : :boolean)
       (already-launched? : :boolean)
       (yield-requested?  : :boolean)
       (same-slot?        : :boolean)
       (early-phase?      : :boolean := #f)
       (pressure-lvl      : :fixnum := 0)) => :boolean
  (and inram-strided?
       (not already-launched?)
       (not yield-requested?)
       same-slot?
       (or (not early-phase?) (fx<= pressure-lvl 0))))

(def (dflash-horizon-tail-gain-milli (emp-p-milli : :fixnum)) => :fixnum
  (let ((p (fxmax 0 (fxmin 960 emp-p-milli))))
    (if (fx< p 500)
      0
      (let* ((mm (lambda (a b) (fxquotient (fx* a b) 1000)))
             (p2 (mm p p))
             (p4 (mm p2 p2))
             (p8 (mm p4 p4)))
        (let lp ((i 0 :- :fixnum) (cur p8 :- :fixnum) (acc 0 :- :fixnum))
          (if (fx>= i 8)
            acc
            (lp (fx+ i 1) (mm cur p) (fx+ acc cur))))))))

;; Pure Lean-bound Decoupled Dual-Capacity FR-Spec Shortlist & Zero-Overshoot Logits Law
;; (`FullCoverage64kDraftShortlistAndLogitsBoundLaw.lean` Sections 1 & 3):
;; preserves `k-target` (`>= V/3`) verbatim for coverage-exact target LM-head while
;; sizing the packed `Q4_0_GPU` drafter table to a 64-aligned cap in `[16384, 65536]`
;; (default `65536`: exact `32` hardware top-k splits, 100% bilingual ASCII core + 3.3x CJK core).
(def (dflash-draft-frspec-k
       (k-target   : :fixnum)
       (vocab-size : :fixnum)
       (draft-cap  : :fixnum := 65536)) => :fixnum
  (let* ((eff-cap  (fx* (fxquotient (clamp-fx draft-cap 16384 65536) 64) 64))
         (bounded  (fxmax 0 (fxmin k-target vocab-size)))
         (aligned  (fx* (fxquotient bounded 64) 64)))
    (cond
      ((fx< aligned 256) (fxmin bounded eff-cap))
      ((fx<= aligned eff-cap) aligned)
      (else eff-cap))))

(def (dflash-logits-buf-bytes
       (block-size : :fixnum)
       (kfr-draft  : :fixnum)) => :fixnum
  (fx* (fx* (fxmax 1 block-size) (fxmax 1 kfr-draft)) 4))

;; Pure Lean-bound Tier-0 Bilingual Prefix Split Law
;; (`TieredBilingualDraftShortlistAndStageSlotTailClosureLaw.lean` Section 1):
;; partitions `[0 .. k-head-draft)` after `pin + bytes + cjk1` so BOTH top multi-char CJK
;; (40% reservation) AND top ASCII/code (60% reservation) sit inside the drafter's
;; immutable core prefix while conserving 100% of the target `[0 .. lim)` token set.
(def (tiered-bilingual-prefix-counts
       (k-head-draft : :fixnum)
       (np           : :fixnum)
       (nb           : :fixnum)
       (nc1          : :fixnum)
       (na           : :fixnum)
       (ncN          : :fixnum))
  (let* ((fixed     (fx+ (fxmax 0 np) (fx+ (fxmax 0 nb) (fxmax 0 nc1))))
         (avail     (fxmax 0 (fx- (fxmax 0 k-head-draft) fixed)))
         (na0       (fxmax 0 na))
         (ncN0      (fxmax 0 ncN))
         (want-cjk  (fxmin ncN0 (fxquotient (fx* avail 40) 100)))
         (want-asc  (fxmin na0 (fxmax 0 (fx- avail want-cjk))))
         (rem1      (fxmax 0 (fx- avail (fx+ want-cjk want-asc))))
         (extra-cjk (fxmin (fx- ncN0 want-cjk) rem1))
         (rem2      (fxmax 0 (fx- rem1 extra-cjk)))
         (extra-asc (fxmin (fx- na0 want-asc) rem2)))
    (values (fx+ want-asc extra-asc) (fx+ want-cjk extra-cjk))))

;; Pure Lean-bound Bijective `stage-slot = 0 -> 1` Dyadic Prefill Tail Clone Law
;; (`TieredBilingualDraftShortlistAndStageSlotTailClosureLaw.lean` Section 2):
;; clones all interior (`run-lm? = #f`), wide tail (`bw >= 16`), AND dyadic small
;; prefill tail (`bw in {1, 2, 4, 8}`, non-shortlist) entries so final dyadic prefill
;; chunks landing on `stage-slot = 1` suffer ZERO tape misses.
(def (inram-stage-slot-clone-key-admissible?
       (run-lm?          : :boolean)
       (bw               : :fixnum)
       (shortlist-active? : :boolean)) => :boolean
  (or (not run-lm?)
      (fx>= bw 16)
      (and (not shortlist-active?)
           (or (fx= bw 1) (fx= bw 2) (fx= bw 4) (fx= bw 8)))))

;; Pure Lean-bound O(1) Bijective `ind-cache` `stage-slot = 0 -> 1` Handle-Rebind
;; Clone Predicate (`FastCoalescerWideBk128AndIndCacheCloneLaw.lean` Section 3):
;; selects non-compacted linear `ZeroUlpExact` non-shortlist prefill entries
;; (`lm? = #f` for `B in {1,2,4,8,16}` and `lm? = #t` for `B in {1,2,4,8}`)
;; anchored on `(tok0, plan0)` for O(1) handle-rebind cloning into `stage-slot = 1`.
(def (inram-ind-cache-stage-slot-clone-key-admissible?
       (bw     : :fixnum)
       (lm?    : :boolean)
       (comp?  : :boolean)
       (lin?   : :boolean)
       (fl-sp  : :fixnum)
       (sl-buf : :fixnum)
       (tokb   : :fixnum)
       (planb  : :fixnum)
       (tok0   : :fixnum)
       (plan0  : :fixnum)) => :boolean
  (and (or (fx= bw 1) (fx= bw 2) (fx= bw 4) (fx= bw 8) (fx= bw 16)
           (and (not lm?) (or (fx= bw 32) (fx= bw 64))))
       (not comp?)
       lin?
       (fx>= fl-sp 65536)
       (fx< sl-buf 0)
       (or (not lm?) (fx<= bw 8))
       (fx= tokb tok0)
       (fx= planb plan0)))

;; Prefetch-continuous graft-only Trace-JIT preemption admission
;; (`PersistentAstAndGraftOnlyTraceJitLaw.lean` Section 1):
;; never preempts healthy active DFlash (`df-on? && df-not-in-cd?`), preventing
;; self-sustaining prefetch-suppression cascades while admitting cooldown/absent rescue.
(def (trace-jit-preempt-dflash-admissible?
       (fed-is-tj?    : :boolean)
       (df-on?        : :boolean)
       (df-not-in-cd? : :boolean)
       (aux-cand?     : :boolean)) => :boolean
  (and aux-cand?
       fed-is-tj?
       (or (not df-on?) (not df-not-in-cd?))))

;; Pure Lean-bound Core-Calibrated M=8 Hardware-Quantum Dark-Slot Fill
;; (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean` Section 1):
;; expands an admitted core width `core-n in [3, 7]` up to `min(added, 8)`
;; strictly when `tau8 <= tau-core * 112 / 100` (flat M=8 hardware tile quantum).
(def (core-calibrated-m8-fill-width
       (core-n         : :fixnum)
       (added          : :fixnum)
       (tau-core-milli : :fixnum)
       (tau8-milli     : :fixnum)) => :fixnum
  (let ((lim (fxmin (fxmax 1 added) 8)))
    (if (and (fx>= core-n 3)
             (fx< core-n lim)
             (fx> tau-core-milli 0)
             (<= (* tau8-milli 100) (* tau-core-milli 112)))
      lim
      (fxmin core-n added))))

;; Unbiased right-censored core observation count for calibration EWMAs
;; (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean` Section 1):
;; prevents dark-slot tail tokens from biasing `diff-cal-q16` or `emp-p-ewma` downward.
(def (core-calibrated-obs-count (n-acc : :fixnum) (core-spine-w : :fixnum)) => :fixnum
  (fxmin (fxmax 0 n-acc) (fxmax 1 core-spine-w)))

;; Predictive B=16 super-wave verify cap
;; (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean` Section 2):
;; unlocks full `16` when active diffusion block size is already `>= 16` so stale EWMA
;; cannot lock out Bellman-evaluated `B=16` trees, while preserving `tile-cliff-cap` for `<= 8`.
(def (super-wave-verify-cap
       (active-blk     : :fixnum)
       (raw-cap        : :fixnum)
       (tile-cliff-cap : :fixnum)) => :fixnum
  (if (and (fx>= active-blk 16) (fx>= raw-cap 16))
    16
    (fxmin raw-cap tile-cliff-cap)))

;; Deep-context exact verbatim B=16 super-wave preemption admission
;; (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean` Section 3):
;; permits long high-confidence verbatim spans (`aux-n >= 12`, `match-len >= 6`)
;; to run a single wide `B=16` super-wave even over a ready `B=8` neural prefetch.
(def (deep-verbatim-superwave-admissible?
       (aux-n          : :fixnum)
       (match-len      : :fixnum)
       (raw-cap        : :fixnum)
       (base-eligible? : :boolean)) => :boolean
  (and base-eligible?
       (fx>= aux-n 12)
       (fx>= match-len 6)
       (fx>= raw-cap 12)))

;; Effective match-rate prior (bps) for deep-context verbatim super-waves.
(def (deep-verbatim-effective-r-bps
       (aux-n          : :fixnum)
       (match-len      : :fixnum)
       (raw-cap        : :fixnum)
       (base-r-bps     : :fixnum)
       (base-eligible? : :boolean)) => :fixnum
  (if (deep-verbatim-superwave-admissible? aux-n match-len raw-cap base-eligible?)
    (fxmax base-r-bps 8500)
    base-r-bps))
