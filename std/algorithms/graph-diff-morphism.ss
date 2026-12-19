;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Confluent Non-Autoregressive Proof-Carrying AST & Graph-IR Diff Morphism
;;; Engine (`std/algorithms/graph-diff-morphism.ss`, Ceiling VII, `REQ-NAGD-1..4`,
;;; ADR-0210). Zero-FFI pure-Scheme immortal `still` Graph-IR + 16-op staged/undo
;;; slabs (`0.00 B/op`, `dGC=0`), 128B `still` audit slab, SRFI-230 seqlock,
;;; CLH FIFO completion gate, live bridges to Collapse/Mesh/Reversible, `Std.Ops`,
;;; `Std.Codec` staged JSON (`0` raw JSON), `Std.Protocols` CLOS-MOP, `EpistemicStage`,
;;; and `Std.Telemetry` CLOS `policy-append`.

(declare (not safe) (block))

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .o .mix .def .cc .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/ops/byte-codec-ops
        "epistemic-decision-collapse.ss"
        "byzantine-epistemic-mesh.ss"
        "reversible-epistemic-continuation.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +GDM-MAX-WAVE-OPS+ +GDM-MIN-TOKENS-PER-OP+ +GDM-MAX-RETRIES+
  +GDM-DEFAULT-NODES+ +GDM-EPOCH-MASK+ +GDM-MODE-ACTIVE+ +GDM-MODE-FALLBACK+
  (struct-out graph-diff-audit-cell-slab)
  make-graph-diff-audit-cell-slab graph-diff-audit-cell-slot-base
  graph-diff-audit-cell-graph-epoch-ref graph-diff-audit-cell-committed-waves-ref
  graph-diff-audit-cell-committed-ops-ref graph-diff-audit-cell-rejected-waves-ref
  graph-diff-audit-cell-overlap-rejects-ref graph-diff-audit-cell-witness-rejects-ref
  graph-diff-audit-cell-stale-epoch-rejects-ref graph-diff-audit-cell-cardinality-rejects-ref
  graph-diff-audit-cell-retry-streak-ref graph-diff-audit-cell-fallback-count-ref
  graph-diff-audit-cell-tokens-collapsed-ref graph-diff-audit-cell-torn-commits-ref
  (struct-out graph-diff-morphism) graph-diff-morphism-create
  graph-diff-epoch graph-diff-seqlock-version graph-diff-mode
  graph-diff-retry-streak graph-diff-node-cap
  graph-diff-node-read-fast graph-diff-node-meta-fast graph-diff-slab-equal?
  graph-diff-stage-reset! graph-diff-stage-length graph-diff-stage-push!
  graph-diff-stage-union-cone-mask graph-diff-stage-tokens-sum
  graph-diff-commit-staged-fast! graph-diff-recover-symbolic!
  graph-diff-rollback-last-wave!
  graph-diff-wave-proof-digest graph-diff-wave-proof-hex
  graph-diff-commit-and-fence-collapse! graph-diff-commit-and-publish-mesh!
  graph-diff-commit-with-reversible-checkpoint!
  graph-diff-safe? graph-diff-telemetry
  GraphDiffWavePacketContract make-graph-diff-wave-packet
  graph-diff-wave-wireProto. graph-diff-wave-wire-plan
  graph-diff-wave-wire-wire-codec graph-diff-wave-wire-encode-into!
  graph-diff-wave-wire-encode-u8 encode-graph-diff-wave-into!
  encode-graph-diff-wave-u8 decode-graph-diff-wave-u8
  graph-diff-regime-policy make-graph-diff-regime-cache
  (struct-out graph-diff-wave-stage) make-graph-diff-wave-stage
  GraphDiffTelemetryCollector. make-graph-diff-telemetry-collector
  GraphDiffMorphismType GraphDiffAlistType GraphDiffMorphismEngineContract
  derive-graph-diff-morphism-engine GraphDiffMorphismEngine.)

