;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 58 (`REQ-IDWR-54..55`): Crash-Resilient Proof-Gated Autonomous
;;; Epistemic Workflow Engine (`server/http-plane/features/delimited-gateway/workflow-engine.ss`).
;;;   Composes 4 nested `:std/control` + `:std/algorithm/{graph,scc,witness}` layers:
;;;     1. Outer `with-resilient-continuation-supervisor`: captures a native one-shot
;;;        delimited continuation on live Worker OS `SIGKILL`, reaps the dead PID,
;;;        cold-boots a fresh Worker OS PID from `KIDX0002`, and resumes seamlessly!
;;;     2. `:std/algorithm/scc` cycle-breaking (`scc-break-cycle-edges`) + critical-path
;;;        LPT + model-affinity scheduler (`scc-critical-path-weights`, `active_big <= 1`).
;;;     3. Zero-RAM-park dual formal oracle (`sysml -strict` + `cbmc --z3` +
;;;        `ProofOracleCache.`) proof-carrying multi-shot epistemic merge.
;;;     4. Fail-closed `compact-graph-dirty-cone` automatic self-healing rollback +
;;;        final `WitnessTree` Merkle DAG certification (`timeline-merkle-audit`).

(import :std/sync/atomic :std/control
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-signal-pid!)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-timeout!)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
                 delimited-gateway-resolve-catalog-slot)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old!))

(export
  execute-verified-epistemic-workflow!
        workflow-engine-fault-count
        reset-workflow-engine-fault-count!)

(def *workflow-engine-fault-count* (make-atomic-fxbox 0))
(def (workflow-engine-fault-count) => :fixnum (atomic-fxbox-ref *workflow-engine-fault-count* (memory-order acquire)))
(def (reset-workflow-engine-fault-count!) (atomic-fxbox-set! *workflow-engine-fault-count* 0 (memory-order release)) (void))
(def (%workflow-engine-record-fault! _e) (atomic-fxbox-fetch-add! *workflow-engine-fault-count* 1 (memory-order relaxed)) (void))

(def (%wf-str-contains? hay needle)
  (and (string? hay) (string? needle) (rc-string-contains? hay needle)))

