;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Disaggregated P/D
;;; Capability-Aware Routing & Bit-31 Zero-Serde Raw Binary State Slab Handoff
;;; (`runtime/evolution/disagg-cluster.ss`).
;;;
;;; Architecture:
;;;   Pure Gerbil Scheme disaggregated P/D slab handoff (ZERO C ABI, ZERO FFI, ZERO HTTP):
;;;     1. Domain 8 (`EvolvableDisaggClusterPolicy.`):
;;;          Declares `(:: @ [DisaggClusterPolicy. Evolvable.])` exposing
;;;          tunable disaggregated prefill/decode & continuous-batching genes
;;;          (`prefill_batch_cap`, `decode_batch_cap`, `data_lane_stripes`,
;;;          `slab_chunk_bytes`, `prefix_affinity_weight`) while sealing
;;;          zero-trust data-plane invariants (`require_mtls_data_lanes`,
;;;          `require_slab_digest`, `require_ucan_admission`,
;;;          `allow_quarantined_route`, `max_slab_bytes`,
;;;          `require_parity_pct`, `max_drift_ppm`, `max_phys_mb`) via
;;;          SRFI-226 `0`-byte rejection.
;;;     2. Sub-Cluster Capability & Prefix-Affinity P/D Router:
;;;          Selects optimal Decode/Hybrid targets across heterogeneous
;;;          sub-clusters using sub-cluster locality + explicit bridge policy +
;;;          warm-prefix state affinity + batch headroom + GossipSub reputation,
;;;          strictly excluding quarantined, UCAN-revoked, overloaded, or
;;;          unbridged foreign nodes.
;;;     3. Bit-31 Zero-Serde Raw Binary State Slab Handoff:
;;;          Streams missing prefix state slabs directly over parallel
;;;          encrypted mTLS 1.3 data lanes (`ensemble-host-listen-data!`,
;;;          `ensemble-host-connect-data!`, `ensemble-host-send-raw-slab!`)
;;;          bypassing `:std/actor/serde` envelope serialization, with
;;;          delta-slab deduplication (`0` bytes transferred on full warm hit),
;;;          128-bit dual-lane binary content digest verification, and
;;;          automatic RX slab pool recycling.
;;;     4. Closed-Loop Disaggregated Policy Evolution:
;;;          Feeds live P/D handoff telemetry back into `Runtime.evolution` so
;;;          winning `EvolvableDisaggClusterPolicy.` champions automatically
;;;          propagate across peers via `ensemble-wire.ss`.

(export +disagg-slab-actor-name+
        DisaggClusterPolicySpec
        DisaggClusterPolicy.
        EvolvableDisaggClusterPolicy.
        DisaggNodeDescriptor
        DisaggRouteDecision
        DisaggSlabHandoffReport
        disagg-u8vector-digest
        evolution-evolve-disagg-policy!
        disagg-route-decode-target
        make-disagg-slab-worker
        disagg-slab-worker?
        disagg-worker-did
        disagg-worker-data-addrs
        disagg-worker-policy
        disagg-worker-set-policy!
        disagg-worker-start!
        disagg-worker-stop!
        disagg-worker-connect-data!
        disagg-worker-install-prefix!
        disagg-worker-has-prefix?
        disagg-worker-prefix-bytes
        disagg-worker-warm-keys
        disagg-worker-rx-slabs
        disagg-worker-rx-bytes
        disagg-worker-tx-slabs
        disagg-worker-tx-bytes
        disagg-worker-slab-rejects
        disagg-worker-digest-rejects
        disagg-worker-wait-prefixes!
        disagg-handoff-state-slabs!
        disagg-evolve-from-handoffs! disagg-cluster-fault-count reset-disagg-cluster-fault-count!)

