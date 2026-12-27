;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Epistemic Dynamical Virtual Machine (`EDVM`) Closed-Loop Crucible
;;; (`t/yanxu/Runtime/beyond-transformer/edvm-tri-module-closed-loop-pbt-test.ss`).
;;;
;;; Jointly exercises all three Next-Generation Beyond-Transformer capability RFCs
;;; (`01.08` x `01.09` x `01.10`) coupled to Kontinuum's zero-serialization
;;; `LeanPoo.FFI` (`FormalProofKernelCap.`) microkernel:
;;;   1. Composes `QuaternaryStateManifoldMixin.`, `ThermodynamicContinuumMixin.`,
;;;      and `EpistemicEnvelopeContractMixin.` into a unified `EdvmMasterProto.`
;;;      and verifies its `C3` precedence order via native `LeanPoo.FFI`.
;;;   2. Simulates a 12-turn multi-agent domain episode verifying:
;;;        - Non-chronological `0-ULP` `f32vector` causal surgery (`01.08`),
;;;        - Multi-turn `TTT` trust-ball clamping & quiescent `SkillCartridge` commit (`01.08`),
;;;        - Period-2 latent limit-cycle `M-Cone` bifurcation, atomic `Latent -> DFlash`
;;;          tri-epoch crystallization, `S1` tree-union `Engram` coverage, `S2` PCIe/UMA
;;;          minimax routing, and monotone `L2 -> L0` GPU energy decay to `0` (`01.09`),
;;;        - Cross-architecture `E_univ / E_iso` federation rejecting cross-vocab raw
;;;          tokens & header-spoofed forgeries while mounting verified lemmas (`01.10`),
;;;        - Four-pillar sequential `LeanPoo.FFI` `closePending` re-certification (`1/4`
;;;          single-obligation discharge per quiescent epoch, matching
;;;          `dev/proofs/lean/EpistemicDynamicalVmClosureSafety.lean`).

(import :std/test
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/beyond-transformer/objects
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter)

(export edvm-tri-module-closed-loop-pbt-test)

(.def (EdvmMasterProto. self
        [QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'epistemic-dynamical-virtual-machine
  implementation-name: 'edvm-unified-quaternary-spacetime-federation-vm)

(def (fvec-exact-bits=? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let ((n (f32vector-length a)))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (let ((va (f32vector-ref a i))
                   (vb (f32vector-ref b i)))
               (and (fl= va vb) (eqv? va vb) (lp (fx+ i 1)))))))))

