;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/func
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Functional-first pure
;;;            control laws verified 1-to-1 against Lean 4 `DomainEquivalenceOracle`.

(import (only-in :clan/poo/object object?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 quaternary-surgery-admissible?
                 quaternary-project-plasticity-trust-ball
                 quaternary-quiescent-plasticity-commit-admissible?)
        "./types.ss")

(export
  +quaternary-full-obligation-mask+
  +quaternary-plasticity-slot-mask+
  +quaternary-tau-cert-mnats+
  +kgs4-bucket1-max-payload+
  +kgs4-bucket3-max-payload+
  +kgs4-margin-bias+
  +kgs4-tail-replay-limit+
  +kgs4-targeted-block-width+
  +kgs4-cross-vocab-max-tokens+
  quaternary-sgpt-fault-dispatch-mode
  quaternary-cot-turn-compaction-plan
  quaternary-plasticity-commit-gate
  l0-serving-short-circuit-admissible?
  bucket3-inactive-pingpong-slot
  bucket3-split-merkle-slab-admissible?
  bucket3-pingpong-takeover-select
  bucket3-failover-replay-plan
  bucket1-heterogeneous-cartridge-verdict
  targeted-lmhead-margin-probe-mode
  cross-vocab-sequence-margin-step
  cross-vocab-sequence-margin-verdict
  federated-l0-promotion-admissible?
  quaternary-manifold-contract-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +quaternary-full-obligation-mask+ #b1111)
(def +quaternary-plasticity-slot-mask+ #b1000)
(def +quaternary-tau-cert-mnats+       105)
(def +kgs4-bucket1-max-payload+        65472)   ; 64 KiB - 64 B
(def +kgs4-bucket3-max-payload+        8388544) ; 8 MiB - 64 B
(def +kgs4-margin-bias+                1000000)
(def +kgs4-tail-replay-limit+          16)
(def +kgs4-tail-replay-ceil+           256)
(def +kgs4-targeted-block-width+       16)
(def +kgs4-cross-vocab-max-tokens+     64)

;; Law 11 (`QGM-1`): Bit-exact mirror of Lean 4 `sgptFaultDispatchMode`.
;; Returns `0` on certified Cauchy-Schwarz Gramian SRAM hit (`0` KV fault workgroups),
;; or `1` when selective outward Super32 page-fault scanning is required.
(def (quaternary-sgpt-fault-dispatch-mode
       (gram-res : :fixnum) (v-max : :fixnum) (delta-tol : :fixnum)) => :fixnum
  (if (<= (* gram-res v-max) delta-tol) 0 1))

;; Law 12 (`QGM-3`): Bit-exact mirror of Lean 4 `cotTurnCompactionPlan`.
;; Returns `0` fail-closed when no `<think>` span exists, pre-`<think>` GPU slot
;; is invalid, or `think-start < unified-floor`.
;; Otherwise returns `1 + 2 * body-len` (`bit 0 = 1` admitted, upper bits = `body-len`,
;; structurally guaranteeing `reprefill_prompt_tokens == 0` & `retained_think_tokens == 0`).
(def (quaternary-cot-turn-compaction-plan
       (has-think-span? : :boolean) (slot-valid? : :boolean)
       (think-start : :fixnum) (unified-floor : :fixnum) (body-len : :fixnum)) => :fixnum
  (if (and has-think-span? slot-valid? (fx>= think-start unified-floor))
    (fx+ 1 (fx* 2 (fxmax 0 body-len)))
    0))

;; Law 13 (`QGM-2`): Bit-exact mirror of Lean 4 `plasticityQuiescentCommitGate`
;; and `Std.Contracts` `quaternary-quiescent-plasticity-commit-admissible?`.
(def (quaternary-plasticity-commit-gate
       (quiescent? : :boolean) (ascent-ok? : :boolean) (base-untouched? : :boolean)
       (risk-mnats : :fixnum) (tau-cert-mnats : :fixnum)
       (delta-norm-sq : :fixnum) (trust-radius-sq : :fixnum)
       (close-pending-mask : :fixnum) (full-obl-mask : :fixnum)) => :boolean
  (quaternary-quiescent-plasticity-commit-admissible?
    quiescent? ascent-ok? base-untouched?
    risk-mnats tau-cert-mnats
    delta-norm-sq trust-radius-sq
    close-pending-mask full-obl-mask))

;; Law 14 (`QGM-4`): Bit-exact mirror of Lean 4 `l0MorphismAdmissible`.
;; Enforces dual-epoch (`DRed` x `SI-Plasticity`), zero-residual, low-risk,
;; deterministic request firewall before permitting `0` GPU wakeups.
(def (l0-serving-short-circuit-admissible?
       (det-req? : :boolean) (no-stop-or-ban? : :boolean) (not-contam? : :boolean)
       (entry-dred-epoch : :fixnum) (live-dred-epoch : :fixnum)
       (entry-plast-epoch : :fixnum) (live-plast-epoch : :fixnum)
       (residual : :fixnum) (risk-mnats : :fixnum) (tau-cert-mnats : :fixnum)) => :boolean
  (and det-req?
       no-stop-or-ban?
       not-contam?
       (fx>= entry-dred-epoch live-dred-epoch)
       (fx>= entry-plast-epoch live-plast-epoch)
       (fx= residual 0)
       (fx>= risk-mnats 0)
       (fx<= risk-mnats tau-cert-mnats)))

(def (bucket3-inactive-pingpong-slot (active-slot : :fixnum)) => :fixnum
  (if (fx= (fxand active-slot 1) 0) 1 0))

;; Law 15 (`B3G-1`): Bit-exact mirror of Lean 4 `bucket3SplitMerkleSlabAdmitted`.
(def (bucket3-split-merkle-slab-admissible?
       (weight-ok? : :boolean) (layout-ok? : :boolean)
       (fnv-ok? : :boolean) (spine-ok? : :boolean)
       (active-slot : :fixnum) (staged-slot : :fixnum)
       (slab-idx : :fixnum) (total-slabs : :fixnum)
       (payload-bytes : :fixnum) (risk-mnats : :fixnum) (tau-cert-mnats : :fixnum)) => :boolean
  (if (and weight-ok? layout-ok? fnv-ok? spine-ok?
           (fx= staged-slot (bucket3-inactive-pingpong-slot active-slot))
           (fx> total-slabs 0) (fx>= slab-idx 0) (fx< slab-idx total-slabs)
           (fx> payload-bytes 0) (fx<= payload-bytes +kgs4-bucket3-max-payload+)
           (fx<= risk-mnats tau-cert-mnats))
    #t #f))

;; Law 16 (`B3G-1`): Bit-exact mirror of Lean 4 `bucket3PingPongTakeoverSelect`.
(def (bucket3-pingpong-takeover-select
       (slot0-ok? : :boolean) (slot1-ok? : :boolean)
       (gen0 : :fixnum) (gen1 : :fixnum)) => :fixnum
  (let ((v0 (and slot0-ok? (fx> gen0 0)))
        (v1 (and slot1-ok? (fx> gen1 0))))
    (cond
      ((and v0 v1) (if (fx<= gen0 gen1) 2 1))
      (v1 2)
      (v0 1)
      (else 0))))

;; Law 17 (`B3G-2`): Bit-exact mirror of Lean 4 `bucket3FailoverReplayPlan`.
(def (bucket3-failover-replay-plan
       (cut-complete? : :boolean) (weight-ok? : :boolean) (layout-ok? : :boolean)
       (cut-pos : :fixnum) (target-pos : :fixnum)
       (snap-dred : :fixnum) (tomb-dred : :fixnum) (tail-cap : :fixnum)) => :fixnum
  (if (and cut-complete? weight-ok? layout-ok?
           (fx<= cut-pos target-pos)
           (fx< (fx- target-pos cut-pos) tail-cap)
           (fx<= tail-cap +kgs4-tail-replay-ceil+))
    (fx+ 1 (fx+ (fx* (fxmax snap-dred tomb-dred) 256) (fx- target-pos cut-pos)))
    0))

;; Law 18 (`B3G-3`): Bit-exact mirror of Lean 4 `bucket1HeterogeneousCartridgeVerdict`.
(def (bucket1-heterogeneous-cartridge-verdict
       (universal? : :boolean) (encoding-kind : :fixnum) (payload-bytes : :fixnum)
       (mac-ok? : :boolean) (claimed-risk : :fixnum) (tau-cert : :fixnum)
       (same-vocab? : :boolean) (same-weight-layout? : :boolean)
       (has-tier0-ascent? : :boolean) (ascent-verified? : :boolean)
       (biased-recv-margin : :fixnum) (eps-hw-milli : :fixnum)) => :fixnum
  (let ((struct-ok?
          (and mac-ok?
               (fx>= payload-bytes 0) (fx<= payload-bytes +kgs4-bucket1-max-payload+)
               (fx>= claimed-risk 0) (fx<= claimed-risk tau-cert)
               (if universal?
                 (or (fx= encoding-kind 0) (and (fx= encoding-kind 1) same-vocab?))
                 (and (fx= encoding-kind 2) same-weight-layout?)))))
    (cond
      ((not struct-ok?) 0)
      ((not universal?) 1)
      (has-tier0-ascent? (if ascent-verified? 1 3))
      (else
       (let ((two-eps (fx* 2 eps-hw-milli)))
         (cond
           ((fx> biased-recv-margin (fx+ +kgs4-margin-bias+ two-eps)) 1)
           ((fx>= (fx+ biased-recv-margin two-eps) +kgs4-margin-bias+) 2)
           (else 3)))))))

;; Law 19 (`XVF-1`): Bit-exact mirror of Lean 4 `targetedMarginProbeMode`.
;; Returns `0` fail-closed, `1` non-Top-1 single-row probe, `2` Top-1 block-sibling probe.
(def (targeted-lmhead-margin-probe-mode
       (target-tok : :fixnum) (top1-tok : :fixnum)
       (vocab-size : :fixnum) (block-width : :fixnum)) => :fixnum
  (if (and (fx>= vocab-size 2) (fx> block-width 0)
           (fx>= target-tok 0) (fx< target-tok vocab-size)
           (fx>= top1-tok 0) (fx< top1-tok vocab-size))
    (if (fx= target-tok top1-tok) 2 1)
    0))

;; Law 20 (`XVF-2`): Bit-exact mirror of Lean 4 `crossVocabSeqMarginStep`.
;; Returns `next-min * 2 + (if short-circuit? 1 0)`.
(def (cross-vocab-sequence-margin-step
       (has-prev? : :boolean) (prev-biased-min : :fixnum)
       (cur-biased-margin : :fixnum) (eps-hw-milli : :fixnum)) => :fixnum
  (let* ((nm (if has-prev? (fxmin prev-biased-min cur-biased-margin) cur-biased-margin))
         (sc (if (fx< (fx+ nm (fx* 2 eps-hw-milli)) +kgs4-margin-bias+) 1 0)))
    (fx+ (fx* nm 2) sc)))

;; Law 21 (`XVF-2`): Bit-exact mirror of Lean 4 `crossVocabSeqMarginVerdict`.
;; Returns `0=reject-drop`, `1=mount-zero-gpu`, `2=tie-reanchor-one-wave`, `3=slash-byzantine`.
(def (cross-vocab-sequence-margin-verdict
       (token-count : :fixnum) (max-tokens-cap : :fixnum)
       (biased-min-margin : :fixnum) (eps-hw-milli : :fixnum)) => :fixnum
  (if (and (fx> token-count 0) (fx<= token-count max-tokens-cap))
    (let ((two-eps (fx* 2 eps-hw-milli)))
      (cond
        ((fx> biased-min-margin (fx+ +kgs4-margin-bias+ two-eps)) 1)
        ((fx>= (fx+ biased-min-margin two-eps) +kgs4-margin-bias+) 2)
        (else 3)))
    0))

;; Law 22 (`XVF-3`): Bit-exact mirror of Lean 4 `federatedL0PromotionAdmitted`.
(def (federated-l0-promotion-admissible?
       (verdict-code : :fixnum) (prompt-nonempty? : :boolean) (lemma-nonempty? : :boolean)
       (claimed-risk : :fixnum) (tau-cert : :fixnum)
       (cart-dred-epoch : :fixnum) (live-dred-epoch : :fixnum)
       (cart-plast-epoch : :fixnum) (live-plast-epoch : :fixnum)) => :boolean
  (if (and (fx= verdict-code 1)
           prompt-nonempty?
           lemma-nonempty?
           (fx>= claimed-risk 0)
           (fx<= claimed-risk tau-cert)
           (fx>= cart-dred-epoch live-dred-epoch)
           (fx>= cart-plast-epoch live-plast-epoch))
    #t #f))

(def (quaternary-manifold-contract-admissible?
       (proto :~ object? := QuaternaryGpuManifoldProto.)) => :boolean
  (and (object? proto)
       (engine-contract-admissible? proto #f)))
