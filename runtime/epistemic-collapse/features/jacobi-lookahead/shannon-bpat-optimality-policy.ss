;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy
;;;
;;; Declarative L1 JSON-Prototype POO Policy & Dimensionless Shannon Beyond-Bandwidth
;;; (`BPAT`) Optimality Predicates (`SB-1..SB-12`).
;;;
;;; Bound 1-to-1 with:
;;;   - JSON Prototype: `./specs/shannon-bpat-decode-optimality-default.json`
;;;   - Lean 4 Proof:   `dev/proofs/lean/ShannonEntropyBpat/ShannonBpatDecodeOptimality.lean`
;;;   - Quint Spec:     `dev/proofs/quint/shannon-entropy-bpat/shannon_bpat_decode_optimality_spec.qnt`
;;;   - Attack Catalog: `dev/proofs/attacks/shannon-bpat-decode-optimality-attack.json`
;;;
;;; Strictly machine-agnostic & model-agnostic: ZERO hardcoded hardware GB/s or
;;; model byte constants, ZERO C/FFI, ZERO `std/` additions.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  ShannonBpatDecodeOptimalityContract
  ShannonBpatDecodeOptimalityPolicy.
  shannon-bpat-observer-admissible?
  shannon-bpat-stability-observer-admissible?
  shannon-bpat-compute-residency-admissible?
  shannon-bpat-pruner-roi-admissible?
  shannon-bpat-coalesced-moe-required?
  shannon-bpat-mcone-width-admissible?
  shannon-bpat-safe-collapse-width
  shannon-bpat-inram-prefill-chunk-cap
  shannon-bpat-live-turn-ttft-admissible?
  shannon-bpat-resident-breaker-avail
  shannon-bpat-birth-swapout-rate
  shannon-bpat-dflash-live-wiring-admissible?
  shannon-bpat-inram-cert-dispatch-mode
  shannon-bpat-c4-sync-tap-preserved?
  shannon-bpat-dflash-tap-dyadic-eligible?
  shannon-bpat-dflash-safe-prefill-rows
  shannon-bpat-dflash-lazy-stash-safe?
  shannon-bpat-live-bridge-init-rank
  shannon-bpat-mimo-split-zero-wipe-safe?
  shannon-bpat-greedy-sensor-poll-rows
  shannon-bpat-greedy-closed-loop-cert-safe?
  shannon-bpat-softcap-apply-safe?
  shannon-bpat-dflash-cooldown-policy-safe?
  shannon-bpat-prewarm-verify-closure-safe?
  shannon-bpat-code-fence-cert-safe?
  shannon-bpat-warm-path-closure-safe?
  shannon-bpat-coal-ind-reg-lean-safe?
  shannon-bpat-inram-pareto-use-coal?
  shannon-bpat-achieves-gain?)

(declare (block) (standard-bindings) (extended-bindings))

