;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Gerbil-Scheme Runtime Feature:
;;;   Federated EMMU Merkle Prefix Bloom Inventory Gossip,
;;;   Zero-False-Negative Hot-Prefix Discovery & Bounded Read-Only Replica Prewarm
;;;   (Runtime.emmu +federated-bloom-inventory).
;;;
;;; Architectural & ORG Law Alignment:
;;;   - Synchronized with `docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org`
;;;     and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;   - 100% Pure Gerbil-Scheme: ZERO C files, ZERO C headers, ZERO FFI imports.
;;;   - Hot-path 256-bit Bloom filter uses 8 x 32-bit unboxed Gambit fixnum words
;;;     (`u32vector`) compiled natively under `(declare (block) ...)` while remaining
;;;     continuation-transparent and multicore POO-sealed.
;;;   - Cryptographic gossip seals use pure Gerbil-Scheme FIPS 180-4 SHA-256
;;;     (single-decode path, ZERO OpenSSL, ZERO FFI).
;;;   - ZERO external sibling static imports, ZERO env-var reads, policy_bits == 0.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object object?)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode hex-decode-fixed)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u32-be u8-put-u32-be! u8-put-u64-be! u8-put-ascii!)
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address) :std/sync/atomic)

(export
  +fbi-caps-all+
  +fbi-bloom-words+
  +fbi-bloom-bits+
  +fbi-bloom-probes+
  +fbi-max-prefix-count+
  +fbi-max-ttl-ms+
  +fbi-max-prewarm-blocks+
  +fbi-empty-bloom-hex+
  substrate-federated-bloom-capabilities
  substrate-has-federated-bloom-inventory?
  emmu-bloom-make-empty
  emmu-bloom-empty-hex
  emmu-bloom-probe-bit
  emmu-bloom-insert-u32v!
  emmu-bloom-contains-u32v?
  emmu-bloom-merge-or-u32v!
  emmu-bloom-popcount-u32v
  emmu-bloom-overlap-u32v
  emmu-bloom-hex->u32v
  emmu-bloom-u32v->hex
  emmu-bloom-insert-prefix
  emmu-bloom-contains-prefix?
  emmu-bloom-merge-or
  emmu-bloom-overlap-bits
  emmu-bloom-popcount-bits
  compute-emmu-gossip-seal
  verify-emmu-gossip-seal?
  emmu-admit-gossip-digest
  emmu-plan-replica-prewarm
  make-federated-bloom-inventory-mesh
  federated-bloom-inventory-mesh?
  federated-bloom-mesh-node-id
  federated-bloom-mesh-cluster-id
  federated-bloom-mesh-register-local-prefix!
  federated-bloom-mesh-local-digest
  federated-bloom-mesh-ingest-gossip!
  federated-bloom-mesh-discover-peers
  federated-bloom-mesh-plan-prewarm!
  federated-bloom-mesh-commit-replica-prefix!
  federated-bloom-mesh-telemetry
  FederatedBloomInventoryContract.
  federated-bloom-inventory-sealed?
  federated-bloom-inventory-fault-count
  reset-federated-bloom-inventory-fault-count!)
