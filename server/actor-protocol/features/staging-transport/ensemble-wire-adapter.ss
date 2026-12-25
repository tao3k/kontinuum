;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `EnsembleWireTransport` Implementation over `(actor-protocol +staging-transport)`
;;; (`48.02`, `48.05`, `48.06`, `48.07`).
;;;
;;; Strictly ZERO OS mutexes, ZERO C/FFI imports, ZERO per-frame CLOS overhead
;;; on the staging data plane:
;;;   - Implements `:tao3k/kontinuum/reasoning/evolution/transport-interface#EnsembleWireTransport`
;;;     directly on `staging-ensemble-wire-transport` (`final: #t`).
;;;   - Maps `peer-did -> peer-slot` in a wait-free-read `ConcurrentTable` so
;;;     peers `0..9` ride the fast UC staging ring while peers `>= 10` automatically
;;;     deflect zero-error to the parallel IP escape channel (Apple TB5 10-QP law).
;;;   - Supports standalone zero-mutex operation OR optional backing `ensemble-actor-host`
;;;     delegation for control-plane mTLS actor messaging.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/interface
        :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-string)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
                 staging-kv-encoded-size staging-kv-encode-into!)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+
                 +interconnect-prov-still-loopback+)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+
                 +staging-kind-pd-capsule+
                 +staging-law3-risk-cap-mnats+)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
                 slab-buffer-pool
                 make-slab-pool
                 slab-pool-acquire!
                 slab-pool-release!
                 slab-pool-stats)
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        "./objects.ss"
        "./shannon-roofline-policy.ss"
        "./nm-async-scheduler.ss")

(export
  +staging-raw-slab-prefix-bytes+
  (struct-out staging-ensemble-wire-transport)
  create-staging-ensemble-wire-transport
  close-staging-ensemble-wire-transport!
  staging-wire-transport-peer-slot
  staging-wire-transport-send-raw-slab-receipt!
  staging-wire-transport-send-raw-slab-async!
  staging-wire-transport-send-encoded-kv-receipt!
  staging-wire-transport-send-encoded-kv-async!
  staging-wire-transport-send-shannon-capsule!
  staging-wire-transport-send-shannon-capsule-async!
  staging-wire-transport-last-receipt
  staging-wire-transport-stats)

