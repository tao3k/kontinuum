;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Pure-Scheme POO Realization of `EmuuKvSubsumptionAndNonPrefixEquivalence.lean` (`EMSUB-1..3`):
;;;   1. `EMSUB-1`: Zero-Pointer `Super32` Columnar Subsumption & `0`-Tombstone `DRed` Cone Projection,
;;;   2. `EMSUB-2`: Epoch-Fenced `(modelEpoch, plasticityEpoch, canonicalClauseDigest)` Position-Decoupled
;;;      Non-Prefix Canonical `EMUU-KV` Clause Equivalence Pool & Lazy Relative Rotary Phase Transport,
;;;   3. `EMSUB-3`: Split-Merkle `EMUU-KV` Delta-Cut Migration Over the `32 MiB` Universal Staging Ring
;;;      & `1/5` Selective `LeanPoo.FFI` (`closePending`) Envelope Recertification.
;;;
;;; Inherits `[ShannonSourceChannelContractMixin. EpistemicEnvelopeContractMixin.]` directly from
;;; `Std.Contracts` via `:clan/poo` C4 MRO — zero C/FFI, zero OS mutexes, zero `Any`, zero hardcoding.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .call force-object)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops rope-neox-f32!)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability)

(export
  default-canonical-cut-telemetry-sink
  reset-canonical-cut-metrics!
  canonical-cut-metrics
  EdvmCanonicalEmuuSubsumptionProto.
  (struct-out emuu-columnar-audit-receipt)
  (struct-out emuu-canonical-clause-key)
  (struct-out emuu-canonical-slab-entry)
  (struct-out emuu-canonical-pool)
  (struct-out emuu-split-merkle-block-op)
  (struct-out emuu-split-merkle-cut-packet)
  emuu-super32-columnar-dominance-audit
  emuu-clause-digest-u8
  emuu-canonical-key-equal?
  emuu-transport-rotary-pos
  emuu-transport-rotary-f32!
  emuu-canonical-pool-create
  emuu-canonical-pool-count
  emuu-canonical-pool-intern!
  emuu-canonical-pool-lookup
  emuu-canonical-nonprefix-dag-savings
  emuu-mount-canonical-slab-into-seq!
  emuu-split-merkle-build-delta-packet
  emuu-split-merkle-hydrate-cut!
  emuu-seqs-bit-identical?
  emuu-subsumption-selective-recertify!)

(declare (block) (standard-bindings) (extended-bindings))

(def default-canonical-cut-telemetry-sink
  (make-still-telemetry-sink
    6 '(canonical-slabs-interned canonical-nonprefix-hits canonical-cross-epoch-fenced
        split-merkle-shared-digests split-merkle-delta-slabs-shipped subsumption-selective-recerts)))

(def (%ccm-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! default-canonical-cut-telemetry-sink slot delta))
  (void))

(def (%ccm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-canonical-cut-telemetry-sink slot))) s))

(def (reset-canonical-cut-metrics!) => :void
  (telemetry-sink-reset! default-canonical-cut-telemetry-sink) (void))

