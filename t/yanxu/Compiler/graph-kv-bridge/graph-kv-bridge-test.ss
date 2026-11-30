;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        (only-in :tao3k/kontinuum/compiler/graph-kv-bridge/epoch-router
                 distilled-frontier-packet-consult-epoch
                 distilled-frontier-packet-raw-bytes
                 distilled-frontier-packet-distilled-bytes
                 distilled-frontier-packet-m1-citations
                 distilled-frontier-packet-conflicts))
(export graph-kv-bridge-test)

(def graph-kv-bridge-test
  (test-suite "Compiler.graph-kv-bridge"

    (test-case "Tier 0: Shared Org-mode discrete optimal epoch period R*, churn collapse, and symmetric peer CAS"
      (let* ((bridge (.get Compiler graph-kv-bridge))
             (opt-r (.get bridge compute-optimal-epoch-period))
             (make-coord (.get bridge create-shared-org-epoch-coordinator))
             (ingest! (.get bridge epoch-ingest-marlin-dispatch!))
             (cas-claim! (.get bridge peer-cas-claim-task!))
             (commit-done! (.get bridge peer-commit-task-done!))
             (compact! (.get bridge epoch-compact-backbone!))
             (stats-fn (.get bridge coordinator-stats)))
        ;; Exact match to SharedOrgEpochAmortization.lean:
        ;; A=16, P=8000, dScope=20 -> R* = 7 (16*20*6*7 = 13440 <= 16000 <= 17920 = 16*20*7*8)
        (check (opt-r 16 8000 20) => 7)
        ;; Red-Team high-churn collapse: A=16, P=8000, dScope=500 -> A*dScope >= P -> R* = 1
        (check (opt-r 16 8000 500) => 1)
        ;; Symmetric Peer CAS over Marlin progressive-dispatch record (no Main Agent):
        (let* ((coord (make-coord 'proj-shared-org "* L0 Project Backbone\n** Parser\n** Runtime\n"))
               (init-hash (cdr (assq 'frozen-l0-l1-hash (stats-fn coord))))
               (ing (ingest! coord
                             `((kind . marlin.context.progressive-dispatch.v1)
                               (progressive-org . "*** WAIT task-42 audit allocator\n")
                               (ready-tasks . (((property-id . "task-42") (title . "audit allocator")))))
                             #f)))
          ;; Frozen L0/L1 backbone hash stays invariant across delta append!
          (check (cdr (assq 'frozen-l0-l1-hash ing)) => init-hash)
          (check (cdr (assq 'delta-tail-count ing)) => 1)
          ;; Two symmetric peers race on task-42 at epoch 1: first wins, second loses!
          (let* ((r1 (cas-claim! coord "task-42" 'peer-a 1))
                 (r2 (cas-claim! coord "task-42" 'peer-b 1)))
            (check (vector-ref r1 0) => #t)
            (check (vector-ref r1 1) => 2)
            (check (vector-ref r1 2) => 'peer-a)
            (check (vector-ref r2 0) => #f)
            (check (vector-ref r2 2) => 'peer-a)
            ;; Stale epoch commit rejected; wrong peer rejected; valid peer+epoch succeeds!
            (check (commit-done! coord "task-42" 'peer-a 1) => #f)
            (check (commit-done! coord "task-42" 'peer-b 2) => #f)
            (check (commit-done! coord "task-42" 'peer-a 2) => #t)
            ;; Double commit rejected:
            (check (commit-done! coord "task-42" 'peer-a 3) => #f))
          ;; Epoch compaction advances epoch & clears delta tail:
          (let ((cmp (compact! coord "* L0 Project Backbone v2\n")))
            (check (cdr (assq 'epoch cmp)) => 2)
            (check (cdr (assq 'delta-tail-count (stats-fn coord))) => 0)))))

    (test-case "Tier 1: Decoupled Shared-Context Consultation (capability x evidence) and Anti-LWW Frontier writeback"
      (let* ((bridge (.get Compiler graph-kv-bridge))
             (make-coord (.get bridge create-shared-org-epoch-coordinator))
             (to-sig (.get bridge marlin-receipt->consultation-signals))
             (select-act (.get bridge select-consultation-action))
             (build-pkt (.get bridge build-distilled-frontier-packet))
             (writeback! (.get bridge apply-frontier-feedback-writeback!))
             (peer-read (.get bridge peer-read-shared-feedback))
             (compact! (.get bridge epoch-compact-backbone!))
             (clean-rec `((reusable-claims . ("c-m1-parser-sig"))
                          (invalidated-claims . ())
                          (neg-expansions . ())
                          (conflicts . ())))
             (conflict-rec `((reusable-claims . ("c-m1-parser-sig"))
                             (invalidated-claims . ())
                             (neg-expansions . ())
                             (conflicts . (("dusa-tier::alloc" "safe" "unsafe"))))))
        ;; 1. Clean structural-local task -> bypass-m1 (0 LLM calls)
        (check (select-act (to-sig clean-rec 'structural-local #t #t)) => 'bypass-m1)
        ;; 2. Repo-grounded deep-code-audit BEFORE distillation -> local-accumulate FIRST!
        (check (select-act (to-sig clean-rec 'deep-code-audit #t #f)) => 'local-accumulate)
        ;; 3. Same deep-code-audit AFTER distillation -> consult-frontier (NEVER bypass!)
        (check (select-act (to-sig clean-rec 'deep-code-audit #t #t)) => 'consult-frontier)
        ;; 4. Adversarial red-team review AFTER distillation -> consult-frontier!
        (check (select-act (to-sig clean-rec 'adversarial-red-team #t #t)) => 'consult-frontier)
        ;; 5. Pure stateless world-knowledge query -> direct consult-frontier without local turn
        (check (select-act (to-sig clean-rec 'world-knowledge #f #f)) => 'consult-frontier)
        ;; 6. Evidence conflict on structural-local -> consult-frontier once distilled!
        (check (select-act (to-sig conflict-rec 'structural-local #t #t)) => 'consult-frontier)
        ;; 7. Distilled packet compression + Anti-LWW epoch-fenced writeback + peer inheritance
        (let* ((big-backbone (make-string 4096 #\a))
               (coord (make-coord 'audit-org big-backbone))
               (pkt (build-pkt coord clean-rec 'deep-code-audit '("fn check_slab_refcount") 0 '())))
          (check (distilled-frontier-packet-consult-epoch pkt) => 1)
          (check (> (distilled-frontier-packet-raw-bytes pkt)
                    (* 20 (distilled-frontier-packet-distilled-bytes pkt)))
                 => #t)
          ;; Unverified Frontier audit finding -> M2-frontier-advisory (NOT promoted to M1!)
          (check (writeback! coord 1 'find-1 'audit-finding "slab-release" "check-fence" #f 'claude-opus)
                 => 'm2-frontier-advisory)
          ;; Oracle-verified finding -> M1-verified-promoted!
          (check (writeback! coord 1 'find-2 'dusa-tier "slab-release" "fence-verified" #t 'claude-opus)
                 => 'm1-verified-promoted)
          ;; Contradicting existing M1 -> Anti-LWW epistemic-conflict (NEVER silently overwrites!)
          (check (writeback! coord 1 'find-3 'dusa-tier "slab-release" "unsafe-override" #t 'gpt-frontier)
                 => 'epistemic-conflict)
          ;; All local peers inherit M1 + advisory + preserved conflict with 0 extra Frontier calls
          (let ((shared (peer-read coord)))
            (check (length (cdr (assq 'm1-claims shared))) => 1)
            (check (length (cdr (assq 'advisory-findings shared))) => 1)
            (check (length (cdr (assq 'conflicts shared))) => 1))
          ;; Epoch rollover rejects stale epoch-1 Frontier writeback fail-closed!
          (compact! coord "v2")
          (check (writeback! coord 1 'find-4 'audit-finding "slab-release" "late-reply" #t 'claude-opus)
                 => 'rejected-stale-epoch))))

    (test-case "Tier 1 Scenario A: Closed-API TTL Window Coalescer & exact Keepalive threshold"
      (let* ((bridge (.get Compiler graph-kv-bridge))
             (keepalive-ok? (.get bridge keepalive-beats-cold-write?))
             (make-coal (.get bridge create-ttl-escalation-coalescer))
             (enq! (.get bridge ttl-coalescer-enqueue-or-flush!))
             (ka-tick! (.get bridge ttl-coalescer-keepalive-tick!))
             (stats (.get bridge ttl-coalescer-stats)))
        ;; Exact Lean threshold `keepalive_beats_cold_write_iff`:
        ;; k=1, m=1, cPing=10, cWarm=100, cCold=600 -> 10 < 500 -> #t; cPing=500 -> #f!
        (check (keepalive-ok? 1 1 10 100 600) => #t)
        (check (keepalive-ok? 1 1 500 100 600) => #f)
        (check (keepalive-ok? 2 1 300 100 600) => #f)
        ;; Coalescing 3 non-urgent escalations into 1 burst -> 1 cold write + 2 warm hits!
        (let* ((c (make-coal 300 3 500 30))
               (r1 (enq! c 'req-1 "p1" 10 #f))
               (r2 (enq! c 'req-2 "p2" 100 #f))
               (r3 (enq! c 'req-3 "p3" 200 #f))
               ;; Keepalive tick at t=480 (20ms before expiry 500) -> extends TTL to 780!
               (ka (ka-tick! c 480 1 10 100 600))
               ;; 4th escalation at t=600 hits warm cache saved by keepalive!
               (r4 (enq! c 'req-4 "p4" 600 #f))
               (st (stats c)))
          (check (cdr (assq 'action r1)) => 'enqueue-wait)
          (check (cdr (assq 'action r2)) => 'enqueue-wait)
          (check (cdr (assq 'action r3)) => 'flush-cold-window)
          (check (cdr (assq 'cold-writes-added r3)) => 1)
          (check (cdr (assq 'warm-hits-added r3)) => 2)
          (check (cdr (assq 'action ka)) => 'send-keepalive)
          (check (cdr (assq 'cache-expires-at ka)) => 780)
          (check (cdr (assq 'action r4)) => 'flush-warm-hit)
          (check (cdr (assq 'cold-writes st)) => 1)
          (check (cdr (assq 'warm-hits st)) => 3)
          (check (cdr (assq 'keepalive-pings st)) => 1))
        ;; Urgent piggyback: 1 queued item + 1 urgent item -> immediate flush (0 starvation, 1 cold write)
        (let* ((c2 (make-coal 300 5 500 30))
               (u1 (enq! c2 'u-1 "a" 10 #f))
               (u2 (enq! c2 'u-2 "b" 20 #t)))
          (check (cdr (assq 'action u1)) => 'enqueue-wait)
          (check (cdr (assq 'action u2)) => 'flush-cold-window)
          (check (cdr (assq 'flushed-count u2)) => 2)
          (check (cdr (assq 'cold-writes-added u2)) => 1)
          (check (cdr (assq 'warm-hits-added u2)) => 1))))

    (test-case "Tier 2 Lever B: GPU-fence & shared-prefix custody + real C11 HBM Thrashing Cliff vs LRU"
      (let* ((bridge (.get Compiler graph-kv-bridge))
             (make-mgr (.get bridge create-graph-kv-custody-manager))
             (reg! (.get bridge kv-custody-register-backbone!))
             (fork! (.get bridge kv-custody-fork-session!))
             (submit-gpu! (.get bridge kv-custody-submit-gpu-ticket!))
             (retire-gpu! (.get bridge kv-custody-retire-gpu-ticket!))
             (ingest-rec! (.get bridge kv-custody-ingest-marlin-reconcile!))
             (live? (.get bridge kv-custody-session-live?))
             (reclaimed? (.get bridge kv-custody-session-reclaimed?))
             (stats (.get bridge kv-custody-stats))
             (destroy! (.get bridge kv-custody-destroy!))
             (bench-c11 (.get bridge benchmark-lever-b-c11-vs-lru))
             (mgr (make-mgr 32)))
        ;; Register shared prefix backbone + fork 2 peer branches with distinct private tails
        (reg! mgr 'backbone '("p0" "p1") '("file:backbone.ss"))
        (fork! mgr 'backbone 'branch-a '("a0" "a1") '("claim:a"))
        (fork! mgr 'backbone 'branch-b '("b0" "b1") '("claim:b"))
        ;; Pin branch-a with an in-flight GPU ticket!
        (check (submit-gpu! mgr 'branch-a) => 1)
        ;; Marlin reconcile invalidates claim:a ONLY (branch-b and backbone stay clean!)
        (let ((res (ingest-rec! mgr `((invalidated-claims . ("claim:a"))
                                      (structural-drifted . ())
                                      (neg-expansions . ())
                                      (kv-rejected . ())))))
          ;; GPU ticket MUST defer reclaim (zero UAF!)
          (check (member 'branch-a (cdr (assq 'deferred-gpu-sessions res))) => '(branch-a))
          (check (reclaimed? mgr 'branch-a) => #f)
          (check (live? mgr 'branch-b) => #t)
          (check (live? mgr 'backbone) => #t))
        ;; Retiring GPU ticket auto-drains deferred reclaim of branch-a's 2 private slabs
        ;; while SPARING the 2 shared prefix slabs still held by backbone & branch-b!
        (let ((ret (retire-gpu! mgr 'branch-a)))
          (check (cdr (assq 'remaining-tickets ret)) => 0)
          (check (cdr (assq 'reclaimed? ret)) => #t)
          (check (cdr (assq 'freed-slabs ret)) => 2)
          (check (cdr (assq 'shared-prefix-spared (stats mgr))) => 2)
          (check (live? mgr 'branch-b) => #t)
          (check (live? mgr 'backbone) => #t))
        (destroy! mgr)
        (check (cdr (assq 'hbm-used (stats mgr))) => 0)

        ;; Real Native C11 Arena + Radix Benchmark:
        ;; 1. Thrashing Cliff Regime (M=16, Z=16, cap=24 -> M+1 <= cap < M+Z):
        ;;    LRU scores EXACT 0/80 hits (0%), Kontinuum Lever B scores 80/80 hits (100%)!
        (let ((cliff (bench-c11 16 16 24 5 4096)))
          (check (cdr (assq 'thrashing-cliff-regime? cliff)) => #t)
          (check (cdr (assq 'lru-hits cliff)) => 0)
          (check (cdr (assq 'lru-misses cliff)) => 80)
          (check (cdr (assq 'kont-hits cliff)) => 80)
          (check (cdr (assq 'kont-misses cliff)) => 0)
          (check (cdr (assq 'kont-proactive-reclaims cliff)) => 80)
          (check (cdr (assq 'lru-live-blocks-after-destroy cliff)) => 0)
          (check (cdr (assq 'kont-live-blocks-after-destroy cliff)) => 0))
        ;; 2. Red-Team Over-Provisioned Control (M=16, Z=16, cap=32 -> M+Z <= cap):
        ;;    LRU ALSO scores 80/80 hits (exact 1.0x parity)!
        (let ((parity (bench-c11 16 16 32 5 4096)))
          (check (cdr (assq 'thrashing-cliff-regime? parity)) => #f)
          (check (cdr (assq 'lru-hits parity)) => 80)
          (check (cdr (assq 'kont-hits parity)) => 80)
          (check (cdr (assq 'lru-live-blocks-after-destroy parity)) => 0)
          (check (cdr (assq 'kont-live-blocks-after-destroy parity)) => 0))))))