(def ShannonBpatDecodeOptimalityContract
  (ProtoRecord
    (list (list 'policy-id                         ProtoString  "shannon-bpat-decode-optimality-default")
          (list 'max-observer-cost-ratio-bps       ProtoInteger 900)
          (list 'max-stability-observer-pct        ProtoInteger 2)
          (list 'min-bpat-gain-bps                 ProtoInteger 10300)
          (list 'inram-compute-max-ram-pct         ProtoInteger 72)
          (list 'cold-lookup-max-bpt-bps-of-active ProtoInteger 1)
          (list 'mcone-min-cones                   ProtoInteger 4)
          (list 'mcone-max-cones                   ProtoInteger 16)
          (list 'mcone-require-zero-prompt-rewrite ProtoBool #t)
          (list 'mcone-require-live-root-reuse     ProtoBool #t)
          (list 'coalesced-moe-min-batch           ProtoInteger 2)
          (list 'coalesced-moe-max-batch           ProtoInteger 16)
          (list 'require-pruner-bpat-roi           ProtoBool #t)
          (list 'pruner-min-speedup-bps            ProtoInteger 10200)
          (list 'certified-sparse-min-margin-milli ProtoInteger 2600)
          (list 'certified-sparse-pert-coeff-milli ProtoInteger 300)
          (list 'distinguish-pathological-entropy  ProtoBool #t)
          (list 'require-zero-silent-fallback      ProtoBool #t))))

(def ShannonBpatDecodeOptimalityPolicy.
  (json-proto ShannonBpatDecodeOptimalityContract "./specs/shannon-bpat-decode-optimality-default.json"))

;; Maxwell's Demon observer/drafter cost ratio bound (`SB-2`): `eta_obs_bps <= max_obs_bps`.
(def (shannon-bpat-observer-admissible?
       (eta-obs-bps : :fixnum)
       (max-obs-bps : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. max-observer-cost-ratio-bps) :fixnum)))
  => :boolean
  (and (fx>= eta-obs-bps 0) (fx<= eta-obs-bps max-obs-bps)))

;; `ADS-2a` stability observer budget (`<= 2%`).
(def (shannon-bpat-stability-observer-admissible?
       (obs-pct : :fixnum)
       (max-pct : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. max-stability-observer-pct) :fixnum)))
  => :boolean
  (and (fx>= obs-pct 0) (fx<= obs-pct max-pct)))

;; Cold O(1) lookup decoupling (`SB-4`): compute residency admits iff GPU compute
;; weights fit `inram-compute-max-ram-pct` AND per-token cold lookup bytes are
;; negligible (`<= cold-lookup-max-bpt-bps-of-active` of active wave traffic).
(def (shannon-bpat-compute-residency-admissible?
       (compute-mib : :fixnum) (host-ram-mib : :fixnum)
       (cold-bpt-bps : :fixnum := 0)
       (max-ram-pct : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. inram-compute-max-ram-pct) :fixnum))
       (max-cold-bps : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. cold-lookup-max-bpt-bps-of-active) :fixnum)))
  => :boolean
  (and (fx> compute-mib 0)
       (fx> host-ram-mib 0)
       (fx>= cold-bpt-bps 0)
       (fx<= cold-bpt-bps max-cold-bps)
       (<= (* compute-mib 100) (* host-ram-mib max-ram-pct))))

;; Pruner BPAT ROI guard (`SB-3`): rejects any pruner whose wave latency/cost is
;; not strictly faster than native fused LM-Head by `pruner-min-speedup-bps`.
(def (shannon-bpat-pruner-roi-admissible?
       (cost-native : :fixnum) (cost-pruner : :fixnum)
       (min-speedup-bps : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. pruner-min-speedup-bps) :fixnum)))
  => :boolean
  (and (fx> cost-native 0)
       (fx> cost-pruner 0)
       (>= (* cost-native 10000) (* cost-pruner min-speedup-bps))))

;; Cross-token MoE coalescing obligation (`SB-5`): required for all multi-token waves `B in 2..16`.
(def (shannon-bpat-coalesced-moe-required?
       (batch-b : :fixnum)
       (min-b : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. coalesced-moe-min-batch) :fixnum))
       (max-b : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. coalesced-moe-max-batch) :fixnum)))
  => :boolean
  (and (fx>= batch-b min-b) (fx<= batch-b max-b)))

;; Causal antichain `M-Cone` lane width admissibility (`SB-9`).
(def (shannon-bpat-mcone-width-admissible?
       (cones-w : :fixnum)
       (min-w : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. mcone-min-cones) :fixnum))
       (max-w : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. mcone-max-cones) :fixnum)))
  => :boolean
  (and (fx>= cones-w min-w) (fx<= cones-w max-w)))

;; Pathological abliterated entropy firewall (`SB-7` / `ADS-7`): collapses width to `1`
;; whenever an abliterated model triggers an active repetition-loop veto.
(def (shannon-bpat-safe-collapse-width
       (abliterated? : :boolean) (loop-veto-active? : :boolean) (requested-width : :fixnum)
       (distinguish? : :boolean := (and (.@ ShannonBpatDecodeOptimalityPolicy. distinguish-pathological-entropy) #t)))
  => :fixnum
  (if (and abliterated? distinguish? loop-veto-active?)
    1
    (fxmax 1 requested-width)))

;; In-RAM zero-copy strided prefill chunk cap (`SB-13`): prevents 8x-16x WARNING-pressure collapse to 64.
(def (shannon-bpat-inram-prefill-chunk-cap
       (inram-strided? : :boolean)
       (pressure-level : :fixnum)
       (default-prewired-cap : :fixnum := 512)) => :fixnum
  (if inram-strided?
    (if (fx<= pressure-level 1) 1024 64)
    (if (fx= pressure-level 0) default-prewired-cap 64)))

;; Live turn TTFT path guard (`SB-14`): requires primed warm residency & forbids sync aux drafter load.
(def (shannon-bpat-live-turn-ttft-admissible?
       (warm-residency-primed? : :boolean)
       (sync-aux-load-on-live-turn? : :boolean)) => :boolean
  (and warm-residency-primed? (not sync-aux-load-on-live-turn?)))

;; Resident-model host-telemetry breaker availability (`SB-15`): prevents false HTTP 500
;; when a resident model dips `zero-swap` below `r-trip` under healthy XNU headroom,
;; while failing closed on `kpres >= 2`, `eff-avail < 1024 MiB`, or `kfree-pct < 25%`.
(def (shannon-bpat-resident-breaker-avail
       (eff-avail : :fixnum) (total-ram : :fixnum) (kfree-pct : :fixnum)
       (kpres : :fixnum) (r-recover : :fixnum)) => :fixnum
  (if (and (fx< kpres 2) (fx>= eff-avail 1024) (fx>= kfree-pct 25))
    (let ((k-avail (fxquotient (fx* total-ram kfree-pct) 100)))
      (fxmin r-recover (fxmax eff-avail k-avail)))
    eff-avail))

;; Birth vs live swapout projection (`SB-15`): suppresses one-time cold-prime swapout burst
;; ONLY at breaker birth under healthy XNU headroom; live refresh always preserves raw swapout.
(def (shannon-bpat-birth-swapout-rate
       (is-birth? : :boolean) (raw-swapout : :fixnum)
       (eff-avail : :fixnum) (kfree-pct : :fixnum) (kpres : :fixnum)) => :fixnum
  (if (and is-birth? (fx< kpres 2) (fx>= eff-avail 1024) (fx>= kfree-pct 25))
    0
    raw-swapout))

;; Live IDWR DFlash session wiring admissibility (`SB-16`): requires full-vocab or ranked
;; multilingual shortlist, synced entropy governor, and full prompt-row grounding.
(def (shannon-bpat-dflash-live-wiring-admissible?
       (uses-full-vocab? : :boolean) (has-ranked-shortlist? : :boolean)
       (has-synced-gov? : :boolean)
       (prompt-len : :fixnum) (max-tap-rows : :fixnum) (grounded-rows : :fixnum)) => :boolean
  (and (or uses-full-vocab? has-ranked-shortlist?)
       has-synced-gov?
       (fx>= grounded-rows (fxmin prompt-len max-tap-rows))))

;; Certificate-aware in-RAM strided Pareto dispatch (`SB-17`):
;; On fused-GU MoE (`not split-gu?`), `Coalesced-Ind` strictly Pareto-dominates
;; 8x8 Grouped-GEMM for `B in 2..16` under `ArgmaxInvariant (52429)` & `BoundedKl (39322)`,
;; while `ZeroUlpExact (65536)` `B >= 8` stays on `Grouped-GEMM` (147ms vs 177ms at B=16).
(def (shannon-bpat-inram-cert-dispatch-mode
       (inram-ready? : :boolean) (split-gu? : :boolean) (coal-ready? : :boolean) (tmp-ok? : :boolean)
       (B : :fixnum) (min-gg-b : :fixnum) (res-floor-q16 : :fixnum)) => :symbol
  (cond
    ((not inram-ready?) 'fallback)
    ((fx= B 1) 'indirect-1cb)
    ((and (not split-gu?) coal-ready? (fx>= B 2) (fx<= B 16) (fx< res-floor-q16 65536))
     'coalesced-ind-1cb)
    (else
     (let ((eff-min (if split-gu? (fxmin min-gg-b 4) min-gg-b)))
       (if (and (fx>= B eff-min) tmp-ok?) 'grouped-gemm-1cb 'indirect-1cb)))))

;; C4 rewriter stack post-op tap preservation (`SB-18`).
(def (shannon-bpat-c4-sync-tap-preserved?
       (tap-registered? : :boolean) (tap-active-after? : :boolean) (double-invoked? : :boolean)) => :boolean
  (and (or (not tap-registered?) tap-active-after?) (not double-invoked?)))

;; Dyadic batch-patchable DFlash tap & bounded last-chunk prefill grounding (`SB-19`).
(def (shannon-bpat-dflash-tap-dyadic-eligible? (B : :fixnum) (max-tap-rows : :fixnum)) => :boolean
  (and (fx> B 0) (fx<= B max-tap-rows)))

(def (shannon-bpat-dflash-safe-prefill-rows
       (need-rows : :fixnum) (last-chunk-rows : :fixnum)
       (max-tap-rows : :fixnum) (ctx-room : :fixnum)) => :fixnum
  (fxmax 0 (fxmin need-rows (fxmin last-chunk-rows (fxmin max-tap-rows ctx-room)))))

;; Coalesced lazy B=1 DFlash tap stashing FIFO & disjointness (`SB-20`).
(def (shannon-bpat-dflash-lazy-stash-safe?
       (ctx-len : :fixnum) (pending-stash : :fixnum) (target-pos : :fixnum)
       (max-tap-rows : :fixnum) (stash-base : :fixnum) (stash-cap : :fixnum)
       (tap-buf-rows : :fixnum)) => :boolean
  (and (fx= (fx+ ctx-len pending-stash) target-pos)
       (fx<= pending-stash stash-cap)
       (fx<= max-tap-rows stash-base)
       (fx<= (fx+ stash-base stash-cap) tap-buf-rows)))

;; Live turn bridge initial certificate rank preserving think-oopp phase cert (`SB-21`).
(def (shannon-bpat-live-bridge-init-rank
       (dec-rk : :fixnum) (span-guard-rk : :fixnum) (in-protected-span? : :boolean)) => :fixnum
  (if in-protected-span? (fxmax dec-rk span-guard-rk) dec-rk))

;; Stack-depth-invariant zero-wipe composable subtag MimoFlash cache transition (`SB-22`).
(def (shannon-bpat-mimo-split-zero-wipe-safe?
       (stack-depth : :fixnum) (subtag-encodes-split? : :boolean) (global-wipe? : :boolean)) => :boolean
  (and (fx>= stack-depth 0) subtag-encodes-split? (not global-wipe?)))

;; Committed-span LogitEntropySensor polling & greedy closed-loop tri-parity guard (`SB-23`).
(def (shannon-bpat-greedy-sensor-poll-rows
       (n-acc : :fixnum) (batch-b : :fixnum)) => :fixnum
  (fxmin (fxmax 1 n-acc) (fxmax 1 batch-b)))

(def (shannon-bpat-greedy-closed-loop-cert-safe?
       (poll-rows : :fixnum) (n-acc : :fixnum) (batch-b : :fixnum)
       (bridge-observed? : :boolean) (tri-parity? : :boolean)) => :boolean
  (and (fx>= n-acc 1) (fx<= n-acc batch-b)
       (fx= poll-rows n-acc)
       bridge-observed? tri-parity?))

;; Single-softcap exact softmax normalization guard (`SB-24`).
(def (shannon-bpat-softcap-apply-safe? (softcap-pos? : :boolean) (apply-count : :fixnum)) => :boolean
  (or (not softcap-pos?) (fx= apply-count 1)))

;; Single-owner bounded DFlash cooldown guard (`SB-25`, prevents 116-wave stacked deadlock).
(def (shannon-bpat-dflash-cooldown-policy-safe?
       (c-inner : :fixnum) (c-outer : :fixnum)
       (streak-reset-on-sleep? : :boolean) (turn-reset? : :boolean)) => :boolean
  (and (fx>= c-inner 0) (fx>= c-outer 0)
       (or (fx= c-inner 0) (fx= c-outer 0))
       (fx<= (fx+ c-inner c-outer) 12)
       streak-reset-on-sleep? turn-reset?))

;; Zero-wipe unified-cert prewarm & speculative verify width coverage guard (`SB-26`).
(def (shannon-bpat-prewarm-verify-closure-safe?
       (covers-verify-lm? : :boolean) (unified-cert-armed? : :boolean)
       (tape-promo-wipes : :fixnum)) => :boolean
  (and covers-verify-lm? unified-cert-armed? (fx= tape-promo-wipes 0)))

;; Delayed-sensor code-fence exactness conservation guard (`SB-27`).
(def (shannon-bpat-code-fence-cert-safe?
       (in-code-fence? : :boolean) (sensor-lag : :fixnum) (active-rank : :fixnum)) => :boolean
  (or (not in-code-fence?) (fx= sensor-lag 0) (fx>= active-rank 2)))

;; Warm-path end-to-end closure guard (`SB-28`: env export, close-before-reap, optional stage isolation, structured errors).
(def (shannon-bpat-warm-path-closure-safe?
       (models-root-exported? : :boolean) (close-before-reap? : :boolean)
       (optional-stage-isolated? : :boolean) (fatal-has-reason? : :boolean)
       (tracks-live-wavefront? : :boolean)) => :boolean
  (and models-root-exported? close-before-reap? optional-stage-isolated?
       fatal-has-reason? tracks-live-wavefront?))

;; Register-lean split-stream Coalesced-Ind bounds & grid-stride parity guard (`SB-29`).
(def (shannon-bpat-coal-ind-reg-lean-safe?
       (max-pairs : :fixnum) (cnt-cap : :fixnum) (stride-u32 : :fixnum) (buf-bytes : :fixnum)
       (max-live-accs : :fixnum)
       (gu-grid-rows : :fixnum) (gu-kern-rows : :fixnum)
       (dn-grid-rows : :fixnum) (dn-q8-rows : :fixnum) (dn-q5-rows : :fixnum)) => :boolean
  (and (fx>= cnt-cap 1) (fx<= cnt-cap 4)
       (fx>= stride-u32 (fx+ 2 cnt-cap))
       (fx<= (fx* (fx+ 16 (fx* max-pairs stride-u32)) 4) buf-bytes)
       (fx<= max-live-accs 4)
       (fx> gu-grid-rows 0) (fx= gu-grid-rows gu-kern-rows)
       (fx> dn-grid-rows 0) (fx= dn-grid-rows dn-q8-rows) (fx= dn-grid-rows dn-q5-rows)))

;; Exact M2 Pro silicon Pareto boundary between Coalesced-Ind and Grouped-GEMM AMX (`SB-30`).
(def (shannon-bpat-inram-pareto-use-coal?
       (split-gu? : :boolean) (coal-ready? : :boolean)
       (B : :fixnum) (min-gb : :fixnum) (fl-eff : :fixnum)) => :boolean
  (and (not split-gu?) coal-ready? (fx>= B 2) (fx<= B 16)
       (or (fx< B min-gb) (fx< fl-eff 52429))))

;; Universal dimensionless Beyond-Bandwidth BPAT gain check (`SB-1`, `SB-9`, `SB-12`).
(def (shannon-bpat-achieves-gain?
       (eff-tok-bps : :fixnum) (wave-cost-bps : :fixnum)
       (target-gain-bps : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. min-bpat-gain-bps) :fixnum)))
  => :boolean
  (and (fx> wave-cost-bps 0)
       (>= (* eff-tok-bps 10000) (* target-gain-bps wave-cost-bps))))
