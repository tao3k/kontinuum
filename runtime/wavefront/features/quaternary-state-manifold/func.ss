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
  +kgs4-template-ws-max-prefix+
  +kgs4-default-cut-interval+
  +kgs4-default-lease-max-retries+
  +kgs4-lease-backoff-cap-limit-ms+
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
  token-text-pure-whitespace?
  template-prefix-align-action
  bucket3-cutset-cadence-action
  bucket3-takeover-lease-retry-action
  live-federation-boot-admitted
  cold-expert-trim-action
  daemon-tier1-verify-admission
  bucket3-cadence-telemetry-healthy?
  contention-backoff-total-budget-ms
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
(def +kgs4-template-ws-max-prefix+     2)
(def +kgs4-default-cut-interval+       8)
(def +kgs4-default-lease-max-retries+  8)
(def +kgs4-lease-backoff-cap-limit-ms+ 60000)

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

;; Pure non-empty ASCII whitespace/newline token classifier for `BFL-1` template alignment.
;; Strictly rejects empty strings and ANY printable/semantic character (e.g. `"not "`, `"3"`).
(def (token-text-pure-whitespace? (txt : :string)) => :boolean
  (let ((n (string-length txt)))
    (if (fx<= n 0)
      #f
      (let lp ((i 0))
        (if (fx>= i n)
          #t
          (let ((c (string-ref txt i)))
            (if (or (char=? c #\space) (char=? c #\newline)
                    (char=? c #\return) (char=? c #\tab))
              (lp (fx+ i 1))
              #f)))))))

;; Law 23 (`BFL-1`): Bit-exact mirror of Lean 4 `templatePrefixAlignAction`.
;; Returns `1` iff receiver may advance ONE bounded pure-whitespace chat-template token, else `0`.
(def (template-prefix-align-action
       (prefix-consumed : :fixnum) (max-prefix-cap : :fixnum)
       (top1-matches-lemma0? : :boolean) (top1-is-pure-ws? : :boolean)
       (cur-biased-margin : :fixnum) (eps-hw-milli : :fixnum)) => :fixnum
  (let ((eff-cap (fxmin max-prefix-cap +kgs4-template-ws-max-prefix+)))
    (if (and (fx>= prefix-consumed 0)
             (fx< prefix-consumed eff-cap)
             (not top1-matches-lemma0?)
             top1-is-pure-ws?
             (fx> cur-biased-margin (fx+ +kgs4-margin-bias+ (fx* 2 eps-hw-milli))))
      1
      0)))

;; Law 24 (`BFL-2`): Bit-exact mirror of Lean 4 `bucket3CutsetCadenceAction`.
;; Returns `0=continue-decode`, `1=emit-cutset`, `2=reject-invalid-cadence`.
(def (bucket3-cutset-cadence-action
       (tokens-since-cut : :fixnum) (cut-interval : :fixnum)
       (tail-limit : :fixnum) (dirty-bytes : :fixnum) (max-slab-payload : :fixnum)) => :fixnum
  (if (and (fx> cut-interval 0)
           (fx< cut-interval tail-limit)
           (fx<= tail-limit +kgs4-tail-replay-ceil+)
           (fx> max-slab-payload 0))
    (if (or (fx>= tokens-since-cut cut-interval)
            (fx>= dirty-bytes max-slab-payload))
      1
      0)
    2))

;; Law 25 (`BFL-3`): Bit-exact mirror of Lean 4 `bucket3TakeoverLeaseRetryAction`.
;; Returns `0=fail-closed`, `1=admitted-now`, `2 + 2*wait-ms` = bounded exponential backoff retry.
(def (bucket3-takeover-lease-retry-action
       (attempt : :fixnum) (max-attempts : :fixnum)
       (transient-contention? : :boolean) (static-impossible? : :boolean)
       (base-backoff-ms : :fixnum) (cap-backoff-ms : :fixnum)) => :fixnum
  (if (or static-impossible?
          (fx<= max-attempts 0)
          (fx<= base-backoff-ms 0)
          (fx< cap-backoff-ms base-backoff-ms)
          (fx> cap-backoff-ms +kgs4-lease-backoff-cap-limit-ms+)
          (fx< attempt 0)
          (fx>= attempt max-attempts))
    0
    (if (not transient-contention?)
      1
      (let* ((sh      (fxmin attempt 16))
             (raw-ms  (* base-backoff-ms (arithmetic-shift 1 sh)))
             (wait-ms (min cap-backoff-ms raw-ms)))
        (fx+ 2 (fx* 2 (:- wait-ms :fixnum)))))))

;; Law 26 (`BFL-4`): Bit-exact mirror of Lean 4 `liveFederationBootAdmitted`.
;; Returns `0=reject-fail-closed`, `1=admitted-disabled`, `2=admitted-enabled`.
(def (live-federation-boot-admitted
       (has-shm-path? : :boolean)
       (cut-interval : :fixnum) (tail-limit : :fixnum)
       (eps-hw-milli : :fixnum) (lease-max-retries : :fixnum)) => :fixnum
  (if (not has-shm-path?)
    1
    (if (and (fx> cut-interval 0)
             (fx< cut-interval tail-limit)
             (fx<= tail-limit +kgs4-tail-replay-limit+)
             (fx> eps-hw-milli 0)
             (fx<= eps-hw-milli 500)
             (fx> lease-max-retries 0)
             (fx<= lease-max-retries 16))
      2
      0)))

;; Law 27 (`CHF-1`): Bit-exact mirror of Lean 4 `coldExpertTrimAction`.
;; Returns `0=no-trim`, `1=trim-cold-experts-madv-dontneed`, `2=trim-urgent-all-cold-madv-dontneed`.
(def (cold-expert-trim-action
       (is-moe-receiver? : :boolean) (active-decode-wave? : :boolean)
       (harvest-verifies-done : :fixnum) (trim-cadence : :fixnum)
       (rss-mib : :fixnum) (rss-soft-cap-mib : :fixnum)
       (vm-pressure-level : :fixnum)) => :fixnum
  (if (or (not is-moe-receiver?)
          active-decode-wave?
          (fx<= trim-cadence 0)
          (fx<= rss-soft-cap-mib 0))
    0
    (if (or (fx>= vm-pressure-level 1)
            (fx>= rss-mib rss-soft-cap-mib))
      2
      (if (fx>= harvest-verifies-done trim-cadence) 1 0))))

;; Law 28 (`CHF-2`): Bit-exact mirror of Lean 4 `daemonTier1VerifyAdmission`.
;; Returns `0=defer-shutdown`, `1=admit-tier0-only`, `2=admit-tier1-probe`.
(def (daemon-tier1-verify-admission
       (shutting-down? : :boolean) (tier1-probe-enabled? : :boolean)
       (vm-pressure-level : :fixnum) (active-reqs : :fixnum)
       (max-bg-active-reqs : :fixnum) (inflight-gpu-slots : :fixnum)) => :fixnum
  (if shutting-down?
    0
    (if (or (not tier1-probe-enabled?)
            (fx> vm-pressure-level 0)
            (fx> active-reqs max-bg-active-reqs)
            (fx> inflight-gpu-slots 0))
      1
      2)))

;; Law 29 (`CHF-3`): Bit-exact mirror of Lean 4 `bucket3CadenceTelemetryHealthy`.
;; Returns `#t` iff cadence invariants & live/peak tail bounds hold continuously.
(def (bucket3-cadence-telemetry-healthy?
       (cut-interval : :fixnum) (tail-limit : :fixnum)
       (tokens-since-cut : :fixnum) (max-tail-observed : :fixnum)) => :boolean
  (and (fx> cut-interval 0)
       (fx< cut-interval tail-limit)
       (fx<= tail-limit +kgs4-tail-replay-ceil+)
       (fx<= tokens-since-cut cut-interval)
       (fx<= max-tail-observed cut-interval)))

;; Law 30 (`CHF-4`): Bit-exact mirror of Lean 4 `contentionBackoffTotalBudgetMs`.
;; Exact cumulative zero-CPU backoff wait budget across `max-attempts - 1` retries (`0` on invalid bounds).
(def (contention-backoff-total-budget-ms
       (max-attempts : :fixnum) (base-ms : :fixnum) (cap-ms : :fixnum)) => :fixnum
  (if (or (fx<= max-attempts 1)
          (fx> max-attempts 16)
          (fx<= base-ms 0)
          (fx< cap-ms base-ms)
          (fx> cap-ms +kgs4-lease-backoff-cap-limit-ms+))
    0
    (let ((retries (fx- max-attempts 1)))
      (let lp ((i 0) (acc 0))
        (if (fx>= i retries)
          (:- acc :fixnum)
          (let* ((sh   (fxmin i 16))
                 (raw  (* base-ms (arithmetic-shift 1 sh)))
                 (step (min cap-ms raw)))
            (lp (fx+ i 1) (+ acc step))))))))

(def (quaternary-manifold-contract-admissible?
       (proto :~ object? := QuaternaryGpuManifoldProto.)) => :boolean
  (and (object? proto)
       (engine-contract-admissible? proto #f)))
