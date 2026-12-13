;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
;;; Feature:   Still-Slab Epistemic State Algebra Engine uniting:
;;;              1. Linear O(k) two-bit conditional superposition bitsets with
;;;                 monotonic refutation/proof latches and epoch-fenced rewind;
;;;              2. PosBool JTMS witness bitmasks and bounded epsilon-drift
;;;                 automatic surgical demand repair (`drift <= tau-safe-bp`);
;;;              3. Exact integer associative right-affine GDN state transfer
;;;                 operators `(scaleM, shiftD)` with epoch and shutdown fences;
;;;              4. Strict sub-eight-percent AST Def-Use selective bridge
;;;                 refresh gate quantifying avoided prefill tokens and DRAM reads;
;;;              5. Wait-free ARM64 acquire-release seqlock readers, 128-byte
;;;                 audit slab, tracked CLOS-MOP dispatch, sealed contract, and
;;;                 composable SRFI-226 pipeline stage.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/interface
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects)

(export
  +ESA-STATE-ABSENT+
  +ESA-STATE-CONDITIONAL+
  +ESA-STATE-REFUTED+
  +ESA-STATE-PROVED+
  +ESA-DEFAULT-LANE-CAP+
  +ESA-DEFAULT-OP-CAP+
  +ESA-DEFAULT-TAU-SAFE-BP+
  +ESA-DEFAULT-BYTES-PER-TOKEN+
  (struct-out esa-store)
  (struct-out esa-algebra-stage)
  esa-superposition-admissible?
  esa-apply-right-affine
  esa-compose-right-affine
  esa-def-use-bridge-admissible?
  esa-store-create
  esa-close!
  esa-closed?
  esa-safe?
  esa-seqlock-version
  esa-repair-epoch
  esa-drift-acc-bp
  esa-lane-state-fast
  esa-lane-witness-fast
  esa-read-affine-slot-fast
  esa-superpose-lane!
  esa-step-drift-and-repair!
  esa-rewind-epoch!
  esa-register-affine-op!
  esa-compose-affine-slots!
  esa-certify-def-use-bridge!
  esa-active-lanes-fast
  esa-refuted-lanes-fast
  esa-proved-lanes-fast
  esa-monotonic-blocks-fast
  esa-repairs-triggered-fast
  esa-affine-compositions-fast
  esa-stale-op-blocks-fast
  esa-bridge-hits-fast
  esa-bridge-blocks-fast
  esa-avoided-tokens-fast
  esa-avoided-dram-bytes-fast
  esa-telemetry
  esa-telemetry-hash
  make-esa-stage
  EsaTelemetryCollector.
  make-esa-telemetry-collector
  EsaStoreType
  EsaAlistType
  EpistemicStateAlgebraContract
  EpistemicStateAlgebraEngine.
  derive-esa-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def +ESA-STATE-ABSENT+           0)
(def +ESA-STATE-CONDITIONAL+      1)
(def +ESA-STATE-REFUTED+          2)
(def +ESA-STATE-PROVED+           3)
(def +ESA-DEFAULT-LANE-CAP+       1024)
(def +ESA-DEFAULT-OP-CAP+         64)
(def +ESA-DEFAULT-TAU-SAFE-BP+    500)
(def +ESA-DEFAULT-BYTES-PER-TOKEN+ 4096)
(def +ESA-MAX-SAFE-S64+           4611686018427387903)
(def +ESA-MIN-SAFE-S64+           -4611686018427387904)

(defrules %with-esa-lock ()
  ((_ lk body ...) (with-completion-fifo-gate lk body ...)))

;; ============================================================================
;; 1. Pure Exact Algebraic & Lattice Predicates (Zero-ULP Exact)
;; ============================================================================

