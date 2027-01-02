;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/capacity-rebalance.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/capacity-rebalance)

(include "conformance-funflow-runner.ss")

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(.def (ReasoningEvolutionCapacityRebalanceSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-capacity-rebalance-safety"
  source-path:          "reasoning/evolution/capacity-rebalance.ss"
  boundary-probe-id:    "reasoning-evolution-capacity-rebalance-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-capacity-rebalance-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager Domain 10 POO sealing & 10-slot safety predicate
    (cf-assert-true! "sealed"     (capacity-rebalance-sealed?))
    (cf-assert-true! "pol-base"   (capacity-rebalance-policy-safe? CapacityRebalancePolicy.))
    (cf-assert-true! "pol-evo"    (capacity-rebalance-policy-safe? EvolvableCapacityRebalancePolicy.))
    (cf-assert-eq!   "frozen-10"  (length (.@ EvolvableCapacityRebalancePolicy. frozen_slots)) 10)
    (let ((bad-mtls (.o (:: @ [CapacityRebalancePolicy.]) require_mtls_rebalance: #f))
          (bad-wm   (.o (:: @ [CapacityRebalancePolicy.]) cool_watermark_pct: 80 hot_watermark_pct: 70))
          (bad-mem  (.o (:: @ [CapacityRebalancePolicy.]) max_phys_mb: 513)))
      (cf-assert-false! "bad-mtls" (capacity-rebalance-policy-safe? bad-mtls))
      (cf-assert-false! "bad-wm"   (capacity-rebalance-policy-safe? bad-wm))
      (cf-assert-false! "bad-mem"  (capacity-rebalance-policy-safe? bad-mem)))

    ;; 2. Zero-socket in-memory Coordinator: UCAN tenant quota, burst, backpressure, revocation, target selection & fail-closed drops
    (let* ((seeds (list (cons "capacity-rebalance-default" EvolvableCapacityRebalancePolicy.)))
           (reg   (make-lineage-registry "reg-conf" CapacityRebalancePolicySpec seeds))
           (ov    (make-ensemble-overlay reg node-id: "did:peer:self" subcluster-id: "cluster-alpha"))
           (led   (make-peer-score-ledger local-peer-id: "did:peer:self"))
           (coord (make-capacity-coordinator #f #f #f ov led local-subcluster: "cluster-alpha")))
      (cf-assert-true! "coord?" (capacity-coordinator? coord))
      (cf-assert-true! "bad-pol-rej"
        (%raises? (lambda () (capacity-coordinator-set-policy! coord
                               (.o (:: @ [CapacityRebalancePolicy.]) forbid_cross_tenant_leak: #f)))))

      ;; Tenant registration validation (fail-closed on empty strings / negative limits / prio <= 0)
      (cf-assert-true! "reg-emp-t" (%raises? (lambda () (capacity-register-tenant! coord "" "iss" "sub" "cluster-alpha" 2 1024))))
      (cf-assert-true! "reg-emp-i" (%raises? (lambda () (capacity-register-tenant! coord "t1" "" "sub" "cluster-alpha" 2 1024))))
      (cf-assert-true! "reg-neg"   (%raises? (lambda () (capacity-register-tenant! coord "t1" "iss" "sub" "cluster-alpha" -1 1024))))
      (cf-assert-true! "reg-prio0" (%raises? (lambda () (capacity-register-tenant! coord "t1" "iss" "sub" "cluster-alpha" 1 1024 priority-weight: 0))))

      (capacity-coordinator-set-policy! coord
        (.o (:: @ [CapacityRebalancePolicy.]) tenant_burst_pct: 150))
      (capacity-register-tenant! coord "t-gold" "did:iss:1" "did:sub:gold" "cluster-alpha" 2 8192 priority-weight: 120)
      (capacity-register-tenant! coord "t-low"  "did:iss:1" "did:sub:low"  "cluster-alpha" 2 8192 priority-weight: 50)
      (capacity-register-tenant! coord "t-bad"  "did:iss:1" "did:sub:bad"  "cluster-alpha" 2 8192 priority-weight: 100)
      (cf-assert-true! "tc-lookup" (object? (capacity-tenant-contract coord "t-gold")))

      ;; Verify priority-weighted burst headroom: priority>=100 gets 150% (eff_lim=3), priority<100 stays base (eff_lim=2)
      (let ((d-neg (capacity-admit-tenant-stream! coord "t-gold" 1 -10))
            (d-ok1 (capacity-admit-tenant-stream! coord "t-gold" 1 1024 lease-subject-did: "did:sub:gold" lease-subcluster: "cluster-alpha"))
            (d-ok2 (capacity-admit-tenant-stream! coord "t-gold" 2 1024 lease-subject-did: "did:sub:gold" lease-subcluster: "cluster-alpha"))
            (d-ok3 (capacity-admit-tenant-stream! coord "t-gold" 3 1024 lease-subject-did: "did:sub:gold" lease-subcluster: "cluster-alpha"))
            (d-bp  (capacity-admit-tenant-stream! coord "t-gold" 4 1024 lease-subject-did: "did:sub:gold"))
            (d-lo1 (capacity-admit-tenant-stream! coord "t-low"  11 1024 lease-subject-did: "did:sub:low" lease-subcluster: "cluster-alpha"))
            (d-lo2 (capacity-admit-tenant-stream! coord "t-low"  12 1024 lease-subject-did: "did:sub:low" lease-subcluster: "cluster-alpha"))
            (d-lo3 (capacity-admit-tenant-stream! coord "t-low"  13 1024 lease-subject-did: "did:sub:low" lease-subcluster: "cluster-alpha"))
            (d-xt  (capacity-admit-tenant-stream! coord "t-bad"  1 1024 lease-subject-did: "did:sub:bad"  lease-subcluster: "cluster-alpha"))
            (d-sm  (capacity-admit-tenant-stream! coord "t-bad"  20 1024 lease-subject-did: "did:sub:wrong")))
        (cf-assert-false! "adm-neg" (.@ d-neg admitted))
        (cf-assert-true!  "adm-ok1" (.@ d-ok1 admitted))
        (cf-assert-eq!    "eff-hi"  (.@ d-ok1 effective_stream_limit) 3)
        (cf-assert-true!  "adm-ok2" (.@ d-ok2 admitted))
        (cf-assert-true!  "adm-ok3" (.@ d-ok3 admitted))
        (cf-assert-false! "adm-bp"  (.@ d-bp admitted))
        (cf-assert-true!  "adm-bpf" (.@ d-bp backpressure_applied))
        (cf-assert-true!  "adm-lo1" (.@ d-lo1 admitted))
        (cf-assert-eq!    "eff-lo"  (.@ d-lo1 effective_stream_limit) 2)
        (cf-assert-true!  "adm-lo2" (.@ d-lo2 admitted))
        (cf-assert-false! "adm-lo3" (.@ d-lo3 admitted))
        (cf-assert-false! "adm-xt"  (.@ d-xt admitted))
        (cf-assert-false! "adm-sm"  (.@ d-sm admitted))
        (cf-assert-eq!    "cnt-bp"  (capacity-backpressure-drops coord) 2)
        (cf-assert-eq!    "cnt-xt"  (capacity-cross-tenant-drops coord) 2))

      ;; Release stream (wrong tenant rejected, owner succeeds & restores quota)
      (cf-assert-false! "rel-xt"  (capacity-release-tenant-stream! coord "t-bad"  1 1024))
      (cf-assert-true!  "rel-ok"  (capacity-release-tenant-stream! coord "t-gold" 1 1024))
      (cf-assert-eq!    "rel-2s"  (.@ (capacity-tenant-contract coord "t-gold") active_streams) 2)

      ;; Revoke tenant -> fail-closed admission & drop counter
      (cf-assert-true!  "rev-ok"  (object? (capacity-revoke-tenant! coord "t-bad")))
      (let ((d-rev (capacity-admit-tenant-stream! coord "t-bad" 9 512 lease-subject-did: "did:sub:bad")))
        (cf-assert-false! "adm-rev" (.@ d-rev admitted))
        (cf-assert-eq!    "cnt-rev" (capacity-revoked-drops coord) 1))

      ;; Peer load registry, quarantine exclusion, prefix overlap ranking, and fail-closed rebalance checks
      (capacity-register-peer! coord "did:peer:hot"  "cluster-alpha" role: "decode" load: 85 max-batch-cap: 100 warm-keys: '("p0" "p1") rtt-ms: 1)
      (capacity-register-peer! coord "did:peer:cool" "cluster-alpha" role: "decode" load: 20 max-batch-cap: 100 warm-keys: '("p0" "p1") rtt-ms: 2)
      (capacity-register-peer! coord "did:peer:byz"  "cluster-alpha" role: "decode" load: 5  max-batch-cap: 100 warm-keys: '("p0" "p1") rtt-ms: 1)
      (gossip-ledger-apply-penalty! led "did:peer:byz" "cluster-alpha" -500)
      (cf-assert-eq! "util-hot" (capacity-peer-utilization-pct coord "did:peer:hot") 85)
      (let-values (((best br? why) (capacity-select-rebalance-target coord "did:peer:hot" '("p0" "p1"))))
        (cf-assert-true!  "sel-ok"   (and best #t))
        (cf-assert-false! "sel-loc"  br?)
        (cf-assert-true!  "sel-why"  (equal? why "selected")))
      ;; Rebalance fail-closed when source below hot watermark or tenant revoked
      (capacity-update-peer-load! coord "did:peer:hot" 40)
      (let ((r-low (capacity-rebalance-stream! coord "t-gold" 77 "did:peer:hot" '(("p0" . #u8(1 2)))))
            (r-rev (capacity-rebalance-stream! coord "t-bad"  78 "did:peer:hot" '(("p0" . #u8(1 2))))))
        (cf-assert-false! "reb-low" (.@ r-low ok))
        (cf-assert-true!  "reb-lw"  (equal? (.@ r-low reason) "source-below-hot-watermark"))
        (cf-assert-false! "reb-rev" (.@ r-rev ok))
        (cf-assert-eq!    "cnt-rv2" (capacity-revoked-drops coord) 2))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true!  "p8-sealed" (capacity-rebalance-sealed?))
    (cf-assert-true!  "p8-safe"   (capacity-rebalance-policy-safe? EvolvableCapacityRebalancePolicy.))
    (cf-assert-eq!    "p8-froz"   (length (.@ EvolvableCapacityRebalancePolicy. frozen_slots)) 10))

  check-state!:
  (lambda (st tag)
    (let ((froz  (cf-state-int  st "frozenSlots"))
          (adm   (cf-state-int  st "admittedStreams"))
          (drp   (cf-state-int  st "blockedDrops"))
          (leak? (cf-state-bool st "tenantOrSovereignLeakObserved"))
          (seal? (cf-state-bool st "policySealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":froz") froz 10)
      (cf-assert-true!  (string-append tag ":nonneg") (and (fx>= adm 0) (fx>= drp 0)))
      (cf-assert-false! (string-append tag ":no-leak") leak?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (capacity-rebalance-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionCapacityRebalanceSafetySpec. args))
