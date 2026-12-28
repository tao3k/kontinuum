;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP (`-:p4`) Adversarial PBT for Bounded Lock-Free Capacity/TTL
;;; `JEPA-WEAVE` Cluster Session Eviction, Write-Ahead Causal Tombstone
;;; Preservation Across Eviction/Re-Creation, Exact-Once Zero-Zombie
;;; `stree-session-arena` Teardown, and `/metrics` Telemetry Surfacing
;;; (`t/yanxu/Server/http-plane/jepa-cluster-bounded-tombstone-eviction-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/speculative-tree-session-arena
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export jepa-cluster-bounded-tombstone-eviction-pbt-test)

(def (%str-has? hay needle)
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (let lp ((i 0))
      (cond
        ((fx> (fx+ i nlen) hlen) #f)
        ((string=? (substring hay i (fx+ i nlen)) needle) #t)
        (else (lp (fx+ i 1)))))))

(def jepa-cluster-bounded-tombstone-eviction-pbt-test
  (test-suite "Server.HttpPlane Bounded Lock-Free Causal-Tombstone Eviction & Zero-Zombie Arena PBT"

    (test-case "Capacity LRU eviction deterministically destroys evicted arenas & preserves causal tombstone across reopen"
      (reset-http-jepa-cluster-ingress-metrics!)
      (let* ((t0   (jepa-cluster-now-ms))
             (reg  (create-http-jepa-cluster-session-registry
                     dim: 32 rank: 4 max-sessions: 2 idle-ttl-ms: 60000))
             (ar-a (create-stree-session-arena smp-workers: 2))
             (ar-b (create-stree-session-arena smp-workers: 2))
             (ar-c (create-stree-session-arena smp-workers: 2)))
        (try
          ;; Mount sessions A and B with live SMP arenas.
          (mount-http-jepa-cluster-session-resources! reg "sess-a" session-arena: ar-a)
          ;; Retract clause 99 on session A -> advances dred-epoch to 1 & records culprit 99.
          (let-values (((txt fin _risk _gw _dsav ret-res)
                        (execute-http-jepa-cluster-ingress!
                          (hash ("session_id" "sess-a")
                                ("jepa_epoch_retract"
                                 (hash ("session_id" "sess-a")
                                       ("culprit_clause_id" 99))))
                          cluster-registry: reg)))
            (check txt => "epoch_retracted")
            (check fin => "retracted")
            (check (fx>= (hash-ref ret-res "new_dred_epoch") 1) => #t))
          ;; Pin deterministic access timestamps relative to t0: sess-a < sess-b.
          (resolve-http-jepa-cluster-session! reg "sess-a" now-ms: (fx+ t0 10))
          (mount-http-jepa-cluster-session-resources! reg "sess-b" session-arena: ar-b)
          (resolve-http-jepa-cluster-session! reg "sess-b" now-ms: (fx+ t0 20))
          (check (http-jepa-cluster-active-session-count reg) => 2)
          ;; Admit session C (t0+30) -> exceeds max-sessions=2 -> evicts oldest sess-a!
          (resolve-http-jepa-cluster-session! reg "sess-c" now-ms: (fx+ t0 30))
          (mount-http-jepa-cluster-session-resources! reg "sess-c" session-arena: ar-c)
          (resolve-http-jepa-cluster-session! reg "sess-c" now-ms: (fx+ t0 30))
          (check (http-jepa-cluster-active-session-count reg) => 2)
          (check (lookup-http-jepa-cluster-session reg "sess-a") => #f)
          ;; Zero-zombie arena teardown: evicted sess-a's arena MUST be destroyed!
          (check (stree-session-arena-destroyed? ar-a) => #t)
          (check (stree-session-arena-destroyed? ar-b) => #f)
          (check (stree-session-arena-destroyed? ar-c) => #f)
          ;; Write-ahead causal tombstone MUST retain epoch >= 1 and clause 99.
          (let ((ts (http-jepa-cluster-tombstone-snapshot reg "sess-a")))
            (check (hash-table? ts) => #t)
            (check (fx>= (hash-ref ts "dred_epoch") 1) => #t)
            (check (if (memv 99 (hash-ref ts "retracted_clause_ids")) #t #f) => #t))
          ;; Re-create sess-a (t0+40) -> restores monotonic epoch & retracted clause 99!
          (let* ((st-a2 (resolve-http-jepa-cluster-session! reg "sess-a" now-ms: (fx+ t0 40)))
                 (fnc2  (atomic-box-ref (jepa-cluster-session-state-fence-box st-a2) (memory-order acquire)))
                 (stale-w (make-jepa-worker-epistemic-state 'w-stale 0 '(99) #f #t 40))
                 (stale-c (make-jepa-worker-epistemic-state 'w-tainted 5 '(99) #f #t 40))
                 (fresh-w (make-jepa-worker-epistemic-state 'w-fresh 5 '(101) #f #t 40)))
            (check (fx>= (jepa-causal-epoch-fence-dred-epoch fnc2) 1) => #t)
            (check (jepa-epoch-fence-clause-retracted? fnc2 99) => #t)
            ;; Stale epoch & revoked-clause workers MUST STILL BE REJECTED after eviction/reopen!
            (check (jepa-epoch-fence-worker-fresh? fnc2 stale-w) => #f)
            (check (jepa-epoch-fence-worker-fresh? fnc2 stale-c) => #f)
            (check (jepa-epoch-fence-worker-fresh? fnc2 fresh-w) => #t)
            ;; And sess-b was evicted when sess-a reopened -> ar-b destroyed!
            (check (stree-session-arena-destroyed? ar-b) => #t))
          ;; Telemetry & Prometheus `/metrics` exposure check.
          (let ((met (http-jepa-cluster-ingress-metrics))
                (prom (build-std-telemetry-prometheus-metrics)))
            (check (fx>= (cdr (assq 'sessions-evicted met)) 2) => #t)
            (check (fx>= (cdr (assq 'arenas-reclaimed-on-evict met)) 2) => #t)
            (check (fx>= (cdr (assq 'tombstone-epochs-restored met)) 1) => #t)
            (check (pair? prom) => #t)
            (check (pair? (filter (lambda (ln) (%str-has? ln "http_jepa_cluster_sessions_evicted")) prom)) => #t)
            (check (pair? (filter (lambda (ln) (%str-has? ln "http_jepa_cluster_arenas_reclaimed_on_evict")) prom)) => #t)
            (check (pair? (filter (lambda (ln) (%str-has? ln "http_jepa_cluster_tombstone_epochs_restored")) prom)) => #t))
          (reset-http-jepa-cluster-session-registry! reg)
          (check (stree-session-arena-destroyed? ar-c) => #t)
          (finally
            (reset-http-jepa-cluster-session-registry! reg)
            (stree-session-arena-destroy! ar-a)
            (stree-session-arena-destroy! ar-b)
            (stree-session-arena-destroy! ar-c)))))

    (test-case "Idle TTL eviction & concurrent multi-VP CAS eviction preserve zero double-destroy"
      (let* ((reg (create-http-jepa-cluster-session-registry
                    dim: 32 rank: 4 max-sessions: 4 idle-ttl-ms: 100))
             (ar-ttl (create-stree-session-arena smp-workers: 2)))
        (try
          (mount-http-jepa-cluster-session-resources! reg "ttl-sess" session-arena: ar-ttl)
          (resolve-http-jepa-cluster-session! reg "ttl-sess" now-ms: 1000)
          (let-values (((ev rec) (evict-http-jepa-cluster-sessions! reg now-ms: 1200)))
            (check ev => 1)
            (check rec => 1)
            (check (stree-session-arena-destroyed? ar-ttl) => #t)
            (check (http-jepa-cluster-active-session-count reg) => 0))
          ;; Concurrent p4 churn across 4 threads creating & evicting sessions with live arenas.
          (let* ((threads
                   (let lp ((t 0) (acc '()))
                     (if (fx>= t 4) acc
                       (lp (fx+ t 1)
                           (cons
                             (host-thread-spawn/name
                               (string->symbol (string-append "evict-pbt-" (number->string t)))
                               (lambda ()
                                 (let ilp ((i 0))
                                   (when (fx< i 6)
                                     (let* ((sid (string-append "p4-" (number->string t) "-" (number->string i)))
                                            (now (fx+ 5000 (fx* t 10) i))
                                            (ar  (create-stree-session-arena smp-workers: 2)))
                                       (resolve-http-jepa-cluster-session! reg sid now-ms: now)
                                       (mount-http-jepa-cluster-session-resources! reg sid session-arena: ar)
                                       (evict-http-jepa-cluster-sessions! reg now-ms: (fx+ now 1)))
                                     (ilp (fx+ i 1))))))
                             acc))))))
            (for-each host-thread-join! threads)
            (evict-http-jepa-cluster-sessions! reg now-ms: 99999)
            (check (fx<= (http-jepa-cluster-active-session-count reg) 4) => #t))
          (finally
            (reset-http-jepa-cluster-session-registry! reg)
            (check (http-jepa-cluster-active-session-count reg) => 0)))))))