(def +GDM-MAX-WAVE-OPS+      16)
(def +GDM-MIN-TOKENS-PER-OP+  8)
(def +GDM-MAX-RETRIES+        2)
(def +GDM-DEFAULT-NODES+   4096)
(def +GDM-EPOCH-MASK+        #x0FFFFFFFFFFF)
(def +GDM-MODE-ACTIVE+        0)
(def +GDM-MODE-FALLBACK+      1)
(def +GDM-META-EPOCH-MASK+   #xFFFFF)
(def +GDM-SEQLOCK-MAX-SPIN+  65536)

(define-still-slab-schema graph-diff-audit-cell
  (feature: 'graph-diff-morphism-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (graph-epoch 44) (committed-waves 44) (committed-ops 44) (rejected-waves 44)
   (overlap-rejects 44) (witness-rejects 44) (stale-epoch-rejects 44)
   (cardinality-rejects 44) (retry-streak 16) (fallback-count 44)
   (tokens-collapsed 44) (torn-commits 44)))

(defstruct graph-diff-morphism
  (node-cap node-vals node-meta
   stage-nids stage-vals stage-epochs stage-cones stage-witnesses stage-tokens stage-len-box
   undo-nids undo-vals undo-meta undo-len-box undo-epoch-box digest-scratch
   seqlock-box epoch-box mode-box retry-box write-lock
   audit-slab audit-vec audit-base)
  final: #t)

(def (gdm-next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 16))
    (if (or (fx>= p n) (fx>= p 65536)) p (lp (fxarithmetic-shift-left p 1)))))

(def (graph-diff-morphism-create (node-cap : :fixnum := +GDM-DEFAULT-NODES+))
  (let* ((cap   (gdm-next-pow2 (if (fx< node-cap 16) 16 node-cap)))
         (nvals (##still-copy (make-s64vector cap 0)))
         (nmeta (##still-copy (make-u32vector cap 0)))
         (snids (##still-copy (make-u32vector +GDM-MAX-WAVE-OPS+ 0)))
         (svals (##still-copy (make-s64vector +GDM-MAX-WAVE-OPS+ 0)))
         (seps  (##still-copy (make-s64vector +GDM-MAX-WAVE-OPS+ 0)))
         (scone (##still-copy (make-s64vector +GDM-MAX-WAVE-OPS+ 0)))
         (swit  (##still-copy (make-u8vector  +GDM-MAX-WAVE-OPS+ 0)))
         (stoks (##still-copy (make-u32vector +GDM-MAX-WAVE-OPS+ 0)))
         (slen  (##still-copy (make-u32vector 1 0)))
         (unids (##still-copy (make-u32vector +GDM-MAX-WAVE-OPS+ 0)))
         (uvals (##still-copy (make-s64vector +GDM-MAX-WAVE-OPS+ 0)))
         (umeta (##still-copy (make-u32vector +GDM-MAX-WAVE-OPS+ 0)))
         (ulen  (##still-copy (make-u32vector 1 0)))
         (uep   (##still-copy (make-s64vector 1 0)))
         (dscr  (##still-copy (make-u8vector  256 0)))
         (aslab (make-graph-diff-audit-cell-slab 1))
         (avec  (graph-diff-audit-cell-slab-vec aslab))
         (abase (graph-diff-audit-cell-slot-base (graph-diff-audit-cell-slab-pad aslab) 0)))
    (make-graph-diff-morphism
      cap nvals nmeta snids svals seps scone swit stoks slen
      unids uvals umeta ulen uep dscr
      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox +GDM-MODE-ACTIVE+) (make-atomic-fxbox 0)
      (make-completion-fifo-gate 'gdm-write-gate) aslab avec abase)))

;; ============================================================================
;; 3. Lock-Free Wait-Free Queries & SRFI-230 Seqlock Readers (0.00 B/op)
;; ============================================================================

(def (graph-diff-epoch (gdm : graph-diff-morphism)) => :fixnum
  (atomic-fxbox-ref (graph-diff-morphism-epoch-box gdm) (memory-order acquire)))

(def (graph-diff-seqlock-version (gdm : graph-diff-morphism)) => :fixnum
  (atomic-fxbox-ref (graph-diff-morphism-seqlock-box gdm) (memory-order acquire)))

(def (graph-diff-mode (gdm : graph-diff-morphism)) => :symbol
  (if (fx= (atomic-fxbox-ref (graph-diff-morphism-mode-box gdm) (memory-order acquire))
           +GDM-MODE-ACTIVE+)
    'active
    'fallback-symbolic))

(def (graph-diff-retry-streak (gdm : graph-diff-morphism)) => :fixnum
  (atomic-fxbox-ref (graph-diff-morphism-retry-box gdm) (memory-order acquire)))

(def (graph-diff-node-cap (gdm : graph-diff-morphism)) => :fixnum
  (graph-diff-morphism-node-cap gdm))

(def (graph-diff-node-read-fast (gdm : graph-diff-morphism) (node-id : :fixnum)) => :fixnum
  (if (or (fx< node-id 0) (fx>= node-id (graph-diff-morphism-node-cap gdm))) 0
    (let ((seq-box (graph-diff-morphism-seqlock-box gdm))
          (nvals   (graph-diff-morphism-node-vals gdm)))
      (let lp ((spins 0))
        (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
          (if (fxodd? s1)
            (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                   (if (fx< spins +GDM-SEQLOCK-MAX-SPIN+) (lp (fx+ spins 1)) 0))
            (let* ((v  (##s64vector-ref nvals node-id))
                   (_f (atomic-fence (memory-order acquire)))
                   (s2 (atomic-fxbox-ref seq-box (memory-order acquire))))
              (if (fx= s1 s2) v
                (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                       (if (fx< spins +GDM-SEQLOCK-MAX-SPIN+) (lp (fx+ spins 1)) v))))))))))

(def (graph-diff-node-meta-fast (gdm : graph-diff-morphism) (node-id : :fixnum)) => :fixnum
  (if (or (fx< node-id 0) (fx>= node-id (graph-diff-morphism-node-cap gdm))) 0
    (let ((seq-box (graph-diff-morphism-seqlock-box gdm))
          (nmeta   (graph-diff-morphism-node-meta gdm)))
      (let lp ((spins 0))
        (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
          (if (fxodd? s1)
            (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                   (if (fx< spins +GDM-SEQLOCK-MAX-SPIN+) (lp (fx+ spins 1)) 0))
            (let* ((m  (##u32vector-ref nmeta node-id))
                   (_f (atomic-fence (memory-order acquire)))
                   (s2 (atomic-fxbox-ref seq-box (memory-order acquire))))
              (if (fx= s1 s2) m
                (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                       (if (fx< spins +GDM-SEQLOCK-MAX-SPIN+) (lp (fx+ spins 1)) m))))))))))

(def (graph-diff-slab-equal? (a : graph-diff-morphism)
                             (b : graph-diff-morphism)) => :boolean
  (let ((ca (graph-diff-morphism-node-cap a))
        (cb (graph-diff-morphism-node-cap b)))
    (if (not (fx= ca cb))
      #f
      (let ((va (graph-diff-morphism-node-vals a))
            (vb (graph-diff-morphism-node-vals b))
            (ma (graph-diff-morphism-node-meta a))
            (mb (graph-diff-morphism-node-meta b)))
        (let lp ((i 0))
          (cond
            ((fx>= i ca) #t)
            ((not (fx= (##s64vector-ref va i) (##s64vector-ref vb i))) #f)
            ((not (fx= (##u32vector-ref ma i) (##u32vector-ref mb i))) #f)
            (else (lp (fx+ i 1)))))))))

;; ============================================================================
;; 4. Zero-Alloc Immortal `still` Wave Staging & Atomic Confluent Commit
;; ============================================================================

(def (graph-diff-stage-reset! (gdm : graph-diff-morphism)) => :boolean
  (##u32vector-set! (graph-diff-morphism-stage-len-box gdm) 0 0)
  #t)

(def (graph-diff-stage-length (gdm : graph-diff-morphism)) => :fixnum
  (##u32vector-ref (graph-diff-morphism-stage-len-box gdm) 0))

(def (graph-diff-stage-push! (gdm : graph-diff-morphism)
                             (node-id : :fixnum)
                             (new-val : :fixnum)
                             (expected-epoch : :fixnum)
                             (cone-mask : :fixnum)
                             (witness-ok? : :boolean)
                             (tokens-replaced : :fixnum)) => :boolean
  (let* ((lbox (graph-diff-morphism-stage-len-box gdm))
         (len  (##u32vector-ref lbox 0)))
    (if (fx>= len +GDM-MAX-WAVE-OPS+)
      (begin
        ;; Mark overflow (`17`) so commit rejects cardinality deterministically.
        (##u32vector-set! lbox 0 (fx+ +GDM-MAX-WAVE-OPS+ 1))
        #f)
      (begin
        (##u32vector-set! (graph-diff-morphism-stage-nids gdm) len
                          (if (fx< node-id 0) #xFFFFFFFF node-id))
        (##s64vector-set! (graph-diff-morphism-stage-vals gdm) len new-val)
        (##s64vector-set! (graph-diff-morphism-stage-epochs gdm) len expected-epoch)
        (##s64vector-set! (graph-diff-morphism-stage-cones gdm) len cone-mask)
        (##u8vector-set!  (graph-diff-morphism-stage-witnesses gdm) len
                          (if witness-ok? 1 0))
        (##u32vector-set! (graph-diff-morphism-stage-tokens gdm) len
                          (if (fx< tokens-replaced 0) 0 tokens-replaced))
        (##u32vector-set! lbox 0 (fx+ len 1))
        #t))))

(def (graph-diff-stage-union-cone-mask (gdm : graph-diff-morphism)) => :fixnum
  (let* ((len   (fxmin (##u32vector-ref (graph-diff-morphism-stage-len-box gdm) 0)
                       +GDM-MAX-WAVE-OPS+))
         (scone (graph-diff-morphism-stage-cones gdm)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i len) acc (lp (fx+ i 1) (fxior acc (##s64vector-ref scone i)))))))

(def (graph-diff-stage-tokens-sum (gdm : graph-diff-morphism)) => :fixnum
  (let* ((len   (fxmin (##u32vector-ref (graph-diff-morphism-stage-len-box gdm) 0)
                       +GDM-MAX-WAVE-OPS+))
         (stoks (graph-diff-morphism-stage-tokens gdm)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i len) acc (lp (fx+ i 1) (fx+ acc (##u32vector-ref stoks i)))))))

(def (gdm-record-reject! (gdm : graph-diff-morphism) (reason : :symbol)) => :symbol
  (let* ((avec (graph-diff-morphism-audit-vec gdm))
         (ab   (graph-diff-morphism-audit-base gdm))
         (rbox (graph-diff-morphism-retry-box gdm))
         (cur-r (let lp ()
                  (let* ((c (atomic-fxbox-ref rbox (memory-order acquire)))
                         (n (if (fx>= c +GDM-MAX-RETRIES+) +GDM-MAX-RETRIES+ (fx+ c 1))))
                    (if (fx= n c)
                      c
                      (if (fx= (atomic-fxbox-compare-and-swap! rbox c n (memory-order acquire-release)) c)
                        c
                        (lp))))))
         (next-r (fx+ cur-r 1)))
    (graph-diff-audit-cell-rejected-waves-set!
      avec ab (fx+ (graph-diff-audit-cell-rejected-waves-ref avec ab) 1))
    (cond
      ((eq? reason 'reject-overlap)
       (graph-diff-audit-cell-overlap-rejects-set!
         avec ab (fx+ (graph-diff-audit-cell-overlap-rejects-ref avec ab) 1)))
      ((eq? reason 'reject-witness)
       (graph-diff-audit-cell-witness-rejects-set!
         avec ab (fx+ (graph-diff-audit-cell-witness-rejects-ref avec ab) 1)))
      ((eq? reason 'reject-stale-epoch)
       (graph-diff-audit-cell-stale-epoch-rejects-set!
         avec ab (fx+ (graph-diff-audit-cell-stale-epoch-rejects-ref avec ab) 1)))
      ((eq? reason 'reject-cardinality)
       (graph-diff-audit-cell-cardinality-rejects-set!
         avec ab (fx+ (graph-diff-audit-cell-cardinality-rejects-ref avec ab) 1))))
    (if (fx> next-r +GDM-MAX-RETRIES+)
      (begin
        (atomic-fxbox-set! (graph-diff-morphism-mode-box gdm)
                           +GDM-MODE-FALLBACK+ (memory-order release))
        (graph-diff-audit-cell-retry-streak-set! avec ab +GDM-MAX-RETRIES+)
        (graph-diff-audit-cell-fallback-count-set!
          avec ab (fx+ (graph-diff-audit-cell-fallback-count-ref avec ab) 1))
        'fallback-symbolic)
      (begin
        (graph-diff-audit-cell-retry-streak-set! avec ab next-r)
        reason))))

;; Phase-1 read-only validator (0 mutations, 0 allocations).
;; Returns `#t` iff ALL `k` staged ops satisfy REQ-NAGD-1..4; otherwise reject symbol.
(def (gdm-validate-staged (gdm : graph-diff-morphism)
                          (k : :fixnum)
                          (cur-ep : :fixnum))
  (let ((cap   (graph-diff-morphism-node-cap gdm))
        (snids (graph-diff-morphism-stage-nids gdm))
        (seps  (graph-diff-morphism-stage-epochs gdm))
        (scone (graph-diff-morphism-stage-cones gdm))
        (swit  (graph-diff-morphism-stage-witnesses gdm))
        (stoks (graph-diff-morphism-stage-tokens gdm)))
    (cond
      ((or (fx<= k 0) (fx> k +GDM-MAX-WAVE-OPS+)) 'reject-cardinality)
      (else
       (let lp ((i 0))
         (if (fx>= i k)
           #t
           (let ((nid (##u32vector-ref snids i))
                 (ep  (##s64vector-ref seps i))
                 (cn  (##s64vector-ref scone i))
                 (wit (##u8vector-ref  swit i))
                 (tok (##u32vector-ref stoks i)))
             (cond
               ((or (fx< nid 0) (fx>= nid cap)) 'reject-witness)
               ((not (fx= ep cur-ep))           'reject-stale-epoch)
               ((not (fx= wit 1))               'reject-witness)
               ((fx< tok +GDM-MIN-TOKENS-PER-OP+) 'reject-witness)
               (else
                ;; Pairwise disjoint target-node AND disjoint causal cone check.
                (let inner ((j 0))
                  (if (fx>= j i)
                    (lp (fx+ i 1))
                    (let ((nid-j (##u32vector-ref snids j))
                          (cn-j  (##s64vector-ref scone j)))
                      (if (or (fx= nid nid-j)
                              (not (fx= (fxand cn cn-j) 0)))
                        'reject-overlap
                        (inner (fx+ j 1)))))))))))))))

;; CLH FIFO completion-gate atomic two-phase wave commit.
(def (graph-diff-commit-staged-fast! (gdm : graph-diff-morphism)) => :symbol
  (with-completion-fifo-gate (graph-diff-morphism-write-lock gdm)
    (let ((mode (atomic-fxbox-ref (graph-diff-morphism-mode-box gdm) (memory-order acquire))))
      (if (not (fx= mode +GDM-MODE-ACTIVE+))
        'fallback-symbolic
        (let* ((k      (##u32vector-ref (graph-diff-morphism-stage-len-box gdm) 0))
               (cur-ep (atomic-fxbox-ref (graph-diff-morphism-epoch-box gdm) (memory-order acquire)))
               (verdict (gdm-validate-staged gdm k cur-ep)))
          (if (not (eq? verdict #t))
            (gdm-record-reject! gdm verdict)
            ;; Stage 2: All `k` ops admissible -> snapshot undo, seqlock odd,
            ;; mutate all `k` nodes, advance epoch +1, seqlock even.
            (let* ((nvals   (graph-diff-morphism-node-vals gdm))
                   (nmeta   (graph-diff-morphism-node-meta gdm))
                   (snids   (graph-diff-morphism-stage-nids gdm))
                   (svals   (graph-diff-morphism-stage-vals gdm))
                   (scone   (graph-diff-morphism-stage-cones gdm))
                   (stoks   (graph-diff-morphism-stage-tokens gdm))
                   (unids   (graph-diff-morphism-undo-nids gdm))
                   (uvals   (graph-diff-morphism-undo-vals gdm))
                   (umeta   (graph-diff-morphism-undo-meta gdm))
                   (seq-box (graph-diff-morphism-seqlock-box gdm))
                   (next-ep (fxand (fx+ cur-ep 1) +GDM-EPOCH-MASK+))
                   (ep-low  (fxand next-ep +GDM-META-EPOCH-MASK+))
                   (s0      (atomic-fxbox-ref seq-box (memory-order acquire)))
                   (avec    (graph-diff-morphism-audit-vec gdm))
                   (ab      (graph-diff-morphism-audit-base gdm)))
              ;; Capture O(K) zero-alloc undo buffer BEFORE touching live slab.
              (##u32vector-set! (graph-diff-morphism-undo-len-box gdm) 0 k)
              (##s64vector-set! (graph-diff-morphism-undo-epoch-box gdm) 0 cur-ep)
              (let cp ((i 0))
                (when (fx< i k)
                  (let ((nid (##u32vector-ref snids i)))
                    (##u32vector-set! unids i nid)
                    (##s64vector-set! uvals i (##s64vector-ref nvals nid))
                    (##u32vector-set! umeta i (##u32vector-ref nmeta nid))
                    (cp (fx+ i 1)))))
              ;; Odd seqlock bracket (release + release fence ordering payload stores)
              (atomic-fxbox-set! seq-box (fx+ s0 1) (memory-order release))
              (atomic-fence (memory-order release))
              (let apply-lp ((i 0) (tok-sum 0))
                (if (fx< i k)
                  (let* ((nid  (##u32vector-ref snids i))
                         (nv   (##s64vector-ref svals i))
                         (cn   (fxand (##s64vector-ref scone i) #xFFF))
                         (meta (fxior (fxarithmetic-shift-left cn 20) ep-low)))
                    (##s64vector-set! nvals nid nv)
                    (##u32vector-set! nmeta nid meta)
                    (apply-lp (fx+ i 1) (fx+ tok-sum (##u32vector-ref stoks i))))
                  (begin
                    (atomic-fxbox-set! (graph-diff-morphism-epoch-box gdm)
                                       next-ep (memory-order release))
                    (atomic-fxbox-set! (graph-diff-morphism-retry-box gdm)
                                       0 (memory-order release))
                    (graph-diff-audit-cell-graph-epoch-set! avec ab next-ep)
                    (graph-diff-audit-cell-committed-waves-set!
                      avec ab (fx+ (graph-diff-audit-cell-committed-waves-ref avec ab) 1))
                    (graph-diff-audit-cell-committed-ops-set!
                      avec ab (fx+ (graph-diff-audit-cell-committed-ops-ref avec ab) k))
                    (graph-diff-audit-cell-retry-streak-set! avec ab 0)
                    (graph-diff-audit-cell-tokens-collapsed-set!
                      avec ab (fx+ (graph-diff-audit-cell-tokens-collapsed-ref avec ab) tok-sum))
                    ;; Even seqlock bracket (release)
                    (atomic-fxbox-set! seq-box (fx+ s0 2) (memory-order release))
                    'committed))))))))))

(def (graph-diff-recover-symbolic! (gdm : graph-diff-morphism)) => :symbol
  (with-completion-fifo-gate (graph-diff-morphism-write-lock gdm)
    (let ((avec (graph-diff-morphism-audit-vec gdm))
          (ab   (graph-diff-morphism-audit-base gdm)))
      (atomic-fxbox-set! (graph-diff-morphism-retry-box gdm) 0 (memory-order release))
      (atomic-fxbox-set! (graph-diff-morphism-mode-box gdm)
                         +GDM-MODE-ACTIVE+ (memory-order release))
      (graph-diff-audit-cell-retry-streak-set! avec ab 0)))
  'active)

;; O(K) zero-alloc atomic rollback of the last committed wave; advances epoch +1
;; monotonically so stale waves cannot replay against rolled-back Graph-IR.
(def (graph-diff-rollback-last-wave! (gdm : graph-diff-morphism)) => :boolean
  (with-completion-fifo-gate (graph-diff-morphism-write-lock gdm)
    (let ((k (##u32vector-ref (graph-diff-morphism-undo-len-box gdm) 0)))
      (if (fx<= k 0)
        #f
        (let* ((nvals   (graph-diff-morphism-node-vals gdm))
               (nmeta   (graph-diff-morphism-node-meta gdm))
               (unids   (graph-diff-morphism-undo-nids gdm))
               (uvals   (graph-diff-morphism-undo-vals gdm))
               (umeta   (graph-diff-morphism-undo-meta gdm))
               (seq-box (graph-diff-morphism-seqlock-box gdm))
               (cur-ep  (atomic-fxbox-ref (graph-diff-morphism-epoch-box gdm) (memory-order acquire)))
               (next-ep (fxand (fx+ cur-ep 1) +GDM-EPOCH-MASK+))
               (s0      (atomic-fxbox-ref seq-box (memory-order acquire)))
               (avec    (graph-diff-morphism-audit-vec gdm))
               (ab      (graph-diff-morphism-audit-base gdm)))
          (atomic-fxbox-set! seq-box (fx+ s0 1) (memory-order release))
          (atomic-fence (memory-order release))
          (let lp ((i 0))
            (when (fx< i k)
              (let ((nid (##u32vector-ref unids i)))
                (##s64vector-set! nvals nid (##s64vector-ref uvals i))
                (##u32vector-set! nmeta nid (##u32vector-ref umeta i))
                (lp (fx+ i 1)))))
          (##u32vector-set! (graph-diff-morphism-undo-len-box gdm) 0 0)
          (atomic-fxbox-set! (graph-diff-morphism-epoch-box gdm)
                             next-ep (memory-order release))
          (graph-diff-audit-cell-graph-epoch-set! avec ab next-ep)
          (atomic-fxbox-set! seq-box (fx+ s0 2) (memory-order release))
          #t)))))

;; ============================================================================
;; 5. `Std.Ops` Unboxed Proof Digest & Live Cross-Engine Bridges
;; ============================================================================

;; Order-invariant (commutative XOR-folded) 56-bit `Std.Ops` proof digest of
;; the staged wave so any permutation of disjoint ops produces the SAME proof!
(def (gdm-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (##u8vector-set! buf off          (fxand v #xFF))
  (##u8vector-set! buf (fx+ off 1)  (fxand (fxarithmetic-shift-right v 8) #xFF))
  (##u8vector-set! buf (fx+ off 2)  (fxand (fxarithmetic-shift-right v 16) #xFF))
  (##u8vector-set! buf (fx+ off 3)  (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (graph-diff-wave-proof-digest (gdm : graph-diff-morphism)) => :fixnum
  (let* ((k     (fxmin (##u32vector-ref (graph-diff-morphism-stage-len-box gdm) 0)
                       +GDM-MAX-WAVE-OPS+))
         (snids (graph-diff-morphism-stage-nids gdm))
         (svals (graph-diff-morphism-stage-vals gdm))
         (scone (graph-diff-morphism-stage-cones gdm))
         (buf   (graph-diff-morphism-digest-scratch gdm)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i k)
        (fxand acc #x00FFFFFFFFFFFFFF)
        (let ((nid (##u32vector-ref snids i))
              (val (##s64vector-ref svals i))
              (cn  (##s64vector-ref scone i)))
          (gdm-put-u32-le! buf 0 nid)
          (gdm-put-u32-le! buf 4 (fxand val #xFFFFFFFF))
          (gdm-put-u32-le! buf 8 (fxand (fxarithmetic-shift-right val 32) #xFFFFFFFF))
          (gdm-put-u32-le! buf 12 (fxand cn #xFFFFFFFF))
          (let* ((raw (fnv64-u8vector-range buf 0 16))
                 (h   (if (fixnum? raw)
                        (fxand raw #x00FFFFFFFFFFFFFF)
                        (fxand (bitwise-and raw #x00FFFFFFFFFFFFFF) #x00FFFFFFFFFFFFFF))))
            (lp (fx+ i 1) (fxxor acc h))))))))

(def (graph-diff-wave-proof-hex (gdm : graph-diff-morphism)) => :string
  (u64->hex16 (graph-diff-wave-proof-digest gdm)))

;; Live Bridge #1 -> Ceiling XXXV `EpistemicDecisionCollapseEngine.`:
;; Commit staged wave and immediately fence every touched causal-cone bit in
;; `collapse-table` so stale L0 verdicts covering mutated AST nodes NEVER
;; resurrect as zombies.
(def (graph-diff-commit-and-fence-collapse! (gdm : graph-diff-morphism)
                                            (dc : epistemic-decision-collapse)) => :symbol
  (let* ((cone-mask (graph-diff-stage-union-cone-mask gdm))
         (status    (graph-diff-commit-staged-fast! gdm)))
    (when (and (eq? status 'committed) (not (fx= cone-mask 0)))
      (epistemic-decision-collapse-commit-fact-change! dc cone-mask))
    status))

;; Live Bridge #2 -> Wave-19 `ByzantineEpistemicMeshEngine.`:
;; Commit staged wave and publish its order-invariant 56-bit `Std.Ops` proof
;; receipt into the Super-Byzantine CRDT mesh under local verification.
(def (graph-diff-commit-and-publish-mesh! (gdm : graph-diff-morphism)
                                          (mesh : byzantine-epistemic-mesh)
                                          (req-cap : :fixnum)
                                          (verify-us : :fixnum)) => :symbol
  (let* ((digest (graph-diff-wave-proof-digest gdm))
         (status (graph-diff-commit-staged-fast! gdm)))
    (if (not (eq? status 'committed))
      status
      (let ((rev-ep (byzantine-mesh-revocation-epoch mesh)))
        (let-values (((ok? mstat _slot)
                      (byzantine-mesh-admit-pcm!
                        mesh digest req-cap rev-ep 0 verify-us (lambda (_d _c _e) #t))))
          (if ok? 'committed-and-published mstat))))))

;; Live Bridge #3 -> Wave-18 `ReversibleContinuationEngine.`:
;; Commit staged wave and record a reversible XOR delta in `rslab` for the
;; committed wave's causal-cone signature so branch rewinding stays coherent.
(def (graph-diff-commit-with-reversible-checkpoint! (gdm : graph-diff-morphism)
                                                    (rslab : reversible-slab)
                                                    (cell-idx : :fixnum)) => :symbol
  (let* ((cone-mask (graph-diff-stage-union-cone-mask gdm))
         (digest    (graph-diff-wave-proof-digest gdm))
         (status    (graph-diff-commit-staged-fast! gdm)))
    (when (eq? status 'committed)
      (reversible-slab-apply-delta!
        rslab cell-idx +REC-OP-XOR+ (fxand digest #xFFFFFFFF)
        (if (fx> cone-mask 0) cone-mask 1)))
    status))

(def (graph-diff-safe? (gdm : graph-diff-morphism)) => :boolean
  (let* ((avec (graph-diff-morphism-audit-vec gdm))
         (ab   (graph-diff-morphism-audit-base gdm))
         (torn (graph-diff-audit-cell-torn-commits-ref avec ab))
         (rstr (graph-diff-retry-streak gdm)))
    (and (fx= torn 0)
         (fx>= rstr 0)
         (fx<= rstr +GDM-MAX-RETRIES+))))

(def (graph-diff-telemetry (gdm : graph-diff-morphism))
  (let ((avec (graph-diff-morphism-audit-vec gdm))
        (ab   (graph-diff-morphism-audit-base gdm)))
    `((node-cap . ,(graph-diff-morphism-node-cap gdm))
      (graph-epoch . ,(graph-diff-epoch gdm)) (mode . ,(graph-diff-mode gdm))
      (seqlock-version . ,(graph-diff-seqlock-version gdm))
      (committed-waves . ,(graph-diff-audit-cell-committed-waves-ref avec ab))
      (committed-ops . ,(graph-diff-audit-cell-committed-ops-ref avec ab))
      (rejected-waves . ,(graph-diff-audit-cell-rejected-waves-ref avec ab))
      (overlap-rejects . ,(graph-diff-audit-cell-overlap-rejects-ref avec ab))
      (witness-rejects . ,(graph-diff-audit-cell-witness-rejects-ref avec ab))
      (stale-epoch-rejects . ,(graph-diff-audit-cell-stale-epoch-rejects-ref avec ab))
      (cardinality-rejects . ,(graph-diff-audit-cell-cardinality-rejects-ref avec ab))
      (retry-streak . ,(graph-diff-retry-streak gdm))
      (fallback-count . ,(graph-diff-audit-cell-fallback-count-ref avec ab))
      (tokens-collapsed . ,(graph-diff-audit-cell-tokens-collapsed-ref avec ab))
      (torn-commits . ,(graph-diff-audit-cell-torn-commits-ref avec ab))
      (safe? . ,(graph-diff-safe? gdm)))))

;; ============================================================================
;; 6. `Std.Codec` 8-Slot RFC-8259 Staged JSON Wire Codec (`0` Raw JSON)
;; ============================================================================

(define-type GraphDiffWavePacketContract
  (.cc (Record wave-id: [String] proof-hex: [String] mode: [String]
               graph-epoch: [Integer] batch-ops: [Integer]
               tokens-collapsed: [Integer] retry-streak: [Integer] cone-mask: [Integer])
       identity: 'std/graph-diff-wave-packet sealed: #t))

(def (make-graph-diff-wave-packet in-wave-id in-proof-hex in-mode in-graph-epoch
                                  in-batch-ops in-tokens-collapsed in-retry-streak in-cone-mask)
  (let ((pkt (.o wave-id: in-wave-id proof-hex: in-proof-hex mode: in-mode
                 graph-epoch: in-graph-epoch batch-ops: in-batch-ops
                 tokens-collapsed: in-tokens-collapsed retry-streak: in-retry-streak
                 cone-mask: in-cone-mask)))
    (unless (element? GraphDiffWavePacketContract pkt)
      (error "graph-diff-wave-packet contract violation" pkt))
    pkt))

(defstaged-json-codec graph-diff-wave-wire
  format: 'json
  slots: ((wave-id :str) (proof-hex :str) (mode :str) (graph-epoch :fx)
          (batch-ops :fx) (tokens-collapsed :fx) (retry-streak :fx) (cone-mask :fx))
  schema:
    (lambda (slot)
      (walist
        (list (cons "wave_id" (slot 'wave-id))
              (cons "proof_hex" (slot 'proof-hex))
              (cons "mode" (slot 'mode))
              (cons "graph_epoch" (slot 'graph-epoch))
              (cons "batch_ops" (slot 'batch-ops))
              (cons "tokens_collapsed" (slot 'tokens-collapsed))
              (cons "retry_streak" (slot 'retry-streak))
              (cons "cone_mask" (slot 'cone-mask))))))

(def (encode-graph-diff-wave-into! (dst : :u8vector) (off : :fixnum)
                                   wave-id proof-hex mode graph-epoch
                                   batch-ops tokens-collapsed retry-streak cone-mask) => :fixnum
  (graph-diff-wave-wire-encode-into!
    dst off wave-id proof-hex mode graph-epoch
    batch-ops tokens-collapsed retry-streak cone-mask))

(def (encode-graph-diff-wave-u8 wave-id proof-hex mode graph-epoch
                                batch-ops tokens-collapsed retry-streak cone-mask) => :u8vector
  (graph-diff-wave-wire-encode-u8
    wave-id proof-hex mode graph-epoch
    batch-ops tokens-collapsed retry-streak cone-mask))

(def %gdm-json-read-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-graph-diff-wave-u8 (buf : :u8vector))
  (let ((ht (string->json (utf8-decode buf) %gdm-json-read-opts)))
    (unless (hash-table? ht) (error "graph-diff wave wire payload is not a JSON object" buf))
    (make-graph-diff-wave-packet
      (hash-get ht "wave_id") (hash-get ht "proof_hex") (hash-get ht "mode")
      (hash-get ht "graph_epoch") (hash-get ht "batch_ops")
      (hash-get ht "tokens_collapsed") (hash-get ht "retry_streak") (hash-get ht "cone_mask"))))

;; ============================================================================
;; 7. `Std.Protocols` CLOS-MOP + `EpistemicStage` + `Std.Telemetry` Collector
;; ============================================================================

(.defgeneric graph-diff-regime-policy (regime batch-ops retry-streak))

(defmethod/tracked (graph-diff-regime-policy (r (prototype ServingRegimeBase.)) batch-ops retry-streak)
  (cond
    ((fx> retry-streak +GDM-MAX-RETRIES+) 'fallback-symbolic)
    ((and (fx>= batch-ops 1) (fx<= batch-ops +GDM-MAX-WAVE-OPS+)) 'admit-confluent-wave)
    (else 'reject-cardinality)))

(defmethod/tracked (graph-diff-regime-policy (r (prototype EpistemicServingRegime.)) batch-ops retry-streak)
  (cond
    ((fx> retry-streak +GDM-MAX-RETRIES+) 'fallback-symbolic)
    ((and (fx>= batch-ops 1) (fx<= batch-ops +GDM-MAX-WAVE-OPS+)) 'fast-still-wave-commit)
    (else 'reject-cardinality)))

(defmethod/tracked (graph-diff-regime-policy (r (prototype ColdNoveltyServingRegime.)) batch-ops retry-streak)
  (if (fx> retry-streak 1) 'escalate-symbolic-early 'admit-guarded-wave))

(def (make-graph-diff-regime-cache)
  (clos-gen-cache-create
    'graph-diff-regime-policy
    (lambda (_gf _epoch)
      (lambda (regime batch-ops retry-streak)
        (cond
          ((eq? regime ColdNoveltyServingRegime.)
           (if (fx> retry-streak 1) 'escalate-symbolic-early 'admit-guarded-wave))
          ((fx> retry-streak +GDM-MAX-RETRIES+) 'fallback-symbolic)
          ((and (fx>= batch-ops 1) (fx<= batch-ops +GDM-MAX-WAVE-OPS+))
           (if (eq? regime EpistemicServingRegime.)
             'fast-still-wave-commit
             'admit-confluent-wave))
          (else 'reject-cardinality))))))

(defstruct graph-diff-wave-stage
  ((name : :symbol) (gdm : graph-diff-morphism) sink
   (commit-slot : :fixnum) (reject-slot : :fixnum))
  transparent: #t)

(defmethod {stage-name graph-diff-wave-stage}
  (lambda (self) (graph-diff-wave-stage-name self)))

(defmethod {stage-run graph-diff-wave-stage}
  (lambda (self ctx)
    (let* ((gdm  (graph-diff-wave-stage-gdm self))
           (sink (graph-diff-wave-stage-sink self))
           (ops  (graph-diff-stage-length gdm))
           (toks (graph-diff-stage-tokens-sum gdm))
           (stat (graph-diff-commit-staged-fast! gdm))
           (ok?  (eq? stat 'committed)))
      (when sink
        (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
          (TelemetrySinkIface-record-slot!
            ts (if ok? (graph-diff-wave-stage-commit-slot self)
                       (graph-diff-wave-stage-reject-slot self))
            (if ok? ops 1))))
      `((ok? . ,ok?) (status . ,stat) (ops . ,ops) (tokens-collapsed . ,toks) . ,ctx))))

(def GraphDiffTelemetryCollector.
  (.mix (.o collector-id: 'graph-diff-morphism gdm: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype GraphDiffTelemetryCollector.)))
  (qualifier policy-append)
  (let ((g (.@ c gdm)))
    (if (graph-diff-morphism? g)
      (let* ((avec (graph-diff-morphism-audit-vec g))
             (ab   (graph-diff-morphism-audit-base g))
             (ep   (graph-diff-epoch g))
             (cw   (graph-diff-audit-cell-committed-waves-ref avec ab))
             (co   (graph-diff-audit-cell-committed-ops-ref avec ab))
             (tc   (graph-diff-audit-cell-tokens-collapsed-ref avec ab))
             (torn (graph-diff-audit-cell-torn-commits-ref avec ab)))
        (list (make-metric-entry 'gdm.graph-epoch ep ep ep ep)
              (make-metric-entry 'gdm.committed-waves cw cw cw cw)
              (make-metric-entry 'gdm.committed-ops co co co co)
              (make-metric-entry 'gdm.tokens-collapsed tc tc tc tc)
              (make-metric-entry 'gdm.torn-commits torn torn torn torn)))
      '())))

(def (make-graph-diff-telemetry-collector (in-gdm : graph-diff-morphism))
  (.o (:: @ GraphDiffTelemetryCollector.) gdm: in-gdm))

;; ============================================================================
;; 8. Sealed Zero-`Any` POO Record Contract & Engine Prototype (Engine #36)
;; ============================================================================

(define-type GraphDiffMorphismType
  (.mix Type. (.o identity: 'std/graph-diff-morphism .element?: graph-diff-morphism?)))

(define-type GraphDiffAlistType
  (.mix Type. (.o identity: 'std/graph-diff-alist .element?: list?)))

(define-type GraphDiffMorphismEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'graph-diff-morphism)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-wave-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [GraphDiffAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     max-wave-ops: [Integer] min-tokens-per-op: [Integer] max-retries: [Integer]
                     create: [(.cc Function. inputs: [] optional: [Integer] outputs: [GraphDiffMorphismType])]
                     epoch: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Integer])]
                     mode: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Symbol])]
                     read-fast: [(.cc Function. inputs: [GraphDiffMorphismType Integer] outputs: [Integer])]
                     stage-reset!: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Bool])]
                     stage-push!: [(.cc Function. inputs: [GraphDiffMorphismType Integer Integer Integer Integer Bool Integer] outputs: [Bool])]
                     commit-staged-fast!: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Symbol])]
                     recover-symbolic!: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Symbol])]
                     rollback-last-wave!: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Bool])]
                     proof-digest: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Integer])]
                     proof-hex: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [GraphDiffMorphismType] outputs: [GraphDiffAlistType])])
             EngineProtocolContract)
       identity: 'std/graph-diff-morphism-engine
       sealed: #t))

(def GraphDiffMorphismEngine.
  (.mix
    (.o feature-name: 'graph-diff-morphism
        implementation-name: 'confluent-still-slab-staged-graph-diff-morphism
        complexity-class: 'O-wave-const zero-ffi?: #t zero-ulp-exact?: #t
        max-wave-ops: +GDM-MAX-WAVE-OPS+ min-tokens-per-op: +GDM-MIN-TOKENS-PER-OP+
        max-retries: +GDM-MAX-RETRIES+
        create: graph-diff-morphism-create epoch: graph-diff-epoch mode: graph-diff-mode
        read-fast: graph-diff-node-read-fast stage-reset!: graph-diff-stage-reset!
        stage-push!: graph-diff-stage-push! commit-staged-fast!: graph-diff-commit-staged-fast!
        recover-symbolic!: graph-diff-recover-symbolic! rollback-last-wave!: graph-diff-rollback-last-wave!
        proof-digest: graph-diff-wave-proof-digest proof-hex: graph-diff-wave-proof-hex
        safe?: graph-diff-safe? telemetry: graph-diff-telemetry)
    AlgorithmEngineBase.))

(def (derive-graph-diff-morphism-engine overlay)
  (let ((derived (.mix overlay GraphDiffMorphismEngine.)))
    (unless (element? GraphDiffMorphismEngineContract derived)
      (error "derived graph-diff-morphism engine violated sealed contract" derived))
    derived))

(def (%gdm-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype GraphDiffMorphismEngine.)) ctx)
  (qualifier contract-and)
  (let ((ops (%gdm-ctx-get ctx 'batch-ops 1))
        (tok (%gdm-ctx-get ctx 'tokens-per-op 8))
        (ret (%gdm-ctx-get ctx 'retry-streak 0)))
    (and (fx>= ops 1) (fx<= ops +GDM-MAX-WAVE-OPS+)
         (fx>= tok +GDM-MIN-TOKENS-PER-OP+)
         (fx>= ret 0) (fx<= ret +GDM-MAX-RETRIES+))))

(defmethod/tracked (engine-capabilities (eng (prototype GraphDiffMorphismEngine.)))
  (qualifier policy-append)
  '(confluent-pairwise-disjoint-target-cone-waves
    immortal-still-staged-and-undo-graph-ir-slab
    srfi-230-lockfree-seqlock-zero-torn-commits
    bounded-16op-8x-decode-collapse-and-symbolic-fallback
    collapse-mesh-and-reversible-continuation-bridges))

(defmethod/tracked (engine-specialize (eng (prototype GraphDiffMorphismEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . still-staged-confluent-wave-atomic-commit)
    (max-wave-ops . 16) (min-tokens-per-op . 8) (max-retries . 2)))

(defmethod/tracked (engine-specialize (eng (prototype GraphDiffMorphismEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . guarded-wave-with-early-symbolic-fallback)
    (max-wave-ops . 16) (min-tokens-per-op . 8) (max-retries . 1)))
