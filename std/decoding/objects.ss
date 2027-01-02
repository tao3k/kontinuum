;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss"
        "rules.ss"
        "funcs.ss"
        "syntax.ss"
        "./core-laws.ss"
        "./tile-cliff-and-ast-laws.ss")

(export
  +quantum-4to8-max-bps+
  +cal-q16-min+
  +cal-b2-init+
  +cal-b2-max+
  +cal-obs-floor+
  +prefetch-static-h-cap-mbits+
  decoding-ratio-bps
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
  decoding-quantum-step-4-to-8-admitted?
  unbiased-b2-cal-q16
  hw-tau-bucket
  quantum-ceiling
  adaptive-quantum-ratio-bps
  quantum-fill-width
  predraft-h-cap-mbits
  predraft-h-cap-mbits/cfg
  predraft-h-cap-mbits/meta
  effective-predraft-tau-milli
  effective-predraft-tau-milli/cfg
  effective-predraft-tau-milli/meta
  moe-aware-fork-prob-floor-milli
  moe-aware-fork-prob-floor-milli/cfg
  moe-aware-fork-prob-floor-milli/meta
  moe-aware-max-forks
  moe-aware-max-forks/cfg
  moe-aware-max-forks/meta
  telescoping-calibrated-el-milli
  telescoping-calibrated-el-milli/cfg
  telescoping-calibrated-el-milli/meta
  effective-stability-cap-n
  paragraph-loop-effective-min-match
  think-close-by-skeleton-admissible?
  prewarm-aligned-small-delta-chunks
  prefetch-h-cap-mbits
  prefetch-h-cap-mbits/cfg
  prefetch-h-cap-mbits/meta
  prefetch-launch-admissible?
  prefetch-launch-admissible?/explain
  prefetch-launch-admissible?/meta
  roi-observe-admissible?
  roi-observe-admissible?/explain
  roi-observe-admissible?/meta
  adaptive-union-cap-pct
  adaptive-union-cap-pct/cfg
  adaptive-union-cap-pct/meta
  mi-preserving-union-cap-pct
  mi-preserving-union-cap-pct/cfg
  mi-preserving-union-cap-pct/meta
  horizon-saturated?
  next-horizon-sat-streak
  cert-relax-dwell-threshold
  cert-relax-h-admissible?
  b1-t1-calibration-mode
  inram-coal-init-tau-milli
  precommit-entropy-sync-dispatch
  postwave-entropy-poll-required?
  silicon-entropy-ewma-next-mbits
  robust-t1-obs-us
  next-t1-us-ewma
  bf16-ground-width-bucket
  bf16-ground-rows-per-tg
  bf16-v4-admissible?
  symmetric-roi-base-b1-us
  async-stash-cap-flush-admissible?
  inram-eblk-backoff-next
  aux-preempt-dflash-admissible?
  aux-preempt-dflash-admissible?/explain
  aux-preempt-dflash-admissible?/meta
  tree-spine-capacity
  spine-preserving-max-forks
  spine-preserving-max-forks/cfg
  spine-preserving-max-forks/meta
  inram-eblk-wakeup-h-cap
  inram-eblk-wakeup-h-cap/cfg
  inram-eblk-wakeup-h-cap/meta
  inram-eblk-probation-wakeup?
  inram-eblk-probation-wakeup?/explain
  inram-eblk-probation-wakeup?/meta
  inram-eblk-probation-wakeup-state
  bf16-ground-max-chunk
  target-lmhead-shortlist-coverage-admissible?
  target-lmhead-shortlist-coverage-admissible?/explain
  target-lmhead-shortlist-coverage-admissible?/meta
  target-lmhead-batch-shortlist-admissible?
  target-lmhead-batch-shortlist-admissible?/explain
  target-lmhead-batch-shortlist-admissible?/meta
  frspec-adaptive-k-v2
  oov-tail-repack-admissible?
  frspec-dynamic-head-size
  frspec-pack-slice-plan
  spine-tip-extension-admissible?
  spine-tip-extension-admissible?/explain
  spine-tip-extension-admissible?/meta
  spine-tip-extended-nodes
  spine-tip-parent-index
  fresh-turn-calibration-reset-required?
  kv-regime-contraction-detected?
  kv-sync-aligned-pos
  quiescent-think-excision-admissible?
  quiescent-excision-next-done
  reasoning-parser-fastpath-admissible?
  horizon-commit-verify-cap
  superstage-fusion-batch-admissible?
  kv-regime-b1-recal-required?
  kv-regime-tau-damp-milli
  exact-bitplane-pruner-uma-admissible?
  eagle-adaptive-tree-width
  eagle-adaptive-tree-width/cfg
  eagle-adaptive-tree-width/meta
  bpat-renewal-reward-admits?
  jacobi-adaptive-window-width
  jacobi-adaptive-window-width/cfg
  jacobi-adaptive-window-width/meta
  multi-drafter-wave-arbitrate
  multi-drafter-wave-arbitrate/explain
  multi-drafter-wave-arbitrate/meta
  ast-symbol-preempt-min-len
  ast-symbol-preempt-min-len/cfg
  ast-symbol-preempt-min-len/meta
  ast-cross-drafter-extension-budget
  ast-cross-drafter-extension-budget/cfg
  ast-cross-drafter-extension-budget/meta
  ast-cross-drafter-graft-admissible?
  ast-cross-drafter-graft-admissible?/explain
  ast-cross-drafter-graft-admissible?/meta
  multi-drafter-ast-wave-arbitrate
  multi-drafter-ast-wave-arbitrate/explain
  multi-drafter-ast-wave-arbitrate/meta
  tile-cliff-crossing-admissible?
  tile-cliff-crossing-admissible?/explain
  tile-cliff-crossing-admissible?/meta
  tile-cliff-verify-cap
  tile-cliff-verify-cap/cfg
  tile-cliff-verify-cap/meta
  ast-multihop-chain-budget
  ast-multihop-chain-budget/cfg
  ast-multihop-chain-budget/meta
  ast-indent-continuation-admissible?
  ast-indent-continuation-admissible?/explain
  ast-indent-continuation-admissible?/meta
  ast-dflash-unavailable-rescue-admissible?
  ast-dflash-unavailable-rescue-admissible?/explain
  ast-dflash-unavailable-rescue-admissible?/meta
  ast-rescue-effective-width
  aux-verify-width-cliff-cap
  aux-verify-width-cliff-cap/cfg
  aux-verify-width-cliff-cap/meta
  aux-preempt-prefetch-aware?
  aux-preempt-prefetch-aware?/explain
  aux-preempt-prefetch-aware?/meta
  aux-preempt-context-match-admissible?
  aux-preempt-context-match-admissible?/explain
  aux-preempt-context-match-admissible?/meta
  trace-jit-preempt-dflash-admissible?
  core-calibrated-m8-fill-width
  core-calibrated-obs-count
  super-wave-verify-cap
  deep-verbatim-superwave-admissible?
  deep-verbatim-effective-r-bps
  dead-token-horizon-cap
  dyadic-small-delta-prefill-chunks
  inram-ind-cache-prefill-width?
  inram-ind-cache-b1-pruner-admissible?
  shortlist-prewarm-mode-tag-required?
  inram-prefill-effective-cert-rank
  inram-ind-cache-prefill-stage-slots
  inram-prefill-chunk-stage-slot
  inram-prefill-slot-closure-complete?
  BpatGovernorRulePack.
  DflashRulePack.
  Eagle3RulePack.
  Eagle4RulePack.
  JacobiRulePack.
  StreamingAstRulePack.
  BpatGovernorDecodingProto.
  DflashDecodingProto.
  Eagle3DecodingProto.
  Eagle4DecodingProto.
  JacobiDecodingProto.
  StreamingAstDecodingProto.
  canonical-std-decoding-specs)