(def *federated-bloom-inventory-fault-count* (make-atomic-fxbox 0)) (def (federated-bloom-inventory-fault-count) => :fixnum (atomic-fxbox-ref *federated-bloom-inventory-fault-count* (memory-order acquire))) (def (reset-federated-bloom-inventory-fault-count!) => :void (atomic-fxbox-set! *federated-bloom-inventory-fault-count* 0 (memory-order release)) (void)) (def (%federated-bloom-inventory-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *federated-bloom-inventory-fault-count* 1 (memory-order relaxed)) #f)

(def +fbi-caps-all+ 31)
(def +fbi-bloom-words+ 8)
(def +fbi-bloom-bits+ 256)
(def +fbi-bloom-probes+ 4)
(def +fbi-max-prefix-count+ 65536)
(def +fbi-max-ttl-ms+ 3600000)
(def +fbi-max-prewarm-blocks+ 64)
(def +fbi-empty-bloom-hex+
  "0000000000000000000000000000000000000000000000000000000000000000")

;;; -------------------------------------------------------------------------
;;; 1. Pure AOT-Compiled Fixnum 256-bit Merkle Prefix Bloom Core (8 x u32)
;;;    On 64-bit ARM64 Gambit-Multicore, every 32-bit unsigned word fits strictly
;;;    inside a 61-bit unboxed fixnum -> zero heap bignums, zero FFI overhead.
;;; -------------------------------------------------------------------------

(def (substrate-federated-bloom-capabilities)
  +fbi-caps-all+)

(def (substrate-has-federated-bloom-inventory?)
  (= (substrate-federated-bloom-capabilities) +fbi-caps-all+))

(def (%clamp-u32 v)
  (cond
   ((not (integer? v)) 0)
   ((< v 0) 0)
   ((> v 4294967295) 4294967295)
   (else v)))

(def (%clamp-u64 v)
  (cond
   ((not (integer? v)) 0)
   ((< v 0) 0)
   (else v)))

(def (emmu-bloom-make-empty)
  (make-u32vector 8 0))

(def (emmu-bloom-empty-hex)
  +fbi-empty-bloom-hex+)

(def (emmu-bloom-probe-bit hash-hi hash-lo probe-idx)
  (let* ((hi (%clamp-u32 hash-hi))
         (lo (%clamp-u32 hash-lo))
         (pi (fxand (%clamp-u32 probe-idx) 3))
         (shift (fx* pi 8))
         (mixed (fx+ (fxxor lo (fxarithmetic-shift-right hi shift))
                     (fx* pi 37))))
    (fxand mixed 255)))

(def (emmu-bloom-insert-u32v! vec hash-hi hash-lo)
  (let ((hi (%clamp-u32 hash-hi))
        (lo (%clamp-u32 hash-lo)))
    (let lp ((i 0))
      (when (fx< i 4)
        (let* ((bit (emmu-bloom-probe-bit hi lo i))
               (widx (fxarithmetic-shift-right bit 5))
               (boff (fxand bit 31))
               (mask (fxarithmetic-shift-left 1 boff))
               (cur (u32vector-ref vec widx)))
          (u32vector-set! vec widx (fxior cur mask)))
        (lp (fx+ i 1))))
    vec))

(def (emmu-bloom-contains-u32v? vec hash-hi hash-lo)
  (let ((hi (%clamp-u32 hash-hi))
        (lo (%clamp-u32 hash-lo)))
    (let lp ((i 0))
      (cond
       ((fx>= i 4) #t)
       (else
        (let* ((bit (emmu-bloom-probe-bit hi lo i))
               (widx (fxarithmetic-shift-right bit 5))
               (boff (fxand bit 31))
               (cur (u32vector-ref vec widx)))
          (if (fx= (fxand (fxarithmetic-shift-right cur boff) 1) 0)
            #f
            (lp (fx+ i 1)))))))))

(def (emmu-bloom-merge-or-u32v! dst a b)
  (let lp ((i 0))
    (when (fx< i 8)
      (u32vector-set! dst i (fxior (u32vector-ref a i) (u32vector-ref b i)))
      (lp (fx+ i 1))))
  dst)

(def (emmu-bloom-popcount-u32v vec)
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8)
      acc
      (lp (fx+ i 1) (fx+ acc (fxbit-count (u32vector-ref vec i)))))))

(def (emmu-bloom-overlap-u32v a b)
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8)
      acc
      (lp (fx+ i 1)
          (fx+ acc (fxbit-count (fxand (u32vector-ref a i) (u32vector-ref b i))))))))

(def (emmu-bloom-hex->u32v hex-str)
  (let ((bv (hex-decode-fixed hex-str 32)))
    (and bv
         (let ((vec (make-u32vector 8 0)))
           (do ((wi 0 (fx+ wi 1))) ((fx>= wi 8) vec)
             (u32vector-set! vec wi (u8-ref-u32-be bv (fx* wi 4))))))))

(def (emmu-bloom-u32v->hex vec)
  (let ((bv (make-u8vector 32 0)))
    (do ((wi 0 (fx+ wi 1))) ((fx>= wi 8) (hex-encode bv))
      (u8-put-u32-be! bv (fx* wi 4) (u32vector-ref vec wi)))))

(def (emmu-bloom-insert-prefix bloom-hex hash-hi hash-lo)
  (let ((v (emmu-bloom-hex->u32v (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))))
    (if (not v)
      (error "emmu-bloom-insert-prefix: invalid bloom hex" bloom-hex)
      (begin
        (emmu-bloom-insert-u32v! v hash-hi hash-lo)
        (emmu-bloom-u32v->hex v)))))

(def (emmu-bloom-contains-prefix? bloom-hex hash-hi hash-lo)
  (let ((v (emmu-bloom-hex->u32v (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))))
    (and v (emmu-bloom-contains-u32v? v hash-hi hash-lo))))

(def (emmu-bloom-merge-or a-hex b-hex)
  (let ((va (emmu-bloom-hex->u32v (if (string? a-hex) a-hex +fbi-empty-bloom-hex+)))
        (vb (emmu-bloom-hex->u32v (if (string? b-hex) b-hex +fbi-empty-bloom-hex+))))
    (if (or (not va) (not vb))
      (error "emmu-bloom-merge-or: invalid bloom hex")
      (let ((dst (make-u32vector 8 0)))
        (emmu-bloom-merge-or-u32v! dst va vb)
        (emmu-bloom-u32v->hex dst)))))

(def (emmu-bloom-overlap-bits a-hex b-hex)
  (let ((va (emmu-bloom-hex->u32v (if (string? a-hex) a-hex +fbi-empty-bloom-hex+)))
        (vb (emmu-bloom-hex->u32v (if (string? b-hex) b-hex +fbi-empty-bloom-hex+))))
    (if (and va vb) (emmu-bloom-overlap-u32v va vb) 0)))

(def (emmu-bloom-popcount-bits bloom-hex)
  (let ((v (emmu-bloom-hex->u32v (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))))
    (if v (emmu-bloom-popcount-u32v v) 0)))

;;; -------------------------------------------------------------------------
;;; 2. Domain-Separated Pure Gerbil-Scheme FIPS 180-4 SHA-256 Gossip Seal
;;;    Single-decode hot path; zero C, zero FFI, zero OpenSSL.
;;; -------------------------------------------------------------------------

(def (%compute-emmu-gossip-seal-u32v
       cluster-id node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms bvec)
  (let* ((cid (if (string? cluster-id) cluster-id ""))
         (nid (if (string? node-id) node-id ""))
         (dom "KONT-FBI-GOSSIP-SEAL-V1")
         (dlen (string-length dom))
         (clen (string-length cid))
         (nlen (string-length nid))
         ;; dom + len(cid)+cid + len(nid)+nid + 4*u32 + u64 + 8*u32 (bloom)
         (total (fx+ dlen 4 clen 4 nlen 16 8 32))
         (in (make-u8vector total 0))
         (pos (u8-put-ascii! in 0 dom)))
    (u8-put-u32-be! in pos clen)
    (set! pos (u8-put-ascii! in (fx+ pos 4) cid))
    (u8-put-u32-be! in pos nlen)
    (set! pos (u8-put-ascii! in (fx+ pos 4) nid))
    (u8-put-u32-be! in pos (%clamp-u32 tenant-domain))
    (u8-put-u32-be! in (fx+ pos 4) (%clamp-u32 inventory-epoch))
    (u8-put-u32-be! in (fx+ pos 8) (%clamp-u32 prefix-count))
    (u8-put-u32-be! in (fx+ pos 12) (%clamp-u32 ttl-ms))
    (u8-put-u64-be! in (fx+ pos 16) (%clamp-u64 sent-ms))
    (set! pos (fx+ pos 24))
    (let lp ((wi 0))
      (when (fx< wi 8)
        (u8-put-u32-be! in (fx+ pos (fx* wi 4)) (u32vector-ref bvec wi))
        (lp (fx+ wi 1))))
    (hex-encode (host-crypto-sha256 in))))

(def (compute-emmu-gossip-seal
       cluster-id node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms bloom-hex)
  (let* ((bhex (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))
         (bvec (emmu-bloom-hex->u32v bhex)))
    (if (not bvec)
      (error "compute-emmu-gossip-seal: invalid bloom hex" bhex)
      (%compute-emmu-gossip-seal-u32v
        cluster-id node-id tenant-domain inventory-epoch
        prefix-count ttl-ms sent-ms bvec))))

(def (verify-emmu-gossip-seal?
       cluster-id node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms bloom-hex claimed-hex)
  (let ((bvec (and (string? claimed-hex)
                   (fx= (string-length claimed-hex) 64)
                   (string? bloom-hex)
                   (emmu-bloom-hex->u32v bloom-hex))))
    (if (not bvec)
      #f
      (let ((expected (%compute-emmu-gossip-seal-u32v
                        cluster-id node-id tenant-domain inventory-epoch
                        prefix-count ttl-ms sent-ms bvec)))
        ;; Constant-time comparison across all 64 hex bytes
        (let lp ((i 0) (diff 0))
          (if (fx>= i 64)
            (fx= diff 0)
            (lp (fx+ i 1)
                (fxior diff
                       (fxxor (char->integer (string-ref expected i))
                              (char->integer (string-ref claimed-hex i)))))))))))

;;; -------------------------------------------------------------------------
;;; 3. Pure Scheme Gossip Anti-Entropy & Bounded Prewarm Admission Engines
;;;    Exact 1-to-1 correspondence with Lean 4 EmmuFederatedBloomInventorySafety.
;;; -------------------------------------------------------------------------

(def (emmu-admit-gossip-digest
       tenant-domain inventory-epoch last-accepted-epoch
       prefix-count ttl-ms sent-ms now-ms seal-verified?
       local-bloom-hex remote-bloom-hex)
  (let* ((td (%clamp-u32 tenant-domain))
         (ep (%clamp-u32 inventory-epoch))
         (lep (%clamp-u32 last-accepted-epoch))
         (pc (%clamp-u32 prefix-count))
         (ttl (%clamp-u32 ttl-ms))
         (sms (%clamp-u64 sent-ms))
         (nms (%clamp-u64 now-ms))
         (vloc (emmu-bloom-hex->u32v local-bloom-hex))
         (vrem (emmu-bloom-hex->u32v remote-bloom-hex)))
    (cond
     ((= td 0)
      (list (cons 'http-status 403) (cons 'status-code 1) (cons 'status 'zero-tenant)
            (cons 'admitted #f) (cons 'overlap-bits 0) (cons 'union-bits 0)
            (cons 'new-bits 0) (cons 'next-epoch lep)
            (cons 'merged-bloom-hex local-bloom-hex) (cons 'policy-bits 0)))
     ((or (not vloc) (not vrem)
          (= ep 0) (> pc +fbi-max-prefix-count+)
          (= ttl 0) (> ttl +fbi-max-ttl-ms+))
      (list (cons 'http-status 400) (cons 'status-code 2) (cons 'status 'invalid-bounds)
            (cons 'admitted #f) (cons 'overlap-bits 0) (cons 'union-bits 0)
            (cons 'new-bits 0) (cons 'next-epoch lep)
            (cons 'merged-bloom-hex local-bloom-hex) (cons 'policy-bits 0)))
     ((not seal-verified?)
      (list (cons 'http-status 422) (cons 'status-code 3) (cons 'status 'tampered-seal)
            (cons 'admitted #f) (cons 'overlap-bits 0) (cons 'union-bits 0)
            (cons 'new-bits 0) (cons 'next-epoch lep)
            (cons 'merged-bloom-hex local-bloom-hex) (cons 'policy-bits 0)))
     ((<= ep lep)
      (list (cons 'http-status 409) (cons 'status-code 4) (cons 'status 'stale-epoch)
            (cons 'admitted #f) (cons 'overlap-bits 0) (cons 'union-bits 0)
            (cons 'new-bits 0) (cons 'next-epoch lep)
            (cons 'merged-bloom-hex local-bloom-hex) (cons 'policy-bits 0)))
     ((or (< nms sms) (> (- nms sms) ttl))
      (list (cons 'http-status 410) (cons 'status-code 5) (cons 'status 'expired-ttl)
            (cons 'admitted #f) (cons 'overlap-bits 0) (cons 'union-bits 0)
            (cons 'new-bits 0) (cons 'next-epoch lep)
            (cons 'merged-bloom-hex local-bloom-hex) (cons 'policy-bits 0)))
     (else
      (let* ((vmrg (make-u32vector 8 0))
             (_ (emmu-bloom-merge-or-u32v! vmrg vloc vrem))
             (loc-bits (emmu-bloom-popcount-u32v vloc))
             (ov-bits (emmu-bloom-overlap-u32v vloc vrem))
             (un-bits (emmu-bloom-popcount-u32v vmrg))
             (new-bits (if (fx>= un-bits loc-bits) (fx- un-bits loc-bits) 0)))
        (list (cons 'http-status 200)
              (cons 'status-code 0)
              (cons 'status 'admitted)
              (cons 'admitted #t)
              (cons 'overlap-bits ov-bits)
              (cons 'union-bits un-bits)
              (cons 'new-bits new-bits)
              (cons 'next-epoch ep)
              (cons 'merged-bloom-hex (emmu-bloom-u32v->hex vmrg))
              (cons 'policy-bits 0)))))))

(def (emmu-plan-replica-prewarm
       tenant-domain hit-count hot-hit-threshold
       requested-blocks max-prewarm-blocks
       target-free-kv-blocks min-reserve-kv-blocks
       bloom-already-resident? target-draining? target-circuit-open?)
  (let* ((td (%clamp-u32 tenant-domain))
         (hc (%clamp-u32 hit-count))
         (ht (%clamp-u32 hot-hit-threshold))
         (req (%clamp-u32 requested-blocks))
         (mxb (%clamp-u32 max-prewarm-blocks))
         (free (%clamp-u32 target-free-kv-blocks))
         (resv (%clamp-u32 min-reserve-kv-blocks)))
    (cond
     ((= td 0)
      (list (cons 'http-status 403) (cons 'action-code 1) (cons 'action 'zero-tenant)
            (cons 'admitted #f) (cons 'planned-blocks 0)
            (cons 'remaining-free-blocks free) (cons 'policy-bits 0)))
     ((or (= req 0) (> req +fbi-max-prewarm-blocks+)
          (= mxb 0) (> mxb +fbi-max-prewarm-blocks+)
          (= ht 0))
      (list (cons 'http-status 400) (cons 'action-code 2) (cons 'action 'invalid-bounds)
            (cons 'admitted #f) (cons 'planned-blocks 0)
            (cons 'remaining-free-blocks free) (cons 'policy-bits 0)))
     ((or target-draining? target-circuit-open?)
      (list (cons 'http-status 503) (cons 'action-code 6) (cons 'action 'target-unavailable)
            (cons 'admitted #f) (cons 'planned-blocks 0)
            (cons 'remaining-free-blocks free) (cons 'policy-bits 0)))
     (bloom-already-resident?
      (list (cons 'http-status 200) (cons 'action-code 1) (cons 'action 'skip-already-warm)
            (cons 'admitted #t) (cons 'planned-blocks 0)
            (cons 'remaining-free-blocks free) (cons 'policy-bits 0)))
     ((< hc ht)
      (list (cons 'http-status 200) (cons 'action-code 2) (cons 'action 'skip-cold)
            (cons 'admitted #t) (cons 'planned-blocks 0)
            (cons 'remaining-free-blocks free) (cons 'policy-bits 0)))
     ((<= free resv)
      (list (cons 'http-status 503) (cons 'action-code 7) (cons 'action 'reserve-headroom)
            (cons 'admitted #f) (cons 'planned-blocks 0)
            (cons 'remaining-free-blocks free) (cons 'policy-bits 0)))
     (else
      (let* ((avail (- free resv))
             (cap (if (<= req mxb) req mxb))
             (planned (if (<= cap avail) cap avail))
             (remaining (- free planned)))
        (list (cons 'http-status 200)
              (cons 'action-code 0)
              (cons 'action 'prewarm)
              (cons 'admitted #t)
              (cons 'planned-blocks planned)
              (cons 'remaining-free-blocks remaining)
              (cons 'policy-bits 0)))))))

;;; -------------------------------------------------------------------------
;;; 4. Actor-Fanout Mutex-Protected Federated Bloom Inventory Mesh
;;; -------------------------------------------------------------------------

(defstruct peer-bloom-record
  (node-id
   host
   port
   tenant-domain
   inventory-epoch
   prefix-count
   ttl-ms
   sent-ms
   bloom-vec
   bloom-hex
   seal-hex
   free-kv-blocks
   draining?
   circuit-open?)
  transparent: #t)

(defstruct FederatedBloomInventoryMesh
  (mtx
   node-id
   cluster-id
   audit-controller
   local-epoch
   local-bloom-vec
   local-bloom-hex
   local-prefix-count
   local-prefixes          ;; table: key-str -> hit-count
   tenant-blooms           ;; table: tenant-domain -> (vector bloom-vec prefix-table)
   peers                   ;; table: peer-key (node-id:tenant) -> peer-bloom-record
   gossip-accepted-count
   gossip-rejected-count
   discover-count
   prewarm-admitted-count
   prewarm-skipped-count
   prewarm-rejected-count
   prewarm-blocks-total)
  transparent: #t)

(def (federated-bloom-inventory-mesh? x)
  (FederatedBloomInventoryMesh? x))

(def (make-federated-bloom-inventory-mesh
       node-id
       cluster-id: (cluster-id "kontinuum-cluster")
       audit-controller: (audit-controller #f))
  (make-FederatedBloomInventoryMesh
    (make-completion-fifo-gate 'emmu-federated-bloom-mesh)
    node-id
    cluster-id
    audit-controller
    0
    (emmu-bloom-make-empty)
    +fbi-empty-bloom-hex+
    0
    (make-table test: equal?)
    (make-table test: equal?)
    (make-table test: equal?)
    0 0 0 0 0 0 0))

(def (federated-bloom-mesh-node-id mesh)
  (FederatedBloomInventoryMesh-node-id mesh))

(def (federated-bloom-mesh-cluster-id mesh)
  (FederatedBloomInventoryMesh-cluster-id mesh))

(def (%with-fbi-lock mesh thunk)
  (with-completion-fifo-gate (FederatedBloomInventoryMesh-mtx mesh)
    (thunk)))

(def (%fbi-audit! mesh tenant-domain event-kind http-status payload-str)
  (let ((ac (FederatedBloomInventoryMesh-audit-controller mesh)))
    (when (and ac (integer? tenant-domain) (> tenant-domain 0))
      (with-catch
        %federated-bloom-inventory-record-fault-false!
        (lambda ()
          (append-emmu-audit-entry! ac tenant-domain event-kind http-status payload-str))))))

(def (%prefix-key tenant-domain hash-hi hash-lo)
  (string-append (number->string tenant-domain) ":"
                 (number->string hash-hi) ":"
                 (number->string hash-lo)))

(def (%peer-key node-id tenant-domain)
  (string-append node-id ":" (number->string tenant-domain)))

(def (%tenant-bloom-slot mesh td create?)
  (let* ((btbl (FederatedBloomInventoryMesh-tenant-blooms mesh))
         (slot (table-ref btbl td #f)))
    (if (or slot (not create?))
      slot
      (let ((fresh (vector (emmu-bloom-make-empty) (make-table test: equal?))))
        (table-set! btbl td fresh)
        fresh))))

(def (federated-bloom-mesh-register-local-prefix!
       mesh tenant-domain hash-hi hash-lo hit-delta: (hit-delta 1))
  (%with-fbi-lock mesh
    (lambda ()
      (let ((td (%clamp-u32 tenant-domain)))
        (if (= td 0)
          (list (cons 'admitted #f) (cons 'http-status 403)
                (cons 'node-id (FederatedBloomInventoryMesh-node-id mesh))
                (cons 'tenant-domain 0)
                (cons 'inventory-epoch (FederatedBloomInventoryMesh-local-epoch mesh))
                (cons 'prefix-count 0) (cons 'hit-count 0)
                (cons 'bloom-bits 0) (cons 'bloom-hex +fbi-empty-bloom-hex+))
          (let* ((hi (%clamp-u32 hash-hi))
                 (lo (%clamp-u32 hash-lo))
                 (pk (%prefix-key td hi lo))
                 (tbl (FederatedBloomInventoryMesh-local-prefixes mesh))
                 (prev (table-ref tbl pk 0))
                 (next (+ prev (if (and (integer? hit-delta) (> hit-delta 0)) hit-delta 1)))
                 (bvec (FederatedBloomInventoryMesh-local-bloom-vec mesh))
                 (tslot (%tenant-bloom-slot mesh td #t))
                 (tvec (vector-ref tslot 0))
                 (ttbl (vector-ref tslot 1))
                 (_ (emmu-bloom-insert-u32v! bvec hi lo))
                 (_ (emmu-bloom-insert-u32v! tvec hi lo))
                 (new-bloom (emmu-bloom-u32v->hex bvec))
                 (t-bloom (emmu-bloom-u32v->hex tvec))
                 (new-epoch (+ (FederatedBloomInventoryMesh-local-epoch mesh) 1)))
            (table-set! tbl pk next)
            (table-set! ttbl pk next)
            (set! (FederatedBloomInventoryMesh-local-bloom-hex mesh) new-bloom)
            (set! (FederatedBloomInventoryMesh-local-epoch mesh) new-epoch)
            (set! (FederatedBloomInventoryMesh-local-prefix-count mesh) (table-length tbl))
            (list (cons 'node-id (FederatedBloomInventoryMesh-node-id mesh))
                  (cons 'tenant-domain td)
                  (cons 'inventory-epoch new-epoch)
                  (cons 'prefix-count (table-length ttbl))
                  (cons 'hit-count next)
                  (cons 'bloom-bits (emmu-bloom-popcount-u32v tvec))
                  (cons 'bloom-hex t-bloom))))))))

(def (federated-bloom-mesh-local-digest
       mesh tenant-domain ttl-ms: (ttl-ms 30000) sent-ms: (sent-ms 1000))
  (%with-fbi-lock mesh
    (lambda ()
      (let* ((td (%clamp-u32 tenant-domain))
             (ep (max 1 (FederatedBloomInventoryMesh-local-epoch mesh)))
             (tslot (and (> td 0) (%tenant-bloom-slot mesh td #f)))
             (pc (if tslot (table-length (vector-ref tslot 1)) 0))
             (bvec (if tslot (vector-ref tslot 0) (emmu-bloom-make-empty)))
             (bhex (if tslot (emmu-bloom-u32v->hex bvec) +fbi-empty-bloom-hex+))
             (cid (FederatedBloomInventoryMesh-cluster-id mesh))
             (nid (FederatedBloomInventoryMesh-node-id mesh))
             (seal (compute-emmu-gossip-seal cid nid td ep pc ttl-ms sent-ms bhex)))
        (list (cons 'cluster-id cid)
              (cons 'node-id nid)
              (cons 'tenant-domain td)
              (cons 'inventory-epoch ep)
              (cons 'prefix-count pc)
              (cons 'ttl-ms ttl-ms)
              (cons 'sent-ms sent-ms)
              (cons 'bloom-bits (emmu-bloom-popcount-u32v bvec))
              (cons 'bloom-hex bhex)
              (cons 'seal-hex seal))))))

(def (federated-bloom-mesh-ingest-gossip!
       mesh source-node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms now-ms bloom-hex seal-hex
       host: (host (host-default-loopback-address))
       port: (port 0)
       free-kv-blocks: (free-kv-blocks 128)
       draining?: (draining? #f)
       circuit-open?: (circuit-open? #f))
  (let* ((src-id (if (string? source-node-id) source-node-id ""))
         (res
         (%with-fbi-lock mesh
           (lambda ()
             (let* ((td (%clamp-u32 tenant-domain))
                    (cid (FederatedBloomInventoryMesh-cluster-id mesh))
                    (pkey (%peer-key src-id td))
                    (ptbl (FederatedBloomInventoryMesh-peers mesh))
                    (prev (table-ref ptbl pkey #f))
                    (last-ep (if prev (peer-bloom-record-inventory-epoch prev) 0))
                    (local-bhex (FederatedBloomInventoryMesh-local-bloom-hex mesh))
                    (rem-bvec (and (string? bloom-hex) (emmu-bloom-hex->u32v bloom-hex)))
                    (src-ok? (fx> (string-length src-id) 0))
                    (seal-ok? (and src-ok?
                                   rem-bvec
                                   (verify-emmu-gossip-seal?
                                     cid src-id td inventory-epoch
                                     prefix-count ttl-ms sent-ms bloom-hex seal-hex)))
                    (adm (if (not src-ok?)
                           (list (cons 'http-status 400) (cons 'status-code 2)
                                 (cons 'status 'invalid-bounds) (cons 'admitted #f)
                                 (cons 'overlap-bits 0) (cons 'union-bits 0)
                                 (cons 'new-bits 0) (cons 'next-epoch last-ep)
                                 (cons 'merged-bloom-hex local-bhex) (cons 'policy-bits 0))
                           (emmu-admit-gossip-digest
                             td inventory-epoch last-ep prefix-count
                             ttl-ms sent-ms now-ms seal-ok?
                             local-bhex bloom-hex)))
                    (ok? (cdr (assq 'admitted adm))))
               (if ok?
                 (begin
                   (table-set! ptbl pkey
                     (make-peer-bloom-record
                       src-id host port td inventory-epoch
                       prefix-count ttl-ms sent-ms
                       rem-bvec bloom-hex seal-hex
                       free-kv-blocks draining? circuit-open?))
                   (set! (FederatedBloomInventoryMesh-gossip-accepted-count mesh)
                     (fx+ (FederatedBloomInventoryMesh-gossip-accepted-count mesh) 1)))
                 (set! (FederatedBloomInventoryMesh-gossip-rejected-count mesh)
                   (fx+ (FederatedBloomInventoryMesh-gossip-rejected-count mesh) 1)))
               (append adm
                       (list (cons 'source-node-id src-id)
                             (cons 'tenant-domain td)
                             (cons 'inventory-epoch inventory-epoch)
                             (cons 'last-accepted-epoch last-ep)
                             (cons 'seal-verified (and seal-ok? #t))
                             (cons 'peer-count (table-length ptbl)))))))))
    (%fbi-audit! mesh tenant-domain
                 (if (cdr (assq 'admitted res)) 'drain-seal 'quota-reject)
                 (cdr (assq 'http-status res))
                 (string-append "fbi-gossip:" src-id ":"
                                (symbol->string (cdr (assq 'status res)))))
    res))

(def (%peer-rank-better? a b)
  (let ((a-hit (cdr (assq 'bloom-hit a)))
        (b-hit (cdr (assq 'bloom-hit b))))
    (if (not (eq? a-hit b-hit))
      (and a-hit #t)
      (let ((a-ov (cdr (assq 'overlap-bits a)))
            (b-ov (cdr (assq 'overlap-bits b))))
        (if (not (fx= a-ov b-ov))
          (fx> a-ov b-ov)
          (> (cdr (assq 'free-kv-blocks a))
             (cdr (assq 'free-kv-blocks b))))))))

(def (%sort-ranked-peers xs)
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (list-sort %peer-rank-better? xs)))

(def (federated-bloom-mesh-discover-peers
       mesh tenant-domain hash-hi hash-lo
       query-bloom-hex: (query-bloom-hex #f))
  (%with-fbi-lock mesh
    (lambda ()
      (let* ((td (%clamp-u32 tenant-domain))
             (hi (%clamp-u32 hash-hi))
             (lo (%clamp-u32 hash-lo))
             (qvec (or (and (string? query-bloom-hex) (emmu-bloom-hex->u32v query-bloom-hex))
                       (emmu-bloom-insert-u32v! (emmu-bloom-make-empty) hi lo)))
             (ptbl (FederatedBloomInventoryMesh-peers mesh))
             (entries '())
             (total 0)
             (hits 0))
        (table-for-each
          (lambda (_k rec)
            (when (= (peer-bloom-record-tenant-domain rec) td)
              (let* ((pvec (peer-bloom-record-bloom-vec rec))
                     (hit? (emmu-bloom-contains-u32v? pvec hi lo))
                     (ov (emmu-bloom-overlap-u32v qvec pvec))
                     (match-kind (cond
                                  ((and hit? (not (peer-bloom-record-draining? rec))
                                        (not (peer-bloom-record-circuit-open? rec)))
                                   'warm-candidate)
                                  (hit? 'warm-unavailable)
                                  (else 'cold-miss)))
                     (entry (list (cons 'node-id (peer-bloom-record-node-id rec))
                                  (cons 'host (peer-bloom-record-host rec))
                                  (cons 'port (peer-bloom-record-port rec))
                                  (cons 'inventory-epoch (peer-bloom-record-inventory-epoch rec))
                                  (cons 'bloom-hit hit?)
                                  (cons 'match-kind match-kind)
                                  (cons 'overlap-bits ov)
                                  (cons 'free-kv-blocks (peer-bloom-record-free-kv-blocks rec))
                                  (cons 'draining (peer-bloom-record-draining? rec))
                                  (cons 'circuit-open (peer-bloom-record-circuit-open? rec)))))
                (when hit? (set! hits (fx+ hits 1)))
                (set! total (fx+ total 1))
                (set! entries (cons entry entries)))))
          ptbl)
        (set! (FederatedBloomInventoryMesh-discover-count mesh)
          (fx+ (FederatedBloomInventoryMesh-discover-count mesh) 1))
        (list (cons 'tenant-domain td)
              (cons 'hash-hi hi)
              (cons 'hash-lo lo)
              (cons 'matched-peer-count hits)
              (cons 'total-tenant-peers total)
              (cons 'peers (%sort-ranked-peers entries)))))))

(def (federated-bloom-mesh-plan-prewarm!
       mesh tenant-domain target-node-id hash-hi hash-lo
       hit-count hot-hit-threshold requested-blocks max-prewarm-blocks
       target-free-kv-blocks min-reserve-kv-blocks
       target-draining?: (target-draining? #f)
       target-circuit-open?: (target-circuit-open? #f)
       override-already-resident?: (override-already-resident? 'auto))
  (let ((res
         (%with-fbi-lock mesh
           (lambda ()
             (let* ((td (%clamp-u32 tenant-domain))
                    (hi (%clamp-u32 hash-hi))
                    (lo (%clamp-u32 hash-lo))
                    (pkey (%peer-key target-node-id td))
                    (rec (table-ref (FederatedBloomInventoryMesh-peers mesh) pkey #f))
                    (resident?
                      (cond
                       ((eq? override-already-resident? #t) #t)
                       ((eq? override-already-resident? #f) #f)
                       (rec (emmu-bloom-contains-u32v?
                              (peer-bloom-record-bloom-vec rec) hi lo))
                       (else #f)))
                    (draining? (or target-draining?
                                   (and rec (peer-bloom-record-draining? rec))))
                    (circuit? (or target-circuit-open?
                                  (and rec (peer-bloom-record-circuit-open? rec))))
                    (plan (emmu-plan-replica-prewarm
                            td hit-count hot-hit-threshold
                            requested-blocks max-prewarm-blocks
                            target-free-kv-blocks min-reserve-kv-blocks
                            resident? draining? circuit?))
                    (act (cdr (assq 'action plan)))
                    (blks (cdr (assq 'planned-blocks plan))))
               (cond
                ((eq? act 'prewarm)
                 (set! (FederatedBloomInventoryMesh-prewarm-admitted-count mesh)
                   (+ (FederatedBloomInventoryMesh-prewarm-admitted-count mesh) 1))
                 (set! (FederatedBloomInventoryMesh-prewarm-blocks-total mesh)
                   (+ (FederatedBloomInventoryMesh-prewarm-blocks-total mesh) blks)))
                ((or (eq? act 'skip-already-warm) (eq? act 'skip-cold))
                 (set! (FederatedBloomInventoryMesh-prewarm-skipped-count mesh)
                   (+ (FederatedBloomInventoryMesh-prewarm-skipped-count mesh) 1)))
                (else
                 (set! (FederatedBloomInventoryMesh-prewarm-rejected-count mesh)
                   (+ (FederatedBloomInventoryMesh-prewarm-rejected-count mesh) 1))))
               (append plan
                       (list (cons 'target-node-id target-node-id)
                             (cons 'tenant-domain td)
                             (cons 'hash-hi hi)
                             (cons 'hash-lo lo)
                             (cons 'bloom-already-resident resident?))))))))
    (%fbi-audit! mesh tenant-domain
                 (if (cdr (assq 'admitted res)) 'operator-note 'quota-reject)
                 (cdr (assq 'http-status res))
                 (string-append "fbi-prewarm:" target-node-id ":"
                                (symbol->string (cdr (assq 'action res)))))
    res))

(def (federated-bloom-mesh-commit-replica-prefix!
       mesh tenant-domain hash-hi hash-lo planned-blocks)
  (let ((reg (federated-bloom-mesh-register-local-prefix!
               mesh tenant-domain hash-hi hash-lo hit-delta: 1)))
    (append reg (list (cons 'committed-prewarm-blocks planned-blocks)))))

(def (federated-bloom-mesh-telemetry mesh)
  (%with-fbi-lock mesh
    (lambda ()
      (list (cons 'node-id (FederatedBloomInventoryMesh-node-id mesh))
            (cons 'cluster-id (FederatedBloomInventoryMesh-cluster-id mesh))
            (cons 'capabilities-mask (substrate-federated-bloom-capabilities))
            (cons 'execution-engine "aot-gerbil-scheme-fixnum-u32v")
            (cons 'new-c-files 0)
            (cons 'local-epoch (FederatedBloomInventoryMesh-local-epoch mesh))
            (cons 'local-prefix-count (FederatedBloomInventoryMesh-local-prefix-count mesh))
            (cons 'local-bloom-bits
                  (emmu-bloom-popcount-u32v
                    (FederatedBloomInventoryMesh-local-bloom-vec mesh)))
            (cons 'local-bloom-hex (FederatedBloomInventoryMesh-local-bloom-hex mesh))
            (cons 'known-peers (table-length (FederatedBloomInventoryMesh-peers mesh)))
            (cons 'gossip-accepted-count (FederatedBloomInventoryMesh-gossip-accepted-count mesh))
            (cons 'gossip-rejected-count (FederatedBloomInventoryMesh-gossip-rejected-count mesh))
            (cons 'discover-count (FederatedBloomInventoryMesh-discover-count mesh))
            (cons 'prewarm-admitted-count (FederatedBloomInventoryMesh-prewarm-admitted-count mesh))
            (cons 'prewarm-skipped-count (FederatedBloomInventoryMesh-prewarm-skipped-count mesh))
            (cons 'prewarm-rejected-count (FederatedBloomInventoryMesh-prewarm-rejected-count mesh))
            (cons 'prewarm-blocks-total (FederatedBloomInventoryMesh-prewarm-blocks-total mesh))))))

(.def (FederatedBloomInventoryContract. @ [])
  contract-name: 'emmu-federated-bloom-inventory
  org-spec: "docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org"
  bloom-bits: +fbi-bloom-bits+
  bloom-probes: +fbi-bloom-probes+
  max-prewarm-blocks: +fbi-max-prewarm-blocks+
  admit-gossip: emmu-admit-gossip-digest
  plan-prewarm: emmu-plan-replica-prewarm
  verify-seal?: verify-emmu-gossip-seal?)

(force-object FederatedBloomInventoryContract.)

(def (federated-bloom-inventory-sealed?) => :boolean
  (and (object? FederatedBloomInventoryContract.)
       (substrate-has-federated-bloom-inventory?)))