(def (%wire-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))
(def (%wire-cl-fxbox (init : :fixnum)) => AtomicFxBox
  (let* ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))
         (cell (##still-copy (make-vector clw init))) (b (##still-copy (make-atomic-fxbox init))))
    (##unchecked-structure-set! b cell 1 #f #f) (:- b AtomicFxBox)))
(def +staging-raw-slab-prefix-bytes+ 16)
(def +staging-wire-rx-slab-bytes+    65536)
(def +staging-wire-rx-pool-cap+      (%wire-pow2-cap (fx* 16 (##current-vm-processor-count)) 64 512))
;; Reserve 64B `KWAV` header headroom + 16B slab prefix + 64 KiB payload for 1-FFI contiguous writes.
(def +staging-wire-scratch-bytes+    65616)
(def +staging-wire-tx-pool-cap+      (%wire-pow2-cap (fx* 32 (##current-vm-processor-count)) 128 1024))
(def +staging-wire-tx-prewarm+       (%wire-pow2-cap (##current-vm-processor-count) 8 64))

(defstruct staging-ensemble-wire-transport
  ((did                : :string)
   (staging-ep         : staging-transport-endpoint)
   (nm-scheduler       : staging-nm-async-scheduler)
   (fallback-host      : :t)               ; optional `EnsembleWireTransport` or `#f`
   (policy             : :t)               ; `StagingShannonRooflinePolicy.` profile
   (peer-slot-map      : ConcurrentTable)  ; wait-free `peer-did -> fixnum slot`
   (peer-addrs-map     : ConcurrentTable)  ; wait-free `peer-did -> list`
   (next-slot-af       : AtomicFxBox)
   (slot-init-busy-af  : AtomicFxBox)      ; cold-path 1-bit CAS guard for first-seen peer-did
   (epoch-seq-af       : AtomicFxBox)
   (raw-slabs-sent-af  : AtomicFxBox)
   (rx-recycled-af     : AtomicFxBox)
   (rx-slab-pool       : slab-buffer-pool)
   (tx-scratch-pool    : slab-buffer-pool) ; lock-free N:M per-fiber 64 KiB+16B scratch slab pool
   (listen-addr-ab     : AtomicBox)
   (disconnect-hook-ab : AtomicBox)
   (last-receipt-ab    : AtomicBox))
  id: tao3k/kontinuum#staging-ensemble-wire-transport
  final: #t)

(def (create-staging-ensemble-wire-transport
       (did : :string)
       (fast-prov : :fixnum := +interconnect-prov-still-loopback+)
       (path : :t := #f)
       (qp-limit : :fixnum := +interconnect-max-uc-qps+)
       (fallback-host : :t := #f)
       (policy : :t := StagingLocalShmPolicy.))
  => staging-ensemble-wire-transport
  (unless (fx> (string-length did) 0)
    (error "create-staging-ensemble-wire-transport: did must be non-empty" did))
  (let ((ep (create-staging-transport-endpoint fast-prov path qp-limit)))
    (make-staging-ensemble-wire-transport
      did
      ep
      (create-staging-nm-async-scheduler ep)
      fallback-host
      policy
      (make-concurrent-table)
      (make-concurrent-table)
      (%wire-cl-fxbox 0) (%wire-cl-fxbox 0) (%wire-cl-fxbox 1) (%wire-cl-fxbox 0) (%wire-cl-fxbox 0)
      (make-slab-pool +staging-wire-rx-slab-bytes+ +staging-wire-rx-pool-cap+)
      (make-slab-pool +staging-wire-scratch-bytes+ +staging-wire-tx-pool-cap+ prewarm: +staging-wire-tx-prewarm+)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-box #f))))

(def (close-staging-ensemble-wire-transport! (tr : staging-ensemble-wire-transport)) => :void
  (using (t tr :- staging-ensemble-wire-transport)
    (close-staging-transport-endpoint! t.staging-ep))
  (void))

;; Wait-free warm-path deterministic `peer-did -> peer-slot` assignment (`0..9` fast UC, `>=10` IP deflect).
;; Cold-path CAS guard prevents duplicate QP slot burn when N cores race on the same brand-new peer.
(def (staging-wire-transport-peer-slot
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string)) => :fixnum
  (using (t tr :- staging-ensemble-wire-transport)
    (let ((existing (concurrent-table-ref t.peer-slot-map peer-did #f)))
      (if (fixnum? existing)
        (:- existing :fixnum)
        (let spin ()
          (if (fx= (atomic-fxbox-compare-and-swap! t.slot-init-busy-af 0 1 (memory-order acquire-release)) 0)
            (with-cleanup-fast
              (atomic-fxbox-set! t.slot-init-busy-af 0 (memory-order release))
              (let ((again (concurrent-table-ref t.peer-slot-map peer-did #f)))
                (if (fixnum? again)
                  (:- again :fixnum)
                  (let ((assigned (atomic-fxbox-fetch-add! t.next-slot-af 1 (memory-order acquire-release))))
                    (concurrent-table-set! t.peer-slot-map peer-did assigned)
                    assigned))))
            (begin
              (thread-yield!)
              (let ((ex2 (concurrent-table-ref t.peer-slot-map peer-did #f)))
                (if (fixnum? ex2) (:- ex2 :fixnum) (spin))))))))))

;; Zero-allocation tag hash (`0` `make-u8vector` allocations on every send).
(def (%staging-wire-tag-hash32 (tag : :string)) => :fixnum
  (let ((h (fnv64-string tag)))
    (if (fixnum? h)
      (fxand h #xFFFFFFFF)
      (:- (bitwise-and h #xFFFFFFFF) :fixnum))))

(def (%wire-did (tr : staging-ensemble-wire-transport)) => :string
  (staging-ensemble-wire-transport-did tr))

(def (%wire-actor-host (tr : staging-ensemble-wire-transport))
  (let ((fh (staging-ensemble-wire-transport-fallback-host tr)))
    (if (EnsembleWireTransport? fh)
      (EnsembleWireTransport-actor-host fh)
      #f)))

(def (%wire-listen! (tr : staging-ensemble-wire-transport) addr)
  (using (t tr :- staging-ensemble-wire-transport)
    (atomic-box-set! t.listen-addr-ab addr (memory-order release))
    (if (EnsembleWireTransport? t.fallback-host)
      (EnsembleWireTransport-listen! t.fallback-host addr)
      addr)))

(def (%wire-connect! (tr : staging-ensemble-wire-transport) (peer-did : :string) (addrs : :list))
  (using (t tr :- staging-ensemble-wire-transport)
    (concurrent-table-set! t.peer-addrs-map peer-did addrs)
    (let ((slot (staging-wire-transport-peer-slot tr peer-did)))
      (if (EnsembleWireTransport? t.fallback-host)
        (EnsembleWireTransport-connect! t.fallback-host peer-did addrs)
        slot))))

(def (%wire-disconnect-peer! (tr : staging-ensemble-wire-transport) (peer-did : :string)) => :void
  (using (t tr :- staging-ensemble-wire-transport)
    (concurrent-table-delete! t.peer-slot-map peer-did)
    (concurrent-table-delete! t.peer-addrs-map peer-did)
    (when (EnsembleWireTransport? t.fallback-host)
      (EnsembleWireTransport-disconnect-peer! t.fallback-host peer-did))
    (let ((hk (atomic-box-ref t.disconnect-hook-ab (memory-order acquire))))
      (when (procedure? hk)
        (hk peer-did))))
  (void))

(def (%wire-set-disconnect-hook! (tr : staging-ensemble-wire-transport) hook) => :void
  (using (t tr :- staging-ensemble-wire-transport)
    (atomic-box-set! t.disconnect-hook-ab hook (memory-order release))
    (when (EnsembleWireTransport? t.fallback-host)
      (EnsembleWireTransport-set-disconnect-hook! t.fallback-host hook)))
  (void))

(def (%wire-listen-data! (tr : staging-ensemble-wire-transport) addr (lanes : :fixnum)) => :list
  (using (t tr :- staging-ensemble-wire-transport)
    (if (EnsembleWireTransport? t.fallback-host)
      (EnsembleWireTransport-listen-data! t.fallback-host addr lanes)
      (list addr))))

(def (%wire-connect-data! (tr : staging-ensemble-wire-transport) (peer-did : :string) (lane-addrs : :list))
  (using (t tr :- staging-ensemble-wire-transport)
    (let ((slot (staging-wire-transport-peer-slot tr peer-did)))
      (if (EnsembleWireTransport? t.fallback-host)
        (EnsembleWireTransport-connect-data! t.fallback-host peer-did lane-addrs)
        slot))))

;; Shared 16B-prefixed raw-slab frame packer at `base` (0 for async, 64 for 1-FFI contiguous sync).
(def (%stamp-raw-slab-prefix!
       (buf : :u8vector) (base : :fixnum) (stream-id : :fixnum) (block-idx : :fixnum)
       (thash : :fixnum) (payload-len : :fixnum)) => :void
  (u8-put-u32-le! buf base (fxand stream-id #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 4) (fxand block-idx #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 8) thash)
  (u8-put-u32-le! buf (fx+ base 12) payload-len)
  (void))

(def (%pack-raw-slab-frame!
       (buf : :u8vector) (base : :fixnum) (stream-id : :fixnum) (block-idx : :fixnum)
       (thash : :fixnum) (raw-bytes : :u8vector) (rlen : :fixnum)) => :void
  (%stamp-raw-slab-prefix! buf base stream-id block-idx thash rlen)
  (subu8vector-move! raw-bytes 0 rlen buf (fx+ base +staging-raw-slab-prefix-bytes+))
  (void))

(def (%resolve-effective-slot
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string)
       peer-slot-override) => :fixnum
  (if (and (fixnum? peer-slot-override) (fx>= (:- peer-slot-override :fixnum) 0))
    (:- peer-slot-override :fixnum)
    (staging-wire-transport-peer-slot tr peer-did)))

;; Direct thread-local receipt-returning raw-slab TX using lock-free per-fiber `tx-scratch-pool`
;; (eliminates shared mutable scratch tearing and shared `last-receipt-ab` races under N:M SMP).
(def (staging-wire-transport-send-raw-slab-receipt!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx : :fixnum) (raw-bytes : :u8vector)
       (peer-slot-override : :t := #f)) => staging-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let* ((slot  (%resolve-effective-slot tr peer-did peer-slot-override))
           (rlen  (u8vector-length raw-bytes))
           (tlen  (fx+ +staging-raw-slab-prefix-bytes+ rlen))
           (thash (%staging-wire-tag-hash32 tag))
           (eseq  (atomic-fxbox-fetch-add! t.epoch-seq-af 1 (memory-order acquire-release))))
      (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool (fx+ +staging-envelope-bytes+ tlen))))
        (with-cleanup-fast
          (when pooled?
            (slab-pool-release! t.tx-scratch-pool buf))
          (%pack-raw-slab-frame! buf +staging-envelope-bytes+ stream-id block-idx thash raw-bytes rlen)
          (let ((rcpt (staging-transport-send-capsule!
                        t.staging-ep +staging-kind-pd-capsule+ slot 1 eseq 0 buf tlen 0 0
                        +staging-envelope-bytes+)))
            (atomic-box-set! t.last-receipt-ab rcpt (memory-order release))
            (if (eq? (staging-tx-receipt-route rcpt) 'rejected)
              (error "staging-ensemble-wire-transport: fail-closed raw-slab send rejected"
                     peer-did actor-name (staging-tx-receipt-status rcpt))
              (begin
                (atomic-fxbox-fetch-add! t.raw-slabs-sent-af 1 (memory-order relaxed))
                rcpt))))))))

;; Zero-pinned-carrier SRFI-226 async raw-slab TX with linearizable exact-once slab recycling
;; across normal resume, multi-hop UC->IP escape, error unwind, AND Tree-Race cancellation (`0` leaks).
(def (staging-wire-transport-send-raw-slab-async!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx : :fixnum) (raw-bytes : :u8vector)
       (on-ticket-armed : :t := #f)
       (peer-slot-override : :t := #f)) => staging-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let* ((slot  (%resolve-effective-slot tr peer-did peer-slot-override))
           (rlen  (u8vector-length raw-bytes))
           (tlen  (fx+ +staging-raw-slab-prefix-bytes+ rlen))
           (thash (%staging-wire-tag-hash32 tag))
           (eseq  (atomic-fxbox-fetch-add! t.epoch-seq-af 1 (memory-order acquire-release))))
      (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool tlen)))
        (let* ((rel-af (and pooled? (make-atomic-fxbox 0)))
               (release-once!
                 (lambda ()
                   (when (and rel-af
                              (fx= (atomic-fxbox-compare-and-swap!
                                     rel-af 0 1 (memory-order acquire-release)) 0))
                     (slab-pool-release! t.tx-scratch-pool buf)))))
          (with-cleanup-fast
            (release-once!)
            (%pack-raw-slab-frame! buf 0 stream-id block-idx thash raw-bytes rlen)
            (let ((rcpt (staging-nm-async-send-capsule!
                          t.nm-scheduler +staging-kind-pd-capsule+ slot 1 eseq 0 buf tlen
                          0 0 on-ticket-armed release-once!)))
              (atomic-box-set! t.last-receipt-ab rcpt (memory-order release))
              (cond
                ((eq? (staging-tx-receipt-status rcpt) 'cancelled) rcpt)
                ((eq? (staging-tx-receipt-route rcpt) 'rejected)
                 (error "staging-ensemble-wire-transport: fail-closed async raw-slab send rejected"
                        peer-did actor-name (staging-tx-receipt-status rcpt)))
                (else
                 (atomic-fxbox-fetch-add! t.raw-slabs-sent-af 1 (memory-order relaxed))
                 rcpt)))))))))

;; Zero-allocation Shannon-stratified KV capsule TX: encodes `raw-bytes` via `StagingKvCodec.`
;; directly into a pooled `tx-scratch-pool` buffer (0 intermediate `subu8vector` allocations).
;; Returns `(values rcpt encoded-bytes)`.
(def (staging-wire-transport-send-encoded-kv-receipt!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx : :fixnum)
       (stratum : :symbol) (raw-bytes : :u8vector)
       (peer-slot-override : :t := #f))
  (using (t tr :- staging-ensemble-wire-transport)
    (let* ((slot  (%resolve-effective-slot tr peer-did peer-slot-override))
           (rlen  (u8vector-length raw-bytes))
           (elen  (staging-kv-encoded-size stratum rlen))
           (tlen  (fx+ +staging-raw-slab-prefix-bytes+ elen))
           (thash (%staging-wire-tag-hash32 tag))
           (eseq  (atomic-fxbox-fetch-add! t.epoch-seq-af 1 (memory-order acquire-release))))
      (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool (fx+ +staging-envelope-bytes+ tlen))))
        (with-cleanup-fast
          (when pooled? (slab-pool-release! t.tx-scratch-pool buf))
          (let* ((pay-off (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+))
                 (written (staging-kv-encode-into! stratum raw-bytes 0 rlen buf pay-off)))
            (when (fx< written 0)
              (error "staging-ensemble-wire-transport: fail-closed KV encode failed" stratum rlen))
            (%stamp-raw-slab-prefix! buf +staging-envelope-bytes+ stream-id block-idx thash written)
            (let ((rcpt (staging-transport-send-capsule!
                          t.staging-ep +staging-kind-pd-capsule+ slot 1 eseq 0
                          buf (fx+ +staging-raw-slab-prefix-bytes+ written) 0 0
                          +staging-envelope-bytes+)))
              (atomic-box-set! t.last-receipt-ab rcpt (memory-order release))
              (if (eq? (staging-tx-receipt-route rcpt) 'rejected)
                (error "staging-ensemble-wire-transport: fail-closed encoded KV send rejected"
                       peer-did actor-name (staging-tx-receipt-status rcpt))
                (begin
                  (atomic-fxbox-fetch-add! t.raw-slabs-sent-af 1 (memory-order relaxed))
                  (values rcpt written))))))))))

;; Zero-pinned-carrier SRFI-226 async Shannon KV capsule TX (`0` intermediate heap copies).
;; Returns `(values rcpt encoded-bytes)`.
(def (staging-wire-transport-send-encoded-kv-async!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx : :fixnum)
       (stratum : :symbol) (raw-bytes : :u8vector)
       (on-ticket-armed : :t := #f)
       (peer-slot-override : :t := #f))
  (using (t tr :- staging-ensemble-wire-transport)
    (let* ((slot  (%resolve-effective-slot tr peer-did peer-slot-override))
           (rlen  (u8vector-length raw-bytes))
           (elen  (staging-kv-encoded-size stratum rlen))
           (tlen  (fx+ +staging-raw-slab-prefix-bytes+ elen))
           (thash (%staging-wire-tag-hash32 tag))
           (eseq  (atomic-fxbox-fetch-add! t.epoch-seq-af 1 (memory-order acquire-release))))
      (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool tlen)))
        (let* ((rel-af (and pooled? (make-atomic-fxbox 0)))
               (release-once!
                 (lambda ()
                   (when (and rel-af
                              (fx= (atomic-fxbox-compare-and-swap!
                                     rel-af 0 1 (memory-order acquire-release)) 0))
                     (slab-pool-release! t.tx-scratch-pool buf)))))
          (with-cleanup-fast
            (release-once!)
            (let ((written (staging-kv-encode-into! stratum raw-bytes 0 rlen buf +staging-raw-slab-prefix-bytes+)))
              (when (fx< written 0)
                (error "staging-ensemble-wire-transport: fail-closed async KV encode failed" stratum rlen))
              (%stamp-raw-slab-prefix! buf 0 stream-id block-idx thash written)
              (let ((rcpt (staging-nm-async-send-capsule!
                            t.nm-scheduler +staging-kind-pd-capsule+ slot 1 eseq 0
                            buf (fx+ +staging-raw-slab-prefix-bytes+ written)
                            0 0 on-ticket-armed release-once!)))
                (atomic-box-set! t.last-receipt-ab rcpt (memory-order release))
                (cond
                  ((eq? (staging-tx-receipt-status rcpt) 'cancelled) (values rcpt 0))
                  ((eq? (staging-tx-receipt-route rcpt) 'rejected)
                   (error "staging-ensemble-wire-transport: fail-closed async encoded KV send rejected"
                          peer-did actor-name (staging-tx-receipt-status rcpt)))
                  (else
                   (atomic-fxbox-fetch-add! t.raw-slabs-sent-af 1 (memory-order relaxed))
                   (values rcpt written)))))))))))

;; Zero-shackle `EnsembleWireTransport-send-raw-slab!` over the 32 MiB 4-bucket staging ring.
(def (%wire-send-raw-slab!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx : :fixnum) (raw-bytes : :u8vector)) => :void
  (staging-wire-transport-send-raw-slab-receipt! tr peer-did actor-name tag stream-id block-idx raw-bytes)
  (void))

(def (%wire-recycle-rx-slab! (tr : staging-ensemble-wire-transport) (buf : :u8vector)) => :boolean
  (using (t tr :- staging-ensemble-wire-transport)
    (if (EnsembleWireTransport? t.fallback-host)
      (EnsembleWireTransport-recycle-rx-slab! t.fallback-host buf)
      (let ((ok? (slab-pool-release! t.rx-slab-pool buf)))
        (when ok?
          (atomic-fxbox-fetch-add! t.rx-recycled-af 1 (memory-order relaxed)))
        ok?))))

(implement EnsembleWireTransport staging-ensemble-wire-transport
  (did %wire-did)
  (actor-host %wire-actor-host)
  (listen! %wire-listen!)
  (connect! %wire-connect!)
  (disconnect-peer! %wire-disconnect-peer!)
  (set-disconnect-hook! %wire-set-disconnect-hook!)
  (listen-data! %wire-listen-data!)
  (connect-data! %wire-connect-data!)
  (send-raw-slab! %wire-send-raw-slab!)
  (recycle-rx-slab! %wire-recycle-rx-slab!))

;; Shannon-Roofline guided capsule dispatch over `staging-ensemble-wire-transport`.
(def (staging-wire-transport-send-shannon-capsule!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string)
       (kind : :fixnum)
       (ucan-slot : :fixnum)
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (risk-mnats : :integer)
       (payload-u8 : :u8vector)
       (raw-payload-len : :fixnum)) => staging-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let* ((plan (staging-shannon-select-plan
                   t.policy raw-floor-q16 fresh? live-h-mbits margin-milli
                   raw-payload-len risk-mnats))
           (slot (staging-wire-transport-peer-slot tr peer-did))
           (eseq (atomic-fxbox-fetch-add! t.epoch-seq-af 1 (memory-order acquire-release)))
           (eff-len (fxmin (u8vector-length payload-u8)
                           (staging-framing-plan-effective-payload-bytes plan)))
           (rcpt (if (not (staging-framing-plan-admitted-by-law3? plan))
                   (make-staging-tx-receipt
                     (if (> risk-mnats +staging-law3-risk-cap-mnats+)
                       'fail-closed-law3
                       'fail-closed-oversize)
                     'rejected (staging-framing-plan-bucket-class plan) -1 0 eseq)
                   (staging-transport-send-capsule!
                     t.staging-ep kind slot ucan-slot eseq risk-mnats payload-u8 eff-len 0 0))))
      (atomic-box-set! t.last-receipt-ab rcpt (memory-order release))
      rcpt)))

;; Zero-pinned-carrier SRFI-226 async Shannon-Roofline capsule dispatch.
(def (staging-wire-transport-send-shannon-capsule-async!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string)
       (kind : :fixnum)
       (ucan-slot : :fixnum)
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (risk-mnats : :integer)
       (payload-u8 : :u8vector)
       (raw-payload-len : :fixnum)
       (on-ticket-armed : :t := #f)
       (on-cancel : :t := #f)) => staging-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let* ((plan (staging-shannon-select-plan
                   t.policy raw-floor-q16 fresh? live-h-mbits margin-milli
                   raw-payload-len risk-mnats))
           (slot (staging-wire-transport-peer-slot tr peer-did))
           (eseq (atomic-fxbox-fetch-add! t.epoch-seq-af 1 (memory-order acquire-release)))
           (eff-len (fxmin (u8vector-length payload-u8)
                           (staging-framing-plan-effective-payload-bytes plan)))
           (rcpt (if (not (staging-framing-plan-admitted-by-law3? plan))
                   (make-staging-tx-receipt
                     (if (> risk-mnats +staging-law3-risk-cap-mnats+)
                       'fail-closed-law3
                       'fail-closed-oversize)
                     'rejected (staging-framing-plan-bucket-class plan) -1 0 eseq)
                   (staging-nm-async-send-capsule!
                     t.nm-scheduler kind slot ucan-slot eseq risk-mnats payload-u8 eff-len
                     0 0 on-ticket-armed on-cancel))))
      (atomic-box-set! t.last-receipt-ab rcpt (memory-order release))
      rcpt)))

(def (staging-wire-transport-last-receipt (tr : staging-ensemble-wire-transport))
  (atomic-box-ref (staging-ensemble-wire-transport-last-receipt-ab tr) (memory-order acquire)))

(def (staging-wire-transport-stats (tr : staging-ensemble-wire-transport)) => :list
  (using (t tr :- staging-ensemble-wire-transport)
    (append
      `((did . ,t.did)
        (assigned-peers . ,(concurrent-table-size t.peer-slot-map))
        (raw-slabs-sent . ,(atomic-fxbox-ref t.raw-slabs-sent-af (memory-order acquire)))
        (rx-slabs-recycled . ,(atomic-fxbox-ref t.rx-recycled-af (memory-order acquire)))
        (rx-pool . ,(slab-pool-stats t.rx-slab-pool))
        (tx-scratch-pool . ,(slab-pool-stats t.tx-scratch-pool))
        (nm-async-scheduler . ,(staging-nm-scheduler-stats t.nm-scheduler)))
      (staging-transport-stats t.staging-ep))))
