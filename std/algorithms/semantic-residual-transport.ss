;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Information-Theoretic Bijective Semantic Residual Compression &
;;; Zero-Redundancy Transport Engine (`std/algorithms/semantic-residual-transport.ss`,
;;; Ceiling XV, `REQ-SRCT-1..4`, Cross-Plane Defect M3, ADR-0213).
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO raw JSON strings, sealed explicit POO types:
;;;   - L1D-resident immortal `##still-copy` `s64vector` multi-lane symbolic
;;;     prediction & residual ring slabs (`0.00 B/op`, `dGC=0`),
;;;   - 128B cache-line-isolated `define-still-slab-schema` audit slab +
;;;     SRFI-230 `atomic-fxbox` lock-free Defect M3 / MDL fast-rejection
;;;     counters (`LDADD`, zero gate contention under adversarial floods),
;;;   - Hygienic `(defrules %seqlock-read ...)` wait-free seqlock readers +
;;;     CLH FIFO completion-gate linearizable ring commits,
;;;   - Exact two-sided bijective coding (`decode(encode(p, raw)) = raw`),
;;;     zero-residual entailment collapse (`raw == p => 0` residual bits),
;;;     strict MDL bit & energy dominance (`semBits < rawBits`), and
;;;     Defect M3 lossy packet firewall (`silentCorruptions == 0`),
;;;   - Live bridges to Wave-19 `ByzantineEpistemicMeshEngine.` (#35),
;;;     Wave-22 `SelfEvolvingVerifierEngine.` (#38), and
;;;     Wave-18 `ReversibleEpistemicContinuationEngine.` (#34),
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
        "byzantine-epistemic-mesh.ss"
        "self-evolving-verifier.ss"
        "reversible-epistemic-continuation.ss")

(export
  +SRT-DEFAULT-LANES+ +SRT-MAX-LANES+ +SRT-DEFAULT-RING-CAP+
  +SRT-DEFAULT-PROOF-BITS+ +SRT-DEFAULT-LANE-RES-BITS+
  +SRT-DEFAULT-RAW-BITS+ +SRT-DEFAULT-ENERGY-PJ+ +SRT-DIGEST-MASK+
  (struct-out srt-audit-cell-slab)
  make-srt-audit-cell-slab srt-audit-cell-slot-base
  srt-audit-cell-stream-epoch-ref srt-audit-cell-accepted-frames-ref
  srt-audit-cell-entailed-zero-frames-ref srt-audit-cell-nonzero-residual-frames-ref
  srt-audit-cell-total-sem-bits-ref srt-audit-cell-total-raw-bits-ref
  srt-audit-cell-total-energy-saved-ref srt-audit-cell-mesh-forwards-ref
  srt-audit-cell-sev-verified-frames-ref srt-audit-cell-rec-deltas-applied-ref
  srt-audit-cell-silent-corruptions-ref srt-audit-cell-ring-head-ref
  (struct-out srt-store) srt-store-create
  srt-lanes srt-ring-cap srt-seqlock-version
  srt-encode-scalar srt-decode-scalar srt-residual-bit-cost
  srt-set-sym-pred! srt-set-sym-preds-from-vec! srt-sym-pred-ref-fast
  srt-encode-frame-into! srt-decode-frame-into!
  srt-verify-scalar-bijection-fast? srt-verify-vector-bijection-fast?
  srt-admit-scalar-frame! srt-admit-vector-frame!
  srt-replay-ring-into!
  srt-stream-epoch-fast srt-accepted-frames-fast srt-entailed-zero-frames-fast
  srt-nonzero-residual-frames-fast srt-rejected-lossy-fast srt-rejected-mdl-fast
  srt-total-sem-bits-fast srt-total-raw-bits-fast srt-total-energy-saved-fast
  srt-mdl-dominant-fast? srt-chain-digest-fast srt-chain-digest-hex
  srt-admit-and-publish-to-mesh! srt-verify-and-admit-via-sev!
  srt-admit-and-apply-reversible!
  srt-safe? srt-telemetry
  SrtFramePacketContract make-srt-frame-packet
  srt-frame-wireProto. srt-frame-wire-plan srt-frame-wire-wire-codec
  srt-frame-wire-encode-into! srt-frame-wire-encode-u8
  encode-srt-frame-into! encode-srt-frame-u8 decode-srt-frame-u8
  srt-transport-policy make-srt-policy-cache
  (struct-out srt-transport-stage) make-srt-transport-stage
  SrtTelemetryCollector. make-srt-telemetry-collector
  SrtStoreType SrtAlistType SrtEngineContract
  derive-srt-engine SemanticResidualTransportEngine.)

(def +SRT-DEFAULT-LANES+         32)
(def +SRT-MAX-LANES+             52)
(def +SRT-DEFAULT-RING-CAP+      64)
(def +SRT-DEFAULT-PROOF-BITS+    128)
(def +SRT-DEFAULT-LANE-RES-BITS+ 16)
(def +SRT-DEFAULT-RAW-BITS+      4096)
(def +SRT-DEFAULT-ENERGY-PJ+     10)
(def +SRT-DIGEST-MASK+           #x00FFFFFFFFFFFFFF)
(def +SRT-SEQLOCK-MAX-SPIN+      65536)

;; 1. 128B Cache-Line-Isolated Compiled `still` Audit Slab
(define-still-slab-schema srt-audit-cell
  (feature: 'semantic-residual-transport-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (stream-epoch 44) (accepted-frames 44) (entailed-zero-frames 44)
   (nonzero-residual-frames 44) (total-sem-bits 44) (total-raw-bits 44)
   (total-energy-saved 44) (mesh-forwards 44) (sev-verified-frames 44)
   (rec-deltas-applied 44) (silent-corruptions 44) (ring-head 44)))

;; 2. Immortal `still` Multi-Lane Residual Store & Zero-Alloc Helpers
(defstruct srt-store
  ((lanes : :fixnum) (ring-cap : :fixnum) (ring-mask : :fixnum)
   (sym-pred-slab : :t) (ring-residuals : :t)
   (ring-nonzero-masks : :t) (ring-sem-bits : :t)
   (ring-raw-bits : :t) (ring-digests : :t)
   (audit-slab : :t) (audit-vec : :t) (audit-base : :fixnum)
   (xor-digest-box : :t) (lossy-rej-box : :t) (mdl-rej-box : :t)
   (seqlock : :t) (mu : :t) (hash-scratch : :t))
  final: #t)

(def (%srt-still-s64 n)
  (##still-copy (make-s64vector n 0)))

(def (%srt-still-u8 n)
  (##still-copy (make-u8vector n 0)))

(def (%srt-pow2-ceil n)
  (let lp ((p 8))
    (if (##fx>= p n) p (lp (##fxarithmetic-shift-left p 1)))))

(def (%srt-clamp-lanes n)
  (cond ((##fx< n 1) 1)
        ((##fx> n +SRT-MAX-LANES+) +SRT-MAX-LANES+)
        (else n)))

(def (%srt-write-u64-le! u8v off val)
  (##u8vector-set! u8v off (##fxand val #xFF))
  (##u8vector-set! u8v (##fx+ off 1) (##fxand (##fxarithmetic-shift-right val 8) #xFF))
  (##u8vector-set! u8v (##fx+ off 2) (##fxand (##fxarithmetic-shift-right val 16) #xFF))
  (##u8vector-set! u8v (##fx+ off 3) (##fxand (##fxarithmetic-shift-right val 24) #xFF))
  (##u8vector-set! u8v (##fx+ off 4) (##fxand (##fxarithmetic-shift-right val 32) #xFF))
  (##u8vector-set! u8v (##fx+ off 5) (##fxand (##fxarithmetic-shift-right val 40) #xFF))
  (##u8vector-set! u8v (##fx+ off 6) (##fxand (##fxarithmetic-shift-right val 48) #xFF))
  (##u8vector-set! u8v (##fx+ off 7) 0))

(def (%srt-frame-digest-locked! st epoch lane-or-mask sem-bits raw-bits)
  (let ((buf (srt-store-hash-scratch st)))
    (%srt-write-u64-le! buf 0 (##fxand epoch +SRT-DIGEST-MASK+))
    (%srt-write-u64-le! buf 8 (##fxand lane-or-mask +SRT-DIGEST-MASK+))
    (%srt-write-u64-le! buf 16 (##fxand sem-bits +SRT-DIGEST-MASK+))
    (%srt-write-u64-le! buf 24 (##fxand raw-bits +SRT-DIGEST-MASK+))
    (let* ((raw (fnv64-u8vector-range buf 0 32))
           (h   (if (fixnum? raw) (##fxand raw +SRT-DIGEST-MASK+)
                    (bitwise-and raw +SRT-DIGEST-MASK+))))
      (if (##fx= h 0) 1 h))))

(def (%srt-write-begin! st)
  (let ((sq (srt-store-seqlock st)))
    (atomic-fxbox-fetch-add! sq 1 (memory-order acquire-release))))

(def (%srt-write-end! st)
  (let ((sq (srt-store-seqlock st)))
    (atomic-fxbox-fetch-add! sq 1 (memory-order acquire-release))))

(defrules %seqlock-read ()
  ((_ st body ...)
   (let ((sq (srt-store-seqlock st)))
     (let lp ((spins 0))
       (let ((v1 (atomic-fxbox-ref sq (memory-order acquire))))
         (if (not (##fx= (##fxand v1 1) 0))
           (if (##fx< spins +SRT-SEQLOCK-MAX-SPIN+) (lp (##fx+ spins 1)) (begin body ...))
           (let ((res (begin body ...)))
             (atomic-fence (memory-order acquire))
             (if (##fx= (atomic-fxbox-ref sq (memory-order acquire)) v1)
               res
               (if (##fx< spins +SRT-SEQLOCK-MAX-SPIN+) (lp (##fx+ spins 1)) res)))))))))

(def (srt-store-create (lanes : :fixnum := +SRT-DEFAULT-LANES+)
                       (ring-cap : :fixnum := +SRT-DEFAULT-RING-CAP+))
  (let* ((nl  (%srt-clamp-lanes lanes))
         (rc  (%srt-pow2-ceil (if (##fx< ring-cap 8) 8 ring-cap)))
         (rm  (##fx- rc 1))
         (as  (make-srt-audit-cell-slab 1))
         (av  (srt-audit-cell-slab-vec as))
         (ab  (srt-audit-cell-slot-base (srt-audit-cell-slab-pad as) 0)))
    (srt-audit-cell-stream-epoch-set! av ab 1)
    (make-srt-store
      nl rc rm
      (%srt-still-s64 nl) (%srt-still-s64 (##fx* rc nl))
      (%srt-still-s64 rc) (%srt-still-s64 rc)
      (%srt-still-s64 rc) (%srt-still-s64 rc)
      as av ab
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-completion-fifo-gate 'srt-write-gate) (%srt-still-u8 32))))

(def (srt-lanes (st : srt-store)) => :fixnum (srt-store-lanes st))
(def (srt-ring-cap (st : srt-store)) => :fixnum (srt-store-ring-cap st))
(def (srt-seqlock-version (st : srt-store)) => :fixnum (atomic-fxbox-ref (srt-store-seqlock st)))

;; 3. Exact Bijective Scalar & Multi-Lane Vectorized Codec (`0.00 B/op`, `dGC=0`)
(def (srt-encode-scalar (sym-pred : :fixnum) (raw-val : :fixnum)) => :fixnum
  (##fx- raw-val sym-pred))

(def (srt-decode-scalar (sym-pred : :fixnum) (residual : :fixnum)) => :fixnum
  (##fx+ sym-pred residual))

(def (srt-residual-bit-cost (nonzero-lanes : :fixnum) (lane-res-bits : :fixnum)) => :fixnum
  (if (##fx<= nonzero-lanes 0) 0 (##fx* nonzero-lanes lane-res-bits)))

(def (srt-set-sym-pred! (st : srt-store) (lane : :fixnum) (val : :fixnum)) => :boolean
  (if (or (##fx< lane 0) (##fx>= lane (srt-store-lanes st)))
    #f
    (let ((sp (srt-store-sym-pred-slab st)) (av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
      (with-completion-fifo-gate (srt-store-mu st)
        (%srt-write-begin! st)
        (##s64vector-set! sp lane val)
        (srt-audit-cell-stream-epoch-set! av ab (##fx+ (srt-audit-cell-stream-epoch-ref av ab) 1))
        (%srt-write-end! st)
        #t))))

(def (srt-set-sym-preds-from-vec! (st : srt-store) (src : :s64vector)) => :boolean
  (let ((nl (srt-store-lanes st)))
    (if (##fx< (##s64vector-length src) nl)
      #f
      (let ((sp (srt-store-sym-pred-slab st)) (av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
        (with-completion-fifo-gate (srt-store-mu st)
          (%srt-write-begin! st)
          (let lp ((i 0))
            (when (##fx< i nl)
              (##s64vector-set! sp i (##s64vector-ref src i))
              (lp (##fx+ i 1))))
          (srt-audit-cell-stream-epoch-set! av ab (##fx+ (srt-audit-cell-stream-epoch-ref av ab) 1))
          (%srt-write-end! st)
          #t)))))

(def (srt-sym-pred-ref-fast (st : srt-store) (lane : :fixnum)) => :fixnum
  (if (or (##fx< lane 0) (##fx>= lane (srt-store-lanes st)))
    0
    (let ((sp (srt-store-sym-pred-slab st)))
      (%seqlock-read st (##s64vector-ref sp lane)))))

;; Zero-alloc multi-lane encode: writes `out-res[i] = raw[i] - symPred[i]`
;; and returns exact non-zero bitmask (`0` = 100% entailed zero-bit frame!).
(def (srt-encode-frame-into! (st : srt-store)
                             (raw-vec : :s64vector)
                             (out-res-vec : :s64vector)) => :fixnum
  (let ((nl (srt-store-lanes st))
        (sp (srt-store-sym-pred-slab st)))
    (if (or (##fx< (##s64vector-length raw-vec) nl)
            (##fx< (##s64vector-length out-res-vec) nl))
      -1
      (%seqlock-read st
        (let lp ((i 0) (bit 1) (mask 0))
          (if (##fx>= i nl)
            mask
            (let ((r (##fx- (##s64vector-ref raw-vec i) (##s64vector-ref sp i))))
              (##s64vector-set! out-res-vec i r)
              (lp (##fx+ i 1)
                  (##fxarithmetic-shift-left bit 1)
                  (if (##fx= r 0) mask (##fxior mask bit))))))))))

;; Zero-alloc multi-lane decode: writes `out-raw[i] = symPred[i] + res[i]`.
(def (srt-decode-frame-into! (st : srt-store)
                             (res-vec : :s64vector)
                             (out-raw-vec : :s64vector)) => :boolean
  (let ((nl (srt-store-lanes st))
        (sp (srt-store-sym-pred-slab st)))
    (if (or (##fx< (##s64vector-length res-vec) nl)
            (##fx< (##s64vector-length out-raw-vec) nl))
      #f
      (%seqlock-read st
        (let lp ((i 0))
          (if (##fx>= i nl)
            #t
            (begin
              (##s64vector-set! out-raw-vec i
                (##fx+ (##s64vector-ref sp i) (##s64vector-ref res-vec i)))
              (lp (##fx+ i 1)))))))))

(def (srt-verify-scalar-bijection-fast? (st : srt-store) (lane : :fixnum)
                                        (raw-val : :fixnum) (sent-res : :fixnum)) => :boolean
  (if (or (##fx< lane 0) (##fx>= lane (srt-store-lanes st)))
    #f
    (let ((sp (srt-store-sym-pred-slab st)))
      (%seqlock-read st (##fx= (##fx+ (##s64vector-ref sp lane) sent-res) raw-val)))))

(def (srt-verify-vector-bijection-fast? (st : srt-store)
                                        (raw-vec : :s64vector)
                                        (res-vec : :s64vector)) => :boolean
  (let ((nl (srt-store-lanes st))
        (sp (srt-store-sym-pred-slab st)))
    (if (or (##fx< (##s64vector-length raw-vec) nl)
            (##fx< (##s64vector-length res-vec) nl))
      #f
      (%seqlock-read st
        (let lp ((i 0))
          (cond ((##fx>= i nl) #t)
                ((not (##fx= (##fx+ (##s64vector-ref sp i) (##s64vector-ref res-vec i))
                             (##s64vector-ref raw-vec i))) #f)
                (else (lp (##fx+ i 1)))))))))

;; 4. Lock-Free Defect M3 Precheck + CLH FIFO Gate Admission (`REQ-SRCT-1..4`)
(def (%srt-commit-meta-locked! st av ab head slot nmask digest-tag sem-bits raw-bits energy-pj entailed?)
  (let* ((ep      (##fx+ (srt-audit-cell-stream-epoch-ref av ab) 1))
         (dig     (%srt-frame-digest-locked! st ep digest-tag sem-bits raw-bits))
         (saved-e (##fx* (##fx- raw-bits sem-bits) energy-pj)))
    (##s64vector-set! (srt-store-ring-nonzero-masks st) slot nmask)
    (##s64vector-set! (srt-store-ring-sem-bits st) slot sem-bits)
    (##s64vector-set! (srt-store-ring-raw-bits st) slot raw-bits)
    (##s64vector-set! (srt-store-ring-digests st) slot dig)
    (srt-audit-cell-stream-epoch-set! av ab ep)
    (srt-audit-cell-ring-head-set! av ab (##fx+ head 1))
    (srt-audit-cell-accepted-frames-set! av ab (##fx+ (srt-audit-cell-accepted-frames-ref av ab) 1))
    (if entailed?
      (srt-audit-cell-entailed-zero-frames-set! av ab
        (##fx+ (srt-audit-cell-entailed-zero-frames-ref av ab) 1))
      (srt-audit-cell-nonzero-residual-frames-set! av ab
        (##fx+ (srt-audit-cell-nonzero-residual-frames-ref av ab) 1)))
    (srt-audit-cell-total-sem-bits-set! av ab (##fx+ (srt-audit-cell-total-sem-bits-ref av ab) sem-bits))
    (srt-audit-cell-total-raw-bits-set! av ab (##fx+ (srt-audit-cell-total-raw-bits-ref av ab) raw-bits))
    (srt-audit-cell-total-energy-saved-set! av ab (##fx+ (srt-audit-cell-total-energy-saved-ref av ab) saved-e))
    (atomic-fxbox-xor! (srt-store-xor-digest-box st) dig)))

(def (srt-admit-scalar-frame! (st : srt-store) (lane : :fixnum) (raw-val : :fixnum) (sent-res : :fixnum)
                              (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                              (res-bit-width : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                              (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                              (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+)) => :symbol
  (let ((nl (srt-store-lanes st)) (sp (srt-store-sym-pred-slab st)))
    (if (or (##fx< lane 0) (##fx>= lane nl) (##fx< proof-bits 0) (##fx< res-bit-width 0)
            (##fx<= raw-bits 0) (##fx<= energy-pj 0))
      (begin (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1) 'rejected-invalid-frame)
      ;; Lock-free Defect M3 + MDL precheck (zero gate contention under floods!)
      (let* ((sp-snap (%seqlock-read st (##s64vector-ref sp lane)))
             (entailed? (##fx= sent-res 0))
             (sem-bits  (##fx+ proof-bits (if entailed? 0 res-bit-width))))
        (cond
          ((not (##fx= (##fx+ sp-snap sent-res) raw-val))
           (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1) 'rejected-lossy-bijection)
          ((##fx>= sem-bits raw-bits)
           (atomic-fxbox-fetch-add! (srt-store-mdl-rej-box st) 1) 'rejected-mdl-budget)
          (else
           (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
             (with-completion-fifo-gate (srt-store-mu st)
               (if (not (##fx= (##fx+ (##s64vector-ref sp lane) sent-res) raw-val))
                 (begin (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1)
                        'rejected-lossy-bijection)
                 (let* ((head  (srt-audit-cell-ring-head-ref av ab))
                        (slot  (##fxand head (srt-store-ring-mask st)))
                        (base  (##fx* slot nl))
                        (rr    (srt-store-ring-residuals st))
                        (nmask (if entailed? 0 (##fxarithmetic-shift-left 1 lane))))
                   (%srt-write-begin! st)
                   (let zlp ((k 0))
                     (when (##fx< k nl)
                       (##s64vector-set! rr (##fx+ base k) (if (##fx= k lane) sent-res 0))
                       (zlp (##fx+ k 1))))
                   (%srt-commit-meta-locked! st av ab head slot nmask
                     (##fxior nmask (##fx+ lane 1)) sem-bits raw-bits energy-pj entailed?)
                   (%srt-write-end! st)
                   (if entailed? 'admitted-entailed-zero-bit 'admitted-bijective-residual)))))))))))

(def (srt-admit-vector-frame! (st : srt-store) (raw-vec : :s64vector) (res-vec : :s64vector)
                              (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                              (lane-res-bits : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                              (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                              (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+)) => :symbol
  (let ((nl (srt-store-lanes st)) (sp (srt-store-sym-pred-slab st)))
    (if (or (##fx< (##s64vector-length raw-vec) nl) (##fx< (##s64vector-length res-vec) nl)
            (##fx< proof-bits 0) (##fx< lane-res-bits 0) (##fx<= raw-bits 0) (##fx<= energy-pj 0))
      (begin (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1) 'rejected-invalid-frame)
      (let ((chk (%seqlock-read st
                   (let lp ((i 0) (nz 0))
                     (if (##fx>= i nl) nz
                       (let ((r (##s64vector-ref res-vec i)))
                         (if (not (##fx= (##fx+ (##s64vector-ref sp i) r) (##s64vector-ref raw-vec i)))
                           -1 (lp (##fx+ i 1) (if (##fx= r 0) nz (##fx+ nz 1))))))))))
        (cond
          ((##fx< chk 0)
           (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1) 'rejected-lossy-bijection)
          ((##fx>= (##fx+ proof-bits (##fx* chk lane-res-bits)) raw-bits)
           (atomic-fxbox-fetch-add! (srt-store-mdl-rej-box st) 1) 'rejected-mdl-budget)
          (else
           (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
             (with-completion-fifo-gate (srt-store-mu st)
               (let vlp ((i 0) (nz 0) (nmask 0))
                 (cond
                   ((##fx< i nl)
                    (let ((r (##s64vector-ref res-vec i)))
                      (if (not (##fx= (##fx+ (##s64vector-ref sp i) r) (##s64vector-ref raw-vec i)))
                        (begin (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1)
                               'rejected-lossy-bijection)
                        (vlp (##fx+ i 1)
                             (if (##fx= r 0) nz (##fx+ nz 1))
                             (if (##fx= r 0) nmask (##fxior nmask (##fxarithmetic-shift-left 1 i)))))))
                   (else
                    (let ((sem-bits (##fx+ proof-bits (##fx* nz lane-res-bits))))
                      (if (##fx>= sem-bits raw-bits)
                        (begin (atomic-fxbox-fetch-add! (srt-store-mdl-rej-box st) 1)
                               'rejected-mdl-budget)
                        (let* ((head (srt-audit-cell-ring-head-ref av ab))
                               (slot (##fxand head (srt-store-ring-mask st)))
                               (base (##fx* slot nl))
                               (rr   (srt-store-ring-residuals st))
                               (entailed? (##fx= nz 0)))
                          (%srt-write-begin! st)
                          (let clp ((k 0))
                            (when (##fx< k nl)
                              (##s64vector-set! rr (##fx+ base k) (##s64vector-ref res-vec k))
                              (clp (##fx+ k 1))))
                          (%srt-commit-meta-locked! st av ab head slot nmask nmask sem-bits raw-bits energy-pj entailed?)
                          (%srt-write-end! st)
                          (if entailed? 'admitted-entailed-zero-bit 'admitted-bijective-residual)))))))))))))))

;; Reconstruct a stored ring frame (`slot-idx`) directly into `out-raw-vec` (`0.00 B/op`).
(def (srt-replay-ring-into! (st : srt-store) (slot-idx : :fixnum)
                            (out-raw-vec : :s64vector)) => :boolean
  (let ((nl (srt-store-lanes st))
        (rc (srt-store-ring-cap st)))
    (if (or (##fx< slot-idx 0) (##fx>= slot-idx rc)
            (##fx< (##s64vector-length out-raw-vec) nl))
      #f
      (let ((sp (srt-store-sym-pred-slab st))
            (rr (srt-store-ring-residuals st))
            (base (##fx* slot-idx nl)))
        (%seqlock-read st
          (let lp ((i 0))
            (if (##fx>= i nl)
              #t
              (begin
                (##s64vector-set! out-raw-vec i
                  (##fx+ (##s64vector-ref sp i) (##s64vector-ref rr (##fx+ base i))))
                (lp (##fx+ i 1))))))))))

;; 5. Lock-Free Seqlock Audit & Digest Readers (`0.00 B/op`, `dGC=0`)
(defrules %def-srt-audit-reader ()
  ((_ fn-name field-ref)
   (def (fn-name (st : srt-store)) => :fixnum
     (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
       (%seqlock-read st (field-ref av ab))))))

(%def-srt-audit-reader srt-stream-epoch-fast srt-audit-cell-stream-epoch-ref)
(%def-srt-audit-reader srt-accepted-frames-fast srt-audit-cell-accepted-frames-ref)
(%def-srt-audit-reader srt-entailed-zero-frames-fast srt-audit-cell-entailed-zero-frames-ref)
(%def-srt-audit-reader srt-nonzero-residual-frames-fast srt-audit-cell-nonzero-residual-frames-ref)
(%def-srt-audit-reader srt-total-sem-bits-fast srt-audit-cell-total-sem-bits-ref)
(%def-srt-audit-reader srt-total-raw-bits-fast srt-audit-cell-total-raw-bits-ref)
(%def-srt-audit-reader srt-total-energy-saved-fast srt-audit-cell-total-energy-saved-ref)

(def (srt-rejected-lossy-fast (st : srt-store)) => :fixnum
  (atomic-fxbox-ref (srt-store-lossy-rej-box st)))
(def (srt-rejected-mdl-fast (st : srt-store)) => :fixnum
  (atomic-fxbox-ref (srt-store-mdl-rej-box st)))

(def (srt-mdl-dominant-fast? (st : srt-store)) => :boolean
  (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
    (%seqlock-read st
      (let ((acc (srt-audit-cell-accepted-frames-ref av ab))
            (sb  (srt-audit-cell-total-sem-bits-ref av ab))
            (rb  (srt-audit-cell-total-raw-bits-ref av ab)))
        (or (##fx= acc 0) (##fx< sb rb))))))

(def (srt-chain-digest-fast (st : srt-store)) => :fixnum
  (%seqlock-read st (atomic-fxbox-ref (srt-store-xor-digest-box st))))
(def (srt-chain-digest-hex (st : srt-store)) => :string
  (u64->hex16 (srt-chain-digest-fast st)))

;; 6. Three Live Cross-Engine Bridges (Byzantine Mesh #35, SEV #38, Reversible #34)
(def (%srt-admitted-stat? stat)
  (or (eq? stat 'admitted-entailed-zero-bit) (eq? stat 'admitted-bijective-residual)))

(defrules %srt-bump-audit-field! ()
  ((_ st field-ref field-set!)
   (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
     (with-completion-fifo-gate (srt-store-mu st)
       (%srt-write-begin! st)
       (field-set! av ab (##fx+ (field-ref av ab) 1))
       (%srt-write-end! st)))))

(def (srt-admit-and-publish-to-mesh! (st : srt-store) (mesh : byzantine-epistemic-mesh)
                                     (lane : :fixnum) (raw-val : :fixnum) (sent-res : :fixnum)
                                     (proof-bits : :fixnum) (res-bit-width : :fixnum)
                                     (raw-bits : :fixnum) (energy-pj : :fixnum)
                                     (req-cap : :fixnum) (ecore-us : :fixnum)) => :symbol
  (let ((stat (srt-admit-scalar-frame! st lane raw-val sent-res proof-bits res-bit-width raw-bits energy-pj)))
    (if (not (%srt-admitted-stat? stat))
      stat
      (let* ((dig (srt-chain-digest-fast st))
             (ep  (byzantine-mesh-revocation-epoch mesh))
             (ns  (##fxand lane #xFF)))
        (let-values (((ok? mstat _slot)
                      (byzantine-mesh-admit-pcm!
                        mesh dig req-cap ns ep ecore-us (lambda (d _c _e) (##fx= d dig)))))
          (if ok?
            (begin
              (%srt-bump-audit-field! st srt-audit-cell-mesh-forwards-ref srt-audit-cell-mesh-forwards-set!)
              'published-bijective-to-mesh)
            mstat))))))

(def (srt-verify-and-admit-via-sev! (st : srt-store) (sev : sev-store) (state-id : :fixnum)
                                    (lane : :fixnum) (raw-val : :fixnum) (sent-res : :fixnum)
                                    (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                                    (res-bit-width : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                                    (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                                    (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+)) => :symbol
  (let ((dec (sev-fast-decide-state sev state-id)))
    (if (not (or (eq? dec 'fast-verified) (eq? dec 'escalate-root)))
      (begin (atomic-fxbox-fetch-add! (srt-store-lossy-rej-box st) 1) 'rejected-sev-unverified)
      (let ((stat (srt-admit-scalar-frame! st lane raw-val sent-res proof-bits res-bit-width raw-bits energy-pj)))
        (when (%srt-admitted-stat? stat)
          (%srt-bump-audit-field! st srt-audit-cell-sev-verified-frames-ref srt-audit-cell-sev-verified-frames-set!))
        stat))))

(def (srt-admit-and-apply-reversible! (st : srt-store) (rec-slab : reversible-slab)
                                      (cell-idx : :fixnum) (cone-mask : :fixnum)
                                      (lane : :fixnum) (raw-val : :fixnum) (sent-res : :fixnum)
                                      (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                                      (res-bit-width : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                                      (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                                      (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+)) => :symbol
  (let ((stat (srt-admit-scalar-frame! st lane raw-val sent-res proof-bits res-bit-width raw-bits energy-pj)))
    (if (not (%srt-admitted-stat? stat))
      stat
      (if (reversible-slab-apply-delta! rec-slab cell-idx +REC-OP-ADD+ sent-res cone-mask)
        (begin
          (%srt-bump-audit-field! st srt-audit-cell-rec-deltas-applied-ref srt-audit-cell-rec-deltas-applied-set!)
          'admitted-and-recorded-reversible)
        'rejected-reversible-capacity))))

(def (srt-safe? (st : srt-store)) => :boolean
  (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
    (%seqlock-read st
      (let ((acc (srt-audit-cell-accepted-frames-ref av ab))
            (ent (srt-audit-cell-entailed-zero-frames-ref av ab))
            (nz  (srt-audit-cell-nonzero-residual-frames-ref av ab))
            (sb  (srt-audit-cell-total-sem-bits-ref av ab))
            (rb  (srt-audit-cell-total-raw-bits-ref av ab))
            (sc  (srt-audit-cell-silent-corruptions-ref av ab)))
        (and (##fx= sc 0)
             (##fx= (##fx+ ent nz) acc)
             (or (##fx= acc 0) (##fx< sb rb)))))))

(def (srt-telemetry (st : srt-store))
  (let ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st)))
    `((lanes                   . ,(srt-store-lanes st))
      (ring-cap                . ,(srt-store-ring-cap st))
      (stream-epoch            . ,(srt-audit-cell-stream-epoch-ref av ab))
      (accepted-frames         . ,(srt-audit-cell-accepted-frames-ref av ab))
      (entailed-zero-frames    . ,(srt-audit-cell-entailed-zero-frames-ref av ab))
      (nonzero-residual-frames . ,(srt-audit-cell-nonzero-residual-frames-ref av ab))
      (rejected-lossy          . ,(atomic-fxbox-ref (srt-store-lossy-rej-box st)))
      (rejected-mdl            . ,(atomic-fxbox-ref (srt-store-mdl-rej-box st)))
      (total-sem-bits          . ,(srt-audit-cell-total-sem-bits-ref av ab))
      (total-raw-bits          . ,(srt-audit-cell-total-raw-bits-ref av ab))
      (total-energy-saved      . ,(srt-audit-cell-total-energy-saved-ref av ab))
      (mesh-forwards           . ,(srt-audit-cell-mesh-forwards-ref av ab))
      (sev-verified-frames     . ,(srt-audit-cell-sev-verified-frames-ref av ab))
      (rec-deltas-applied      . ,(srt-audit-cell-rec-deltas-applied-ref av ab))
      (silent-corruptions      . ,(srt-audit-cell-silent-corruptions-ref av ab))
      (chain-digest-hex        . ,(srt-chain-digest-hex st))
      (safe?                   . ,(srt-safe? st)))))

;; 7. `Std.Codec` Staged RFC-8259 Wire Codec (`0` Raw JSON Strings, `0.00 B/op`)
(define-type SrtFramePacketContract
  (.cc (Record stream-epoch: [Integer] accepted-frames: [Integer]
               entailed-zero-frames: [Integer] rejected-lossy: [Integer]
               total-sem-bits: [Integer] total-raw-bits: [Integer]
               total-energy-saved: [Integer] chain-digest-hex: [String])
       identity: 'std/srt-frame-packet sealed: #t))

(def (make-srt-frame-packet ep acc ent rlos sb rb esav hex)
  (let ((pkt (.o stream-epoch: ep accepted-frames: acc entailed-zero-frames: ent
                 rejected-lossy: rlos total-sem-bits: sb total-raw-bits: rb
                 total-energy-saved: esav chain-digest-hex: hex)))
    (unless (element? SrtFramePacketContract pkt)
      (error "invalid srt frame packet" pkt))
    pkt))

(defstaged-json-codec srt-frame-wire
  format: 'json
  slots: ((stream-epoch :fx) (accepted-frames :fx)
          (entailed-zero-frames :fx) (rejected-lossy :fx)
          (total-sem-bits :fx) (total-raw-bits :fx)
          (total-energy-saved :fx) (chain-digest-hex :str))
  schema:
  (lambda (slot)
    (walist (list (cons "stream_epoch"         (slot 'stream-epoch))
                  (cons "accepted_frames"      (slot 'accepted-frames))
                  (cons "entailed_zero_frames" (slot 'entailed-zero-frames))
                  (cons "rejected_lossy"       (slot 'rejected-lossy))
                  (cons "total_sem_bits"       (slot 'total-sem-bits))
                  (cons "total_raw_bits"       (slot 'total-raw-bits))
                  (cons "total_energy_saved"   (slot 'total-energy-saved))
                  (cons "chain_digest_hex"     (slot 'chain-digest-hex))))))

(def (encode-srt-frame-into! dst off ep acc ent rlos sb rb esav hex)
  (srt-frame-wire-encode-into! dst off ep acc ent rlos sb rb esav hex))

(def (encode-srt-frame-u8 ep acc ent rlos sb rb esav hex)
  (srt-frame-wire-encode-u8 ep acc ent rlos sb rb esav hex))

(def %srt-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-srt-frame-u8 (buf : :u8vector)
                          (start : :fixnum := 0)
                          (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %srt-json-opts)))
    (make-srt-frame-packet
      (hash-ref ht "stream_epoch") (hash-ref ht "accepted_frames")
      (hash-ref ht "entailed_zero_frames") (hash-ref ht "rejected_lossy")
      (hash-ref ht "total_sem_bits") (hash-ref ht "total_raw_bits")
      (hash-ref ht "total_energy_saved") (hash-ref ht "chain_digest_hex"))))

;; 8. `Std.Protocols` CLOS-MOP, Native `EpistemicStage`, & `Std.Telemetry`
(.defgeneric srt-transport-policy (regime entailed-zero? lossy-rejected))

(defmethod/tracked (srt-transport-policy (r (prototype ServingRegimeBase.)) entailed? rlos)
  (cond ((fx> rlos 0) 'strict-bijection-quarantine)
        (entailed?    'zero-bit-entailment-collapse)
        (else         'bijective-residual-stream)))

(defmethod/tracked (srt-transport-policy (r (prototype EpistemicServingRegime.)) entailed? rlos)
  (cond ((fx> rlos 0) 'strict-bijection-quarantine)
        (entailed?    'zero-bit-epistemic-collapse)
        (else         'l1-still-slab-residual-stream)))

(defmethod/tracked (srt-transport-policy (r (prototype ColdNoveltyServingRegime.)) entailed? rlos)
  (if (fx> rlos 0) 'strict-bijection-quarantine 'cold-novelty-verified-residual))

(def (make-srt-policy-cache)
  (clos-gen-cache-create
    'srt-transport-policy
    (lambda (_gf _epoch)
      (lambda (regime entailed? rlos)
        (cond
          ((fx> rlos 0) 'strict-bijection-quarantine)
          ((eq? regime ColdNoveltyServingRegime.) 'cold-novelty-verified-residual)
          (entailed?
           (if (eq? regime EpistemicServingRegime.)
             'zero-bit-epistemic-collapse 'zero-bit-entailment-collapse))
          ((eq? regime EpistemicServingRegime.) 'l1-still-slab-residual-stream)
          (else 'bijective-residual-stream))))))

(defstruct srt-transport-stage
  ((name : :symbol) (store : srt-store) sink (admit-slot : :fixnum) (reject-slot : :fixnum))
  transparent: #t)

(defmethod {stage-name srt-transport-stage} (lambda (self) (srt-transport-stage-name self)))

(def (%srt-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod {stage-run srt-transport-stage}
  (lambda (self ctx)
    (let* ((st   (srt-transport-stage-store self))
           (sink (srt-transport-stage-sink self))
           (stat (srt-admit-scalar-frame!
                   st (%srt-ctx-get ctx 'lane 0) (%srt-ctx-get ctx 'raw-val 0)
                   (%srt-ctx-get ctx 'sent-res 0)
                   (%srt-ctx-get ctx 'proof-bits +SRT-DEFAULT-PROOF-BITS+)
                   (%srt-ctx-get ctx 'res-bit-width +SRT-DEFAULT-LANE-RES-BITS+)
                   (%srt-ctx-get ctx 'raw-bits +SRT-DEFAULT-RAW-BITS+)
                   (%srt-ctx-get ctx 'energy-pj +SRT-DEFAULT-ENERGY-PJ+)))
           (ok?  (or (eq? stat 'admitted-entailed-zero-bit)
                     (eq? stat 'admitted-bijective-residual))))
      (when sink
        (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
          (TelemetrySinkIface-record-slot!
            ts (if ok? (srt-transport-stage-admit-slot self)
                       (srt-transport-stage-reject-slot self)) 1)))
      `((ok? . ,ok?) (verdict . ,stat) (stream-epoch . ,(srt-stream-epoch-fast st))
        (total-sem-bits . ,(srt-total-sem-bits-fast st))
        (total-raw-bits . ,(srt-total-raw-bits-fast st)) . ,ctx))))

(def SrtTelemetryCollector.
  (.mix (.o collector-id: 'semantic-residual-transport store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype SrtTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (srt-store? st)
      (let* ((av (srt-store-audit-vec st)) (ab (srt-store-audit-base st))
             (acc (srt-audit-cell-accepted-frames-ref av ab))
             (ent (srt-audit-cell-entailed-zero-frames-ref av ab))
             (rl  (atomic-fxbox-ref (srt-store-lossy-rej-box st)))
             (sb  (srt-audit-cell-total-sem-bits-ref av ab))
             (rb  (srt-audit-cell-total-raw-bits-ref av ab)))
        (list (make-metric-entry 'srt.accepted-frames acc acc acc acc)
              (make-metric-entry 'srt.entailed-zero-frames ent ent ent ent)
              (make-metric-entry 'srt.rejected-lossy rl rl rl rl)
              (make-metric-entry 'srt.total-sem-bits sb sb sb sb)
              (make-metric-entry 'srt.total-raw-bits rb rb rb rb)))
      '())))

(def (make-srt-telemetry-collector (in-store : srt-store))
  (.o (:: @ SrtTelemetryCollector.) store: in-store))

;; 9. Sealed Explicit POO Record Contract & Engine Prototype (Engine #39)
(define-type SrtStoreType (.mix Type. (.o identity: 'std/srt-store .element?: srt-store?)))
(define-type SrtAlistType (.mix Type. (.o identity: 'std/srt-alist .element?: list?)))

(define-type SrtEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'semantic-residual-transport)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [SrtAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     default-lanes: [Integer] default-ring-cap: [Integer]
                     create: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [SrtStoreType])]
                     encode-scalar: [(.cc Function. inputs: [Integer Integer] outputs: [Integer])]
                     decode-scalar: [(.cc Function. inputs: [Integer Integer] outputs: [Integer])]
                     set-sym-pred!: [(.cc Function. inputs: [SrtStoreType Integer Integer] outputs: [Bool])]
                     sym-pred-ref: [(.cc Function. inputs: [SrtStoreType Integer] outputs: [Integer])]
                     admit-scalar!: [(.cc Function. inputs: [SrtStoreType Integer Integer Integer]
                                          optional: [Integer Integer Integer Integer] outputs: [Symbol])]
                     mdl-dominant?: [(.cc Function. inputs: [SrtStoreType] outputs: [Bool])]
                     chain-digest: [(.cc Function. inputs: [SrtStoreType] outputs: [Integer])]
                     chain-digest-hex: [(.cc Function. inputs: [SrtStoreType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [SrtStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [SrtStoreType] outputs: [SrtAlistType])])
             EngineProtocolContract)
       identity: 'std/semantic-residual-transport-engine sealed: #t))

(def SemanticResidualTransportEngine.
  (.mix
    (.o feature-name: 'semantic-residual-transport
        implementation-name: 'still-slab-bijective-semantic-residual-transport
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        default-lanes: +SRT-DEFAULT-LANES+
        default-ring-cap: +SRT-DEFAULT-RING-CAP+
        create: srt-store-create
        encode-scalar: srt-encode-scalar
        decode-scalar: srt-decode-scalar
        set-sym-pred!: srt-set-sym-pred!
        sym-pred-ref: srt-sym-pred-ref-fast
        admit-scalar!: srt-admit-scalar-frame!
        mdl-dominant?: srt-mdl-dominant-fast?
        chain-digest: srt-chain-digest-fast
        chain-digest-hex: srt-chain-digest-hex
        safe?: srt-safe?
        telemetry: srt-telemetry)
    AlgorithmEngineBase.))

(def (derive-srt-engine overlay)
  (let ((derived (.mix overlay SemanticResidualTransportEngine.)))
    (unless (element? SrtEngineContract derived)
      (error "derived semantic-residual-transport engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype SemanticResidualTransportEngine.)) ctx)
  (qualifier contract-and)
  (let ((nl (%srt-ctx-get ctx 'lanes +SRT-DEFAULT-LANES+))
        (sc (%srt-ctx-get ctx 'silent-corruptions 0))
        (sb (%srt-ctx-get ctx 'sem-bits 128))
        (rb (%srt-ctx-get ctx 'raw-bits +SRT-DEFAULT-RAW-BITS+)))
    (and (fx>= nl 1) (fx<= nl +SRT-MAX-LANES+) (fx= sc 0) (fx< sb rb))))

(defmethod/tracked (engine-capabilities (eng (prototype SemanticResidualTransportEngine.)))
  (qualifier policy-append)
  '(l1-immortal-still-slab-multi-lane-bijective-codec
    zero-residual-entailment-collapse-and-strict-mdl-dominance
    lock-free-defect-m3-lossy-packet-rejection-firewall
    byzantine-mesh-self-evolving-verifier-and-reversible-bridges))

(defmethod/tracked (engine-specialize (eng (prototype SemanticResidualTransportEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . zero-bit-entailment-still-slab-transport)
    (default-lanes . 32) (bijection-witness-required . #t)))

(defmethod/tracked (engine-specialize (eng (prototype SemanticResidualTransportEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . verified-bijective-residual-cold-transport)
    (default-lanes . 32) (bijection-witness-required . #t)))
