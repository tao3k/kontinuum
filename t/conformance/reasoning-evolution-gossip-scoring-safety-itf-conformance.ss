;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/gossip-scoring.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring)

(include "conformance-funflow-runner.ss")

(def %p8-shared-ledger
  (let ((lg (make-peer-score-ledger local-peer-id: "node-p8")))
    (gossip-ledger-apply-penalty! lg "peer-gray" "sub-a" 25)
    (gossip-ledger-apply-penalty! lg "peer-quar" "sub-a" 60)
    lg))

(.def (ReasoningEvolutionGossipScoringSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-gossip-scoring-safety"
  source-path:          "reasoning/evolution/gossip-scoring.ss"
  boundary-probe-id:    "reasoning-evolution-gossip-scoring-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-gossip-scoring-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eagerly sealed POO prototypes & canonical O(N) content-key invariance
    (cf-assert-true! "sealed" (gossip-scoring-sealed?))
    (let ((k1 (gossip-content-key "t1" "{\"b\":2,\"a\":[true,null,\"x\",1]}"))
          (k2 (gossip-content-key "t1" "{\"a\":[true,null,\"x\",1],\"b\":2}"))
          (k3 (gossip-content-key "t2" "{\"a\":[true,null,\"x\",1],\"b\":2}")))
      (cf-assert-true!  "ck-canon" (string=? k1 k2))
      (cf-assert-false! "ck-diff"  (string=? k1 k3))
      (cf-assert-true!  "ck-pref"  (and (>= (string-length k1) 38)
                                        (string=? (substring k1 0 6) "ih128:"))))

    ;; 2. Zero-silent parse fault accounting in canonicalize-json-str
    (reset-gossip-scoring-fault-count!)
    (cf-assert-eq! "fc-0" (gossip-scoring-fault-count) 0)
    (let ((km (gossip-content-key "t1" "{malformed-json")))
      (cf-assert-true! "ck-mal-ok" (> (string-length km) 10))
      (cf-assert-true! "fc-inc"    (>= (gossip-scoring-fault-count) 1)))
    (reset-gossip-scoring-fault-count!)
    (cf-assert-eq! "fc-rst" (gossip-scoring-fault-count) 0)

    ;; 3. Fail-closed sealed policy guard (tampered frozen slots MUST reject)
    (let ((bad-pol (.o (:: @ [PeerScoringPolicy.])
                       quarantine_blocks_stage_zero: #f)))
      (cf-assert-true! "bad-pol-err"
        (cf-rejects-error? (lambda () (make-peer-score-ledger scoring-policy: bad-pol)))))
    (let ((bad-parity (.o (:: @ [PeerScoringPolicy.])
                          require_parity_pct: 99)))
      (cf-assert-true! "bad-par-err"
        (cf-rejects-error? (lambda () (make-peer-score-ledger scoring-policy: bad-parity)))))

    ;; 4. Peer reputation state machine, monotone quarantine latch, and single-pass snapshot
    (let ((lg (make-peer-score-ledger local-peer-id: "node-alpha")))
      (cf-assert-true! "lg-pred"   (peer-score-ledger? lg))
      (cf-assert-true! "pol-ok"    (string=? (.@ (gossip-ledger-policy lg) policy_name) "gossip-peer-scoring-base"))
      (cf-assert-true! "set-pol"   (string=? (.@ (gossip-ledger-set-policy! lg EvolvablePeerScoringPolicy.) policy_name) "gossip-peer-scoring-base"))
      (cf-assert-true! "adm-new"   (gossip-peer-admitted? lg "peer-1"))
      (let ((e1 (gossip-ledger-apply-penalty! lg "peer-1" "sub-a" 10)))
        (cf-assert-true! "e1-healthy" (string=? (.@ e1 state) "healthy"))
        (cf-assert-eq!   "e1-score"   (.@ e1 score) -10)
        (cf-assert-true! "adm-e1"     (gossip-peer-admitted? lg "peer-1")))
      (let ((e2 (gossip-ledger-apply-penalty! lg "peer-1" "sub-a" 15)))
        (cf-assert-true! "e2-gray"    (string=? (.@ e2 state) "graylisted"))
        (cf-assert-eq!   "e2-score"   (.@ e2 score) -25)
        (cf-assert-true! "adm-e2"     (gossip-peer-admitted? lg "peer-1")))
      (let ((e3 (gossip-ledger-apply-penalty! lg "peer-1" "sub-a" 30)))
        (cf-assert-true! "e3-quar"    (string=? (.@ e3 state) "quarantined"))
        (cf-assert-eq!   "e3-score"   (.@ e3 score) -55)
        (cf-assert-false! "adm-e3"    (gossip-peer-admitted? lg "peer-1")))
      (let ((got (gossip-ledger-peer-entry lg "peer-1")))
        (cf-assert-true! "got-quar"   (string=? (.@ got state) "quarantined")))
      (gossip-ledger-apply-penalty! lg "peer-ok" "sub-a" 5)
      (gossip-ledger-apply-penalty! lg "peer-gr" "sub-a" 25)
      (let ((snap (gossip-ledger-snapshot lg)))
        (cf-assert-eq! "snap-tr" (.@ snap tracked_peers) 3)
        (cf-assert-eq! "snap-ok" (.@ snap healthy_peers) 1)
        (cf-assert-eq! "snap-gr" (.@ snap graylisted_peers) 1)
        (cf-assert-eq! "snap-qu" (.@ snap quarantined_peers) 1)
        (cf-assert-eq! "snap-pr" (.@ snap prune_actions_total) 3)))

    ;; 5. O(N+M) IHave / IWant / Delta anti-entropy + Stage -1 quarantine drop over live overlay
    (let* ((reg  (make-lineage-registry "w65-reg" PeerScoringPolicySpec
                   (list (cons "default" EvolvablePeerScoringPolicy.))
                   manifest-path: "/tmp/w65-gossip-reg.json"))
           (ov-a (make-ensemble-overlay reg node-id: "node-a" subcluster-id: "sub-1"))
           (ih-a (gossip-build-ihave-summary ov-a))
           (ks-a (.@ ih-a ihave_keys))
           (iw-1 (gossip-compute-iwant ov-a (append ks-a (list "ih128:aaa" "ih128:bbb"))))
           (del  (gossip-export-iwant-delta ov-a (list (car ks-a))))
           (lg2  (make-peer-score-ledger local-peer-id: "node-a")))
      (cf-assert-true! "ih-src"   (string=? (.@ ih-a source_peer_id) "node-a"))
      (cf-assert-eq!   "ih-cnt"   (.@ ih-a key_count) 1)
      (cf-assert-eq!   "iw-miss"  (.@ iw-1 missing_count) 2)
      (cf-assert-eq!   "iw-sync"  (.@ iw-1 already_synced_count) 1)
      (cf-assert-eq!   "del-len"  (length (.@ del envelopes)) 1)
      ;; Quarantine peer-evil and verify Stage -1 0-byte drop without touching oracle!
      (gossip-ledger-apply-penalty! lg2 "peer-evil" "sub-1" 60)
      (let ((rep (gossip-receive-scored! ov-a lg2 "{bad-json-from-evil" "sub-1"
                   (lambda (_c) (error "oracle must not execute on quarantined peer"))
                   source-peer-id: "peer-evil")))
        (cf-assert-true!  "s-1-drop" (.@ rep quarantined_drop))
        (cf-assert-false! "s-1-adm"  (.@ rep admitted))
        (cf-assert-eq!    "s-1-rb"   (.@ rep srfi_rollback_bytes) 0)
        (cf-assert-true!  "s-1-stg"  (string=? (.@ rep stage_reached) "stage-minus-one-quarantine"))))

    ;; 6. Domain 6 scoring policy evolution admits valid champions with min_smuggle_penalty >= 50
    (let-values (((champ _rep trials)
                  (gossip-run-scoring-policy-evolution!
                    snapshot-path: "/tmp/w65-gossip-policy-evo.json")))
      (cf-assert-true! "evo-champ"  (object? champ))
      (cf-assert-true! "evo-trials" (pair? trials))
      (cf-assert-true! "evo-admit"
        (let lp ((xs trials))
          (and (pair? xs)
               (or (eq? (.@ (car xs) admitted) #t)
                   (lp (cdr xs))))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true!  "p8-sealed" (gossip-scoring-sealed?))
    (cf-assert-false! "p8-quar"   (gossip-peer-admitted? %p8-shared-ledger "peer-quar"))
    (cf-assert-true!  "p8-gray"   (gossip-peer-admitted? %p8-shared-ledger "peer-gray"))
    (let ((k1 (gossip-content-key "t" (string-append "{\"x\":" (number->string (fx+ wid iter)) ",\"a\":1}")))
          (k2 (gossip-content-key "t" (string-append "{\"a\":1,\"x\":" (number->string (fx+ wid iter)) "}"))))
      (cf-assert-true! "p8-ck" (string=? k1 k2))))

  check-state!:
  (lambda (st tag)
    (let ((cap   (cf-state-int  st "maxPeerScoreCap"))
          (bad?  (cf-state-bool st "quarantineEscapeOrSilentParseObserved"))
          (seal? (cf-state-bool st "gossipScoringSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cap") cap 100)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (gossip-scoring-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionGossipScoringSafetySpec. args))
