;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Same-Host Zero-Copy POSIX `mmap`/SHM Off-Heap Slab Lane
;;; (`server/actor-protocol/shm-slab-lane.ss`, Lever H5).
;;;
;;; Combines `csrc/core/shm_slab_ring.c` (via minimal domain FFI `csrc/ffi-shm.ss`)
;;; with Bit-30 40-byte `SHM_SLAB_DESC` notification over mTLS (`fast-rpc-codec.ss`),
;;; bypassing Gambit GC heap allocation and AES-GCM payload encryption for
;;; same-host multi-process disaggregated P/D KV handoff (`> 20-100+ GB/s`).
;;; Grounded in `ActorFastRpcAndShmArenaSafety.lean` (Thms 5-9) and CBMC 6.11.0.

(import :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/emmu-kv/offheap-lane-planners
        :tao3k/kontinuum/runtime/emmu-kv/branch-steal-table
        :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-shm
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-codec
        :tao3k/kontinuum/server/actor-protocol/ensemble-host)

(export +shm-state-free+
        +shm-state-writing+
        +shm-state-sealed+
        +shm-state-retired+
        +shm-unpin-only+
        +shm-unpin-retire+
        +shm-unpin-recycle+
        shm-slab-ring
        shm-slab-ring?
        shm-slab-ring-ptr
        shm-slab-ring-path
        shm-slab-ring-region-id
        shm-slab-ring-n-slots
        shm-slab-ring-slot-bytes
        open-shm-slab-ring!
        close-shm-slab-ring!
        shm-ring-slot-file-offset
        shm-ring-slot-ptr-addr
        shm-ring-slot-word-parts
        shm-ring-acquire-write!
        shm-ring-abort-write!
        shm-ring-publish-bytes!
        shm-ring-publish-pattern!
        shm-ring-publish-and-notify!
        shm-ring-publish-pattern-and-notify!
        shm-ring-seal-raw!
        shm-ring-seal-raw-and-notify!
        shm-ring-acquire-seal-raw-batch!
        shm-ring-fill-seal-batch!
        shm-ring-seal-raw-batch-and-notify!
        shm-ring-fill-batch-and-notify!
        shm-ring-consume-batch!
        shm-ring-fill-seal-batch-par!
        shm-ring-fill-batch-par-and-notify!
        shm-ring-consume-batch-par!
        shm-par-choose-workers
        shm-ring-fill-seal-batch-adaptive!
        shm-ring-consume-batch-adaptive!
        shm-par-pool-stats
        merkle-kv-should-probe?
        merkle-kv-compute-chain
        merkle-kv-first-divergence
        merkle-kv-valid-prefix-len
        merkle-kv-plan-suffix
        merkle-kv-select-best-peer-idx
        +bs-state-free+
        +bs-state-parked+
        +bs-state-running-local+
        +bs-state-stolen-remote+
        +bs-state-completed+
        +bs-state-aborted+
        +bs-st-ok+
        +bs-st-already-claimed+
        +bs-st-stale-epoch+
        +bs-st-dirty+
        +bs-st-not-found+
        +bs-st-lease-expired+
        +bs-st-gen-exhausted+
        branch-lease-table
        branch-lease-table?
        branch-lease-table-n-slots
        open-branch-lease-table!
        close-branch-lease-table!
        branch-lease-word-parts
        branch-lease-slot-word
        branch-lease-park!
        branch-lease-mark-dirty!
        branch-lease-try-local-resume!
        branch-lease-try-steal!
        branch-lease-accept-result!
        branch-lease-cancel-race!
        branch-lease-reclaim-expired!
        branch-lease-stats
        shm-ring-copy-from-addr-seal!
        shm-ring-copy-to-addr!
        shm-ring-try-pin!
        shm-ring-unpin!
        shm-ring-try-recycle!
        shm-ring-reclaim-unpinned!
        shm-ring-verify-digest64?
        shm-ring-read-copy!
        shm-ring-with-pinned-desc
        shm-ring-pin-and-verify!
        shm-ring-digest64-u8
        shm-ring-digest64-scalar-u8
        shm-ring-digest-hw?
        shm-ring-four-domain-reclaimable?
        shm-ring-stats)

(def +shm-state-free+    0)
(def +shm-state-writing+ 1)
(def +shm-state-sealed+  2)
(def +shm-state-retired+ 3)

(def +shm-unpin-only+    0)
(def +shm-unpin-retire+  1)
(def +shm-unpin-recycle+ 2)