(declare (block) (standard-bindings) (extended-bindings))

;; Pure Lean-bound Bidirectional KV-Regime `B=1` Baseline Recalibration (`SMH-4b`,
;; `OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw.lean`):
;; Detects >= 2x KV context shifts (both expansion `187 -> 3864` and contraction
;; `3864 -> 41`) when `max(cal-pos, cur-pos) >= 512`, preventing stale short-context
;; baselines from falsely locking out `4K+` speculation and stale `4K+` baselines from
;; over-admitting slow speculation on short turns.
(def (kv-regime-b1-recal-required?
       (cal-valid? : :boolean) (cal-pos : :fixnum) (cur-pos : :fixnum)) => :boolean
  (and cal-valid?
       (let ((hi (fxmax (fxmax 0 cal-pos) (fxmax 0 cur-pos)))
             (lo (fxmax 1 (fxmin (fxmax 0 cal-pos) (fxmax 0 cur-pos)))))
         (and (fx>= hi 512)
              (fx>= hi (fx* 2 lo))))))

(def (kv-regime-tau-damp-milli
       (cur-milli : :fixnum)
       (prior-milli : :fixnum)
       (old-pos : :fixnum)
       (new-pos : :fixnum)) => :fixnum
  (let ((base (if (kv-regime-contraction-detected? old-pos new-pos)
                (fxquotient (fx+ cur-milli prior-milli) 2)
                cur-milli)))
    (fxmax 1000 base)))