(def (%send-posix-sigkill! pid)
  ;; Deterministic POSIX `SIGKILL` routed strictly through Tier-1 `HostProcessCap.`.
  (when (and (integer? pid) (> pid 1))
    (host-process-signal-pid! pid 9)
    (event-latch-wait-timeout! (create-event-latch 'workflow-sigkill-settle) 0.08)))

(def (%resilient-workflow-call! eng thunk)
  ;; Runs `thunk` under the active `with-resilient-continuation-supervisor`.
  ;; If the Worker OS process died (`SIGKILL` / broken socket), shifts via native
  ;; `:std/control` one-shot delimited continuation to `recovery-tag` so the
  ;; supervisor transparently respawns a fresh Worker OS PID and resumes `(raw-k val)`.
  (let ((res (with-catch (lambda (_e) (%workflow-engine-record-fault! _e) 'worker-dead) thunk)))
    (if (eq? res 'worker-dead)
      (call-with-one-shot-composable-continuation
        (lambda (raw-k)
          (abort-current-continuation (.@ eng recovery-tag)
                                      (list raw-k thunk)))
        (.@ eng recovery-tag))
      res)))

(def (execute-verified-epistemic-workflow! store plane eng pcache session-id task-specs
                                           max-toks require-verified-tail?
                                           (on-event! #f) (inject-sigkill-step 0)
                                           (slot-resolver #f))
  (let ((plan (schedule-epistemic-subgraph task-specs)))
    (if (not plan)
      #f
      (let* ((order        (cdr (assq 'execution-order plan)))
             (was-cyc      (cdr (assq 'was-cyclic plan)))
             (post-acyc    (cdr (assq 'post-break-acyclic plan)))
             (brk-cnt      (cdr (assq 'broken-cycle-count plan)))
             (brk-edges    (cdr (assq 'broken-cycle-edges plan)))
             (switches     (cdr (assq 'model-switches plan)))
             (sess         (.@ plane session))
             (pid-before   (session-worker-pid sess))
             (crash0       (atomic-box-ref (.@ eng crashes-recovered-box)))
             (last-crash-b (make-atomic-box crash0))
             (v-steps      (make-atomic-box 0))
             (t-steps      (make-atomic-box 0))
             (sy-tot       (make-atomic-box 0))
             (cb-tot       (make-atomic-box 0))
             (ch-tot       (make-atomic-box 0))
             (recl-max     (make-atomic-box 0))
             (step-idx     (make-atomic-box 0))
             (step-logs    (make-atomic-box '())))
        (when on-event!
          (on-event! 'plan-ready
                     `((was-cyclic . ,was-cyc)
                       (broken-cycle-count . ,brk-cnt)
                       (post-break-acyclic . ,post-acyc)
                       (model-switches . ,switches)
                       (task-count . ,(length order)))))
        ;; Layer 1: Outer SIGKILL-resilient delimited continuation supervisor
        (with-resilient-continuation-supervisor eng
          (lambda ()
            (for-each
              (lambda (t)
                (let* ((idx   (atomic-box-update! step-idx (lambda (cur) (+ cur 1))))
                       (tid   (cdr (assq 'id t)))
                       (mid   (cdr (assq 'model t)))
                       (pr    (cdr (assq 'prompt t)))
                       (cpw   (cdr (assq 'cp-weight t)))
                       (vm?   (let ((p (assq 'verified-merge t))) (and p (not (not (cdr p))))))
                       (slot  (if (procedure? slot-resolver)
                                (slot-resolver mid)
                                (delimited-gateway-resolve-catalog-slot #f mid)))
                       (cur-a (timeline-merkle-audit store session-id))
                       (cur-t (if cur-a (cdr (assq 'active-turns cur-a)) 0))
                       (pre-pid (session-worker-pid sess)))
                  ;; Optional deterministic SIGKILL fault injection for chaos testing
                  (when (and (integer? inject-sigkill-step)
                             (> inject-sigkill-step 0)
                             (= idx inject-sigkill-step))
                    (%send-posix-sigkill! pre-pid))
                  (if (and vm? (> cur-t 0))
                    (let* ((vfn (wrap-verifier-with-proof-cache
                                  pcache "formal_dual_oracle" max-toks
                                  (make-formal-dual-oracle-verifier max-toks)))
                           (pfx (string-append "wf" (number->string idx) "-" tid))
                           (res (%resilient-workflow-call!
                                  eng
                                  (lambda ()
                                    (timeline-verified-multishot-merge!
                                      store plane eng session-id "main" cur-t pfx pr max-toks vfn)))))
                      (let* ((cur-c (atomic-box-ref (.@ eng crashes-recovered-box)))
                             (prev-c (atomic-box-update/old! last-crash-b (lambda (c) (if (> cur-c c) cur-c c)))))
                        (when (> cur-c prev-c)
                          (when on-event!
                            (on-event! 'worker-recovered
                                       `((step-id . ,tid)
                                       (old-pid . ,pre-pid)
                                       (new-pid . ,(session-worker-pid sess))
                                       (sigkill-recovered . ,(- (atomic-box-ref last-crash-b) crash0)))))))
                      (when res
                        (atomic-box-update! v-steps (lambda (cur) (+ cur 1)))
                        (atomic-box-update! t-steps (lambda (cur) (+ cur 1)))
                        (atomic-box-update! sy-tot (lambda (cur) (+ cur (cdr (assq 'sysml-subprocs-run res)))))
                        (atomic-box-update! cb-tot (lambda (cur) (+ cur (cdr (assq 'cbmc-subprocs-run res)))))
                        (atomic-box-update! ch-tot (lambda (cur) (+ cur (cdr (assq 'proof-cache-hits res)))))
                        (atomic-box-update! recl-max (lambda (cur) (max cur (cdr (assq 'parked-reclaimed-mb res)))))
                        (let ((rec `((id . ,tid) (kind . "verified_merge")
                                     (model . ,(cdr (assq 'winner-model res)))
                                     (cp-weight . ,cpw)
                                     (turn-idx . ,(cdr (assq 'merge-turn res)))
                                     (proof-cert . ,(cdr (assq 'proof-cert res)))
                                     (cache-hits . ,(cdr (assq 'proof-cache-hits res)))
                                     (reclaimed-mb . ,(cdr (assq 'parked-reclaimed-mb res))))))
                          (atomic-box-update! step-logs (lambda (cur) (cons rec cur)))
                          (when on-event! (on-event! 'task-verified rec)))))
                    (let ((r (%resilient-workflow-call!
                               eng
                               (lambda ()
                                 (timeline-step! store plane session-id slot mid pr max-toks)))))
                      (let* ((cur-c (atomic-box-ref (.@ eng crashes-recovered-box)))
                             (prev-c (atomic-box-update/old! last-crash-b (lambda (c) (if (> cur-c c) cur-c c)))))
                        (when (> cur-c prev-c)
                          (when on-event!
                            (on-event! 'worker-recovered
                                       `((step-id . ,tid)
                                       (old-pid . ,pre-pid)
                                       (new-pid . ,(session-worker-pid sess))
                                       (sigkill-recovered . ,(- (atomic-box-ref last-crash-b) crash0)))))))
                      (atomic-box-update! t-steps (lambda (cur) (+ cur 1)))
                      (let ((rec `((id . ,tid) (kind . "turn")
                                   (model . ,mid)
                                   (cp-weight . ,cpw)
                                   (turn-idx . ,(cdr (assq 'turn-idx r)))
                                   (tokens . ,(cdr (assq 'tokens r)))
                                   (proof-cert . ""))))
                        (atomic-box-update! step-logs (lambda (cur) (cons rec cur)))
                        (when on-event! (on-event! 'task-complete rec)))))))
              order)))
        ;; Layer 4: Automatic Fail-Closed Dirty-Cone Self-Healing Rollback if speculative tail is unverified
        (let* ((pre-aud  (timeline-merkle-audit store session-id))
               (pre-cert (if pre-aud (cdr (assq 'latest-proof-cert pre-aud)) ""))
               (pre-vc   (if pre-aud (cdr (assq 'verified-cuts pre-aud)) 0))
               (rb-res   (if (and require-verified-tail?
                                  (> pre-vc 0)
                                  (string=? pre-cert ""))
                           (timeline-rollback-to-verified! store session-id)
                           #f))
               (auto-rb? (not (not rb-res)))
               (dirty-n  (if rb-res (cdr (assq 'dirty-cone-dropped rb-res)) 0))
               (sk-rec   (- (atomic-box-ref (.@ eng crashes-recovered-box)) crash0))
               (pid-after (session-worker-pid sess)))
          (when (and auto-rb? on-event!)
            (on-event! 'auto-rollback
                       `((restored-turn . ,(cdr (assq 'restored-turn rb-res)))
                         (dirty-cone-dropped . ,dirty-n)
                         (restored-proof-cert . ,(cdr (assq 'restored-proof-cert rb-res)))
                         (dag-merkle-root . ,(cdr (assq 'dag-merkle-root rb-res))))))
          (let ((fin-aud (timeline-merkle-audit store session-id)))
            `((session-id           . ,session-id)
              (was-cyclic           . ,was-cyc)
              (post-break-acyclic   . ,post-acyc)
              (broken-cycle-count   . ,brk-cnt)
              (broken-cycle-edges   . ,brk-edges)
              (model-switches       . ,switches)
              (tasks-executed       . ,(atomic-box-ref t-steps))
              (verified-steps       . ,(atomic-box-ref v-steps))
              (sysml-subprocs-run   . ,(atomic-box-ref sy-tot))
              (cbmc-subprocs-run    . ,(atomic-box-ref cb-tot))
              (proof-cache-hits     . ,(atomic-box-ref ch-tot))
              (parked-reclaimed-mb  . ,(atomic-box-ref recl-max))
              (sigkill-recovered    . ,sk-rec)
              (worker-pid-before    . ,pid-before)
              (worker-pid-after     . ,pid-after)
              (auto-rollback        . ,auto-rb?)
              (dirty-cone-healed    . ,dirty-n)
              (final-active-turns   . ,(if fin-aud (cdr (assq 'active-turns fin-aud)) 0))
              (final-verified-cuts  . ,(if fin-aud (cdr (assq 'verified-cuts fin-aud)) 0))
              (final-proof-cert     . ,(if fin-aud (cdr (assq 'latest-proof-cert fin-aud)) ""))
              (final-scc-acyclic    . ,(and fin-aud (cdr (assq 'scc-acyclic fin-aud))))
              (final-chain-valid    . ,(and fin-aud (cdr (assq 'chain-valid fin-aud))))
              (final-merkle-root    . ,(if fin-aud (cdr (assq 'dag-merkle-root fin-aud)) 0))
              (max-active-big       . ,(atomic-box-ref (.@ plane max-active-big-box)))
              (steps                . ,(reverse (atomic-box-ref step-logs))))))))))
