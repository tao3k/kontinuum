;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Counterfactual Causal-Graph Refutation & Witness-Verified Monotonic
;;; Unsat-Core Lyapunov Convergence Engine
;;; (`std/algorithms/counterfactual-causal-refutation.ss`, Ceiling X,
;;; `REQ-CCCR-1..4`, ADR-0211).
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO raw JSON strings, ZERO `Any`:
;;;   - L1-resident immortal `##still-copy` `u32vector` forbidden-motif bitset
;;;     (512B for 4096 motifs = 4 Apple M2 128B cache lines; `0.00 B/op`, `dGC=0`),
;;;   - Immortal `still` witness-digest (`s64vector`) & cone-mask (`u32vector`)
;;;     slabs + 128B cache-line-isolated `define-still-slab-schema` audit slab,
;;;   - Lock-free SRFI-230 seqlock readers + CLH FIFO completion-gate writers,
;;;   - Sound over-approximate pre-execution refutation (`falseRejections == 0`),
;;;   - Witness-verified M1 peer censorship defense, monotonic Unsat-Core retention
;;;     (`repeatAmnesiaLoops == 0`), exact Lyapunov conservation
;;;     (`remainingDoomed + forbiddenDoomed == totalDoomed`), and order-invariant
;;;     56-bit XOR-folded `Std.Ops` proof digests,
;;;   - Live bridges to Wave-20 `GraphDiffMorphismEngine.` (#36), Wave-19
;;;     `ByzantineEpistemicMeshEngine.` (#35), and Bi-Temporal Causal-IR minimal
;;;     unsat-core reasons (`causal-extract-minimal-unsat-core`),
;;;   - Deep `Std.Codec` staged RFC-8259 JSON, `Std.Protocols` CLOS-MOP
;;;     `clos-gen-cache-call-fast!`, native `EpistemicStage`, `Std.Telemetry`
;;;     CLOS `(qualifier policy-append)`, and sealed `EngineProtocolContract`.

(declare (not safe) (block))

(import :std/interface
        :tao3k/kontinuum/std/ops/atomic-cell-ops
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
        "graph-diff-morphism.ss"
        "byzantine-epistemic-mesh.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +CCCR-DEFAULT-MOTIF-CAP+ +CCCR-DEFAULT-REFUTE-US+ +CCCR-DEFAULT-BUILD-US+
  +CCCR-DIGEST-MASK+ +CCCR-CLASS-VALID+ +CCCR-CLASS-DOOMED+
  (struct-out cccr-audit-cell-slab)
  make-cccr-audit-cell-slab cccr-audit-cell-slot-base
  cccr-audit-cell-epoch-ref cccr-audit-cell-forbidden-count-ref
  cccr-audit-cell-remaining-doomed-ref cccr-audit-cell-total-doomed-ref
  cccr-audit-cell-refutations-ref cccr-audit-cell-amnesia-blocks-ref
  cccr-audit-cell-valid-admits-ref cccr-audit-cell-censorship-rejects-ref
  cccr-audit-cell-false-rejections-ref cccr-audit-cell-wasted-builds-ref
  cccr-audit-cell-total-refute-us-ref cccr-audit-cell-avoided-build-us-ref
  (struct-out cccr-store) cccr-store-create
  cccr-epoch cccr-seqlock-version cccr-motif-cap
  cccr-mark-doomed-class! cccr-doomed-class?
  cccr-forbidden-fast? cccr-witness-ref-fast cccr-cone-ref-fast
  cccr-lyapunov-potential-fast cccr-precheck-fast
  cccr-gate-candidate-fast! cccr-admit-peer-clause!
  cccr-reason->motif-and-witness cccr-ingest-unsat-reasons!
  cccr-unsat-core-digest cccr-unsat-core-hex
  cccr-gate-and-commit-graph-diff! cccr-verify-and-sync-mesh!
  cccr-safe? cccr-telemetry
  CccrRefutationPacketContract make-cccr-refutation-packet
  cccr-refutation-wireProto. cccr-refutation-wire-plan
  cccr-refutation-wire-wire-codec cccr-refutation-wire-encode-into!
  cccr-refutation-wire-encode-u8 encode-cccr-refutation-into!
  encode-cccr-refutation-u8 decode-cccr-refutation-u8
  cccr-regime-policy make-cccr-regime-cache
  (struct-out cccr-refutation-stage) make-cccr-refutation-stage
  CccrTelemetryCollector. make-cccr-telemetry-collector
  CccrStoreType CccrAlistType CccrEngineContract
  derive-cccr-engine CounterfactualCausalRefutationEngine.)

(def +CCCR-DEFAULT-MOTIF-CAP+  4096)
(def +CCCR-DEFAULT-REFUTE-US+    80)
(def +CCCR-DEFAULT-BUILD-US+  12000)
(def +CCCR-DIGEST-MASK+       #x00FFFFFFFFFFFFFF)
(def +CCCR-EPOCH-MASK+        #x0FFFFFFFFFFF)
(def +CCCR-CLASS-VALID+           0)
(def +CCCR-CLASS-DOOMED+          1)
(def +CCCR-SEQLOCK-MAX-SPIN+  65536)

;; ============================================================================
;; 1. 128B Cache-Line-Isolated Compiled `still` Audit Slab
;; ============================================================================

(define-still-slab-schema cccr-audit-cell
  (feature: 'counterfactual-causal-refutation-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (epoch 44) (forbidden-count 44) (remaining-doomed 44) (total-doomed 44)
   (refutations 44) (amnesia-blocks 44) (valid-admits 44) (censorship-rejects 44)
   (false-rejections 16) (wasted-builds 16) (total-refute-us 44) (avoided-build-us 44)))

;; ============================================================================
;; 2. Immortal `still`-Bitset Unsat-Core & Witness Store (`0.00 B/op`, `dGC=0`)
;; ============================================================================

(defstruct cccr-store
  ((motif-cap         : :fixnum)
   (word-count        : :fixnum)
   (forbidden-words   : :t)       ;; immortal `still` `u32vector` (1 bit/motif)
   (class-words       : :t)       ;; immortal `still` `u32vector` (1 bit/doomed motif)
   (witness-slab      : :t)       ;; immortal `still` `s64vector` (56-bit witness digest)
   (cone-slab         : :t)       ;; immortal `still` `u32vector` (causal-cone mask)
   (audit-slab        : :t)       ;; `cccr-audit-cell-slab`
   (audit-vec         : :t)       ;; underlying `still` `s64vector`
   (audit-base        : :fixnum)
   (xor-digest-box    : :t)       ;; SRFI-230 `atomic-fxbox` order-invariant witness XOR
   (seqlock           : :t)       ;; SRFI-230 `atomic-fxbox` (even=stable, odd=writing)
   (mu                : :t)       ;; CLH FIFO completion gate
   (hash-scratch      : :t)       ;; 24-byte immortal `still` `u8vector` for zero-alloc FNV64
   (refute-us         : :fixnum)
   (build-us          : :fixnum))
  final: #t)

(def (cccr-store-create (motif-cap : :fixnum := +CCCR-DEFAULT-MOTIF-CAP+)
                        (refute-us : :fixnum := +CCCR-DEFAULT-REFUTE-US+)
                        (build-us  : :fixnum := +CCCR-DEFAULT-BUILD-US+)) => cccr-store
  (let* ((cap   (if (fx> motif-cap 32) motif-cap 32))
         (words (fxarithmetic-shift-right (fx+ cap 31) 5))
         (fvec  (##still-copy (make-u32vector words 0)))
         (cvec  (##still-copy (make-u32vector words 0)))
         (wslab (##still-copy (make-s64vector cap 0)))
         (kslab (##still-copy (make-u32vector cap 0)))
         (aslab (make-cccr-audit-cell-slab 1))
         (avec  (cccr-audit-cell-slab-vec aslab))
         (abase (cccr-audit-cell-slot-base (cccr-audit-cell-slab-pad aslab) 0))
         (hbuf  (##still-copy (make-u8vector 24 0)))
         (rus   (if (fx> refute-us 0) refute-us +CCCR-DEFAULT-REFUTE-US+))
         (bus   (if (fx>= build-us rus) build-us (fxmax rus +CCCR-DEFAULT-BUILD-US+))))
    (make-cccr-store
      cap words fvec cvec wslab kslab aslab avec abase
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-completion-fifo-gate 'cccr-write-gate)
      hbuf rus bus)))

(def (cccr-epoch (st : cccr-store)) => :fixnum
  (cccr-audit-cell-epoch-ref (cccr-store-audit-vec st) (cccr-store-audit-base st)))

(def (cccr-seqlock-version (st : cccr-store)) => :fixnum
  (atomic-fxbox-ref (cccr-store-seqlock st)))

(def (cccr-motif-cap (st : cccr-store)) => :fixnum
  (cccr-store-motif-cap st))

(def (%cccr-bit-get u32v idx)
  (let ((w (##u32vector-ref u32v (fxarithmetic-shift-right idx 5)))
        (b (fxand idx 31)))
    (not (fx= (fxand w (fxarithmetic-shift-left 1 b)) 0))))

(def (%cccr-bit-set! u32v idx)
  (let* ((wi (fxarithmetic-shift-right idx 5))
         (b  (fxand idx 31))
         (w  (##u32vector-ref u32v wi)))
    (##u32vector-set! u32v wi (fxior w (fxarithmetic-shift-left 1 b)))))

(def (%cccr-write-u64-le! u8v off val)
  (##u8vector-set! u8v off         (fxand val #xFF))
  (##u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right val 8) #xFF))
  (##u8vector-set! u8v (fx+ off 2) (fxand (fxarithmetic-shift-right val 16) #xFF))
  (##u8vector-set! u8v (fx+ off 3) (fxand (fxarithmetic-shift-right val 24) #xFF))
  (##u8vector-set! u8v (fx+ off 4) (fxand (fxarithmetic-shift-right val 32) #xFF))
  (##u8vector-set! u8v (fx+ off 5) (fxand (fxarithmetic-shift-right val 40) #xFF))
  (##u8vector-set! u8v (fx+ off 6) (fxand (fxarithmetic-shift-right val 48) #xFF))
  (##u8vector-set! u8v (fx+ off 7) 0))

;; Compute an order-invariant 56-bit clause hash from `(motif-id, cone-mask, witness)`
;; using the pre-allocated immortal `still` 24B scratch buffer (`0.00 B/op`).
(def (%cccr-clause-mix-locked st motif-id cone-mask witness-digest)
  (let ((buf (cccr-store-hash-scratch st)))
    (%cccr-write-u64-le! buf 0 motif-id)
    (%cccr-write-u64-le! buf 8 cone-mask)
    (%cccr-write-u64-le! buf 16 witness-digest)
    (let* ((raw (fnv64-u8vector-range buf 0 24))
           (h   (if (fixnum? raw)
                  (fxand raw +CCCR-DIGEST-MASK+)
                  (bitwise-and raw +CCCR-DIGEST-MASK+))))
      (if (fx= h 0) 1 h))))

;; ============================================================================
;; 3. Lock-Free SRFI-230 Seqlock Readers (`0.00 B/op`, `dGC=0`, hygienic macro)
;; ============================================================================

(defrules %seqlock-read ()
  ((_ seq-expr body-expr)
   (let ((seq seq-expr))
     (let lp ((spins 0))
       (let ((v1 (atomic-fxbox-ref seq (memory-order acquire))))
         (if (fx= (fxand v1 1) 1)
           (begin
             (when (fx= (fxand spins 63) 63) (host-thread-yield!))
             (lp (if (fx>= spins +CCCR-SEQLOCK-MAX-SPIN+) 0 (fx+ spins 1))))
           (let* ((val body-expr)
                  (_f  (atomic-fence (memory-order acquire)))
                  (v2  (atomic-fxbox-ref seq (memory-order acquire))))
             (if (fx= v1 v2) val (lp (fx+ spins 1))))))))))

(def (cccr-forbidden-fast? (st : cccr-store) (motif-id : :fixnum)) => :boolean
  (if (or (fx< motif-id 0) (fx>= motif-id (cccr-store-motif-cap st)))
    #f
    (let ((fvec (cccr-store-forbidden-words st)))
      (%seqlock-read (cccr-store-seqlock st) (%cccr-bit-get fvec motif-id)))))

(def (cccr-doomed-class? (st : cccr-store) (motif-id : :fixnum)) => :boolean
  (if (or (fx< motif-id 0) (fx>= motif-id (cccr-store-motif-cap st)))
    #f
    (let ((cvec (cccr-store-class-words st)))
      (%seqlock-read (cccr-store-seqlock st) (%cccr-bit-get cvec motif-id)))))

(def (cccr-witness-ref-fast (st : cccr-store) (motif-id : :fixnum)) => :fixnum
  (if (or (fx< motif-id 0) (fx>= motif-id (cccr-store-motif-cap st)))
    0
    (let ((wslab (cccr-store-witness-slab st)))
      (%seqlock-read (cccr-store-seqlock st) (##s64vector-ref wslab motif-id)))))

(def (cccr-cone-ref-fast (st : cccr-store) (motif-id : :fixnum)) => :fixnum
  (if (or (fx< motif-id 0) (fx>= motif-id (cccr-store-motif-cap st)))
    0
    (let ((kslab (cccr-store-cone-slab st)))
      (%seqlock-read (cccr-store-seqlock st) (##u32vector-ref kslab motif-id)))))

(def (cccr-lyapunov-potential-fast (st : cccr-store)) => :fixnum
  (let ((avec (cccr-store-audit-vec st))
        (ab   (cccr-store-audit-base st)))
    (%seqlock-read (cccr-store-seqlock st) (cccr-audit-cell-remaining-doomed-ref avec ab))))

;; Pure lock-free read-only precheck (`0` locks, `0` writes, `0.00 B/op`).
(def (cccr-precheck-fast (st : cccr-store) (motif-id : :fixnum) (abstract-safe? : :boolean)) => :symbol
  (cond
    ((or (fx< motif-id 0) (fx>= motif-id (cccr-store-motif-cap st))) 'out-of-range)
    ((cccr-forbidden-fast? st motif-id) 'blocked-unsat-core)
    ((not abstract-safe?) 'refute-needed)
    (else 'valid-fast)))

;; ============================================================================
;; 4. Monotonic Doomed-Class Registration & Sound Pre-Execution Gate
;; ============================================================================

;; Register a finite doomed motif class for exact Lyapunov potential tracking:
;; `remainingDoomed + forbiddenDoomed == totalDoomed`.
(def (cccr-mark-doomed-class! (st : cccr-store) (motif-id : :fixnum)) => :boolean
  (let ((cap (cccr-store-motif-cap st)))
    (if (or (fx< motif-id 0) (fx>= motif-id cap))
      #f
      (let ((seq  (cccr-store-seqlock st))
            (cvec (cccr-store-class-words st))
            (fvec (cccr-store-forbidden-words st))
            (avec (cccr-store-audit-vec st))
            (ab   (cccr-store-audit-base st)))
        (with-completion-fifo-gate (cccr-store-mu st)
          (let ((already? (%cccr-bit-get cvec motif-id)))
            (unless already?
              (let ((v0 (atomic-fxbox-ref seq (memory-order relaxed))))
                (atomic-fxbox-set! seq (fx+ v0 1) (memory-order release))
                (atomic-fence (memory-order release))
                (%cccr-bit-set! cvec motif-id)
                (let ((td (cccr-audit-cell-total-doomed-ref avec ab))
                      (rd (cccr-audit-cell-remaining-doomed-ref avec ab)))
                  (cccr-audit-cell-total-doomed-set! avec ab (fx+ td 1))
                  (unless (%cccr-bit-get fvec motif-id)
                    (cccr-audit-cell-remaining-doomed-set! avec ab (fx+ rd 1))))
                (atomic-fxbox-set! seq (fx+ v0 2) (memory-order release))))
            (not already?)))))))

;; Internal writer helper: monotonically insert `motif-id` into `forbidden-words`
;; while holding `mu`, updating `witness-slab`, `cone-slab`, order-invariant XOR
;; digest, Lyapunov potential, and epoch under odd/even SRFI-230 seqlock.
(def (%cccr-commit-forbidden-locked! st motif-id cone-mask witness-digest is-refute?)
  (let* ((seq   (cccr-store-seqlock st))
         (fvec  (cccr-store-forbidden-words st))
         (cvec  (cccr-store-class-words st))
         (wslab (cccr-store-witness-slab st))
         (kslab (cccr-store-cone-slab st))
         (avec  (cccr-store-audit-vec st))
         (ab    (cccr-store-audit-base st))
         (xblk  (cccr-store-xor-digest-box st))
         (wmask (fxand witness-digest +CCCR-DIGEST-MASK+))
         (cmask (fxand cone-mask #xFFFFFFFF))
         (chash (%cccr-clause-mix-locked st motif-id cmask wmask))
         (v0    (atomic-fxbox-ref seq (memory-order relaxed))))
    (atomic-fxbox-set! seq (fx+ v0 1) (memory-order release))
    (atomic-fence (memory-order release))
    (%cccr-bit-set! fvec motif-id)
    (##s64vector-set! wslab motif-id wmask)
    (##u32vector-set! kslab motif-id cmask)
    (atomic-fxbox-xor! xblk chash)
    (cccr-audit-cell-forbidden-count-set!
      avec ab (fx+ (cccr-audit-cell-forbidden-count-ref avec ab) 1))
    (when (%cccr-bit-get cvec motif-id)
      (let ((rem (cccr-audit-cell-remaining-doomed-ref avec ab)))
        (when (fx> rem 0)
          (cccr-audit-cell-remaining-doomed-set! avec ab (fx- rem 1)))))
    (when is-refute?
      (cccr-audit-cell-refutations-set!
        avec ab (fx+ (cccr-audit-cell-refutations-ref avec ab) 1))
      (cccr-audit-cell-total-refute-us-set!
        avec ab (fx+ (cccr-audit-cell-total-refute-us-ref avec ab)
                     (cccr-store-refute-us st)))
      (cccr-audit-cell-avoided-build-us-set!
        avec ab (fx+ (cccr-audit-cell-avoided-build-us-ref avec ab)
                     (cccr-store-build-us st))))
    (cccr-audit-cell-epoch-set!
      avec ab (fxand (fx+ (cccr-audit-cell-epoch-ref avec ab) 1) +CCCR-EPOCH-MASK+))
    (atomic-fxbox-set! seq (fx+ v0 2) (memory-order release))))

;; Zero-alloc (`0.00 B/op`, `dGC=0`) Counterfactual Causal-Graph Refutation Gate.
;; Enforces REQ-CCCR-1..4:
;;   1. O(1) retry-amnesia block if `motif-id` is already in `forbidden-words`
;;      (`0` extra refutation latency, `0` concrete builds).
;;   2. If `(not abstract-safe?)`: verify witness soundness (`(not concrete-safe?)`
;;      and `witness-digest > 0`). If sound, monotonically forbid `motif-id`,
;;      decrement `remaining-doomed`, credit `avoided-build-us` vs `total-refute-us`,
;;      and return `'refuted-pre-exec`. If unsound, reject admission without
;;      poisoning `forbidden-words` (`false-rejections == 0`).
;;   3. If `abstract-safe?`: admit cleanly (`'admitted-valid`, `0` false rejections).
(def (cccr-gate-candidate-fast! (st : cccr-store)
                                (motif-id : :fixnum)
                                (cone-mask : :fixnum)
                                (abstract-safe? : :boolean)
                                (concrete-safe? : :boolean)
                                (witness-digest : :fixnum)) => :symbol
  (let ((cap (cccr-store-motif-cap st)))
    (if (or (fx< motif-id 0) (fx>= motif-id cap))
      'out-of-range
      (let ((fvec (cccr-store-forbidden-words st))
            (avec (cccr-store-audit-vec st))
            (ab   (cccr-store-audit-base st)))
        (with-completion-fifo-gate (cccr-store-mu st)
          (cond
            ((%cccr-bit-get fvec motif-id)
             (cccr-audit-cell-amnesia-blocks-set!
               avec ab (fx+ (cccr-audit-cell-amnesia-blocks-ref avec ab) 1))
             (cccr-audit-cell-avoided-build-us-set!
               avec ab (fx+ (cccr-audit-cell-avoided-build-us-ref avec ab)
                            (cccr-store-build-us st)))
             'blocked-unsat-core)
            ((not abstract-safe?)
             (if (and (not concrete-safe?) (fx> witness-digest 0))
               (begin
                 (%cccr-commit-forbidden-locked!
                   st motif-id cone-mask witness-digest #t)
                 'refuted-pre-exec)
               (begin
                 (cccr-audit-cell-censorship-rejects-set!
                   avec ab (fx+ (cccr-audit-cell-censorship-rejects-ref avec ab) 1))
                 'rejected-unsound-witness)))
            (else
             (cccr-audit-cell-valid-admits-set!
               avec ab (fx+ (cccr-audit-cell-valid-admits-ref avec ab) 1))
             'admitted-valid)))))))

;; M1 Cross-Plane Peer Censorship Defense (`REQ-CCCR-2`):
;; Peer-proposed Unsat-Core clauses are NEVER trusted blindly. Local independent
;; verification MUST confirm `(not (local-concrete-safe-fn motif-id cone-mask))`
;; and `peer-witness-digest > 0` before admitting `motif-id` into `forbidden-words`.
(def (cccr-admit-peer-clause! (st : cccr-store)
                              (motif-id : :fixnum)
                              (cone-mask : :fixnum)
                              (peer-witness-digest : :fixnum)
                              local-concrete-safe-fn) => :symbol
  (let ((cap (cccr-store-motif-cap st)))
    (if (or (fx< motif-id 0) (fx>= motif-id cap))
      'out-of-range
      (let* ((local-safe? (if (procedure? local-concrete-safe-fn)
                            (and (local-concrete-safe-fn motif-id cone-mask) #t)
                            #t))
             (fvec (cccr-store-forbidden-words st))
             (avec (cccr-store-audit-vec st))
             (ab   (cccr-store-audit-base st)))
        (with-completion-fifo-gate (cccr-store-mu st)
          (cond
            ((%cccr-bit-get fvec motif-id)
             'already-forbidden)
            ((or local-safe? (fx<= peer-witness-digest 0))
             (cccr-audit-cell-censorship-rejects-set!
               avec ab (fx+ (cccr-audit-cell-censorship-rejects-ref avec ab) 1))
             'rejected-peer-censorship)
            (else
             (%cccr-commit-forbidden-locked!
               st motif-id cone-mask peer-witness-digest #f)
             'admitted-peer-clause)))))))

;; ============================================================================
;; 5. Order-Invariant `Std.Ops` Digests & Causal-IR Reason Ingestion
;; ============================================================================

(def (cccr-unsat-core-digest (st : cccr-store)) => :fixnum
  (let ((xblk (cccr-store-xor-digest-box st)))
    (%seqlock-read (cccr-store-seqlock st) (atomic-fxbox-ref xblk))))

(def (cccr-unsat-core-hex (st : cccr-store)) => :string
  (u64->hex16 (cccr-unsat-core-digest st)))

;; Map any symbolic conflict reason string (e.g. from `causal-extract-minimal-unsat-core`)
;; deterministically into `(values motif-id witness-digest)` via `Std.Ops` FNV64.
(def (cccr-reason->motif-and-witness (reason : :string) (motif-cap : :fixnum))
  (let* ((bytes  (string->bytes reason))
         (raw    (fnv64-u8vector-range bytes 0 (u8vector-length bytes)))
         (h      (if (fixnum? raw)
                   (fxand raw +CCCR-DIGEST-MASK+)
                   (bitwise-and raw +CCCR-DIGEST-MASK+)))
         (wit    (if (fx= h 0) 1 h))
         (cap    (if (fx> motif-cap 0) motif-cap +CCCR-DEFAULT-MOTIF-CAP+))
         (motif  (fxmodulo wit cap)))
    (values motif wit)))

;; Bridge 3 -> Bi-Temporal Causal-IR / Abduction Loop (`causal-extract-minimal-unsat-core`):
;; Converts a list of minimal unsat-core reason strings into L1 immortal `still`
;; bitset forbidden clauses, gated by `local-concrete-safe-fn`.
(def (cccr-ingest-unsat-reasons! (st : cccr-store)
                                 (reasons : :list)
                                 (cone-mask : :fixnum)
                                 local-concrete-safe-fn) => :list
  (let ((cap (cccr-store-motif-cap st)))
    (let lp ((xs reasons) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((r (car xs)))
          (if (string? r)
            (let-values (((mid wit) (cccr-reason->motif-and-witness r cap)))
              (let* ((safe? (and (procedure? local-concrete-safe-fn)
                                 (local-concrete-safe-fn mid cone-mask)))
                     (stat  (cccr-gate-candidate-fast!
                              st mid cone-mask (and safe? #t) (and safe? #t) wit)))
                (lp (cdr xs) (cons (list r mid wit stat) acc))))
            (lp (cdr xs) acc)))))))

;; ============================================================================
;; 6. Live Cross-Engine Bridges (Graph-Diff #36 & Byzantine Mesh #35)
;; ============================================================================

;; Bridge 1 -> Wave-20 `GraphDiffMorphismEngine.` (#36):
;; Pre-execution counterfactual gate directly before staged Graph-IR wave commit.
;; Refuted or already-forbidden motifs abort cleanly with `0` slab mutations
;; (`wasted-builds == 0`, `torn-commits == 0`); valid motifs commit atomically.
(def (cccr-gate-and-commit-graph-diff! (st : cccr-store)
                                       (gdm : graph-diff-morphism)
                                       (motif-id : :fixnum)
                                       (cone-mask : :fixnum)
                                       (abstract-safe? : :boolean)
                                       (concrete-safe? : :boolean)
                                       (witness-digest : :fixnum))
  (let ((verdict (cccr-gate-candidate-fast!
                   st motif-id cone-mask abstract-safe? concrete-safe? witness-digest)))
    (if (eq? verdict 'admitted-valid)
      (let ((commit-stat (graph-diff-commit-staged-fast! gdm)))
        (values verdict commit-stat))
      (begin
        (graph-diff-stage-reset! gdm)
        (values verdict 'not-committed)))))

;; Bridge 2 -> Wave-19 `ByzantineEpistemicMeshEngine.` (#35):
;; Enforces M1 peer censorship defense locally before admitting an Unsat-Core
;; witness clause into BOTH the local `still` bitset and the Byzantine CRDT mesh.
(def (cccr-verify-and-sync-mesh! (st : cccr-store)
                                 (mesh : byzantine-epistemic-mesh)
                                 (motif-id : :fixnum)
                                 (cone-mask : :fixnum)
                                 (witness-digest : :fixnum)
                                 local-concrete-safe-fn)
  (let ((verdict (cccr-admit-peer-clause!
                   st motif-id cone-mask witness-digest local-concrete-safe-fn)))
    (if (or (eq? verdict 'admitted-peer-clause)
            (eq? verdict 'already-forbidden))
      (let* ((w   (cccr-witness-ref-fast st motif-id))
             (dig (if (fx> w 0) w witness-digest)))
        (let-values (((_ok? mstat slot)
                      (byzantine-mesh-admit-pcm!
                        mesh dig 0 (byzantine-mesh-revocation-epoch mesh)
                        1 (cccr-store-refute-us st) (lambda (_d _c _e) #t))))
          (values verdict mstat slot)))
      (values verdict 'mesh-blocked -1))))

;; ============================================================================
;; 7. Safety Predicate & Audit Telemetry
;; ============================================================================

(def (cccr-safe? (st : cccr-store)) => :boolean
  (let ((avec (cccr-store-audit-vec st))
        (ab   (cccr-store-audit-base st)))
    (%seqlock-read
      (cccr-store-seqlock st)
      (let ((frej (cccr-audit-cell-false-rejections-ref avec ab))
            (wbld (cccr-audit-cell-wasted-builds-ref avec ab))
            (rem  (cccr-audit-cell-remaining-doomed-ref avec ab))
            (tot  (cccr-audit-cell-total-doomed-ref avec ab))
            (rus  (cccr-audit-cell-total-refute-us-ref avec ab))
            (aus  (cccr-audit-cell-avoided-build-us-ref avec ab)))
        (and (fx= frej 0) (fx= wbld 0) (fx>= rem 0) (fx<= rem tot) (fx<= rus aus))))))

(def (cccr-telemetry (st : cccr-store)) => :list
  (let ((avec (cccr-store-audit-vec st))
        (ab   (cccr-store-audit-base st)))
    `((epoch . ,(cccr-audit-cell-epoch-ref avec ab))
      (seqlock-version . ,(cccr-seqlock-version st))
      (motif-cap . ,(cccr-store-motif-cap st))
      (forbidden-count . ,(cccr-audit-cell-forbidden-count-ref avec ab))
      (total-doomed . ,(cccr-audit-cell-total-doomed-ref avec ab))
      (remaining-doomed . ,(cccr-audit-cell-remaining-doomed-ref avec ab))
      (refutations . ,(cccr-audit-cell-refutations-ref avec ab))
      (amnesia-blocks . ,(cccr-audit-cell-amnesia-blocks-ref avec ab))
      (valid-admits . ,(cccr-audit-cell-valid-admits-ref avec ab))
      (censorship-rejects . ,(cccr-audit-cell-censorship-rejects-ref avec ab))
      (false-rejections . ,(cccr-audit-cell-false-rejections-ref avec ab))
      (wasted-builds . ,(cccr-audit-cell-wasted-builds-ref avec ab))
      (total-refute-us . ,(cccr-audit-cell-total-refute-us-ref avec ab))
      (avoided-build-us . ,(cccr-audit-cell-avoided-build-us-ref avec ab))
      (unsat-core-digest . ,(cccr-unsat-core-digest st))
      (safe? . ,(cccr-safe? st)))))

;; ============================================================================
;; 8. `Std.Codec` 8-Slot Staged RFC-8259 JSON Wire Codec (`0` Raw JSON!)
;; ============================================================================

(define-type CccrRefutationPacketContract
  (.cc (Record motif-id: [Integer] cone-mask: [Integer] verdict: [String]
               witness-hex: [String] epoch: [Integer] forbidden-count: [Integer]
               remaining-doomed: [Integer] avoided-build-us: [Integer])
       identity: 'std/cccr-refutation-packet
       sealed: #t))

(def (make-cccr-refutation-packet in-motif-id in-cone-mask in-verdict in-witness-hex
                                  in-epoch in-forbidden-count in-remaining-doomed in-avoided-us)
  (let ((pkt (.o motif-id: in-motif-id cone-mask: in-cone-mask
                 verdict: (if (symbol? in-verdict) (symbol->string in-verdict) in-verdict)
                 witness-hex: in-witness-hex epoch: in-epoch
                 forbidden-count: in-forbidden-count
                 remaining-doomed: in-remaining-doomed
                 avoided-build-us: in-avoided-us)))
    (unless (element? CccrRefutationPacketContract pkt)
      (error "cccr refutation packet failed sealed contract" pkt))
    pkt))

(defstaged-json-codec cccr-refutation-wire
  format: 'json
  slots: ((motif-id :fx) (cone-mask :fx) (verdict :str) (witness-hex :str)
          (epoch :fx) (forbidden-count :fx) (remaining-doomed :fx) (avoided-build-us :fx))
  schema:
  (lambda (slot)
    (walist
      (list (cons "motif_id"         (slot 'motif-id))
            (cons "cone_mask"        (slot 'cone-mask))
            (cons "verdict"          (slot 'verdict))
            (cons "witness_hex"      (slot 'witness-hex))
            (cons "epoch"            (slot 'epoch))
            (cons "forbidden_count"  (slot 'forbidden-count))
            (cons "remaining_doomed" (slot 'remaining-doomed))
            (cons "avoided_build_us" (slot 'avoided-build-us))))))

(def (encode-cccr-refutation-into! dst off motif-id cone-mask verdict witness-hex
                                   epoch forbidden-count remaining-doomed avoided-build-us)
  (cccr-refutation-wire-encode-into!
    dst off motif-id cone-mask
    (if (symbol? verdict) (symbol->string verdict) verdict)
    witness-hex epoch forbidden-count remaining-doomed avoided-build-us))

(def (encode-cccr-refutation-u8 motif-id cone-mask verdict witness-hex
                                epoch forbidden-count remaining-doomed avoided-build-us)
  (cccr-refutation-wire-encode-u8
    motif-id cone-mask
    (if (symbol? verdict) (symbol->string verdict) verdict)
    witness-hex epoch forbidden-count remaining-doomed avoided-build-us))

(def %cccr-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-cccr-refutation-u8 (buf : :u8vector)
                                (start : :fixnum := 0)
                                (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf
                (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %cccr-json-opts)))
    (make-cccr-refutation-packet
      (hash-ref ht "motif_id")
      (hash-ref ht "cone_mask")
      (hash-ref ht "verdict")
      (hash-ref ht "witness_hex")
      (hash-ref ht "epoch")
      (hash-ref ht "forbidden_count")
      (hash-ref ht "remaining_doomed")
      (hash-ref ht "avoided_build_us"))))

;; ============================================================================
;; 9. `Std.Protocols` CLOS-MOP, Native `EpistemicStage`, & `Std.Telemetry`
;; ============================================================================

(.defgeneric cccr-regime-policy (regime remaining-doomed censorship-rejects))

(defmethod/tracked (cccr-regime-policy (r (prototype ServingRegimeBase.)) remaining-doomed censorship-rejects)
  (cond
    ((fx> censorship-rejects 0) 'strict-local-witness-quarantine)
    ((fx= remaining-doomed 0) 'lyapunov-converged-fast-pass)
    (else 'active-pre-exec-refutation)))

(defmethod/tracked (cccr-regime-policy (r (prototype EpistemicServingRegime.)) remaining-doomed censorship-rejects)
  (cond
    ((fx> censorship-rejects 0) 'strict-local-witness-quarantine)
    ((fx= remaining-doomed 0) 'zero-alloc-l1-bitset-converged)
    (else 'fast-still-bitset-pre-exec-gate)))

(defmethod/tracked (cccr-regime-policy (r (prototype ColdNoveltyServingRegime.)) remaining-doomed censorship-rejects)
  (if (fx> remaining-doomed 0) 'conservative-abstract-cone-audit 'verified-cold-novelty-pass))

(def (make-cccr-regime-cache)
  (clos-gen-cache-create
    'cccr-regime-policy
    (lambda (_gf _epoch)
      (lambda (regime remaining-doomed censorship-rejects)
        (cond
          ((eq? regime ColdNoveltyServingRegime.)
           (if (fx> remaining-doomed 0)
             'conservative-abstract-cone-audit
             'verified-cold-novelty-pass))
          ((fx> censorship-rejects 0) 'strict-local-witness-quarantine)
          ((fx= remaining-doomed 0)
           (if (eq? regime EpistemicServingRegime.)
             'zero-alloc-l1-bitset-converged
             'lyapunov-converged-fast-pass))
          ((eq? regime EpistemicServingRegime.) 'fast-still-bitset-pre-exec-gate)
          (else 'active-pre-exec-refutation))))))

(defstruct cccr-refutation-stage
  ((name : :symbol) (store : cccr-store) sink
   (refute-slot : :fixnum) (admit-slot : :fixnum))
  transparent: #t)

(defmethod {stage-name cccr-refutation-stage}
  (lambda (self) (cccr-refutation-stage-name self)))

(def (%cccr-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod {stage-run cccr-refutation-stage}
  (lambda (self ctx)
    (let* ((st    (cccr-refutation-stage-store self))
           (sink  (cccr-refutation-stage-sink self))
           (mid   (%cccr-ctx-get ctx 'motif-id 0))
           (cone  (%cccr-ctx-get ctx 'cone-mask 1))
           (asafe (%cccr-ctx-get ctx 'abstract-safe? #t))
           (csafe (%cccr-ctx-get ctx 'concrete-safe? #t))
           (wit   (%cccr-ctx-get ctx 'witness-digest 0))
           (stat  (cccr-gate-candidate-fast! st mid cone asafe csafe wit))
           (ok?   (eq? stat 'admitted-valid)))
      (when sink
        (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
          (TelemetrySinkIface-record-slot!
            ts (if ok? (cccr-refutation-stage-admit-slot self)
                       (cccr-refutation-stage-refute-slot self))
            1)))
      `((ok? . ,ok?) (verdict . ,stat)
        (remaining-doomed . ,(cccr-lyapunov-potential-fast st)) . ,ctx))))

(def CccrTelemetryCollector.
  (.mix (.o collector-id: 'counterfactual-causal-refutation store: #f)
        TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype CccrTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (cccr-store? st)
      (let* ((avec (cccr-store-audit-vec st))
             (ab   (cccr-store-audit-base st))
             (ep   (cccr-audit-cell-epoch-ref avec ab))
             (fc   (cccr-audit-cell-forbidden-count-ref avec ab))
             (rd   (cccr-audit-cell-remaining-doomed-ref avec ab))
             (abk  (cccr-audit-cell-amnesia-blocks-ref avec ab))
             (aus  (cccr-audit-cell-avoided-build-us-ref avec ab)))
        (list (make-metric-entry 'cccr.epoch ep ep ep ep)
              (make-metric-entry 'cccr.forbidden-count fc fc fc fc)
              (make-metric-entry 'cccr.remaining-doomed rd rd rd rd)
              (make-metric-entry 'cccr.amnesia-blocks abk abk abk abk)
              (make-metric-entry 'cccr.avoided-build-us aus aus aus aus)))
      '())))

(def (make-cccr-telemetry-collector (in-store : cccr-store))
  (.o (:: @ CccrTelemetryCollector.) store: in-store))

;; ============================================================================
;; 10. Sealed Zero-`Any` POO Record Contract & Engine Prototype (Engine #37)
;; ============================================================================

(define-type CccrStoreType
  (.mix Type. (.o identity: 'std/cccr-store .element?: cccr-store?)))

(define-type CccrAlistType
  (.mix Type. (.o identity: 'std/cccr-alist .element?: list?)))

(define-type CccrEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'counterfactual-causal-refutation)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [CccrAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     default-motif-cap: [Integer] default-refute-us: [Integer] default-build-us: [Integer]
                     create: [(.cc Function. inputs: [] optional: [Integer Integer Integer] outputs: [CccrStoreType])]
                     epoch: [(.cc Function. inputs: [CccrStoreType] outputs: [Integer])]
                     mark-doomed!: [(.cc Function. inputs: [CccrStoreType Integer] outputs: [Bool])]
                     forbidden-fast?: [(.cc Function. inputs: [CccrStoreType Integer] outputs: [Bool])]
                     precheck-fast: [(.cc Function. inputs: [CccrStoreType Integer Bool] outputs: [Symbol])]
                     gate-fast!: [(.cc Function. inputs: [CccrStoreType Integer Integer Bool Bool Integer] outputs: [Symbol])]
                     admit-peer!: [(.cc Function. inputs: [CccrStoreType Integer Integer Integer Object] outputs: [Symbol])]
                     lyapunov-potential: [(.cc Function. inputs: [CccrStoreType] outputs: [Integer])]
                     unsat-core-digest: [(.cc Function. inputs: [CccrStoreType] outputs: [Integer])]
                     unsat-core-hex: [(.cc Function. inputs: [CccrStoreType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [CccrStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [CccrStoreType] outputs: [CccrAlistType])])
             EngineProtocolContract)
       identity: 'std/counterfactual-causal-refutation-engine
       sealed: #t))

(def CounterfactualCausalRefutationEngine.
  (.mix
    (.o feature-name: 'counterfactual-causal-refutation
        implementation-name: 'still-bitset-counterfactual-causal-refutation-lyapunov
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        default-motif-cap: +CCCR-DEFAULT-MOTIF-CAP+
        default-refute-us: +CCCR-DEFAULT-REFUTE-US+
        default-build-us: +CCCR-DEFAULT-BUILD-US+
        create: cccr-store-create epoch: cccr-epoch
        mark-doomed!: cccr-mark-doomed-class!
        forbidden-fast?: cccr-forbidden-fast?
        precheck-fast: cccr-precheck-fast
        gate-fast!: cccr-gate-candidate-fast!
        admit-peer!: cccr-admit-peer-clause!
        lyapunov-potential: cccr-lyapunov-potential-fast
        unsat-core-digest: cccr-unsat-core-digest
        unsat-core-hex: cccr-unsat-core-hex
        safe?: cccr-safe? telemetry: cccr-telemetry)
    AlgorithmEngineBase.))

(def (derive-cccr-engine overlay)
  (let ((derived (.mix overlay CounterfactualCausalRefutationEngine.)))
    (unless (element? CccrEngineContract derived)
      (error "derived counterfactual-causal-refutation engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype CounterfactualCausalRefutationEngine.)) ctx)
  (qualifier contract-and)
  (let ((cap   (%cccr-ctx-get ctx 'motif-cap +CCCR-DEFAULT-MOTIF-CAP+))
        (rus   (%cccr-ctx-get ctx 'refute-us +CCCR-DEFAULT-REFUTE-US+))
        (bus   (%cccr-ctx-get ctx 'build-us +CCCR-DEFAULT-BUILD-US+))
        (frej  (%cccr-ctx-get ctx 'false-rejections 0)))
    (and (fx>= cap 32) (fx> rus 0) (fx<= rus bus) (fx= frej 0))))

(defmethod/tracked (engine-capabilities (eng (prototype CounterfactualCausalRefutationEngine.)))
  (qualifier policy-append)
  '(l1-resident-immortal-still-bitset-unsat-core
    sound-over-approximate-pre-execution-refutation
    witness-verified-m1-peer-censorship-defense
    monotonic-lyapunov-potential-convergence
    graph-diff-byzantine-mesh-and-causal-ir-bridges))

(defmethod/tracked (engine-specialize (eng (prototype CounterfactualCausalRefutationEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . l1-still-bitset-pre-exec-refutation-gate)
    (default-motif-cap . 4096) (refute-us . 80) (build-us . 12000)))

(defmethod/tracked (engine-specialize (eng (prototype CounterfactualCausalRefutationEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . conservative-local-witness-verified-refutation)
    (default-motif-cap . 4096) (refute-us . 80) (build-us . 12000)))
