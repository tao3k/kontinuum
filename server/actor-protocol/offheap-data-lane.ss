;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Direct C11 Off-Heap Striped TCP + OpenSSL 3 AES-256-GCM AEAD Data Plane
;;; (`server/actor-protocol/offheap-data-lane.ss`, Lever H8).
;;;
;;; Control-plane DID/UCAN authentication and 32-byte session-key exchange run
;;; over Lane 0 (`:std/ensemble/network` TLS 1.3); bulk KV-slab stripes transfer
;;; exclusively across persistent C11 `pthread` socket workers reading/writing
;;; directly against `kont_shm_slab_ring_t` pointers — ZERO Gambit GC heap bytes!
;;; Grounded in `dev/proofs/lean/ActorOffheapBioAndShmBatchSafety.lean` (8/8)
;;; and CBMC `6.11.0 --z3` (`0/113`, `3/3` negative mutants).

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-shm
        :tao3k/kontinuum/server/actor-protocol/shm-slab-lane)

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
        offheap-transport-driver-name)

(def (offheap-aead-available?) => :boolean
  (fx= (c-kont-oh-aead-available) 1))

(def (offheap-aead-version-num)
  (c-kont-oh-aead-version-num))

(def (offheap-hkdf-selftest?) => :boolean
  (fx= (c-kont-oh-hkdf-selftest) 1))

(def (offheap-random-bytes (len : :fixnum)) => :u8vector
  (when (fx< len 0) (error "negative random length" len))
  (let ((out (make-u8vector len)))
    (unless (fx= (c-kont-oh-random-bytes out len) 1)
      (error "kont_oh_random_bytes failed" len))
    out))

(def (offheap-hkdf-sha256 (salt : :u8vector) (ikm : :u8vector)
                          (info : :u8vector) (okm-len : :fixnum)) => :u8vector
  (let ((okm (make-u8vector okm-len)))
    (unless (fx= (c-kont-oh-hkdf-sha256 salt ikm info okm okm-len) 1)
      (error "kont_oh_hkdf_sha256 failed" okm-len))
    okm))

;; Derive domain-separated 32-byte AES-256-GCM key bound to DIDs, nonces & rekey epoch.
(def (offheap-derive-session-key (shared-secret : :u8vector) rekey-epoch
                                 (client-did : :string) (server-did : :string)
                                 (client-nonce : :u8vector) (server-nonce : :u8vector))
  => :u8vector
  (let ((k (make-u8vector 32)))
    (unless (fx= (c-kont-oh-derive-session-key shared-secret rekey-epoch
                                               client-did server-did
                                               client-nonce server-nonce k) 1)
      (error "kont_oh_derive_session_key failed" rekey-epoch client-did server-did))
    k))

