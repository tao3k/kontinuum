;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & IEEE-754 `0-ULP` Silicon Float Crucible for RFC-0008 (`01.08`):
;;; Quaternary Right-Affine State Manifold `Sigma_c^(4)`, Non-Chronological
;;; Causal Surgery, Transactional ACID Test-Time Plasticity, and Live
;;; Zero-Serialization `LeanPoo.FFI` `closePending` Stratum Frame Verification.

(import :std/test
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter)

(export quaternary-right-affine-state-manifold-pbt-test)

;; Exact IEEE-754 32-bit raw representation comparator (`0-ULP` bitwise equality!)
(def (f32vector-zero-ulp-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let ((n (f32vector-length a)))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (let ((va (f32vector-ref a i))
                   (vb (f32vector-ref b i)))
               (and (fl= va vb)
                    ;; `eqv?` on Gambit flonums checks exact IEEE-754 bit pattern (+0.0 != -0.0)
                    (eqv? va vb)
                    (lp (fx+ i 1)))))))))

(def (lcg-next (s : :integer)) => :integer
  (bitwise-and (+ (* s 6364136223846793005) 1442695040888963407)
               #xFFFFFFFFFFFFFFFF))

(def quaternary-right-affine-state-manifold-pbt-test
  (test-suite "RFC-0008 Quaternary Right-Affine State Manifold & ACID Plasticity Laws"

    (test-case "Section 1: POO CLOS-MOP contract validation & 256-trial right-affine associativity"
      (check (engine-contract-admissible? RightAffineStateStratumMixin. 'audit) => #t)
      (check (engine-contract-admissible? QuaternaryStateManifoldMixin. 'audit) => #t)
      (check (not (memq 'non-chronological-causal-surgery
                        (engine-capabilities QuaternaryStateManifoldMixin.))) => #f)
      (let ((forged (.mix (.o immutable-shared-base?: #f) QuaternaryStateManifoldMixin.)))
        (check (engine-contract-admissible? forged 'audit) => #f))
      (let lp ((trial 0) (seed 424242))
        (when (fx< trial 256)
          (let* ((s1 (lcg-next seed))
                 (s2 (lcg-next s1))
                 (s3 (lcg-next s2))
                 (s4 (lcg-next s3))
                 (s5 (lcg-next s4))
                 (s0 (- (modulo s1 201) 100))
                 (u1 (cons (- (modulo s2 19) 9) (- (modulo s3 41) 20)))
                 (u2 (cons (- (modulo s4 19) 9) (- (modulo s5 41) 20)))
                 (lhs (right-affine-op-apply (right-affine-op-apply s0 u1) u2))
                 (rhs (right-affine-op-apply s0 (right-affine-op-compose u1 u2))))
            (check lhs => rhs)
            (lp (fx+ trial 1) s5)))))

    (test-case "Section 2: IEEE-754 0-ULP f32vector non-chronological surgery & seam restitch vs naive drift"
      (let* ((dim 64)
             (s-c0   (make-f32vector dim 0.0))
             (r0-c0  (make-f32vector dim 0.0))
             (r1-c0  (make-f32vector dim 0.0))
             (r2-c0  (make-f32vector dim 0.0))
             (r0-g1  (make-f32vector dim 0.0))
             (r1-g1  (make-f32vector dim 0.0))
             (r2-g1  (make-f32vector dim 0.0))
             (inj-g2 (make-f32vector dim 0.0))
             (tok-g2 (make-f32vector dim 0.0)))
        (let init-lp ((i 0))
          (when (fx< i dim)
            (let ((fi (exact->inexact i)))
              (f32vector-set! s-c0   i (* 0.125 (- fi 16.0)))
              (f32vector-set! r0-c0  i (* 0.25 (+ fi 1.0)))
              (f32vector-set! r1-c0  i (* -0.5 (+ fi 2.0)))
              (f32vector-set! r2-c0  i (* 0.75 (- fi 4.0)))
              ;; Contradicted G1 leaves distinct 3-token Conv1D+mHC tail taps!
              (f32vector-set! r0-g1  i (* 3.5 (+ fi 3.0)))
              (f32vector-set! r1-g1  i (* -2.25 (+ fi 1.0)))
              (f32vector-set! r2-g1  i (* 4.0 (+ fi 2.0)))
              (f32vector-set! inj-g2 i (* -0.375 (+ fi 5.0)))
              (f32vector-set! tok-g2 i (* 0.625 (- fi 8.0))))
            (init-lp (fx+ i 1))))
        ;; Clean trajectory `c0 -> G2` (`G1` never executed)
        (let ((clean-s (quaternary-surgical-refold-fvec
                         #t #f #f 500 320
                         s-c0 r0-c0 r1-c0 r2-c0 0.75 inj-g2 tok-g2 1.0))
              ;; Surgical excision of G1 (G1 mutated plasticity, but G2 did NOT read uncommitted plasticity)
              (spliced-s (quaternary-surgical-refold-fvec
                           #t #t #f 500 320
                           s-c0 r0-c0 r1-c0 r2-c0 0.75 inj-g2 tok-g2 1.0))
              ;; Naive unrestitched splice leaving G1's 3-token Conv1D tail in `r_local`
              (unrestitched-s (quaternary-surgical-refold-fvec
                                #t #f #f 500 320
                                s-c0 r0-g1 r1-g1 r2-g1 0.75 inj-g2 tok-g2 1.0))
              ;; Coupled plasticity branch (`G1` mutated TTT AND `G2` read uncommitted TTT) -> MUST fail closed!
              (coupled-reject (quaternary-surgical-refold-fvec
                                #t #t #t 500 320
                                s-c0 r0-c0 r1-c0 r2-c0 0.75 inj-g2 tok-g2 1.0))
              ;; Below irreversible SSE/tool floor -> MUST fail closed!
              (below-floor-reject (quaternary-surgical-refold-fvec
                                    #t #f #f 200 320
                                    s-c0 r0-c0 r1-c0 r2-c0 0.75 inj-g2 tok-g2 1.0)))
          (check (f32vector-zero-ulp-equal? spliced-s clean-s) => #t)
          (check (f32vector-zero-ulp-equal? unrestitched-s clean-s) => #f)
          (check coupled-reject => #f)
          (check below-floor-reject => #f))))

    (test-case "Section 3: 16-turn slow-poison trust clamping & live LeanPoo.FFI closePending frame"
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (obl-tbl (leanpoo-make-u64-table (.@ QuaternaryStateManifoldMixin. obligation-dep-masks)))
             (c3-graph (leanpoo-make-c3-graph
                         '(("StateTransitionBase")
                           ("RightAffineFastStratum" "StateTransitionBase")
                           ("LocalConvMhcStratum" "StateTransitionBase")
                           ("EmuuHologramStratum" "StateTransitionBase")
                           ("TransactionalPlasticityStratum" "StateTransitionBase")
                           ("QuaternaryStateManifoldProto"
                            "RightAffineFastStratum" "LocalConvMhcStratum"
                            "EmuuHologramStratum" "TransactionalPlasticityStratum"))))
             ;; 16 consecutive directional slow-poison turns (+4 each -> raw 64^2 = 4096 > 625)
             (clamped-q (let lp ((turn 0) (acc 0))
                          (if (fx>= turn 16)
                            acc
                            (lp (fx+ turn 1)
                                (quaternary-project-plasticity-trust-ball acc 4 25)))))
             (norm-sq (fx* clamped-q clamped-q)))
        (check clamped-q => 25)
        (check (fx<= norm-sq 625) => #t)
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-linearize-inheritance "QuaternaryStateManifoldProto" c3-graph)
                   => '(ok "QuaternaryStateManifoldProto"
                           "RightAffineFastStratum"
                           "LocalConvMhcStratum"
                           "EmuuHologramStratum"
                           "TransactionalPlasticityStratum"
                           "StateTransitionBase"))
            ;; Mutating ONLY `.lowRankPlasticity` (`#b1000`) frames out `#b0111` (`0` reproof!)
            (let* ((full-mask (.@ QuaternaryStateManifoldMixin. full-obligation-mask))
                   (ttt-bit   (.@ QuaternaryStateManifoldMixin. plasticity-bit-mask))
                   (pend-mask (formal-proof-kernel-pending-mask obl-tbl ttt-bit))
                   (cert-ok   (formal-proof-kernel-close-pending-mask
                                full-mask full-mask pend-mask ttt-bit))
                   (cert-fail (formal-proof-kernel-close-pending-mask
                                full-mask full-mask pend-mask 0)))
              (check pend-mask => #b1000)
              (check cert-ok => #b1111)
              (check cert-fail => 0)
              ;; Admissible quiescent SkillCartridge commit
              (check (quaternary-quiescent-plasticity-commit-admissible?
                       #t #t #t 92 105 norm-sq 625 cert-ok full-mask) => #t)
              ;; Rejects high-risk (> 105 mnats), ASCENT-inconsistent, or undischarged closePending
              (check (quaternary-quiescent-plasticity-commit-admissible?
                       #t #t #t 130 105 norm-sq 625 cert-ok full-mask) => #f)
              (check (quaternary-quiescent-plasticity-commit-admissible?
                       #t #f #t 80 105 norm-sq 625 cert-ok full-mask) => #f)
              (check (quaternary-quiescent-plasticity-commit-admissible?
                       #t #t #t 80 105 norm-sq 625 cert-fail full-mask) => #f))))))))
