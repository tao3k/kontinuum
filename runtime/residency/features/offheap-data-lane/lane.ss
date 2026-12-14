;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Actor-Fanout Striped TCP + OpenSSL 3 Encrypt-then-MAC AEAD Data Plane
;;; (`runtime/residency/features/offheap-data-lane/lane.ss`).
;;;
;;; Control-plane DID/UCAN authentication and 32-byte session-key exchange run
;;; over Lane 0 (`:std/ensemble/network` TLS 1.3); bulk KV-slab stripes transfer
;;; across native Actor-Fanout Gerbil `:std/io` socket threads backed by
;;; `runtime/emmu-kv/offheap-tcp-lane.ss` and OpenSSL 3 `:std/crypto`.

(import :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/emmu-kv/offheap-lane-planners
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        :std/sync/atomic
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-entropy-bytes)
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))

(export offheap-aead-available?
        offheap-aead-version-num
        offheap-hkdf-selftest?
        offheap-random-bytes
        offheap-hkdf-sha256
        offheap-derive-session-key
        offheap-select-transport-tier
        make-offheap-session-key
        offheap-data-server
        offheap-data-server?
        open-offheap-data-server!
        offheap-server-ports
        offheap-server-wait-recv!
        offheap-server-stats
        close-offheap-data-server!
        offheap-data-client
        offheap-data-client?
        connect-offheap-data-client!
        offheap-client-send-batch!
        offheap-client-flush!
        offheap-client-stats
        close-offheap-data-client!
        ;; H17 single-flight C11 helpers & H16a pluggable transport ABI
        single-flight-decode-flags
        single-flight-eligible?
        single-flight-valid-retraction?
        single-flight-compute-key
        +tp-reject-no-aead+
        +tp-shm-batch+
        +tp-rdma-tb5+
        +tp-io-uring-ktls+
        +tp-posix-tcp-aead+
        +tp-mtls-bit31+
        offheap-probe-transport-caps
        offheap-select-transport-driver
        offheap-transport-driver-name
        ;; H19 algebraic speculative memo-tree & H20a attention-sink KV paging
        +smt-max-draft+
        spec-memo-index
        spec-memo-index?
        open-spec-memo-index!
        close-spec-memo-index!
        spec-memo-record!
        spec-memo-graft!
        spec-memo-graft-into!
        spec-memo-graft-batch!
        spec-memo-retract!
        spec-memo-stats
        spec-memo-choose-draft-len
        spec-memo-verify-greedy-count
        kv-plan-sink-paging
        ;; M1/M2/M3a platform topology, Mach QoS, H21 compaction & H22 cascade
        +lane-hot-p-core+
        +lane-bg-e-core+
        +lane-all-async+
        +cascade-local-exec+
        +cascade-single-flight+
        +cascade-memo-graft+
        +cascade-prefix-route+
        +cascade-branch-steal+
        platform-name
        silicon-align-up
        silicon-probe-topo-u64
        silicon-choose-lane-workers-u64
        silicon-apply-lane-qos!
        silicon-current-qos-class
        h21-compact-draft-raw!
        h21-compact-into!
        h21-verify-compacted-count
        h22-select-cascade-stage
        ;; Dual L2 cluster, 16KiB bytesNoCopy, M5b page buf, M8/M10/M11 pure planners
        m4-partition-dual-cluster
        m4-pick-cluster-cursor
        m5-bytes-nocopy-eligible?
        m8-triple-overlap-wave-ns
        m10-select-active-workers
        m5b-alloc-page-buf!
        m5b-free-page-buf!
        m8-overlap-saved-ns
        m11-staging-slot
        m11-slots-disjoint?)

(def (offheap-aead-available?) => :boolean
  (tcp-aead-available?))

(def (offheap-aead-version-num)
  (tcp-aead-version-num))

(def (offheap-hkdf-selftest?) => :boolean
  (fx= (oh-hkdf-selftest-pure) 1))

(def (offheap-random-bytes (len : :fixnum)) => :u8vector
  (when (fx< len 0) (error "negative random length" len))
  (if (fx= len 0) (make-u8vector 0) (host-entropy-bytes len)))