;; CBMC-verified 3-tier transport selector (`SHM > H8 AEAD > Bit-31 mTLS`).
(def (offheap-select-transport-tier (shm-ok? : :boolean) (oh-ok? : :boolean)
                                    (oh-aead? : :boolean) (mtls-ok? : :boolean)
                                    (require-aead? : :boolean) (payload-bytes : :fixnum)
                                    (slab-count : :fixnum := 1)) => :symbol
  (let ((code (c-kont-oh-select-tier (if shm-ok? 1 0) (if oh-ok? 1 0)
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
                                bind-ip: (bind-ip : :string := "127.0.0.1")
                                lanes: (n-lanes : :fixnum := 4)
                                key32: (key32 : :u8vector := (make-u8vector 0))
                                require-aead?: (req-aead? : :boolean := #t)
                                require-0ulp?: (req-0ulp? : :boolean := #t)
                                auto-recycle-rx?: (auto-rec? : :boolean := #f))
  => offheap-data-server
  (let ((ptr (c-kont-oh-srv-create bind-ip n-lanes (shm-slab-ring-ptr dst-ring)
                                   key32 (if req-aead? 1 0)
                                   (if req-0ulp? 1 0) (if auto-rec? 1 0))))
    (unless ptr
      (error "kont_offheap_server_create failed (check key32=32B / libcrypto / bind-ip)"
             bind-ip n-lanes req-aead?))
    (let ((ports (let lp ((i 0) (acc '()))
                   (if (fx>= i n-lanes)
                     (reverse acc)
                     (lp (fx+ i 1) (cons (:- (c-kont-oh-srv-port ptr i) :fixnum) acc))))))
      (make-offheap-data-server ptr n-lanes ports req-aead? (make-atomic-fxbox 0)))))

(def (offheap-server-ports (s : offheap-data-server)) => :list s.ports)

(def (offheap-server-wait-recv! (s : offheap-data-server) target-count
                                timeout-ms: (timeout-ms : :fixnum := 10000)) => :boolean
  (when (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 1)
    (error "offheap-data-server already closed"))
  (fx= (c-kont-oh-srv-wait-recv s.ptr target-count timeout-ms) 1))

(def (offheap-server-stats (s : offheap-data-server)) => :list
  (let ((out (make-u64vector 5)))
    (when (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
      (c-kont-oh-srv-stats s.ptr out))
    `((n-lanes . ,s.n-lanes)
      (aead . ,s.aead?)
      (recv-slabs . ,(u64vector-ref out 0))
      (recv-bytes . ,(u64vector-ref out 1))
      (auth-failures . ,(u64vector-ref out 2))
      (digest-failures . ,(u64vector-ref out 3))
      (io-errors . ,(u64vector-ref out 4)))))

(def (close-offheap-data-server! (s : offheap-data-server)) => :void
  (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
    (c-kont-oh-srv-destroy s.ptr))
  (void))

(defstruct offheap-data-client
  ((ptr      : :t)
   (n-lanes  : :fixnum)
   (aead?    : :boolean)
   (closed-b : :t))
  final: #t)

(def (connect-offheap-data-client! (src-ring : shm-slab-ring) (ports : :list)
                                   host-ip: (host-ip : :string := "127.0.0.1")
                                   key32: (key32 : :u8vector := (make-u8vector 0))
                                   use-aead?: (use-aead? : :boolean := #t)
                                   compute-0ulp?: (cmp-0ulp? : :boolean := #t))
  => offheap-data-client
  (let* ((nl (length ports))
         (pv (make-u16vector nl)))
    (let lp ((i 0) (xs ports))
      (unless (null? xs)
        (u16vector-set! pv i (:- (car xs) :fixnum))
        (lp (fx+ i 1) (cdr xs))))
    (let ((ptr (c-kont-oh-cli-connect host-ip pv nl (shm-slab-ring-ptr src-ring)
                                      key32 (if use-aead? 1 0) (if cmp-0ulp? 1 0))))
      (unless ptr
        (error "kont_offheap_client_connect failed" host-ip ports use-aead?))
      (make-offheap-data-client ptr nl use-aead? (make-atomic-fxbox 0)))))

(def (offheap-client-send-batch! (c : offheap-data-client) (count : :fixnum) entries-u64
                                 stream-id: (stream-id : :fixnum := 1)
                                 auto-recycle?: (auto-rec? : :boolean := #t)) => :fixnum
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "offheap-data-client already closed"))
  (:- (c-kont-oh-cli-send-batch c.ptr count entries-u64 stream-id
                                (if auto-rec? +shm-unpin-recycle+ +shm-unpin-only+))
      :fixnum))

(def (offheap-client-flush! (c : offheap-data-client)
                            timeout-ms: (timeout-ms : :fixnum := 10000)) => :boolean
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "offheap-data-client already closed"))
  (fx= (c-kont-oh-cli-flush c.ptr timeout-ms) 1))

(def (offheap-client-stats (c : offheap-data-client)) => :list
  (let ((out (make-u64vector 4)))
    (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0)
      (c-kont-oh-cli-stats c.ptr out))
    `((n-lanes . ,c.n-lanes)
      (aead . ,c.aead?)
      (sent-slabs . ,(u64vector-ref out 0))
      (sent-bytes . ,(u64vector-ref out 1))
      (tx-errors . ,(u64vector-ref out 2))
      (unpinned-slabs . ,(u64vector-ref out 3)))))

(def (close-offheap-data-client! (c : offheap-data-client)) => :void
  (when (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)
    (c-kont-oh-cli-close c.ptr))
  (void))

;; --- Lever H17: Single-Flight Key & Eligibility C11 Helpers ---

(def (single-flight-decode-flags (audit-0ulp? : :boolean) (deterministic? : :boolean)
                                 (temp-bits16 : :fixnum := 0)) => :fixnum
  (:- (c-kont-sf-make-decode-flags (if audit-0ulp? 1 0) (if deterministic? 1 0) temp-bits16)
      :fixnum))

(def (single-flight-eligible? (opaque-top? : :boolean) (deterministic? : :boolean)) => :boolean
  (fx= (c-kont-sf-eligible (if opaque-top? 1 0) (if deterministic? 1 0)) 1))

(def (single-flight-valid-retraction? zone-mask fact-kt dirty-mask max-valid-kt) => :boolean
  (fx= (c-kont-sf-valid-retraction zone-mask fact-kt dirty-mask max-valid-kt) 1))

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
    (unless (fx= (c-kont-sf-compute-key zone-root32 edb-digest model-digest quant-mode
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
    (c-kont-tp-probe-host-caps v)
    v))

(def (offheap-select-transport-driver (shm-ok? : :boolean) (require-aead? : :boolean)
                                      caps-s32 (mtls-ok? : :boolean)
                                      (payload-bytes : :fixnum)
                                      (slab-count : :fixnum := 1)) => :fixnum
  (:- (c-kont-tp-select-driver (if shm-ok? 1 0) (if require-aead? 1 0)
                               caps-s32 (if mtls-ok? 1 0) payload-bytes slab-count)
      :fixnum))

(def (offheap-transport-driver-name (driver-id : :fixnum)) => :string
  (c-kont-tp-driver-name driver-id))