(def (esa-superposition-admissible? (cur : :fixnum) (nxt : :fixnum)) => :boolean
  (cond
    ((or (fx< cur +ESA-STATE-ABSENT+) (fx> cur +ESA-STATE-PROVED+)
         (fx< nxt +ESA-STATE-ABSENT+) (fx> nxt +ESA-STATE-PROVED+))
     #f)
    ((fx= cur +ESA-STATE-ABSENT+) #t)
    ((fx= cur +ESA-STATE-CONDITIONAL+)
     (or (fx= nxt +ESA-STATE-CONDITIONAL+)
         (fx= nxt +ESA-STATE-REFUTED+)
         (fx= nxt +ESA-STATE-PROVED+)))
    (else (fx= cur nxt))))

(def (esa-apply-right-affine (state : :integer)
                             (scale-m : :integer)
                             (shift-d : :integer)) => :integer
  (+ (* state scale-m) shift-d))

(def (esa-compose-right-affine (scale-a : :integer) (shift-a : :integer)
                               (scale-b : :integer) (shift-b : :integer))
  (values (* scale-a scale-b) (+ (* shift-a scale-b) shift-b)))

(def (esa-def-use-bridge-admissible? (total-tokens : :fixnum)
                                     (bridge-tokens : :fixnum)) => :boolean
  (and (fx> total-tokens 0)
       (fx>= bridge-tokens 0)
       (< (* bridge-tokens 100) (* total-tokens 8))))

(def (%esa-s64-in-range? (x : :integer)) => :boolean
  (and (>= x +ESA-MIN-SAFE-S64+) (<= x +ESA-MAX-SAFE-S64+)))

;; ============================================================================
;; 2. Pinned Still-Slab Store Structure & Constructor
;; ============================================================================

(defstruct esa-store
  ((write-lock           : :t)
   (seq-box              : :t)          ;; ARM64 acquire-release seqlock version
   (closed-b             : :t)          ;; atomic-fxbox: 0=open, 1=closed exact-once
   (lane-cap             : :fixnum)
   (lane-words           : :fixnum)     ;; ceil(lane-cap / 32) u64 words (2 bits/lane)
   (witness-words        : :fixnum)     ;; ceil(lane-cap / 64) u64 words (1 bit/lane)
   (op-cap               : :fixnum)
   (tau-safe-bp          : :fixnum)
   (bytes-per-token      : :fixnum)
   ;; Pinned Still-Bitset & Still-Slab buffers (`##still-copy`, zero GC relocation)
   (lanes-u64            : :u64vector)
   (support-u64          : :u64vector)
   (defeater-u64         : :u64vector)
   (op-scale-m           : :s64vector)
   (op-shift-d           : :s64vector)
   (op-epoch             : :s64vector)
   (op-valid             : :u8vector)
   (audit-vec            : :s64vector)  ;; 16 x 8B = 128-byte cache-aligned audit slab
   ;; Lock-free SRFI-230 atomic state & telemetry counters
   (repair-epoch-b       : :t)
   (drift-acc-bp-b       : :t)
   (active-lanes-b       : :t)
   (refuted-lanes-b      : :t)
   (proved-lanes-b       : :t)
   (monotonic-blocks-b   : :t)
   (repairs-triggered-b  : :t)
   (affine-comps-b       : :t)
   (stale-op-blocks-b    : :t)
   (bridge-hits-b        : :t)
   (bridge-blocks-b      : :t)
   (avoided-tokens-b     : :t)
   (avoided-dram-bytes-b : :t))
  final: #t)

(def (esa-store-create (lane-cap : :fixnum := +ESA-DEFAULT-LANE-CAP+)
                       (op-cap : :fixnum := +ESA-DEFAULT-OP-CAP+)
                       (tau-safe-bp : :fixnum := +ESA-DEFAULT-TAU-SAFE-BP+)
                       (bytes-per-token : :fixnum := +ESA-DEFAULT-BYTES-PER-TOKEN+)) => esa-store
  (let* ((lcap   (fxmax 32 lane-cap))
         (lwords (fxarithmetic-shift-right (fx+ lcap 31) 5))
         (wwords (fxarithmetic-shift-right (fx+ lcap 63) 6))
         (ocap   (fxmax 4 op-cap))
         (tau    (fxmax 1 tau-safe-bp))
         (bpt    (fxmax 1 bytes-per-token))
         (lanes  (##still-copy (make-u64vector lwords 0)))
         (supp   (##still-copy (make-u64vector wwords 0)))
         (defeat (##still-copy (make-u64vector wwords 0)))
         (sc-m   (##still-copy (make-s64vector ocap 1)))
         (sh-d   (##still-copy (make-s64vector ocap 0)))
         (op-ep  (##still-copy (make-s64vector ocap 1)))
         (op-ok  (##still-copy (make-u8vector  ocap 1)))
         (audit  (##still-copy (make-s64vector 16 0))))
    (s64vector-set! audit 0 1)
    (s64vector-set! audit 1 0)
    (s64vector-set! audit 2 tau)
    (make-esa-store
      (make-completion-fifo-gate 'esa-store)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      lcap lwords wwords ocap tau bpt
      lanes supp defeat sc-m sh-d op-ep op-ok audit
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; ============================================================================
;; 3. Internal Still-Bitset & Audit Slab Helpers (Caller Holds `write-lock`)
;; ============================================================================

(def (%esa-lane-get-unlocked (lanes : :u64vector) (lane : :fixnum)) => :fixnum
  (let* ((word-i (fxarithmetic-shift-right lane 5))
         (shift  (fxarithmetic-shift-left (fxand lane 31) 1))
         (word   (u64vector-ref lanes word-i)))
    (bitwise-and (arithmetic-shift word (fx- 0 shift)) 3)))

(def (%esa-lane-set-unlocked! (lanes : :u64vector) (lane : :fixnum) (code : :fixnum))
  (let* ((word-i (fxarithmetic-shift-right lane 5))
         (shift  (fxarithmetic-shift-left (fxand lane 31) 1))
         (mask   (arithmetic-shift 3 shift))
         (old    (u64vector-ref lanes word-i))
         (cleared (bitwise-and old (bitwise-not mask)))
         (updated (bitwise-ior cleared (arithmetic-shift (fxand code 3) shift))))
    (u64vector-set! lanes word-i updated)))

(def (%esa-bit-get-unlocked (vec : :u64vector) (lane : :fixnum)) => :boolean
  (let* ((word-i (fxarithmetic-shift-right lane 6))
         (bit-i  (fxand lane 63))
         (word   (u64vector-ref vec word-i)))
    (not (= (bitwise-and (arithmetic-shift word (fx- 0 bit-i)) 1) 0))))

(def (%esa-bit-set-unlocked! (vec : :u64vector) (lane : :fixnum) (flag? : :boolean))
  (let* ((word-i (fxarithmetic-shift-right lane 6))
         (bit-i  (fxand lane 63))
         (mask   (arithmetic-shift 1 bit-i))
         (old    (u64vector-ref vec word-i)))
    (u64vector-set! vec word-i
      (if flag? (bitwise-ior old mask) (bitwise-and old (bitwise-not mask))))))

(def (%esa-sync-audit-unlocked! (st : esa-store))
  (let ((av (esa-store-audit-vec st)))
    (s64vector-set! av 0 (atomic-fxbox-ref (esa-store-repair-epoch-b st)))
    (s64vector-set! av 1 (atomic-fxbox-ref (esa-store-drift-acc-bp-b st)))
    (s64vector-set! av 2 (esa-store-tau-safe-bp st))
    (s64vector-set! av 3 (atomic-fxbox-ref (esa-store-active-lanes-b st)))
    (s64vector-set! av 4 (atomic-fxbox-ref (esa-store-refuted-lanes-b st)))
    (s64vector-set! av 5 (atomic-fxbox-ref (esa-store-proved-lanes-b st)))
    (s64vector-set! av 6 (atomic-fxbox-ref (esa-store-repairs-triggered-b st)))
    (s64vector-set! av 7 (atomic-fxbox-ref (esa-store-affine-comps-b st)))
    (s64vector-set! av 8 (atomic-fxbox-ref (esa-store-bridge-hits-b st)))
    (s64vector-set! av 9 (atomic-fxbox-ref (esa-store-avoided-tokens-b st)))))

(def (%esa-apply-drift-unlocked! (st : esa-store) (delta-bp : :fixnum))
  (let* ((cur-d (atomic-fxbox-ref (esa-store-drift-acc-bp-b st)))
         (tau   (esa-store-tau-safe-bp st))
         (cand  (fx+ cur-d delta-bp)))
    (if (fx> cand tau)
      (let ((new-ep (fx+ (atomic-fxbox-fetch-add! (esa-store-repair-epoch-b st) 1) 1)))
        (atomic-fxbox-set! (esa-store-drift-acc-bp-b st) 0)
        (atomic-fxbox-fetch-add! (esa-store-repairs-triggered-b st) 1)
        (values #t 0 new-ep))
      (begin
        (atomic-fxbox-set! (esa-store-drift-acc-bp-b st) cand)
        (values #f cand (atomic-fxbox-ref (esa-store-repair-epoch-b st)))))))

;; ============================================================================
;; 4. Exact-Once Atomic Shutdown & Lock-Free ARM64 Seqlock Readers
;; ============================================================================

(def (esa-closed? (st : esa-store)) => :boolean
  (fx= (atomic-fxbox-ref (esa-store-closed-b st) (memory-order acquire)) 1))

(def (esa-close! (st : esa-store)) => :boolean
  (if (fx= (atomic-fxbox-swap! (esa-store-closed-b st) 1 (memory-order acquire-release)) 0)
    (begin
      ;; Acquire write-lock once to drain any in-flight writer before returning.
      (%with-esa-lock (esa-store-write-lock st) #t))
    #f))

(def (esa-seqlock-version (st : esa-store)) => :fixnum
  (atomic-fxbox-ref (esa-store-seq-box st) (memory-order acquire)))

(def (esa-repair-epoch (st : esa-store)) => :fixnum
  (atomic-fxbox-ref (esa-store-repair-epoch-b st) (memory-order acquire)))

(def (esa-drift-acc-bp (st : esa-store)) => :fixnum
  (atomic-fxbox-ref (esa-store-drift-acc-bp-b st) (memory-order acquire)))

(def (esa-safe? (st : esa-store)) => :boolean
  (let ((drift (esa-drift-acc-bp st))
        (ep    (esa-repair-epoch st)))
    (and (not (esa-closed? st))
         (fx>= drift 0)
         (fx<= drift (esa-store-tau-safe-bp st))
         (fx>= ep 1))))

(def (esa-lane-state-fast (st : esa-store) (lane : :fixnum)) => :fixnum
  (if (or (fx< lane 0) (fx>= lane (esa-store-lane-cap st)))
    -1
    (let ((sb    (esa-store-seq-box st))
          (lanes (esa-store-lanes-u64 st)))
      (let lp ((tries 0))
        (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
          (if (fx= (fxand s1 1) 1)
            (if (fx< tries 64) (lp (fx+ tries 1)) -1)
            (let* ((val  (%esa-lane-get-unlocked lanes lane))
                   (_acq (atomic-fence (memory-order acquire)))
                   (s2   (atomic-fxbox-ref sb (memory-order acquire))))
              (if (fx= s1 s2)
                val
                (if (fx< tries 64) (lp (fx+ tries 1)) -1)))))))))

(def (esa-lane-witness-fast (st : esa-store) (lane : :fixnum))
  (if (or (fx< lane 0) (fx>= lane (esa-store-lane-cap st)))
    (values #f #f)
    (let ((sb   (esa-store-seq-box st))
          (supp (esa-store-support-u64 st))
          (defv (esa-store-defeater-u64 st)))
      (let lp ((tries 0))
        (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
          (if (fx= (fxand s1 1) 1)
            (if (fx< tries 64) (lp (fx+ tries 1)) (values #f #f))
            (let* ((sup? (%esa-bit-get-unlocked supp lane))
                   (def? (%esa-bit-get-unlocked defv lane))
                   (_acq (atomic-fence (memory-order acquire)))
                   (s2   (atomic-fxbox-ref sb (memory-order acquire))))
              (if (fx= s1 s2)
                (values sup? def?)
                (if (fx< tries 64) (lp (fx+ tries 1)) (values #f #f))))))))))

(def (esa-read-affine-slot-fast (st : esa-store) (slot : :fixnum))
  (if (or (fx< slot 0) (fx>= slot (esa-store-op-cap st)))
    (values #f 0 0 0)
    (let ((sb    (esa-store-seq-box st))
          (sc-m  (esa-store-op-scale-m st))
          (sh-d  (esa-store-op-shift-d st))
          (op-ep (esa-store-op-epoch st))
          (op-ok (esa-store-op-valid st)))
      (let lp ((tries 0))
        (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
          (if (fx= (fxand s1 1) 1)
            (if (fx< tries 64) (lp (fx+ tries 1)) (values #f 0 0 0))
            (let* ((ok?  (fx= (u8vector-ref op-ok slot) 1))
                   (m    (s64vector-ref sc-m slot))
                   (d    (s64vector-ref sh-d slot))
                   (ep   (s64vector-ref op-ep slot))
                   (_acq (atomic-fence (memory-order acquire)))
                   (s2   (atomic-fxbox-ref sb (memory-order acquire))))
              (if (fx= s1 s2)
                (values ok? m d ep)
                (if (fx< tries 64) (lp (fx+ tries 1)) (values #f 0 0 0))))))))))

;; ============================================================================
;; 5. Stateful Operations: Superposition, PosBool JTMS Repair, Affine & Bridge
;; ============================================================================

;; Monotonic two-bit superposition transition + optional PosBool JTMS witness
;; + optional non-negative drift update.
;; Returns `(values ok? verdict new-state repaired? repair-epoch)`.
(def (esa-superpose-lane! (st : esa-store)
                          (lane : :fixnum)
                          (target-state : :fixnum)
                          (support? : :boolean := #t)
                          (defeater? : :boolean := #f)
                          (delta-bp : :fixnum := 0))
  (cond
    ((esa-closed? st)
     (atomic-fxbox-fetch-add! (esa-store-monotonic-blocks-b st) 1)
     (values #f 'reject-closed -1 #f (esa-repair-epoch st)))
    ((or (fx< lane 0) (fx>= lane (esa-store-lane-cap st)))
     (atomic-fxbox-fetch-add! (esa-store-monotonic-blocks-b st) 1)
     (values #f 'reject-lane-out-of-range -1 #f (esa-repair-epoch st)))
    ((fx< delta-bp 0)
     (atomic-fxbox-fetch-add! (esa-store-monotonic-blocks-b st) 1)
     (values #f 'reject-negative-drift -1 #f (esa-repair-epoch st)))
    (else
     (%with-esa-lock (esa-store-write-lock st)
       (if (esa-closed? st)
         (begin
           (atomic-fxbox-fetch-add! (esa-store-monotonic-blocks-b st) 1)
           (values #f 'reject-closed -1 #f (esa-repair-epoch st)))
         (let* ((lanes (esa-store-lanes-u64 st))
                (cur   (%esa-lane-get-unlocked lanes lane)))
           (if (not (esa-superposition-admissible? cur target-state))
             (begin
               (atomic-fxbox-fetch-add! (esa-store-monotonic-blocks-b st) 1)
               (values #f 'reject-monotonic-violation cur #f (esa-repair-epoch st)))
             (let ((sb (esa-store-seq-box st)))
               (atomic-fxbox-fetch-add! sb 1 (memory-order acquire-release))
               (unwind-protect
                 (begin
                   (unless (fx= cur target-state)
                     (%esa-lane-set-unlocked! lanes lane target-state)
                     (when (fx= cur +ESA-STATE-CONDITIONAL+)
                       (atomic-fxbox-fetch-add! (esa-store-active-lanes-b st) -1))
                     (cond
                       ((fx= target-state +ESA-STATE-CONDITIONAL+)
                        (atomic-fxbox-fetch-add! (esa-store-active-lanes-b st) 1))
                       ((fx= target-state +ESA-STATE-REFUTED+)
                        (atomic-fxbox-fetch-add! (esa-store-refuted-lanes-b st) 1))
                       ((fx= target-state +ESA-STATE-PROVED+)
                        (atomic-fxbox-fetch-add! (esa-store-proved-lanes-b st) 1))))
                   (%esa-bit-set-unlocked! (esa-store-support-u64 st) lane support?)
                   (%esa-bit-set-unlocked! (esa-store-defeater-u64 st) lane
                                           (or defeater? (fx= target-state +ESA-STATE-REFUTED+)))
                   (let-values (((repaired? _nd new-ep)
                                 (if (fx> delta-bp 0)
                                   (%esa-apply-drift-unlocked! st delta-bp)
                                   (values #f (esa-drift-acc-bp st) (esa-repair-epoch st)))))
                     (%esa-sync-audit-unlocked! st)
                     (values #t
                             (if repaired? 'admit-superposition-with-repair 'admit-superposition)
                             target-state
                             repaired?
                             new-ep)))
                 (atomic-fxbox-fetch-add! sb 1 (memory-order release)))))))))))

;; Pure PosBool JTMS bounded epsilon-drift step with automatic demand repair.
;; Returns `(values ok? verdict repaired? drift-bp repair-epoch)`.
(def (esa-step-drift-and-repair! (st : esa-store) (delta-bp : :fixnum))
  (cond
    ((esa-closed? st)
     (values #f 'reject-closed #f (esa-drift-acc-bp st) (esa-repair-epoch st)))
    ((fx< delta-bp 0)
     (values #f 'reject-negative-drift #f (esa-drift-acc-bp st) (esa-repair-epoch st)))
    (else
     (%with-esa-lock (esa-store-write-lock st)
       (if (esa-closed? st)
         (values #f 'reject-closed #f (esa-drift-acc-bp st) (esa-repair-epoch st))
         (let ((sb (esa-store-seq-box st)))
           (atomic-fxbox-fetch-add! sb 1 (memory-order acquire-release))
           (unwind-protect
             (let-values (((repaired? new-drift new-ep) (%esa-apply-drift-unlocked! st delta-bp)))
               (%esa-sync-audit-unlocked! st)
               (values #t
                       (if repaired? 'demand-repair-triggered 'drift-within-tau)
                       repaired?
                       new-drift
                       new-ep))
             (atomic-fxbox-fetch-add! sb 1 (memory-order release)))))))))

;; Explicit epoch-fenced surgical rewind clearing superposition lanes and drift.
;; Returns `(values ok? new-repair-epoch)`.
(def (esa-rewind-epoch! (st : esa-store))
  (if (esa-closed? st)
    (values #f (esa-repair-epoch st))
    (%with-esa-lock (esa-store-write-lock st)
      (if (esa-closed? st)
        (values #f (esa-repair-epoch st))
        (let ((sb     (esa-store-seq-box st))
              (lanes  (esa-store-lanes-u64 st))
              (supp   (esa-store-support-u64 st))
              (defv   (esa-store-defeater-u64 st))
              (lwords (esa-store-lane-words st))
              (wwords (esa-store-witness-words st)))
          (atomic-fxbox-fetch-add! sb 1 (memory-order acquire-release))
          (unwind-protect
            (begin
              (let lp ((i 0))
                (when (fx< i lwords)
                  (u64vector-set! lanes i 0)
                  (lp (fx+ i 1))))
              (let lp ((i 0))
                (when (fx< i wwords)
                  (u64vector-set! supp i 0)
                  (u64vector-set! defv i 0)
                  (lp (fx+ i 1))))
              (atomic-fxbox-set! (esa-store-drift-acc-bp-b st) 0)
              (atomic-fxbox-set! (esa-store-active-lanes-b st) 0)
              (atomic-fxbox-set! (esa-store-refuted-lanes-b st) 0)
              (atomic-fxbox-set! (esa-store-proved-lanes-b st) 0)
              (let ((new-ep (fx+ (atomic-fxbox-fetch-add! (esa-store-repair-epoch-b st) 1) 1)))
                (%esa-sync-audit-unlocked! st)
                (values #t new-ep)))
            (atomic-fxbox-fetch-add! sb 1 (memory-order release))))))))

;; Register a right-affine GDN state transfer operator at the current repair epoch.
;; Returns `(values ok? verdict epoch)`.
(def (esa-register-affine-op! (st : esa-store)
                              (slot : :fixnum)
                              (scale-m : :integer)
                              (shift-d : :integer))
  (cond
    ((esa-closed? st)
     (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
     (values #f 'reject-closed (esa-repair-epoch st)))
    ((or (fx< slot 0) (fx>= slot (esa-store-op-cap st)))
     (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
     (values #f 'reject-slot-out-of-range (esa-repair-epoch st)))
    ((not (and (%esa-s64-in-range? scale-m) (%esa-s64-in-range? shift-d)))
     (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
     (values #f 'reject-operand-overflow (esa-repair-epoch st)))
    (else
     (%with-esa-lock (esa-store-write-lock st)
       (if (esa-closed? st)
         (begin
           (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
           (values #f 'reject-closed (esa-repair-epoch st)))
         (let ((sb (esa-store-seq-box st))
               (ep (esa-repair-epoch st)))
           (atomic-fxbox-fetch-add! sb 1 (memory-order acquire-release))
           (unwind-protect
             (begin
               (s64vector-set! (esa-store-op-scale-m st) slot scale-m)
               (s64vector-set! (esa-store-op-shift-d st) slot shift-d)
               (s64vector-set! (esa-store-op-epoch st) slot ep)
               (u8vector-set!  (esa-store-op-valid st) slot 1)
               (%esa-sync-audit-unlocked! st)
               (values #t 'affine-op-registered ep))
             (atomic-fxbox-fetch-add! sb 1 (memory-order release)))))))))

;; Epoch-fenced associative right-affine composition: `dst := slot-a |> slot-b`.
;; Rejects stale pre-repair operands and out-of-range slots fail-closed.
;; Returns `(values ok? verdict composed-m composed-d)`.
(def (esa-compose-affine-slots! (st : esa-store)
                                (slot-a : :fixnum)
                                (slot-b : :fixnum)
                                (dst-slot : :fixnum))
  (cond
    ((esa-closed? st)
     (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
     (values #f 'reject-closed 0 0))
    ((or (fx< slot-a 0) (fx>= slot-a (esa-store-op-cap st))
         (fx< slot-b 0) (fx>= slot-b (esa-store-op-cap st))
         (fx< dst-slot 0) (fx>= dst-slot (esa-store-op-cap st)))
     (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
     (values #f 'reject-slot-out-of-range 0 0))
    (else
     (%with-esa-lock (esa-store-write-lock st)
       (if (esa-closed? st)
         (begin
           (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
           (values #f 'reject-closed 0 0))
         (let* ((ep    (esa-repair-epoch st))
                (op-ok (esa-store-op-valid st))
                (op-ep (esa-store-op-epoch st))
                (sc-m  (esa-store-op-scale-m st))
                (sh-d  (esa-store-op-shift-d st)))
           (if (or (fx= (u8vector-ref op-ok slot-a) 0)
                   (fx= (u8vector-ref op-ok slot-b) 0)
                   (not (= (s64vector-ref op-ep slot-a) ep))
                   (not (= (s64vector-ref op-ep slot-b) ep)))
             (begin
               (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
               (values #f 'reject-stale-affine-epoch 0 0))
             (let-values (((mc dc)
                           (esa-compose-right-affine
                             (s64vector-ref sc-m slot-a)
                             (s64vector-ref sh-d slot-a)
                             (s64vector-ref sc-m slot-b)
                             (s64vector-ref sh-d slot-b))))
               (if (not (and (%esa-s64-in-range? mc) (%esa-s64-in-range? dc)))
                 (begin
                   (atomic-fxbox-fetch-add! (esa-store-stale-op-blocks-b st) 1)
                   (values #f 'reject-composed-overflow 0 0))
                 (let ((sb (esa-store-seq-box st)))
                   (atomic-fxbox-fetch-add! sb 1 (memory-order acquire-release))
                   (unwind-protect
                     (begin
                       (s64vector-set! sc-m dst-slot mc)
                       (s64vector-set! sh-d dst-slot dc)
                       (s64vector-set! op-ep dst-slot ep)
                       (u8vector-set!  op-ok dst-slot 1)
                       (atomic-fxbox-fetch-add! (esa-store-affine-comps-b st) 1)
                       (%esa-sync-audit-unlocked! st)
                       (values #t 'affine-composed mc dc))
                     (atomic-fxbox-fetch-add! sb 1 (memory-order release)))))))))))))

;; Strict sub-eight-percent AST Def-Use selective bridge refresh verifier.
;; Returns `(values ok? verdict avoided-tokens avoided-dram-bytes)`.
(def (esa-certify-def-use-bridge! (st : esa-store)
                                  (total-tokens : :fixnum)
                                  (bridge-tokens : :fixnum)
                                  (bytes-per-token : :fixnum := -1))
  (let ((bpt (if (fx> bytes-per-token 0) bytes-per-token (esa-store-bytes-per-token st))))
    (cond
      ((esa-closed? st)
       (atomic-fxbox-fetch-add! (esa-store-bridge-blocks-b st) 1)
       (values #f 'reject-closed 0 0))
      ((not (esa-def-use-bridge-admissible? total-tokens bridge-tokens))
       (atomic-fxbox-fetch-add! (esa-store-bridge-blocks-b st) 1)
       (values #f 'reject-bridge-budget-exceeded 0 0))
      (else
       (let* ((avoided-toks (fx- total-tokens bridge-tokens))
              (avoided-bytes (fx* avoided-toks bpt)))
         (atomic-fxbox-fetch-add! (esa-store-bridge-hits-b st) 1)
         (atomic-fxbox-fetch-add! (esa-store-avoided-tokens-b st) avoided-toks)
         (atomic-fxbox-fetch-add! (esa-store-avoided-dram-bytes-b st) avoided-bytes)
         (values #t 'admit-def-use-bridge avoided-toks avoided-bytes))))))

;; ============================================================================
;; 6. Wait-Free Atomic Telemetry Accessors & Snapshot
;; ============================================================================

(defrules %def-esa-counter ()
  ((_ fn field)
   (def (fn (st : esa-store)) => :fixnum
     (atomic-fxbox-ref (field st) (memory-order acquire)))))

(%def-esa-counter esa-active-lanes-fast        esa-store-active-lanes-b)
(%def-esa-counter esa-refuted-lanes-fast       esa-store-refuted-lanes-b)
(%def-esa-counter esa-proved-lanes-fast        esa-store-proved-lanes-b)
(%def-esa-counter esa-monotonic-blocks-fast    esa-store-monotonic-blocks-b)
(%def-esa-counter esa-repairs-triggered-fast   esa-store-repairs-triggered-b)
(%def-esa-counter esa-affine-compositions-fast esa-store-affine-comps-b)
(%def-esa-counter esa-stale-op-blocks-fast     esa-store-stale-op-blocks-b)
(%def-esa-counter esa-bridge-hits-fast         esa-store-bridge-hits-b)
(%def-esa-counter esa-bridge-blocks-fast       esa-store-bridge-blocks-b)
(%def-esa-counter esa-avoided-tokens-fast      esa-store-avoided-tokens-b)
(%def-esa-counter esa-avoided-dram-bytes-fast  esa-store-avoided-dram-bytes-b)

(def (esa-telemetry (st : esa-store)) => :list
  (list
    (cons 'closed?              (esa-closed? st))
    (cons 'safe?                (esa-safe? st))
    (cons 'lane-cap             (esa-store-lane-cap st))
    (cons 'op-cap               (esa-store-op-cap st))
    (cons 'tau-safe-bp          (esa-store-tau-safe-bp st))
    (cons 'repair-epoch         (esa-repair-epoch st))
    (cons 'drift-acc-bp         (esa-drift-acc-bp st))
    (cons 'active-lanes         (esa-active-lanes-fast st))
    (cons 'refuted-lanes        (esa-refuted-lanes-fast st))
    (cons 'proved-lanes         (esa-proved-lanes-fast st))
    (cons 'monotonic-blocks     (esa-monotonic-blocks-fast st))
    (cons 'repairs-triggered    (esa-repairs-triggered-fast st))
    (cons 'affine-compositions  (esa-affine-compositions-fast st))
    (cons 'stale-op-blocks      (esa-stale-op-blocks-fast st))
    (cons 'bridge-hits          (esa-bridge-hits-fast st))
    (cons 'bridge-blocks        (esa-bridge-blocks-fast st))
    (cons 'avoided-tokens       (esa-avoided-tokens-fast st))
    (cons 'avoided-dram-bytes   (esa-avoided-dram-bytes-fast st))
    (cons 'seqlock-version      (esa-seqlock-version st))))

(def (esa-telemetry-hash (st : esa-store))
  (let ((h (make-hash-table)))
    (for-each (lambda (kv) (hash-put! h (symbol->string (car kv)) (cdr kv)))
              (esa-telemetry st))
    h))

;; ============================================================================
;; 7. Composable SRFI-226 Stage, Telemetry Collector & Sealed CLOS-MOP Engine
;; ============================================================================

(defstruct esa-algebra-stage (name store sink admit-slot reject-slot) final: #t)

(def (make-esa-stage (st : esa-store) (sink #f) (admit-slot 0) (reject-slot 1))
  (make-esa-algebra-stage 'epistemic-state-algebra st sink admit-slot reject-slot))

(def (%esa-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod {stage-name esa-algebra-stage} (lambda (self) (esa-algebra-stage-name self)))
(defmethod {stage-run esa-algebra-stage}
  (lambda (self ctx)
    (let* ((st    (esa-algebra-stage-store self))
           (sink  (esa-algebra-stage-sink self))
           (total (%esa-ctx-get ctx 'total-tokens 1000))
           (br    (%esa-ctx-get ctx 'bridge-tokens 60)))
      (let-values (((ok? verdict avoided-t avoided-b)
                    (esa-certify-def-use-bridge! st total br)))
        (when sink
          (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
            (TelemetrySinkIface-record-slot!
              ts (if ok? (esa-algebra-stage-admit-slot self)
                         (esa-algebra-stage-reject-slot self)) 1)))
        `((ok? . ,ok?)
          (verdict . ,verdict)
          (avoided-tokens . ,avoided-t)
          (avoided-dram-bytes . ,avoided-b)
          (repair-epoch . ,(esa-repair-epoch st))
          (drift-acc-bp . ,(esa-drift-acc-bp st)) . ,ctx)))))

(def EsaTelemetryCollector.
  (.mix (.o collector-id: 'epistemic-state-algebra store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype EsaTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (esa-store? st)
      (let ((ac (esa-affine-compositions-fast st))
            (bh (esa-bridge-hits-fast st))
            (at (esa-avoided-tokens-fast st))
            (rp (esa-repairs-triggered-fast st))
            (mb (esa-monotonic-blocks-fast st)))
        (list (make-metric-entry 'esa.affine-compositions ac ac ac ac)
              (make-metric-entry 'esa.bridge-hits bh bh bh bh)
              (make-metric-entry 'esa.avoided-tokens at at at at)
              (make-metric-entry 'esa.repairs-triggered rp rp rp rp)
              (make-metric-entry 'esa.monotonic-blocks mb mb mb mb)))
      '())))

(def (make-esa-telemetry-collector (in-store : esa-store))
  (.o (:: @ EsaTelemetryCollector.) store: in-store))

(define-type EsaStoreType (.mix Type. (.o identity: 'std/esa-store .element?: esa-store?)))
(define-type EsaAlistType (.mix Type. (.o identity: 'std/esa-alist .element?: list?)))

(define-type EpistemicStateAlgebraContract
  (.cc (.mix (Record feature-name: [(Exactly 'epistemic-state-algebra)]
                     implementation-name: [Symbol]
                     complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)]
                     zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [EsaAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     default-lane-cap: [Integer]
                     default-op-cap: [Integer]
                     default-tau-safe-bp: [Integer]
                     create: [(.cc Function. inputs: []
                                   optional: [Integer Integer Integer Integer]
                                   outputs: [EsaStoreType])]
                     superposition-admissible?: [(.cc Function. inputs: [Integer Integer] outputs: [Bool])]
                     apply-right-affine: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Integer])]
                     def-use-bridge-admissible?: [(.cc Function. inputs: [Integer Integer] outputs: [Bool])]
                     safe?: [(.cc Function. inputs: [EsaStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [EsaStoreType] outputs: [EsaAlistType])])
             EngineProtocolContract)
       identity: 'std/epistemic-state-algebra-engine sealed: #t))

(def EpistemicStateAlgebraEngine.
  (.mix
    (.o feature-name: 'epistemic-state-algebra
        implementation-name: 'still-slab-superposition-jtms-and-right-affine-algebra
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        default-lane-cap: +ESA-DEFAULT-LANE-CAP+
        default-op-cap: +ESA-DEFAULT-OP-CAP+
        default-tau-safe-bp: +ESA-DEFAULT-TAU-SAFE-BP+
        create: esa-store-create
        superposition-admissible?: esa-superposition-admissible?
        apply-right-affine: esa-apply-right-affine
        def-use-bridge-admissible?: esa-def-use-bridge-admissible?
        safe?: esa-safe?
        telemetry: esa-telemetry)
    AlgorithmEngineBase.))

(def (derive-esa-engine overlay)
  (let ((derived (.mix overlay EpistemicStateAlgebraEngine.)))
    (unless (element? EpistemicStateAlgebraContract derived)
      (error "derived epistemic-state-algebra engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicStateAlgebraEngine.)) ctx)
  (qualifier contract-and)
  (let ((st (%esa-ctx-get ctx 'esa-store #f)))
    (if (esa-store? st)
      (esa-safe? st)
      (esa-def-use-bridge-admissible?
        (%esa-ctx-get ctx 'total-tokens 1000)
        (%esa-ctx-get ctx 'bridge-tokens 60)))))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicStateAlgebraEngine.)))
  (qualifier policy-append)
  '(two-bit-conditional-superposition-still-bitset
    posbool-jtms-bounded-epsilon-drift-demand-repair
    associative-right-affine-gdn-transfer-monoid
    sub-eight-percent-ast-def-use-selective-bridge-gate))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicStateAlgebraEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  '((strategy . two-bit-superposition-and-right-affine-composition)
    (tau-safe-bp . 500)
    (bridge-budget-pct-strict-lt . 8)
    (zero-ulp-exact . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicStateAlgebraEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . sub-eight-percent-def-use-bridge-with-epoch-fenced-affine)
    (tau-safe-bp . 500)
    (bridge-budget-pct-strict-lt . 8)
    (zero-alloc-seqlock-read . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicStateAlgebraEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . recurrent-barrier-right-affine-operator-composition)
    (tau-safe-bp . 500)
    (bridge-budget-pct-strict-lt . 8)
    (epoch-fenced-rewind . #t)))
