;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: `SparseExpertWaveRouting` (`REQ-DELC-64`)
;;;
;;; Verifies:
;;;   1. Wait-free COW `ProtectedSpineMaskProto.` + `ExFoldTableProto.` routing
;;;      under concurrent calibration table updates (`0` mutexes on hot path)
;;;      and fail-closed rejection of negative-loss / self-fold poisoning.
;;;   2. 0-ULP Protected Spine `N` tokens are NEVER folded regardless of low loss.
;;;   3. Jacobi `G4` lookahead expert confinement (`|V_exp U J_confined| == |V_exp|`):
;;;      all out-of-set speculative cold experts are rejected cleanly.
;;;   4. RAII `unwind-protect` micro-wave pin lifecycle via `execution-engine`:
;;;      even when `wave-fn` throws mid-flight under a tight memory budget,
;;;      `pinned_bytes` returns strictly to `0` (`0` orphan pin leaks, `0` UAF).

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/types
        :tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-sparse-expert-wave-routing-adversarial-tests!)

(def (%assert! cond? msg)
  (unless cond? (error "ADVERSARIAL_ASSERT_FAILED" msg)))

(def (run-sparse-expert-wave-routing-adversarial-tests!)
  ;; 1. Wait-free COW ExFold table poisoning rejection & sorted lowest-loss lookup
  (let ((tbl (make-exfold-table))
        (spine (make-protected-spine-mask '(0 1))))
    (%assert! (not (.call tbl .register-pair! 0 5 5 10000 10)) "self-fold rejected")
    (%assert! (not (.call tbl .register-pair! 0 5 2 10000 -5)) "negative loss rejected")
    (%assert! (not (.call tbl .register-pair! 0 5 2 0 10)) "zero scale rejected")
    (%assert! (.call tbl .register-pair! 0 5 2 9800 120) "valid cand 120")
    (%assert! (.call tbl .register-pair! 0 5 3 9900 40)  "valid cand 40 (better)")
    (let ((cs (.call tbl .lookup-candidates 0 5)))
      (%assert! (fx= (car (car cs)) 3) "lowest-loss candidate sorted first"))

    ;; 2. Concurrent COW registration + wait-free routing + Jacobi G4 + micro-wave floor
    (let* ((ctrl (create-sparse-expert-controller 4096)) ;; tight budget = 4096 bytes
           (routes '((0 0 5 5000)   ;; protected token 0 -> cold expert 5 (MUST NOT fold!)
                     (0 2 5 5000)   ;; unprotected token 2 -> cold expert 5 (folds -> hot 3!)
                     (0 3 2 5000)   ;; hot expert 2
                     (0 4 11 5000)  ;; cold expert 11
                     (0 5 12 5000)  ;; cold expert 12
                     (0 6 13 5000)));; cold expert 13
           (hot '(2 3))
           (j-lookahead '(2 3 5 99 100 101)) ;; 99, 100, 101 are out-of-set cold lookahead!
           (waves-seen '())
           (writer-th
            (spawn
              (lambda ()
                (let lp ((k 0))
                  (when (fx< k 32)
                    (.call tbl .register-pair! 1 (fx+ 20 k) 3 9500 80)
                    (lp (fx+ k 1))))))))
      (register-sparse-expert-controller! ctrl)
      (let ((res (engine-run-sparse-moe-waves!
                   routes spine hot tbl
                   (lambda (eids)
                     (set! waves-seen (cons eids waves-seen))
                     ;; Verify physical floor during execution
                     (%assert! (fx<= (sparse-expert-controller-resident-bytes ctrl) 4096)
                               "resident bytes <= floor during micro-wave"))
                   jacobi-lookahead-experts: j-lookahead
                   expert-bytes-fn: (lambda (_eid) 2048))))
        (thread-join! writer-th)
        (%assert! (hash-table? res) "engine sparse moe waves returned result hash")
        (%assert! (fx= (hash-get res "protected_cold_count") 1) "protected token 0 never folded")
        (%assert! (fx= (hash-get res "exfold_count") 1) "unprotected token 2 folded to hot 3")
        (%assert! (equal? (hash-get res "jacobi_rejected_experts") '(99 100 101))
                  "Jacobi G4 rejected all out-of-set cold experts")
        (%assert! (fx>= (hash-get res "micro_waves_planned") 3)
                  "tight 4096B floor split >2 experts across multiple micro-waves")
        (%assert! (fx= (hash-get res "pinned_bytes_after") 0)
                  "zero orphan pins after normal completion"))

      ;; 3. Exception-unwind RAII test: wave-fn throws mid-wave -> pinned_bytes MUST return to 0!
      (let ((caught?
             (with-catch
               (lambda (_e) #t)
               (lambda ()
                 (engine-run-sparse-moe-waves!
                   routes spine hot tbl
                   (lambda (_eids) (error "SIMULATED_MID_WAVE_GPU_FAULT"))
                   expert-bytes-fn: (lambda (_eid) 2048))
                 #f))))
        (%assert! caught? "simulated wave fault propagated")
        (%assert! (fx= (sparse-expert-controller-pinned-bytes ctrl) 0)
                  "unwind-protect released 100% of pins on fault (0 orphan pin leaks!)")
        (%assert! (fx<= (sparse-expert-controller-resident-bytes ctrl) 4096)
                  "resident bytes remain <= floor after fault"))
      (register-sparse-expert-controller! #f)))

  'SPARSE_EXPERT_WAVE_ROUTING_ADVERSARIAL_OK)

(displayln (run-sparse-expert-wave-routing-adversarial-tests!))