(def (canonical-cut-metrics) => :list
  (list (cons 'canonical-slabs-interned        (%ccm-tel-ref 0))
        (cons 'canonical-nonprefix-hits        (%ccm-tel-ref 1))
        (cons 'canonical-cross-epoch-fenced    (%ccm-tel-ref 2))
        (cons 'split-merkle-shared-digests     (%ccm-tel-ref 3))
        (cons 'split-merkle-delta-slabs-shipped (%ccm-tel-ref 4))
        (cons 'subsumption-selective-recerts   (%ccm-tel-ref 5))))

(.def (EdvmCanonicalEmuuSubsumptionProto. self
        [ShannonSourceChannelContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'edvm-emuu-kv-canonical-subsumption-and-split-merkle-cut
  implementation-name: 'zero-pointer-super32-nonprefix-canonical-equivalence-and-delta-cut)

(force-object EdvmCanonicalEmuuSubsumptionProto.)

;; ── 1. Law `EMSUB-1`: Zero-Pointer `Super32` Columnar Subsumption Audit ──────

(defstruct emuu-columnar-audit-receipt
  ((cone-exact?             : :boolean)
   (emuu-coalesced-bursts   : :fixnum)
   (pointer-scatter-reads   : :fixnum)
   (emuu-resident-bytes     : :fixnum)
   (pointer-resident-bytes  : :fixnum)
   (emuu-tombstone-bytes    : :fixnum)
   (pointer-tombstone-bytes : :fixnum)
   (strictly-dominant?      : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#emuu-columnar-audit-receipt)

(def (emuu-super32-columnar-dominance-audit
       (live-slabs : :fixnum) (causal-edges : :fixnum) (retracted-slabs : :fixnum)
       (slab-bytes : :fixnum) (ptr-meta-bytes : :fixnum)
       (ancestors : :list) live-pred-fn dred-bitmap-fn)
  => emuu-columnar-audit-receipt
  (let* ((ptr-cone  (filter live-pred-fn ancestors))
         (dred-cone (filter dred-bitmap-fn ancestors))
         (cone-eq?  (if (equal? dred-cone ptr-cone) #t #f))
         (emuu-b    live-slabs)
         (ptr-b     (fx+ live-slabs causal-edges))
         (ptr-tomb  (fx* retracted-slabs slab-bytes))
         (emuu-res  (fx* live-slabs slab-bytes))
         (ptr-res   (fx+ emuu-res (fx* causal-edges ptr-meta-bytes) ptr-tomb))
         (dom?      (and cone-eq? (fx< emuu-b ptr-b) (fx< emuu-res ptr-res))))
    (make-emuu-columnar-audit-receipt
      cone-eq? emuu-b ptr-b emuu-res ptr-res 0 ptr-tomb dom?)))

;; ── 2. Law `EMSUB-2`: Position-Decoupled Non-Prefix Canonical `EMUU-KV` Pool ─

(defstruct emuu-canonical-clause-key
  ((model-epoch        : :fixnum)
   (plasticity-epoch   : :fixnum)
   (clause-digest      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#emuu-canonical-clause-key)

(defstruct emuu-canonical-slab-entry
  ((key           : emuu-canonical-clause-key)
   (canonical-pos : :fixnum)
   (slab-bytes    : :u8vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#emuu-canonical-slab-entry)

(defstruct emuu-canonical-pool
  ((entries-box : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#emuu-canonical-pool)

(def (emuu-clause-digest-u8 (buf : :u8vector)) => :fixnum
  (let ((n (u8vector-length buf)))
    (let lp ((i 0) (h #x14650FB0739D03))
      (if (fx>= i n)
        (:- (bitwise-and h #x3ffffffffffffff) :fixnum)
        (lp (fx+ i 1)
            (:- (bitwise-and (* (bitwise-xor h (u8vector-ref buf i)) 1099511628211)
                             #x3ffffffffffffff)
                :fixnum))))))

(def (emuu-canonical-key-equal? (a : emuu-canonical-clause-key)
                                (b : emuu-canonical-clause-key)) => :boolean
  (using ((ka a :- emuu-canonical-clause-key)
          (kb b :- emuu-canonical-clause-key))
    (and (fx= ka.model-epoch kb.model-epoch)
         (fx= ka.plasticity-epoch kb.plasticity-epoch)
         (fx= ka.clause-digest kb.clause-digest))))

(def (emuu-transport-rotary-pos (canonical-pos : :fixnum) (target-pos : :fixnum)) => :fixnum
  (fx+ canonical-pos (fx- target-pos canonical-pos)))

(def (emuu-transport-rotary-f32! (k-canonical : :f32vector) (out-k : :f32vector)
                                 (nkv : :fixnum) (hd : :fixnum)
                                 (canonical-pos : :fixnum) (target-pos : :fixnum)
                                 (rtheta : :flonum)) => :void
  (let ((eff-pos (emuu-transport-rotary-pos canonical-pos target-pos)))
    (let lp ((h 0))
      (when (fx< h nkv)
        (let ((off (fx* h hd)))
          (rope-neox-f32! k-canonical off out-k off hd eff-pos rtheta)
          (lp (fx+ h 1))))))
  (void))

(def (emuu-canonical-pool-create) => emuu-canonical-pool
  (make-emuu-canonical-pool (make-atomic-box '())))

(def (emuu-canonical-pool-count (pool : emuu-canonical-pool)) => :fixnum
  (length (:- (atomic-box-ref (emuu-canonical-pool-entries-box pool) (memory-order acquire)) :list)))

(def (emuu-canonical-pool-lookup (pool : emuu-canonical-pool)
                                 (key : emuu-canonical-clause-key))
  (using (q key :- emuu-canonical-clause-key)
    (let lp ((xs (:- (atomic-box-ref (emuu-canonical-pool-entries-box pool) (memory-order acquire)) :list))
             (saw-stale-epoch? #f))
      (if (null? xs)
        (begin
          (when saw-stale-epoch? (%ccm-tel! 2))
          #f)
        (let* ((ent (:- (car xs) emuu-canonical-slab-entry))
               (ek  (emuu-canonical-slab-entry-key ent)))
          (cond
            ((emuu-canonical-key-equal? ek key)
             (%ccm-tel! 1)
             ent)
            ((fx= (emuu-canonical-clause-key-clause-digest ek) q.clause-digest)
             (lp (cdr xs) #t))
            (else
             (lp (cdr xs) saw-stale-epoch?))))))))

(def (emuu-canonical-pool-intern! (pool : emuu-canonical-pool)
                                  (model-epoch : :fixnum)
                                  (plasticity-epoch : :fixnum)
                                  (canonical-pos : :fixnum)
                                  (slab-bytes : :u8vector))
  => emuu-canonical-slab-entry
  (let* ((dig (emuu-clause-digest-u8 slab-bytes))
         (key (make-emuu-canonical-clause-key model-epoch plasticity-epoch dig))
         (box (emuu-canonical-pool-entries-box pool)))
    (let cas-lp ()
      (let ((cur (:- (atomic-box-ref box (memory-order acquire)) :list)))
        (let find-lp ((xs cur))
          (if (null? xs)
            (let ((ent (make-emuu-canonical-slab-entry key canonical-pos (u8vector-copy slab-bytes))))
              (if (eq? (atomic-box-compare-and-swap! box cur (cons ent cur) (memory-order acquire-release)) cur)
                (begin (%ccm-tel! 0) ent)
                (cas-lp)))
            (let ((ent (:- (car xs) emuu-canonical-slab-entry)))
              (if (emuu-canonical-key-equal? (emuu-canonical-slab-entry-key ent) key)
                (begin (%ccm-tel! 1) ent)
                (find-lp (cdr xs))))))))))

(def (emuu-canonical-nonprefix-dag-savings
       (branch-permutations : :fixnum) (unique-clauses : :fixnum) (slab-bytes : :fixnum))
  (let* ((radix-bytes (fx* branch-permutations (fx* unique-clauses slab-bytes)))
         (emuu-bytes  (fx* unique-clauses slab-bytes))
         (gain        (exact->inexact
                        (.call EdvmCanonicalEmuuSubsumptionProto.
                               shannon-compression-gain radix-bytes emuu-bytes))))
    (values emuu-bytes radix-bytes (fx- radix-bytes emuu-bytes) gain)))

(def (emuu-mount-canonical-slab-into-seq! (arena : emmu-slab-arena)
                                          (seq : emmu-seq)
                                          (target-blk-idx : :fixnum)
                                          (entry : emuu-canonical-slab-entry)) => :fixnum
  (let lp ()
    (when (fx<= (emmu-seq-block-count seq) target-blk-idx)
      (when (fx< (emmu-seq-append-new-block! seq) 0)
        (error "emuu-mount-canonical-slab-into-seq!: arena exhausted" target-blk-idx))
      (lp)))
  (let* ((bid (emmu-seq-ensure-writable-block! seq target-blk-idx))
         (src (emuu-canonical-slab-entry-slab-bytes entry)))
    (emmu-slab-write-bytes! arena bid src 0 (u8vector-length src))
    bid))

;; ── 3. Law `EMSUB-3`: Split-Merkle `EMUU-KV` Delta-Cut Migration & Recert ────

(defstruct emuu-split-merkle-block-op
  ((block-idx     : :fixnum)
   (key           : emuu-canonical-clause-key)
   (canonical-pos : :fixnum)
   (delta-payload : :t)) ;; #f when shared on peer, :u8vector when delta shipped
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#emuu-split-merkle-block-op)

(defstruct emuu-split-merkle-cut-packet
  ((total-blocks            : :fixnum)
   (shared-slabs-on-peer    : :fixnum)
   (missing-delta-slabs     : :fixnum)
   (slab-payload-bytes      : :fixnum)
   (merkle-digest-bytes     : :fixnum)
   (monolithic-wire-bytes   : :fixnum)
   (split-merkle-wire-bytes : :fixnum)
   (shannon-wire-gain       : :flonum)
   (block-ops               : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#emuu-split-merkle-cut-packet)

(def (emuu-split-merkle-build-delta-packet
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       (peer-pool : emuu-canonical-pool)
       (model-epoch : :fixnum) (plasticity-epoch : :fixnum)
       (tokens-per-block : :fixnum) (merkle-digest-bytes : :fixnum := 32))
  => emuu-split-merkle-cut-packet
  (let* ((nblks (emmu-seq-block-count src-seq))
         (bpb   (emmu-slab-arena-bytes-per-block src-arena)))
    (let lp ((bi 0) (shared 0) (deltas 0) (ops-rev '()))
      (if (fx>= bi nblks)
        (let* ((mono-b (fx* nblks bpb))
               (wire-b (fx+ (fx* shared merkle-digest-bytes) (fx* deltas bpb)))
               (gain   (exact->inexact
                         (.call EdvmCanonicalEmuuSubsumptionProto.
                                shannon-compression-gain (fxmax 1 mono-b) (fxmax 1 wire-b)))))
          (when (fx> shared 0) (%ccm-tel! 3 shared))
          (when (fx> deltas 0) (%ccm-tel! 4 deltas))
          (make-emuu-split-merkle-cut-packet
            nblks shared deltas bpb merkle-digest-bytes mono-b wire-b gain (reverse ops-rev)))
        (let* ((bid (emmu-seq-block-at src-seq bi))
               (buf (make-u8vector bpb 0)))
          (when (fx>= bid 0) (emmu-slab-read-bytes! src-arena bid buf 0 bpb))
          (let* ((dig (emuu-clause-digest-u8 buf))
                 (key (make-emuu-canonical-clause-key model-epoch plasticity-epoch dig))
                 (cpos (fx* bi tokens-per-block))
                 (hit  (emuu-canonical-pool-lookup peer-pool key)))
            (if hit
              (lp (fx+ bi 1) (fx+ shared 1) deltas
                  (cons (make-emuu-split-merkle-block-op bi key cpos #f) ops-rev))
              (lp (fx+ bi 1) shared (fx+ deltas 1)
                  (cons (make-emuu-split-merkle-block-op bi key cpos buf) ops-rev)))))))))

(def (emuu-split-merkle-hydrate-cut!
       (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)
       (peer-pool : emuu-canonical-pool)
       (pkt : emuu-split-merkle-cut-packet)) => :boolean
  (let lp ((ops (emuu-split-merkle-cut-packet-block-ops pkt)))
    (if (null? ops)
      #t
      (using (op (:- (car ops) emuu-split-merkle-block-op) :- emuu-split-merkle-block-op)
        (if (u8vector? op.delta-payload)
          (using (k op.key :- emuu-canonical-clause-key)
            (let ((ent (emuu-canonical-pool-intern!
                         peer-pool k.model-epoch k.plasticity-epoch op.canonical-pos
                         (:- op.delta-payload :u8vector))))
              (emuu-mount-canonical-slab-into-seq! dst-arena dst-seq op.block-idx ent)
              (lp (cdr ops))))
          (let ((ent (emuu-canonical-pool-lookup peer-pool op.key)))
            (if (not ent)
              #f
              (begin
                (emuu-mount-canonical-slab-into-seq! dst-arena dst-seq op.block-idx ent)
                (lp (cdr ops))))))))))

(def (emuu-seqs-bit-identical? (a-arena : emmu-slab-arena) (a-seq : emmu-seq)
                               (b-arena : emmu-slab-arena) (b-seq : emmu-seq)) => :boolean
  (let ((na  (emmu-seq-block-count a-seq))
        (nb  (emmu-seq-block-count b-seq))
        (bpb (emmu-slab-arena-bytes-per-block a-arena)))
    (and (fx= na nb)
         (fx= bpb (emmu-slab-arena-bytes-per-block b-arena))
         (let ((ba (make-u8vector bpb 0))
               (bb (make-u8vector bpb 0)))
           (let lp ((bi 0))
             (if (fx>= bi na)
               #t
               (begin
                 (emmu-slab-read-bytes! a-arena (emmu-seq-block-at a-seq bi) ba 0 bpb)
                 (emmu-slab-read-bytes! b-arena (emmu-seq-block-at b-seq bi) bb 0 bpb)
                 (and (equal? ba bb) (lp (fx+ bi 1))))))))))

(def (emuu-subsumption-selective-recertify!
       (obl-table-handle : :t) (new-digest-bytes : :fixnum) (slab-bytes : :fixnum))
  (if (or (fx<= new-digest-bytes 0) (fx>= new-digest-bytes slab-bytes))
    (values #f 0 0)
    (let* ((touch #b00001)
           (pend  (formal-proof-kernel-pending-mask obl-table-handle touch))
           (cert  (formal-proof-kernel-close-pending-mask #b11111 #b11111 pend pend)))
      (when (and (= pend #b00001) (= cert #b11111))
        (%ccm-tel! 5))
      (values (and (= pend #b00001) (= cert #b11111)) pend cert))))
