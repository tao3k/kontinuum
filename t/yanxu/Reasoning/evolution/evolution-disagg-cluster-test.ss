;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Host mTLS 1.3 + Parallel Data-Lane Bit-31 Raw Binary State Slab
;;; & Disaggregated Capability Routing Integration Suite
;;; (`t/yanxu/Runtime/evolution-disagg-cluster-test.ss`).
;;;
;;; Verifies RT-5 end-to-end in 100% Gerbil Scheme over REAL encrypted loopback
;;; `:std/ensemble/network` control + parallel Bit-31 data lanes with ZERO C ABI,
;;; ZERO FFI, and ZERO HTTP:
;;;   1. Domain 8 (`EvolvableDisaggClusterPolicy.`) evolution + SRFI-226 `0`-byte
;;;      rejection of tampering with all sealed data-plane/sovereignty invariants.
;;;   2. Sub-cluster capability + warm-prefix affinity routing: picks warm Decode
;;;      Node A over cold Decode Node B while strictly excluding Quarantined &
;;;      UCAN-Revoked Node M (even if M advertises fake 100% warm prefixes!).
;;;   3. Cross-subcluster sovereignty & bridge gating: unbridged foreign node F
;;;      excluded -> explicit bridge admits F -> `defederated-sovereign` blocks F.
;;;   4. Real Bit-31 Zero-Serde Raw Binary State Slab Delta Handoff over parallel
;;;      encrypted mTLS 1.3 data lanes (`data_lane_stripes = 2`):
;;;        - Round 1: skips 1 warm slab (`8192 B` saved), streams 2 missing slabs
;;;          (`16384 B`) directly over Bit-31 striped lanes with exact digest &
;;;          byte-for-byte parity.
;;;        - Round 2: full warm-prefix hit -> `0` slabs / `0` bytes transmitted
;;;          (`delta_skipped = #t`, `24576 B` saved!).
;;;   5. Zero-trust data-plane defense: sender-side SRFI-226 abort when targeting
;;;      revoked/quarantined Node M (`0` slabs sent) + receiver-side drop of
;;;      revoked sender slab (`slab_rejects >= 1`) and tampered digest slab
;;;      (`digest_rejects >= 1`).
;;;   6. Closed-loop auto-evolution (`disagg-evolve-from-handoffs!`) + encrypted
;;;      mTLS wire propagation (`ensemble-wire-sync-peer!`) of the winning
;;;      Domain 8 `EvolvableDisaggClusterPolicy.` champion to Decode Node A!