(def *disagg-cluster-fault-count* (make-atomic-fxbox 0))
(def (disagg-cluster-fault-count) => :fixnum (atomic-fxbox-ref *disagg-cluster-fault-count* (memory-order acquire)))
(def (reset-disagg-cluster-fault-count!) => :void (atomic-fxbox-set! *disagg-cluster-fault-count* 0 (memory-order release)) (void))
(def (%disagg-cluster-record-fault! _e) (atomic-fxbox-fetch-add! *disagg-cluster-fault-count* 1 (memory-order relaxed)) (void))

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        :std/actor
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-transport-inet-address host-transport-localhost4)
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops u32->hex8 +fnv32-offset+)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8vector-copy)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-receive host-thread-send host-thread-spawn/name))

(def +disagg-slab-actor-name+ "kontinuum-disagg-slab")

;; ============================================================================
;; 1. 128-Bit Dual-Lane Binary Content Digest & Helpers
;; ============================================================================

(def (%hex-u32 (n : :fixnum)) (u32->hex8 n))

(def (disagg-u8vector-digest (bv : :u8vector))
  (let ((n (u8vector-length bv)))
    (let lp ((i 0)
             (h1 +fnv32-offset+)
             (h2 #x9e3779b1)
             (h3 #x517cc1b7)
             (h4 #x27d4eb2f))
      (if (fx>= i n)
        (string-append "slab:ih128:"
                       (%hex-u32 h1) (%hex-u32 h2) (%hex-u32 h3) (%hex-u32 h4))
        (let* ((b  (u8vector-ref bv i))
               (k1 (fxand (fx* (fxxor h1 b) #x01000193) #xffffffff))
               (k2 (fxand (fx+ (fx* h2 33) (fx+ b (fxand i #xff))) #xffffffff))
               (k3 (fxand (fx* (fxxor h3 (fx+ b 17)) #x0001003f) #xffffffff))
               (k4 (fxand (fxxor (fx+ (fx* h4 131) b) (fxarithmetic-shift-right k1 13))
                          #xffffffff)))
          (lp (fx+ i 1) k1 k2 k3 k4))))))

(def (%copy-u8vector (bv : :u8vector)) (u8vector-copy bv))

(def (%string-split-pipe (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) (values s ""))
       ((char=? (string-ref s i) #\|)
        (values (substring s 0 i) (substring s (fx+ i 1) n)))
       (else (lp (fx+ i 1)))))))

(def (%list-contains-string? lst target)
  (let lp ((xs lst))
    (cond
     ((null? xs) #f)
     ((equal? (car xs) target) #t)
     (else (lp (cdr xs))))))

;; ============================================================================
;; 2. Domain 8: `EvolvableDisaggClusterPolicy.` (`:: @ [DisaggClusterPolicy. Evolvable.]`)
;; ============================================================================

(def DisaggClusterPolicySpec
  (Record
    policy_name:             [String]
    prefill_batch_cap:       [Integer]
    decode_batch_cap:        [Integer]
    data_lane_stripes:       [Integer]
    slab_chunk_bytes:        [Integer]
    prefix_affinity_weight:  [Integer]
    require_mtls_data_lanes: [Bool]
    require_slab_digest:     [Bool]
    require_ucan_admission:  [Bool]
    allow_quarantined_route: [Bool]
    max_slab_bytes:          [Integer]
    require_parity_pct:      [Integer]
    max_drift_ppm:           [Integer]
    max_phys_mb:             [Integer]))

(.def (DisaggClusterPolicy. self)
  policy_name:             "disagg-cluster-base"
  prefill_batch_cap:       16
  decode_batch_cap:        32
  data_lane_stripes:       2
  slab_chunk_bytes:        8192
  prefix_affinity_weight:  6
  require_mtls_data_lanes: #t
  require_slab_digest:     #t
  require_ucan_admission:  #t
  allow_quarantined_route: #f
  max_slab_bytes:          65536
  require_parity_pct:      100
  max_drift_ppm:           0
  max_phys_mb:             512)

(def EvolvableDisaggClusterPolicy.
  (.o (:: @ [DisaggClusterPolicy. Evolvable.])
      evolvable_domain:    "disagg-cluster-policy"
      evolvable_contract:  DisaggClusterPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "prefill_batch_cap"      4    64    4)
            (evolution-int-gene "decode_batch_cap"       8    128   8)
            (evolution-int-gene "data_lane_stripes"      1    8     1)
            (evolution-int-gene "slab_chunk_bytes"       4096 65536 4096)
            (evolution-int-gene "prefix_affinity_weight" 1    10    1))
      frozen_slots:
      '("require_mtls_data_lanes"
        "require_slab_digest"
        "require_ucan_admission"
        "allow_quarantined_route"
        "max_slab_bytes"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; ============================================================================
;; 3. Typed `json-proto` Contracts for Capability Routing & Slab Handoff
;; ============================================================================

(def DisaggNodeDescriptor
  (Record
    node_did:            [String]
    subcluster_id:       [String]
    role:                [String]
    active_load:         [Integer]
    max_batch_cap:       [Integer]
    warm_prefix_digests: [(List String)]
    data_lane_count:     [Integer]
    healthy:             [Bool]))

(def DisaggRouteDecision
  (Record
    admitted:            [Bool]
    selected_did:        [String]
    selected_subcluster: [String]
    warm_hits:           [Integer]
    missing_keys:        [(List String)]
    excluded_count:      [Integer]
    score:               [Integer]
    reason:              [String]))

(def DisaggSlabHandoffReport
  (Record
    ok:                  [Bool]
    target_did:          [String]
    stream_id:           [Integer]
    slabs_sent:          [Integer]
    bytes_sent:          [Integer]
    slabs_skipped:       [Integer]
    bytes_saved:         [Integer]
    delta_skipped:       [Bool]
    reason:              [String]))

;; ============================================================================
;; 4. Domain 8 Evolution Driver (`EvolvableDisaggClusterPolicy.`)
;; ============================================================================

(def (evolution-evolve-disagg-policy!
       warm-hit-pct: (warm-pct 50)
       snapshot-path: (snap-path (runtime-scratch-path "evolution_disagg_cluster_policy.json")))
  (let ((oracle!
         (lambda (cand)
           (let* ((pcap    (.@ cand prefill_batch_cap))
                  (dcap    (.@ cand decode_batch_cap))
                  (stripes (.@ cand data_lane_stripes))
                  (chunk   (.@ cand slab_chunk_bytes))
                  (aff     (.@ cand prefix_affinity_weight))
                  (mtls?   (.@ cand require_mtls_data_lanes))
                  (dig?    (.@ cand require_slab_digest))
                  (ucan?   (.@ cand require_ucan_admission))
                  (qallow? (.@ cand allow_quarantined_route))
                  (max-sb  (.@ cand max_slab_bytes))
                  (rpar    (.@ cand require_parity_pct))
                  (mdr     (.@ cand max_drift_ppm))
                  (mphy    (.@ cand max_phys_mb))
                  (ok?     (and (eq? mtls? #t)
                                (eq? dig? #t)
                                (eq? ucan? #t)
                                (eq? qallow? #f)
                                (> max-sb 0)
                                (<= chunk max-sb)
                                (= rpar 100)
                                (= mdr 0)
                                (<= mphy 512)))
                  (spd     (if ok?
                             (+ 1600
                                (* (min 4 stripes) 60)
                                (* aff (max 10 (quotient (+ 100 warm-pct) 4)))
                                (max 0 (- 320 (* (abs (- dcap 64)) 4)))
                                (max 0 (- 160 (* (abs (- pcap 32)) 4))))
                             850)))
             (.o score_milli: (+ spd 350)
                 speedup_milli: spd
                 accept_pct: (if ok? (min 100 (+ 82 (* (min 4 stripes) 4))) 45)
                 parity_pct: rpar
                 drift_ppm: mdr
                 peak_phys_mb: (min mphy (+ 180 (* stripes 12) (quotient chunk 1024)))
                 peak_mtl_mb: 64
                 nan_inf: 0
                 extra_ok: ok?
                 extra_reason: (if ok? "ok" "disagg-cluster-invariant-breach"))))))
    (run-evolution-engine!
      EvolvableDisaggClusterPolicy. oracle!
      tag-prefix: "disagg-pol"
      snapshot-path: snap-path)))

;; ============================================================================
;; 5. Sub-Cluster Capability & Prefix-Affinity P/D Router (SRFI-226 Fail-Closed)
;; ============================================================================

(def (%role-decode-capable? (role : :string))
  (or (equal? role "decode") (equal? role "hybrid")))

(def (%compute-warm-and-missing required-keys warm-keys)
  (let lp ((ks required-keys) (hits 0) (missing '()))
    (if (null? ks)
      (values hits (reverse missing))
      (let ((k (car ks)))
        (if (%list-contains-string? warm-keys k)
          (lp (cdr ks) (fx+ hits 1) missing)
          (lp (cdr ks) hits (cons k missing)))))))

(def (%make-route-decision adm? sdid ssubc whits mkeys excl sc rsn)
  (validate DisaggRouteDecision
            (.o admitted:            adm?
                selected_did:        sdid
                selected_subcluster: ssubc
                warm_hits:           whits
                missing_keys:        mkeys
                excluded_count:      excl
                score:               sc
                reason:              rsn)))

(def (%candidate-admissible? ov-status ledger wire-node policy-proto cand src-subc)
  (let* ((did    (.@ cand node_did))
         (csubc  (.@ cand subcluster_id))
         (role   (.@ cand role))
         (load   (.@ cand active_load))
         (mcap   (.@ cand max_batch_cap))
         (hlth?  (.@ cand healthy))
         (dcap   (.@ policy-proto decode_batch_cap))
         (qallow (.@ policy-proto allow_quarantined_route))
         (ucan?  (.@ policy-proto require_ucan_admission))
         (same?  (equal? csubc src-subc))
         (lstate (if ov-status (.@ ov-status lifecycle_state) "federated"))
         (brs    (if ov-status (.@ ov-status bridged_clusters) '()))
         (sov?   (equal? lstate "defederated-sovereign"))
         (bridge-ok?
           (cond
            (same? #t)
            (sov? #f)
            ((not ov-status) #f)
            (else (%list-contains-string? brs csubc))))
         (revoked?
           (and ucan? wire-node (ensemble-wire-did-revoked? wire-node did)))
         (peer-ok?
           (cond
            ((not ledger) #t)
            (qallow #t)
            (else (gossip-peer-admitted? ledger did)))))
    (and hlth?
         (%role-decode-capable? role)
         (< load mcap)
         (< load dcap)
         bridge-ok?
         (not revoked?)
         peer-ok?)))

(def (%score-candidate ledger policy-proto cand src-subc warm-hits)
  (let* ((did      (.@ cand node_did))
         (csubc    (.@ cand subcluster_id))
         (load     (.@ cand active_load))
         (mcap     (.@ cand max_batch_cap))
         (aff-w    (.@ policy-proto prefix_affinity_weight))
         (loc      (if (equal? csubc src-subc) 40 0))
         (aff      (* warm-hits (* aff-w 10)))
         (headroom (min 25 (max 0 (- mcap load))))
         (rep-raw  (if ledger
                     (let ((e (gossip-ledger-peer-entry ledger did)))
                       (if e (.@ e score) 0))
                     0))
         (rep-pts  (min 20 (max 0 (quotient rep-raw 5)))))
    (+ loc aff headroom rep-pts)))

(def (disagg-route-decode-target overlay ledger policy-proto candidates required-prefix-keys
                                 wire-node: (wire-node #f)
                                 source-subcluster: (source-subc #f))
  (let* ((pol   (or policy-proto EvolvableDisaggClusterPolicy.))
         (ov-st (and overlay (ensemble-overlay-status overlay)))
         (src-s (or source-subc
                    (and ov-st (.@ ov-st subcluster_id))
                    "cluster-default"))
         (pt    (make-prompt-token 'disagg-route-gate)))
    (call-with-control-prompt pt
      (lambda ()
        (let lp ((cs candidates)
                 (best-cand #f)
                 (best-score -1000000)
                 (best-hits 0)
                 (best-missing required-prefix-keys)
                 (excluded 0))
          (if (null? cs)
            (if (not best-cand)
              (abort-to-control-prompt pt
                (%make-route-decision #f "" "" 0 required-prefix-keys excluded 0
                                      "zero-admissible-decode-targets"))
              (%make-route-decision #t
                                    (.@ best-cand node_did)
                                    (.@ best-cand subcluster_id)
                                    best-hits
                                    best-missing
                                    excluded
                                    best-score
                                    (if (null? best-missing)
                                      "warm-prefix-hit-route"
                                      "capability-affinity-delta-route")))
            (let ((c (car cs)))
              (if (not (%candidate-admissible? ov-st ledger wire-node pol c src-s))
                (lp (cdr cs) best-cand best-score best-hits best-missing (fx+ excluded 1))
                (let-values (((hits missing)
                              (%compute-warm-and-missing required-prefix-keys
                                                         (.@ c warm_prefix_digests))))
                  (let* ((sc (%score-candidate ledger pol c src-s hits))
                         (better?
                           (or (not best-cand)
                               (> sc best-score)
                               (and (= sc best-score)
                                    (string<? (.@ c node_did)
                                              (.@ best-cand node_did))))))
                    (if better?
                      (lp (cdr cs) c sc hits missing excluded)
                      (lp (cdr cs) best-cand best-score best-hits best-missing excluded)))))))))
      (lambda (v) v))))

;; ============================================================================
;; 6. Bit-31 Zero-Serde Raw Binary State Slab Worker & Delta Handoff
;; ============================================================================

(defstruct %disagg-worker
  (host
   wire-node
   ledger
   policy
   data-addrs
   prefix-store
   waiters
   mu
   actor-thread
   rx-slabs
   rx-bytes
   tx-slabs
   tx-bytes
   slab-rejects
   digest-rejects
   running?)
  final: #t)

(def (disagg-slab-worker? x) (%disagg-worker? x))
(def (disagg-worker-did (w : %disagg-worker))
  (EnsembleWireTransport-did (%disagg-worker-host w)))
(def (disagg-worker-data-addrs (w : %disagg-worker))
  (%disagg-worker-data-addrs w))
(def (disagg-worker-policy (w : %disagg-worker))
  (%disagg-worker-policy w))
(def (disagg-worker-set-policy! (w : %disagg-worker) pol)
  (with-completion-fifo-gate (%disagg-worker-mu w)
    (set! (%disagg-worker-policy w) pol)))
(def (disagg-worker-rx-slabs (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w) (%disagg-worker-rx-slabs w)))
(def (disagg-worker-rx-bytes (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w) (%disagg-worker-rx-bytes w)))
(def (disagg-worker-tx-slabs (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w) (%disagg-worker-tx-slabs w)))
(def (disagg-worker-tx-bytes (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w) (%disagg-worker-tx-bytes w)))
(def (disagg-worker-slab-rejects (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w) (%disagg-worker-slab-rejects w)))
(def (disagg-worker-digest-rejects (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w) (%disagg-worker-digest-rejects w)))

(def (make-disagg-slab-worker host
                              wire-node: (wire-node #f)
                              ledger: (ledger #f)
                              policy: (policy EvolvableDisaggClusterPolicy.)
                              bind-addr: (bind-addr (host-transport-inet-address host-transport-localhost4 0)))
  (let* ((tx      (EnsembleWireTransport host))
         (pol     (or policy EvolvableDisaggClusterPolicy.))
         (stripes (max 1 (.@ pol data_lane_stripes)))
         (daddrs  (EnsembleWireTransport-listen-data! tx bind-addr stripes)))
    (make-%disagg-worker
      tx wire-node ledger pol daddrs
      (make-hash-table) '() (make-completion-fifo-gate 'disagg-slab-worker)
      #f 0 0 0 0 0 0 #f)))

(def (disagg-worker-install-prefix! (w : %disagg-worker) (key : :string) (bytes : :u8vector))
  (with-completion-fifo-gate (%disagg-worker-mu w)
    (hash-put! (%disagg-worker-prefix-store w) key (%copy-u8vector bytes))))

(def (disagg-worker-has-prefix? (w : %disagg-worker) (key : :string))
  (with-completion-fifo-gate (%disagg-worker-mu w)
    (and (hash-get (%disagg-worker-prefix-store w) key) #t)))

(def (disagg-worker-prefix-bytes (w : %disagg-worker) (key : :string))
  (with-completion-fifo-gate (%disagg-worker-mu w)
    (let ((bv (hash-get (%disagg-worker-prefix-store w) key)))
      (and bv (%copy-u8vector bv)))))

(def (disagg-worker-warm-keys (w : %disagg-worker))
  (with-completion-fifo-gate (%disagg-worker-mu w)
    (hash-keys (%disagg-worker-prefix-store w))))

(def (%check-waiters-locked! (w : %disagg-worker))
  (let ((store (%disagg-worker-prefix-store w)))
    (let lp ((ws (%disagg-worker-waiters w)) (keep '()))
      (if (null? ws)
        (set! (%disagg-worker-waiters w) (reverse keep))
        (let* ((entry (car ws))
               (keys  (car entry))
               (comp  (cdr entry))
               (all?  (let klp ((ks keys))
                        (cond
                         ((null? ks) #t)
                         ((hash-get store (car ks)) (klp (cdr ks)))
                         (else #f)))))
          (if all?
            (begin
              (completion-post! comp #t)
              (lp (cdr ws) keep))
            (lp (cdr ws) (cons entry keep))))))))

(def (disagg-worker-wait-prefixes! (w : %disagg-worker) expected-keys)
  (let ((comp (make-completion 'disagg-prefix-wait)))
    (let ((already?
           (with-completion-fifo-gate (%disagg-worker-mu w)
             (let ((store (%disagg-worker-prefix-store w)))
               (if (let lp ((ks expected-keys))
                     (cond
                      ((null? ks) #t)
                      ((hash-get store (car ks)) (lp (cdr ks)))
                      (else #f)))
                 #t
                 (begin
                   (set! (%disagg-worker-waiters w)
                     (cons (cons expected-keys comp) (%disagg-worker-waiters w)))
                   #f))))))
      (if already? #t (completion-wait! comp)))))

(def (%handle-inbound-raw-slab! (w : %disagg-worker) msg)
  (let* ((host      (%disagg-worker-host w))
         (wn        (%disagg-worker-wire-node w))
         (ledger    (%disagg-worker-ledger w))
         (pol       (%disagg-worker-policy w))
         (src-did   (evolution-raw-slab-peer-did msg))
         (tag       (evolution-raw-slab-tag msg))
         (raw-bytes (evolution-raw-slab-bytes msg))
         (blen      (u8vector-length raw-bytes))
         (max-sb    (.@ pol max_slab_bytes))
         (ucan?     (.@ pol require_ucan_admission))
         (qallow?   (.@ pol allow_quarantined_route))
         (dig?      (.@ pol require_slab_digest))
         (revoked?  (and ucan? wn (ensemble-wire-did-revoked? wn src-did)))
         (peer-ok?  (or (not ledger) qallow? (gossip-peer-admitted? ledger src-did))))
    (cond
     ((or revoked? (not peer-ok?) (> blen max-sb))
      (with-completion-fifo-gate (%disagg-worker-mu w)
        (set! (%disagg-worker-slab-rejects w)
          (fx+ (%disagg-worker-slab-rejects w) 1)))
      (EnsembleWireTransport-recycle-rx-slab! host raw-bytes))
     (else
      (let-values (((pkey expected-dig) (%string-split-pipe tag)))
        (let ((actual-dig (if dig? (disagg-u8vector-digest raw-bytes) "")))
          (if (and dig? (not (equal? actual-dig expected-dig)))
            (begin
              (with-completion-fifo-gate (%disagg-worker-mu w)
                (set! (%disagg-worker-digest-rejects w)
                  (fx+ (%disagg-worker-digest-rejects w) 1)))
              (EnsembleWireTransport-recycle-rx-slab! host raw-bytes))
            (let ((copy (%copy-u8vector raw-bytes)))
              (EnsembleWireTransport-recycle-rx-slab! host raw-bytes)
              (with-completion-fifo-gate (%disagg-worker-mu w)
                (hash-put! (%disagg-worker-prefix-store w) pkey copy)
                (set! (%disagg-worker-rx-slabs w)
                  (fx+ (%disagg-worker-rx-slabs w) 1))
                (set! (%disagg-worker-rx-bytes w)
                  (fx+ (%disagg-worker-rx-bytes w) blen))
                (%check-waiters-locked! w))))))))))

(def (disagg-worker-start! (w : %disagg-worker))
  (let ((ready (make-completion 'disagg-worker-ready)))
    (let ((th
           (host-thread-spawn/name (list 'disagg-slab-worker (disagg-worker-did w))
             (lambda ()
               (ActorHost-register!
                 (EnsembleWireTransport-actor-host (%disagg-worker-host w))
                 +disagg-slab-actor-name+)
               (with-completion-fifo-gate (%disagg-worker-mu w)
                 (set! (%disagg-worker-running? w) #t))
               (completion-post! ready #t)
               (let loop ()
                 (let ((msg (host-thread-receive)))
                   (cond
                    ((and (pair? msg) (eq? (car msg) 'stop))
                     (with-completion-fifo-gate (%disagg-worker-mu w)
                       (set! (%disagg-worker-running? w) #f))
                     (when (cdr msg)
                       (completion-post! (cdr msg) #t)))
                    ((evolution-raw-slab-message? msg)
                     (with-catch
                       (lambda (e)
                         (display "[disagg-cluster] inbound raw slab handler error: " (host-console-error-port))
                         (display-exception e (host-console-error-port)))
                       (lambda () (%handle-inbound-raw-slab! w msg)))
                     (loop))
                    (else (loop)))))))))
      (with-completion-fifo-gate (%disagg-worker-mu w)
        (set! (%disagg-worker-actor-thread w) th))
      (completion-wait! ready)
      th)))

(def (disagg-worker-stop! (w : %disagg-worker))
  (let ((th (with-completion-fifo-gate (%disagg-worker-mu w)
              (let ((cur (%disagg-worker-actor-thread w)))
                (set! (%disagg-worker-actor-thread w) #f)
                cur))))
    (when th
      (let ((done (make-completion 'disagg-worker-stop)))
        (with-catch %disagg-cluster-record-fault! (lambda () (host-thread-send th (cons 'stop done))))
        (with-catch %disagg-cluster-record-fault! (lambda () (completion-wait! done)))))))

(def (disagg-worker-connect-data! (w : %disagg-worker) (peer-did : :string) (lane-addrs : :list))
  (EnsembleWireTransport-connect-data! (%disagg-worker-host w) peer-did lane-addrs))

(def (%make-handoff-report ok? tdid sid ssent bsent sskip bsave dskip? rsn)
  (validate DisaggSlabHandoffReport
            (.o ok:            ok?
                target_did:    tdid
                stream_id:     sid
                slabs_sent:    ssent
                bytes_sent:    bsent
                slabs_skipped: sskip
                bytes_saved:   bsave
                delta_skipped: dskip?
                reason:        rsn)))

(def (disagg-handoff-state-slabs! (sender : %disagg-worker)
                                  (target-did : :string)
                                  (stream-id : :fixnum)
                                  prefix-slabs
                                  target-warm-keys: (target-warm-keys '())
                                  policy: (policy #f))
  (let* ((pol     (or policy (%disagg-worker-policy sender)))
         (wn      (%disagg-worker-wire-node sender))
         (ledger  (%disagg-worker-ledger sender))
         (host    (%disagg-worker-host sender))
         (max-sb  (.@ pol max_slab_bytes))
         (ucan?   (.@ pol require_ucan_admission))
         (qallow? (.@ pol allow_quarantined_route))
         (dig?    (.@ pol require_slab_digest))
         (pt      (make-prompt-token 'disagg-handoff-gate)))
    (call-with-control-prompt pt
      (lambda ()
        (when (and ucan? wn (ensemble-wire-did-revoked? wn target-did))
          (abort-to-control-prompt pt
            (%make-handoff-report #f target-did stream-id 0 0 0 0 #f
                                  "target-did-ucan-revoked")))
        (when (and ledger (not qallow?) (not (gossip-peer-admitted? ledger target-did)))
          (abort-to-control-prompt pt
            (%make-handoff-report #f target-did stream-id 0 0 0 0 #f
                                  "target-peer-quarantined")))
        (let lp ((xs prefix-slabs)
                 (idx 0)
                 (sent 0)
                 (bsent 0)
                 (skipped 0)
                 (bsaved 0))
          (if (null? xs)
            (begin
              (when (fx> sent 0)
                (with-completion-fifo-gate (%disagg-worker-mu sender)
                  (set! (%disagg-worker-tx-slabs sender)
                    (fx+ (%disagg-worker-tx-slabs sender) sent))
                  (set! (%disagg-worker-tx-bytes sender)
                    (fx+ (%disagg-worker-tx-bytes sender) bsent))))
              (%make-handoff-report #t target-did stream-id sent bsent skipped bsaved
                                    (fx= sent 0)
                                    (if (fx= sent 0)
                                      "full-warm-prefix-hit-zero-bytes"
                                      "bit31-raw-slab-delta-handoff-ok")))
            (let* ((entry (car xs))
                   (pkey  (car entry))
                   (bytes (cdr entry))
                   (blen  (u8vector-length bytes)))
              (when (> blen max-sb)
                (abort-to-control-prompt pt
                  (%make-handoff-report #f target-did stream-id sent bsent skipped bsaved #f
                                        "slab-exceeds-max-bytes")))
              (if (%list-contains-string? target-warm-keys pkey)
                (lp (cdr xs) (fx+ idx 1) sent bsent (fx+ skipped 1) (fx+ bsaved blen))
                (let ((tag (if dig?
                             (string-append pkey "|" (disagg-u8vector-digest bytes))
                             pkey)))
                  (EnsembleWireTransport-send-raw-slab!
                    host target-did +disagg-slab-actor-name+ tag stream-id idx bytes)
                  (lp (cdr xs) (fx+ idx 1) (fx+ sent 1) (fx+ bsent blen) skipped bsaved)))))))
      (lambda (v) v))))

;; ============================================================================
;; 7. Closed-Loop Telemetry -> Domain 8 Auto-Evolution + Lineage Promotion
;; ============================================================================

(def (disagg-evolve-from-handoffs! handoff-reports
                                   registry: (registry #f)
                                   target-id: (target-id "disagg-cluster-default")
                                   snapshot-path: (snap-path (runtime-scratch-path "evolution_disagg_closed_loop.json")))
  (let-values (((total-skipped total-sent)
                (let lp ((rs handoff-reports) (sk 0) (sn 0))
                  (if (null? rs)
                    (values sk sn)
                    (let ((r (car rs)))
                      (lp (cdr rs)
                          (fx+ sk (.@ r slabs_skipped))
                          (fx+ sn (.@ r slabs_sent))))))))
    (let* ((total    (max 1 (fx+ total-skipped total-sent)))
           (warm-pct (quotient (* total-skipped 100) total)))
      (let-values (((summary champ history)
                    (evolution-evolve-disagg-policy!
                      warm-hit-pct: warm-pct
                      snapshot-path: snap-path)))
        (when registry
          (lineage-registry-record-promotion!
            registry target-id champ
            speedup-milli: (.@ summary champion_speedup_milli)
            accept-pct:    (.@ summary champion_accept_pct)
            parity-pct:    100
            drift-ppm:     0
            origin:        "disagg-closed-loop-evolve"
            snapshot-path: snap-path))
        (values summary champ history)))))