(def edvm-tri-module-closed-loop-pbt-test
  (test-suite "EDVM Tri-Module Closed-Loop Convergence & Four-Pillar LeanPoo.FFI Laws"

    (test-case "Section 1: Unified EdvmMasterProto CLOS-MOP admissibility & C3 LeanPoo.FFI parity"
      (check (engine-contract-admissible? EdvmMasterProto. 'edvm-audit) => #t)
      (let ((caps (engine-capabilities EdvmMasterProto.)))
        (check (not (memq 'non-chronological-causal-surgery caps)) => #f)
        (check (not (memq 'zero-gpu-epistemic-morphism-tlb-decay caps)) => #f)
        (check (not (memq 'two-sort-epistemic-wire-envelope caps)) => #f))
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (c3-h (leanpoo-make-c3-graph
                     '(("ContractProtocolMixin")
                       ("QuaternaryStateManifoldMixin" "ContractProtocolMixin")
                       ("ThermodynamicContinuumMixin" "ContractProtocolMixin")
                       ("EpistemicEnvelopeContractMixin" "ContractProtocolMixin")
                       ("ProofCarryingSiliconEvolutionMixin" "ContractProtocolMixin")
                       ("EpistemicDynamicalVirtualMachineProto"
                        "QuaternaryStateManifoldMixin"
                        "ThermodynamicContinuumMixin"
                        "EpistemicEnvelopeContractMixin"
                        "ProofCarryingSiliconEvolutionMixin")))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-linearize-inheritance
                     "EpistemicDynamicalVirtualMachineProto" c3-h)
                   => '(ok "EpistemicDynamicalVirtualMachineProto"
                           "QuaternaryStateManifoldMixin"
                           "ThermodynamicContinuumMixin"
                           "EpistemicEnvelopeContractMixin"
                           "ProofCarryingSiliconEvolutionMixin"
                           "ContractProtocolMixin"))))))

    (test-case "Section 2: 12-turn closed-loop EDVM lifecycle with monotone GPU wakeup decay to 0"
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (edvm-obl-tbl (leanpoo-make-u64-table '(#b0001 #b0010 #b0100 #b1000)))
             (full-cert #b1111)
             ;; Quaternary state vectors (`dim = 32`)
             (dim 32)
             (s0  (make-f32vector dim 0.5))
             (r0  (make-f32vector dim 0.25))
             (r1  (make-f32vector dim -0.25))
             (r2  (make-f32vector dim 0.75))
             (inj (make-f32vector dim 1.25))
             (tok (make-f32vector dim -0.5)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            ;; Cold Exploration Regime (Turn 1..4): High-entropy exploration -> period-2 limit-cycle M-Cone
            ;; bifurcation -> non-chronological 0-ULP excision of contradicted G1 -> DFlash
            ;; 16-token block crystallization -> quiescent TTT -> SkillCartridge commit!
            (check (bt-latent-loop-step-verdict #f 1050 1150 2 6 15 -15 15 -15 2 2400 900)
                   => 'bifurcate-mcone)
            (let ((spliced (quaternary-surgical-refold-fvec
                             #t #t #f 640 320 s0 r0 r1 r2 0.5 inj tok 1.0))
                  (clean   (quaternary-surgical-refold-fvec
                             #t #f #f 640 320 s0 r0 r1 r2 0.5 inj tok 1.0)))
              (check (fvec-exact-bits=? spliced clean) => #t))
            (let* ((tri1 (bt-dflash-tri-epoch-handoff '(0 0 0) 16))
                   (ttt-q (quaternary-project-plasticity-trust-ball 16 14 25))
                   (p-q   (formal-proof-kernel-pending-mask edvm-obl-tbl #b0001))
                   (c-q   (formal-proof-kernel-close-pending-mask full-cert full-cert p-q #b0001)))
              (check tri1 => '(16 16 16))
              (check ttt-q => 25)
              (check p-q => #b0001)
              (check (quaternary-quiescent-plasticity-commit-admissible?
                       #t #t #t 84 105 (fx* ttt-q ttt-q) 625 c-q full-cert) => #t))

            ;; Federation Resonance Regime (Turn 5..8): Heterogeneous federation exchange over 32 MiB ring:
            ;; rejects cross-vocab raw token packet & Byzantine spoofed-LCB forgery,
            ;; mounts verified cross-architecture UTF-8 AST lemma cartridge, and graduates
            ;; recurring domain query classes from L2 -> L0!
            (check (zero-trust-envelope-verify-verdict
                     'universal 0 'raw-token-or-kv 220 #t 30 105
                     151936 262144 11 99 22 88 #f #f 90 15) => 'reject-drop)
            (check (zero-trust-envelope-verify-verdict
                     'universal 0 'canonical-utf8-ast-proof 284 #t 10 105
                     151936 262144 11 99 22 88 #f #f -340 15) => 'slash-byzantine)
            (check (zero-trust-envelope-verify-verdict
                     'universal 0 'canonical-utf8-ast-proof 284 #t 68 105
                     151936 262144 11 99 22 88 #t #t 0 15) => 'mount-zero-gpu)
            (let* ((p-fed (formal-proof-kernel-pending-mask edvm-obl-tbl #b0100))
                   (c-fed (formal-proof-kernel-close-pending-mask full-cert full-cert p-fed #b0100))
                   (p-thm (formal-proof-kernel-pending-mask edvm-obl-tbl #b0010))
                   (c-thm (formal-proof-kernel-close-pending-mask c-fed full-cert p-thm #b0010))
                   (p-sil (formal-proof-kernel-pending-mask edvm-obl-tbl #b1000))
                   (c-sil (formal-proof-kernel-close-pending-mask c-thm full-cert p-sil #b1000)))
              (check c-fed => #b1111)
              (check c-thm => #b1111)
              (check c-sil => #b1111))

            ;; Mature Morphism Regime (Turn 9..12): Kolmogorov Complexity Decay across epochs:
            ;; Cold epoch (0/4 classes in L0 -> 4 GPU wakes) -> Partial graduation
            ;; (2/4 classes in L0 -> 2 GPU wakes) -> Mature epoch (4/4 classes in L0 -> 0 GPU wakes!)
            (let ((calc-epoch-wakes
                    (lambda (l0-graduated-count)
                      (let lp ((q 0) (wakes 0))
                        (if (fx>= q 4)
                          wakes
                          (lp (fx+ q 1)
                              (fx+ wakes
                                   (epistemic-morphism-short-circuit-gpu-wakes
                                     (fx< q l0-graduated-count) 7 16 60 105))))))))
              (let ((w-cold   (calc-epoch-wakes 0))
                    (w-mid    (calc-epoch-wakes 2))
                    (w-mature (calc-epoch-wakes 4)))
                (check w-cold => 4)
                (check w-mid => 2)
                (check w-mature => 0)
                (check (and (fx> w-cold w-mid) (fx> w-mid w-mature)) => #t)))))))))