;; Pure Lean-bound Zero-ULP Bitplane LM-Head Pruner Tightness & UMA Memory-Wall Law
;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 6):
;; strictly requires BOTH residual tightness (`0 < residual-ratio-bps <= 2200`,
;; refuting naive L2 Cauchy-Schwarz `10000 bps` and loose 2-bit `3400 bps`) AND
;; strict UMA working-set headroom (`working-set-mib + extra-plane-mib <= safe-ram-budget-mib`).
(def (exact-bitplane-pruner-uma-admissible?
       (residual-ratio-bps : :fixnum)
       (extra-plane-mib : :fixnum)
       (working-set-mib : :fixnum)
       (safe-ram-budget-mib : :fixnum)
       (zero-ulp-exact? : :boolean)) => :boolean
  (and zero-ulp-exact?
       (fx> residual-ratio-bps 0)
       (fx<= residual-ratio-bps 2200)
       (<= (+ (max 0 working-set-mib) (max 0 extra-plane-mib))
           (max 0 safe-ram-budget-mib))))

;; Pure EAGLE-3 / EAGLE-4 0-regret Shannon renewal-reward tree width governor
;; (`eagleAdaptiveTreeWidth` in Lean 4, Theorems 12-13):
(decoding-law eagle-adaptive-tree-width
  stage:      topology
  law:        'InramHeadroomQ4ArenaAndStdDecodingPurityLaw.eagleAdaptiveTreeWidth
  invariants: '(zero-regret-b1-collapse bounded-width lossless-0ulp)
  sealed:     ((min-spec-width 2)
               (min-width 1))
  tunable:    ((extra-margin-milli 0 (0 250) milli))
  inputs:     ((exp-tokens-b2-milli : :fixnum)
               (tau2-milli : :fixnum)
               (desired-width : :fixnum)
               (max-draft-width : :fixnum)
               (hw-cap : :fixnum))
  output:     :fixnum
  body:
    (let ((cap (fxmin max-draft-width hw-cap)))
      (cond
        ((fx<= cap min-width) min-width)
        ((fx<= exp-tokens-b2-milli (fx+ tau2-milli extra-margin-milli)) min-width)
        (else (clamp-fx desired-width min-spec-width cap)))))

;; Pure Shannon/BPAT renewal-reward admission:
(def (bpat-renewal-reward-admits?
       (exp-tokens-milli : :fixnum)
       (tau-milli : :fixnum)
       (margin-milli : :fixnum := 0)) => :boolean
  (fx> exp-tokens-milli (fx+ tau-milli (fxmax 0 margin-milli))))

