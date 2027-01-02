;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP PBT Suite for `Runtime.Jepa` Closed-Loop Epoch Contracts, Monotonic
;;; AGM `DRed` Epoch Fence, and Worker Pyramidal `FWHT` Landmark Affinity
;;; (`t/yanxu/Runtime/jepa-closed-loop-epoch-pbt-test.ss`).

(import :std/test
        :clan/poo/object
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/interface
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts)

(export jepa-closed-loop-epoch-pbt-test)

(def (%mk-vec dim base scale)
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((i 0))
      (when (fx< i dim)
        (f32vector-set! v i (fl* scale (flsin (fl+ base (fl* 0.23 (exact->inexact i))))))
        (lp (fx+ i 1))))
    v))

(def jepa-closed-loop-epoch-pbt-test
  (test-suite "Runtime.Jepa Closed-Loop Epoch Fence & Pyramidal Worker Affinity"

    (test-case "JepaClosedLoopEpochProto contract & sealed JepaScopeType compliance"
      (check (element? JepaScopeType (.@ (.@ Jepa core) exports)) => #t)
      (check (jepa-closed-loop-epoch-contract-valid? JepaClosedLoopEpochProto.) => #t)
      (check (engine-contract-admissible? JepaClosedLoopEpochProto. #f) => #t))

    (test-case "worker pyramidal FWHT landmark affinity hits paraphrases and blocks stale DRed epochs"
      (reset-jepa-closed-loop-epoch-metrics!)
      (let* ((rt    (create-jepa-world-runtime 32 4))
             (fence (create-jepa-causal-epoch-fence initial-epoch: 2))
             (z-a   (%mk-vec 32 0.7 1.0))
             (z-q   (%mk-vec 32 0.708 1.0))
             (z-b   (%mk-vec 32 2.9 1.0))
             (lm-a  (jepa-make-subgoal-landmark rt "lm-alpha" z-a clause-id: 101 payload: 'alpha))
             (lm-b  (jepa-make-subgoal-landmark rt "lm-beta"  z-b clause-id: 202 payload: 'beta))
             (pyr   (jepa-landmark-pyramid-build rt (list lm-a lm-b)))
             (w-ok  (make-jepa-worker-epistemic-state 'wrk-fresh 2 '(101 202) pyr #t 42))
             (w-old (make-jepa-worker-epistemic-state 'wrk-stale 1 '(101 202) pyr #t 30)))
        ;; Fresh worker matches paraphrased query `z-q` inside FWHT box with warm cone bonus
        (let ((s-ok  (jepa-score-worker-pyramidal-landmark-affinity rt z-q fence w-ok))
              (s-old (jepa-score-worker-pyramidal-landmark-affinity rt z-q fence w-old)))
          (check (jepa-landmark-affinity-score-fresh-epoch? s-ok) => #t)
          (check (jepa-landmark-affinity-score-matched-landmark? s-ok) => #t)
          (check (jepa-landmark-affinity-score-matched-landmark-id s-ok) => "lm-alpha")
          (check (fx> (jepa-landmark-affinity-score-reusable-landmark-blocks s-ok) 0) => #t)
          (check (fx> (jepa-landmark-affinity-score-cone-warm-bonus-bytes s-ok) 0) => #t)
          ;; Stale worker (`dred-epoch 1 < 2`) is rejected fail-closed with 0 blocks & 0 bonus
          (check (jepa-landmark-affinity-score-fresh-epoch? s-old) => #f)
          (check (jepa-landmark-affinity-score-matched-landmark? s-old) => #f)
          (check (jepa-landmark-affinity-score-reusable-landmark-blocks s-old) => 0)
          (check (jepa-landmark-affinity-score-cone-warm-bonus-bytes s-old) => 0))
        ;; Retract clause 101 -> epoch advances to 3; `w-ok` becomes stale immediately (`0` zombies)
        (let ((ep3 (jepa-epoch-fence-advance-retraction! fence 101)))
          (check ep3 => 3)
          (check (jepa-epoch-fence-clause-retracted? fence 101) => #t)
          (check (jepa-epoch-fence-clause-retracted? fence 202) => #f)
          (check (jepa-epoch-fence-worker-fresh? fence w-ok) => #f)
          ;; Worker refreshed to epoch 3 with only orthogonal clause 202 survives cleanly
          (let* ((pyr2  (jepa-landmark-pyramid-tombstone pyr 101))
                 (w-ref (make-jepa-worker-epistemic-state 'wrk-fresh 3 '(202) pyr2 #t 42))
                 (s-a   (jepa-score-worker-pyramidal-landmark-affinity rt z-q fence w-ref))
                 (s-b   (jepa-score-worker-pyramidal-landmark-affinity rt z-b fence w-ref)))
            (check (jepa-epoch-fence-worker-fresh? fence w-ref) => #t)
            (check (jepa-landmark-affinity-score-matched-landmark? s-a) => #f)
            (check (jepa-landmark-affinity-score-matched-landmark? s-b) => #t)
            (check (jepa-landmark-affinity-score-matched-landmark-id s-b) => "lm-beta")))))

    (test-case "1/5 LeanPoo.FFI selective policy recertification closes touched landmark obligation"
      (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (let-values (((ok? pend cert) (jepa-recertify-closed-loop-epoch-policy! obl5 320)))
          (check ok? => #t)
          (check pend => #b00100)
          (check cert => #b11111))
        (let-values (((bad? _p _c) (jepa-recertify-closed-loop-epoch-policy! obl5 9999)))
          (check bad? => #f))))))
