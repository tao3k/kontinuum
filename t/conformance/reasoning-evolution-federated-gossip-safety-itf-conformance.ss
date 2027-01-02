;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/federated-strategy-gossip.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix .call object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip)

(include "conformance-funflow-runner.ss")

(.def (ReasoningEvolutionFederatedGossipSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-federated-gossip-safety"
  source-path:          "reasoning/evolution/federated-strategy-gossip.ss"
  boundary-probe-id:    "reasoning-evolution-federated-gossip-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-federated-gossip-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & contract slots + freshness gate
    (cf-assert-true!  "sealed"       (federated-strategy-gossip-sealed?))
    (cf-assert-true!  "facade"       (object? FederatedStrategyGossipContract.))
    (cf-assert-eq!    "inbox-cap"    (.@ FederatedStrategyGossipContract. max-inbox-pending) 1024)
    (cf-assert-eq!    "neg-cap"      (.@ FederatedStrategyGossipContract. max-neg-evidence-queue) 512)
    (cf-assert-true!  "o1-len"       (.@ FederatedStrategyGossipContract. o1-pending-len?))
    (cf-assert-true!  "fresh-eq"     (federated-proposal-fresh? 10 10 5))
    (cf-assert-true!  "fresh-edge"   (federated-proposal-fresh? 15 10 5))
    (cf-assert-false! "fresh-stale"  (federated-proposal-fresh? 16 10 5))
    (cf-assert-false! "fresh-future" (federated-proposal-fresh? 9 10 5))
    (cf-assert-false! "fresh-negms"  (federated-proposal-fresh? 10 10 -1))

    ;; 2. Order-independent FNV-64 sealing, wire round-trip & tamper rejection
    (let* ((lw1 '((kv-lane . 60) (attn-lane . 40)))
           (lw2 '((attn-lane . 40) (kv-lane . 60)))
           (d1  (compute-proposal-fnv64 "peer-a" 10 'strat-alpha lw1 3 4096 1200 #t 130 4 "reg-a" "reg-b"))
           (d2  (compute-proposal-fnv64 "peer-a" 10 'strat-alpha lw2 3 4096 1200 #t 130 4 "reg-a" "reg-b"))
           (st  (.mix (.o name: 'strat-alpha
                          lane-weights: lw1
                          cooldown-epochs: 3
                          host-reserve-bytes: 4096
                          ulp0-clean?: #t)
                      OverclockStrategyCandidate.))
           (p1  (seal-federated-strategy-proposal "peer-a" 10 st 1200 130 4 "reg-a" "reg-b"))
           (wh  (proposal->wire-hash p1))
           (p1w (wire-hash->proposal wh)))
      (cf-assert-eq!    "fnv-order-indep" d1 d2)
      (cf-assert-true!  "seal-verifies"   (verify-federated-strategy-proposal? p1))
      (cf-assert-true!  "wire-roundtrip"  (and (federated-strategy-proposal? p1w)
                                               (verify-federated-strategy-proposal? p1w)))
      ;; Canonical ascending lexicographical lane order (`attn-lane` before `kv-lane`)
      (cf-assert-eq!    "wire-lane-asc"   (caar (federated-strategy-proposal-lane-weights p1w)) 'attn-lane)
      ;; Malformed wire hash fails closed
      (cf-assert-false! "wire-nonhash"    (wire-hash->proposal "bad"))
      (hash-put! wh "cooldown_epochs" 0)
      (cf-assert-false! "wire-bad-cd"     (wire-hash->proposal wh))

      ;; 3. Fail-closed inbox: self-echo reject, tamper quarantine, stale/future reject, host envelope reject, O(1) pending-len
      (let* ((inb (new-federated-strategy-inbox "local-node" 5))
             (echo-p (seal-federated-strategy-proposal "local-node" 10 st 1200 130 4 "reg-a" "reg-b"))
             (tamper-p (make-federated-strategy-proposal
                         "peer-bad" 10 'strat-evil lw1 3 4096 1200 #t (+ d1 7) 130 4 "reg-a" 1 "reg-b"))
             (stale-p (seal-federated-strategy-proposal "peer-b" 2 st 1100 125 3 "reg-a" "reg-b"))
             (fut-p   (seal-federated-strategy-proposal "peer-c" 20 st 1100 125 3 "reg-a" "reg-b"))
             (low-res-st (.mix (.o name: 'strat-lowres lane-weights: lw1 cooldown-epochs: 3 host-reserve-bytes: 512 ulp0-clean?: #t)
                               OverclockStrategyCandidate.))
             (low-res-p (seal-federated-strategy-proposal "peer-d" 10 low-res-st 1100 125 3 "reg-a" "reg-b"))
             (p2 (seal-federated-strategy-proposal "peer-b" 11 st 1400 140 6 "reg-a" "reg-b")))
        (cf-assert-false! "reject-self-echo" (inbox-ingest-proposal! inb echo-p))
        (cf-assert-false! "reject-tamper"    (inbox-ingest-proposal! inb tamper-p))
        ;; Quarantined strategy stays rejected even if later cleanly sealed
        (let ((evil-clean (make-federated-strategy-proposal
                            "peer-e" 10 'strat-evil lw1 3 4096 1200 #t
                            (compute-proposal-fnv64 "peer-e" 10 'strat-evil lw1 3 4096 1200 #t 130 4 "reg-a" "reg-b")
                            130 4 "reg-a" 1 "reg-b")))
          (cf-assert-false! "reject-quarantined" (inbox-ingest-proposal! inb evil-clean)))
        (cf-assert-true! "ingest-p1"     (inbox-ingest-proposal! inb p1))
        (cf-assert-true! "ingest-p2"     (inbox-ingest-proposal! inb p2))
        (cf-assert-true! "ingest-stale"  (inbox-ingest-proposal! inb stale-p))
        (cf-assert-true! "ingest-future" (inbox-ingest-proposal! inb fut-p))
        (cf-assert-true! "ingest-lowres" (inbox-ingest-proposal! inb low-res-p))
        (let ((st-before (inbox-stats inb)))
          (cf-assert-eq! "pending-5" (hash-get st-before "pending_count") 5))
        (let ((admitted (inbox-drain-admissible! inb 12 2048 2)))
          (cf-assert-eq! "admitted-2" (length admitted) 2)
          (let ((st-after (inbox-stats inb)))
            (cf-assert-eq! "pending-0"      (hash-get st-after "pending_count") 0)
            (cf-assert-eq! "stats-admitted" (hash-get st-after "admitted") 2)
            (cf-assert-eq! "stats-stale"    (hash-get st-after "rejected_stale") 2))
          ;; Multi-peer content-addressed consensus pooling
          (let ((pooled (pool-admissible-proposals admitted 16 50)))
            (cf-assert-eq!   "pooled-1"     (length pooled) 1)
            (cf-assert-eq!   "pooled-peers" (federated-strategy-proposal-corroborating-peers (car pooled)) 2)
            (cf-assert-true! "pooled-valid" (verify-federated-strategy-proposal? (car pooled)))
            (cf-assert-true! "pooled-next"  (string=? (federated-strategy-proposal-predicted-next-regime (car pooled)) "reg-b"))))))

    ;; 4. Explicit quarantine helper & Anti-Entropy round-robin gossip stage firing
    (let ((inb2 (new-federated-strategy-inbox "node-q" 3)))
      (inbox-quarantine-strategy! inb2 'bad-strat)
      (cf-assert-eq! "q-cnt-1" (hash-get (inbox-stats inb2) "quarantine_count") 1))
    (let* ((st-ae (.mix (.o name: 'strat-ae
                            lane-weights: '((attn-lane . 40) (kv-lane . 60))
                            cooldown-epochs: 2
                            host-reserve-bytes: 4096
                            ulp0-clean?: #t)
                        OverclockStrategyCandidate.))
           (ctrl  (new-self-evolution-controller st-ae))
           (rmem  (.o .list-champions: (lambda () (list (list "reg-a" st-ae 130 4)))))
           (sent  '())
           (stage (make-federated-gossip-stage
                    ctrl "local-node"
                    (lambda (p) (set! sent (cons p sent)))
                    (lambda () 12) 1 'test-ae-gossip #f #f rmem 2)))
      (.call stage .on-fire! #f)
      (let ((snap (.call stage .snapshot)))
        (cf-assert-eq! "ae-pub-1"  (hash-get snap "anti_entropy_published") 1)
        (cf-assert-eq! "ae-sent-1" (length sent) 1))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (federated-strategy-gossip-sealed?))
    (let ((ep (fx+ 10 (fxmodulo (fx+ wid iter) 4))))
      (cf-assert-true!  "p8-fresh" (federated-proposal-fresh? 15 ep 5))
      (cf-assert-false! "p8-fut"   (federated-proposal-fresh? 9 ep 5))))

  check-state!:
  (lambda (st tag)
    (let ((cap   (cf-state-int  st "inboxCap"))
          (adm   (cf-state-int  st "admittedCount"))
          (peers (cf-state-int  st "pooledPeers"))
          (tamp? (cf-state-bool st "tamperAdmitObserved"))
          (stl?  (cf-state-bool st "staleAdmitObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cap") cap 1024)
      (cf-assert-true!  (string-append tag ":adm") (and (fx>= adm 0) (fx<= adm 1024)))
      (cf-assert-true!  (string-append tag ":peers") (fx>= peers 0))
      (cf-assert-false! (string-append tag ":no-tamp") tamp?)
      (cf-assert-false! (string-append tag ":no-stale") stl?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (federated-strategy-gossip-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionFederatedGossipSafetySpec. args))
