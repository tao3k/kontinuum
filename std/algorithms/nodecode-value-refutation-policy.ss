;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/nodecode-value-refutation-policy
;;; Feature:   First-Principles Mathematical Value Proofs & Counterexample Refutation
;;;            Oracle for Kontinuum's Scale-Free (`1M-10M+` Context) Universal
;;;            Quotient-DFA No-Decode Research Roads (`NVPR-1..22`).
;;;
;;; Constitutional Purpose:
;;;   Before committing runtime engineering to any candidate No-Decode optimization,
;;;   this SSOT policy evaluates BOTH:
;;;     1. Soundness inside the 4-D Shannon Rate-Distortion, Residency & Engine-Purity
;;;        Envelope (`|Δ ln Z| <= 20 mnats`, additive `Σ R_h^LCB <= 105 mnats`,
;;;        `<= 5 GiB` single-machine residency at `1M-10M+` context, ZERO application
;;;        tool-table coupling in the inference engine core, causal DAG order, Merkle
;;;        cold-reload provenance, 1-Lipschitz softcap conservatism);
;;;     2. Strict `J/VCA` Economic Dominance against Maxwell's Demon observer cost,
;;;        linear-prefill `10M` residency blowup, needle-washout re-prefill, Sparse-MoE
;;;        expert-union blowup, and cold-restart re-crystallization tax.
;;;
;;; Formal Grounding:
;;;   - Lean 4 + LeanPoo `BackwardSearch` & `bind_code_contract`:
;;;       `dev/proofs/lean/NoDecodeValueAndPathRefutationSafety.lean`
;;;   - Quint Spec:
;;;       `dev/proofs/quint/nodecode_value_and_path_refutation_safety_spec.qnt`
;;;
;;; Strictly ZERO C/FFI, ZERO mutable globals, ZERO floating-point drift, O(1) pure.

(import (only-in :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
                 +ecc-max-mimo-tile-rows+
                 +max-partition-log-z-drift-milli+
                 +max-risk-lcb-milli-nats+
                 +min-epistemic-milli-nats-per-mj+)
        (only-in :tao3k/kontinuum/std/algorithms/depth-exit-waterfill-continuum-policy
                 +dewc-max-layers+))

(export
  +nvpr-max-trie-hops+
  +nvpr-bp-scale+
  +nvpr-min-amdahl-save-bp+
  +nvpr-residency-cap-mib+
  +nvpr-max-shortlist-branch+
  +nvpr-verdict-admit-dominant+
  +nvpr-verdict-reject-unsound+
  +nvpr-verdict-reject-negative-jvca+
  +nvpr-verdict-defer-amdahl-capped+
  +nvpr-dfa-action-zero-gpu-fastforward+
  +nvpr-dfa-action-shortlist-collapse+
  +nvpr-dfa-action-plas-wavefront+
  +nvpr-dfa-action-reject-unsound+
  nvpr-softcap-margin-conservative?
  nvpr-depth-exit-observer-net-positive?
  nvpr-depth-exit-material-turn-gain?
  nvpr-dense-nodecode-amdahl-capped?
  nvpr-oopp-nodecode-dominant?
  nvpr-linear-prefill-residency-safe?
  nvpr-scale-free-cut-nodecode-dominant?
  nvpr-trie-joint-risk-sound?
  nvpr-trie-nodecode-dominant?
  nvpr-dfa-state-collapse-action
  nvpr-mimo-dark-slot-dominant?
  nvpr-think-trap-causal-order-sound?
  nvpr-kontgar-cold-persist-sound?
  nvpr-kontgar-cold-persist-dominant?
  nvpr-evaluate-path-verdict)

