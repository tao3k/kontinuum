;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Cooperative Delimited-Continuation & N:M Actor Pool Staging Overlap
;;; (`runtime/wavefront/actor-staging-overlap.ss`).
;;;
;;; Single source of truth shared by `pre-wired-transient-staging.ss` and
;;; `pre-wired-split-moe-ops.ss` for non-direct mmap staging fan-out with
;;; `:std/control` one-shot delimited-continuation GPU overlap.
;;;
;;; Formal grounding:
;;;   - `dev/proofs/lean/ShannonEntropyBpat/ActorStagingAndDelimitedContinuationOverlapLaw.lean`
;;;   - `dev/proofs/quint/shannon-entropy-bpat/actor_staging_and_delimited_continuation_overlap_spec.qnt`

(import (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/ops/control-ops current-commit-barrier-depth)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law actor-staging-worker-fanout)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!
                 default-ws-pool-submit-async!
                 ws-pool-await-async!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 kont-actor-scheduler
                 kont-actor-scheduler?
                 current-wave-actor-scheduler
                 actor-exec-coop-yield-enabled?
                 actor-exec-actor-yield!))

(export
  current-wave-actor-scheduler
  actor-staging-overlap-dispatch!)

(declare (block) (standard-bindings) (extended-bindings))

;; Cooperative delimited-continuation (`actor-continuation-lane`) + async Actor pool
;; (`default-ws-pool-submit-async!`) overlap dispatcher:
;; When called inside a `kont-actor-scheduler` prompt outside any active `with-commit-barrier`,
;; submits the disjoint-slot staging wave asynchronously onto the N:M Actor pool and suspends
;; the caller's one-shot delimited continuation (`actor-exec-actor-yield!`) so another ready
;; Actor executes its Tier-1 GPU wave with zero GPU bubble; otherwise joins cleanly via
;; `ws-pool-await-async!`.
(def (actor-staging-overlap-dispatch!
       (sched-opt : :t)
       (n-items : :fixnum)
       (worker-fn : :procedure)
       (evict-mmap? : :boolean := #f)
       eff-workers: (eff-w-opt : :fixnum := 0)) => :fixnum
  (let* ((procs (fxmax 1 (host-os-port-processor-count)))
         (eff-w (if (fx> eff-w-opt 0)
                  eff-w-opt
                  (actor-staging-worker-fanout n-items procs 1 evict-mmap?)))
         (sched (cond
                  ((kont-actor-scheduler? sched-opt) sched-opt)
                  ((actor-exec-coop-yield-enabled? 'cold-expert-staging)
                   (current-wave-actor-scheduler))
                  (else #f))))
    (cond
     ((fx<= n-items 0) 0)
     ((fx<= eff-w 1)
      (worker-fn 0 #f 0 n-items)
      1)
     ((and (kont-actor-scheduler? sched)
           (fx= (current-commit-barrier-depth) 0))
      ;; Reserve 1 processor for the exclusive hot GPU wave when yielding (`coop_w + 1 <= procs`
      ;; for `procs >= 2`, zero Gambit SMP oversubscription — Lean 4 Theorem 20!).
      (let* ((coop-w (fxmax 1 (fxmin eff-w (fxmax 1 (fx- procs 1)))))
             (h      (default-ws-pool-submit-async! coop-w n-items worker-fn 1)))
        (actor-exec-actor-yield! (:- sched kont-actor-scheduler) 'cold-expert-staging h)
        (ws-pool-await-async! h)))
     (else
      (default-ws-pool-for-each-range! eff-w n-items worker-fn 1)))))
