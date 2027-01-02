;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/component-laws-and-telemetry
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Pure Lean-Bound Conformal Fold / MCDE / Thermodynamic Laws, Dynamic Envelope
;;; & Concept/Vocab-Quotient Evaluators, and Lock-Free 128B `still` Telemetry Sink
;;; (< 400 LOC, split cleanly from `runtime/edvm/objects.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO raw mutexes, ZERO `Any`.

(import (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 latent-loop-step-verdict
                 dflash-tri-epoch-handoff
                 minimax-cold-expert-offload-beneficial?)
        (only-in :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
                 beyond-transformer-dynamic-envelope-max-lemma-capsule-bytes
                 default-beyond-transformer-dynamic-envelope
                 make-live-dynamic-envelope-cell
                 live-dynamic-envelope-ref
                 live-dynamic-envelope-reload!
                 make-concept-span-frame
                 concept-span-dram-plan
                 concept-span-dram-bytes-saved
                 make-vocab-quotient-frame
                 vocab-quotient-argmax-decide)
        :tao3k/kontinuum/std/telemetry/objects
        "./types.ss")

(export
  ;; Pure Lean-bound laws (`BT-1..BT-9`)
  bt-think-fold-admissible?
  bt-boundary-safe-think-fold-admissible?
  bt-lemma-capsule-bytes-bounded?
  bt-depth-exit-admissible?
  bt-mcde-moe-admissible?
  bt-latent-loop-step-verdict
  bt-dflash-tri-epoch-handoff
  bt-minimax-cold-expert-offload?

  ;; Multi-Rate Concept Manifold, Vocabulary Quotient & Zero-Hardcoding Dynamic Envelope
  default-beyond-transformer-envelope-cell
  beyond-transformer-active-envelope
  beyond-transformer-reload-envelope!
  beyond-transformer-eval-concept-span!
  beyond-transformer-eval-vocab-quotient!

  ;; Lock-free `still` telemetry
  default-beyond-transformer-telemetry-sink
  %bt-tel-add!
  beyond-transformer-metrics
  beyond-transformer-metrics-hash
  reset-beyond-transformer-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Pure Lean-Bound Laws (`BeyondTransformerRuntimeComponentLaw.lean`, `BT-1..BT-9`)
;; ============================================================================

(def (bt-think-fold-admissible?
       (exact-lossless? : :boolean)
       (json-constrained? : :boolean)
       (in-think? : :boolean)
       (has-close-tok? : :boolean)
       (already-folded? : :boolean)
       (think-tokens : :fixnum)
       (min-think-tokens : :fixnum)
       (max-think-budget : :fixnum)
       (consec-spin-waves : :fixnum)
       (spin-stall-threshold : :fixnum)
       (consec-calm-waves : :fixnum)
       (live-entropy-mbits : :fixnum)
       (calm-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)
       (min-margin-milli : :fixnum)
       (risk-milli : :fixnum)
       (tau-cert-milli : :fixnum)) => :boolean
  (cond
    ((or exact-lossless? json-constrained? (not in-think?) (not has-close-tok?) already-folded?) #f)
    ((fx< think-tokens min-think-tokens) #f)
    ((fx>= consec-spin-waves spin-stall-threshold) #t)
    ((and (fx>= max-think-budget min-think-tokens) (fx>= think-tokens max-think-budget)) #t)
    ((and (fx>= consec-calm-waves 4)
          (fx>= live-entropy-mbits 0)
          (fx<= live-entropy-mbits calm-entropy-mbits)
          (fx>= live-margin-milli min-margin-milli)
          (fx<= risk-milli tau-cert-milli))
     #t)
    (else #f)))

(def (bt-boundary-safe-think-fold-admissible?
       (exact-lossless? : :boolean)
       (json-constrained? : :boolean)
       (in-think? : :boolean)
       (has-close-tok? : :boolean)
       (already-folded? : :boolean)
       (boundary-safe? : :boolean)
       (info-exhausted? : :boolean)
       (think-tokens : :fixnum)
       (min-think-tokens : :fixnum)
       (max-think-budget : :fixnum)
       (consec-spin-waves : :fixnum)
       (spin-stall-threshold : :fixnum)
       (consec-calm-waves : :fixnum)
       (live-entropy-mbits : :fixnum)
       (calm-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)
       (min-margin-milli : :fixnum)
       (risk-milli : :fixnum)
       (tau-cert-milli : :fixnum)) => :boolean
  (cond
    ((or exact-lossless? json-constrained? (not in-think?) (not has-close-tok?) already-folded?) #f)
    ((fx< think-tokens min-think-tokens) #f)
    (else
     (let* ((spin-soft?   (and boundary-safe? (fx>= consec-spin-waves spin-stall-threshold)))
            (spin-hard?   (fx>= consec-spin-waves (fx+ spin-stall-threshold +bt-spin-boundary-grace+)))
            (budget-ok?   (fx>= max-think-budget min-think-tokens))
            (budget-soft? (and boundary-safe? budget-ok? (fx>= think-tokens max-think-budget)))
            (budget-hard? (and budget-ok? (fx>= think-tokens (fx+ max-think-budget +bt-hard-budget-grace+))))
            (min-conv     (fxmax min-think-tokens (fxquotient max-think-budget 2)))
            (conf-ok?     (and boundary-safe?
                               info-exhausted?
                               (fx>= think-tokens min-conv)
                               (fx>= consec-calm-waves 6)
                               (fx>= live-entropy-mbits 0)
                               (fx<= live-entropy-mbits calm-entropy-mbits)
                               (fx>= live-margin-milli min-margin-milli)
                               (fx<= risk-milli tau-cert-milli))))
       (or spin-soft? spin-hard? budget-soft? budget-hard? conf-ok?)))))

(def default-beyond-transformer-envelope-cell
  (make-live-dynamic-envelope-cell default-beyond-transformer-dynamic-envelope))

(def (beyond-transformer-active-envelope)
  (live-dynamic-envelope-ref default-beyond-transformer-envelope-cell))

(def (bt-lemma-capsule-bytes-bounded? (capsule-bytes : :fixnum)) => :boolean
  (let ((cap (beyond-transformer-dynamic-envelope-max-lemma-capsule-bytes
               (beyond-transformer-active-envelope))))
    (and (fx>= capsule-bytes 0) (fx<= capsule-bytes cap))))

(def (bt-depth-exit-admissible?
       (exact-lossless? : :boolean)
       (layer : :fixnum)
       (total-layers : :fixnum)
       (margin-milli : :fixnum)
       (lipschitz-bound-milli : :fixnum)) => :boolean
  (and (not exact-lossless?)
       (fx> layer 0)
       (fx< layer total-layers)
       (fx> lipschitz-bound-milli 0)
       (fx>= margin-milli lipschitz-bound-milli)))

(def (bt-mcde-moe-admissible?
       (exact-lossless? : :boolean)
       (json-constrained? : :boolean)
       (depth-exit-enabled? : :boolean)
       (live-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)) => :boolean
  (and (not exact-lossless?)
       (not json-constrained?)
       depth-exit-enabled?
       (fx>= live-entropy-mbits 0)
       (fx<= live-entropy-mbits 400)
       (fx>= live-margin-milli 5000)))

;; ============================================================================
;; 2. Zero-Mutex 128B `still` Telemetry Sink
;; ============================================================================

(def default-beyond-transformer-telemetry-sink
  (make-still-telemetry-sink
    16
    '(bt-waves-evaluated
      bt-think-folds
      bt-spin-folds
      bt-budget-folds
      bt-converged-folds
      bt-think-tokens-saved
      bt-lemma-capsules
      bt-depth-exits-cert
      bt-lossless-or-json-bypasses
      bt-concept-span-skips
      bt-vocab-quotient-hits
      bt-vocab-quotient-escapes
      bt-envelope-reloads
      bt-envelope-proof-recerts)))

(def (%bt-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 14) (fx> delta 0))
    (telemetry-sink-record-slot! default-beyond-transformer-telemetry-sink slot delta))
  (void))

(def (%bt-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-beyond-transformer-telemetry-sink slot)))
    s))

(def (reset-beyond-transformer-metrics!) => :void
  (telemetry-sink-reset! default-beyond-transformer-telemetry-sink)
  (void))

(def (beyond-transformer-metrics) => :list
  (list (cons 'waves-evaluated            (%bt-tel-ref 0))
        (cons 'think-folds                (%bt-tel-ref 1))
        (cons 'spin-folds                 (%bt-tel-ref 2))
        (cons 'budget-folds               (%bt-tel-ref 3))
        (cons 'converged-folds            (%bt-tel-ref 4))
        (cons 'think-tokens-saved         (%bt-tel-ref 5))
        (cons 'lemma-capsules             (%bt-tel-ref 6))
        (cons 'depth-exits-cert           (%bt-tel-ref 7))
        (cons 'lossless-or-json-bypasses  (%bt-tel-ref 8))
        (cons 'concept-span-skips         (%bt-tel-ref 9))
        (cons 'vocab-quotient-hits        (%bt-tel-ref 10))
        (cons 'vocab-quotient-escapes     (%bt-tel-ref 11))
        (cons 'envelope-reloads           (%bt-tel-ref 12))
        (cons 'envelope-proof-recerts     (%bt-tel-ref 13))))

(def (beyond-transformer-metrics-hash)
  (let ((al (beyond-transformer-metrics)))
    (hash ("authority"      "runtime/edvm")
          ("waves"          (cdr (assq 'waves-evaluated al)))
          ("folds"          (cdr (assq 'think-folds al)))
          ("spin"           (cdr (assq 'spin-folds al)))
          ("budget"         (cdr (assq 'budget-folds al)))
          ("conv"           (cdr (assq 'converged-folds al)))
          ("saved"          (cdr (assq 'think-tokens-saved al)))
          ("lemmas"         (cdr (assq 'lemma-capsules al)))
          ("mcde"           (cdr (assq 'depth-exits-cert al)))
          ("bypass"         (cdr (assq 'lossless-or-json-bypasses al)))
          ("concept_skips"  (cdr (assq 'concept-span-skips al)))
          ("vq_hits"        (cdr (assq 'vocab-quotient-hits al)))
          ("vq_escapes"     (cdr (assq 'vocab-quotient-escapes al)))
          ("env_reloads"    (cdr (assq 'envelope-reloads al)))
          ("env_recerts"    (cdr (assq 'envelope-proof-recerts al))))))

;; ============================================================================
;; 3. Thermodynamic Spacetime, Dynamic Envelope & Concept/Vocab-Quotient Laws
;; ============================================================================

(def (bt-latent-loop-step-verdict
       (trained-adapter? : :boolean)
       (sphere-drift-milli : :fixnum)
       (max-drift-milli : :fixnum)
       (step-idx : :fixnum)
       (max-steps : :fixnum)
       (tap-cur : :fixnum)
       (tap-prev-one : :fixnum)
       (tap-prev-two : :fixnum)
       (tap-prev-three : :fixnum)
       (cycle-eps : :fixnum)
       (live-entropy-mbits : :fixnum)
       (calm-floor-mbits : :fixnum)) => :symbol
  (latent-loop-step-verdict
    trained-adapter? sphere-drift-milli max-drift-milli
    step-idx max-steps
    tap-cur tap-prev-one tap-prev-two tap-prev-three
    cycle-eps live-entropy-mbits calm-floor-mbits))

(def (bt-dflash-tri-epoch-handoff (tri-epoch : :list) (accepted-block-toks : :fixnum)) => :list
  (dflash-tri-epoch-handoff tri-epoch accepted-block-toks))

(def (bt-minimax-cold-expert-offload?
       (token-load : :fixnum)
       (gpu-hot-wave-us : :fixnum)
       (cold-expert-dma-us : :fixnum)
       (cold-expert-gpu-us : :fixnum)
       (host-simd-us : :fixnum)
       (uma-shared-bus-penalty-us : :fixnum)) => :boolean
  (minimax-cold-expert-offload-beneficial?
    token-load gpu-hot-wave-us cold-expert-dma-us
    cold-expert-gpu-us host-simd-us uma-shared-bus-penalty-us))

(def (beyond-transformer-reload-envelope! cand (discharged-mask #b1111))
  (let-values (((ok? active pend-mask recert?)
                (live-dynamic-envelope-reload!
                  default-beyond-transformer-envelope-cell cand discharged-mask)))
    (when ok?
      (%bt-tel-add! 12 1)
      (when recert? (%bt-tel-add! 13 1)))
    (values ok? active pend-mask recert?)))

(def (beyond-transformer-eval-concept-span!
       (span-tokens : :fixnum)
       (dfa-unique? : :boolean)
       (cond-entropy-mbits : :fixnum)
       (body-bytes : :fixnum)
       (lmhead-bytes : :fixnum))
  (let ((frame (make-concept-span-frame
                 span-tokens dfa-unique? cond-entropy-mbits body-bytes lmhead-bytes)))
    (let-values (((mode dram-b skips) (concept-span-dram-plan frame)))
      (when (fx> skips 0)
        (%bt-tel-add! 9 skips))
      (values mode dram-b skips (concept-span-dram-bytes-saved frame)))))

(def (beyond-transformer-eval-vocab-quotient!
       (best-hot-id : :fixnum)
       (best-hot-logit : :real)
       (best-cold-id : :fixnum)
       (best-cold-actual : :real)
       (cold-tail-upper : :real)
       (hot-bytes : :fixnum)
       (env-bytes : :fixnum)
       (fallback-bytes : :fixnum)
       (full-bytes : :fixnum))
  (let ((frame (make-vocab-quotient-frame
                 best-hot-id best-hot-logit best-cold-id
                 best-cold-actual cold-tail-upper
                 hot-bytes env-bytes fallback-bytes full-bytes)))
    (let-values (((win dram-b mode) (vocab-quotient-argmax-decide frame)))
      (if (eq? mode 'maxwell-demon-hot-hit)
        (%bt-tel-add! 10 1)
        (%bt-tel-add! 11 1))
      (values win dram-b mode))))