;; Pure Jacobi fixed-point lookahead window sizing (0-regret bounded in `[1, cap]`):
(decoding-law jacobi-adaptive-window-width
  stage:      topology
  law:        'InramHeadroomQ4ArenaAndStdDecodingPurityLaw.jacobiAdaptiveWindowWidth
  invariants: '(zero-regret-b1-collapse bounded-width lossless-0ulp)
  sealed:     ((max-hw-window 16))
  tunable:    ((cold-window-cap 8 (4 12) tokens)
               (hot-streak-min  2 (1 4)  waves))
  inputs:     ((ngram-hit-len : :fixnum)
               (accept-streak : :fixnum)
               (hw-cap : :fixnum))
  output:     :fixnum
  body:
    (let ((cap (clamp-fx hw-cap 1 max-hw-window)))
      (cond
        ((fx<= ngram-hit-len 0) 1)
        ((fx>= accept-streak hot-streak-min) (fxmin cap (fx+ 1 ngram-hit-len)))
        (else (fxmin (fxmin cold-window-cap cap) (fx+ 1 ngram-hit-len))))))

;; Pure Declarative Multi-Drafter Wave Arbiter
;; (`StdDecodingRuleAlgebraAndDualContractLaw.lean` Section 4):
(decoding-arbitrate multi-drafter-wave-arbitrate
  invariants: '(hard-escape-dominance preserve-paid-prefetch bounded-width lossless-0ulp)
  inputs:     ((hard-esc? : :boolean)
               (df-cap : :fixnum)
               (df-on? : :boolean)
               (df-pf-hit? : :boolean)
               (df-not-cd? : :boolean)
               (df-admitted? : :boolean)
               (gram-len : :fixnum)
               (ast-len : :fixnum)
               (smin : :fixnum)
               (graft-n : :fixnum))
  rules:
    ((hard-esc?
      => (select 'none 1 hard-escape-active))
     ((and (fx>= gram-len 6)
           (aux-preempt-dflash-admissible? gram-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-preempt))
     ((and (fx>= ast-len (fxmax 6 smin))
           (aux-preempt-dflash-admissible? ast-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-preempt))
     ((and df-on? df-admitted?)
      => (select 'dflash (fxmin (fxmax 1 df-cap) (fxmax 1 graft-n)) dflash-primary-with-graft))
     ((fx> gram-len 1)
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-fallback))
     ((fx> ast-len 1)
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-fallback))
     (else
      => (select 'none 1 fallback-direct-b1))))

;; Pure Declarative Cross-Drafter Structured Streaming AST / Symbol-Tree Acceleration Laws
;; (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` Sections 3-4):
(decoding-law ast-symbol-preempt-min-len
  stage:      arbitrate
  law:        'Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.astSymbolPreemptMinLen
  invariants: '(prose-safe antitone-in-ast-evidence bounded-range lossless-0ulp)
  sealed:     ((abs-min-len 3)
               (abs-max-len 12))
  tunable:    ((ast-base-min-len 6 (4 10) tokens)
               (ast-symbol-bonus 2 (0 3)  tokens)
               (ast-delim-bonus  1 (0 2)  tokens))
  inputs:     ((in-code? : :boolean)
               (symbol-exact? : :boolean)
               (delim-depth : :fixnum)
               (smin : :fixnum))
  output:     :fixnum
  body:
    (let* ((hi-floor   (fxmax ast-base-min-len smin))
           (hi-clamped (clamp-fx hi-floor abs-min-len abs-max-len)))
      (if (not in-code?)
        hi-clamped
        (let ((raw (fx- (fx- hi-floor (if symbol-exact? ast-symbol-bonus 0))
                        (if (fx>= delim-depth 1) ast-delim-bonus 0))))
          (clamp-fx raw abs-min-len hi-clamped)))))

(decoding-law ast-cross-drafter-extension-budget
  stage:      topology
  law:        'Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.astCrossDrafterExtensionBudget
  invariants: '(capacity-safe bounded-extension monotone-in-code lossless-0ulp)
  sealed:     ((max-ast-ext 12))
  tunable:    ((ast-prose-ext-cap 4 (2 8)  tokens)
               (ast-code-ext-cap  8 (4 12) tokens))
  inputs:     ((dn : :fixnum)
               (df-cap : :fixnum)
               (in-code? : :boolean)
               (symbol-exact? : :boolean)
               (delim-depth : :fixnum))
  output:     :fixnum
  body:
    (if (or (fx< dn 2) (fx>= dn df-cap))
      0
      (let* ((spare (fx- df-cap dn))
             (cap   (if in-code?
                      (fxmin max-ast-ext
                             (fx+ ast-code-ext-cap
                                  (if (and symbol-exact? (fx>= delim-depth 1)) 2 0)))
                      (fxmin max-ast-ext ast-prose-ext-cap))))
        (fxmin spare cap))))

(decoding-gate-chain ast-cross-drafter-graft-admissible?
  authority:  'ast-symbol-topology
  invariants: '(zero-gpu-draft-cost symbol-exact-moe-admit lossless-0ulp)
  inputs:     ((in-code? : :boolean)
               (cand-len : :fixnum)
               (match-depth : :fixnum)
               (df-cap : :fixnum)
               (has-moe? : :boolean)
               (symbol-exact? : :boolean))
  rules:
    (((fx< df-cap 2) => (reject verify-cap-too-small))
     ((fx< cand-len 2) => (reject ast-chain-too-short))
     ((and (not in-code?) (not symbol-exact?)) => (reject prose-without-exact-symbol))
     ((and has-moe? (not symbol-exact?) (fx< match-depth 4)) => (reject moe-shallow-ast-match))
     (else => (allow ast-cross-drafter-graft-admitted))))

(decoding-arbitrate multi-drafter-ast-wave-arbitrate
  invariants: '(hard-escape-dominance preserve-paid-prefetch ast-aware-preemption bounded-width lossless-0ulp)
  inputs:     ((hard-esc? : :boolean)
               (df-cap : :fixnum)
               (df-on? : :boolean)
               (df-pf-hit? : :boolean)
               (df-not-cd? : :boolean)
               (df-admitted? : :boolean)
               (gram-len : :fixnum)
               (ast-len : :fixnum)
               (ast-min-len : :fixnum)
               (graft-n : :fixnum))
  rules:
    ((hard-esc?
      => (select 'none 1 hard-escape-active))
     ((and (fx>= gram-len 6)
           (aux-preempt-dflash-admissible? gram-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-preempt))
     ((and (fx>= ast-len (clamp-fx ast-min-len 3 12))
           (aux-preempt-dflash-admissible? ast-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-preempt))
     ((and df-on? df-admitted?)
      => (select 'dflash (fxmin (fxmax 1 df-cap) (fxmax 1 graft-n)) dflash-primary-with-graft))
     ((fx> gram-len 1)
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-fallback))
     ((fx> ast-len 1)
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-fallback))
     (else
      => (select 'none 1 fallback-direct-b1))))

;; Canonical Feature Rule Packs (0 sealed leakage; unified schema & audit ledger).
(decoding-rule-pack BpatGovernorRulePack.
  pack-id:  'bpat-governor
  laws:     (adaptive-union-cap-pct/meta mi-preserving-union-cap-pct/meta inram-eblk-wakeup-h-cap/meta)
  gates:    (roi-observe-admissible?/meta inram-eblk-probation-wakeup?/meta
             aux-preempt-dflash-admissible?/meta target-lmhead-shortlist-coverage-admissible?/meta)
  arbiters: (multi-drafter-wave-arbitrate/meta multi-drafter-ast-wave-arbitrate/meta))

(decoding-rule-pack DflashRulePack.
  pack-id:  'dflash
  laws:     (predraft-h-cap-mbits/meta effective-predraft-tau-milli/meta
             moe-aware-fork-prob-floor-milli/meta moe-aware-max-forks/meta
             telescoping-calibrated-el-milli/meta
             prefetch-h-cap-mbits/meta spine-preserving-max-forks/meta
             tile-cliff-verify-cap/meta aux-verify-width-cliff-cap/meta)
  gates:    (prefetch-launch-admissible?/meta roi-observe-admissible?/meta
             inram-eblk-probation-wakeup?/meta spine-tip-extension-admissible?/meta
             tile-cliff-crossing-admissible?/meta aux-preempt-prefetch-aware?/meta)
  arbiters: (multi-drafter-wave-arbitrate/meta multi-drafter-ast-wave-arbitrate/meta))

(decoding-rule-pack Eagle3RulePack.
  pack-id:  'eagle3
  laws:     (eagle-adaptive-tree-width/meta)
  gates:    (roi-observe-admissible?/meta)
  arbiters: ())

(decoding-rule-pack Eagle4RulePack.
  pack-id:  'eagle4
  laws:     (eagle-adaptive-tree-width/meta spine-preserving-max-forks/meta)
  gates:    (roi-observe-admissible?/meta spine-tip-extension-admissible?/meta)
  arbiters: (multi-drafter-wave-arbitrate/meta multi-drafter-ast-wave-arbitrate/meta))

(decoding-rule-pack JacobiRulePack.
  pack-id:  'jacobi
  laws:     (jacobi-adaptive-window-width/meta)
  gates:    (roi-observe-admissible?/meta)
  arbiters: ())

(decoding-rule-pack StreamingAstRulePack.
  pack-id:  'streaming-ast
  laws:     (ast-symbol-preempt-min-len/meta ast-cross-drafter-extension-budget/meta
             ast-multihop-chain-budget/meta)
  gates:    (ast-cross-drafter-graft-admissible?/meta spine-tip-extension-admissible?/meta
             aux-preempt-dflash-admissible?/meta ast-indent-continuation-admissible?/meta
             ast-dflash-unavailable-rescue-admissible?/meta)
  arbiters: (multi-drafter-ast-wave-arbitrate/meta))

;; Canonical POO Prototypes for Standard Exact Decoding Algorithms (all validated fail-closed).
(.def (BpatGovernorDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'bpat-governor
  paper-family:      'shannon-bpat
  owner-plane:       'std
  verification-mode: 'governor
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  admits?:           bpat-renewal-reward-admits?
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?
  quantum-ratio-bps: adaptive-quantum-ratio-bps
  quantum-fill:      quantum-fill-width
  roi-observe-admit?: roi-observe-admissible?
  mi-union-cap-pct:  mi-preserving-union-cap-pct
  cert-relax-dwell:  cert-relax-dwell-threshold
  b1-t1-cal-mode:    b1-t1-calibration-mode
  precommit-sync?:   precommit-entropy-sync-dispatch
  entropy-ewma-next: silicon-entropy-ewma-next-mbits
  robust-t1-us:      robust-t1-obs-us
  symmetric-roi-b1:  symmetric-roi-base-b1-us
  eblk-backoff-next: inram-eblk-backoff-next
  aux-preempt-ok?:   aux-preempt-dflash-admissible?
  eblk-prob-wake?:   inram-eblk-probation-wakeup?
  target-sl-cov?:    target-lmhead-shortlist-coverage-admissible?
  spine-ext-ok?:     spine-tip-extension-admissible?
  fresh-cal-reset?:  fresh-turn-calibration-reset-required?
  kv-tau-damp:       kv-regime-tau-damp-milli
  pruner-uma-ok?:    exact-bitplane-pruner-uma-admissible?
  rule-pack:         BpatGovernorRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema BpatGovernorRulePack.))

(def %horizon-saturated-fn horizon-saturated?)

(.def (DflashDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'dflash
  paper-family:      'block-diffusion
  owner-plane:       'std
  verification-mode: 'block-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  initial-active-block-size: (lambda ((eff-blk : :fixnum)) (if (fx>= eff-blk 8) 8 4))
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?
  unbiased-b2-cal:   unbiased-b2-cal-q16
  quantum-fill:      quantum-fill-width
  prefetch-admit?:   prefetch-launch-admissible?
  roi-observe-admit?: roi-observe-admissible?
  horizon-saturated?: %horizon-saturated-fn
  b1-t1-cal-mode:    b1-t1-calibration-mode
  inram-tau-milli:   inram-coal-init-tau-milli
  precommit-sync?:   precommit-entropy-sync-dispatch
  bf16-width-bucket: bf16-ground-width-bucket
  bf16-v4-admit?:    bf16-v4-admissible?
  symmetric-roi-b1:  symmetric-roi-base-b1-us
  async-stash-cap?:  async-stash-cap-flush-admissible?
  eblk-backoff-next: inram-eblk-backoff-next
  aux-preempt-ok?:   aux-preempt-dflash-admissible?
  tree-spine-cap:    tree-spine-capacity
  spine-max-forks:   spine-preserving-max-forks
  eblk-prob-wake?:   inram-eblk-probation-wakeup?
  bf16-max-chunk:    bf16-ground-max-chunk
  target-sl-cov?:    target-lmhead-shortlist-coverage-admissible?
  target-batch-sl?:  target-lmhead-batch-shortlist-admissible?
  frspec-k-v2:       frspec-adaptive-k-v2
  oov-repack-ok?:    oov-tail-repack-admissible?
  frspec-dyn-head:   frspec-dynamic-head-size
  frspec-slice-plan: frspec-pack-slice-plan
  spine-ext-ok?:     spine-tip-extension-admissible?
  spine-ext-nodes:   spine-tip-extended-nodes
  fresh-cal-reset?:  fresh-turn-calibration-reset-required?
  kv-tau-damp:       kv-regime-tau-damp-milli
  pruner-uma-ok?:    exact-bitplane-pruner-uma-admissible?
  tile-cliff-ok?:    tile-cliff-crossing-admissible?
  tile-cliff-cap:    tile-cliff-verify-cap
  aux-cliff-cap:     aux-verify-width-cliff-cap
  aux-preempt-pf?:   aux-preempt-prefetch-aware?
  dead-horizon-cap:  dead-token-horizon-cap
  rule-pack:         DflashRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema DflashRulePack.))

(.def (Eagle3DecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'eagle3
  paper-family:      'feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  tap-layer-count:   3
  select-width:      eagle-adaptive-tree-width
  rule-pack:         Eagle3RulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema Eagle3RulePack.))

;; EAGLE-4 extends EAGLE-3 via open-recursive POO inheritance (wider adaptive multi-branch tree).
(.def (Eagle4DecodingProto. self [Eagle3DecodingProto.])
  algorithm-id:      'eagle4
  paper-family:      'scalable-feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   32
  adaptive-depth?:   #t
  select-width:      eagle-adaptive-tree-width
  rule-pack:         Eagle4RulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema Eagle4RulePack.))

(.def (JacobiDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'jacobi
  paper-family:      'fixed-point-jacobi
  owner-plane:       'std
  verification-mode: 'fixed-point-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  select-width:      jacobi-adaptive-window-width
  rule-pack:         JacobiRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema JacobiRulePack.))

(.def (StreamingAstDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'streaming-ast
  paper-family:      'streaming-ast-symbol-tree
  owner-plane:       'std
  verification-mode: 'ast-graft-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  preempt-min-len:   ast-symbol-preempt-min-len
  extension-budget:  ast-cross-drafter-extension-budget
  multihop-budget:   ast-multihop-chain-budget
  graft-admissible?: ast-cross-drafter-graft-admissible?
  indent-admissible?: ast-indent-continuation-admissible?
  rescue-admissible?: ast-dflash-unavailable-rescue-admissible?
  rescue-width:       ast-rescue-effective-width
  arbitrate-wave:    multi-drafter-ast-wave-arbitrate
  rule-pack:         StreamingAstRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema StreamingAstRulePack.))

(def (canonical-std-decoding-specs)
  (list DflashDecodingProto.
        Eagle3DecodingProto.
        Eagle4DecodingProto.
        JacobiDecodingProto.
        BpatGovernorDecodingProto.
        StreamingAstDecodingProto.))

(for-each validate-decoding-algorithm! (canonical-std-decoding-specs))