(defstruct shm-slab-ring
  ((ptr        : :t)
   (path       : :string)
   (region-id  : :fixnum)
   (n-slots    : :fixnum)
   (slot-bytes : :fixnum)
   (owner?     : :boolean)
   (closed-b   : :t))
  final: #t)

(def (%assert-open-ring (r : shm-slab-ring))
  (when (fx= (atomic-fxbox-ref r.closed-b (memory-order acquire)) 1)
    (error "shm-slab-ring already closed" r.path))
  r.ptr)

(def (open-shm-slab-ring! (path : :string)
                          region-id: (region-id : :fixnum := 1)
                          n-slots: (n-slots : :fixnum := 256)
                          slot-bytes: (slot-bytes : :fixnum := 65536)
                          create?: (create? : :boolean := #t))
  => shm-slab-ring
  (let ((ptr (if create?
               (c-kont-shm-ring-create path region-id n-slots slot-bytes)
               (c-kont-shm-ring-open path))))
    (unless ptr
      (error (if create? "kont_shm_ring_create failed" "kont_shm_ring_open failed")
             path region-id n-slots slot-bytes))
    (make-shm-slab-ring ptr path
                        (:- (c-kont-shm-ring-region-id ptr) :fixnum)
                        (:- (c-kont-shm-ring-n-slots ptr) :fixnum)
                        (:- (c-kont-shm-ring-slot-bytes ptr) :fixnum)
                        create?
                        (make-atomic-fxbox 0))))

(def (close-shm-slab-ring! (r : shm-slab-ring)
                           unlink?: (unlink? : :boolean := #f)) => :void
  (when (fx= (atomic-fxbox-swap! r.closed-b 1 (memory-order acquire-release)) 0)
    (c-kont-shm-ring-close r.ptr (if unlink? 1 0)))
  (void))

(def (shm-ring-slot-file-offset (r : shm-slab-ring) (slot-idx : :fixnum))
  (c-kont-shm-ring-slot-file-offset (%assert-open-ring r) slot-idx))

(def (shm-ring-slot-ptr-addr (r : shm-slab-ring) (slot-idx : :fixnum))
  (c-kont-shm-ring-slot-ptr-addr (%assert-open-ring r) slot-idx))

(def (shm-ring-slot-word-parts (r : shm-slab-ring) (slot-idx : :fixnum))
  (let ((w (c-kont-shm-ring-slot-word (%assert-open-ring r) slot-idx)))
    (values (:- (bitwise-and (arithmetic-shift w -62) #x3) :fixnum)
            (:- (bitwise-and (arithmetic-shift w -48) #x3fff) :fixnum)
            (bitwise-and w #xffffffffffff))))

(def (shm-ring-acquire-write! (r : shm-slab-ring) (scratch2 :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (out (or scratch2 (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-acquire-write ptr out) 1)
      (values (:- (u64vector-ref out 0) :fixnum) (u64vector-ref out 1))
      (values #f 0))))

(def (shm-ring-abort-write! (r : shm-slab-ring) (slot-idx : :fixnum) epoch) => :boolean
  (fx= (c-kont-shm-ring-abort-write (%assert-open-ring r) slot-idx epoch) 1))

(def (shm-ring-publish-bytes! (r : shm-slab-ring) (src : :u8vector)
                              stream-id: (stream-id : :fixnum := 0)
                              block-idx: (block-idx : :fixnum := 0)
                              len: (len : :fixnum := -1)
                              audit-0ulp?: (audit-0ulp? : :boolean := #t)
                              scratch: (scratch :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (n   (if (fx< len 0) (u8vector-length src) len))
         (out (or scratch (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-acquire-write ptr out) 0)
      #f
      (let ((sl (:- (u64vector-ref out 0) :fixnum))
            (ep (u64vector-ref out 1)))
        (if (fx= (c-kont-shm-ring-write-seal ptr sl ep src n stream-id block-idx
                                             (if audit-0ulp? 1 0) out) 1)
          (vector ep r.region-id sl 0 n (u64vector-ref out 0) stream-id block-idx)
          (begin
            (c-kont-shm-ring-abort-write ptr sl ep)
            #f))))))

;; Zero-Scheme-copy off-heap producer: fills pattern straight inside `MAP_SHARED` page.
(def (shm-ring-publish-pattern! (r : shm-slab-ring) (seed-byte : :fixnum) (len : :fixnum)
                                stream-id: (stream-id : :fixnum := 0)
                                block-idx: (block-idx : :fixnum := 0)
                                audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                scratch: (scratch :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (out (or scratch (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-acquire-write ptr out) 0)
      #f
      (let ((sl (:- (u64vector-ref out 0) :fixnum))
            (ep (u64vector-ref out 1)))
        (if (fx= (c-kont-shm-ring-fill-seal ptr sl ep seed-byte len stream-id block-idx
                                            (if audit-0ulp? 1 0) out) 1)
          (vector ep r.region-id sl 0 len (u64vector-ref out 0) stream-id block-idx)
          (begin
            (c-kont-shm-ring-abort-write ptr sl ep)
            #f))))))

(def (%notify-desc! (ehost : ensemble-actor-host) (peer-did : :string)
                    (actor-name : :string) (desc : :vector) (seqno : :fixnum))
  (let ((item (encode-fast-rpc-shm-desc
                actor-name
                (shm-desc-epoch desc) (shm-desc-region-id desc)
                (shm-desc-slot-idx desc) (shm-desc-byte-off desc)
                (shm-desc-byte-len desc) (shm-desc-digest64 desc)
                (shm-desc-stream-id desc) (shm-desc-block-idx desc)
                seqno +frpc-flag-oneway+)))
    (ensemble-host-send-fast-rpc! ehost peer-did item)
    desc))

(def (shm-ring-publish-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                   (peer-did : :string) (actor-name : :string)
                                   (src : :u8vector)
                                   stream-id: (stream-id : :fixnum := 0)
                                   block-idx: (block-idx : :fixnum := 0)
                                   len: (len : :fixnum := -1)
                                   audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                   seqno: (seqno : :fixnum := 0)
                                   scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-publish-bytes! r src stream-id: stream-id block-idx: block-idx
                                       len: len audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

(def (shm-ring-publish-pattern-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                           (peer-did : :string) (actor-name : :string)
                                           (seed-byte : :fixnum) (len : :fixnum)
                                           stream-id: (stream-id : :fixnum := 0)
                                           block-idx: (block-idx : :fixnum := 0)
                                           audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                           seqno: (seqno : :fixnum := 0)
                                           scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-publish-pattern! r seed-byte len stream-id: stream-id block-idx: block-idx
                                         audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

;; Seal an already-populated off-heap `MAP_SHARED` slot without sending an mTLS frame.
(def (shm-ring-seal-raw! (r : shm-slab-ring) (slot-idx : :fixnum) epoch (len : :fixnum)
                         stream-id: (stream-id : :fixnum := 0)
                         block-idx: (block-idx : :fixnum := 0)
                         audit-0ulp?: (audit-0ulp? : :boolean := #f)
                         scratch: (scratch :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (out (or scratch (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-seal-raw ptr slot-idx epoch len stream-id block-idx
                                       (if audit-0ulp? 1 0) out) 1)
      (vector epoch r.region-id slot-idx 0 len (u64vector-ref out 0) stream-id block-idx)
      (begin (c-kont-shm-ring-abort-write ptr slot-idx epoch) #f))))

;; Seal an already-populated off-heap `MAP_SHARED` slot (zero byte copy: e.g. written
;; in-place by C11 KV arena / Metal DMA) and send its 40B Bit-30 descriptor over mTLS.
(def (shm-ring-seal-raw-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                    (peer-did : :string) (actor-name : :string)
                                    (slot-idx : :fixnum) epoch (len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    block-idx: (block-idx : :fixnum := 0)
                                    audit-0ulp?: (audit-0ulp? : :boolean := #f)
                                    seqno: (seqno : :fixnum := 0)
                                    scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-seal-raw! r slot-idx epoch len
                                  stream-id: stream-id block-idx: block-idx
                                  audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

;; --- Lever H10a: Single-FFI-crossing batch seal / notify / consume ---

(def (shm-ring-acquire-seal-raw-batch! (r : shm-slab-ring) (count : :fixnum) (byte-len : :fixnum)
                                       stream-id: (stream-id : :fixnum := 0)
                                       base-block-idx: (b0 : :fixnum := 0)
                                       audit-0ulp?: (audit? : :boolean := #f)
                                       out-u64: (out-opt :? :t := #f))
  (let ((out (or out-opt (make-u64vector (fx* count 4)))))
    (and (fx= (c-kont-shm-seal-raw-batch (%assert-open-ring r) count byte-len stream-id b0
                                         (if audit? 1 0) out) 1)
         out)))

(def (shm-ring-fill-seal-batch! (r : shm-slab-ring) (count : :fixnum)
                                (seed-base : :fixnum) (byte-len : :fixnum)
                                stream-id: (stream-id : :fixnum := 0)
                                base-block-idx: (b0 : :fixnum := 0)
                                audit-0ulp?: (audit? : :boolean := #t)
                                out-u64: (out-opt :? :t := #f))
  (let ((out (or out-opt (make-u64vector (fx* count 4)))))
    (and (fx= (c-kont-shm-fill-batch (%assert-open-ring r) count seed-base byte-len stream-id b0
                                     (if audit? 1 0) out) 1)
         out)))

(def (shm-ring-seal-raw-batch-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                          (peer-did : :string) (actor-name : :string)
                                          (count : :fixnum) (byte-len : :fixnum)
                                          stream-id: (stream-id : :fixnum := 0)
                                          base-block-idx: (b0 : :fixnum := 0)
                                          audit-0ulp?: (audit? : :boolean := #f)
                                          out-u64: (out-opt :? :t := #f))
  (let ((out (shm-ring-acquire-seal-raw-batch! r count byte-len stream-id: stream-id
                                               base-block-idx: b0 audit-0ulp?: audit? out-u64: out-opt)))
    (when out
      (ensemble-host-send-fast-rpc!
        ehost peer-did
        (encode-fast-rpc-shm-desc-batch actor-name r.region-id stream-id count out)))
    out))

(def (shm-ring-fill-batch-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                      (peer-did : :string) (actor-name : :string)
                                      (count : :fixnum) (seed-base : :fixnum) (byte-len : :fixnum)
                                      stream-id: (stream-id : :fixnum := 0)
                                      base-block-idx: (b0 : :fixnum := 0)
                                      audit-0ulp?: (audit? : :boolean := #t)
                                      out-u64: (out-opt :? :t := #f))
  (let ((out (shm-ring-fill-seal-batch! r count seed-base byte-len stream-id: stream-id
                                        base-block-idx: b0 audit-0ulp?: audit? out-u64: out-opt)))
    (when out
      (ensemble-host-send-fast-rpc!
        ehost peer-did
        (encode-fast-rpc-shm-desc-batch actor-name r.region-id stream-id count out)))
    out))

;; Single FFI call: pins, verifies 4-lane hardware CRC32C-64 (if `audit-0ulp?`),
;; and unpins/recycles all `count` slots in a decoded opcode-10 batch payload.
(def (shm-ring-consume-batch! (r : shm-slab-ring) (batch : :vector)
                              audit-0ulp?: (audit? : :boolean := #t)
                              auto-recycle?: (rec? : :boolean := #t)) => :fixnum
  (if (not (fx= (shm-batch-region-id batch) r.region-id))
    0
    (:- (c-kont-shm-consume-batch (%assert-open-ring r) (shm-batch-count batch)
                                  (shm-batch-u64 batch) (if audit? 1 0)
                                  (if rec? +shm-unpin-recycle+ +shm-unpin-only+))
        :fixnum)))

;; --- Lever H5b-par: Persistent Multi-Core Parallel Batch Fill / Audit0ULP ---

(def (shm-ring-fill-seal-batch-par! (r : shm-slab-ring) (count : :fixnum)
                                    (seed-base : :fixnum) (byte-len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    base-block-idx: (b0 : :fixnum := 0)
                                    audit-0ulp?: (audit? : :boolean := #t)
                                    workers: (workers : :fixnum := 4)
                                    out-u64: (out-opt :? :t := #f))
  (let ((out (or out-opt (make-u64vector (fx* count 4)))))
    (and (fx= (c-kont-shm-fill-batch-par (%assert-open-ring r) count seed-base byte-len
                                         stream-id b0 (if audit? 1 0) workers out) 1)
         out)))

(def (shm-ring-fill-batch-par-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                          (peer-did : :string) (actor-name : :string)
                                          (count : :fixnum) (seed-base : :fixnum) (byte-len : :fixnum)
                                          stream-id: (stream-id : :fixnum := 0)
                                          base-block-idx: (b0 : :fixnum := 0)
                                          audit-0ulp?: (audit? : :boolean := #t)
                                          workers: (workers : :fixnum := 4)
                                          out-u64: (out-opt :? :t := #f))
  (let ((out (shm-ring-fill-seal-batch-par! r count seed-base byte-len stream-id: stream-id
                                            base-block-idx: b0 audit-0ulp?: audit?
                                            workers: workers out-u64: out-opt)))
    (when out
      (ensemble-host-send-fast-rpc!
        ehost peer-did
        (encode-fast-rpc-shm-desc-batch actor-name r.region-id stream-id count out)))
    out))

(def (shm-ring-consume-batch-par! (r : shm-slab-ring) (batch : :vector)
                                  audit-0ulp?: (audit? : :boolean := #t)
                                  auto-recycle?: (rec? : :boolean := #t)
                                  workers: (workers : :fixnum := 4)) => :fixnum
  (if (not (fx= (shm-batch-region-id batch) r.region-id))
    0
    (:- (c-kont-shm-consume-batch-par (%assert-open-ring r) (shm-batch-count batch)
                                      (shm-batch-u64 batch) (if audit? 1 0)
                                      (if rec? +shm-unpin-recycle+ +shm-unpin-only+) workers)
        :fixnum)))

;; --- Lever H13a: Contention-Aware Adaptive Dynamic Work-Stealing Batch ---

(def (shm-par-choose-workers (count : :fixnum) (byte-len : :fixnum)
                             (pressure-pct : :fixnum) (max-workers : :fixnum := 8)) => :fixnum
  (:- (oh-par-choose-workers-pure count byte-len pressure-pct max-workers) :fixnum))

(def (shm-ring-fill-seal-batch-adaptive! (r : shm-slab-ring) (count : :fixnum)
                                         (seed-base : :fixnum) (byte-len : :fixnum)
                                         stream-id: (stream-id : :fixnum := 0)
                                         base-block-idx: (b0 : :fixnum := 0)
                                         audit-0ulp?: (audit? : :boolean := #t)
                                         pressure-pct: (press : :fixnum := 0)
                                         max-workers: (maxw : :fixnum := 8)
                                         out-u64: (out-opt :? :t := #f))
  (let ((out (or out-opt (make-u64vector (fx* count 4)))))
    (and (fx= (c-kont-shm-fill-batch-adaptive (%assert-open-ring r) count seed-base byte-len
                                              stream-id b0 (if audit? 1 0) press maxw out) 1)
         out)))

(def (shm-ring-consume-batch-adaptive! (r : shm-slab-ring) (batch : :vector)
                                       audit-0ulp?: (audit? : :boolean := #t)
                                       auto-recycle?: (rec? : :boolean := #t)
                                       pressure-pct: (press : :fixnum := 0)
                                       max-workers: (maxw : :fixnum := 8)) => :fixnum
  (if (not (fx= (shm-batch-region-id batch) r.region-id))
    0
    (:- (c-kont-shm-consume-batch-adaptive (%assert-open-ring r) (shm-batch-count batch)
                                           (shm-batch-u64 batch) (if audit? 1 0)
                                           (if rec? +shm-unpin-recycle+ +shm-unpin-only+)
                                           press maxw)
        :fixnum)))

(def (shm-par-pool-stats) => :list
  (let ((out (make-u64vector 4)))
    (c-kont-shm-par-pool-stats out)
    `((dispatches . ,(u64vector-ref out 0))
      (total-claims . ,(u64vector-ref out 1))
      (helper-steals . ,(u64vector-ref out 2))
      (clamped-serial . ,(u64vector-ref out 3)))))

;; --- Lever H14a: Bi-Temporal Causal Merkle KV-Prefix C11 Primitives ---

(def (merkle-kv-should-probe? (prompt-tokens : :fixnum)) => :boolean
  (fx= (mkv-should-probe-pure prompt-tokens) 1))

(def (merkle-kv-compute-chain model-digest (quant-mode : :fixnum)
                              zones-u32 digests-u64
                              count: (cnt : :fixnum := -1)
                              out-u8: (out-opt :? :t := #f))
  (let* ((n   (if (fx< cnt 0) (u32vector-length zones-u32) cnt))
         (out (or out-opt (make-u8vector (fx* n 32)))))
    (and (fx= (mkv-compute-chain! model-digest quant-mode n zones-u32 digests-u64 out) 1)
         out)))

(def (merkle-kv-first-divergence (chain-a : :u8vector) (chain-b : :u8vector)
                                 count: (cnt : :fixnum := -1)) => :fixnum
  (let* ((na (fxquotient (u8vector-length chain-a) 32))
         (nb (fxquotient (u8vector-length chain-b) 32))
         (n  (if (fx< cnt 0) (fxmin na nb) cnt)))
    (:- (mkv-first-divergence-pure chain-a chain-b n) :fixnum)))

(def (merkle-kv-valid-prefix-len fact-kts-u64 zones-u32 max-valid-kt dirty-zone-mask
                                 count: (cnt : :fixnum := -1)) => :fixnum
  (let ((n (if (fx< cnt 0) (u64vector-length fact-kts-u64) cnt)))
    (:- (mkv-valid-prefix-len-pure fact-kts-u64 zones-u32 n max-valid-kt dirty-zone-mask) :fixnum)))

;; --- Lever H14b & H15: Suffix Planning, Peer Select & Wait-Free Branch Lease Table ---

(def +bs-state-free+          0)
(def +bs-state-parked+        1)
(def +bs-state-running-local+ 2)
(def +bs-state-stolen-remote+ 3)
(def +bs-state-completed+     4)
(def +bs-state-aborted+       5)

(def +bs-st-ok+               0)
(def +bs-st-already-claimed+  1)
(def +bs-st-stale-epoch+      2)
(def +bs-st-dirty+            3)
(def +bs-st-not-found+        4)
(def +bs-st-lease-expired+    5)
(def +bs-st-gen-exhausted+    6)

(def (merkle-kv-plan-suffix (total-blocks : :fixnum) (match-len : :fixnum))
  (let ((out (make-u32vector 2)))
    (bs-plan-suffix-pure! total-blocks match-len out)
    (values (:- (u32vector-ref out 0) :fixnum)
            (:- (u32vector-ref out 1) :fixnum))))

(def (merkle-kv-select-best-peer-idx (n : :fixnum) (live-u8 : :u8vector)
                                     (retracted-u8 : :u8vector) match-u32) => :fixnum
  (:- (bs-select-best-peer-pure n live-u8 retracted-u8 match-u32) :fixnum))

(defstruct branch-lease-table
  ((ptr      : :t)
   (n-slots  : :fixnum)
   (closed-b : :t))
  final: #t)

(def (%assert-open-bst (t : branch-lease-table))
  (when (fx= (atomic-fxbox-ref t.closed-b (memory-order acquire)) 1)
    (error "branch-lease-table already closed"))
  t.ptr)

(def (open-branch-lease-table! (n-slots : :fixnum := 256)) => branch-lease-table
  (let ((p (bs-table-create n-slots)))
    (unless p (error "bs-table-create failed" n-slots))
    (make-branch-lease-table p (bs-table-n-slots p) (make-atomic-fxbox 0))))

(def (close-branch-lease-table! (t : branch-lease-table)) => :void
  (when (fx= (atomic-fxbox-swap! t.closed-b 1 (memory-order acquire-release)) 0)
    (bs-table-destroy! t.ptr))
  (void))

(def (branch-lease-word-parts w)
  (values (:- (bs-word-state w) :fixnum)
          (not (fx= (:- (bs-word-dirty w) :fixnum) 0))
          (:- (bs-word-gen w) :fixnum)
          (bs-word-epoch w)))

(def (branch-lease-slot-word (t : branch-lease-table) (slot : :fixnum))
  (bs-slot-word (%assert-open-bst t) slot))

(def (branch-lease-park! (t : branch-lease-table) (slot : :fixnum) branch-id race-epoch
                         park-kt (min-cut-pos : :fixnum) (block-count : :fixnum)
                         (root32 : :u8vector))
  (bs-slot-park! (%assert-open-bst t) slot branch-id race-epoch
                      park-kt min-cut-pos block-count root32))

(def (branch-lease-mark-dirty! (t : branch-lease-table) (slot : :fixnum)) => :fixnum
  (bs-slot-mark-dirty! (%assert-open-bst t) slot))

(def (branch-lease-try-local-resume! (t : branch-lease-table) (slot : :fixnum) cur-race-epoch)
  (bs-slot-try-local-resume! (%assert-open-bst t) slot cur-race-epoch))

(def (branch-lease-try-steal! (t : branch-lease-table) (slot : :fixnum)
                              cur-race-epoch deadline-ns)
  (bs-slot-try-steal! (%assert-open-bst t) slot cur-race-epoch deadline-ns))

(def (branch-lease-accept-result! (t : branch-lease-table) (slot : :fixnum)
                                  (claim-gen : :fixnum) claim-epoch cur-race-epoch
                                  (result-val : :fixnum) result-digest64)
  (bs-slot-accept-result! (%assert-open-bst t) slot claim-gen claim-epoch
                               cur-race-epoch result-val result-digest64))

(def (branch-lease-cancel-race! (t : branch-lease-table) (slot : :fixnum) fence-epoch) => :fixnum
  (bs-slot-cancel-race! (%assert-open-bst t) slot fence-epoch))

(def (branch-lease-reclaim-expired! (t : branch-lease-table) now-ns) => :fixnum
  (bs-table-reclaim-expired! (%assert-open-bst t) now-ns))

(def (branch-lease-stats (t : branch-lease-table)) => :list
  (bs-table-stats (%assert-open-bst t)))

;; Direct off-heap raw address copy (0 B Gambit GC heap) for expert / KV bridge.
(def (shm-ring-copy-from-addr-seal! (r : shm-slab-ring) (slot-idx : :fixnum) epoch
                                    src-addr (len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    block-idx: (block-idx : :fixnum := 0)
                                    audit-0ulp?: (audit? : :boolean := #t)
                                    scratch: (scratch :? :t := #f))
  (let ((out (or scratch (make-u64vector 1))))
    (and (fx= (c-kont-shm-copy-from-addr-seal (%assert-open-ring r) slot-idx epoch src-addr len
                                              stream-id block-idx (if audit? 1 0) out) 1)
         (u64vector-ref out 0))))

(def (shm-ring-copy-to-addr! (r : shm-slab-ring) (slot-idx : :fixnum) epoch
                             dst-addr (max-len : :fixnum)) => :fixnum
  (:- (c-kont-shm-copy-to-addr (%assert-open-ring r) slot-idx epoch dst-addr max-len) :fixnum))

(def (shm-ring-try-pin! (r : shm-slab-ring) (slot-idx : :fixnum) want-epoch) => :boolean
  (fx= (c-kont-shm-ring-try-pin (%assert-open-ring r) slot-idx want-epoch) 1))

(def (shm-ring-unpin! (r : shm-slab-ring) (slot-idx : :fixnum)
                      (mode : :fixnum := +shm-unpin-only+)) => :boolean
  (fx= (c-kont-shm-ring-unpin (%assert-open-ring r) slot-idx mode) 1))

(def (shm-ring-try-recycle! (r : shm-slab-ring) (slot-idx : :fixnum)) => :boolean
  (fx= (c-kont-shm-ring-try-recycle (%assert-open-ring r) slot-idx) 1))

(def (shm-ring-reclaim-unpinned! (r : shm-slab-ring)) => :fixnum
  (:- (c-kont-shm-ring-reclaim-unpinned (%assert-open-ring r)) :fixnum))

(def (shm-ring-verify-digest64? (r : shm-slab-ring) (slot-idx : :fixnum)
                                want-epoch want-digest64
                                (require-0ulp? : :boolean := #t)) => :boolean
  (fx= (c-kont-shm-ring-verify-digest64 (%assert-open-ring r) slot-idx want-epoch
                                        want-digest64 (if require-0ulp? 1 0)) 1))

(def (shm-ring-read-copy! (r : shm-slab-ring) (slot-idx : :fixnum) want-epoch
                          (dst : :u8vector) (max-len : :fixnum := -1)) => :fixnum
  (let ((cap (if (fx< max-len 0) (u8vector-length dst) max-len)))
    (:- (c-kont-shm-ring-read-copy (%assert-open-ring r) slot-idx want-epoch dst cap) :fixnum)))

;; Pin + optional hardware CRC32C-64 `Audit0ULP` verification returning ownership
;; to the caller (used by `engine-actor.ss` `/kv` sink for zero-copy P/D staging).
;; On failure any acquired pin is immediately released & recycled (`0` leaks).
(def (shm-ring-pin-and-verify! (r : shm-slab-ring) (desc : :vector)
                               audit-0ulp?: (audit-0ulp? : :boolean := #t))
  (let ((rid  (shm-desc-region-id desc))
        (sl   (shm-desc-slot-idx desc))
        (ep   (shm-desc-epoch desc))
        (dig  (shm-desc-digest64 desc)))
    (cond
     ((not (fx= rid r.region-id)) (values #f 'region-mismatch))
     ((not (shm-ring-try-pin! r sl ep)) (values #f 'stale-or-unsealed))
     ((and audit-0ulp? (not (shm-ring-verify-digest64? r sl ep dig #t)))
      (shm-ring-unpin! r sl +shm-unpin-recycle+)
      (values #f 'digest-mismatch))
     (else (values #t sl)))))

;; Scoped consumer pin helper: validates region-id, pins with exact 48-bit epoch
;; (No-ABA), optionally verifies 4-lane hardware CRC32C-64 off-heap (`Audit0ULP`),
;; executes `(thunk r slot-idx epoch byte-len)`, and guarantees unpin/recycle.
(def (shm-ring-with-pinned-desc (r : shm-slab-ring) (desc : :vector) thunk
                                audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                auto-recycle?: (auto-recycle? : :boolean := #t))
  (let ((sl   (shm-desc-slot-idx desc))
        (ep   (shm-desc-epoch desc))
        (blen (shm-desc-byte-len desc)))
    (let-values (((ok? why) (shm-ring-pin-and-verify! r desc audit-0ulp?: audit-0ulp?)))
      (if (not ok?)
        (values #f why)
        (let ((unpin-mode (if auto-recycle? +shm-unpin-recycle+ +shm-unpin-only+)))
          (dynamic-wind void
            (lambda () (values #t (thunk r sl ep blen)))
            (lambda () (shm-ring-unpin! r sl unpin-mode))))))))

;; Pure Gambit 256-entry reflected Castagnoli CRC32C table (0x82F63B78) +
;; 4-lane scalar digest64 bit-exact with ARM64/SSE4.2 HW `kont_shm_digest64_bytes`.
(def %shm-crc32c-table
  (let ((tbl (make-u32vector 256 0)))
    (let lp ((i 0))
      (when (fx< i 256)
        (let bit ((k 0) (c i))
          (if (fx< k 8)
            (let ((shifted (arithmetic-shift c -1)))
              (bit (fx+ k 1)
                   (if (fx= (bitwise-and c 1) 1)
                     (bitwise-xor shifted #x82F63B78)
                     shifted)))
            (u32vector-set! tbl i c)))
        (lp (fx+ i 1))))
    tbl))

(def (%shm-crc32c-u8 c b)
  (bitwise-xor (u32vector-ref %shm-crc32c-table (fxand (bitwise-xor c b) #xFF))
               (arithmetic-shift c -8)))

(def (%shm-crc32c-u32 c w)
  (let* ((c (%shm-crc32c-u8 c (bitwise-and w #xFF)))
         (c (%shm-crc32c-u8 c (bitwise-and (arithmetic-shift w -8) #xFF)))
         (c (%shm-crc32c-u8 c (bitwise-and (arithmetic-shift w -16) #xFF))))
    (%shm-crc32c-u8 c (bitwise-and (arithmetic-shift w -24) #xFF))))

(def (%shm-crc32c-u64 c w)
  (%shm-crc32c-u32 (%shm-crc32c-u32 c (bitwise-and w #xFFFFFFFF))
                   (bitwise-and (arithmetic-shift w -32) #xFFFFFFFF)))

(def (%shm-crc32c-slice8 c src off)
  (let lp ((k 0) (acc c))
    (if (fx< k 8)
      (lp (fx+ k 1) (%shm-crc32c-u8 acc (u8vector-ref src (fx+ off k))))
      acc)))

(def (%shm-fmix64 h)
  (let* ((m #xFFFFFFFFFFFFFFFF)
         (h (bitwise-and (bitwise-xor h (arithmetic-shift h -33)) m))
         (h (bitwise-and (* h #xFF51AFD7ED558CCD) m))
         (h (bitwise-and (bitwise-xor h (arithmetic-shift h -33)) m))
         (h (bitwise-and (* h #xC4CEB9FE1A85EC53) m)))
    (bitwise-and (bitwise-xor h (arithmetic-shift h -33)) m)))

(def (shm-ring-digest64-u8 (src : :u8vector) (len : :fixnum := -1))
  (c-kont-shm-digest64-u8 src (if (fx< len 0) (u8vector-length src) len)))

(def (shm-ring-digest64-scalar-u8 (src : :u8vector) (len : :fixnum := -1))
  (let ((n (if (fx< len 0) (u8vector-length src) (fxmin len (u8vector-length src)))))
    (let lp ((i 0) (c0 #xFFFFFFFF) (c1 #xA5A55A5A) (c2 #x3C6EF372) (c3 #x510E527F))
      (if (fx<= (fx+ i 32) n)
        (lp (fx+ i 32)
            (%shm-crc32c-slice8 c0 src i)
            (%shm-crc32c-slice8 c1 src (fx+ i 8))
            (%shm-crc32c-slice8 c2 src (fx+ i 16))
            (%shm-crc32c-slice8 c3 src (fx+ i 24)))
        (let lp8 ((j i) (a0 c0))
          (if (fx<= (fx+ j 8) n)
            (lp8 (fx+ j 8) (%shm-crc32c-slice8 a0 src j))
            (let lp1 ((k j) (b0 a0))
              (if (fx< k n)
                (lp1 (fx+ k 1) (%shm-crc32c-u8 b0 (u8vector-ref src k)))
                (let* ((lo (%shm-crc32c-u32 (%shm-crc32c-u64 b0 n) c2))
                       (hi (%shm-crc32c-u32 (%shm-crc32c-u64 c1 (bitwise-xor n #x9E3779B97F4A7C15)) c3)))
                  (%shm-fmix64 (bitwise-ior (arithmetic-shift hi 32) lo)))))))))))

(def (shm-ring-digest-hw?) => :boolean
  (fx= (c-kont-shm-digest-is-hw) 1))

(def (shm-ring-four-domain-reclaimable? (r : shm-slab-ring) (slot-idx : :fixnum)
                                        retire-ep cpu-safe gpu-fence min-parked) => :boolean
  (let ((w (c-kont-shm-ring-slot-word (%assert-open-ring r) slot-idx)))
    (fx= (shm-four-domain-reclaimable-pure retire-ep cpu-safe gpu-fence min-parked w) 1)))

(def (shm-ring-stats (r : shm-slab-ring)) => :list
  (let ((out (make-u64vector 6)))
    (c-kont-shm-ring-stats (%assert-open-ring r) out)
    `((region-id . ,r.region-id)
      (n-slots . ,(u64vector-ref out 0))
      (slot-bytes . ,(u64vector-ref out 1))
      (published . ,(u64vector-ref out 2))
      (recycled . ,(u64vector-ref out 3))
      (active-sealed . ,(u64vector-ref out 4))
      (total-pins . ,(u64vector-ref out 5)))))
