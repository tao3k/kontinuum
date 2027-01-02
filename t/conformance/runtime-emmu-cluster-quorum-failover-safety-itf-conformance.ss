;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/cluster-quorum-failover.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEmmuClusterQuorumFailoverSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-cluster-quorum-failover-safety"
  source-path:          "runtime/emmu-kv/cluster-quorum-failover.ss"
  boundary-probe-id:    "runtime-emmu-cluster-quorum-failover-safety:bounds"
  concurrency-probe-id: "runtime-emmu-cluster-quorum-failover-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & contract slots + caps
    (cf-assert-true!  "sealed"      (cluster-quorum-failover-sealed?))
    (cf-assert-true!  "facade"      (object? ClusterQuorumFailoverContract.))
    (cf-assert-eq!    "caps-31"     (cluster-quorum-failover-caps) 31)
    (cf-assert-true!  "has-cqf"     (emmu-has-cluster-quorum-failover?))
    (cf-assert-eq!    "max-nodes"   (.@ ClusterQuorumFailoverContract. max-cluster-nodes) 64)
    (cf-assert-true!  "zero-ffi"    (.@ ClusterQuorumFailoverContract. zero-ffi?))
    (cf-assert-true!  "act-prep"    (cluster-quorum-tx-action-known? 'prepare))
    (cf-assert-true!  "act-comm"    (cluster-quorum-tx-action-known? 'commit))
    (cf-assert-true!  "act-abrt"    (cluster-quorum-tx-action-known? 'abort))
    (cf-assert-false! "act-bad"     (cluster-quorum-tx-action-known? 'bogus))
    (cf-assert-eq!    "hash-empty"  (cluster-quorum-hash-id "") 0)
    (cf-assert-true!  "hash-pos"    (> (cluster-quorum-hash-id "node-alpha") 0))
    (cf-assert-eq!    "hash-sym"    (cluster-quorum-hash-id 'node-alpha) (cluster-quorum-hash-id "node-alpha"))

    ;; 2. Pure lease arbitration boundaries (tenant 0, bad cluster size, split-brain, stale term, no quorum, grant)
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 0 3 2 0 #f 0 1 11 5000)))
      (cf-assert-false! "lp-td0" ok) (cf-assert-eq! "lp-td0-st" st 403) (cf-assert-eq! "lp-td0-r" rsn 'tenant-zero))
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 1 65 33 0 #f 0 1 11 5000)))
      (cf-assert-false! "lp-cs65" ok) (cf-assert-eq! "lp-cs65-st" st 400))
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 1 3 2 2 #f 0 1 11 5000)))
      (cf-assert-false! "lp-vsum" ok) (cf-assert-eq! "lp-vsum-st" st 400))
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 1 3 2 0 #t 0 2 11 5000)))
      (cf-assert-false! "lp-sb" ok) (cf-assert-eq! "lp-sb-st" st 409) (cf-assert-eq! "lp-sb-r" rsn 'split-brain-conflict))
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 1 3 2 0 #f 3 3 11 5000)))
      (cf-assert-false! "lp-stale" ok) (cf-assert-eq! "lp-stale-st" st 409) (cf-assert-eq! "lp-stale-r" rsn 'term-stale))
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 1 3 1 0 #f 0 1 11 5000)))
      (cf-assert-false! "lp-noq" ok) (cf-assert-eq! "lp-noq-st" st 503) (cf-assert-eq! "lp-noq-qn" qn 2))
    (let-values (((ok st ls rsn qn) (cluster-quorum-evaluate-lease-pure 1 3 2 0 #f 0 1 11 5000)))
      (cf-assert-true! "lp-ok" ok) (cf-assert-eq! "lp-ok-st" st 200) (cf-assert-eq! "lp-ok-ls" ls 'granted) (cf-assert-eq! "lp-ok-qn" qn 2))

    ;; 3. Coordinator lease acquisition, cross-tenant isolation, circuit breaker FSM & single-frame SHA-256 2PC
    (let* ((coord (make-cluster-quorum-failover-coordinator "node-a" cluster-size: 3 lease-ttl-ms: 5000 failure-threshold: 2 cooldown-ms: 1000)))
      (cf-assert-false! "not-closed" (cluster-quorum-closed? coord))
      ;; Empty session-id rejected fail-closed
      (let-values (((ok st _ls rsn _rec _qn) (cluster-quorum-acquire-lease! coord "" 7 "node-b" 2 1 now-ms: 1000)))
        (cf-assert-false! "empty-sid" ok) (cf-assert-eq! "empty-sid-st" st 400) (cf-assert-eq! "empty-sid-r" rsn 'invalid-arg))
      ;; Grant valid lease for tenant 7
      (let-values (((ok st ls rsn rec qn) (cluster-quorum-acquire-lease! coord "sess-1" 7 "node-b" 2 1 now-ms: 1000)))
        (cf-assert-true! "grant-ok" ok)
        (cf-assert-eq!   "grant-st" st 200)
        (cf-assert-eq!   "grant-qn" qn 2)
        (cf-assert-true! "grant-rec" (QuorumLeaseRecord? rec))
        (cf-assert-eq!   "grant-exp" (QuorumLeaseRecord-expires-at-ms rec) 6000))
      ;; Cross-tenant hijack rejected 403
      (let-values (((ok st ls rsn _rec _qn) (cluster-quorum-acquire-lease! coord "sess-1" 9 "node-c" 3 2 now-ms: 1100)))
        (cf-assert-false! "xten-rej" ok) (cf-assert-eq! "xten-st" st 403) (cf-assert-eq! "xten-r" rsn 'tenant-mismatch))

      ;; Circuit breaker: closed -> 1 failure -> 2nd failure trips open -> cooldown -> half-open -> busy -> success closes
      (cf-assert-true! "peer-init-ok" (cluster-quorum-peer-allowed? coord "peer-1" now-ms: 1000))
      (let-values (((ok st nst _r _cb) (cluster-quorum-step-circuit! coord "peer-1" 'failure now-ms: 1000)))
        (cf-assert-true! "cb-f1" ok) (cf-assert-eq! "cb-f1-st" nst 'closed))
      (let-values (((ok st nst _r _cb) (cluster-quorum-step-circuit! coord "peer-1" 'failure now-ms: 1050)))
        (cf-assert-false! "cb-f2-trip" ok) (cf-assert-eq! "cb-f2-st" st 503) (cf-assert-eq! "cb-f2-nst" nst 'open))
      (cf-assert-false! "cb-blocked" (cluster-quorum-peer-allowed? coord "peer-1" now-ms: 1500))
      (cf-assert-true!  "cb-after-cd" (cluster-quorum-peer-allowed? coord "peer-1" now-ms: 2100))
      (let-values (((ok st nst _r _cb) (cluster-quorum-step-circuit! coord "peer-1" 'probe-tick now-ms: 2100)))
        (cf-assert-true! "cb-ho" ok) (cf-assert-eq! "cb-ho-nst" nst 'half-open))
      (let-values (((ok st nst rsn _cb) (cluster-quorum-step-circuit! coord "peer-1" 'probe-tick now-ms: 2110)))
        (cf-assert-false! "cb-ho-busy" ok) (cf-assert-eq! "cb-ho-busy-r" rsn 'half-open-busy))
      (let-values (((ok st nst _r _cb) (cluster-quorum-step-circuit! coord "peer-1" 'success now-ms: 2150)))
        (cf-assert-true! "cb-recov" ok) (cf-assert-eq! "cb-recov-nst" nst 'closed))

      ;; 2PC Handoff with single-frame SHA-256 seal + idempotent replay + bad seal + identity hijack + empty tx-id
      (let* ((s-prep (cluster-quorum-compute-tx-seal 7 "sess-1" "node-a" "node-b" 1 111 222 'prepare))
             (s-comm (cluster-quorum-compute-tx-seal 7 "sess-1" "node-a" "node-b" 1 111 222 'commit))
             (s-abrt (cluster-quorum-compute-tx-seal 7 "sess-1" "node-a" "node-b" 1 333 444 'abort)))
        (cf-assert-eq!   "seal-len" (string-length s-prep) 64)
        (cf-assert-true! "seal-ok"  (cluster-quorum-verify-tx-seal 7 "sess-1" "node-a" "node-b" 1 111 222 'prepare s-prep))
        (cf-assert-false! "seal-bad" (cluster-quorum-verify-tx-seal 7 "sess-1" "node-a" "node-b" 1 111 223 'prepare s-prep))
        ;; Empty tx-id fail closed
        (let-values (((ok st _ph _id rsn _rec) (cluster-quorum-step-tx! coord "" "sess-1" 7 "node-a" "node-b" 'prepare 1 111 222 s-prep now-ms: 1200)))
          (cf-assert-false! "tx-empty" ok) (cf-assert-eq! "tx-empty-st" st 400))
        ;; Bad seal -> 422
        (let-values (((ok st _ph _id rsn _rec) (cluster-quorum-step-tx! coord "tx-1" "sess-1" 7 "node-a" "node-b" 'prepare 1 111 222 "bad" now-ms: 1200)))
          (cf-assert-false! "tx-badseal" ok) (cf-assert-eq! "tx-badseal-st" st 422) (cf-assert-eq! "tx-badseal-r" rsn 'seal-mismatch))
        ;; Prepare -> idempotent prepare -> commit -> idempotent commit -> abort rejected -> hijack rejected
        (let-values (((ok st ph id? rsn rec) (cluster-quorum-step-tx! coord "tx-1" "sess-1" 7 "node-a" "node-b" 'prepare 1 111 222 s-prep now-ms: 1200)))
          (cf-assert-true! "tx-prep" ok) (cf-assert-eq! "tx-prep-ph" ph 'prepared) (cf-assert-false! "tx-prep-id" id?) (cf-assert-true! "tx-rec" (HandoffTxRecord? rec)))
        (let-values (((ok st ph id? rsn _rec) (cluster-quorum-step-tx! coord "tx-1" "sess-1" 7 "node-a" "node-b" 'prepare 1 111 222 s-prep now-ms: 1210)))
          (cf-assert-true! "tx-prep-rep" ok) (cf-assert-true! "tx-prep-rep-id" id?))
        (let-values (((ok st ph id? rsn _rec) (cluster-quorum-step-tx! coord "tx-1" "sess-1" 7 "node-a" "node-b" 'commit 1 111 222 s-comm now-ms: 1220)))
          (cf-assert-true! "tx-comm" ok) (cf-assert-eq! "tx-comm-ph" ph 'committed) (cf-assert-false! "tx-comm-id" id?))
        (let-values (((ok st ph id? rsn _rec) (cluster-quorum-step-tx! coord "tx-1" "sess-1" 7 "node-a" "node-b" 'commit 1 111 222 s-comm now-ms: 1230)))
          (cf-assert-true! "tx-comm-rep" ok) (cf-assert-true! "tx-comm-rep-id" id?))
        (let-values (((ok st _ph _id rsn _rec) (cluster-quorum-step-tx! coord "tx-1" "sess-1" 9 "node-a" "node-b" 'commit 1 111 222 s-comm now-ms: 1240)))
          (cf-assert-false! "tx-hijack" ok) (cf-assert-eq! "tx-hijack-st" st 403) (cf-assert-eq! "tx-hijack-r" rsn 'tx-identity-mismatch))
        ;; Abort tx-2 from idle -> terminal aborted
        (let-values (((ok st ph id? _rsn _rec) (cluster-quorum-step-tx! coord "tx-2" "sess-1" 7 "node-a" "node-b" 'abort 1 333 444 s-abrt now-ms: 1250)))
          (cf-assert-true! "tx-abrt" ok) (cf-assert-eq! "tx-abrt-ph" ph 'aborted))
        ;; Telemetry check
        (let ((tel (cluster-quorum-telemetry coord)))
          (cf-assert-eq! "tel-leases" (cdr (assq 'leases-granted tel)) 1)
          (cf-assert-eq! "tel-trips"  (cdr (assq 'circuit-trips tel)) 1)
          (cf-assert-eq! "tel-recov"  (cdr (assq 'circuit-recoveries tel)) 1)
          (cf-assert-eq! "tel-comm"   (cdr (assq 'tx-commits tel)) 1)
          (cf-assert-eq! "tel-replays" (cdr (assq 'tx-idempotent-replays tel)) 2)))

      ;; Quiescent close fence: exact-once close! AND peer-allowed? now fails closed (#f)!
      (cf-assert-true!  "close-once"   (cluster-quorum-close! coord))
      (cf-assert-false! "close-twice"  (cluster-quorum-close! coord))
      (cf-assert-true!  "is-closed"    (cluster-quorum-closed? coord))
      (cf-assert-false! "closed-peer"  (cluster-quorum-peer-allowed? coord "peer-1" now-ms: 9000))
      (let-values (((ok st _ls rsn _rec _qn) (cluster-quorum-acquire-lease! coord "sess-2" 7 "node-b" 2 1 now-ms: 9000)))
        (cf-assert-false! "closed-lease" ok) (cf-assert-eq! "closed-lease-r" rsn 'coordinator-closed))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (cluster-quorum-failover-sealed?))
    (cf-assert-eq!   "p8-caps"   (cluster-quorum-failover-caps) 31)
    (let-values (((ok st ls _r qn) (cluster-quorum-evaluate-lease-pure (fx+ 1 wid) 5 3 0 #f iter (fx+ iter 1) 77 5000)))
      (cf-assert-true! "p8-lp-ok" ok)
      (cf-assert-eq!   "p8-lp-st" st 200)
      (cf-assert-eq!   "p8-lp-ls" ls 'granted)
      (cf-assert-eq!   "p8-lp-qn" qn 3)))

  check-state!:
  (lambda (st tag)
    (let ((caps   (cf-state-int  st "quorumCaps"))
          (nodes  (cf-state-int  st "maxNodes"))
          (term   (cf-state-int  st "activeTerm"))
          (phase  (cf-state-int  st "txPhase"))
          (sb?    (cf-state-bool st "splitBrainObserved"))
          (cb?    (cf-state-bool st "closedBypassObserved"))
          (seal?  (cf-state-bool st "contractSealed"))
          (uns?   (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":caps") caps 31)
      (cf-assert-eq!    (string-append tag ":nodes") nodes 64)
      (cf-assert-true!  (string-append tag ":term") (fx>= term 0))
      (cf-assert-true!  (string-append tag ":phase") (and (fx>= phase 0) (fx<= phase 2)))
      (cf-assert-false! (string-append tag ":no-sb") sb?)
      (cf-assert-false! (string-append tag ":no-cb") cb?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (cluster-quorum-failover-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuClusterQuorumFailoverSafetySpec. args))