(def (offheap-hkdf-sha256 (salt : :u8vector) (ikm : :u8vector)
                          (info : :u8vector) (okm-len : :fixnum)) => :u8vector
  (let ((okm (make-u8vector okm-len)))
    (unless (fx= (oh-hkdf-sha256-pure! salt ikm info okm okm-len) 1)
      (error "kont_oh_hkdf_sha256 failed" okm-len))
    okm))

;; Derive domain-separated 32-byte AES-256-GCM key bound to DIDs, nonces & rekey epoch.
(def (offheap-derive-session-key (shared-secret : :u8vector) rekey-epoch
                                 (client-did : :string) (server-did : :string)
                                 (client-nonce : :u8vector) (server-nonce : :u8vector))
  => :u8vector
  (let ((k (make-u8vector 32)))
    (unless (fx= (oh-derive-session-key-pure! shared-secret rekey-epoch
                                               client-did server-did
                                               client-nonce server-nonce k) 1)
      (error "kont_oh_derive_session_key failed" rekey-epoch client-did server-did))
    k))

;; CBMC-verified 3-tier transport selector (`SHM > H8 AEAD > Bit-31 mTLS`).
(def (offheap-select-transport-tier (shm-ok? : :boolean) (oh-ok? : :boolean)
                                    (oh-aead? : :boolean) (mtls-ok? : :boolean)
                                    (require-aead? : :boolean) (payload-bytes : :fixnum)
                                    (slab-count : :fixnum := 1)) => :symbol
  (let ((code (oh-select-tier-pure (if shm-ok? 1 0) (if oh-ok? 1 0)
                                     (if oh-aead? 1 0) (if mtls-ok? 1 0)
                                     (if require-aead? 1 0) payload-bytes slab-count)))
    (cond ((fx= code 1) 'shm-batch)
          ((fx= code 2) 'offheap-aead)
          ((fx= code 3) 'mtls-bit31)
          ((fx= code 4) 'offheap-raw)
          (else 'reject-no-aead))))

;; Generate a deterministic/seeded 32-byte test key or wrap caller-supplied 32B key.
(def (make-offheap-session-key (seed : :fixnum := #x5a)) => :u8vector
  (let ((k (make-u8vector 32)))
    (let lp ((i 0))
      (when (fx< i 32)
        (u8vector-set! k i (fxand (fx+ (fx* i 73) (fxxor seed (fx* i 19))) #xff))
        (lp (fx+ i 1))))
    k))

(defstruct offheap-data-server
  ((ptr      : :t)
   (n-lanes  : :fixnum)
   (ports    : :list)
   (aead?    : :boolean)
   (closed-b : :t))
  final: #t)

(def (open-offheap-data-server! (dst-ring : shm-slab-ring)
                                bind-ip: (bind-ip : :string := (host-default-loopback-address))
                                lanes: (n-lanes : :fixnum := 4)
                                key32: (key32 : :u8vector := (make-u8vector 0))
                                require-aead?: (req-aead? : :boolean := #t)
                                require-0ulp?: (req-0ulp? : :boolean := #t)
                                auto-recycle-rx?: (auto-rec? : :boolean := #f))
  => offheap-data-server
  (let ((ptr (open-tcp-data-server! (shm-slab-ring-ptr dst-ring)
                                    bind-ip n-lanes key32 req-aead? req-0ulp? auto-rec?)))
    (unless ptr
      (error "open-offheap-data-server! failed (check key32=32B / bind-ip)"
             bind-ip n-lanes req-aead?))
    (make-offheap-data-server ptr n-lanes (tcp-server-ports ptr) req-aead? (make-atomic-fxbox 0))))

(def (offheap-server-ports (s : offheap-data-server)) => :list s.ports)

(def (offheap-server-wait-recv! (s : offheap-data-server) target-count
                                timeout-ms: (timeout-ms : :fixnum := 10000)) => :boolean
  (when (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 1)
    (error "offheap-data-server already closed"))
  (tcp-server-wait-recv! s.ptr target-count timeout-ms))

(def (offheap-server-stats (s : offheap-data-server)) => :list
  (if (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
    (tcp-server-stats s.ptr)
    `((n-lanes . ,s.n-lanes)
      (aead . ,s.aead?)
      (recv-slabs . 0)
      (recv-bytes . 0)
      (auth-failures . 0)
      (digest-failures . 0)
      (io-errors . 0))))

(def (close-offheap-data-server! (s : offheap-data-server)) => :void
  (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
    (close-tcp-data-server! s.ptr))
  (void))

(defstruct offheap-data-client
  ((ptr      : :t)
   (n-lanes  : :fixnum)
   (aead?    : :boolean)
   (closed-b : :t))
  final: #t)

(def (connect-offheap-data-client! (src-ring : shm-slab-ring) (ports : :list)
                                   host-ip: (host-ip : :string := (host-default-loopback-address))
                                   key32: (key32 : :u8vector := (make-u8vector 0))
                                   use-aead?: (use-aead? : :boolean := #t)
                                   compute-0ulp?: (cmp-0ulp? : :boolean := #t))
  => offheap-data-client
  (let* ((nl (length ports))
         (ptr (connect-tcp-data-client! (shm-slab-ring-ptr src-ring) ports host-ip
                                        key32 use-aead? cmp-0ulp?)))
    (unless ptr
      (error "connect-offheap-data-client! failed" host-ip ports use-aead?))
    (make-offheap-data-client ptr nl use-aead? (make-atomic-fxbox 0))))

(def (offheap-client-send-batch! (c : offheap-data-client) (count : :fixnum) entries-u64
                                 stream-id: (stream-id : :fixnum := 1)
                                 auto-recycle?: (auto-rec? : :boolean := #t)) => :fixnum
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "offheap-data-client already closed"))
  (tcp-client-send-batch! c.ptr count entries-u64 stream-id
                          (if auto-rec? +shm-unpin-recycle+ +shm-unpin-only+)))

(def (offheap-client-flush! (c : offheap-data-client)
                            timeout-ms: (timeout-ms : :fixnum := 10000)) => :boolean
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "offheap-data-client already closed"))
  (tcp-client-flush! c.ptr timeout-ms))

(def (offheap-client-stats (c : offheap-data-client)) => :list
  (if (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0)
    (tcp-client-stats c.ptr)
    `((n-lanes . ,c.n-lanes)
      (aead . ,c.aead?)
      (sent-slabs . 0)
      (sent-bytes . 0)
      (tx-errors . 0)
      (unpinned-slabs . 0))))

(def (close-offheap-data-client! (c : offheap-data-client)) => :void
  (when (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)
    (close-tcp-data-client! c.ptr))
  (void))

;; --- Lever H17: Single-Flight Key & Eligibility C11 Helpers ---

(def (single-flight-decode-flags (audit-0ulp? : :boolean) (deterministic? : :boolean)
                                 (temp-bits16 : :fixnum := 0)) => :fixnum
  (:- (sf-make-decode-flags-pure (if audit-0ulp? 1 0) (if deterministic? 1 0) temp-bits16)
      :fixnum))

(def (single-flight-eligible? (opaque-top? : :boolean) (deterministic? : :boolean)) => :boolean
  (fx= (sf-eligible-pure (if opaque-top? 1 0) (if deterministic? 1 0)) 1))

(def (single-flight-valid-retraction? zone-mask fact-kt dirty-mask max-valid-kt) => :boolean
  (fx= (sf-valid-retraction-pure zone-mask fact-kt dirty-mask max-valid-kt) 1))

(def (single-flight-compute-key (zone-root32 : :u8vector) edb-digest model-digest
                                (quant-mode : :fixnum)
                                audit-0ulp?: (audit? : :boolean := #t)
                                deterministic?: (det? : :boolean := #t)
                                temp-bits16: (tb : :fixnum := 0)
                                seed: (seed 0)
                                fact-kt: (fkt 0)
                                out-u8: (out-opt :? :t := #f)) => :u8vector
  (let ((out (or out-opt (make-u8vector 32)))
        (df  (single-flight-decode-flags audit? det? tb)))
    (unless (fx= (sf-compute-key! zone-root32 edb-digest model-digest quant-mode
                                        df seed fkt out) 1)
      (error "kont_sf_compute_key failed"))
    (:- out :u8vector)))

;; --- Lever H16a: Pluggable Kernel-Bypass Transport ABI ---

(def +tp-reject-no-aead+ 0)
(def +tp-shm-batch+      1)
(def +tp-rdma-tb5+       2)
(def +tp-io-uring-ktls+  3)
(def +tp-posix-tcp-aead+ 4)
(def +tp-mtls-bit31+     5)

;; Returns 12-entry s32vector `[rdma(4), iou(4), tcp(4)]` of `(present, prov, kat, aead)`.
(def (offheap-probe-transport-caps)
  (let ((v (make-s32vector 12 0)))
    (tp-probe-host-caps! v (tcp-aead-available?))
    v))

(def (offheap-select-transport-driver (shm-ok? : :boolean) (require-aead? : :boolean)
                                      caps-s32 (mtls-ok? : :boolean)
                                      (payload-bytes : :fixnum)
                                      (slab-count : :fixnum := 1)) => :fixnum
  (:- (tp-select-driver (if shm-ok? 1 0) (if require-aead? 1 0)
                               caps-s32 (if mtls-ok? 1 0) payload-bytes slab-count)
      :fixnum))

(def (offheap-transport-driver-name (driver-id : :fixnum)) => :string
  (tp-driver-name driver-id))

;; --- Lever H19 & H20a: Algebraic Speculative Memo-Tree & Sink KV Paging ---

(def +smt-max-draft+ 63)

(defstruct spec-memo-index
  ((ptr      : :t)
   (closed-b : :t))
  final: #t)

(def (%assert-open-smt (x : spec-memo-index))
  (when (fx= (atomic-fxbox-ref x.closed-b (memory-order acquire)) 1)
    (error "spec-memo-index already closed"))
  x.ptr)

(def (open-spec-memo-index! cap-traces: (cap : :fixnum := 256)
                            max-trace-len: (mlen : :fixnum := 512)) => spec-memo-index
  (let ((p (smt-create-native cap mlen)))
    (unless p (error "smt-create-native failed" cap mlen))
    (make-spec-memo-index p (make-atomic-fxbox 0))))

(def (close-spec-memo-index! (x : spec-memo-index)) => :void
  (when (fx= (atomic-fxbox-swap! x.closed-b 1 (memory-order acquire-release)) 0)
    (smt-destroy-native! x.ptr))
  (void))

(def (spec-memo-record! (x : spec-memo-index) model-digest (quant-mode : :fixnum)
                        zone-mask fact-kt toks-u32 (len : :fixnum := -1)) => :boolean
  (let ((n (if (fx< len 0) (u32vector-length toks-u32) len)))
    (fx= (smt-record-native! (%assert-open-smt x) model-digest quant-mode zone-mask fact-kt toks-u32 n) 1)))

(def (spec-memo-graft! (x : spec-memo-index) model-digest (quant-mode : :fixnum)
                       tail4-u32 (max-w : :fixnum := +smt-max-draft+)
                       (out-u32 :? :t := #f))
  (let* ((mw (fxmin (fxmax 0 max-w) +smt-max-draft+))
         (ov (or out-u32 (make-u32vector (fxmax 1 mw))))
         (got (if (fx= mw 0) 0
                (:- (smt-graft-native! (%assert-open-smt x) model-digest quant-mode tail4-u32 mw ov)
                    :fixnum))))
    (values got ov)))

;; M6a: Zero-allocation single-fixnum return.
(def (spec-memo-graft-into! (x : spec-memo-index) model-digest (quant-mode : :fixnum)
                            tail4-u32 (max-w : :fixnum) out-u32) => :fixnum
  (let ((mw (fxmin (fxmax 0 max-w) +smt-max-draft+)))
    (if (fx= mw 0) 0
      (:- (smt-graft-native! (%assert-open-smt x) model-digest quant-mode tail4-u32 mw out-u32)
          :fixnum))))

;; M9a: Batched graft (`1..256` concurrent 4-token anchors). Returns total tokens.
(def (spec-memo-graft-batch! (x : spec-memo-index) model-digest (quant-mode : :fixnum)
                             tails-4b-u32 (batch-size : :fixnum) (max-w : :fixnum)
                             out-toks-u32 out-lens-u32) => :fixnum
  (if (or (fx<= batch-size 0) (fx<= max-w 0)) 0
    (:- (smt-graft-batch-native! (%assert-open-smt x) model-digest quant-mode
                                 tails-4b-u32 batch-size (fxmin max-w +smt-max-draft+)
                                 out-toks-u32 out-lens-u32)
        :fixnum)))

(def (spec-memo-retract! (x : spec-memo-index) dirty-mask
                         (max-valid-kt #xffffffffffffffff)) => :fixnum
  (:- (smt-retract-native! (%assert-open-smt x) dirty-mask max-valid-kt) :fixnum))

(def (spec-memo-stats (x : spec-memo-index)) => :list
  (let ((out (make-u64vector 6)))
    (smt-stats-native (%assert-open-smt x) out)
    `((live-traces . ,(u64vector-ref out 0))
      (recorded-total . ,(u64vector-ref out 1))
      (lookups . ,(u64vector-ref out 2))
      (hits . ,(u64vector-ref out 3))
      (tokens-grafted . ,(u64vector-ref out 4))
      (retracted-traces . ,(u64vector-ref out 5)))))

(def (spec-memo-choose-draft-len (req-w : :fixnum) (avail : :fixnum)
                                 (is-moe? : :boolean) b-shared b-expert
                                 (uniq-exp : :fixnum) (k-exp : :fixnum)
                                 (exp-accept : :fixnum)) => :fixnum
  (:- (smt-choose-draft-len-pure req-w avail (if is-moe? 1 0) b-shared b-expert
                                   uniq-exp k-exp exp-accept)
      :fixnum))

(def (spec-memo-verify-greedy-count draft-u32 target-u32 (len : :fixnum := -1)) => :fixnum
  (let ((n (if (fx< len 0) (fxmin (u32vector-length draft-u32) (u32vector-length target-u32)) len)))
    (:- (smt-verify-greedy-pure draft-u32 target-u32 n) :fixnum)))

(def (kv-plan-sink-paging (total : :fixnum) (want-sink : :fixnum)
                          (want-tail : :fixnum) (audit-0ulp? : :boolean))
  (let ((out (make-u32vector 4)))
    (kv-plan-sink-paging-pure! total want-sink want-tail (if audit-0ulp? 1 0) out)
    (values (:- (u32vector-ref out 0) :fixnum)
            (:- (u32vector-ref out 1) :fixnum)
            (:- (u32vector-ref out 2) :fixnum)
            (:- (u32vector-ref out 3) :fixnum))))

;; --- Levers M1/M2/M3a (csrc/include/platform/) & H22 Cascade Closeout ---

(def +lane-hot-p-core+ 0)
(def +lane-bg-e-core+  1)
(def +lane-all-async+  2)

(def +cascade-local-exec+    0)
(def +cascade-single-flight+ 1)
(def +cascade-memo-graft+    2)
(def +cascade-prefix-route+  3)
(def +cascade-branch-steal+  4)

(def (platform-name) => :string
  (:- (host-platform-name) :string))

(def (silicon-align-up n align-pow2)
  (silicon-align-up-pure n align-pow2))

(def (silicon-probe-topo-u64)
  (let ((t (make-u64vector 19 0)))
    (unless (fx= (host-os-telemetry-u64! t) 1)
      (error "host-os-telemetry-u64! failed"))
    (u64vector
      (u64vector-ref t 12)                     ;; 0: phys_cpus
      (u64vector-ref t 1)                      ;; 1: pcore_count
      (u64vector-ref t 2)                      ;; 2: ecore_count
      (u64vector-ref t 13)                     ;; 3: p_cpus_per_l2
      (u64vector-ref t 14)                     ;; 4: e_cpus_per_l2
      (u64vector-ref t 7)                      ;; 5: cacheline_bytes
      (u64vector-ref t 15)                     ;; 6: page_bytes
      (* (u64vector-ref t 8) 1024)             ;; 7: p_l2_bytes
      (u64vector-ref t 16)                     ;; 8: e_l2_bytes
      (u64vector-ref t 17)                     ;; 9: p_l1d_bytes
      (u64vector-ref t 18)                     ;; 10: e_l1d_bytes
      (* (u64vector-ref t 4) 1048576))))       ;; 11: mem_bytes

(def (silicon-choose-lane-workers-u64 topo12 (lane-kind : :fixnum)
                                      (want-tasks : :fixnum) working-bytes) => :fixnum
  (:- (silicon-choose-workers-pure topo12 lane-kind want-tasks working-bytes) :fixnum))

(def (silicon-apply-lane-qos! (lane-kind : :fixnum)) => :boolean
  (fx= (host-os-silicon-lane-qos lane-kind) 1))

(def (silicon-current-qos-class) => :fixnum
  (:- (host-os-silicon-lane-qos -1) :fixnum))

(def (h21-compact-draft-raw! forced-u32 (nf : :fixnum) memo-u32 (nm : :fixnum)
                             (max-w : :fixnum) out-wave-u32 meta4-u64)
  (let ((fv (or forced-u32 (make-u32vector 0)))
        (mv (or memo-u32   (make-u32vector 0))))
    (unless (fx= (h21-compact-draft-pure! fv nf mv nm max-w out-wave-u32 meta4-u64) 1)
      (error "kont_h21_compact_draft failed" nf nm max-w))
    (values (:- (u64vector-ref meta4-u64 0) :fixnum)
            (:- (u64vector-ref meta4-u64 1) :fixnum)
            (:- (u64vector-ref meta4-u64 2) :fixnum)
            (u64vector-ref meta4-u64 3))))

(def (h21-verify-compacted-count wave-u32 target-u32 (wave-len : :fixnum)) => :fixnum
  (:- (h21-verify-compacted-pure wave-u32 target-u32 wave-len) :fixnum))

(def (h22-select-cascade-stage (sf-eligible? : :boolean) (sf-hit? : :boolean)
                               (memo-avail : :fixnum) (prompt-tokens : :fixnum)
                               (peer-match-blocks : :fixnum)
                               (victim-queue-depth : :fixnum)) => :fixnum
  (:- (h22-select-cascade-stage-pure (if sf-eligible? 1 0) (if sf-hit? 1 0)
                                       memo-avail prompt-tokens
                                       peer-match-blocks victim-queue-depth)
      :fixnum))

;; M6a: Single-fixnum zero-`##values`-boxing compaction into caller buffers.
(def (h21-compact-into! forced-u32 (nf : :fixnum) memo-u32 (nm : :fixnum)
                        (max-w : :fixnum) out-wave-u32 meta4-u64) => :fixnum
  (unless (fx= (h21-compact-draft-pure! forced-u32 nf memo-u32 nm max-w out-wave-u32 meta4-u64) 1)
    (error "kont_h21_compact_draft failed" nf nm max-w))
  (:- (u64vector-ref meta4-u64 0) :fixnum))

(def (m4-partition-dual-cluster (count : :fixnum) (workers : :fixnum)
                                (cpus-per-l2 : :fixnum := 4))
  (let ((out (make-u32vector 4 0)))
    (m4-partition-dual-cluster-pure! count workers cpus-per-l2 out)
    (values (:- (u32vector-ref out 0) :fixnum)
            (:- (u32vector-ref out 1) :fixnum)
            (:- (u32vector-ref out 2) :fixnum)
            (:- (u32vector-ref out 3) :fixnum))))

(def (m4-pick-cluster-cursor (my-cluster : :fixnum) (c0-rem : :fixnum)
                             (c1-rem : :fixnum)) => :fixnum
  (:- (m4-pick-cluster-cursor-pure my-cluster c0-rem c1-rem) :fixnum))

(def (m5-bytes-nocopy-eligible? addr byte-len hw-page-bytes) => :boolean
  (fx= (m5-bytes-nocopy-eligible-pure addr byte-len hw-page-bytes) 1))

(def (m8-triple-overlap-wave-ns gpu-ns pcore-ns ecore-ns)
  (m8-triple-overlap-ns-pure gpu-ns pcore-ns ecore-ns))

(defstruct %m5b-page-shard
  ((head : :t)
   (pad0 : :fixnum) (pad1 : :fixnum) (pad2 : :fixnum)
   (pad3 : :fixnum) (pad4 : :fixnum) (pad5 : :fixnum)
   (pad6 : :fixnum) (pad7 : :fixnum) (pad8 : :fixnum)
   (pad9 : :fixnum) (pad10 : :fixnum) (pad11 : :fixnum)
   (pad12 : :fixnum) (pad13 : :fixnum) (pad14 : :fixnum))
  final: #t)

(def +m5b-page-shards+ 16)
(def %m5b-page-dir
  (let ((v (make-vector +m5b-page-shards+ #f)))
    (let lp ((i 0))
      (when (fx< i +m5b-page-shards+)
        (vector-set! v i (make-%m5b-page-shard '() 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))
        (lp (fx+ i 1))))
    v))

(def (%m5b-shard-for addr) => %m5b-page-shard
  (let* ((h (bitwise-and (arithmetic-shift addr -12) #xffff))
         (idx (fxand (fx+ h (fxarithmetic-shift-right h 4)) (fx- +m5b-page-shards+ 1))))
    (:- (vector-ref %m5b-page-dir idx) %m5b-page-shard)))

(def (%m5b-alist-pop addr (xs : :list))
  (let lp ((cur xs) (rev '()))
    (cond
     ((null? cur) (values #f xs))
     ((= (caar cur) addr)
      (values (cdar cur) (append (reverse rev) (cdr cur))))
     (else (lp (cdr cur) (cons (car cur) rev))))))

(def (m5b-alloc-page-buf! want-bytes)
  (let ((out (make-u64vector 2 0)))
    (unless (fx= (still-arena-open "" want-bytes 2 out) 1)
      (error "m5b-alloc-page-buf! still-arena-open failed" want-bytes))
    (let* ((addr (u64vector-ref out 0))
           (aligned (u64vector-ref out 1))
           (sh (%m5b-shard-for addr))
           (entry (cons addr aligned)))
      (let cas ()
        (let ((cur (struct-atomic-ref %m5b-page-shard sh head relaxed)))
          (unless (eq? (struct-atomic-cas! %m5b-page-shard sh head cur (cons entry cur) acquire-release) cur)
            (cas))))
      (values addr aligned))))

(def (m5b-free-page-buf! addr) => :void
  (when (> addr 0)
    (let* ((sh (%m5b-shard-for addr))
           (sz (let cas ()
                 (let ((cur (struct-atomic-ref %m5b-page-shard sh head acquire)))
                   (let-values (((found rest) (%m5b-alist-pop addr (:- cur :list))))
                     (if (not found)
                       #f
                       (if (eq? (struct-atomic-cas! %m5b-page-shard sh head cur rest acquire-release) cur)
                         found
                         (cas))))))))
      (when sz
        (still-arena-close addr sz "" 0))))
  (void))

(def (m8-overlap-saved-ns gpu-ns pcore-ns ecore-ns)
  (m8-overlap-saved-ns-pure gpu-ns pcore-ns ecore-ns))

(def (m10-select-active-workers (work-units : :fixnum) (est-ns : :fixnum)
                                (p-cpus-per-l2 : :fixnum) (max-workers : :fixnum)) => :fixnum
  (:- (m10-select-active-workers-pure work-units est-ns p-cpus-per-l2 max-workers) :fixnum))

(def (m11-staging-slot wave-id) => :fixnum
  (:- (m11-staging-slot-pure wave-id) :fixnum))

(def (m11-slots-disjoint? gpu-wave pcore-wave) => :boolean
  (fx= (m11-slots-disjoint-pure gpu-wave pcore-wave) 1))