(import (only-in :clan/poo/object .o .@)
        :std/net/address
        :std/string/utf8
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "DISAGG-CLUSTER ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-disagg-cluster-rt5-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%al al k (defval 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-slab-bytes (len : :fixnum) (seed : :fixnum))
  (let ((bv (make-u8vector len)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! bv i (fxand (fx+ (fx* i 31) seed) #xff))
        (lp (fx+ i 1))))
    bv))

(def (%u8vector-equal? (a : :u8vector) (b : :u8vector))
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (cond
            ((fx>= i n) #t)
            ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
            (else #f))))))

(def (make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (make-disagg-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let ((mtls? (.@ cand require_mtls_data_lanes))
              (dig?  (.@ cand require_slab_digest))
              (ucan? (.@ cand require_ucan_admission))
              (qalw? (.@ cand allow_quarantined_route)))
          (let* ((ok? (and mtls? dig? ucan? (not qalw?)))
                 (spd (+ 1750 (* (.@ cand data_lane_stripes) 50))))
            (.o score_milli: (+ spd 300)
                speedup_milli: spd
                accept_pct: 95
                parity_pct: 100
                drift_ppm: 0
                peak_phys_mb: 256
                peak_mtl_mb: 64
                nan_inf: 0
                extra_ok: ok?
                extra_reason: (if ok? "ok" "disagg-oracle-invariant-breach")))))
      calls)))

(def (wait-until-count thunk target (max-iters 200))
  (let lp ((i 0))
    (cond
     ((>= (thunk) target) #t)
     ((>= i max-iters) #f)
     (else (thread-sleep! 0.01) (lp (fx+ i 1))))))

(def (run-rt5-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 8 (`EvolvableDisaggClusterPolicy.`) Evolution + SRFI-226 Seal
  ;; --------------------------------------------------------------------------
  (let-values (((dsum dchamp _dhist)
                (evolution-evolve-disagg-policy!
                  warm-hit-pct: 66
                  snapshot-path: "/tmp/rt5_disagg_cluster_policy.json")))
    (must (>= (.@ dsum generations_run) 2) "disagg policy evolved >= 2 gens")
    (must (>= (.@ dsum sealed_slot_rejects) 1) "disagg policy sealed reject proven")
    (must (= (.@ dsum rollback_bytes) 0) "disagg policy 0-byte SRFI-226 rollback")
    (must (.@ dchamp require_mtls_data_lanes) "require_mtls_data_lanes sealed #t")
    (must (.@ dchamp require_slab_digest) "require_slab_digest sealed #t")
    (must (.@ dchamp require_ucan_admission) "require_ucan_admission sealed #t")
    (must (not (.@ dchamp allow_quarantined_route)) "allow_quarantined_route sealed #f")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child dchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed disagg slot rejected" slot-pair)))
      '(("require_mtls_data_lanes" . #f)
        ("require_slab_digest" . #f)
        ("require_ucan_admission" . #f)
        ("allow_quarantined_route" . #t)
        ("max_slab_bytes" . 99999999)
        ("require_parity_pct" . 80)))

    ;; ------------------------------------------------------------------------
    ;; 2. Spin up 4 REAL mTLS 1.3 + Ed25519 DID + Parallel Data-Lane Hosts:
    ;;    Prefill P, Decode A (warm), Decode B (cold), Malicious M (revoked)
    ;; ------------------------------------------------------------------------
    (let* ((expire (+ (current-time-seconds) 3600))
           (rks    (make-memory-keystore %pass))
           (rdid   (Keystore-generate-key! rks))
           (rcap   (open-capability-context ":memory:" rks)))
      (let-values (((_kp _cp did-p host-p) (make-mtls-host rcap rdid expire))
                   ((_ka _ca did-a host-a) (make-mtls-host rcap rdid expire))
                   ((_kb _cb did-b host-b) (make-mtls-host rcap rdid expire))
                   ((_km _cm did-m host-m) (make-mtls-host rcap rdid expire))
                   ((eval-p _cnt-p) (make-disagg-oracle))
                   ((eval-a _cnt-a) (make-disagg-oracle)))
        (let* ((seeds (list (cons "disagg-cluster-default" EvolvableDisaggClusterPolicy.)))
               (reg-p (make-lineage-registry "reg-p" DisaggClusterPolicySpec seeds))
               (reg-a (make-lineage-registry "reg-a" DisaggClusterPolicySpec seeds))
               (ov-p  (make-ensemble-overlay reg-p node-id: did-p subcluster-id: "cluster-alpha"))
               (ov-a  (make-ensemble-overlay reg-a node-id: did-a subcluster-id: "cluster-alpha"))
               (led-p (make-peer-score-ledger local-peer-id: did-p))
               (led-a (make-peer-score-ledger local-peer-id: did-a))
               (wn-p  (make-ensemble-wire-node host-p ov-p led-p eval-p))
               (wn-a  (make-ensemble-wire-node host-a ov-a led-a eval-a))
               ;; Use 2 striped parallel mTLS data lanes on all workers
               (lane-pol (let-values (((ok? ch _r _s)
                                       (evolution-derive-checked-child
                                         dchamp (%mk-hash '(("data_lane_stripes" . 2))))))
                           (must ok? "derive 2-stripe disagg policy")
                           ch))
               (wk-p  (make-disagg-slab-worker host-p wire-node: wn-p ledger: led-p policy: lane-pol))
               (wk-a  (make-disagg-slab-worker host-a wire-node: wn-a ledger: led-a policy: lane-pol))
               (wk-m  (make-disagg-slab-worker host-m wire-node: #f ledger: #f policy: lane-pol)))
          (with-catch
            (lambda (e)
              (for-each (lambda (fn) (with-catch void fn))
                (list (lambda () (disagg-worker-stop! wk-p))
                      (lambda () (disagg-worker-stop! wk-a))
                      (lambda () (disagg-worker-stop! wk-m))
                      (lambda () (ensemble-wire-stop! wn-p))
                      (lambda () (ensemble-wire-stop! wn-a))
                      (lambda () (ensemble-host-close! host-p))
                      (lambda () (ensemble-host-close! host-a))
                      (lambda () (ensemble-host-close! host-b))
                      (lambda () (ensemble-host-close! host-m))))
              (raise e))
            (lambda ()
              (ensemble-wire-start! wn-p)
              (ensemble-wire-start! wn-a)
              (disagg-worker-start! wk-p)
              (disagg-worker-start! wk-a)
              (disagg-worker-start! wk-m)

              ;; Issue UCAN leases & connect control + parallel data lanes
              (let ((lease-p (ucan-issue-gossip-lease rdid did-p "cluster-alpha"))
                    (lease-a (ucan-issue-gossip-lease rdid did-a "cluster-alpha")))
                (ensemble-wire-install-local-lease! wn-p lease-p)
                (ensemble-wire-install-local-lease! wn-a lease-a))

              (ensemble-wire-connect-peer! wn-p did-a (list (ensemble-wire-listen-addr wn-a)))
              (ensemble-wire-connect-peer! wn-a did-p (list (ensemble-wire-listen-addr wn-p)))
              (disagg-worker-connect-data! wk-p did-a (disagg-worker-data-addrs wk-a))
              (disagg-worker-connect-data! wk-m did-a (disagg-worker-data-addrs wk-a))

              ;; Quarantine & UCAN-revoke Byzantine Node M on both P and A
              (gossip-ledger-apply-penalty! led-p did-m "cluster-alpha" 120)
              (gossip-ledger-apply-penalty! led-a did-m "cluster-alpha" 120)
              (ensemble-wire-revoke-did! wn-p did-m)
              (ensemble-wire-revoke-did! wn-a did-m)
              (must (not (gossip-peer-admitted? led-p did-m)) "Node M quarantined on P")
              (must (ensemble-wire-did-revoked? wn-a did-m) "Node M UCAN-revoked on A")

              ;; Prepare 3 deterministic 8192-byte state slabs on Prefill P;
              ;; pre-warm `pfx:sys:0` on Decode Node A so Round 1 tests delta dedup!
              (let* ((slab0 (%make-slab-bytes 8192 17))
                     (slab1 (%make-slab-bytes 8192 53))
                     (slab2 (%make-slab-bytes 8192 97))
                     (all-slabs (list (cons "pfx:sys:0" slab0)
                                      (cons "pfx:ctx:1" slab1)
                                      (cons "pfx:ctx:2" slab2)))
                     (req-keys '("pfx:sys:0" "pfx:ctx:1" "pfx:ctx:2")))
                (disagg-worker-install-prefix! wk-a "pfx:sys:0" slab0)

                ;; ------------------------------------------------------------
                ;; 3. Sub-Cluster Capability + Prefix-Affinity Routing Proof
                ;; ------------------------------------------------------------
                (let* ((desc-a (validate DisaggNodeDescriptor
                                 (.o node_did: did-a subcluster_id: "cluster-alpha"
                                     role: "decode" active_load: 4 max_batch_cap: 64
                                     warm_prefix_digests: (disagg-worker-warm-keys wk-a)
                                     data_lane_count: 2 healthy: #t)))
                       (desc-b (validate DisaggNodeDescriptor
                                 (.o node_did: did-b subcluster_id: "cluster-alpha"
                                     role: "decode" active_load: 2 max_batch_cap: 64
                                     warm_prefix_digests: '()
                                     data_lane_count: 2 healthy: #t)))
                       ;; Node M advertises fake 100% warm prefixes + 0 load -> MUST BE EXCLUDED!
                       (desc-m (validate DisaggNodeDescriptor
                                 (.o node_did: did-m subcluster_id: "cluster-alpha"
                                     role: "decode" active_load: 0 max_batch_cap: 64
                                     warm_prefix_digests: req-keys
                                     data_lane_count: 2 healthy: #t)))
                       ;; Unbridged foreign cluster node F -> MUST BE EXCLUDED!
                       (desc-f (validate DisaggNodeDescriptor
                                 (.o node_did: "did:key:foreign-f" subcluster_id: "cluster-beta"
                                     role: "decode" active_load: 0 max_batch_cap: 64
                                     warm_prefix_digests: req-keys
                                     data_lane_count: 2 healthy: #t)))
                       (dec1 (disagg-route-decode-target
                               ov-p led-p lane-pol (list desc-m desc-f desc-b desc-a)
                               req-keys wire-node: wn-p)))
                  (must (.@ dec1 admitted) "Round 1 route admitted")
                  (must (equal? (.@ dec1 selected_did) did-a)
                        "Warm Decode Node A selected over Cold B / Quarantined M / Unbridged F")
                  (must (= (.@ dec1 warm_hits) 1) "Round 1 warm_hits == 1")
                  (must (= (length (.@ dec1 missing_keys)) 2) "Round 1 missing_keys == 2")
                  (must (= (.@ dec1 excluded_count) 2) "Both Quarantined M and Unbridged F excluded")

                  ;; Explicit bridge admits foreign node F; defederated-sovereign blocks F!
                  (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)
                  (let ((dec-br (disagg-route-decode-target
                                  ov-p led-p lane-pol (list desc-f) req-keys wire-node: wn-p)))
                    (must (and (.@ dec-br admitted)
                               (equal? (.@ dec-br selected_did) "did:key:foreign-f"))
                          "Explicit bridge admits foreign Decode node F"))
                  (ensemble-defederate! ov-p "sovereign-airgap-drill")
                  (let ((dec-sov (disagg-route-decode-target
                                   ov-p led-p lane-pol (list desc-f) req-keys wire-node: wn-p)))
                    (must (and (not (.@ dec-sov admitted))
                               (= (.@ dec-sov excluded_count) 1))
                          "Defederated-sovereign blocks foreign Decode node F (SRFI-226 fail-closed)"))
                  (ensemble-refederate! ov-p "cluster-alpha")

                  ;; ----------------------------------------------------------
                  ;; 4. Round 1 Bit-31 Raw Binary Delta Slab Handoff over mTLS
                  ;; ----------------------------------------------------------
                  (let ((h1 (disagg-handoff-state-slabs!
                              wk-p did-a 101 all-slabs
                              target-warm-keys: (disagg-worker-warm-keys wk-a))))
                    (must (.@ h1 ok) "Round 1 Bit-31 delta handoff ok")
                    (must (= (.@ h1 slabs_sent) 2) "Round 1 sent exactly 2 missing slabs")
                    (must (= (.@ h1 bytes_sent) 16384) "Round 1 sent exactly 16384 bytes")
                    (must (= (.@ h1 slabs_skipped) 1) "Round 1 skipped 1 warm slab")
                    (must (= (.@ h1 bytes_saved) 8192) "Round 1 saved 8192 bytes")
                    (must (not (.@ h1 delta_skipped)) "Round 1 delta_skipped=#f")

                    ;; Deterministically wait for both Bit-31 slabs on Decode Node A
                    (disagg-worker-wait-prefixes! wk-a req-keys)
                    (must (disagg-worker-has-prefix? wk-a "pfx:ctx:1") "Node A stored pfx:ctx:1")
                    (must (disagg-worker-has-prefix? wk-a "pfx:ctx:2") "Node A stored pfx:ctx:2")
                    (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-a "pfx:ctx:1") slab1)
                          "Bit-31 slab1 byte-for-byte parity")
                    (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-a "pfx:ctx:2") slab2)
                          "Bit-31 slab2 byte-for-byte parity")

                    ;; Verify real parallel mTLS data-lane & Bit-31 zero-serde counters!
                    (let ((sp (ensemble-host-stats host-p))
                          (sa (ensemble-host-stats host-a)))
                      (must (>= (%al sp 'tx-raw-slabs) 2) "host-p tx-raw-slabs >= 2")
                      (must (>= (%al sp 'data-lane-sends) 2) "host-p data-lane-sends >= 2")
                      (must (>= (%al sa 'rx-raw-slabs) 2) "host-a rx-raw-slabs >= 2")
                      (must (>= (%al sa 'rx-raw-direct) 2) "host-a rx-raw-direct >= 2"))

                    ;; --------------------------------------------------------
                    ;; 5. Round 2 Full Warm-Prefix Hit -> 0 Slabs / 0 Bytes!
                    ;; --------------------------------------------------------
                    (let* ((desc-a2 (validate DisaggNodeDescriptor
                                      (.o node_did: did-a subcluster_id: "cluster-alpha"
                                          role: "decode" active_load: 4 max_batch_cap: 64
                                          warm_prefix_digests: (disagg-worker-warm-keys wk-a)
                                          data_lane_count: 2 healthy: #t)))
                           (dec2 (disagg-route-decode-target
                                   ov-p led-p lane-pol (list desc-b desc-a2)
                                   req-keys wire-node: wn-p))
                           (h2 (disagg-handoff-state-slabs!
                                 wk-p did-a 102 all-slabs
                                 target-warm-keys: (disagg-worker-warm-keys wk-a))))
                      (must (and (.@ dec2 admitted)
                                 (equal? (.@ dec2 selected_did) did-a)
                                 (= (.@ dec2 warm_hits) 3)
                                 (null? (.@ dec2 missing_keys)))
                            "Round 2 route full warm-prefix hit (3/3)")
                      (must (and (.@ h2 ok)
                                 (= (.@ h2 slabs_sent) 0)
                                 (= (.@ h2 bytes_sent) 0)
                                 (= (.@ h2 slabs_skipped) 3)
                                 (= (.@ h2 bytes_saved) 24576)
                                 (.@ h2 delta_skipped))
                            "Round 2 zero-byte warm-prefix delta skip")

                      ;; ------------------------------------------------------
                      ;; 6. Zero-Trust Data-Plane Defense (Revoked + Tampered)
                      ;; ------------------------------------------------------
                      ;; (a) Sender-side abort when targeting UCAN-revoked Node M
                      (let ((hm (disagg-handoff-state-slabs! wk-p did-m 103 all-slabs)))
                        (must (and (not (.@ hm ok))
                                   (= (.@ hm slabs_sent) 0)
                                   (equal? (.@ hm reason) "target-did-ucan-revoked"))
                              "Sender SRFI-226 aborts Bit-31 handoff to UCAN-revoked Node M"))

                      ;; (b) Receiver-side drop when UCAN-revoked Node M injects raw slab
                      (let ((bad-slab (%make-slab-bytes 1024 99)))
                        (ensemble-host-send-raw-slab!
                          host-m did-a +disagg-slab-actor-name+
                          (string-append "pfx:poison:m|" (disagg-u8vector-digest bad-slab))
                          201 0 bad-slab)
                        (must (wait-until-count (lambda () (disagg-worker-slab-rejects wk-a)) 1)
                              "Node A dropped Bit-31 slab from UCAN-revoked Node M")
                        (must (not (disagg-worker-has-prefix? wk-a "pfx:poison:m"))
                              "Poisoned slab from Node M never entered prefix store"))

                      ;; (c) Receiver-side drop when valid peer sends corrupted digest slab
                      (let ((tampered (%make-slab-bytes 1024 42)))
                        (ensemble-host-send-raw-slab!
                          host-p did-a +disagg-slab-actor-name+
                          "pfx:tamper:p|slab:ih128:00000000000000000000000000000000"
                          202 0 tampered)
                        (must (wait-until-count (lambda () (disagg-worker-digest-rejects wk-a)) 1)
                              "Node A dropped Bit-31 slab with corrupted 128-bit digest")
                        (must (not (disagg-worker-has-prefix? wk-a "pfx:tamper:p"))
                              "Tampered-digest slab never entered prefix store"))

                      ;; ------------------------------------------------------
                      ;; 7. Closed-Loop Evolution -> Live mTLS Wire Propagation
                      ;; ------------------------------------------------------
                      (let-values (((csum cchamp _chist)
                                    (disagg-evolve-from-handoffs!
                                      (list h1 h2)
                                      registry: reg-p
                                      target-id: "disagg-cluster-default"
                                      snapshot-path: "/tmp/rt5_disagg_closed_loop.json")))
                        (must (= (.@ csum rollback_bytes) 0) "closed-loop 0-byte rollback")
                        (let ((sync-res (ensemble-wire-sync-peer! wn-a did-p "cluster-alpha")))
                          (must (.@ sync-res ok) "Node A lazy mTLS wire sync ok")
                          (must (= (.@ sync-res envelopes_promoted) 1)
                                "Node A promoted evolved Domain 8 DisaggClusterPolicy via mTLS")
                          (let ((pol-a (lineage-registry-active-proto reg-a "disagg-cluster-default")))
                            (must (equal? (.@ pol-a policy_name) (.@ cchamp policy_name))
                                  "Node A active Domain 8 policy matches Prefill P champion"))

                          (let ((sp (ensemble-host-stats host-p))
                                (sa (ensemble-host-stats host-a)))
                            (displayln
                              (string-append
                                "[EVOLUTION-DISAGG-CLUSTER-RT5] OK"
                                " | disagg_pol=" (.@ cchamp policy_name)
                                " | r1_sent=" (number->string (.@ h1 slabs_sent))
                                " | r1_saved_b=" (number->string (.@ h1 bytes_saved))
                                " | r2_sent=" (number->string (.@ h2 slabs_sent))
                                " | r2_skip=" (if (.@ h2 delta_skipped) "#t" "#f")
                                " | lanes_tx=" (number->string (%al sp 'data-lane-sends))
                                " | raw_rx=" (number->string (%al sa 'rx-raw-direct))
                                " | rx_rev_rej=" (number->string (disagg-worker-slab-rejects wk-a))
                                " | rx_dig_rej=" (number->string (disagg-worker-digest-rejects wk-a))
                                " | wire_prom=" (number->string (.@ sync-res envelopes_promoted))
                                " | rb_bytes=" (number->string (.@ csum rollback_bytes)))))))))))

              ;; Graceful shutdown
              (disagg-worker-stop! wk-p)
              (disagg-worker-stop! wk-a)
              (disagg-worker-stop! wk-m)
              (ensemble-wire-stop! wn-p)
              (ensemble-wire-stop! wn-a)
              (ensemble-host-close! host-p)
              (ensemble-host-close! host-a)
              (ensemble-host-close! host-b)
              (ensemble-host-close! host-m))))))))

(run-rt5-suite!)
