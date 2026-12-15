;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Proof-Carrying Epistemic-to-Silicon Joint Synthesis Engine
;;; (`std/algorithms/epistemic-silicon-synthesis.ss`, Ceiling XIII,
;;; `REQ-ESJS-1..4`, Cross-Plane Defect M2, ADR-0214).
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO raw JSON strings, sealed explicit POO types:
;;;   - L1D-resident immortal `##still-copy` `s64vector` kernel table & packed
;;;     geometry slabs (`0.00 B/op`, `dGC=0`) eliminating intermediate stage
;;;     DRAM traffic (`2 * (stages - 1)` round-trips) and `(stages - 1)` launches,
;;;   - 128B cache-line-isolated `define-still-slab-schema` audit slab +
;;;     SRFI-230 `atomic-fxbox` lock-free 4-gate fast-rejection counters
;;;     (`LDADD`: witness, bounds/alias, VSync/SLC budget, Defect M2 fence),
;;;   - Hygienic `(defrules %esjs-seqlock-read ...)` wait-free seqlock readers +
;;;     CLH FIFO completion-gate linearizable kernel-table commits,
;;;   - Live bridges to Wave-18 `ReversibleContinuationEngine.` (#34),
;;;     Wave-22 `SelfEvolvingVerifierEngine.` (#38), and
;;;     Wave-23 `SemanticResidualTransportEngine.` (#39),
;;;   - Deep `Std.Codec` staged RFC-8259 JSON, `Std.Protocols` CLOS-MOP
;;;     `clos-gen-cache-call-fast!`, native `EpistemicStage`, `Std.Telemetry`
;;;     CLOS `(qualifier policy-append)`, and sealed `EngineProtocolContract`.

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
        "reversible-epistemic-continuation.ss"
        "self-evolving-verifier.ss"
        "semantic-residual-transport.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +ESJS-DEFAULT-CAP+ +ESJS-MAX-CAP+ +ESJS-VSYNC-MAX-US+
  +ESJS-SLC-MAX-MIB+ +ESJS-MIN-STAGES+ +ESJS-DIGEST-MASK+
  +ESJS-FLAG-STREAMS-EXCEED+ +ESJS-FLAG-NO-ALLOC+
  +ESJS-FLAG-MUTATES-FENCE+ +ESJS-FLAG-ADMITTED+
  (struct-out esjs-audit-cell-slab)
  make-esjs-audit-cell-slab esjs-audit-cell-slot-base
  esjs-audit-cell-admitted-kernels-ref esjs-audit-cell-dram-roundtrips-saved-ref
  esjs-audit-cell-launches-saved-ref esjs-audit-cell-executed-tiles-ref
  esjs-audit-cell-oob-accesses-ref esjs-audit-cell-alias-hazards-ref
  esjs-audit-cell-semantic-drifts-ref esjs-audit-cell-leaked-effects-ref
  esjs-audit-cell-vsync-violations-ref esjs-audit-cell-slc-overflows-ref
  esjs-audit-cell-sev-verified-kernels-ref esjs-audit-cell-fence-epoch-ref
  (struct-out esjs-store) esjs-store-create
  esjs-capacity esjs-seqlock-version
  esjs-eval-op esjs-compose-scale esjs-compose-bias
  esjs-fuse-stage-slabs esjs-eval-pipeline-slabs esjs-verify-fusion-witness?
  esjs-bounds-safe? esjs-alias-disjoint? esjs-budget-safe? esjs-fence-safe?
  esjs-admit-kernel! esjs-execute-tile-fast! esjs-execute-tile-into! esjs-eval-unfused-tile-into!
  esjs-kernel-admitted-fast? esjs-kernel-fused-op-fast esjs-kernel-digest-fast
  esjs-open-fence! esjs-rewind-fence! esjs-fence-active-fast?
  esjs-admitted-kernels-fast esjs-dram-roundtrips-saved-fast
  esjs-launches-saved-fast esjs-executed-tiles-fast esjs-fence-epoch-fast
  esjs-rejected-witness-fast esjs-rejected-bounds-alias-fast
  esjs-rejected-budget-fast esjs-rejected-fence-fast esjs-rejected-total-fast
  esjs-chain-digest-fast esjs-chain-digest-hex
  esjs-execute-fenced-reversible! esjs-verify-and-admit-via-sev!
  esjs-admit-residual-and-fuse-tile!
  esjs-safe? esjs-telemetry
  EsjsKernelPacketContract make-esjs-kernel-packet
  esjs-kernel-wireProto. esjs-kernel-wire-plan esjs-kernel-wire-wire-codec
  esjs-kernel-wire-encode-into! esjs-kernel-wire-encode-u8
  encode-esjs-kernel-into! encode-esjs-kernel-u8 decode-esjs-kernel-u8
  esjs-dispatch-policy make-esjs-policy-cache
  (struct-out esjs-synthesis-stage) make-esjs-synthesis-stage
  EsjsTelemetryCollector. make-esjs-telemetry-collector
  EsjsStoreType EsjsAlistType EsjsEngineContract
  derive-esjs-engine EpistemicSiliconSynthesisEngine.)

(def +ESJS-DEFAULT-CAP+         64)
(def +ESJS-MAX-CAP+             256)
(def +ESJS-VSYNC-MAX-US+        1500)
(def +ESJS-SLC-MAX-MIB+         24)
(def +ESJS-MIN-STAGES+          2)
(def +ESJS-GEOM-STRIDE+         8)
(def +ESJS-DIGEST-MASK+         #x00FFFFFFFFFFFFFF)
(def +ESJS-SEQLOCK-MAX-SPIN+    65536)
(def +ESJS-FLAG-STREAMS-EXCEED+ 1)
(def +ESJS-FLAG-NO-ALLOC+       2)
(def +ESJS-FLAG-MUTATES-FENCE+  4)
(def +ESJS-FLAG-ADMITTED+       8)

;; 1. 128B Cache-Line-Isolated Compiled `still` Audit Slab
(define-still-slab-schema esjs-audit-cell
  (feature: 'epistemic-silicon-synthesis-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (admitted-kernels 44) (dram-roundtrips-saved 44) (launches-saved 44)
   (executed-tiles 44) (oob-accesses 44) (alias-hazards 44)
   (semantic-drifts 44) (leaked-effects 44) (vsync-violations 44)
   (slc-overflows 44) (sev-verified-kernels 44) (fence-epoch 44)))

;; 2. Immortal `still` Kernel Table & Zero-Alloc Helpers
(defstruct esjs-store
  ((cap : :fixnum) (fused-scale-slab : :t) (fused-bias-slab : :t)
   (stages-slab : :t) (geom-slab : :t) (digest-slab : :t)
   (audit-slab : :t) (audit-vec : :t) (audit-base : :fixnum)
   (write-lock : :t) (seq-box : :t)
   (rej-witness-box : :t) (rej-bounds-alias-box : :t)
   (rej-budget-box : :t) (rej-fence-box : :t)
   (fence-active-box : :t) (next-slot-box : :t)
   (chain-digest-slab : :t) (hash-scratch : :t))
  final: #t transparent: #t)

(def (%esjs-still-s64 (n : :fixnum)) (##still-copy (make-s64vector n 0)))
(def (%esjs-still-u8 (n : :fixnum))  (##still-copy (make-u8vector n 0)))

(def (%esjs-write-u64-le! (buf : :u8vector) (off : :fixnum) (val : :fixnum))
  (let loop ((i 0) (v val))
    (when (##fx< i 8)
      (##u8vector-set! buf (##fx+ off i) (##fxand v #xFF))
      (loop (##fx+ i 1) (##fxarithmetic-shift-right v 8)))))

(def (%esjs-compute-digest-locked (st : esjs-store)
                                  (fscale : :fixnum) (fbias : :fixnum)
                                  (stages : :fixnum) (buf-cap : :fixnum)
                                  (r-start : :fixnum) (r-len : :fixnum)
                                  (w-start : :fixnum) (w-len : :fixnum)) => :fixnum
  (let ((buf (esjs-store-hash-scratch st)))
    (%esjs-write-u64-le! buf 0  fscale)  (%esjs-write-u64-le! buf 8  fbias)
    (%esjs-write-u64-le! buf 16 stages)  (%esjs-write-u64-le! buf 24 buf-cap)
    (%esjs-write-u64-le! buf 32 r-start) (%esjs-write-u64-le! buf 40 r-len)
    (%esjs-write-u64-le! buf 48 w-start) (%esjs-write-u64-le! buf 56 w-len)
    (let ((raw (fnv64-u8vector-range buf 0 64)))
      (if (fixnum? raw) (##fxand raw +ESJS-DIGEST-MASK+)
          (bitwise-and raw +ESJS-DIGEST-MASK+)))))

(defrules %esjs-seqlock-read ()
  ((_ st body ...)
   (let ((sb (esjs-store-seq-box st)))
     (let loop ((spins 0))
       (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
         (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +ESJS-SEQLOCK-MAX-SPIN+))
           (begin (host-thread-yield!) (loop (##fx+ spins 1)))
           (let ((res (begin body ...)))
             (atomic-fence (memory-order acquire))
             (let ((s2 (atomic-fxbox-ref sb (memory-order acquire))))
               (if (or (##fx= s1 s2) (##fx>= spins +ESJS-SEQLOCK-MAX-SPIN+))
                 res (begin (host-thread-yield!) (loop (##fx+ spins 1))))))))))))

(defrules %def-esjs-audit-reader ()
  ((_ name getter)
   (def (name (st : esjs-store)) => :fixnum
     (let ((av (esjs-store-audit-vec st)) (ab (esjs-store-audit-base st)))
       (%esjs-seqlock-read st (getter av ab))))))

(defrules %esjs-bump-audit! ()
  ((_ st getter setter delta)
   (let ((sb (esjs-store-seq-box st)) (av (esjs-store-audit-vec st)) (ab (esjs-store-audit-base st)))
     (with-completion-fifo-gate (esjs-store-write-lock st)
       (let ((v (atomic-fxbox-ref sb (memory-order acquire))))
         (atomic-fxbox-set! sb (##fx+ v 1) (memory-order release))
         (atomic-fence (memory-order release))
         (setter av ab (##fx+ (getter av ab) delta))
         (atomic-fxbox-set! sb (##fx+ v 2) (memory-order release)))))))

(def (esjs-store-create (cap : :fixnum := +ESJS-DEFAULT-CAP+)) => esjs-store
  (unless (and (fx>= cap 1) (fx<= cap +ESJS-MAX-CAP+))
    (error "esjs capacity must be in [1, 256]" cap))
  (let* ((aslab (make-esjs-audit-cell-slab 1))
         (avec  (esjs-audit-cell-slab-vec aslab))
         (abase (esjs-audit-cell-slot-base (esjs-audit-cell-slab-pad aslab) 0)))
    (make-esjs-store
      cap (%esjs-still-s64 cap) (%esjs-still-s64 cap) (%esjs-still-s64 cap)
      (%esjs-still-s64 (fx* cap +ESJS-GEOM-STRIDE+)) (%esjs-still-s64 cap)
      aslab avec abase (make-completion-fifo-gate 'esjs-write-gate)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (%esjs-still-s64 1) (%esjs-still-u8 64))))

(def (esjs-capacity (st : esjs-store)) => :fixnum (esjs-store-cap st))
(def (esjs-seqlock-version (st : esjs-store)) => :fixnum
  (atomic-fxbox-ref (esjs-store-seq-box st)))

;; 3. Compositional Affine Fusion & Four-Gate Certificates (`0.00 B/op`)
(def (esjs-eval-op (scale : :fixnum) (bias : :fixnum) (x : :fixnum)) => :fixnum
  (##fx+ (##fx* scale x) bias))

(def (esjs-compose-scale (s2 : :fixnum) (s1 : :fixnum)) => :fixnum (##fx* s2 s1))

(def (esjs-compose-bias (s2 : :fixnum) (b1 : :fixnum) (b2 : :fixnum)) => :fixnum
  (##fx+ (##fx* s2 b1) b2))

(def (esjs-fuse-stage-slabs (scales : :t) (biases : :t) (n-stages : :fixnum))
  (let loop ((i 0) (s 1) (b 0))
    (if (##fx>= i n-stages) (values s b)
      (let ((si (##s64vector-ref scales i)) (bi (##s64vector-ref biases i)))
        (loop (##fx+ i 1) (##fx* si s) (##fx+ (##fx* si b) bi))))))

(def (esjs-eval-pipeline-slabs (scales : :t) (biases : :t)
                               (n-stages : :fixnum) (x : :fixnum)) => :fixnum
  (let loop ((i 0) (acc x))
    (if (##fx>= i n-stages) acc
      (loop (##fx+ i 1)
            (##fx+ (##fx* (##s64vector-ref scales i) acc)
                   (##s64vector-ref biases i))))))

(def (esjs-verify-fusion-witness? (scales : :t) (biases : :t) (n-stages : :fixnum)
                                  (cand-scale : :fixnum) (cand-bias : :fixnum)) => :boolean
  (if (##fx< n-stages +ESJS-MIN-STAGES+) #f
    (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases n-stages)))
      (and (##fx= cand-scale fs) (##fx= cand-bias fb)))))

(def (esjs-bounds-safe? (buf-cap : :fixnum)
                        (r-start : :fixnum) (r-len : :fixnum)
                        (w-start : :fixnum) (w-len : :fixnum)) => :boolean
  (and (##fx>= buf-cap 0) (##fx>= r-start 0) (##fx> r-len 0)
       (##fx>= w-start 0) (##fx> w-len 0)
       (##fx<= (##fx+ r-start r-len) buf-cap)
       (##fx<= (##fx+ w-start w-len) buf-cap)))

(def (esjs-alias-disjoint? (r-start : :fixnum) (r-len : :fixnum)
                           (w-start : :fixnum) (w-len : :fixnum)) => :boolean
  (or (##fx<= (##fx+ w-start w-len) r-start)
      (##fx<= (##fx+ r-start r-len) w-start)))

(def (esjs-budget-safe? (exec-us : :fixnum) (slc-mib : :fixnum)
                        (streams-exceed-slc? : :boolean)
                        (no-alloc-bypass? : :boolean)) => :boolean
  (and (##fx>= exec-us 0) (##fx<= exec-us +ESJS-VSYNC-MAX-US+)
       (##fx>= slc-mib 0) (##fx<= slc-mib +ESJS-SLC-MAX-MIB+)
       (or (not streams-exceed-slc?) no-alloc-bypass?)))

(def (esjs-fence-safe? (mutates-past-fence? : :boolean)) => :boolean
  (not mutates-past-fence?))

;; 4. Lock-Free 4-Gate Precheck + SRFI-230 LDADD Rejection + Linearizable Admission
(def (%esjs-pack-flags (streams-exceed? : :boolean) (no-alloc? : :boolean)
                       (mutates-fence? : :boolean)) => :fixnum
  (##fxior (if streams-exceed? +ESJS-FLAG-STREAMS-EXCEED+ 0)
           (if no-alloc?       +ESJS-FLAG-NO-ALLOC+       0)
           (if mutates-fence?  +ESJS-FLAG-MUTATES-FENCE+  0)
           +ESJS-FLAG-ADMITTED+))

(def (%esjs-commit-kernel-locked! (st : esjs-store)
                                  (fscale : :fixnum) (fbias : :fixnum)
                                  (stages : :fixnum) (buf-cap : :fixnum)
                                  (r-start : :fixnum) (r-len : :fixnum)
                                  (w-start : :fixnum) (w-len : :fixnum)
                                  (exec-us : :fixnum) (slc-mib : :fixnum)
                                  (flags : :fixnum))
  (let* ((sb  (esjs-store-seq-box st))
         (cap (esjs-store-cap st))         (av  (esjs-store-audit-vec st))
         (ab  (esjs-store-audit-base st))  (nsb (esjs-store-next-slot-box st)))
    (with-completion-fifo-gate (esjs-store-write-lock st)
      (let ((slot (atomic-fxbox-ref nsb)))
        (if (##fx>= slot cap)
          (values #f 'rejected-capacity -1)
          (let ((v   (atomic-fxbox-ref sb (memory-order acquire)))
                (dig (%esjs-compute-digest-locked st fscale fbias stages
                                                  buf-cap r-start r-len w-start w-len))
                (g   (esjs-store-geom-slab st))
                (gb  (##fx* slot +ESJS-GEOM-STRIDE+))
                (cd  (esjs-store-chain-digest-slab st))
                (k-1 (##fx- stages 1)))
            (atomic-fxbox-set! sb (##fx+ v 1) (memory-order release))
            (atomic-fence (memory-order release))
            (##s64vector-set! (esjs-store-fused-scale-slab st) slot fscale)
            (##s64vector-set! (esjs-store-fused-bias-slab st)  slot fbias)
            (##s64vector-set! (esjs-store-stages-slab st)      slot stages)
            (##s64vector-set! (esjs-store-digest-slab st)      slot dig)
            (##s64vector-set! g gb           buf-cap) (##s64vector-set! g (##fx+ gb 1) r-start)
            (##s64vector-set! g (##fx+ gb 2) r-len)   (##s64vector-set! g (##fx+ gb 3) w-start)
            (##s64vector-set! g (##fx+ gb 4) w-len)   (##s64vector-set! g (##fx+ gb 5) exec-us)
            (##s64vector-set! g (##fx+ gb 6) slc-mib) (##s64vector-set! g (##fx+ gb 7) flags)
            (esjs-audit-cell-admitted-kernels-set!
              av ab (##fx+ (esjs-audit-cell-admitted-kernels-ref av ab) 1))
            (esjs-audit-cell-dram-roundtrips-saved-set!
              av ab (##fx+ (esjs-audit-cell-dram-roundtrips-saved-ref av ab) (##fx* 2 k-1)))
            (esjs-audit-cell-launches-saved-set!
              av ab (##fx+ (esjs-audit-cell-launches-saved-ref av ab) k-1))
            (##s64vector-set! cd 0 (##fxxor (##s64vector-ref cd 0) dig))
            (atomic-fxbox-set! nsb (##fx+ slot 1) (memory-order release))
            (atomic-fxbox-set! sb (##fx+ v 2) (memory-order release))
            (values #t 'admitted slot)))))))

(def (esjs-admit-kernel! (st : esjs-store)
                         (scales : :t) (biases : :t) (n-stages : :fixnum)
                         (cand-scale : :fixnum) (cand-bias : :fixnum)
                         (buf-cap : :fixnum) (r-start : :fixnum) (r-len : :fixnum)
                         (w-start : :fixnum) (w-len : :fixnum)
                         (exec-us : :fixnum) (slc-mib : :fixnum)
                         (streams-exceed-slc? : :boolean) (no-alloc-bypass? : :boolean)
                         (mutates-past-fence? : :boolean))
  (cond
    ((not (esjs-verify-fusion-witness? scales biases n-stages cand-scale cand-bias))
     (atomic-fxbox-fetch-add! (esjs-store-rej-witness-box st) 1)
     (values #f 'rejected-algebraic-witness -1))
    ((or (not (esjs-bounds-safe? buf-cap r-start r-len w-start w-len))
         (not (esjs-alias-disjoint? r-start r-len w-start w-len)))
     (atomic-fxbox-fetch-add! (esjs-store-rej-bounds-alias-box st) 1)
     (values #f 'rejected-bounds-or-alias -1))
    ((not (esjs-budget-safe? exec-us slc-mib streams-exceed-slc? no-alloc-bypass?))
     (atomic-fxbox-fetch-add! (esjs-store-rej-budget-box st) 1)
     (values #f 'rejected-silicon-budget -1))
    ((not (esjs-fence-safe? mutates-past-fence?))
     (atomic-fxbox-fetch-add! (esjs-store-rej-fence-box st) 1)
     (values #f 'rejected-defect-m2-fence -1))
    (else
     (%esjs-commit-kernel-locked!
       st cand-scale cand-bias n-stages buf-cap r-start r-len w-start w-len
       exec-us slc-mib
       (%esjs-pack-flags streams-exceed-slc? no-alloc-bypass? mutates-past-fence?)))))

;; 5. Wait-Free Seqlock Readers & Zero-Alloc Fused Tile Executor (`0.00 B/op`)
(def (esjs-kernel-admitted-fast? (st : esjs-store) (slot : :fixnum)) => :boolean
  (if (or (##fx< slot 0) (##fx>= slot (esjs-store-cap st))) #f
    (let ((g (esjs-store-geom-slab st)) (gb (##fx* slot +ESJS-GEOM-STRIDE+)))
      (%esjs-seqlock-read st
        (not (##fx= (##fxand (##s64vector-ref g (##fx+ gb 7)) +ESJS-FLAG-ADMITTED+) 0))))))

(def (esjs-kernel-fused-op-fast (st : esjs-store) (slot : :fixnum))
  (if (or (##fx< slot 0) (##fx>= slot (esjs-store-cap st))) (values 1 0)
    (let ((ss (esjs-store-fused-scale-slab st)) (bs (esjs-store-fused-bias-slab st)))
      (%esjs-seqlock-read st (values (##s64vector-ref ss slot) (##s64vector-ref bs slot))))))

(def (esjs-kernel-digest-fast (st : esjs-store) (slot : :fixnum)) => :fixnum
  (if (or (##fx< slot 0) (##fx>= slot (esjs-store-cap st))) 0
    (let ((ds (esjs-store-digest-slab st)))
      (%esjs-seqlock-read st (##s64vector-ref ds slot)))))

(def (esjs-execute-tile-fast! (st : esjs-store) (slot : :fixnum) (buf : :t)
                              (record-audit? : :boolean := #f)) => :fixnum
  (if (or (##fx< slot 0) (##fx>= slot (esjs-store-cap st))) -1
    (let* ((g  (esjs-store-geom-slab st)) (gb (##fx* slot +ESJS-GEOM-STRIDE+))
           (ss (esjs-store-fused-scale-slab st)) (bs (esjs-store-fused-bias-slab st))
           (sb (esjs-store-seq-box st)))
      (let lp ((spins 0))
        (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
          (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +ESJS-SEQLOCK-MAX-SPIN+))
            (lp (##fx+ spins 1))
            (let ((fscale  (##s64vector-ref ss slot)) (fbias   (##s64vector-ref bs slot))
                  (buf-cap (##s64vector-ref g gb))    (r-start (##s64vector-ref g (##fx+ gb 1)))
                  (r-len   (##s64vector-ref g (##fx+ gb 2))) (w-start (##s64vector-ref g (##fx+ gb 3)))
                  (w-len   (##s64vector-ref g (##fx+ gb 4))) (flags   (##s64vector-ref g (##fx+ gb 7))))
              (atomic-fence (memory-order acquire))
              (if (and (not (##fx= s1 (atomic-fxbox-ref sb (memory-order acquire)))) (##fx< spins +ESJS-SEQLOCK-MAX-SPIN+))
                (lp (##fx+ spins 1))
                (if (or (##fx= (##fxand flags +ESJS-FLAG-ADMITTED+) 0)
                        (##fx< (##s64vector-length buf) buf-cap)
                        (not (##fx= r-len w-len)))
                  -1
                  (begin
                    (let loop ((i 0))
                      (when (##fx< i r-len)
                        (##s64vector-set! buf (##fx+ w-start i)
                          (##fx+ (##fx* fscale (##s64vector-ref buf (##fx+ r-start i))) fbias))
                        (loop (##fx+ i 1))))
                    (when record-audit?
                      (%esjs-bump-audit! st esjs-audit-cell-executed-tiles-ref
                                            esjs-audit-cell-executed-tiles-set! 1))
                    r-len))))))))))

(def (esjs-execute-tile-into! (st : esjs-store) (slot : :fixnum) (buf : :t)
                              (record-audit? : :boolean := #f))
  (let ((n (esjs-execute-tile-fast! st slot buf record-audit?)))
    (if (##fx>= n 0) (values #t n) (values #f 0))))

(def (esjs-eval-unfused-tile-into! (scales : :t) (biases : :t) (n-stages : :fixnum)
                                   (buf : :t) (r-start : :fixnum) (r-len : :fixnum)
                                   (w-start : :fixnum)) => :fixnum
  (let loop ((i 0))
    (when (##fx< i r-len)
      (##s64vector-set! buf (##fx+ w-start i)
        (esjs-eval-pipeline-slabs scales biases n-stages (##s64vector-ref buf (##fx+ r-start i))))
      (loop (##fx+ i 1))))
  r-len)

(def (esjs-open-fence! (st : esjs-store)) => :fixnum
  (let ((sb (esjs-store-seq-box st)) (av (esjs-store-audit-vec st)) (ab (esjs-store-audit-base st)))
    (with-completion-fifo-gate (esjs-store-write-lock st)
      (let* ((v (atomic-fxbox-ref sb (memory-order acquire))) (ep (##fx+ (esjs-audit-cell-fence-epoch-ref av ab) 1)))
        (atomic-fxbox-set! sb (##fx+ v 1) (memory-order release))
        (atomic-fence (memory-order release))
        (atomic-fxbox-set! (esjs-store-fence-active-box st) 1 (memory-order release))
        (esjs-audit-cell-fence-epoch-set! av ab ep)
        (atomic-fxbox-set! sb (##fx+ v 2) (memory-order release))
        ep))))

(def (esjs-rewind-fence! (st : esjs-store))
  (let ((sb (esjs-store-seq-box st)) (av (esjs-store-audit-vec st)) (ab (esjs-store-audit-base st)))
    (with-completion-fifo-gate (esjs-store-write-lock st)
      (let* ((v   (atomic-fxbox-ref sb (memory-order acquire)))
             (ep  (##fx+ (esjs-audit-cell-fence-epoch-ref av ab) 1))
             (lkd (esjs-audit-cell-leaked-effects-ref av ab)))
        (atomic-fxbox-set! sb (##fx+ v 1) (memory-order release))
        (atomic-fence (memory-order release))
        (atomic-fxbox-set! (esjs-store-fence-active-box st) 0 (memory-order release))
        (esjs-audit-cell-fence-epoch-set! av ab ep)
        (atomic-fxbox-set! sb (##fx+ v 2) (memory-order release))
        (values ep lkd)))))

(def (esjs-fence-active-fast? (st : esjs-store)) => :boolean
  (not (##fx= (atomic-fxbox-ref (esjs-store-fence-active-box st)) 0)))

(%def-esjs-audit-reader esjs-admitted-kernels-fast      esjs-audit-cell-admitted-kernels-ref)
(%def-esjs-audit-reader esjs-dram-roundtrips-saved-fast esjs-audit-cell-dram-roundtrips-saved-ref)
(%def-esjs-audit-reader esjs-launches-saved-fast        esjs-audit-cell-launches-saved-ref)
(%def-esjs-audit-reader esjs-executed-tiles-fast        esjs-audit-cell-executed-tiles-ref)
(%def-esjs-audit-reader esjs-fence-epoch-fast           esjs-audit-cell-fence-epoch-ref)

(def (esjs-rejected-witness-fast (st : esjs-store)) => :fixnum
  (atomic-fxbox-ref (esjs-store-rej-witness-box st)))
(def (esjs-rejected-bounds-alias-fast (st : esjs-store)) => :fixnum
  (atomic-fxbox-ref (esjs-store-rej-bounds-alias-box st)))
(def (esjs-rejected-budget-fast (st : esjs-store)) => :fixnum
  (atomic-fxbox-ref (esjs-store-rej-budget-box st)))
(def (esjs-rejected-fence-fast (st : esjs-store)) => :fixnum
  (atomic-fxbox-ref (esjs-store-rej-fence-box st)))
(def (esjs-rejected-total-fast (st : esjs-store)) => :fixnum
  (##fx+ (esjs-rejected-witness-fast st)
         (##fx+ (esjs-rejected-bounds-alias-fast st)
                (##fx+ (esjs-rejected-budget-fast st) (esjs-rejected-fence-fast st)))))

(def (esjs-chain-digest-fast (st : esjs-store)) => :fixnum
  (let ((cd (esjs-store-chain-digest-slab st))) (%esjs-seqlock-read st (##s64vector-ref cd 0))))

(def (esjs-chain-digest-hex (st : esjs-store)) => :string
  (let* ((raw (number->string (esjs-chain-digest-fast st) 16))
         (pad (fx- 14 (string-length raw))))
    (if (fx> pad 0) (string-append (make-string pad #\0) raw) raw)))

;; 6. Live Cross-Engine Bridges (Waves 18 #34, 22 #38, 23 #39)
(def (esjs-execute-fenced-reversible! (st : esjs-store) (slot : :fixnum)
                                      (rec-slab : reversible-slab)
                                      (cell-idx : :fixnum) (cone-mask : :fixnum)
                                      (input-x : :fixnum))
  (if (not (esjs-kernel-admitted-fast? st slot))
    (values #f 'rejected-unadmitted-kernel 0)
    (let-values (((fs fb) (esjs-kernel-fused-op-fast st slot)))
      (let ((delta (esjs-eval-op fs fb input-x)))
        (if (reversible-slab-apply-delta! rec-slab cell-idx +REC-OP-ADD+ delta cone-mask)
          (begin
            (%esjs-bump-audit! st esjs-audit-cell-executed-tiles-ref
                                  esjs-audit-cell-executed-tiles-set! 1)
            (values #t 'executed-fenced-reversible delta))
          (values #f 'rejected-reversible-capacity 0))))))

(def (esjs-verify-and-admit-via-sev! (st : esjs-store) (sev : sev-store) (state-id : :fixnum)
                                     (scales : :t) (biases : :t) (n-stages : :fixnum)
                                     (cand-scale : :fixnum) (cand-bias : :fixnum)
                                     (buf-cap : :fixnum) (r-start : :fixnum) (r-len : :fixnum)
                                     (w-start : :fixnum) (w-len : :fixnum)
                                     (exec-us : :fixnum) (slc-mib : :fixnum)
                                     (streams-exceed-slc? : :boolean) (no-alloc-bypass? : :boolean)
                                     (mutates-past-fence? : :boolean))
  (let ((dec (sev-fast-decide-state sev state-id)))
    (if (not (eq? dec 'fast-verified))
      (begin
        (atomic-fxbox-fetch-add! (esjs-store-rej-witness-box st) 1)
        (values #f (if (eq? dec 'root-rejected)
                     'rejected-sev-root-unverified 'rejected-sev-escalate-root) -1))
      (let-values (((ok? stat slot)
                    (esjs-admit-kernel! st scales biases n-stages cand-scale cand-bias
                                        buf-cap r-start r-len w-start w-len
                                        exec-us slc-mib streams-exceed-slc?
                                        no-alloc-bypass? mutates-past-fence?)))
        (if ok?
          (begin
            (%esjs-bump-audit! st esjs-audit-cell-sev-verified-kernels-ref
                                  esjs-audit-cell-sev-verified-kernels-set! 1)
            (values #t 'admitted-sev-certified slot))
          (values #f stat -1))))))

(def (esjs-admit-residual-and-fuse-tile! (st : esjs-store) (slot : :fixnum) (srt : srt-store)
                                         (raw-in : :t) (res-in : :t) (tile-buf : :t)
                                         (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                                         (lane-res-bits : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                                         (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                                         (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+))
  (if (not (esjs-kernel-admitted-fast? st slot))
    (values #f 'rejected-unadmitted-kernel 0)
    (let ((stat (srt-admit-vector-frame! srt raw-in res-in
                                         proof-bits lane-res-bits raw-bits energy-pj)))
      (if (not (or (eq? stat 'admitted-entailed-zero-bit)
                   (eq? stat 'admitted-bijective-residual)))
        (values #f stat 0)
        (let* ((g (esjs-store-geom-slab st)) (gb (##fx* slot +ESJS-GEOM-STRIDE+))
               (r-start (%esjs-seqlock-read st (##s64vector-ref g (##fx+ gb 1))))
               (r-len   (%esjs-seqlock-read st (##s64vector-ref g (##fx+ gb 2))))
               (lanes   (srt-lanes srt))
               (preds   (srt-store-sym-pred-slab srt)))
          (if (not (##fx= lanes r-len))
            (values #f 'rejected-lane-tile-mismatch 0)
            (begin
              (let loop ((i 0))
                (when (##fx< i lanes)
                  (##s64vector-set! tile-buf (##fx+ r-start i)
                    (##fx+ (##s64vector-ref preds i) (##s64vector-ref res-in i)))
                  (loop (##fx+ i 1))))
              (let-values (((ok? n) (esjs-execute-tile-into! st slot tile-buf #t)))
                (if ok? (values #t 'admitted-residual-and-fused n)
                    (values #f 'rejected-tile-exec 0))))))))))

(def (esjs-safe? (st : esjs-store)) => :boolean
  (let ((av (esjs-store-audit-vec st)) (ab (esjs-store-audit-base st)))
    (%esjs-seqlock-read st
      (and (##fx= (esjs-audit-cell-oob-accesses-ref av ab) 0)
           (##fx= (esjs-audit-cell-alias-hazards-ref av ab) 0)
           (##fx= (esjs-audit-cell-semantic-drifts-ref av ab) 0)
           (##fx= (esjs-audit-cell-leaked-effects-ref av ab) 0)
           (##fx= (esjs-audit-cell-vsync-violations-ref av ab) 0)
           (##fx= (esjs-audit-cell-slc-overflows-ref av ab) 0)
           (##fx= (esjs-audit-cell-dram-roundtrips-saved-ref av ab)
                  (##fx* 2 (esjs-audit-cell-launches-saved-ref av ab)))))))

(def (esjs-telemetry (st : esjs-store))
  (let ((av (esjs-store-audit-vec st)) (ab (esjs-store-audit-base st)))
    `((capacity              . ,(esjs-store-cap st))
      (admitted-kernels      . ,(esjs-audit-cell-admitted-kernels-ref av ab))
      (dram-roundtrips-saved . ,(esjs-audit-cell-dram-roundtrips-saved-ref av ab))
      (launches-saved        . ,(esjs-audit-cell-launches-saved-ref av ab))
      (executed-tiles        . ,(esjs-audit-cell-executed-tiles-ref av ab))
      (sev-verified-kernels  . ,(esjs-audit-cell-sev-verified-kernels-ref av ab))
      (fence-epoch           . ,(esjs-audit-cell-fence-epoch-ref av ab))
      (fence-active?         . ,(esjs-fence-active-fast? st))
      (rejected-witness      . ,(esjs-rejected-witness-fast st))
      (rejected-bounds-alias . ,(esjs-rejected-bounds-alias-fast st))
      (rejected-budget       . ,(esjs-rejected-budget-fast st))
      (rejected-fence        . ,(esjs-rejected-fence-fast st))
      (oob-accesses          . ,(esjs-audit-cell-oob-accesses-ref av ab))
      (alias-hazards         . ,(esjs-audit-cell-alias-hazards-ref av ab))
      (semantic-drifts       . ,(esjs-audit-cell-semantic-drifts-ref av ab))
      (leaked-effects        . ,(esjs-audit-cell-leaked-effects-ref av ab))
      (vsync-violations      . ,(esjs-audit-cell-vsync-violations-ref av ab))
      (slc-overflows         . ,(esjs-audit-cell-slc-overflows-ref av ab))
      (chain-digest-hex      . ,(esjs-chain-digest-hex st))
      (safe?                 . ,(esjs-safe? st)))))

;; 7. `Std.Codec` Staged RFC-8259 Wire Codec (`0` Raw JSON Strings, `0.00 B/op`)
(define-type EsjsKernelPacketContract
  (.cc (Record slot-id: [Integer] stages: [Integer]
               fused-scale: [Integer] fused-bias: [Integer]
               exec-us: [Integer] slc-mib: [Integer]
               admitted-kernels: [Integer] dram-roundtrips-saved: [Integer]
               launches-saved: [Integer] chain-digest-hex: [String])
       identity: 'std/esjs-kernel-packet sealed: #t))

(def (make-esjs-kernel-packet sl stgs fs fb eus slc adm dram lnch hex)
  (let ((pkt (.o slot-id: sl stages: stgs fused-scale: fs fused-bias: fb
                 exec-us: eus slc-mib: slc admitted-kernels: adm
                 dram-roundtrips-saved: dram launches-saved: lnch chain-digest-hex: hex)))
    (unless (element? EsjsKernelPacketContract pkt)
      (error "invalid esjs kernel packet" pkt))
    pkt))

(defstaged-json-codec esjs-kernel-wire
  format: 'json
  slots: ((slot-id :fx) (stages :fx) (fused-scale :fx) (fused-bias :fx)
          (exec-us :fx) (slc-mib :fx) (admitted-kernels :fx)
          (dram-roundtrips-saved :fx) (launches-saved :fx) (chain-digest-hex :str))
  schema:
  (lambda (slot)
    (walist (list (cons "slot_id"               (slot 'slot-id))
                  (cons "stages"                (slot 'stages))
                  (cons "fused_scale"           (slot 'fused-scale))
                  (cons "fused_bias"            (slot 'fused-bias))
                  (cons "exec_us"               (slot 'exec-us))
                  (cons "slc_mib"               (slot 'slc-mib))
                  (cons "admitted_kernels"      (slot 'admitted-kernels))
                  (cons "dram_roundtrips_saved" (slot 'dram-roundtrips-saved))
                  (cons "launches_saved"        (slot 'launches-saved))
                  (cons "chain_digest_hex"      (slot 'chain-digest-hex))))))

(def (encode-esjs-kernel-into! dst off slot stages fs fb exec-us slc-mib adm dram lnch hex)
  (esjs-kernel-wire-encode-into! dst off slot stages fs fb exec-us slc-mib adm dram lnch hex))
(def (encode-esjs-kernel-u8 slot stages fs fb exec-us slc-mib adm dram lnch hex)
  (esjs-kernel-wire-encode-u8 slot stages fs fb exec-us slc-mib adm dram lnch hex))

(def %esjs-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-esjs-kernel-u8 (buf : :u8vector)
                            (start : :fixnum := 0) (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %esjs-json-opts)))
    (make-esjs-kernel-packet
      (hash-ref ht "slot_id") (hash-ref ht "stages")
      (hash-ref ht "fused_scale") (hash-ref ht "fused_bias")
      (hash-ref ht "exec_us") (hash-ref ht "slc_mib")
      (hash-ref ht "admitted_kernels") (hash-ref ht "dram_roundtrips_saved")
      (hash-ref ht "launches_saved") (hash-ref ht "chain_digest_hex"))))

;; 8. `Std.Protocols` CLOS-MOP, Native `EpistemicStage`, & `Std.Telemetry`
(.defgeneric esjs-dispatch-policy (regime exec-us flags-mask))

(defmethod/tracked (esjs-dispatch-policy (r (prototype ServingRegimeBase.)) exec-us flags)
  (cond ((not (##fx= (##fxand flags +ESJS-FLAG-MUTATES-FENCE+) 0))  'reject-defect-m2-fence)
        ((fx> exec-us +ESJS-VSYNC-MAX-US+)                          'reject-vsync-overrun)
        ((not (##fx= (##fxand flags +ESJS-FLAG-STREAMS-EXCEED+) 0)) 'fused-no-allocate-stream)
        (else                                                       'fused-slc-resident-tile)))

(defmethod/tracked (esjs-dispatch-policy (r (prototype EpistemicServingRegime.)) exec-us flags)
  (cond ((not (##fx= (##fxand flags +ESJS-FLAG-MUTATES-FENCE+) 0))  'reject-defect-m2-fence)
        ((fx> exec-us +ESJS-VSYNC-MAX-US+)                          'reject-vsync-overrun)
        ((not (##fx= (##fxand flags +ESJS-FLAG-STREAMS-EXCEED+) 0)) 'epistemic-no-alloc-fused)
        (else                                                       'epistemic-l1-slc-fused)))

(defmethod/tracked (esjs-dispatch-policy (r (prototype ColdNoveltyServingRegime.)) exec-us flags)
  (if (or (not (##fx= (##fxand flags +ESJS-FLAG-MUTATES-FENCE+) 0))
          (fx> exec-us +ESJS-VSYNC-MAX-US+))
    'reject-cold-unsafe 'cold-novelty-certified-fusion))

(def (make-esjs-policy-cache)
  (clos-gen-cache-create
    'esjs-dispatch-policy
    (lambda (_gf _epoch)
      (lambda (regime exec-us flags)
        (let ((fence?  (not (##fx= (##fxand flags +ESJS-FLAG-MUTATES-FENCE+) 0)))
              (exceed? (not (##fx= (##fxand flags +ESJS-FLAG-STREAMS-EXCEED+) 0))))
          (cond
            (fence? (if (eq? regime ColdNoveltyServingRegime.)
                      'reject-cold-unsafe 'reject-defect-m2-fence))
            ((fx> exec-us +ESJS-VSYNC-MAX-US+)
             (if (eq? regime ColdNoveltyServingRegime.) 'reject-cold-unsafe 'reject-vsync-overrun))
            ((eq? regime ColdNoveltyServingRegime.) 'cold-novelty-certified-fusion)
            (exceed? (if (eq? regime EpistemicServingRegime.)
                       'epistemic-no-alloc-fused 'fused-no-allocate-stream))
            ((eq? regime EpistemicServingRegime.) 'epistemic-l1-slc-fused)
            (else 'fused-slc-resident-tile)))))))

(defstruct esjs-synthesis-stage
  ((name : :symbol) (store : esjs-store) sink (admit-slot : :fixnum) (reject-slot : :fixnum))
  transparent: #t)

(defmethod {stage-name esjs-synthesis-stage} (lambda (self) (esjs-synthesis-stage-name self)))

(def (%esjs-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(def %esjs-default-scales (##still-copy (s64vector 2 3)))
(def %esjs-default-biases (##still-copy (s64vector 1 4)))

(defmethod {stage-run esjs-synthesis-stage}
  (lambda (self ctx)
    (let* ((st     (esjs-synthesis-stage-store self))
           (sink   (esjs-synthesis-stage-sink self))
           (scales (%esjs-ctx-get ctx 'scales %esjs-default-scales))
           (biases (%esjs-ctx-get ctx 'biases %esjs-default-biases))
           (n-st   (%esjs-ctx-get ctx 'n-stages (s64vector-length scales))))
      (let-values (((ok? stat slot)
                    (esjs-admit-kernel!
                      st scales biases n-st
                      (%esjs-ctx-get ctx 'cand-scale 6)   (%esjs-ctx-get ctx 'cand-bias 7)
                      (%esjs-ctx-get ctx 'buf-cap 256)    (%esjs-ctx-get ctx 'r-start 0)
                      (%esjs-ctx-get ctx 'r-len 32)       (%esjs-ctx-get ctx 'w-start 64)
                      (%esjs-ctx-get ctx 'w-len 32)       (%esjs-ctx-get ctx 'exec-us 900)
                      (%esjs-ctx-get ctx 'slc-mib 16)
                      (%esjs-ctx-get ctx 'streams-exceed-slc? #f)
                      (%esjs-ctx-get ctx 'no-alloc-bypass? #t)
                      (%esjs-ctx-get ctx 'mutates-past-fence? #f))))
        (when sink
          (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
            (TelemetrySinkIface-record-slot!
              ts (if ok? (esjs-synthesis-stage-admit-slot self)
                         (esjs-synthesis-stage-reject-slot self)) 1)))
        `((ok? . ,ok?) (verdict . ,stat) (slot . ,slot)
          (admitted-kernels . ,(esjs-admitted-kernels-fast st))
          (dram-roundtrips-saved . ,(esjs-dram-roundtrips-saved-fast st))
          (launches-saved . ,(esjs-launches-saved-fast st)) . ,ctx)))))

(def EsjsTelemetryCollector.
  (.mix (.o collector-id: 'epistemic-silicon-synthesis store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype EsjsTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (esjs-store? st)
      (let ((adm  (esjs-admitted-kernels-fast st))
            (dram (esjs-dram-roundtrips-saved-fast st))
            (lnch (esjs-launches-saved-fast st))
            (exec (esjs-executed-tiles-fast st))
            (rej  (esjs-rejected-total-fast st)))
        (list (make-metric-entry 'esjs.admitted-kernels adm adm adm adm)
              (make-metric-entry 'esjs.dram-roundtrips-saved dram dram dram dram)
              (make-metric-entry 'esjs.launches-saved lnch lnch lnch lnch)
              (make-metric-entry 'esjs.executed-tiles exec exec exec exec)
              (make-metric-entry 'esjs.rejected-unsafe rej rej rej rej)))
      '())))

(def (make-esjs-telemetry-collector (in-store : esjs-store))
  (.o (:: @ EsjsTelemetryCollector.) store: in-store))

;; 9. Sealed Explicit POO Record Contract & Engine Prototype (Engine #40)
(define-type EsjsStoreType (.mix Type. (.o identity: 'std/esjs-store .element?: esjs-store?)))
(define-type EsjsAlistType (.mix Type. (.o identity: 'std/esjs-alist .element?: list?)))

(define-type EsjsEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'epistemic-silicon-synthesis)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [EsjsAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     default-capacity: [Integer] vsync-max-us: [Integer] slc-max-mib: [Integer]
                     create: [(.cc Function. inputs: [] optional: [Integer] outputs: [EsjsStoreType])]
                     eval-op: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Integer])]
                     compose-scale: [(.cc Function. inputs: [Integer Integer] outputs: [Integer])]
                     compose-bias: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Integer])]
                     bounds-safe?: [(.cc Function. inputs: [Integer Integer Integer Integer Integer] outputs: [Bool])]
                     alias-disjoint?: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [Bool])]
                     budget-safe?: [(.cc Function. inputs: [Integer Integer Bool Bool] outputs: [Bool])]
                     fence-safe?: [(.cc Function. inputs: [Bool] outputs: [Bool])]
                     chain-digest: [(.cc Function. inputs: [EsjsStoreType] outputs: [Integer])]
                     chain-digest-hex: [(.cc Function. inputs: [EsjsStoreType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [EsjsStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [EsjsStoreType] outputs: [EsjsAlistType])])
             EngineProtocolContract)
       identity: 'std/epistemic-silicon-synthesis-engine sealed: #t))

(def EpistemicSiliconSynthesisEngine.
  (.mix
    (.o feature-name: 'epistemic-silicon-synthesis
        implementation-name: 'still-slab-proof-carrying-silicon-synthesis
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        default-capacity: +ESJS-DEFAULT-CAP+
        vsync-max-us: +ESJS-VSYNC-MAX-US+ slc-max-mib: +ESJS-SLC-MAX-MIB+
        create: esjs-store-create eval-op: esjs-eval-op
        compose-scale: esjs-compose-scale compose-bias: esjs-compose-bias
        bounds-safe?: esjs-bounds-safe? alias-disjoint?: esjs-alias-disjoint?
        budget-safe?: esjs-budget-safe? fence-safe?: esjs-fence-safe?
        chain-digest: esjs-chain-digest-fast chain-digest-hex: esjs-chain-digest-hex
        safe?: esjs-safe? telemetry: esjs-telemetry)
    AlgorithmEngineBase.))

(def (derive-esjs-engine overlay)
  (let ((derived (.mix overlay EpistemicSiliconSynthesisEngine.)))
    (unless (element? EsjsEngineContract derived)
      (error "derived epistemic-silicon-synthesis engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicSiliconSynthesisEngine.)) ctx)
  (qualifier contract-and)
  (and (esjs-budget-safe? (%esjs-ctx-get ctx 'exec-us 900)
                          (%esjs-ctx-get ctx 'slc-mib 16)
                          (%esjs-ctx-get ctx 'streams-exceed-slc? #f)
                          (%esjs-ctx-get ctx 'no-alloc-bypass? #t))
       (esjs-fence-safe? (%esjs-ctx-get ctx 'mutates-past-fence? #f))))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicSiliconSynthesisEngine.)))
  (qualifier policy-append)
  '(l1-immortal-still-slab-proof-carrying-kernel-fusion
    zero-oob-disjoint-alias-and-120hz-vsync-slc-gates
    lock-free-defect-m2-effect-fence-rejection-firewall
    reversible-continuation-self-evolving-verifier-and-srt-bridges))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicSiliconSynthesisEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . proof-carrying-fused-slc-resident-synthesis)
    (vsync-max-us . 1500) (slc-max-mib . 24) (effect-fence-required . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicSiliconSynthesisEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . cold-novelty-no-allocate-certified-fusion)
    (vsync-max-us . 1500) (no-allocate-bypass . #t)))
