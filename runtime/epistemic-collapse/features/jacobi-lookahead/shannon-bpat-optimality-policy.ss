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

;; Universal dimensionless Beyond-Bandwidth BPAT gain check (`SB-1`, `SB-9`, `SB-12`).
(def (shannon-bpat-achieves-gain?
       (eff-tok-bps : :fixnum) (wave-cost-bps : :fixnum)
       (target-gain-bps : :fixnum := (:- (.@ ShannonBpatDecodeOptimalityPolicy. min-bpat-gain-bps) :fixnum)))
  => :boolean
  (and (fx> wave-cost-bps 0)
       (>= (* eff-tok-bps 10000) (* target-gain-bps wave-cost-bps))))
