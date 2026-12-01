;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil Actor Distributed & Concurrent Protocol Core
;;; (`server/actor-protocol/engine-actor.ss`, `REQ-PHASE15-GERBIL-ACTOR-GAMBIT-SMP`):
;;;   - Exposes `proto:/tao3k/kontinuum/engine/v1` via `:std/actor` (`LocalActor`
;;;     zero-hop `DirectReplyPeer` / remote `:std/ensemble` `Handle`).
;;;   - Drives structured multi-branch continuation-tree fan-out natively over
;;;     `with-actor-context` (SRFI-226 continuation marks), `with-actor-nursery`,
;;;     `nursery-spawn-actor/name` (zero orphan actors), lock-free `:std/sync/completion`,
;;;     and SRFI-230 atomic CAS pruning.

(import :std/actor
        :std/control
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :kontinuum-substrate/ffi
        "../http-gateway/serve-types.ss"
        "../http-gateway/scheduler-loop.ss")

(export proto:/kontinuum-engine
        start-engine-actor!
        engine-actor-call
        engine-actor-call-async
        actor-fanout-branches!)

(def proto:/kontinuum-engine "/tao3k/kontinuum/engine/v1")

;;; Start the supervised native Gerbil `LocalActor` service for Kontinuum.
;;; Accepts zero-hop local `actor-call` / `actor-call-async` AND remote
;;; `:std/ensemble` actor envelopes without any JSON/HTTP serialization hop.
(def (start-engine-actor! (st : server-state))
  => Peer
  (using (s st :- server-state)
    (let* ((th (spawn/name 'kontinuum-engine-actor
                 (lambda ()
                   (let serve ()
                     (<- protocol: proto:/kontinuum-engine
                         (['health]
                          (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                          (--> `((status . "ok")
                                 (engine . "kontinuum")
                                 (protocol . ,proto:/kontinuum-engine)
                                 (backend . ,(c-kont-exec-backend-name s.ectx))
                                 (linear-mode . ,s.linear-mode)
                                 (linear-provider . ,s.linear-provider)
                                 (batch-invariant-0ulp . ,s.linear-0ulp?)))
                          (serve))
                         (['stats]
                          (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                          (--> `((actor-rpc-calls . ,(atomic-fxbox-ref s.actor-rpc-calls (memory-order acquire)))
                                 (actor-tree-runs . ,(atomic-fxbox-ref s.actor-tree-runs (memory-order acquire)))
                                 (actor-branch-spawns . ,(atomic-fxbox-ref s.actor-branch-spawns (memory-order acquire)))
                                 (io-wake-events . ,(atomic-fxbox-ref s.io-wake-events (memory-order acquire)))
                                 (completion-fastpath-hits . ,(atomic-fxbox-ref s.completion-fastpath-hits (memory-order acquire)))
                                 (zero-sleep-reclaims . ,(atomic-fxbox-ref s.zero-sleep-reclaims (memory-order acquire)))
                                 (live-cow-slabs . ,(c-kont-arena-live-blocks s.arena))))
                          (serve))
                         (['generate req-id prompt-str max-toks ban-substr session-id tool-ttl-ms timeout-ms contract parent-sid scfg]
                          (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                          (let ((in-reply @envelope))
                            (spawn/name (list 'kont-gen-actor req-id)
                              (lambda ()
                                (with-actor-context `((req-id . ,req-id)
                                                      (session-id . ,session-id)
                                                      (linear-mode . ,s.linear-mode))
                                  (lambda ()
                                    (let ((info (submit-req-and-await!
                                                  s req-id prompt-str max-toks ban-substr
                                                  session-id tool-ttl-ms timeout-ms contract
                                                  parent-sid scfg)))
                                      (send-reply! info in-reply)))))))
                          (serve))
                         (['release-sessions sids]
                          (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                          (let ((in-reply @envelope))
                            (spawn/name 'kont-reclaim-actor
                              (lambda ()
                                (release-sessions-and-await! s sids)
                                (send-reply! (length sids) in-reply))))
                          (serve))
                         ('stop
                          (--> 'stopped)))))))
           (peer (LocalActor th)))
      (set! s.engine-actor peer)
      peer)))

(def (engine-actor-call (peer : Peer) msg timeout: (timeo : :real := 30.0))
  (actor-call peer msg proto:/kontinuum-engine timeout: timeo))

(def (engine-actor-call-async (peer : Peer) msg timeout: (timeo : :real := 30.0))
  => Completion
  (actor-call-async peer msg proto:/kontinuum-engine timeout: timeo))

;;; Native `:std/actor` structured branch fan-out with SRFI-226 `with-actor-context`
;;; propagation and `with-actor-nursery` zero-orphan supervision.
;;; Preserves exact input order without allocating intermediate mutexes or condvars.
(def (actor-fanout-branches! (st : server-state)
                             (actor-ctx : :list)
                             (items : :list)
                             (branch-fn : :procedure))
  => :list
  (let ((n (length items)))
    (if (fx= n 0)
      '()
      (using (s st :- server-state)
        (let ((results (make-vector n #f)))
          (atomic-fxbox-fetch-add! s.actor-tree-runs 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! s.actor-branch-spawns n (memory-order relaxed))
          (with-actor-context (cons (cons 'linear-mode s.linear-mode) actor-ctx)
            (lambda ()
              (with-actor-nursery
                (lambda (an)
                  (let lp ((xs items) (i 0))
                    (when (pair? xs)
                      (let ((item (car xs))
                            (idx i))
                        (nursery-spawn-actor/name an (list 'kont-branch idx)
                          (lambda ()
                            (vector-set! results idx (branch-fn item)))))
                      (lp (cdr xs) (fx+ i 1))))))))
          (vector->list results))))))
