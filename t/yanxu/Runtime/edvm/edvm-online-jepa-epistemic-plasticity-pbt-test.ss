;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Randomized Property-Based Test Suite for Online Spectral-Bounded
;;; & Taint-Immune `JEPA` World-Model Epistemic Plasticity
;;; (`t/yanxu/Runtime/edvm/edvm-online-jepa-epistemic-plasticity-pbt-test.ss`, < 400 LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity)

(export edvm-online-jepa-epistemic-plasticity-pbt-test)

(def (%make-shifted-target jrt z-in action-code bias-shift scale-shift)
  (let* ((base (jepa-world-predict-next-latent jrt z-in action-code))
         (n    (f32vector-length base))
         (out  (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! out i
          (fl+ (f32vector-ref base i)
               (fl+ bias-shift (fl* scale-shift (f32vector-ref z-in i)))))
        (lp (fx+ i 1))))
    out))

(def edvm-online-jepa-epistemic-plasticity-pbt-test
  (test-suite "Runtime.Edvm — Online Spectral-Bounded & Taint-Immune JEPA World-Model Plasticity"

    (test-case "POO C4 contract admissibility, EdvmScopeType seal & 1/5 LeanPoo selective recertification"
      (check (element? EdvmScopeType (.@ Edvm core exports)) => #t)
      (check (engine-contract-admissible? EdvmOnlineJepaEpistemicPlasticityProto. 'unit) => #t)
      (check (and (memq 'exact-frobenius-ball-lipschitz-stability-clamp
                        (engine-capabilities EdvmOnlineJepaEpistemicPlasticityProto.)) #t) => #t)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok? pend cert) (edvm-recertify-online-jepa-plasticity-policy! obl5 1.25)))
                (check ok? => #t)
                (check pend => #b00001)
                (check cert => #b11111))
              (let-values (((bad? _p _c) (edvm-recertify-online-jepa-plasticity-policy! obl5 -0.5)))
                (check bad? => #f)))))))

    (test-case "OOD distribution-shift MSE contraction (>70% drop) & 10^4x shock Frobenius Lipschitz bound"
      (reset-online-jepa-epistemic-plasticity-metrics!)
      (let* ((dim 16)
             (jrt (create-jepa-world-runtime dim 4))
             (cal (create-online-jepa-epistemic-calibrator
                    jrt dim rank: 4 frobenius-cap: 1.20 learning-rate: 0.65 surprise-threshold: 0.05))
             (z0  (let ((v (make-f32vector dim 0.0)))
                    (let lp ((i 0))
                      (when (fx< i dim)
                        (f32vector-set! v i (fl* 0.2 (flsin (exact->inexact (fx+ i 1)))))
                        (lp (fx+ i 1))))
                    v))
             (zt  (%make-shifted-target jrt z0 3 0.22 0.35))
             (mse-before (edvm-online-jepa-prediction-mse cal z0 3 zt)))
        ;; Step 1 detects OOD surprise (`mse > 0.05`) and promotes to deep-spine verification while calibrating
        (let ((r1 (edvm-online-jepa-observe-transition! cal z0 3 zt clause-id: 1 verified-deep-spine?: #t)))
          (check (online-jepa-calibration-receipt-admitted? r1) => #t)
          (check (< (online-jepa-calibration-receipt-post-update-mse r1) mse-before) => #t))
        (let lp ((k 0))
          (when (fx< k 5)
            (edvm-online-jepa-observe-transition! cal z0 3 zt clause-id: 1 verified-deep-spine?: #t)
            (lp (fx+ k 1))))
        (let ((mse-after (edvm-online-jepa-prediction-mse cal z0 3 zt)))
          (check (<= (fl/ mse-after mse-before) 0.30) => #t)
          (check (online-jepa-epistemic-calibrator-ood-deep-mode? cal) => #f))
        ;; Inject 10^4x extreme adversarial shock on bucket 5 -> Frobenius norm NEVER exceeds `1.20 + 1e-5`!
        (let* ((zshock (make-f32vector dim 5000.0))
               (zboom  (make-f32vector dim -9000.0))
               (rs     (edvm-online-jepa-observe-transition! cal zshock 5 zboom clause-id: 2 verified-deep-spine?: #t)))
          (check (online-jepa-calibration-receipt-frobenius-clamped? rs) => #t)
          (check (<= (online-jepa-calibration-receipt-bucket-frobenius-norm rs) 1.20001) => #t)
          (check (<= (edvm-online-jepa-bucket-frobenius-norm cal 5) 1.20001) => #t))))

    (test-case "Unverified self-prediction gate, 4-hop :gerbil-ascent taint zero-mutation immunity & non-LIFO causal DRed excision"
      (let* ((dim  16)
             (peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime dim 4 provenance-engine: peng))
             (mf   (create-edvm-seq-manifold 32 2))
             (cal  (create-online-jepa-epistemic-calibrator jrt dim rank: 4 frobenius-cap: 1.50)))
        ;; Register 4-hop laundered `:gerbil-ascent` taint chain `300 -> 301 -> 302 -> 303` bound to clause 44
        (jepa-ascent-record-fact! peng 300 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-derivation! peng 300 301)
        (jepa-ascent-record-derivation! peng 301 302)
        (jepa-ascent-record-derivation! peng 302 303)
        (jepa-ascent-bind-clause-fact! peng 44 303)
        (let* ((z1 (make-f32vector dim 0.30))
               (t1 (%make-shifted-target jrt z1 2 0.25 0.10))
               (z2 (make-f32vector dim -0.20))
               (t2 (%make-shifted-target jrt z2 6 -0.18 0.15))
               ;; Reference calibrator that ONLY ever sees orthogonal clause 20 (never clause 10!)
               (cal-ref (create-online-jepa-epistemic-calibrator jrt dim rank: 4 frobenius-cap: 1.50)))
          ;; 1. Unverified self-prediction (`verified-deep-spine?: #f`) -> 0 weight mutation!
          (let* ((d0 (edvm-online-jepa-adapter-digest-u64 cal))
                 (ru (edvm-online-jepa-observe-transition! cal z1 2 t1 clause-id: 10 verified-deep-spine?: #f)))
            (check (online-jepa-calibration-receipt-admitted? ru) => #f)
            (check (edvm-online-jepa-adapter-digest-u64 cal) => d0))
          ;; 2. Verified update for clause 10, followed by orthogonal verified update for clause 20 (non-LIFO order!)
          (edvm-online-jepa-observe-transition! cal z1 2 t1 clause-id: 10 verified-deep-spine?: #t seq-manifold: mf)
          (edvm-online-jepa-observe-transition! cal z2 6 t2 clause-id: 20 verified-deep-spine?: #t seq-manifold: mf)
          (edvm-online-jepa-observe-transition! cal-ref z2 6 t2 clause-id: 20 verified-deep-spine?: #t)
          ;; 3. 4-hop tainted observation (`clause-id: 44`) -> 100% quarantined, bit-identical digest!
          (let* ((d-pre-taint (edvm-online-jepa-adapter-digest-u64 cal))
                 (zp (make-f32vector dim 99.0))
                 (rt (edvm-online-jepa-observe-transition! cal z1 2 zp clause-id: 44 verified-deep-spine?: #t seq-manifold: mf)))
            (check (online-jepa-calibration-receipt-taint-quarantined? rt) => #t)
            (check (online-jepa-calibration-receipt-admitted? rt) => #f)
            (check (edvm-online-jepa-adapter-digest-u64 cal) => d-pre-taint))
          ;; 4. Retract EARLIER premise `clause-id: 10` via DRed (non-LIFO!):
          ;;    Clause 10's plasticity is surgically excised while later orthogonal clause 20 remains bit-identical to `cal-ref`!
          (check (edvm-online-jepa-retract-clause-dred! cal 10 seq-manifold: mf) => 1)
          (check (edvm-manifold-clause-retracted? mf 10) => #t)
          (check (edvm-online-jepa-adapter-digest-u64 cal) => (edvm-online-jepa-adapter-digest-u64 cal-ref)))))))