(def +nvpr-max-trie-hops+                  4)
(def +nvpr-bp-scale+                       10000)
(def +nvpr-min-amdahl-save-bp+             500)   ;; 5.00% minimum turn-level J/VCA materiality
(def +nvpr-residency-cap-mib+              5120)  ;; 5.0 GiB single-machine residency wall
(def +nvpr-max-shortlist-branch+           64)
(def +nvpr-verdict-admit-dominant+         'admit-dominant)
(def +nvpr-verdict-reject-unsound+         'reject-unsound-envelope)
(def +nvpr-verdict-reject-negative-jvca+   'reject-negative-jvca)
(def +nvpr-verdict-defer-amdahl-capped+    'defer-amdahl-capped)
(def +nvpr-dfa-action-zero-gpu-fastforward+ 'dfa-zero-gpu-fastforward)
(def +nvpr-dfa-action-shortlist-collapse+   'dfa-shortlist-collapse)
(def +nvpr-dfa-action-plas-wavefront+       'dfa-plas-wavefront)
(def +nvpr-dfa-action-reject-unsound+       'dfa-reject-unsound)

;; ============================================================================
;; Law I: Softcap 1-Lipschitz Contraction & Mid-Layer Depth-Exit Observer Cost
;; ============================================================================

;; Because `f_c(x) = c * tanh(x / c)` has derivative `sech^2(x / c) in (0, 1]`,
;; post-softcap logit gap `u_gap <= raw_gap`. Thus `u_gap > bound` strictly
;; implies `raw_gap > bound` (never unsound for argmax preservation!).
(def (nvpr-softcap-margin-conservative? (softcap-milli : :fixnum)
                                        (u-gap-milli : :fixnum)
                                        (raw-gap-milli : :fixnum)
                                        (tail-bound-milli : :fixnum)) => :boolean
  (and (fx>= softcap-milli 0)
       (fx> tail-bound-milli 0)
       (fx>= raw-gap-milli u-gap-milli)
       (fx> u-gap-milli tail-bound-milli)))

;; Maxwell's Demon Observer-Cost Law for Mid-Layer Depth Early-Exit:
;; Net expected step energy saved > 0 IFF:
;;   `(10000 - resume_bp) * (L_max - l*) * step_uj > 10000 * L_max * probe_uj`.
(def (nvpr-depth-exit-observer-net-positive? (exit-layer : :fixnum)
                                             (total-layers : :fixnum)
                                             (step-uj : :fixnum)
                                             (probe-uj : :fixnum)
                                             (resume-prob-bp : :fixnum)) => :boolean
  (and (fx> exit-layer 0)
       (fx> total-layers exit-layer)
       (fx<= total-layers +dewc-max-layers+)
       (fx> step-uj 0)
       (fx>= probe-uj 0)
       (fx>= resume-prob-bp 0)
       (fx<= resume-prob-bp +nvpr-bp-scale+)
       (> (* (fx- +nvpr-bp-scale+ resume-prob-bp)
             (* (fx- total-layers exit-layer) step-uj))
          (* +nvpr-bp-scale+ (* total-layers probe-uj)))))

;; Turn-level Amdahl Materiality Gate for Mid-Layer Depth Early-Exit:
;; Across a turn with `prefill_tokens` fresh tokens, single-token exit must save
;; `>= 5%` of total turn energy (`20 * (saved_num - probe_num) >= turn_num`).
(def (nvpr-depth-exit-material-turn-gain? (exit-layer : :fixnum)
                                          (total-layers : :fixnum)
                                          (step-uj : :fixnum)
                                          (probe-uj : :fixnum)
                                          (resume-prob-bp : :fixnum)
                                          (prefill-tokens : :fixnum)) => :boolean
  (and (fx> prefill-tokens 0)
       (nvpr-depth-exit-observer-net-positive?
         exit-layer total-layers step-uj probe-uj resume-prob-bp)
       (let ((saved-num (* (fx- +nvpr-bp-scale+ resume-prob-bp)
                           (* (fx- total-layers exit-layer) step-uj)))
             (probe-num (* +nvpr-bp-scale+ (* total-layers probe-uj)))
             (turn-num  (* +nvpr-bp-scale+ (* prefill-tokens (* total-layers step-uj)))))
         (>= (* 20 (- saved-num probe-num)) turn-num))))

;; ============================================================================
;; Law II: Million-Context (`1M-10M+`) Scale-Free Residency & Dual Collapse Law
;; ============================================================================

;; Proves when pure dense-prefill `K = 0` No-Decode is Amdahl-capped (< 10% total
;; turn savings) because uncollapsed linear prefill dominates short decision output.
(def (nvpr-dense-nodecode-amdahl-capped? (dense-prefill-uj : :fixnum)
                                         (decode-waves-saved : :fixnum)
                                         (wave-uj : :fixnum)) => :boolean
  (and (fx> dense-prefill-uj 0)
       (fx>= decode-waves-saved 0)
       (fx> wave-uj 0)
       (let ((dec-uj (* decode-waves-saved wave-uj)))
         (< (* 10 dec-uj) (+ dense-prefill-uj dec-uj)))))

;; Local Focal-Cut `OOPP` Dominance Law (Refuting Needle-Washout Re-Prefill Traps):
;; Inside a bounded focal cut, `OOPP` with retained fraction `oopp_keep_bp < 10000`
;; strictly beats dense cut prefill IFF needle-washout escape does not erase savings.
(def (nvpr-oopp-nodecode-dominant? (dense-prefill-uj : :fixnum)
                                   (oopp-keep-bp : :fixnum)
                                   (escape-prob-bp : :fixnum)
                                   (retry-penalty-uj : :fixnum)) => :boolean
  (and (fx> dense-prefill-uj 0)
       (fx> oopp-keep-bp 0)
       (fx< oopp-keep-bp +nvpr-bp-scale+)
       (fx>= escape-prob-bp 0)
       (fx<= escape-prob-bp +nvpr-bp-scale+)
       (fx>= retry-penalty-uj 0)
       (< (+ (* oopp-keep-bp dense-prefill-uj)
             (* escape-prob-bp (+ dense-prefill-uj retry-penalty-uj)))
          (* +nvpr-bp-scale+ dense-prefill-uj))))

;; Million/Ten-Million-Token Linear-Compressor Residency Wall Refutation:
;; Any linear `O(alpha * P)` prefill compressor (even `OOPP 9.85x`, `keep_bp=1015`)
;; fits inside `residency_cap_mib` (5 GiB = 5120 MiB) IFF:
;;   `corpus_toks * keep_bp * kv_kib_per_tok <= residency_cap_mib * 1024 * 10000`.
;; At `P = 10,000,000`, `10M * 1015 * 32 > 5120 * 1024 * 10000` -> REFUTED!
(def (nvpr-linear-prefill-residency-safe? (corpus-toks : :fixnum)
                                          (keep-bp : :fixnum)
                                          (kv-kib-per-tok : :fixnum)
                                          (residency-cap-mib : :fixnum)) => :boolean
  (and (fx> corpus-toks 0)
       (fx> keep-bp 0)
       (fx<= keep-bp +nvpr-bp-scale+)
       (fx> kv-kib-per-tok 0)
       (fx> residency-cap-mib 0)
       (fx<= residency-cap-mib +nvpr-residency-cap-mib+)
       (<= (* (* corpus-toks keep-bp) kv-kib-per-tok)
           (* (* residency-cap-mib 1024) +nvpr-bp-scale+))))

;; True `1M-10M+` Scale-Free Input-Output Dual Collapse Law:
;; When Law 30 `KONTGAR1` `O(|C| log P)` selective cold hydration mounts ONLY the
;; causal focal cone `focal_cone_toks << corpus_toks` inside `<= 5 GiB` residency,
;; autoregressive decode re-emerges as the dominant bottleneck, and Quotient-DFA
;; No-Decode cuts total end-to-end `J/VCA` by `>= 50%`:
;;   1. `0 < focal_cone_toks < corpus_toks` AND `focal_cone_toks * kv_kib <= cap * 1024`
;;   2. `dfa_collapse_uj < decode_waves_saved * wave_uj`
;;   3. `2 * (decode_waves_saved * wave_uj - dfa_collapse_uj) >= hydrate_uj + decode_waves_saved * wave_uj`.
(def (nvpr-scale-free-cut-nodecode-dominant? (corpus-toks : :fixnum)
                                             (focal-cone-toks : :fixnum)
                                             (kv-kib-per-tok : :fixnum)
                                             (residency-cap-mib : :fixnum)
                                             (hydrate-uj : :fixnum)
                                             (decode-waves-saved : :fixnum)
                                             (wave-uj : :fixnum)
                                             (dfa-collapse-uj : :fixnum)) => :boolean
  (and (fx> focal-cone-toks 0)
       (fx> corpus-toks focal-cone-toks)
       (fx> kv-kib-per-tok 0)
       (fx> residency-cap-mib 0)
       (fx<= residency-cap-mib +nvpr-residency-cap-mib+)
       (fx> hydrate-uj 0)
       (fx> decode-waves-saved 0)
       (fx> wave-uj 0)
       (fx>= dfa-collapse-uj 0)
       (<= (* focal-cone-toks kv-kib-per-tok) (* residency-cap-mib 1024))
       (let ((dec-uj (* decode-waves-saved wave-uj)))
         (and (< dfa-collapse-uj dec-uj)
              (>= (* 2 (- dec-uj dfa-collapse-uj))
                  (+ hydrate-uj dec-uj))))))

;; ============================================================================
;; Law III: Universal Domain-Agnostic Quotient-DFA State-Degree Collapse
;; ============================================================================

;; Chain-Rule Additive Sub-Log-Risk Law across DFA/Trie hops:
;; Joint risk `Σ R_h^LCB <= max_risk_mnats <= 105` (refuting naive per-hop checks),
;; plus strict-prefix boundary/EOS disambiguation.
(def (nvpr-trie-joint-risk-sound? (hop-count : :fixnum)
                                  (sum-hop-risk-mnats : :fixnum)
                                  (max-risk-mnats : :fixnum)
                                  (open-defeaters : :fixnum)
                                  (has-strict-prefix? : :boolean)
                                  (eos-disambiguated? : :boolean)) => :boolean
  (and (fx>= hop-count 1)
       (fx<= hop-count +nvpr-max-trie-hops+)
       (fx>= max-risk-mnats 0)
       (fx<= max-risk-mnats +max-risk-lcb-milli-nats+)
       (fx>= sum-hop-risk-mnats 0)
       (fx<= sum-hop-risk-mnats max-risk-mnats)
       (fx= open-defeaters 0)
       (or (not has-strict-prefix?) eos-disambiguated?)))

;; Multi-Hop DFA/Trie Branch Collapse Dominance over Full-Vocab Decode.
(def (nvpr-trie-nodecode-dominant? (hop-count : :fixnum)
                                   (sum-hop-risk-mnats : :fixnum)
                                   (max-risk-mnats : :fixnum)
                                   (open-defeaters : :fixnum)
                                   (has-strict-prefix? : :boolean)
                                   (eos-disambiguated? : :boolean)
                                   (full-decode-waves : :fixnum)
                                   (shortlist-wave-uj : :fixnum)
                                   (full-wave-uj : :fixnum)) => :boolean
  (and (nvpr-trie-joint-risk-sound?
         hop-count sum-hop-risk-mnats max-risk-mnats open-defeaters
         has-strict-prefix? eos-disambiguated?)
       (fx> full-decode-waves 0)
       (fx> shortlist-wave-uj 0)
       (fx> full-wave-uj 0)
       (< (* hop-count shortlist-wave-uj)
          (* full-decode-waves full-wave-uj))))

;; Universal General-Purpose Inference Engine Primitive (ZERO Application Tool-Table Coupling):
;; Dispatches SOLELY on Quotient-DFA state out-degree `|Σ(s)|` and additive risk:
;;   - `not engine_domain_agnostic?` OR `out_degree <= 0` OR `open_defeaters > 0`
;;     OR `sum_risk > max_risk` -> `'dfa-reject-unsound`
;;   - `out_degree == 1`        -> `'dfa-zero-gpu-fastforward` (`0` GPU waves!)
;;   - `2 <= out_degree <= M`   -> `'dfa-shortlist-collapse` (`mg_lmhead_shortlist`, `0` full vocab!)
;;   - `out_degree > M`         -> `'dfa-plas-wavefront` (open span decode!)
(def (nvpr-dfa-state-collapse-action (out-degree : :fixnum)
                                     (max-shortlist-branch : :fixnum)
                                     (sum-risk-mnats : :fixnum)
                                     (max-risk-mnats : :fixnum)
                                     (open-defeaters : :fixnum)
                                     (engine-domain-agnostic? : :boolean)) => :symbol
  (cond
    ((or (not engine-domain-agnostic?)
         (fx<= out-degree 0)
         (fx< max-shortlist-branch 2)
         (fx> max-shortlist-branch +nvpr-max-shortlist-branch+)
         (fx< max-risk-mnats 0)
         (fx> max-risk-mnats +max-risk-lcb-milli-nats+)
         (fx< sum-risk-mnats 0)
         (fx> sum-risk-mnats max-risk-mnats)
         (not (fx= open-defeaters 0)))
     +nvpr-dfa-action-reject-unsound+)
    ((fx= out-degree 1)
     +nvpr-dfa-action-zero-gpu-fastforward+)
    ((fx<= out-degree max-shortlist-branch)
     +nvpr-dfa-action-shortlist-collapse+)
    (else
     +nvpr-dfa-action-plas-wavefront+)))

;; ============================================================================
;; Law IV: Hardware-Packed MIMO 8x8 Dark-Slot Amortization vs MoE Union Blowup
;; ============================================================================

(def (nvpr-mimo-dark-slot-dominant? (k-probes : :fixnum)
                                    (spine-experts : :fixnum)
                                    (union-experts : :fixnum)
                                    (base-weight-uj : :fixnum)
                                    (per-row-uj : :fixnum)
                                    (sync-overhead-uj : :fixnum)
                                    (max-log-z-drift-mnats : :fixnum)
                                    (min-probe-density-mnats-per-mj : :fixnum)) => :boolean
  (and (fx>= k-probes 2)
       (fx<= k-probes +ecc-max-mimo-tile-rows+)
       (fx> spine-experts 0)
       (fx>= union-experts spine-experts)
       (fx> base-weight-uj 0)
       (fx>= per-row-uj 0)
       (fx>= sync-overhead-uj 0)
       (fx>= max-log-z-drift-mnats 0)
       (fx<= max-log-z-drift-mnats +max-partition-log-z-drift-milli+)
       (fx>= min-probe-density-mnats-per-mj +min-epistemic-milli-nats-per-mj+)
       (< (+ (* union-experts base-weight-uj)
             (* spine-experts (+ (* k-probes per-row-uj) sync-overhead-uj)))
          (* spine-experts (* k-probes (+ base-weight-uj per-row-uj))))))

;; ============================================================================
;; Law V: Hole-DAG Think-Trap Causal Order & KONTGAR1 Cold Cartridge Provenance
;; ============================================================================

(def (nvpr-think-trap-causal-order-sound? (upstream-defeaters : :fixnum)
                                          (downstream-depends-on-upstream? : :boolean)
                                          (upstream-resolved? : :boolean)) => :boolean
  (or (fx= upstream-defeaters 0)
      (not downstream-depends-on-upstream?)
      upstream-resolved?))

(def (nvpr-kontgar-cold-persist-sound? (model-digest-match? : :boolean)
                                       (epoch-match? : :boolean)
                                       (cone-disjoint? : :boolean)) => :boolean
  (and model-digest-match? epoch-match? cone-disjoint?))

(def (nvpr-kontgar-cold-persist-dominant? (model-digest-match? : :boolean)
                                          (epoch-match? : :boolean)
                                          (cone-disjoint? : :boolean)
                                          (cold-uj : :fixnum)
                                          (l0-uj : :fixnum)
                                          (hydrate-uj : :fixnum)
                                          (hits-per-restart : :fixnum)
                                          (restart-count : :fixnum)) => :boolean
  (and (nvpr-kontgar-cold-persist-sound? model-digest-match? epoch-match? cone-disjoint?)
       (fx> cold-uj 0)
       (fx>= l0-uj 0)
       (fx>= hydrate-uj 0)
       (fx>= hits-per-restart 2)
       (fx>= restart-count 1)
       (< (+ hydrate-uj (* 2 l0-uj)) (* 2 cold-uj))))

;; ============================================================================
;; Master Path-Selection Verdict Oracle
;; ============================================================================

(def (nvpr-evaluate-path-verdict (envelope-sound? : :boolean)
                                 (net-jvca-positive? : :boolean)
                                 (material-turn-gain? : :boolean)) => :symbol
  (cond
    ((not envelope-sound?)      +nvpr-verdict-reject-unsound+)
    ((not net-jvca-positive?)   +nvpr-verdict-reject-negative-jvca+)
    ((not material-turn-gain?)  +nvpr-verdict-defer-amdahl-capped+)
    (else                       +nvpr-verdict-admit-dominant+)))
